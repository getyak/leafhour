import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtemp,rm,readFile,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {
  READING_LOCATOR_VERSION, sha256Hex, passageLayerText, readingContextForOffset,
  normalizeLocatorInput, locatorIssue, inspectReadingPosition, scalarOffsetForUTF16
} from '../app/reading-locator.mjs';
import {resolveReadingPosition, inspectReadingPositionFor, acknowledgePosition} from '../app/reading-progress.mjs';
import {createProgressSync} from '../app/progress-sync.mjs';
import {confirmsPendingPosition} from '../app/offline-position.mjs';
import {createLibraryService} from '../server/library-service.mjs';

const owner = {id: 'owner-locator'};
const other = {id: 'other-locator'};

async function fixture(t, {text = 'A quiet page for reading. A second sentence follows.', translated = 'A quiet page for translations. A second sentence follows.', interpretive = 'A calm page of translated meaning. Another line follows.'} = {}) {
  const dir = await mkdtemp(path.join(tmpdir(), 'leafhour-locator-'));
  t.after(() => rm(dir, {recursive: true, force: true}));
  const translator = async job => job.kind === 'chapter_title' ? null : {
    literal: translated,
    interpretive,
    model: 'synthetic-locator'
  };
  const library = await createLibraryService({dataDir: path.join(dir, 'source'), catalogDir: null, translator});
  const book = await library.importDocument(owner, {filename: 'locator.txt', bytes: Buffer.from(text)});
  const section = book.sections[0], passage = section.paragraphs[0];
  const translatedPassage = await library.translate(owner, book.bookId, passage.id);
  return {dir, library, book, section, passage, translatedPassage};
}

function locatorFor(book, passage, layer, targetLanguage, offset, text) {
  return {
    locatorVersion: READING_LOCATOR_VERSION, layer, ...(targetLanguage ? {targetLanguage} : {}),
    layerOffset: offset, layerFingerprint: sha256Hex(text), context: readingContextForOffset(text, offset)
  };
}

test('synthetic SHA-256 fingerprints match Node crypto for Unicode layer text', () => {
  for (const value of ['', 'A quiet page.', '甲🚆乙 translated 文', 'x'.repeat(1024)]) {
    assert.equal(sha256Hex(value), createHash('sha256').update(value, 'utf8').digest('hex'));
  }
});

test('server persists independent translation locators and preserves them across backup restore', async t => {
  const {dir, library, book, section, passage, translatedPassage} = await fixture(t);
  const text = passageLayerText(translatedPassage, 'literal', 'zh');
  assert.equal(text, 'A quiet page for translations. A second sentence follows.');
  const offset = text.indexOf('second sentence');
  const locator = locatorFor(book, passage, 'literal', 'zh', offset, text);
  const saved = await library.saveProgress(owner, book.bookId, {
    contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: passage.id,
    offset: 40, mode: 'zh', variant: 'literal', baseRevision: 0, ...locator
  });
  assert.equal(saved.locatorVersion, 2);
  assert.equal(saved.layer, 'literal');
  assert.equal(saved.targetLanguage, 'zh');
  assert.equal(saved.layerOffset, offset);
  assert.equal(saved.layerFingerprint, sha256Hex(text));
  assert.deepEqual(saved.context, readingContextForOffset(text, offset));
  assert.equal(saved.sourceCharacterOffset, undefined);
  const records = await library.records(owner, book.bookId);
  assert.deepEqual(records.position.context, locator.context);
  const shelf = (await library.list(owner)).find(row => row.bookId === book.bookId);
  assert.equal(shelf.resume.locatorVersion, 2);
  assert.equal(shelf.resume.layer, 'literal');
  assert.equal(shelf.resume.layerOffset, offset);

  const backup = await library.exportLibrary(owner);
  const fresh = await createLibraryService({dataDir: path.join(dir, 'restored'), catalogDir: null, translator: null});
  await fresh.restoreLibrary(other, backup);
  const restored = await fresh.records(other, book.bookId);
  assert.equal(restored.position.layer, 'literal');
  assert.equal(restored.position.layerOffset, offset);
  assert.equal(restored.position.layerFingerprint, sha256Hex(text));
  assert.deepEqual(restored.position.context, locator.context);
  assert.equal(restored.position.sourceCharacterOffset, undefined);
});

