#!/usr/bin/env bash
# Run automerge-evals against this package and print a table that compares it with the
# releases of Automerge that the evals pin.
#
# Usage: scripts/evals.sh PATH_TO_AUTOMERGE_EVALS
set -euo pipefail

if [ $# -ne 1 ] || [ ! -f "$1/versions.json" ]; then
    echo "usage: scripts/evals.sh PATH_TO_AUTOMERGE_EVALS (with its adapters built)" >&2
    exit 2
fi
evals="$(cd "$1" && pwd)"
root="$(cd "$(dirname "$0")/.." && pwd)"
target="$root/rust/target"
build="$root/Evals/.build"
adapter="$build/debug/automerge-eval-swift"

cargo +1.100.0 build --locked --lib --manifest-path "$root/rust/Cargo.toml" --target-dir "$target"
# SwiftPM doesn't relink when only the Rust library changed.
rm -f "$adapter"
# SwiftPM reports progress on stdout, which is for the table.
swift build --package-path "$root/Evals" -Xlinker "$target/debug/libuniffi_automerge.a" >&2

node "$root/Evals/request-test.mjs"

core="$(awk '/^name = "automerge"$/ { getline; gsub(/"/, "", $3); print $3 }' "$root/rust/Cargo.lock")"
revision="$(git -C "$root" rev-parse HEAD)"
version="$core+${revision:0:12}"
if [ -n "$(git -C "$root" status --porcelain -- "$root")" ]; then version="$version.modified"; fi

# Add this build to the evals' own pins.
node - "$evals/versions.json" "$build/versions.json" "$adapter" "$version" "$revision" <<'JS'
const { readFileSync, writeFileSync } = require("node:fs")
const [pins, out, adapter, version, revision] = process.argv.slice(2)
const manifest = JSON.parse(readFileSync(pins, "utf8"))
manifest.builds = {
  ...manifest.builds,
  "swift-fork": {
    family: "swift",
    command: [adapter, version],
    package: "duncan/automerge-swift",
    version,
    revision,
    platforms: ["darwin"],
  },
}
writeFileSync(out, JSON.stringify(manifest, null, 2) + "\n")
JS
echo "Investigate a case with --adapter swift-fork --manifest $build/versions.json" >&2
exec node "$evals/runner/results.js" --manifest "$build/versions.json"
