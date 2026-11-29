## Tests for CocoaRenderer — RendererBackend implementation (M2).

import unittest
import std/[strutils, hashes]
import isonim/core/[owner, signals]
import isonim/dsl/components
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/autolayout
import isonim_cocoa/appkit/navigation
import isonim_cocoa/renderer

proc hash(e: CocoaElement): Hash =
  ## `forEachKeyed` keys its reconcile table by node.
  hashes.hash(cast[pointer](e))

suite "CocoaRenderer - Element Creation":
  setup:
    resetTree()

  test "createElement returns non-nil":
    let r = CocoaRenderer()
    let node = r.createElement("div")
    check not Id(node).isNil

  test "createElement maps div to NSView":
    let r = CocoaRenderer()
    let node = r.createElement("div")
    let c = object_getClass(Id(node))
    check $class_getName(c) == "NSView"

  test "createElement maps button to NSButton":
    let r = CocoaRenderer()
    let node = r.createElement("button")
    let className = $class_getName(object_getClass(Id(node)))
    check className.contains("Button")

  test "createElement maps input to NSTextField":
    let r = CocoaRenderer()
    let node = r.createElement("input")
    let className = $class_getName(object_getClass(Id(node)))
    check className.contains("TextField")

  test "createElement maps span to NSTextField":
    let r = CocoaRenderer()
    let node = r.createElement("span")
    let className = $class_getName(object_getClass(Id(node)))
    check className.contains("TextField")

  test "createElement maps ul to NSStackView":
    let r = CocoaRenderer()
    let node = r.createElement("ul")
    let className = $class_getName(object_getClass(Id(node)))
    check className.contains("StackView")

  test "createTextNode returns label with text":
    let r = CocoaRenderer()
    let node = r.createTextNode("hello")
    check r.textContent(node) == "hello"

suite "CocoaRenderer - Tree Operations":
  setup:
    resetTree()

  test "appendChild":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let child = r.createElement("span")
    r.appendChild(parent, child)
    check r.childCount(parent) == 1

  test "appendChild multiple":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c2 = r.createElement("p")
    let c3 = r.createElement("button")
    r.appendChild(parent, c1)
    r.appendChild(parent, c2)
    r.appendChild(parent, c3)
    check r.childCount(parent) == 3

  test "removeChild":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let child = r.createElement("span")
    r.appendChild(parent, child)
    check r.childCount(parent) == 1
    r.removeChild(parent, child)
    check r.childCount(parent) == 0

  test "firstChild":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c2 = r.createElement("p")
    r.appendChild(parent, c1)
    r.appendChild(parent, c2)
    check pointer(r.firstChild(parent)) == pointer(c1)

  test "nextSibling":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c2 = r.createElement("p")
    r.appendChild(parent, c1)
    r.appendChild(parent, c2)
    check pointer(r.nextSibling(c1)) == pointer(c2)
    check Id(r.nextSibling(c2)).isNil

  test "parentNode":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let child = r.createElement("span")
    r.appendChild(parent, child)
    check pointer(r.parentNode(child)) == pointer(parent)

  test "insertBefore":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c3 = r.createElement("p")
    r.appendChild(parent, c1)
    r.appendChild(parent, c3)

    let c2 = r.createElement("label")
    r.insertBefore(parent, c2, c3)

    check r.childCount(parent) == 3
    check pointer(r.firstChild(parent)) == pointer(c1)
    check pointer(r.nextSibling(c1)) == pointer(c2)
    check pointer(r.nextSibling(c2)) == pointer(c3)

  # AppKit draws sibling views in `subviews` order (later ones on top), and
  # NSSplitView lays its panes out in that order, so the view hierarchy must
  # agree with the renderer's logical order, not only the renderer's own
  # bookkeeping above.
  test "insertBefore puts the view before its reference in AppKit's subviews":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c3 = r.createElement("p")
    r.appendChild(parent, c1)
    r.appendChild(parent, c3)
    let c2 = r.createElement("label")
    r.insertBefore(parent, c2, c3)
    check subviewCount(Id(parent)) == 3
    check pointer(subviewAtIndex(Id(parent), 0)) == pointer(c1)
    check pointer(subviewAtIndex(Id(parent), 1)) == pointer(c2)
    check pointer(subviewAtIndex(Id(parent), 2)) == pointer(c3)
    # Before the first child too.
    let c0 = r.createElement("span")
    r.insertBefore(parent, c0, c1)
    check subviewCount(Id(parent)) == 4
    check pointer(subviewAtIndex(Id(parent), 0)) == pointer(c0)
    check pointer(subviewAtIndex(Id(parent), 1)) == pointer(c1)

  test "insertBefore orders the panes of a split view":
    let r = CocoaRenderer()
    let split = r.createElement("split-view")
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    let middle = r.createElement("div")
    r.insertBefore(split, middle, right)
    check subviewCount(Id(split)) == 3
    check pointer(subviewAtIndex(Id(split), 0)) == pointer(left)
    check pointer(subviewAtIndex(Id(split), 1)) == pointer(middle)
    check pointer(subviewAtIndex(Id(split), 2)) == pointer(right)

  test "insertBefore moves a view that is already a child to its new place":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.removeChild(parent, b)
    r.insertBefore(parent, b, a)
    check r.childCount(parent) == 2
    check subviewCount(Id(parent)) == 2
    check pointer(subviewAtIndex(Id(parent), 0)) == pointer(b)
    check pointer(subviewAtIndex(Id(parent), 1)) == pointer(a)

