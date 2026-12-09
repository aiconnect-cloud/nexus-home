#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { homedir } from 'node:os';

const args = process.argv.slice(2);
const operation = args[0] === '--ns' ? args[2] : args[0];
const mutates = ['init', 'audit', 'checkpoint'].includes(operation) && !process.env.HARNESS_DRY_RUN;
const lock = join(process.env.XDG_STATE_HOME || join(homedir(), '.local/state'), 'agentic-grilling', 'mutexes', 'runtime.lock');
try {
  const command = process.env.AG_REAL_RUNTIME || 'harness-runtime';
  const runtimeCommand = process.env.AG_RUNTIME_BASH || command;
  const runtimeArgs = process.env.AG_RUNTIME_BASH ? [command, ...args] : args;
  const executable = mutates ? process.env.AGENTIC_GRILLING_PYTHON_BIN || 'python3' : runtimeCommand;
  const arguments_ = mutates ? [join(dirname(fileURLToPath(import.meta.url)), 'with-lock.py'), lock, 'RUNTIME_BUSY', runtimeCommand, ...runtimeArgs] : runtimeArgs;
  const result = spawnSync(executable, arguments_, { env: process.env, encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
  if (result.error?.code === 'ENOENT') throw new Error(mutates ? 'LOCK_RUNTIME_UNAVAILABLE' : 'HARNESS_UNAVAILABLE');
  let value;
  try { value = JSON.parse(result.stdout || ''); } catch { throw new Error('HARNESS_INVALID'); }
  if (result.error || result.status !== 0 || value?.ok !== true) {
    const error = new Error(value?.errorCode || 'HARNESS_FAILED');
    throw error;
  }
  process.stdout.write(JSON.stringify(value) + '\n');
} catch (error) {
  if (process.env.AG_RUNTIME_FAILURE_FILE && operation !== 'emit') {
    try { writeFileSync(process.env.AG_RUNTIME_FAILURE_FILE, 'runtime failure\n', { flag: 'a', mode: 0o600 }); } catch { /* The parent still receives a failed process verdict. */ }
  }
  process.stdout.write(JSON.stringify({ ok: false, errorCode: error.message || 'HARNESS_FAILED' }) + '\n');
  process.exitCode = 1;
}
