## CocoaRenderer — implements IsoNim's RendererBackend backed by AppKit/UIKit.
##
## Maps HTML-like tags to native Cocoa views, CSS-like styles to view
## properties, and events to target-action / gesture recognizer callbacks.
## Uses the ObjC runtime's C ABI directly from Nim — no Rust shim needed.

import std/[tables, strutils]
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim/theming/theme
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/autolayout
import isonim_cocoa/appkit/scrollview
import isonim_cocoa/appkit/tableview
import isonim_cocoa/appkit/textcontrols
import isonim_cocoa/appkit/selectioncontrols
import isonim_cocoa/appkit/dialogs
import isonim_cocoa/appkit/navigation
import isonim_cocoa/appkit/progress
import isonim_cocoa/appkit/media
import isonim_cocoa/appkit/accessibility

export objc_runtime.Id

type
  CocoaRenderer* = object
    ## Renderer backend that creates and manipulates AppKit views.

  CocoaElement* = Id
    ## An element handle is just an ObjC object (NSView subclass).

# ===========================================================================
# Internal element metadata
# ===========================================================================
# We track parent-child relationships and element metadata in Nim-side tables
# since NSView's subview model doesn't map 1:1 to our virtual tree
# (e.g., text nodes need special handling).

type
  ElementKind = enum
    ekView       # NSView container
    ekText       # NSTextField in label mode (text node)
    ekButton     # NSButton
    ekInput      # NSTextField in editable mode
    ekStack      # NSStackView
    ekImage      # NSImageView
    ekScroll     # NSScrollView
    ekVirtualList # NSTableView
    ekLabel      # NSTextField label (for span, p, h1, etc.)
    ekTextArea   # NSTextView (in NSScrollView)
    ekSearch     # NSSearchField
    ekSecureInput # NSSecureTextField
    ekSwitch     # NSSwitch
    ekSlider     # NSSlider
    ekSelect     # NSPopUpButton
    ekSegmented  # NSSegmentedControl
    ekDatePicker # NSDatePicker
    ekStepper    # NSStepper
    ekModal      # Modal container (Nim-side state machine)
    ekActionSheet # NSMenu-backed action sheet
    ekTabView    # NSTabView
    ekSplitView  # NSSplitView
    ekToolbar    # NSToolbar (Nim-managed items)
    ekDrawer     # NSView with DrawerState
    ekNavStack   # NSView with NavStackState
    ekProgress   # NSProgressIndicator (determinate)
    ekSpinner    # NSProgressIndicator (indeterminate)
    ekBadge      # Composite badge view
    ekWebView    # WKWebView
    ekVideo      # AVPlayer
    ekMapView    # MKMapView

  ElementInfo = object
    kind: ElementKind
    tag: string
    parent: CocoaElement
    children: seq[CocoaElement]
    attributes: Table[string, string]     # attribute name -> value
    eventCallbacks: Table[string, int32]  # event name -> callback ID
    modalState: ModalState                # only used for ekModal
    drawerState: DrawerState              # only used for ekDrawer
    drawerEdge: DrawerEdge                # only used for ekDrawer
    navStackState: NavStackState          # only used for ekNavStack
    hasExplicitBackground*: bool          # true once setStyle("background-color", …) ran
    hasSizeConstraint: bool               # a width/height style installed a constraint
    externallyLaidOut: bool               # frames come from outside; see setExternallyLaidOut
    ownText: string                       # an `option`'s own text (setTextContent); see optionLabel
    selectedness: bool                    # an `option`'s selectedness while in no select; see attachOption

var elements: Table[pointer, ElementInfo]

proc info(e: CocoaElement): ptr ElementInfo =
  let p = pointer(e)
  if p in elements:
    addr elements[p]
  else:
    nil

proc ensureInfo(e: CocoaElement; kind: ElementKind; tag: string): ptr ElementInfo =
  let p = pointer(e)
  if p notin elements:
    elements[p] = ElementInfo(kind: kind, tag: tag, parent: CocoaElement(Id(nil)))
  addr elements[p]

# ===========================================================================
# Tag mapping: HTML tags -> AppKit view types
# ===========================================================================

const tagMap = {
  # Generic containers -> NSView
  "div": ekView, "section": ekView, "article": ekView, "main": ekView,
  "aside": ekView, "nav": ekView, "header": ekView, "footer": ekView,
  "form": ekView, "details": ekView, "fieldset": ekView,

  # Text elements -> NSTextField (label mode)
  "span": ekLabel, "p": ekLabel, "label": ekLabel,
  "h1": ekLabel, "h2": ekLabel, "h3": ekLabel,
  "h4": ekLabel, "h5": ekLabel, "h6": ekLabel,

  # Interactive
  "button": ekButton,
  "input": ekInput,

  # Lists -> NSStackView (vertical)
  "ul": ekStack, "ol": ekStack,
  "li": ekView,

  # Media
  "img": ekImage,

  # Scroll & virtualization
  "scroll-view": ekScroll,
  "virtual-list": ekVirtualList,

  # Rich text & search
  "textarea": ekTextArea,
  "search": ekSearch,

  # Selection controls
  # M-EVP-14 Wave V: route ``<switch>`` / ``<toggle>`` to ekButton
  # rather than ekSwitch. macOS Sonoma's NSSwitch silently ignores
  # ``-[NSSwitch setOnTintColor:]`` (Wave T-8 confirmed the selector
  # exists but doesn't actually retint the on-state pill), so we can
  # never paint the IsoNim brand indigo on a real NSSwitch. The
  # bezel-less NSButton branch (see ``background-color`` style
  # handler below) honours leaf-driven ``background-color`` +
  # ``color`` directly on the view's CALayer, which the cocoa
  # capture adapter renders verbatim. The createElement path adds
  # pill styling (radius 11, bezel-less, dark muted off-state) so a
  # plain ``<switch>`` reads as a toggle pill out of the box; the
  # ``checked`` attribute handler flips the layer fill between the
  # accent colour and the muted off-tone.
  "switch": ekButton, "toggle": ekButton,
  "slider": ekSlider, "range": ekSlider,
  "select": ekSelect,
  "segmented": ekSegmented,
  "date-picker": ekDatePicker,
  "stepper": ekStepper,

  # Dialogs & modals
  "modal": ekModal,
  "action-sheet": ekActionSheet,

  # Navigation & layout containers
  "tab-view": ekTabView,
  "split-view": ekSplitView,
  "toolbar": ekToolbar,
  "drawer": ekDrawer,
  "nav-stack": ekNavStack,

  # Progress, activity & badges
  "progress": ekProgress,
  "spinner": ekSpinner, "activity-indicator": ekSpinner,
  "badge": ekBadge,

  # Web, media & maps
  "web-view": ekWebView,
  "video": ekVideo,
  "map-view": ekMapView,
}.toTable

proc createNativeView(kind: ElementKind; tag: string): CocoaElement =
  case kind
  of ekView:
    result = CocoaElement(allocInit("NSView"))
    setWantsLayer(Id(result))
  of ekText, ekLabel:
    result = CocoaElement(newNSLabel())
    setWantsLayer(Id(result))
  of ekButton:
    result = CocoaElement(newNSButton())
  of ekInput:
    result = CocoaElement(newNSTextField())
  of ekStack:
    result = CocoaElement(newNSStackView(1))  # vertical by default
    setWantsLayer(Id(result))
    forgetStackLayout(Id(result))
  of ekImage:
    result = CocoaElement(newNSImageView())
    setWantsLayer(Id(result))
  of ekScroll:
    result = CocoaElement(newNSScrollView())
  of ekTextArea:
    result = CocoaElement(newNSTextView(300, 100))
    setWantsLayer(Id(result))
  of ekSearch:
    result = CocoaElement(newNSSearchField())
    setWantsLayer(Id(result))
  of ekSecureInput:
    result = CocoaElement(newNSSecureTextField())
    setWantsLayer(Id(result))
  of ekVirtualList:
    # Create a basic NSTableView with no-op datasource; real datasource
    # should be attached via setAttribute or direct API.
    let (table, _) = newNSTableView(
      proc(): int = 0,
      proc(row: int): Id = NilId
    )
    result = CocoaElement(table)
  of ekSwitch:
    result = CocoaElement(newNSSwitch())
  of ekSlider:
    result = CocoaElement(newNSSlider(0.0, 100.0, 50.0))
  of ekSelect:
    result = CocoaElement(newNSPopUpButton(@[]))
    # M-EVP-14 Wave-X (X-6 fix): force the dark Aqua appearance on
    # the NSPopUpButton instance. Without this the system control
    # paints with the user's effective appearance (typically light
    # when no NSWindow is in play, e.g. the offscreen capture path),
    # leaving the popup as a white pill with near-black text inside
    # the dark task-app / settings-app palette. Wave-X-6 reviewer
    # flagged this as "AppKit popups forced light-mode" inside the
    # dark chrome. Setting ``-setAppearance:`` to NSAppearanceNameDarkAqua
    # binds the pop-up to the dark trait collection so the rendered
    # bezel + the menu both honour the dark palette.
    let popUpView = Id(result)
    {.emit: """
    if (((BOOL(*)(id, SEL, id))objc_msgSend)(
          (id)`popUpView`, sel_registerName("respondsToSelector:"),
          sel_registerName("setAppearance:"))) {
      id darkName = ((id(*)(id, SEL, const char*))objc_msgSend)(
        (id)objc_getClass("NSString"),
        sel_registerName("stringWithUTF8String:"),
        "NSAppearanceNameDarkAqua");
      id darkAppearance = ((id(*)(id, SEL, id))objc_msgSend)(
        (id)objc_getClass("NSAppearance"),
        sel_registerName("appearanceNamed:"), darkName);
      if (darkAppearance) {
        ((void(*)(id, SEL, id))objc_msgSend)(
          (id)`popUpView`, sel_registerName("setAppearance:"),
          darkAppearance);
      }
    }
    """.}
  of ekSegmented:
    result = CocoaElement(newNSSegmentedControl(@[]))
  of ekDatePicker:
    result = CocoaElement(newNSDatePicker())
  of ekStepper:
    result = CocoaElement(newNSStepper(0.0, 100.0, 0.0, 1.0))
  of ekModal:
    # Modal is a plain NSView container; state is tracked Nim-side
    result = CocoaElement(allocInit("NSView"))
    setWantsLayer(Id(result))
    setHidden(Id(result), true)  # hidden by default
  of ekActionSheet:
    # Action sheet backed by an NSMenu
    result = CocoaElement(newNSMenu())
  of ekTabView:
    result = CocoaElement(newNSTabView())
  of ekSplitView:
    result = CocoaElement(newNSSplitView(vertical = true))
  of ekToolbar:
    # Toolbar items are Nim-managed; create a plain NSView as container
    result = CocoaElement(allocInit("NSView"))
    setWantsLayer(Id(result))
  of ekDrawer:
    result = CocoaElement(allocInit("NSView"))
    setWantsLayer(Id(result))
  of ekNavStack:
    result = CocoaElement(allocInit("NSView"))
    setWantsLayer(Id(result))
  of ekProgress:
    result = CocoaElement(newNSProgressIndicator(determinate = true))
  of ekSpinner:
    result = CocoaElement(newNSSpinner())
  of ekBadge:
    result = CocoaElement(newBadge(0))
  of ekWebView:
    result = CocoaElement(newWKWebView(300, 300))
  of ekVideo:
    result = CocoaElement(newAVPlayer())
  of ekMapView:
    result = CocoaElement(newMKMapView())

