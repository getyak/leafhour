import http from 'node:http';
import {createHash} from 'node:crypto';
import {gzipSync} from 'node:zlib';

export const PART_BYTES = 1048576;
export const NOMINAL_ARCHIVE_BYTES = 12 * 1024 * 1024;
export const MAX_TARGET_CHAPTER_BYTES = 128 * 1024;
const BOOK_ID = 'weak-network-book';
const CONTENT_VERSION = 'v1';
const SNAPSHOT_ID = createHash('sha256').update('leafhour-weak-network-snapshot-v1').digest('hex');
const CHAPTERS = 144;
const PARAGRAPHS_PER_CHAPTER = 8;
const PARAGRAPH_CHARS = 13000;
const ALPHABET = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

function randomText(source, start, length) {
  return source.slice(start, start + length);
}

function makePool(length) {
  const out = Buffer.allocUnsafe(length);
  let state = 0x9e3779b9;
  for (let i = 0; i < length; i++) {
    state ^= state << 13; state >>>= 0;
    state ^= state >>> 17;
    state ^= state << 5; state >>>= 0;
    out[i] = ALPHABET.charCodeAt(state & 63);
  }
  return out.toString('ascii');
}

function modelFor(pool, paddingLength) {
  const chapters = [];
  const sections = [];
  let cursor = 0;
  for (let chapter = 1; chapter <= CHAPTERS; chapter++) {
    const id = 'c' + String(chapter).padStart(3, '0');
    chapters.push({id, title: 'Chapter ' + chapter});
    const paragraphs = [];
    for (let row = 1; row <= PARAGRAPHS_PER_CHAPTER; row++) {
      paragraphs.push({id: id + '-p' + row, original: randomText(pool, cursor, PARAGRAPH_CHARS)});
      cursor += PARAGRAPH_CHARS;
    }
    sections.push({chapterId: id, paragraphs});
  }
  const model = {
    bookId: BOOK_ID, contentVersion: CONTENT_VERSION, title: 'Synthetic 12 MiB Archive', author: 'Fixture',
    source: {format: 'txt'}, readingStart: {chapterId: 'c001', passageId: 'c001-p1'},
    readingCache: {snapshotId: SNAPSHOT_ID}, chapters, sections
  };
  if (paddingLength > 0) model.fixturePadding = randomText(pool, cursor + 1000, paddingLength);
  return model;
}

function archiveOf(model) {
  const bytes = Buffer.from(JSON.stringify(model));
  const archive = gzipSync(bytes, {level: 6});
  return {bytes, archive};
}

