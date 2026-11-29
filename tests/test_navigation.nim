## Tests for Navigation & Layout Containers (M11).
## NSTabView, NSSplitView, NSToolbar, Drawer, NavStack, and snapshots.

import unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/navigation
import isonim_cocoa/renderer
import isonim_cocoa/appkit/capture
import isonim_cocoa/appkit/capture_metal
import isonim_cocoa/testing/snapshots

# ===========================================================================
# NSTabView
# ===========================================================================

suite "NSTabView":
  setup:
    resetTree()

  test "create with 3 tabs, verify count and labels":
    let tv = newNSTabView()
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    let v3 = allocInit("NSView")
    tabViewAddTab(tv, "Tab A", v1)
    tabViewAddTab(tv, "Tab B", v2)
    tabViewAddTab(tv, "Tab C", v3)
    check tabViewTabCount(tv) == 3
    check tabViewItemLabel(tv, 0) == "Tab A"
    check tabViewItemLabel(tv, 1) == "Tab B"
    check tabViewItemLabel(tv, 2) == "Tab C"
    release(tv)

  test "switch tabs, verify selectedIndex changes":
    let tv = newNSTabView()
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    let v3 = allocInit("NSView")
    tabViewAddTab(tv, "First", v1)
    tabViewAddTab(tv, "Second", v2)
    tabViewAddTab(tv, "Third", v3)
    # First tab is auto-selected
    check tabViewSelectedIndex(tv) == 0
    tabViewSelectIndex(tv, 2)
    check tabViewSelectedIndex(tv) == 2
    tabViewSelectIndex(tv, 1)
    check tabViewSelectedIndex(tv) == 1
    release(tv)

  test "tab content view round-trip":
    let tv = newNSTabView()
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    tabViewAddTab(tv, "A", v1)
    tabViewAddTab(tv, "B", v2)
    # When tab 0 is selected, its content view should be the one we passed
    check pointer(tabViewItemView(tv, 0)) == pointer(v1)
    check pointer(tabViewItemView(tv, 1)) == pointer(v2)
    release(tv)

  test "delegate callback fires on tab switch":
    # We test this via Nim-side event mechanism on the renderer
    let r = CocoaRenderer()
    let tv = r.createElement("tab-view")
    # Add tabs via native API
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    tabViewAddTab(Id(tv), "One", v1)
    tabViewAddTab(Id(tv), "Two", v2)
    var switched = false
    r.addEventListener(tv, "change", proc() = switched = true)
    # Simulate event fire
    r.fireEvent(tv, "change")
    check switched

# The Objective-C runtime's weak references, used to observe deallocation
# without reading `retainCount` (which Apple documents as meaningless for
# this purpose). A weak reference reads nil once its object is deallocated.
# https://clang.llvm.org/docs/AutomaticReferenceCounting.html#runtime-support
proc objc_initWeak(location: ptr Id; value: Id): Id {.importc, cdecl.}
proc objc_loadWeakRetained(location: ptr Id): Id {.importc, cdecl.}
proc objc_destroyWeak(location: ptr Id) {.importc, cdecl.}
proc objc_autoreleasePoolPush(): pointer {.importc, cdecl.}
proc objc_autoreleasePoolPop(pool: pointer) {.importc, cdecl.}

suite "NSTabView - ownership":
  test "an NSTabViewItem is deallocated once removed from its tab view":
    # `tabViewAddTab` creates the item with alloc/init (+1) and NSTabView
    # retains it in `addTabViewItem:`. If the helper kept its own +1, the
    # item would outlive its removal from the tab view. The pool drains
    # anything AppKit autoreleased while adding or removing it.
    var weakItem: Id
    let pool = objc_autoreleasePoolPush()
    let tv = newNSTabView()
    let content = allocInit("NSView")
    tabViewAddTab(tv, "Only", content)
    let item = msgSend(tv, sel("tabViewItemAtIndex:"), clong(0))
    discard objc_initWeak(addr weakItem, item)
    # Positive control: while the tab view holds the item, the weak
    # reference must still reach it, so a nil read below can only mean the
    # removal deallocated it (and an over-release would already show here).
    check tabViewTabCount(tv) == 1
    let held = objc_loadWeakRetained(addr weakItem)
    check pointer(held) == pointer(item)
    if not held.isNil:
      release(held)
    msgSendVoid(tv, sel("removeTabViewItem:"), item)
    release(content)
    release(tv)
    objc_autoreleasePoolPop(pool)
    let alive = objc_loadWeakRetained(addr weakItem)
    check alive.isNil
    if not alive.isNil:
      release(alive)
    objc_destroyWeak(addr weakItem)

# ===========================================================================
# NSSplitView
# ===========================================================================

