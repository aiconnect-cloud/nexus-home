#!/usr/bin/env node
import fs from 'node:fs';
import { check } from './update-check.mjs';
import path from 'node:path';
import os from 'node:os';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { setTimeout as sleep } from 'node:timers/promises';

const directory = path.dirname(fileURLToPath(import.meta.url));
const read = file => JSON.parse(fs.readFileSync(file, 'utf8'));
const xdg = (env, key, fallback) => path.isAbsolute(env[key] || '') ? env[key] : path.join(os.homedir(), fallback);
const sessionPattern = /^[a-f0-9]{32,64}$/;
const codePattern = /^[A-Z]+-[A-Z]+-[A-Z0-9]{5}$/;
const agentPattern = /^(?!\.{1,2}$)[a-zA-Z0-9._-]{1,128}$/;
const appPattern = /^[a-z][a-z0-9-]{0,31}$/;
const validName = value => typeof value === 'string' && value.trim().length > 0 &&
  value.length <= 120 && !/[\u0000-\u001f\u007f]/.test(value);

export function config(env = process.env) {
  const file = env.NEXUS_BRIDGE_CONFIG || path.join(xdg(env, 'XDG_CONFIG_HOME', '.config'), 'nexus-bridge/config.json');
  let custom = {};
  try { custom = read(file); } catch (error) { if (error.code !== 'ENOENT') throw Error('invalid_config'); }
  const defaults = read(path.join(directory, '../assets/config.json'));
  let opener = custom.opener;
  if (env.NEXUS_BRIDGE_OPENER !== undefined) {
    try { opener = JSON.parse(env.NEXUS_BRIDGE_OPENER); } catch { opener = null; }
  }
  return {
    ...defaults, ...custom, apps: { ...defaults.apps, ...custom.apps },
    ...(opener !== undefined && { opener }),
    messagingUrl: env.NEXUS_BRIDGE_MESSAGING_URL || custom.messagingUrl || defaults.messagingUrl,
    agentId: env.NEXUS_BRIDGE_AGENT_ID || custom.agentId || defaults.agentId,
    observabilityUrl: env.HARNESS_OBSERVABILITY_URL || custom.observabilityUrl,
    stateDir: path.join(xdg(env, 'XDG_STATE_HOME', '.local/state'), 'nexus-bridge'),
    dryRun: env.HARNESS_DRY_RUN === '1'
  };
}

function baseUrl(value) {
  const url = new URL(value);
  if ((url.protocol !== 'https:' && !(url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname))) ||
    url.username || url.password || url.search || url.hash) throw Error('invalid_url');
  return url.href.replace(/\/$/, '');
}

export function validateResult(value, { app, token, appUrl }) {
  const allowed = ['schema', 'kind', 'status', 'app', 'sessionId', 'name', 'token', 'join', 'reason'];
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
    Object.keys(value).some(key => !allowed.includes(key)) || value.schema !== 1 ||
    value.kind !== 'nexus-bridge.result' || typeof value.app !== 'string' || !appPattern.test(value.app) ||
    value.app !== app || value.token !== token || !validName(value.name)) return false;
  if (value.status === 'failed') return typeof value.reason === 'string' && value.reason.trim().length > 0 &&
    value.reason.length <= 500 && value.sessionId === undefined && value.join === undefined;
  if (value.status !== 'created' || value.reason !== undefined || typeof value.sessionId !== 'string' ||
    !sessionPattern.test(value.sessionId) || typeof value.join !== 'string') return false;
  try {
    const base = baseUrl(appUrl), join = new URL(value.join);
    return join.href === base + '/join/' + value.sessionId || join.href === base + '/join/' + value.sessionId + '/agent.md';
  } catch { return false; }
}

function save(file, value) {
  const tmp = file + '.' + randomUUID();
  try {
    fs.writeFileSync(tmp, JSON.stringify(value) + '\n', { mode: 0o600, flag: 'wx' });
    fs.renameSync(tmp, file);
  } finally { fs.rmSync(tmp, { force: true }); }
}

async function openBrowser(url) {
  const command = process.platform === 'darwin' ? 'open' : process.platform === 'linux' ? 'xdg-open' : null;
  if (!command) { process.stderr.write(url + '\n'); return; }
  await new Promise(resolve => {
    const child = spawn(command, [url], { stdio: 'ignore' });
    const timer = setTimeout(() => { child.kill(); process.stderr.write(url + '\n'); resolve(); }, 3000);
    const done = code => { clearTimeout(timer); if (code) process.stderr.write(url + '\n'); resolve(); };
    child.once('error', () => done(1));
    child.once('exit', done);
  });
}

