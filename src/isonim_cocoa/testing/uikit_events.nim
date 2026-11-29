## Deliver a UIControl event to the target-actions UIKit holds for it.
##
## `-[UIControl sendActionsForControlEvents:]` dispatches through
## `-[UIApplication sendAction:to:from:forEvent:]`, and a test built as a
## plain simulator executable (`scripts/test-ios-sim.sh`) runs without a
## `UIApplication`, so that call sends nothing there. `deliverControlEvent`
## does the part of the dispatch a test needs: it asks the control which
## targets it holds (`allTargets`) and which actions each registered for
## the event (`actionsForTarget:forControlEvent:`), and performs them with
## the control as the sender, as UIKit does. What is checked is therefore
## the registration UIKit holds, not the renderer's own callback table.
## https://developer.apple.com/documentation/uikit/uicontrol/actions(fortarget:forcontrolevent:)

import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation

proc actionsFor(control, target: Id; event: culong): Id =
  {.emit: """
  `result` = ((id(*)(id, SEL, id, unsigned long))objc_msgSend)(
    `control`, sel_registerName("actionsForTarget:forControlEvent:"),
    `target`, `event`);
  """.}

proc deliverControlEvent*(control: Id; event: culong): int =
  ## Perform every action `control` holds for the single `event` bit
  ## (one of the `UIControlEvent*` constants of `isonim_cocoa/uikit/views`)
  ## and return how many ran.
  let targets = msgSend(control, sel("allTargets"))
  if targets.isNil: return 0
  let all = msgSend(targets, sel("allObjects"))
  for i in 0 ..< nsArrayCount(all):
    let target = nsArrayObjectAtIndex(all, i)
    let actions = actionsFor(control, target, event)
    if actions.isNil: continue
    for j in 0 ..< nsArrayCount(actions):
      let action = sel(toNimString(nsArrayObjectAtIndex(actions, j)))
      msgSendVoid(target, action, control)
      inc result