# ===========================================================================
# Event callback bridge
# ===========================================================================

var callbackTable*: Table[int32, proc()]
var nextCallbackId*: int32 = 1

proc registerCallback*(handler: proc()): int32 =
  let id = nextCallbackId
  inc nextCallbackId
  callbackTable[id] = handler
  id

proc removeCallback*(id: int32) =
  callbackTable.del(id)

proc resetCallbacks*() =
  callbackTable.clear()
  nextCallbackId = 1

# Dynamic ObjC class for handling target-action callbacks
var nimCallbackClass: Class

proc callbackAction(self: Id; cmd: Sel) {.cdecl.} =
  ## ObjC method called when a button is clicked or action fires.
  ## Reads the callback ID from the "nimCallbackId" ivar and dispatches.
  var rawId: pointer
  discard object_getInstanceVariable(self, "nimCallbackId".cstring, addr rawId)
  let cbId = cast[int32](cast[int](rawId))
  if cbId in callbackTable:
    callbackTable[cbId]()

proc ensureCallbackClass() =
  if nimCallbackClass.isNil:
    nimCallbackClass = objc_allocateClassPair(cls("NSObject"), "NimCallbackTarget".cstring)
    discard class_addIvar(nimCallbackClass, "nimCallbackId".cstring,
                          csize_t(sizeof(pointer)), uint8(3), "^v".cstring)
    discard class_addMethod(nimCallbackClass, sel("callbackAction:"),
                            cast[Imp](callbackAction), "v@:@".cstring)
    objc_registerClassPair(nimCallbackClass)

proc newCallbackTarget*(callbackId: int32): Id =
  ## Create an ObjC object that dispatches to the given callback ID.
  ensureCallbackClass()
  result = msgSend(msgSend(Id(nimCallbackClass), sel("alloc")), sel("init"))
  discard object_setInstanceVariable(result, "nimCallbackId".cstring,
                                      cast[pointer](cast[int](callbackId)))

# ===========================================================================
# Style property mapping
# ===========================================================================

proc resolveStyleValue*(prop, value: string): string =
  ## Resolve semantic theme tokens to concrete values.
  ## For color properties, try themeColor lookup.
  ## For spacing/radius properties, try numeric theme lookup.
  ## Returns the original value if no theme resolution applies.
  case prop
  of "background-color", "color", "border-color":
    let themed = themeColor(value)
    if themed != "": themed else: value
  of "padding", "margin", "gap":
    let sp = themeSpacing(value)
    if sp >= 0: $sp else: value
  of "border-radius":
    let r = themeRadius(value)
    if r >= 0: $r else: value
  else:
    value

# Forward declaration: applyStyle's switch-as-button branch may
# re-fire the ``checked`` attribute handler when the leaf sets the
# accent colour after the on-state has already been latched.
proc applyAttribute(elem: CocoaElement; name, value: string)

# M-EVP-14 Wave V: ``<switch>`` and ``<toggle>`` re-route to ekButton
# but keep the switch semantics. Shared helper used by both the
# style and attribute handlers.
proc isSwitchTag(tag: string): bool {.inline.} =
  tag == "switch" or tag == "toggle"

