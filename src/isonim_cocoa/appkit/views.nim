## AppKit view wrappers — NSView, NSTextField, NSButton, NSStackView, NSImageView.

import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation

{.passL: "-framework AppKit".}

# ---------------------------------------------------------------------------
# Bool-argument msgSend (needed for setHidden:, setEditable:, etc.)
# ---------------------------------------------------------------------------

{.emit: """
#define nim_msg_void_1_bool  ((void(*)(id, SEL, _Bool))objc_msgSend)
#define nim_msg_void_1_int   ((void(*)(id, SEL, int))objc_msgSend)
""".}

proc msgSendVoidBool*(self: Id; op: Sel; a1: bool)
  {.importc: "nim_msg_void_1_bool", header: objcSendH.}

proc msgSendVoidInt*(self: Id; op: Sel; a1: cint)
  {.importc: "nim_msg_void_1_int", header: objcSendH.}

# ---------------------------------------------------------------------------
# NSView
# ---------------------------------------------------------------------------

proc addSubview*(parent, child: Id) =
  msgSendVoid(parent, sel("addSubview:"), child)

{.emit: """
#define nim_msg_void_id_long_id  ((void(*)(id, SEL, id, long, id))objc_msgSend)
""".}

proc msgSendVoidIdLongId(self: Id; op: Sel; a1: Id; a2: clong; a3: Id)
  {.importc: "nim_msg_void_id_long_id", header: objcSendH.}

const NSWindowBelow = clong(-1)
  ## `NSWindowOrderingMode.NSWindowBelow`: place a view just below
  ## (before, in `subviews` order) the one it is positioned relative to.

proc addSubviewBelow*(parent, child, sibling: Id) =
  ## Adds `child` to `parent`'s subviews immediately before `sibling`
  ## (`-[NSView addSubview:positioned:relativeTo:]` with `NSWindowBelow`).
  ## A view already in another superview is moved. `sibling` must be a
  ## subview of `parent`.
  ## https://developer.apple.com/documentation/appkit/nsview/addsubview(_:positioned:relativeto:)
  msgSendVoidIdLongId(parent, sel("addSubview:positioned:relativeTo:"),
                      child, NSWindowBelow, sibling)

proc removeFromSuperview*(view: Id) =
  msgSendVoid(view, sel("removeFromSuperview"))

proc superview*(view: Id): Id =
  msgSend(view, sel("superview"))

proc subviews*(view: Id): Id =
  msgSend(view, sel("subviews"))

proc subviewCount*(view: Id): int =
  let subs = subviews(view)
  if subs.isNil: 0
  else: nsArrayCount(subs)

proc subviewAtIndex*(view: Id; index: int): Id =
  nsArrayObjectAtIndex(subviews(view), index)

proc setHidden*(view: Id; hidden: bool) =
  msgSendVoidBool(view, sel("setHidden:"), hidden)

proc isHidden*(view: Id): bool =
  msgSendBool(view, sel("isHidden"))

proc setWantsLayer*(view: Id; wants: bool = true) =
  msgSendVoidBool(view, sel("setWantsLayer:"), wants)

proc layer*(view: Id): Id =
  msgSend(view, sel("layer"))

proc setNeedsDisplay*(view: Id) =
  msgSendVoidBool(view, sel("setNeedsDisplay:"), true)

proc setLayerBackgroundColor*(view: Id; red, green, blue: cdouble;
                              alpha: cdouble = 1.0) =
  ## Fill `view`'s backing layer with an sRGB colour (components 0..1). The
  ## view must be layer-backed (`setWantsLayer`); otherwise it has no layer
  ## and this does nothing. A plain NSView draws nothing, so this is how a
  ## container shows where layout put it.
  ## https://developer.apple.com/documentation/quartzcore/calayer/backgroundcolor
  {.emit: """
  id layer = ((id(*)(id, SEL))objc_msgSend)((id)`view`, sel_registerName("layer"));
  if (layer) {
    id colour = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
      (id)objc_getClass("NSColor"),
      sel_registerName("colorWithSRGBRed:green:blue:alpha:"),
      `red`, `green`, `blue`, `alpha`);
    void* cg = ((void*(*)(id, SEL))objc_msgSend)(colour, sel_registerName("CGColor"));
    ((void(*)(id, SEL, void*))objc_msgSend)(layer, sel_registerName("setBackgroundColor:"), cg);
  }
  """.}

# ---------------------------------------------------------------------------
# NSTextField (labels and text input)
# ---------------------------------------------------------------------------

proc newNSTextField*(): Id =
  allocInit("NSTextField")

