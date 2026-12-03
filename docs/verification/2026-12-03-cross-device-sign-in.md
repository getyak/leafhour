# Cross-device sign-in

The Mac sign-in sheet follows the Web hierarchy. Email and password are the primary form. Email codes, Google, Apple, and iPhone sign-in are available from the same sheet, subject to the server's capabilities. Provider sign-in uses the existing native browser handoff and Keychain storage.

The Web and Mac QR views display the pairing request and a six-digit confirmation code. In the signed-in iPhone app, open **Account → Scan to sign in**. The system scanner opens the approval screen. Check the destination and code, then approve with the device's Face ID, Touch ID, or passcode. The computer signs into the iPhone's Leafhour account. Refresh the code if the three-minute request expires.

The QR contains a random request identifier. The receiving window holds a separate verifier, and the server binds approval to the current iPhone account and session. A consumed request can recover the same receipt until it expires. The computer has its own cookie and can sign out independently. Ending the authorizing iPhone session also ends sessions granted through it. The app uses the original account session for provider refresh, so rotation happens once.

The flow draws on device linking, Apple’s camera APIs, and cross-device security guidance. [Signal’s linked devices](https://support.signal.org/hc/en-us/articles/360007320551-Linked-Devices/), [Apple's native scanner](https://developer.apple.com/documentation/visionkit/scanning-data-with-the-camera), and [IETF cross-device security guidance](https://www.rfc-editor.org/rfc/rfc10027.html).

## Local verification

- The Node 22 authentication regression run passed 166 tests. The HTTP pairing coverage includes Web and Mac redemption, duplicate receipt recovery, origin and owner checks, expiration, cancellation, and logout.
- A Chromium session used the real pairing backend over isolated HTTPS. The library, reader, billing, and pricing dialogs opened the QR flow. A second client approved with a fixture account, the browser received its signed-in session, and decoding the rendered QR recovered the request identifier. Narrow dark mode, expiration, replacement, keyboard dismissal, and cancelled requests were exercised.
- The Mac suite passed 56 tests and the shared native authentication suite passed 15 tests. An ad-hoc-signed app was packaged with the Web brand assets and OAuth callback scheme. The isolated app profile displayed the password form, provider buttons and email-code fallback.
- The iOS app and test target built for the iPhone 17 Pro simulator. Eight native authentication XCTest cases passed, including canonical QR parsing, account-bound inspection, explicit approval, and stale or declined approval.
- Production advertises both OAuth providers. Real Google and Apple account sign-ins from the new Mac build, and physical iPhone camera and biometric approval, remain to be verified.
