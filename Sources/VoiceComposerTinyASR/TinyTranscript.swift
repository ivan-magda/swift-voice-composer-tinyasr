import TinyASR

/// Reduce every native delta before publishing a whole-take snapshot.
struct TinyTranscript {
  private var committed: [Word] = []
  private var partial: [Word] = []

  var hasWords: Bool {
    !committed.isEmpty || !partial.isEmpty
  }

  var text: String {
    Word.render(committed + partial)
  }

  mutating func apply(_ events: [RecognitionEvent]) {
    for event in events {
      switch event.type {
      case "commit":
        committed += event.words ?? []
        partial = []
      case "replace":
        committed = event.words ?? []
        partial = []
      case "partial":
        partial = (event.open ?? []) + (event.tail ?? [])
      default:
        break
      }
    }
  }
}
