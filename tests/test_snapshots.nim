## Tests for visual snapshot infrastructure.

import std/[os, strutils]
import unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/renderer
import isonim_cocoa/testing/snapshots

# Use a temp directory for test golden files
let testGoldenDir = getTempDir() / "isonim_cocoa_snapshot_test"
goldenDir = testGoldenDir

suite "Snapshot - PNG Capture":
  setup:
    createDir(testGoldenDir)

  teardown:
    removeDir(testGoldenDir)

  test "capture NSView produces non-empty PNG":
    let view = allocInit("NSView")
    setWantsLayer(view)
    let png = captureViewToPng(view, 100, 50)
    check png.len > 0
    # PNG magic bytes: 0x89 P N G
    check png[0] == 0x89'u8
    check png[1] == 0x50'u8  # 'P'
    check png[2] == 0x4E'u8  # 'N'
    check png[3] == 0x47'u8  # 'G'
    release(view)

  test "capture returns one whole PNG at 2 pixels per point":
    # A truncated or padded buffer would not end in the IEND chunk, and a
    # second capture of the same view must be identical byte for byte.
    let label = newNSLabel("Whole capture")
    let png = captureViewToPng(Id(label), 120, 30)
    let again = captureViewToPng(Id(label), 120, 30)
    check png.len > 33
    check png[0 ..< 8] == @[0x89'u8, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    # IHDR width and height (big-endian, bytes 16..23): 240 x 60 pixels.
    check png[16 ..< 24] == @[0'u8, 0, 0, 240, 0, 0, 0, 60]
    # Last chunk: zero length, "IEND", CRC 0xAE426082.
    check png[^12 .. ^1] == @[0'u8, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44,
                               0xAE, 0x42, 0x60, 0x82]
    check again == png
    release(Id(label))

  test "capture NSTextField with text":
    let label = newNSLabel("Hello Snapshot")
    let png = captureViewToPng(Id(label), 200, 30)
    check png.len > 0
    check png[0] == 0x89'u8
    release(Id(label))

  test "capture NSButton":
    let btn = newNSButton("Click Me")
    let png = captureViewToPng(Id(btn), 150, 40)
    check png.len > 0
    check png[0] == 0x89'u8
    release(Id(btn))

suite "Snapshot - File I/O":
  setup:
    createDir(testGoldenDir)

  teardown:
    removeDir(testGoldenDir)

  test "save and load PNG round-trip":
    let data = @[0x89'u8, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    let path = testGoldenDir / "test.png"
    savePng(data, path)
    check fileExists(path)
    let loaded = loadPng(path)
    check loaded == data

  test "loadPng returns empty for missing file":
    let loaded = loadPng(testGoldenDir / "nonexistent.png")
    check loaded.len == 0

suite "Snapshot - Comparison":
  test "identical data matches":
    let data = @[1'u8, 2, 3, 4, 5]
    let result = comparePngBytes(data, data)
    check result.matched
    check result.diffPixels == 0

  test "different data fails":
    let a = @[1'u8, 2, 3, 4, 5]
    let b = @[1'u8, 2, 9, 4, 5]
    let result = comparePngBytes(a, b, tolerance = 0.0)
    check not result.matched
    check result.diffPixels == 1

  test "tolerance allows small differences":
    let a = @[1'u8, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    let b = @[1'u8, 2, 3, 4, 5, 6, 7, 8, 9, 99]  # 1/10 = 10% diff
    let result = comparePngBytes(a, b, tolerance = 0.15)
    check result.matched

  test "tolerance rejects large differences":
    let a = @[1'u8, 2, 3, 4, 5]
    let b = @[9'u8, 9, 9, 9, 9]  # 100% different
    let result = comparePngBytes(a, b, tolerance = 0.01)
    check not result.matched

  test "empty expected = no golden file":
    let a = @[1'u8, 2, 3]
    let result = comparePngBytes(a, @[])
    check not result.matched
    check result.message.contains("No golden file")

suite "Snapshot - High-Level API":
  setup:
    createDir(testGoldenDir)

  teardown:
    removeDir(testGoldenDir)

  test "compareSnapshot fails when the golden is missing":
    # A test run never creates its own golden: a golden made from the very
    # capture it is compared with would match whatever the view draws.
    let view = newNSButton("Missing")
    let result = compareSnapshot(Id(view), "missing_golden", 100, 50)
    check not result.matched
    check result.message.contains("No golden file")
    check result.message.contains("ISONIM_UPDATE_GOLDENS=1")
    check not fileExists(snapshotPath("missing_golden"))
    release(Id(view))

  test "update mode writes the golden, a normal run then compares with it":
    let view = newNSButton("Update")
    let saved = updateGoldens
    updateGoldens = true
    try:
      let created = compareSnapshot(Id(view), "update_mode", 100, 50)
      check created.matched
      check created.message.contains("Golden file written")
      check fileExists(snapshotPath("update_mode"))
    finally:
      updateGoldens = saved
    check not updateGoldens
    let compared = compareSnapshot(Id(view), "update_mode", 100, 50)
    check compared.matched
    check compared.message == "Exact match"
    release(Id(view))

  test "a normal run reports a changed view against its golden":
    let view = newNSButton("Before")
    let saved = updateGoldens
    updateGoldens = true
    try:
      check compareSnapshot(Id(view), "changed_view", 100, 50).matched
    finally:
      updateGoldens = saved
    setButtonTitle(view, "After")
    let result = compareSnapshot(Id(view), "changed_view", 100, 50)
    check not result.matched
    release(Id(view))

  test "renderer element snapshot differs from an empty view":
    resetTree()
    let r = CocoaRenderer()
    let btn = r.createElement("button")
    r.setTextContent(btn, "Test Button")
    let png = captureViewToPng(Id(btn), 150, 40)
    let img = decodePngRgba(png)
    check img.width == 300
    check img.height == 80
    check img.distinctColourCount(limit = 2) == 2
    check img.inkPixelCount(0, 0, img.width, img.height) > 0

suite "Snapshot - committed goldens":
  # The goldens live in tests/golden/ (the default `goldenDir`), relative to
  # the repository root the recipes run from.
  const committedGoldenDir = "tests/golden"

  proc testSources(): string =
    ## Every test suite's source, concatenated.
    for path in walkFiles("tests/test_*.nim"):
      result.add(readFile(path))
      result.add('\n')

  test "the golden directory holds goldens":
    var count = 0
    for _ in walkFiles(committedGoldenDir / "*.png"):
      inc count
    check count > 0

  test "every golden is used by a test":
    # A golden no test compares with checks nothing and goes stale. Each
    # test names its golden as a string literal (`compareSnapshot(view,
    # "name", ...)`), so the name in quotes must appear in a test source.
    let sources = testSources()
    for path in walkFiles(committedGoldenDir / "*.png"):
      let name = splitFile(path).name
      checkpoint("golden: " & path)
      check sources.contains('"' & name & '"')

  test "no golden is a single colour":
    # A blank golden (one colour, typically fully transparent) matches any
    # capture of a view that draws nothing, so its test cannot fail on a
    # rendering regression of the view it names.
    for path in walkFiles(committedGoldenDir / "*.png"):
      checkpoint("golden: " & path)
      let img = decodePngRgba(loadPng(path))
      check img.width > 0
      check img.height > 0
      check img.distinctColourCount(limit = 2) == 2
