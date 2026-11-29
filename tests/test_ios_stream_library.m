// test-ios-sim-library: ios-app/stream_nim.nim
//
// The Stream app's Nim library, linked as the app links it: the line above
// makes `scripts/test-ios-sim.sh` build `ios-app/stream_nim.nim` with
// `build-nim-ios-lib.sh`, the script that builds the app's
// `libstream_nim_ios.a`, and link this driver against the archive. That
// library holds two entries (the task app and the settings demo) over one
// Nim runtime, and its main module, which holds `NimMain`, is referenced by
// neither entry's object file unless the entries reference it.
//
// The driver stands in for `FrameStreamingViewController`: it calls the C
// entry points the controller declares, all four of them, and never
// `NimMain`. Checked:
//
// - the library initialises the Nim modules itself on its first entry
//   call, so the task app reacts to a tap, and `isonim_task_stop` detaches
//   it;
// - the settings demo, started next in the same process (the
//   initialisation is not repeated), mounts, shows its sheet and unmounts
//   with `isonim_settings_stop`;
// - a demo's start does not stop the other demo, so a switch has to stop
//   the mounted one first, as the controller does: the task app stays
//   mounted under a settings start, and the stop/start sequence the
//   controller runs on a switch and on teardown leaves each host as it
//   should, with a stop of a demo that is not mounted doing nothing.
//
// NO MOCKS: real UIKit views on the process's main thread and the library
// the app links, with the real ViewModels and services.

#include "ios_entry_driver.h"

// The settings demo's C entry points, as
// `ios-app/StreamSources/FrameStreamingViewController.swift` declares them
// (the task app's are declared in `ios_entry_driver.h`).
void isonim_settings_start(void *rootView, double width, double height,
                           double safeTop, double safeBottom);
void isonim_settings_stop(void);

static void checkSettingsEntryMounts(void) {
  UIView *host = newHostView();
  isonim_settings_start((__bridge void *)host, kScreenW, kScreenH, kSafeTop,
                        kSafeBottom);
  CHECK(host.subviews.count == 1);
  CHECK(labelTexts(host).count > 0);
  isonim_settings_stop();
  CHECK(host.subviews.count == 0);
}

// A switch from the task app to the settings demo. First what the entries
// do by themselves: starting the settings demo leaves the task app mounted
// in its host, which is why the controller stops the mounted demo before it
// starts another. Then the controller's sequence: stop the task app, start
// the settings demo, and on teardown stop it.
static void checkDemoSwitch(void) {
  UIView *taskHost = newHostView();
  UIView *settingsHost = newHostView();
  isonim_task_start((__bridge void *)taskHost, kScreenW, kScreenH, kSafeTop,
                    kSafeBottom);
  CHECK(taskHost.subviews.count == 1);
  isonim_settings_start((__bridge void *)settingsHost, kScreenW, kScreenH,
                        kSafeTop, kSafeBottom);
  CHECK(settingsHost.subviews.count == 1);
  CHECK(taskHost.subviews.count == 1);  // a settings start stops no task app
  isonim_settings_stop();
  CHECK(settingsHost.subviews.count == 0);
  CHECK(taskHost.subviews.count == 1);  // nor does a settings stop

  // The controller's switch: stop the mounted demo, then start the other.
  isonim_task_stop();
  CHECK(taskHost.subviews.count == 0);
  isonim_settings_start((__bridge void *)settingsHost, kScreenW, kScreenH,
                        kSafeTop, kSafeBottom);
  CHECK(settingsHost.subviews.count == 1);
  CHECK(labelTexts(settingsHost).count > 0);
  CHECK(taskHost.subviews.count == 0);

  // Teardown: the controller stops the demo it started.
  isonim_settings_stop();
  CHECK(settingsHost.subviews.count == 0);
  isonim_settings_stop();  // nothing to stop
  isonim_task_stop();      // nothing to stop
  CHECK(settingsHost.subviews.count == 0 && taskHost.subviews.count == 0);
}

int main(void) {
  @autoreleasepool {
    checkTaskEntryReacts();
    checkSettingsEntryMounts();
    checkDemoSwitch();
  }
  return finish("test_ios_stream_library");
}
