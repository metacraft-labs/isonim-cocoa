## Selection control wrappers — NSSwitch, NSSlider, NSPopUpButton,
## NSSegmentedControl, NSDatePicker, NSStepper.

import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views

{.passL: "-framework AppKit".}

# ---------------------------------------------------------------------------
# NSSwitch (macOS 10.15+)
# ---------------------------------------------------------------------------

proc newNSSwitch*(): Id =
  ## Create an NSSwitch control (on/off toggle).
  result = allocInit("NSSwitch")

proc switchState*(sw: Id): bool =
  ## Get the on/off state. NSControlStateValueOn = 1.
  msgSendInt(sw, sel("state")) == 1

proc setSwitchState*(sw: Id, on: bool) =
  ## Set the on/off state.
  let state = clong(if on: 1 else: 0)
  msgSendVoid(sw, sel("setState:"), state)

# ---------------------------------------------------------------------------
# NSSlider
# ---------------------------------------------------------------------------

proc newNSSlider*(min, max, value: cdouble): Id =
  ## Create a continuous NSSlider with the given range and initial value.
  result = allocInit("NSSlider")
  msgSendVoid(result, sel("setMinValue:"), min)
  msgSendVoid(result, sel("setMaxValue:"), max)
  msgSendVoid(result, sel("setDoubleValue:"), value)

proc sliderValue*(sl: Id): cdouble =
  ## Get the current slider value.
  msgSendFloat(sl, sel("doubleValue"))

proc setSliderValue*(sl: Id, v: cdouble) =
  ## Set the slider value.
  msgSendVoid(sl, sel("setDoubleValue:"), v)

proc setSliderMin*(sl: Id, v: cdouble) =
  ## Set the slider minimum value.
  msgSendVoid(sl, sel("setMinValue:"), v)

proc setSliderMax*(sl: Id, v: cdouble) =
  ## Set the slider maximum value.
  msgSendVoid(sl, sel("setMaxValue:"), v)

proc sliderMin*(sl: Id): cdouble =
  ## Get the slider minimum value.
  msgSendFloat(sl, sel("minValue"))

proc sliderMax*(sl: Id): cdouble =
  ## Get the slider maximum value.
  msgSendFloat(sl, sel("maxValue"))

# ---------------------------------------------------------------------------
# NSPopUpButton
# ---------------------------------------------------------------------------

proc newNSPopUpButton*(items: seq[string]): Id =
  ## Create an NSPopUpButton with the given menu items.
  ## Uses emit to call initWithFrame:pullsDown: (CGRect + BOOL signature).
  {.emit: """
  id cls = (id)objc_getClass("NSPopUpButton");
  id alloc = ((id(*)(id, SEL))objc_msgSend)(cls, sel_registerName("alloc"));
  CGRect frame = {{0, 0}, {200, 25}};
  `result` = ((id(*)(id, SEL, CGRect, _Bool))objc_msgSend)(
    alloc, sel_registerName("initWithFrame:pullsDown:"), frame, (_Bool)0);
  """.}
  # Remove default item
  msgSendVoid(result, sel("removeAllItems"))
  for item in items:
    let nsStr = toNSString(item)
    msgSendVoid(result, sel("addItemWithTitle:"), nsStr)
    release(nsStr)

proc popUpSelectedIndex*(btn: Id): int =
  ## Get the index of the selected item.
  int(msgSendInt(btn, sel("indexOfSelectedItem")))

proc popUpSelectIndex*(btn: Id, idx: int) =
  ## Select the item at the given index.
  msgSendVoid(btn, sel("selectItemAtIndex:"), clong(idx))

proc popUpSelectedTitle*(btn: Id): string =
  ## Get the title of the selected item.
  toNimString(msgSend(btn, sel("titleOfSelectedItem")))

proc popUpItemCount*(btn: Id): int =
  ## Get the number of items.
  int(msgSendInt(btn, sel("numberOfItems")))

proc popUpAddItem*(btn: Id, title: string) =
  ## Add an item to the popup button. Like `addItemWithTitle:` itself,
  ## this first removes an item that already has `title`; use
  ## `popUpInsertItem` to keep items with equal titles apart.
  let nsStr = toNSString(title)
  msgSendVoid(btn, sel("addItemWithTitle:"), nsStr)
  release(nsStr)

# The procs below edit the popup's menu directly (`-[NSPopUpButton menu]`)
# rather than through the button's title-based conveniences:
# `addItemWithTitle:` and `insertItemWithTitle:atIndex:` remove any item
# that already has the title, so two entries with the same text could not
# both be shown.
# https://developer.apple.com/documentation/appkit/nspopupbutton/insertitem(withtitle:at:)
# https://developer.apple.com/documentation/appkit/nsmenu/insertitem(_:at:)

