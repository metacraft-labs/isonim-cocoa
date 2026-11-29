## Auto Layout module — constraint-based layout via NSLayoutConstraint.
##
## Provides helpers to:
## - Disable autoresizing masks on views
## - Create width/height constraints from CSS-like properties
## - Map padding, gap, alignment, distribution to NSStackView properties
## - Activate/deactivate constraints
## - Force synchronous layout via layoutSubtreeIfNeeded

import std/[tables, strutils]
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views

{.passL: "-framework AppKit".}

# Ensure the C file that backs this module's inline `{.emit:}`
# blocks (``setFrame``, ``setFrameOrigin``, ``setFrameSize``,
# ``setEdgeInsets``, and the anchor-with-constant constraint
# constructors) sees the AppKit / ObjC headers that declare
# ``CGRect``, ``id``, ``SEL`` and ``objc_msgSend`` /
# ``sel_registerName``. Without this, any caller that actually
# uses one of those procs (e.g. M-EVP-14's cocoa_adapter layout
# pass) triggers a wall of "use of undeclared identifier"
# errors because the per-module C file otherwise pulls in only
# ``nimbase.h``. (The non-emit procs in this module compile
# fine via ``{.importc, header: objcSendH.}`` indirectly through
# the imported modules above.)
{.emit: """
#include <CoreGraphics/CGGeometry.h>
#include <objc/message.h>
""".}

# ---------------------------------------------------------------------------
# Disable autoresizing mask (required before adding Auto Layout constraints)
# ---------------------------------------------------------------------------

proc setTranslatesAutoresizingMaskIntoConstraints*(view: Id; value: bool) =
  msgSendVoidBool(view, sel("setTranslatesAutoresizingMaskIntoConstraints:"), value)

proc disableAutoresizingMask*(view: Id) =
  setTranslatesAutoresizingMaskIntoConstraints(view, false)

# ---------------------------------------------------------------------------
# Anchor accessors
# ---------------------------------------------------------------------------

proc widthAnchor*(view: Id): Id =
  msgSend(view, sel("widthAnchor"))

proc heightAnchor*(view: Id): Id =
  msgSend(view, sel("heightAnchor"))

proc leadingAnchor*(view: Id): Id =
  msgSend(view, sel("leadingAnchor"))

proc trailingAnchor*(view: Id): Id =
  msgSend(view, sel("trailingAnchor"))

proc topAnchor*(view: Id): Id =
  msgSend(view, sel("topAnchor"))

proc bottomAnchor*(view: Id): Id =
  msgSend(view, sel("bottomAnchor"))

proc centerXAnchor*(view: Id): Id =
  msgSend(view, sel("centerXAnchor"))

proc centerYAnchor*(view: Id): Id =
  msgSend(view, sel("centerYAnchor"))

# ---------------------------------------------------------------------------
# Constraint creation
# ---------------------------------------------------------------------------

proc constraintEqualToConstant*(anchor: Id; constant: cdouble): Id =
  ## [anchor constraintEqualToConstant:constant]
  msgSend(anchor, sel("constraintEqualToConstant:"), constant)

proc constraintEqualToAnchor*(anchor, otherAnchor: Id): Id =
  ## [anchor constraintEqualToAnchor:otherAnchor]
  msgSend(anchor, sel("constraintEqualToAnchor:"), otherAnchor)

proc constraintEqualToAnchorWithConstant*(anchor, otherAnchor: Id; constant: cdouble): Id =
  ## [anchor constraintEqualToAnchor:otherAnchor constant:constant]
  {.emit: """
  `result` = ((id(*)(id, SEL, id, double))objc_msgSend)(
    (id)`anchor`, sel_registerName("constraintEqualToAnchor:constant:"),
    (id)`otherAnchor`, `constant`);
  """.}

proc constraintGreaterThanOrEqualToConstant*(anchor: Id; constant: cdouble): Id =
  msgSend(anchor, sel("constraintGreaterThanOrEqualToConstant:"), constant)

