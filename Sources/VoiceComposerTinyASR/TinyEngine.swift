import CTinyASR
import Foundation
import TinyASR
import VoiceComposerDictation

final class TinyEngine: Sendable {
  private let model: Model
  private let detector: LanguageDetector?

  init(directory: URL, automatic: Bool) throws {
    let vad = directory.appending(path: "silero_vad.onnx")
    model = try Model(asrURL: directory.appending(path: "en-ru-uk.tzf"), vadURL: vad)

    if automatic {
      detector = try LanguageDetector(url: directory.appending(path: "tinylid.bin"), vad: vad)
    } else {
      detector = nil
    }
  }

  @concurrent
  func transcribe(
    _ audio: SpeechRecognition.Audio,
    progress: SpeechRecognition.Progress,
    locales: [Locale],
    onDetection: @Sendable (Locale) async -> Void
  ) async throws -> String {
    try Task.checkCancellation()
    guard let initial = locales.first, let language = initial.language.languageCode?.identifier
    else {
      throw DictationError.unsupportedLocale
    }

    let converter = try TinyConverter(sampleRate: audio.sampleRate)
    var stream = try model.makeStreamingRecognizer(language: language)
    var transcript = TinyTranscript()
    var probe = detector.map { LanguageProbe(detector: $0, locales: locales) }
    if probe == nil {
      await progress.detected(initial)
    }

    var chunks = audio.samples.makeAsyncIterator()
    while true {
      let chunk = await chunks.next()
      try Task.checkCancellation()
      let samples = try converter.convert(chunk)

      if let choice = try probe?.inspect(samples, atEnd: chunk == nil) {
        try Task.checkCancellation()
        if choice.code != language {
          stream = try model.makeStreamingRecognizer(language: choice.code)
          transcript = TinyTranscript()
          try replay(choice.prefix, into: stream, transcript: &transcript)
          await progress.update(transcript.text)
        }

        await progress.detected(choice.locale)
        if choice.confirmed {
          try Task.checkCancellation()
          await onDetection(choice.locale)
        }
      }

      try Task.checkCancellation()
      let events = try stream.push(samples)
      if !events.isEmpty {
        transcript.apply(events)
        await progress.update(transcript.text)
      }

      if chunk == nil {
        break
      }
    }

    try Task.checkCancellation()
    transcript.apply(try stream.finish())
    return transcript.text
  }
}

// MARK: - Language changes

extension TinyEngine {
  private func replay(
    _ prefix: ArraySlice<Float>,
    into stream: StreamingRecognizer,
    transcript: inout TinyTranscript
  ) throws {
    var remaining = prefix
    while !remaining.isEmpty {
      try Task.checkCancellation()
      let batch = remaining.prefix(TinyConverter.sampleRate / 4)
      transcript.apply(try stream.push(Array(batch)))
      remaining = remaining.dropFirst(batch.count)
    }
  }
}

private struct LanguageProbe {
  struct Choice {
    let locale: Locale
    let code: String
    let prefix: ArraySlice<Float>
    let confirmed: Bool
  }

  private let detector: LanguageDetector
  private let locales: [Locale]

  private var prefix: [Float] = []
  private var checks: [(seconds: Int, confidence: Float)] = [(1, 0.85), (2, 0.75), (5, 0.60)]

  init(detector: LanguageDetector, locales: [Locale]) {
    self.detector = detector
    self.locales = locales
  }

  mutating func inspect(_ samples: [Float], atEnd: Bool) throws -> Choice? {
    guard let last = checks.last else {
      return nil
    }

    // Only switch while we can replay the entire prefix. A batch may span several checks.
    let previous = prefix.count
    let limit = last.seconds * TinyConverter.sampleRate
    prefix += samples.prefix(limit - previous)
    let duration = prefix.count / TinyConverter.sampleRate
    guard let due = checks.lastIndex(where: { atEnd || $0.seconds <= duration }) else {
      return nil
    }

    // A short clip can use a weaker final guess without teaching it to the next take.
    let minimum: Float = atEnd ? 0.40 : checks[due].confidence
    checks.removeFirst(due + 1)
    defer {
      if checks.isEmpty {
        prefix = []
      }
    }

    let candidates = locales.compactMap { $0.language.languageCode?.identifier }
    let guess = try detector.identify(prefix, candidates: candidates.joined(separator: ","))
    guard let guess, guess.confidence >= minimum,
      let locale = locales.first(where: { $0.language.languageCode?.identifier == guess.code })
    else {
      return nil
    }

    // The caller pushes the current batch exactly once, after any replay.
    checks = []
    return Choice(
      locale: locale,
      code: guess.code,
      prefix: prefix.prefix(previous),
      confirmed: guess.confidence >= 0.60
    )
  }
}

// MARK: - TinyLID

// tinylid.h permits sharing the configured model. The handle stays private and immutable.
private final class LanguageDetector: @unchecked Sendable {
  private let handle: OpaquePointer

  init(url: URL, vad: URL) throws {
    let model = [UInt8](try Data(contentsOf: url))
    let voiceActivity = [UInt8](try Data(contentsOf: vad))
    guard let pointer = tinylid_load(model, model.count) else {
      throw TinyASRError.native("Could not load TinyLID.")
    }

    guard tinylid_set_vad(pointer, voiceActivity, voiceActivity.count) == 0 else {
      tinylid_free(pointer)
      throw TinyASRError.native("Could not configure Silero VAD for TinyLID.")
    }

    handle = pointer
  }

  deinit {
    tinylid_free(handle)
  }

  func identify(
    _ samples: [Float],
    candidates: String
  ) throws -> (code: String, confidence: Float)? {
    guard !samples.isEmpty else {
      return nil
    }

    var code = [CChar](repeating: 0, count: 32)
    var probability: Float = 0
    let status = tinylid_detect(
      handle,
      samples,
      samples.count,
      candidates,
      &code,
      code.count,
      &probability
    )

    guard status >= 0 else {
      throw TinyASRError.native("TinyLID failed to identify the language.")
    }

    guard status == 1 else {
      return nil
    }

    let bytes = code.prefix { $0 != 0 }.map(UInt8.init(bitPattern:))
    guard let language = String(bytes: bytes, encoding: .utf8) else {
      throw TinyASRError.invalidResponse
    }

    return (language, probability)
  }
}
