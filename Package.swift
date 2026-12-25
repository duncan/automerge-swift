// swift-tools-version:6.0

import PackageDescription

let package = Package(
    name: "Automerge",
    platforms: [.iOS(.v13), .macOS(.v10_15), .visionOS(.v1)],
    products: [
        .library(name: "Automerge", targets: ["Automerge"]),
        .library(name: "AutomergeCodable", targets: ["AutomergeCodable"]),
    ],
    targets: [
        .target(
            name: "AutomergeUniffi",
            dependencies: ["_CAutomergeUniffi"],
            path: "./AutomergeUniffi"
        ),
        .systemLibrary(name: "_CAutomergeUniffi"),
        .target(
            name: "Automerge",
            dependencies: ["AutomergeUniffi"]
        ),
        .target(name: "AutomergeCodable", dependencies: ["Automerge"]),
        .testTarget(
            name: "AutomergeTests",
            dependencies: ["Automerge"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "AutomergeCodableTests",
            dependencies: ["AutomergeCodable"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
