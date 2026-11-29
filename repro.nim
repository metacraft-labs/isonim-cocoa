## Reprobuild project file for isonim-cocoa.
##
## **Typed-Cross-Project-Deps rollout.** ``isonim-cocoa`` is the IsoNim
## Apple-platform renderer (AppKit/UIKit ``RendererBackend`` on top of a
## direct Objective-C runtime FFI). Its ``src/`` tree — and every test that
## reaches ``isonim_cocoa/objc_runtime`` (directly or transitively through
## ``isonim_cocoa/renderer`` / ``isonim_cocoa/foundation`` /
## ``isonim_cocoa/appkit/*`` / ``isonim_cocoa/testing/*`` etc.) —
## is **macOS-only by construction**: ``src/isonim_cocoa/objc_runtime.nim``
## FFI-imports ``<objc/runtime.h>`` / ``<objc/message.h>`` unconditionally,
## which do not exist on a Linux host (verified: ``nim c`` fails at the C
## back-end with ``fatal error: objc/runtime.h: No such file or directory``).
## The macOS test corpus additionally consumes the ``isonim`` sibling (via
## ``nim.cfg``'s ``--path:../isonim/src`` and ``import isonim/...`` in
## ``test_cross_renderer`` / ``test_scenario_snapshots`` / ``test_theme_cocoa``).
##
## **What runs on THIS Linux host — the LEAF corpus.** Six test files gate
## their entire AppKit/objc/isonim-touching body behind a
## ``when defined(macosx): <macOS body> else: <suite … skip()>`` at the
## file's own top level, so on a non-macOS host they compile with NO
## ``isonim_cocoa/*`` and NO ``isonim`` import at all and run their
## ``else:`` arm — a real ``unittest`` ``suite`` whose one ``test`` calls
## ``skip()``, so it is counted as ``[SKIPPED]`` with its reason (the test
## name) and exits 0. It used to assert ``check true``, which counted as a
## pass that checked nothing; ``tests/test_non_macos_placeholders_skip.nim``
## (``just test-infra``) keeps it a skip. These six are the only
## host-runnable tests; each compiles + runs to exit 0 on a Linux host.
## Because their Linux arm imports neither ``isonim_cocoa`` nor ``isonim``,
## the host-runnable closure reaches NO workspace sibling —
## exactly the situation the landed ``isonim-render-serve`` recipe records
## for its cocoa/gpui/freya adapter tests. So on this host the recipe is a
## **LEAF**: the ``uses:`` block is just the toolchain floor, there is no
## ``uses: "<sibling>"`` edge, and the lock is self-only. (The ``isonim``
## sibling edge would only be needed by the macOS-only tests below, which
## are host-gated OUT of the Linux graph — mirroring the repo's own
## per-file ``when defined(macosx)`` guards; it is NOT dropped or weakened,
## just absent on the wrong OS, and would be added by a macOS extraction.)
##
## A Mode 1 / Mode 3 hybrid — reprobuild's conventions for describing a
## project: in Mode 1 the directory layout is the manifest, in Mode 3 a small
## hand-written ``repro.nim`` declares the rest (see
## https://github.com/metacraft-labs/reprobuild/blob/dev/docs/user-guide/three-modes.md)
## — modelled on the
## canonical ``runquota/repro.nim`` / ``codetracer-trace-format-nim/repro.nim``
## / ``nim-stackable-hooks/repro.nim`` / ``isonim-render-serve/repro.nim``
## recipes:
##
## * Declares the upstream tool floor via ``uses:`` so any consumer that
##   depends on this repo (via ``uses: "isonim_cocoa"``) picks up the same
##   toolchain floor the nimble file's ``requires "nim >= 2.0.0"`` implies.
## * Declares ``library isonim_cocoa`` so a consumer (e.g.
##   ``isonim-render-serve``'s deferred cocoa-adapter tests) can express a
##   workspace dependency on this repo. The importable umbrella is
##   ``src/isonim_cocoa/renderer.nim`` and the ``src/`` tree beneath it
##   (consumers ``import isonim_cocoa/renderer`` etc.); this ``library``
##   marker is the facade — like ``isonim-render-serve``'s own it is a
##   consumption anchor, not a standalone src-compile edge (the src is
##   macOS-only and threaded onto consumers' ``nim c --path`` by the
##   engine, not built here).
## * Emits, per HOST-RUNNABLE test file under ``tests/``, a BUILD edge
##   (``buildNimUnittest.build``) that compiles ``build/test-bin/<stem>``
##   and an EXECUTE edge (``edge.testBinary.run``) that runs it — the
##   two-edge test template: compiling a test and running it are separate
##   actions, so the compiled binary is cached on its sources and flags
##   alone, and a re-run does not recompile. BUILD halves collect into
##   ``test-builds``;
##   EXECUTE halves into ``test`` so ``repro build test`` / ``repro test``
##   materialise the runnable closure.
##
## **Per-test platform gating.** Re-derived from each file's imports and
## its own ``when defined(...)`` head-guard (the nimble file has no test
## task; the ``Justfile``'s ``test`` target runs the macOS corpus and is
## not authoritative for the Linux graph):
##
##   * HOST-RUNNABLE on Linux (the six below). Each opens with a top-level
##     ``import std/[...]`` ONLY, then ``when defined(macosx): <body that
##     imports isonim_cocoa/*> else: suite "…": test "skipped on non-macOS
##     hosts": skip()``. On Linux the ``else:`` arm is the whole
##     program: no objc, no isonim, real ``unittest`` suite, one skipped
##     test, exit 0.
##       - ``tests/test_metal_capture_frame_budget.nim``   (EPP-M4)
##       - ``tests/test_metal_capture_round_trip.nim``     (EPP-M4)
##       - ``tests/test_videotoolbox_bitrate.nim``         (EPP-M5)
##       - ``tests/test_videotoolbox_dim_envelope.nim``    (EPP-M9)
##       - ``tests/test_videotoolbox_resize_lifecycle.nim``(EPP-M5)
##       - ``tests/test_videotoolbox_round_trip.nim``      (EPP-M5)
##
##   * macOS-ONLY — host-gated OUT of the Linux graph (NOT weakened, NOT
##     deleted; they run under the repo's own macOS ``just test``, or
##     ``just test-all`` for ``test_cross_renderer`` and
##     ``test_scenario_snapshots``, and would
##     get edges on a macOS extraction, consuming ``library isonim_cocoa``
##     and — for the ``isonim``-importing ones — a ``uses: "isonim"`` edge).
##     Each ``import``s ``isonim_cocoa/objc_runtime`` (or a module that
##     does: ``renderer`` / ``foundation`` / ``appkit/*`` / ``testing/*``)
##     UNCONDITIONALLY at top level, so it fails to COMPILE off macOS
##     (missing ``<objc/runtime.h>``):
##       - ``tests/test_objc_runtime.nim``       (imports objc_runtime)
##       - ``tests/test_appkit_views.nim``       (objc_runtime + appkit/views)
##       - ``tests/test_accessibility.nim``      (appkit/accessibility)
##       - ``tests/test_autolayout.nim``         (appkit/autolayout)
##       - ``tests/test_dialogs.nim``            (appkit/dialogs)
##       - ``tests/test_lifecycle.nim``          (appkit/lifecycle + window)
##       - ``tests/test_media.nim``              (appkit/media)
##       - ``tests/test_navigation.nim``         (appkit/navigation)
##       - ``tests/test_progress.nim``           (appkit/progress)
##       - ``tests/test_renderer.nim``           (objc_runtime + renderer)
##       - ``tests/test_scrollview.nim``         (appkit/scrollview + tableview)
##       - ``tests/test_selectioncontrols.nim``  (appkit/selectioncontrols)
##       - ``tests/test_snapshots.nim``          (appkit/views + snapshots)
##       - ``tests/test_textcontrols.nim``       (appkit/textcontrols)
##       - ``tests/test_theme_cocoa.nim``        (isonim/theming + renderer)
##       - ``tests/test_main_thread_timers.nim`` (run_loop_pump + testing/main_run_loop)
##       - ``tests/test_cross_renderer.nim``     (isonim/* + renderer)
##       - ``tests/test_scenario_snapshots.nim`` (isonim/* + renderer)
##       - ``tests/test_loading.nim``            (isonim/* + renderer + loading)
##       - ``tests/test_loading_boundary_conformance.nim``
##                                               (isonim/testing + loading)
##
## **Module search path + compile flags.** The six host-runnable tests
## import ONLY ``std/*`` on Linux, so no ``--path`` is strictly required to
## build them; ``paths = @["src"]`` (matching the repo's ``nim.cfg``
## ``--path:src``) is threaded for consistency with the repo's own build
## and is harmless (nothing under ``src`` is reached by the ``else:`` arm).
## Each BUILD edge reproduces the repo's DEFAULT matrix point —
## ``nim c … --mm:orc -d:release --threads:on`` (``just test`` /
## ``test-orc`` shape used across the IsoNim rollout): ``--mm:orc`` via
## ``mm:``, ``-d:release`` via ``defines:``, ``--threads:on`` via the
## wrapper's default ``threadsOn``.
##
## **Tool provisioning.** ``defaultToolProvisioning "path"`` matches the
## canonical recipes: the nix dev shell puts ``nim`` + ``gcc`` on ``PATH``,
## so the weak-local PATH resolver is the right default. Without it
## ``repro build`` refuses to run with "typed tool provisioning is required
## for uses declarations".

