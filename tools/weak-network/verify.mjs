import http from 'node:http';
import {spawn} from 'node:child_process';
import {mkdir, writeFile, readFile, rm, access} from 'node:fs/promises';
import {readFileSync, existsSync} from 'node:fs';
import path from 'node:path';
import {randomUUID} from 'node:crypto';
import {buildFixture, createFixtureServer, PART_BYTES} from './fixture.mjs';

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
const concurrency = Number(options.concurrency || 4);
const runsPerBreakpoint = Number(options.runs || 10);
const breakpoints = options.breakpoints ? options.breakpoints.split(',').map(Number) : [0.25, 0.5, 0.9];
const keepRuns = options.keep === true || options.keep === 'true';
const bytesPerSecond = 3_000_000 / 8; // 3 Mbps = 375,000 B/s
const rttMs = 150;
if (!binary || !workdir) {
  console.error('usage: node tools/weak-network/verify.mjs --platform mac|ios --binary <path> --workdir <dir> [--sim <udid>] [--runs 10] [--concurrency 4]');
  process.exit(2);
}

const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
async function listen(server) {
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  return server.address().port;
}
function close(server) {
  return new Promise(resolve => { try { server.closeAllConnections?.(); server.close(() => resolve()); } catch { resolve(); } });
}
async function fileExists(file) { try { await access(file); return true; } catch { return false; } }

function createProxy(fixturePort) {
  const state = {
    offline: false, threshold: Infinity, killed: false, attempts: [], current: null,
    archiveBytes: 0, onThreshold: null
  };
  const server = http.createServer((request, response) => {
    if (state.offline) { request.socket.destroy(); return; }
    const url = new URL(request.url, 'http://proxy.invalid');
    const attempt = state.current;
    const upstream = http.request({host: '127.0.0.1', port: fixturePort, path: request.url, method: request.method, headers: request.headers}, reply => {
      const chunks = [];
      reply.on('data', chunk => chunks.push(chunk));
      reply.on('end', () => {
        if (state.offline || response.destroyed) return;
        const body = Buffer.concat(chunks);
        const isPart = url.pathname.endsWith('/native-copy/part');
        const isPlan = url.pathname.endsWith('/native-copy');
        const isVerify = url.pathname.endsWith('/native-copy/verify');
        const offset = isPart ? Number(url.searchParams.get('offset')) : null;
        const record = {path: url.pathname, status: reply.statusCode, isPart, isPlan, isVerify, offset,
          bodyBytes: body.length, sentBytes: 0, startedAt: null, finishedAt: null};
        if (attempt) { attempt.requests.push(record); if (isPart) attempt.partOffsets.push(offset); }
        const startAt = Date.now() + rttMs;
        record.startedAt = Date.now();
        response.writeHead(reply.statusCode || 200, {
          'Content-Type': reply.headers['content-type'] || 'application/octet-stream',
          'Content-Length': body.length
        });
        let sent = 0, timer = null, closed = false;
        const cleanup = () => { if (timer) { clearTimeout(timer); timer = null; } };
        const finish = () => { if (!closed) { closed = true; cleanup(); } };
        response.on('close', finish);
        const pump = () => {
          timer = null;
          if (state.offline || response.destroyed || closed) { finish(); return; }
          const now = Date.now();
          if (now < startAt) { timer = setTimeout(pump, Math.max(1, startAt - now)); return; }
          const allowed = Math.min(body.length, Math.floor((now - startAt) / 1000 * bytesPerSecond));
          if (allowed > sent) {
            const slice = body.subarray(sent, allowed);
            sent = allowed;
            response.write(slice);
            record.sentBytes = sent;
            if (attempt) {
              attempt.totalBytes += slice.length;
              if (isPart) { attempt.archiveBytes += slice.length; state.archiveBytes += slice.length; }
            }
            if (isPart && state.archiveBytes >= state.threshold && !state.killed) {
              state.killed = true;
              state.threshold = Infinity;
              try { state.onThreshold?.(state.archiveBytes); } catch (error) { console.error('threshold callback failed', error); }
              state.offline = true;
              response.destroy();
              finish();
              return;
            }
          }
          if (sent >= body.length) {
            record.finishedAt = Date.now();
            response.end();
            finish();
            return;
          }
          timer = setTimeout(pump, 8);
        };
        timer = setTimeout(pump, rttMs);
      });
    });
    upstream.on('error', () => {
      if (!response.headersSent) { try { response.writeHead(502); response.end(); } catch {} } else response.destroy();
    });
    request.on('error', () => {});
    upstream.end();
  });
  return {
    server,
    snapshot: () => state,
    beginAttempt: () => {
      state.killed = false;
      const attempt = {archiveBytes: 0, totalBytes: 0, partOffsets: [], requests: []};
      state.attempts.push(attempt);
      state.current = attempt;
      return attempt;
    },
    resetThreshold: threshold => { state.threshold = threshold; state.killed = false; },
    setThresholdHandler: handler => { state.onThreshold = handler; },
    setOffline: offline => { state.offline = offline; },
    totals: () => ({
      archiveBytes: state.archiveBytes,
      attempts: state.attempts.map(attempt => ({
        archiveBytes: attempt.archiveBytes, totalBytes: attempt.totalBytes, partOffsets: attempt.partOffsets,
        requests: attempt.requests.map(row => ({path: row.path, status: row.status, offset: row.offset,
          bodyBytes: row.bodyBytes, sentBytes: row.sentBytes}))
      }))
    })
  };
}

