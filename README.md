# Automerge-swift

> **About this fork.** This is a fork of [automerge/automerge-swift](https://github.com/automerge/automerge-swift), and a mirror. Development now happens in a monorepo for a product that's still in development; this repository is a copy of the package from there, published with `git subtree split` and its full history. Pull requests against this fork's `main` can't be merged, because the next push would conflict with them. Upstream is welcome to take any of the changes here, or all of them.

The project is an [Automerge](https://automerge.org) implementation, a library of data structures for building collaboraative applications, in Swift.
Automerge is cross platform and cross-language, allowing you to provide collaboration support between browsers and native apps.

The [API Documentation](https://automerge.org/automerge-swift/documentation/automerge/) provides an overview of this library and how to use it.

[Automerge Repo (Swift)](http://github.com/automerge/automerge-repo-swift/) is a supplemental library that extends this library.
It adds pluggable network and storage support for Apple platforms for a more "batteries included" result, and is tested with the [JavaScript version of Automerge Repo](https://github.com/automerge/automerge-repo).

The open-source iOS and macOS document-based SwiftUI App [MeetingNotes](https://github.com/automerge/meetingnotes/) provides a show-case for how to use Automerge to build a live, collaborative experience.
MeetingNotes builds over both this library and the repository to provide both WebSocket and peer to peer based networking in the app.

## Building on Apple platforms

SwiftPM supplies the Swift API and the UniFFI header. The executable links
`libuniffi_automerge.a`. Install Rust through rustup and run the Mac tests
from this package root.

```sh
rustup toolchain install 1.100.0 --profile minimal --component clippy,rustfmt
rustup target add --toolchain 1.100.0 aarch64-apple-ios-sim aarch64-apple-ios
scripts/ci/test.sh
```

Pass a Swift package directory to `scripts/ci/test.sh` to test a consumer.
The script builds the host library with Cargo and passes it to the Swift linker.

### Linking an Xcode app

1. Add this checkout as a local Swift package dependency in the package that uses Automerge. Add `.product(name: "Automerge", package: "automerge-swift")` to the consuming target.
2. Drag `rust/uniffi_automerge.xcodeproj` into the app project. Keep the project in place.
3. In the app target’s Build Phases, add **uniffi_automerge.a (static library)** to Target Dependencies and its **libuniffi_automerge.a** product to Link Binary With Libraries. Use the product reference so Xcode selects the library for the destination.
4. Build for My Mac or an iPhone simulator. Debug builds use Cargo’s dev profile and Release builds use its release profile. The nested project targets macOS and iOS 27.0.

The generated project is checked in. After changing crate targets, install
`cargo-xcode` 1.11.2 and run `scripts/generate-xcode.sh` to regenerate it with
the Xcode 27 SDK settings. See [Contributing](CONTRIBUTING.md) for binding changes.

## Using Automerge

```swift
import Automerge
let doc = Document()
let list = try! doc.putObject(obj: ObjId.ROOT, key: "colours", ty: .List)
try! doc.insert(obj: list, index: 0, value: .String("blue"))
try! doc.insert(obj: list, index: 1, value: .String("red"))

let doc2 = doc.fork()
try! doc2.insert(obj: list, index: 0, value: .String("green"))

try! doc.delete(obj: list, index: 0)

try! doc.merge(other: doc2) // `doc` now contains {"colours": ["green", "red"]}
```

For more details on the API, see the [Automerge-swift API documentation](https://automerge.org/automerge-swift/documentation/automerge/) and the articles within.

> Note: There was an earlier project that provided Swift language bindings for Automerge. The repository was [renamed and archived](https://github.com/automerge/automerge-swift-archived), but is available if you are looking for it.