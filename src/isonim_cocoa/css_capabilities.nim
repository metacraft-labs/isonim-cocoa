## What the Cocoa renderers show of CSS: `appKitCssCapabilities` of
## `CocoaRenderer` (macOS) and `uiKitCssCapabilities` of `UIKitRenderer` (iOS,
## laid out by its flexbox engine).
##
## Each entry names a property, the values of it that reach the view as CSS
## says, written as a CSS value definition, and the units and hex colour
## lengths among them that are read. isonim's `showsCssValue`
## (`isonim/css/values/capabilities`) says whether a value is within a list.
## Plain tuples, so that this module needs neither isonim nor Cocoa.
##
## A default that holds when nothing is said (`width: auto`) is listed too. Not
## listed: a value shown as another one, such as `space-around` on macOS, whose
## stack view leaves no space at its ends, or a width of 0, which is ignored.
## On macOS only a list (`ul`, `ol`) has a padding, a gap, a direction and
## alignments, and a border is as wide as the renderer makes it. On both, a
## colour, a size and a weight of the font are those of an element with text.
##
## `tests/test_css_capabilities_appkit.nim` and
## `tests/test_css_capabilities_uikit.nim` check the lists against the views.

type Capabilities = seq[tuple[property, syntax, forms: string]]

func pixels(properties: openArray[string]; syntax: string): Capabilities =
  for property in properties: result.add (property, syntax, "px")

const
  length = "<length [0,∞]>"
  someLength = "<length [0.01px,∞]>"
  color = "<hex-color> | transparent"
  hexes = "#3 #4 #6 #8"

const appKitCssCapabilities*: Capabilities =
  pixels(["width", "height"], "auto | " & someLength) &
  pixels(["padding", "border-radius"], length) & @[
  ("font-size", someLength, "px"),
  ("gap", "normal | " & length, "px"),
  ("display", "none | block", ""),
  ("flex-direction", "row | column", ""),
  ("align-items", "start | flex-start | self-start | center | end | " &
    "flex-end | self-end | baseline | first baseline", ""),
  ("justify-content", "normal | start | flex-start | center | end | flex-end | " &
    "space-between", ""),
  ("background-color", color, hexes),
  ("color", color, hexes),
  ("border-color", color, hexes),
  ("border-style", "solid", ""),
  ("opacity", "<number [0,1]>", "")]

const uiKitCssCapabilities*: Capabilities =
  pixels(["width", "height"], "auto | " & someLength) &
  pixels(["min-width", "min-height"], "auto | " & length) &
  pixels(["max-width", "max-height"], "none | " & someLength) &
  pixels(["padding", "padding-top", "padding-right", "padding-bottom",
    "padding-left", "margin", "margin-top", "margin-right", "margin-bottom",
    "margin-left", "border-radius"], length) & @[
  ("font-size", someLength, "px"),
  ("gap", "normal | " & length, "px"),
  ("display", "none | block", ""),
  ("position", "static | relative | absolute", ""),
  ("flex", "<number [1,∞]>", ""),
  ("flex-direction", "row | row-reverse | column | column-reverse", ""),
  ("flex-wrap", "nowrap | wrap | wrap-reverse", ""),
  ("flex-grow", "<number [0,∞]>", ""),
  ("flex-shrink", "<number [0,∞]>", ""),
  ("align-items", "normal | stretch | start | flex-start | center | end | " &
    "flex-end | baseline", ""),
  ("align-self", "auto | stretch | start | flex-start | center | end | flex-end", ""),
  ("justify-content", "normal | start | flex-start | center | end | flex-end | " &
    "space-between | space-around | space-evenly", ""),
  ("background-color", color, hexes),
  ("color", color, hexes),
  ("border-color", color, hexes),
  ("border-style", "solid", ""),
  ("border-width", "thin | " & length, "px"),
  ("opacity", "<number [0,1]>", ""),
  ("font-weight", "normal | bold", ""),
  ("text-align", "left | start | center | right", "")]