proc applyStyle(elem: CocoaElement; prop, value: string) =
  let resolved = resolveStyleValue(prop, value)
  let view = Id(elem)
  let inf = info(elem)
  let isStack = inf != nil and inf.kind == ekStack
  case prop
  of "display":
    if value == "none":
      setHidden(view, true)
    else:
      setHidden(view, false)
  of "width", "height":
    disableAutoresizingMask(view)
    if inf != nil:
      inf.hasSizeConstraint = true
    applyLayoutStyle(view, prop, value, isStack)
  of "padding":
    if isStack:
      applyLayoutStyle(view, prop, resolved, isStack = true)
  of "align-items":
    if isStack:
      applyLayoutStyle(view, prop, value, isStack = true)
  of "justify-content":
    if isStack:
      applyLayoutStyle(view, prop, value, isStack = true)
  of "gap":
    if isStack:
      applyLayoutStyle(view, prop, resolved, isStack = true)
  of "background-color":
    setWantsLayer(view)
    let (r, g, b, a) = parseHexColor(resolved)
    # Create CGColor and set on layer
    let colorSpace = msgSend(Id(cls("NSColorSpace")), sel("sRGBColorSpace"))
    # Use NSColor then get CGColor
    {.emit: """
    id nsColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
      (id)objc_getClass("NSColor"),
      sel_registerName("colorWithRed:green:blue:alpha:"),
      `r`, `g`, `b`, `a`);
    id layer = ((id(*)(id, SEL))objc_msgSend)(`view`, sel_registerName("layer"));
    if (layer) {
      void* cgColor = ((void*(*)(id, SEL))objc_msgSend)(nsColor, sel_registerName("CGColor"));
      ((void(*)(id, SEL, void*))objc_msgSend)(layer, sel_registerName("setBackgroundColor:"), cgColor);
    }
    """.}
    # M-EVP-14 round-3: signal to the headless-capture adapter that
    # this view already has a leaf-driven background colour. The
    # adapter's vertical-stack layout pass uses this flag to skip
    # its neutral-tint default and let the explicit colour win.
    if inf != nil:
      inf.hasExplicitBackground = true
    # M-EVP-14 round-5: NSButton's default bordered bezel paints the
    # system gray/white button chrome *on top* of the layer's
    # ``backgroundColor`` — so the leaf's accent colour (e.g. the
    # task_app Add Task button's ``#7c7aed`` indigo) ends up hidden
    # behind the AppKit bezel and the headless capture shows a flat
    # white button instead. NSTextField's default bezel is the same
    # story (white field bezel hides the layer fill). When the leaf
    # explicitly picks a brand colour we drop the bezel for those
    # control kinds so the layer fill becomes the visible surface.
    # We also paint the label / text foreground white for buttons
    # since the typical accent palette is dark-indigo + white text.
    if inf != nil and inf.kind in {ekButton, ekInput, ekSearch, ekSecureInput}:
      {.emit: """
      // NSButton: drop the bordered bezel so the layer's
      // backgroundColor shows through. NSTextField: same.
      ((void(*)(id, SEL, BOOL))objc_msgSend)(
        (id)`view`, sel_registerName("setBordered:"), NO);
      // NSTextField (and its subclasses): make sure the field
      // doesn't paint a white background over our layer fill.
      if (((BOOL(*)(id, SEL, id))objc_msgSend)(
            (id)`view`, sel_registerName("respondsToSelector:"),
            sel_registerName("setDrawsBackground:"))) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(
          (id)`view`, sel_registerName("setDrawsBackground:"), NO);
      }
      """.}
      if inf.kind == ekButton:
        {.emit: """
        // Button titles default to system text colour (dark grey on
        // light bezel). Once the bezel is gone the accent fill
        // becomes the background and the title needs to read on it
        // — white is the safe default for the dark-indigo palette
        // the task_app uses.
        id whiteTitle = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
          (id)objc_getClass("NSColor"),
          sel_registerName("colorWithRed:green:blue:alpha:"),
          1.0, 1.0, 1.0, 1.0);
        // Build an NSAttributedString { foregroundColor: white } from
        // the button's current title so the colour cascades into the
        // bezel-less label.
        id curTitle = ((id(*)(id, SEL))objc_msgSend)(
          (id)`view`, sel_registerName("title"));
        if (curTitle) {
          id attrKey = ((id(*)(id, SEL, const char*))objc_msgSend)(
            (id)objc_getClass("NSString"),
            sel_registerName("stringWithUTF8String:"),
            "NSColor");
          id dict = ((id(*)(id, SEL, id, id))objc_msgSend)(
            (id)objc_getClass("NSDictionary"),
            sel_registerName("dictionaryWithObject:forKey:"),
            whiteTitle, attrKey);
          id attrStr = ((id(*)(id, SEL, id, id))objc_msgSend)(
            ((id(*)(id, SEL))objc_msgSend)(
              (id)objc_getClass("NSAttributedString"),
              sel_registerName("alloc")),
            sel_registerName("initWithString:attributes:"),
            curTitle, dict);
          if (((BOOL(*)(id, SEL, id))objc_msgSend)(
                (id)`view`, sel_registerName("respondsToSelector:"),
                sel_registerName("setAttributedTitle:"))) {
            ((void(*)(id, SEL, id))objc_msgSend)(
              (id)`view`, sel_registerName("setAttributedTitle:"), attrStr);
          }
        }
        """.}
  of "color":
    if inf != nil and inf.kind in {ekText, ekLabel, ekInput, ekSearch, ekSecureInput}:
      let (r, g, b, a) = parseHexColor(resolved)
      {.emit: """
      id nsColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        (id)objc_getClass("NSColor"),
        sel_registerName("colorWithRed:green:blue:alpha:"),
        `r`, `g`, `b`, `a`);
      ((void(*)(id, SEL, id))objc_msgSend)(`view`, sel_registerName("setTextColor:"), nsColor);
      """.}
    elif inf != nil and inf.kind == ekSwitch:
      # M-EVP-14 Wave T (T-8 fix): tint NSSwitch's on-state colour
      # via ``-[NSSwitch setOnTintColor:]`` (the macOS analog of
      # UISwitch's ``onTintColor`` we already wire for ekSwitch on
      # iOS). Without this the switch paints in the system accent
      # (typically system-blue / teal on Sonoma), which the round-12
      # reviewer flagged as competing with the IsoNim brand indigo
      # ``#7c7aed`` used elsewhere on the page.
      #
      # ``setOnTintColor:`` is an undocumented but stable AppKit
      # selector on NSSwitch since macOS 10.15. We probe with
      # ``respondsToSelector:`` so older releases (where the switch
      # falls back to the system accent) degrade gracefully without
      # raising an unknown-selector exception.
      let (r, g, b, a) = parseHexColor(resolved)
      {.emit: """
      id nsColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        (id)objc_getClass("NSColor"),
        sel_registerName("colorWithRed:green:blue:alpha:"),
        `r`, `g`, `b`, `a`);
      SEL setOnTintSel = sel_registerName("setOnTintColor:");
      if (((BOOL(*)(id, SEL, SEL))objc_msgSend)(
            (id)`view`, sel_registerName("respondsToSelector:"),
            setOnTintSel)) {
        ((void(*)(id, SEL, id))objc_msgSend)(
          (id)`view`, setOnTintSel, nsColor);
      }
      """.}
    elif inf != nil and inf.kind == ekButton and isSwitchTag(inf.tag):
      # M-EVP-14 Wave V: ``<switch>`` re-routes to ekButton, but the
      # settings_app / task_app leaves still call
      # ``setStyle("color", "#7c7aed")`` to pin the IsoNim brand
      # indigo as the on-state tint (the historical NSSwitch
      # ``setOnTintColor:`` path). Stash the accent on the element
      # so the ``checked`` handler can paint it as the layer fill
      # when the toggle flips on, and apply it eagerly here if the
      # element is already in the on-state.
      inf.attributes["data-accent-color"] = resolved
      let isOnNow = inf.attributes.getOrDefault("checked", "") == "true"
      if isOnNow:
        applyAttribute(elem, "checked", "true")
  of "font-size":
    if inf != nil and inf.kind in {ekText, ekLabel, ekInput, ekSearch, ekSecureInput}:
      let size = try: parseFloat(value.replace("px", "").strip()) except: 13.0
      setFontSize(view, size)
  of "flex-direction":
    if isStack:
      let horizontal = value in ["row", "row-reverse"]
      setStackOrientation(view, horizontal)
      # align-items names a side of the cross axis, which has just turned.
      reapplyStackAlignment(view)
  of "opacity":
    let alpha = try: parseFloat(value) except: 1.0
    {.emit: """
    ((void(*)(id, SEL, double))objc_msgSend)(`view`, sel_registerName("setAlphaValue:"), `alpha`);
    """.}
  of "border-radius":
    setWantsLayer(view)
    let radius = try: parseFloat(resolved.replace("px", "").strip()) except: 0.0
    {.emit: """
    id layer = ((id(*)(id, SEL))objc_msgSend)(`view`, sel_registerName("layer"));
    if (layer) {
      ((void(*)(id, SEL, double))objc_msgSend)(layer, sel_registerName("setCornerRadius:"), `radius`);
    }
    """.}
  of "border-color":
    setWantsLayer(view)
    let (r, g, b, a) = parseHexColor(resolved)
    {.emit: """
    id nsColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
      (id)objc_getClass("NSColor"),
      sel_registerName("colorWithRed:green:blue:alpha:"),
      `r`, `g`, `b`, `a`);
    id layer = ((id(*)(id, SEL))objc_msgSend)(`view`, sel_registerName("layer"));
    if (layer) {
      void* cgColor = ((void*(*)(id, SEL))objc_msgSend)(nsColor, sel_registerName("CGColor"));
      ((void(*)(id, SEL, void*))objc_msgSend)(layer, sel_registerName("setBorderColor:"), cgColor);
      ((void(*)(id, SEL, double))objc_msgSend)(layer, sel_registerName("setBorderWidth:"), 1.5);
    }
    """.}
  of "overflow":
    if inf != nil and inf.kind == ekScroll:
      case value
      of "hidden":
        setHasVerticalScroller(view, false)
        setHasHorizontalScroller(view, false)
      of "scroll", "auto":
        setHasVerticalScroller(view, true)
        setHasHorizontalScroller(view, true)
      of "scroll-y":
        setHasVerticalScroller(view, true)
        setHasHorizontalScroller(view, false)
      of "scroll-x":
        setHasVerticalScroller(view, false)
        setHasHorizontalScroller(view, true)
      else:
        discard
  else:
    discard  # Unknown style property — ignore

# ===========================================================================
# Attribute mapping
# ===========================================================================

