import Foundation
import Testing
import TinyASR

@testable import VoiceComposerTinyASR

@Test
func revisedWordsReplaceTheUncertainEndingAndCommitOnce() throws {
  // given
  let revisions = """
    [
      [{"type":"partial","open":[{"text":"Good","start":0,"end":1}],
        "tail":[{"text":"night","start":1,"end":2}]}],
      [{"type":"commit","words":[{"text":"Good","start":0,"end":1}]},
       {"type":"partial","open":[],"tail":[{"text":"morning","start":1,"end":2}]}],
      [{"type":"commit","words":[{"text":"morning","start":1,"end":2},
                                 {"text":"!","start":2,"end":2,"join":true}]}]
    ]
    """
  let batches = try JSONDecoder().decode([[RecognitionEvent]].self, from: Data(revisions.utf8))
  var transcript = TinyTranscript()

  // when
  let snapshots = batches.map { events in
    transcript.apply(events)
    return transcript.text
  }

  // then
  #expect(snapshots == ["Good night", "Good morning", "Good morning!"])
}
