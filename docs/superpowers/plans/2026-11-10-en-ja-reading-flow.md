# English and Japanese reading journeys implementation plan

> For agentic workers: execute scoped tasks with independent review; keep source data and unrelated work intact.

Goal: give English and Japanese readers coherent localized journeys and honest cross-language reading examples.

Architecture: use existing locale catalogs and pure presentation resolvers, leaving persisted book models unchanged. Render the same example data on the server and in homepage enhancement. Reuse the current design tokens and reader ownership hooks.

Tech stack: native ES modules, Node.js tests, existing CSS, existing Playwright and Chrome.

Spec: ../specs/2026-11-10-en-ja-reading-flow-design.md

Global constraints: no source or private data changes, no automatic whole-book generation, no account or provider changes, preserve explicit reading preferences and source IDs. Work in an isolated worktree from current origin/main.

Review focus: private metadata must not be translated by a public ID collision; personal introductions override editorial baselines; locale updates must not replace source-bearing containers or reset selection; Japanese fonts must respect actual lang and chosen reading family; first HTML and interactive examples must match.

1. Capture baseline English and Japanese homepage, book and reader states. Record missing Browser plugin and reuse installed Playwright without adding dependencies.
2. Implement public catalog presentation copy and reader chapter/title resolution, guarded by public visibility and exact editorial baselines. Add meaningful data-preservation and live-locale tests.
3. Make homepage examples follow the site's target language, explicitly label originals and draft interpretations, and replace nonlocalized example presentation. Localize book information in the library without overwriting user content.
4. Refine traced Japanese terminology and lang-specific typography; localize settings examples without generation or persistence. Verify native labels, narrow layouts and manual type choices.
5. Run affected tests, build, copy inventory gates and desktop/mobile journey checks. Independently review the complete diff, repair confirmed issues, create the linked PR, follow current CI and normal merge gates. Update the local runtime and verify exact-source pages; report public production separately if its existing publisher remains gated.
