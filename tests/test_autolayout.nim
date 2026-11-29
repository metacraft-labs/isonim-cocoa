## Tests for Auto Layout integration (M3).

import unittest
import std/[times]
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/autolayout
import isonim_cocoa/renderer
import isonim_cocoa/testing/snapshots

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

proc approxEq(a, b: cdouble; tolerance: cdouble = 1.0): bool =
  ## Check if two doubles are approximately equal within tolerance.
  abs(a - b) <= tolerance

proc checkFrame(view: Id; x, y, width, height: cdouble) =
  ## `view`'s frame is exactly (x, y, width, height), in its superview's
  ## coordinates (origin at the bottom left).
  let f = frame(view)
  check f.origin.x == x
  check f.origin.y == y
  check f.size.width == width
  check f.size.height == height

proc newContainerView(width, height: cdouble): Id =
  ## Create a root container with a fixed frame for layout testing.
  let view = allocInit("NSView")
  setWantsLayer(view)
  setFrame(view, 0, 0, width, height)
  view

proc newStackContainer(width, height: cdouble; horizontal: bool = false): Id =
  ## Create an NSStackView root container with a fixed frame.
  let stack = newNSStackView(if horizontal: 0 else: 1)
  setWantsLayer(stack)
  setFrame(stack, 0, 0, width, height)
  stack

# ===========================================================================
# Test suites
# ===========================================================================

suite "Auto Layout - Constraint Creation":
  setup:
    resetTree()

  test "width constraint created with correct constant":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "width", "100px")

    let c = getConstraint(Id(view), "width")
    check not c.isNil
    check approxEq(constraintConstant(c), 100.0)

  test "height constraint created with correct constant":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "height", "50px")

    let c = getConstraint(Id(view), "height")
    check not c.isNil
    check approxEq(constraintConstant(c), 50.0)

  test "constraint is active after creation":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "width", "100px")

    let c = getConstraint(Id(view), "width")
    check isActive(c)

suite "Auto Layout - Constraint-Driven Frames":
  setup:
    resetTree()

  test "child with width and height constraints":
    let parent = newContainerView(300, 200)
    let child = allocInit("NSView")
    setWantsLayer(child)
    disableAutoresizingMask(child)
    addSubview(parent, child)

    let wc = constraintEqualToConstant(widthAnchor(child), 100.0)
    setActive(wc, true)
    let hc = constraintEqualToConstant(heightAnchor(child), 50.0)
    setActive(hc, true)

    layoutSubtreeIfNeeded(parent)

    let f = frame(child)
    check approxEq(f.size.width, 100.0)
    check approxEq(f.size.height, 50.0)

  test "child via renderer setStyle":
    let parent = newContainerView(300, 200)
    let r = CocoaRenderer()
    let child = r.createElement("div")
    disableAutoresizingMask(Id(child))
    addSubview(parent, Id(child))

    r.setStyle(child, "width", "120px")
    r.setStyle(child, "height", "80px")

    layoutSubtreeIfNeeded(parent)

    let f = frame(Id(child))
    check approxEq(f.size.width, 120.0)
    check approxEq(f.size.height, 80.0)

suite "Auto Layout - Flex Layout":
  setup:
    resetTree()

  test "three children in row with gap":
    let stack = newStackContainer(330, 100, horizontal = true)
    setSpacing(stack, 10.0)
    setDistribution(stack, 0)  # fill

    var children: array[3, Id]
    for i in 0..2:
      children[i] = allocInit("NSView")
      setWantsLayer(children[i])
      disableAutoresizingMask(children[i])
      addArrangedSubview(stack, children[i])

    # Equal-width constraints (simulates flex: 1 for each child)
    for i in 1..2:
      let c = constraintEqualToAnchor(widthAnchor(children[i]), widthAnchor(children[0]))
      setActive(c, true)

    layoutSubtreeIfNeeded(stack)

    # 330px - 2*10px gap = 310px / 3 ~= 103.3px each
    let expectedWidth = (330.0 - 20.0) / 3.0
    for i in 0..2:
      let f = frame(children[i])
      check approxEq(f.size.width, expectedWidth, 2.0)

  test "flex children get roughly equal widths":
    let stack = newStackContainer(300, 100, horizontal = true)
    setDistribution(stack, 0)  # fill
    setSpacing(stack, 0.0)

    var children: array[3, Id]
    for i in 0..2:
      children[i] = allocInit("NSView")
      setWantsLayer(children[i])
      disableAutoresizingMask(children[i])
      addArrangedSubview(stack, children[i])

    # Equal-width constraints (simulates flex: 1 for each child)
    for i in 1..2:
      let c = constraintEqualToAnchor(widthAnchor(children[i]), widthAnchor(children[0]))
      setActive(c, true)

    layoutSubtreeIfNeeded(stack)

    for i in 0..2:
      let f = frame(children[i])
      check approxEq(f.size.width, 100.0, 2.0)

