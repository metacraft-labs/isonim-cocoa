## The Nim side of the Stream app: both demos it can show, in one library.
##
## `FrameStreamingViewController` starts the task app
## (`isonim_task_start`) or, with `ISONIM_DEMO=settings`, the settings demo
## (`isonim_settings_start`). Importing both entries here builds them into
## one static library (`build-nim-ios-stream.sh` →
## `build/libstream_nim_ios.a`) with one Nim runtime. Two libraries built
## separately would each carry a runtime, and the linker would resolve
## their same-named runtime symbols to either copy: the settings demo
## crashed in the allocator that way when the app linked both.
##
## The entries' C-ABI procs are `exportc`, so importing the modules is all
## it takes for the library to export them. Whichever entry is called first
## runs the library's module initialisers (`isonim_cocoa/library_init`),
## once for both.

import task_app/main_ios
import settings_app/main_ios_entry
