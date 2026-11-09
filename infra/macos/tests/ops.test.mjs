import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, readFile, writeFile, mkdir, stat, symlink, rm, readlink, realpath, rename} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';

const temporary = async t => { const dir = await mkdtemp(path.join(os.tmpdir(), 'leafhour-ops-')); t.after(() => rm(dir, {recursive: true, force: true})); return dir; };
const load = () => import('../operations.mjs');
const runCli = (...args) => promisify(execFile)(process.execPath,
  [fileURLToPath(new URL('../leafhourctl.mjs', import.meta.url)), ...args], {timeout: 5000});

test('documented build checksum options reach the default dry-run without changing files', async t => {
  const dir = await temporary(t), out = path.join(dir, 'build');
  const {stdout} = await runCli('build', '--repo', dir, '--source-commit', 'a'.repeat(40),
    '--out', out, '--node-archive', path.join(dir, 'node.tar.gz'), '--node-version', '22.23.2',
    '--node-sha256', 'b'.repeat(64), '--caddy', path.join(dir, 'caddy'), '--caddy-sha256', 'c'.repeat(64));
  assert.deepEqual(JSON.parse(stdout), {action: 'build', sourceCommit: 'a'.repeat(40), out, execution: 'requires --apply'});
  await assert.rejects(stat(out), {code: 'ENOENT'});
});

test('CLI verifies the actual pinned manifest and still rejects a different checksum', async t => {
  const {writeManifest} = await load(), dir = await temporary(t), sourceCommit = 'a'.repeat(40);
  await writeFile(path.join(dir, 'server.mjs'), 'export {};');
  await writeManifest(dir, {sourceCommit, target: 'darwin-arm64', protocol: 1, buildId: 'synthetic-cli-contract'});
  const sha = createHash('sha256').update(await readFile(path.join(dir, 'manifest.json'))).digest('hex');
  const args = ['verify', '--artifact', dir, '--expected-commit', sourceCommit, '--manifest-sha256'];
  assert.deepEqual(JSON.parse((await runCli(...args, sha)).stdout), {verified: true, sourceCommit, buildId: 'synthetic-cli-contract'});
  await assert.rejects(runCli(...args, '0'.repeat(64)), error => /Manifest digest mismatch/.test(error.stderr));
});

test('checksum option support retains named-option syntax checks', async () => {
  for (const option of ['repo', '--node_sha256', '--node-sha256=value', '--Node-sha256']) {
    await assert.rejects(runCli('build', option, 'value'), error => /Use named options only/.test(error.stderr));
  }
});

test('a copied runtime survives artifact moves and removal of every earlier source', async t => {
  const {copyArtifactTree, writeManifest, verifyArtifact} = await load();
  const root = await realpath(await temporary(t)), runtime = path.join(root, 'downloaded-runtime');
  await mkdir(path.join(runtime, 'bin'), {recursive: true}); await mkdir(path.join(runtime, 'lib'));
  await writeFile(path.join(runtime, 'lib', 'npm-cli.mjs'), 'export const synthetic = true;');
  await symlink('../lib/npm-cli.mjs', path.join(runtime, 'bin', 'npm'));
  const artifact = path.join(root, 'artifact'); await mkdir(artifact);
  await copyArtifactTree(runtime, path.join(artifact, 'runtime'));
  await writeManifest(artifact, {sourceCommit: 'a'.repeat(40), target: 'darwin-arm64', protocol: 1});
  const digest = createHash('sha256').update(await readFile(path.join(artifact, 'manifest.json'))).digest('hex');
  const staged = path.join(root, 'staged'), partial = path.join(root, 'release.partial');
  await copyArtifactTree(artifact, staged); await copyArtifactTree(staged, partial);
  const installedRuntime = path.join(root, 'installed-runtime');
  await copyArtifactTree(path.join(partial, 'runtime'), installedRuntime);
  const release = path.join(root, 'release'); await rename(partial, release);
  for (const old of [runtime, artifact, staged]) await rm(old, {recursive: true});
  await verifyArtifact(release, 'a'.repeat(40), digest);
  for (const current of [path.join(release, 'runtime'), installedRuntime]) {
    assert.equal(await readlink(path.join(current, 'bin', 'npm')), '../lib/npm-cli.mjs');
    assert.equal(await readFile(path.join(current, 'bin', 'npm'), 'utf8'), 'export const synthetic = true;');
  }
  await assert.rejects(copyArtifactTree(path.join(release, 'runtime'), installedRuntime));
  assert.equal(await readFile(path.join(installedRuntime, 'bin', 'npm'), 'utf8'), 'export const synthetic = true;');
});