test('server validates translation layer, fingerprint, context and version and refuses wrong ownership', async t => {
  const {library, book, section, passage, translatedPassage} = await fixture(t);
  const text = passageLayerText(translatedPassage, 'literal', 'zh');
  const offset = text.indexOf('second sentence');
  const input = {
    contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: passage.id,
    offset: 40, mode: 'zh', variant: 'literal', baseRevision: 0,
    ...locatorFor(book, passage, 'literal', 'zh', offset, text)
  };
  const accept = async (patch, user = owner) => library.saveProgress(user, book.bookId, {...input, ...patch});
  await assert.rejects(accept({baseRevision: 9}), e => e.status === 409);
  await assert.rejects(accept({contentVersion: 'old-edition'}), e => e.status === 409);
  await assert.rejects(accept({layerFingerprint: 'f'.repeat(64)}), e => e.status === 409);
  await assert.rejects(accept({context: {before: 'different', after: 'context'}}), e => e.status === 409);
  await assert.rejects(accept({layerOffset: text.length + 10}), e => e.status === 400);
  await assert.rejects(accept({targetLanguage: 'en'}), e => e.status === 409);
  await assert.rejects(accept({layer: 'interpretive', variant: 'literal'}), e => e.status === 400);
  await assert.rejects(accept({mode: 'en'}), e => e.status === 400);
  await assert.rejects(accept({sourceCharacterOffset: 3}), e => e.status === 400);
  await assert.rejects(accept({}, other), e => e.status === 404);
  const saved = await accept({});
  assert.equal(saved.revision, 1);
  assert.equal(saved.layerOffset, offset);
  // Saving a translation position never fabricates a source-language offset.
  assert.equal(saved.sourceCharacterOffset, undefined);
});

test('reading and listening positions keep independent revisions and can be migrated without overwriting each other', async t => {
  const {library, book, section, passage, translatedPassage} = await fixture(t);
  const text = passageLayerText(translatedPassage, 'interpretive', 'zh');
  const offset = text.indexOf('Another line');
  const reading = {
    contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: passage.id,
    offset: 20, mode: 'en', variant: 'literal', baseRevision: 0,
    ...locatorFor(book, passage, 'original', null, 8, passage.original)
  };
  const savedReading = await library.saveProgress(owner, book.bookId, reading);
  const listening = {
    kind: 'listening', contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: passage.id,
    offset: 0, withinParagraph: 0, mode: 'zh', variant: 'interpretive', baseRevision: 0,
    ...locatorFor(book, passage, 'interpretive', 'zh', offset, text)
  };
  const savedListening = await library.saveProgress(owner, book.bookId, listening);
  assert.equal(savedReading.revision, 1);
  assert.equal(savedListening.revision, 1);
  const records = await library.records(owner, book.bookId);
  assert.equal(records.position.layer, 'original');
  assert.equal(records.position.sourceCharacterOffset, savedReading.sourceCharacterOffset);
  assert.equal(records.listeningPosition.layer, 'interpretive');
  assert.equal(records.listeningPosition.layerOffset, offset);
  assert.equal(records.listeningPosition.kind, undefined);
  const secondReading = await library.saveProgress(owner, book.bookId, {...reading, baseRevision: 1, offset: 30});
  assert.equal(secondReading.revision, 2);
  const after = await library.records(owner, book.bookId);
  assert.equal(after.listeningPosition.revision, 1, 'reading saves never move the listening revision');
  assert.equal(after.position.revision, 2);
  const backup = await library.exportLibrary(owner);
  assert.equal(backup.books[0].records.listeningPosition.layerOffset, offset);
  // A tampered listening locator is rejected before restore writes.
  backup.books[0].records.listeningPosition.layerFingerprint = '0'.repeat(64);
  const fresh = await createLibraryService({dataDir: path.join((await mkdtemp(path.join(tmpdir(), 'leafhour-locator-bad-'))), 'x'), catalogDir: null, translator: null});
  await assert.rejects(fresh.restoreLibrary(other, backup), e => e.status === 400);
});