# ---------------------------------------------------------------------------
# Constraint multiplier (for proportional sizing)
# ---------------------------------------------------------------------------

proc constraintEqualToAnchorMultiplier*(anchor, otherAnchor: Id; multiplier: cdouble): Id =
  ## [anchor constraintEqualToAnchor:otherAnchor multiplier:multiplier]
  {.emit: """
  `result` = ((id(*)(id, SEL, id, double))objc_msgSend)(
    (id)`anchor`, sel_registerName("constraintEqualToAnchor:multiplier:"),
    (id)`otherAnchor`, `multiplier`);
  """.}

# ---------------------------------------------------------------------------
# Constraint activation / deactivation
# ---------------------------------------------------------------------------

proc setActive*(constraint: Id; active: bool) =
  msgSendVoidBool(constraint, sel("setActive:"), active)

proc isActive*(constraint: Id): bool =
  msgSendBool(constraint, sel("isActive"))

proc activateConstraints*(constraints: openArray[Id]) =
  ## [NSLayoutConstraint activateConstraints:array]
  let arr = newNSMutableArray(constraints.len)
  for c in constraints:
    nsArrayAddObject(arr, c)
  msgSendVoid(Id(cls("NSLayoutConstraint")), sel("activateConstraints:"), arr)
  release(arr)

proc deactivateConstraints*(constraints: openArray[Id]) =
  ## [NSLayoutConstraint deactivateConstraints:array]
  let arr = newNSMutableArray(constraints.len)
  for c in constraints:
    nsArrayAddObject(arr, c)
  msgSendVoid(Id(cls("NSLayoutConstraint")), sel("deactivateConstraints:"), arr)
  release(arr)

# ---------------------------------------------------------------------------
# Constraint properties
# ---------------------------------------------------------------------------

proc constraintConstant*(constraint: Id): cdouble =
  msgSendFloat(constraint, sel("constant"))

proc setConstraintConstant*(constraint: Id; value: cdouble) =
  msgSendVoid(constraint, sel("setConstant:"), value)

proc constraintIsActive*(constraint: Id): bool =
  msgSendBool(constraint, sel("isActive"))

# ---------------------------------------------------------------------------
# Layout forcing
# ---------------------------------------------------------------------------

proc layoutSubtreeIfNeeded*(view: Id) =
  ## Force a synchronous layout pass. Works without a window.
  msgSendVoid(view, sel("layoutSubtreeIfNeeded"))

proc needsLayout*(view: Id) =
  msgSendVoidBool(view, sel("setNeedsLayout:"), true)

# ---------------------------------------------------------------------------
# Frame reading (after layout)
# ---------------------------------------------------------------------------

proc frame*(view: Id): CGRect =
  msgSendCGRect(view, sel("frame"))

proc setFrameSize*(view: Id; width, height: cdouble) =
  {.emit: """
  CGSize sz = { `width`, `height` };
  ((void(*)(id, SEL, CGSize))objc_msgSend)(
    `view`, sel_registerName("setFrameSize:"), sz);
  """.}

proc setFrameOrigin*(view: Id; x, y: cdouble) =
  {.emit: """
  CGPoint pt = { `x`, `y` };
  ((void(*)(id, SEL, CGPoint))objc_msgSend)(
    `view`, sel_registerName("setFrameOrigin:"), pt);
  """.}

proc setFrame*(view: Id; x, y, width, height: cdouble) =
  {.emit: """
  CGRect r = { { `x`, `y` }, { `width`, `height` } };
  ((void(*)(id, SEL, CGRect))objc_msgSend)(
    `view`, sel_registerName("setFrame:"), r);
  """.}

# ---------------------------------------------------------------------------
# NSStackView layout properties
# ---------------------------------------------------------------------------

