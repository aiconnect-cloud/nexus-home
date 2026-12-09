#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { randomBytes, randomUUID, createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync, renameSync, existsSync, rmSync, chmodSync, mkdtempSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_MESSAGING_URL, messagingOrigin, HUMAN_ID, REVIEWER_ID, REVIEW_VERSION, reviewerLink, eventKey, eventRole, authorizedEvent, receiptFor, validateReview, validateView, validatePublication, cancelledReviewRound, makeEvent, validateEvent, contentHash, initialState, reduceEvent, validateCommand } from './protocol.mjs';

import { emitHooklog } from './hooklog.mjs';
import { check as checkUpdate } from './update-check.mjs';
import { governance, preflight } from './runtime-config.mjs';

const SCRIPT_DIR = dirname(fileURLToPath(import.meta.url));
const NS = 'agentic-grilling';
const STATE_ROOT = join(process.env.XDG_STATE_HOME || join(homedir(), '.local/state'), NS);
const GOVERNANCE = governance();
const REAL_RUNTIME = GOVERNANCE.runtime;
const GATE = GOVERNANCE.gate;
const DRY = Boolean(process.env.HARNESS_DRY_RUN);
const CID = process.env.HARNESS_CORRELATION_ID || randomUUID();
const BASE_ENV = { ...process.env, HARNESS_CORRELATION_ID: CID };
const hash = value => createHash('sha256').update(value).digest('hex');
let effected = false;
let currentSession = null;

