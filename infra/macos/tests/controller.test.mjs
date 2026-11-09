import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {mkdtemp, mkdir, writeFile, readFile, stat, realpath, rm, symlink, readlink, lstat} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import os from 'node:os';
import path from 'node:path';

test('Mac ARM publication keeps a relative runtime link after its staged artifact is removed',
  {skip: process.platform !== 'darwin' || process.arch !== 'arm64'}, async t => {
    const {initialize, publishArtifact} = await import('../controller.mjs');
    const {writeManifest, verifyArtifact} = await import('../operations.mjs');
    const home = await realpath(await mkdtemp(path.join(os.tmpdir(), 'leafhour-publish-')));
    t.after(() => rm(home, {recursive: true, force: true}));
    const root = path.join(home, 'Services', 'Leafhour'), artifact = path.join(home, 'artifact');
    const runtimeId = 'synthetic-runtime', sourceCommit = 'a'.repeat(40);
    await initialize({root, home, mode: 'user-trial', runtimeId, dryRun: false});
    await mkdir(path.join(artifact, 'runtime', 'bin'), {recursive: true});
    await mkdir(path.join(artifact, 'runtime', 'lib'));
    await writeFile(path.join(artifact, 'runtime', 'bin', 'node'), 'synthetic; never executed');
    await writeFile(path.join(artifact, 'runtime', 'lib', 'npm-cli.mjs'), 'synthetic cli');
    await symlink('../lib/npm-cli.mjs', path.join(artifact, 'runtime', 'bin', 'npm'));
    await writeManifest(artifact, {sourceCommit, target: 'darwin-arm64', protocol: 1,
      buildId: 'synthetic-release', runtime: {id: runtimeId}});
    const manifestSha256 = createHash('sha256').update(await readFile(path.join(artifact, 'manifest.json'))).digest('hex');
    const alias = path.join(home, 'artifact-alias'); await symlink(artifact, alias);
    const published = await publishArtifact({root, artifact: alias, expectedCommit: sourceCommit, manifestSha256, dryRun: false});
    assert.equal((await lstat(published.release)).isDirectory(), true);
    assert.equal((await stat(path.join(artifact, 'runtime', 'lib', 'npm-cli.mjs'))).mode & 0o777, 0o644);
    await rm(artifact, {recursive: true});
    await verifyArtifact(published.release, sourceCommit, manifestSha256);
    const installed = path.join(root, 'runtime', runtimeId, 'bin', 'npm');
    assert.equal(await readlink(installed), '../lib/npm-cli.mjs');
    assert.equal(await readFile(installed, 'utf8'), 'synthetic cli');
  });

test('Mac ARM publication rejects an existing runtime symlink without changing its external target',
  {skip: process.platform !== 'darwin' || process.arch !== 'arm64'}, async t => {
    const {initialize, publishArtifact} = await import('../controller.mjs');
    const {writeManifest, copyArtifactTree} = await import('../operations.mjs');
    const home = await realpath(await mkdtemp(path.join(os.tmpdir(), 'leafhour-runtime-link-')));
    t.after(() => rm(home, {recursive: true, force: true}));
    const root = path.join(home, 'Services', 'Leafhour'), artifact = path.join(home, 'artifact');
    const runtimeId = 'synthetic-runtime', sourceCommit = 'a'.repeat(40);
    await initialize({root, home, mode: 'user-trial', runtimeId, dryRun: false});
    await mkdir(path.join(artifact, 'runtime'), {recursive: true});
    await writeFile(path.join(artifact, 'runtime', 'retained'), 'synthetic external runtime');
    await writeManifest(artifact, {sourceCommit, target: 'darwin-arm64', protocol: 1,
      buildId: 'synthetic-release', runtime: {id: runtimeId}});
    const manifestSha256 = createHash('sha256').update(await readFile(path.join(artifact, 'manifest.json'))).digest('hex');
    const external = path.join(home, 'external-runtime'); await copyArtifactTree(path.join(artifact, 'runtime'), external);
    await symlink(external, path.join(root, 'runtime', runtimeId));
    await assert.rejects(publishArtifact({root, artifact, expectedCommit: sourceCommit, manifestSha256, dryRun: false}), /real directory/);
    assert.equal((await stat(path.join(external, 'retained'))).mode & 0o777, 0o644);
    assert.equal(await readFile(path.join(external, 'retained'), 'utf8'), 'synthetic external runtime');
  });

