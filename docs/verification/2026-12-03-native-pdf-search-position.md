# Open searchable original PDFs at the matching text

Mac can resolve a nonzero original text position to a line inside a PDF page. Mac and iPhone share the conversion from the original Unicode position to the PDFKit text range and page coordinate. The conversion requires the saved passage and the actual PDF text layer to match. Image-only pages and mismatched text layers retain page-level navigation.

An AppKit test imported a two-page PDF and searched for a phrase 740 points down the first page's coordinate system. Before this change, the visible top stayed at roughly 1444 points. After the change, the native viewport aligned with the phrase. The test also checked an invalid character offset and text from a different edition. The 12 Mac package tests passed, including reopening at the saved PDF position.

An iPhone 17 Pro simulator opened the isolated three-page PDF, searched its contents for “Page 2 of 3”, selected the search result, and verified that the actual rendered page contained the marker. No account or model request was used.
