# Contributing

This repository is a [mirror](README.md) of the Apple package. Keep its sources, tests, build scripts and documentation self-contained. Include tests and documentation for changes to the public API.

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

## Checking a change

Run `scripts/ci/run.sh` from the package root. The [mirror workflow](.github/workflows/ci.yaml) runs the same command on macOS. It checks formatting and linting, runs the Rust unit tests and links the Swift tests against the locally built library.

## Comparing with other Automerge versions

[automerge-evals](https://github.com/duncan/automerge-evals) runs the same scenarios against several Automerge implementations and versions, and has each read documents that the others wrote. `Evals/` holds this package's adapter for it. The adapter is a separate Swift package, so apps that use Automerge never build it.

Clone automerge-evals, then install and build all its adapters as its README describes. From this package root run

```sh
scripts/evals.sh ../automerge-evals
```

This builds the Rust library and the adapter, then prints a table with this package beside the pinned releases. It exits 1 if a case fails, or if a known failure now passes. To record that this package no longer has a failure that upstream's has, set `"swift-fork": null` in that scenario's `xfail` in automerge-evals.

## Benchmarking

The repository has two-dimensional benchmarking as a seperate project in the directory `CollectionBenchmarks`.
It uses the library [swift-collections-benchmarks](https://github.com/apple/swift-collections-benchmark) to run benchmarks that are relevant over the size of the collection.
The benchmark baselines were built on an Apple M1 MacBook Pro.

## Building the docs

Run `scripts/ci/examples.sh` to run the four SwiftPM snippets and type-check the Swift blocks in the README and both DocC catalogs. Keep each article’s blocks in order so readers can paste them into one Swift file.

The script `./scripts/preview-docs.sh` runs a web server previewing the core module’s docs.
This does not pick up all source code changes so you may need to restart the process occasionally.

Documentation is generated using DocC (part of the Swift language toolchain), with content in the Swift source and in the DocC catalogs `Sources/Automerge/Automerge.docc/` and `Sources/AutomergeCodable/AutomergeCodable.docc/`.
