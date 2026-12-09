export const DEFAULT_MESSAGING_URL = 'https://messaging.nexusagents.co';
export function messagingOrigin(value, { allowLocalHttp = false } = {}) {
  let url;
  if (typeof value !== 'string' || !/^[a-z][a-z\d+.-]*:\/\/[^/\\?#\s]+\/?$/i.test(value)) throw new Error('Invalid Messaging origin.');
  try { url = new URL(value); } catch { throw new Error('Invalid Messaging origin.'); }
  const localHttp = allowLocalHttp && url.protocol === 'http:' && ['127.0.0.1', 'localhost'].includes(url.hostname);
  if ((url.protocol !== 'https:' && !localHttp) || url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw new Error('Messaging must be an HTTPS origin without credentials, path, query or fragment.');
  return url.origin;
}
// Shared, side-effect-free protocol used by the CLI and the browser.
export const PROTOCOL = 'agentic-grilling';
export const VERSION = 1;
export const REVIEW_VERSION = 2;
export const HUMAN_ID = 'agentic-grilling-human';
export const REVIEWER_ID = 'agentic-grilling-reviewer';
export function reviewerLink(appUrl, sessionId, proof, server = DEFAULT_MESSAGING_URL) {
  if (!/^[a-f0-9]{32,64}$/.test(sessionId || '') || !/^[a-f0-9]{64}$/.test(proof || '')) throw new Error('Incomplete reviewer invitation.');
  server = messagingOrigin(server, { allowLocalHttp: true });
  const url = new URL(appUrl);
  const locale = url.searchParams.get('_locale');
  url.pathname = url.pathname.replace(/\/?$/, '/') + 'review/' + sessionId;
  url.search = '';
  if (['en_us', 'pt_br'].includes(locale)) url.searchParams.set('_locale', locale);
  url.hash = new URLSearchParams({ k: proof, ...(server !== DEFAULT_MESSAGING_URL ? { messagingUrl: server } : {}) }).toString();
  return url.href;
}
export const OTHER_OPTION = '__other__';
const actions = new Set(['submit', 'revise', 'pause', 'resume', 'request_summary', 'confirm_summary', 'request_changes', 'refresh_summary', 'cancel_review']);
export class ProtocolError extends Error {
  constructor(code, message) { super(message); this.name = 'ProtocolError'; this.code = code; }
}
function requireValue(condition, code, message) { if (!condition) throw new ProtocolError(code, message); }
function object(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }
function text(value) { return typeof value === 'string' && value.trim().length > 0; }
function identifier(value) { return text(value) && value.length <= 160 && /^[A-Za-z0-9_.:-]+$/.test(value) && !['__proto__', 'constructor', 'prototype'].includes(value); }
export function validateView(view, version = view?.contextMarkdown !== undefined || view?.type === 'reviewing' ? REVIEW_VERSION : VERSION) {
  requireValue(object(view), 'invalid_view', 'A view must be an object.');
  requireValue(['round', 'summary', 'paused', 'completed', ...(version === REVIEW_VERSION ? ['reviewing'] : [])].includes(view.type), 'invalid_view', 'Unknown view type.');
  if (version === VERSION) requireValue(view.contextMarkdown === undefined && view.reviewResolution === undefined, 'unsupported_protocol', 'Review context requires protocol v2.');
  if (version === REVIEW_VERSION && view.type === 'round') requireValue(text(view.contextMarkdown), 'invalid_context', 'A reviewable round needs contextMarkdown.');
  if (view.reviewResolution !== undefined) requireValue(object(view.reviewResolution) && identifier(view.reviewResolution.reviewId) && ['resolved', 'cancelled'].includes(view.reviewResolution.status) && text(view.reviewResolution.markdown), 'invalid_resolution', 'A resolution needs reviewId, status and Markdown.');
  if (view.type === 'reviewing') requireValue(text(view.title) && identifier(view.reviewId) && identifier(view.sourceViewId) && typeof view.historyThroughCursor === 'string' && /^\d+$/.test(view.historyThroughCursor), 'invalid_review', 'A review needs its source round and history cursor.');
  if (view.type === 'round') {
    requireValue(text(view.title) && Array.isArray(view.questions) && view.questions.length > 0, 'invalid_round', 'A round needs a title and questions.');
    const ids = new Set();
    for (const q of view.questions) {
      requireValue(object(q) && identifier(q.id) && !ids.has(q.id) && text(q.title) && text(q.text), 'invalid_question', 'Questions need unique IDs, titles and text.');
      ids.add(q.id);
      requireValue(Array.isArray(q.options) && q.options.length > 0, 'invalid_options', 'Provide explicit answer options.');
      const options = new Set();
      for (const option of q.options) {
        requireValue(object(option) && identifier(option.id) && option.id !== OTHER_OPTION && !options.has(option.id) && text(option.label), 'invalid_options', 'Options need unique IDs and labels.');
        options.add(option.id);
      }
      requireValue(object(q.recommendation) && options.has(q.recommendation.optionId) && text(q.recommendation.reason), 'invalid_recommendation', 'Each question needs a recommended option and a reason.');
    }
  }
  if (view.type === 'summary') {
    requireValue(text(view.title) && text(view.markdown) && ['full', 'partial'].includes(view.completion), 'invalid_summary', 'A summary needs title, Markdown and full/partial completion.');
    if (view.contentHash !== undefined) requireValue(/^[a-f0-9]{64}$/.test(view.contentHash), 'invalid_hash', 'Invalid content hash.');
  }
  return view;
}
export function makeEvent(kind, data, viewId = null, version = VERSION) {
  return validateEvent({ protocol: PROTOCOL, version, id: crypto.randomUUID(), kind, viewId, data });
}
export function validateEvent(event) {
  requireValue(object(event) && event.protocol === PROTOCOL && [VERSION, REVIEW_VERSION].includes(event.version), 'unsupported_protocol', 'Unsupported protocol or version.');
  requireValue(identifier(event.id) && ['view', 'command', 'receipt', ...(event.version === REVIEW_VERSION ? ['review_request', 'review_result'] : [])].includes(event.kind) && object(event.data), 'invalid_event', 'Invalid event envelope.');
  requireValue(event.viewId == null || identifier(event.viewId), 'invalid_event', 'Invalid view reference.');
  if (event.kind === 'view') validateView(event.data, event.version);
  if (['command', 'review_request', 'review_result'].includes(event.kind)) requireValue(event.id.length <= 128 && !/^(receipt|paused|completed|reviewing|cancelled):/.test(event.id) && identifier(event.viewId), 'invalid_command', 'A command needs an ID of at most 128 characters and a view reference.');
  if (event.kind === 'command') requireValue(actions.has(event.data.action) && (event.data.action !== 'cancel_review' || event.version === REVIEW_VERSION), 'invalid_command', 'Unknown command action.');
  if (event.kind === 'receipt') requireValue(identifier(event.data.commandId) && typeof event.data.accepted === 'boolean', 'invalid_receipt', 'A receipt needs a command ID and an acceptance flag.');
  if (event.kind === 'receipt' && event.data.targetRole !== undefined) requireValue(event.version === REVIEW_VERSION && ['human', 'reviewer'].includes(event.data.targetRole), 'invalid_receipt', 'Invalid receipt role.');
  if (event.kind === 'review_result') requireValue(identifier(event.data.reviewId) && ['no_changes', 'critique'].includes(event.data.outcome) && typeof event.data.markdown === 'string' && (event.data.outcome !== 'critique' || text(event.data.markdown)), 'invalid_review', 'A result needs reviewId, outcome and Markdown.');
  requireValue(new TextEncoder().encode(JSON.stringify(event)).length <= 60000, 'payload_too_large', 'Compact the content while preserving the decision frontier (60 KB maximum).');
  return event;
}
export function cancelledReviewRound(view, reviewId) {
  return { ...view, reviewResolution: { reviewId, status: 'cancelled', markdown: 'Review cancelled by the respondent. No critique was applied.' } };
}
export function validatePublication(view, version = view?.contextMarkdown !== undefined || view?.type === 'reviewing' ? REVIEW_VERSION : VERSION) {
  validateView(view, version);
  const data = view.type === 'summary' ? { ...view, type: 'completed', confirmed: true, contentHash: 'a'.repeat(64), approval: { requestId: 'x'.repeat(160), evidenceHash: 'sha256:' + 'a'.repeat(64), expiresAt: '2000-01-01T00:00:00.000Z' } } : view;
  const envelope = { protocol: PROTOCOL, version, kind: 'view', id: 'completed:' + 'x'.repeat(128), viewId: null, previousViewId: 'x'.repeat(160), data };
  validateEvent(envelope);
  if (version === REVIEW_VERSION && view.type === 'round') {
    // Every admitted round must also fit when cancellation restores it.
    validateEvent({ ...envelope, id: 'cancelled:' + 'x'.repeat(128), data: cancelledReviewRound(view, 'x'.repeat(128)) });
  }
  return view;
}
export function validateCommand(event, view, viewId, { allowRecordedApproval = false } = {}) {
  validateEvent(event);
  requireValue(event.kind === 'command' && event.viewId === viewId, 'stale_view', 'This view has been replaced. Refresh before submitting.');
  const d = event.data;
  if (view?.type === 'reviewing') requireValue(d.action === 'cancel_review' && d.reviewId === view.reviewId, 'review_in_progress', 'The round is locked for review.');
  if (d.action === 'cancel_review') requireValue(view?.type === 'reviewing' && d.reviewId === view.reviewId, 'invalid_review', 'Only the active review can be cancelled.');
  if (d.action === 'resume') requireValue(view?.type === 'paused', 'invalid_action', 'Only a paused interview can resume.');
  if (d.action === 'pause') requireValue(['round', 'summary'].includes(view?.type), 'invalid_action', 'No active interview to pause.');
  if (d.action === 'request_summary') requireValue(['round', 'paused'].includes(view?.type), 'invalid_action', 'No open decisions to summarize.');
  if (d.action === 'revise') {
    requireValue(identifier(d.submissionId) && Array.isArray(d.answers) && d.answers.length > 0, 'invalid_revision', 'A revision must identify its original submission and corrected answers.');
    for (const a of d.answers) requireValue(object(a) && identifier(a.questionId) && identifier(a.optionId) && (a.comment === undefined || typeof a.comment === 'string'), 'invalid_revision', 'Invalid corrected answer.');
    // The adapter validates these answers against the referenced historical round.
  }
  if (d.action === 'submit') {
    requireValue(view?.type === 'round', 'invalid_action', 'Answers require an open round.');
    requireValue(Array.isArray(d.answers) && d.answers.length > 0, 'invalid_answers', 'Answers must be explicit.');
    if (d.action === 'submit') requireValue(d.answers.length === view.questions.length, 'invalid_answers', 'Answer every question in the round.');
    const seen = new Set();
    for (const a of d.answers) {
      const q = view.questions.find(q => q.id === a.questionId);
      requireValue(q && !seen.has(a.questionId), 'invalid_answers', 'Unknown or repeated question.');
      seen.add(a.questionId);
      requireValue(q.options.some(o => o.id === a.optionId) || a.optionId === OTHER_OPTION, 'invalid_answers', 'Unknown option.');
      requireValue(a.comment === undefined || typeof a.comment === 'string', 'invalid_answers', 'Comment must be text.');
      if (a.optionId === OTHER_OPTION) requireValue(text(a.comment), 'justification_required', 'Explain your own answer.');
    }
  }
  if (d.action === 'confirm_summary') {
    requireValue(view?.type === 'summary', 'invalid_action', 'No summary is awaiting approval.');
    requireValue(d.contentHash === view.contentHash && d.requestId === view.approval?.requestId && d.evidenceHash === view.approval?.evidenceHash, 'approval_mismatch', 'Approve the exact current summary.');
    requireValue(allowRecordedApproval || Date.parse(view.approval.expiresAt) > Date.now(), 'approval_expired', 'The approval request expired.');
  }
  if (d.action === 'request_changes') requireValue(view?.type === 'summary' && text(d.comment), 'invalid_action', 'Describe the requested changes.');
  if (d.action === 'refresh_summary') requireValue(view?.type === 'summary', 'invalid_action', 'Only a summary can request a fresh review.');
  if (view?.type === 'completed') throw new ProtocolError('already_completed', 'This interview is completed.');
  return event;
}
export function eventRole(event) { return event.kind === 'command' ? 'human' : ['review_request', 'review_result'].includes(event.kind) ? 'reviewer' : 'creator'; }
export function authorizedEvent(event, author, creator) { return author === ({ human: HUMAN_ID, reviewer: REVIEWER_ID, creator })[eventRole(event)]; }
export function receiptKey(event) { return eventRole(event) === 'reviewer' ? 'reviewer:' + event.id : event.id; }
export function receiptFor(events, event) { return events.find(e => e.kind === 'receipt' && e.data.commandId === event.id && (e.data.targetRole || 'human') === eventRole(event)); }
export function initialState() { return { view: null, viewId: null, receipts: {}, submissions: [], events: [], phase: 'waiting', incomplete: false, version: null, pendingReviewId: null, completedReviewId: null, reviewResult: null, reviewRecords: [] }; }
export function eventKey(event) { return `${event.kind === 'command' ? 'respondent' : eventRole(event) === 'reviewer' ? 'reviewer' : 'agent'}:${event.id}`; }
export function validateReview(event, state) {
  validateEvent(event);
  requireValue(event.version === REVIEW_VERSION && event.viewId === state.viewId, 'stale_view', 'Read the current round and send a new request.');
  if (event.kind === 'review_request') {
    requireValue(!state.completedReviewId, 'review_completed', 'This session already received its review.');
    requireValue(!state.pendingReviewId, 'review_unavailable', 'The previous request is being acknowledged.');
    requireValue(state.view?.type === 'round' && !state.events.some(e => e.kind === 'command' && e.viewId === state.viewId && receiptFor(state.events, e)?.data.accepted), 'review_unavailable', 'Wait for an open round before requesting review.');
  } else {
    requireValue(event.kind === 'review_result' && state.view?.type === 'reviewing' && event.data.reviewId === state.view.reviewId && !state.reviewResult, 'review_closed', 'This review is no longer awaiting a result.');
  }
  return event;
}
export function reduceEvent(state, event) {
  validateEvent(event);
  requireValue(state.version == null || state.version === event.version, 'unsupported_protocol', 'A session cannot change protocol version.');
  if (state.events.some(e => eventKey(e) === eventKey(event))) return state;
  const next = { ...state, version: event.version, events: [...state.events, event], receipts: { ...state.receipts }, submissions: [...state.submissions], reviewRecords: [...state.reviewRecords] };
  if (event.kind === 'view') {
    if (event.previousViewId && !state.events.some(e => e.kind === 'view' && e.id === event.previousViewId)) next.incomplete = true;
    next.view = event.data; next.viewId = event.id; next.phase = event.data.type;
    if (event.data.type === 'reviewing') next.pendingReviewId = null;
    if (event.data.type !== 'reviewing') next.reviewResult = null;
    if (event.data.reviewResolution) next.reviewRecords.push({ ...event.data.reviewResolution, viewId: event.id });
  }
  if (event.kind === 'receipt') {
    const role = event.data.targetRole || 'human';
    next.receipts = { ...next.receipts, [(role === 'reviewer' ? 'reviewer:' : '') + event.data.commandId]: event.data };
    const command = state.events.find(e => e.id === event.data.commandId && eventRole(e) === role);
    if (!command) next.incomplete = true;
    if (event.data.accepted && command?.kind === 'review_request') { next.pendingReviewId = command.id; next.phase = 'review_pending'; }
    if (event.data.accepted && command?.kind === 'review_result') { next.completedReviewId = command.data.reviewId; next.reviewResult = command; next.phase = 'review_received'; }
    if (event.data.accepted && command?.kind === 'command' && ['submit', 'revise'].includes(command.data.action)) {
      if (!next.submissions.some(s => s.commandId === command.id)) next.submissions.push({ commandId: command.id, viewId: command.viewId, data: command.data });
      if (command.viewId === state.viewId) next.phase = 'processing';
    }
  }
  return next;
}
export async function contentHash(value) {
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
}
export function humanKey(sessionId) { return contentHash(`agentic-grilling:human:v1:${sessionId}`); }
