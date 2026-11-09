# GET-474 — Connect AI apps

## Delivered scope

The Web account settings and native iOS settings explain how an AI app can read an explicitly authorized book. ChatGPT Web and Claude have separate connection and conversation-enabling steps. The URL and manual setup remain available in a collapsed section. The four public Web guides use the same instructions.

Existing grants show their application name when known, book, readable permissions and expiry; expired grants are folded. Application names are self-reported, not verified identities. Unknown legacy permissions remain inspectable. Revocation uses the existing domain service. No new OAuth scope, model request, automatic connection, full-book export or private-note access is introduced.

Application metadata is read only for the signed-in account, excludes credentials and uses the earlier OAuth/domain expiry. Tests verify unauthenticated and foreign-account boundaries and denial after revocation. The local portal now serves the existing settings-save-feedback module; its absence was reproduced locally, while the Production module returned HTTP 200.

## Verification on 2026-11-10

| Check | Actual result |
| --- | --- |
| Affected host tests | 73 passed, 0 failed, 0 skipped |
| Copy inventory and ledger contracts with pinned tools | 41 passed, 0 failed, 0 skipped |
| Copy lint | 0 new errors; 2,300 warnings and 365 existing debt alerts; no new debt or exceptions |
| Native Simulator build, arm64, signing disabled | Passed after restoring an adjacent view accidentally removed during editing |
| Browser settings and guides | 8 cases passed: en, zh-Hans, zh-Hant, ja at 390 and 1440 pixels |
| Browser errors and model dispatches | 0 JavaScript errors, 0 model dispatches |
| Later real-account native QA | 9 checks passed on 6b5a90b946c142e54aa9bdc066f191bda3532cd3: entry, client steps, empty grants, manual disclosure, return navigation and session continuity |
| Independent review | Two reviewers; identified permission-label and connection-instruction problems were fixed; both final reviews found no remaining P0/P1/P2 |

Browser cases use an isolated synthetic account and explicitly stubbed MCP-grant responses. They verify visible app instructions, manual setup initially collapsed, safe text rendering of an application name containing markup, readable legacy permissions, unknown-scope disclosure, expiry grouping and viewport fit. Backend ownership and revocation checks are separate real service tests. Screenshots show synthetic records, not the user's library. See [browser/report.json](browser/report.json).

Initial browser attempts exposed the local missing module. Later navigation/closure cancelled some background session requests; their exact paths are retained as `navigationAborts` in the report. Other network failures and JavaScript errors fail the check. The report does not claim all requests completed.

Local logs and native build evidence are retained in the registered artifact directory `/private/tmp/ai-test-leafhour-get474.eITOxG`. Earlier failed attempts are retained separately from the passing final checks.

## Remaining acceptance

- Actual ChatGPT Web and Claude must each complete OAuth, enable the connector in a conversation, perform a bounded read and show denial after the grant is revoked. SDK/service tests and synthetic browser screenshots do not satisfy this requirement.
- The later native check verified both server and App account identity through the standard product-qa flow. No grant was created or revoked. The real account had no active grants, so populated/expired grant visuals remain covered by synthetic browser evidence. VoiceOver, physical-device and TestFlight-installation acceptance remain unrun. The canonical prepared QA app was updated through agent-qa prepare, the device was closed without erasing data, and the monitor resumed.
- Current-head CI, merge, Production readback and an Apple release receipt must be recorded separately after delivery. GET-474 stays open until its original external-client acceptance is complete.

The existing Chrome session was inspected through the normal local automation path, which timed out without yielding a usable controller; the follow-up system automation returned an assistive-access denial (-25211). No browser was restarted and no cookies or credentials were exported. This establishes a local automation limitation, not the absence of a ChatGPT or Claude account.

## Official instruction references

- [OpenAI custom MCP server guide](https://developers.openai.com/api/docs/guides/custom-mcp-server): create/install a custom plugin and select it in a conversation.
- [Claude custom connectors](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp): add a connector, choose automatic OAuth registration for this server and enable it through the conversation's Connectors control.

These steps describe supported client flows. They do not imply a verified one-click installation link or a successful external-client connection.
