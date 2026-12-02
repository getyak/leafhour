# Translation and library portability verification

The previous automatic source path accepted a Chinese target for a Han-text passage in a Chinese book. An isolated provider fixture showed that this reached translation generation. The same check now applies to a single passage, the credit quote, and the continuous translation worker. It requires both the book language and a passage with no letters from another script. Explicit source hints and mixed-language passages retain their normal routes.

The mixed-book test quoted one of three passages, generated one reply for the English passage, and marked the two Chinese passages skipped. An isolated credit quote rejected the known Chinese original before reaching the billing service. A Chinese-to-English request kept the automatic source hint.

Backup tests compare exported book IDs against the current catalog and imported books. The catalog export restored on a fresh library instance. The large-shelf selection still included all 21 archived fixtures and rejected the legacy bounded export.

Node 22 passed 175 targeted tests and the Web build. Provider replies and accounts were synthetic. Production release and billing were not exercised.
