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
        .target(name: "HootFeatures", dependencies: ["HootCore", "HootDesign"]),
        .testTarget(name: "HootGitTests", dependencies: ["HootGit"]),
        .testTarget(name: "HootCoreTests", dependencies: ["HootCore"]),
        .testTarget(name: "HootFeaturesTests", dependencies: ["HootFeatures"]),
    ]
)
