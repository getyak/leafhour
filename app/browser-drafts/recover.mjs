import {exportLegacyReadingDrafts, newOrigin, oldOrigin, verifyOwnerMessage} from './format.mjs';

const verify = document.querySelector('#verify');
const status = document.querySelector('#status');
let challenge;

verify.disabled = location.origin !== oldOrigin;
verify.addEventListener('click', () => {
  challenge?.popup?.close();
  const nonce = crypto.randomUUID();
  const popup = window.open(newOrigin + '/browser-drafts/restore.html#' + nonce, 'leafhour-draft-verification-' + nonce, 'popup');
  challenge = {nonce, popup, expires: Date.now() + 15 * 60_000};
  status.textContent = popup
    ? 'Confirm your account in the Leafhour window.'
    : 'Allow the account verification window, then try again.';
});

window.addEventListener('message', event => {
  if (!challenge || challenge.expires <= Date.now()) return;
  const owner = verifyOwnerMessage(event, challenge);
  if (!owner) return;
  challenge = null;
  try {
    const archive = exportLegacyReadingDrafts(localStorage, owner);
    if (!archive.entries.length && !archive.otherRecords.length) {
      status.textContent = 'This browser has no saved drafts or related records for the verified account.';
      return;
    }
    const file = new Blob([JSON.stringify(archive)], {type: 'application/json'});
    const url = URL.createObjectURL(file);
    const link = document.createElement('a');
    link.href = url;
    link.download = 'leafhour-reading-drafts.json';
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 60_000);
    status.textContent = 'Draft backup downloaded. Open the restore page to recover it.';
  } catch (error) {
    status.textContent = error.message;
  }
});
