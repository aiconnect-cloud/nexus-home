'use strict';

const fs = require('node:fs');
const { createHash, randomBytes } = require('node:crypto');
const { fail, save } = require('./governance.cjs');
const maxBytes = 524288;
const digest = value => createHash('sha256').update(value).digest('hex');

function svgMime(bytes) {
  let text;
  try { text = new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch { return null; }
  if (!/^\s*(?:<\?xml\s[^?]*\?>\s*)?<svg(?=[\s/>])/i.test(text)) return null;
  // Decode character references so encoded schemes cannot bypass the hygiene check.
  const decoded = text.replace(/&#(x[0-9a-f]+|[0-9]+);/gi, (_, value) => {
    const code = value[0].toLowerCase() === 'x' ? parseInt(value.slice(1), 16) : Number(value);
    return code <= 0x10ffff ? String.fromCodePoint(code) : '\ufffd';
  });
  if (/<\s*(?:[^\s<>/:]+:)?(?:script|foreignObject)\b/i.test(decoded) ||
      /<!\s*(?:DOCTYPE|ENTITY)\b/i.test(decoded) ||
      /[\s/'"](?:[^\s<>/=:]+:)?on[^\s=<>/]*\s*=/i.test(decoded) ||
      /javascript:/i.test(decoded.replace(/[\u0000-\u0020]/g, '')) ||
      /\bxml:base\s*=/i.test(decoded) ||
      /\battributeName\s*=\s*["']?(?:[^\s"'<>/:]+:)?(?:href|on[^\s"'<>/]*|base)(?=["'\s/>])/i.test(decoded) ||
      /\b(?:xlink:)?href\s*=(?!\s*["']?#)/i.test(decoded)) {
    fail('invalid_image', 'SVG must not contain script, foreignObject, on* attributes, javascript:, external hrefs, xml:base or DTD/entity declarations; hrefs must use #fragments and SMIL must not change href/on*/base attributes.');
  }
  return 'image/svg+xml';
}

function prepare(file) {
  if (!file) fail('usage', 'Provide a PNG, JPEG, WebP, GIF or SVG with --file.');
  const stat = fs.statSync(file);
  if (!stat.isFile() || stat.size > maxBytes) {
    fail('invalid_image', 'Choose a non-empty image up to 512 KiB.');
  }
  const bytes = fs.readFileSync(file);
  if (!bytes.length || bytes.length > maxBytes) fail('invalid_image', 'Choose a non-empty image up to 512 KiB.');
  const signature = bytes.subarray(0, 12);
  const mime = signature.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex')) ? 'image/png'
    : signature.subarray(0, 3).equals(Buffer.from('ffd8ff', 'hex')) ? 'image/jpeg'
    : /^GIF8[79]a/.test(signature.toString('latin1')) ? 'image/gif'
    : signature.subarray(0, 4).toString() === 'RIFF' && signature.subarray(8, 12).toString() === 'WEBP' ? 'image/webp' : svgMime(bytes);
  if (!mime) fail('invalid_image', 'Only PNG, JPEG, WebP, GIF and UTF-8 SVG image signatures are accepted.');
  return { bytes, mime };
}

function appUrl(state) {
  if (!state.canvasUrl) fail('missing_app_url', 'Join again using the Canvas invitation before uploading.');
  return state.canvasUrl.replace(/\/$/, '');
}

function preview(state, image) {
  return { status: 'preview', method: 'POST', url: appUrl(state) + '/files/upload',
    mime: image.mime, bytes: image.bytes.length, evidence: { accepted: true } };
}

async function stage(t, state, image, fetchSafe) {
  const endpoint = appUrl(state);
  const response = await fetchSafe(endpoint + '/files/settings', 'GET', { Accept: 'application/json' });
  let settings;
  try { settings = await response.json(); } catch { fail('files_unavailable', 'Canvas did not return file settings.'); }
  if (!response.ok || !settings?.allowedMimeTypes?.includes(image.mime) || settings.maxFileBytes < image.bytes.length) {
    fail('files_unavailable', 'Canvas file storage does not accept this image.');
  }
  let base;
  try { base = new URL(settings.publicBaseUrl); } catch { fail('files_unavailable', 'Canvas file storage is not configured.'); }
  if (base.protocol !== 'https:' || base.username || base.password || base.search || base.hash) {
    fail('files_unavailable', 'Canvas did not return a public HTTPS file location.');
  }
  const token = randomBytes(32);
  state.pending = { type: 'upload', endpoint, publicBaseUrl: base.href.replace(/\/$/, ''), payload: {
    groupId: digest(t.sid), declaredMimeType: image.mime, encoding: 'plain',
    contentBase64: image.bytes.toString('base64'), deleteToken: token.toString('hex')
  } };
  save(t.file, state);
}

async function post(t, state, fetchSafe) {
  const { endpoint, publicBaseUrl, payload } = state.pending;
  const response = await fetchSafe(endpoint + '/files/upload', 'POST',
    { Accept: 'application/json', 'Content-Type': 'application/json' }, JSON.stringify(payload));
  let result;
  try { result = await response.json(); } catch { fail('uncertain_upload', 'Upload was not confirmed. The exact payload is retained for retry.'); }
  if (result?.action?.outcome === 'failed') {
    state.pending = null;
    save(t.file, state);
    fail('upload_refused', 'Canvas refused the upload. Check file storage limits before trying again.');
  }
  const recordId = result?.action?.recordId;
  const fileId = digest(Buffer.from(payload.deleteToken, 'hex'));
  if (!response.ok || result?.ok !== true || result.action?.outcome !== 'confirmed' ||
      typeof recordId !== 'string' || !/^files\/[a-zA-Z0-9_-]+\/nexus-canvas\/[a-f0-9]{64}\/[a-f0-9]{64}$/.test(recordId) ||
      !recordId.endsWith('/' + payload.groupId + '/' + fileId)) {
    fail('uncertain_upload', 'Upload was not confirmed. The exact payload is retained for retry.');
  }
  const evidence = { accepted: true, recordId };
  const url = publicBaseUrl + '/' + recordId;
  state.pending = null;
  state.counts.uploaded = (state.counts.uploaded ?? 0) + 1;
  state.lastOutcome = { ...evidence, url };
  save(t.file, state);
  return { status: 'uploaded', url, evidence };
}

module.exports = { prepare, preview, stage, post };