# `appendChild` and `insertBefore` given a node that is already attached
# *move* it, as in the DOM ("insert" first removes the node from its old
# parent: https://dom.spec.whatwg.org/#concept-node-insert). isonim's keyed
# reconciler relies on this to reorder list rows, so the renderer's logical
# children, each child's parent link and AppKit's `subviews` must all agree
# after a move: no duplicate entry in the new parent, no stale entry left in
# the old one.

proc logicalOrder(r: CocoaRenderer; parent: CocoaElement): seq[pointer] =
  ## The children of `parent` as the renderer's own tree walk sees them.
  for i in 0 ..< r.childCount(parent):
    result.add pointer(r.nthChild(parent, i))

proc siblingWalk(r: CocoaRenderer; parent: CocoaElement): seq[pointer] =
  ## The same children, reached through firstChild/nextSibling. The walk
  ## is bounded: a node listed twice in its parent makes nextSibling cycle,
  ## and an unbounded walk would hang instead of failing the check.
  var c = r.firstChild(parent)
  while not Id(c).isNil and result.len <= r.childCount(parent):
    result.add pointer(c)
    c = r.nextSibling(c)

proc appKitOrder(parent: CocoaElement): seq[pointer] =
  ## The children of `parent` in AppKit's `subviews` order.
  for i in 0 ..< subviewCount(Id(parent)):
    result.add pointer(subviewAtIndex(Id(parent), i))

proc ptrs(elems: varargs[CocoaElement]): seq[pointer] =
  for e in elems: result.add pointer(e)

suite "CocoaRenderer - Moving Attached Children":
  setup:
    resetTree()

  test "insertBefore an earlier sibling moves the child within its parent":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    let c = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.appendChild(parent, c)
    r.insertBefore(parent, c, a)
    check r.childCount(parent) == 3
    check r.logicalOrder(parent) == ptrs(c, a, b)
    check r.siblingWalk(parent) == ptrs(c, a, b)
    check appKitOrder(parent) == ptrs(c, a, b)
    check pointer(r.parentNode(c)) == pointer(parent)

  test "insertBefore a later sibling moves the child within its parent":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    let c = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.appendChild(parent, c)
    r.insertBefore(parent, a, c)
    check r.logicalOrder(parent) == ptrs(b, a, c)
    check r.siblingWalk(parent) == ptrs(b, a, c)
    check appKitOrder(parent) == ptrs(b, a, c)

  test "insertBefore a child before itself leaves the order unchanged":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.insertBefore(parent, a, a)
    check r.logicalOrder(parent) == ptrs(a, b)
    check appKitOrder(parent) == ptrs(a, b)

  test "appendChild of an existing child moves it to the end":
    let r = CocoaRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    let c = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.appendChild(parent, c)
    r.appendChild(parent, a)
    check r.childCount(parent) == 3
    check r.logicalOrder(parent) == ptrs(b, c, a)
    check r.siblingWalk(parent) == ptrs(b, c, a)
    check appKitOrder(parent) == ptrs(b, c, a)

  test "appendChild moves a child from another parent":
    let r = CocoaRenderer()
    let oldParent = r.createElement("div")
    let newParent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    let x = r.createElement("span")
    r.appendChild(oldParent, a)
    r.appendChild(oldParent, b)
    r.appendChild(newParent, x)
    r.appendChild(newParent, a)
    check r.logicalOrder(oldParent) == ptrs(b)
    check r.siblingWalk(oldParent) == ptrs(b)
    check appKitOrder(oldParent) == ptrs(b)
    check r.logicalOrder(newParent) == ptrs(x, a)
    check appKitOrder(newParent) == ptrs(x, a)
    check pointer(r.parentNode(a)) == pointer(newParent)

  test "insertBefore moves a child from another parent to the right index":
    let r = CocoaRenderer()
    let oldParent = r.createElement("div")
    let newParent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    let x = r.createElement("span")
    let y = r.createElement("span")
    r.appendChild(oldParent, a)
    r.appendChild(oldParent, b)
    r.appendChild(newParent, x)
    r.appendChild(newParent, y)
    r.insertBefore(newParent, a, y)
    check r.childCount(oldParent) == 1
    check r.logicalOrder(oldParent) == ptrs(b)
    check r.siblingWalk(oldParent) == ptrs(b)
    check appKitOrder(oldParent) == ptrs(b)
    check r.childCount(newParent) == 3
    check r.logicalOrder(newParent) == ptrs(x, a, y)
    check r.siblingWalk(newParent) == ptrs(x, a, y)
    check appKitOrder(newParent) == ptrs(x, a, y)
    check pointer(r.parentNode(a)) == pointer(newParent)
    # Removing it from its new parent must not disturb the old one.
    r.removeChild(newParent, a)
    check r.logicalOrder(newParent) == ptrs(x, y)
    check appKitOrder(newParent) == ptrs(x, y)
    check r.logicalOrder(oldParent) == ptrs(b)

  test "insertBefore reorders the panes of a split view":
    let r = CocoaRenderer()
    let split = r.createElement("split-view")
    let left = r.createElement("div")
    let middle = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, middle)
    r.appendChild(split, right)
    r.insertBefore(split, right, left)
    check r.logicalOrder(split) == ptrs(right, left, middle)
    check appKitOrder(split) == ptrs(right, left, middle)

proc arrangedOrder(stack: CocoaElement): seq[pointer] =
  ## The children of `stack` in its `arrangedSubviews` order.
  for i in 0 ..< arrangedSubviewCount(Id(stack)):
    result.add pointer(arrangedSubviewAt(Id(stack), i))

