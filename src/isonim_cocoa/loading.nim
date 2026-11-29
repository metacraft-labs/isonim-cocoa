## The loading boundary for the AppKit `CocoaRenderer`: the renderer's
## `Loading` component, a thin wrapper over `isonim/core/loading`, which
## holds the logic every IsoNim renderer shares (see its module
## documentation: which reads wait, when the fallback shows, why a new
## question for an answer already shown keeps the content, and where a
## failure goes).
##
## It lives in a module of its own, not in `isonim_cocoa/renderer`, so an
## app that never uses a loading boundary does not import, compile or carry
## it.
##
## The boundary needs nothing Cocoa-specific: `placeIn` swaps the shown view
## with the renderer's own `appendChild`, `insertBefore` and `removeChild`,
## so the content and the fallback views move in and out of AppKit's view
## hierarchy exactly as any other view the renderer places. A view taken
## out of the boundary's place stays alive (the renderer keeps a reference
## to every view it creates), which is what lets the content's views come
## back unchanged, with their state, once the value they wait for arrives.
##
## Not yet a stable API.

import isonim/core/loading as core_loading
import isonim_cocoa/renderer

export core_loading

proc Loading*(r: CocoaRenderer; parent: CocoaElement;
              body: proc(): CocoaElement;
              fallback: proc(): CocoaElement) =
  ## A loading boundary appended to `parent`: shows `fallback`'s view while
  ## a read under `body` waits for a value (an async value's `read` while
  ## it is loading), and `body`'s view otherwise; a new question for an
  ## answer already shown keeps the content. A failure read under it goes
  ## to the enclosing error boundary. Call it under an owner (a component's
  ## root); it ends with it, after which it changes no view. Not yet a
  ## stable API.
  loadingBoundary(body, fallback, placeIn(r, parent))
