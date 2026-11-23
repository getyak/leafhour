import assert from 'node:assert/strict';
import test from 'node:test';
import {
  archivedDraftKind, exportLegacyReadingDrafts, newOrigin, oldOrigin, readingDraftBooks,
  restoreLegacyReadingBook, verifyOwnerMessage,
} from '../app/browser-drafts/format.mjs';
import {createReadingDraftStore} from '../app/reading-draft-store.mjs';
import {readingBook as book} from './reading-fixtures.mjs';

const owner = 'ba000000-0000-4000-a000-000000000001';
const other = 'ba000000-0000-4000-a000-000000000002';
const scope = 'marginalia-reading-ending-drafts-v1|' + owner + '|' + book.bookId;
const focus = 'marginalia-focus-drafts-v2|' + owner + '|' + book.bookId;
const key = 'comment:' + book.sections[0].paragraphs[0].id;
function memory() {
  const values = new Map();
  return {
    get length() { return values.size; },
    key: index => [...values.keys()][index] ?? null,
    getItem: name => values.get(name) ?? null,
    setItem: (name, value) => values.set(name, value),
    removeItem: name => values.delete(name),
  };
}
function draft(text, overrides = {}) {
  return {id: 'example-id', key, text, pending: null, revision: 1, updatedAt: '2026-11-24T00:00:00.000Z', ...overrides};
}

test('account proof is valid only for the exact popup, origin, nonce and account shape', () => {
  const popup = {};
  const nonce = 'expected-nonce';
  const data = {type: archivedDraftKind, nonce, owner};
  assert.equal(verifyOwnerMessage({source: popup, origin: newOrigin, data}, {popup, nonce}), owner);
  for (const event of [
    {source: {}, origin: newOrigin, data},
    {source: popup, origin: oldOrigin, data},
    {source: popup, origin: newOrigin, data: {...data, nonce: 'old'}},
    {source: popup, origin: newOrigin, data: {...data, owner: 'guest'}},
  ]) assert.equal(verifyOwnerMessage(event, {popup, nonce}), null);
});

test('legacy export includes only the verified owner’s draft data and rejects mixed owner archives', () => {
  const old = memory();
  old.setItem(scope + '|draft|example-id', JSON.stringify(draft('mine')));
  old.setItem(scope.replace(owner, other) + '|draft|example-id', JSON.stringify(draft('another account')));
  old.setItem('marginalia-reading-outbox-v1|' + owner + '|' + book.bookId, 'background operation');
  old.setItem('auth-session', 'credentials');
  const archive = exportLegacyReadingDrafts(old, owner);
  assert.equal(archive.entries.length, 1);
  assert.doesNotMatch(JSON.stringify(archive), /another account|credentials/);
  assert.equal(archive.otherRecords.length, 1);
  assert.equal(archive.otherRecords[0].value, 'background operation');
  assert.throws(() => readingDraftBooks(archive, other), /this Leafhour account/);
  const wrong = {...archive, entries: [{...archive.entries[0], key: archive.entries[0].key.replace(owner, other)}]};
  assert.throws(() => readingDraftBooks(wrong, owner), /invalid draft entries/);
});

test('restoring copies valid writing with no pending submission and preserves newer drafts', async () => {
  const old = memory(), current = memory();
  const passageId = key.slice('comment:'.length);
  const pending = {id: 'provider-receipt', text: 'saved before migration', passageId, contentVersion: book.contentVersion};
  old.setItem(scope + '|draft|example-id', JSON.stringify(draft('', {pending})));
  old.setItem(focus, JSON.stringify({version: 1, entries: {[key]: {text: 'previous format', pending: null}}}));
  current.setItem(scope + '|draft|example-id', JSON.stringify(draft('new browser draft')));
  const archive = exportLegacyReadingDrafts(old, owner);
  assert.match(JSON.stringify(archive), /provider-receipt/);
  const source = readingDraftBooks(archive, owner).get(book.bookId);
  assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 2);
  assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 0);
  const visible = createReadingDraftStore({storage: current, scope, book}).list();
  assert.deepEqual(visible.map(row => row.text).sort(), ['new browser draft', 'previous format', 'saved before migration']);
  assert.ok(visible.every(row => row.pending === null));
});

test('unique drafts from both legacy formats remain recoverable', async () => {
  const old = memory(), current = memory();
  old.setItem(focus, JSON.stringify({version: 1, entries: {[key]: {text: 'v2 thought', pending: null}}}));
  old.setItem(focus.replace('-v2', '-v1'), JSON.stringify({version: 1, entries: {[key]: {text: 'v1 thought', pending: null}}}));
  const archive = exportLegacyReadingDrafts(old, owner);
  const source = readingDraftBooks(archive, owner).get(book.bookId);
  assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 2);
  assert.deepEqual(createReadingDraftStore({storage: current, scope, book}).list().map(row => row.text).sort(), ['v1 thought', 'v2 thought']);
});

test('recovery receipts prevent resurrecting a draft removed after recovery', async () => {
  const old = memory(), current = memory();
  old.setItem(scope + '|draft|example-id', JSON.stringify(draft('recovered draft')));
  const archive = exportLegacyReadingDrafts(old, owner);
  const source = readingDraftBooks(archive, owner).get(book.bookId);
  assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 1);
  current.removeItem(scope + '|draft|example-id');
  assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 0);
  assert.deepEqual(createReadingDraftStore({storage: current, scope, book}).list(), []);
});

test('changed text in a different backup of the same passage is a separate draft', async () => {
  const old = memory(), current = memory();
  for (const text of ['first unsent text', 'second unsent text']) {
    old.setItem(focus, JSON.stringify({version: 1, entries: {[key]: {text, pending: null}}}));
    const archive = exportLegacyReadingDrafts(old, owner);
    const source = readingDraftBooks(archive, owner).get(book.bookId);
    assert.equal(await restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), 1);
  }
  assert.deepEqual(createReadingDraftStore({storage: current, scope, book}).list().map(row => row.text).sort(), ['first unsent text','second unsent text']);
});

test('the active account is rechecked before any local writes', async () => {
  const old = memory(), current = memory();
  old.setItem(scope + '|draft|example-id', JSON.stringify(draft('older draft')));
  const archive = exportLegacyReadingDrafts(old, owner);
  const source = readingDraftBooks(archive, owner).get(book.bookId);
  await assert.rejects(restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => other}), /account changed/);
  assert.equal(current.length, 0);
});

test('a missing original passage leaves the current draft store untouched', async () => {
  const old = memory(), current = memory();
  old.setItem(scope + '|draft|example-id', JSON.stringify(draft('older draft', {key: 'comment:missing'})));
  const archive = exportLegacyReadingDrafts(old, owner);
  const source = readingDraftBooks(archive, owner).get(book.bookId);
  await assert.rejects(restoreLegacyReadingBook({owner, book, source, storage: current, currentOwner: () => owner}), /草稿/);
  assert.equal(current.length, 0);
});
