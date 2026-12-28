#!/usr/bin/env bash
set -euo pipefail

# Optionally pass the path to a Swift package that consumes Automerge, then options for swift test.
root="$(cd "$(dirname "$0")/../.." && pwd)"
target="$root/rust/target"
cargo +1.100.0 build --locked --lib --manifest-path "$root/rust/Cargo.toml" --target-dir "$target"
package="${1:-$root}"
if [ $# -gt 0 ]; then shift; fi
exec swift test --package-path "$package" -Xlinker "$target/debug/libuniffi_automerge.a" "$@"
