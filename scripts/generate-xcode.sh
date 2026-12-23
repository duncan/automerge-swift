#!/usr/bin/env bash
# Regenerate after changing crate targets. Requires cargo-xcode 1.11.2.
set -euo pipefail
cd "$(dirname "$0")/../rust"
cargo +1.100.0 xcode --platforms "macosx iphoneos iphonesimulator xros xrsimulator"

# With ADDITIONAL_SDKS, Xcode 27.3 exports PLATFORM_NAME=macosx even
# for Simulator builds. Match the deployment floor instead of the SDK patch.
# Xcode's PATH also lacks the Homebrew rustup shims.
# shellcheck disable=SC2016 # Preserve literal $HOME and $PATH for Xcode.
sed -i '' '
    /ADDITIONAL_SDKS/d
    s/RUSTUP_TOOLCHAIN = "";/RUSTUP_TOOLCHAIN = "1.100.0";/
    /SDKROOT = macosx;/a\
				IPHONEOS_DEPLOYMENT_TARGET = 27.0;\
				MACOSX_DEPLOYMENT_TARGET = 27.0;\
				XROS_DEPLOYMENT_TARGET = 27.0;
    s|$HOME/.cargo/bin:$PATH|$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$PATH|
    s/cargo build --manifest-path/cargo build --locked --manifest-path/
' uniffi_automerge.xcodeproj/project.pbxproj
