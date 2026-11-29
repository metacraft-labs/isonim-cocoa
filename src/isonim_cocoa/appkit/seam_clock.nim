## Which clock nim-everywhere's timer seam schedules on right now.
##
## `scheduleAt` (`nim_everywhere/time`) picks its clock at the call: an
## installed `FakeAsyncContext` (`nim_everywhere/fake_time`) first, else an
## installed backend hook (IsoNim's clock bridge, `isonim/core/nondet`),
## else the platform's own timers. A timer armed on one of them fires only
## when that clock runs. When a test uninstalls a fake context, or restores
## the clock a `TestClock` replaced, before the timer fired, nothing ever
## fires it. A binding that keeps one armed timer and waits for it (the
## scheduler's drain, a toast's dismissal) records the clock it armed on and
## re-arms when the clock in effect has changed, instead of waiting forever.
##
## The identity is conservative: IsoNim installs a fresh hook object each
## time a clock is installed, so restoring the same clock counts as a
## change. A spurious change costs one cancel and re-arm; a missed one would
## strand the timer.

import nim_everywhere/[backend, fake_time]

type
  SeamClock* = object
    ## The clock `scheduleAt` would use, by identity.
    fake: FakeAsyncContext
    hook: PlatformBackendHook

proc currentSeamClock*(): SeamClock =
  ## The clock a `scheduleAt` made now would be armed on.
  let fake = currentFakeContext()
  if fake != nil:
    SeamClock(fake: fake)
  elif currentBackendHook != nil and currentBackendHook.schedule != nil:
    SeamClock(hook: currentBackendHook)
  else:
    SeamClock()

proc `==`*(a, b: SeamClock): bool =
  ## Same clock: the same fake context, or the same hook, or both the
  ## platform's own timers.
  system.`==`(a.fake, b.fake) and system.`==`(a.hook, b.hook)
