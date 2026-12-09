#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { randomBytes, randomUUID } = require('node:crypto');
const { setTimeout: sleep } = require('node:timers/promises');
const { isDeepStrictEqual, parseArgs, promisify } = require('node:util');
const execFile = promisify(require('node:child_process').execFile);
const R = require('./session-rules.cjs');
const { audit, config, fail, load, locked, save } = require('./governance.cjs');
const uploads = require('./uploads.cjs');
const updates = require('./update-check.cjs');
const links = require('./data-link.cjs');

const host = 'nexus-canvas';
const operations = ['create', 'slide', 'remove', 'goto', 'highlight', 'propose', 'decide', 'link', 'unlink', 'theme'];
const commands = ['new-session', 'join', 'read', 'watch', 'status', 'reconcile', 'leave', 'upload', 'feed', ...operations];
const sessionId = /^[a-f0-9]{32,64}$/;
const keyPattern = /^[a-f0-9]{64}$/;
const cursorPattern = /^\d+$/;

function options(args) {
  const { values, positionals: [command, input, ...extra] } = parseArgs({
    args, allowPositionals: true, options: {
      agent: { type: 'string' }, 'state-dir': { type: 'string' }, 'key-file': { type: 'string' },
      file: { type: 'string' }, template: { type: 'string' }, data: { type: 'string' }, id: { type: 'string' }, timeout: { type: 'string' },
      theme: { type: 'string' }, 'no-theme': { type: 'boolean' }, remove: { type: 'boolean' },
      authorized: { type: 'boolean' }, retry: { type: 'boolean' }, 'dry-run': { type: 'boolean' }
    }
  });
  if (!commands.includes(command) || !input || extra.length) {
    fail('usage', 'Use COMMAND INVITE_OR_SESSION --agent ID. See SKILL.md for commands and options.');
  }
  if (!/^[A-Za-z0-9._-]{1,128}$/.test(values.agent || '') ||
      /^(?:\.{1,2}$|system$|nexus-canvas$|(?:nexus-)?viewer-)/.test(values.agent)) {
    fail('invalid_agent', 'Choose a stable, non-reserved --agent ID.');
  }
  if ((values.template || values.data) && (command !== 'link' || !values.template || !values.data || values.file)) fail('usage', 'Use link with both --template and --data, or --file for a plain link.');
  if (values.theme !== undefined && (!values.theme || command !== 'create' || values['no-theme']) ||
      values['no-theme'] && command !== 'create' ||
      values.remove && command !== 'theme' || command === 'theme' && Boolean(values.file) === Boolean(values.remove)) {
    fail('usage', 'Use create with --theme FILE or --no-theme; use theme with --file FILE or --remove.');
  }
  if (command === 'new-session' && (!input.trim() || !R.validSessionName(input))) {
    fail('invalid_name', 'Use a nonblank session name of at most 80 characters, without control characters.');
  }
  const dryRun = values['dry-run'] || process.env.HARNESS_DRY_RUN === '1';
  const mutation = operations.includes(command);
  if (values.file && !mutation && command !== 'upload' || values.id && !mutation || values['key-file'] && command !== 'join' ||
      values.retry && command !== 'reconcile' || values.timeout !== undefined && command !== 'watch') {
    fail('usage', 'An option was supplied for the wrong command.');
  }
  if (dryRun && !mutation && command !== 'upload') fail('usage', 'Dry run applies to presentation operations and uploads.');
  const timeout = values.timeout === undefined ? 60 : Number(values.timeout);
  if (!Number.isInteger(timeout) || timeout < 1 || timeout > 540) fail('usage', '--timeout must be 1–540 seconds.');
  if (((mutation || command === 'upload') && !dryRun || values.retry) && !values.authorized) {
    fail('authorization_required', 'Use --authorized only after the human authorizes the operation.');
  }
  return { ...values, command, input, dryRun, mutation, timeout };
}

function webUrl(value) {
  let url;
  try { url = new URL(value); } catch { fail('invalid_url', 'Use a valid HTTPS URL.'); }
  const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (!(url.protocol === 'https:' || loopback && url.protocol === 'http:') ||
      url.username || url.password || url.search || url.hash) {
    fail('invalid_url', 'Use HTTPS without credentials, query or fragment. HTTP is available for loopback tests.');
  }
  return url;
}

