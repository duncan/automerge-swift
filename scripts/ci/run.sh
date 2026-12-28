#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
./rustfmt.sh
./clippy.sh
./rust-test.sh
./test.sh
./xcode-build.sh
./examples.sh