suite "Auto Layout - Padding":
  setup:
    resetTree()

  test "stack view with padding offsets child":
    let stack = newStackContainer(200, 200, horizontal = false)
    setEdgeInsets(stack, 20, 20, 20, 20)
    setDistribution(stack, 0)  # fill

    let child = allocInit("NSView")
    setWantsLayer(child)
    disableAutoresizingMask(child)
    addArrangedSubview(stack, child)

    layoutSubtreeIfNeeded(stack)

    let f = frame(child)
    # Child should be inset by padding
    check approxEq(f.origin.x, 20.0, 2.0)
    # Width should be parent width - left padding - right padding
    check approxEq(f.size.width, 160.0, 2.0)

suite "Auto Layout - Alignment":
  setup:
    resetTree()

  test "NSStackView center alignment":
    let stack = newStackContainer(300, 200, horizontal = false)
    setAlignment(stack, 9)  # NSLayoutFormatAlignAllCenterX

    let child = allocInit("NSView")
    setWantsLayer(child)
    disableAutoresizingMask(child)
    let wc = constraintEqualToConstant(widthAnchor(child), 100.0)
    setActive(wc, true)
    let hc = constraintEqualToConstant(heightAnchor(child), 50.0)
    setActive(hc, true)
    addArrangedSubview(stack, child)

    layoutSubtreeIfNeeded(stack)

    let f = frame(child)
    # With center alignment, child should be centered: (300-100)/2 = 100
    check approxEq(f.origin.x, 100.0, 2.0)
    check approxEq(f.size.width, 100.0, 2.0)

# ---------------------------------------------------------------------------
# justify-content and align-items on a list (an NSStackView)
# ---------------------------------------------------------------------------
# The expected AppKit values are the ones `NSStackView.h` and
# `NSLayoutConstraint.h` declare (macOS SDK):
#   NSStackViewDistribution: gravityAreas = -1, fill = 0, fillEqually = 1,
#     fillProportionally = 2, equalSpacing = 3, equalCentering = 4
#   NSLayoutAttribute: top = 3, bottom = 4, leading = 5, trailing = 6,
#     centerX = 9, centerY = 10
#   NSStackViewGravity: leading/top = 1, center = 2, trailing/bottom = 3
# A stack view is not flipped: y grows upwards, so in a vertical stack the
# first child has the largest y.

proc stackDistribution(stack: CocoaElement): int =
  int(msgSendInt(Id(stack), sel("distribution")))

proc stackAlignment(stack: CocoaElement): int =
  int(msgSendInt(Id(stack), sel("alignment")))

proc stackOrientation(stack: CocoaElement): int =
  ## NSUserInterfaceLayoutOrientation: 0 = horizontal, 1 = vertical.
  int(msgSendInt(Id(stack), sel("orientation")))

proc viewsInGravity(stack: CocoaElement; gravity: int): int =
  int(msgSendInt(msgSend(Id(stack), sel("viewsInGravity:"), clong(gravity)),
                 sel("count")))

proc sizedList(r: CocoaRenderer; styles: openArray[(string, string)];
               w, h: string; n = 2; stylesFirst = true;
               frameW = 200.0; frameH = 300.0): tuple[list: CocoaElement;
                                                       items: seq[CocoaElement]] =
  ## A `ul` of `frameW` x `frameH` pt with `n` `li` children sized `w` x `h`
  ## (either may be "" for no size style) and no gap. `styles` are set on
  ## the list before the children are attached, or after with
  ## `stylesFirst = false`.
  result.list = r.createElement("ul")
  setFrame(Id(result.list), 0, 0, frameW, frameH)
  r.setStyle(result.list, "gap", "0")
  if stylesFirst:
    for (p, v) in styles: r.setStyle(result.list, p, v)
  for i in 0 ..< n:
    let item = r.createElement("li")
    if w.len > 0: r.setStyle(item, "width", w)
    if h.len > 0: r.setStyle(item, "height", h)
    r.appendChild(result.list, item)
    result.items.add item
  if not stylesFirst:
    for (p, v) in styles: r.setStyle(result.list, p, v)
  layoutSubtreeIfNeeded(Id(result.list))

