'use strict';

const R = require('./rules-v2.js');

const image = { url: null, alt: null };
const slide = {
  id: null, layout: null, title: null, text: null, align: null,
  image: { ...image, side: null, size: null },
  cards: [{ title: null, text: null, image }]
};
const theme = {
  background: { color: null, gradient: { to: null, angle: null }, image: { url: null, veil: null } },
  colors: { title: null, text: null, accent: null, card: null },
  fonts: { title: null, text: null }
};
const data = {
  create: { title: null, slides: [slide], theme },
  slide: { slide, after: null },
  remove: { slide: null }, goto: { slide: null }, highlight: { slide: null, quote: null },
  propose: { type: null, slide, after: null, read: null, note: null },
  decide: { proposal: null, decision: null, note: null },
  link: { slide: null }, unlink: { slide: null }, theme: { theme },
  control: { control: null }, session_meta: { name: null }, links: { links: null }
};

function project(value, fields) {
  if (fields === null || value === null || typeof value !== 'object') return value;
  if (Array.isArray(fields)) return Array.isArray(value) ? value.map(item => project(item, fields[0])) : value;
  if (Array.isArray(value)) return value;
  return Object.fromEntries(Object.keys(fields).filter(key => Object.hasOwn(value, key))
    .map(key => [key, project(value[key], fields[key])]));
}

const supportsRules = value => Number.isSafeInteger(value) && value >= 1;

function sessionProblem(result) {
  if (!supportsRules(result.rulesVersion)) return 'Canvas must declare a positive, safe integer rulesVersion.';
  const minimum = Object.hasOwn(result, 'minRules') ? result.minRules : 1;
  if (!supportsRules(minimum) || minimum > result.rulesVersion) return 'Canvas minRules must be a positive, safe integer no greater than rulesVersion.';
  if (minimum > R.rulesVersion) return `This session requires rules ${minimum}; this skill implements rules ${R.rulesVersion}. Update the skill before joining.`;
  return null;
}

function consume(result, message) {
  const version = result.rulesVersion;
  // Validate known operations with the latest local rules, retaining the real session version.
  const future = supportsRules(version) && version > R.rulesVersion;
  const blocked = version !== null && sessionProblem(result) !== null;
  if (blocked || future) result.rulesVersion = blocked ? 0 : R.rulesVersion;
  let outcome;
  try { outcome = R.consume(result, message); }
  finally { if (blocked || future) result.rulesVersion = version; }
  if (version === null && result.rulesVersion !== null) {
    // The bundled reducer sets rulesVersion only after parsing this same greeting text successfully.
    const greeting = JSON.parse(message.text);
    if (Object.hasOwn(greeting, 'minRules')) result.minRules = greeting.minRules;
  }
  return outcome;
}

function read(result, message) {
  const future = supportsRules(result.rulesVersion) && result.rulesVersion > R.rulesVersion;
  if (future && message.json?.protocol === R.protocol) {
    const op = message.json;
    if (typeof op.kind === 'string' && Object.hasOwn(data, op.kind)) {
      message = { ...message, json: project(op, { protocol: null, version: null, id: null, kind: null, data: data[op.kind] }) };
    }
  }
  const outcome = consume(result, message);
  if (future && outcome?.accepted === false) {
    (result.readRefusals ??= []).push({ cursor: outcome.cursor,
      kind: typeof outcome.kind === 'string' ? outcome.kind : null, reason: outcome.reason });
  }
  return outcome;
}

function replay(messages) {
  const result = R.state();
  for (const message of messages) read(result, message);
  return result;
}

module.exports = { ...R, supportsRules, sessionProblem, consume, read, replay };
