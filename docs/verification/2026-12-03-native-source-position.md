# Preserve a native source-text coordinate across account sync

The progress endpoint accepts an optional Unicode scalar offset within the verified original paragraph. A private book validates that coordinate with its owning immutable chapter. Reading records and portable backups preserve it. Updated native clients send the coordinate to supporting servers and prefer it to the legacy paragraph fraction when the current edition matches.

Translation-only positions and image/PDF display coordinates retain their existing passage and layout fallback. Older servers keep using the legacy wire format.

- The service test used `甲🚆乙` to distinguish Unicode scalars from UTF-16 units. It verified receipt, account records, shelf projection and restore, and refused an out-of-range coordinate without changing the saved revision.
- All 111 targeted JavaScript tests passed. The shared Core suite executed 541 tests with two skipped and zero failures. Native regressions cover exact recovery, older services, translation and a legacy fraction one floating-point step below its original scalar.
