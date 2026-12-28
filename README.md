# Automerge for Swift

This fork of [automerge/automerge-swift](https://github.com/automerge/automerge-swift) introduces a new Swift API. For the stable API, use [`0.13.0-thinki.1` and its README](https://github.com/duncan/automerge-swift/blob/0.13.0-thinki.1/README.md).

[Automerge](https://automerge.org) lets two devices edit the same data offline. Start with a shopping list containing Milk and Eggs. On your phone, remove Milk. On your laptop, put Bread at the front. Both edits use position zero. When you exchange changes, the list contains Bread and Eggs. The phone removed the item it saw, so the new Bread survives.

Your app chooses where to save the document and how to send changes between devices. Try both devices in one Swift program.

## Run your first example

Use the checkout containing this README and [Groceries.swift](Snippets/Groceries.swift). These examples require the new API and won’t compile with `0.13.0-thinki.1`.

On a Mac with Xcode 27 selected and [rustup](https://rustup.rs) installed, run these commands from the directory containing [Package.swift](Package.swift).

```sh
rustup toolchain install 1.100.0 --profile minimal
scripts/run-example Groceries
```

The script builds the Rust library, links it with the Swift code and runs the example. The first build downloads dependencies. Look for these lines at the end.

```text
Same history: true
Before: ["Milk", "Eggs"]
After: ["Bread", "Eggs"]
Reopened: ["Bread", "Eggs", "Tea"]
```

Here’s how the two devices get to the same list. The `change` closure returns a list ID, available as `start.result`. A snapshot holds one version. Forking it gives the laptop its own editable copy.

```swift
import Automerge

let phone = Document()
let start = try phone.change { edit in
    try edit.makeList("groceries", ["Milk", "Eggs"])
}
let groceries = start.result
let original = phone.snapshot

let laptop = original.fork()
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }
try phone.change { try $0.remove(at: 0, from: groceries) }

try phone.merge(laptop.snapshot)
try laptop.merge(phone.snapshot)
print("Same history:", phone.heads == laptop.heads)  // true

func items(in snapshot: Snapshot) throws -> [String] {
    try snapshot.values(in: groceries).compactMap(\.stringValue)
}

print("Before:", try items(in: original))       // ["Milk", "Eggs"]
print("After:", try items(in: phone.snapshot))  // ["Bread", "Eggs"]
```

Each merge updates just its receiver. Once both devices have the same changes, they agree. The [quickstart](Sources/Automerge/Automerge.docc/Quickstart.md) walks through the rest of the example, including saving, reopening and adding Tea.

## Try the other examples

| Run from the package root | Swift source | What to look for |
| --- | --- | --- |
| `scripts/run-example History` | [History.swift](Snippets/History.swift) | [One merge delivers two changes](Sources/Automerge/Automerge.docc/ChangesAndHistory.md). Two edits combine in the title, and the user chooses a shop. |
| `scripts/run-example Sync` | [Sync.swift](Snippets/Sync.swift) | [Two devices exchange messages](Sources/Automerge/Automerge.docc/Sync.md) and agree on Bread and Eggs. |
| `scripts/run-example Trip` | [Trip.swift](Snippets/Trip.swift) | [A Codable draft](Sources/AutomergeCodable/AutomergeCodable.docc/AutomergeCodable.md) adds one vote while two more arrive. The total is three. |

For a text editor, see [text positions, formatting and cursors](Sources/Automerge/Automerge.docc/EditingText.md). For edits that can fail, see [transactions and rollback](Sources/Automerge/Automerge.docc/EditingSafely.md).

## Building on Apple platforms

> [!IMPORTANT]
> **Temporary Rust pin: this checkout builds Automerge 0.13.0 plus [a backported fix](https://github.com/duncan/automerge/commit/4a5c9d7fdeaeb5f643674e95f54991b66a611073), not stock 0.13.0.** On stock 0.13.0, incrementing a conflicted list counter locally can cause a later delete to remove the wrong item ([upstream #1847](https://github.com/automerge/automerge/issues/1847)).
>
> Build the full Rust library locally from [the pinned manifest](rust/Cargo.toml) and [lockfile](rust/Cargo.lock) and relink your app. Don’t reuse a stock 0.13.0 library. Cargo fetches both `automerge` and `hexane` from that exact Git revision. A fresh build needs access to GitHub as well as crates.io. Before building offline, run `cargo +1.100.0 fetch --locked --manifest-path rust/Cargo.toml` while online.
>
> Return to crates.io when an upstream release includes the fix and passes the [Swift regression](Tests/AutomergeTests/Convergence/AutomergeRegressionTests.swift) and the `list-increment-conflict` eval. Update the manifest and lockfile together and keep the regression test.

SwiftPM supplies the Swift API and the UniFFI header. **The final executable also needs the Rust library** `libuniffi_automerge.a`. Adding the Swift package alone leaves the linker missing the Rust functions.

### Try your own code

On a Mac, put your code in `Snippets/MyExample.swift` alongside the four examples. Import `Automerge` and use top-level Swift statements. From the package root, run

```sh
cargo +1.100.0 build --locked --lib --manifest-path rust/Cargo.toml --target-dir rust/target
swift run -Xlinker "$PWD/rust/target/debug/libuniffi_automerge.a" MyExample
```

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

You can pin a commit and let Xcode download it, or use a checkout of your own.

#### Pin a commit

Swift Package Manager downloads the Rust source along with the Swift source, so one pin covers both.

1. Add `https://github.com/duncan/automerge-swift` to the project as a package dependency. Choose the **Commit** rule and the full ID of a commit on `main`. In a Swift package, write `.package(url: "https://github.com/duncan/automerge-swift.git", revision: "<commit>")`. Add the **Automerge** product to the target that imports it, and **AutomergeCodable** to store your own `Codable` types.
2. Add an Aggregate target to the project. In its build settings, set `SUPPORTED_PLATFORMS` and the deployment targets to match the app, `SDKROOT` to `auto`, `ALLOW_TARGET_PLATFORM_SPECIALIZATION` to `YES` and `ENABLE_USER_SCRIPT_SANDBOXING` to `NO`. Without `ALLOW_TARGET_PLATFORM_SPECIALIZATION`, Xcode builds the library for the Mac only.
3. Give that target a Run Script phase, with **Based on dependency analysis** off and `$(BUILT_PRODUCTS_DIR)/libuniffi_automerge.a` as an output file.

    ```sh
    exec "${BUILD_DIR%/Build/*}/SourcePackages/checkouts/automerge-swift/scripts/xcode-build.sh"
    ```

    If you pass `-clonedSourcePackagesDirPath` to `xcodebuild`, the checkout is in that directory instead.
4. In the app target's Build Phases, add the Aggregate target to Target Dependencies. Add `libuniffi_automerge.a` to Link Binary With Libraries, as a file relative to the build products.

#### Use your own checkout

1. Add the checkout to the app as a local Swift package, or declare `.package(path: "../automerge-swift")` in a Swift package. Add the products you import, as above.
2. Drag `rust/uniffi_automerge.xcodeproj` into the app project. Keep the project in place.
3. In the app target’s Build Phases, add **uniffi_automerge.a (static library)** to Target Dependencies and its **libuniffi_automerge.a** product to Link Binary With Libraries. Use the product reference so Xcode selects the library for the destination.

Either way, Debug builds use Cargo’s dev profile and Release builds use its release profile. The nested project targets macOS, iOS and visionOS 27.0. The script uses the Aggregate target’s deployment targets.

## About this fork

This fork builds on the work of upstream’s authors and contributors and retains their MIT license. I check it with [automerge-evals](https://github.com/duncan/automerge-evals), which runs the same scenarios against the Rust, JavaScript and Swift versions of Automerge and has each read documents the others wrote.

Upstream is mostly quiet: its last release was 0.7.2, in December 2025. I ([@duncan](https://github.com/duncan)) am building an app on Automerge and need to keep moving, so I'm developing it here. The fork uses [a patched Automerge core](#building-on-apple-platforms) and adds rich text, authors, conflict details, change inspection, cursor exchange and rollback to the Swift API.

I'd be glad to see any or all of this work go upstream, and to help the Automerge maintainers bring it in. If you're interested, just let me know.

The fork supports macOS, iOS, Mac Catalyst and visionOS. The tests pass on macOS and Mac Catalyst. On visionOS they build, but I haven't run them yet. For Linux or WebAssembly, use upstream.

## Versions

This Swift API is under development. Pin the revision you tested if you need to build against it again. The stable tag [`0.13.0-thinki.1`](https://github.com/duncan/automerge-swift/blob/0.13.0-thinki.1/README.md) follows the older upstream API with the differences below.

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

This package is developed here. Issues and pull requests are welcome. For a larger change, please open an issue first.

To run the same checks as CI, use Xcode and rustup from the package root.

```sh
rustup toolchain install 1.100.0 --profile minimal --component clippy,rustfmt
scripts/ci/run.sh
```

This checks Rust formatting, runs Clippy and the Rust unit tests, then runs the Swift tests and examples, builds the library as an Xcode app would, and checks the guides’ Swift code.
For the Swift suite alone, run `scripts/ci/test.sh`. It builds the Mac library with Cargo and passes it to the Swift linker. Pass a Swift package directory to test a consumer instead, followed by any options for `swift test`.

The generated project is checked in. After changing crate targets, install
`cargo-xcode` 1.11.2 and run `scripts/generate-xcode.sh` to regenerate it with
the Xcode 27 SDK settings. See [Contributing](CONTRIBUTING.md) for binding changes.
