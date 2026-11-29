## Tests for the settings app's iOS entry
## (`isonim-examples/settings_app/main_ios_entry.nim`), which the Stream
## scheme links (in `libstream_nim_ios.a`) and starts with
## `isonim_settings_start` when it is launched with `ISONIM_DEMO=settings`.
##
## iOS only: built as an iOS simulator executable and run on a simulator
## device by `scripts/test-ios-sim.sh` (`just test-ios-sim`). The sibling
## paths it needs (isonim-examples, isonim-render-serve) are in
## `test_ios_settings_entry.nim.cfg`, the same ones
## `build-nim-ios-lib.sh` passes.
##
## What is checked, each by what UIKit holds:
##
## - the C ABI pair `isonim_settings_start` / `isonim_settings_stop` mounts
##   the settings sheet into the host view in its safe area and ends the
##   mount; a second start replaces the first;
## - a setting changed with its control is saved and shown with nothing
##   but the main run loop running: the mount's run-loop pump delivers the
##   service's answers (UIKit runs no Nim event loop);
## - unmounting (`unmountSettingsApp`) disposes the ViewModel, so an answer
##   in flight does not reach it, and detaches the views.
##
## NO MOCKS: real UIKit views created on the process's main thread, the
## real ViewModel and the real settings service over an in-memory store
## (the services the on-device demo runs).

import std/unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/uikit/views
import isonim_cocoa/uikit_renderer
import isonim_cocoa/testing/uikit_events
import isonim_cocoa/testing/main_run_loop
import nim_everywhere/async_compat

# The C ABI the Stream app calls, linked from the entry module.
import settings_app/main_ios_entry
proc isonim_settings_start(rootView: pointer;
                           width, height, saTop, saBottom: cdouble)
  {.importc, cdecl.}
proc isonim_settings_stop() {.importc, cdecl.}

const
  ScreenW = 402.0     # iPhone 17 Pro, points
  ScreenH = 874.0
  SafeTop = 62.0
  SafeBottom = 34.0
  DarkMode = "appearance.dark_mode"

proc newHost(): Id =
  result = uiViewNew()
  msgSendVoidCGRect(result, sel("setFrame:"), CGRect(
    size: CGSize(width: ScreenW, height: ScreenH)))

proc frameOf(v: Id): CGRect = msgSendCGRect(v, sel("frame"))

proc findItemRow(node: UIKitElement; itemId: string): UIKitElement =
  ## The row the sheet renders for `itemId` (its `data-item-id`), found by
  ## walking the renderer's tree from `node`; nil when there is none.
  let r = UIKitRenderer()
  if r.getAttribute(node, "data-item-id") == itemId: return node
  for i in 0 ..< r.childCount(node):
    let found = findItemRow(r.nthChild(node, i), itemId)
    if not Id(found).isNil: return found
  UIKitElement(Id(nil))

proc toggleOf(host: Id; itemId: string): UIKitElement =
  ## The `UISwitch` of a toggle setting: the last child of its row.
  let row = findItemRow(UIKitElement(uiSubviewAtIndex(host, 0)), itemId)
  doAssert not Id(row).isNil, "no row for " & itemId
  let r = UIKitRenderer()
  r.nthChild(row, r.childCount(row) - 1)

proc shown(sw: UIKitElement): string =
  ## The value the sheet shows for a toggle, as its ViewModel last answered.
  UIKitRenderer().getAttribute(sw, "data-value")

# Until something creates asyncdispatch's global dispatcher, `callSoon` runs
# a callback at once instead of queueing it ("loop not initialized"), so a
# service that answers with a settled future looks synchronous and needs no
# event loop. Any timer (`sleepAsync`, a simulated network) or any drain
# creates the dispatcher, and from then on answers wait in its queue until
# something turns the loop. The app is in that state as soon as either
# happens (in the Stream app, a task app mount already drains), so the
# tests start from it.
drainPlatformCallbacks()

suite "iOS settings app entry":

  test "isonim_settings_start mounts in the safe area; stop ends it":
    let host = newHost()
    isonim_settings_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    check uiSubviewCount(host) == 1
    let f = frameOf(uiSubviewAtIndex(host, 0))
    check f.origin.y == SafeTop
    check f.size.width == ScreenW
    check f.size.height == ScreenH - SafeTop - SafeBottom
    # A second start replaces the first mount instead of stacking another.
    isonim_settings_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    check uiSubviewCount(host) == 1
    isonim_settings_stop()
    check uiSubviewCount(host) == 0
    isonim_settings_stop()       # nothing to stop

  test "a toggled setting is saved and shown with only the run loop running":
    let host = newHost()
    isonim_settings_start(pointer(host), ScreenW, ScreenH, SafeTop, SafeBottom)
    let sw = toggleOf(host, DarkMode)
    check shown(sw) == "false"
    # What a tap on the switch does: UIKit flips it and sends the switch's
    # value-changed event.
    uiSwitchSetOn(Id(sw), true)
    check deliverControlEvent(Id(sw), UIControlEventValueChanged) == 1
    # Nothing drains Nim's event loop here: the main run loop only runs.
    discard runMainLoopFor(1.0, proc(): bool = shown(sw) == "true")
    check shown(sw) == "true"
    check uiSwitchIsOn(Id(sw))
    isonim_settings_stop()
    check uiSubviewCount(host) == 0

  test "unmounting disposes the ViewModel and detaches the views":
    let host = newHost()
    let m = mountSettingsApp(host, ScreenW, ScreenH, SafeTop, SafeBottom,
                             pumpOnMainRunLoop = false)
    check m.isMounted
    let vm = m.vm
    let root = m.root
    # A write in flight when the mount ends: its answer must not reach the
    # disposed ViewModel.
    let sw = toggleOf(host, DarkMode)
    uiSwitchSetOn(Id(sw), true)
    check deliverControlEvent(Id(sw), UIControlEventValueChanged) == 1
    unmountSettingsApp(m)
    check not m.isMounted
    check vm.isDisposed
    check uiSuperview(Id(root)).isNil
    check uiSubviewCount(host) == 0
    drainPlatformCallbacks()
    check not vm.toggleValue(DarkMode)
    pumpSettingsApp(m)           # does nothing once unmounted
    unmountSettingsApp(m)        # a second unmount does nothing
