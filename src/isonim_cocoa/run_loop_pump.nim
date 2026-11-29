## Drive Nim's event loop from the main `CFRunLoop` of an Apple app.
##
## On iOS (and in an AppKit app) the main thread runs Core Foundation's run
## loop, owned by UIKit or AppKit, and no Nim event loop runs. A screen whose
## ViewModel talks to services through futures needs that loop turned for
## the answers to arrive: `drainPlatformCallbacks` (nim-everywhere's
## `async_compat`) runs whatever the dispatcher has ready. `RunLoopPump`
## calls it from the main run loop, then calls the screen's own follow-up
## (typically a layout pass), from two run-loop parts:
##
## - a `kCFRunLoopBeforeWaiting` observer: once per turn of the run loop,
##   after the turn's events were handled (a tap that called an action) and
##   before the loop sleeps. Its order (0) is below Core Animation's commit
##   observer (2000000), so the views a turn changes are drawn in the same
##   frame.
##   https://developer.apple.com/documentation/corefoundation/cfrunloopobserver
## - a `CFRunLoopTimer` set to the deadline of the dispatcher's earliest
##   Nim timer (`sleepAsync`, nim-everywhere's `sleepFor` / `scheduleAt`,
##   and so a simulated network's latency). The observer alone runs only
##   when something else wakes the run loop: an idle app's main loop
##   sleeps until the next event, so an answer due in 50 ms would wait for
##   the next touch. After every turn the pump moves the timer to the new
##   earliest deadline, or parks it far in the future when no Nim timer is
##   pending, so an idle app is not woken for nothing.
##   https://developer.apple.com/documentation/corefoundation/cfrunlooptimer
##
## Both are added in the common modes, so they keep running while UIKit
## tracks a touch (`UITrackingRunLoopMode`).
##
## The pump is for the main thread only: it attaches to `CFRunLoopGetMain`.
##
## Bound: the wake-up covers Nim timers on the default `asyncdispatch`
## backend, the one the iOS builds use. File descriptors registered with
## the dispatcher (an asyncdispatch socket) are not watched by the run
## loop, so their readiness is noticed only at the next turn; and on the
## chronos backend the pump drains on each turn without a timer wake-up.

import nim_everywhere/async_compat

const wakesForTimers = not defined(js) and asyncBackend in ["", "asyncdispatch"]
  ## The dispatcher whose timers the pump can read (see the bound above).

when wakesForTimers:
  import std/[deques, heapqueue, monotimes, times]

{.passL: "-framework CoreFoundation".}

type
  CFRunLoopRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopObserverRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFStringRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopObserverCallBack = proc(observer: CFRunLoopObserverRef;
                                   activity: culong; info: pointer) {.cdecl.}
  CFRunLoopObserverContext {.importc, header: "<CoreFoundation/CoreFoundation.h>",
                             bycopy.} = object
    version: clong
    info: pointer
    retain: pointer
    release: pointer
    copyDescription: pointer
  CFRunLoopTimerRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopTimerCallBack = proc(timer: CFRunLoopTimerRef; info: pointer) {.cdecl.}
  CFRunLoopTimerContext {.importc, header: "<CoreFoundation/CoreFoundation.h>",
                          bycopy.} = object
    version: clong
    info: pointer
    retain: pointer
    release: pointer
    copyDescription: pointer

const kCFRunLoopBeforeWaiting = culong(1 shl 5)

var kCFRunLoopCommonModes {.importc, header: "<CoreFoundation/CoreFoundation.h>".}: CFStringRef

