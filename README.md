# Automerge-swift

This fork builds [Automerge](https://automerge.org) for Apple apps. It includes the Swift API, the UniFFI bindings and a native Rust wrapper. Cargo builds Automerge core from the version in `rust/Cargo.lock`.

Development happens in a monorepo. The public fork mirrors this package with its full history through `git subtree split`. Direct merges into the mirror would prevent its next fast-forward. Upstream is welcome to use these changes.

For other platforms, see [upstream](https://github.com/automerge/automerge-swift). This fork ships source. Applications link a native static library built for their destination.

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

For iOS devices and an Apple silicon simulator, add the Rust targets first.

```sh
rustup target add --toolchain 1.100.0 aarch64-apple-ios-sim aarch64-apple-ios
```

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

See [the upstream API documentation](https://automerge.org/automerge-swift/documentation/automerge/) for shared concepts and the [Swift sources](Sources/Automerge/) for this fork’s API.