function spawnWorker({rootParent, proxyPort, ownerID, fixture, resultPath, pidPath, start}) {
  const args = ['download', '--root', rootParent, '--base', 'http://127.0.0.1:' + proxyPort,
    '--owner', ownerID, '--book', fixture.bookId, '--version', fixture.contentVersion,
    '--result', resultPath, '--pidfile', pidPath];
  if (start) args.push('--start');
  const command = platform === 'ios' ? 'xcrun' : binary;
  const commandArgs = platform === 'ios' ? ['simctl', 'spawn', simulator, binary, ...args] : args;
  const child = spawn(command, commandArgs, {stdio: ['ignore', 'pipe', 'pipe']});
  let stdout = '', stderr = '';
  child.stdout.on('data', chunk => { stdout += chunk; });
  child.stderr.on('data', chunk => { stderr += chunk; });
  let exitResult = null;
  const exited = new Promise(resolve => child.on('exit', (code, signal) => { exitResult = {code, signal}; resolve(exitResult); }));
  return {
    child, exited,
    snapshot: () => ({code: exitResult?.code, signal: exitResult?.signal, stdout, stderr}),
    done: () => exitResult !== null
  };
}

async function waitForPid(pidPath, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (existsSync(pidPath)) {
      try {
        const pid = Number(readFileSync(pidPath, 'utf8').trim());
        if (Number.isInteger(pid) && pid > 0) return pid;
      } catch {}
    }
    await delay(20);
  }
  return null;
}
function alive(pid) { try { process.kill(pid, 0); return true; } catch { return false; } }

