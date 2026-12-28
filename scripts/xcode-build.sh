#!/usr/bin/env bash
# Build the Rust library for the destination Xcode is building.
#
# Run this from a Run Script phase, in a target that your app depends on. See "Linking an Xcode
# app" in README.md. It reads Xcode's build settings, and writes
# $BUILT_PRODUCTS_DIR/libuniffi_automerge.a. Cargo's files go to $PROJECT_TEMP_DIR, so the
# checkout can be read-only.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
: "${PLATFORM_NAME:?Run this from an Xcode Run Script phase}" "${ARCHS:?}" "${CONFIGURATION:?}"
: "${PROJECT_TEMP_DIR:?}" "${BUILT_PRODUCTS_DIR:?}"

case "$PLATFORM_NAME" in
    macosx) os=darwin; [ "${IS_MACCATALYST:-NO}" = YES ] && os=ios-macabi ;;
    iphoneos) os=ios ;;
    iphonesimulator) os=ios-sim ;;
    xros) os=visionos ;;
    xrsimulator) os=visionos-sim ;;
    *) echo "error: Automerge doesn't support $PLATFORM_NAME" >&2; exit 1 ;;
esac

target="$PROJECT_TEMP_DIR/cargo_target"
options=(--locked --lib --manifest-path "$root/rust/Cargo.toml" --target-dir "$target")
profile=release
# As in the generated Xcode project, only Debug uses Cargo's dev profile.
if [ "$CONFIGURATION" = Debug ]; then profile=debug; else options+=(--release); fi

# Xcode's environment describes the destination, and breaks the build scripts and macros that
# Cargo runs on the Mac. Pass on only what Cargo needs. Xcode's PATH also lacks rustup.
environment=(
    "HOME=$HOME"
    "PATH=$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:/usr/bin:/bin:/usr/sbin:/sbin"
)
for name in CARGO_HOME RUSTUP_HOME DEVELOPER_DIR HTTPS_PROXY https_proxy \
    MACOSX_DEPLOYMENT_TARGET IPHONEOS_DEPLOYMENT_TARGET XROS_DEPLOYMENT_TARGET; do
    if [ -n "${!name:-}" ]; then environment+=("$name=${!name}"); fi
done

libraries=()
for arch in $ARCHS; do
    if [ "$arch" = arm64 ]; then arch=aarch64; fi
    env -i "${environment[@]}" cargo +1.100.0 build "${options[@]}" --target "$arch-apple-$os"
    libraries+=("$target/$arch-apple-$os/$profile/libuniffi_automerge.a")
done

# Replace the library only when it changed, so that Xcode doesn't link again for nothing.
output="$BUILT_PRODUCTS_DIR/libuniffi_automerge.a"
mkdir -p "$BUILT_PRODUCTS_DIR"
new="$(mktemp "$BUILT_PRODUCTS_DIR/libuniffi_automerge.XXXXXX")"
trap 'rm -f "$new"' EXIT
lipo -create "${libraries[@]}" -output "$new"
if ! cmp -s "$new" "$output"; then
    chmod 644 "$new"
    mv "$new" "$output"
fi