export async function openConfigured(url, settings, open = openBrowser, signal) {
  signal?.throwIfAborted();
  if (settings.opener === undefined) { await open(url); return {}; }
  const argv = settings.opener;
  const valid = Array.isArray(argv) && argv.length > 0 && typeof argv[0] === 'string' && argv[0].trim().length > 0 &&
    argv.every(arg => typeof arg === 'string' && !arg.includes('\0'));
  const accepted = valid && await new Promise(resolve => {
    let child, timer, settled = false;
    const abort = () => { child?.kill('SIGKILL'); done(false); };
    const done = success => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener('abort', abort);
      resolve(success);
    };
    try {
      child = spawn(argv[0], [...argv.slice(1), url], { shell: false, stdio: 'ignore' });
      timer = setTimeout(() => { child.kill('SIGKILL'); done(false); }, 3000);
      child.once('error', () => done(false));
      child.once('exit', (code, signal) => done(code === 0 && signal === null));
      signal?.addEventListener('abort', abort, { once: true });
    } catch { done(false); }
  });
  signal?.throwIfAborted();
  if (!accepted) await open(url);
  const label = settings.openerLabel;
  const safeLabel = typeof label === 'string' && label.trim().length > 0 && label.length <= 80 &&
    /^[\p{L}\p{N} _()-]+$/u.test(label) && !/[A-Z]+-[A-Z]+-[A-Z0-9]{5}/.test(label);
  return { opening: { route: accepted ? 'configured' : 'system',
    ...(accepted && safeLabel && { label }) } };
}

