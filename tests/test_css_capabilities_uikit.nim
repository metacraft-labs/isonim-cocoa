## What the iOS renderer says it shows of CSS (`isonim_cocoa/css_capabilities`)
## is what its views hold and how its layout engine places them.
##
## Each sample goes through `setStyle`, as a component's styles do. Colours,
## fonts and the like are read back from the UIKit view by the view's own
## getters (`css_view_state.m`), places and sizes from the engine the renderer
## lays out with.
##
## NO MOCKS: real UIKit views and the real engine. iOS simulator only
## (`scripts/test-ios-sim.sh`).

import std/[strformat, strutils, unittest]
import isonim/layout/layout_engine
import isonim_cocoa/css_capabilities
import isonim_cocoa/objc_runtime
import isonim_cocoa/uikit_renderer
import ./css_capability_samples

const
  ofContainer = ["padding", "padding-top", "padding-right", "padding-bottom",
    "padding-left", "gap", "flex-direction", "flex-wrap", "align-items",
    "justify-content"]
  ofText = ["color", "font-size", "font-weight", "text-align"]

let samples = @[
  # Where the engine places `a` and `b`: left, top, width, height.
  ("width", "40px", "a=30,0,40,10;"), ("width", "auto", same), ("width", "0", dropped), ("width", "4em", dropped),
  ("width", "50%", dropped), ("height", "40px", "a=0,0,10,40;"), ("height", "auto", same),
  ("height", "4em", dropped), ("min-width", "40px", "a=30,0,40,10;"),
  ("min-width", "auto", same), ("min-width", "4em", dropped),
  ("min-height", "40px", "a=0,0,10,40;"), ("min-height", "auto", same),
  ("max-width", "5px", "a=0,0,5,10;"), ("max-width", "none", same), ("max-width", "0px", dropped),
  ("max-width", "1em", dropped), ("max-height", "5px", "a=0,0,10,5;"),
  ("max-height", "none", same), ("padding", "8px", "a=8,8,10,10;b=8,18"),
  ("padding", "1em", dropped), ("padding", "8px 4px", dropped),
  ("padding-top", "8px", "a=0,8,"), ("padding-right", "8px", "a=82,0,"),
  ("padding-bottom", "8px", "a=0,22,"), ("padding-left", "8px", "a=8,0,"),
  ("margin", "8px", "a=8,8,10,10;b=0,26"), ("margin", "-8px", dropped),
  ("margin", "auto", dropped), ("margin-top", "8px", "a=0,8,"),
  ("margin-right", "8px", "a=82,0,"), ("margin-bottom", "8px", "a=0,0,10,10;b=0,18,"),
  ("margin-left", "8px", "a=8,0,"), ("gap", "8px", "b=0,18,"), ("gap", "normal", same),
  ("gap", "1em", dropped), ("gap", "8px 4px", dropped), ("display", "none", "hidden=1;"),
  ("display", "flex", wrong), ("display", "block", same), ("display", "grid", wrong),
  ("position", "static", same), ("position", "relative", same),
  ("position", "absolute", "b=0,0,"), ("position", "fixed", dropped),
  ("top", "5px", dropped), ("flex-direction", "row", "a=0,0,10,10;b=10,0,"),
  ("flex-direction", "row-reverse", "a=90,0,10,10;b=70,0,"),
  ("flex-direction", "column", same),
  ("flex-direction", "column-reverse", "a=0,50,10,10;b=0,30,"),
  ("flex-wrap", "nowrap", same), ("flex-wrap", "wrap", "b=0,10,"),
  ("flex-wrap", "wrap-reverse", "a=0,50,10,10;b=0,30,"), ("flex", "1", "a=0,0,10,40;"), ("flex", "0", dropped),
  ("flex-grow", "1", "a=0,0,10,40;"),
  ("flex-shrink", "1", "a=0,0,10,4;"), ("align-items", "normal", same),
  ("align-items", "stretch", same), ("align-items", "start", "a=0,0,0,10;"),
  ("align-items", "flex-start", "a=0,0,0,10;"), ("align-items", "center", "a=50,0,0,10;"),
  ("align-items", "end", "a=100,0,0,10;"), ("align-items", "flex-end", "a=100,0,0,10;"),
  ("align-items", "baseline", "a=0,0,0,10;"), ("align-self", "auto", same),
  ("align-self", "center", same), ("align-self", "stretch", "a=0,0,100,10;"),
  ("align-self", "start", "a=0,0,0,10;"), ("align-self", "flex-start", "a=0,0,0,10;"),
  ("align-self", "end", "a=100,0,0,10;"), ("align-self", "flex-end", "a=100,0,0,10;"),
  ("align-self", "baseline", dropped), ("justify-content", "normal", same),
  ("justify-content", "start", same), ("justify-content", "flex-start", same),
  ("justify-content", "center", "a=0,15,"), ("justify-content", "end", "a=0,30,"),
  ("justify-content", "flex-end", "a=0,30,"),
  ("justify-content", "space-between", "a=0,0,10,10;b=0,40,"),
  ("justify-content", "space-around", "a=0,8,"),
  ("justify-content", "space-evenly", "a=0,10,10,10;b=0,30,"),
  ("border-radius", "6px", "radius=6.0;"), ("border-radius", "50%", wrong),
  ("border-width", "3px", "border-width=3.0;"), ("border-width", "thin", "border-width=1.0;"),
  ("border-width", "thick", wrong), ("border-style", "solid", same),
  ("border-style", "dashed", dropped),
  ("font-size", "22px", "font-size=22.0;"), ("font-size", "2em", wrong),
  ("font-weight", "bold", "bold=1;"), ("font-weight", "normal", same),
  ("font-weight", "700", dropped),
  # NSTextAlignment on iOS: 0 left, 1 centre, 2 right.
  ("text-align", "center", "align=1;"), ("text-align", "right", "align=2;"),
  ("text-align", "left", "align=0;"), ("text-align", "start", "align=0;"),
  ("text-align", "end", wrong), ("text-align", "justify", wrong),
  ("opacity", "0.5", "alpha=0.50;"), ("opacity", "50%", wrong),
  ("box-shadow", "0 2px 4px red", dropped), ("overflow", "hidden", dropped)] &
  colorSamples("background-color", "background") & colorSamples("color", "color") &
  colorSamples("border-color", "border")

