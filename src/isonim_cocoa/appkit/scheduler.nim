## Reactive scheduler — bridges IsoNim's reactive system to the AppKit main thread.
##
## `scheduleOnMainThread` and `scheduleBatch` queue Nim closures; one drain
## pass runs everything queued, in order, including what a callback queues
## while the pass runs.
##
## The drain is armed on nim-everywhere's timer seam (`scheduleAt` with no
## delay, `nim_everywhere/time`), the clock IsoNim's services use, so the
## clock is injected rather than chosen here:
##
## - in an app, the timer is a dispatcher timer that `RunLoopPump`
##   (`isonim_cocoa/run_loop_pump`) delivers from the main `CFRunLoop`, so
##   the queue drains on the main thread at the next turn of the run loop;
## - when IsoNim's own clock is installed (`isonim/core/nondet`'s `install`,
##   a `TestClock` under `withTestClock`), the seam forwards to it;
## - under a `FakeAsyncContext` (`nim_everywhere/fake_time`) the drain runs
##   when the test moves fake time (`advance(0)` / `runPending()`).
##
## `flushPendingCallbacks` drains at once, whatever the clock, and disarms
## the timer.
##
## The drain records the clock it was armed on (`seam_clock`). A test that
## uninstalls fake time, or a `TestClock`, before the drain fired leaves it
## armed on a clock nothing will run; the next callback queued under another
## clock cancels it and arms a drain on the clock in effect, which serves
## the callbacks queued before as well.
##
## https://developer.apple.com/documentation/corefoundation/cfrunloop

import std/deques
import nim_everywhere/time
import isonim_cocoa/appkit/seam_clock

# ---------------------------------------------------------------------------
# Pending callback queue
# ---------------------------------------------------------------------------

var pendingCallbacks: Deque[proc()]
var drainTimer: TimerHandle = nil
  ## The armed drain, or nil when none is armed. At most one is armed: the
  ## first callback queued after a drain arms it, later ones join the queue.
var drainClock: SeamClock
  ## The clock `drainTimer` was armed on.

proc disarmDrain() =
  if drainTimer != nil:
    cancelTimer(drainTimer)
    drainTimer = nil

proc flushPendingCallbacks*() =
  ## Drain and execute all queued callbacks. Safe to call from tests.
  ## Callbacks added during execution are processed in the same pass.
  disarmDrain()
  while pendingCallbacks.len > 0:
    let cb = pendingCallbacks.popFirst()
    cb()
  # A callback that queued another armed a drain the loop already served.
  disarmDrain()

proc armDrain() =
  if drainTimer != nil and drainClock != currentSeamClock():
    # Armed on a clock that is no longer in effect: it may never fire.
    disarmDrain()
  if drainTimer == nil:
    drainClock = currentSeamClock()
    # The timer fires only while it is still the armed one: every path that
    # replaces or clears `drainTimer` cancels it first.
    drainTimer = scheduleAt(0, proc() =
      drainTimer = nil
      flushPendingCallbacks())

proc scheduleOnMainThread*(callback: proc()) =
  ## Queue a callback for execution on the main thread, at the next drain.
  pendingCallbacks.addLast(callback)
  armDrain()

proc scheduleBatch*(updates: seq[proc()]) =
  ## Queue multiple updates as a single batch. All run in one drain pass.
  for u in updates:
    pendingCallbacks.addLast(u)
  if updates.len > 0:
    armDrain()

proc pendingCallbackCount*(): int =
  ## Number of callbacks waiting in the queue.
  pendingCallbacks.len

proc resetScheduler*() =
  ## Clear the queue and disarm its drain (for test isolation).
  pendingCallbacks.clear()
  disarmDrain()
