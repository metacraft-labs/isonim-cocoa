## The check both CSS capability suites make of a list and its samples.

import std/unittest
import isonim/css/values/capabilities

{.compile: "css_view_state.m".}
{.passL: "-framework QuartzCore".}

proc nim_css_view_state(view: pointer): cstring {.importc, cdecl.}

proc viewState*(view: pointer): string =
  ## What the view itself holds of its styles.
  $nim_css_view_state(view)

type Sample* = tuple[property, value, shown: string]
  ## ``shown``: what the state then has and did not have, or one of these.

const
  same* = "same"
    ## It is shown, and it is the state when nothing is said.
  dropped* = "dropped"
    ## The state does not change.
  wrong* = "wrong"
    ## The state is not what CSS says.

template checkSamples*(list: seq[CssCapability]; samples: openArray[Sample];
    state: proc(property, value: string): string) =
  ## ``state`` of an element with the one style, or without when it is empty.
  ## A template, so that what fails fails the test it stands in.
  for (property, value, shown) in samples:
    checkpoint property & ": " & value
    check list.showsCssValue(property, value) == (shown notin [dropped, wrong])
    let plain = state(property, "")
    let styled = state(property, value)
    require plain.len > 0
    if shown in [same, dropped]: check styled == plain
    elif shown != wrong:
      check shown in styled
      check shown notin plain

template checkList*(list: seq[CssCapability]; samples: openArray[Sample]) =
  ## The list can be read, and every alternative in it has a sample.
  check cssCapabilityProblems(list).len == 0
  var tried: seq[tuple[property, value: string]]
  for (property, value, shown) in samples:
    if shown notin [dropped, wrong]: tried.add (property, value)
  check list.cssCapabilitiesWithoutSample(tried).len == 0

proc colorSamples*(property, field: string): seq[Sample] =
  for (value, shown) in [("#ff0000", "1.00,0.00,0.00,1.00"),
      ("#f00", "1.00,0.00,0.00,1.00"), ("#00ff0080", "0.00,1.00,0.00,0.50"),
      ("#0f08", "0.00,1.00,0.00,0.53"), ("transparent", "0.00,0.00,0.00,0.00")]:
    result.add (property, value, field & "=" & shown & ";")
  for value in ["red", "rgb(1, 2, 3)", "currentColor"]:
    result.add (property, value, wrong)
