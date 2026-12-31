import Foundation
import Testing
import VoiceComposerDictation

@testable import VoiceComposerTinyASR

struct ModelStoreTests {
  private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  private let speech = fixture("speech")
  private let language = fixture("language", automaticOnly: true)

  @Test @MainActor
  func automaticModeDownloadsOnlyTheMissingLanguageDetector() async throws {
    // given
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = Archives()
    let store = ModelStore(directory: directory, assets: [speech, language]) { asset, _ in
      try await source.fetch(asset)
    }
    var progress: [Double] = []

    // when
    try await store.install(automatic: false) { _ in }
    let fixed = await store.status(automatic: false)
    let automatic = await store.status(automatic: true)
    try await store.install(automatic: true) { progress.append($0) }

    // then
    #expect(fixed == .installed)
    #expect(automatic == .required)
    #expect(await store.status(automatic: true) == .installed)
    #expect(await source.requests == ["speech", "language"])
    #expect(progress.first == 0.5)
    #expect(progress.last == 1)
  }

  @Test
  func invalidArchiveNeverReplacesTheCachedFile() async throws {
    // given
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(path: speech.name)
    let stale = Data("older".utf8)
    try stale.write(to: url)
    let store = ModelStore(directory: directory, assets: [speech]) { _, _ in
      let invalid = directory.appending(path: "invalid.gz")
      try Data(repeating: 0, count: 25).write(to: invalid)
      return invalid
    }

    // when
    await #expect(throws: DictationError.installationFailed) {
      try await store.install(automatic: false) { _ in }
    }

    // then
    #expect(try Data(contentsOf: url) == stale)
    #expect(await store.status(automatic: false) == .required)
  }

  @Test
  func cancellingOneObserverPreservesTheSharedTransfer() async throws {
    // given
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = Archives()
    let (blocked, release) = AsyncStream<Void>.makeStream()
    let (observers, joined) = AsyncStream<Void>.makeStream()
    let store = ModelStore(directory: directory, assets: [speech]) { asset, _ in
      for await _ in blocked {}
      try Task.checkCancellation()
      return try await source.fetch(asset)
    }

    let first = Task {
      try await store.install(automatic: false) { _ in joined.yield() }
    }
    let second = Task {
      try await store.install(automatic: true) { _ in joined.yield() }
    }
    for await _ in observers.prefix(2) {}
    let duringTransfer = await store.status(automatic: false)

    // when
    first.cancel()
    await #expect(throws: CancellationError.self) {
      try await first.value
    }
    release.finish()
    try await second.value

    // then
    #expect(duringTransfer == .pending)
    #expect(await store.status(automatic: true) == .installed)
    #expect(await source.requests == ["speech"])
  }
}

// MARK: - Fixtures

extension ModelStoreTests {
  private static func fixture(_ name: String, automaticOnly: Bool = false) -> ModelAsset {
    ModelAsset(
      name: name,
      archiveSize: 25,
      archiveHash: "55f2542bd86d835f4764d8187bbf38e5216576964ca1ea319c51baaeee33381a",
      size: 5,
      hash: "07ae38b93d8054d84aac37039c71ad114a8685a3857084d568f260ce69f0737f",
      automaticOnly: automaticOnly
    )
  }

  private actor Archives {
    private(set) var requests: [String] = []

    func fetch(_ asset: ModelAsset) throws -> URL {
      requests.append(asset.name)
      let archive = URL.temporaryDirectory.appending(path: UUID().uuidString)
      // A gzip stream containing the five bytes of "pilot".
      let data = try #require(Data(base64Encoded: "H4sIAAAAAAAA/yvIzMkvAQBSXx6NBQAAAA=="))
      try data.write(to: archive)
      return archive
    }
  }
}
