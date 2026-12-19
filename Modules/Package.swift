// swift-tools-version: 6.2
// Feature* modules never depend on Source* modules or on each other.
import PackageDescription

let package = Package(
    name: "Glimmer",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "FrameCore", targets: ["FrameCore"]),
        .library(name: "FrameNetwork", targets: ["FrameNetwork"]),
        .library(name: "FrameStorage", targets: ["FrameStorage"]),
        .library(name: "FrameImages", targets: ["FrameImages"]),
        .library(name: "FrameUI", targets: ["FrameUI"]),
        .library(name: "FrameDownloads", targets: ["FrameDownloads"]),
        .library(name: "FrameSubtitles", targets: ["FrameSubtitles"]),
        .library(name: "FeatureBrowse", targets: ["FeatureBrowse"]),
        .library(name: "FeatureDetail", targets: ["FeatureDetail"]),
        .library(name: "FeatureReader", targets: ["FeatureReader"]),
        .library(name: "FeaturePlayer", targets: ["FeaturePlayer"]),
        .library(name: "FeatureLibrary", targets: ["FeatureLibrary"]),
        .library(name: "FeatureSettings", targets: ["FeatureSettings"]),
        .library(name: "SourceJM", targets: ["SourceJM"]),
        .library(name: "SourceMock", targets: ["SourceMock"]),
        .library(name: "SourceAnime", targets: ["SourceAnime"]),
        .library(name: "SourceMissAV", targets: ["SourceMissAV"]),
        .library(name: "SourceTangxin", targets: ["SourceTangxin"]),
        .library(name: "SourceChigua", targets: ["SourceChigua"]),
    ],
    dependencies: [
        // The only third-party library, and only for HTML parsing in HTML sources (MIT).
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.7.0"),
    ],
    targets: [
        // Foundation layer
        .target(name: "FrameCore"),
        .target(name: "FrameNetwork", dependencies: ["FrameCore"]),

        // App services
        .target(name: "FrameStorage", dependencies: ["FrameCore"]),
        .target(name: "FrameImages", dependencies: ["FrameCore", "FrameNetwork"]),
        .target(name: "FrameDownloads", dependencies: ["FrameCore", "FrameNetwork", "FrameStorage", "FrameImages"]),
        // Subtitles: audio extraction, speech recognition, translation.
        .target(name: "FrameSubtitles", dependencies: ["FrameCore", "FrameNetwork", "FrameStorage"]),

        // UI foundation
        .target(name: "FrameUI", dependencies: ["FrameCore", "FrameImages"], resources: [.process("Shaders")]),

        // Features: FrameCore, FrameUI and app services only. Never Source*, never each other.
        .target(name: "FeatureBrowse", dependencies: ["FrameCore", "FrameUI", "FrameStorage"]),
        .target(name: "FeatureDetail", dependencies: ["FrameCore", "FrameUI", "FrameStorage", "FrameDownloads"]),
        .target(name: "FeatureReader", dependencies: ["FrameCore", "FrameUI", "FrameImages", "FrameStorage"]),
        .target(name: "FeaturePlayer", dependencies: ["FrameCore", "FrameUI", "FrameSubtitles", "FrameDownloads"]),
        .target(name: "FeatureLibrary", dependencies: ["FrameCore", "FrameUI", "FrameStorage", "FrameDownloads"]),
        .target(name: "FeatureSettings", dependencies: ["FrameCore", "FrameUI", "FrameImages", "FrameStorage", "FrameSubtitles"]),

        // Sources: FrameCore and FrameNetwork only.
        .target(name: "SourceJM", dependencies: ["FrameCore", "FrameNetwork"]),
        .target(name: "SourceMock", dependencies: ["FrameCore"]),
        .target(name: "SourceAnime", dependencies: ["FrameCore", "FrameNetwork", .product(name: "SwiftSoup", package: "SwiftSoup")]),
        .target(name: "SourceMissAV", dependencies: ["FrameCore", "FrameNetwork", .product(name: "SwiftSoup", package: "SwiftSoup")]),
        .target(name: "SourceTangxin", dependencies: ["FrameCore", "FrameNetwork", .product(name: "SwiftSoup", package: "SwiftSoup")]),
        .target(name: "SourceChigua", dependencies: ["FrameCore", "FrameNetwork", .product(name: "SwiftSoup", package: "SwiftSoup")]),

        // Tests
        .testTarget(name: "FrameCoreTests", dependencies: ["FrameCore"]),
        .testTarget(name: "FeatureBrowseTests", dependencies: ["FeatureBrowse", "FrameCore"]),
        .testTarget(name: "FeatureLibraryTests", dependencies: ["FeatureLibrary", "FrameCore", "FrameStorage"]),
        .testTarget(name: "FeaturePlayerTests", dependencies: ["FeaturePlayer", "FrameUI", "FrameCore"]),
        .testTarget(name: "FrameNetworkTests", dependencies: ["FrameNetwork"]),
        .testTarget(name: "FrameStorageTests", dependencies: ["FrameStorage"]),
        .testTarget(name: "FrameImagesTests", dependencies: ["FrameImages"]),
        .testTarget(name: "FrameSubtitlesTests", dependencies: ["FrameSubtitles", "FrameStorage"]),
        .testTarget(name: "FrameDownloadsTests", dependencies: ["FrameDownloads", "FrameStorage", "FrameImages", "FrameNetwork"]),
        .testTarget(name: "SourceMockTests", dependencies: ["SourceMock"]),
        .testTarget(name: "SourceAnimeTests", dependencies: ["SourceAnime", "FrameNetwork"], resources: [.copy("Fixtures")]),
        .testTarget(name: "SourceMissAVTests", dependencies: ["SourceMissAV", "FrameNetwork"]),
        .testTarget(name: "SourceTangxinTests", dependencies: ["SourceTangxin", "FrameNetwork"]),
        .testTarget(name: "SourceChiguaTests", dependencies: ["SourceChigua", "FrameNetwork"]),
        .testTarget(name: "SourceJMTests", dependencies: ["SourceJM", "FrameNetwork", "FrameImages"], resources: [.copy("Fixtures")]),
    ]
)