test('control uses a private socket and file token, waits for real inflight zero', async t => {
  const {control, waitDrained} = await import('../controller.mjs');
  const dir = await mkdtemp(path.join(os.tmpdir(), 'leafhour-ipc-')); t.after(() => rm(dir, {recursive: true, force: true}));
  const tokenFile = path.join(dir, 'token'); await writeFile(tokenFile, 'synthetic-token', {mode: 0o600});
  let polls = 0; const socket = path.join(dir, 'api.sock');
  const server = http.createServer(async (req, res) => {
    assert.equal(req.url, '/internal/v1/control'); assert.equal(req.method, 'POST'); assert.equal(req.headers.authorization, 'Bearer synthetic-token');
    let body = ''; for await (const chunk of req) body += chunk; const data = JSON.parse(body);
    res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify({paused: data.paused ?? true, inflight: ++polls < 3 ? 1 : 0, queued: 2, needsReconciliation: 0}));
  });
  await new Promise(resolve => server.listen(socket, resolve)); t.after(() => new Promise(resolve => server.close(resolve)));
  assert.equal((await control({socket, tokenFile}, true)).paused, true);
  await waitDrained({socket, tokenFile}, {timeoutMs: 1000, intervalMs: 1}); assert.equal(polls, 3);
});

test('version checker rejects a healthy wrong source and drain rejects unconfirmed work', async () => {
  const {checkVersion, waitDrained} = await import('../controller.mjs');
  const server = http.createServer((_, res) => { res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify({module: 'api', sourceCommit: 'b'.repeat(40), protocol: 1})); });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  try { await assert.rejects(checkVersion(`http://127.0.0.1:${server.address().port}`, 'api', 'a'.repeat(40)), /version/); } finally { await new Promise(resolve => server.close(resolve)); }
  await assert.rejects(waitDrained({}, {timeoutMs: 5, intervalMs: 1, query: async () => ({paused: true, inflight: 1})}), /drain/);
});

test('trial initialization stays in a fresh private layout and never overwrites credentials', async t => {
  if (process.getuid() === 0) t.mock.method(process, 'getuid', () => 1);
  const {initialize} = await import('../controller.mjs');
  const home = await realpath(await mkdtemp(path.join(os.tmpdir(), 'leafhour-trial-'))); t.after(() => rm(home, {recursive: true, force: true}));
  const root = path.join(home, 'Services', 'Leafhour');
  const result = await initialize({root, mode: 'user-trial', runtimeId: 'node-test', home, dryRun: false});
  assert.equal(result.mode, 'user-trial'); assert.equal((await stat(path.join(root, 'config', 'ipc', 'agent-token'))).mode & 0o777, 0o600);
  assert.equal((await readFile(path.join(root, 'config', 'ipc', 'agent-token'), 'utf8')).trim().length, 64);
  await assert.rejects(initialize({root, mode: 'user-trial', runtimeId: 'different', home, dryRun: false}), /already initialized/);
  await assert.rejects(initialize({root: path.join(home, 'outside'), mode: 'user-trial', runtimeId: 'node-test', home}), /Services/);
});

test('trial initialization rejects root and the caller mock restores its original identity', async t => {
  const {initialize} = await import('../controller.mjs');
  const home = await realpath(await mkdtemp(path.join(os.tmpdir(), 'leafhour-root-trial-'))); t.after(() => rm(home, {recursive: true, force: true}));
  const root = path.join(home, 'Services', 'Leafhour');
  const original = process.getuid; const caller = t.mock.method(process, 'getuid', () => 0);
  try {
    await assert.rejects(initialize({root, home, mode: 'user-trial', runtimeId: 'node-test', dryRun: false}), /User trial must be below the current user Services directory/);
    await assert.rejects(stat(root), {code: 'ENOENT'});
  } finally { caller.mock.restore(); }
  assert.equal(process.getuid, original);
});

test('stopping a slot removes only its own launchd registration file so it cannot return on reboot', async t => {
  const {service} = await import('../controller.mjs'); const home = await mkdtemp(path.join(os.tmpdir(), 'leafhour-launchctl-')); t.after(() => rm(home, {recursive: true, force: true}));
  const directory = path.join(home, 'Library', 'LaunchAgents'); await mkdir(directory, {recursive: true});
  const other = path.join(directory, 'com.example.other.plist'); await writeFile(other, 'retain'); let present = false;
  const run = async (_, args) => { if (args[0] === 'print' && !present) throw Error('not registered'); if (args[0] === 'bootstrap') present = true; if (args[0] === 'bootout') present = false; return ''; };
  const config = {mode: 'user-trial', root: path.join(home, 'Services', 'Leafhour'), home, runtimeId: 'test'};
  const file = path.join(directory, 'com.getyak.leafhour.agent.slot-a.plist');
  await service(config, 'agent', 'slot-a', 'start', run); assert.equal(present, true); assert.match(await readFile(file, 'utf8'), /slot-a/);
  await service(config, 'agent', 'slot-a', 'stop', run); assert.equal(present, false); await assert.rejects(stat(file), {code: 'ENOENT'});
  assert.equal(await readFile(other, 'utf8'), 'retain'); await service(config, 'agent', 'slot-a', 'start', run); assert.equal(present, true);
});
