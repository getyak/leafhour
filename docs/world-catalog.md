# Shared reading volumes and editions

The default library contains 65 readable volumes and editions. The first 64 include English and Chinese texts and historical translations. The 65th is Nguyễn Du’s Truyện Kiều in Vietnamese. This is the shared public catalog consumed by the website and MCP domain service. It is versioned with the application, not inserted into an account’s private `reader_documents` or the retired single-book `reader_books` archive. Personal progress, translations, annotations and reading history continue to use account storage.

`catalog/manifest.json` identifies each edition, language, translator, subjects, chapter count and source boundary samples. `catalog/world/*.json` stores the selected reading text in source chapter order, with download URLs, SHA-256 checksums and separate license/credit notices. The per-book `scopeNote`, visible in About this book, identifies omissions: some editions exclude author or translator prefaces, glossaries or editorial material as well as publisher preliminaries and illustrations. This is a reading selection, not a claim that every source volume is reproduced cover to cover.

The original three source files, hashes, passage IDs and Chinese trial translations remain unchanged. Newly added passages have stable IDs derived from their pinned artifact hash and sequence; there are no generated Chinese translations or model calls. Changing a published artifact requires an explicit version/anchor migration.

## Editions requiring a scope label

- **Meditations:** retain the existing Meric Casaubon-derived electronic edition and readers’ anchors. The Gutenberg text itself omits translator notes, brackets and alternative readings; it is not an untouched facsimile of the 1634 printing.
- **Don Quixote:** John Ormsby; both volumes, 52 + 74 chapters.
- **A Room of One’s Own:** Project Gutenberg Australia 0200791, six chapters, produced by Col Choat. The work was first published in 1929; the electronic header does not establish one print edition.
- **The Death of Ivan Ilych:** CCEL XML, Louise and Aylmer Maude, all twelve story chapters; exclude the CCEL staff summary and generated indexes.
- **The Arabian Nights Entertainments:** selected and edited by Andrew Lang; unnamed Fairy Books contributors translated via Galland’s French. Lang is not credited as the translator. This is not the complete Arabic collection.
- **The Rubaiyat:** FitzGerald’s first and fifth editions are separate sections; an English reworking, not a literal Persian edition.
- **The Song Celestial:** Edwin Arnold’s verse rendering, including its translator notes and explicitly acknowledged omissions; not a Sanskrit critical edition.
- **The Dhammapada:** all 423 numbered verses in the supplied Müller reading text; its source omits the original introduction, notes and index.
- **The Awakening:** includes the source volume’s selected short stories, with their own titles.
- **Brazilian Tales:** six stories plus Goldberg’s separately labeled introduction.
- **The Underdogs:** Munguía translation, main story without the Carleton Beals introduction or Orozco illustrations.
- **Candide:** Modern Library 1918 English edition; the translator is unnamed in that edition. Do not attribute it to Smollett.
- **Beyond Good and Evil:** Helen Zimmern translated the prose; L. A. Magnus translated the concluding poem FROM THE HEIGHTS. Includes the author preface and all 296 aphorisms in nine chapters. The Chinese shelf title includes both 超越善恶 and 善恶的彼岸. The German original language and English reading language are recorded separately; no Chinese translation is supplied.
- **Thus Spake Zarathustra:** Thomas Common; all four parts, including the Prologue and eighty numbered discourses. This reading selection excludes Elisabeth Förster-Nietzsche’s introduction and Anthony M. Ludovici’s appended commentary. Preserve original section numbers and verse line breaks; notices remain available separately.

Underlying texts and translations have source-specific public-domain assessments. Project Gutenberg’s notices describe US status, not a universal license determination. Software AGPL-3.0 does not relicense these books; retain each artifact’s notices on redistribution.

## Reproduce and verify

The import is offline and deterministic. Cache the exact `downloadUrl` for each artifact as `PG_ID.html`, `room.html`, `ivan.xml`, or `206607.html`. Install development-only Python packages with `python3 -m pip install -r tools/catalog-requirements.txt`, then run:

```
python3 tools/import-world-catalog.py /path/to/source-cache
python3 tools/build-catalog-reading-metadata.py /path/to/source-cache
python3 tools/audit-catalog-content.py /path/to/source-cache --report /tmp/catalog-audit.json
node --test tests/world-catalog.test.mjs tests/catalog.test.mjs tests/catalog-reading-metadata.test.mjs tests/reader-highlights-lineation.test.mjs
npm run verify:deploy
```

The first command verifies all raw download hashes and compares regenerated chapter artifacts byte for byte. `--write` explicitly replaces derived artifacts; never run that against a published edition without considering anchors. Source changes are refused until the edition is deliberately reviewed. Production smoke checks every manifest ID and fetches every book to verify its first/last anchors and body chapter count, in addition to the existing auth boundaries.

The two Nietzsche sources can be reproduced independently when only `4363.html` and `1998.html` are cached. Pass `--only gutenberg-beyond-good-and-evil gutenberg-zarathustra` to each of the three Python tools above. The reading-metadata compiler preserves all unselected entries. The source audit’s reported total then covers exactly the selected books; it does not claim that unselected sources were re-audited. See the [2026-10-27 addition record](verification/2026-10-27-public-nietzsche/README.md).

