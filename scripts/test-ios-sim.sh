#!/usr/bin/env bash
# test-ios-sim.sh — build Nim test files as iOS simulator executables and run
# them on a simulator device, for the UIKit renderer, which needs UIKit and so
# cannot be linked for the macOS target the other suites use.
#
# Usage: scripts/test-ios-sim.sh tests/test_a.nim [tests/test_b.m ...]
#        (`just test-ios-sim` passes the UIKit suites.)
#
# A `.nim` file is a Nim test program. A `.m` file is an Objective-C driver
# for an app's Nim library: its `// test-ios-sim-library: <module.nim>`
# line names the module, which is built into a static library by
# `build-nim-ios-lib.sh` (the script that builds the apps' libraries) and
# linked into the driver as the app targets link theirs. The driver has its
# own `main` and calls the library's C entry points, as the Swift shells do.
#
# HOW IT WORKS
#   1. Resolves Xcode (the developer directory `xcode-select -p` names, or
#      $IOS_SIM_DEVELOPER_DIR), its clang and its iPhoneSimulator SDK.
#   2. Picks a simulator device: $IOS_SIM_DEVICE (a UDID or an exact device
#      name) or else the first available iPhone on an iOS runtime, preferring
#      one that is already booted. If the device is shut down it is booted
#      and, when the script exits, shut down again, so the host is left as it
#      was found.
#   3. Builds each Nim test with the dev shell's (or PATH's) `nim`, as a plain
#      executable for the simulator: `--os:macosx -d:ios` (iOS is Darwin to
#      Nim, the same choice `build-nim-ios.sh` makes) with
#      `scripts/ios-sim-cc.sh` as the C compiler and linker, which runs
#      Xcode's clang with `-target <arch>-apple-ios17.0-simulator -isysroot
#      <SDK>` in a clean environment (see that file for why).
#   4. Runs each binary with `xcrun simctl spawn <device> <binary>`. No app
#      bundle, no XCTest: a simulator process can exec a host path directly,
#      `simctl spawn` returns the child's exit status, and the process's
#      main thread is the thread UIKit wants views created on. A test that
#      fails `std/unittest` exits 1, so the status is all we need.
#
# A missing Xcode, SDK, simulator runtime or device is a FAILURE, not a
# skip: whoever runs this asked for the UIKit suites to run.
#
# Works inside the flake dev shell (`nix develop -c just test-ios-sim`) and
# outside it: every Xcode tool is run under `env -i` with only the variables
# it needs, so the dev shell's SDKROOT / DEVELOPER_DIR / Nix compiler
# wrappers never reach it.
#
# Artefacts: executables in build/ios-sim/, intermediates in
# nimcache/ios-sim/<stem>/; a driver's library in build/lib<stem>.a, its
# intermediates in nimcache/ios-<stem>-sim/ (all ignored by git).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
cd "$ROOT"

die() { echo "test-ios-sim: $*" >&2; exit 1; }

[ "$#" -gt 0 ] || die "usage: $0 tests/test_x.nim [...]"
[ "$(uname -s)" = Darwin ] || die "needs macOS with Xcode and an iOS simulator runtime"
command -v nim >/dev/null || die "no nim on PATH (run inside 'nix develop')"

# ---------------------------------------------------------------------------
# 1. Xcode, clang and the simulator SDK
# ---------------------------------------------------------------------------
DEVDIR="${IOS_SIM_DEVELOPER_DIR:-$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/xcode-select -p 2>/dev/null || true)}"
[ -n "$DEVDIR" ] && [ -d "$DEVDIR" ] || die "no Xcode developer directory (xcode-select -p)"

# Every Xcode tool runs with a clean environment; see the header.
xc() {
  /usr/bin/env -i HOME="${HOME:-/tmp}" TMPDIR="${TMPDIR:-/tmp}" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR="$DEVDIR" \
    /usr/bin/xcrun "$@"
}

SDK="$(xc --sdk iphonesimulator --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK" ] && [ -d "$SDK" ] ||
  die "no iPhoneSimulator SDK in $DEVDIR (a full Xcode is needed, not the Command Line Tools)"
CLANG="$(xc --sdk iphonesimulator --find clang)"

case "$(uname -m)" in
  arm64)  ARCH=arm64;  NIMCPU=arm64 ;;
  x86_64) ARCH=x86_64; NIMCPU=amd64 ;;
  *) die "unsupported host architecture $(uname -m)" ;;
esac
TARGET="$ARCH-apple-ios17.0-simulator"

export IOS_SIM_CLANG="$CLANG" IOS_SIM_SDK="$SDK" IOS_SIM_TARGET="$TARGET" \
       IOS_SIM_DEVELOPER_DIR="$DEVDIR"

# ---------------------------------------------------------------------------
# 2. The simulator device
# ---------------------------------------------------------------------------
# `simctl list devices available` prints a "-- iOS 26.2 --" header per
# runtime followed by lines "    iPhone 17 Pro (UDID) (Shutdown)".
DEVICES="$(xc simctl list devices available 2>/dev/null)" ||
  die "xcrun simctl failed; is the iOS simulator installed?"