proc CFRunLoopGetMain(): CFRunLoopRef
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopObserverCreate(allocator: pointer; activities: culong;
                             repeats: bool; order: clong;
                             callout: CFRunLoopObserverCallBack;
                             context: ptr CFRunLoopObserverContext):
                            CFRunLoopObserverRef
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopAddObserver(rl: CFRunLoopRef; observer: CFRunLoopObserverRef;
                          mode: CFStringRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopObserverInvalidate(observer: CFRunLoopObserverRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRelease(cf: pointer)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFAbsoluteTimeGetCurrent(): cdouble
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopTimerCreate(allocator: pointer; fireDate, interval: cdouble;
                          flags: culong; order: clong;
                          callout: CFRunLoopTimerCallBack;
                          context: ptr CFRunLoopTimerContext): CFRunLoopTimerRef
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopAddTimer(rl: CFRunLoopRef; timer: CFRunLoopTimerRef;
                       mode: CFStringRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopTimerSetNextFireDate(timer: CFRunLoopTimerRef; fireDate: cdouble)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopTimerInvalidate(timer: CFRunLoopTimerRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}

const parkedSeconds = 1.0e9
  ## How far ahead the wake-up timer is parked when no Nim timer is
  ## pending (about 30 years). The timer repeats at this interval, so
  ## Core Foundation never invalidates it after it fires; the pump sets
  ## every fire date itself.

proc nextNimTimerIn(): float =
  ## Seconds until the dispatcher's earliest timer is due (0 when one is
  ## overdue or callbacks are already queued), or -1 when none is pending.
  when wakesForTimers:
    let d = getGlobalDispatcher()
    if d.callbacks.len > 0: return 0.0
    if d.timers.len == 0: return -1.0
    let ns = inNanoseconds(d.timers[0].finishAt - getMonoTime())
    max(0.0, ns.float / 1.0e9)
  else:
    -1.0

type
  RunLoopPump* = ref object
    ## Turns Nim's event loop from the main run loop while started.
    afterDrain: proc()
      ## The screen's follow-up to each drain (nil: none).
    observer: CFRunLoopObserverRef
    timer: CFRunLoopTimerRef
      ## The wake-up for the earliest Nim timer; parked when none.
    pumping: bool
      ## Set while a turn runs, so a run loop spun from inside it (a nested
      ## modal loop) does not re-enter the drain.

proc newRunLoopPump*(afterDrain: proc() = nil): RunLoopPump =
  ## A pump that, on each turn, drains the event loop and then calls
  ## `afterDrain`. It does nothing until `start`.
  RunLoopPump(afterDrain: afterDrain)

proc isRunning*(p: RunLoopPump): bool =
  ## True from `start` until `stop`.
  p != nil and p.observer != nil

proc rearm(p: RunLoopPump) =
  ## Move the wake-up timer to the earliest pending Nim timer, or park it.
  if p.timer == nil: return
  let dueIn = nextNimTimerIn()
  let wait = if dueIn < 0: parkedSeconds else: dueIn
  CFRunLoopTimerSetNextFireDate(p.timer, CFAbsoluteTimeGetCurrent() + wait)

proc turn*(p: RunLoopPump) =
  ## One turn: deliver what the event loop has ready, run the follow-up,
  ## and (while started) set the wake-up for the next pending Nim timer.
  ## The run loop calls this; a caller may call it directly.
  if p.pumping: return
  p.pumping = true
  try:
    drainPlatformCallbacks()
    if p.afterDrain != nil: p.afterDrain()
  finally:
    p.pumping = false
    p.rearm()

proc runTurn(p: RunLoopPump) =
  # Called from Core Foundation: a Nim exception must not unwind through
  # its C frames, so it is reported here and the run loop carries on.
  # The turn holds a reference of its own: what it runs may stop the pump
  # (an answer that ends the screen's mount), which drops the reference
  # `start` took, and `turn` still uses the pump after that.
  GC_ref(p)
  try:
    p.turn()
  except CatchableError as e:
    stderr.writeLine("RunLoopPump: a turn raised ", e.name, ": ", e.msg)
  finally:
    GC_unref(p)

proc onBeforeWaiting(observer: CFRunLoopObserverRef; activity: culong;
                     info: pointer) {.cdecl.} =
  # `info` is the pump, kept alive by `start`'s GC_ref until `stop`. A
  # cursor: the cast must neither add a reference nor drop one.
  let p {.cursor.} = cast[RunLoopPump](info)
  runTurn(p)

proc onWakeUp(timer: CFRunLoopTimerRef; info: pointer) {.cdecl.} =
  # As `onBeforeWaiting`: `info` is the started pump.
  let p {.cursor.} = cast[RunLoopPump](info)
  runTurn(p)

proc start*(p: RunLoopPump) =
  ## Attach the pump to the main run loop and set its wake-up for any Nim
  ## timer already pending. Starting a running pump does nothing. The pump
  ## keeps itself alive until `stop`.
  if p.isRunning: return
  GC_ref(p)
  let main = CFRunLoopGetMain()
  var ctx = CFRunLoopObserverContext(info: cast[pointer](p))
  p.observer = CFRunLoopObserverCreate(nil, kCFRunLoopBeforeWaiting, true, 0,
                                       onBeforeWaiting, addr ctx)
  CFRunLoopAddObserver(main, p.observer, kCFRunLoopCommonModes)
  var timerCtx = CFRunLoopTimerContext(info: cast[pointer](p))
  p.timer = CFRunLoopTimerCreate(nil,
                                 CFAbsoluteTimeGetCurrent() + parkedSeconds,
                                 parkedSeconds, 0, 0, onWakeUp, addr timerCtx)
  CFRunLoopAddTimer(main, p.timer, kCFRunLoopCommonModes)
  p.rearm()

proc stop*(p: RunLoopPump) =
  ## Detach the pump from the main run loop: no later turn runs it.
  ## Stopping a stopped pump does nothing.
  if not p.isRunning: return
  CFRunLoopObserverInvalidate(p.observer)
  CFRelease(p.observer)
  p.observer = nil
  CFRunLoopTimerInvalidate(p.timer)
  CFRelease(p.timer)
  p.timer = nil
  GC_unref(p)
