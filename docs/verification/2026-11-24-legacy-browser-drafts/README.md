# Moving the old browser draft recovery page

Keep the HTTPS origin `https://reader.cubxxw.com` when moving the old page off Vercel. Browsers store unsent reading drafts under that exact origin and browser profile. Visit it with the profile that originally held the drafts.

The recovery page opens an account confirmation on `https://leafhour.com`. After an explicit click, that page verifies the current signed-in account and sends its ID back to the expected window. The recovery page matches the origin, popup and random nonce before starting one local download. A new download needs a new confirmation. It exports the verified account's old paragraph drafts and retained reading drafts. Draft contents remain in the browser and the downloaded file. The file also preserves recognized browser-only records for the verified account.

On the new origin, choose the downloaded file and sign in as the same account. An account-scoped, read-only anchor endpoint checks each book's current anchors and imports drafts into its existing local draft store. Repeated imports keep one copy. Newer local drafts remain available. Pending submission receipts stay in the downloaded file, while recovered writing opens as an unsent draft. Keep any file whose book or anchors cannot be verified.

## Release and old host retirement

1. Check the VPS release with both Host headers on loopback. The legacy host should serve the recovery page at the old home, shelf and reading routes. Its API, authentication callbacks and other application routes must return 404. The canonical host must serve its regular application and the account confirmation page.
2. Prove export and restore in an isolated browser profile. Seed both a matching draft and another account's draft before moving the legacy hostname. Open the verification popup, sign in to the test account, export, restore twice, and open the restored draft in the reader. Record the old source draft remaining, account isolation and the canonical draft count.
3. Change only the legacy hostname ingress and DNS records. Preserve that hostname in the browser, keep the previous Vercel routing available during the check, and confirm the expected TLS certificate and correct recovery page at the old URLs. Repeat the same browser test through actual HTTPS with the test account. Legacy API and write routes remain closed.
4. Remove the old Vercel delivery after successful HTTPS recovery. Verify the old hostname still serves the VPS recovery page and the canonical site remains healthy. Save the prior DNS and routing metadata as an operator receipt.

This page covers unsent or locally retained reading comments and questions. The downloaded file separately preserves recognized editor, chat and workspace drafts, annotation drafts, reading outboxes and related state. Automatic restore currently covers reading drafts. Keep the file for the other records.
