# Contributing

Issues for this library are tracked on GitHub: [https://github.com/automerge/automerge-swift/issues](https://github.com/automerge/automerge-swift/issues)

Feel free to [join the Automerge Discord Server](https://discord.gg/HrpnPAU5zx), which includes a channel for `#automerge-swift`, for conversation about this library or Automerge in general.

## Building and Developing

Follow the [Apple build instructions](README.md#building-on-apple-platforms).
For Rust implementation changes, run `scripts/ci/test.sh` to rebuild and test.

When changing `rust/src/automerge.udl`, update the Rust implementation and regenerate the checked-in Swift bindings and C interface together. From the package root run

```sh
(cd rust && cargo +1.100.0 run --locked --features=uniffi/cli --bin uniffi-bindgen generate src/automerge.udl --language swift --no-format --out-dir ../AutomergeUniffi)
cp AutomergeUniffi/automergeFFI.h Sources/_CAutomergeUniffi/include/
cp AutomergeUniffi/automergeFFI.modulemap Sources/_CAutomergeUniffi/include/module.modulemap
scripts/ci/test.sh
```

See [Project layers](notes/project-layers.md) for how the pieces fit together.

## Dependencies

The Automerge package intentionally holds no additional package dependencies, aside from the core Automerge library. Anything that requires additional package dependencies is not a good fit for this library, and should be developed in an external package/project. For example, [Automerge-repo-swift](http://github.com/automerge/automerge-repo-swift/) adds a number of other dependencies to enable platform-specific transports, storage management, etc.

The supplementary package, `AutomergeUtilities` depends ONLY on Automerge, intended for tooling primarily to assist when debugging or testing.

## Pull Requests

If you're intending to work on the project, please open an issue for the work you're doing, and not just a pull-request unless it is a very simple bug or typo fix.
Work on the project is discussed in the [Automerge Discord Server](https://discord.gg/HrpnPAU5zx), in the `#automerge-swift` channel (under `ports`).
If you have an interactive question, want to discuss a bit of feature development, or want to request more immediate review of something, please contact in Discord.

When adding code to the project, any features should include tests and documentation updates to match.

### Formatting, Linting, and Tests

The rust layer (`./rust/lib.rs`) is not expected to have any tests. It is expected to compile, be formatted with the `cargo fmt` command, and pass the Rust linter, `clippy`. To check
the code locally, run the following commands:

```bash
./scripts/ci/clippy.sh
./scripts/ci/rustfmt.sh
```

Tests are in Swift, as a test target defined on the primary deliverable: `Automerge`.
The source for the tests is `Tests/AutomergeTests/`.

Swift code is expected to be formatting with `swiftformat`, but commits are not gated on adherance to formatting.
As a general practice, please run `swiftformat .` to format all Swift code in the project consistently.

### Continuous Integration

In addition to the formatting and linting for the Rust code, the CI system always builds a new framework and runs the tests.
All are expected to pass before a Pull Request is merged.

## Benchmarking

The repository has two-dimensional benchmarking as a seperate project in the directory `CollectionBenchmarks`.
It uses the library [swift-collections-benchmarks](https://github.com/apple/swift-collections-benchmark) to run benchmarks that are relevant over the size of the collection.
The benchmark baselines were built on an Apple M1 MacBook Pro.

## Building the docs

The script `./scripts/preview-docs.sh` will run a web server previewing the docs.
This does not pick up all source code changes so you may need to restart the process occasionally.

Documentation is generated using DocC (part of the Swift language toolchain), with content housed in the source code, both in the Swift source and in a DocC catalog directory for each module:

* `Sources/Automerge/Automerge.docc/`
* `Sources/AutomergeUtilities/AutomergeUtilities.docc/`

Documentation is updated manually, typically as a follow-up to a point release.

## Releasing Updates

The full process of releasing updates for the library is detailed in [Release Process](./notes/release-process.md)
