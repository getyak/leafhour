# Seed TTS 3.0 online listening

On December 3, the owner approved enabling Seed TTS 3.0 in the Volcengine mainland China console and testing three synthetic passages under a dedicated project key. The console reported the service active and displayed ¥1.50 per 10,000 billable characters, with the trial balance applied first. The project key is held outside source control.

| Input | Billable characters | MP3 duration |
| --- | ---: | ---: |
| Mandarin narration | 219 | 24.120 s |
| English narration | 400 | 25.680 s |
| Chinese and English mixed text | 256 | 24.864 s |

The Beijing API closed each stream successfully. FFmpeg decoded the complete 24 kHz MP3s. Local transcription recovered the English passage and the English phrases in the mixed passage. The Mandarin transcript preserved the narrative and had homophone errors. This is a short-sample check. Long-chapter quality, physical-device playback and release verification are separate.

The Singapore host connected to the Beijing TTS hostname and received the expected HTTP 404 for the root path. That connectivity check sent no book text or credentials. It did not perform authenticated synthesis from the host.

When the operator selects this provider, the hosted reader requires the updated speech disclosure before submitting new synthesis. Previously authorized reading AI and transcription choices are preserved. Different provider configurations use separate audio editions and existing editions remain available by their saved identifiers.
