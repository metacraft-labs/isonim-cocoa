#!/usr/bin/env bash
# build-nim-ios-lib.sh — Compile one Nim module to an iOS (ARM64 device or
# simulator) static library for the iOS app's targets to link.
#
# Usage: ./build-nim-ios-lib.sh <module.nim> <libname> [device|sim]
#   <module.nim>  the Nim module to build, relative to this directory
#   <libname>     the archive to write, as build/lib<libname>.a
#   device|sim    the platform (default: device)
#
# The per-library scripts call this one:
#   build-nim-ios-task.sh     task_app/main_ios.nim (isonim-examples) → libtask_app_ios.a
#   build-nim-ios-settings.sh settings_app/main_ios_entry.nim         → libsettings_app_ios.a
#   build-nim-ios-stream.sh   ios-app/stream_nim.nim    → libstream_nim_ios.a
#
# HOW: Nim generates C only (`--compileOnly --app:staticlib --noMain`),
# then the C files Nim's build manifest lists as changed (`compile`) are
# compiled with Xcode's clang for the iOS target, and exactly the objects
# the manifest says make up the program (`link`) are archived.
# Xcode's tools are named by absolute path to bypass the Nix compiler
# wrappers, which do not support iOS cross-compilation.
#
# Module initialisation: with `--noMain` nothing in the library calls
# `NimMain`, which runs every module's initialiser, and the Swift shells do
# not call it either. Each C entry point calls `ensureNimInitialised`
# (`src/isonim_cocoa/library_init.nim`) first, which runs `NimMain` once per
# process. A new entry point must do the same. `just test-ios-sim` links
# the libraries this way and checks it (`tests/test_ios_*_library.m`).
#
# One library per app: every library this script makes carries a whole Nim
# runtime (allocator, ORC cycle collector, exception machinery), under
# symbol names that differ between two compiles. Linking two of them into
# one binary gives the process two runtimes whose same-named symbols the
# linker resolves to either copy, which corrupts memory. An app that needs
# several Nim entries links one library whose module imports them all
# (as `ios-app/stream_nim.nim` does).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <module.nim> <libname> [device|sim]" >&2
  exit 2
fi
MODULE="$1"
LIB_BASE="$2"
TARGET="${3:-device}"
[ -f "$MODULE" ] || { echo "Error: no such module: $MODULE" >&2; exit 1; }

# Find nim if not in PATH.
if ! command -v nim &>/dev/null; then
  NIM_PATH=$(find /nix/store -maxdepth 3 -name nim \( -type f -o -type l \) \
    ! -path "*bootstrap*" ! -path "*unwrapped*" 2>/dev/null | head -1)
  if [ -n "$NIM_PATH" ]; then
    export PATH="$(dirname "$NIM_PATH"):$PATH"
    echo "    Found nim: $NIM_PATH"
  else
    echo "Error: nim not found. Install via nix or set PATH." >&2
    exit 1
  fi
fi

STEM="$(basename "$MODULE" .nim)"
# Per library and platform, so a device and a simulator build never share
# generated C or objects.
NIM_CACHE="nimcache/ios-$LIB_BASE-$TARGET"
OUT_DIR="build"
LIB="$OUT_DIR/lib$LIB_BASE.a"

XCODE_DIR="/Applications/Xcode.app/Contents/Developer"

case "$TARGET" in
  sim)
    SDK="$XCODE_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
    if [ "$(uname -m)" = "arm64" ]; then
      CLANG_TARGET="arm64-apple-ios17.0-simulator"; NIM_CPU=arm64
    else
      CLANG_TARGET="x86_64-apple-ios17.0-simulator"; NIM_CPU=amd64
    fi
    ;;
  device)
    SDK="$XCODE_DIR/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
    CLANG_TARGET="arm64-apple-ios17.0"; NIM_CPU=arm64
    ;;
  *)
    echo "Error: platform must be 'device' or 'sim', not '$TARGET'" >&2
    exit 2
    ;;
esac

if [ -L "$SDK" ]; then
  SDK=$(cd "$(dirname "$SDK")" && cd "$(readlink "$SDK")" && pwd)