suite "Auto Layout - justify-content on a list":
  setup:
    resetTree()

  test "each value sets the matching NSStackViewDistribution":
    let r = CocoaRenderer()
    for (value, expected) in [("flex-start", -1), ("start", -1),
                              ("center", -1), ("flex-end", -1), ("end", -1),
                              ("space-between", 3), ("space-around", 4),
                              ("space-evenly", 4)]:
      let list = r.createElement("ul")
      r.setStyle(list, "justify-content", value)
      checkpoint value
      check stackDistribution(list) == expected

  for stylesFirst in [true, false]:
    let order = if stylesFirst: " (style set before the children)"
                else: " (style set after the children)"

    test "flex-start packs the children at the top" & order:
      let r = CocoaRenderer()
      let (list, items) = r.sizedList({"justify-content": "flex-start"},
                                      "", "30", stylesFirst = stylesFirst)
      check frame(Id(items[0])).origin.y == 270.0
      check frame(Id(items[1])).origin.y == 240.0
      check viewsInGravity(list, 1) == 2

    test "center packs the children in the middle" & order:
      let r = CocoaRenderer()
      let (list, items) = r.sizedList({"justify-content": "center"},
                                      "", "30", stylesFirst = stylesFirst)
      # 60 pt of children in 300 pt: 120 pt free above and below.
      check frame(Id(items[0])).origin.y == 150.0
      check frame(Id(items[1])).origin.y == 120.0
      check viewsInGravity(list, 2) == 2
      check viewsInGravity(list, 1) == 0

    test "flex-end packs the children at the bottom" & order:
      let r = CocoaRenderer()
      let (list, items) = r.sizedList({"justify-content": "flex-end"},
                                      "", "30", stylesFirst = stylesFirst)
      check frame(Id(items[0])).origin.y == 30.0
      check frame(Id(items[1])).origin.y == 0.0
      check viewsInGravity(list, 3) == 2

    test "space-between puts the free space between the children" & order:
      let r = CocoaRenderer()
      let (_, items) = r.sizedList({"justify-content": "space-between"},
                                   "", "30", n = 3, stylesFirst = stylesFirst)
      check frame(Id(items[0])).origin.y == 270.0
      check frame(Id(items[1])).origin.y == 135.0
      check frame(Id(items[2])).origin.y == 0.0
      for item in items:
        check frame(Id(item)).size.height == 30.0

  test "children added to a centred list join the centre":
    let r = CocoaRenderer()
    let (list, items) = r.sizedList({"justify-content": "center"}, "", "30")
    let first = r.createElement("li")
    r.setStyle(first, "height", "30")
    r.insertBefore(list, first, items[0])
    layoutSubtreeIfNeeded(Id(list))
    # 90 pt of children: 105 pt free above and below, so the first one
    # spans y 165..195.
    check frame(Id(first)).origin.y == 165.0
    check frame(Id(items[0])).origin.y == 135.0
    check frame(Id(items[1])).origin.y == 105.0
    r.removeChild(list, items[1])
    layoutSubtreeIfNeeded(Id(list))
    # 60 pt left: 120 pt free above and below.
    check frame(Id(first)).origin.y == 150.0
    check frame(Id(items[0])).origin.y == 120.0

  test "a row packs its children horizontally the same way":
    let r = CocoaRenderer()
    let (_, items) = r.sizedList({"flex-direction": "row",
                                  "justify-content": "flex-end"}, "50", "")
    check frame(Id(items[0])).origin.x == 100.0
    check frame(Id(items[1])).origin.x == 150.0

