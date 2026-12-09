import { spawnSync } from 'node:child_process';
import { readFileSync, accessSync, constants } from 'node:fs';
import { dirname, join, delimiter } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

const directory = dirname(fileURLToPath(import.meta.url));
export const vendorDirectory = join(directory, 'vendor/governed-harness');
export function governance() {
  const bash = process.env.AGENTIC_GRILLING_BASH_BIN || (process.platform === 'darwin' ? '/bin/bash' : 'bash');
  return { bash, runtime: process.env.HARNESS_RUNTIME_BIN || join(vendorDirectory, 'harness-runtime.sh'), gate: process.env.HARNESS_APPROVAL_GATE_BIN || join(vendorDirectory, 'harness-approval-gate.sh'), runtimeBundled: !process.env.HARNESS_RUNTIME_BIN, gateBundled: !process.env.HARNESS_APPROVAL_GATE_BIN };
}
export function bundleIntegrity() {
  try {
    const provenance = JSON.parse(readFileSync(join(vendorDirectory, 'provenance.json'), 'utf8'));
    const expected = ['harness-runtime.sh', 'harness-approval-gate.sh'];
    return provenance.revision === 'e8e7050ef4481dc64e3e37a2796e55f4c26e767c' && provenance.files.length === expected.length && expected.every(path => {
      const entry = provenance.files.find(file => file.path === path);
      return entry && entry.sha256 === createHash('sha256').update(readFileSync(join(vendorDirectory, path))).digest('hex');
    });
  } catch { return false; }
}
function executable(command) {
  return (command.includes('/') ? [command] : (process.env.PATH || '').split(delimiter).map(path => join(path, command))).some(path => { try { accessSync(path, constants.X_OK); return true; } catch { return false; } });
}
function probe(command, args, predicate) {
  const result = spawnSync(command, args, { encoding: 'utf8', timeout: 5000, maxBuffer: 65536 });
  return !result.error && result.status === 0 && predicate((result.stdout || '').trim());
}
export function preflight() {
  const selected = governance();
  const checks = [
    { id: 'platform', ok: ['darwin', 'linux'].includes(process.platform), message: 'Use macOS or Linux with a local filesystem.' },
    { id: 'node', ok: Number(process.versions.node.split('.')[0]) >= 22, message: 'Install Node.js 22 or later.' },
    { id: 'bash', ok: probe(selected.bash, ['-c', 'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"'], output => Number(output) >= 3.2), message: 'Use Bash 3.2+ (included with macOS), or set AGENTIC_GRILLING_BASH_BIN.' },
    { id: 'python', ok: probe(process.env.AGENTIC_GRILLING_PYTHON_BIN || 'python3', ['-c', 'import sys,fcntl; print(sys.version_info.major)'], output => output === '3'), message: 'Install Python 3 with the standard fcntl module, or set AGENTIC_GRILLING_PYTHON_BIN.' },
    { id: 'jq', ok: probe('jq', ['--version'], output => /^jq-/.test(output)), message: 'Install jq and put it on PATH.' },
    { id: 'governance_integrity', ok: bundleIntegrity(), message: 'Reinstall the complete skill if a bundled governance file is missing or changed.' }
  ];
  for (const [id, bundled, command] of [['runtime_override', selected.runtimeBundled, selected.runtime], ['gate_override', selected.gateBundled, selected.gate]]) {
    if (!bundled) checks.push({ id, ok: executable(command), message: 'Make the explicitly configured governance executable available, or unset its override to use the bundle.' });
  }
  const ok = checks.every(check => check.ok);
  return { ok, ...(ok ? {} : { errorCode: 'PREFLIGHT_FAILED' }), checks };
}