IOS_DEVICES="$(printf '%s\n' "$DEVICES" |
  awk '/^-- iOS /{ios=1; next} /^-- /{ios=0} ios && /\([0-9A-F-]{36}\)/')"

if [ -n "${IOS_SIM_DEVICE:-}" ]; then
  LINE="$(printf '%s\n' "$IOS_DEVICES" |
    awk -v d="$IOS_SIM_DEVICE" 'index($0, "(" d ")") || index($0, "    " d " (") == 1 {print; exit}')"
  [ -n "$LINE" ] || die "IOS_SIM_DEVICE=$IOS_SIM_DEVICE is not an available iOS simulator device"
else
  LINE="$(printf '%s\n' "$IOS_DEVICES" | grep 'iPhone' | grep '(Booted)' | head -1 || true)"
  [ -n "$LINE" ] || LINE="$(printf '%s\n' "$IOS_DEVICES" | grep 'iPhone' | head -1 || true)"
  [ -n "$LINE" ] || die "no available iPhone simulator on an iOS runtime (xcrun simctl list devices available)"
fi
UDID="$(printf '%s\n' "$LINE" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')"
NAME="$(printf '%s\n' "$LINE" | sed -E 's/^ *(.*) \([0-9A-F-]{36}\).*/\1/')"

BOOTED_HERE=0
shutdown_if_booted_here() {
  if [ "$BOOTED_HERE" = 1 ]; then
    echo "test-ios-sim: shutting down $NAME ($UDID), which was shut down before"
    xc simctl shutdown "$UDID" || echo "test-ios-sim: WARNING: could not shut down $UDID" >&2
  fi
}
trap shutdown_if_booted_here EXIT

if printf '%s\n' "$LINE" | grep -q '(Booted)'; then
  echo "test-ios-sim: using $NAME ($UDID), already booted"
else
  echo "test-ios-sim: booting $NAME ($UDID)"
  BOOTED_HERE=1
  # `bootstatus -b` boots the device if needed and waits until it is ready.
  xc simctl bootstatus "$UDID" -b >/dev/null || die "could not boot $UDID"
fi

# ---------------------------------------------------------------------------
# 3 and 4. Build and run each test
# ---------------------------------------------------------------------------
mkdir -p build/ios-sim
PASSED=()
FAILED=()
for src in "$@"; do
  [ -f "$src" ] || die "no such test file: $src"
  case "$src" in
    *.nim)
      stem="$(basename "$src" .nim)"
      bin="$ROOT/build/ios-sim/$stem"
      echo "test-ios-sim: building $src for $TARGET"
      nim c --hints:off \
        --os:macosx -d:ios --cpu:"$NIMCPU" \
        --cc:clang \
        --clang.exe:"$SCRIPT_DIR/ios-sim-cc.sh" \
        --clang.linkerexe:"$SCRIPT_DIR/ios-sim-cc.sh" \
        --nimcache:"nimcache/ios-sim/$stem" \
        --out:"$bin" "$src"
      ;;
    *.m)
      # An app-library driver: the Nim module named on its
      # `// test-ios-sim-library: <module.nim>` line is built into a static
      # library by `build-nim-ios-lib.sh`, the script that builds the apps'
      # libraries, under the driver's own name (so the apps' archives are
      # not replaced), and the driver is linked against it the way the app
      # targets link theirs: a plain `-l`, no `-force_load`, so only the
      # objects the entry points reach are linked.
      stem="$(basename "$src" .m)"
      bin="$ROOT/build/ios-sim/$stem"
      module="$(sed -n 's|^// test-ios-sim-library: *||p' "$src" | head -1)"
      [ -n "$module" ] || die "$src has no '// test-ios-sim-library: <module.nim>' line"
      echo "test-ios-sim: building $module as lib$stem.a for the simulator"
      "$ROOT/build-nim-ios-lib.sh" "$module" "$stem" sim >/dev/null
      echo "test-ios-sim: building $src for $TARGET"
      "$SCRIPT_DIR/ios-sim-cc.sh" -fobjc-arc -I"$ROOT/tests" "$src" \
        -L"$ROOT/build" -l"$stem" \
        -framework UIKit -framework Foundation -lc++ \
        -o "$bin"
      ;;
    *) die "not a Nim test or an Objective-C driver: $src" ;;
  esac
  echo "test-ios-sim: running $stem on $NAME"
  status=0
  xc simctl spawn "$UDID" "$bin" || status=$?
  if [ "$status" = 0 ]; then
    PASSED+=("$stem")
  else
    echo "test-ios-sim: $stem FAILED (exit $status)" >&2
    FAILED+=("$stem (exit $status)")
  fi
done

echo "test-ios-sim: ${#PASSED[@]} of $# test files passed on $NAME ($UDID)"
if [ "${#FAILED[@]}" -gt 0 ]; then
  printf 'test-ios-sim: FAILED: %s\n' "${FAILED[@]}" >&2
  exit 1
fi
