# Simplified Chinese on Mac

The Mac app uses the system language for its shelf, sign-in, appearance, reading, narration, and conversation controls. English remains the development language. Source text, titles, account data, notes, and Agent messages continue to display their stored values.

The ad hoc signed app and the XcodeGen build both contained the English and Simplified Chinese resource tables. An isolated Foundation process using the packaged resources selected Simplified Chinese for a Chinese preference, preserved an English book title inside its localized action, and formatted the section counter. English and Japanese preferences selected the English fallback. The standalone Mac package passed 14 tests.