test('a legitimate artifact root alias retains the same verified internal relative link', async t => {
  const {writeManifest, verifyArtifact} = await load(); const root = await realpath(await temporary(t));
  const artifact = path.join(root, 'real-artifact'); await mkdir(artifact);
  await writeFile(path.join(artifact, 'target'), 'synthetic'); await symlink('target', path.join(artifact, 'link'));
  await writeManifest(artifact, {sourceCommit: 'a'.repeat(40), target: 'darwin-arm64', protocol: 1});
  const alias = path.join(root, 'artifact-alias'); await symlink('real-artifact', alias);
  assert.equal((await verifyArtifact(alias)).sourceCommit, 'a'.repeat(40));
});

test('tree copies preserve rejection of absolute, sibling-prefix and chained escapes', async t => {
  const {copyArtifactTree, writeManifest} = await load(); const root = await realpath(await temporary(t));
  const outside = path.join(root, 'artifact-sibling-prefix-other'); await mkdir(outside); await writeFile(path.join(outside, 'private'), 'retain');
  for (const kind of ['absolute-inside', 'sibling-prefix', 'chained']) {
    const source = path.join(root, 'artifact-' + kind), destination = source + '-copy'; await mkdir(source);
    await writeFile(path.join(source, 'inside'), 'synthetic');
    if (kind === 'absolute-inside') await symlink(path.join(source, 'inside'), path.join(source, 'bad'));
    else {
      await symlink('../artifact-sibling-prefix-other/private', path.join(source, 'bad'));
      if (kind === 'chained') await symlink('bad', path.join(source, 'second'));
    }
    await assert.rejects(writeManifest(source, {sourceCommit: 'a'.repeat(40)}), /symlink/);
    await copyArtifactTree(source, destination);
    await assert.rejects(writeManifest(destination, {sourceCommit: 'a'.repeat(40)}), /symlink/);
  }
  assert.equal(await readFile(path.join(outside, 'private'), 'utf8'), 'retain');
});

test('Serve addition preserves every unrelated port, Funnel and unknown future setting', async t => {
  const {tailscaleAdd, tailscaleRemove} = await load();
  const dir = await temporary(t);
  const original = {TCP: {'443': {HTTPS: true}}, Web: {'host:443': {Handlers: {'/': {Proxy: 'http://127.0.0.1:9000'}}}}, AllowFunnel: {'host:443': true}, Future: {keep: [1, 2]}};
  let current = structuredClone(original); const calls = [];
  const run = async (_, args) => { calls.push(args); if (args[1] === 'status') return JSON.stringify(current); if (args.at(-1) === 'off') { delete current.TCP['19443']; delete current.Web['host:19443']; } else { current.TCP['19443'] = {HTTPS: true}; current.Web['host:19443'] = {Handlers: {'/': {Proxy: 'http://127.0.0.1:18330'}}}; } return ''; };
  const receipt = path.join(dir, 'serve.json');
  await tailscaleAdd({receipt, hostname: 'host', run});
  assert.deepEqual(current.AllowFunnel, original.AllowFunnel);
  assert.equal((await stat(receipt)).mode & 0o777, 0o600);
  current.Future.concurrent = true;
  await tailscaleRemove({receipt, run});
  assert.deepEqual(current, {...original, Future: {...original.Future, concurrent: true}});
  assert.ok(!calls.flat().some(x => ['reset', 'set-config', 'funnel'].includes(x)));
});

test('Serve fails closed on an occupied port and changed owned entry', async t => {
  const {tailscaleAdd, tailscaleRemove} = await load(); const dir = await temporary(t);
  let current = {TCP: {'19443': {HTTPS: true}}, Web: {'host:19443': {Handlers: {'/': {Proxy: 'http://other'}}}}};
  const run = async (_, args) => args[1] === 'status' ? JSON.stringify(current) : assert.fail('must not mutate');
  await assert.rejects(tailscaleAdd({receipt: path.join(dir, 'occupied.json'), hostname: 'host', run}), /occupied/);
  await writeFile(path.join(dir, 'changed.json'), JSON.stringify({hostname: 'host', added: {TCP: {HTTPS: true}, Web: {Handlers: {'/': {Proxy: 'http://127.0.0.1:18330'}}}}}), {mode: 0o600});
  await assert.rejects(tailscaleRemove({receipt: path.join(dir, 'changed.json'), run}), /changed/);
});

test('artifact verifier detects tampering, extra files and unsafe symlinks', async t => {
  const {writeManifest, verifyArtifact} = await load(); const dir = await temporary(t);
  await mkdir(path.join(dir, 'app')); await writeFile(path.join(dir, 'app', 'server.mjs'), 'export {};');
  await writeManifest(dir, {sourceCommit: 'a'.repeat(40), target: 'darwin-arm64', protocol: 1});
  assert.equal((await verifyArtifact(dir)).sourceCommit, 'a'.repeat(40));
  await writeFile(path.join(dir, 'app', 'server.mjs'), 'changed');
  await assert.rejects(verifyArtifact(dir), /digest/);
  await writeFile(path.join(dir, 'app', 'server.mjs'), 'export {};'); await writeFile(path.join(dir, '.env'), 'private');
  await assert.rejects(verifyArtifact(dir), /unlisted|secret/);
  await rm(path.join(dir, '.env')); await symlink('/etc/hosts', path.join(dir, 'escape'));
  await assert.rejects(verifyArtifact(dir), /symlink/);
});