suite "Auto Layout - align-items on a list":
  setup:
    resetTree()

  test "a column aligns its children horizontally":
    let r = CocoaRenderer()
    for (value, attr, x) in [("flex-start", 5, 0.0), ("start", 5, 0.0),
                             ("center", 9, 75.0), ("flex-end", 6, 150.0),
                             ("end", 6, 150.0)]:
      let (list, items) = r.sizedList({"align-items": value}, "50", "30")
      checkpoint value
      check stackOrientation(list) == 1
      check stackAlignment(list) == attr
      check frame(Id(items[0])).origin.x == x
      check frame(Id(items[1])).origin.x == x

  test "a row aligns its children vertically and stays a row":
    let r = CocoaRenderer()
    for (value, attr, y) in [("flex-start", 3, 280.0), ("center", 10, 140.0),
                             ("flex-end", 4, 0.0)]:
      let (list, items) = r.sizedList({"flex-direction": "row",
                                       "align-items": value}, "50", "20")
      checkpoint value
      check stackOrientation(list) == 0
      check stackAlignment(list) == attr
      check frame(Id(items[0])).origin.y == y
      check frame(Id(items[1])).origin.x == 50.0

  test "align-items set before flex-direction follows the new direction":
    let r = CocoaRenderer()
    for (value, attr, y) in [("flex-start", 3, 280.0), ("center", 10, 140.0),
                             ("flex-end", 4, 0.0)]:
      let (list, items) = r.sizedList({"align-items": value,
                                       "flex-direction": "row"}, "50", "20")
      checkpoint value
      check stackOrientation(list) == 0
      check stackAlignment(list) == attr
      check frame(Id(items[0])).origin.y == y
      # And back to a column.
      r.setStyle(list, "flex-direction", "column")
      layoutSubtreeIfNeeded(Id(list))
      check stackOrientation(list) == 1
      let columnAttr = (case attr
                        of 3: 5    # top -> leading
                        of 10: 9   # centerY -> centerX
                        else: 6)   # bottom -> trailing
      check stackAlignment(list) == columnAttr

  test "stretch aligns to the start instead of dropping the alignment":
    # NSStackView has no stretch alignment, and `NotAnAttribute` (0) drops
    # its alignment constraints, which the header warns can leave the
    # layout ambiguous.
    let r = CocoaRenderer()
    let (col, colItems) = r.sizedList({"align-items": "stretch"}, "50", "30")
    check stackAlignment(col) == 5
    check frame(Id(colItems[0])).origin.x == 0.0
    let (row, _) = r.sizedList({"flex-direction": "row",
                                "align-items": "stretch"}, "50", "20")
    check stackAlignment(row) == 3
    check stackOrientation(row) == 0

suite "Auto Layout - Constraint Update":
  setup:
    resetTree()

  test "changing width updates constraint and frame":
    let parent = newContainerView(300, 200)
    let r = CocoaRenderer()
    let child = r.createElement("div")
    disableAutoresizingMask(Id(child))
    addSubview(parent, Id(child))

    r.setStyle(child, "width", "100px")
    r.setStyle(child, "height", "50px")
    layoutSubtreeIfNeeded(parent)

    let f1 = frame(Id(child))
    check approxEq(f1.size.width, 100.0)

    # Update width
    r.setStyle(child, "width", "200px")
    layoutSubtreeIfNeeded(parent)

    let f2 = frame(Id(child))
    check approxEq(f2.size.width, 200.0)

  test "constraint constant is updated":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "width", "100px")

    let c1 = getConstraint(Id(view), "width")
    check approxEq(constraintConstant(c1), 100.0)

    r.setStyle(view, "width", "200px")

    let c2 = getConstraint(Id(view), "width")
    check approxEq(constraintConstant(c2), 200.0)

suite "Auto Layout - Constraint Deactivation":
  setup:
    resetTree()

  test "removing a constraint deactivates it":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "width", "100px")

    let c = getConstraint(Id(view), "width")
    check isActive(c)

    removeConstraint(Id(view), "width")
    check not isActive(c)

  test "clearConstraints deactivates all":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "width", "100px")
    r.setStyle(view, "height", "50px")

    let cw = getConstraint(Id(view), "width")
    let ch = getConstraint(Id(view), "height")
    check isActive(cw)
    check isActive(ch)

    clearConstraints(Id(view))
    check not isActive(cw)
    check not isActive(ch)

suite "Auto Layout - Performance":
  setup:
    resetTree()

  test "200 views with constraints layout quickly":
    let parent = newContainerView(1000, 5000)
    var children: seq[Id]

    for i in 0..<200:
      let child = allocInit("NSView")
      setWantsLayer(child)
      disableAutoresizingMask(child)
      addSubview(parent, child)
      let wc = constraintEqualToConstant(widthAnchor(child), 80.0)
      setActive(wc, true)
      let hc = constraintEqualToConstant(heightAnchor(child), 20.0)
      setActive(hc, true)
      children.add(child)

    let start = cpuTime()
    layoutSubtreeIfNeeded(parent)
    let elapsed = (cpuTime() - start) * 1000  # milliseconds

    check elapsed < 50.0

    # Verify at least one child got laid out
    let f = frame(children[0])
    check approxEq(f.size.width, 80.0)
    check approxEq(f.size.height, 20.0)

