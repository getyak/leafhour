# Mac local listening verification

The Mac voice picker offers Qwen3-TTS 0.6B, Qwen3-TTS 1.7B, a loopback speech service, system voices, and the existing online models. Downloads and inference run upon playback. The local session uses the same source ranges, playback queue, and checkpoints as the online player. A generated segment with no word timings highlights its verified text range and resumes at that range.

## Executed checks

- The Apple silicon Mac test run exercised the new preferences and range handling along with the existing Seed edition, pause, voice change, source, and progression regressions. It passed 60 of 62 tests with zero failures. Two live smoke tests are opt-in. The SDK source files were verified against the `v1.1.1` Git tree.
- The loopback smoke test ran separately against a temporary HTTP server. It started playback at a selected sentence, checked the displayed range and checkpoint, paused and resumed, and captured one speech request containing only that sentence and the selected model, voice, and format. The cloud narration fixture received zero synthesis requests.
- XcodeGen generated the native project with the exact TTSKit dependency. The Chinese strings passed `plutil`, and the standalone packaging script passed `bash -n`.

The loopback test served a generated WAV. It did not measure the quality of a third-party voice. The existing Seed regressions use verified fixtures and did not make a new paid synthesis request.

The Qwen 0.6B model smoke test reached first-use asset preparation on an Apple M3. The pinned tokenizer file did not finish downloading from Hugging Face on this connection, and synthesis was not reached. The 1.7B runtime smoke test remains pending.
