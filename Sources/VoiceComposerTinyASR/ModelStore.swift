import Foundation
import VoiceComposerDictation

actor ModelStore {
  typealias Download =
    @Sendable (
      ModelAsset,
      @escaping @Sendable (Int) -> Void
    ) async throws -> URL

  static let shared = ModelStore()
  let directory: URL

  private let assets: [ModelAsset]
  private let download: Download
  private var transfers: [String: Transfer] = [:]

  init(
    directory: URL = URL.cachesDirectory.appending(
      path: "VoiceComposerTinyASR/\(ModelAsset.revision)"
    ),
    assets: [ModelAsset] = ModelAsset.catalog,
    download: @escaping Download = ModelAsset.download
  ) {
    self.directory = directory
    self.assets = assets
    self.download = download
  }

  func status(automatic: Bool) -> SpeechRecognition.Status {
    for asset in assets where automatic || !asset.automaticOnly {
      if transfers[asset.name] != nil {
        return .pending
      }

      if !asset.installed(in: directory) {
        return .required
      }
    }

    return .installed
  }

  func install(
    automatic: Bool,
    onProgress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws {
    let selected = assets.filter { automatic || !$0.automaticOnly }
    let total = selected.reduce(0) { $0 + $1.archiveSize }
    var completed = 0

    for asset in selected {
      try Task.checkCancellation()

      if !asset.installed(in: directory) {
        let id = UUID()
        let progress = join(asset, id: id)
        defer { leave(asset, id: id) }

        for try await bytes in progress {
          try Task.checkCancellation()
          await onProgress(Double(completed + bytes) / Double(total))
        }
      }

      try Task.checkCancellation()
      completed += asset.archiveSize
      await onProgress(Double(completed) / Double(total))
    }
  }
}

// MARK: - Shared transfers

extension ModelStore {
  private typealias Progress = AsyncThrowingStream<Int, any Error>

  // Each observer can leave independently. Only the last one cancels the download.
  private struct Transfer {
    let owner: UUID
    let task: Task<Void, Never>
    var bytes = 0
    var observers: [UUID: Progress.Continuation] = [:]
  }

  private func join(_ asset: ModelAsset, id: UUID) -> Progress {
    let (stream, observer) = Progress.makeStream(bufferingPolicy: .bufferingNewest(1))

    if transfers[asset.name] == nil {
      let task = Task {
        await fetch(asset, owner: id)
      }

      transfers[asset.name] = Transfer(owner: id, task: task)
    }

    transfers[asset.name]?.observers[id] = observer
    observer.yield(transfers[asset.name]?.bytes ?? 0)
    return stream
  }

  private func leave(_ asset: ModelAsset, id: UUID) {
    transfers[asset.name]?.observers[id] = nil
    if transfers[asset.name]?.observers.isEmpty == true {
      transfers.removeValue(forKey: asset.name)?.task.cancel()
    }
  }

  private func fetch(_ asset: ModelAsset, owner: UUID) async {
    do {
      let archive = try await download(asset) { bytes in
        Task {
          await self.update(asset, owner: owner, bytes: bytes)
        }
      }

      defer {
        try? FileManager.default.removeItem(at: archive)
      }

      try Task.checkCancellation()
      try asset.install(archive: archive, in: directory)
      finish(asset, owner: owner, error: nil)
    } catch {
      finish(asset, owner: owner, error: error)
    }
  }

  private func update(_ asset: ModelAsset, owner: UUID, bytes: Int) {
    guard var transfer = transfers[asset.name], transfer.owner == owner,
      bytes > transfer.bytes, bytes < asset.archiveSize
    else {
      return
    }

    transfer.bytes = bytes
    transfers[asset.name] = transfer
    for observer in transfer.observers.values {
      observer.yield(bytes)
    }
  }

  private func finish(_ asset: ModelAsset, owner: UUID, error: (any Error)?) {
    guard transfers[asset.name]?.owner == owner,
      let transfer = transfers.removeValue(forKey: asset.name)
    else {
      return
    }

    for observer in transfer.observers.values {
      observer.finish(throwing: error)
    }
  }
}