proc listOf(r: CocoaRenderer; n: int): tuple[list: CocoaElement;
                                             items: seq[CocoaElement]] =
  ## A `ul` with `n` `li` children, each 30 px tall through a `height`
  ## style (an Auto Layout constraint, which a native list honours).
  result.list = r.createElement("ul")
  for i in 0 ..< n:
    let item = r.createElement("li")
    r.setStyle(item, "height", "30")
    r.appendChild(result.list, item)
    result.items.add item

suite "CocoaRenderer - List Children, Native Layout":
  # A list (`ul` / `ol`, an NSStackView) arranges its children when no one
  # else lays them out: they are arranged subviews, in logical order, and
  # the stack's layout pass gives each its own place.
  setup:
    resetTree()

  test "appendChild arranges the children in order":
    let r = CocoaRenderer()
    let list = r.createElement("ul")
    let a = r.createElement("li")
    let b = r.createElement("li")
    let c = r.createElement("li")
    r.appendChild(list, a)
    r.appendChild(list, b)
    r.appendChild(list, c)
    check arrangedOrder(list) == ptrs(a, b, c)
    check appKitOrder(list) == ptrs(a, b, c)

  test "insertBefore arranges the child at the reference's index":
    let r = CocoaRenderer()
    let list = r.createElement("ol")
    let a = r.createElement("li")
    let b = r.createElement("li")
    let front = r.createElement("li")
    let middle = r.createElement("li")
    let last = r.createElement("li")
    r.appendChild(list, a)
    r.appendChild(list, b)
    r.insertBefore(list, middle, b)
    r.insertBefore(list, front, a)
    r.insertBefore(list, last, CocoaElement(Id(nil)))
    check r.logicalOrder(list) == ptrs(front, a, middle, b, last)
    check arrangedOrder(list) == ptrs(front, a, middle, b, last)
    check appKitOrder(list) == ptrs(front, a, middle, b, last)

  test "moving a child within the list re-arranges it":
    let r = CocoaRenderer()
    let (list, items) = r.listOf(3)
    r.insertBefore(list, items[2], items[0])
    check arrangedOrder(list) == ptrs(items[2], items[0], items[1])
    r.appendChild(list, items[2])
    check arrangedOrder(list) == ptrs(items[0], items[1], items[2])
    r.insertBefore(list, items[0], items[0])
    check arrangedOrder(list) == ptrs(items[0], items[1], items[2])
    check appKitOrder(list) == ptrs(items[0], items[1], items[2])

  test "removeChild and moving out of the list un-arrange the child":
    let r = CocoaRenderer()
    let list = r.createElement("ul")
    let a = r.createElement("li")
    let b = r.createElement("li")
    let c = r.createElement("li")
    r.appendChild(list, a)
    r.appendChild(list, b)
    r.appendChild(list, c)
    r.removeChild(list, b)
    check arrangedOrder(list) == ptrs(a, c)
    check subviewCount(Id(list)) == 2
    # The stack switched the arranged view's autoresizing translation off;
    # outside the stack it has no constraints, so it must be back on.
    check translatesAutoresizingMask(Id(b))
    let other = r.createElement("div")
    r.appendChild(other, a)
    check arrangedOrder(list) == ptrs(c)
    check translatesAutoresizingMask(Id(a))
    check appKitOrder(other) == ptrs(a)

  test "the stack lays its children out one below the other":
    let r = CocoaRenderer()
    let (list, items) = r.listOf(3)
    r.setStyle(list, "gap", "10")
    setFrame(Id(list), 0, 0, 200, 300)
    layoutSubtreeIfNeeded(Id(list))
    var ys: seq[float] = @[]
    for i, item in items:
      let f = frame(Id(item))
      checkpoint "item " & $i & ": y=" & $f.origin.y & " h=" & $f.size.height
      check float(f.size.height) == 30.0
      ys.add float(f.origin.y)
    # NSStackView is flipped or not depending on the OS release, so only
    # the spacing is asserted: consecutive children are a height plus the
    # gap apart, all in the same direction.
    let step = ys[1] - ys[0]
    check abs(step) == 40.0
    check ys[2] - ys[1] == step