suite "Auto Layout - Snapshot: Flex Row":
  setup:
    resetTree()

  test "three equal-width children in a row":
    let stack = newStackContainer(300, 100, horizontal = true)
    setDistribution(stack, 1)  # fillEqually
    setSpacing(stack, 0.0)

    # Red, green and blue children, each as tall as the row: fillEqually
    # sets the widths, the height constraint the heights.
    let colours = [(0.9, 0.2, 0.2), (0.2, 0.7, 0.3), (0.2, 0.4, 0.9)]
    var children: seq[Id]
    for (red, green, blue) in colours:
      let child = allocInit("NSView")
      setWantsLayer(child)
      setLayerBackgroundColor(child, red, green, blue)
      disableAutoresizingMask(child)
      addArrangedSubview(stack, child)
      setActive(constraintEqualToAnchor(heightAnchor(child),
                                        heightAnchor(stack)), true)
      children.add(child)

    layoutSubtreeIfNeeded(stack)

    checkFrame(children[0], 0, 0, 100, 100)
    checkFrame(children[1], 100, 0, 100, 100)
    checkFrame(children[2], 200, 0, 100, 100)

    let snap = compareSnapshot(stack, "autolayout_flex_row",
                                width = 300, height = 100,
                                tolerance = 0.05)
    check snap.matched

suite "Auto Layout - Snapshot: Nested Layout":
  setup:
    resetTree()

  test "header + sidebar + content layout":
    # Outer vertical stack: header on top, body below
    let outer = newStackContainer(400, 300, horizontal = false)
    setDistribution(outer, 0)  # fill
    setSpacing(outer, 0.0)

    # Header: fixed height, as wide as the outer stack
    let header = allocInit("NSView")
    setWantsLayer(header)
    setLayerBackgroundColor(header, 0.15, 0.2, 0.45)
    disableAutoresizingMask(header)
    let hc = constraintEqualToConstant(heightAnchor(header), 50.0)
    setActive(hc, true)
    addArrangedSubview(outer, header)
    setActive(constraintEqualToAnchor(widthAnchor(header),
                                      widthAnchor(outer)), true)

    # Body: horizontal stack with sidebar + content, as wide as the outer
    # stack; the fill distribution gives it the height the header leaves.
    let body = newStackContainer(400, 250, horizontal = true)
    disableAutoresizingMask(Id(body))
    setDistribution(body, 0)  # fill
    setSpacing(body, 0.0)

    # Sidebar: fixed width, as tall as the body
    let sidebar = allocInit("NSView")
    setWantsLayer(sidebar)
    setLayerBackgroundColor(sidebar, 0.75, 0.78, 0.82)
    disableAutoresizingMask(sidebar)
    let swc = constraintEqualToConstant(widthAnchor(sidebar), 100.0)
    setActive(swc, true)
    addArrangedSubview(body, sidebar)
    setActive(constraintEqualToAnchor(heightAnchor(sidebar),
                                      heightAnchor(body)), true)

    # Content: fills remaining space
    let content = allocInit("NSView")
    setWantsLayer(content)
    setLayerBackgroundColor(content, 0.98, 0.95, 0.85)
    disableAutoresizingMask(content)
    addArrangedSubview(body, content)
    setActive(constraintEqualToAnchor(heightAnchor(content),
                                      heightAnchor(body)), true)

    addArrangedSubview(outer, Id(body))
    setActive(constraintEqualToAnchor(widthAnchor(body),
                                      widthAnchor(outer)), true)

    layoutSubtreeIfNeeded(outer)

    # Frames in each superview's coordinates (origin at the bottom left).
    checkFrame(header, 0, 250, 400, 50)
    checkFrame(body, 0, 0, 400, 250)
    checkFrame(sidebar, 0, 0, 100, 250)
    checkFrame(content, 100, 0, 300, 250)

    let snap = compareSnapshot(outer, "autolayout_nested_layout",
                                width = 400, height = 300,
                                tolerance = 0.05)
    check snap.matched
