# Confirm a saved native reading position after a lost response

iOS and macOS recognize the next account revision when the stored edition, chapter, passage, offsets, reading mode, translation variant and known observation time all match the pending device checkpoint. The existing local anchor becomes the acknowledged position. A similar server position with a different offset remains a separate update.

- The isolated transport committed one progress POST and lost its response. The regression initially left the next revision pending.
- A new native sync worker confirmed the stored position with no second POST. Both a push-only refresh and a subsequent pull retained the exact device anchor. The similar-position case with a different Web offset remained deferred.
- The full shared Core suite executed 539 tests with two skipped and zero failures. Production and physical-device receipt were not tested.
