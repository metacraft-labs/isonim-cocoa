# isonim-cocoa

Nim bindings for Apple's Cocoa (macOS / AppKit) and Cocoa Touch (iOS /
UIKit) frameworks. Implements the IsoNim `RendererBackend` interface so
IsoNim's reactive core and DSL can drive a Cocoa-based native GUI
without going through a Rust shim — the bindings call the Objective-C
runtime's C ABI directly from Nim.

## Architecture

```text
Nim (IsoNim DSL / reactive core)
  │
  v
isonim_cocoa/renderer  (CocoaRenderer, RendererBackend impl)
  │
  v
isonim_cocoa/objc_runtime  (objc_msgSend, sel, class lookup, ...)
  │
  v
AppKit / UIKit (linked via {.passL: "-framework AppKit".})
```

The bindings ship two renderer flavours:

- `isonim_cocoa/renderer.nim` — `CocoaRenderer` backed by AppKit
  (macOS). The HTML-like tag set (`div`, `button`, `input`, `ul`,
  `footer`, ...) maps onto `NSView` subclasses.
- `isonim_cocoa/uikit_renderer.nim` — `UIKitRenderer` backed by UIKit
  (iOS). Shares the same `RendererBackend` protocol.

Both renderers track parent/child relationships and per-element
metadata in Nim-side tables so a virtual tree (where text nodes need
their own elements) maps cleanly onto a Cocoa subview hierarchy.

## Prerequisites

- macOS (Apple Silicon or Intel) with Xcode command-line tools, or
  iOS toolchain via Xcode.
- [Nix](https://nixos.org/) with flakes enabled (provides a pinned Nim,
  XcodeGen, ios-deploy, and the AppKit / Foundation / WebKit /
  CoreGraphics / CoreText / QuartzCore / AVKit / MapKit framework
  bundles).
- The `isonim` core library checked out as a sibling: `../isonim/`.

## Quick start

```bash
direnv allow              # or: nix develop
just verify-env           # sanity-check toolchain
just test                 # run the headless Nim suites
```

## Running the Task Manager demo

Since EX-M5, the canonical Task Manager demo lives in the
[`isonim-examples`](../isonim-examples/) repo at
`isonim-examples/task_app/main_cocoa.nim`. It consumes the shared
`TaskAppVM` (Layer 3) + view template (Layer 2) and only the Cocoa-
specific Layer 1 leaves + Layer 4 composition root differ from the
TUI / web / GPUI / Freya flavours.

### Headless mode (no window server)

Builds the UI tree against `CocoaRenderer` and runs through a scripted
sequence (add tasks, toggle, switch filter) programmatically:

```bash
# From this repo's dev shell:
just demo-run

# Or from the isonim-examples repo's dev shell:
cd ../isonim-examples
nim c -r task_app/main_cocoa.nim
```

### Window mode (real NSApplication)

Mounts the same tree as an `NSWindow`'s content view and enters the
AppKit event loop via `nsAppRun`:

```bash
nim c -r -d:cocoaGui --path:../isonim/src --path:../isonim-examples \
  ../isonim-examples/task_app/main_cocoa.nim
```

> Window mode requires a logged-in macOS session (the AppKit event
> loop expects a real window server). RS-M5 supplies the streaming /
> headless capture path that pairs with `isonim-render-serve`.

## Testing

The task-manager demo's end-to-end tests live in
[`isonim-examples/tests/`](../isonim-examples/tests/) since EX-M5
(`test_cocoa_leaves_compile.nim` for the cross-platform leaf surface
gate and `test_cocoa_leaves_macos_only.nim` for the real-AppKit
scripted scenario). Run them via that repo's `just test` recipe.

The renderer + bindings tests in this repo cover the Cocoa-specific
surface (ObjC runtime, AppKit view wrappers, the `RendererBackend`
impl, snapshots, the timers the bindings schedule on):

```bash
just test                 # headless: ObjC runtime + views + renderer + infra + bindings + theme + capture + loading + retired-API gate
just test-bindings        # AppKit bindings: accessibility, Auto Layout, dialogs, lifecycle, media, navigation, progress, scroll/table, selection and text controls
just test-theme           # IsoNim theme tokens applied by CocoaRenderer
just test-infra           # nimcache locality, `just test` runs every tests/test_*.nim, binding timers, snapshots
just test-capture         # Metal capture and VideoToolbox encoder suites (the ones `just build` compiles)
just test-loading         # the Loading boundary, and IsoNim's conformance suite for it
just test-no-legacy-apis  # no retired resource/suspense/transition API, no hand-written async state
just test-cross           # cross-renderer compatibility with isonim core
just test-scenarios       # branded scenario snapshots
just test-ios-sim         # UIKitRenderer suites on the iOS simulator (see below)
just test-all             # everything above, and the XCTests on the simulator
```

`UIKitRenderer` imports UIKit, which does not link for macOS, so its suites
(`tests/test_uikit_renderer.nim`, and IsoNim's loading boundary conformance
suite over the UIKit `Loading` in
`tests/test_uikit_loading_boundary_conformance.nim`) run on the iOS
simulator instead. `just test-ios-sim` calls `scripts/test-ios-sim.sh`,
which:

- builds each suite with Nim as a plain iOS simulator executable, using
  `scripts/ios-sim-cc.sh` as the C compiler and linker: Xcode's clang with
  `-target <arch>-apple-ios17.0-simulator` and the iPhoneSimulator SDK, run
  in a clean environment so the dev shell's macOS SDK settings never reach
  it (it works inside and outside `nix develop`);
