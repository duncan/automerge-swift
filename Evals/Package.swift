// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "automerge-eval-swift",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "automerge-swift", path: "../")],
    targets: [
        .executableTarget(
            name: "automerge-eval-swift",
            dependencies: [.product(name: "Automerge", package: "automerge-swift")],
            path: "Sources"
        )
    ]
)
