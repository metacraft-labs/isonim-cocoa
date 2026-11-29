## The Cocoa loading boundary (`isonim_cocoa/loading`) in real AppKit views.
##
## A `Loading` boundary over an async value read with `read` shows its
## fallback view while the value has no answer and the body's view once it
## has; the views are real `NSView`s and `NSTextField`s, and the assertions
## read both the renderer's tree and AppKit's own view hierarchy
## (`subviews`, `superview`, `stringValue`), so a boundary that only kept
## its bookkeeping right but left a stale view on screen fails.
##
## Time is driven by hand: each answer comes from a `Deferred` the test
## resolves itself, under an installed `FakeAsyncContext`, then the
## platform callbacks are drained. Nothing sleeps and nothing depends on
## the wall clock, so the order of events is the same on every run.
##
## MOCK POLICY (workspace rule: every mock justified in the header). One
## stand-in: the service behind the async value is a closure that hands out
## `Deferred` futures and keeps them, so the test chooses the moment each
## question is answered. That moment is exactly what these tests are about,
## and a real network or timer service could not pin it down. The renderer,
## the AppKit views, the reactive core, the async value and the boundary are
## the real ones.
##
## Run with:
##   nim c -r --outdir:build/tests --nimcache:nimcache/test_loading tests/test_loading.nim

import std/unittest

import nim_everywhere
import isonim/core/[signals, owner, computation]
import isonim/services/[async_value, deferred]

import isonim_cocoa/objc_runtime
import isonim_cocoa/appkit/views
import isonim_cocoa/renderer
import isonim_cocoa/loading

type
  ManualService = ref object
    ## Hands out one `Deferred` per question and keeps it, so the test
    ## answers each question when it chooses to.
    asked: seq[string]
    open: seq[Deferred[string]]

  Probe = ref object
    ## The boundary's parent view, the views each part built, and the
    ## root that owns the boundary.
    r: CocoaRenderer
    parent: CocoaElement
    contentViews: seq[CocoaElement]
    fallbackViews: seq[CocoaElement]
    dispose: proc()

proc fetchOf(svc: ManualService): proc(q: string): PlatformFuture[string] =
  result = proc(q: string): PlatformFuture[string] =
    svc.asked.add q
    let d = newDeferred[string]("manual")
    svc.open.add d
    d.future

proc answer(svc: ManualService; ctx: FakeAsyncContext; index: int;
            value: string) =
  ## Settles the `index`th question asked and delivers the callbacks it
  ## queued, as one turn of the platform's event loop would.
  svc.open[index].resolve(value)
  ctx.runPending()
  drainPlatformCallbacks()
  ctx.runPending()

proc mount(av: AsyncValue[string]): Probe =
  ## A root holding one `Loading` boundary between two sibling labels; its
  ## body is a label whose text follows `av.read`, its fallback a label
  ## reading "Loading".
  let p = Probe(r: CocoaRenderer())
  p.parent = p.r.createElement("div")
  let r = p.r
  createRoot proc(d: proc()) =
    p.dispose = d
    let before = r.createElement("span")
    r.setTextContent(before, "[")
    r.appendChild(p.parent, before)
    Loading(r, p.parent,
      proc(): CocoaElement =
        let node = r.createElement("span")
        p.contentViews.add node
        createRenderEffect proc() =
          r.setTextContent(node, av.read)
        node,
      proc(): CocoaElement =
        let node = r.createElement("span")
        p.fallbackViews.add node
        r.setTextContent(node, "Loading")
        node)
    let after = r.createElement("span")
    r.setTextContent(after, "]")
    r.appendChild(p.parent, after)
  p

proc shown(p: Probe): CocoaElement =
  ## The view in the boundary's place: the middle of the three children.
  p.r.nthChild(p.parent, 1)

proc isSubviewOf(view, parent: CocoaElement): bool =
  ## Whether AppKit itself has `view` in `parent`'s subview list.
  for i in 0 ..< subviewCount(Id(parent)):
    if pointer(subviewAtIndex(Id(parent), i)) == pointer(view):
      return true
  false

