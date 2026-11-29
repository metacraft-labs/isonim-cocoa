## IsoNim's loading boundary conformance suite
## (`isonim/testing/loading_boundary_conformance`) run against the UIKit
## `UIKitRenderer` and its `Loading` (`isonim_cocoa/uikit_loading`): the
## same seven scenarios every IsoNim renderer passes, checked by what the
## boundary puts in real UIKit views. The AppKit twin is
## `tests/test_loading_boundary_conformance.nim`.
##
## iOS only: built as an iOS simulator executable and run on a simulator
## device by `scripts/test-ios-sim.sh` (`just test-ios-sim`).
##
## `textOf` reads the text a view shows followed by its descendants' text,
## in the renderer's tree order. A container view (`div`, `article`,
## `section`) shows no text of its own; a label shows its `text`. Reading
## the node's own text as well as its children's means no text the boundary
## leaves on screen can hide from an assertion.
##
## MOCK POLICY (workspace rule: every mock justified in the header). The
## renderer and its UIKit views are the real ones. The suite's own service
## is a stream answered by timers on the nim-everywhere clock, driven by
## `FakeAsyncContext`, so the suite chooses when each value answers; the
## async value, the reactive core and the boundaries are the real ones.
##
## Run with:
##   scripts/test-ios-sim.sh tests/test_uikit_loading_boundary_conformance.nim

import isonim/testing/loading_boundary_conformance
import isonim_cocoa/uikit_renderer
import isonim_cocoa/uikit_loading

proc textOf(node: UIKitElement): string =
  ## The node's own text, then each child's, depth first. Children are
  ## walked by index rather than with `nextSibling`, which looks the node
  ## up by identity: a tree holding the same view twice (a broken boundary
  ## that appends without removing) would make that walk cycle instead of
  ## failing the assertion.
  let r = UIKitRenderer()
  result = r.textContent(node)
  for i in 0 ..< r.childCount(node):
    result.add textOf(r.nthChild(node, i))

resetUITree()
loadingBoundaryConformance("UIKit", UIKitRenderer(), Loading, textOf)
