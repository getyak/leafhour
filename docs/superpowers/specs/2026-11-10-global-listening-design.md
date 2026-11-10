# Persistent audiobook player

The user approved a global compact player on November 10: a full bottom bar by default, with an explicit collapse to a small capsule. Leaving the listening screen returns directly to the shelf and preserves the same audio output. Reopening the app restores a silent “继续听” entry at the saved listening position.

One application-owned listening session retains its ReaderSession and ReaderSpeech independently of reader presentation. Reading a different book does not replace it; explicitly starting another book does. The current book reuses its retained session so two state writers cannot overwrite each other. Reading and listening anchors remain separate. Background listening never counts as foreground reading.

The root container reserves actual player height above tabs; with the keyboard it reserves a compact player above the keyboard. Expanded listening has no duplicate mini player. The compact player exposes open, play/pause, contents and collapse; the capsule exposes open, play/pause and expand. Stop is explicit in its menu, retains position and suppresses restoration until another listening start. Account changes stop output and clear in-memory identity before changing profile. Removed books cannot restore or keep playing.

Existing local synthesis, natural narration, real output signals, Now Playing ownership, microphone/route interruption safeguards and source validation remain authoritative. Restoration does not generate audio or choose a fallback provider. Restored voice/speed apply on explicit playback. No guessed duration is displayed.

Alternatives considered: a shelf-only player loses control in other tabs; a freely draggable floating bubble competes with text selection and chat. The approved fixed root player supports a manually compacted capsule without drag positioning.

Acceptance: continuous audio while returning to shelf and opening tabs; expand without restart; pause/resume and collapse/expand; silent durable relaunch; explicit stop suppression; independent book browsing; profile/source/removed-book fencing; native keyboard and safe-area geometry; existing audio ownership tests. Simulator, physical device and TestFlight evidence are reported separately.
