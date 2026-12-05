// swift-tools-version: 6.0
import PackageDescription

/// Dependencies only point downwards:
/// HootFeatures → HootDesign + HootCore → HootGit
let package = Package(
    name: "HootKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "HootGit", targets: ["HootGit"]),
        .library(name: "HootCore", targets: ["HootCore"]),
        .library(name: "HootDesign", targets: ["HootDesign"]),
        .library(name: "HootFeatures", targets: ["HootFeatures"]),
    ],
    targets: [
        .target(name: "HootGit"),
        .target(name: "HootCore", dependencies: ["HootGit"]),
        .target(name: "HootDesign"),
        .target(name: "HootFeatures", dependencies: ["HootGit", "HootCore", "HootDesign"]),
        // Shared fixtures (throwaway repos and remotes). Not a product, so the app never links it.
        .target(name: "HootTestSupport", dependencies: ["HootGit"], path: "Tests/HootTestSupport"),
        .testTarget(name: "HootGitTests", dependencies: ["HootGit", "HootTestSupport"]),
        .testTarget(name: "HootCoreTests", dependencies: ["HootCore", "HootTestSupport"]),
        .testTarget(name: "HootDesignTests", dependencies: ["HootDesign"]),
        .testTarget(name: "HootFeaturesTests", dependencies: ["HootFeatures", "HootCore", "HootGit", "HootTestSupport"]),
    ]
)