proc applyAttribute(elem: CocoaElement; name, value: string) =
  let view = Id(elem)
  let inf = info(elem)
  case name
  of "disabled":
    setEnabled(view, value != "true" and value != "disabled" and value != "")
  of "placeholder":
    if inf != nil and inf.kind in {ekInput, ekSearch, ekSecureInput}:
      setPlaceholder(view, value)
  of "type":
    if inf != nil and inf.kind == ekInput and value == "password":
      # Convert to secure text field by tracking the type attribute.
      # The actual NSSecureTextField is created if needed.
      inf.kind = ekSecureInput
  of "value":
    if inf != nil and inf.kind in {ekInput, ekLabel, ekText, ekSearch, ekSecureInput}:
      setStringValue(view, value)
    elif inf != nil and inf.kind == ekSlider:
      let v = try: parseFloat(value) except: 0.0
      setSliderValue(view, v)
    elif inf != nil and inf.kind == ekStepper:
      let v = try: parseFloat(value) except: 0.0
      setStepperValue(view, v)
    elif inf != nil and inf.kind == ekProgress:
      let v = try: parseFloat(value) except: 0.0
      # Interpret as fraction 0..1, scale to maxValue
      let maxVal = progressMaxValue(view)
      setProgressValue(view, v * maxVal)
  of "animating":
    if inf != nil and inf.kind == ekSpinner:
      if value == "true":
        startSpinner(view)
      else:
        stopSpinner(view)
  of "count":
    if inf != nil and inf.kind == ekBadge:
      let c = try: parseInt(value) except: 0
      setBadgeCount(view, c)
  of "checked":
    if inf != nil and inf.kind == ekSwitch:
      setSwitchState(view, value == "true" or value == "checked")
    elif inf != nil and inf.kind == ekButton and isSwitchTag(inf.tag):
      # M-EVP-14 Wave V: paint the switch-as-button pill state. ON
      # uses the leaf-supplied accent (stashed in
      # ``data-accent-color`` by the ``color`` style handler, fallback
      # IsoNim indigo ``#7c7aed``); OFF uses the muted dark
      # ``#3a3a40``. We also drop a white ``●`` thumb glyph for the
      # on-state so the pill reads as a switch at preview scale and
      # carries a positive visual signal in screenshots.
      let isOn = value == "true" or value == "checked"
      let accentHex = inf.attributes.getOrDefault("data-accent-color",
                                                   "#7c7aed")
      let (ar, ag, ab, _) = parseHexColor(accentHex)
      let onR = ar
      let onG = ag
      let onB = ab
      # M-EVP-14 Wave-X (X-1 fix): paint a hollow ``☐`` glyph in the
      # OFF state so the per-row toggle reads as a recognisable
      # checkbox affordance instead of an empty pill. The prior empty
      # string left the OFF state visually identical to the row's
      # surface at preview scale.
      let titleStr = if isOn: "●" else: "☐"
      let titleC = titleStr.cstring
      {.emit: """
      // Paint the layer fill based on the on/off state. Off-state
      // uses ~#3a3a52 — bright enough to read as a discrete pill
      // affordance against the row card surface ``#1d1d28`` (the
      // prior ``#1a1a22`` was indistinguishable from the row at
      // preview scale, so the per-row toggle was visually missing).
      double rr = `isOn` ? `onR` : 0.227;
      double gg = `isOn` ? `onG` : 0.227;
      double bb = `isOn` ? `onB` : 0.322;
      id fillColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        (id)objc_getClass("NSColor"),
        sel_registerName("colorWithRed:green:blue:alpha:"),
        rr, gg, bb, 1.0);
      id layer = ((id(*)(id, SEL))objc_msgSend)(`view`, sel_registerName("layer"));
      if (layer) {
        void* cgColor = ((void*(*)(id, SEL))objc_msgSend)(
          fillColor, sel_registerName("CGColor"));
        ((void(*)(id, SEL, void*))objc_msgSend)(
          layer, sel_registerName("setBackgroundColor:"), cgColor);
      }
      // Set a white "●" thumb glyph on the on-state, empty on off.
      id thumbStr = ((id(*)(id, SEL, const char*))objc_msgSend)(
        (id)objc_getClass("NSString"),
        sel_registerName("stringWithUTF8String:"), `titleC`);
      id whiteColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        (id)objc_getClass("NSColor"),
        sel_registerName("colorWithRed:green:blue:alpha:"),
        1.0, 1.0, 1.0, 1.0);
      id attrKey = ((id(*)(id, SEL, const char*))objc_msgSend)(
        (id)objc_getClass("NSString"),
        sel_registerName("stringWithUTF8String:"), "NSColor");
      id dict = ((id(*)(id, SEL, id, id))objc_msgSend)(
        (id)objc_getClass("NSDictionary"),
        sel_registerName("dictionaryWithObject:forKey:"),
        whiteColor, attrKey);
      id attrStr = ((id(*)(id, SEL, id, id))objc_msgSend)(
        ((id(*)(id, SEL))objc_msgSend)(
          (id)objc_getClass("NSAttributedString"),
          sel_registerName("alloc")),
        sel_registerName("initWithString:attributes:"),
        thumbStr, dict);
      if (((BOOL(*)(id, SEL, id))objc_msgSend)(
            (id)`view`, sel_registerName("respondsToSelector:"),
            sel_registerName("setAttributedTitle:"))) {
        ((void(*)(id, SEL, id))objc_msgSend)(
          (id)`view`, sel_registerName("setAttributedTitle:"), attrStr);
      }
      """.}
      # The "explicit background" flag tells the cocoa capture
      # adapter to skip its neutralTint default for this view (and
      # propagate the skip to descendants). Switch-as-button always
      # has a deliberate fill, so set the flag regardless of state.
      inf.hasExplicitBackground = true
  of "min":
    if inf != nil and inf.kind == ekSlider:
      let v = try: parseFloat(value) except: 0.0
      setSliderMin(view, v)
    elif inf != nil and inf.kind == ekStepper:
      let v = try: parseFloat(value) except: 0.0
      msgSendVoid(view, sel("setMinValue:"), v)
  of "max":
    if inf != nil and inf.kind == ekSlider:
      let v = try: parseFloat(value) except: 0.0
      setSliderMax(view, v)
    elif inf != nil and inf.kind == ekStepper:
      let v = try: parseFloat(value) except: 0.0
      msgSendVoid(view, sel("setMaxValue:"), v)
  of "selectedIndex":
    if inf != nil and inf.kind == ekSelect:
      let idx = try: parseInt(value) except: 0
      popUpSelectIndex(view, idx)
    elif inf != nil and inf.kind == ekSegmented:
      let idx = try: parseInt(value) except: 0
      segmentSelect(view, idx)
  of "hidden":
    setHidden(view, true)
  of "visible":
    if inf != nil and inf.kind == ekModal:
      if value == "true":
        inf.modalState = msPresenting
        setHidden(view, false)
      else:
        if inf.modalState == msPresenting:
          inf.modalState = msDismissing
        inf.modalState = msHidden
        setHidden(view, true)
  of "open":
    if inf != nil and inf.kind == ekDrawer:
      if value == "true":
        inf.drawerState = dsOpen
      else:
        inf.drawerState = dsClosed
  of "edge":
    if inf != nil and inf.kind == ekDrawer:
      if value == "right":
        inf.drawerEdge = deRight
      else:
        inf.drawerEdge = deLeft
  of "src":
    if inf != nil:
      if inf.kind == ekWebView:
        webViewLoadURL(view, value)
      elif inf.kind == ekVideo:
        avPlayerSetURL(view, value)
  of "html":
    if inf != nil and inf.kind == ekWebView:
      webViewLoadHTML(view, value)
  of "autoplay":
    if inf != nil and inf.kind == ekVideo:
      if value == "true":
        avPlayerPlay(view)
  of "muted":
    if inf != nil and inf.kind == ekVideo:
      avPlayerSetMuted(view, value == "true")
  of "latitude":
    if inf != nil and inf.kind == ekMapView:
      let lat = try: parseFloat(value) except: 0.0
      let lon = try: parseFloat(inf.attributes.getOrDefault("longitude", "0")) except: 0.0
      mapViewSetCenter(view, lat, lon)
  of "longitude":
    if inf != nil and inf.kind == ekMapView:
      let lat = try: parseFloat(inf.attributes.getOrDefault("latitude", "0")) except: 0.0
      let lon = try: parseFloat(value) except: 0.0
      mapViewSetCenter(view, lat, lon)
  of "mapType":
    if inf != nil and inf.kind == ekMapView:
      let mt = try: parseInt(value) except: 0
      mapViewSetMapType(view, mt)
  of "aria-label":
    setAccessibilityLabel(view, value)
  of "aria-hidden":
    if value == "true":
      setAccessibilityElement(view, false)
    else:
      setAccessibilityElement(view, true)
  of "aria-role":
    let role = case value
      of "button": accessibilityButtonRole()
      of "textfield": accessibilityTextFieldRole()
      of "text", "statictext": accessibilityStaticTextRole()
      of "group": accessibilityGroupRole()
      of "image": accessibilityImageRole()
      of "slider": accessibilitySliderRole()
      of "checkbox": accessibilityCheckBoxRole()
      of "list": accessibilityListRole()
      of "link": accessibilityLinkRole()
      else: toNSString(value)
    setAccessibilityRole(view, role)
  of "aria-valuenow", "aria-valuemin", "aria-valuemax":
    # Store the value; set accessibilityValue to the "now" value as a string
    if name == "aria-valuenow":
      setAccessibilityValue(view, value)
  of "tabindex":
    # Mark the view as focusable via accessibility
    setAccessibilityFocused(view, false)  # ensure it's in the a11y tree
  else:
    discard

proc removeAttributeImpl(elem: CocoaElement; name: string) =
  let view = Id(elem)
  case name
  of "disabled":
    setEnabled(view, true)
  of "hidden":
    setHidden(view, false)
  else:
    discard

# ===========================================================================
# RendererBackend — the 13 required procs
# ===========================================================================

proc setAutoAccessibilityRole(view: Id; kind: ElementKind; tag: string) =
  ## Set a default accessibility role based on the element kind.
  case kind
  of ekButton:
    # M-EVP-14 Wave V: ``<switch>`` / ``<toggle>`` route to ekButton
    # but semantically remain checkboxes for accessibility tooling.
    if tag == "switch" or tag == "toggle":
      setAccessibilityRole(view, accessibilityCheckBoxRole())
    else:
      setAccessibilityRole(view, accessibilityButtonRole())
  of ekInput, ekSearch, ekSecureInput, ekTextArea:
    setAccessibilityRole(view, accessibilityTextFieldRole())
  of ekLabel, ekText:
    setAccessibilityRole(view, accessibilityStaticTextRole())
  of ekView:
    setAccessibilityRole(view, accessibilityGroupRole())
  of ekImage:
    setAccessibilityRole(view, accessibilityImageRole())
  of ekSlider:
    setAccessibilityRole(view, accessibilitySliderRole())
  of ekSwitch:
    setAccessibilityRole(view, accessibilityCheckBoxRole())
  of ekStack:
    if tag in ["ul", "ol"]:
      setAccessibilityRole(view, accessibilityListRole())
    else:
      setAccessibilityRole(view, accessibilityGroupRole())
  else:
    discard  # No default role for specialized views

