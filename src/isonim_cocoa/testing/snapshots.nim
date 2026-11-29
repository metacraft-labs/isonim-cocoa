## Visual snapshot testing — render NSViews to PNG and compare against golden files.
##
## Captures the rendered output of an NSView hierarchy to a PNG bitmap
## without requiring a window or event loop. Compares against stored
## golden files with configurable per-pixel tolerance.

import std/[os, strutils, math, sets]
import isonim_cocoa/objc_runtime

{.passL: "-framework AppKit".}
{.passL: "-framework ImageIO".}

# Compile the ObjC helper that does the actual bitmap capture
{.compile: currentSourcePath()[0..^(len("snapshots.nim") + 1)] & "snapshot_helper.m".}

proc nim_capture_view_png(view: Id; width, height: cint;
                           outBuf: ptr pointer): clong
  {.importc, cdecl.}
  ## Captures `view` once. On success returns the PNG's length and stores a
  ## `malloc`ed copy of it in `outBuf`, which the caller must `free`. On
  ## failure returns 0 and stores nil.

proc nim_png_decode_rgba(png: pointer; len: clong; width, height: ptr cint;
                         outBuf: ptr pointer): cint {.importc, cdecl.}
  ## Decodes a PNG into premultiplied RGBA8 rows, top to bottom. On success
  ## returns 1 and stores a `malloc`ed buffer in `outBuf` that the caller
  ## must `free`; on failure returns 0 and stores nil.

proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc nim_snapshot_pin_font_smoothing() {.importc, cdecl.}
  ## Pins `AppleFontSmoothing` to 0 for this process (volatile argument
  ## domain; nothing is written to disk). See snapshot_helper.m.

# The text system reads the font smoothing preference once, at the first
# text drawing, so the pin must be in place before any test draws: this runs
# while the module initialises, before the code of any module importing it.
nim_snapshot_pin_font_smoothing()

# Default directory for golden snapshot files
var goldenDir* = "tests/golden"

# Where `compareSnapshot` writes the captured PNG when it does not match its
# golden file, as `<actualDir>/<name>.png`. CI uploads this directory when a
# job fails, so a mismatch on another Mac can be inspected without access to
# that host. Relative to the working directory, like `goldenDir`; the
# Justfile recipes run from the repository root, where `build/` is ignored.
var actualDir* = "build/snapshot-actual"

const UpdateGoldensEnvVar* = "ISONIM_UPDATE_GOLDENS"
  ## Set to `1` in the environment to (re)write golden files instead of
  ## comparing with them (`just snapshot-update`).

var updateGoldens* = getEnv(UpdateGoldensEnvVar) == "1"
  ## Whether `compareSnapshot` writes each capture as its golden file (and
  ## reports a match) instead of comparing. Off in a test run, so a missing
  ## golden fails there; read once from `ISONIM_UPDATE_GOLDENS`.

type
  SnapshotResult* = object
    matched*: bool
    diffPixels*: int
    totalPixels*: int
    diffPercent*: float64
    message*: string

# ---------------------------------------------------------------------------
# Linked macOS SDK
# ---------------------------------------------------------------------------
#
# AppKit keeps old drawing behaviour for binaries linked against an older SDK
# ("linked-on-or-after" checks), so the same view draws differently depending
# on the SDK the test binary was LINKED with, not only on the macOS it runs
# on. Measured on macOS 26.5: linked against SDK 26, controls take their
# macOS 26 look (an NSTextField is drawn with rounded corners and a darker
# placeholder), so the captures differ from the goldens; the earlier
# offscreen capture path even drew the placeholder twice. Linked against SDK
# 14.4 or 15.5 the 28 goldens capture identically, byte for byte. The SDK is
# recorded in the executable's LC_BUILD_VERSION load command, so it is read
# from there at run time rather than trusted from the build environment.
# https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h

const GoldenMacosSdk* = "15.5"
  ## The macOS SDK the golden files in `tests/golden/` are checked against:
  ## the one the flake's dev shell links against (`nix develop`, the
  ## `apple-sdk_15` build input). Update it together with the goldens when
  ## the SDK changes, after checking every golden under the new SDK.

