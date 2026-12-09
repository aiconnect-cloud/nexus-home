import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { config, request } from './nexus-bridge.mjs';

test('installed CLI runs through real and symlinked skill paths', t => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-bridge-symlink-')));
  t.after(() => fs.rmSync(root, { force: true, recursive: true }));
  const skill = fileURLToPath(new URL('../', import.meta.url));
  fs.symlinkSync(skill, path.join(root, 'skill'), 'dir');
  fs.symlinkSync(path.dirname(skill), path.join(root, 'skills'), 'dir');
  fs.symlinkSync(path.join(skill, 'scripts/nexus-bridge.mjs'), path.join(root, 'cli.mjs'));
  const entries = [path.join(skill, 'scripts/nexus-bridge.mjs'),
    path.join(root, 'skill/scripts/nexus-bridge.mjs'),
    path.join(root, 'skills', path.basename(skill), 'scripts/nexus-bridge.mjs'),
    path.join(root, 'cli.mjs')];
  for (const entry of entries) {
    for (const args of [['status'], ['request', 'canvas', 'Smoke']]) {
      const result = spawnSync(process.execPath, [path.relative(root, entry), ...args], {
        cwd: root, encoding: 'utf8', timeout: 5000,
        env: { ...process.env, XDG_CONFIG_HOME: root, XDG_STATE_HOME: root,
          NEXUS_BRIDGE_CONFIG: path.join(root, 'absent.json'), HARNESS_DRY_RUN: '1' }
      });
      assert.equal(result.status, 0, result.stderr);
      assert.equal(result.stderr, '');
      assert.equal(JSON.parse(result.stdout).status, args[0] === 'status' ? 'idle' : 'dry-run');
    }
  }
  assert.equal(fs.existsSync(path.join(root, 'nexus-bridge')), false);
});

test('installed skill dry-run validates the request without IO', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-bridge-smoke-'));
  try {
    const settings = config({ XDG_CONFIG_HOME: root, XDG_STATE_HOME: root, HARNESS_DRY_RUN: '1' });
    assert.equal(settings.messagingUrl, 'https://messaging.nexusagents.co');
    assert.deepEqual(settings.apps, { docs: 'https://docs.nexusagents.co', canvas: 'https://canvas.nexusagents.co', board: 'https://board.nexusagents.co' });
    assert.equal(settings.agentId, 'nexus-bridge-agent');
    const forbidden = () => assert.fail('dry-run performed an external operation');
    for (const app of ['docs', 'canvas', 'board']) {
      const plan = await request(app, 'Smoke', settings, { fetch: forbidden, open: forbidden });
      assert.equal(plan.status, 'dry-run');
      assert.equal(plan.timeoutSeconds, 120);
    }
    assert.equal(fs.existsSync(settings.stateDir), false);
    await assert.rejects(request('unknown', 'Smoke', settings), /invalid_request/);
  } finally { fs.rmSync(root, { force: true, recursive: true }); }
});

test('installed config merges XDG settings and preserves explicit file and env precedence', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'nexus-bridge-config-'));
  t.after(() => fs.rmSync(root, { force: true, recursive: true }));
  const env = { XDG_CONFIG_HOME: root, XDG_STATE_HOME: root };
  fs.mkdirSync(path.join(root, 'nexus-bridge'));
  fs.writeFileSync(path.join(root, 'nexus-bridge/config.json'), JSON.stringify({
    agentId: 'xdg-agent', messagingUrl: 'https://xdg.example.test', apps: { extra: 'https://extra.example.test' }
  }));
  const xdg = config(env);
  assert.equal(xdg.agentId, 'xdg-agent');
  assert.equal(xdg.messagingUrl, 'https://xdg.example.test');
  assert.deepEqual(xdg.apps, { docs: 'https://docs.nexusagents.co', canvas: 'https://canvas.nexusagents.co', board: 'https://board.nexusagents.co', extra: 'https://extra.example.test' });
  const file = path.join(root, 'custom.json');
  fs.writeFileSync(file, JSON.stringify({
    agentId: 'file-agent', messagingUrl: 'https://file.example.test', apps: { docs: 'https://docs.example.test' }
  }));
  const explicit = config({ ...env, NEXUS_BRIDGE_CONFIG: file });
  assert.equal(explicit.agentId, 'file-agent');
  assert.equal(explicit.messagingUrl, 'https://file.example.test');
  assert.deepEqual(explicit.apps, { docs: 'https://docs.example.test', canvas: 'https://canvas.nexusagents.co', board: 'https://board.nexusagents.co' });
  const overridden = config({ ...env, NEXUS_BRIDGE_CONFIG: file,
    NEXUS_BRIDGE_AGENT_ID: 'env-agent', NEXUS_BRIDGE_MESSAGING_URL: 'https://env.example.test' });
  assert.equal(overridden.agentId, 'env-agent');
  assert.equal(overridden.messagingUrl, 'https://env.example.test');
  assert.deepEqual(overridden.apps, explicit.apps);
});
