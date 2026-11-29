## Tests for UIKitRenderer's tree operations, checked against UIKit itself.
##
## iOS only: built as an iOS simulator executable and run on a simulator
## device by `scripts/test-ios-sim.sh` (`just test-ios-sim`). The AppKit
## twins of these cases are in `tests/test_renderer.nim`.
##
## Two properties are checked, each by what UIKit holds as well as by the
## renderer's own bookkeeping:
##
## - `insertBefore` puts the view before its reference in the parent's
##   `subviews`. UIKit draws sibling views in that order (later ones on top)
##   and hit-tests them in reverse, so a view appended instead of inserted
##   covers the sibling it should sit behind.
## - `appendChild` and `insertBefore` given a node that is already attached
##   *move* it, as in the DOM ("insert" first removes the node from its old
##   parent: https://dom.spec.whatwg.org/#concept-node-insert). isonim's
##   keyed reconciler relies on this to reorder list rows, so the
##   renderer's logical children, each child's parent link and UIKit's
##   `subviews` must all agree after a move: no duplicate entry in the new
##   parent, no stale entry left in the old one.
##
## - an `input` listener on a text field runs when the user edits it: the
##   renderer registers it with UIKit for the field's editing-changed
##   event, which is sent for typing and not for `setText:`, so the
##   ViewModel can hold what was typed.
##
## NO MOCKS: real UIKit views created on the process's main thread.

import std/[tables, unittest]
import isonim/core/loading
import isonim/layout/layout_engine
import isonim_cocoa/objc_runtime
import isonim_cocoa/uikit/views
import isonim_cocoa/uikit_renderer
import isonim_cocoa/testing/uikit_events

proc logicalOrder(r: UIKitRenderer; parent: UIKitElement): seq[pointer] =
  ## The children of `parent` as the renderer's own tree walk sees them.
  for i in 0 ..< r.childCount(parent):
    result.add pointer(r.nthChild(parent, i))

proc siblingWalk(r: UIKitRenderer; parent: UIKitElement): seq[pointer] =
  ## The same children, reached through firstChild/nextSibling. The walk
  ## is bounded: a node listed twice in its parent makes nextSibling cycle,
  ## and an unbounded walk would hang instead of failing the check.
  var c = r.firstChild(parent)
  while not Id(c).isNil and result.len <= r.childCount(parent):
    result.add pointer(c)
    c = r.nextSibling(c)

proc uikitOrder(parent: UIKitElement): seq[pointer] =
  ## The children of `parent` in UIKit's `subviews` order.
  for i in 0 ..< uiSubviewCount(Id(parent)):
    result.add pointer(uiSubviewAtIndex(Id(parent), i))

proc ptrs(elems: varargs[UIKitElement]): seq[pointer] =
  for e in elems: result.add pointer(e)

suite "UIKitRenderer - insertBefore keeps UIKit's subview order":
  setup:
    resetUITree()

  test "insertBefore in the middle and at the front":
    let r = UIKitRenderer()
    let parent = r.createElement("div")
    let c1 = r.createElement("span")
    let c3 = r.createElement("p")
    r.appendChild(parent, c1)
    r.appendChild(parent, c3)
    let c2 = r.createElement("label")
    r.insertBefore(parent, c2, c3)
    check r.logicalOrder(parent) == ptrs(c1, c2, c3)
    check uikitOrder(parent) == ptrs(c1, c2, c3)
    # Before the first child too.
    let c0 = r.createElement("span")
    r.insertBefore(parent, c0, c1)
    check r.logicalOrder(parent) == ptrs(c0, c1, c2, c3)
    check uikitOrder(parent) == ptrs(c0, c1, c2, c3)

  test "insertBefore with a nil reference appends":
    let r = UIKitRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    r.appendChild(parent, a)
    r.insertBefore(parent, b, UIKitElement(Id(nil)))
    check r.logicalOrder(parent) == ptrs(a, b)
    check uikitOrder(parent) == ptrs(a, b)

  test "insertBefore puts a removed view back before a sibling":
    let r = UIKitRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.removeChild(parent, b)
    check uikitOrder(parent) == ptrs(a)
    check Id(r.parentNode(b)).isNil
    r.insertBefore(parent, b, a)
    check r.logicalOrder(parent) == ptrs(b, a)
    check uikitOrder(parent) == ptrs(b, a)

  test "a loading boundary's place keeps its index among the siblings":
    # `placeIn` is how every renderer's `Loading` swaps the fallback for
    # the content: insert the new node before the shown one, then remove
    # the shown one. The content must take the fallback's index in UIKit's
    # `subviews`, not land after the boundary's later siblings.
    let r = UIKitRenderer()
    let parent = r.createElement("div")
    let before = r.createElement("span")
    r.appendChild(parent, before)
    let display = placeIn(r, parent)
    let fallback = r.createElement("span")
    display(fallback)
    let after = r.createElement("span")
    r.appendChild(parent, after)
    let content = r.createElement("div")
    display(content)
    check r.logicalOrder(parent) == ptrs(before, content, after)
    check uikitOrder(parent) == ptrs(before, content, after)
    check Id(uiSuperview(Id(fallback))).isNil

