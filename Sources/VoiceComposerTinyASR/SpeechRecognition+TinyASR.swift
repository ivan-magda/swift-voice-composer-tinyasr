import Foundation
import VoiceComposerDictation

extension SpeechRecognition {
  /// Detects the main language among English, Russian and Ukrainian by default.
  ///
  /// Pass a subset to restrict detection. With one language, TinyASR skips TinyLID.
  /// An empty list or an unsupported language makes the selection unsupported.
  public static func tinyASR(languages: [String] = ["en", "ru", "uk"]) -> Self {
    let history = LanguageHistory()
    return .custom { requested in
      guard let selection = LanguageSelection(languages: languages, requested: requested) else {
        return .unsupported
      }

      return .model(selection.model(store: .shared, history: history))
    }
  }

  /// Uses one fixed language without installing a language detector.
  public static func tinyASR(language: String) -> Self {
    tinyASR(languages: [language])
  }
}

struct LanguageSelection: Sendable {
  let locales: [Locale]
  let initial: Locale

  init?(languages: [String], requested: Locale) {
    var candidates: [Locale] = []
    for identifier in languages {
      let locale = Locale(identifier: identifier)
      guard let code = locale.language.languageCode?.identifier,
        ["en", "ru", "uk"].contains(code),
        locale.language.script == Locale(identifier: code).language.script
      else {
        return nil
      }

      if !candidates.contains(where: { $0.language.languageCode == locale.language.languageCode }) {
        let matches =
          requested.language.languageCode == locale.language.languageCode
          && requested.language.script == locale.language.script
        candidates.append(matches && locale.region == nil ? requested : locale)
      }
    }

    guard let first = candidates.first else {
      return nil
    }

    locales = candidates
    initial =
      candidates.first {
        $0.language.languageCode == requested.language.languageCode
      } ?? first
  }

  func model(store: ModelStore, history: LanguageHistory) -> SpeechRecognition.Model {
    let automatic = locales.count > 1
    return SpeechRecognition.Model(
      locale: initial,
      status: { await store.status(automatic: automatic) },
      install: { report in
        try await store.install(automatic: automatic, onProgress: report)
      },
      transcribe: { audio, progress in
        let ordered = await history.order(self)
        let engine = try TinyEngine(directory: store.directory, automatic: automatic)
        return try await engine.transcribe(audio, progress: progress, locales: ordered) { locale in
          await history.remember(locale)
        }
      }
    )
  }
}

/// Keep one hint per recognizer configuration. A new model still controls the eligible languages.
actor LanguageHistory {
  private var last: Locale?

  func remember(_ locale: Locale) {
    last = locale
  }

  func order(_ selection: LanguageSelection) -> [Locale] {
    let preferred =
      selection.locales.first {
        $0.language.languageCode == last?.language.languageCode
      } ?? selection.initial
    return [preferred] + selection.locales.filter { $0 != preferred }
  }
}
