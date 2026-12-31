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

      // Let a new partial protect its audio before the language probe can trim silence.
      let events = try stream.push(samples)
      transcript.apply(events)
      var revised = !events.isEmpty

      if let choice = try probe?.inspect(
        samples,
        atEnd: chunk == nil,
        hasWords: transcript.hasWords
      ) {
        try Task.checkCancellation()
        if choice.code != language {
          (stream, transcript) = try restart(with: choice, currentBatch: samples)
          revised = true
        }

        await progress.detected(choice.locale)
        if choice.confirmed {
          try Task.checkCancellation()
          await onDetection(choice.locale)
        }
      }

      try Task.checkCancellation()
      if revised {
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
  private func restart(
    with choice: LanguageProbe.Choice,
    currentBatch: [Float]
  ) throws -> (StreamingRecognizer, TinyTranscript) {
    let stream = try model.makeStreamingRecognizer(language: choice.code)
    var transcript = TinyTranscript()
    var remaining = choice.prefix

    while !remaining.isEmpty {
      try Task.checkCancellation()
      let batch = remaining.prefix(TinyConverter.sampleRate / 4)
      transcript.apply(try stream.push(Array(batch)))
      remaining = remaining.dropFirst(batch.count)
    }

    try Task.checkCancellation()
    transcript.apply(try stream.push(currentBatch))
    return (stream, transcript)
  }
}

// MARK: - TinyLID

// tinylid.h permits sharing the configured model. The handle stays private and immutable.
private final class LanguageDetector: LanguageIdentifying, @unchecked Sendable {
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

  func speechCount(in samples: [Float]) throws -> Int {
    guard !samples.isEmpty else {
      return 0
    }

    var speech = [Float](repeating: 0, count: samples.count)
    let count = tinylid_speech(handle, samples, samples.count, &speech)
    guard count >= 0 else {
      throw TinyASRError.native("TinyLID failed to find speech.")
    }

    return Int(count)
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