suite "CocoaRenderer - List Children, External Layout":
  # A caller that sets frames itself declares its subtree externally laid
  # out; lists in it then leave their children as plain subviews, so a
  # layout pass keeps the frames the caller set.
  setup:
    resetTree()

  test "marking a subtree un-arranges its lists and keeps their children":
    let r = CocoaRenderer()
    let root = r.createElement("div")
    let (list, items) = r.listOf(3)
    r.appendChild(root, list)
    check arrangedSubviewCount(Id(list)) == 3
    r.setExternallyLaidOut(root)
    check r.isExternallyLaidOut(root)
    check r.isExternallyLaidOut(list)
    check r.isExternallyLaidOut(items[1])
    check arrangedSubviewCount(Id(list)) == 0
    check appKitOrder(list) == ptrs(items[0], items[1], items[2])
    check r.logicalOrder(list) == ptrs(items[0], items[1], items[2])

  test "hand-set frames survive a layout pass":
    let r = CocoaRenderer()
    let root = r.createElement("div")
    let list = r.createElement("ul")
    r.appendChild(root, list)
    var items: seq[CocoaElement] = @[]
    for i in 0 ..< 3:
      let item = r.createElement("li")
      r.appendChild(list, item)
      items.add item
    r.setExternallyLaidOut(root)
    setFrame(Id(root), 0, 0, 400, 300)
    setFrame(Id(list), 0, 0, 400, 300)
    for i, item in items:
      setFrame(Id(item), 4, cdouble(252 - i * 58), 392, 48)
    layoutSubtreeIfNeeded(Id(root))
    for i, item in items:
      let f = frame(Id(item))
      checkpoint "item " & $i & ": y=" & $f.origin.y & " h=" & $f.size.height
      check float(f.origin.x) == 4.0
      check float(f.origin.y) == float(252 - i * 58)
      check float(f.size.width) == 392.0
      check float(f.size.height) == 48.0

  test "children attached later inherit the mode and are not arranged":
    let r = CocoaRenderer()
    let root = r.createElement("div")
    let list = r.createElement("ul")
    r.appendChild(root, list)
    r.setExternallyLaidOut(root)
    # A row built off-tree (as a keyed list builds it), then attached.
    let row = r.createElement("li")
    let inner = r.createElement("ul")
    let cell = r.createElement("li")
    r.appendChild(inner, cell)
    r.appendChild(row, inner)
    check arrangedSubviewCount(Id(inner)) == 1
    r.appendChild(list, row)
    let early = r.createElement("li")
    r.insertBefore(list, early, row)
    check r.isExternallyLaidOut(row)
    check r.isExternallyLaidOut(cell)
    check r.isExternallyLaidOut(early)
    check arrangedSubviewCount(Id(list)) == 0
    check arrangedSubviewCount(Id(inner)) == 0
    check appKitOrder(list) == ptrs(early, row)
    setFrame(Id(row), 0, 0, 300, 48)
    layoutSubtreeIfNeeded(Id(list))
    check float(frame(Id(row)).size.height) == 48.0

  test "a sized child keeps its own constraints when un-arranged":
    let r = CocoaRenderer()
    let (list, items) = r.listOf(2)
    let plain = r.createElement("li")
    r.appendChild(list, plain)
    r.setExternallyLaidOut(list)
    # The `height` style switched the translation off on purpose.
    check not translatesAutoresizingMask(Id(items[0]))
    check translatesAutoresizingMask(Id(plain))

  test "handing the subtree back re-arranges the lists in logical order":
    let r = CocoaRenderer()
    let root = r.createElement("div")
    let (list, items) = r.listOf(3)
    r.appendChild(root, list)
    r.setExternallyLaidOut(root)
    r.insertBefore(list, items[2], items[0])
    check arrangedSubviewCount(Id(list)) == 0
    r.setExternallyLaidOut(root, false)
    check not r.isExternallyLaidOut(list)
    check arrangedOrder(list) == ptrs(items[2], items[0], items[1])

suite "CocoaRenderer - Text Content":
  setup:
    resetTree()

  test "setTextContent on text node":
    let r = CocoaRenderer()
    let node = r.createTextNode("before")
    check r.textContent(node) == "before"
    r.setTextContent(node, "after")
    check r.textContent(node) == "after"

  test "setTextContent on label element":
    let r = CocoaRenderer()
    let node = r.createElement("span")
    r.setTextContent(node, "hello")
    check r.textContent(node) == "hello"

  test "setTextContent on button":
    let r = CocoaRenderer()
    let node = r.createElement("button")
    r.setTextContent(node, "Click Me")
    check r.textContent(node) == "Click Me"

suite "CocoaRenderer - Attributes":
  setup:
    resetTree()

  test "setAttribute disabled":
    let r = CocoaRenderer()
    let btn = r.createElement("button")
    r.setAttribute(btn, "disabled", "true")
    check not msgSendBool(Id(btn), sel("isEnabled"))

  test "removeAttribute disabled":
    let r = CocoaRenderer()
    let btn = r.createElement("button")
    r.setAttribute(btn, "disabled", "true")
    r.removeAttribute(btn, "disabled")
    check msgSendBool(Id(btn), sel("isEnabled"))

  test "setAttribute hidden":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setAttribute(view, "hidden", "true")
    check isHidden(Id(view))

  test "setAttribute value on input":
    let r = CocoaRenderer()
    let input = r.createElement("input")
    r.setAttribute(input, "value", "test text")
    check r.textContent(input) == "test text"

suite "CocoaRenderer - Styles":
  setup:
    resetTree()

  test "setStyle display none hides view":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "display", "none")
    check isHidden(Id(view))

  test "setStyle display block shows view":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    setHidden(Id(view), true)
    r.setStyle(view, "display", "block")
    check not isHidden(Id(view))

  test "setStyle background-color":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    # Should not crash
    r.setStyle(view, "background-color", "#FF0000")

  test "setStyle font-size":
    let r = CocoaRenderer()
    let label = r.createElement("span")
    r.setStyle(label, "font-size", "18px")
    # Should not crash

  test "setStyle border-radius":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "border-radius", "8px")
    # Should not crash

  test "setStyle opacity":
    let r = CocoaRenderer()
    let view = r.createElement("div")
    r.setStyle(view, "opacity", "0.5")
    # Should not crash

suite "CocoaRenderer - Events":
  setup:
    resetTree()

  test "addEventListener and fireEvent":
    let r = CocoaRenderer()
    let btn = r.createElement("button")
    var clicked = false
    r.addEventListener(btn, "click", proc() = clicked = true)
    check not clicked
    r.fireEvent(btn, "click")
    check clicked

  test "multiple event listeners":
    let r = CocoaRenderer()
    let btn = r.createElement("button")
    var count = 0
    r.addEventListener(btn, "click", proc() = inc count)
    r.fireEvent(btn, "click")
    r.fireEvent(btn, "click")
    check count == 2

  test "click on non-button view":
    let r = CocoaRenderer()
    let container = r.createElement("div")
    var clicked = false
    r.addEventListener(container, "click", proc() = clicked = true)
    r.fireEvent(container, "click")
    check clicked