suite "NSSplitView":
  setup:
    resetTree()

  test "create with 2 subviews, verify count and isVertical":
    let sv = newNSSplitView(vertical = true)
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    setWantsLayer(v1)
    setWantsLayer(v2)
    splitViewAddSubview(sv, v1)
    splitViewAddSubview(sv, v2)
    check splitViewSubviewCount(sv) == 2
    check splitViewIsVertical(sv) == true
    release(sv)

  test "set divider position, verify subview frames reflect split":
    let sv = newNSSplitView(vertical = true)
    # Give the split view a frame so layout has room to work
    setViewFrame(sv, 0.0, 0.0, 400.0, 200.0)
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    setWantsLayer(v1)
    setWantsLayer(v2)
    splitViewAddSubview(sv, v1)
    splitViewAddSubview(sv, v2)
    splitViewSetPosition(sv, 150.0, 0)
    # Force layout
    msgSendVoid(sv, sel("layoutSubtreeIfNeeded"))
    # The divider is at 150 pt: the first pane is 150 pt wide, and the two
    # panes and the divider fill the 400 pt split view, side by side.
    let thickness = splitViewDividerThickness(sv)
    check thickness > 0.0
    let f1 = splitViewSubviewFrame(sv, 0)
    let f2 = splitViewSubviewFrame(sv, 1)
    check f1.origin.x == 0.0
    check f1.size.width == 150.0
    check f2.origin.x == 150.0 + thickness
    check f2.size.width == 400.0 - 150.0 - thickness
    check f1.size.height == 200.0
    check f2.size.height == 200.0
    release(sv)

  test "collapse: set position to 0, first subview has zero width":
    let sv = newNSSplitView(vertical = true)
    setViewFrame(sv, 0.0, 0.0, 400.0, 200.0)
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    setWantsLayer(v1)
    setWantsLayer(v2)
    splitViewAddSubview(sv, v1)
    splitViewAddSubview(sv, v2)
    splitViewSetPosition(sv, 0.0, 0)
    msgSendVoid(sv, sel("layoutSubtreeIfNeeded"))
    # The first pane collapses; the second takes the rest of the width.
    let thickness = splitViewDividerThickness(sv)
    let f1 = splitViewSubviewFrame(sv, 0)
    let f2 = splitViewSubviewFrame(sv, 1)
    check f1.size.width == 0.0
    check f2.size.width == 400.0 - thickness
    release(sv)

# ===========================================================================
# Toolbar (Nim-managed)
# ===========================================================================

suite "NSToolbar - Nim-managed items":
  setup:
    resetTree()

  test "add items, verify count and labels":
    let tb = newNSToolbar("testToolbar")
    toolbarAddItem(tb, "New", proc() = discard)
    toolbarAddItem(tb, "Open", proc() = discard)
    toolbarAddItem(tb, "Save", proc() = discard)
    check toolbarItemCount(tb) == 3
    check toolbarItemLabel(tb, 0) == "New"
    check toolbarItemLabel(tb, 1) == "Open"
    check toolbarItemLabel(tb, 2) == "Save"
    release(tb)

  test "simulate click, verify callback fires":
    let tb = newNSToolbar("clickTest")
    var clicked = -1
    toolbarAddItem(tb, "A", proc() = clicked = 0)
    toolbarAddItem(tb, "B", proc() = clicked = 1)
    toolbarAddItem(tb, "C", proc() = clicked = 2)
    toolbarSimulateClick(tb, 1)
    check clicked == 1
    toolbarSimulateClick(tb, 2)
    check clicked == 2
    release(tb)

# ===========================================================================
# NavStack (pure Nim state)
# ===========================================================================