test('failed post-activation cleanup freezes candidate before restoring previous execution', async t => {
  const {cutover} = await load(); const dir = await temporary(t); const calls = [];
  const hooks = Object.fromEntries(['verifyCandidate', 'pauseOldAgent', 'waitOldAgentDrained', 'validateProxy', 'reloadProxy', 'verifyProxy', 'startNewAgent', 'freezeCandidate', 'rollbackProxy', 'resumeOldAgent'].map(name => [name, async () => calls.push(name)]));
  hooks.stopOldApi = async () => { throw Error('cleanup failed'); };
  await assert.rejects(cutover({root: dir, candidate: {id: 'new'}, previous: {id: 'old'}, hooks}), /cleanup failed/);
  assert.ok(calls.indexOf('freezeCandidate') > calls.indexOf('startNewAgent'));
  assert.ok(calls.indexOf('freezeCandidate') < calls.indexOf('rollbackProxy'));
  assert.ok(calls.indexOf('rollbackProxy') < calls.indexOf('resumeOldAgent'));
});

test('private configuration rejects permissive files and provider keys on API', async t => {
  const {readPrivateJson, serviceEnvironment} = await load(); const dir = await temporary(t); const file = path.join(dir, 'config.json');
  await writeFile(file, '{}', {mode: 0o644}); await assert.rejects(readPrivateJson(file), /permissions/);
  const config = {root: dir, mode: 'user-trial', apiEnv: {DEEPSEEK_API_KEY: 'synthetic-test-only'}};
  assert.throws(() => serviceEnvironment(config, 'api', {release: dir, apiPort: 18331, socket: path.join(dir, 'ipc.sock')}), /provider/);
});

test('launchd specifications separate system identities and keep secrets outside arguments', async () => {
  const {launchdPlist} = await load(); const config = {root: '/Library/Application Support/Leafhour', mode: 'system-service'};
  const plist = launchdPlist(config, 'api', 'candidate');
  assert.match(plist, /_leafhour_api/); assert.match(plist, /ExitTimeOut/); assert.match(plist, /candidate/);
  assert.ok(!plist.includes('API_KEY')); assert.ok(!plist.includes('<key>EnvironmentVariables</key>'));
  assert.throws(() => launchdPlist({...config, mode: 'guessed'}, 'api', 'candidate'), /mode/);
});

test('candidate slot names cannot overwrite environment or active proxy configuration', async () => {
  const {validSlot} = await load();
  for (const id of ['env', 'active', 'frontdoor', 'instance']) assert.throws(() => validSlot(id), /reserved/);
  assert.equal(validSlot('slot-a'), 'slot-a');
});

test('cutover persists recovery state, drains before route change and verifies before resuming', async t => {
  const {cutover} = await load(); const dir = await temporary(t); const calls = [];
  const hooks = Object.fromEntries(['verifyCandidate', 'pauseOldAgent', 'waitOldAgentDrained', 'validateProxy', 'reloadProxy', 'verifyProxy', 'startNewAgent', 'stopOldApi'].map(name => [name, async () => calls.push(name)]));
  await cutover({root: dir, candidate: {id: 'new'}, previous: {id: 'old'}, hooks});
  assert.deepEqual(calls, ['verifyCandidate', 'pauseOldAgent', 'waitOldAgentDrained', 'validateProxy', 'reloadProxy', 'verifyProxy', 'startNewAgent', 'stopOldApi']);
  assert.equal(JSON.parse(await readFile(path.join(dir, 'state', 'deployment.json'))).phase, 'active');
});

test('cutover failure after reload rolls proxy back and never starts new Agent', async t => {
  const {cutover} = await load(); const dir = await temporary(t); const calls = [];
  const hooks = Object.fromEntries(['verifyCandidate', 'pauseOldAgent', 'waitOldAgentDrained', 'validateProxy', 'reloadProxy', 'startNewAgent', 'stopOldApi', 'rollbackProxy', 'resumeOldAgent'].map(name => [name, async () => calls.push(name)]));
  hooks.verifyProxy = async () => { throw Error('synthetic failure'); };
  await assert.rejects(cutover({root: dir, candidate: {id: 'new'}, previous: {id: 'old'}, hooks}), /synthetic failure/);
  assert.ok(calls.includes('rollbackProxy')); assert.ok(calls.includes('resumeOldAgent')); assert.ok(!calls.includes('startNewAgent'));
  assert.equal(JSON.parse(await readFile(path.join(dir, 'state', 'deployment.json'))).phase, 'rollback');
});
