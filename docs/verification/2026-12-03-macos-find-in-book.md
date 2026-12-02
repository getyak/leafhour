# Find in a Mac book

Command-F opens Find in Book and focuses the original-text field. Results use the shared book search, with a chapter title and an excerpt. Return opens the first result. Escape closes the search. Reopening in the same book keeps the query.

- In the isolated macOS app, Command-F focused the field. An unmatched query showed the empty result. An uppercase query matched text in another chapter, and Return opened that passage. Reopening kept the query and Escape preserved the passage.
- All ten macOS package tests and all seven shared book-search tests passed. Search uses the downloaded book and runs without a model or a network request.
