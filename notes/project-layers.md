# Project layers for Automerge Swift

- `Sources/Automerge` exposes the handwritten Swift API.
- `AutomergeUniffi/automerge.swift` calls the C interface exposed by the `_CAutomergeUniffi` system library as module `automergeFFI`.
- `rust/src/automerge.udl` defines that interface. `rust/uniffi-bindgen.rs` generates the Swift bindings and C header. [Regenerate them together](../CONTRIBUTING.md#building-and-developing).
- `rust/build.rs` generates the Rust scaffolding. The wrapper in `rust/src` implements it using the Automerge crate.
- [Xcode or the Mac test script](../README.md#building-on-apple-platforms) builds and links the static library.