proc applySwitchPillDefaults(elem: CocoaElement) =
  ## M-EVP-14 Wave V: paint the initial pill chrome for a
  ## ``<switch>``-tagged NSButton. Drops the bordered bezel so the
  ## CALayer fill becomes the visible surface, fills the layer with
  ## a muted dark off-state tone (``#3a3a40``), and rounds the
  ## corners to half the canonical 22 px switch height so the button
  ## reads as a pill rather than a rectangle. The reactive
  ## ``checked`` handler later flips the fill between the accent
  ## colour (on) and this muted tone (off); leaves can also override
  ## the off-state tone explicitly via ``setStyle("background-color",
  ## ...)``.
  let view = Id(elem)
  setWantsLayer(view)
  {.emit: """
  // Bezel-less NSButton: layer fill is the visible surface.
  ((void(*)(id, SEL, BOOL))objc_msgSend)(
    (id)`view`, sel_registerName("setBordered:"), NO);
  // Suppress the default button title; the pill itself is the
  // affordance. The ``checked`` handler will set "●" later when
  // the on-state is reached so the indigo pill has a visible thumb.
  id emptyTitle = ((id(*)(id, SEL, const char*))objc_msgSend)(
    (id)objc_getClass("NSString"),
    sel_registerName("stringWithUTF8String:"), "");
  ((void(*)(id, SEL, id))objc_msgSend)(
    (id)`view`, sel_registerName("setTitle:"), emptyTitle);
  // Initial muted-dark off-state fill on the CALayer. We pick a
  // tone (~#1a1a22) deliberately darker than every level of the
  // cocoa adapter's ``neutralTint`` palette (#18181C..#3A3A40) so
  // the off-pill reads as a sunken-track against any row depth.
  id offColor = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
    (id)objc_getClass("NSColor"),
    sel_registerName("colorWithRed:green:blue:alpha:"),
    0.102, 0.102, 0.133, 1.0);  /* ~#1a1a22 */
  id layer = ((id(*)(id, SEL))objc_msgSend)(`view`, sel_registerName("layer"));
  if (layer) {
    void* cgColor = ((void*(*)(id, SEL))objc_msgSend)(
      offColor, sel_registerName("CGColor"));
    ((void(*)(id, SEL, void*))objc_msgSend)(
      layer, sel_registerName("setBackgroundColor:"), cgColor);
    // Half-height pill radius — assumes ~22 px canonical switch
    // height (leaves pin via ``data-fixed-height`` 22-24).
    ((void(*)(id, SEL, double))objc_msgSend)(
      layer, sel_registerName("setCornerRadius:"), 11.0);
  }
  """.}

proc createElement*(r: CocoaRenderer; tag: string): CocoaElement =
  let kind = tagMap.getOrDefault(tag, ekView)
  result = createNativeView(kind, tag)
  discard ensureInfo(result, kind, tag)
  setAutoAccessibilityRole(Id(result), kind, tag)
  if isSwitchTag(tag) and kind == ekButton:
    applySwitchPillDefaults(result)

proc createTextNode*(r: CocoaRenderer; text: string): CocoaElement =
  result = CocoaElement(newNSLabel(text))
  discard ensureInfo(result, ekText, "#text")

# ===========================================================================
# Who lays out a list's children
# ===========================================================================
# `ul` and `ol` are NSStackViews. A stack view positions and sizes only its
# *arranged* subviews, from the constraints it installs for them; plain
# subviews keep whatever frame they are given
# (https://developer.apple.com/documentation/appkit/nsstackview). Which of
# the two a list's children are depends on who owns the frames:
#
# * Native (the default). Nothing outside AppKit sets frames, so the stack
#   does: every child of a list is an arranged subview, kept in the same
#   order as the logical children, and the list's `gap`, `align-items` and
#   `justify-content` styles apply to it.
# * Externally laid out. A caller that computes frames itself (a Yoga pass,
#   or a capture adapter with its own layout heuristic) calls
#   `setExternallyLaidOut` on the root of the subtree it lays out. Lists in
#   that subtree keep their children as plain subviews, so the next layout
#   pass (`layoutSubtreeIfNeeded`, which every capture runs) cannot replace
#   the frames the caller set with the stack's own arrangement.
#
# The mode is per element. Anything attached under an externally laid out
# element becomes externally laid out too, so rows a reactive list adds after
# the caller marked the tree follow the caller's layout as well. Moving a
# node out of such a subtree does not clear its mode, so a root the caller
# marked keeps it when the caller attaches that root to a native container;
# `setExternallyLaidOut(node, false)` hands a subtree back explicitly.

proc arrangesChildren(pi: ptr ElementInfo): bool {.inline.} =
  ## Whether the element whose info is `pi` is a stack that arranges its
  ## children (native mode).
  pi != nil and pi.kind == ekStack and not pi.externallyLaidOut

proc unarrange(stack, child: CocoaElement) =
  ## Takes `child` out of `stack`'s arranged subviews. It stays a subview
  ## (`removeArrangedSubview:` does not remove it from `subviews`).
  ## `addArrangedSubview:` switched the child's
  ## `translatesAutoresizingMaskIntoConstraints` off; with no stack
  ## constraints left, a view in that state has no defined frame, so it is
  ## switched back on unless a `width` / `height` style constrains the view
  ## itself (that style switched it off deliberately).
  if arrangedSubviewIndex(Id(stack), Id(child)) < 0:
    return
  removeArrangedSubview(Id(stack), Id(child))
  let ci = info(child)
  if ci == nil or not ci.hasSizeConstraint:
    setTranslatesAutoresizingMaskIntoConstraints(Id(child), true)

proc arrangeBefore(stack, child, reference: CocoaElement) =
  ## Arranges `child` in `stack` immediately before `reference`, or last
  ## when `reference` is nil or not arranged in `stack`. `child` must not be
  ## arranged in `stack` already.
  let refIdx =
    if Id(reference).isNil: -1
    else: arrangedSubviewIndex(Id(stack), Id(reference))
  if refIdx >= 0:
    stackInsertArranged(Id(stack), Id(child), refIdx)
  else:
    stackAddArranged(Id(stack), Id(child))

# ===========================================================================
# Who sizes a split view's panes
# ===========================================================================
# A `split-view` is an NSSplitView: its panes are its subviews, laid out
# side by side (or one above the other) in `subviews` order, with a divider
# between each two. A pane made with `init` is 0 x 0, and outside a window
# NSSplitView does not size the panes it is given, so in native mode the
# renderer shares the split view out after each change to its panes:
#
# * a pane that joins (append, insert, or a move from another parent) gets
#   an equal share, 1/n of the space the dividers leave, and the panes
#   already there give up the rest in proportion to their sizes, so a
#   divider the user moved keeps its relative place;
# * when a pane leaves, the others take its space in proportion
#   (`adjustSubviews`, https://developer.apple.com/documentation/appkit/nssplitview/adjustsubviews());
# * a pane that moves within the split view keeps its size; only the
#   origins are recomputed.
#
# A split view in an externally laid out subtree (see "Who lays out a
# list's children") keeps whatever frames the caller sets: the renderer
# only orders its panes. Handing it back to native layout re-tiles the
# panes from their current sizes.

proc isNativeSplit(pi: ptr ElementInfo): bool {.inline.} =
  pi != nil and pi.kind == ekSplitView and not pi.externallyLaidOut

proc paneLength(split, pane: Id): float =
  ## A pane's size along the split view's axis.
  let f = frame(pane)
  if splitViewIsVertical(split): float(f.size.width) else: float(f.size.height)

proc setPaneLength(split, pane: Id; length: float) =
  let f = frame(pane)
  if splitViewIsVertical(split):
    setFrameSize(pane, length, f.size.height)
  else:
    setFrameSize(pane, f.size.width, length)

proc tileSplitPanes(split: CocoaElement; joined = CocoaElement(Id(nil))) =
  ## Re-tiles the panes of the native split view `split`; `joined` is a
  ## pane that has just joined it (see "Who sizes a split view's panes").
  let sv = Id(split)
  let n = subviewCount(sv)
  if n == 0: return
  let f = frame(sv)
  let total = if splitViewIsVertical(sv): float(f.size.width)
              else: float(f.size.height)
  let avail = total - float(n - 1) * float(splitViewDividerThickness(sv))
  if not joined.isNil and avail > 0:
    let share = avail / float(n)
    var others = 0.0
    for i in 0 ..< n:
      let v = subviewAtIndex(sv, i)
      if pointer(v) != pointer(joined):
        others += paneLength(sv, v)
    for i in 0 ..< n:
      let v = subviewAtIndex(sv, i)
      if pointer(v) == pointer(joined):
        setPaneLength(sv, v, share)
      elif others > 0:
        setPaneLength(sv, v, paneLength(sv, v) * (avail - share) / others)
      else:
        # None of the others has a size yet: all get equal shares.
        setPaneLength(sv, v, share)
  # Fits the sizes to the split view (in proportion) and sets the origins
  # and the cross-axis size.
  msgSendVoid(sv, sel("adjustSubviews"))