proc setAlignment*(stackView: Id; alignment: clong) =
  ## Set the stack's cross-axis alignment, an NSLayoutAttribute
  ## (AppKit's `NSLayoutConstraint.h`): top = 3, bottom = 4, leading = 5,
  ## trailing = 6, centerX = 9, centerY = 10, lastBaseline = 11,
  ## firstBaseline = 12; notAnAttribute = 0 drops the alignment
  ## constraints. A vertical stack takes leading / centerX / trailing, a
  ## horizontal one top / centerY / bottom / the baselines. Measured on
  ## macOS 26: an attribute of the other axis does not leave the stack as
  ## it is, it switches the stack's orientation, so pick the attribute
  ## from the current orientation (`stackAlignmentFor`).
  ## https://developer.apple.com/documentation/appkit/nsstackview/alignment
  msgSendVoid(stackView, sel("setAlignment:"), alignment)

proc setDistribution*(stackView: Id; distribution: clong) =
  ## NSStackViewDistribution (AppKit's `NSStackView.h`):
  ##   -1 = gravityAreas (the default)
  ##    0 = fill
  ##    1 = fillEqually
  ##    2 = fillProportionally
  ##    3 = equalSpacing
  ##    4 = equalCentering
  ## (UIKit's UIStackViewDistribution numbers the same cases differently.)
  ## https://developer.apple.com/documentation/appkit/nsstackview/distribution-swift.enum
  msgSendVoid(stackView, sel("setDistribution:"), distribution)

# ---------------------------------------------------------------------------
# Edge insets (padding) for NSStackView
# ---------------------------------------------------------------------------

proc setEdgeInsets*(view: Id; top, left, bottom, right: cdouble) =
  ## Set NSEdgeInsets on an NSStackView.
  ## Uses edgeInsets property (macOS 10.11+).
  {.emit: """
  typedef struct { double top; double left; double bottom; double right; } NSEdgeInsets;
  NSEdgeInsets insets = { `top`, `left`, `bottom`, `right` };
  ((void(*)(id, SEL, NSEdgeInsets))objc_msgSend)(
    `view`, sel_registerName("setEdgeInsets:"), insets);
  """.}

# ---------------------------------------------------------------------------
# Constraint tracking per view
# ---------------------------------------------------------------------------

type
  ConstraintSet* = object
    ## Tracks Auto Layout constraints associated with a view, keyed by
    ## CSS property name so they can be updated or deactivated.
    constraints*: Table[string, Id]

var viewConstraints: Table[pointer, ConstraintSet]

proc getConstraintSet*(view: Id): ptr ConstraintSet =
  let p = pointer(view)
  if p notin viewConstraints:
    viewConstraints[p] = ConstraintSet()
  addr viewConstraints[p]

proc hasConstraint*(view: Id; prop: string): bool =
  let p = pointer(view)
  p in viewConstraints and prop in viewConstraints[p].constraints

proc getConstraint*(view: Id; prop: string): Id =
  let p = pointer(view)
  if p in viewConstraints and prop in viewConstraints[p].constraints:
    viewConstraints[p].constraints[prop]
  else:
    NilId

proc setConstraint*(view: Id; prop: string; constraint: Id) =
  let cs = getConstraintSet(view)
  # Deactivate old constraint if exists
  if prop in cs.constraints:
    setActive(cs.constraints[prop], false)
  cs.constraints[prop] = constraint
  setActive(constraint, true)

proc removeConstraint*(view: Id; prop: string) =
  let p = pointer(view)
  if p in viewConstraints and prop in viewConstraints[p].constraints:
    setActive(viewConstraints[p].constraints[prop], false)
    viewConstraints[p].constraints.del(prop)

proc clearConstraints*(view: Id) =
  let p = pointer(view)
  if p in viewConstraints:
    for prop, c in viewConstraints[p].constraints:
      setActive(c, false)
    viewConstraints.del(p)

var
  stackGravities: Table[pointer, int]
    ## stack -> the gravity area of its children (see "CSS flexbox
    ## alignment on an NSStackView"); absent means leading.
  stackAlignItems: Table[pointer, string]
    ## stack -> its `align-items` value, re-applied when its orientation
    ## changes.