- runs each binary with `xcrun simctl spawn <device> <binary>`, which
  returns the test's exit status (no app bundle or XCTest needed);
- uses `IOS_SIM_DEVICE` (a UDID or device name) or the first available
  iPhone simulator, preferring a booted one; a device it had to boot is
  shut down again when it finishes.

It needs a full Xcode with an iOS simulator runtime, and fails (rather
than skipping) when either is missing. `just test-all` includes it, and
CI runs it as its own job (`ios-sim-tests` in `.github/workflows/ci.yml`)
on the self-hosted macOS runners that have Xcode and a simulator runtime.
Executables go to
`build/ios-sim/`, intermediates to `nimcache/ios-sim/`.

XCTests (iOS Simulator and device):

```bash
just xcode-test-sim       # XCTests on an iPhone simulator (in CI and `just test-all`)
just xcode-build-device   # signed device build
just test-device          # XCTests on a connected iPhone (manual only)
just test-stream-frame    # one streamed frame from the Stream app on an iPhone (manual only)
```

`just xcode-test-sim` runs the XCTests of the `Native` scheme
(`ios-app/Tests/`) with `xcodebuild test`, through
`scripts/xcode-test-sim.sh`. It picks, boots and shuts down the simulator
device the same way `test-ios-sim` does, and CI runs it in the same
`ios-sim-tests` job.

Two recipes are manual only, because they need hardware that no CI runner
has, and no workflow runs them:

- `test-device` needs an iPhone connected to the Mac and a signing team;
  the same XCTests run on the simulator in CI.
- `test-stream-frame` needs an iPhone on the network running the Stream app
  (`just deploy-stream`); it connects to its port 8200 and decodes one
  frame.

Each is marked `# ci-test-audit: manual-only (...)` in the `Justfile`.

## Project structure

```text
isonim-cocoa/
├── flake.nix                       # Nix devShell (Nim + macOS SDK)
├── Justfile                        # Build / test / Xcode / deploy
├── project.yml                     # XcodeGen project descriptor
├── IsoNimCocoa.xcodeproj/          # Generated Xcode project
├── ios-app/                        # Swift / ObjC thin shell for iOS
├── src/isonim_cocoa/
│   ├── objc_runtime.nim            # Raw ObjC runtime bindings
│   ├── foundation.nim              # NSString / NSDictionary helpers
│   ├── renderer.nim                # CocoaRenderer (AppKit, macOS)
│   ├── loading.nim                 # Loading boundary for CocoaRenderer
│   ├── uikit_renderer.nim          # UIKitRenderer (UIKit, iOS)
│   ├── uikit_loading.nim           # Loading boundary for UIKitRenderer
│   ├── appkit/                     # NSView wrappers (window, layout, ...)
│   ├── uikit/                      # UIView wrappers (iOS counterparts)
│   ├── renderer/                   # Renderer-internal helpers
│   └── testing/                    # Run-loop + snapshot utilities
├── scripts/                        # iOS simulator test runner
└── tests/                          # Nim test suite
```

The Task Manager demo lives in
[`isonim-examples`](../isonim-examples/) since EX-M5
(`isonim-examples/task_app/{cocoa/leaves.nim,main_cocoa.nim}`). The
canonical shared core (`task_app/core/{vm,views}.nim`) is consumed by
the TUI / web / GPUI / Freya / Cocoa flavours from a single source.

The iOS app's Nim-driven Xcode targets (`IsoNim-Branded`, `IsoNim-Stream`)
run the same task app from its iOS composition root,
`isonim-examples/task_app/main_ios.nim`: its ViewModel over the real task
service over a store, rendered by `UIKitRenderer` with native UIKit
controls. `just build-nim-sim` (or `just build-nim-ios` for a device)
builds it into `build/libtask_app_ios.a`, and `just xcode-build-nim-sim`
builds the Branded target for the simulator. The Swift shell calls
`isonim_task_start` to mount the app into its root view and
`isonim_task_stop` to dispose it; the mount drives Nim's event loop from
the main run loop (`isonim_cocoa/run_loop_pump`). The Stream target links
`build/libstream_nim_ios.a` (`just build-nim-sim-stream` /
`build-nim-ios-stream`), one Nim library holding both the task app and the
settings demo (`ISONIM_DEMO=settings`), so the app carries one Nim
runtime. Its controller calls `isonim_task_start` or
`isonim_settings_start`, and the matching `isonim_task_stop` or
`isonim_settings_stop` when it goes away or before it starts the other
demo. `IsoNim-Baseline` and `IsoNim-Native` are pure Swift references.

## Related projects

- [IsoNim](https://github.com/metacraft-labs/isonim) defines the
  `RendererBackend` interface this repository implements. Every renderer
  (TUI, web, GPUI, Freya, Cocoa) implements the same interface, so one
  view tree drives each of them; see the [Architecture](#architecture)
  section above for how the Cocoa renderer maps it onto AppKit and UIKit.
- Render streaming: the `IsoNim-Stream` Xcode target (`ios-app/StreamSources/`,
  `just deploy-stream`) runs the task app on an iPhone and serves its
  rendered frames over TCP port 8200, advertised over Bonjour as
  `_isonim-stream._tcp.`; `just test-stream-frame ip=<ip>` checks the
  first frame.
