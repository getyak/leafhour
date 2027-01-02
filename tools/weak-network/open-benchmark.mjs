import http from 'node:http';
import {spawn} from 'node:child_process';
import {mkdir, writeFile, readFile} from 'node:fs/promises';
import path from 'node:path';
import {randomUUID} from 'node:crypto';
import {buildFixture, createFixtureServer, MAX_TARGET_CHAPTER_BYTES} from './fixture.mjs';

const options = {};
for (let index = 2; index < process.argv.length; index++) {
  const key = process.argv[index];
  if (!key.startsWith('--')) continue;
  const name = key.slice(2);
  const next = process.argv[index + 1];
  if (!next || next.startsWith('--')) options[name] = true;
  else { options[name] = next; index++; }
}
const platform = options.platform || 'mac';
const binary = options.binary;
const simulator = options.sim || 'booted';
const workdir = options.workdir;
const iterations = Number(options.iterations || 20);
const bytesPerSecond = 3_000_000 / 8;
const rttMs = 150;
if (!binary || !workdir) {
  console.error('usage: node tools/weak-network/open-benchmark.mjs --platform mac|ios --binary <path> --workdir <dir> [--sim <udid>] [--iterations 20]');
  process.exit(2);
}
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
async function listen(server) {
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  return server.address().port;
}
function close(server) { return new Promise(resolve => { try { server.closeAllConnections?.(); server.close(() => resolve()); } catch { resolve(); } }); }

function createProxy(fixturePort) {
  const state = { requests: [] };
  const server = http.createServer((request, response) => {
    const url = new URL(request.url, 'http://proxy.invalid');
    const upstream = http.request({host: '127.0.0.1', port: fixturePort, path: request.url, method: request.method, headers: request.headers}, reply => {
      const chunks = [];
      reply.on('data', chunk => chunks.push(chunk));
      reply.on('end', () => {
        const body = Buffer.concat(chunks);
        state.requests.push({path: url.pathname, bytes: body.length, status: reply.statusCode});
        response.writeHead(reply.statusCode || 200, {
          'Content-Type': reply.headers['content-type'] || 'application/octet-stream', 'Content-Length': body.length
        });
        const startAt = Date.now() + rttMs;
        let sent = 0, timer = null, closed = false;
        const finish = () => { if (!closed) { closed = true; if (timer) clearTimeout(timer); } };
        response.on('close', finish);
        const pump = () => {
          timer = null;
          if (response.destroyed || closed) { finish(); return; }
          const now = Date.now();
          if (now < startAt) { timer = setTimeout(pump, Math.max(1, startAt - now)); return; }
          const allowed = Math.min(body.length, Math.floor((now - startAt) / 1000 * bytesPerSecond));
          if (allowed > sent) { response.write(body.subarray(sent, allowed)); sent = allowed; }
          if (sent >= body.length) { response.end(); finish(); return; }
          timer = setTimeout(pump, 8);
        };
        timer = setTimeout(pump, rttMs);
      });
    });
    upstream.on('error', () => { try { if (!response.headersSent) { response.writeHead(502); response.end(); } else response.destroy(); } catch {} });
    request.on('error', () => {});
    upstream.end();
  });
  return { server, state };
}

function percentile(sorted, ratio) {
  if (!sorted.length) return 0;
  return sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * ratio) - 1)];
}
function spawnProbe(args) {
  const command = platform === 'ios' ? 'xcrun' : binary;
  const commandArgs = platform === 'ios' ? ['simctl', 'spawn', simulator, binary, ...args] : args;
  return new Promise((resolve, reject) => {
    const child = spawn(command, commandArgs, {stdio: ['ignore', 'pipe', 'pipe']});
    let stdout = '', stderr = '';
    child.stdout.on('data', chunk => { stdout += chunk; });
    child.stderr.on('data', chunk => { stderr += chunk; });
    child.on('exit', code => { if (code === 0) resolve({stdout, stderr}); else reject(new Error('probe exit ' + code + ': ' + stderr.slice(-500))); });
  });
}

const fixture = buildFixture();
const fixtureServer = createFixtureServer(fixture);
const fixturePort = await listen(fixtureServer);
const proxy = createProxy(fixturePort);
const proxyPort = await listen(proxy.server);
await mkdir(workdir, {recursive: true});
const owner = randomUUID();
const common = ['--base', 'http://127.0.0.1:' + proxyPort, '--owner', owner,
  '--book', fixture.bookId, '--version', fixture.contentVersion];