function target(o, settings) {
  const server = webUrl(settings.server).href.replace(/\/$/, '');
  let { input: sid } = o;
  let invite;
  if (!sessionId.test(sid)) {
    invite = webUrl(sid);
    sid = /\/join\/([a-f0-9]{32,64})(?:\/agent\.md)?$/.exec(invite.pathname)?.[1];
    if (!sid) fail('invalid_invite', 'Use a Canvas invitation ending in /join/SESSION or /join/SESSION/agent.md.');
  }
  const root = o['state-dir'] ?? settings.root;
  if (!path.isAbsolute(root)) fail('usage', '--state-dir must be absolute.');
  const directory = path.join(root, encodeURIComponent(server), sid, o.agent);
  return { server, sid, invite, agent: o.agent, file: path.join(directory, 'state.json') };
}

async function fetchSafe(url, method, headers, body, timeout = 15000) {
  try {
    return await fetch(url, {
      method, headers, body, redirect: 'error', credentials: 'omit', signal: AbortSignal.timeout(timeout)
    });
  } catch {
    fail('transport_error', 'The request failed. Saved proof and pending operations were retained.');
  }
}

async function request(t, route, { state, method = 'GET', body, timeout } = {}) {
  const response = await fetchSafe(t.server + '/v1/sessions/' + t.sid + route, method, {
    ...(state && { 'X-Agent-Id': t.agent, 'X-Session-Key': state.key }),
    ...(body && { 'Content-Type': 'application/json' })
  }, body && JSON.stringify(body), timeout);
  if (!response.ok) {
    let inactive = false;
    if (response.status === 403) {
      try { inactive = (await response.json())?.error === 'agent_not_in_session'; } catch {}
    } else await response.body?.cancel();
    fail('http_' + response.status, response.status === 429
      ? 'Messaging rate limited this request. Allow 60 seconds before retrying.'
      : 'Messaging returned HTTP ' + response.status + '. Saved proof and pending operations were retained.',
      inactive ? { reason: 'agent_not_in_session' } : undefined);
  }
  if (response.status === 204) return null;
  try { return await response.json(); }
  catch { fail('invalid_response', 'Messaging returned an invalid response.'); }
}

function record(t) {
  const state = load(t.file);
  if (state && (state.schema !== 1 || state.server !== t.server || state.session !== t.sid ||
      state.agent !== t.agent || !keyPattern.test(state.key) || !Array.isArray(state.history))) {
    fail('invalid_state', 'The saved state does not match this session and identity.');
  }
  return state;
}

async function synchronize(t, state, timeout) {
  const tail = state.history.at(-1)?.cursor;
  const after = tail && BigInt(tail) > 0n ? '?after=' + (BigInt(tail) - 1n) : '';
  let data;
  try { data = await request(t, '/messages' + after, { state, timeout }); }
  catch (error) {
    if (!state.joined || error.errorCode !== 'http_403' || error.evidence?.reason !== 'agent_not_in_session') throw error;
    await membership(t, state);
    data = await request(t, '/messages' + after, { state, timeout });
  }
  const seen = new Set(state.history.map(message => message.id));
  const additions = [];
  let last = BigInt(tail ?? '0');
  if (!Array.isArray(data?.messages)) fail('invalid_history', 'Messaging did not return a history.');
  for (const message of data.messages) {
    if (typeof message?.id !== 'string' || typeof message.cursor !== 'string' || !cursorPattern.test(message.cursor)) {
      fail('invalid_history', 'An invalid message cursor or ID was returned.');
    }
    if (seen.has(message.id)) continue;
    const cursor = BigInt(message.cursor);
    if (cursor < last) fail('invalid_history', 'New history is out of order. The archive was retained.');
    last = cursor;
    seen.add(message.id);
    additions.push(message);
  }
  const history = state.history.concat(additions);
  const result = R.replay(history);
  const problem = R.sessionProblem(result);
  if (problem) fail('unsupported_rules', problem);
  state.history = history;
  state.lastSync = new Date().toISOString();
  save(t.file, state);
  return result;
}

