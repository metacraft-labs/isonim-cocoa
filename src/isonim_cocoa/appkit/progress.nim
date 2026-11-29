## Progress, Activity & Badge wrappers — NSProgressIndicator, Badge (composite),
## Toast (overlay with auto-dismiss on nim-everywhere's timer seam).

import std/[math, strutils]
import nim_everywhere/time
import isonim_cocoa/appkit/seam_clock
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views

{.passL: "-framework AppKit".}

# ===========================================================================
# NSProgressIndicator (determinate)
# ===========================================================================

proc newNSProgressIndicator*(determinate: bool = true): Id =
  ## Create an NSProgressIndicator. Determinate by default (bar style).
  result = allocInit("NSProgressIndicator")
  setWantsLayer(result)
  # NSProgressIndicatorStyleBar = 0
  msgSendVoidInt(result, sel("setStyle:"), cint(0))
  msgSendVoidBool(result, sel("setIndeterminate:"), not determinate)
  msgSendVoid(result, sel("setMinValue:"), cdouble(0.0))
  msgSendVoid(result, sel("setMaxValue:"), cdouble(100.0))
  msgSendVoid(result, sel("setDoubleValue:"), cdouble(0.0))

proc progressValue*(p: Id): cdouble =
  ## Read the current doubleValue of the progress indicator.
  msgSendFloat(p, sel("doubleValue"))

proc progressMinValue*(p: Id): cdouble =
  ## Read minValue.
  msgSendFloat(p, sel("minValue"))

proc progressMaxValue*(p: Id): cdouble =
  ## Read maxValue.
  msgSendFloat(p, sel("maxValue"))

proc setProgressValue*(p: Id; v: cdouble) =
  ## Set progress value, clamping to [minValue, maxValue].
  let lo = progressMinValue(p)
  let hi = progressMaxValue(p)
  var clamped = v
  if clamped < lo: clamped = lo
  if clamped > hi: clamped = hi
  msgSendVoid(p, sel("setDoubleValue:"), clamped)

proc progressIsIndeterminate*(p: Id): bool =
  ## Returns true if the progress indicator is in indeterminate mode.
  msgSendBool(p, sel("isIndeterminate"))

proc setProgressMin*(p: Id; v: cdouble) =
  ## Set the minimum value.
  msgSendVoid(p, sel("setMinValue:"), v)

proc setProgressMax*(p: Id; v: cdouble) =
  ## Set the maximum value.
  msgSendVoid(p, sel("setMaxValue:"), v)

# ===========================================================================
# NSProgressIndicator (indeterminate / spinner)
# ===========================================================================

proc newNSSpinner*(): Id =
  ## Create an indeterminate NSProgressIndicator (spinning style).
  result = allocInit("NSProgressIndicator")
  setWantsLayer(result)
  # NSProgressIndicatorStyleSpinning = 1
  msgSendVoidInt(result, sel("setStyle:"), cint(1))
  msgSendVoidBool(result, sel("setIndeterminate:"), true)

proc startSpinner*(p: Id) =
  ## Start the spinner animation (startAnimation:nil).
  msgSendVoid(p, sel("startAnimation:"), NilId)

proc stopSpinner*(p: Id) =
  ## Stop the spinner animation (stopAnimation:nil).
  msgSendVoid(p, sel("stopAnimation:"), NilId)

# ===========================================================================
# Badge (composite: NSView with rounded-rect background + NSTextField label)
# ===========================================================================