The metadata compiler additionally needs the exact primary HTML for the original three books, named `11.html`, `2680.html` and `205.html`. Their layout-source hashes are recorded in `catalog/reading-metadata.json`. This sidecar restores explicit source line breaks and standalone labels without changing original strings or paragraph IDs; the loader rejects stale versions, changed paragraph hashes and invalid offsets. Highlight rendering preserves these breaks without inserting quote characters. The original three books also retain their full Gutenberg credits and notices in exports.

## Verification record · 2026-10-17

Local deployment verification: 747 tests, 746 passed, 1 existing platform-dependent skip, zero failures; isolated reading runtime and public release build passed. Deterministic reproduction matched all 27 pinned downloads. The 30-book export restored into a clean instance. A real browser displayed all 30 books, searched Woolf to find the matching book, opened Frankenstein’s first chapter and jumped through its contents to chapter 24. Verse rendering preserves source newlines. Largest full-book JSON response measured about 2.91 MB; no model request or real account write was used. Production acceptance is performed after merging and is separately reported.

The subsequent [content audit](catalog-content-audit.md) compares the full selected reading text independently of the importer. All 30 books pass, covering 10,087,269 normalized source characters. Its [machine-readable report](catalog-content-audit.json) records every source hash, scope and excluded decorative gap. This establishes source fidelity within the disclosed scope; historical translations and source typographical errors have not received critical-edition proofreading.

## Enduring classics batch (2026-10-28)

The complete selection and edition boundaries are recorded in [the reading list](classics-reading-list-20261028.md). The [batch plan](superpowers/plans/2026-10-28-enduring-classics.md) and [local verification record](verification/2026-10-28-enduring-classics.md) distinguish completed source checks from pending Production acceptance. The new artifacts carry pinned extraction recipes and source digests. `tools/classic_catalog.py` dispatches to four source families and independently compares scoped source HTML against interleaved source headings and reading paragraphs. English layout whitespace is collapsed only for the text audit; Chinese comparison ignores whitespace. Reading artifacts preserve original verse line breaks and numeric table whitespace. Empty translations remain empty. The original 32 artifacts and manifest records are unchanged.

The Red Chamber text is divided into three explicitly labeled reading ranges (1–40, 41–80, 81–120), not asserted print volumes. The last forty chapters are not wholly attributed to Cao Xueqin. The Wisdom of Life requires both selected English volumes; World as Will and Idea has three English volumes, which are not the German original's volume count. Epictetus contains 66 selected discourses and the complete 52-section Handbook, not the complete Discourses. The Zhuangzi source catalog misattributes its title/author; the actual 33 classical chapters and discrepancy are disclosed. Bacon's Novum Organum uses the historical W. Wood translation attribution with Joseph Devey as editor.

Ten original illustrations are self-hosted under [app/book-assets/](../app/book-assets/README.md), with source URLs, digests, byte lengths and provenance in `server/catalog-book-assets.mjs`. Links remain outside author prose. Ten Wealth of Nations numeric tables have a separate preformatted presentation hint and preserve native horizontal keyboard scrolling. Hamlet retains speaker labels, stage directions and source verse breaks. Original source gaps and placeholders are retained rather than guessed.

For the Prince source, the matching official Gutenberg license footer is recorded as an explicit pinned notice supplement. Its text is kept outside author prose. Run the scoped importer/auditor with `--only` and the added manifest IDs when only the new source cache is available. Python source tests run separately in CI; the application runtime does not require Python.

The Darwin index is segmented on its original blank lines, with exact concatenation preserved in the artifact provenance. Decoded public-source documents are interned by source digest with a bounded encoded-byte cache; mutable book objects and account overlays are constructed separately. Table/figure CSS loads only for books that need it.

## Truyện Kiều

Nguyễn Du’s verse narrative is available in Vietnamese from [Vietnamese Wikisource, revision 206607](https://vi.wikisource.org/w/index.php?oldid=206607). This edition preserves all 3,254 lines of its quốc ngữ transcription. Leafhour adds eight navigation ranges by line number and groups consecutive couplets for reading. The source page’s introduction, illustration and numerical markers are outside the body. The underlying poem is public domain and the Wikisource contributions carry CC BY-SA 4.0 attribution in the artifact.

Cache the pinned page as `206607.html` and pass `--only wikisource-truyen-kieu` to the three catalog Python commands above to reproduce this edition separately.

The shelf art uses a [public-domain scan of a chữ Nôm edition](https://commons.wikimedia.org/w/index.php?oldid=1179737674) from the Vietnamese Nôm Preservation Foundation, via Wikimedia Commons. The art and the reading transcription have separate source records. To regenerate the cover alongside the rest of the catalog, place the pinned scan in the cover originals directory as `truyen-kieu.jpg` and run `node tools/export-book-covers.mjs --originals /path/to/originals`.