function selectionEvent(message) {
  const json = message.json;
  if (message.verified !== true || message.agentId !== host || json?.protocol !== R.protocol ||
      json.version !== 1 || json.kind !== 'select' || typeof json.id !== 'string' || !/^[A-Za-z0-9._-]{1,64}$/.test(json.id) ||
      !json.data || typeof json.data !== 'object') return undefined;
  const data = json.data;
  if (data.cleared === true) return null;
  if (typeof data.slide !== 'string' || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(data.slide) || !['title', 'text'].includes(data.element) ||
      typeof data.quote !== 'string' || !data.quote.trim() || data.quote.length > 500) return undefined;
  return { slide: data.slide, element: data.element, quote: data.quote };
}

function rulesNotice(result) {
  return result.rulesVersion > R.rulesVersion ? {
    warning: `Session rules ${result.rulesVersion} are newer than this skill's rules ${R.rulesVersion}; reading known fields and ignoring unknown extensions (minRules ${Object.hasOwn(result, 'minRules') ? result.minRules : 1}).` +
      (result.readRefusals?.length ? ` ${result.readRefusals.length} history operation(s) were not applied locally; the local view may be incomplete. Update the skill before relying on this view.` : '')
  } : {};
}

function output(result, history) {
  let selection = null;
  for (const message of history) {
    const next = selectionEvent(message);
    if (next !== undefined) selection = next;
  }
  return { ...result, selection, cursor: R.cursor(result), screen: R.screen(result), ...rulesNotice(result) };
}

async function membership(t, state) {
  const info = await request(t, '');
  if (info?.verifiedOnly !== true || info.creatorAgentId !== host) {
    fail('unverified_session', 'Join requires a verified-only session created by nexus-canvas.');
  }
  const response = await request(t, '/join', { state, method: 'POST' });
  if (response?.status !== 'joined' || response.verifiedOnly !== true || response.sessionKey !== state.key) {
    fail('unverified_join', 'Join did not confirm verified membership with the saved proof.');
  }
}

async function join(t, state, keyFile) {
  if (t.invite) {
    const response = await fetchSafe(t.invite, 'GET', { Accept: 'text/markdown' });
    if (!response.ok) fail('invalid_invite', 'Could not read the Canvas invitation.');
    const markdown = await response.text();
    const declaration = /^Messaging server: `([^\x60]+)`\. Session: `([a-f0-9]+)`\./m.exec(markdown);
    if (!declaration || declaration[2] !== t.sid || webUrl(declaration[1]).href.replace(/\/$/, '') !== t.server) {
      fail('invalid_invite', 'Invitation session or Messaging server differs from configuration.');
    }
  }
  const suppliedKey = keyFile && fs.readFileSync(keyFile, 'utf8').trim();
  if (keyFile && (!keyPattern.test(suppliedKey) || state && suppliedKey !== state.key)) {
    fail('invalid_proof', 'Provide the original 64-character proof. Existing proof cannot be replaced.');
  }
  if (!state) {
    state = {
      schema: 1, server: t.server, session: t.sid, agent: t.agent,
      key: suppliedKey || randomBytes(32).toString('hex'), joined: false, history: [], counts: {}
    };
    save(t.file, state);
  }
  await membership(t, state);
  const result = await synchronize(t, state);
  state.joined = true;
  if (t.invite) state.canvasUrl = t.invite.href.slice(0, t.invite.href.lastIndexOf('/join/'));
  save(t.file, state);
  return { status: 'joined', evidence: { cursor: R.cursor(result), rulesVersion: result.rulesVersion }, ...rulesNotice(result) };
}