class Failure extends Error {
  constructor(code, message, extra = {}) { super(message); this.code = code; this.extra = extra; }
}
function fail(code, message, extra) { throw new Failure(code, message, extra); }
function objectJSON(text) {
  let value;
  try { value = JSON.parse(text); } catch { fail('INVALID_JSON', 'Expected one JSON object.'); }
  if (!value || typeof value !== 'object' || Array.isArray(value)) fail('INVALID_JSON', 'Expected one JSON object.');
  return value;
}
function run(executable, args, { input, env = BASE_ENV, event = false } = {}) {
  let result;
  try { result = spawnSync(executable, args, { input, env, encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 }); }
  catch { fail('HARNESS_UNAVAILABLE', 'Required governance command is unavailable.'); }
  if (result.error?.code === 'ENOENT') fail('HARNESS_UNAVAILABLE', 'Required governance command is unavailable.');
  let value;
  try { value = objectJSON(result.stdout || ''); } catch {
    fail('HARNESS_INVALID', 'Governance command returned no valid JSON object.');
  }
  if (result.error || result.status !== 0 || (!event && value.ok !== true)) {
    fail(value.errorCode || 'HARNESS_FAILED', 'Governance command did not authorize this transition.');
  }
  return value;
}
function runtime(args) { return run(process.execPath, [join(SCRIPT_DIR, 'strict-runtime.mjs'), '--ns', NS, ...args], { env: { ...BASE_ENV, AG_REAL_RUNTIME: REAL_RUNTIME, AG_RUNTIME_BASH: GOVERNANCE.runtimeBundled ? GOVERNANCE.bash : '' } }); }
function config(key, fallback) { return runtime(['config', 'get', key, '--default', String(fallback)]).value; }
function privateWrite(path, value) {
  mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
  chmodSync(dirname(path), 0o700);
  const temporary = path + '.' + randomUUID();
  writeFileSync(temporary, JSON.stringify(value), { mode: 0o600 });
  renameSync(temporary, path);
}
function sessionPath(id) {
  if (!/^[a-f0-9]{32,64}$/.test(id || '')) fail('INVALID_SESSION', 'Expected a Nexus session identifier.');
  return join(STATE_ROOT, 'sessions', id + '.json');
}
function load(id) {
  const path = sessionPath(id);
  if (!existsSync(path)) fail('SESSION_CREDENTIALS_MISSING', 'No local conductor credentials for this session.');
  return objectJSON(readFileSync(path, 'utf8'));
}
function save(meta) { privateWrite(sessionPath(meta.sessionId), meta); }
const version = meta => meta.protocolVersion || 1;
const eventFor = (meta, kind, data, viewId = null) => makeEvent(kind, data, viewId, version(meta));
const processedKey = (meta, event) => version(meta) === 1 ? event.id : eventKey(event);
function audit(name, data) {
  runtime(['audit', name, '--data', JSON.stringify(data)]);
}
function evidence(name, data) {
  const path = join(STATE_ROOT, 'evidence', CID + '-' + name + '-' + randomUUID() + '.json');
  privateWrite(path, { operation: name, correlationId: CID, ...data });
  const stored = objectJSON(readFileSync(path, 'utf8'));
  if (stored.correlationId !== CID || stored.operation !== name) fail('INVALID_EVIDENCE', 'Evidence verification failed.');
  runtime(['checkpoint', name + ':' + CID + ':' + hash(path).slice(0, 8), '--evidence', path]);
  return path;
}
function emit(operation, status) {
  try { runtime(['emit', 'operation', '--field', 'operation=' + operation, '--field', 'status=' + status]); } catch { /* Observability alone is fail-open. */ }
}
async function request(meta, path, method = 'GET', body, retry = true) {
  const url = new URL(path, meta.server);
  const attempts = retry ? 3 : 1;
  for (let i = 0; i < attempts; i++) {
    let response;
    try {
      if (method !== 'GET') effected = true;
      response = await fetch(url, {
        method,
        headers: { 'Content-Type': 'application/json', 'X-Agent-Id': meta.agentId, 'X-Session-Key': meta.key },
        body: body === undefined ? undefined : JSON.stringify(body),
        redirect: 'error',
        signal: AbortSignal.timeout(meta.requestTimeout * 1000)
      });
    } catch {
      if (i + 1 < attempts) { await new Promise(r => setTimeout(r, 200 * 2 ** i)); continue; }
      fail(method === 'GET' ? 'NETWORK_ERROR' : 'DELIVERY_UNCERTAIN', 'The Nexus response is unavailable; reconcile before advancing.');
    }
    if ((response.status === 429 || response.status >= 500) && i + 1 < attempts) {
      await response.body?.cancel();
      await new Promise(r => setTimeout(r, 300 * 2 ** i)); continue;
    }
    let value;
    try { value = await response.json(); } catch {
      if (response.ok) fail('INVALID_RESPONSE', 'Nexus returned an invalid response.');
      value = {};
    }
    if (response.ok) return value;
    fail(value.error || 'NEXUS_ERROR', 'Nexus rejected the operation (HTTP ' + response.status + ').');
  }
}
function settings(override) {
  let server;
  try { server = messagingOrigin(override ?? String(config('messaging.url', DEFAULT_MESSAGING_URL)), { allowLocalHttp: process.env.AGENTIC_GRILLING_TEST_HTTP === '1' }); }
  catch { fail('INVALID_CONFIG', 'Messaging must be an HTTPS origin without credentials, path, query or fragment.'); }
  const app = String(config('app.url', 'https://grilling.nexusagents.co/'));
  for (const url of [server, app]) {
    let parsed;
    try { parsed = new URL(url); } catch { fail('INVALID_CONFIG', 'Invalid configured URL.'); }
    if (parsed.protocol !== 'https:' && !(process.env.AGENTIC_GRILLING_TEST_HTTP === '1' && ['127.0.0.1', 'localhost'].includes(parsed.hostname))) fail('INVALID_CONFIG', 'URLs must use HTTPS.');
  }
  const values = { server, app, ttl: Number(config('session.ttl', 2592000)), pollSeconds: Number(config('poll.seconds', 5)), requestTimeout: Number(config('request.timeout', 15)), approvalTtl: Number(config('approval.ttl', 3600)) };
  if (!Number.isInteger(values.ttl) || values.ttl < 60 || values.ttl > 2592000 || !Number.isFinite(values.pollSeconds) || values.pollSeconds < 1 || !Number.isFinite(values.requestTimeout) || values.requestTimeout < 1 || !Number.isInteger(values.approvalTtl) || values.approvalTtl < 1) fail('INVALID_CONFIG', 'Invalid timing configuration.');
  return values;
}
async function history(meta, cached) {
  const after = cached?.nextCursor;
  const response = await request(meta, '/v1/sessions/' + meta.sessionId + '/messages' + (after == null ? '' : '?after=' + encodeURIComponent(after)));
  if (!Array.isArray(response.messages)) fail('INVALID_RESPONSE', 'Nexus messages are missing.');
  const messages = [...(cached?.messages || []), ...response.messages];
  const events = [];
  const byId = new Map();
  const ids = new Set();
  let state = initialState();
  for (const message of messages) {
    if (message.agentId === 'system' && /history.*(lost|unavailable)|session restored/i.test(message.text || '')) fail('HISTORY_INCOMPLETE', 'Nexus reports that session history was lost.');
    if (!message.verified || !message.json) continue;
    const event = message.json;
    try { validateEvent(event); } catch { continue; }
    if (event.version !== version(meta) || !authorizedEvent(event, message.agentId, meta.agentId)) continue;
    if (ids.has(eventKey(event))) continue;
    ids.add(eventKey(event));
    events.push(event); if (event.kind === 'view') byId.set(event.id, event);
    try { state = reduceEvent(state, event); } catch { state.incomplete = true; }
  }
  if ((meta.viewId && !byId.has(meta.viewId)) || state.incomplete) fail('HISTORY_INCOMPLETE', 'Required session history is no longer available.');
  return { events, byId, state, messages, nextCursor: response.nextCursor ?? after };
}
async function send(meta, event) {
  validateEvent(event);
  const result = await request(meta, '/v1/sessions/' + meta.sessionId + '/messages', 'POST', { json: event });
  effected = true;
  if (!result.id || result.cursor === undefined) fail('DELIVERY_UNCERTAIN', 'Nexus did not provide a delivery receipt.');
  return { messageId: result.id, cursor: String(result.cursor), eventId: event.id, payloadHash: hash(JSON.stringify(event)) };
}
function gate(args, input) {
  const marker = join(STATE_ROOT, 'gate-checks', CID + '.failure');
  mkdirSync(dirname(marker), { recursive: true, mode: 0o700 });
  const temporary = mkdtempSync(join(dirname(marker), 'runtime-'));
  const strict = join(temporary, 'runtime');
  const quote = value => "'" + value.replaceAll("'", "'\"'\"'") + "'";
  writeFileSync(strict, '#!/bin/sh\nexec ' + quote(process.execPath) + ' ' + quote(join(SCRIPT_DIR, 'strict-runtime.mjs')) + ' "$@"\n', { mode: 0o700 });
  const env = { ...BASE_ENV, HARNESS_RUNTIME_BIN: strict, AG_REAL_RUNTIME: REAL_RUNTIME, AG_RUNTIME_BASH: GOVERNANCE.runtimeBundled ? GOVERNANCE.bash : '', AG_RUNTIME_FAILURE_FILE: marker, HARNESS_NS: NS, APPROVAL_APPROVERS: HUMAN_ID };
  rmSync(marker, { force: true });
  try {
    const output = run(GOVERNANCE.gateBundled ? GOVERNANCE.bash : GATE, GOVERNANCE.gateBundled ? [GATE, ...args] : args, { input, env, event: args[0] === 'request' });
    if (existsSync(marker)) fail('HARNESS_FAILED', 'The approval gate could not record its governance evidence.');
    return output;
  } finally { rmSync(temporary, { recursive: true, force: true }); }
}
async function finalCandidate(meta, view) {
  view = { ...view, contentHash: await contentHash(view.markdown) };
  validatePublication(view, version(meta));
  const manifest = evidence('final_candidate', { contentHash: view.contentHash, completion: view.completion });
  const approval = gate(['request', '--action', 'confirm_interview_summary', '--evidence', manifest, '--ttl', String(meta.approvalTtl), '--correlation-id', CID]);
  view.approval = { requestId: approval.requestId, evidenceHash: approval.data.evidenceHash, expiresAt: approval.expiresAt };
  return view;
}
async function reconcilePublication(meta, remote) {
  if (!meta.pending) return false;
  const prior = remote.byId.get(meta.pending.eventId);
  if (!prior) return false;
  if (hash(JSON.stringify(prior)) !== meta.pending.eventHash) fail('RECONCILIATION_REQUIRED', 'The remote publication differs from the pending operation.');
  evidence('publish_reconciled', { eventId: prior.id, payloadHash: meta.pending.eventHash });
  audit('publish_reconciled', { eventId: prior.id, payloadHash: meta.pending.eventHash });
  meta.viewId = prior.id; meta.phase = prior.data.type; meta.pending = null; save(meta);
  if (prior.data.type === 'summary') await emitHooklog(meta, 'summary-published');
  return prior;
}
async function publish(meta, supplied, { internal = false, eventId } = {}) {
  if (!supplied || !['round', 'summary', 'paused', ...(internal ? ['reviewing'] : [])].includes(supplied.type)) fail('INVALID_VIEW', 'Only round, summary, or paused views may be published.');
  const inputHash = hash(JSON.stringify(supplied));
  if (meta.pending) {
    const remote = await history(meta);
    const sameInput = meta.pending.inputHash === inputHash;
    const prior = await reconcilePublication(meta, remote);
    if (prior) {
      if (sameInput) return { ok: true, sessionId: meta.sessionId, eventId: prior.id, viewId: prior.id, type: prior.data.type, reconciled: true };
    } else if (!sameInput) fail('RECONCILIATION_REQUIRED', 'The uncertain event is not visible in Nexus. Retry the identical input; if unavailable, start a new interview rather than assume non-delivery.');
  }
  const current = await history(meta);
  if (!internal && current.state.pendingReviewId) fail('RECONCILIATION_REQUIRED', 'An acknowledged review needs its lock view. Run wait before publishing.');
  if (!internal && current.state.view?.type === 'reviewing') {
    if (!current.state.reviewResult || supplied.type !== 'round' || supplied.reviewResolution?.reviewId !== current.state.view.reviewId || supplied.reviewResolution?.status !== 'resolved') fail('REVIEW_IN_PROGRESS', 'Wait for the review result, then publish a round with its reviewResolution.');
  } else if (!internal && supplied.reviewResolution !== undefined) fail('INVALID_RESOLUTION', 'A resolution must close the current review.');
  validatePublication(supplied, version(meta));
  let view = supplied;
  if (view.type === 'summary' && meta.pending?.approval) view = { ...view, contentHash: meta.pending.contentHash, approval: meta.pending.approval };
  else if (view.type === 'summary') {
    if (typeof view.markdown !== 'string' || !view.markdown.trim()) fail('INVALID_VIEW', 'A summary needs Markdown content.');
    view = await finalCandidate(meta, view);
  }
  validateView(view, version(meta));
  const fingerprint = hash(JSON.stringify(view));
  const event = eventFor(meta, 'view', view);
  event.previousViewId = meta.viewId || null;
  if (meta.pending) event.id = meta.pending.eventId;
  else if (eventId) event.id = eventId;
  validateEvent(event);
  if (view.type === 'summary') validateEvent({ ...event, id: 'completed:' + 'x'.repeat(128), previousViewId: event.id, data: { ...view, type: 'completed', confirmed: true } });
  meta.pending = { eventId: event.id, inputHash, eventHash: hash(JSON.stringify(event)), payloadHash: fingerprint, kind: 'view', ...(internal ? { internal: true } : {}), ...(view.approval ? { approval: view.approval, contentHash: view.contentHash } : {}) };
  save(meta);
  audit('publish_requested', { eventId: event.id, type: view.type, payloadHash: fingerprint });
  const receipt = await send(meta, event);
  evidence('publish', receipt);
  audit('publish_completed', receipt);
  meta.viewId = event.id; meta.phase = view.type; meta.pending = null;
  save(meta); emit('publish', 'ok');
  if (view.type === 'summary') await emitHooklog(meta, 'summary-published');
  return { ok: true, sessionId: meta.sessionId, eventId: event.id, viewId: event.id, type: view.type };
}
function approvalRecorded(view, command) {
  const checkpoint = runtime(['status']).state?.checkpoints?.['approval:' + view.approval?.requestId];
  if (!checkpoint?.evidence?.[0]) return false;
  let decision;
  try { decision = objectJSON(readFileSync(checkpoint.evidence[0], 'utf8')); }
  catch { fail('RECONCILIATION_REQUIRED', 'The recorded approval evidence is unavailable.'); }
  if (decision.type !== 'aiconnect.approval.granted' || decision.requestId !== view.approval.requestId || decision.data?.evidenceHash !== view.approval.evidenceHash || decision.data?.approver !== HUMAN_ID) fail('RECONCILIATION_REQUIRED', 'The recorded approval does not match the candidate.');
  if (command && decision.data.commandId && (decision.data.commandId !== command.id || decision.data.viewId !== command.viewId || decision.data.contentHash !== view.contentHash)) fail('RECONCILIATION_REQUIRED', 'The recorded approval belongs to another confirmation.');
  return true;
}

