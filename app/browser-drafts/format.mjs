import {createReadingDraftStore} from '../reading-draft-store.mjs';
import {exportBrowserRecords} from '../browser-record-export.mjs';

export const oldOrigin = 'https://reader.cubxxw.com';
export const newOrigin = 'https://leafhour.com';
export const archivedDraftKind = 'leafhour-legacy-reading-drafts';
export const maxArchiveBytes = 12 * 1024 * 1024;

const inputScopes = new Set([
  'marginalia-focus-drafts-v1',
  'marginalia-focus-drafts-v2',
  'marginalia-reading-ending-drafts-v1',
]);
const activeScope = 'marginalia-reading-ending-drafts-v1';
export const validOwner = value => typeof value === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);

function ownedDraftBook(key, owner) {
  if (typeof key !== 'string' || key.length > 1500) return null;
  const [scope, keyOwner, bookId, kind, ...suffix] = key.split('|');
  if (!inputScopes.has(scope) || keyOwner !== owner || !bookId || bookId.length > 128 || /[\x00-\x20/\\]/.test(bookId)) return null;
  if (kind === undefined) return bookId;
  if (scope !== activeScope) return null;
  if (kind === 'draft' && suffix.length === 1 && suffix[0]) return bookId;
  if (kind === 'retired' && suffix.length === 2 && suffix[0] && /^\d+$/.test(suffix[1])) return bookId;
  return null;
}

export function verifyOwnerMessage(event, {popup, nonce}) {
  if (!popup || event.source !== popup || event.origin !== newOrigin) return null;
  const message = event.data;
  return message?.type === archivedDraftKind && message.nonce === nonce && validOwner(message.owner)
    ? message.owner : null;
}

export function exportLegacyReadingDrafts(storage, owner) {
  if (!validOwner(owner)) throw Error('Verify your Leafhour account before exporting.');
  const entries = [];
  for (let index = 0; index < storage.length; index++) {
    const key = storage.key(index);
    if (!ownedDraftBook(key, owner)) continue;
    const value = storage.getItem(key);
    if (value !== null) entries.push({key, value});
  }
  const otherRecords = exportBrowserRecords({storage, owner}).entries.filter(entry => !ownedDraftBook(entry.key, owner));
  const archive = {kind: archivedDraftKind, schemaVersion: 1, origin: oldOrigin, owner, entries, otherRecords};
  if (new TextEncoder().encode(JSON.stringify(archive)).byteLength > maxArchiveBytes) {
    throw Error('This draft backup exceeds the 12 MiB limit. The original drafts are still in this browser.');
  }
  return archive;
}

export function readingDraftBooks(archive, owner) {
  if (!validOwner(owner) || archive?.kind !== archivedDraftKind || archive.schemaVersion !== 1 ||
    archive.origin !== oldOrigin || archive.owner !== owner || !Array.isArray(archive.entries)) {
    throw Error('Choose a draft backup from this Leafhour account.');
  }
  const books = new Map(), seen = new Set();
  for (const entry of archive.entries) {
    const bookId = ownedDraftBook(entry?.key, owner);
    if (!bookId || typeof entry.value !== 'string' || seen.has(entry.key)) throw Error('This file contains invalid draft entries.');
    seen.add(entry.key);
    if (!books.has(bookId)) books.set(bookId, new Map());
    books.get(bookId).set(entry.key, entry.value);
  }
  return books;
}

export async function restoreLegacyReadingBook({owner, book, source, storage, currentOwner}) {
  const scope = [activeScope, owner, book.bookId].join('|');
  const keys = [...source.keys()];
  if (!validOwner(owner) || keys.some(key => ownedDraftBook(key, owner) !== book.bookId)) {
    throw Error('The draft belongs to another book or account.');
  }
  const draftRows = values => {
    const names = [...values.keys()];
    const legacy = {length: names.length, key: index => names[index], getItem: key => values.get(key) ?? null};
    return createReadingDraftStore({storage: legacy, scope, book}).list();
  };
  const focusV1 = ['marginalia-focus-drafts-v1', owner, book.bookId].join('|');
  const focusV2 = ['marginalia-focus-drafts-v2', owner, book.bookId].join('|');
  const recovered = draftRows(source);
  if (source.has(focusV1) && source.has(focusV2)) {
    // The reader prefers v2. Recover unique v1 text as well and honor any
    // saved retirement receipts from when a reader already moved those drafts.
    const older = new Map([...source].filter(([key]) => key === focusV1 || key.startsWith(scope + '|retired|')));
    recovered.push(...draftRows(older));
  }
  // Keep pending submission receipts in the downloaded file. Restore the
  // writing as a local draft without replaying a request at the new origin.
  const rows = recovered
    .map(({pending, ...row}) => ({...row, text: row.text || pending?.text || '', pending: null}));
  const receipts = await Promise.all(rows.map(async row => {
    const contents = new TextEncoder().encode(JSON.stringify([row.id, row.revision, row.key, row.text, row.editBaseRevision]));
    const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', contents));
    const hash = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
    return {row, key: ['leafhour-legacy-draft-restored-v1', owner, book.bookId, hash].join('|')};
  }));
  if (await currentOwner() !== owner) throw Error('The account changed during recovery. Keep your backup and try again.');
  const pending = receipts.filter(({key}) => storage.getItem(key) === null);
  const destination = createReadingDraftStore({storage, scope, book});
  const before = destination.list().length;
  destination.import(pending.map(({row}) => row));
  for (const {key} of pending) storage.setItem(key, '1');
  return destination.list().length - before;
}
