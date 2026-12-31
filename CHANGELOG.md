# Changelog

## 0.1.0 (2026-12-31)

- Add on-device TinyASR dictation to the VoiceComposer panel or your own editor on iOS, iPadOS and native macOS. Requires VoiceComposer 1.3.0 or later in the 1.x series.
- Choose English, Russian or Ukrainian, or let TinyASR detect the main language of each take. The detector waits for speech and buffers the start of the take in case the language changes.
- Download and verify the language pack, Silero VAD and optional TinyLID. Concurrent requests share a download. The models work offline while they remain in the app cache.