proc newNSLabel*(text: string = ""): Id =
  result = allocInit("NSTextField")
  let nsText = toNSString(text)
  msgSendVoid(result, sel("setStringValue:"), nsText)
  msgSendVoidBool(result, sel("setEditable:"), false)
  msgSendVoidBool(result, sel("setBezeled:"), false)
  msgSendVoidBool(result, sel("setDrawsBackground:"), false)
  release(nsText)

proc stringValue*(textField: Id): string =
  toNimString(msgSend(textField, sel("stringValue")))

proc setStringValue*(textField: Id; value: string) =
  let nsStr = toNSString(value)
  msgSendVoid(textField, sel("setStringValue:"), nsStr)
  release(nsStr)

proc setEditable*(textField: Id; editable: bool) =
  msgSendVoidBool(textField, sel("setEditable:"), editable)

proc setPlaceholder*(textField: Id; placeholder: string) =
  let nsStr = toNSString(placeholder)
  msgSendVoid(textField, sel("setPlaceholderString:"), nsStr)
  release(nsStr)

proc setFontSize*(textField: Id; size: cdouble) =
  let font = msgSend(Id(cls("NSFont")), sel("systemFontOfSize:"), size)
  msgSendVoid(textField, sel("setFont:"), font)

# ---------------------------------------------------------------------------
# NSButton
# ---------------------------------------------------------------------------

proc newNSButton*(title: string = ""): Id =
  result = allocInit("NSButton")
  msgSendVoidInt(result, sel("setBezelStyle:"), 1)  # NSBezelStyleRounded
  if title.len > 0:
    let nsTitle = toNSString(title)
    msgSendVoid(result, sel("setTitle:"), nsTitle)
    release(nsTitle)

proc buttonTitle*(button: Id): string =
  toNimString(msgSend(button, sel("title")))

proc setButtonTitle*(button: Id; title: string) =
  let nsTitle = toNSString(title)
  msgSendVoid(button, sel("setTitle:"), nsTitle)
  release(nsTitle)

proc setEnabled*(control: Id; enabled: bool) =
  msgSendVoidBool(control, sel("setEnabled:"), enabled)

# ---------------------------------------------------------------------------
# NSStackView
# ---------------------------------------------------------------------------

proc newNSStackView*(orientation: int = 1): Id =
  ## orientation: 0 = horizontal, 1 = vertical
  result = allocInit("NSStackView")
  msgSendVoidInt(result, sel("setOrientation:"), cint(orientation))

proc addArrangedSubview*(stackView, view: Id) =
  msgSendVoid(stackView, sel("addArrangedSubview:"), view)

proc insertArrangedSubview*(stackView, view: Id; index: int) =
  msgSendVoid(stackView, sel("insertArrangedSubview:atIndex:"), view, clong(index))

proc removeArrangedSubview*(stackView, view: Id) =
  msgSendVoid(stackView, sel("removeArrangedSubview:"), view)

proc arrangedSubviews*(stackView: Id): Id =
  msgSend(stackView, sel("arrangedSubviews"))

proc arrangedSubviewCount*(stackView: Id): int =
  nsArrayCount(arrangedSubviews(stackView))

proc arrangedSubviewAt*(stackView: Id; index: int): Id =
  ## The arranged subview at `index` (0-based, in arrangement order).
  nsArrayObjectAtIndex(arrangedSubviews(stackView), index)

proc arrangedSubviewIndex*(stackView, view: Id): int =
  ## Position of `view` in `stackView`'s `arrangedSubviews`, compared by
  ## identity, or -1 when it is not arranged. A linear scan rather than
  ## `indexOfObjectIdenticalTo:` keeps `NSNotFound` (NSIntegerMax) out of
  ## the Nim side.
  let arranged = arrangedSubviews(stackView)
  for i in 0 ..< nsArrayCount(arranged):
    if pointer(nsArrayObjectAtIndex(arranged, i)) == pointer(view):
      return i
  -1

proc translatesAutoresizingMask*(view: Id): bool =
  ## `-[NSView translatesAutoresizingMaskIntoConstraints]`: whether Auto
  ## Layout derives the view's position and size from its frame.
  ## `addArrangedSubview:` turns it off for the arranged view.
  ## https://developer.apple.com/documentation/appkit/nsview/translatesautoresizingmaskintoconstraints
  msgSendBool(view, sel("translatesAutoresizingMaskIntoConstraints"))

proc setSpacing*(stackView: Id; spacing: cdouble) =
  msgSendVoid(stackView, sel("setSpacing:"), spacing)

proc setStackOrientation*(stackView: Id; horizontal: bool) =
  msgSendVoidInt(stackView, sel("setOrientation:"), cint(if horizontal: 0 else: 1))

# ---------------------------------------------------------------------------
# NSImageView
# ---------------------------------------------------------------------------

proc newNSImageView*(): Id =
  allocInit("NSImageView")
