'use strict';

// Candidate-only operator helper. The caller must hold an exclusive restore lock.
// Reads one JSON object from stdin. Source bytes are capped at 8 MiB; the encoded
// JSON envelope is separately bounded. No database client or uploader is loaded.
// Only the exact backend configuration inspected on 2026-11-15 is accepted.

const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const crypto = require('node:crypto');
const { Readable } = require('node:stream');

const MAX_SOURCE_BYTES = 8 * 1024 * 1024;
const MAX_STDIN_BYTES = 4 * Math.ceil(MAX_SOURCE_BYTES / 3) + 64 * 1024;
const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROOT = '/var/lib/storage';
const CODES = new Set([
  'INPUT_TOO_LARGE', 'INVALID_INPUT', 'SOURCE_MISMATCH', 'RUNTIME_MISMATCH',
  'UNSAFE_PATH', 'EXISTING_MISMATCH', 'RESTORED_MISMATCH', 'RESTORE_FAILED',
]);

class RestoreError extends Error {
  constructor(code) { super(code); this.code = code; }
}
function requireCondition(ok, code = 'INVALID_INPUT') {
  if (!ok) throw new RestoreError(code);
}
function object(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }
function digest(bytes, algorithm) { return crypto.createHash(algorithm).update(bytes).digest('hex'); }
function metadataSize(value) {
  requireCondition(typeof value === 'number' || (typeof value === 'string' && /^[0-9]+$/.test(value)));
  const number = Number(value);
  requireCondition(Number.isSafeInteger(number) && number > 0);
  return number;
}
function etagMd5(value) {
  requireCondition(typeof value === 'string');
  const text = value.startsWith('"') && value.endsWith('"') ? value.slice(1, -1) : value;
  requireCondition(/^[0-9a-f]{32}$/i.test(text));
  return text.toLowerCase();
}
function header(value, max, optional = false) {
  if (optional && (value === undefined || value === null)) return undefined;
  requireCondition(typeof value === 'string' && value.length > 0 && value.length <= max);
  requireCondition(!/[\x00-\x1f\x7f]/.test(value));
  return value;
}

function validatePayload(input) {
  requireCondition(object(input));
  const keys = ['row', 'sha256', 'md5', 'size', 'sourceBase64'];
  requireCondition(Object.keys(input).length === keys.length && keys.every(k => Object.hasOwn(input, k)));
  const { row, size, sha256, md5, sourceBase64 } = input;
  requireCondition(object(row) && object(row.metadata));
  requireCondition(typeof row.id === 'string' && UUID_V4.test(row.id));
  requireCondition(row.bucket_id === 'reader-originals');
  requireCondition(typeof row.name === 'string' && /^(?:originals\/[0-9a-f]{64}(?:\/parts\/[0-9a-f]{64})?|uploads\/[0-9a-f]{64}\/[0-9a-f-]{36})$/.test(row.name));
  if (row.name.startsWith('uploads/')) requireCondition(UUID_V4.test(row.name.split('/').at(-1)));
  requireCondition(typeof row.version === 'string' && UUID_V4.test(row.version));
  requireCondition(Number.isSafeInteger(size) && size > 0 && size <= MAX_SOURCE_BYTES);
  requireCondition(typeof sha256 === 'string' && /^[0-9a-f]{64}$/.test(sha256));
  requireCondition(typeof md5 === 'string' && /^[0-9a-f]{32}$/.test(md5));
  requireCondition(metadataSize(row.metadata.size) === size);
  if (row.metadata.contentLength !== undefined) requireCondition(metadataSize(row.metadata.contentLength) === size);
  requireCondition(etagMd5(row.metadata.eTag) === md5, 'SOURCE_MISMATCH');
  requireCondition(typeof sourceBase64 === 'string' && sourceBase64.length === 4 * Math.ceil(size / 3));
  const bytes = Buffer.from(sourceBase64, 'base64');
  requireCondition(bytes.length === size && bytes.toString('base64') === sourceBase64, 'SOURCE_MISMATCH');
  requireCondition(digest(bytes, 'sha256') === sha256 && digest(bytes, 'md5') === md5, 'SOURCE_MISMATCH');
  const contentType = header(row.metadata.mimetype, 255);
  const cacheControl = header(row.metadata.cacheControl, 2048);
  const contentEncoding = header(row.metadata.contentEncoding, 255, true);
  let sourceMtime;
  if (row.metadata.lastModified !== undefined && row.metadata.lastModified !== null) {
    requireCondition(typeof row.metadata.lastModified === 'string' && row.metadata.lastModified.length <= 100);
    sourceMtime = new Date(row.metadata.lastModified);
    requireCondition(Number.isFinite(sourceMtime.getTime()) && sourceMtime.getTime() >= 0);
  }
  return { row, bytes, size, sha256, md5, contentType, cacheControl, contentEncoding, sourceMtime };
}

async function boundedInput(stream) {
  let size = 0;
  const chunks = [];
  for await (const chunk of stream) {
    size += chunk.length;
    requireCondition(size <= MAX_STDIN_BYTES, 'INPUT_TOO_LARGE');
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); }
  catch { throw new RestoreError('INVALID_INPUT'); }
}