proc newBadge*(count: int = 0): Id =
  ## Create a badge view: an NSView container with a background layer and
  ## an NSTextField label child. Hidden when count == 0.
  result = allocInit("NSView")
  setWantsLayer(result)

  # Set rounded corner radius on the layer
  {.emit: """
  id layer = ((id(*)(id, SEL))objc_msgSend)((id)`result`, sel_registerName("layer"));
  if (layer) {
    ((void(*)(id, SEL, double))objc_msgSend)(layer, sel_registerName("setCornerRadius:"), 9.0);
    // Red background
    id nsColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
      (id)objc_getClass("NSColor"),
      sel_registerName("colorWithRed:green:blue:alpha:"),
      1.0, 0.2, 0.2, 1.0);
    void* cgColor = ((void*(*)(id, SEL))objc_msgSend)(nsColor, sel_registerName("CGColor"));
    ((void(*)(id, SEL, void*))objc_msgSend)(layer, sel_registerName("setBackgroundColor:"), cgColor);
  }
  """.}

  # Create a label for the count text
  let label = newNSLabel("")
  setFontSize(label, 11.0)
  # White text color
  {.emit: """
  id whiteColor = ((id(*)(id, SEL))objc_msgSend)(
    (id)objc_getClass("NSColor"), sel_registerName("whiteColor"));
  ((void(*)(id, SEL, id))objc_msgSend)((id)`label`, sel_registerName("setTextColor:"), whiteColor);
  """.}
  # The label covers the whole badge and follows its size: without a frame
  # (it starts at 0 x 0) the count is never drawn, only the red pill.
  # Autoresizing (width and height sizable) keeps it at the badge's size
  # whenever the caller sets the badge's frame; the text is centred
  # horizontally (NSTextAlignmentCenter = 1 on macOS).
  # https://developer.apple.com/documentation/appkit/nsview/autoresizingmask-swift.struct
  {.emit: """
  ((void(*)(id, SEL, unsigned long))objc_msgSend)((id)`label`,
    sel_registerName("setAutoresizingMask:"), 2UL | 16UL);
  ((void(*)(id, SEL, long))objc_msgSend)((id)`label`,
    sel_registerName("setAlignment:"), 1L);
  """.}
  addSubview(result, label)

  # Set initial count
  if count == 0:
    setHidden(result, true)
  else:
    let text = if count > 99: "99+" else: $count
    setStringValue(label, text)

proc setBadgeCount*(badge: Id; count: int) =
  ## Update the badge count. Hides the badge at 0, shows "99+" above 99.
  if count <= 0:
    setHidden(badge, true)
    # Update label to "0"
    let subs = subviews(badge)
    if not subs.isNil and nsArrayCount(subs) > 0:
      let label = nsArrayObjectAtIndex(subs, nsArrayCount(subs) - 1)
      setStringValue(label, "0")
  else:
    setHidden(badge, false)
    let text = if count > 99: "99+" else: $count
    let subs = subviews(badge)
    if not subs.isNil and nsArrayCount(subs) > 0:
      let label = nsArrayObjectAtIndex(subs, nsArrayCount(subs) - 1)
      setStringValue(label, text)

proc badgeCount*(badge: Id): int =
  ## Read back the badge count from the label text.
  let subs = subviews(badge)
  if subs.isNil or nsArrayCount(subs) == 0:
    return 0
  let label = nsArrayObjectAtIndex(subs, nsArrayCount(subs) - 1)
  let text = stringValue(label)
  if text == "99+":
    return 100  # convention: 99+ means >= 100
  try:
    result = parseInt(text)
  except ValueError:
    result = 0

proc isBadgeHidden*(badge: Id): bool =
  ## Returns true if the badge is hidden (count == 0).
  isHidden(badge)

# ===========================================================================
# Toast (overlay view with timed auto-dismiss)
# ===========================================================================
#
# A toast's dismissal is a one-shot timer on nim-everywhere's timer seam
# (`scheduleAt`, `nim_everywhere/time`), the clock IsoNim's services use, so
# the clock is injected, not chosen here. In an app the timer is a dispatcher
# timer that `RunLoopPump` (`isonim_cocoa/run_loop_pump`) delivers from the
# main `CFRunLoop`; a test installs a `FakeAsyncContext`
# (`nim_everywhere/fake_time`) or IsoNim's `TestClock` and moves fake time.
#
# The visible toast's dismissal records the clock it was armed on
# (`seam_clock`). If that clock is no longer in effect when the next toast
# is shown (a test uninstalled it before the dismissal fired), the dismissal
# could never fire and every later toast would wait behind it, so it is
# re-armed on the clock in effect, for the toast's whole duration: the time
# that passed on the old clock does not carry over to another clock.

