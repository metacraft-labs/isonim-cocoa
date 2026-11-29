#!/usr/bin/env bash
# build-nim-ios-stream.sh — Build the Stream app's Nim library:
# `ios-app/stream_nim.nim`, which imports both demo entries
# (the task app and the settings demo), into `build/libstream_nim_ios.a`.
# One library, so the Stream binary holds one Nim runtime; see
# `build-nim-ios-lib.sh` for why two would corrupt memory.
#
# Usage: ./build-nim-ios-stream.sh [device|sim]   (default: device)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/build-nim-ios-lib.sh" \
  ios-app/stream_nim.nim stream_nim_ios "${1:-device}"
