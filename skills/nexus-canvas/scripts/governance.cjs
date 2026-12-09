'use strict';

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { randomUUID } = require('node:crypto');

function load(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); }
  catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

function config() {
  const xdg = (name, fallback) => path.isAbsolute(process.env[name] || '')
    ? process.env[name] : path.join(os.homedir(), fallback);
  const file = path.join(xdg('XDG_CONFIG_HOME', '.config'), 'nexus-canvas', 'config.json');
  const settings = load(file) ?? {};
  return {
    server: process.env.NEXUS_CANVAS_SERVER ?? settings.server ?? 'https://messaging.nexusagents.co',
    collector: process.env.HARNESS_OBSERVABILITY_URL ?? settings.observabilityUrl,
    defaultTheme: settings.defaultTheme,
    root: path.join(xdg('XDG_STATE_HOME', '.local/state'), 'nexus-canvas')
  };
}

function save(file, state) {
  const tmp = file + '.' + randomUUID();
  try {
    fs.writeFileSync(tmp, JSON.stringify(state), { mode: 0o600, flag: 'wx' });
    fs.renameSync(tmp, file);
  } finally {
    fs.rmSync(tmp, { force: true });
  }
}

async function locked(file, fn) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const lock = path.join(path.dirname(file), 'state.lock');
  let fd;
  try { fd = fs.openSync(lock, 'wx', 0o600); }
  catch (error) {
    if (error.code === 'EEXIST') fail('busy', 'Another command holds state.lock. Verify its PID is gone before removing a stale lock.');
    throw error;
  }
  try {
    fs.writeFileSync(fd, String(process.pid));
    return await fn();
  } finally {
    fs.closeSync(fd);
    fs.unlinkSync(lock);
  }
}

function fail(errorCode, message, evidence) {
  throw Object.assign(new Error(message), { errorCode, evidence });
}

function audit(file, collector, command) {
  const correlationId = process.env.HARNESS_CORRELATION_ID;
  const correlation = /^[a-f0-9-]{36}$/i.test(correlationId ?? '') ? correlationId : randomUUID();
  return async (phase, result = {}) => {
    const { errorCode, status, evidence } = result;
    const checkpoint = phase === 'finish' && evidence?.accepted === true &&
      (typeof evidence.messageId === 'string' || typeof evidence.recordId === 'string');
    const event = {
      ts: new Date().toISOString(), ns: 'nexus-canvas', event: command, phase, correlation_id: correlation,
      type: checkpoint ? 'checkpoint.pass' : command + '.' + phase,
      ...(checkpoint && { checkpoint: command, hasEvidence: true }),
      status, errorCode, cursor: evidence?.cursor, accepted: evidence?.accepted
    };
    fs.appendFileSync(path.join(path.dirname(file), 'events.jsonl'),
      JSON.stringify({ ...event, ...(checkpoint && { messageId: evidence.messageId, recordId: evidence.recordId }) }) + '\n', { mode: 0o600 });
    if (!collector) return;
    try {
      const url = new URL(collector);
      if (url.protocol !== 'https:' || url.username || url.password) return;
      const response = await fetch(url, {
        method: 'POST', body: JSON.stringify({ source: 'harness', ...event }),
        headers: { 'Content-Type': 'application/json' },
        signal: AbortSignal.timeout(2000), redirect: 'error'
      });
      await response.body?.cancel();
    } catch {
      // Local audit remains authoritative if the optional collector is unavailable.
    }
  };
}

module.exports = { audit, config, fail, load, locked, save };
