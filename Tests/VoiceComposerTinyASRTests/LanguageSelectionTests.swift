import Foundation
import Testing
import VoiceComposerDictation

@testable import VoiceComposerTinyASR

struct LanguageSelectionTests {
  @Test func aLocaleHintCannotChangeTheWritingSystem() throws {
    // given
    let requested = Locale(identifier: "ru-Latn")

    // when
    let selection = try #require(LanguageSelection(languages: ["ru"], requested: requested))

    // then
    #expect(selection.initial == Locale(identifier: "ru"))
  }

  @Test func defaultsToRequestedRegionThenReusesTheLastDetection() async throws {
    // given
    let request = Locale(identifier: "ru-RU")
    let selection = try #require(
      LanguageSelection(languages: ["en", "ru", "ru"], requested: request)
    )
    let history = LanguageHistory()
    let initial = await history.order(selection)

    // when
    await history.remember(Locale(identifier: "en"))
    let next = await history.order(selection)

    // then
    #expect(initial == [request, Locale(identifier: "en")])
    #expect(next == [Locale(identifier: "en"), request])
  }

  @Test(arguments: [[], ["ru", "es"], ["ru-Latn"]])
  func rejectsUnsupportedCandidates(languages: [String]) async {
    // given
    let engine = SpeechRecognition.tinyASR(languages: languages)

    // when
    let status = await DictationModel.availability(using: engine)

    // then
    guard case .unsupported = status else {
      Issue.record("An unsupported selection should not offer a download")
      return
    }
  }
}