type
  ToastEntry = object
    view: Id
    message: string
    duration: cdouble
    dismissed: bool
    dismissTimer: TimerHandle  # armed while the toast is visible
    dismissClock: SeamClock    # the clock `dismissTimer` was armed on

  ToastManager* = ref object
    queue: seq[ToastEntry]

proc newToastManager*(): ToastManager =
  ToastManager(queue: @[])

proc visibleToastCount*(mgr: ToastManager): int =
  ## Number of currently visible (non-hidden) toasts.
  for entry in mgr.queue:
    if not isHidden(entry.view):
      inc result

proc currentToastMessage*(mgr: ToastManager): string =
  ## Message of the front-most visible toast, or "" if none.
  for entry in mgr.queue:
    if not isHidden(entry.view):
      return entry.message
  return ""

const MaxToastDurationMs* = int(high(int32))
  ## The longest a toast stays visible: 2^31 - 1 ms, about 24.8 days. A
  ## longer (or infinite) duration is capped to it, so the millisecond count
  ## always fits the timer seam and adding it to a clock's time cannot
  ## overflow.

proc durationMs(seconds: cdouble): int =
  ## A toast duration (seconds, as `NSTimeInterval`) in the seam's whole
  ## milliseconds, rounded to the nearest (half away from zero). A negative
  ## or NaN duration dismisses at the next timer turn; one above
  ## `MaxToastDurationMs` is capped. Checked before the conversion to int,
  ## which is undefined for NaN and for values out of range.
  let ms = seconds * 1000.0
  if ms.isNaN or ms <= 0.0:
    return 0
  if ms >= float64(MaxToastDurationMs):
    return MaxToastDurationMs
  int(round(ms))

proc scheduleDismiss(mgr: ToastManager; entryIdx: int)

proc showNextQueued(mgr: ToastManager; afterIdx: int) =
  ## Show the next queued (non-dismissed) toast after afterIdx and schedule its dismiss.
  for i in (afterIdx + 1)..<mgr.queue.len:
    if not mgr.queue[i].dismissed:
      setHidden(mgr.queue[i].view, false)
      mgr.scheduleDismiss(i)
      break

proc scheduleDismiss(mgr: ToastManager; entryIdx: int) =
  let dur = mgr.queue[entryIdx].duration
  cancelTimer(mgr.queue[entryIdx].dismissTimer)
  mgr.queue[entryIdx].dismissClock = currentSeamClock()
  mgr.queue[entryIdx].dismissTimer = scheduleAt(durationMs(dur), proc() =
    if entryIdx < mgr.queue.len and not mgr.queue[entryIdx].dismissed:
      mgr.queue[entryIdx].dismissed = true
      mgr.queue[entryIdx].dismissTimer = nil
      setHidden(mgr.queue[entryIdx].view, true)
      mgr.showNextQueued(entryIdx)
  )

proc rearmStrandedDismissals(mgr: ToastManager) =
  ## Re-arm the dismissal of each visible toast whose timer was armed on a
  ## clock no longer in effect (see the section comment).
  let now = currentSeamClock()
  for i in 0 ..< mgr.queue.len:
    let entry = mgr.queue[i]
    if not entry.dismissed and entry.dismissTimer != nil and
        entry.dismissClock != now:
      mgr.scheduleDismiss(i)

proc showToast*(mgr: ToastManager; message: string; duration: cdouble) =
  ## Create a toast overlay and dismiss it `duration` seconds after it
  ## becomes visible. Only one toast is visible at a time; later toasts
  ## queue behind, and a queued toast's timer starts when it is shown.
  mgr.rearmStrandedDismissals()
  let view = allocInit("NSView")
  setWantsLayer(view)

  # Add a label
  let label = newNSLabel(message)
  addSubview(view, label)

  let isFirst = mgr.visibleToastCount() == 0

  if not isFirst:
    setHidden(view, true)

  let entryIdx = mgr.queue.len
  mgr.queue.add(ToastEntry(view: view, message: message, duration: duration,
                            dismissed: false))

  # Only schedule dismiss for the immediately visible toast.
  # Queued toasts get their timer when they become visible.
  if isFirst:
    mgr.scheduleDismiss(entryIdx)
