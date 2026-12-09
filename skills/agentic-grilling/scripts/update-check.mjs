import { readFileSync, realpathSync, mkdirSync, writeFileSync, renameSync, rmSync } from 'node:fs';
import { dirname, join, isAbsolute, sep } from 'node:path';
import { homedir } from 'node:os';
import { createHash, randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(import.meta.url);
const skillDir = realpathSync(join(dirname(script), '..'));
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
function load(file, origin) {
  try {
    const cached = JSON.parse(readFileSync(file, 'utf8'));
    if (!Number.isFinite(cached.checkedAt)) return null;
    return { checkedAt: cached.checkedAt,
      fetchedAt: Number.isFinite(cached.fetchedAt) && Math.abs(cached.fetchedAt) <= 8640000000000000 ? cached.fetchedAt : null,
      response: validResponse(cached.response, origin) ? cached.response : null };
  } catch { return null; }
}
async function refresh(file, url) {
  const previous = load(file, url.origin), now = Date.now();
  if (previous && now >= previous.checkedAt && now - previous.checkedAt < 86400000) return;
  let response;
  try { response = await fetchVersion(url); } catch { /* Preserve the last valid metadata on failure. */ }
  const valid = validResponse(response, url.origin);
  const next = { checkedAt: now, fetchedAt: valid ? now : previous?.fetchedAt ?? null,
    response: valid ? { version: response.version, download_url: response.download_url,
      files: response.files.map(({ path, sha256 }) => ({ path, sha256 })) } : previous?.response ?? null };
  const temporary = file + '.' + randomUUID();
  try {
    writeFileSync(temporary, JSON.stringify(next), { mode: 0o600, flag: 'wx' });
    renameSync(temporary, file);
  } finally { rmSync(temporary, { force: true }); }
}
function lockedRefresh(file, url) {
  return new Promise(resolve => {
    const child = spawn(process.env.AGENTIC_GRILLING_PYTHON_BIN || 'python3',
      [join(dirname(script), 'with-lock.py'), file + '.lock', 'UPDATE_CHECK_BUSY', process.execPath, script, file, url.href],
      { stdio: 'ignore' });
    child.on('error', resolve);
    child.on('close', resolve);
  });
}
export async function check({ offline = false } = {}) {
  let version = null;
  try {
    const frontmatter = /^---\r?\n([\s\S]*?)\r?\n---/.exec(readFileSync(join(skillDir, 'SKILL.md'), 'utf8'))?.[1];
    version = /^\s+version: "([^"]+)"$/m.exec(frontmatter)?.[1] ?? null;
    if (!numericVersion.test(version ?? '')) return { version: null, status: 'unknown' };
    if (process.env.AGENTIC_GRILLING_UPDATE_CHECK === 'off') return { version, status: 'disabled' };
    const url = new URL(process.env.AGENTIC_GRILLING_UPDATE_URL || 'https://grilling.nexusagents.co/skills/agentic-grilling/version');
    if (!(url.protocol === 'https:' || url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) ||
        url.username || url.password || url.search || url.hash) return { version, status: 'unknown' };
    const root = isAbsolute(process.env.XDG_CACHE_HOME || '') ? process.env.XDG_CACHE_HOME : join(homedir(), '.cache');
    const file = join(root, 'agentic-grilling', 'skill-version-' + hash(url.href) + '.json');
    if (!offline) {
      try {
        mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
        await lockedRefresh(file, url);
      } catch { /* An unwritable cache must not block an interview. */ }
    }
    const cached = load(file, url.origin), response = cached?.response;
    if (!response) return { version, status: 'unknown' };
    const local = version.split('.').map(BigInt), remote = response.version.split('.').map(BigInt);
    let status = 'current';
    for (let i = 0; i < 4; i++) {
      if ((remote[i] ?? 0n) === (local[i] ?? 0n)) continue;
      status = (remote[i] ?? 0n) > (local[i] ?? 0n) ? 'outdated' : 'ahead';
      break;
    }
    const changed = [];
    if (status === 'current') for (const entry of response.files) {
      try {
        const localPath = realpathSync(join(skillDir, entry.path));
        if (!localPath.startsWith(skillDir + sep) || hash(readFileSync(localPath)) !== entry.sha256) changed.push(entry.path);
      } catch { changed.push(entry.path); }
    }
    if (changed.length) status = 'modified';
    return { version, status, latest: response.version, downloadUrl: response.download_url,
      checkedAt: cached.fetchedAt === null ? null : new Date(cached.fetchedAt).toISOString(),
      ...(status === 'modified' && { changed }) };
  } catch { return { version, status: 'unknown' }; }
}
if (process.argv[1] && fileURLToPath(import.meta.url) === realpathSync(process.argv[1])) {
  refresh(process.argv[2], new URL(process.argv[3])).catch(() => { process.exitCode = 1; });
}