async function runOne({fixture, fixturePort, breakpoint, runIndex}) {
  const label = platform + ' ' + Math.round(breakpoint * 100) + '% #' + (runIndex + 1);
  const runDir = path.join(workdir, 'runs', platform, String(Math.round(breakpoint * 100)), String(runIndex));
  await rm(runDir, {recursive: true, force: true});
  await mkdir(runDir, {recursive: true});
  const rootParent = path.join(runDir, 'root');
  const resultPath = path.join(runDir, 'result.json');
  const pidPath = path.join(runDir, 'worker.pid');
  const ownerID = randomUUID();
  const proxy = createProxy(fixturePort);
  const proxyPort = await listen(proxy.server);
  const threshold = Math.ceil(fixture.plan.compressedBytes * breakpoint);
  const startedAt = Date.now();
  let killedPid = null, killedAtMs = null, firstOutput = null, secondOutput = null;
  try {
    proxy.resetThreshold(threshold);
    proxy.setThresholdHandler(bytesSent => {
      if (killedPid !== null) return;
      let pid = null;
      try { pid = Number(readFileSync(pidPath, 'utf8').trim()); } catch {}
      if (!Number.isInteger(pid) || pid <= 0) throw new Error('worker PID unavailable at threshold');
      killedPid = pid; killedAtMs = Date.now();
      process.kill(pid, 'SIGKILL');
    });
    proxy.beginAttempt();
    const first = spawnWorker({rootParent, proxyPort, ownerID, fixture, resultPath, pidPath, start: true});
    const killDeadline = Date.now() + 90000;
    while (Date.now() < killDeadline) {
      if (proxy.snapshot().killed) break;
      if (first.done()) break;
      await delay(25);
    }
    if (!proxy.snapshot().killed) {
      const output = first.snapshot();
      throw new Error('worker exited or missed threshold before kill: ' + JSON.stringify(output).slice(0, 600));
    }
    await Promise.race([first.exited, delay(10000)]);
    firstOutput = first.snapshot();
    if (await fileExists(resultPath)) throw new Error('first attempt completed before kill');
    if (killedPid !== null) {
      for (let i = 0; i < 100 && alive(killedPid); i++) await delay(20);
      if (alive(killedPid)) { try { process.kill(killedPid, 'SIGKILL'); } catch {} }
    }
    // Network remains blackholed for a bounded interval before relaunch.
    await delay(1000);
    proxy.setOffline(false);
    proxy.beginAttempt();
    await rm(pidPath, {force: true});
    const second = spawnWorker({rootParent, proxyPort, ownerID, fixture, resultPath, pidPath, start: false});
    const finishDeadline = Date.now() + 90000;
    while (Date.now() < finishDeadline) {
      if (await fileExists(resultPath)) break;
      if (second.done()) break;
      await delay(50);
    }
    if (!(await fileExists(resultPath))) {
      const output = second.snapshot();
      throw new Error('resume did not complete: ' + JSON.stringify(output).slice(0, 600));
    }
    await Promise.race([second.exited, delay(10000)]);
    secondOutput = second.snapshot();
    const result = JSON.parse(await readFile(resultPath, 'utf8'));
    const totals = proxy.totals();
    const firstAttempt = totals.attempts[0];
    const secondAttempt = totals.attempts[1];
    const extra = totals.archiveBytes - fixture.plan.compressedBytes;
    const controlBytes = totals.attempts.reduce((sum, row) => sum + row.totalBytes - row.archiveBytes, 0);
    const checks = {
      complete: result.complete === true,
      fullBook: result.hasOnlySomeChapters === false && result.listedOfflineReady === true,
      notePreserved: result.notePreserved === true && result.draftPreserved === true && result.anchorPreserved === true,
      pendingCleared: result.pendingRemaining === 0,
      byteBudget: extra >= 0 && extra <= PART_BYTES,
      resumedWithoutZero: secondAttempt.partOffsets.length > 0 && secondAttempt.partOffsets[0] > 0,
      noZeroRefetch: !secondAttempt.partOffsets.includes(0)
    };
    const pass = Object.values(checks).every(Boolean);
    const row = {
      platform, breakpoint, run: runIndex + 1, pass, checks,
      ownerID, bookID: fixture.bookId, contentVersion: fixture.contentVersion,
      archiveBytes: fixture.plan.compressedBytes, thresholdBytes: threshold,
      firstArchiveBytes: firstAttempt.archiveBytes, secondArchiveBytes: secondAttempt.archiveBytes,
      totalArchiveBytes: totals.archiveBytes, extraArchiveBytes: extra, controlBytes,
      firstPartOffsets: firstAttempt.partOffsets, secondPartOffsets: secondAttempt.partOffsets,
      killedPid, killedAtMs, elapsedMs: Date.now() - startedAt,
      result, firstExit: firstOutput, secondExit: secondOutput
    };
    console.log(label + ' ' + (pass ? 'PASS' : 'FAIL') + ' extra=' + extra + 'B first=' + firstAttempt.archiveBytes +
      'B second=' + secondAttempt.archiveBytes + 'B offsets2=' + JSON.stringify(secondAttempt.partOffsets) +
      ' note=' + result.notePreserved + ' elapsed=' + row.elapsedMs + 'ms');
    if (!pass) console.error('checks', checks, 'result', result);
    return row;
  } catch (error) {
    console.error(label + ' ERROR ' + error.message);
    return {platform, breakpoint, run: runIndex + 1, pass: false, error: error.message,
      killedPid, elapsedMs: Date.now() - startedAt, firstExit: firstOutput, secondExit: secondOutput};
  } finally {
    await close(proxy.server);
    if (!keepRuns) await rm(runDir, {recursive: true, force: true});
  }
}