export function buildFixture() {
  const maxPadding = 4_000_000;
  const pool = makePool(CHAPTERS * PARAGRAPHS_PER_CHAPTER * PARAGRAPH_CHARS + maxPadding + 2000);
  const base = modelFor(pool, 0);
  const baseCompressed = archiveOf(base).archive.length;
  let best = null;
  if (baseCompressed >= NOMINAL_ARCHIVE_BYTES) {
    const value = archiveOf(base); best = {padding: 0, ...value};
  } else {
    let low = 0, high = maxPadding;
    while (low <= high) {
      const mid = Math.floor((low + high) / 2);
      const value = archiveOf(modelFor(pool, mid));
      const diff = value.archive.length - NOMINAL_ARCHIVE_BYTES;
      if (best === null || Math.abs(diff) < Math.abs(best.archive.length - NOMINAL_ARCHIVE_BYTES)) {
        best = {padding: mid, ...value};
      }
      if (diff === 0) break;
      if (diff < 0) low = mid + 1; else high = mid - 1;
    }
  }
  // Try nearby lengths if the binary search skipped the exact byte size.
  if (Math.abs(best.archive.length - NOMINAL_ARCHIVE_BYTES) > 0) {
    for (let delta = -64; delta <= 64 && Math.abs(best.archive.length - NOMINAL_ARCHIVE_BYTES) > 0; delta++) {
      const padding = Math.max(0, best.padding + delta);
      const value = archiveOf(modelFor(pool, padding));
      if (Math.abs(value.archive.length - NOMINAL_ARCHIVE_BYTES) < Math.abs(best.archive.length - NOMINAL_ARCHIVE_BYTES)) {
        best = {padding, ...value};
      }
    }
  }
  const model = modelFor(pool, best.padding);
  const {bytes, archive} = archiveOf(model);
  const sha256 = createHash('sha256').update(archive).digest('hex');
  const partHashes = [];
  for (let offset = 0; offset < archive.length; offset += PART_BYTES) {
    partHashes.push(createHash('sha256').update(archive.subarray(offset, offset + PART_BYTES)).digest('hex'));
  }
  if (Math.abs(archive.length - NOMINAL_ARCHIVE_BYTES) > 1024) {
    throw new Error('Synthetic archive is not close to 12 MiB: ' + archive.length);
  }
  const sections = new Map(model.sections.map(section => [section.chapterId, section]));
  const readingManifest = {
    bookId: BOOK_ID, contentVersion: CONTENT_VERSION, title: model.title, author: model.author,
    source: model.source, readingStart: model.readingStart, readingCache: model.readingCache,
    chapters: model.chapters, reading: {partial: true, chapterOnly: true, loadedChapters: ['c001']},
    sections: [sections.get('c001')]
  };
  const targetChapterBytes = Buffer.byteLength(JSON.stringify(readingManifest));
  const chapterOnlyBytes = Buffer.byteLength(JSON.stringify({
    bookId: BOOK_ID, contentVersion: CONTENT_VERSION, chapterId: 'c001', sections: [sections.get('c001')]
  }));
  if (targetChapterBytes > MAX_TARGET_CHAPTER_BYTES || chapterOnlyBytes > MAX_TARGET_CHAPTER_BYTES) {
    throw new Error('Target chapter exceeds 128 KiB: ' + targetChapterBytes + '/' + chapterOnlyBytes);
  }
  const plan = {
    kind: 'leafhour-native-copy-v1', bookId: BOOK_ID, contentVersion: CONTENT_VERSION,
    snapshotId: SNAPSHOT_ID, sha256, compressedBytes: archive.length, uncompressedBytes: bytes.length,
    partBytes: PART_BYTES, encoding: 'gzip', partHashes
  };
  if (Buffer.byteLength(JSON.stringify(plan)) > 16 * 1024) throw new Error('Plan exceeds 16 KiB');
  return {bookId: BOOK_ID, contentVersion: CONTENT_VERSION, snapshotId: SNAPSHOT_ID, model, bytes, archive,
    sha256, partHashes, plan, sections, readingManifest, targetChapterBytes, chapterOnlyBytes, padding: best.padding};
}

export function createFixtureServer(fixture) {
  const planBytes = Buffer.from(JSON.stringify(fixture.plan));
  const manifestBytes = Buffer.from(JSON.stringify(fixture.readingManifest));
  return http.createServer((request, response) => {
    const url = new URL(request.url, 'http://fixture.invalid');
    const path = url.pathname;
    const sendJson = value => {
      const body = Buffer.isBuffer(value) ? value : Buffer.from(JSON.stringify(value));
      response.writeHead(200, {'Content-Type': 'application/json', 'Content-Length': body.length, 'Cache-Control': 'private, no-store'});
      response.end(body);
    };
    if (path.endsWith('/native-copy')) return sendJson(planBytes);
    if (path.endsWith('/native-copy/part')) {
      const archive = url.searchParams.get('archive');
      const offset = Number(url.searchParams.get('offset'));
      if (archive !== fixture.sha256 || !Number.isSafeInteger(offset) || offset < 0 || offset % PART_BYTES !== 0 || offset >= fixture.archive.length) {
        response.writeHead(404, {'Content-Type': 'application/json'}); response.end('{}'); return;
      }
      const bytes = fixture.archive.subarray(offset, Math.min(fixture.archive.length, offset + PART_BYTES));
      response.writeHead(200, {'Content-Type': 'application/octet-stream', 'Content-Length': bytes.length});
      response.end(bytes); return;
    }
    if (path.endsWith('/native-copy/verify')) {
      const archive = url.searchParams.get('archive');
      if (archive !== fixture.sha256) { response.writeHead(409, {'Content-Type': 'application/json'}); response.end('{}'); return; }
      return sendJson({valid: true, bookId: fixture.bookId, contentVersion: fixture.contentVersion,
        snapshotId: fixture.snapshotId, sha256: fixture.sha256});
    }
    const chapter = path.match(/\/chapters\/([^/]+)$/);
    if (chapter) {
      const section = fixture.sections.get(chapter[1]);
      if (!section) { response.writeHead(404, {'Content-Type': 'application/json'}); response.end('{}'); return; }
      return sendJson({bookId: fixture.bookId, contentVersion: fixture.contentVersion, chapterId: chapter[1], sections: [section]});
    }
    if (path.endsWith('/reading')) return sendJson(manifestBytes);
    response.writeHead(404, {'Content-Type': 'application/json'}); response.end('{}');
  });
}