elif [ ! -d "$SDK" ]; then
  SDK_DIR="$(dirname "$SDK")"
  SDK=$(ls -d "$SDK_DIR"/*.sdk 2>/dev/null | head -1)
fi
if [ ! -d "$SDK" ]; then
  echo "Error: iOS SDK not found at $SDK" >&2
  echo "Check that Xcode is installed at $XCODE_DIR" >&2
  exit 1
fi

CLANG="$XCODE_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang"
CLANGPP="$XCODE_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang++"
AR="/usr/bin/ar"

echo "==> $MODULE -> $LIB"
echo "    Target: $TARGET ($CLANG_TARGET)"
echo "    SDK: $SDK"

mkdir -p "$OUT_DIR"

# ---------------------------------------------------------------------------
# Step 1: Nim -> C
# ---------------------------------------------------------------------------
# Sibling repos sit next to this checkout: isonim (the framework),
# isonim-examples (the apps' composition roots), isonim-render-serve (the
# element-tree attributes the leaves set) and nim-everywhere.
nim c \
  --compileOnly \
  --app:staticlib \
  --noMain \
  --nimcache:"$NIM_CACHE" \
  --os:macosx \
  --cpu:"$NIM_CPU" \
  --mm:orc \
  -d:ios \
  -d:release \
  --opt:size \
  --passC:"-DIOS_TARGET" \
  --path:"src" \
  --path:"../isonim/src" \
  --path:"../isonim-examples" \
  --path:"../isonim-render-serve/src" \
  --path:"../nim-everywhere/src" \
  "$MODULE"

# ---------------------------------------------------------------------------
# Step 2: compile every C file in Nim's manifest with Xcode's clang
# ---------------------------------------------------------------------------
JSON="$NIM_CACHE/lib$STEM.json"
OBJ_LIST="$NIM_CACHE/objects.txt"

python3 - "$JSON" "$CLANG_TARGET" "$SDK" "$CLANG" "$CLANGPP" "$OBJ_LIST" \
  <<'PYEOF' > "$NIM_CACHE/compile_ios.sh"
import json, sys, os, shlex

json_path, clang_target, sdk, clang, clangpp, obj_list = sys.argv[1:7]
with open(json_path) as f:
    data = json.load(f)

print("#!/bin/bash")
print("set -e")
# `compile` lists only the C files Nim (re)generated in this run, so it is
# empty when nothing changed; `link` always lists every object of the
# program, and is what gets archived.
for src, cmd in data.get('compile', []):
    compiler = clangpp if src.endswith('.cpp') else clang
    parts = shlex.split(cmd)
    out_file = None
    for i, p in enumerate(parts):
        if p == '-o' and i + 1 < len(parts):
            out_file = parts[i + 1]
            break
    if not out_file:
        continue
    # Keep the include paths, defines, language standard and the flags
    # that change code generation; drop the host target and sysroot.
    flags = [p for p in parts
             if p.startswith(('-I', '-D', '-std=', '-ferror-limit'))
             or p in ('-funsigned-char', '-w', '-fPIC', '-Os', '-O2', '-pthread')]
    print(f'echo "    Compiling: {os.path.basename(src)}"')
    print(f'{shlex.quote(compiler)} -c -target {clang_target} '
          f'-isysroot {shlex.quote(sdk)} {" ".join(flags)} '
          f'{shlex.quote(src)} -o {shlex.quote(out_file)}')
with open(obj_list, 'w') as f:
    f.write(''.join(o + '\n' for o in data.get('link', [])))
PYEOF

bash "$NIM_CACHE/compile_ios.sh"

# ---------------------------------------------------------------------------
# Step 3: archive exactly this build's objects
# ---------------------------------------------------------------------------
# A fresh archive: `ar rcs` into an existing one keeps the members of an
# earlier build that this one no longer has.
OBJ_COUNT=$(grep -c . "$OBJ_LIST" || true)
if [ "$OBJ_COUNT" -eq 0 ]; then
  echo "Error: Nim's manifest $JSON lists no objects to link" >&2
  exit 1
fi
rm -f "$LIB"
tr '\n' '\0' < "$OBJ_LIST" | xargs -0 "$AR" rcs "$LIB"

echo "==> Built: $LIB ($OBJ_COUNT object files)"
echo "==> Exported isonim_* entry points:"
nm -gU "$LIB" 2>/dev/null | grep ' T _isonim_' || echo "    WARNING: no isonim_* entry point exported"