suite "CocoaRenderer - Integration":
  setup:
    resetTree()

  test "build a counter UI":
    let r = CocoaRenderer()
    let container = r.createElement("div")
    let label = r.createTextNode("Count: 0")
    let incBtn = r.createElement("button")
    r.setTextContent(incBtn, "+")

    r.appendChild(container, label)
    r.appendChild(container, incBtn)

    check r.childCount(container) == 2
    check r.textContent(label) == "Count: 0"
    check r.textContent(incBtn) == "+"

    var count = 0
    r.addEventListener(incBtn, "click", proc() =
      inc count
      r.setTextContent(label, "Count: " & $count)
    )

    r.fireEvent(incBtn, "click")
    check r.textContent(label) == "Count: 1"

    r.fireEvent(incBtn, "click")
    r.fireEvent(incBtn, "click")
    check r.textContent(label) == "Count: 3"

  test "build a task list":
    let r = CocoaRenderer()
    let list = r.createElement("ul")

    for i in 1..3:
      let item = r.createElement("li")
      let text = r.createTextNode("Task " & $i)
      r.appendChild(item, text)
      r.appendChild(list, item)

    check r.childCount(list) == 3

    # Remove middle task
    let middle = r.nextSibling(r.firstChild(list))
    r.removeChild(list, middle)
    check r.childCount(list) == 2

# ===========================================================================
# <select> options and the NSPopUpButton menu
# ===========================================================================
# A `select` is an NSPopUpButton. Its `option` children are not subviews:
# each is shown as an item of the button's menu. The HTML list of options
# is the select's `option` children in tree order
# (https://html.spec.whatwg.org/multipage/form-elements.html#concept-select-option-list),
# so after every tree operation the menu must hold exactly one item per
# option child, in that order, titled by the option's label and carrying
# its value. The checks read AppKit's own `itemTitles` and each item's
# `representedObject`, not the renderer's bookkeeping.
#
# Selection follows the DOM's selectedness rules for a single-choice
# select (https://html.spec.whatwg.org/multipage/form-elements.html#selectedness-setting-algorithm):
# removing the selected option selects the first remaining one, an option
# keeps its selectedness when it is moved, and an inserted option that is
# selected becomes the select's only selected option.

proc menuTitles(select: CocoaElement): seq[string] =
  ## AppKit's `-[NSPopUpButton itemTitles]`, in menu order.
  let titles = msgSend(Id(select), sel("itemTitles"))
  for i in 0 ..< int(msgSendInt(titles, sel("count"))):
    result.add toNimString(msgSend(titles, sel("objectAtIndex:"), clong(i)))

proc menuValues(select: CocoaElement): seq[string] =
  ## The `representedObject` of each menu item, in menu order.
  let n = int(msgSendInt(Id(select), sel("numberOfItems")))
  for i in 0 ..< n:
    let item = msgSend(Id(select), sel("itemAtIndex:"), clong(i))
    result.add toNimString(msgSend(item, sel("representedObject")))

proc selectedTitle(select: CocoaElement): string =
  ## AppKit's `titleOfSelectedItem` ("" when nothing is selected).
  toNimString(msgSend(Id(select), sel("titleOfSelectedItem")))

proc selectedIndex(select: CocoaElement): int =
  int(msgSendInt(Id(select), sel("indexOfSelectedItem")))

proc newOption(r: CocoaRenderer; text: string; value = ""): CocoaElement =
  ## An `option` whose label is a text node child, as the DSL builds it,
  ## with a `value` attribute when `value` is given.
  result = r.createElement("option")
  if value.len > 0:
    r.setAttribute(result, "value", value)
  r.appendChild(result, r.createTextNode(text))

proc selectWith(r: CocoaRenderer;
                texts: varargs[string]): tuple[select: CocoaElement;
                                                options: seq[CocoaElement]] =
  result.select = r.createElement("select")
  for t in texts:
    let o = r.newOption(t, t.toLowerAscii)
    r.appendChild(result.select, o)
    result.options.add o

