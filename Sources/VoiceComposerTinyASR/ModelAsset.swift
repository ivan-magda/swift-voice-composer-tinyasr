import CZlib
import CryptoKit
import Foundation
import VoiceComposerDictation
import os

struct ModelAsset: Sendable {
  let name: String
  let archiveSize: Int
  let archiveHash: String
  let size: Int
  let hash: String
  let automaticOnly: Bool

  static let revision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"

  static let catalog = [
    ModelAsset(
      name: "en-ru-uk.tzf",
      archiveSize: 33_400_935,
      archiveHash: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",
      size: 38_257_705,
      hash: "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69",
      automaticOnly: false
    ),
    ModelAsset(
      name: "silero_vad.onnx",
      archiveSize: 1_936_861,
      archiveHash: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
      size: 2_204_103,
      hash: "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31",
      automaticOnly: false
    ),
    ModelAsset(
      name: "tinylid.bin",
      archiveSize: 3_877_996,
      archiveHash: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
      size: 4_443_098,
      hash: "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc",
      automaticOnly: true
    ),
  ]

  func installed(in directory: URL) -> Bool {
    let url = directory.appending(path: name)
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
      return false
    }

    return data.count == size && digest(data) == hash
  }

  func install(archive: URL, in directory: URL) throws {
    let compressed = try Data(contentsOf: archive, options: .mappedIfSafe)
    guard compressed.count == archiveSize, digest(compressed) == archiveHash,
      let file = gzopen(archive.path, "rb")
    else {
      throw DictationError.installationFailed
    }

    defer { gzclose(file) }

    var data = Data(count: size)
    let count = data.withUnsafeMutableBytes { buffer in
      gzread(file, buffer.baseAddress, UInt32(size))
    }

    guard count == size, digest(data) == hash else {
      throw DictationError.installationFailed
    }

    try Task.checkCancellation()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: directory.appending(path: name), options: .atomic)
  }
}

// MARK: - Integrity

extension ModelAsset {
  private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

// MARK: - Download

extension ModelAsset {
  static func download(
    _ asset: ModelAsset,
    report: @escaping @Sendable (Int) -> Void
  ) async throws -> URL {
    let base = "https://huggingface.co/TelegramMessenger/TinyASR/resolve"
    guard let url = URL(string: "\(base)/\(revision)/models/\(asset.name).gz") else {
      throw DictationError.installationFailed
    }

    let delegate = DownloadProgress(report: report)
    let (archive, _) = try await URLSession.shared.download(from: url, delegate: delegate)
    return archive
  }
}

private final class DownloadProgress: NSObject, URLSessionTaskDelegate {
  private let observation = OSAllocatedUnfairLock<NSKeyValueObservation?>(initialState: nil)
  private let report: @Sendable (Int) -> Void

  init(report: @escaping @Sendable (Int) -> Void) {
    self.report = report
  }

  // The async download API owns the download delegate callbacks.
  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    observation.withLock { token in
      token = task.observe(\.countOfBytesReceived) { [report] task, _ in
        report(Int(task.countOfBytesReceived))
      }
    }
  }
}