suite "Cocoa Loading boundary":
  setup:
    resetTree()

  test "the fallback view shows while the value is loading, the content view once it answers":
    let ctx = newFakeAsyncContext()
    ctx.install()
    defer: ctx.uninstall()
    let svc = ManualService()
    let av = createAsync(proc(): string = "page", svc.fetchOf)
    let p = mount(av)

    # Loading: the fallback label is in the boundary's place, in the
    # renderer's tree and in AppKit's view hierarchy, and no content view
    # is on screen.
    check av.loading
    check svc.asked == @["page"]
    check p.fallbackViews.len == 1
    check p.contentViews.len == 1
    check p.r.childCount(p.parent) == 3
    check pointer(p.shown) == pointer(p.fallbackViews[0])
    check stringValue(Id(p.shown)) == "Loading"
    check p.r.treeTextContent(p.parent) == "[Loading]"
    check p.fallbackViews[0].isSubviewOf(p.parent)
    check not p.contentViews[0].isSubviewOf(p.parent)
    check subviewCount(Id(p.parent)) == 3

    svc.answer(ctx, 0, "Hello")

    # Answered: the content label built at mount takes the boundary's
    # place, showing the answer, and the fallback label has left AppKit's
    # hierarchy.
    check av.ready
    check p.contentViews.len == 1
    check pointer(p.shown) == pointer(p.contentViews[0])
    check stringValue(Id(p.shown)) == "Hello"
    check p.r.treeTextContent(p.parent) == "[Hello]"
    check p.contentViews[0].isSubviewOf(p.parent)
    check superview(Id(p.fallbackViews[0])).isNil
    check subviewCount(Id(p.parent)) == 3
    # In the boundary's place on screen too: AppKit's subviews keep the
    # content between its two sibling labels, where the fallback was.
    check pointer(subviewAtIndex(Id(p.parent), 1)) == pointer(p.contentViews[0])
    check p.fallbackViews.len == 1

    p.dispose()
    av.dispose()

  test "a new question for an answer already shown keeps the content view":
    let ctx = newFakeAsyncContext()
    ctx.install()
    defer: ctx.uninstall()
    let svc = ManualService()
    let q = createSignal("a")
    let av = createAsync(proc(): string = q.val, svc.fetchOf)
    let p = mount(av)
    svc.answer(ctx, 0, "first")
    check stringValue(Id(p.shown)) == "first"

    # Asked again: the value is pending, the old answer stays on screen
    # and no fallback view is built for the re-ask.
    q.val = "b"
    check av.pending
    check svc.asked == @["a", "b"]
    check pointer(p.shown) == pointer(p.contentViews[0])
    check stringValue(Id(p.shown)) == "first"
    check p.fallbackViews.len == 1
    check superview(Id(p.fallbackViews[0])).isNil

    svc.answer(ctx, 1, "second")
    check av.ready
    check pointer(p.shown) == pointer(p.contentViews[0])
    check stringValue(Id(p.shown)) == "second"
    check p.r.treeTextContent(p.parent) == "[second]"
    check p.fallbackViews.len == 1
    check p.contentViews.len == 1

    p.dispose()
    av.dispose()

  test "after the boundary's owner is disposed, an answer changes no view":
    let ctx = newFakeAsyncContext()
    ctx.install()
    defer: ctx.uninstall()
    let svc = ManualService()
    let av = createAsync(proc(): string = "page", svc.fetchOf)
    let p = mount(av)
    check stringValue(Id(p.shown)) == "Loading"
    p.dispose()
    svc.answer(ctx, 0, "late")
    check av.ready
    check pointer(p.shown) == pointer(p.fallbackViews[0])
    check p.r.treeTextContent(p.parent) == "[Loading]"
    check stringValue(Id(p.contentViews[0])) == ""
    av.dispose()
