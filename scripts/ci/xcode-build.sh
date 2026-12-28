#!/usr/bin/env bash
# Check that scripts/xcode-build.sh builds the Mac library from Xcode's settings.
set -euo pipefail

cd "$(dirname "$0")/../.."
products="$(mktemp -d)"
trap 'rm -rf "$products"' EXIT
PLATFORM_NAME=macosx ARCHS="$(uname -m)" CONFIGURATION=Debug \
    PROJECT_TEMP_DIR="$PWD/rust/target/xcode-build" BUILT_PRODUCTS_DIR="$products" scripts/xcode-build.sh
[ "$(lipo -archs "$products/libuniffi_automerge.a")" = "$(uname -m)" ]
if PLATFORM_NAME=watchos ARCHS=arm64 CONFIGURATION=Debug \
    PROJECT_TEMP_DIR="$products" BUILT_PRODUCTS_DIR="$products" scripts/xcode-build.sh 2>/dev/null; then
    echo "scripts/xcode-build.sh accepted an unsupported platform" >&2
    exit 1
fi
