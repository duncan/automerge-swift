# Automerge-swift

This is a fork of [automerge/automerge-swift](https://github.com/automerge/automerge-swift), the Swift library for [Automerge](https://automerge.org). It's based on the work of upstream's authors and contributors, and has the same MIT license. I check it with [automerge-evals](https://github.com/duncan/automerge-evals), which runs the same scenarios against the Rust, JavaScript and Swift versions of Automerge and has each read documents the others wrote.

Upstream is mostly quiet: its last release was 0.7.2, in December 2025. I ([@duncan](https://github.com/duncan)) am building an app on Automerge and need to keep moving, so I'm developing it here. The fork is on Automerge core 0.13.0 and adds rich text, authors, conflict details, change inspection, cursor exchange and rollback to the Swift API.

I'd be glad to see any or all of this work go upstream, and to help the Automerge maintainers bring it in. If you're interested, just let me know.

The fork supports macOS, iOS, Mac Catalyst and visionOS. The tests pass on macOS and Mac Catalyst. On visionOS they build, but I haven't run them yet. For Linux or WebAssembly, use upstream.

## Versions

Use the tag **`0.13.0-thinki.1`** for a stable API. It's compatible with upstream 0.7.2 apart from the differences below.

`main` has a new API that suits Swift better, and it isn't compatible with that tag or with upstream. Don't follow `main` unless you're ready to change your code with it.

Tags are named for the version of Automerge core they use. The `0.12.0-thinki` releases came with a prebuilt XCFramework. From `0.13.0-thinki.1` on, tags are source only.

## Moving from upstream 0.7.2

This section is about `0.13.0-thinki.1`. Upstream's 295 tests for 0.7.2 pass against it, with one source change to them: `objectType(obj:)` now throws, so call it with `try`.

These also differ:

- **You build the Rust library.** There's no XCFramework to download. See [Linking an Xcode app](#linking-an-xcode-app).
- **It needs Swift 6 tools**, and the Xcode project for the Rust library needs Xcode 27 and targets macOS 27, iOS 27 and visionOS 27.
- **Errors replace many crashes.** An index out of bounds, or a date that Automerge can't store, throws instead of crashing or wrapping around.
- **A failed `Transferable` import throws.** It used to return an empty document.
- **A NaN scalar equals itself,** so values that contain one compare as equal.
- **Dates round to the nearest millisecond.** They used to be cut off, which could move a date by a millisecond each time it was read and written back.

The file format is the same. [automerge-evals](https://github.com/duncan/automerge-evals) checks that this version and 0.7.2 read each other's documents.

## Development

This repository is a subtree of an internal monorepo. It's mirrored with its full history through `git subtree split`. Issues with suggestions are preferred to PRs, because I can't merge PRs here directly.

## Building on Apple platforms

SwiftPM supplies the Swift API and the UniFFI header. The executable links
`libuniffi_automerge.a`. On a Mac with Xcode and rustup, run the same checks
as the mirror from this package root.

```sh
rustup toolchain install 1.100.0 --profile minimal --component clippy,rustfmt
scripts/ci/run.sh
```

This checks Rust formatting, runs Clippy and the Rust unit tests, then runs the Swift tests.
For the Swift suite alone, run `scripts/ci/test.sh`. It builds the Mac library with Cargo and passes it to the Swift linker. Pass a Swift package directory to test a consumer instead.

### Linking an Xcode app

Add the Rust targets for the platforms you build for. macOS needs none.

```sh
# iOS
rustup target add --toolchain 1.100.0 aarch64-apple-ios aarch64-apple-ios-sim
# Mac Catalyst
rustup target add --toolchain 1.100.0 aarch64-apple-ios-macabi
# visionOS
rustup target add --toolchain 1.100.0 aarch64-apple-visionos aarch64-apple-visionos-sim
```

1. Clone this repository at the tag you want, such as with `git clone --branch 0.13.0-thinki.1 https://github.com/duncan/automerge-swift`. Add the checkout as a local Swift package dependency in the package that uses Automerge. Add `.product(name: "Automerge", package: "automerge-swift")` to the consuming target.
2. Drag `rust/uniffi_automerge.xcodeproj` into the app project. Keep the project in place.
3. In the app target’s Build Phases, add **uniffi_automerge.a (static library)** to Target Dependencies and its **libuniffi_automerge.a** product to Link Binary With Libraries. Use the product reference so Xcode selects the library for the destination.
4. Build for the destination you want. Debug builds use Cargo’s dev profile and Release builds use its release profile. The nested project targets macOS, iOS and visionOS 27.0.

The generated project is checked in. After changing crate targets, install
`cargo-xcode` 1.11.2 and run `scripts/generate-xcode.sh` to regenerate it with
the Xcode 27 SDK settings. See [Contributing](CONTRIBUTING.md) for binding changes.

## Using Automerge

```swift
import Automerge

let document = Document()
let colors = try document.change { edit in
    try edit.makeList("colors", ["blue", "red"])
}.result

let other = document.snapshot.fork()
try other.change { try $0.insert("green", at: 0, in: colors) }
try document.change { try $0.remove(at: 0, from: colors) }

try document.merge(other.snapshot)
try document.snapshot.contents() // ["colors": ["green", "red"]]
```

Start with the [quickstart](Sources/Automerge/Automerge.docc/Quickstart.md), then see [changes and history](Sources/Automerge/Automerge.docc/ChangesAndHistory.md) and [sync](Sources/Automerge/Automerge.docc/Sync.md). The API differs from upstream’s, so the upstream documentation doesn’t apply.

To store your own `Codable` types, add the `AutomergeCodable` product and see [its guide](Sources/AutomergeCodable/AutomergeCodable.docc/AutomergeCodable.md).
