## Run the main `CFRunLoop` from a test, for a bounded time.
##
## A test built as a plain simulator (or macOS) executable has no UIKit or
## AppKit run loop turning: these helpers turn the main run loop the way
## the app's would, so what is attached to it (observers, timers) runs as
## it does in the app, and nothing else is done on the test's behalf. In
## particular they never drain Nim's event loop themselves.
##
## Every run is bounded by a one-shot no-op timer at its deadline. It keeps
## the run loop's mode from being empty (`CFRunLoopRunInMode` returns at
## once from an empty mode instead of sleeping) and wakes the loop at the
## deadline, so a run lasts at most its bound and a test that waits for
## something that never comes fails instead of hanging. `pumpRunLoop` never
## sleeps at all: it handles only what is already due.

{.passL: "-framework CoreFoundation".}

type
  CFStringRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopTimerRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopObserverRef {.importc, header: "<CoreFoundation/CoreFoundation.h>".} = pointer
  CFRunLoopTimerCallBack = proc(timer: CFRunLoopTimerRef; info: pointer) {.cdecl.}
  CFRunLoopObserverCallBack = proc(observer: CFRunLoopObserverRef;
                                   activity: culong; info: pointer) {.cdecl.}
  CFRunLoopObserverContext {.importc, header: "<CoreFoundation/CoreFoundation.h>",
                             bycopy.} = object
    version: clong
    info: pointer
    retain: pointer
    release: pointer
    copyDescription: pointer

const kCFRunLoopBeforeWaiting = culong(1 shl 5)

var kCFRunLoopDefaultMode {.importc, header: "<CoreFoundation/CoreFoundation.h>".}: CFStringRef

proc CFAbsoluteTimeGetCurrent(): cdouble
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopGetMain(): CFRunLoopRef
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopTimerCreate(allocator: pointer; fireDate, interval: cdouble;
                          flags: culong; order: clong;
                          callout: CFRunLoopTimerCallBack;
                          context: pointer): CFRunLoopTimerRef
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopAddTimer(rl: CFRunLoopRef; timer: CFRunLoopTimerRef;
                       mode: CFStringRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopTimerInvalidate(timer: CFRunLoopTimerRef)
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
proc CFRunLoopRunInMode(mode: CFStringRef; seconds: cdouble;
                        returnAfterSourceHandled: bool): cint
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRunLoopStop(rl: CFRunLoopRef)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}
proc CFRelease(cf: pointer)
  {.importc, header: "<CoreFoundation/CoreFoundation.h>".}

proc noopTimer(timer: CFRunLoopTimerRef; info: pointer) {.cdecl.} = discard

type StopWhen = object
  done: proc(): bool

proc stopWhenDone(observer: CFRunLoopObserverRef; activity: culong;
                  info: pointer) {.cdecl.} =
  # Runs before the loop sleeps, after the observers of lower order (a
  # `RunLoopPump`'s, order 0) have run for this turn.
  let w = cast[ptr StopWhen](info)
  if w.done(): CFRunLoopStop(CFRunLoopGetMain())

proc runMainLoopFor*(seconds: float; done: proc(): bool = nil): float =
  ## Run the main run loop in its default mode for at most `seconds`, or
  ## until `done()` is true at the end of a turn, and return the seconds it
  ## ran. `done` is checked by a before-waiting observer ordered after a
  ## `RunLoopPump`'s, so it sees what the pump delivered that turn.
  let start = CFAbsoluteTimeGetCurrent()
  let main = CFRunLoopGetMain()
  let deadline = CFRunLoopTimerCreate(nil, start + seconds, 0, 0, 0,
                                      noopTimer, nil)
  CFRunLoopAddTimer(main, deadline, kCFRunLoopDefaultMode)
  var w = StopWhen(done: done)
  var observer: CFRunLoopObserverRef = nil
  if done != nil and not done():
    var ctx = CFRunLoopObserverContext(info: addr w)
    observer = CFRunLoopObserverCreate(nil, kCFRunLoopBeforeWaiting, true, 1,
                                       stopWhenDone, addr ctx)
    CFRunLoopAddObserver(main, observer, kCFRunLoopDefaultMode)
  if done == nil or not done():
    discard CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false)
  if observer != nil:
    CFRunLoopObserverInvalidate(observer)
    CFRelease(observer)
  CFRunLoopTimerInvalidate(deadline)
  CFRelease(deadline)
  CFAbsoluteTimeGetCurrent() - start

proc runMainLoopOnce*() =
  ## Run the main run loop until a one-shot timer 50 ms away fires. The
  ## loop goes to sleep waiting for it, so its before-waiting observers run
  ## once, as they do after UIKit has handled a tap.
  let timer = CFRunLoopTimerCreate(nil, CFAbsoluteTimeGetCurrent() + 0.05,
                                   0, 0, 0, noopTimer, nil)
  CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopDefaultMode)
  discard CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0, true)
  CFRunLoopTimerInvalidate(timer)
  CFRelease(timer)

proc pumpRunLoop*(maxIterations: int = 10) =
  ## Handle what is already due on the calling thread's run loop (sources
  ## signalled by `dispatch_async`, `performSelector:`, notification
  ## delivery, timers past their fire date) without waiting: up to
  ## `maxIterations` passes of the default mode with a zero timeout,
  ## stopping early once the mode has no sources left
  ## (`kCFRunLoopRunFinished`). Fake time is not touched: a test moves it
  ## itself (`FakeAsyncContext.advance`) and pumps afterwards.
  ## https://developer.apple.com/documentation/corefoundation/1541988-cfrunloopruninmode
  const kCFRunLoopRunFinished = 1
  for i in 0..<maxIterations:
    if CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false) == kCFRunLoopRunFinished:
      break
