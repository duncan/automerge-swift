#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
for example in Groceries History Sync Trip; do
    scripts/run-example "$example"
done

# Check each article as a single Swift file, exactly as a reader would paste it.
bin="$(swift build --show-bin-path)"
for guide in README.md Sources/Automerge*/Automerge*.docc/*.md; do
    grep -q '^```swift$' "$guide" || continue
    echo "Checking $guide"
    awk '/^```swift$/ { code=1; next } /^```$/ { code=0 } code' "$guide" |
        swiftc -typecheck -warnings-as-errors -swift-version 6 \
            -I "$bin" -I "$bin/Modules" -I Sources/_CAutomergeUniffi -
done