import repro_project_dsl

# ``ct_test_nim_unittest`` supplies the ``buildNimUnittest.build(...)``
# typed-tool used by every test BUILD edge below, and the
# ``edge.testBinary.run(...)`` UFCS dispatch for the EXECUTE edges. It
# re-exports ``repro_project_dsl`` so the import order is unimportant. Like
# the other IsoNim leaf recipes this file does NOT import
# ``ct_test_runner_install`` (engine-coupled, reprobuild-internal): the
# execute edges route through the engine's default direct-binary runner
# (run the binary, key on exit status), which is exactly the exit-0
# verification this corpus needs — Nim ``unittest`` prints per-suite
# results and exits non-zero on failure.
import ct_test_nim_unittest

type
  CocoaTestSpec = object
    ## One entry per host-runnable test file. ``source`` is the
    ## repo-relative ``.nim`` path; ``binary`` is the
    ## ``build/test-bin/<stem>`` output.
    source: string
    binary: string

const hostRunnableTestSpecs: seq[CocoaTestSpec] = @[
  # The six ``when defined(macosx): … else: suite/skip()`` tests. On a
  # non-macOS host the ``else:`` arm is the whole program — no objc, no
  # isonim import — so they compile + run to exit 0 there, each reporting
  # one skipped test.
  CocoaTestSpec(source: "tests/test_metal_capture_frame_budget.nim",
    binary: "build/test-bin/test_metal_capture_frame_budget"),
  CocoaTestSpec(source: "tests/test_metal_capture_round_trip.nim",
    binary: "build/test-bin/test_metal_capture_round_trip"),
  CocoaTestSpec(source: "tests/test_videotoolbox_bitrate.nim",
    binary: "build/test-bin/test_videotoolbox_bitrate"),
  CocoaTestSpec(source: "tests/test_videotoolbox_dim_envelope.nim",
    binary: "build/test-bin/test_videotoolbox_dim_envelope"),
  CocoaTestSpec(source: "tests/test_videotoolbox_resize_lifecycle.nim",
    binary: "build/test-bin/test_videotoolbox_resize_lifecycle"),
  CocoaTestSpec(source: "tests/test_videotoolbox_round_trip.nim",
    binary: "build/test-bin/test_videotoolbox_round_trip"),
]

