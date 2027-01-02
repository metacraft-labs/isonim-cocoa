## What the macOS renderer says it shows of CSS (`isonim_cocoa/css_capabilities`)
## is what its views hold.
##
## Each sample goes through `setStyle`, as a component's styles do, and is read
## back from the AppKit view by the view's own getters (`css_view_state.m`).
##
## NO MOCKS: real AppKit views. macOS only.

import std/[strutils, unittest]
import isonim_cocoa/appkit/autolayout
import isonim_cocoa/css_capabilities
import isonim_cocoa/objc_runtime
import isonim_cocoa/renderer
import ./css_capability_samples

let samples = @[
  ("width", "40px", "width=40.0;"), ("width", "auto", same), ("width", "0", dropped), ("width", "4em", dropped),
  ("width", "50%", dropped), ("height", "30px", "height=30.0;"), ("height", "auto", same),
  ("height", "4em", dropped), ("min-width", "40px", dropped),
  ("padding", "8px", "insets=8.0,8.0,8.0,8.0;"), ("padding", "1em", dropped),
  ("padding", "8px 4px", dropped), ("padding-left", "8px", dropped), ("margin", "8px", dropped),
  ("gap", "13px", "spacing=13.0;"), ("gap", "normal", "spacing=0.0;"), ("gap", "1em", wrong),
  ("border-radius", "6px", "radius=6.0;"), ("border-radius", "50%", wrong),
  ("border-width", "3px", dropped), ("font-size", "22px", "font-size=22.0;"),
  ("font-size", "2em", wrong), ("font-size", "0px", wrong), ("font-weight", "bold", dropped),
  ("display", "none", "hidden=1;"), ("display", "block", same),
  ("flex-direction", "row", "row=1;"), ("flex-direction", "column", same),
  ("flex-direction", "row-reverse", wrong),
  # NSLayoutAttribute: 5 leading, 6 trailing, 9 the centre across a column.
  ("align-items", "center", "alignment=9;"), ("align-items", "end", "alignment=6;"),
  ("align-items", "flex-end", "alignment=6;"), ("align-items", "self-end", "alignment=6;"),
  ("align-items", "start", "alignment=5;"), ("align-items", "flex-start", "alignment=5;"),
  ("align-items", "self-start", "alignment=5;"), ("align-items", "normal", wrong),
  ("align-items", "baseline", "alignment=5;"), ("align-items", "first baseline", "alignment=5;"),
  ("align-items", "last baseline", wrong), ("align-items", "stretch", wrong),
  # NSStackViewDistribution: -1 by gravity areas, 3 equal spacing.
  ("justify-content", "center", "areas=0,2,0;"), ("justify-content", "end", "areas=0,0,2;"),
  ("justify-content", "flex-end", "areas=0,0,2;"),
  ("justify-content", "start", "distribution=-1;areas=2,0,0;"),
  ("justify-content", "flex-start", "distribution=-1;areas=2,0,0;"),
  ("justify-content", "normal", "distribution=-1;areas=2,0,0;"),
  ("justify-content", "space-between", "distribution=3;"),
  ("justify-content", "space-around", wrong), ("justify-content", "space-evenly", wrong),
  ("opacity", "0.5", "alpha=0.50;"), ("opacity", "50%", wrong),
  ("border-style", "solid", same), ("border-style", "dashed", dropped),
  ("overflow", "hidden", dropped), ("overflow", "scroll", dropped),
  ("box-shadow", "0 2px 4px red", dropped), ("text-align", "center", dropped)] &
  colorSamples("background-color", "background") & colorSamples("color", "color") &
  colorSamples("border-color", "border")

proc state(property, value: string): string =
  resetTree()
  let r = CocoaRenderer()
  let element = r.createElement(case property
    of "padding", "gap", "flex-direction", "align-items", "justify-content": "ul"
    of "color", "font-size", "font-weight", "text-align": "span"
    else: "div")
  for i in 1 .. 2: r.appendChild(element, r.createElement("span"))
  # A starting state that no value sampled has (7 is a width, no side).
  case property
  of "align-items": setAlignment(Id(element), 7)
  of "justify-content": r.setStyle(element, property, "space-evenly")
  else: discard
  if value.len > 0: r.setStyle(element, property, value)
  viewState(pointer(Id(element)))

suite "What the macOS renderer shows of CSS":
  test "a view holds what the list says":
    checkSamples(appKitCssCapabilities, samples, state)
  test "the list can be read and every part of it has a sample":
    checkList(appKitCssCapabilities, samples)
