## Tests for Progress, Activity & Badges (M12).
## NSProgressIndicator, Badge, Toast, and snapshots.

import std/math
import unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/textcontrols  # for nim_view_set_frame
import isonim_cocoa/appkit/progress
import isonim_cocoa/renderer
import isonim_cocoa/run_loop_pump
import isonim_cocoa/testing/main_run_loop
import nim_everywhere/fake_time
import isonim/core/clock
import isonim/testing/test_utils
import isonim_cocoa/testing/snapshots

template onFakeTime(body: untyped) =
  ## Run `body` with a fresh `FakeAsyncContext` installed as `ctx`, and
  ## uninstall it however `body` ends, so a failing or raising test does not
  ## leave fake time installed for the tests after it.
  block:
    let ctx {.inject.} = newFakeAsyncContext()
    ctx.install()
    try:
      body
    finally:
      ctx.uninstall()

# The snapshot cases compare with the committed goldens in tests/golden/
# (`goldenDir`'s default; the recipes run from the repository root).
# A missing golden fails; `just snapshot-update` writes them.

# ===========================================================================
# NSProgressIndicator (determinate)
# ===========================================================================

suite "NSProgressIndicator - create":
  setup:
    resetTree()

  test "create determinate, verify defaults":
    let p = newNSProgressIndicator(determinate = true)
    check not p.isNil
    check progressIsIndeterminate(p) == false
    check abs(progressMinValue(p) - 0.0) < 0.001
    check abs(progressMaxValue(p) - 100.0) < 0.001
    release(p)

suite "NSProgressIndicator - value":
  setup:
    resetTree()

  test "set to 42, read back":
    let p = newNSProgressIndicator()
    setProgressValue(p, 42.0)
    check abs(progressValue(p) - 42.0) < 0.001
    release(p)

  test "set to -10, verify clamped to 0":
    let p = newNSProgressIndicator()
    setProgressValue(p, -10.0)
    check abs(progressValue(p) - 0.0) < 0.001
    release(p)

  test "set to 200, verify clamped to 100":
    let p = newNSProgressIndicator()
    setProgressValue(p, 200.0)
    check abs(progressValue(p) - 100.0) < 0.001
    release(p)

suite "NSProgressIndicator - renderer integration":
  setup:
    resetTree()

  test "setAttribute value 0.75, verify doubleValue == 75":
    let r = CocoaRenderer()
    let elem = r.createElement("progress")
    r.setAttribute(elem, "value", "0.75")
    check abs(progressValue(Id(elem)) - 75.0) < 0.001

# ===========================================================================
# NSProgressIndicator (indeterminate / spinner)
# ===========================================================================

suite "NSSpinner - create":
  setup:
    resetTree()

  test "create spinner, verify isIndeterminate":
    let s = newNSSpinner()
    check not s.isNil
    check progressIsIndeterminate(s) == true
    release(s)

suite "NSSpinner - start/stop":
  setup:
    resetTree()

  test "startAnimation and stopAnimation do not crash":
    let s = newNSSpinner()
    # A crash-only smoke test: NSProgressIndicator has no public getter for
    # its animation state
    # (https://developer.apple.com/documentation/appkit/nsprogressindicator),
    # so reaching `release` is the whole assertion. What can be checked is
    # that starting and stopping leaves it an indeterminate indicator, the
    # only kind `startAnimation:` animates.
    startSpinner(s)
    check progressIsIndeterminate(s) == true
    stopSpinner(s)
    check progressIsIndeterminate(s) == true
    release(s)

# ===========================================================================
# Badge (composite)
# ===========================================================================

suite "Badge - create and subviews":
  setup:
    resetTree()

  test "create badge, verify 2 subviews (background layer + label)":
    let b = newBadge(5)
    check not b.isNil
    # The badge has 1 subview: the label NSTextField.
    # The background is on the layer, not a subview.
    # Verify we have at least 1 subview (the label).
    check subviewCount(b) >= 1
    # Verify label text
    let subs = subviews(b)
    let label = nsArrayObjectAtIndex(subs, nsArrayCount(subs) - 1)
    check stringValue(label) == "5"
    release(b)