proc forgetStackLayout*(stackView: Id) =
  ## Drops the alignment state recorded for `stackView`. A new stack view
  ## may reuse a released one's address, so call it for every new stack.
  stackGravities.del(pointer(stackView))
  stackAlignItems.del(pointer(stackView))

proc resetConstraintTracking*() =
  ## Clear all constraint tracking (for test isolation).
  viewConstraints.clear()
  stackGravities.clear()
  stackAlignItems.clear()

# ---------------------------------------------------------------------------
# CSS flexbox alignment on an NSStackView
# ---------------------------------------------------------------------------
# A list (`ul` / `ol`) is an NSStackView. `justify-content` places its
# children along the stacking axis, `align-items` across it. The AppKit
# values come from the SDK headers:
#
# * NSStackViewDistribution (`NSStackView.h`): gravityAreas = -1, fill = 0,
#   fillEqually = 1, fillProportionally = 2, equalSpacing = 3,
#   equalCentering = 4.
#   https://developer.apple.com/documentation/appkit/nsstackview/distribution-swift.enum
# * NSStackViewGravity (`NSStackView.h`): top / leading = 1, center = 2,
#   bottom / trailing = 3.
#   https://developer.apple.com/documentation/appkit/nsstackview/gravity
# * NSLayoutAttribute (`NSLayoutConstraint.h`), for `alignment`: see
#   `setAlignment`.
#
# Every distribution except gravityAreas fits the first and last child
# tightly to the stack's edges, so packing the children at the start, the
# centre or the end (`flex-start`, `center`, `flex-end`) is gravityAreas
# with all children in one gravity area. `space-between` is equalSpacing.
# NSStackView has nothing that leaves space before the first child, so
# `space-around` and `space-evenly` use equalCentering (equal distances
# between the children's centres, first and last at the edges), the
# nearest it offers.
#
# `align-items` names a side of the cross axis, which is horizontal in a
# column (vertical stack) and vertical in a row, so each value maps to an
# attribute per orientation. NSStackView has no stretch alignment, and
# notAnAttribute drops the alignment constraints (the header warns the
# layout may then be ambiguous), so `stretch` (and `normal`, which behaves
# as stretch in a flex container) aligns to the start, where CSS puts a
# stretched child that has its own cross size.
# https://www.w3.org/TR/css-flexbox-1/#justify-content-property
# https://www.w3.org/TR/css-flexbox-1/#align-items-property

const
  NSStackViewDistributionGravityAreas* = -1
  NSStackViewDistributionFill* = 0
  NSStackViewDistributionFillEqually* = 1
  NSStackViewDistributionFillProportionally* = 2
  NSStackViewDistributionEqualSpacing* = 3
  NSStackViewDistributionEqualCentering* = 4

  NSStackViewGravityLeading* = 1   ## top in a vertical stack
  NSStackViewGravityCenter* = 2
  NSStackViewGravityTrailing* = 3  ## bottom in a vertical stack

  NSLayoutAttributeTop* = 3
  NSLayoutAttributeBottom* = 4
  NSLayoutAttributeLeading* = 5
  NSLayoutAttributeTrailing* = 6
  NSLayoutAttributeCenterX* = 9
  NSLayoutAttributeCenterY* = 10
  NSLayoutAttributeLastBaseline* = 11
  NSLayoutAttributeFirstBaseline* = 12

type
  JustifyMapping* = tuple[distribution: int, gravity: int]