test('pure resolution reports version, translation, context and ambiguity issues without using translation fractions as source positions', () => {
  const original = 'The first sentence. The repeated sentence. The repeated sentence.';
  const literal = '第一句。重复的句子。重复的句子。';
  const passage = {id: 'p1', original, translations: {literal: {text: literal, targetLanguage: 'zh', original, status: 'draft'}}};
  const book = {bookId: 'b1', contentVersion: 'v1', chapters: [{id: 'c1'}], sections: [{chapterId: 'c1', paragraphs: [passage]}]};
  const offset = literal.lastIndexOf('重复的句子');
  const position = {
    chapterId: 'c1', passageId: 'p1', contentVersion: 'v1', offset: 12, withinParagraph: 0.9,
    mode: 'zh', variant: 'literal', ...locatorFor(book, passage, 'literal', 'zh', offset, literal)
  };
  assert.equal(inspectReadingPositionFor(book, position).issue, null);
  assert.equal(resolveReadingPosition(book, position)?.layerOffset, offset);
  assert.equal(inspectReadingPositionFor({...book, contentVersion: 'v2'}, position).issue, 'version_changed');
  assert.equal(resolveReadingPosition({...book, contentVersion: 'v2'}, position), null);
  const changedBook = {...book, sections: [{chapterId: 'c1', paragraphs: [{...passage, translations: {literal: {text: '改了的第一句。', targetLanguage: 'zh', original, status: 'draft'}}}]}]};
  const changed = inspectReadingPositionFor(changedBook, position);
  assert.equal(changed.issue, 'translation_changed');
  assert.equal(changed.position, null);
  const moved = {...position, layerOffset: literal.indexOf('第一句')};
  assert.equal(inspectReadingPositionFor(book, moved).issue, 'context_mismatch');
  // Repeating exactly the old context twice makes relocation ambiguous instead of guessing.
  const repeatedContext = readingContextForOffset(literal, offset);
  const doubled = '前缀。' + literal + '中间。' + literal;
  const ambiguousBook = {...book, sections: [{chapterId: 'c1', paragraphs: [{...passage, translations: {literal: {text: doubled, targetLanguage: 'zh', original, status: 'draft'}}}]}]};
  const ambiguousPosition = {...position, layerOffset: offset, layerFingerprint: sha256Hex(doubled), context: repeatedContext};
  assert.equal(inspectReadingPositionFor(ambiguousBook, ambiguousPosition).issue, 'ambiguous_context');
  assert.ok(inspectReadingPositionFor(ambiguousBook, ambiguousPosition).candidates.length >= 2);
  // Legacy fraction-only translation progress is not accepted as an exact locator.
  const legacy = {chapterId: 'c1', passageId: 'p1', contentVersion: 'v1', offset: 12, withinParagraph: 0.9, mode: 'zh', variant: 'literal'};
  assert.equal(inspectReadingPositionFor(book, legacy).issue, null);
  assert.equal(resolveReadingPosition(book, legacy).layerOffset, undefined);
});

test('progress receipts and offline confirmation include the full translation locator', async () => {
  const saved = [];
  const sync = createProgressSync({revision: 3, send: async input => ({...input, revision: 4}), onSaved: value => saved.push(value)});
  const text = 'Translated context around the target line.';
  const locator = locatorFor({}, {original: 'x'}, 'literal', 'zh', 24, text);
  const receipt = await sync.save({passageId: 'p1', mode: 'zh', variant: 'literal', ...locator});
  assert.equal(receipt.revision, 4);
  assert.equal(saved[0].layerOffset, 24);
  const local = {chapterId: 'c1', passageId: 'p1', offset: 1, mode: 'zh', variant: 'literal', contentVersion: 'v1', pending: true,
    baseRevision: 3, revision: 4, localWriterId: 'w', localSequence: 2, observedAt: '2026-11-02T03:04:05.123Z', ...locator};
  const remote = {...local, pending: undefined, baseRevision: undefined, localWriterId: undefined, localSequence: undefined, observedAt: local.observedAt};
  const book = {contentVersion: 'v1', sections: [{chapterId: 'c1', paragraphs: [{id: 'p1', original: 'x', translations: {literal: {text, targetLanguage: 'zh', original: 'x'}}}]}]};
  assert.equal(confirmsPendingPosition(book, local, remote), true);
  assert.equal(confirmsPendingPosition(book, local, {...remote, context: {before: 'x', after: 'y'}}), false);
  assert.equal(confirmsPendingPosition(book, local, {...remote, layerOffset: 25}), false);
  const kept = acknowledgePosition({...local, readingLayer: {kind: 'translation'}}, {...remote, revision: 4}, local);
  assert.equal(kept.readingLayer.kind, 'translation');
  assert.equal(kept.pending, false);
});

test('source revision migration retains old locators when passage text changes and only maps exact passages', async t => {
  const {library, book, section, passage} = await fixture(t);
  const original = passage.original;
  const offset = original.indexOf('second sentence');
  await library.saveProgress(owner, book.bookId, {
    contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: passage.id,
    offset: 0, mode: 'en', variant: 'literal', baseRevision: 0,
    ...locatorFor(book, passage, 'original', null, offset, original)
  });
  const changed = await library.createSourceRevision(owner, book.bookId, {
    baseContentVersion: book.contentVersion, operation: 'correct',
    changes: [{passageId: passage.id, before: original, replacement: [original.replace('second sentence', 'changed sentence')], reason: 'locator fixture correction', evidence: {sha256: book.source.sha256, href: book.source.filename}}]
  });
  const records = await library.records(owner, changed.book.bookId);
  assert.equal(records.position, null);
  assert.equal(records.retainedPositions.length, 1);
  assert.equal(records.retainedPositions[0].kind, 'reading');
  assert.equal(records.retainedPositions[0].layerOffset, offset);
  assert.equal(records.retainedPositions[0].contentVersion, book.contentVersion);
});