const fixture = buildFixture();
const fixtureServer = createFixtureServer(fixture);
const fixturePort = await listen(fixtureServer);
await mkdir(workdir, {recursive: true});
await writeFile(path.join(workdir, 'fixture-' + platform + '.json'), JSON.stringify({
  bookId: fixture.bookId, contentVersion: fixture.contentVersion, snapshotId: fixture.snapshotId,
  compressedBytes: fixture.plan.compressedBytes, uncompressedBytes: fixture.plan.uncompressedBytes,
  sha256: fixture.sha256, partCount: fixture.partHashes.length,
  targetChapterBytes: fixture.targetChapterBytes, chapterOnlyBytes: fixture.chapterOnlyBytes,
  padding: fixture.padding, nominalBytes: 12 * 1024 * 1024
}, null, 2) + '\n');
console.log('fixture archive=' + fixture.plan.compressedBytes + 'B (12 MiB nominal=' + (12 * 1024 * 1024) +
  ') parts=' + fixture.partHashes.length + ' targetChapter=' + fixture.targetChapterBytes + 'B chapterOnly=' + fixture.chapterOnlyBytes + 'B');

const tasks = [];
for (const breakpoint of breakpoints) for (let index = 0; index < runsPerBreakpoint; index++) tasks.push({breakpoint, index});
const rows = [];
let cursor = 0;
async function lane() {
  for (;;) {
    const index = cursor++;
    if (index >= tasks.length) return;
    const task = tasks[index];
    rows.push(await runOne({fixture, fixturePort, breakpoint: task.breakpoint, runIndex: task.index}));
  }
}
await Promise.all(Array.from({length: Math.max(1, Math.min(concurrency, tasks.length))}, lane));
await close(fixtureServer);
rows.sort((a, b) => a.breakpoint - b.breakpoint || a.run - b.run);
const passed = rows.filter(row => row.pass).length;
const summary = {platform, binary, simulator: platform === 'ios' ? simulator : null, runs: rows.length, passed,
  breakpoints, concurrency, bytesPerSecond, rttMs, fixture: {
    compressedBytes: fixture.plan.compressedBytes, sha256: fixture.sha256,
    targetChapterBytes: fixture.targetChapterBytes, targetLimitBytes: 128 * 1024
  }, rows};
await writeFile(path.join(workdir, 'ledger-' + platform + '.json'), JSON.stringify(summary, null, 2) + '\n');
const header = 'platform,breakpoint,run,pass,archiveBytes,thresholdBytes,firstArchiveBytes,secondArchiveBytes,totalArchiveBytes,extraArchiveBytes,controlBytes,notePreserved,elapsedMs';
const lines = rows.map(row => [row.platform, row.breakpoint, row.run, row.pass, row.archiveBytes, row.thresholdBytes,
  row.firstArchiveBytes ?? '', row.secondArchiveBytes ?? '', row.totalArchiveBytes ?? '', row.extraArchiveBytes ?? '',
  row.controlBytes ?? '', row.result?.notePreserved ?? false, row.elapsedMs].join(','));
await writeFile(path.join(workdir, 'ledger-' + platform + '.csv'), [header, ...lines].join('\n') + '\n');
console.log('SUMMARY ' + platform + ' ' + passed + '/' + rows.length + ' passed; ledger=' + path.join(workdir, 'ledger-' + platform + '.json'));
if (passed !== rows.length) process.exit(1);
