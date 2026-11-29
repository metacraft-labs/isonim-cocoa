// ios_entry_driver.h — helpers shared by the entry-library drivers
// (`tests/test_ios_*_library.m`), which `scripts/test-ios-sim.sh` links
// against an iOS app's Nim static library and runs on the simulator.
//
// A driver plays the part of an app's Swift shell: plain C/Objective-C with
// a `main` of its own, calling the library's C entry points and nothing
// else. It never calls `NimMain`, because the app shells do not either, so
// it observes the library as the apps link it.
//
// Header-only (`static` functions): each driver is one translation unit.

#ifndef ISONIM_IOS_ENTRY_DRIVER_H
#define ISONIM_IOS_ENTRY_DRIVER_H

#import <UIKit/UIKit.h>
#include <stdio.h>
#include <unistd.h>

// The iPhone 17 Pro screen the entry tests use, in points.
static const double kScreenW = 402, kScreenH = 874;
static const double kSafeTop = 62, kSafeBottom = 34;

static int gFailures = 0;

// Record a failed check with its location; the driver exits non-zero when
// any check failed.
#define CHECK(cond)                                                        \
  do {                                                                     \
    if (!(cond)) {                                                         \
      fprintf(stderr, "%s:%d: CHECK FAILED: %s\n", __FILE__, __LINE__,      \
              #cond);                                                      \
      gFailures++;                                                         \
    }                                                                      \
  } while (0)

// A host view of the screen's size, as the Swift shells hand over.
static UIView *newHostView(void) {
  return [[UIView alloc] initWithFrame:CGRectMake(0, 0, kScreenW, kScreenH)];
}

// Every view under `root` of class `cls`, depth first, in subview order.
static void collectViews(UIView *root, Class cls, NSMutableArray *out) {
  if ([root isKindOfClass:cls]) [out addObject:root];
  for (UIView *sub in root.subviews) collectViews(sub, cls, out);
}

// The text of every label under `root`, in the order `collectViews` gives.
static NSArray<NSString *> *labelTexts(UIView *root) {
  NSMutableArray *labels = [NSMutableArray array];
  collectViews(root, [UILabel class], labels);
  NSMutableArray *texts = [NSMutableArray array];
  for (UILabel *l in labels) [texts addObject:l.text ?: @""];
  return texts;
}

// Perform every action `control` holds for `event`, as UIKit does when the
// user changes the control, and return how many ran. `sendActionsFor-
// ControlEvents:` would route through `UIApplication`, which a process
// without one does not have, so the actions are performed directly.
// https://developer.apple.com/documentation/uikit/uicontrol/actions(fortarget:forcontrolevent:)
static int deliverControlEvent(UIControl *control, UIControlEvents event) {
  int ran = 0;
  for (id target in control.allTargets) {
    for (NSString *name in [control actionsForTarget:target
                                     forControlEvent:event]) {
      SEL action = NSSelectorFromString(name);
      void (*send)(id, SEL, id) = (void (*)(id, SEL, id))
          [target methodForSelector:action];
      send(target, action, control);
      ran++;
    }
  }
  return ran;
}

// Run the main run loop, as the app's would, until `done` answers YES or
// `seconds` pass; answers whether `done` did.
static BOOL runMainLoopUntil(double seconds, BOOL (^done)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!done()) {
    if ([deadline timeIntervalSinceNow] <= 0) return NO;
    [[NSRunLoop mainRunLoop]
           runMode:NSDefaultRunLoopMode
        beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  return YES;
}

// The task app's C entry points, as `ios-app/Sources/AppDelegate.swift`
// declares them.
void isonim_task_start(void *rootView, double width, double height,
                       double safeTop, double safeBottom);
void isonim_task_stop(void);

// Start the task app through its C entry, toggle the first task the way a
// tap does, and check the row shows the change once the main run loop has
// turned. The service's answer writes the ViewModel's state, and only the
// reactive graph carries that write to the row's label: the graph's flush
// is wired up by a module initialiser (isonim's `core/computation`), so a
// library whose initialisers never ran mounts the inbox but never updates
// it.
//
// The first call is also checked to print nothing to standard output: the
// library's top-level code runs then, and the main module's smoke-build
// block (which prints) must not be part of the app's library.
static void checkTaskEntryReacts(void) {
  UIView *host = newHostView();
  NSString *outPath = [NSTemporaryDirectory()
      stringByAppendingPathComponent:@"isonim-entry-stdout.txt"];
  fflush(stdout);
  int savedStdout = dup(STDOUT_FILENO);
  FILE *capture = fopen(outPath.UTF8String, "w");
  CHECK(capture != NULL && savedStdout >= 0);
  if (capture != NULL) dup2(fileno(capture), STDOUT_FILENO);
  isonim_task_start((__bridge void *)host, kScreenW, kScreenH, kSafeTop,
                    kSafeBottom);
  fflush(stdout);
  if (savedStdout >= 0) {
    dup2(savedStdout, STDOUT_FILENO);
    close(savedStdout);
  }
  if (capture != NULL) fclose(capture);
  NSString *printed = [NSString stringWithContentsOfFile:outPath
                                                encoding:NSUTF8StringEncoding
                                                   error:NULL];
  if (printed.length > 0)
    fprintf(stderr, "the first entry call printed: %s\n", printed.UTF8String);
  CHECK(printed != nil && printed.length == 0);
  CHECK(host.subviews.count == 1);
  NSArray<NSString *> *texts = labelTexts(host);
  CHECK([texts containsObject:@"Buy groceries"]);

  NSMutableArray *switches = [NSMutableArray array];
  collectViews(host, [UISwitch class], switches);
  CHECK(switches.count == 3);
  if (switches.count > 0) {
    UISwitch *first = switches[0];
    [first setOn:YES animated:NO];
    CHECK(deliverControlEvent(first, UIControlEventValueChanged) == 1);
    BOOL shown = runMainLoopUntil(2.0, ^BOOL {
      return [labelTexts(host) containsObject:@"Buy groceries (done)"];
    });
    if (!shown)
      fprintf(stderr, "labels after the toggle: %s\n",
              [[labelTexts(host) componentsJoinedByString:@" | "]
                  UTF8String]);
    CHECK(shown);
  }

  isonim_task_stop();
  CHECK(host.subviews.count == 0);
  isonim_task_stop();  // nothing to stop
}

// Report and exit status for a driver's `main`.
static int finish(const char *name) {
  if (gFailures == 0) {
    printf("%s: all checks passed\n", name);
    return 0;
  }
  fprintf(stderr, "%s: %d check(s) failed\n", name, gFailures);
  return 1;
}

#endif
