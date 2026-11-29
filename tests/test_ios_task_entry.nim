## Tests for the entry the iOS app's Nim-driven targets call: the task
## app's iOS composition root (`isonim-examples/task_app/main_ios.nim`),
## which the Branded scheme links as
## `build/libtask_app_ios.a` (the Stream scheme in `libstream_nim_ios.a`)
## and start with `isonim_task_start`.
##
## iOS only: built as an iOS simulator executable and run on a simulator
## device by `scripts/test-ios-sim.sh` (`just test-ios-sim`). The sibling
## paths it needs (isonim-examples, isonim-render-serve) are in
## `test_ios_task_entry.nim.cfg`, the same ones `build-nim-ios-lib.sh`
## passes.
##
## What is checked, each by what UIKit holds:
##
## - a mount attaches the app shell to the host view in its safe area,
##   shows the store's three sample tasks and lays every row out, with the
##   summary bar as wide as the width it is given;
## - each row's switch is given the size UIKit draws it at and ends before
##   the row's label;
## - an action's answer reaches the views only when the app's event loop is
##   pumped, and the main run-loop pump the mount starts does pump it
##   (UIKit runs no Nim event loop, so without it a tap changes nothing),
##   waking the run loop for an answer that arrives on a timer;
## - text typed into the field is what Add saves: the field's edits reach
##   the ViewModel's draft, delivered through the target-actions UIKit
##   holds for the field and the button;
## - unmounting disposes the ViewModel and detaches the views, and the C
##   ABI pair `isonim_task_start` / `isonim_task_stop` does the same;
## - the C entry, which initialises the Nim modules when the host has not
##   (`isonim_cocoa/library_init`), does not initialise them again in a
##   process where `NimMain` has run, as it has in this test program.
##
## NO MOCKS: real UIKit views created on the process's main thread, the
## real ViewModel and the real task service over an in-memory store (the
## services the on-device demo runs).

import std/unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/uikit/views
import isonim_cocoa/testing/uikit_events
import isonim_cocoa/testing/main_run_loop
import task_app/main_ios
import task_app/core/network_services
import task_app/core/real_service
import nim_everywhere/async_compat
import isonim/theming/theme

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# The C ABI the Swift shells call, linked from the same module.
proc isonim_task_start(rootView: pointer; width, height, saTop, saBottom: cdouble)
  {.importc, cdecl.}
proc isonim_task_stop() {.importc, cdecl.}

const
  ScreenW = 402.0     # iPhone 17 Pro, points
  ScreenH = 874.0
  SafeTop = 62.0
  SafeBottom = 34.0

proc newHost(width = ScreenW): Id =
  result = uiViewNew()
  msgSendVoidCGRect(result, sel("setFrame:"), CGRect(
    size: CGSize(width: width, height: ScreenH)))

proc frameOf(v: UIKitElement): CGRect = msgSendCGRect(Id(v), sel("frame"))

proc rows(m: TaskAppMount): seq[UIKitElement] =
  ## The task rows in the list, in UIKit's subview order.
  let list = leavesFor(m.vm).listNode
  for i in 0 ..< uiSubviewCount(Id(list)):
    result.add UIKitElement(uiSubviewAtIndex(Id(list), i))

proc rowLabel(row: UIKitElement): string =
  UIKitRenderer().textContent(UIKitRenderer().nthChild(row, 1))

proc rowSwitch(row: UIKitElement): UIKitElement =
  UIKitRenderer().nthChild(row, 0)

# ---------------------------------------------------------------------------

