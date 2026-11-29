## Tests for `RunLoopPump` (`isonim_cocoa/run_loop_pump`), which turns Nim's
## event loop from the main `CFRunLoop` of an iOS or AppKit app.
##
## Run on the iOS simulator by `scripts/test-ios-sim.sh` (`just
## test-ios-sim`), where the pump is used. The test only runs the main run
## loop (`isonim_cocoa/testing/main_run_loop`, each run bounded by a
## deadline of at most one second) and never drains the event loop itself,
## so whatever is delivered was delivered by the pump.
##
## What is checked:
##
## - a future that completes on a Nim timer (`sleepAsync`) is delivered
##   while the main run loop sleeps: the pump wakes the run loop when the
##   timer is due, rather than at the next unrelated turn;
## - a chain of timers is followed: each delivery re-arms the wake-up for
##   the next one;
## - work queued by a turn's events is delivered in that turn;
## - a stopped pump delivers nothing.
##
## NO MOCKS: the real main run loop, the real asyncdispatch dispatcher and
## real time.

import std/unittest
import nim_everywhere/async_compat
import isonim_cocoa/run_loop_pump
import isonim_cocoa/testing/main_run_loop

suite "RunLoopPump":

  test "a timer's answer is delivered while the run loop sleeps":
    var turns = 0
    let p = newRunLoopPump(proc() = inc turns)
    p.start()
    check p.isRunning
    var answered = false
    sleepAsync(50).addCallback(proc() = answered = true)
    let ran = runMainLoopFor(1.0, proc(): bool = answered)
    check answered
    check ran >= 0.05
    check ran < 1.0
    check turns > 0          # the follow-up ran after the drains
    p.stop()
    check not p.isRunning

  test "a chain of timers is followed to the end":
    let p = newRunLoopPump()
    p.start()
    var steps = 0
    proc step() {.gcsafe.} =  # recursive: its effects cannot be inferred
      inc steps
      if steps < 3:
        sleepAsync(30).addCallback(step)
    sleepAsync(30).addCallback(step)
    let ran = runMainLoopFor(1.0, proc(): bool = steps == 3)
    check steps == 3
    check ran >= 0.09
    check ran < 1.0
    p.stop()

  test "work queued without a timer is delivered in the same turn":
    let p = newRunLoopPump()
    p.start()
    var answered = false
    # A settled future's callback is queued for the next drain, as a
    # service that answers at once does.
    newCompletedFuture(7).addCallback(proc(f: Future[int]) =
      answered = f.read == 7)
    runMainLoopOnce()
    check answered
    p.stop()

  test "a stopped pump delivers nothing":
    let p = newRunLoopPump()
    p.start()
    p.stop()
    p.stop()                 # stopping twice does nothing
    var answered = false
    sleepAsync(20).addCallback(proc() = answered = true)
    discard runMainLoopFor(0.2, proc(): bool = answered)
    check not answered
    # Leave the dispatcher empty for the next test.
    drainPlatformCallbacks()
    check answered
