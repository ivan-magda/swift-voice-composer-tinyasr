# VoiceComposerTinyASR

Add offline English, Russian and Ukrainian dictation to the [VoiceComposer panel](https://github.com/ivan-magda/swift-voice-composer) or to your own editor. The first installation downloads model files. Audio stays on the device.

## Add to your app

Use Xcode 26 or later, iOS or iPadOS 16+, or native macOS 13+. The pinned [TinyASRSwift binary](https://github.com/cayde-6/TinyASRSwift/tree/706a0c8591e524e80a542babc6b07658ccfcd8cb) has no Mac Catalyst slice. Apps that use Apple Speech alone can keep their existing VoiceComposer dependency.

In Xcode, add [VoiceComposer](https://github.com/ivan-magda/swift-voice-composer) starting at 1.3.0 and [VoiceComposerTinyASR](https://github.com/ivan-magda/swift-voice-composer-tinyasr) starting at 0.1.0. In a `Package.swift`, use these dependencies.

```swift
.package(url: "https://github.com/ivan-magda/swift-voice-composer.git", from: "1.3.0"),
.package(url: "https://github.com/ivan-magda/swift-voice-composer-tinyasr.git", .upToNextMinor(from: "0.1.0")),
```

Link `VoiceComposerTinyASR` plus either `VoiceComposer` for the panel or `VoiceComposerDictation` for your own editor.

Include `NSMicrophoneUsageDescription`. Sandboxed Mac apps need audio input and outgoing network connections for installation. TinyASR does not need Apple speech recognition permission.

## Panel

```swift
import VoiceComposer
import VoiceComposerTinyASR

var configuration = VoiceComposerConfiguration()
configuration.speechRecognition = .tinyASR()
```

The panel installs missing files on the first recording and shows progress. Select the engine after the user agrees to that download. To manage installation yourself, use the availability API below before presenting the panel.

| Selection | Behavior |
| --- | --- |
| `.apple` | VoiceComposer's default. No TinyASR setup. |
| `.tinyASR()` | Detect English, Russian or Ukrainian. |
| `.tinyASR(languages: ["ru", "en"])` | Restrict detection to two languages. |
| `.tinyASR(language: "ru")` | Fix Russian and skip the detector. |

Automatic mode starts with the last confident language on this recognizer, the requested locale if eligible, or the first candidate. You can pause before speaking. TinyLID checks the first few seconds of speech, skipping leading silence. While waiting for speech the detector retains two seconds of recent audio for delayed words. A switch replays buffered audio in memory and replaces the provisional transcript. Detection stops after five seconds of speech or when the ten-second replay buffer fills, whichever comes first. A short take can use a weaker guess at stop without carrying it into the next take. Keep the same recognizer value to reuse the hint.

Each take has one primary language. In mixed speech, names such as Xcode may be transcribed phonetically. An empty candidate list or an unsupported language returns `.unsupported`.

## Your own editor

```swift
import VoiceComposerDictation
import VoiceComposerTinyASR

let recognition = SpeechRecognition.tinyASR()
let availability = await DictationModel.availability(using: recognition)
```

Keep a `DictationSession` for the editor. Save the model from `.installed(let model)` or, after confirmation, request it from `.installationRequired(let installation)` with `try await installation.install()`. A pending installation can be checked with `await installation.availability()`. Checking and starting do not download files.

Call `session.start(using: model)` on the microphone tap. Each revision replaces the entire dictated range. Use `session.stop()` to wait for the final words or `session.cancel()` to discard the take. When the session finishes, `session.detectedLocale` reports a fixed selection or a language identified in this take. It stays nil if automatic mode used only its starting hint. The session creates no audio file.

## Models

The adapter downloads a [pinned revision](https://huggingface.co/TelegramMessenger/TinyASR/tree/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models) from Hugging Face. The shared language pack and Silero VAD total about 35.3 MB compressed. Automatic detection adds 3.9 MB for TinyLID. The installer checks SHA-256 before and after decompression and publishes each file atomically in the app's caches directory. The system can evict these files. Check availability again after `.modelNotInstalled`.

## Verify

Run `make check DESTINATION='platform=iOS Simulator,name=iPhone 17 Pro'` with an installed simulator or `make test DESTINATION='platform=macOS'`. Tests use local fixtures and do not request microphone access or download models.

## License

[MIT](LICENSE) for this package. TinyASRSwift and its bundled TinyASR runtime are licensed under Apache 2.0. If you distribute an app that uses them, include the [LICENSE](https://github.com/cayde-6/TinyASRSwift/blob/706a0c8591e524e80a542babc6b07658ccfcd8cb/LICENSE) and the attribution notices from the [NOTICE](https://github.com/cayde-6/TinyASRSwift/blob/706a0c8591e524e80a542babc6b07658ccfcd8cb/NOTICE), for example on an acknowledgements screen.