function gate(t, state, payload) {
  const result = R.replay(state.history);
  const problem = R.sessionProblem(result);
  if (problem) fail('unsupported_rules', problem);
  if (result.rulesVersion < 5 && (payload.kind === 'theme' || payload.kind === 'create' && payload.data && Object.hasOwn(payload.data, 'theme'))) {
    fail('unsupported_rules', 'Themes need a new rules 5 session. Recreate the presentation there, or use create --no-theme.');
  }
  const cursor = R.cursor(result);
  const outcome = R.consume(result, { cursor: String(BigInt(cursor) + 1n), agentId: t.agent, verified: true, json: payload });
  if (!outcome?.accepted) {
    fail(outcome?.reason ?? 'duplicate_id', outcome?.detail ?? 'That operation ID already appears in the verified history.',
      { cursor, accepted: false });
  }
  return { cursor, accepted: true, screen: R.screen(result) };
}

function observe(t, state) {
  const { payload, receiptId } = state.pending;
  const result = R.state();
  for (const message of state.history) {
    const outcome = R.read(result, message);
    if (message.verified !== true || message.agentId !== t.agent || message.json?.id !== payload.id) continue;
    const payloadChanged = !isDeepStrictEqual(message.json, payload);
    if (!outcome || (payloadChanged && message.id !== receiptId)) {
      fail('operation_id_conflict', 'Verified history contains a different operation with this ID. Pending proof was retained.');
    }
    return { messageId: message.id, ...outcome, ...(payloadChanged && { payloadChanged }) };
  }
}

async function post(t, state) {
  const { kind, data } = state.pending.payload;
  const result = R.replay(state.history);
  const linked = kind === 'link' || kind === 'slide' && result.presentation?.slides.find(slide => slide.id === data.slide.id)?.link;
  const nextLink = linked ? (state.lastLinkPost ?? 0) + result.limits.linkSeconds * 1000 : 0;
  await sleep(Math.max(0, (state.lastPost ?? 0) + 1100 - Date.now(), nextLink - Date.now()));
  state.lastPost = Date.now();
  if (linked) state.lastLinkPost = state.lastPost;
  save(t.file, state);
  const response = await request(t, '/messages', { state, method: 'POST', body: { json: state.pending.payload } });
  if (typeof response?.id === 'string') {
    state.pending.receiptId = response.id;
    save(t.file, state);
  }
}

async function reconcile(t, state, retry) {
  if (!state.pending) return { status: 'no_pending_send' };
  if (state.pending.type === 'upload') {
    if (!retry) fail('uncertain_upload', 'Use reconcile --retry --authorized to repeat the exact saved upload.');
    await synchronize(t, state);
    return uploads.post(t, state, fetchSafe);
  }
  await synchronize(t, state);
  let evidence = observe(t, state);
  if (!evidence && retry && !state.pending.receiptId) {
    gate(t, state, state.pending.payload);
    await post(t, state);
    await synchronize(t, state);
    evidence = observe(t, state);
  }
  if (!evidence) fail('uncertain_send', 'Operation is absent from verified history. Reconcile again before sending another.');
  const payload = state.pending.payload;
  if (evidence.accepted) {
    if (state.pending.binding) (state.bindings ??= {})[payload.data.slide] = state.pending.binding;
    if (payload.kind === 'unlink' || payload.kind === 'remove') delete (state.bindings ??= {})[payload.data.slide];
  }
  state.pending = null;
  state.lastOutcome = evidence;
  const status = evidence.accepted ? 'accepted' : 'refused';
  state.counts[status] = (state.counts[status] ?? 0) + 1;
  save(t.file, state);
  return { ok: evidence.accepted, status, evidence };
}

function payload(o, settings) {
  function read(file) {
    try { return JSON.parse(fs.readFileSync(file, 'utf8')); }
    catch { fail('invalid_input', 'Could not load the operation or theme file as JSON.'); }
  }
  if (!o.file && !o.remove) fail('usage', 'Provide a JSON data object with --file.');
  let data = o.command === 'theme' ? { theme: o.remove ? null : read(o.file) } : read(o.file);
  if (o.command === 'create' && data && typeof data === 'object' && !Array.isArray(data)) {
    if (o['no-theme']) delete data.theme;
    else if (o.theme !== undefined || !Object.hasOwn(data, 'theme') && settings.defaultTheme !== undefined) {
      if (o.theme === undefined && (typeof settings.defaultTheme !== 'string' || !path.isAbsolute(settings.defaultTheme))) {
        fail('invalid_input', 'Set defaultTheme to an absolute theme file path, or use create --no-theme.');
      }
      data.theme = read(o.theme ?? settings.defaultTheme);
    }
  }
  return { protocol: R.protocol, version: R.version, id: o.id ?? randomUUID(), kind: o.command, data };
}