proc popUpItemAt*(btn: Id, idx: int): Id =
  ## The menu item at `idx`, or nil when `idx` is out of range.
  if idx < 0 or idx >= popUpItemCount(btn):
    return NilId
  msgSend(btn, sel("itemAtIndex:"), clong(idx))

proc popUpSetItemValue*(btn: Id, idx: int, value: string) =
  ## Store `value` as the `representedObject` of the item at `idx`.
  let item = popUpItemAt(btn, idx)
  if item.isNil: return
  let nsStr = toNSString(value)
  msgSendVoid(item, sel("setRepresentedObject:"), nsStr)
  release(nsStr)

proc popUpItemValue*(btn: Id, idx: int): string =
  ## The string stored with `popUpSetItemValue` ("" when there is none).
  let item = popUpItemAt(btn, idx)
  if item.isNil: return ""
  toNimString(msgSend(item, sel("representedObject")))

proc popUpSetItemTitle*(btn: Id, idx: int, title: string) =
  ## Retitle the item at `idx` in place. The button shows the new title
  ## if that item is the selected one.
  let item = popUpItemAt(btn, idx)
  if item.isNil: return
  let nsStr = toNSString(title)
  msgSendVoid(item, sel("setTitle:"), nsStr)
  release(nsStr)
  msgSendVoid(btn, sel("synchronizeTitleAndSelectedItem"))

proc popUpItemTitle*(btn: Id, idx: int): string =
  ## The title of the item at `idx` ("" when out of range).
  let item = popUpItemAt(btn, idx)
  if item.isNil: return ""
  toNimString(msgSend(item, sel("title")))

proc popUpInsertItem*(btn: Id, idx: int, title, value: string) =
  ## Insert a new item titled `title`, carrying `value` as its
  ## `representedObject`, at `idx` (clamped to the end). Existing items
  ## with the same title are kept.
  let menu = msgSend(btn, sel("menu"))
  let at = max(0, min(idx, popUpItemCount(btn)))
  let nsTitle = toNSString(title)
  let empty = toNSString("")
  # -[NSMenuItem initWithTitle:action:keyEquivalent:]; a nil action: the
  # popup button's own target/action reports the choice.
  let item = msgSend(msgSend(Id(cls("NSMenuItem")), sel("alloc")),
                     sel("initWithTitle:action:keyEquivalent:"),
                     nsTitle, NilId, empty)
  release(nsTitle)
  release(empty)
  let nsValue = toNSString(value)
  msgSendVoid(item, sel("setRepresentedObject:"), nsValue)
  release(nsValue)
  msgSendVoid(menu, sel("insertItem:atIndex:"), item, clong(at))
  release(item)  # the menu retains it
  msgSendVoid(btn, sel("synchronizeTitleAndSelectedItem"))

proc popUpRemoveItemAt*(btn: Id, idx: int) =
  ## Remove the item at `idx`; out-of-range indices are ignored.
  if idx < 0 or idx >= popUpItemCount(btn): return
  msgSendVoid(btn, sel("removeItemAtIndex:"), clong(idx))

proc popUpItemTitles*(btn: Id): seq[string] =
  ## The titles of all items, in menu order (`itemTitles`).
  let titles = msgSend(btn, sel("itemTitles"))
  for i in 0 ..< int(msgSendInt(titles, sel("count"))):
    result.add toNimString(msgSend(titles, sel("objectAtIndex:"), clong(i)))

proc popUpSelectedItem*(btn: Id): Id =
  ## The selected menu item, or nil.
  msgSend(btn, sel("selectedItem"))

proc popUpIndexOfItem*(btn: Id, item: Id): int =
  ## The index of `item` in the menu, or -1 when it is not there.
  if item.isNil: return -1
  int(msgSendInt(btn, sel("indexOfItem:"), item))

# ---------------------------------------------------------------------------
# NSSegmentedControl
# ---------------------------------------------------------------------------

proc newNSSegmentedControl*(labels: seq[string]): Id =
  ## Create an NSSegmentedControl with the given segment labels.
  result = allocInit("NSSegmentedControl")
  msgSendVoid(result, sel("setSegmentCount:"), clong(labels.len))
  for i, label in labels:
    let nsStr = toNSString(label)
    msgSendVoid(result, sel("setLabel:forSegment:"), nsStr, clong(i))
    release(nsStr)

proc segmentSelectedIndex*(sc: Id): int =
  ## Get the index of the selected segment (-1 if none).
  int(msgSendInt(sc, sel("selectedSegment")))

