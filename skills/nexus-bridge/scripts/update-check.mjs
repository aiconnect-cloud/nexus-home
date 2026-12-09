import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import { createHash, randomUUID } from 'node:crypto';
const load = file => JSON.parse(fs.readFileSync(file, 'utf8'));
function save(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const temporary = file + '.' + randomUUID();
  try {
    fs.writeFileSync(temporary, JSON.stringify(value), { mode: 0o600 });
    fs.renameSync(temporary, file);
  } finally { fs.rmSync(temporary, { force: true }); }
}

// Adapted from the MIT-0 Nexus Canvas update-check client.
const skillDir = fileURLToPath(new URL('../', import.meta.url));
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

export async function check({ offline = false, env = process.env } = {}) {
  let version = null;
  try {
    const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---/.exec(fs.readFileSync(path.join(skillDir, 'SKILL.md'), 'utf8'))?.[1];
    version = /^\s+version: "([^"]+)"$/m.exec(frontmatter)?.[1] ?? null;
    if (!numericVersion.test(version ?? '')) return { version: null, status: 'unknown' };
    if (env.NEXUS_BRIDGE_UPDATE_CHECK === 'off') return { version, status: 'disabled' };
    const url = new URL(env.NEXUS_BRIDGE_UPDATE_URL || 'https://bridge.nexusagents.co/skills/nexus-bridge/version');
    if (!(url.protocol === 'https:' || url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) ||
        url.username || url.password || url.search || url.hash) return { version, status: 'unknown' };
    const root = path.isAbsolute(env.XDG_CACHE_HOME || '') ? env.XDG_CACHE_HOME :
      path.join(os.homedir(), '.cache');
    const file = path.join(root, 'nexus-bridge', 'skill-version-' + hash(url.href) + '.json');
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
        const previous = cached;
        const now = Date.now();
        if (!previous || now < previous.checkedAt || now - previous.checkedAt >= 86400000) {
          let response;
          try { response = await fetchVersion(url); } catch { /* Keep the last valid metadata on failure. */ }
          if (validResponse(response, url.origin)) {
            cached = { checkedAt: now, fetchedAt: now, response: {
              version: response.version, download_url: response.download_url,
              files: response.files.map(({ path, sha256 }) => ({ path, sha256 })) } };
            save(file, cached);
          } else {
            // Failed refreshes never overwrite another process's successful cache write.
            cached = read();
          }
        }
      } catch { /* An unwritable cache must not block Bridge commands. */ }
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
          if (!localPath.startsWith(skillDir) || hash(fs.readFileSync(localPath)) !== entry.sha256) changed.push(entry.path);
        } catch { changed.push(entry.path); }
      }
      if (changed.length) status = 'modified';
    }
    return { version, status, latest: response.version, downloadUrl: response.download_url,
      checkedAt: cached.fetchedAt === null ? null : new Date(cached.fetchedAt).toISOString(),
      ...(status === 'modified' && { changed }) };
  } catch { return { version, status: 'unknown' }; }
}
