# Mac library conversation · December 4, 2026

## Native conversation

In the ad hoc signed Mac build, opened My Library, clicked the leaf to open Reading Conversation, and chose each engine from the lower-left composer menu. Entered the same 30-day rereading question and clicked Send for each engine. The loopback service used a disposable account with synthetic notes and reading history, and a debug-only startup fixture signed into that account before the UI run. The shipped conversation, tools, account authorization, and readback paths handled each turn. The checks used real CLI replies.

| Engine | Model configuration | Saved steps | Verified references | Plan readback |
| --- | --- | ---: | ---: | --- |
| Claude Code 2.1.283 | Configured Sonnet route | 4 | 6 | HTTP 200 |
| Pi 1.8.0 | Configured DeepSeek Flash | 3 | 4 | HTTP 200 |
| Codex 0.163.0 | GPT-6 Luna | 4 | 4 | HTTP 200 |

Each plan totals 30 minutes and is scheduled for Saturday, December 5. The authenticated plan list contained all three plans. Each account readback matched the Mac card’s items and minutes. Both reader questions matched the synthetic records. The original quotes matched the chapter, passage, and version on the service. Claude Code used the library's public edition of Mill alongside the fixture's Rousseau excerpt. Expanded the Codex card from the Mac transcript and read the four steps and their minute counts. The card exposed an Open Reading Plan link.

## Authorization and recovery

The HTTP regression uses the account API and real MCP transport. It covers the reading-record grant, its revocation during a run, the explicit save request, tool scope, one plan ID per turn, readback and recovery, and capability revocation at completion. Native tests cover independent book and library engine preferences and verify that the capability value stays out of CLI arguments and configuration files.

This local verification used the feature branch and a loopback account. Production HTTPS and a distributed Mac build require separate verification.
