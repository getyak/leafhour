# GET-480: silent narration and language-matched voice settings

The reported iPhone recording shows a Chinese book rapidly advancing while the player remains silent and preparing. Its final voice setting is Piya (`bn-IN`). The source book, private text and user recording are not included in this repository.

## Cause and change

An actual Apple speech probe on macOS returned 256 zero-valued frames (0.01161 seconds, no word callbacks) for a short synthetic Chinese sentence spoken by Piya. The same text with Tingting produced 100,530 frames (4.55918 seconds), nonzero samples and 16 word callbacks. The previous capture accepted any nonempty PCM file, so playing a tiny silent result reported passage completion and immediately queued the next passage.

The capture now rejects output with no signal. Failure pauses at the current position and offers a voice change; it cannot report successful completion or advance. Valid quiet leading buffers, short voiced audio, timestamp mapping and generation cancellation remain independent of this check.

Voice settings show installed system voices matching the current spoken language and cloud voices matching their advertised language capabilities. Language comes from at most six nearby local passages in the actual original/translation layer, with configured-language fallback for numbers and short chapter markers. It does not come from the interface locale. Opening settings with an incompatible previous choice pauses before choosing a valid default; it does not submit another cloud request. User voice changes have one restart owner, and selecting the same voice does not restart.

Chinese defaults to configured MiniMax (`speech-2.8-hd` / Warm Bestie under the existing defaults). Explicit compatible selections remain intact. The picker displays actual model names and the configured public voice name; custom private voice identifiers are not exposed. Automatic server routing prefers MiniMax for Chinese before submission and never changes provider to retry a failed or uncertain request. Its advertised language set follows the actual automatic route rather than the union of unrelated providers.

The supported language/model metadata follows the [MiniMax API](https://platform.minimax.io/docs/api-reference/speech-t2a-http), [MiniMax system voice list](https://platform.minimax.io/docs/faq/system-voice-id), [Qwen model documentation](https://www.alibabacloud.com/help/en/model-studio/tts-model/), and [ElevenLabs model documentation](https://elevenlabs.io/docs/overview/models). Existing servers without this optional metadata retain protocol compatibility. No HD/Turbo selection or provider-account change is introduced.

## Executed checks

- Failure-first native capture probe: the original capture accepted the synthetic silent PCM; the changed capture rejected it.
- Final affected iOS Simulator run: **68 tests passed, zero failures/skips**, including actual Piya/Chinese cancellation, valid English/Chinese native output, language/translation filtering, incompatible selection recovery, numeric and single-letter chapter markers, pause/resume and voice changes. Xcode reported `TEST SUCCEEDED`.
- An earlier affected iOS run executed 66 tests. One existing voice-change test failed three assertions because it selected the first voice globally (Arabic) for English text. Its setup now selects from the compatible voice list; its original pause/restart assertions remain. This intermediate failure is not relabelled as a passing first run.
- Backend narration/provider/HTTP/web compatibility regressions: **80 tests passed, zero failures/skips**.
- Final combined host narration and iOS release-policy checks: **220 passed, zero failures/skips**. This overlaps the 80-test narration scope above and is not an additional independent total.
- Product copy export and the real pinned Vale/textlint lint passed, with existing documented debt and warnings retained. No lint allowances or debt baselines were changed.
- Independent read-only review found a missing initializer argument, low-information language detection, and automatic-language advertisement inconsistent with routing. All three were corrected and reviewed again; no confirmed finding remained.

Local evidence is retained in the task-owned `leafhour-voice-language-fix` artifact, including `capture-red.log`, `capture-green.log`, `backend-final.log`, `ios-tests.log`, `ios-final.log`, `voice-final.xcresult`, and `copy-lint.log`. A slow dependency installation was cancelled; the final host checks reused a complete dependency tree with an identical package-lock SHA-256, without changing that shared tree.

## Delivery boundaries

The configured Leafhour test identity was freshly verified against its server. This proves account identity, not new native real-account UI acceptance. Native tests use isolated synthetic text, not the reported private book. No book upload, whole-book generation, source change or reading-data migration was performed.

After implementation, the configured test identity was used for one bounded live request of at most 80 original characters from the reported book. It failed with an invalid MiniMax response; that original request was not retried. Readback confirmed the book version and original source digest were unchanged.

The user then supplied a MiniMax credential. Official read-only voice lookup verified it belongs to the China endpoint, where a separate synthetic eight-character diagnostic produced 29,940 bytes of MP3 audio lasting 1.706667 seconds with a nonzero peak of -16.4 dB. The same credential was rejected by the international endpoint. This proves credential/endpoint operation, not successful synthesis of the original book clip or iPhone playback. The correct existing Vercel project's Production secret and `MINIMAX_API_BASE=https://api.minimax.cn/v1` were saved through its authenticated settings UI. A new authorized production deployment is still required for those settings to become active. No credential value, private book text, signed URL or account-owned request identifier is retained in this repository. No provider top-up, new account or automatic paid retry was used.

[PR #388](https://github.com/getyak/leafhour/pull/388) merged normally as `7489bdbfcdf50f3622b9162231a7a2a6cb793db2` after its exact-head CI passed. The existing website publication pause remains in force under GET-314; no direct redeployment or production-branch push was performed. Its post-merge native CI was still awaiting the hosted Simulator test runner when this follow-up was prepared.

Fresh publication evidence shows 0.4.0 (137) had already been accepted by Apple: the original [release run 42761424660](https://github.com/getyak/leafhour/actions/runs/42761424660) has a COMPLETE / VALID receipt for source `61af87350835943ed5bee653eb16927ae61a5940`. This fix therefore declares **0.4.1**, previous version **0.4.0**, change type **patch**, and moves its notes out of the already published 0.4.0 record. The build number remains independently allocated by the existing workflow. No new TestFlight upload, physical-device acceptance, production publication or closed Linear acceptance is claimed here; current-source CI and release outcomes remain separate.