proc markLayoutMode(node: CocoaElement; external: bool) =
  ## Sets the layout mode of `node` and of its logical descendants, moving
  ## the children of every stack whose mode changes into or out of its
  ## arranged subviews.
  let inf = info(node)
  if inf == nil:
    return
  if inf.externallyLaidOut != external:
    inf.externallyLaidOut = external
    if inf.kind == ekStack:
      for c in inf.children:
        if external:
          unarrange(node, c)
        else:
          # None is arranged in external mode, so appending in logical
          # order reproduces that order.
          stackAddArranged(Id(node), Id(c))
    elif inf.kind == ekSplitView and not external:
      tileSplitPanes(node)
  for c in inf.children:
    markLayoutMode(c, external)

proc setExternallyLaidOut*(r: CocoaRenderer; root: CocoaElement;
                           externallyLaidOut = true) =
  ## Declares that the caller sets the frames of `root` and of everything
  ## below it, so the renderer must not lay them out: lists in the subtree
  ## stop arranging their children (see "Who lays out a list's children"
  ## above). Call it before setting the frames. Elements attached under the
  ## subtree later inherit the mode. `externallyLaidOut = false` hands the
  ## subtree back to native layout, re-arranging each list's children in
  ## their logical order.
  markLayoutMode(root, externallyLaidOut)

proc isExternallyLaidOut*(r: CocoaRenderer; node: CocoaElement): bool =
  ## Whether `node` is in a subtree declared with `setExternallyLaidOut`.
  let inf = info(node)
  inf != nil and inf.externallyLaidOut

# ===========================================================================
# A select's options and its popup menu
# ===========================================================================
# A `select` is an NSPopUpButton, and the button ignores subviews: what it
# shows is the items of its menu. So an `option` child of a select is never
# a subview; it is shown as one menu item. The HTML list of options is the
# select's `option` children in tree order
# (https://html.spec.whatwg.org/multipage/form-elements.html#concept-select-option-list),
# and every tree operation keeps the menu equal to it: item `i` is the
# `i`-th option child, titled by the option's label and carrying its value
# as its `representedObject`. Other children of a select (text nodes, for
# example) are not options and are not in the menu.
#
# Selection follows the selectedness rules of a single-choice select
# (https://html.spec.whatwg.org/multipage/form-elements.html#selectedness-setting-algorithm):
# a select with options always has one selected, the first when no other
# is; removing the selected option selects the first remaining one; an
# option keeps its selectedness when it moves, so a selected option moved
# within its select or to another select is selected there; and an option
# that arrives selected (or gets the `selected` attribute) becomes the
# only selected one.
#
# In a select the menu holds the selectedness: the selected item is the
# selected option. An option in no select keeps its own (`selectedness` in
# its info): what it had when it left a select, and, like any option, true
# when it gets the `selected` attribute and false when it loses it
# (https://html.spec.whatwg.org/multipage/form-elements.html#concept-option-selectedness).
# So an option that carries `selected` and is moved into a select from a
# div is selected there, and one that left a select unselected is not.
# (The spec's dirtiness flag, set once a script or the user changes the
# selection, is not modelled: an attribute change always applies.)

proc treeTextContent*(r: CocoaRenderer; node: CocoaElement): string

proc isOptionIn(pi, ci: ptr ElementInfo): bool {.inline.} =
  ## Whether `ci` describes an `option` that is (or is to become) shown in
  ## the menu of the select described by `pi`.
  pi != nil and pi.kind == ekSelect and ci != nil and ci.tag == "option"

proc optionIndex(select, option: CocoaElement): int =
  ## The menu index of `option` in `select`: its position among the
  ## select's logical `option` children. -1 when it is not one of them.
  let pi = info(select)
  if pi == nil: return -1
  var n = 0
  for c in pi.children:
    if pointer(c) == pointer(option):
      return n
    if isOptionIn(pi, info(c)):
      inc n
  -1

proc optionLabel(option: CocoaElement): string =
  ## The text an option shows: its `label` attribute when set, otherwise
  ## its text with ASCII whitespace stripped and collapsed
  ## (https://html.spec.whatwg.org/multipage/form-elements.html#concept-option-label).
  ## An option without either falls back to its `data-value`, then its
  ## `value`, so a value-only option is not an empty item.
  let ci = info(option)
  if ci == nil: return ""
  result = ci.attributes.getOrDefault("label", "")
  if result.len > 0: return
  # treeTextContent includes the option's own text (setTextContent).
  result = CocoaRenderer().treeTextContent(option).splitWhitespace().join(" ")
  if result.len > 0: return
  result = ci.attributes.getOrDefault("data-value", "")
  if result.len > 0: return
  result = ci.attributes.getOrDefault("value", "")

proc optionValue(option: CocoaElement): string =
  ## An option's value: its `value` attribute, else `data-value`, else its
  ## text (https://html.spec.whatwg.org/multipage/form-elements.html#concept-option-value).
  let ci = info(option)
  if ci == nil: return ""
  if ci.attributes.hasKey("value"): return ci.attributes["value"]
  if ci.attributes.hasKey("data-value"): return ci.attributes["data-value"]
  CocoaRenderer().treeTextContent(option).splitWhitespace().join(" ")

proc removeOptionItem(select, option: CocoaElement): bool =
  ## Removes `option`'s menu item from `select`. Call it while `option` is
  ## still one of the select's logical children. Returns whether that item
  ## was the selected one; if so the first remaining item is selected.
  let btn = Id(select)
  let idx = optionIndex(select, option)
  if idx < 0 or idx >= popUpItemCount(btn):
    return false
  let selected = popUpSelectedItem(btn)
  result = popUpIndexOfItem(btn, selected) == idx
  popUpRemoveItemAt(btn, idx)
  if popUpItemCount(btn) > 0:
    if result or selected.isNil:
      popUpSelectIndex(btn, 0)
    else:
      # Keep the same item selected, whatever AppKit picked meanwhile.
      msgSendVoid(btn, sel("selectItem:"), selected)

proc insertOptionItem(select, option: CocoaElement; selectIt: bool) =
  ## Adds the menu item of `option`, which is already one of `select`'s
  ## logical children, at its index. With `selectIt` the new item becomes
  ## the selected one; otherwise the selected item stays selected, and an
  ## empty selection becomes the first item.
  let btn = Id(select)
  let selected = popUpSelectedItem(btn)
  let idx = optionIndex(select, option)
  if idx < 0: return
  popUpInsertItem(btn, idx, optionLabel(option), optionValue(option))
  if selectIt:
    popUpSelectIndex(btn, idx)
  elif not selected.isNil:
    msgSendVoid(btn, sel("selectItem:"), selected)
  else:
    popUpSelectIndex(btn, 0)

proc refreshOptionItem(option: CocoaElement) =
  ## Re-reads the label and value of `option` into its menu item, if it is
  ## shown in a select's menu.
  let ci = info(option)
  if ci == nil or ci.parent.isNil or not isOptionIn(info(ci.parent), ci):
    return
  let idx = optionIndex(ci.parent, option)
  if idx < 0: return
  popUpSetItemTitle(Id(ci.parent), idx, optionLabel(option))
  popUpSetItemValue(Id(ci.parent), idx, optionValue(option))

proc refreshEnclosingOption(node: CocoaElement) =
  ## Refreshes the menu item of the option that contains `node` (or is
  ## `node`), after a change to the text inside it.
  var n = node
  var depth = 0
  while not n.isNil and depth < 64:
    let ni = info(n)
    if ni == nil: return
    if ni.tag == "option":
      refreshOptionItem(n)
      return
    n = ni.parent
    inc depth

proc detachLogically(child: CocoaElement): bool {.discardable.} =
  ## Removes `child` from its current parent's logical ``children`` list
  ## and clears its parent link. Inserting a node that is already attached
  ## *moves* it, as in the DOM: "insert" first removes the node from its old
  ## parent (https://dom.spec.whatwg.org/#concept-node-insert), and isonim's
  ## keyed reconciler reorders rows by re-inserting them. Without this the
  ## node would be listed twice (in the same parent) or in two parents, and
  ## ``nextSibling`` could cycle. Only the Nim-side bookkeeping is touched:
  ## AppKit's ``addSubview:`` family already removes a view from its old
  ## superview, so the callers re-add the view to the hierarchy themselves.
  ## The exception is an option leaving a select: its menu item is removed
  ## here, and the result tells whether it was the selected one (an option
  ## keeps its selectedness when it moves).
  let ci = info(child)
  if ci == nil or ci.parent.isNil:
    return
  let oldParent = ci.parent
  let oldInfo = info(ci.parent)
  if isOptionIn(oldInfo, ci):
    result = removeOptionItem(ci.parent, child)
    # Out of the select, the option keeps the selectedness it had there.
    ci.selectedness = result
  if oldInfo != nil and oldInfo.kind == ekStack:
    # Leave the old list's arrangement before moving: the caller re-adds
    # the view where it belongs (and re-arranges it, for a move within a
    # native list, at its new index).
    unarrange(ci.parent, child)
  if oldInfo != nil:
    for i, c in oldInfo.children:
      if pointer(c) == pointer(child):
        oldInfo.children.delete(i)
        break
  ci.parent = CocoaElement(Id(nil))
  # The option that contained `child`, if any, has lost its text.
  refreshEnclosingOption(oldParent)