suite "CocoaRenderer - Select Options":
  setup:
    resetTree()

  test "appendChild adds one item per option, titled by its text, carrying its value":
    let r = CocoaRenderer()
    let (s, _) = r.selectWith("Apple", "Banana", "Cherry")
    check menuTitles(s) == @["Apple", "Banana", "Cherry"]
    check menuValues(s) == @["apple", "banana", "cherry"]
    # A single-choice select with no selected option selects the first.
    check selectedIndex(s) == 0

  test "options with the same text each keep their own item":
    # `-[NSPopUpButton addItemWithTitle:]` removes an existing item with
    # the same title; two options must still be two items.
    let r = CocoaRenderer()
    let (s, _) = r.selectWith("Same", "Same", "Other")
    check menuTitles(s) == @["Same", "Same", "Other"]

  test "an option without text is titled by its value":
    let r = CocoaRenderer()
    let s = r.createElement("select")
    let o = r.createElement("option")
    r.setAttribute(o, "data-value", "Solarized")
    r.appendChild(s, o)
    check menuTitles(s) == @["Solarized"]
    check menuValues(s) == @["Solarized"]

  test "appendChild of an option already in the select moves its item to the end":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.appendChild(s, opts[0])
    check menuTitles(s) == @["Banana", "Cherry", "Apple"]
    check r.childCount(s) == 3

  test "removeChild removes the option's item":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.removeChild(s, opts[1])
    check menuTitles(s) == @["Apple", "Cherry"]
    check menuValues(s) == @["apple", "cherry"]

  test "removing an unselected option keeps the selected one selected":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.setAttribute(opts[2], "selected", "selected")
    check selectedTitle(s) == "Cherry"
    r.removeChild(s, opts[0])
    check selectedTitle(s) == "Cherry"
    check selectedIndex(s) == 1

  test "removing the selected option selects the first remaining one":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.setAttribute(opts[1], "selected", "selected")
    check selectedTitle(s) == "Banana"
    r.removeChild(s, opts[1])
    check menuTitles(s) == @["Apple", "Cherry"]
    check selectedTitle(s) == "Apple"

  test "removing every option leaves an empty menu":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana")
    for o in opts:
      r.removeChild(s, o)
    check menuTitles(s).len == 0
    check selectedIndex(s) == -1

  test "insertBefore adds the option's item at the reference's index":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Cherry")
    r.setAttribute(opts[1], "selected", "selected")
    let banana = r.newOption("Banana", "banana")
    r.insertBefore(s, banana, opts[1])
    check menuTitles(s) == @["Apple", "Banana", "Cherry"]
    check menuValues(s) == @["apple", "banana", "cherry"]
    check selectedTitle(s) == "Cherry"
    let first = r.newOption("Avocado", "avocado")
    r.insertBefore(s, first, opts[0])
    check menuTitles(s) == @["Avocado", "Apple", "Banana", "Cherry"]
    check selectedTitle(s) == "Cherry"
    # A nil reference appends.
    let last = r.newOption("Date", "date")
    r.insertBefore(s, last, CocoaElement(Id(nil)))
    check menuTitles(s) == @["Avocado", "Apple", "Banana", "Cherry", "Date"]

  test "insertBefore of an attached option moves its item and keeps it selected":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.setAttribute(opts[2], "selected", "selected")
    r.insertBefore(s, opts[2], opts[0])
    check menuTitles(s) == @["Cherry", "Apple", "Banana"]
    check selectedTitle(s) == "Cherry"
    r.insertBefore(s, opts[2], CocoaElement(Id(nil)))
    check menuTitles(s) == @["Apple", "Banana", "Cherry"]
    check selectedTitle(s) == "Cherry"
    # Before itself: the order does not change.
    r.insertBefore(s, opts[1], opts[1])
    check menuTitles(s) == @["Apple", "Banana", "Cherry"]

  test "inserting a selected option selects it":
    let r = CocoaRenderer()
    let (s, _) = r.selectWith("Apple", "Banana")
    let cherry = r.newOption("Cherry", "cherry")
    r.setAttribute(cherry, "selected", "selected")
    r.insertBefore(s, cherry, CocoaElement(Id(nil)))
    check selectedTitle(s) == "Cherry"

  test "moving an option to another select moves its item":
    let r = CocoaRenderer()
    let (a, aOpts) = r.selectWith("Apple", "Banana", "Cherry")
    let (b, bOpts) = r.selectWith("Xigua", "Yuzu")
    r.setAttribute(aOpts[1], "selected", "selected")
    r.setAttribute(bOpts[1], "selected", "selected")
    r.insertBefore(b, aOpts[1], bOpts[1])
    check menuTitles(a) == @["Apple", "Cherry"]
    check menuTitles(b) == @["Xigua", "Banana", "Yuzu"]
    check menuValues(b) == @["xigua", "banana", "yuzu"]
    # The old select lost its selected option and selects its first; the
    # moved option keeps its selectedness and becomes the new select's
    # selected option.
    check selectedTitle(a) == "Apple"
    check selectedTitle(b) == "Banana"
    check pointer(r.parentNode(aOpts[1])) == pointer(b)

  test "an option carrying selected, moved in from a non-select parent, is selected":
    # HTML: an option's selectedness becomes true when it gets the
    # `selected` attribute, wherever it is, and an option inserted into a
    # select with its selectedness true becomes the select's only selected
    # option (https://html.spec.whatwg.org/multipage/form-elements.html#concept-option-selectedness).
    let r = CocoaRenderer()
    let (s, _) = r.selectWith("Apple", "Banana")
    let holder = r.createElement("div")
    let cherry = r.newOption("Cherry", "cherry")
    r.appendChild(holder, cherry)
    r.setAttribute(cherry, "selected", "selected")
    r.appendChild(s, cherry)
    check menuTitles(s) == @["Apple", "Banana", "Cherry"]
    check selectedTitle(s) == "Cherry"
    # The same through insertBefore, with the attribute set before the
    # option was first attached.
    let (s2, opts2) = r.selectWith("Apple", "Banana")
    let date = r.newOption("Date", "date")
    r.setAttribute(date, "selected", "selected")
    r.appendChild(holder, date)
    r.insertBefore(s2, date, opts2[1])
    check menuTitles(s2) == @["Apple", "Date", "Banana"]
    check selectedTitle(s2) == "Date"

  test "an option keeps its selectedness through a non-select parent":
    let r = CocoaRenderer()
    let (a, aOpts) = r.selectWith("Apple", "Banana", "Cherry")
    let (b, _) = r.selectWith("Xigua", "Yuzu")
    let holder = r.createElement("div")
    # Selected in `a`, parked in a div, then moved to `b`: still selected.
    r.setAttribute(aOpts[1], "selected", "selected")
    r.appendChild(holder, aOpts[1])
    check selectedTitle(a) == "Apple"
    r.appendChild(b, aOpts[1])
    check selectedTitle(b) == "Banana"
    # Deselected in `a` (another option became selected) although it still
    # has the attribute: it is not selected in `b` either.
    let (c, cOpts) = r.selectWith("Kiwi", "Lime")
    r.setAttribute(aOpts[2], "selected", "selected")
    r.setAttribute(aOpts[0], "selected", "selected")
    check selectedTitle(a) == "Apple"
    r.appendChild(holder, aOpts[2])
    r.appendChild(c, aOpts[2])
    check selectedTitle(c) == "Kiwi"
    # The attribute removed while outside any select: not selected.
    let (d, _) = r.selectWith("Mango", "Nectarine")
    let plum = r.newOption("Plum", "plum")
    r.appendChild(holder, plum)
    r.setAttribute(plum, "selected", "selected")
    r.removeAttribute(plum, "selected")
    r.appendChild(d, plum)
    check selectedTitle(d) == "Mango"
    # Removed (not moved) while selected, then inserted elsewhere: still
    # selected.
    let (e, eOpts) = r.selectWith("Olive", "Pear")
    let (f, _) = r.selectWith("Quince", "Rambutan")
    r.setAttribute(eOpts[1], "selected", "selected")
    r.removeChild(e, eOpts[1])
    check selectedTitle(e) == "Olive"
    r.appendChild(f, eOpts[1])
    check selectedTitle(f) == "Pear"
    discard cOpts

  test "moving an option out of the select removes its item":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana")
    let elsewhere = r.createElement("div")
    r.appendChild(elsewhere, opts[0])
    check menuTitles(s) == @["Banana"]
    check selectedTitle(s) == "Banana"

  test "text changes of an inserted option retitle its item":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana")
    # The DSL updates a text node in place.
    r.setTextContent(r.firstChild(opts[0]), "Apricot")
    check menuTitles(s) == @["Apricot", "Banana"]
    check selectedTitle(s) == "Apricot"
    # textContent on the option replaces its children.
    r.setTextContent(opts[1], "Blueberry")
    check menuTitles(s) == @["Apricot", "Blueberry"]
    check r.childCount(opts[1]) == 0
    check r.treeTextContent(opts[1]) == "Blueberry"
    # A text node added to an attached option extends the label.
    r.appendChild(opts[1], r.createTextNode(" pie"))
    check menuTitles(s) == @["Apricot", "Blueberry pie"]
    # Removing it shortens the label again.
    r.removeChild(opts[1], r.firstChild(opts[1]))
    check menuTitles(s) == @["Apricot", "Blueberry"]

  test "label and value attributes of an inserted option update its item":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana")
    r.setAttribute(opts[0], "label", "Granny Smith")
    check menuTitles(s) == @["Granny Smith", "Banana"]
    r.removeAttribute(opts[0], "label")
    check menuTitles(s) == @["Apple", "Banana"]
    r.setAttribute(opts[1], "value", "b-42")
    check menuValues(s) == @["apple", "b-42"]

  test "the selected attribute selects the option's item":
    let r = CocoaRenderer()
    let (s, opts) = r.selectWith("Apple", "Banana", "Cherry")
    r.setAttribute(opts[1], "selected", "selected")
    check selectedIndex(s) == 1
    check selectedTitle(s) == "Banana"

  test "a keyed list of options reorders, adds and removes menu items":
    let r = CocoaRenderer()
    let items = createSignal(@["a", "b", "c"])
    var s: CocoaElement
    var disposeRoot: proc()
    createRoot do(dispose: proc()):
      disposeRoot = dispose
      s = r.createElement("select")
      forEachKeyed(r, s, proc(): seq[string] = items.val,
        proc(item: proc(): string; index: proc(): int): CocoaElement =
          let o = r.createElement("option")
          r.setAttribute(o, "value", item())
          r.appendChild(o, r.createTextNode(item().toUpperAscii))
          if item() == "b":
            r.setAttribute(o, "selected", "selected")
          o)
    check menuTitles(s) == @["A", "B", "C"]
    check selectedTitle(s) == "B"
    items.val = @["c", "a", "b"]
    check menuTitles(s) == @["C", "A", "B"]
    check menuValues(s) == @["c", "a", "b"]
    check selectedTitle(s) == "B"
    items.val = @["b", "d", "c"]
    check menuTitles(s) == @["B", "D", "C"]
    check selectedTitle(s) == "B"
    items.val = @["d", "c"]
    check menuTitles(s) == @["D", "C"]
    check selectedTitle(s) == "D"
    items.val = @[]
    check menuTitles(s).len == 0
    disposeRoot()

