# GET-459: preserve journal scope and partial-read failures

The combined 0.3.1 App regression exposed 7 failed assertions in 5 existing journal tests (557 tests, 5 skipped). These journal sources were unchanged from the 0.3.0 main baseline.

Two product paths are corrected: a signed-out web filter returns unknown instead of device time, and simultaneous unreadable local records/failed cloud calendars retain a partial-read warning that identifies both failures. Original damaged files remain untouched.

The older month fixture lacked the platform attribution required by GET-459's new web/iOS filters. Its explicitly synthetic time is now marked as web, with complete calendar metadata on both projections. A separate legacy-month regression proves unattributed totals remain available only under All, with unknown web/iOS values. No production records are reclassified or validation relaxed.

Final `LibraryRecordsTests`: 32 passed. Independent review found no remaining confirmed P0/P1/P2. The first updated fixture omitted required projection month/timezone fields and correctly failed validation (11 assertions); that result is retained. The corrected complete fixture passed all 32. Source merge, hosted CI and Apple processing are recorded separately.