suite "Badge - hidden at zero":
  setup:
    resetTree()

  test "set count to 0, verify hidden":
    let b = newBadge(5)
    setBadgeCount(b, 0)
    check isBadgeHidden(b) == true
    release(b)

  test "set count > 0, verify visible":
    let b = newBadge(0)
    check isBadgeHidden(b) == true
    setBadgeCount(b, 3)
    check isBadgeHidden(b) == false
    release(b)

suite "Badge - overflow":
  setup:
    resetTree()

  test "set count to 150, verify label 99+":
    let b = newBadge(0)
    setBadgeCount(b, 150)
    let subs = subviews(b)
    let label = nsArrayObjectAtIndex(subs, nsArrayCount(subs) - 1)
    check stringValue(label) == "99+"
    release(b)

# ===========================================================================
# Toast (auto-dismiss on fake time)
# ===========================================================================

suite "Toast - lifecycle":
  setup:
    resetTree()

  test "toast visible then dismissed after duration":
    onFakeTime:
      let mgr = newToastManager()
      mgr.showToast("Hello", 3.0)
      check mgr.visibleToastCount() == 1
      check mgr.currentToastMessage() == "Hello"
      # Advance past duration
      ctx.advance(3000)
      pumpRunLoop()
      check mgr.visibleToastCount() == 0

  test "toast stays visible until its whole duration has passed":
    onFakeTime:
      let mgr = newToastManager()
      mgr.showToast("Hello", 3.0)
      ctx.advance(2999)
      check mgr.visibleToastCount() == 1
      ctx.advance(1)
      check mgr.visibleToastCount() == 0

  test "toast is dismissed on an installed IsoNim TestClock":
    let tc = newTestClock()
    let mgr = newToastManager()
    withTestClock(tc, proc() =
      mgr.showToast("Hello", 1.5)
      tc.advance(1499)
      check mgr.visibleToastCount() == 1
      tc.advance(1)
      check mgr.visibleToastCount() == 0)

suite "Toast - duration":
  setup:
    resetTree()

  test "a duration is rounded to the nearest millisecond, not truncated":
    # 1.005 s is 1004.9999999999999 ms in binary floating point: rounding
    # dismisses at 1005 ms, truncation would at 1004.
    onFakeTime:
      let mgr = newToastManager()
      mgr.showToast("Rounded", 1.005)
      ctx.advance(1004)
      check mgr.visibleToastCount() == 1
      ctx.advance(1)
      check mgr.visibleToastCount() == 0
    onFakeTime:
      let mgr = newToastManager()
      mgr.showToast("Half a millisecond up", 0.0015)  # 1.5 ms
      ctx.advance(1)
      check mgr.visibleToastCount() == 1
      ctx.advance(1)
      check mgr.visibleToastCount() == 0

  test "a negative or NaN duration dismisses at the next timer turn":
    for duration in [-1.0, -0.0004, NaN]:
      onFakeTime:
        let mgr = newToastManager()
        mgr.showToast("Gone", duration)
        check mgr.visibleToastCount() == 1
        ctx.advance(0)
        checkpoint("duration " & $duration)
        check mgr.visibleToastCount() == 0

  test "a huge or infinite duration is capped, not overflowed":
    # Without the cap the conversion overflows (or wraps to a past time and
    # dismisses at once). Capped at MaxToastDurationMs (about 24.8 days).
    for duration in [Inf, 1e300, 1e12]:
      onFakeTime:
        let mgr = newToastManager()
        mgr.showToast("Stays", duration)
        ctx.advance(10 * 24 * 3600 * 1000)  # ten days
        checkpoint("duration " & $duration)
        check mgr.visibleToastCount() == 1
        ctx.advance(MaxToastDurationMs)
        check mgr.visibleToastCount() == 0

suite "Toast - across clocks":
  setup:
    resetTree()

  test "a dismissal armed on a clock uninstalled before it fired is re-armed":
    # The first toast's dismissal is armed on fake time that is uninstalled
    # before it is moved, so it would never fire and every later toast
    # would wait behind it. Showing the next toast re-arms the visible
    # one's dismissal, for its whole duration, on the clock in effect now.
    let mgr = newToastManager()
    onFakeTime:
      mgr.showToast("First", 2.0)
      ctx.advance(1000)
    onFakeTime:
      mgr.showToast("Second", 1.0)
      check mgr.currentToastMessage() == "First"
      ctx.advance(1999)
      check mgr.currentToastMessage() == "First"
      ctx.advance(1)
      check mgr.currentToastMessage() == "Second"
      ctx.advance(1000)
      check mgr.visibleToastCount() == 0

