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
// entry points and never `NimMain`. Checked:
//
// - the library initialises the Nim modules itself on its first entry
//   call, so the task app reacts to a tap;
// - the settings demo, started next in the same process (the
//   initialisation is not repeated), mounts, shows its sheet and unmounts.
//
// NO MOCKS: real UIKit views on the process's main thread and the library
// the app links, with the real ViewModels and services.

#include "ios_entry_driver.h"

// The settings demo's C entry points, as
// `ios-app/StreamSources/FrameStreamingViewController.swift` declares them.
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

int main(void) {
  @autoreleasepool {
    checkTaskEntryReacts();
    checkSettingsEntryMounts();
  }
  return finish("test_ios_stream_library");
}