type
  MachHeader64 {.importc: "struct mach_header_64",
                 header: "<mach-o/loader.h>".} = object
    magic: uint32
    ncmds: uint32
    sizeofcmds: uint32
  LoadCommand {.importc: "struct load_command",
                header: "<mach-o/loader.h>".} = object
    cmd: uint32
    cmdsize: uint32
  BuildVersionCommand {.importc: "struct build_version_command",
                        header: "<mach-o/loader.h>".} = object
    platform: uint32
    sdk: uint32
  VersionMinCommand {.importc: "struct version_min_command",
                      header: "<mach-o/loader.h>".} = object
    sdk: uint32

var
  mhMagic64 {.importc: "MH_MAGIC_64", header: "<mach-o/loader.h>".}: uint32
  lcBuildVersion {.importc: "LC_BUILD_VERSION",
                   header: "<mach-o/loader.h>".}: uint32
  lcVersionMinMacosx {.importc: "LC_VERSION_MIN_MACOSX",
                       header: "<mach-o/loader.h>".}: uint32
  platformMacos {.importc: "PLATFORM_MACOS",
                  header: "<mach-o/loader.h>".}: uint32

proc dyldImageHeader(index: uint32): ptr MachHeader64
  {.importc: "_dyld_get_image_header", header: "<mach-o/dyld.h>".}
  ## Image 0 is the main executable.

