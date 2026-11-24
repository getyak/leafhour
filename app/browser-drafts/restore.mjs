import {
  archivedDraftKind, maxArchiveBytes, newOrigin, oldOrigin, readingDraftBooks,
  restoreLegacyReadingBook, validOwner,
} from './format.mjs';

const status = document.querySelector('#status');
const form = document.querySelector('#restore');
const input = document.querySelector('#backup');
const submit = form.querySelector('button');
const authorization = document.querySelector('#authorization');
const confirm = document.querySelector('#confirm');

async function signedInOwner() {
  const response = await fetch('/api/auth/session', {cache: 'no-store', redirect: 'error'});
  if (!response.ok) throw Error('Account verification is unavailable. Try again.');
  const {user} = await response.json();
  if (!validOwner(user?.id)) throw Error('Sign in to the Leafhour account that owns the drafts.');
  return user.id;
}

const nonce = location.hash.slice(1);
const bridge = location.origin === newOrigin && !!window.opener && validOwner(nonce);
authorization.hidden = !bridge;
if (bridge) {
  const opener = window.opener;
  confirm.addEventListener('click', async () => {
    confirm.disabled = true;
    try {
      const owner = await signedInOwner();
      opener.postMessage({type: archivedDraftKind, owner, nonce}, oldOrigin);
      status.textContent = 'Account verified. Check the recovery window for your download.';
    } catch (error) {
      status.textContent = error.message;
    } finally {
      confirm.disabled = false;
    }
  });
}

async function readAnchors(bookId, owner) {
  const route = '/api/library/books/' + encodeURIComponent(bookId) + '/draft-anchors';
  const response = await fetch(route, {headers: {'X-Reader-Owner': owner}, cache: 'no-store', redirect: 'error'});
  if (!response.ok) throw Error('Book manuscript is unavailable.');
  const book = await response.json();
  if (book.bookId !== bookId || !Array.isArray(book.sections)) throw Error('The book manuscript could not be verified.');
  return book;
}

submit.disabled = location.origin !== newOrigin;
form.addEventListener('submit', async event => {
  event.preventDefault();
  if (location.origin !== newOrigin) return;
  submit.disabled = true;
  try {
    const file = input.files[0];
    if (!file || file.size > maxArchiveBytes) throw Error('Choose a draft backup under 12 MiB.');
    const owner = await signedInOwner();
    const archive = JSON.parse(await file.text());
    const grouped = readingDraftBooks(archive, owner);
    let restored = 0, unavailable = 0;
    for (const [bookId, source] of grouped) {
      let book;
      try {
        book = await readAnchors(bookId, owner);
      } catch {
        unavailable++;
        continue;
      }
      try {
        restored += await restoreLegacyReadingBook({owner, book, source, storage: localStorage, currentOwner: signedInOwner});
      } catch {
        unavailable++;
      }
    }
    const remaining = unavailable || archive.otherRecords?.length;
    status.textContent = remaining
      ? `Restored ${restored} new drafts. Keep the backup for any entries the reader could not restore.`
      : `Restored ${restored} new drafts. Previously restored drafts are still available in the reader.`;
  } catch (error) {
    status.textContent = error instanceof SyntaxError ? 'This file could not be read as a draft backup.' : error.message;
  } finally {
    submit.disabled = false;
  }
});
