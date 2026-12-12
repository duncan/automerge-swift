#!/usr/bin/env bash
set -euo pipefail

# Optionally pass the path to a Swift package that consumes Automerge.
root="$(cd "$(dirname "$0")/../.." && pwd)"
target="$root/rust/target"
cargo +1.100.0 build --locked --lib --manifest-path "$root/rust/Cargo.toml" --target-dir "$target"
exec swift test --package-path "${1:-$root}" -Xlinker "$target/debug/libuniffi_automerge.a"
