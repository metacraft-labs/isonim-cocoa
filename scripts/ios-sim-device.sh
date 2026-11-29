# ios-sim-device.sh — resolve Xcode and pick, boot and later shut down an iOS
# simulator device. Sourced (not run) by the scripts that run tests on the
# simulator, so `test-ios-sim.sh` (Nim suites spawned with `simctl spawn`)
# and `xcode-test-sim.sh` (the XCTests of the `Native` scheme) choose the
# device the same way and leave the host as they found it.
#
# The caller defines `die MESSAGE` (print and exit non-zero) and sets
# IOS_SIM_LOG_PREFIX (the name its messages start with) before sourcing.
#
# After sourcing:
#   DEVDIR  the Xcode developer directory: $IOS_SIM_DEVELOPER_DIR, or else
#           the one `xcode-select -p` names
#   xc ...  runs `xcrun ...` with a clean environment (see below)
#   UDID    the chosen device's UDID; NAME its name
# and the device is booted. If this file booted it, an EXIT trap shuts it
# down again; the caller must not replace that trap.
#
# Device choice: $IOS_SIM_DEVICE (a UDID or an exact device name), or else
# the first available iPhone on an iOS runtime, preferring one that is
# already booted.
#
# A missing Xcode, simulator runtime or device is a failure (`die`), not a
# skip: whoever runs these scripts asked for the simulator tests to run.

DEVDIR="${IOS_SIM_DEVELOPER_DIR:-$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/xcode-select -p 2>/dev/null || true)}"
[ -n "$DEVDIR" ] && [ -d "$DEVDIR" ] || die "no Xcode developer directory (xcode-select -p)"

# Every Xcode tool runs with a clean environment, so the flake dev shell's
# SDKROOT / DEVELOPER_DIR / Nix compiler wrappers never reach it.
xc() {
  /usr/bin/env -i HOME="${HOME:-/tmp}" TMPDIR="${TMPDIR:-/tmp}" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR="$DEVDIR" \
    /usr/bin/xcrun "$@"
}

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

IOS_SIM_BOOTED_HERE=0
ios_sim_shutdown_if_booted_here() {
  if [ "$IOS_SIM_BOOTED_HERE" = 1 ]; then
    echo "$IOS_SIM_LOG_PREFIX: shutting down $NAME ($UDID), which was shut down before"
    # `simctl shutdown` refuses a device that is already shut down (a tool
    # such as xcodebuild may have shut it down itself); that is the state we
    # want, so only an error on a device still booted is worth a warning.
    if ! xc simctl shutdown "$UDID" 2>/dev/null &&
       xc simctl list devices 2>/dev/null | grep -F "($UDID)" | grep -q '(Booted)'; then
      echo "$IOS_SIM_LOG_PREFIX: WARNING: could not shut down $UDID" >&2
    fi
  fi
}
trap ios_sim_shutdown_if_booted_here EXIT

if printf '%s\n' "$LINE" | grep -q '(Booted)'; then
  echo "$IOS_SIM_LOG_PREFIX: using $NAME ($UDID), already booted"
else
  echo "$IOS_SIM_LOG_PREFIX: booting $NAME ($UDID)"
  IOS_SIM_BOOTED_HERE=1
  # `bootstatus -b` boots the device if needed and waits until it is ready.
  xc simctl bootstatus "$UDID" -b >/dev/null || die "could not boot $UDID"
fi