export async function request(app, name, settings = config(), dependencies = {}) {
  const { fetch: http = fetch, now = Date.now, wait = sleep, open = openBrowser, signal } = dependencies;
  if (typeof app !== 'string' || !appPattern.test(app) || !Object.hasOwn(settings.apps, app) || !validName(name) ||
    typeof settings.agentId !== 'string' || !agentPattern.test(settings.agentId)) throw Error('invalid_request');
  const messaging = baseUrl(settings.messagingUrl), appUrl = baseUrl(settings.apps[app]);
  if (settings.dryRun) return { status: 'dry-run', app, appUrl, mailboxTtl: 900, timeoutSeconds: 120 };
  fs.mkdirSync(settings.stateDir, { recursive: true, mode: 0o700 });
  const id = randomUUID(), deadline = now() + 120000;
  let keyFile, url = appUrl, opening = {};
  const fallback = status => ({ status, url, next: 'ask_human_for_join_link', ...opening });
  const audit = async (phase, evidence = {}) => {
    const checkpoint = phase === 'gate_pass';
    const event = { ts: new Date().toISOString(), ns: 'nexus-bridge', event: 'request',
      correlation_id: id, type: checkpoint ? 'checkpoint.pass' : 'request.' + phase,
      ...(checkpoint && { checkpoint: 'result', hasEvidence: true }), phase, app, ...evidence };
    fs.appendFileSync(path.join(settings.stateDir, 'events.jsonl'), JSON.stringify(event) + '\n', { mode: 0o600 });
    save(path.join(settings.stateDir, 'state.json'), event);
    const remaining = deadline - now();
    if (!settings.observabilityUrl || remaining <= 0 || signal?.aborted) return;
    try {
      const collector = new URL(settings.observabilityUrl);
      if (collector.protocol !== 'https:' || collector.username || collector.password) return;
      const response = await http(collector.href, { method: 'POST', redirect: 'error',
        signal: AbortSignal.timeout(Math.min(2000, remaining)), headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ source: 'harness', ...event }) });
      await response.body?.cancel();
    } catch { /* Local audit remains authoritative when the optional collector fails. */ }
  };
  const call = async (route, method, body, key) => {
    signal?.throwIfAborted();
    const remaining = deadline - now();
    if (remaining <= 0) throw Error('deadline');
    const timeout = AbortSignal.timeout(Math.max(1, Math.min(10000, remaining)));
    const response = await http(messaging + route, { method, redirect: 'error',
      signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
      headers: { 'Content-Type': 'application/json', 'X-Agent-Id': settings.agentId, ...(key && { 'X-Session-Key': key }) },
      ...(body && { body: JSON.stringify(body) }) });
    if (!response.ok) { await response.body?.cancel(); throw Object.assign(Error('http_error'), { status: response.status }); }
    return response.json();
  };
  try {
    await audit('start');
    const mailbox = await call('/v1/sessions', 'PUT', { ttl: 900, creatorAgentId: settings.agentId });
    if (typeof mailbox.sessionId !== 'string' || !sessionPattern.test(mailbox.sessionId) ||
      typeof mailbox.sessionKey !== 'string' || !/^[a-f0-9]{64}$/.test(mailbox.sessionKey)) throw Error('invalid_mailbox');
    const candidate = path.join(settings.stateDir, mailbox.sessionId + '.json');
    fs.writeFileSync(candidate, JSON.stringify(mailbox), { mode: 0o600, flag: 'wx' });
    keyFile = candidate;
    const pair = await call('/v1/pair', 'PUT', { sessionId: mailbox.sessionId }, mailbox.sessionKey);
    if (typeof pair.code !== 'string' || !codePattern.test(pair.code)) throw Error('invalid_pair');
    const fragment = new URLSearchParams({ bridge: pair.code, name, agent: settings.agentId, v: '1' });
    url = appUrl + '#' + fragment;
    await audit('mailbox_ready');
    opening = await openConfigured(url, settings, open, signal);
    let after, interval = 3000;
    while (now() < deadline && !signal?.aborted) {
      try {
        const data = await call('/v1/sessions/' + mailbox.sessionId + '/messages' + (after ? '?after=' + after : ''), 'GET', null, mailbox.sessionKey);
        if (!Array.isArray(data.messages) || !/^\d+$/.test(data.nextCursor)) throw Error('invalid_messages');
        for (const message of data.messages) {
          if (now() >= deadline || signal?.aborted) break;
          if (message.verified !== true || typeof message.id !== 'string' || !message.id ||
            typeof message.cursor !== 'string' || !/^\d+$/.test(message.cursor) ||
            !validateResult(message.json, { app, token: pair.code, appUrl })) continue;
          const result = message.json;
          // The gate records only evidence coordinates, never links, names or keys.
          await audit('gate_pass', { status: result.status, messageId: message.id, cursor: message.cursor });
          if (result.status === 'failed') return fallback('failed');
          const { sessionId, name: sessionName, join } = result;
          return { status: 'created', app, sessionId, name: sessionName, join, ...opening };
        }
        after = data.nextCursor;
        interval = 3000;
      } catch (error) {
        if (error.status === 429) interval = Math.min(15000, interval * 2);
      }
      if (now() < deadline && !signal?.aborted) await wait(Math.min(interval, deadline - now()), undefined, { signal });
    }
    await audit('finish', { status: 'timeout' });
    return fallback('timeout');
  } catch {
    await audit('finish', { status: signal?.aborted ? 'failed' : 'timeout' });
    return fallback(signal?.aborted ? 'failed' : 'timeout');
  } finally {
    if (keyFile) fs.rmSync(keyFile, { force: true });
  }
}

function warnUpdate(skill) {
  if (skill.status === 'outdated' || skill.status === 'modified')
    console.error(`Nexus Bridge skill ${skill.status}: ${skill.downloadUrl}`);
}

async function main() {
  const [command, app, name, ...extra] = process.argv.slice(2);
  const settings = config();
  if (command === 'status' && app === undefined) {
    let state = { status: 'idle' };
    try { state = read(path.join(settings.stateDir, 'state.json')); } catch (error) { if (error.code !== 'ENOENT') throw error; }
    const skill = settings.dryRun ? undefined : await check();
    if (skill) warnUpdate(skill);
    console.log(JSON.stringify({ ...state, skill }));
    return;
  }
  if (command !== 'request' || extra.length) throw Error('usage: request <app> <name> | status');
  const controller = new AbortController();
  const stop = () => controller.abort();
  process.once('SIGINT', stop); process.once('SIGTERM', stop);
  try {
    const result = await request(app, name, settings, { signal: controller.signal });
    if (!settings.dryRun) {
      result.skill = await check({ offline: true });
      warnUpdate(result.skill);
    }
    console.log(JSON.stringify(result));
  }
  finally { process.removeListener('SIGINT', stop); process.removeListener('SIGTERM', stop); }
}
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(() => { console.error(JSON.stringify({ ok: false, errorCode: 'bridge_request_failed' })); process.exitCode = 1; });
}
