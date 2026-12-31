// swift-tools-version: 6.2
import PackageDescription

let swiftSettings: [SwiftSetting] = [
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "swift-voice-composer-tinyasr",
  platforms: [.iOS(.v16), .macOS(.v13)],
  products: [
    .library(name: "VoiceComposerTinyASR", targets: ["VoiceComposerTinyASR"])
  ],
  dependencies: [
    .package(
      url: "https://github.com/ivan-magda/swift-voice-composer.git",
      revision: "fac5a65427d694b91e5b0155831a9f877d4acc91"
    ),
    .package(
      url: "https://github.com/cayde-6/TinyASRSwift.git",
      revision: "706a0c8591e524e80a542babc6b07658ccfcd8cb"
    ),
  ],
  targets: [
    .systemLibrary(name: "CZlib"),
    .target(
      name: "VoiceComposerTinyASR",
      dependencies: [
        .product(name: "VoiceComposerDictation", package: "swift-voice-composer"),
        .product(name: "TinyASR", package: "TinyASRSwift"),
        "CZlib",
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "VoiceComposerTinyASRTests",
      dependencies: [
        "VoiceComposerTinyASR",
        .product(name: "TinyASR", package: "TinyASRSwift"),
        .product(name: "VoiceComposerDictation", package: "swift-voice-composer"),
      ],
      swiftSettings: swiftSettings
    ),
  ]
)
