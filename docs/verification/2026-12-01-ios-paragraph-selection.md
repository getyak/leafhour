# iOS reader paragraph selection

On the Mac mini's iPhone 17 Pro Agent QA simulator, the registered test account opened its downloaded copy of Finite and Infinite Games in Leafhour 0.11.0. A stationary hold selected an entire paragraph and showed copy, translation, and sharing. A second hold on another visible paragraph left the first paragraph as the only selected excerpt.

The new reader uses the same native single-selection flow. The selection dock offers a multiple-selection mode. In the reflowable reader, touching a second paragraph while an entire paragraph is selected also starts that mode. The selected paragraphs retain their source positions across page turns and display in book order for copying and sharing. Sharing uses the current selection preview and preserves translation attribution.

Multi-paragraph AI conversations attach independently validated source ranges. The existing chat contract accepts distinct passages from one chapter, including nonadjacent passages on different pages. Multiple chapters and multiple excerpts of a PDF page can still be copied and shared together.

The targeted tests use a separate synthetic app identity on the Mac mini's regular iPhone 17 Pro simulator. They cover native selection and tap behavior, exact Unicode source offsets, and the reading, sharing, and AI handoff flow. The account-backed reproduction used the installed baseline version.

The final local run passed all 23 selection and tap tests and one end-to-end reader test. The UI test verified a changed, settled text page after Next, a retained count of one, and a count of two after selecting on the new page. It then verified the copy confirmation, share preview and return, the two-source AI composer and return, and explicit exit from selection mode. The test used synthetic text and opened the AI composer without sending a model request.