proc attachOption(parent, child: CocoaElement; wasSelected: bool) =
  ## The AppKit side of making `child`, already logically inserted into the
  ## select `parent`, one of its options: it leaves any superview (an option
  ## in a select is a menu item, not a subview) and its menu item is added.
  ## It is selected if its selectedness is true: it was selected in the
  ## select it came from, or it comes from no select (a fresh option, or
  ## one held by a div) with its selectedness set (see "A select's options
  ## and its popup menu").
  removeFromSuperview(Id(child))
  let ci = info(child)
  let selectIt = wasSelected or (ci != nil and ci.selectedness)
  insertOptionItem(parent, child, selectIt)

proc splitBeingLeft(newParent, child: CocoaElement): CocoaElement =
  ## The native split view `child` is a pane of, when inserting it into
  ## `newParent` takes it out of that split view (nil otherwise). Its
  ## remaining panes are re-tiled once `child` has left.
  let ci = info(child)
  if ci == nil or ci.parent.isNil or pointer(ci.parent) == pointer(newParent):
    return CocoaElement(Id(nil))
  if isNativeSplit(info(ci.parent)): ci.parent
  else: CocoaElement(Id(nil))

proc appendChild*(r: CocoaRenderer; parent, child: CocoaElement) =
  ## Appends `child` as the last child of `parent`. A `child` that is
  ## already attached, to `parent` or elsewhere, is moved (DOM semantics).
  let oldSplit = splitBeingLeft(parent, child)
  let movedWithin = pointer(superview(Id(child))) == pointer(parent)
  let wasSelected = detachLogically(child)
  let pi = info(parent)
  let ci = info(child)
  # An option of a select is a menu item, not a subview (see "A select's
  # options and its popup menu"). It is still a logical child, so the
  # renderer's tree walk (childCount / nthChild / ...) sees it.
  if isOptionIn(pi, ci):
    pi.children.add(child)
    ci.parent = parent
    attachOption(parent, child, wasSelected)
    return
  addSubview(Id(parent), Id(child))
  if arrangesChildren(pi):
    stackAddArranged(Id(parent), Id(child))
  if pi != nil:
    pi.children.add(child)
    if pi.externallyLaidOut:
      markLayoutMode(child, external = true)
  if ci != nil:
    ci.parent = parent
  refreshEnclosingOption(parent)
  if isNativeSplit(pi):
    # A pane moved within the split view (to the end) keeps its size, as
    # in insertBefore; only a pane that joins gets an equal share.
    tileSplitPanes(parent,
                   joined = (if movedWithin: CocoaElement(Id(nil)) else: child))
  if not oldSplit.isNil:
    tileSplitPanes(oldSplit)

proc nextSibling*(r: CocoaRenderer; node: CocoaElement): CocoaElement

proc insertBefore*(r: CocoaRenderer; parent, child, reference: CocoaElement) =
  ## Inserts `child` into `parent` immediately before `reference`; a nil
  ## `reference`, or one that is not a child of `parent`, means "at the
  ## end". A `child` that is already attached, to `parent` or elsewhere,
  ## is moved (DOM semantics, see ``detachLogically``).
  var reference = reference
  if pointer(reference) == pointer(child):
    # Inserting a node before itself leaves it where it is: the DOM
    # replaces the reference by the node's next sibling
    # (https://dom.spec.whatwg.org/#concept-node-pre-insert, step 4), and
    # AppKit cannot position a view relative to itself.
    reference = r.nextSibling(child)
  let oldSplit = splitBeingLeft(parent, child)
  let movedWithin = pointer(superview(Id(child))) == pointer(parent)
  let wasSelected = detachLogically(child)
  let pi = info(parent)
  if pi != nil:
    var idx = pi.children.len
    for i, c in pi.children:
      if pointer(c) == pointer(reference):
        idx = i
        break
    pi.children.insert(child, idx)
    let ci = info(child)
    if ci != nil:
      ci.parent = parent
  if isOptionIn(pi, info(child)):
    # A menu item at the option's index, not a subview.
    attachOption(parent, child, wasSelected)
    return
  # Add to the NSView hierarchy at the same place. The Nim-side children
  # seq is what firstChild/nextSibling/parentNode traverse, but AppKit's
  # own `subviews` order is visible too: siblings are drawn (and
  # hit-tested) in that order, and NSSplitView lays its panes out in it.
  # Appending here put an inserted view after its reference on screen
  # (for example the content a loading boundary swaps in for its
  # fallback). A reference that is not one of `parent`'s subviews (nil,
  # or a child AppKit does not hold as a subview) means "at the end",
  # as in the DOM's `insertBefore`.
  if not Id(reference).isNil and
      pointer(superview(Id(reference))) == pointer(parent):
    addSubviewBelow(Id(parent), Id(child), Id(reference))
  else:
    addSubview(Id(parent), Id(child))
  # A native list also arranges the child at the same place. AppKit keeps
  # the `subviews` position chosen above: inserting an arranged view that
  # is already a subview does not re-add it.
  if arrangesChildren(pi):
    arrangeBefore(parent, child, reference)
  if pi != nil and pi.externallyLaidOut:
    markLayoutMode(child, external = true)
  refreshEnclosingOption(parent)
  if isNativeSplit(pi):
    # A pane moved within the split view keeps its size.
    tileSplitPanes(parent,
                   joined = (if movedWithin: CocoaElement(Id(nil)) else: child))
  if not oldSplit.isNil:
    tileSplitPanes(oldSplit)

proc removeChild*(r: CocoaRenderer; parent, child: CocoaElement) =
  let pi = info(parent)
  if pi != nil and pi.kind == ekStack:
    unarrange(parent, child)
  if isOptionIn(pi, info(child)):
    # Before the logical removal: the item's index is the option's. The
    # removed option keeps the selectedness it had in the select.
    let wasSelected = removeOptionItem(parent, child)
    info(child).selectedness = wasSelected
  removeFromSuperview(Id(child))
  if pi != nil:
    for i, c in pi.children:
      if pointer(c) == pointer(child):
        pi.children.delete(i)
        break
  let ci = info(child)
  if ci != nil:
    ci.parent = CocoaElement(Id(nil))
  refreshEnclosingOption(parent)
  if isNativeSplit(pi):
    tileSplitPanes(parent)

proc optionAttributeChanged(node: CocoaElement; name: string; present: bool) =
  ## Keeps the menu item of an option shown in a select in step with the
  ## option's attributes: `label`, `value` and `data-value` feed its title
  ## and value; `selected` selects it, and removing `selected` from the
  ## selected option resets the select to its first option (the
  ## selectedness setting algorithm, see "A select's options and its popup
  ## menu").
  let inf = info(node)
  if inf == nil or inf.tag != "option":
    return
  if inf.parent.isNil or not isOptionIn(info(inf.parent), inf):
    # In no select, the option holds its selectedness itself.
    if name == "selected":
      inf.selectedness = present
    return
  case name
  of "label", "value", "data-value":
    refreshOptionItem(node)
  of "selected":
    let btn = Id(inf.parent)
    let idx = optionIndex(inf.parent, node)
    if idx < 0: return
    if present:
      popUpSelectIndex(btn, idx)
    elif popUpSelectedIndex(btn) == idx:
      popUpSelectIndex(btn, 0)
  else:
    discard

proc setAttribute*(r: CocoaRenderer; node: CocoaElement; name, value: string) =
  let inf = info(node)
  if inf != nil:
    inf.attributes[name] = value
  applyAttribute(node, name, value)
  optionAttributeChanged(node, name, present = true)

proc removeAttribute*(r: CocoaRenderer; node: CocoaElement; name: string) =
  let inf = info(node)
  if inf != nil:
    inf.attributes.del(name)
  removeAttributeImpl(node, name)
  optionAttributeChanged(node, name, present = false)

proc getAttribute*(r: CocoaRenderer; node: CocoaElement; name: string): string =
  ## Retrieve a previously-set attribute value by name.
  let inf = info(node)
  if inf != nil and name in inf.attributes:
    inf.attributes[name]
  else:
    ""

proc setTextContent*(r: CocoaRenderer; node: CocoaElement; text: string) =
  let inf = info(node)
  if inf != nil and inf.tag == "option":
    # An option is a plain NSView with no text of its own to set. As in
    # the DOM, textContent replaces its children with the text
    # (https://dom.spec.whatwg.org/#dom-node-textcontent); the text is kept
    # Nim-side and becomes the option's label.
    while inf.children.len > 0:
      r.removeChild(node, inf.children[^1])
    inf.ownText = text
    refreshOptionItem(node)
    return
  if inf != nil and inf.kind in {ekText, ekLabel, ekInput, ekSearch, ekSecureInput}:
    setStringValue(Id(node), text)
  elif inf != nil and inf.kind == ekButton:
    setButtonTitle(Id(node), text)
  elif inf != nil and inf.kind == ekTextArea:
    let tv = textViewFromScroll(Id(node))
    setTextViewString(tv, text)
  elif inf != nil and inf.kind == ekSlider:
    let v = try: parseFloat(text) except: 0.0
    setSliderValue(Id(node), v)
  elif inf != nil and inf.kind == ekStepper:
    let v = try: parseFloat(text) except: 0.0
    setStepperValue(Id(node), v)
  # The text may be part of an option's label.
  refreshEnclosingOption(node)