const coldResultPath = path.join(workdir, 'open-cold-' + platform + '.json');
const reopenResultPath = path.join(workdir, 'open-reopen-' + platform + '.json');
try {
  await spawnProbe(['open', '--mode', 'cold', '--root', path.join(workdir, 'cold-root-' + platform),
    ...common, '--iterations', String(iterations), '--result', coldResultPath]);
  const cold = JSON.parse(await readFile(coldResultPath, 'utf8'));
  const coldRequests = proxy.state.requests.slice();
  const coldBytes = coldRequests.reduce((sum, row) => sum + row.bytes, 0);
  const coldNative = coldRequests.filter(row => row.path.includes('/native-copy'));

  await spawnProbe(['open', '--mode', 'reopen', '--prepare-only', '--root', path.join(workdir, 'reopen-root-' + platform),
    ...common, '--iterations', '1', '--result', path.join(workdir, 'reopen-prepare-' + platform + '.json')]);
  proxy.state.requests.length = 0;
  await spawnProbe(['open', '--mode', 'reopen', '--root', path.join(workdir, 'reopen-root-' + platform),
    ...common, '--iterations', String(iterations), '--result', reopenResultPath]);
  const reopen = JSON.parse(await readFile(reopenResultPath, 'utf8'));
  const reopenRequests = proxy.state.requests.slice();

  const coldSorted = [...cold.durationsMs].sort((a, b) => a - b);
  const reopenSorted = [...reopen.durationsMs].sort((a, b) => a - b);
  const fullSorted = [...(reopen.fullVerifyDurationsMs || [])].sort((a, b) => a - b);
  const maxChapterResponse = Math.max(0, ...coldRequests.map(row => row.bytes));
  const summary = {
    platform, iterations, bytesPerSecond, rttMs,
    fixture: {compressedBytes: fixture.plan.compressedBytes, targetChapterBytes: fixture.targetChapterBytes,
      targetChapterLimitBytes: MAX_TARGET_CHAPTER_BYTES, targetChapterResponseBytes: maxChapterResponse},
    cold: {
      durationsMs: cold.durationsMs, p50Ms: percentile(coldSorted, 0.5), p95Ms: percentile(coldSorted, 0.95),
      maxMs: coldSorted[coldSorted.length - 1] ?? 0, targetP95Ms: 2500,
      passed: percentile(coldSorted, 0.95) <= 2500,
      requestCount: coldRequests.length, totalResponseBytes: coldBytes,
      nativeCopyRequests: coldNative.length,
      requestPaths: [...new Set(coldRequests.map(row => row.path))],
      maxResponseBytes: maxChapterResponse
    },
    reopen: {
      durationsMs: reopen.durationsMs, p50Ms: percentile(reopenSorted, 0.5), p95Ms: percentile(reopenSorted, 0.95),
      maxMs: reopenSorted[reopenSorted.length - 1] ?? 0, targetP95Ms: 500,
      passed: percentile(reopenSorted, 0.95) <= 500,
      fullVerifyDurationsMs: reopen.fullVerifyDurationsMs,
      fullVerifyP50Ms: percentile(fullSorted, 0.5), fullVerifyP95Ms: percentile(fullSorted, 0.95),
      requestsDuringMeasuredIterations: reopenRequests.length,
      preparationRequestPaths: [...new Set(coldRequests.map(row => row.path))]
    }
  };
  await writeFile(path.join(workdir, 'open-' + platform + '.json'), JSON.stringify(summary, null, 2) + '\n');
  const csv = ['platform,mode,iteration,durationMs',
    ...cold.durationsMs.map((ms, index) => [platform, 'cold', index + 1, ms].join(',')),
    ...reopen.durationsMs.map((ms, index) => [platform, 'reopen', index + 1, ms].join(','))
  ].join('\n') + '\n';
  await writeFile(path.join(workdir, 'open-' + platform + '.csv'), csv);
  console.log(platform + ' cold p95=' + summary.cold.p95Ms.toFixed(1) + 'ms max=' + summary.cold.maxMs.toFixed(1) +
    'ms requests=' + coldRequests.length + ' maxResp=' + maxChapterResponse + 'B nativeCopy=' + coldNative.length);
  console.log(platform + ' reopen p95=' + summary.reopen.p95Ms.toFixed(1) + 'ms max=' + summary.reopen.maxMs.toFixed(1) +
    'ms fullVerifyP95=' + summary.reopen.fullVerifyP95Ms.toFixed(1) + 'ms measuredRequests=' + reopenRequests.length);
  if (!summary.cold.passed || !summary.reopen.passed || coldNative.length > 0 || maxChapterResponse > MAX_TARGET_CHAPTER_BYTES) {
    console.error('performance or target-chapter check failed');
    process.exitCode = 1;
  }
} finally {
  await close(proxy.server);
  await close(fixtureServer);
}
