import Foundation

protocol LanguageIdentifying {
  func speechCount(in samples: [Float]) throws -> Int
  func identify(_ samples: [Float], candidates: String) throws -> (code: String, confidence: Float)?
}

struct LanguageProbe {
  struct Choice {
    let locale: Locale
    let code: String
    let prefix: ArraySlice<Float>
    let confirmed: Bool
  }

  private let detector: any LanguageIdentifying
  private let locales: [Locale]

  private static let rate = TinyConverter.sampleRate
  // VAD can miss a short word. Keep it through the first two seconds of decoder latency.
  private static let preRoll = 2 * rate
  private static let replayLimit = 10 * rate

  private var prefix: [Float] = []
  private var nextInspection = rate
  private var keepBeginning = false
  private var checks: [(seconds: Int, confidence: Float)] = [(1, 0.85), (2, 0.75), (5, 0.60)]

  init(detector: any LanguageIdentifying, locales: [Locale]) {
    self.detector = detector
    self.locales = locales
  }

  mutating func inspect(
    _ samples: [Float],
    atEnd: Bool,
    hasWords: Bool = false
  ) throws -> Choice? {
    guard !checks.isEmpty else {
      return nil
    }

    let previous = prefix.count
    prefix += samples.prefix(Self.replayLimit - previous)
    keepBeginning = keepBeginning || hasWords
    guard atEnd || prefix.count >= nextInspection else {
      return nil
    }

    // Count speech with the same Silero model as TinyLID. Keep raw PCM for the replay.
    let spoken = try detector.speechCount(in: prefix)
    keepBeginning = keepBeginning || spoken > 0
    if !keepBeginning, !atEnd, prefix.count > Self.preRoll {
      prefix = Array(prefix.suffix(Self.preRoll))
    }

    // Bound the cost of rescanning pauses and replaying an uncertain take.
    nextInspection = min(prefix.count + Self.rate / 2, Self.replayLimit)
    let last = atEnd || prefix.count == Self.replayLimit
    defer {
      if last || checks.isEmpty {
        checks = []
        prefix = []
      }
    }

    guard spoken > 0,
      let due = checks.lastIndex(where: { last || $0.seconds * Self.rate <= spoken })
    else {
      return nil
    }

    // A short clip can use a weaker final guess without teaching it to the next take.
    let minimum: Float = atEnd ? 0.40 : checks[due].confidence
    checks.removeFirst(due + 1)
    try Task.checkCancellation()

    let candidates = locales.compactMap { $0.language.languageCode?.identifier }
    let guess = try detector.identify(
      detectionInput(),
      candidates: candidates.joined(separator: ",")
    )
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

// MARK: - Detector input

extension LanguageProbe {
  private func detectionInput() -> [Float] {
    // TinyLID can classify the same short phrase differently with extra leading silence.
    // Trim only its input, keeping 100 ms before the onset. Replay uses the original PCM.
    let peak = prefix.reduce(Float.zero) { max($0, abs($1)) }
    let threshold = peak * 0.01
    guard let onset = prefix.firstIndex(where: { abs($0) > threshold }) else {
      return prefix
    }

    let padding = Self.rate / 10
    return onset > padding ? Array(prefix[(onset - padding)...]) : prefix
  }
}