async function processCommand(meta, command, state, events) {
  let accepted = true;
  let reason, followup, recorded = false;
  const candidate = state.view;
  if (command.data.action === 'confirm_summary' && candidate?.type === 'summary' && command.viewId === state.viewId && command.data.contentHash === candidate.contentHash && command.data.requestId === candidate.approval?.requestId && command.data.evidenceHash === candidate.approval?.evidenceHash) recorded = approvalRecorded(candidate, command);
  try {
    validateCommand(command, state.view, state.viewId, { allowRecordedApproval: recorded });
    if (events.some(e => e.kind === 'receipt' && (e.data.targetRole || 'human') === 'human' && e.viewId === command.viewId && e.data.accepted && e.data.commandId !== command.id)) fail('STALE_VIEW', 'Another command has already been accepted for this view.');
    if (command.data.action === 'cancel_review') {
      if (state.reviewResult) fail('REVIEW_CLOSED', 'The result has arrived; the owner is preparing the next round.');
      validatePublication(cancellationRound(command, events), version(meta));
    }
    if (['confirm_summary', 'pause'].includes(command.data.action)) {
      const type = command.data.action === 'pause' ? 'paused' : 'completed';
      followup = { ...eventFor(meta, 'view', type === 'paused' ? { type, title: state.view.title || 'Interview paused' } : { ...state.view, type, confirmed: true }), id: type + ':' + command.id, previousViewId: state.viewId };
      validateEvent(followup);
    }
    if (command.data.action === 'revise') {
      const visited = new Set();
      let targetId = command.data.submissionId;
      let original;
      while (targetId) {
        if (visited.has(targetId)) fail('INVALID_SUBMISSION', 'The correction chain contains a cycle.');
        visited.add(targetId);
        original = events.find(e => e.kind === 'command' && e.id === targetId && ['submit', 'revise'].includes(e.data.action) && receiptFor(events, e)?.data.accepted);
        if (!original) fail('INVALID_SUBMISSION', 'The referenced submission was not accepted.');
        if (original.data.action === 'submit') break;
        targetId = original.data.submissionId;
      }
      const originalView = events.find(e => e.kind === 'view' && e.id === original.viewId);
      if (!originalView) fail('HISTORY_INCOMPLETE', 'The original round is unavailable.');
      validateCommand({ ...command, viewId: originalView.id, data: { action: 'submit', answers: command.data.answers } }, originalView.data, originalView.id);
    }
  } catch (error) { accepted = false; reason = error.code || 'INVALID_COMMAND'; }
  audit('command_received', { eventId: command.id, action: command.data.action, payloadHash: hash(JSON.stringify(command)) });
  if (accepted && command.data.action === 'confirm_summary') {
    const candidate = state.view;
    if (candidate.type !== 'summary' || command.data.contentHash !== candidate.contentHash || command.data.requestId !== candidate.approval.requestId || command.data.evidenceHash !== candidate.approval.evidenceHash) { accepted = false; reason = 'APPROVAL_MISMATCH'; }
    else {
      try {
        if (!recorded) {
          effected = true;
          gate(['decide', '--request-id', candidate.approval.requestId, '--approvers', HUMAN_ID], JSON.stringify({ type: 'aiconnect.approval.granted', requestId: candidate.approval.requestId, data: { approver: HUMAN_ID, evidenceHash: candidate.approval.evidenceHash, commandId: command.id, viewId: command.viewId, contentHash: candidate.contentHash } }));
        }
      } catch (error) {
        if (['APPROVAL_TIMEOUT', 'APPROVAL_DENIED', 'APPROVAL_EVIDENCE_MISMATCH', 'APPROVER_UNAUTHORIZED', 'DECISION_INVALID'].includes(error.code)) { accepted = false; reason = error.code; }
        else throw error;
      }
    }
  }
  if (reason) reason = reason.toLowerCase();
  const receipt = eventFor(meta, 'receipt', { commandId: command.id, accepted, ...(reason ? { reason } : {}), action: command.data.action }, command.viewId);
  receipt.id = 'receipt:' + command.id;
  const delivered = await send(meta, receipt);
  evidence('command', { ...delivered, commandId: command.id, accepted, action: command.data.action });
  if (accepted && command.data.action === 'confirm_summary') {
    const deliveredFinal = await send(meta, followup);
    evidence('completed', deliveredFinal);
    meta.viewId = followup.id; meta.phase = 'completed';
  } else if (accepted && command.data.action === 'pause') {
    const deliveredPause = await send(meta, followup);
    evidence('paused', deliveredPause);
    meta.viewId = followup.id; meta.phase = 'paused';
  } else if (accepted && command.data.action === 'cancel_review') await finishCancellation(meta, command, events);
  else if (accepted) meta.phase = 'awaiting_agent';
  meta.processed = [...new Set([...(meta.processed || []), processedKey(meta, command)])];
  audit('command_processed', { eventId: command.id, accepted, action: command.data.action });
  save(meta);
  emit('wait', accepted ? 'ok' : 'rejected');
  return accepted && command.data.action === 'cancel_review' ? { ok: true, status: 'review_cancelled', reviewId: command.data.reviewId } : commandResult(command, accepted, reason);
}
function commandResult(command, accepted, reason, reconciled = false) {
  return { ok: true, status: accepted ? 'received' : 'rejected', accepted, ...(reason ? { reason: reason.toLowerCase() } : {}), ...(reconciled ? { reconciled: true } : {}), ...(accepted ? { command } : { commandId: command.id, action: command.data.action }) };
}
async function recoverCommand(meta, command, receipt, state, events) {
  // A receipt is durable in Nexus before a following view. Rebuild that missing
  // view from the original event after a process interruption, never from disk text.
  if (receipt.accepted && ['confirm_summary', 'pause'].includes(command.data.action)) {
    const kind = command.data.action === 'confirm_summary' ? 'completed' : 'paused';
    const eventId = kind + ':' + command.id;
    let following = events.find(e => e.id === eventId && e.kind === 'view');
    if (!following) {
      const original = events.find(e => e.id === command.viewId && e.kind === 'view');
      if (!original) fail('HISTORY_INCOMPLETE', 'The original view required for recovery is unavailable.');
      if (kind === 'completed') {
        if (!approvalRecorded(original.data, command)) fail('RECONCILIATION_REQUIRED', 'The summary approval has no governance checkpoint.');
      }
      following = eventFor(meta, 'view', kind === 'completed' ? { ...original.data, type: 'completed', confirmed: true } : { type: 'paused', title: original.data.title || 'Interview paused' });
      following.id = eventId;
      following.previousViewId = command.viewId;
      const sent = await send(meta, following);
      evidence('followup_reconciled', sent);
    }
    meta.phase = kind; meta.viewId = following.id;
  } else if (receipt.accepted && command.data.action === 'cancel_review') await finishCancellation(meta, command, events);
  else if (receipt.accepted && command.viewId === state.viewId) meta.phase = 'awaiting_agent';
  evidence('command_reconciled', { commandId: command.id, accepted: receipt.accepted, action: command.data.action });
  audit('command_reconciled', { commandId: command.id, accepted: receipt.accepted, action: command.data.action });
  meta.processed = [...new Set([...(meta.processed || []), processedKey(meta, command)])]; save(meta);
  return receipt.accepted && command.data.action === 'cancel_review' ? { ok: true, status: 'review_cancelled', reviewId: command.data.reviewId, reconciled: true } : commandResult(command, receipt.accepted, receipt.reason, true);
}