async function safeAncestors(destination) {
  requireCondition(path.resolve(destination) === destination && destination.startsWith(ROOT + '/'), 'UNSAFE_PATH');
  const root = await fsp.lstat(ROOT);
  requireCondition(root.isDirectory() && !root.isSymbolicLink() && await fsp.realpath(ROOT) === ROOT, 'UNSAFE_PATH');
  let current = ROOT;
  const parts = path.relative(ROOT, path.dirname(destination)).split(path.sep);
  for (const part of parts) {
    requireCondition(part && part !== '.' && part !== '..', 'UNSAFE_PATH');
    current = path.join(current, part);
    try {
      const stat = await fsp.lstat(current);
      requireCondition(stat.isDirectory() && !stat.isSymbolicLink(), 'UNSAFE_PATH');
    } catch (error) {
      if (error.code === 'ENOENT') break;
      throw error;
    }
  }
}

async function fileHashes(destination, expected, mismatchCode) {
  const handle = await fsp.open(destination, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  try {
    const before = await handle.stat();
    requireCondition(before.isFile() && before.size === expected.size, mismatchCode);
    const sha = crypto.createHash('sha256'), md5 = crypto.createHash('md5');
    let size = 0;
    for await (const chunk of handle.createReadStream({ autoClose: false })) {
      size += chunk.length;
      requireCondition(size <= expected.size, mismatchCode);
      sha.update(chunk); md5.update(chunk);
    }
    const after = await handle.stat();
    const actual = await fsp.lstat(destination);
    requireCondition(!actual.isSymbolicLink() && actual.dev === after.dev && actual.ino === after.ino, 'UNSAFE_PATH');
    requireCondition(before.size === after.size && before.mtimeMs === after.mtimeMs, mismatchCode);
    requireCondition(size === expected.size && sha.digest('hex') === expected.sha256 && md5.digest('hex') === expected.md5, mismatchCode);
  } finally { await handle.close(); }
}

async function restore(payload) {
  const expected = validatePayload(payload);
  const { row, bytes, size, sha256, md5, contentType, cacheControl, contentEncoding, sourceMtime } = expected;
  const { FileBackend } = require('/app/dist/storage/backend/file.js');
  const { TenantLocation } = require('/app/dist/storage/locator.js');
  const adapter = require('/app/dist/storage/backend/adapter.js');
  const cfg = require('/app/dist/config.js').getConfig();
  const backend = new FileBackend();
  requireCondition(cfg.storageBackendType === 'file' && cfg.storageFilePath === ROOT && backend.filePath === ROOT, 'RUNTIME_MISMATCH');
  requireCondition(cfg.storageS3Bucket === 'leafhour' && cfg.tenantId === 'leafhour', 'RUNTIME_MISMATCH');
  requireCondition(cfg.tusUseFileVersionSeparator === false && adapter.SEPARATOR === '/' && adapter.PATH_SEPARATOR === '/', 'RUNTIME_MISMATCH');
  requireCondition(cfg.storageFileEtagAlgorithm === 'md5' && backend.etagAlgorithm === 'md5', 'RUNTIME_MISMATCH');
  requireCondition(FileBackend.prototype.uploadObject.length === 9, 'RUNTIME_MISMATCH');
  const locator = new TenantLocation(cfg.storageS3Bucket);
  // Version belongs only to uploadObject/withOptionalVersion, never to this key.
  const key = locator.getKeyLocation({ tenantId: cfg.tenantId, bucketId: row.bucket_id, objectName: row.name });
  requireCondition(key === `leafhour/reader-originals/${row.name}`, 'RUNTIME_MISMATCH');
  const relative = adapter.withOptionalVersion(`${cfg.storageS3Bucket}/${key}`, row.version);
  requireCondition(relative === `leafhour/leafhour/reader-originals/${row.name}/${row.version}`, 'RUNTIME_MISMATCH');
  const destination = path.resolve(ROOT, relative);
  await safeAncestors(destination);
  let exists = false;
  try {
    const stat = await fsp.lstat(destination);
    requireCondition(stat.isFile() && !stat.isSymbolicLink(), 'UNSAFE_PATH');
    exists = true;
  } catch (error) { if (error.code !== 'ENOENT') throw error; }
  if (exists) {
    await fileHashes(destination, expected, 'EXISTING_MISMATCH');
    return { id: row.id, sha256, md5, bytes: size, result: 'already_present' };
  }
  // The operator lock must remain held through the initial absence check and
  // this call: the official backend atomically renames, but can replace a file.
  await backend.uploadObject(
    cfg.storageS3Bucket, key, row.version, Readable.from([bytes]),
    contentType, cacheControl, undefined, size, contentEncoding,
  );
  await safeAncestors(destination);
  await fileHashes(destination, expected, 'RESTORED_MISMATCH');
  if (sourceMtime) {
    const handle = await fsp.open(destination, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
    try { const stat = await handle.stat(); await handle.utimes(stat.atime, sourceMtime); }
    finally { await handle.close(); }
  }
  const head = await backend.headObject(cfg.storageS3Bucket, key, row.version);
  requireCondition(head.size === size && etagMd5(head.eTag) === md5, 'RESTORED_MISMATCH');
  requireCondition(head.mimetype === contentType && head.cacheControl === cacheControl, 'RESTORED_MISMATCH');
  requireCondition((head.contentEncoding || undefined) === contentEncoding, 'RESTORED_MISMATCH');
  return { id: row.id, sha256, md5, bytes: size, result: 'restored' };
}

async function main() {
  try {
    const result = await restore(await boundedInput(process.stdin));
    process.stdout.write(JSON.stringify(result) + '\n');
  } catch (error) {
    const result = error instanceof RestoreError && CODES.has(error.code) ? error.code : 'RESTORE_FAILED';
    process.stdout.write(JSON.stringify({ result }) + '\n');
    process.exitCode = 1;
  }
}

module.exports = { validatePayload, boundedInput, MAX_SOURCE_BYTES, MAX_STDIN_BYTES };
if (require.main === module) void main();