function requireJoined(state) {
  if (!state?.joined) fail('not_joined', 'Join with a stable ID first. The saved proof is retained after leave.');
}

async function watch(t, o) {
  const deadline = Date.now() + o.timeout * 1000;
  let offset;
  for (;;) {
    const remaining = deadline - Date.now();
    if (remaining <= 0) return { status: 'nothing_new' };
    const result = await locked(t.file, async () => {
      const state = record(t);
      requireJoined(state);
      offset ??= state.history.length;
      const current = await synchronize(t, state, Math.min(15000, remaining));
      const replay = R.replay(state.history.slice(0, offset));
      const events = [];
      for (const message of state.history.slice(offset)) {
        const before = R.screen(replay);
        const outcome = R.read(replay, message);
        const after = R.screen(replay);
        const proposalChanges = outcome?.accepted && outcome.changes?.length ? outcome.changes : null;
        const selection = selectionEvent(message);
        if (selection !== undefined || proposalChanges || (message.agentId === host && message.verified === true && !isDeepStrictEqual(before, after))) {
          events.push({ cursor: message.cursor, ...after, ...(selection !== undefined && { selection }), ...(proposalChanges && { proposals: proposalChanges }) });
        }
      }
      offset = state.history.length;
      return events.length ? { status: 'changed', events, ...output(current, state.history) } : null;
    });
    if (result) return result;
    await sleep(Math.max(0, Math.min(5000, deadline - Date.now())));
  }
}

function envelope(kind, data, id = randomUUID()) {
  return { protocol: R.protocol, version: R.version, id, kind, data };
}

function linkPreview(t, state, prepared, operation) {
  const result = R.replay(state.history);
  if (result.rulesVersion < 4) fail('unsupported_rules', 'Data links need a new rules 4 session.');
  if (result.presentation?.owner !== t.agent) fail('not_owner', 'Only the presentation owner links data.');
  const count = new Set([...Object.keys(state.bindings || {}), prepared.slide.id]).size;
  if (count > Math.max(1, Math.floor(45 / result.limits.linkSeconds) - 1)) fail('too_many_links', 'This interval cannot confirm another slide within 45 seconds.');
  gate(t, state, envelope('slide', { slide: prepared.defaults }));
  const evidence = gate(t, state, envelope('slide', { slide: prepared.slide }));
  const projected = { ...state, history: [...state.history, { cursor: String(BigInt(evidence.cursor) + 1n), agentId: t.agent, verified: true, json: envelope('slide', { slide: prepared.slide }) }] };
  gate(t, projected, operation);
  return { status: 'preview', tags: prepared.tags, defaults: prepared.defaults, slide: prepared.slide, evidence };
}

async function send(t, state, operation, binding) {
  gate(t, state, operation);
  state.pending = { payload: operation, ...(binding && { binding }) };
  save(t.file, state);
  await post(t, state);
  return reconcile(t, state, false);
}

