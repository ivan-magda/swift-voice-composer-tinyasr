import Foundation
import Testing

@testable import VoiceComposerTinyASR

struct LanguageProbeTests {
  private let silence = [Float](repeating: 0, count: 1600)
  private let speech = [Float](repeating: 0.2, count: 1600)
  private let locales = [Locale(identifier: "en-US"), Locale(identifier: "ru-RU")]

  @Test(arguments: [0, 8, 40, 60, 600])
  func waitingForSpeechDoesNotSpendDetectionAttempts(silentBatches: Int) throws {
    // given
    var probe = LanguageProbe(detector: ScriptedDetector(), locales: locales)
    for _ in 0..<silentBatches {
      let waiting = try probe.inspect(silence, atEnd: false)
      #expect(waiting == nil)
    }

    // when
    var choice: LanguageProbe.Choice?
    var sent = 0
    while choice == nil && sent < 15 {
      choice = try probe.inspect(speech, atEnd: false)
      sent += 1
    }

    // then
    let decision = try #require(choice)
    #expect(decision.code == "ru")
    if silentBatches > 0 {
      #expect(decision.prefix.prefix(while: { $0 == 0 }).count >= 2400)
    }

    #expect(sent >= 10)
    #expect(decision.prefix.count <= 3 * 16_000)
    #expect(decision.prefix.filter { $0 != 0 }.count == (sent - 1) * 1600)
    let after = try probe.inspect(speech, atEnd: true)
    #expect(after == nil)
  }

  @Test func aShortPhraseAfterSilenceCanSwitchAtStop() throws {
    // given
    var probe = LanguageProbe(detector: ScriptedDetector(), locales: locales)
    for _ in 0..<60 {
      _ = try probe.inspect(silence, atEnd: false)
    }

    for _ in 0..<4 {
      _ = try probe.inspect(speech, atEnd: false)
    }

    // when
    let final = try probe.inspect([], atEnd: true)
    let result = try #require(final)

    // then
    #expect(result.code == "ru")
    #expect(!result.confirmed)
    #expect(result.prefix.filter { $0 != 0 }.count == 6400)
  }

  @Test func aShortFirstWordSurvivesUntilTheRecognizerReportsIt() throws {
    // given
    var probe = LanguageProbe(detector: ScriptedDetector(), locales: locales)
    for _ in 0..<2 {
      _ = try probe.inspect(speech, atEnd: false)
    }

    // Voice activity ignores this 200 ms word. Its first partial arrives after the first scan.
    for _ in 0..<8 {
      _ = try probe.inspect(silence, atEnd: false)
    }

    // when
    _ = try probe.inspect(silence, atEnd: false, hasWords: true)
    let final = try probe.inspect(Array(repeating: 0.2, count: 8000), atEnd: true)
    let choice = try #require(final)

    // then
    #expect(choice.prefix.starts(with: speech + speech))
    #expect(choice.prefix.count == 11 * 1600)
  }

  @Test func earlyWordsRemainInTheReplayWhenVoiceActivityIsUncertain() throws {
    // given
    var probe = LanguageProbe(detector: ScriptedDetector(), locales: locales)
    _ = try probe.inspect(speech, atEnd: false)
    for _ in 0..<20 {
      _ = try probe.inspect(silence, atEnd: false, hasWords: true)
    }

    // when
    let final = try probe.inspect(Array(repeating: 0.2, count: 8000), atEnd: true)
    let choice = try #require(final)

    // then
    #expect(choice.prefix.first == 0.2)
    #expect(choice.prefix.count == 21 * 1600)
  }

  @Test func silenceCannotIdentifyALanguage() throws {
    // given
    var probe = LanguageProbe(detector: ScriptedDetector(), locales: locales)

    // when
    for _ in 0..<120 {
      let waiting = try probe.inspect(silence, atEnd: false)
      #expect(waiting == nil)
    }

    // then
    let end = try probe.inspect([], atEnd: true)
    #expect(end == nil)
  }
}

// MARK: - Scripted voice activity

private struct ScriptedDetector: LanguageIdentifying {
  func speechCount(in samples: [Float]) -> Int {
    let count = samples.filter { $0 != 0 }.count
    // Short stretches near a batch boundary are not yet visible to the detector.
    return count < 4000 ? 0 : count
  }

  func identify(_ samples: [Float], candidates: String) -> (code: String, confidence: Float)? {
    let count = speechCount(in: samples)
    guard count > 0 else {
      return nil
    }

    // A short Russian name switched to Ukrainian with 150 ms of leading silence.
    if samples.prefix(while: { $0 == 0 }).count >= 2400 {
      return ("uk", 0.90)
    }

    return ("ru", count >= 16_000 ? 0.95 : 0.50)
  }
}