function cancellationRound(command, events) {
  const locked = events.find(e => e.kind === 'view' && e.id === command.viewId);
  const source = events.find(e => e.kind === 'view' && e.id === locked?.data.sourceViewId);
  if (!source || source.data.type !== 'round') fail('HISTORY_INCOMPLETE', 'The original round required for cancellation is unavailable.');
  return cancelledReviewRound(source.data, command.data.reviewId);
}
async function finishCancellation(meta, command, events) {
  const id = 'cancelled:' + command.id;
  if (events.some(e => e.kind === 'view' && e.id === id)) return;
  await publish(meta, cancellationRound(command, events), { internal: true, eventId: id });
}
async function finishReviewStart(meta, command, receipt, events) {
  const id = 'reviewing:' + command.id;
  if (events.some(e => e.kind === 'view' && e.id === id)) return;
  const source = events.find(e => e.kind === 'view' && e.id === command.viewId);
  if (!source || source.data.type !== 'round') fail('HISTORY_INCOMPLETE', 'The round required for review is unavailable.');
  await publish(meta, { type: 'reviewing', title: source.data.title, reviewId: command.id, sourceViewId: command.viewId, historyThroughCursor: receipt.historyThroughCursor }, { internal: true, eventId: id });
}
async function processReview(meta, command, remote, existing) {
  let receipt = existing?.data;
  if (!receipt) {
    let accepted = true, reason;
    try { validateReview(command, remote.state); }
    catch (error) { accepted = false; reason = error.code || 'invalid_review'; }
    receipt = { commandId: command.id, targetRole: 'reviewer', accepted, action: command.kind, ...(reason ? { reason } : {}), ...(accepted && command.kind === 'review_request' ? { historyThroughCursor: String(remote.nextCursor) } : {}) };
    // Validate the acknowledgement before sending any effect.
    if (accepted && command.kind === 'review_request') validatePublication({ type: 'reviewing', title: remote.state.view.title, reviewId: command.id, sourceViewId: command.viewId, historyThroughCursor: receipt.historyThroughCursor }, REVIEW_VERSION);
    audit('review_received', { eventId: command.id, kind: command.kind, payloadHash: hash(JSON.stringify(command)) });
    const ack = eventFor(meta, 'receipt', receipt, command.viewId);
    ack.id = 'receipt:reviewer:' + command.id;
    const sent = await send(meta, ack);
    evidence('review_receipt', { ...sent, accepted, kind: command.kind });
  } else {
    evidence('review_reconciled', { eventId: command.id, accepted: receipt.accepted, kind: command.kind });
  }
  if (receipt.accepted && command.kind === 'review_request') await finishReviewStart(meta, command, receipt, remote.events);
  if (receipt.accepted && command.kind === 'review_result') meta.phase = 'awaiting_review_resolution';
  audit('review_processed', { eventId: command.id, accepted: receipt.accepted, kind: command.kind });
  meta.processed = [...new Set([...(meta.processed || []), processedKey(meta, command)])]; save(meta);
  if (!receipt.accepted) return { ok: true, status: 'rejected', accepted: false, eventId: command.id, kind: command.kind, reason: receipt.reason };
  return command.kind === 'review_request'
    ? { ok: true, status: 'review_started', reviewId: command.id, viewId: 'reviewing:' + command.id }
    : { ok: true, status: 'review_received', review: { ...command.data, viewId: command.viewId, eventId: command.id } };
}

