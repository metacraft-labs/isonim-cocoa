## Tests for the timers isonim-cocoa's AppKit bindings schedule on: the
## scheduler's drain (`appkit/scheduler`) and a toast's dismissal
## (`appkit/progress`) use nim-everywhere's timer seam (`scheduleAt`,
## `scheduleEvery`, `cancelTimer` and `monotonicNowMs` in
## `nim_everywhere/time`), the clock IsoNim's services use. This suite pins
## what those bindings rely on, on both clocks they meet:
##
## - on fake time (`FakeAsyncContext`, `nim_everywhere/fake_time`), the clock
##   the binding suites drive their scenarios with: timers fire only when the
##   test moves time, in order, at their due tick, never when cancelled, and a
##   repeating timer once per interval;
## - on real time from the main `CFRunLoop`: in an app nothing but
##   `RunLoopPump` (`isonim_cocoa/run_loop_pump`) turns Nim's event loop, so a
##   timer must be delivered by the pump while the run loop runs, within a
##   bounded wait, and a cancelled one must not be;
## - `pumpRunLoop` (`testing/main_run_loop`), which the binding suites call
##   after moving fake time to let AppKit handle what that queued.
##
## The fake-time cases replace those of the former `testing/fake_clock`
## module, whose timer engine duplicated `FakeAsyncContext`; each keeps its
## assertions with seconds read as milliseconds.
##
## NO MOCKS beyond IsoNim's own fake clock: `FakeAsyncContext` is the stand-in
## clock IsoNim's services are tested with, and the real-time suite uses the
## real main run loop, the real asyncdispatch dispatcher and real time, each
## run bounded by a deadline of at most one second.

import std/unittest
import nim_everywhere/[fake_time, time]
import isonim_cocoa/run_loop_pump
import isonim_cocoa/testing/main_run_loop

template onFakeTime(body: untyped) =
  ## Run `body` with a fresh `FakeAsyncContext` installed as `ctx`.
  block:
    let ctx {.inject.} = newFakeAsyncContext()
    ctx.install()
    try:
      body
    finally:
      ctx.uninstall()

suite "Timer seam on fake time":
  test "schedule and fire one-shot timer":
    onFakeTime:
      var fired = false
      discard scheduleAt(1000, proc() = fired = true)
      check not fired
      ctx.advance(500)
      check not fired
      ctx.advance(500)
      check fired

  test "timer fires at exact time":
    onFakeTime:
      var fired = false
      discard scheduleAt(2000, proc() = fired = true)
      ctx.advance(1999)
      check not fired
      ctx.advance(1)
      check fired

  test "multiple timers fire in order":
    onFakeTime:
      var order: seq[int] = @[]
      discard scheduleAt(3000, proc() = order.add(3))
      discard scheduleAt(1000, proc() = order.add(1))
      discard scheduleAt(2000, proc() = order.add(2))
      ctx.advance(5000)
      check order == @[1, 2, 3]

  test "cancelled timer does not fire":
    onFakeTime:
      var fired = false
      let h = scheduleAt(1000, proc() = fired = true)
      cancelTimer(h)
      ctx.advance(5000)
      check not fired

  test "repeating timer fires multiple times":
    onFakeTime:
      var count = 0
      discard scheduleEvery(1000, proc() = inc count)
      ctx.advance(3500)
      check count == 3  # fires at 1000, 2000, 3000

  test "repeating timer can be cancelled":
    onFakeTime:
      var count = 0
      let h = scheduleEvery(1000, proc() = inc count)
      ctx.advance(2500)
      check count == 2  # fires at 1000, 2000
      cancelTimer(h)
      ctx.advance(5000)
      check count == 2  # no more fires

  test "pending timer count":
    onFakeTime:
      check ctx.scheduled.len == 0
      discard scheduleAt(1000, proc() = discard)
      discard scheduleAt(2000, proc() = discard)
      check ctx.scheduled.len == 2
      ctx.advance(1500)
      check ctx.scheduled.len == 1  # the first one-shot fired and left the queue
      ctx.advance(1000)
      check ctx.scheduled.len == 0

  test "a fresh context starts with no time and no timers":
    # Replaces the old clock's `reset`: a test takes a new context instead.
    var fired = false
    onFakeTime:
      discard scheduleAt(1000, proc() = fired = true)
      ctx.advance(500)
    onFakeTime:
      check monotonicNowMs() == 0
      check ctx.scheduled.len == 0
      ctx.advance(5000)
      check not fired  # the abandoned context's timer never runs

  test "clock time advances correctly":
    onFakeTime:
      ctx.nowMs = 10_000
      check monotonicNowMs() == 10_000
      ctx.advance(5000)
      check monotonicNowMs() == 15_000

  test "timer callback can schedule more timers":
    onFakeTime:
      var total = 0
      discard scheduleAt(1000, proc() =
        inc total
        discard scheduleAt(1000, proc() = inc total)
      )
      ctx.advance(1000)
      check total == 1
      ctx.advance(1000)
      check total == 2

suite "Timer seam on the main run loop":
  test "a one-shot timer is delivered by the pump in real time":
    let p = newRunLoopPump()
    p.start()
    var fired = false
    discard scheduleAt(50, proc() = fired = true)
    check not fired
    let ran = runMainLoopFor(1.0, proc(): bool = fired)
    check fired
    check ran >= 0.04
    check ran < 1.0
    p.stop()

  test "a cancelled timer is not delivered":
    let p = newRunLoopPump()
    p.start()
    var fired = false
    let h = scheduleAt(30, proc() = fired = true)
    cancelTimer(h)
    discard runMainLoopFor(0.2, proc(): bool = fired)
    check not fired
    p.stop()

  test "a repeating timer fires until it cancels itself":
    let p = newRunLoopPump()
    p.start()
    var count = 0
    var h: TimerHandle
    h = scheduleEvery(20, proc() =
      inc count
      if count == 3: cancelTimer(h))
    let ran = runMainLoopFor(1.0, proc(): bool = count >= 3)
    check count == 3
    check ran < 1.0
    discard runMainLoopFor(0.1)
    check count == 3  # nothing after the cancel
    p.stop()

suite "pumpRunLoop":
  test "pumpRunLoop does not crash on empty run loop":
    pumpRunLoop(1)

  test "moving fake time fires timers, then pumpRunLoop runs the run loop":
    onFakeTime:
      var timerFired = false
      discard scheduleAt(500, proc() = timerFired = true)
      check not timerFired
      ctx.advance(1000)
      pumpRunLoop()
      check timerFired