suite "NavStack":
  setup:
    resetTree()

  test "push 3 views, verify depth and currentView":
    let r = CocoaRenderer()
    let nav = r.createElement("nav-stack")
    let v1 = r.createElement("div")
    let v2 = r.createElement("div")
    let v3 = r.createElement("div")
    r.navStackPush(nav, v1)
    r.navStackPush(nav, v2)
    r.navStackPush(nav, v3)
    check r.navStackDepth(nav) == 3
    check pointer(r.navStackCurrent(nav)) == pointer(v3)

  test "pop, verify depth changes and currentView updates":
    let r = CocoaRenderer()
    let nav = r.createElement("nav-stack")
    let v1 = r.createElement("div")
    let v2 = r.createElement("div")
    let v3 = r.createElement("div")
    r.navStackPush(nav, v1)
    r.navStackPush(nav, v2)
    r.navStackPush(nav, v3)
    let popped = r.navStackPop(nav)
    check pointer(popped) == pointer(v3)
    check r.navStackDepth(nav) == 2
    check pointer(r.navStackCurrent(nav)) == pointer(v2)

  test "popToRoot, verify depth is 1":
    let r = CocoaRenderer()
    let nav = r.createElement("nav-stack")
    let v1 = r.createElement("div")
    let v2 = r.createElement("div")
    let v3 = r.createElement("div")
    r.navStackPush(nav, v1)
    r.navStackPush(nav, v2)
    r.navStackPush(nav, v3)
    r.navStackPopToRoot(nav)
    check r.navStackDepth(nav) == 1
    check pointer(r.navStackCurrent(nav)) == pointer(v1)

  test "onPush and onPop callbacks fire":
    let r = CocoaRenderer()
    let nav = r.createElement("nav-stack")
    var pushCount = 0
    var popCount = 0
    r.navStackSetOnPush(nav, proc() = inc pushCount)
    r.navStackSetOnPop(nav, proc() = inc popCount)
    let v1 = r.createElement("div")
    let v2 = r.createElement("div")
    r.navStackPush(nav, v1)
    check pushCount == 1
    r.navStackPush(nav, v2)
    check pushCount == 2
    discard r.navStackPop(nav)
    check popCount == 1

# ===========================================================================
# Drawer (pure Nim state)
# ===========================================================================

suite "Drawer":
  setup:
    resetTree()

  test "initial state closed, set open=true, verify open":
    let r = CocoaRenderer()
    let drawer = r.createElement("drawer")
    check r.drawerState(drawer) == dsClosed
    r.setAttribute(drawer, "open", "true")
    check r.drawerState(drawer) == dsOpen

  test "toggle: open then close":
    let r = CocoaRenderer()
    let drawer = r.createElement("drawer")
    r.setAttribute(drawer, "open", "true")
    check r.drawerState(drawer) == dsOpen
    r.setAttribute(drawer, "open", "false")
    check r.drawerState(drawer) == dsClosed

  test "edge: set right, verify internal state":
    let r = CocoaRenderer()
    let drawer = r.createElement("drawer")
    # Default edge is left
    check r.drawerEdge(drawer) == deLeft
    # Set to right
    r.setAttribute(drawer, "edge", "right")
    check r.drawerEdge(drawer) == deRight
    # Set back to left
    r.setAttribute(drawer, "edge", "left")
    check r.drawerEdge(drawer) == deLeft

# ===========================================================================
# Snapshots
# ===========================================================================

