#!/usr/bin/env bash
# build-nim-ios-settings.sh — Build the IsoNim settings demo as an iOS
# static library: `settings_app/main_ios_entry.nim` (isonim-examples) into
# `build/libsettings_app_ios.a`, exposing the `isonim_settings_start` /
# `isonim_settings_stop` C-ABI entry points. No app target links it on its
# own (the Stream app links both demos through `build-nim-ios-stream.sh`);
# it is kept for building and inspecting the settings entry by itself.
#
# Usage: ./build-nim-ios-settings.sh [device|sim]   (default: device)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/build-nim-ios-lib.sh" \
  ../isonim-examples/settings_app/main_ios_entry.nim settings_app_ios "${1:-device}"