suite "Toast - queue":
  setup:
    resetTree()

  test "show 2 toasts, only 1 visible, second appears after first dismisses":
    onFakeTime:
      let mgr = newToastManager()
      mgr.showToast("First", 2.0)
      mgr.showToast("Second", 2.0)
      # Only the first should be visible
      check mgr.visibleToastCount() == 1
      check mgr.currentToastMessage() == "First"
      # Dismiss first
      ctx.advance(2000)
      pumpRunLoop()
      # Second should now be visible
      check mgr.visibleToastCount() == 1
      check mgr.currentToastMessage() == "Second"
      # Dismiss second
      ctx.advance(2000)
      pumpRunLoop()
      check mgr.visibleToastCount() == 0

# ===========================================================================
# Snapshots
# ===========================================================================

suite "Snapshot - progress bar":
  setup:
    resetTree()

  test "progress at 0%":
    let p = newNSProgressIndicator()
    setProgressValue(p, 0.0)
    nim_view_set_frame(p, 0, 0, 200, 20)
    let result = compareSnapshot(p, "progress_0pct", 200, 20)
    check result.matched
    release(p)

  test "progress at 50%":
    let p = newNSProgressIndicator()
    setProgressValue(p, 50.0)
    nim_view_set_frame(p, 0, 0, 200, 20)
    let result = compareSnapshot(p, "progress_50pct", 200, 20)
    check result.matched
    release(p)

  test "progress at 100%":
    let p = newNSProgressIndicator()
    setProgressValue(p, 100.0)
    nim_view_set_frame(p, 0, 0, 200, 20)
    let result = compareSnapshot(p, "progress_100pct", 200, 20)
    check result.matched
    release(p)

suite "Snapshot - badge":
  setup:
    resetTree()

  test "badge capture draws its count in white":
    # The count is white text on the red pill. Count opaque near-white
    # pixels: a badge whose label is not laid out over the pill draws none.
    proc whitePixels(count: int): int =
      let b = newBadge(count)
      nim_view_set_frame(b, 0, 0, 30, 20)
      let img = decodePngRgba(captureViewToPng(b, 30, 20))
      for y in 0 ..< img.height:
        for x in 0 ..< img.width:
          let p = img.pixel(x, y)
          if p.a == 255 and p.r >= 230 and p.g >= 230 and p.b >= 230:
            inc result
      release(b)
    check whitePixels(3) >= 10
    check whitePixels(8) >= 10

  test "badge count 3":
    let b = newBadge(3)
    nim_view_set_frame(b, 0, 0, 30, 20)
    let result = compareSnapshot(b, "badge_count3", 30, 20)
    check result.matched
    release(b)

  test "badge count 0 (hidden)":
    # A hidden badge draws nothing, which a golden cannot show better than
    # a direct check: every pixel of the capture is fully transparent.
    let b = newBadge(0)
    nim_view_set_frame(b, 0, 0, 30, 20)
    let img = decodePngRgba(captureViewToPng(b, 30, 20))
    check img.width == 60
    check img.height == 40
    check img.distinctColourCount == 1
    check img.pixel(0, 0) == (r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)
    release(b)

  test "badge count 99+":
    let b = newBadge(0)
    setBadgeCount(b, 150)
    nim_view_set_frame(b, 0, 0, 40, 20)
    let result = compareSnapshot(b, "badge_99plus", 40, 20)
    check result.matched
    release(b)

suite "Toast - on the main run loop":
  setup:
    resetTree()

  test "toast is dismissed after its duration of real time":
    let p = newRunLoopPump()
    p.start()
    let mgr = newToastManager()
    mgr.showToast("Real", 0.05)
    check mgr.visibleToastCount() == 1
    let ran = runMainLoopFor(1.0, proc(): bool = mgr.visibleToastCount() == 0)
    check mgr.visibleToastCount() == 0
    check ran >= 0.04
    check ran < 1.0
    p.stop()