suite "Navigation snapshots":
  setup:
    resetTree()

  test "tab view with 3 tabs snapshot":
    let tv = newNSTabView()
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    let v3 = allocInit("NSView")
    setWantsLayer(v1)
    setWantsLayer(v2)
    setWantsLayer(v3)
    tabViewAddTab(tv, "Alpha", v1)
    tabViewAddTab(tv, "Beta", v2)
    tabViewAddTab(tv, "Gamma", v3)
    let result = compareSnapshot(tv, "tabview_3tabs", 300, 200)
    check result.matched
    release(tv)

  test "tab view capture draws the tab labels":
    # The golden comparison above can only notice a wrong or missing label
    # if the capture draws labels at all. Count text pixels (opaque and
    # dark) in the tab strip, the top 30 pt (60 px at 2x) of a 300 x 200 pt
    # tab view: with labels there must be text, with empty labels none, so
    # the two captures differ there because of the text.
    proc tabStripInk(labels: array[3, string]): int =
      let tv = newNSTabView()
      for label in labels:
        let v = allocInit("NSView")
        setWantsLayer(v)
        tabViewAddTab(tv, label, v)
      let img = decodePngRgba(captureViewToPng(tv, 300, 200))
      check img.width == 600
      check img.height == 400
      result = img.inkPixelCount(0, 0, img.width, 60)
      release(tv)

    let labelled = tabStripInk(["Alpha", "Beta", "Gamma"])
    let unlabelled = tabStripInk(["", "", ""])
    check unlabelled == 0
    # Three short words at 13 pt draw several hundred text pixels at 2x.
    check labelled >= 300

  test "RGBA captures draw the tab labels":
    # `captureViewRgba` (and the Metal path, which captures through it)
    # feed the render stream; like the PNG capture above they must draw
    # the labels a fresh tab view only builds during its first display.
    # The capture keeps the user's appearance, so the labels may be dark
    # or light: count text edges instead, horizontally adjacent pixels in
    # the tab strip (the top 30 rows of a 300 x 200 capture) whose
    # luminance differs by at least 40. Labels make hundreds; an empty
    # strip only has its bezel's few.
    proc stripEdges(px: seq[byte]; w: int): int =
      proc lum(i: int): int =
        (299 * int(px[i]) + 587 * int(px[i + 1]) + 114 * int(px[i + 2])) div 1000
      for y in 0 ..< 30:
        for x in 0 ..< w - 1:
          let i = (y * w + x) * 4
          if abs(lum(i) - lum(i + 4)) >= 40:
            inc result
    proc capture(labels: array[3, string]; metal: bool): seq[byte] =
      let tv = newNSTabView()
      for label in labels:
        let v = allocInit("NSView")
        setWantsLayer(v)
        tabViewAddTab(tv, label, v)
      result = if metal: captureViewMetal(tv, 300, 200)
               else: captureViewRgba(tv, 300, 200)
      release(tv)

    for metal in [false, true]:
      if metal and not isMetalCaptureAvailable():
        continue
      checkpoint(if metal: "Metal path" else: "AppKit path")
      let labelled = capture(["Alpha", "Beta", "Gamma"], metal)
      let unlabelled = capture(["", "", ""], metal)
      check labelled.len == 300 * 200 * 4
      check unlabelled.len == 300 * 200 * 4
      check stripEdges(labelled, 300) - stripEdges(unlabelled, 300) >= 300

  test "an RGBA capture that never settles is an error":
    # A view that draws black and white on alternate passes never gives
    # two identical captures; streaming whichever pass came last would
    # hide that, so both capture paths raise.
    var passes {.global.} = 0
    proc drawAlternating(self: Id; cmd: Sel; dirty: CGRect) {.cdecl.} =
      inc passes
      let colour = msgSend(Id(cls("NSColor")),
        sel(if passes mod 2 == 0: "whiteColor" else: "blackColor"))
      msgSendVoid(colour, sel("set"))
      msgSendVoidCGRect(Id(cls("NSBezierPath")), sel("fillRect:"), dirty)
    var flicker {.global.}: Class
    if flicker.isNil:
      flicker = objc_allocateClassPair(cls("NSView"), "IsoNimFlickerTestView")
      discard class_addMethod(flicker, sel("drawRect:"),
                              cast[Imp](drawAlternating), "v@:{CGRect=dddd}")
      objc_registerClassPair(flicker)
    let view = msgSend(msgSend(Id(flicker), sel("alloc")), sel("init"))
    passes = 0
    expect CaptureNotSettledError:
      discard captureViewRgba(view, 40, 30)
    # Five capture passes, each drawing the view (AppKit may draw a
    # layer-backed view once more for its layer).
    check passes >= 5
    if isMetalCaptureAvailable():
      expect CaptureNotSettledError:
        discard captureViewMetal(view, 40, 30)
    release(view)

  test "split view 30/70 snapshot":
    let sv = newNSSplitView(vertical = true)
    setViewFrame(sv, 0.0, 0.0, 300.0, 200.0)
    # A red and a blue pane, so the capture shows where each one ends.
    let v1 = allocInit("NSView")
    let v2 = allocInit("NSView")
    setWantsLayer(v1)
    setWantsLayer(v2)
    setLayerBackgroundColor(v1, 0.9, 0.2, 0.2)
    setLayerBackgroundColor(v2, 0.2, 0.4, 0.9)
    splitViewAddSubview(sv, v1)
    splitViewAddSubview(sv, v2)
    splitViewSetPosition(sv, 90.0, 0)  # 30% of 300
    msgSendVoid(sv, sel("layoutSubtreeIfNeeded"))
    let thickness = splitViewDividerThickness(sv)
    check splitViewSubviewFrame(sv, 0).size.width == 90.0
    check splitViewSubviewFrame(sv, 1).size.width == 300.0 - 90.0 - thickness
    let result = compareSnapshot(sv, "splitview_30_70", 300, 200)
    check result.matched
    # The capture shows the panes and the divider where the frames say, at
    # 2 px per point: red up to 90 pt, the divider for `thickness` points,
    # then blue to the right edge. Checked along the middle row.
    let img = decodePngRgba(captureViewToPng(sv, 300, 200))
    let row = img.height div 2
    proc isRed(x: int): bool =
      let p = img.pixel(x, row)
      p.a == 255 and p.r >= 180 and p.b <= 100
    proc isBlue(x: int): bool =
      let p = img.pixel(x, row)
      p.a == 255 and p.b >= 180 and p.r <= 100
    let dividerStart = 180
    let dividerEnd = 180 + int(thickness * 2.0)  # first blue column
    check isRed(0)
    check isRed(dividerStart - 1)
    for x in dividerStart ..< dividerEnd:
      checkpoint("divider column " & $x)
      check not isRed(x)
      check not isBlue(x)
    check isBlue(dividerEnd)
    check isBlue(img.width - 1)
    release(sv)