proc state(property, value: string): string =
  ## A box of 100 by 60 with two children, `a` and `b`, in a page. The box has
  ## the style when it is a container's, a label when it is a text's, else `a`.
  let engine = newLayoutEngine()
  let r = UIKitRenderer(engine: engine)
  proc add(parent: UIKitElement; tag, width, height: string): UIKitElement =
    result = r.createElement(tag)
    if width.len > 0: r.setStyle(result, "width", width)
    if height.len > 0: r.setStyle(result, "height", height)
    r.appendChild(parent, result)
  let page = r.createElement("div")
  let box = page.add("div", if property == "flex-wrap": "25px" else: "100px",
    if property == "flex-shrink": "24px" else: "60px")
  let a = box.add("div",
    if property in ["width", "min-width", "align-items", "align-self"]: "" else: "10px",
    if property in ["height", "min-height"]: "" else: "10px")
  let b = box.add("div", "20px", "20px")
  let label = page.add("span", "", "")
  case property
  of "flex-wrap": r.setStyle(box, "flex-direction", "row")
  of "align-self", "width", "min-width": r.setStyle(box, "align-items", "center")
  of "padding-right", "margin-right": r.setStyle(box, "align-items", "end")
  of "padding-bottom": r.setStyle(box, "justify-content", "end")
  of "text-align": r.setStyle(label, property, "justified") # no value of CSS
  else: discard
  let target =
    if property in ofContainer: box elif property in ofText: label else: a
  if value.len > 0: r.setStyle(target, property, value)
  engine.calculateLayout(200, 200)
  result = viewState(pointer(Id(target)))
  for (name, element) in [("box", box), ("a", a), ("b", b)]:
    let at = engine.getLayout(cast[int64](pointer(Id(element))))
    result.add &"{name}={at.x.toInt},{at.y.toInt},{at.width.toInt},{at.height.toInt};"

suite "What the iOS renderer shows of CSS":
  test "a view holds what the list says":
    checkSamples(uiKitCssCapabilities, samples, state)
  test "the list can be read and every part of it has a sample":
    checkList(uiKitCssCapabilities, samples)