package isonim_cocoa:
  defaultToolProvisioning "path"

  uses:
    # Toolchain floor — the PATH-resolvable binaries the build needs.
    # ``nim`` compiles every host-runnable test binary (the
    # ``buildNimUnittest.build`` edges below, matching the nimble file's
    # ``requires "nim >= 2.0.0"``). The C compiler is the back-end
    # ``nim c`` shells out to and links through: native Nim selects Clang
    # on Darwin and GCC elsewhere, so declare the one it actually runs.
    # Action-scoped tool selection keeps only the compilers a recipe
    # declares, and with ``gcc`` alone every macOS compile action failed
    # with "clang: command not found" (on macOS the six tests compile their
    # Objective-C capture sources). ``gcc >=12`` matches the workspace
    # toolchain floor. Sufficient for the path-mode resolver under
    # ``nix develop``.
    #
    # No ``uses: "isonim"`` here: the ``isonim`` sibling is reached only by
    # the macOS-only tests (host-gated OUT above), never by the six
    # host-runnable ``else:``-arm tests. A macOS extraction — where the
    # AppKit corpus is in the graph — would add ``uses: "isonim"``.
    "nim >=2.0"
    when defined(macosx):
      "clang"
      # The external decoders the VideoToolbox tests check the encoder
      # against, run from the test process through ``/bin/sh``. Their
      # execute edges get this package's tools, so a decoder that is not
      # declared here is not one the declared environment provides, and the
      # test fails with exit status 127 wherever the host's ``PATH`` lacks
      # it. A decoder independent of the framework under test is the point
      # of these tests, so they do not decode with VideoToolbox instead.
      # macOS only: off macOS each of the six tests is a skipped placeholder
      # that runs neither tool. The flake dev shell supplies both on Darwin
      # (``ffmpeg-headless``).
      #
      # ``test_videotoolbox_resize_lifecycle`` reads the decoded frame size
      # with ``ffprobe``:
      "ffprobe"
      # ``test_videotoolbox_round_trip`` decodes each frame with ``ffmpeg``,
      # which is NOT declared yet: reprobuild's catalog defines ``ffmpeg``
      # as the FFmpeg *libraries* (it anchors on ``libavcodec``), so
      # ``"ffmpeg"`` here would select the libraries, not the program. With
      # it declared, the environment still records no ``ffmpeg`` executable
      # (``ffprobe`` above is resolved from PATH and bound by digest), and
      # where path mode has to realize the selector it refuses it as a
      # library ("selects a library ... has no realization for it").
      # Declare it once the catalog names the ``ffmpeg`` executable.
    else:
      "gcc >=12"
    # ``just`` is declared because the ``Justfile`` recipes (``just build``,
    # ``just test``) run inside this package's environment: CI runs them
    # through ``dev-exec`` after ``repro build`` / ``repro test``. On Windows
    # there is no flake dev shell to supply it, and an undeclared ``just``
    # was not found there ("The term 'just' is not recognized").
    "just >=1"

  # Library declaration — the importable ``src/`` surface when this package
  # is consumed via ``uses: "isonim_cocoa"`` (e.g. the deferred cocoa-adapter
  # tests in ``isonim-render-serve``). The umbrella entry is
  # ``src/isonim_cocoa/renderer.nim`` (consumers ``import
  # isonim_cocoa/renderer``); the ``appkit/*`` / ``foundation`` /
  # ``objc_runtime`` submodules are importable too. Like
  # ``isonim-render-serve``'s ``library`` marker this is a consumption
  # facade, not a standalone src-compile edge (the src is macOS-only; the
  # engine threads it onto a macOS consumer's ``nim c --path``).
  library isonim_cocoa

  build:
    # Two-edge test template: one compile BUILD edge + one EXECUTE edge
    # per host-runnable test file, so a compiled test is cached apart from
    # its run.
    # BUILD halves collect into ``test-builds`` (compile verification);
    # EXECUTE halves into ``test`` so ``repro test`` / ``repro build test``
    # materialise the runnable closure (each execute edge transitively
    # depends on its build edge).
    #
    # Compile flags reproduce the IsoNim default matrix point
    # (``--mm:orc -d:release --threads:on``): ``mm = "orc"``,
    # ``defines = @["release"]``, ``threadsOn`` (wrapper default true).
    # ``paths = @["src"]`` mirrors the repo's ``nim.cfg`` ``--path:src``
    # (harmless — the ``else:`` arm reaches nothing under ``src``); ``src``
    # is an ``extraInput`` so the tree is a declared input of the compile.
    var testBuildActions: seq[BuildActionDef] = @[]
    var testExecuteActions: seq[BuildActionDef] = @[]

    proc emitTestPair(source, binary: string;
                      buildActions, executeActions: var seq[BuildActionDef]) =
      var lastSlash = -1
      for i in 0 ..< binary.len:
        if binary[i] == '/' or binary[i] == '\\':
          lastSlash = i
      let stem =
        if lastSlash >= 0: binary[lastSlash + 1 .. ^1]
        else: binary
      let edge = buildNimUnittest.build(
        source = source,
        binary = binary,
        defines = @["release"],
        paths = @["src"],
        mm = "orc",
        extraInputs = @["src"],
        actionId = "isonim_cocoa.test_build." & stem)
      buildActions.add(edge.action)
      # ``registerImplicitName = false`` because the BUILD edge already owns
      # the binary basename as the implicit target name; the explicit
      # ``actionId`` is the execute edge's selector (two-edge shape).
      let executeEdge = edge.testBinary.run(
        actionId = "isonim_cocoa.test_execute." & stem,
        registerImplicitName = false)
      executeActions.add(executeEdge)

    for spec in hostRunnableTestSpecs:
      emitTestPair(spec.source, spec.binary,
        testBuildActions, testExecuteActions)

    discard collect("test", testExecuteActions)
    discard collect("test-builds", testBuildActions)
