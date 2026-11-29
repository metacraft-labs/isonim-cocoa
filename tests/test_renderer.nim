## Tests for CocoaRenderer — RendererBackend implementation (M2).

import unittest
import std/strutils
import isonim_cocoa/objc_runtime
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/autolayout
import isonim_cocoa/renderer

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
