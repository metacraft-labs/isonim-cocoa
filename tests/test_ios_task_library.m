// test-ios-sim-library: ../isonim-examples/task_app/main_ios.nim
//
// The Branded app's Nim library, linked as the app links it: the line
// above makes `scripts/test-ios-sim.sh` build `task_app/main_ios.nim` with
// `build-nim-ios-lib.sh`, the script that builds the app's
// `libtask_app_ios.a`, and link this driver against the archive.
//
// The driver stands in for the Swift shell: it calls the C entry points and
// never `NimMain`. Checked: the library initialises the Nim modules itself
// on its first entry call, so the task app reacts to a tap (see
// `checkTaskEntryReacts` in `ios_entry_driver.h`).
//
// NO MOCKS: real UIKit views on the process's main thread and the library
// the app links, with its real ViewModel and task service.

#include "ios_entry_driver.h"

int main(void) {
  @autoreleasepool {
    checkTaskEntryReacts();
  }
  return finish("test_ios_task_library");
}