const
  justifyContentTable = {
    "flex-start": (NSStackViewDistributionGravityAreas, NSStackViewGravityLeading),
    "start": (NSStackViewDistributionGravityAreas, NSStackViewGravityLeading),
    "normal": (NSStackViewDistributionGravityAreas, NSStackViewGravityLeading),
    "center": (NSStackViewDistributionGravityAreas, NSStackViewGravityCenter),
    "flex-end": (NSStackViewDistributionGravityAreas, NSStackViewGravityTrailing),
    "end": (NSStackViewDistributionGravityAreas, NSStackViewGravityTrailing),
    "space-between": (NSStackViewDistributionEqualSpacing, NSStackViewGravityLeading),
    "space-around": (NSStackViewDistributionEqualCentering, NSStackViewGravityLeading),
    "space-evenly": (NSStackViewDistributionEqualCentering, NSStackViewGravityLeading),
  }.toTable

  alignItemsTable = {
    "flex-start": (NSLayoutAttributeLeading, NSLayoutAttributeTop),
    "start": (NSLayoutAttributeLeading, NSLayoutAttributeTop),
    "self-start": (NSLayoutAttributeLeading, NSLayoutAttributeTop),
    "stretch": (NSLayoutAttributeLeading, NSLayoutAttributeTop),
    "normal": (NSLayoutAttributeLeading, NSLayoutAttributeTop),
    "center": (NSLayoutAttributeCenterX, NSLayoutAttributeCenterY),
    "flex-end": (NSLayoutAttributeTrailing, NSLayoutAttributeBottom),
    "end": (NSLayoutAttributeTrailing, NSLayoutAttributeBottom),
    "self-end": (NSLayoutAttributeTrailing, NSLayoutAttributeBottom),
    # Baselines exist across a row only; a column aligns to the start.
    "baseline": (NSLayoutAttributeLeading, NSLayoutAttributeFirstBaseline),
    "first baseline": (NSLayoutAttributeLeading, NSLayoutAttributeFirstBaseline),
    "last baseline": (NSLayoutAttributeLeading, NSLayoutAttributeLastBaseline),
  }.toTable

proc isVerticalStack(stackView: Id): bool =
  ## NSUserInterfaceLayoutOrientation: horizontal = 0, vertical = 1.
  msgSendInt(stackView, sel("orientation")) == 1

proc justifyContentMapping*(value: string): (bool, JustifyMapping) =
  ## The distribution and gravity area for a `justify-content` value;
  ## false for a value the table does not know.
  if value in justifyContentTable:
    let m = justifyContentTable[value]
    (true, (distribution: m[0], gravity: m[1]))
  else:
    (false, (distribution: 0, gravity: 0))

proc stackAlignmentFor*(value: string; vertical: bool): int =
  ## The NSLayoutAttribute for an `align-items` value in a vertical (or
  ## horizontal) stack; -1 for a value the table does not know.
  if value notin alignItemsTable: return -1
  let m = alignItemsTable[value]  # (column, row)
  if vertical: m[0] else: m[1]

proc stackGravity*(stackView: Id): int =
  ## The gravity area the stack's children go in (leading by default).
  stackGravities.getOrDefault(pointer(stackView), NSStackViewGravityLeading)

proc stackAddArranged*(stackView, view: Id) =
  ## Arrange `view` last in `stackView`, in the stack's gravity area. All
  ## children of a stack share one area, so its order is the arranged
  ## order. (`addArrangedSubview:` would put it in the leading area.)
  let g = stackGravity(stackView)
  if g == NSStackViewGravityLeading:
    addArrangedSubview(stackView, view)
  else:
    msgSendVoid(stackView, sel("addView:inGravity:"), view, clong(g))

proc stackInsertArranged*(stackView, view: Id; index: int) =
  ## Arrange `view` at `index` of `stackView`'s children, in the stack's
  ## gravity area (see `stackAddArranged`). A view that is already a
  ## subview keeps its place in `subviews`.
  let g = stackGravity(stackView)
  if g == NSStackViewGravityLeading:
    insertArrangedSubview(stackView, view, index)
  else:
    {.emit: """
    ((void(*)(id, SEL, id, long, long))objc_msgSend)(
      (id)`stackView`, sel_registerName("insertView:atIndex:inGravity:"),
      (id)`view`, (long)`index`, (long)`g`);
    """.}

proc setStackGravity(stackView: Id; gravity: int) =
  ## Puts the stack's children, in their order, into `gravity`.
  if stackGravity(stackView) == gravity:
    return
  stackGravities[pointer(stackView)] = gravity
  var arranged: seq[Id]
  for i in 0 ..< arrangedSubviewCount(stackView):
    arranged.add arrangedSubviewAt(stackView, i)
  # Re-arranging keeps each view a subview, at its place in `subviews`.
  for v in arranged:
    removeArrangedSubview(stackView, v)
  for v in arranged:
    stackAddArranged(stackView, v)