async function wait(meta, timeout) {
  const deadline = Date.now() + timeout * 1000;
  let cached;
  do {
    const found = await (async () => {
      meta = load(meta.sessionId);
      cached = await history(meta, cached);
      await reconcilePublication(meta, cached);
      if (meta.pending && !meta.pending.internal) return { ok: true, status: 'retry_required', sessionId: meta.sessionId, eventId: meta.pending.eventId };
      const { events, state } = cached;
      const processed = new Set(meta.processed || []);
      for (const event of events) {
        if (!['command', 'review_request', 'review_result'].includes(event.kind) || processed.has(processedKey(meta, event))) continue;
        const receipt = receiptFor(events, event);
        if (eventRole(event) === 'reviewer') return await processReview(meta, event, cached, receipt);
        if (receipt) return await recoverCommand(meta, event, receipt.data, state, events);
        return await processCommand(meta, event, state, events);
      }
      if (state.view?.type === 'completed') return { ok: true, status: 'completed', sessionId: meta.sessionId };
      if (Date.now() - (meta.renewedAt || 0) > 600000) {
        audit('renew_requested', { phase: meta.phase });
        await request(meta, '/v1/sessions/' + meta.sessionId + '/renew', 'POST', {});
        effected = true;
        evidence('renew', { phase: meta.phase });
        meta.renewedAt = Date.now(); save(meta);
      }
      return null;
    })();
    if (found) return found;
    if (Date.now() < deadline) await new Promise(r => setTimeout(r, Math.min(meta.pollSeconds * 1000, deadline - Date.now())));
  } while (Date.now() < deadline);
  return { ok: true, status: 'pending', sessionId: meta.sessionId };
}
function sessionLink(meta) {
  const url = new URL(meta.app);
  url.hash = new URLSearchParams({ sessionId: meta.sessionId, ...(meta.humanProof ? { k: meta.humanProof } : {}), ...(meta.reviewerProof ? { rk: meta.reviewerProof } : {}), ...(meta.server !== DEFAULT_MESSAGING_URL ? { messagingUrl: meta.server } : {}) }).toString();
  return String(url);
}
function lockedRun(id, args, view) {
  const result = spawnSync(process.env.AGENTIC_GRILLING_PYTHON_BIN || 'python3', [join(SCRIPT_DIR, 'with-lock.py'), join(STATE_ROOT, 'mutexes', id + '.lock'), 'SESSION_BUSY', process.execPath, fileURLToPath(import.meta.url), ...args], { input: view === undefined ? '' : JSON.stringify(view), env: { ...BASE_ENV, AG_SESSION_LOCK_HELD: '1' }, encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
  if (result.stderr) process.stderr.write(result.stderr);
  if (result.error) fail('LOCK_RUNTIME_UNAVAILABLE', 'Python 3 is required for operating-system file locks.');
  let value;
  try { value = objectJSON(result.stdout || ''); } catch { fail('DELIVERY_UNCERTAIN', 'The locked operation stopped without a result. Inspect status before retrying.', { uncertain: true, sessionId: id }); }
  if (result.status !== 0) process.exitCode = 1;
  return value;
}
async function main() {
  const [operation = 'help', ...args] = process.argv.slice(2);
  let id, messagingUrl; let timeout = 60;
  while (args.length) {
    const flag = args.shift();
    if (flag === '--session' && args.length) id = args.shift();
    else if (flag === '--messaging-url' && args.length) messagingUrl = args.shift();
    else if (flag === '--timeout' && args.length) timeout = Number(args.shift());
    else fail('USAGE', 'Unknown argument or missing value.');
  }
  if (operation === 'help' || operation === '--help') return { ok: true, usage: 'preflight|start|publish|wait|status [--session ID] [--timeout SECONDS]; start accepts --messaging-url HTTPS_ORIGIN; start/publish read one JSON view from stdin' };
  if (!['preflight', 'start', 'publish', 'wait', 'status'].includes(operation)) fail('USAGE', 'Unknown command.');
  if (messagingUrl !== undefined && !['start', 'preflight'].includes(operation)) fail('USAGE', 'Only start and preflight accept --messaging-url.');
  if (messagingUrl !== undefined) { try { messagingUrl = messagingOrigin(messagingUrl, { allowLocalHttp: process.env.AGENTIC_GRILLING_TEST_HTTP === '1' }); } catch { fail('INVALID_CONFIG', 'Invalid Messaging origin.'); } }
  if (operation === 'preflight') { const result = preflight(); if (!result.ok) process.exitCode = 1; return result; }
  if (operation !== 'start' && !id) fail('USAGE', '--session is required.');
  if (!Number.isFinite(timeout) || timeout < 0 || timeout > 3600) fail('USAGE', 'Timeout must be between 0 and 3600 seconds.');
  const view = ['start', 'publish'].includes(operation) ? objectJSON(readFileSync(0, 'utf8')) : undefined;
  if (view) validatePublication(view);
  if (operation === 'start' && view.type !== 'round') fail('INVALID_VIEW', 'Start requires the first round.');
  if (operation === 'publish' && !['round', 'summary', 'paused'].includes(view.type)) fail('INVALID_VIEW', 'Only round, summary, or paused views may be published.');
  if (id) sessionPath(id);
  if (DRY) return { ok: true, dryRun: true, operation, sessionId: id || null, ...(view ? { viewType: view.type, payloadHash: hash(JSON.stringify(view)) } : {}) };
  const readiness = preflight();
  if (!readiness.ok) { process.exitCode = 1; return readiness; }
  if (operation !== 'start' && operation !== 'status' && !process.env.AG_SESSION_LOCK_HELD) return lockedRun(id, [operation, ...process.argv.slice(3)], view);
  const configured = operation === 'start' ? settings(messagingUrl) : null;
  if (operation === 'start') {
    if (view.type !== 'round') fail('INVALID_VIEW', 'Start requires the first round.');
    audit('start_requested', { payloadHash: hash(JSON.stringify(view)) });
    const protocolVersion = view.contextMarkdown === undefined ? 1 : REVIEW_VERSION;
    const meta = { ...configured, protocolVersion, agentId: 'grilling-agent-' + randomBytes(8).toString('hex'), key: randomBytes(32).toString('hex'), humanProof: randomBytes(32).toString('hex'), ...(protocolVersion === REVIEW_VERSION ? { reviewerProof: randomBytes(32).toString('hex') } : {}), viewId: null, processed: [], phase: 'created', renewedAt: Date.now() };
    const created = await request(meta, '/v1/sessions', 'PUT', { ttl: meta.ttl, maxAgents: protocolVersion === REVIEW_VERSION ? 3 : 2, verifiedOnly: true, greeting: 'Agentic Grilling: open the app link supplied by your agent.' }, false);
    effected = true;
    if (!created.sessionId || created.verifiedOnly !== true || created.ttl !== meta.ttl) fail('SESSION_POLICY_MISMATCH', 'Nexus did not confirm the requested session policy.');
    if (existsSync(sessionPath(created.sessionId))) fail('SESSION_ID_COLLISION', 'This session ID already exists locally; existing credentials were preserved.');
    meta.sessionId = created.sessionId; currentSession = meta.sessionId; save(meta);
    await emitHooklog(meta, 'session-created');
    const joined = await request({ ...meta, agentId: HUMAN_ID, key: meta.humanProof }, '/v1/sessions/' + meta.sessionId + '/join', 'POST');
    if (joined.verifiedOnly !== true) fail('SESSION_POLICY_MISMATCH', 'Nexus did not confirm verified respondent membership.');
    if (meta.reviewerProof) {
      const reviewer = await request({ ...meta, agentId: REVIEWER_ID, key: meta.reviewerProof }, '/v1/sessions/' + meta.sessionId + '/join', 'POST');
      if (reviewer.verifiedOnly !== true || created.maxAgents !== 3) fail('SESSION_POLICY_MISMATCH', 'Nexus did not confirm the third verified participant.');
    }
    evidence('start', { sessionRef: hash(meta.sessionId), ttl: created.ttl });
    const result = lockedRun(meta.sessionId, ['publish', '--session', meta.sessionId], view);
    return { ...result, link: sessionLink(meta), ...(meta.reviewerProof ? { reviewerLink: reviewerLink(meta.app, meta.sessionId, meta.reviewerProof, meta.server) } : {}) };
  }
  const meta = load(id); currentSession = id;
  if (operation === 'status') return { ok: true, sessionId: id, phase: meta.phase, viewId: meta.viewId, protocolVersion: version(meta), pending: Boolean(meta.pending), link: sessionLink(meta), ...(meta.reviewerProof ? { reviewerLink: reviewerLink(meta.app, id, meta.reviewerProof, meta.server) } : {}), scoreboard: runtime(['status']).state };
  if (operation === 'publish') { const remote = await history(meta); if (remote.state.view?.type === 'completed' || meta.phase === 'completed') fail('ALREADY_COMPLETED', 'A completed interview cannot be reopened.'); return publish(meta, view); }
  return wait(meta, timeout);
}
main().then(async result => {
  if (result.ok && !DRY && !process.env.AG_SESSION_LOCK_HELD && ['start', 'wait', 'status'].includes(process.argv[2])) {
    result.skill = await checkUpdate();
    if (['outdated', 'modified'].includes(result.skill.status)) {
      process.stderr.write(`Agentic Grilling skill ${result.skill.version} is ${result.skill.status} (published: ${result.skill.latest}). Tell your human; never install automatically. Download: ${result.skill.downloadUrl}\n`);
    }
  }
  process.stdout.write(JSON.stringify(result) + '\n');
}).catch(error => {
  process.stdout.write(JSON.stringify({ ok: false, errorCode: error.code || 'OPERATION_FAILED', message: error instanceof Failure ? error.message : 'The operation could not be completed.', ...(effected ? { uncertain: true, remediation: 'Inspect the session and local evidence before retrying.' } : {}), ...(currentSession ? { sessionId: currentSession } : {}), ...(error.extra || {}) }) + '\n');
  process.exitCode = 1;
});
