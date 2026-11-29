## The loading boundary for the UIKit `UIKitRenderer`: the renderer's
## `Loading` component, a thin wrapper over `isonim/core/loading`, which
## holds the logic every IsoNim renderer shares (see its module
## documentation: which reads wait, when the fallback shows, why a new
## question for an answer already shown keeps the content, and where a
## failure goes). The AppKit twin is `isonim_cocoa/loading`.
##
## It lives in a module of its own, not in `isonim_cocoa/uikit_renderer`, so
## an app that never uses a loading boundary does not import, compile or
## carry it.
##
## The boundary needs nothing UIKit-specific: `placeIn` swaps the shown view
## with the renderer's own `appendChild`, `insertBefore` and `removeChild`,
## so the content and the fallback views move in and out of UIKit's view
## hierarchy exactly as any other view the renderer places, and the content
## takes the fallback's index in the parent's `subviews`. A view taken out
## of the boundary's place stays alive (the renderer keeps a reference to
## every view it creates), which is what lets the content's views come back
## unchanged, with their state, once the value they wait for arrives.
##
## iOS only (it imports UIKit through the renderer). Not yet a stable API.

import isonim/core/loading as core_loading
import isonim_cocoa/uikit_renderer

export core_loading

proc Loading*(r: UIKitRenderer; parent: UIKitElement;
              body: proc(): UIKitElement;
              fallback: proc(): UIKitElement) =
  ## A loading boundary appended to `parent`: shows `fallback`'s view while
  ## a read under `body` waits for a value (an async value's `read` while
  ## it is loading), and `body`'s view otherwise; a new question for an
  ## answer already shown keeps the content. A failure read under it goes
  ## to the enclosing error boundary. Call it under an owner (a component's
  ## root); it ends with it, after which it changes no view. Not yet a
  ## stable API.
  loadingBoundary(body, fallback, placeIn(r, parent))