# ===========================================================================
# Split view panes
# ===========================================================================
# A `split-view` is an NSSplitView, whose panes are its subviews in order.
# A pane made with `init` is 0 x 0, and outside a window NSSplitView does
# not size its panes by itself, so the renderer shares the split view out
# among them (https://developer.apple.com/documentation/appkit/nssplitview/adjustsubviews()):
# a pane that joins gets an equal share and the others give up space in
# proportion to their sizes; when a pane leaves, the others take its space
# in proportion; a pane that moves keeps its size. A split view whose
# frames the caller sets (`setExternallyLaidOut`) is left alone.
#
# `adjustSubviews` aligns pane edges to the backing pixel grid (half points
# at 2x), so a share that is not a whole number of pixels, such as a third
# of 382 pt, comes out up to half a point off the exact fraction; the panes
# still tile the split view exactly (`checkPanesFill`).

const pixelSlack = 0.5

proc paneFrames(split: CocoaElement): seq[CGRect] =
  for i in 0 ..< subviewCount(Id(split)):
    result.add frame(subviewAtIndex(Id(split), i))

proc checkPanesFill(split: CocoaElement) =
  ## The panes and the dividers between them tile the split view's width,
  ## left to right, each pane as tall as the split view.
  let t = splitViewDividerThickness(Id(split))
  let sf = frame(Id(split))
  var x = 0.0
  for f in paneFrames(split):
    check abs(f.origin.x - x) < 0.01
    check f.size.height == sf.size.height
    x = f.origin.x + f.size.width + t
  check abs(x - t - sf.size.width) < 0.01

proc sizedSplit(r: CocoaRenderer; w = 400.0; h = 200.0): CocoaElement =
  result = r.createElement("split-view")
  setFrame(Id(result), 0, 0, w, h)

