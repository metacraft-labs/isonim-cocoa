#!/usr/bin/env bash
# build-nim-ios.sh — Compile the Nim library the iOS app's Nim-driven
# targets (the Branded and NimNative schemes) link against.
#
# Those targets run the IsoNim task app from its iOS composition root in
# isonim-examples (`task_app/main_ios.nim`), so this script is kept as the
# documented spelling and runs `build-nim-ios-task.sh`, which builds
# `build/libtask_app_ios.a`.
#
# Usage: ./build-nim-ios.sh [device|sim]   (default: device)

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/build-nim-ios-task.sh" "$@"