proc formatSdkVersion(v: uint32): string =
  ## Load commands encode a version as `xxxx.yy.zz` in nibbles
  ## (major in the high 16 bits). The patch level is shown only when set,
  ## as `xcrun --show-sdk-version` does.
  result = $(v shr 16) & "." & $((v shr 8) and 0xff'u32)
  if (v and 0xff'u32) != 0:
    result.add("." & $(v and 0xff'u32))

proc linkedMacosSdk*(): string =
  ## The macOS SDK version the running executable was linked against, read
  ## from its own Mach-O load commands (`LC_BUILD_VERSION`, or the older
  ## `LC_VERSION_MIN_MACOSX`). Empty when the header carries neither.
  let header = dyldImageHeader(0)
  if header.isNil or header.magic != mhMagic64:
    return ""
  var p = cast[uint](header) + uint(sizeof(MachHeader64))
  let last = p + uint(header.sizeofcmds)
  for _ in 0'u32 ..< header.ncmds:
    if p + uint(sizeof(LoadCommand)) > last:
      break
    let lc = cast[ptr LoadCommand](p)
    if lc.cmdsize < uint32(sizeof(LoadCommand)) or p + uint(lc.cmdsize) > last:
      break
    if lc.cmd == lcBuildVersion and
        lc.cmdsize >= uint32(sizeof(BuildVersionCommand)):
      let bv = cast[ptr BuildVersionCommand](p)
      if bv.platform == platformMacos:
        return formatSdkVersion(bv.sdk)
    elif lc.cmd == lcVersionMinMacosx and
        lc.cmdsize >= uint32(sizeof(VersionMinCommand)):
      return formatSdkVersion(cast[ptr VersionMinCommand](p).sdk)
    p += uint(lc.cmdsize)
  ""

proc goldenSdkMismatch*(): string =
  ## Empty when this binary is linked against `GoldenMacosSdk`; otherwise a
  ## message saying which SDK it was linked against and how to get the right
  ## one. Golden comparisons made under another SDK fail for reasons that
  ## have nothing to do with the code under test.
  let linked = linkedMacosSdk()
  if linked == GoldenMacosSdk:
    return ""
  let found = if linked.len == 0: "an SDK this test could not read from " &
                "its own LC_BUILD_VERSION load command"
              else: "macOS SDK " & linked
  "this test binary is linked against " & found & ", but the golden " &
    "snapshots were generated with macOS SDK " & GoldenMacosSdk & ". " &
    "AppKit draws differently depending on the SDK a binary is linked " &
    "against, so the comparison would fail for reasons unrelated to the " &
    "code under test. Build and run it inside the flake's dev shell " &
    "(`nix develop -c just test-scenarios`), or regenerate the goldens " &
    "and update GoldenMacosSdk together."

proc requireGoldenSdk*() =
  ## Stop the test program with a clear message unless it is linked against
  ## the SDK the goldens were generated with. Call it before any capture.
  let mismatch = goldenSdkMismatch()
  if mismatch.len > 0:
    stderr.writeLine("snapshot SDK check failed: " & mismatch)
    quit(1)

# ---------------------------------------------------------------------------
# Bitmap capture
# ---------------------------------------------------------------------------

proc captureViewToPng*(view: Id; width, height: int): seq[byte] =
  ## Render an NSView to a PNG byte sequence. No window needed. Returns an
  ## empty sequence when the capture fails, including when consecutive
  ## captures never become identical (see snapshot_helper.m).
  ##
  ## One helper call returns the settled PNG, which is copied whole. (An
  ## earlier version called the helper twice, once to learn the length and
  ## once to fill the buffer, and ignored the second length, so two
  ## captures of different sizes would have returned a truncated or padded
  ## PNG.)
  var png: pointer = nil
  let len = nim_capture_view_png(view, cint(width), cint(height), addr png)
  if len == -1:
    stderr.writeLine("captureViewToPng: the capture did not settle: " &
      "consecutive captures of the view kept differing (an animation?)")
  if len <= 0 or png == nil:
    if png != nil: cFree(png)
    return @[]
  try:
    result = newSeq[byte](len)
    copyMem(addr result[0], png, len)
  finally:
    cFree(png)

proc captureViewToPng*(view: Id): seq[byte] =
  ## Capture using default 200x100 size.
  captureViewToPng(view, 200, 100)

# ---------------------------------------------------------------------------
# Decoded pixels
# ---------------------------------------------------------------------------

type
  RgbaImage* = object
    ## A decoded PNG: `width * height` pixels of 4 bytes (R, G, B, A,
    ## premultiplied alpha), rows from top to bottom.
    width*, height*: int
    pixels*: seq[byte]

proc decodePngRgba*(png: seq[byte]): RgbaImage =
  ## Decode `png` (a capture or a golden file). Returns a 0 x 0 image when
  ## the bytes are not a decodable PNG.
  if png.len == 0:
    return
  var w, h: cint
  var buf: pointer = nil
  if nim_png_decode_rgba(unsafeAddr png[0], clong(png.len), addr w, addr h,
                         addr buf) == 0 or buf == nil:
    if buf != nil: cFree(buf)
    return
  try:
    result.width = int(w)
    result.height = int(h)
    result.pixels = newSeq[byte](int(w) * int(h) * 4)
    if result.pixels.len > 0:
      copyMem(addr result.pixels[0], buf, result.pixels.len)
  finally:
    cFree(buf)

proc pixel*(img: RgbaImage; x, y: int): tuple[r, g, b, a: byte] =
  ## The pixel at column `x`, row `y` (row 0 is the top of the image).
  let i = (y * img.width + x) * 4
  (img.pixels[i], img.pixels[i + 1], img.pixels[i + 2], img.pixels[i + 3])

proc distinctColourCount*(img: RgbaImage; limit = high(int)): int =
  ## How many different RGBA values the image holds, counting stops at
  ## `limit`. 1 means the image is a single colour (a blank capture).
  var seen = initHashSet[uint32]()
  var i = 0
  while i + 3 < img.pixels.len:
    seen.incl(uint32(img.pixels[i]) or (uint32(img.pixels[i + 1]) shl 8) or
              (uint32(img.pixels[i + 2]) shl 16) or
              (uint32(img.pixels[i + 3]) shl 24))
    if seen.len >= limit:
      return seen.len
    i += 4
  seen.len

proc inkPixelCount*(img: RgbaImage; x0, y0, x1, y1: int;
                    maxChannel = 96'u8; minAlpha = 128'u8): int =
  ## Pixels in the rectangle `[x0, x1) x [y0, y1)` (pixel coordinates, row
  ## 0 at the top) that look like dark text on a light control: mostly
  ## opaque (`alpha >= minAlpha`) and dark (every channel, with the alpha
  ## premultiplication undone, `<= maxChannel`). Undoing it keeps a
  ## half-transparent grey, such as a control's drop shadow, from counting
  ## as dark. The rectangle is clipped to the image.
  proc dark(c, a: byte): bool =
    int(c) * 255 <= int(maxChannel) * int(a)
  for y in max(0, y0) ..< min(img.height, y1):
    for x in max(0, x0) ..< min(img.width, x1):
      let p = img.pixel(x, y)
      if p.a >= minAlpha and dark(p.r, p.a) and dark(p.g, p.a) and
          dark(p.b, p.a):
        inc result

# ---------------------------------------------------------------------------
# PNG file I/O
# ---------------------------------------------------------------------------

proc savePng*(data: seq[byte]; path: string) =
  createDir(parentDir(path))
  let f = open(path, fmWrite)
  if data.len > 0:
    discard f.writeBytes(data, 0, data.len)
  f.close()

proc loadPng*(path: string): seq[byte] =
  if not fileExists(path):
    return @[]
  let f = open(path, fmRead)
  let size = f.getFileSize()
  result = newSeq[byte](size)
  if size > 0:
    discard f.readBytes(result, 0, int(size))
  f.close()

# ---------------------------------------------------------------------------
# Pixel comparison
# ---------------------------------------------------------------------------

proc comparePngBytes*(actual, expected: seq[byte];
                       tolerance: float64 = 0.0): SnapshotResult =
  if expected.len == 0:
    return SnapshotResult(
      matched: false, message: "No golden file found (first run?)")
  if actual.len == 0:
    return SnapshotResult(
      matched: false, message: "Failed to capture snapshot")

  if actual == expected:
    return SnapshotResult(matched: true, totalPixels: actual.len,
                           message: "Exact match")

  let minLen = min(actual.len, expected.len)
  var diffBytes = abs(actual.len - expected.len)
  for i in 0..<minLen:
    if actual[i] != expected[i]:
      inc diffBytes

  let total = max(actual.len, expected.len)
  let diffPct = if total > 0: diffBytes.float64 / total.float64 else: 0.0

  if diffPct <= tolerance:
    SnapshotResult(matched: true, diffPixels: diffBytes, totalPixels: total,
                    diffPercent: diffPct,
                    message: "Within tolerance (" & formatFloat(diffPct * 100, ffDecimal, 2) & "%)")
  else:
    SnapshotResult(matched: false, diffPixels: diffBytes, totalPixels: total,
                    diffPercent: diffPct,
                    message: "Diff " & formatFloat(diffPct * 100, ffDecimal, 2) &
                             "% exceeds tolerance " & formatFloat(tolerance * 100, ffDecimal, 2) & "%")

# ---------------------------------------------------------------------------
# High-level API
# ---------------------------------------------------------------------------

proc snapshotPath*(name: string): string =
  goldenDir / name & ".png"

proc actualPath*(name: string): string =
  ## Where a mismatching capture of snapshot `name` is written.
  actualDir / name & ".png"

proc compareSnapshot*(view: Id; name: string;
                       width: int = 200; height: int = 100;
                       tolerance: float64 = 0.0): SnapshotResult =
  ## Capture `view` and compare it with the golden file `name`. A missing
  ## golden is a mismatch: a test run never creates its own golden, which
  ## would only compare the capture with itself. In update mode
  ## (`updateGoldens`, `ISONIM_UPDATE_GOLDENS=1`) the capture is written as
  ## the golden instead and counts as a match; inspect every written file
  ## before committing it. On a mismatch the capture is also written to
  ## `actualPath(name)` and the message names both files. A binary linked
  ## against another SDK than `GoldenMacosSdk` gets a mismatch that says so.
  let path = snapshotPath(name)
  # Goldens are drawings made by a binary linked against `GoldenMacosSdk`;
  # neither comparing with them nor rewriting them means anything from a
  # binary linked against another SDK.
  let sdkMismatch = goldenSdkMismatch()
  if sdkMismatch.len > 0:
    return SnapshotResult(matched: false,
      message: "Snapshot '" & name & "' not compared: " & sdkMismatch)

  let actual = captureViewToPng(view, width, height)

  if updateGoldens:
    if actual.len == 0:
      return SnapshotResult(matched: false,
        message: "Failed to capture snapshot; golden not written: " & path)
    savePng(actual, path)
    return SnapshotResult(matched: true,
      message: "Golden file written: " & path)

  if not fileExists(path):
    if actual.len > 0:
      savePng(actual, actualPath(name))
    return SnapshotResult(matched: false,
      message: "No golden file " & path & ". Inspect the capture at " &
        actualPath(name) & " and, if it is right, create the golden with " &
        UpdateGoldensEnvVar & "=1 (`just snapshot-update`).")

  let expected = loadPng(path)
  result = comparePngBytes(actual, expected, tolerance)
  if not result.matched and actual.len > 0:
    let saved = actualPath(name)
    savePng(actual, saved)
    result.message.add("\n  Golden: " & path & "\n  Actual: " & saved)

proc assertSnapshot*(view: Id; name: string;
                      width: int = 200; height: int = 100;
                      tolerance: float64 = 0.0) =
  let result = compareSnapshot(view, name, width, height, tolerance)
  if not result.matched:
    raise newException(AssertionDefect,
      "Snapshot mismatch for '" & name & "': " & result.message)