suite "iOS task app entry":

  test "a mount attaches the app in the safe area and shows the inbox":
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                         pumpOnMainRunLoop = false)
    check m.isMounted
    check uiSuperview(Id(m.root)) == host
    let f = frameOf(m.root)
    check f.origin.y == SafeTop
    check f.size.width == ScreenW
    check f.size.height == ScreenH - SafeTop - SafeBottom
    check totalCount(m.vm) == 3
    let rs = rows(m)
    check rs.len == 3
    if rs.len == 3:
      check rowLabel(rs[0]) == "Buy groceries"
      check rowLabel(rs[1]) == "Walk the dog"
      for r in rs:
        # Laid out: every row has a frame inside the list.
        check frameOf(r).size.height > 0
        check frameOf(r).size.width > 0
      check frameOf(rs[1]).origin.y > frameOf(rs[0]).origin.y
    unmountTaskApp(m)

  test "the summary bar spans the width the mount is given":
    # The app shell pads its content by 12 points on each side.
    for width in [ScreenW, 320.0]:
      let host = newHost(width)
      let m = mountTaskApp(host, width, ScreenH, SafeTop, SafeBottom,
                           pumpOnMainRunLoop = false)
      let summary = frameOf(leavesFor(m.vm).summaryNode)
      check summary.origin.x == 12
      check summary.size.width == width - 24
      # As wide as the list above it.
      check summary.size.width == frameOf(leavesFor(m.vm).listNode).size.width
      unmountTaskApp(m)

  test "a row's switch keeps the frame UIKit draws it at, before its label":
    # A UISwitch draws at one size whatever frame it is given (51 x 31 pt
    # before iOS 26, 63 x 28 pt since), so the layout must reserve that
    # size or the switch runs into the row's label.
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                         pumpOnMainRunLoop = false)
    for row in rows(m):
      let sw = rowSwitch(row)
      let drawn = uiViewSizeThatFits(Id(sw), 0, 0)
      let f = frameOf(sw)
      check f.size.width == drawn.width
      check f.size.height == drawn.height
      let label = frameOf(UIKitRenderer().nthChild(row, 1))
      check f.origin.x + f.size.width <= label.origin.x
    unmountTaskApp(m)

  test "an action's answer is shown once the app's event loop is pumped":
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                         pumpOnMainRunLoop = false)
    UIKitRenderer().fireEvent(rowSwitch(rows(m)[0]), "click")
    # The service answers on the next turn of the event loop.
    check completedCount(m.vm) == 0
    check rowLabel(rows(m)[0]) == "Buy groceries"
    pumpTaskApp(m)
    check completedCount(m.vm) == 1
    check rowLabel(rows(m)[0]) == "Buy groceries (done)"

    m.vm.setInputText("Write the entry test")
    UIKitRenderer().fireEvent(leavesFor(m.vm).addBtn, "click")
    pumpTaskApp(m)
    check totalCount(m.vm) == 4
    let rs = rows(m)
    check rs.len == 4
    if rs.len == 4:
      check rowLabel(rs[3]) == "Write the entry test"
      # The new row was laid out by the pump, below the others.
      check frameOf(rs[3]).size.height > 0
      check frameOf(rs[3]).origin.y > frameOf(rs[2]).origin.y
    unmountTaskApp(m)

  test "text typed into the field is what Add saves":
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                         pumpOnMainRunLoop = false)
    let field = leavesFor(m.vm).inputNode
    # What the keyboard does: the field's text changes, then UIKit sends
    # the field's editing-changed event. Then the user taps Add.
    uiTextFieldSetText(Id(field), "Typed on the keyboard")
    check deliverControlEvent(Id(field), UIControlEventEditingChanged) == 1
    check deliverControlEvent(Id(leavesFor(m.vm).addBtn),
                              UIControlEventTouchUpInside) == 1
    pumpTaskApp(m)
    check totalCount(m.vm) == 4
    let rs = rows(m)
    check rs.len == 4
    if rs.len == 4:
      check rowLabel(rs[3]) == "Typed on the keyboard"
    # Saved: the ViewModel clears the draft, and the field shows it.
    check uiTextFieldGetText(Id(field)) == ""
    unmountTaskApp(m)

  test "the mount's main run-loop pump pumps the app":
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom)
    UIKitRenderer().fireEvent(rowSwitch(rows(m)[1]), "click")
    check completedCount(m.vm) == 0
    runMainLoopOnce()
    check completedCount(m.vm) == 1
    check rowLabel(rows(m)[1]) == "Walk the dog (done)"
    unmountTaskApp(m)
    # Removed with the mount: a later turn of the loop runs nothing of it.
    runMainLoopOnce()

  test "answers that arrive on a timer are shown with no manual drain":
    # The task service behind a simulated connection that answers 50 ms
    # after each request: the answer is a timer in Nim's event loop, which
    # the mount's run-loop pump must wake the main run loop for. Nothing
    # here drains the event loop: the main run loop only runs.
    let slow = NetworkProfile(name: "test", label: "Test", latencyMs: 50)
    let vm = newTaskAppVM(
      newTaskService(fixtureStore(InboxTasks)).withNetwork(slow))
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom, vm = vm)
    check totalCount(m.vm) == 0      # the first read is still on its way
    let ran = runMainLoopFor(1.0, proc(): bool = rows(m).len == 3)
    check totalCount(m.vm) == 3
    let rs = rows(m)
    check rs.len == 3
    if rs.len == 3:
      check rowLabel(rs[0]) == "Buy groceries"
      check frameOf(rs[2]).size.height > 0   # laid out after delivery
    check ran >= 0.05
    check ran < 1.0
    unmountTaskApp(m)

  test "unmounting disposes the ViewModel and detaches the views":
    let host = newHost()
    let m = mountTaskApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                         pumpOnMainRunLoop = false)
    let vm = m.vm
    let root = m.root
    # A write in flight when the mount ends: its answer must not reach the
    # disposed ViewModel.
    UIKitRenderer().fireEvent(rowSwitch(rows(m)[0]), "click")
    unmountTaskApp(m)
    check not m.isMounted
    check vm.isDisposed
    check uiSuperview(Id(root)).isNil
    check uiSubviewCount(host) == 0
    # Turn the event loop by hand: the write's answer arrives, and the
    # disposed ViewModel does not take it.
    drainPlatformCallbacks()
    check completedCount(vm) == 0
    pumpTaskApp(m)           # does nothing once unmounted
    unmountTaskApp(m)        # a second unmount does nothing

  test "isonim_task_start mounts into the host and isonim_task_stop ends it":
    let host = newHost()
    isonim_task_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    check uiSubviewCount(host) == 1
    # A second start replaces the first mount instead of stacking another.
    isonim_task_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    check uiSubviewCount(host) == 1
    isonim_task_stop()
    check uiSubviewCount(host) == 0
    isonim_task_stop()       # nothing to stop

  test "an entry call does not run the module initialisers again":
    # `activeTheme` is set by isonim's theme module initialiser; a second
    # run of the initialisers would put the native theme back.
    setTheme(isoTheme())
    let host = newHost()
    isonim_task_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    isonim_task_stop()
    check activeTheme.name == "iso"
    setTheme(nativeTheme())
