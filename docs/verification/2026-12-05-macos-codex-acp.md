# Codex CLI and ACP in the Mac library · December 5, 2026

The native library conversation ran the same existing rereading fixture through two modes of Codex 0.172.0 with GPT-6 Luna. The ACP adapter was 2.13.0. An isolated loopback Leafhour account held the two public-domain excerpts and synthetic reading questions. The Mac conversation and reader used the real book, plan, permission, and citation paths.

| Check | Codex CLI | Codex (ACP) |
| --- | --- | --- |
| Tool activity in the Mac conversation | No named tool events in the transcript | Questions, books, original passages, citations, and plan save. First event after 10.4 s. |
| Completed answer | 69.2 s, 17 MCP calls | 79.5 s, 16 MCP calls |
| Original-source navigation | Both citations opened the correct version and passage | Both citations opened the correct version and passage |
| Saved plan readback | HTTP 200, 30 minutes, 3 steps, 4 references | HTTP 200, 30 minutes, 3 steps, 4 references |
| Stopped after a tool call | Reply stopped, grant rejected with HTTP 401 | Reply stopped, grant rejected with HTTP 401 |

The two completed turns produced two server-side plans, one per turn. Each cited both original passages and both synthetic reading questions. The two stopped turns produced zero additional plans. The completed grants also returned HTTP 401 after closure. The transport regression confirms that ACP receives `session/cancel` and refuses a reverse permission request. The MCP regression covers duplicate saves and recovery of an already saved plan for the same turn.

The apparent MCP handshake failure in the first attempt came from the diagnostic fixture reading request bodies ahead of the real server. The test was repeated after moving observation into the server's existing read path. The reported times describe this one run including model and tool work. The integration checked native conversation state and reader navigation against loopback HTTP. Production HTTPS and hands-on window interaction were outside this run.