proc segmentSelect*(sc: Id, idx: int) =
  ## Select the segment at the given index.
  msgSendVoid(sc, sel("setSelectedSegment:"), clong(idx))

proc segmentLabel*(sc: Id, idx: int): string =
  ## Get the label of the segment at the given index.
  toNimString(msgSend(sc, sel("labelForSegment:"), clong(idx)))

proc segmentCount*(sc: Id): int =
  ## Get the number of segments.
  int(msgSendInt(sc, sel("segmentCount")))

# ---------------------------------------------------------------------------
# NSDatePicker
# ---------------------------------------------------------------------------

proc newNSDatePicker*(): Id =
  ## Create an NSDatePicker with default date (now).
  result = allocInit("NSDatePicker")

proc datePickerValue*(dp: Id): Id =
  ## Get the date value as an NSDate.
  msgSend(dp, sel("dateValue"))

proc setDatePickerValue*(dp: Id, date: Id) =
  ## Set the date value from an NSDate.
  msgSendVoid(dp, sel("setDateValue:"), date)

proc setDatePickerMinDate*(dp: Id, date: Id) =
  ## Set the minimum date constraint.
  msgSendVoid(dp, sel("setMinDate:"), date)

proc setDatePickerMaxDate*(dp: Id, date: Id) =
  ## Set the maximum date constraint.
  msgSendVoid(dp, sel("setMaxDate:"), date)

proc datePickerMinDate*(dp: Id): Id =
  ## Get the minimum date constraint.
  msgSend(dp, sel("minDate"))

proc datePickerMaxDate*(dp: Id): Id =
  ## Get the maximum date constraint.
  msgSend(dp, sel("maxDate"))

# ---------------------------------------------------------------------------
# NSDate helpers (for testing)
# ---------------------------------------------------------------------------

proc newNSDateFromComponents*(year, month, day: int): Id =
  ## Create an NSDate from year/month/day components via NSCalendar.
  let calendar = msgSend(Id(cls("NSCalendar")), sel("currentCalendar"))
  let components = allocInit("NSDateComponents")
  msgSendVoid(components, sel("setYear:"), clong(year))
  msgSendVoid(components, sel("setMonth:"), clong(month))
  msgSendVoid(components, sel("setDay:"), clong(day))
  result = msgSend(calendar, sel("dateFromComponents:"), components)
  release(components)

proc dateComponents*(date: Id): tuple[year, month, day: int] =
  ## Extract year, month, day from an NSDate via NSCalendar.
  let calendar = msgSend(Id(cls("NSCalendar")), sel("currentCalendar"))
  # NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay = 4|8|16 = 28
  let unitFlags = culong(28)
  {.emit: """
  id comps = ((id(*)(id, SEL, unsigned long, id))objc_msgSend)(
    `calendar`, sel_registerName("components:fromDate:"),
    (unsigned long)`unitFlags`, `date`);
  `result`.Field0 = (int)((long(*)(id, SEL))objc_msgSend)(comps, sel_registerName("year"));
  `result`.Field1 = (int)((long(*)(id, SEL))objc_msgSend)(comps, sel_registerName("month"));
  `result`.Field2 = (int)((long(*)(id, SEL))objc_msgSend)(comps, sel_registerName("day"));
  """.}

# ---------------------------------------------------------------------------
# NSStepper
# ---------------------------------------------------------------------------

proc newNSStepper*(min, max, value, increment: cdouble): Id =
  ## Create an NSStepper with the given range, initial value, and increment.
  result = allocInit("NSStepper")
  msgSendVoid(result, sel("setMinValue:"), min)
  msgSendVoid(result, sel("setMaxValue:"), max)
  msgSendVoid(result, sel("setDoubleValue:"), value)
  msgSendVoid(result, sel("setIncrement:"), increment)

proc stepperValue*(st: Id): cdouble =
  ## Get the current stepper value.
  msgSendFloat(st, sel("doubleValue"))

proc setStepperValue*(st: Id, v: cdouble) =
  ## Set the stepper value.
  msgSendVoid(st, sel("setDoubleValue:"), v)

proc stepperIncrement*(st: Id) =
  ## Simulate a click (increment) on the stepper via performClick:nil.
  msgSendVoid(st, sel("performClick:"), NilId)

proc setStepperWraps*(st: Id, wraps: bool) =
  ## Set whether the stepper wraps around at min/max boundaries.
  msgSendVoidBool(st, sel("setValueWraps:"), wraps)

proc stepperWraps*(st: Id): bool =
  ## Get whether the stepper wraps around.
  msgSendBool(st, sel("valueWraps"))