proc setStyle*(r: CocoaRenderer; node: CocoaElement; prop, value: string) =
  applyStyle(node, prop, value)

proc addEventListener*(r: CocoaRenderer; node: CocoaElement; event: string;
                        handler: proc()) =
  let callbackId = registerCallback(handler)
  let target = newCallbackTarget(callbackId)
  let inf = info(node)
  if inf != nil:
    inf.eventCallbacks[event] = callbackId

  case event
  of "click":
    if inf != nil and inf.kind == ekButton:
      # NSButton target-action
      msgSendVoid(Id(node), sel("setTarget:"), target)
      msgSendVoid(Id(node), sel("setAction:"), Id(sel("callbackAction:")))
    else:
      # Use NSClickGestureRecognizer for non-button views
      let recognizer = msgSend(Id(cls("NSClickGestureRecognizer")), sel("alloc"))
      let initd = msgSend(recognizer, sel("initWithTarget:action:"),
                           target, Id(sel("callbackAction:")))
      msgSendVoid(Id(node), sel("addGestureRecognizer:"), initd)
  of "input", "change":
    # Selection controls use target-action for change events
    if inf != nil and inf.kind in {ekSwitch, ekSlider, ekSelect, ekSegmented,
                                     ekDatePicker, ekStepper}:
      msgSendVoid(Id(node), sel("setTarget:"), target)
      msgSendVoid(Id(node), sel("setAction:"), Id(sel("callbackAction:")))
    else:
      # For NSTextField, delegate-based notification would be needed.
      # For now, store the callback for later integration.
      discard
  else:
    discard

proc firstChild*(r: CocoaRenderer; node: CocoaElement): CocoaElement =
  let inf = info(node)
  if inf != nil and inf.children.len > 0:
    result = inf.children[0]
  else:
    result = CocoaElement(Id(nil))

proc nextSibling*(r: CocoaRenderer; node: CocoaElement): CocoaElement =
  let inf = info(node)
  if inf != nil and not inf.parent.isNil:
    let pi = info(inf.parent)
    if pi != nil:
      for i, c in pi.children:
        if pointer(c) == pointer(node) and i + 1 < pi.children.len:
          return pi.children[i + 1]
  result = CocoaElement(Id(nil))

proc parentNode*(r: CocoaRenderer; node: CocoaElement): CocoaElement =
  let inf = info(node)
  if inf != nil:
    result = inf.parent
  else:
    result = CocoaElement(Id(nil))

# ===========================================================================
# Compile-time conformance check
# ===========================================================================

static:
  var r: CocoaRenderer
  var e: CocoaElement
  assert compiles(r.createElement(""))
  assert compiles(r.createTextNode(""))
  assert compiles(r.appendChild(e, e))
  assert compiles(r.insertBefore(e, e, e))
  assert compiles(r.removeChild(e, e))
  assert compiles(r.setAttribute(e, "", ""))
  assert compiles(r.removeAttribute(e, ""))
  assert compiles(r.setTextContent(e, ""))
  assert compiles(r.setStyle(e, "", ""))
  assert compiles(r.addEventListener(e, "", proc() = discard))
  assert compiles(r.firstChild(e))
  assert compiles(r.nextSibling(e))
  assert compiles(r.parentNode(e))

# ===========================================================================
# Testing helpers
# ===========================================================================

proc childCount*(r: CocoaRenderer; node: CocoaElement): int =
  let inf = info(node)
  if inf != nil: inf.children.len
  else: 0

proc hasExplicitBackground*(r: CocoaRenderer; node: CocoaElement): bool =
  ## Returns true if the leaf set ``background-color`` on ``node`` via
  ## ``setStyle``. Used by the headless-capture adapter
  ## (``isonim-render-serve``) to suppress its neutral-tint default
  ## when an explicit colour is already in place — M-EVP-14 round-3
  ## fix for the "depth-keyed indigo overrides leaf styles" bug.
  let inf = info(node)
  if inf != nil: inf.hasExplicitBackground
  else: false

proc textContent*(r: CocoaRenderer; node: CocoaElement): string =
  let inf = info(node)
  if inf != nil and inf.kind in {ekText, ekLabel, ekInput, ekSearch, ekSecureInput}:
    stringValue(Id(node))
  elif inf != nil and inf.kind == ekButton:
    buttonTitle(Id(node))
  elif inf != nil and inf.kind == ekTextArea:
    textViewString(textViewFromScroll(Id(node)))
  elif inf != nil and inf.kind == ekSlider:
    $sliderValue(Id(node))
  elif inf != nil and inf.kind == ekStepper:
    $stepperValue(Id(node))
  else:
    ""

proc treeTextContent*(r: CocoaRenderer; node: CocoaElement): string =
  ## Recursively collect text content from a node and all descendants,
  ## matching MockRenderer's textContent semantics.
  let inf = info(node)
  if inf == nil:
    return ""
  # Leaf text/label nodes with no children: return their string value directly
  if inf.kind in {ekText, ekLabel, ekInput, ekSearch, ekSecureInput} and inf.children.len == 0:
    return stringValue(Id(node))
  if inf.kind == ekTextArea and inf.children.len == 0:
    return textViewString(textViewFromScroll(Id(node)))
  # Buttons with no children: return button title
  if inf.kind == ekButton and inf.children.len == 0:
    return buttonTitle(Id(node))
  # An option's own text (setTextContent) comes before its children's.
  result.add inf.ownText
  # For all nodes with children (including buttons/labels): recurse
  for child in inf.children:
    result.add(r.treeTextContent(child))

proc nthChild*(r: CocoaRenderer; node: CocoaElement; index: int): CocoaElement =
  ## Return the nth child of a node, or nil if out of bounds.
  let inf = info(node)
  if inf != nil and index < inf.children.len:
    inf.children[index]
  else:
    CocoaElement(Id(nil))

proc fireEvent*(r: CocoaRenderer; node: CocoaElement; event: string) =
  ## Simulate an event dispatch (for testing without actual UI interaction).
  let inf = info(node)
  if inf != nil and event in inf.eventCallbacks:
    let cbId = inf.eventCallbacks[event]
    if cbId in callbackTable:
      callbackTable[cbId]()

proc modalState*(r: CocoaRenderer; node: CocoaElement): ModalState =
  ## Get the modal state of a modal element.
  let inf = info(node)
  if inf != nil:
    inf.modalState
  else:
    msHidden

proc drawerState*(r: CocoaRenderer; elem: CocoaElement): DrawerState =
  ## Get the drawer state of a drawer element.
  let inf = info(elem)
  if inf != nil:
    inf.drawerState
  else:
    dsClosed

proc drawerEdge*(r: CocoaRenderer; elem: CocoaElement): DrawerEdge =
  ## Get the drawer edge (left or right).
  let inf = info(elem)
  if inf != nil:
    inf.drawerEdge
  else:
    deLeft

proc navStackPush*(r: CocoaRenderer; elem, view: CocoaElement) =
  ## Push a view onto the nav stack.
  let inf = info(elem)
  if inf != nil:
    inf.navStackState.stack.add(pointer(view))
    if inf.navStackState.onPush != nil:
      inf.navStackState.onPush()

proc navStackPop*(r: CocoaRenderer; elem: CocoaElement): CocoaElement =
  ## Pop the top view off the nav stack and return it.
  let inf = info(elem)
  if inf != nil and inf.navStackState.stack.len > 1:
    let top = inf.navStackState.stack.pop()
    if inf.navStackState.onPop != nil:
      inf.navStackState.onPop()
    CocoaElement(Id(top))
  else:
    CocoaElement(Id(nil))

proc navStackPopToRoot*(r: CocoaRenderer; elem: CocoaElement) =
  ## Pop all views except the root.
  let inf = info(elem)
  if inf != nil and inf.navStackState.stack.len > 1:
    let popCount = inf.navStackState.stack.len - 1
    inf.navStackState.stack.setLen(1)
    for _ in 0..<popCount:
      if inf.navStackState.onPop != nil:
        inf.navStackState.onPop()

proc navStackDepth*(r: CocoaRenderer; elem: CocoaElement): int =
  ## Return the number of views in the nav stack.
  let inf = info(elem)
  if inf != nil:
    inf.navStackState.stack.len
  else:
    0

proc navStackCurrent*(r: CocoaRenderer; elem: CocoaElement): CocoaElement =
  ## Return the top (current) view on the nav stack.
  let inf = info(elem)
  if inf != nil and inf.navStackState.stack.len > 0:
    CocoaElement(Id(inf.navStackState.stack[^1]))
  else:
    CocoaElement(Id(nil))

proc navStackSetOnPush*(r: CocoaRenderer; elem: CocoaElement; cb: proc()) =
  ## Set the onPush callback for a nav stack.
  let inf = info(elem)
  if inf != nil:
    inf.navStackState.onPush = cb

proc navStackSetOnPop*(r: CocoaRenderer; elem: CocoaElement; cb: proc()) =
  ## Set the onPop callback for a nav stack.
  let inf = info(elem)
  if inf != nil:
    inf.navStackState.onPop = cb

proc resetTree*() =
  ## Reset all element tracking (for test isolation).
  elements.clear()
  resetCallbacks()
  resetConstraintTracking()
  resetMenuCallbacks()
  resetToolbarItems()
