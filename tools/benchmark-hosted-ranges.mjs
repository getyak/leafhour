// An isolated workload for the hosted store. It never sends a network request.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import {setTimeout as wait} from 'node:timers/promises';

const adapter = process.argv[2]
  ? pathToFileURL(process.argv[2])
  : new URL('../deploy/hosted-store.mjs', import.meta.url);
const {createHostedStore} = await import(adapter);
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const part = Buffer.alloc(1024 * 1024, 0x61);
const hash = sha256(part);
const partKey = 'originals/' + sha256('range-fixture-part');
const env = {
  SUPABASE_URL: 'https://storage-fixture.invalid',
  SUPABASE_SECRET_KEY: 'fixture',
};
const replicaCount = 2;
const partSize = 64 * 1024;

function storageFixture() {
  const uploads = new Map();
  let activeMetadata = 0;
  const metadataQueue = [];
  const traffic = {head: 0, manifest: 0, ranges: 0};
  async function fetcher(url, options) {
    const key = new URL(url).pathname.split('/reader-originals/')[1];
    if (options.method === 'POST') {
      uploads.set(key, Buffer.from(options.body));
      return Response.json({});
    }
    const bytes = uploads.get(key);
    if (!bytes) return new Response(null, {status: 404});
    const range = options.headers.Range;
    if (range) {
      const [, startValue, endValue] = /^bytes=(\d+)-(\d+)$/.exec(range);
      const start = Number(startValue), end = Number(endValue);
      traffic.ranges++;
      await wait(2);
      return new Response(bytes.subarray(start, end + 1), {
        status: 206,
        headers: {'content-range': `bytes ${start}-${end}/${bytes.length}`, 'content-length': end - start + 1},
      });
    }

    // Fix upstream capacity and delay so queueing can be compared between revisions.
    const head = options.method === 'HEAD';
    traffic[head ? 'head' : 'manifest']++;
    if (activeMetadata === 4) await new Promise(resolve => metadataQueue.push(resolve));
    else activeMetadata++;
    try {
      await wait(8);
      return new Response(head ? null : bytes, {headers: {'content-length': bytes.length}});
    } finally {
      const next = metadataQueue.shift();
      if (next) next();
      else activeMetadata--;
    }
  }
  return {traffic, fetcher, uploads};
}

const cases = [
  {clients: 1, distinct: 1},
  {clients: 10, distinct: 1},
  {clients: 25, distinct: 1},
  {clients: 50, distinct: 1},
  {clients: 50, distinct: 10},
  {clients: 50, distinct: 50},
];

function percentiles(times) {
  const sorted = times.sort((a, b) => a - b);
  return Object.fromEntries([50, 95, 99].map(p => [
    'p' + p, Math.round(sorted[Math.ceil(sorted.length * p / 100) - 1] * 10) / 10,
  ]));
}

for (const {clients, distinct} of cases) {
  const {traffic, fetcher, uploads} = storageFixture();
  const stores = Array.from({length: Math.min(clients, replicaCount)}, () => createHostedStore({env, fetcher}));
  uploads.set(partKey, part);
  const files = Array.from({length: distinct}, (_, i) => `fixture-owner/book-${i}`);
  for (const file of files) await stores[0].adoptBlob(file, [{key: partKey, size: part.length, sha256: hash}], {
    size: part.length, sha256: hash,
  });

  for (const phase of ['cold', 'warm']) {
    const before = {...traffic};
    const start = performance.now();
    const results = await Promise.allSettled(Array.from({length: clients}, async (_, i) => {
      const launched = performance.now(), offset = i % 16 * partSize;
      const store = stores[(i % distinct + Math.floor(i / distinct)) % stores.length];
      const result = await store.blobRange(files[i % distinct], {offset, length: partSize, sha256: hash});
      assert.deepEqual(result, {bytes: part.subarray(offset, offset + partSize), offset, total: part.length});
      return performance.now() - launched;
    }));
    const elapsed = performance.now() - start;
    const durations = results.filter(result => result.status === 'fulfilled').map(result => result.value);
    const errors = clients - durations.length;
    console.log(JSON.stringify({
      phase, clients, distinct, replicas: stores.length, errors,
      latencyMs: durations.length ? percentiles(durations) : null,
      requestsPerSecond: Math.round(durations.length * 1000 / elapsed),
      metadataRequests: traffic.head + traffic.manifest - before.head - before.manifest,
      rangeRequests: traffic.ranges - before.ranges,
    }));
    if (errors) process.exitCode = 1;
  }
}