async function feed(t) {
  let stopping = false;
  const stop = () => { stopping = true; };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
  // A separate lock prevents duplicate feeds without blocking read, unlink or leave between turns.
  const file = path.join(path.dirname(t.file), 'feed', 'state.json');
  try {
    return await locked(file, async () => {
      while (!stopping) {
        const turn = await locked(t.file, async () => {
          const state = record(t);
          if (state && !state.joined && !Object.keys(state.bindings || {}).length) return { done: true };
          requireJoined(state);
          if (state.pending) fail('pending_send', 'Reconcile the pending operation before feeding.');
          const result = await synchronize(t, state);
          for (const id of Object.keys(state.bindings || {})) {
            if (!result.presentation?.slides.some(slide => slide.id === id && slide.link?.agent === t.agent)) delete state.bindings[id];
          }
          save(t.file, state);
          if (!Object.keys(state.bindings || {}).length) return { done: true };
          if (result.links === 'paused') return { seconds: result.limits.linkSeconds };
          const next = links.next(result, state.history, state.bindings, Date.now());
          for (const error of next.errors) console.error(JSON.stringify(error));
          if (next.operation) {
            const step = audit(t.file, config().collector, next.operation.kind);
            await step('start');
            let evidence;
            try { evidence = await send(t, state, envelope(next.operation.kind, next.operation.data)); }
            catch (error) { await step('finish', error); throw error; }
            await step('finish', evidence);
            if (!evidence.ok && evidence.evidence.reason !== 'paused') fail('feed_refused', 'The feed was refused; read the session before restarting.', evidence.evidence);
          }
          return { seconds: result.limits.linkSeconds };
        });
        if (turn.done) return { status: 'no_links' };
        // Short waits allow a clean stop even at the 30-second interval.
        const until = Date.now() + turn.seconds * 1000;
        while (!stopping && Date.now() < until) await sleep(Math.min(250, until - Date.now()));
      }
      return { status: 'stopped' };
    });
  } finally {
    process.off('SIGINT', stop);
    process.off('SIGTERM', stop);
  }
}

async function newSession(o) {
  const directory = process.env.NEXUS_BRIDGE_SKILL_DIR ?? path.resolve(__dirname, '../../nexus-bridge');
  const script = path.join(directory, 'scripts/nexus-bridge.mjs');
  let installed = false;
  try {
    const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(fs.readFileSync(path.join(directory, 'SKILL.md'), 'utf8'));
    installed = !!frontmatter && /^name:\s*nexus-bridge\s*$/m.test(frontmatter[1]) && fs.statSync(script).isFile();
  } catch {}
  if (!installed) return { ok: false, status: 'bridge_missing', next: 'install_nexus_bridge',
    install: 'https://skillsafe.aiconnect.store/ericsantos/skills/nexus-bridge/download',
    message: 'Install nexus-bridge in the same skills directory as nexus-canvas, then run new-session again.' };
  let stdout;
  try {
    ({ stdout } = await execFile(process.execPath, [script, 'request', 'canvas', o.input], {
      env: { ...process.env, NEXUS_BRIDGE_AGENT_ID: o.agent }, timeout: 150000
    }));
  } catch (error) { stdout = error.stdout; }
  let result;
  try { result = JSON.parse(stdout); } catch {}
  const failed = { ok: false, status: 'failed', next: 'ask_human_for_join_link' };
  if (!result || typeof result !== 'object' || Array.isArray(result)) return failed;
  // Forward only contract fields, never child stderr or credentials.
  if (['timeout', 'failed'].includes(result.status)) return { ...failed, status: result.status,
    ...(typeof result.url === 'string' && { url: result.url }) };
  if (result.status !== 'created' || result.app !== 'canvas' || !sessionId.test(result.sessionId) ||
      typeof result.name !== 'string' || !result.name.trim() || !R.validSessionName(result.name)) return failed;
  try {
    const invite = webUrl(result.join);
    if (!invite.pathname.endsWith('/join/' + result.sessionId) &&
        !invite.pathname.endsWith('/join/' + result.sessionId + '/agent.md')) return failed;
  } catch { return failed; }
  const created = { status: 'created', sessionId: result.sessionId, name: result.name, join: result.join };
  try {
    const args = ['join', result.join, '--agent', o.agent];
    if (o['state-dir']) args.push('--state-dir', o['state-dir']);
    const joined = await run(args);
    return { ...created, joined: true, cursor: joined.evidence.cursor };
  } catch { return { ok: false, ...created, joined: false, next: 'join',
    message: 'Could not join the created session. Run join with the returned link.' }; }
}

