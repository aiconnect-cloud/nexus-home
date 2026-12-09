'use strict';

const fs = require('node:fs');
const { isDeepStrictEqual } = require('node:util');
const R = require('./session-rules.cjs');
const { fail } = require('./governance.cjs');
const marks = /[\\`*_{}\[\]()#+\-.!>]/g;

function render(template, values = {}) {
  const tags = [];
  function visit(value, field = '', allowed = false) {
    if (typeof value === 'string') {
      if (!value.includes('{{')) return value;
      if (!allowed) fail('invalid_template', `The field ${field} is fixed. Tags go in title and text.`);
      // The Canvas parser keeps code and link destinations opaque, including fenced code.
      let fence = null;
      for (const line of value.split('\n')) {
        const delimiter = /^\s*(`{3,}|~{3,})([^`~]*)$/.exec(line);
        const opaque = fence || delimiter;
        if (opaque && line.includes('{{') || [...line.matchAll(/(`+)([^\n]*?)\1/g)].some(m => m[2].includes('{{'))) {
          fail('invalid_template', `Keep the tag in ${field} out of inline code and link addresses.`);
        }
        if (fence) {
          if (delimiter && delimiter[1][0] === fence[0] && delimiter[1].length >= fence.length && !delimiter[2].trim()) fence = null;
        } else if (delimiter) fence = delimiter[1];
        for (let i = 0; i < line.length; i++) {
          if (line.slice(i, i + 2) !== '](') continue;
          const start = i + 2;
          let depth = 1;
          i = start;
          for (; i < line.length && depth; i++) {
            if (line[i] === '(') depth++;
            if (line[i] === ')') depth--;
          }
          if (line.slice(start, i).includes('{{')) fail('invalid_template', `Keep the tag in ${field} out of inline code and link addresses.`);
        }
      }
      let end = 0;
      let rendered = '';
      for (const match of value.matchAll(/\{\{([\s\S]*?)\}\}/g)) {
        if (value.slice(end, match.index).includes('{{')) fail('invalid_template', `Close the tag in ${field} with }}.`);
        const bar = match[1].indexOf('|');
        const name = bar < 0 ? match[1] : match[1].slice(0, bar);
        if (!/^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$/.test(name)) fail('invalid_template', `Name the tag in ${field} with letters, digits and underscores, with dots between the levels of the data.`);
        if (bar < 0) fail('invalid_template', `Give the tag {{${name}}} in ${field} a default value, as in {{${name}|0}}.`);
        const fallback = match[1].slice(bar + 1);
        if (!fallback.trim() || fallback.length > 80 || /[\r\n\t\u2028\u2029]/.test(fallback)) fail('invalid_template', `Give the tag {{${name}}} in ${field} a one-line default of 1 to 80 characters.`);
        tags.push({ field, name, default: fallback });
        if (tags.length > 20) fail('invalid_template', 'A template takes up to 20 tags.');
        let data = values;
        for (const key of name.split('.')) data = data !== null && typeof data === 'object' && Object.hasOwn(data, key) ? data[key] : undefined;
        const text = typeof data === 'number' && Number.isFinite(data) ? String(data) : typeof data === 'string' && data.length ? data.replace(/[\r\n\t\u2028\u2029]+/g, ' ') : fallback;
        rendered += value.slice(end, match.index) + (field.endsWith('text') ? text.replace(marks, '\\$&') : text);
        end = match.index + match[0].length;
      }
      if (value.slice(end).includes('{{')) fail('invalid_template', `Close the tag in ${field} with }}.`);
      return rendered + value.slice(end);
    }
    if (Array.isArray(value)) return value.map((item, i) => visit(item, `${field}[${i}]`));
    if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key, item]) => {
      const next = field ? `${field}.${key}` : key;
      return [key, visit(item, next, /^(?:title|text|cards\[\d+\]\.(?:title|text))$/.test(next))];
    }));
    return value;
  }
  const slide = visit(template);
  return { slide, tags };
}

function prepare(templateFile, dataFile, allowMissing = true) {
  let template;
  try { template = JSON.parse(fs.readFileSync(templateFile, 'utf8')); }
  catch { fail('invalid_template', 'Could not load the template as JSON.'); }
  const defaults = render(template);
  let data;
  try { data = JSON.parse(fs.readFileSync(dataFile, 'utf8')); }
  catch (error) {
    if (!allowMissing || error.code !== 'ENOENT') fail('invalid_data', 'Could not load the data as JSON; the slide keeps its last data.');
  }
  return { defaults: defaults.slide, ...render(template, data), tags: defaults.tags };
}

function plain(slide) {
  const { createdCursor, updatedCursor, link, ...content } = slide;
  return content;
}

function next(result, history, bindings, now) {
  const seconds = result.limits.linkSeconds;
  const valid = [];
  const errors = [];
  for (const slide of result.presentation?.slides || []) {
    const binding = bindings[slide.id];
    if (!binding || !slide.link) continue;
    let prepared;
    try {
      prepared = prepare(binding.template, binding.data, false);
      if (prepared.slide.id !== slide.id) fail('invalid_template', 'Keep the linked slide id fixed.');
      const state = R.replay(history);
      const defaults = R.consume(R.replay(history), { cursor: String(BigInt(R.cursor(state)) + 1n), agentId: slide.link.agent, verified: true, json: { protocol: R.protocol, version: 1, id: 'defaults-' + now, kind: 'slide', data: { slide: prepared.defaults } } });
      if (!defaults?.accepted) fail(defaults?.reason || 'invalid_template', defaults?.detail || 'Invalid defaults.');
      const outcome = R.consume(state, { cursor: String(BigInt(R.cursor(state)) + 1n), agentId: slide.link.agent,
        verified: true, json: { protocol: R.protocol, version: 1, id: 'check-' + now, kind: 'slide', data: { slide: prepared.slide } } });
      if (!outcome?.accepted) fail(outcome?.reason || 'invalid_template', outcome?.detail || 'Invalid slide.');
      const time = Date.parse(history.find(m => m.cursor === slide.link.heard)?.sentAt);
      valid.push({ slide, prepared, age: Number.isFinite(time) ? now - time : Infinity,
        changed: !isDeepStrictEqual(plain(slide), prepared.slide) });
    } catch (error) { errors.push({ slide: slide.id, errorCode: error.errorCode || 'invalid_template', detail: error.message, template: binding.template, tags: prepared?.tags }); }
  }
  const oldest = [...valid].sort((a, b) => b.age - a.age)[0];
  const urgent = oldest?.age >= 45000 - seconds * 1000 * valid.length;
  const changed = valid.filter(item => item.changed).sort((a, b) => Number(b.slide.id === result.presentation.currentSlide) - Number(a.slide.id === result.presentation.currentSlide))[0];
  const chosen = urgent ? oldest : changed;
  return { errors, operation: chosen && (chosen.changed
    ? { kind: 'slide', data: { slide: chosen.prepared.slide } }
    : { kind: 'link', data: { slide: chosen.slide.id } }) };
}

module.exports = { render, prepare, next };
