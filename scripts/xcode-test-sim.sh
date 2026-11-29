#!/usr/bin/env bash
# xcode-test-sim.sh — run the XCTests of the `Native` scheme
# (`ios-app/Tests/IsoNimCocoaTests.swift`, hosted by the IsoNim Native app)
# on an iOS simulator with `xcodebuild test`.
#
# Usage: scripts/xcode-test-sim.sh   (`just xcode-test-sim` regenerates the
#        Xcode project from project.yml first, then runs this.)
#
# The device is chosen, booted and shut down again by `ios-sim-device.sh`,
# the same way `test-ios-sim.sh` does it: $IOS_SIM_DEVICE (a UDID or an
# exact device name) or the first available iPhone, preferring a booted one.
# xcodebuild is handed that device by UDID, so the run does not depend on a
# device model by name existing on the host.
#
# xcodebuild runs under `env -i` (only HOME, TMPDIR, a system PATH and
# DEVELOPER_DIR), so the flake dev shell's SDKROOT, compiler wrappers and
# linker flags never reach the iOS build.
#
# Build products go to $XCODE_DERIVED_DATA (default build/DerivedData-sim,
# ignored by git), never to the shared ~/Library/Developer/Xcode/DerivedData.
# The full xcodebuild log is kept at build/xcode-test-sim.log; the test lines
# and the summary are printed.
#
# Fails when xcodebuild fails (a build error or a failing test), and also when
# it reports no executed test: an empty test bundle passing is not a pass.
# A missing Xcode, simulator runtime or device is a failure, not a skip.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
cd "$ROOT"

die() { echo "xcode-test-sim: $*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || die "needs macOS with Xcode and an iOS simulator runtime"
[ -d IsoNimCocoa.xcodeproj ] || die "no IsoNimCocoa.xcodeproj (run 'just xcode-generate')"

IOS_SIM_LOG_PREFIX=xcode-test-sim
# shellcheck source=ios-sim-device.sh
. "$SCRIPT_DIR/ios-sim-device.sh"

DERIVED="${XCODE_DERIVED_DATA:-build/DerivedData-sim}"
LOG="build/xcode-test-sim.log"
mkdir -p build

echo "xcode-test-sim: running the Native scheme's XCTests on $NAME ($UDID)"
status=0
/usr/bin/env -i HOME="${HOME:-/tmp}" TMPDIR="${TMPDIR:-/tmp}" \
  PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR="$DEVDIR" \
  /usr/bin/xcodebuild test \
    -project IsoNimCocoa.xcodeproj \
    -scheme Native \
    -destination "platform=iOS Simulator,id=$UDID" \
    -configuration Debug \
    -derivedDataPath "$DERIVED" \
    >"$LOG" 2>&1 || status=$?

grep -E "Test Case .*(passed|failed)|Executed [0-9]+ tests?|error:|\*\* .* \*\*" "$LOG" || true

if [ "$status" != 0 ]; then
  echo "xcode-test-sim: xcodebuild failed (exit $status); last lines of $LOG:" >&2
  tail -40 "$LOG" >&2
  exit 1
fi
grep -qE "Executed [1-9][0-9]* tests?, with 0 failures" "$LOG" ||
  die "xcodebuild reported no executed test (see $LOG)"
echo "xcode-test-sim: passed"