suite "UIKitRenderer - Moving Attached Children":
  setup:
    resetUITree()

  test "insertBefore an earlier sibling moves the child within its parent":
    let r = UIKitRenderer()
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
    check uikitOrder(parent) == ptrs(c, a, b)
    check pointer(r.parentNode(c)) == pointer(parent)

  test "insertBefore a later sibling moves the child within its parent":
    let r = UIKitRenderer()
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
    check uikitOrder(parent) == ptrs(b, a, c)

  test "insertBefore a child before itself leaves the order unchanged":
    let r = UIKitRenderer()
    let parent = r.createElement("div")
    let a = r.createElement("span")
    let b = r.createElement("span")
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.insertBefore(parent, a, a)
    check r.logicalOrder(parent) == ptrs(a, b)
    check r.siblingWalk(parent) == ptrs(a, b)
    check uikitOrder(parent) == ptrs(a, b)

  test "appendChild of an existing child moves it to the end":
    let r = UIKitRenderer()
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
    check uikitOrder(parent) == ptrs(b, c, a)

  test "appendChild moves a child from another parent":
    let r = UIKitRenderer()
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
    check uikitOrder(oldParent) == ptrs(b)
    check r.logicalOrder(newParent) == ptrs(x, a)
    check uikitOrder(newParent) == ptrs(x, a)
    check pointer(r.parentNode(a)) == pointer(newParent)

  test "insertBefore moves a child from another parent to the right index":
    let r = UIKitRenderer()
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
    check uikitOrder(oldParent) == ptrs(b)
    check r.childCount(newParent) == 3
    check r.logicalOrder(newParent) == ptrs(x, a, y)
    check r.siblingWalk(newParent) == ptrs(x, a, y)
    check uikitOrder(newParent) == ptrs(x, a, y)
    check pointer(r.parentNode(a)) == pointer(newParent)
    # Removing it from its new parent must not disturb the old one.
    r.removeChild(newParent, a)
    check r.logicalOrder(newParent) == ptrs(x, y)
    check uikitOrder(newParent) == ptrs(x, y)
    check r.logicalOrder(oldParent) == ptrs(b)

  test "a move keeps the Yoga layout tree in step":
    # With a layout engine the renderer mirrors every tree operation into a
    # Yoga tree, which lays the views out. A moved child must leave its old
    # Yoga parent too: Yoga refuses a child that still has an owner, and a
    # child left listed in two places would be laid out twice.
    let engine = newLayoutEngine()
    let r = UIKitRenderer(engine: engine)
    # The engine lays out from the first node registered: make it `parent`.
    let parent = r.createElement("div")
    let oldParent = r.createElement("div")
    let a = r.createElement("div")
    let b = r.createElement("div")
    let c = r.createElement("div")
    for e in [parent, oldParent]:
      r.setStyle(e, "width", "100")
      r.setStyle(e, "flex-direction", "column")
    for e in [a, b, c]:
      r.setStyle(e, "height", "10")
    r.appendChild(oldParent, c)
    r.appendChild(parent, a)
    r.appendChild(parent, b)
    r.insertBefore(parent, c, a)   # from another parent, to the front
    r.appendChild(parent, a)       # within the parent, to the end
    proc handle(e: UIKitElement): int64 = cast[int64](cast[pointer](e))
    check engine.nodes[engine.handleToIndex[handle(oldParent)]].children.len == 0
    check engine.nodes[engine.handleToIndex[handle(parent)]].children.len == 3
    engine.calculateLayout(100, 100)
    check engine.getLayout(handle(c)).y == 0.0
    check engine.getLayout(handle(b)).y == 10.0
    check engine.getLayout(handle(a)).y == 20.0
    check r.logicalOrder(parent) == ptrs(c, b, a)
    check uikitOrder(parent) == ptrs(c, b, a)

suite "UIKitRenderer - text field edits":
  setup:
    resetUITree()

  test "an input listener runs when UIKit sends the field's editing-changed event":
    let r = UIKitRenderer()
    let field = r.createElement("input")
    var seen: seq[string]
    r.addEventListener(field, "input", proc() = seen.add r.textContent(field))
    # What the keyboard does: the text changes, then UIKit sends the event.
    uiTextFieldSetText(Id(field), "abc")
    check deliverControlEvent(Id(field), UIControlEventEditingChanged) == 1
    check seen == @["abc"]
    # Only for edits: ending the edit is the `change` event, not `input`.
    check deliverControlEvent(Id(field), UIControlEventEditingDidEnd) == 0

  test "a change listener runs when the edit ends":
    let r = UIKitRenderer()
    let field = r.createElement("input")
    var ended = 0
    r.addEventListener(field, "change", proc() = inc ended)
    check deliverControlEvent(Id(field), UIControlEventEditingChanged) == 0
    check deliverControlEvent(Id(field), UIControlEventEditingDidEnd) == 1
    check ended == 1