proc reapplyStackAlignment*(stackView: Id) =
  ## Re-applies the stack's `align-items` for its current orientation.
  ## Call it after changing the orientation.
  let value = stackAlignItems.getOrDefault(pointer(stackView), "")
  let attr = stackAlignmentFor(value, isVerticalStack(stackView))
  if attr >= 0:
    setAlignment(stackView, clong(attr))

# ---------------------------------------------------------------------------
# CSS-like style application via Auto Layout
# ---------------------------------------------------------------------------

proc applyLayoutStyle*(view: Id; prop, value: string; isStack: bool = false) =
  ## Apply a CSS-like style property via Auto Layout constraints.
  ## Call disableAutoresizingMask on the view first.
  case prop
  of "width":
    let px = try: parseFloat(value.replace("px", "").strip()) except: 0.0
    if px > 0:
      let c = constraintEqualToConstant(widthAnchor(view), px)
      setConstraint(view, "width", c)
  of "height":
    let px = try: parseFloat(value.replace("px", "").strip()) except: 0.0
    if px > 0:
      let c = constraintEqualToConstant(heightAnchor(view), px)
      setConstraint(view, "height", c)
  of "gap":
    if isStack:
      let spacing = try: parseFloat(value.replace("px", "").strip()) except: 0.0
      setSpacing(view, spacing)
  of "padding":
    if isStack:
      let px = try: parseFloat(value.replace("px", "").strip()) except: 0.0
      setEdgeInsets(view, px, px, px, px)
  of "padding-top", "padding-left", "padding-bottom", "padding-right":
    discard  # Would need per-side tracking; handled by "padding" shorthand
  of "align-items":
    # See "CSS flexbox alignment on an NSStackView".
    if isStack:
      let v = value.strip()
      if stackAlignmentFor(v, true) >= 0:
        stackAlignItems[pointer(view)] = v
        reapplyStackAlignment(view)
  of "justify-content":
    if isStack:
      let (known, m) = justifyContentMapping(value.strip())
      if known:
        setDistribution(view, clong(m.distribution))
        setStackGravity(view, m.gravity)
  of "flex":
    discard  # Handled at parent level during layout
  else:
    discard

# ---------------------------------------------------------------------------
# Pin edges helpers (for child-in-parent constraints)
# ---------------------------------------------------------------------------

proc pinEdges*(child, parent: Id; inset: cdouble = 0.0) =
  ## Pin all four edges of child to parent with optional inset.
  disableAutoresizingMask(child)
  let cTop = constraintEqualToAnchorWithConstant(topAnchor(child), topAnchor(parent), inset)
  let cLeading = constraintEqualToAnchorWithConstant(leadingAnchor(child), leadingAnchor(parent), inset)
  let cBottom = constraintEqualToAnchorWithConstant(bottomAnchor(parent), bottomAnchor(child), inset)
  let cTrailing = constraintEqualToAnchorWithConstant(trailingAnchor(parent), trailingAnchor(child), inset)
  activateConstraints([cTop, cLeading, cBottom, cTrailing])

proc pinToParentWithPadding*(child, parent: Id; top, left, bottom, right: cdouble) =
  ## Pin child edges to parent with per-side padding.
  disableAutoresizingMask(child)
  let cTop = constraintEqualToAnchorWithConstant(topAnchor(child), topAnchor(parent), top)
  let cLeading = constraintEqualToAnchorWithConstant(leadingAnchor(child), leadingAnchor(parent), left)
  let cBottom = constraintEqualToAnchorWithConstant(bottomAnchor(parent), bottomAnchor(child), bottom)
  let cTrailing = constraintEqualToAnchorWithConstant(trailingAnchor(parent), trailingAnchor(child), right)
  activateConstraints([cTop, cLeading, cBottom, cTrailing])
