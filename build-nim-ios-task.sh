#!/usr/bin/env bash
# build-nim-ios-task.sh — Build the IsoNim task app as an iOS static
# library: `task_app/main_ios.nim`, the task app's iOS composition root in
# isonim-examples, into `build/libtask_app_ios.a`, exposing the
# `isonim_task_start` / `isonim_task_stop` C-ABI entry points. The Branded
# target links it; `build-nim-ios.sh` runs this script.
#
# Usage: ./build-nim-ios-task.sh [device|sim]   (default: device)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/build-nim-ios-lib.sh" \
  ../isonim-examples/task_app/main_ios.nim task_app_ios "${1:-device}"
