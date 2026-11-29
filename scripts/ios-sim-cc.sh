#!/bin/sh
# ios-sim-cc.sh — the C compiler and linker Nim calls when
# `scripts/test-ios-sim.sh` builds a test for the iOS simulator.
#
# Nim is given this file as `--clang.exe` and `--clang.linkerexe`, so every
# compile (`-c x.c -o x.o`) and the final link come through here with Nim's
# own arguments. We add the simulator target triple and SDK, and run Xcode's
# clang, nothing else.
#
# Why a clean environment (`env -i`): inside the flake dev shell the
# environment is set up for macOS builds against the Nix SDK: SDKROOT,
# DEVELOPER_DIR, MACOSX_DEPLOYMENT_TARGET, NIX_CFLAGS_COMPILE, NIX_LDFLAGS
# and a PATH whose `clang` is the Nix wrapper. Any of them would point the
# compiler at macOS headers or libraries, or override the iOS deployment
# target. Xcode's clang run with none of them, with an explicit `-target`
# and `-isysroot`, builds the same object whether the caller is in the dev
# shell or not.
#
# Inputs (exported by `scripts/test-ios-sim.sh`, which resolves them once):
#   IOS_SIM_CLANG          absolute path of Xcode's clang
#   IOS_SIM_SDK            absolute path of the iPhoneSimulator SDK
#   IOS_SIM_TARGET         clang target triple, e.g. arm64-apple-ios17.0-simulator
#   IOS_SIM_DEVELOPER_DIR  the Xcode developer directory the two came from
set -eu

: "${IOS_SIM_CLANG:?set by scripts/test-ios-sim.sh}"
: "${IOS_SIM_SDK:?set by scripts/test-ios-sim.sh}"
: "${IOS_SIM_TARGET:?set by scripts/test-ios-sim.sh}"
: "${IOS_SIM_DEVELOPER_DIR:?set by scripts/test-ios-sim.sh}"

exec /usr/bin/env -i \
  HOME="${HOME:-/tmp}" TMPDIR="${TMPDIR:-/tmp}" \
  PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  DEVELOPER_DIR="$IOS_SIM_DEVELOPER_DIR" \
  "$IOS_SIM_CLANG" -target "$IOS_SIM_TARGET" -isysroot "$IOS_SIM_SDK" "$@"