suite "CocoaRenderer - Split View Panes":
  setup:
    resetTree()

  test "appendChild of two panes shares the split view between them":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    let t = splitViewDividerThickness(Id(split))
    check t > 0
    check frame(Id(left)).size.width == (400.0 - t) / 2
    check frame(Id(right)).size.width == (400.0 - t) / 2
    checkPanesFill(split)

  test "a single pane fills the split view":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let only = r.createElement("div")
    r.appendChild(split, only)
    check frame(Id(only)).size.width == 400.0
    check frame(Id(only)).size.height == 200.0

  test "insertBefore gives the new pane an equal share at its place":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    let middle = r.createElement("div")
    r.insertBefore(split, middle, right)
    check appKitOrder(split) == ptrs(left, middle, right)
    let t = splitViewDividerThickness(Id(split))
    for pane in [left, middle, right]:
      check abs(frame(Id(pane)).size.width - (400.0 - 2 * t) / 3) <= pixelSlack
    checkPanesFill(split)

  test "a joining pane takes an equal share and the others shrink in proportion":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    let t = splitViewDividerThickness(Id(split))
    splitViewSetPosition(Id(split), 100.0, 0)
    check frame(Id(left)).size.width == 100.0
    let third = r.createElement("div")
    r.appendChild(split, third)
    let avail = 400.0 - 2 * t
    check abs(frame(Id(third)).size.width - avail / 3) <= pixelSlack
    # left : right stays 100 : (400 - t - 100).
    let ratio = frame(Id(left)).size.width / frame(Id(right)).size.width
    check abs(ratio - 100.0 / (400.0 - t - 100.0)) < 0.01
    checkPanesFill(split)

  test "removeChild gives the removed pane's space to the others":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    var panes: seq[CocoaElement]
    for i in 0 .. 2:
      panes.add r.createElement("div")
      r.appendChild(split, panes[^1])
    r.removeChild(split, panes[1])
    let t = splitViewDividerThickness(Id(split))
    check appKitOrder(split) == ptrs(panes[0], panes[2])
    check abs(frame(Id(panes[0])).size.width - (400.0 - t) / 2) < 0.01
    check abs(frame(Id(panes[2])).size.width - (400.0 - t) / 2) < 0.01
    checkPanesFill(split)

  test "moving a pane within the split view keeps its size":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    splitViewSetPosition(Id(split), 100.0, 0)
    let t = splitViewDividerThickness(Id(split))
    r.insertBefore(split, right, left)
    check appKitOrder(split) == ptrs(right, left)
    check frame(Id(right)).size.width == 400.0 - t - 100.0
    check frame(Id(left)).size.width == 100.0
    check frame(Id(right)).origin.x == 0.0
    checkPanesFill(split)

  test "appendChild of a pane already in the split view keeps its size":
    # Moving a pane to the end is a move within the split view, as
    # insertBefore's is: the pane does not join, so it is not given an
    # equal share.
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    var panes: seq[CocoaElement]
    for i in 0 .. 2:
      panes.add r.createElement("div")
      r.appendChild(split, panes[^1])
    let t = splitViewDividerThickness(Id(split))
    splitViewSetPosition(Id(split), 50.0, 0)
    check frame(Id(panes[0])).size.width == 50.0
    let middle = frame(Id(panes[1])).size.width
    let last = frame(Id(panes[2])).size.width
    r.appendChild(split, panes[0])
    check appKitOrder(split) == ptrs(panes[1], panes[2], panes[0])
    check frame(Id(panes[0])).size.width == 50.0
    check frame(Id(panes[1])).size.width == middle
    check frame(Id(panes[2])).size.width == last
    check frame(Id(panes[1])).origin.x == 0.0
    check frame(Id(panes[0])).origin.x == 400.0 - 50.0
    checkPanesFill(split)
    # Appending the pane that is already last changes nothing either.
    r.appendChild(split, panes[0])
    check frame(Id(panes[0])).size.width == 50.0
    check frame(Id(panes[1])).size.width == middle
    discard t

  test "moving a pane out of the split view gives its space to the others":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    r.appendChild(split, right)
    let elsewhere = r.createElement("div")
    r.appendChild(elsewhere, right)
    check appKitOrder(split) == ptrs(left)
    check frame(Id(left)).size.width == 400.0

  test "a horizontal split view shares its height":
    let r = CocoaRenderer()
    let split = r.sizedSplit(200.0, 400.0)
    msgSendVoidBool(Id(split), sel("setVertical:"), false)
    let top = r.createElement("div")
    let bottom = r.createElement("div")
    r.appendChild(split, top)
    r.appendChild(split, bottom)
    let t = splitViewDividerThickness(Id(split))
    check frame(Id(top)).size.height == (400.0 - t) / 2
    check frame(Id(bottom)).size.height == (400.0 - t) / 2
    check frame(Id(top)).size.width == 200.0

  test "an externally laid out split view keeps the caller's pane frames":
    let r = CocoaRenderer()
    let split = r.sizedSplit()
    r.setExternallyLaidOut(split)
    let left = r.createElement("div")
    let right = r.createElement("div")
    r.appendChild(split, left)
    setFrame(Id(left), 0, 0, 50, 200)
    r.appendChild(split, right)
    setFrame(Id(right), 60, 0, 70, 200)
    let third = r.createElement("div")
    r.insertBefore(split, third, right)
    r.removeChild(split, third)
    check frame(Id(left)).size.width == 50.0
    check frame(Id(right)).size.width == 70.0
    check frame(Id(right)).origin.x == 60.0
    # Handed back to native layout, the panes fill the split view again.
    r.setExternallyLaidOut(split, false)
    checkPanesFill(split)
