// swift-tools-version:6.0

import PackageDescription

let package = Package(
    name: "Automerge",
    platforms: [.iOS(.v13), .macOS(.v10_15), .visionOS(.v1)],
    products: [
        .library(name: "Automerge", targets: ["Automerge", "AutomergeUtilities"]),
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
        .target(
            name: "AutomergeUtilities",
            dependencies: ["Automerge"]
        ),
        .testTarget(
            name: "AutomergeTests",
            dependencies: ["Automerge", "AutomergeUtilities"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
