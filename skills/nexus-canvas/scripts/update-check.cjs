'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { load, locked, save } = require('./governance.cjs');

const skillDir = path.resolve(__dirname, '..');
const numericVersion = /^[0-9]+(?:\.[0-9]+){1,3}(?![\s\S])/;
const hash = value => createHash('sha256').update(value).digest('hex');

function validResponse(value, origin) {
  if (!value || typeof value.version !== 'string' || !numericVersion.test(value.version) ||
      typeof value.download_url !== 'string' || value.download_url.length > 512 ||
      !/^https?:\/\/[A-Za-z0-9.:[\]-]+\/[A-Za-z0-9._~/?=&%-]*(?![\s\S])/.test(value.download_url) ||
      !value.download_url.startsWith(origin + '/') ||
      !Array.isArray(value.files) || !value.files.length || value.files.length > 100) return false;
  return value.files.every(file => file && typeof file.path === 'string' &&
    /^[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*(?![\s\S])/.test(file.path) &&
    file.path.split('/').every(part => part !== '.' && part !== '..') &&
    typeof file.sha256 === 'string' && /^[0-9a-f]{64}(?![\s\S])/.test(file.sha256));
}

async function fetchVersion(url) {
  const response = await fetch(url, { headers: { Accept: 'application/json' },
    redirect: 'error', credentials: 'omit', signal: AbortSignal.timeout(5000) });
  const chunks = [];
  let size = 0;
  try {
    if (response.status !== 200 || Number(response.headers.get('content-length')) > 65536) return null;
    for await (const chunk of response.body) {
      size += chunk.length;
      if (size > 65536) return null;
      chunks.push(chunk);
    }
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } finally {
    if (!response.body?.locked) await response.body?.cancel().catch(() => {});
  }
}

async function check({ offline = false } = {}) {
  let version = null;
  try {
    const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---/.exec(fs.readFileSync(path.join(skillDir, 'SKILL.md'), 'utf8'))?.[1];
    version = /^\s+version: "([^"]+)"$/m.exec(frontmatter)?.[1] ?? null;
    if (!numericVersion.test(version ?? '')) return { version: null, status: 'unknown' };
    if (process.env.NEXUS_CANVAS_UPDATE_CHECK === 'off') return { version, status: 'disabled' };
    const url = new URL(process.env.NEXUS_CANVAS_UPDATE_URL || 'https://canvas.nexusagents.co/skills/nexus-canvas/version');
    if (!(url.protocol === 'https:' || url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) ||
        url.username || url.password || url.search || url.hash) return { version, status: 'unknown' };
    const root = path.isAbsolute(process.env.XDG_CACHE_HOME || '') ? process.env.XDG_CACHE_HOME :
      process.env.HOME && path.isAbsolute(process.env.HOME) ? path.join(process.env.HOME, '.cache') : null;
    if (!root) return { version, status: 'unknown' };
    const file = path.join(root, 'nexus-canvas', 'skill-version-' + hash(url.href) + '.json');
    const read = () => {
      let cached;
      try { cached = load(file); } catch { return null; }
      return cached && Number.isFinite(cached.checkedAt) ? {
        checkedAt: cached.checkedAt,
        fetchedAt: Number.isFinite(cached.fetchedAt) && Math.abs(cached.fetchedAt) <= 8640000000000000 ? cached.fetchedAt : null,
        response: validResponse(cached.response, url.origin) ? cached.response : null
      } : null;
    };
    let cached = read();
    if (!offline) {
      try {
        cached = await locked(file, async () => {
          const previous = read();
          const now = Date.now();
          if (previous && now >= previous.checkedAt && now - previous.checkedAt < 86400000) return previous;
          let response;
          try { response = await fetchVersion(url); } catch { /* Keep the last valid metadata on failure. */ }
          const valid = validResponse(response, url.origin);
          const next = { checkedAt: now, fetchedAt: valid ? now : previous?.fetchedAt ?? null,
            response: valid ? { version: response.version, download_url: response.download_url,
              files: response.files.map(({ path, sha256 }) => ({ path, sha256 })) } : previous?.response ?? null };
          save(file, next);
          return next;
        });
      } catch { /* A busy or unwritable cache must not block Canvas commands. */ }
    }
    const response = cached?.response;
    if (!response) return { version, status: 'unknown' };
    const local = version.split('.').map(BigInt);
    const remote = response.version.split('.').map(BigInt);
    let status = 'current';
    for (let i = 0; i < 4; i++) {
      if ((remote[i] ?? 0n) === (local[i] ?? 0n)) continue;
      status = (remote[i] ?? 0n) > (local[i] ?? 0n) ? 'outdated' : 'ahead';
      break;
    }
    const changed = [];
    if (status === 'current') {
      for (const entry of response.files) {
        try {
          const localPath = fs.realpathSync(path.join(skillDir, entry.path));
          if (!localPath.startsWith(skillDir + path.sep) || hash(fs.readFileSync(localPath)) !== entry.sha256) changed.push(entry.path);
        } catch { changed.push(entry.path); }
      }
      if (changed.length) status = 'modified';
    }
    return { version, status, latest: response.version, downloadUrl: response.download_url,
      checkedAt: cached.fetchedAt === null ? null : new Date(cached.fetchedAt).toISOString(),
      ...(status === 'modified' && { changed }) };
  } catch { return { version, status: 'unknown' }; }
}

module.exports = { check };