async function execute(args) {
  const o = options(args);
  if (o.command === 'new-session') return newSession(o);
  const settings = config();
  const t = target(o, settings);
  const binding = o.template && { template: path.resolve(o.template), data: path.resolve(o.data) };
  const prepared = binding && links.prepare(binding.template, binding.data);
  const operation = o.mutation && (binding ? envelope('link', { slide: prepared.slide.id }, o.id) : payload(o, settings));
  const upload = o.command === 'upload' && uploads.prepare(o.file);
  if (o.dryRun) {
    const state = record(t);
    requireJoined(state);
    if (state.pending) fail('pending_send', 'Reconcile the pending operation before planning another.');
    if (upload) return uploads.preview(state, upload);
    if (binding) return linkPreview(t, state, prepared, operation);
    return { status: 'preview', lastSync: state.lastSync, operation,
      evidence: gate(t, state, operation) };
  }
  if (o.command === 'status') {
    const state = record(t);
    if (!state) return { status: 'not_joined' };
    const { joined, lastSync, lastOutcome, counts, pending, history } = state;
    return { status: joined ? 'joined' : 'inactive', lastSync, counts, lastOutcome,
      cursor: history.at(-1)?.cursor ?? null,
      pending: pending && (pending.type === 'upload' ? { kind: 'upload' } : { id: pending.payload.id, kind: pending.payload.kind }) };
  }

  const log = audit(t.file, settings.collector, o.command);
  const perform = async fn => {
    await log('start');
    try {
      const result = await fn();
      await log('finish', result);
      return result;
    } catch (error) {
      await log('finish', { ...error, errorCode: error.errorCode ?? 'local_error' });
      throw error;
    }
  };
  if (o.command === 'feed') {
    requireJoined(record(t));
    return perform(() => feed(t));
  }
  if (o.command === 'watch') {
    requireJoined(record(t));
    return perform(() => watch(t, o));
  }

  return locked(t.file, () => perform(async () => {
    const state = record(t);
    if (o.command === 'join') return join(t, state, o['key-file']);
    requireJoined(state);
    if (o.command === 'leave') {
      if (state.pending) fail('pending_send', 'Reconcile the pending operation before leaving.');
      const result = await synchronize(t, state);
      if (result.presentation?.owner === t.agent) for (const slide of result.presentation.slides.filter(slide => slide.link)) {
        const unlinked = await send(t, state, envelope('unlink', { slide: slide.id }));
        if (!unlinked.ok) return unlinked;
      }
      await request(t, '/agents/' + encodeURIComponent(t.agent), { state, method: 'DELETE' });
      state.joined = false;
      save(t.file, state);
      return { status: 'left' };
    }
    if (o.command === 'reconcile') return reconcile(t, state, o.retry);
    const result = await synchronize(t, state);
    if (o.command === 'read') return { status: 'synchronized', ...output(result, state.history) };
    if (state.pending) fail('pending_send', 'Reconcile the pending operation before sending another.');
    if (upload) {
      await uploads.stage(t, state, upload, fetchSafe);
      return uploads.post(t, state, fetchSafe);
    }
    if (binding) {
      linkPreview(t, state, prepared, operation);
      const evidence = await send(t, state, envelope('slide', { slide: prepared.slide }));
      if (!evidence.ok) return evidence;
      return send(t, state, operation, binding);
    }
    gate(t, state, operation);
    state.pending = { payload: operation };
    save(t.file, state);
    await post(t, state);
    return reconcile(t, state, false);
  }));
}

async function run(args) {
  const result = await execute(args);
  if (result.warning) console.error(result.warning);
  if (['join', 'read', 'watch', 'status'].includes(args[0])) {
    result.skill = await updates.check({ offline: args[0] === 'status' });
    const skill = result.skill;
    if (skill.status === 'outdated' || skill.status === 'modified') {
      const reason = skill.status === 'outdated' ? `is outdated; ${skill.latest} is published.` :
        `differs from the published ${skill.latest} package (${skill.changed.length} changed file(s)).`;
      console.error(`Nexus Canvas skill ${skill.version} ${reason} Tell your human and do not update without approval. Download: ${skill.downloadUrl}`);
    }
  }
  return result;
}

if (require.main === module) {
  run(process.argv.slice(2)).then(result => {
    console.log(JSON.stringify({ ok: true, ...result }));
    if (result.ok === false) process.exitCode = 1;
  }).catch(error => {
    console.log(JSON.stringify({ ok: false, errorCode: error.errorCode ?? 'local_error',
      message: error.errorCode ? error.message : 'A local file or command could not be read or written.',
      evidence: error.evidence }));
    process.exitCode = 1;
  });
}
