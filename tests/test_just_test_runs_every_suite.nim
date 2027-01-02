## `just test` runs every test suite in `tests/`.
##
## WHY.  `just test` is what both workflows run (the step-per-recipe
## "Nim tests (macOS)" job in `ci.yml` runs the same recipes, and
## `ci-reprobuild.yml` runs `just test` itself).  Its recipes name their suites
## by hand, and eleven `tests/test_*.nim` suites once sat in no recipe at all,
## so no gate ever ran them.  A hand-kept list drifts the same way whenever a
## suite is added.  This test fails when that happens again.
##
## WHAT THIS CHECKS.  It asks `just` itself what the recipe would run, rather
## than reading the Justfile, so it follows `test` through every sub-recipe it
## depends on:
##   1. `just --dry-run test` prints each command of `test` and of its
##      dependencies, transitively, without running them.
##   2. A command counts a `tests/test_*.nim` file only if it RUNS it
##      (`nim c -r ...`, `nim r ...`, or `scripts/test-ios-sim.sh ...`,
##      which builds each file it is given for the iOS simulator and runs
##      it there); a compile-only command such as the `build` recipe's does
##      not count.  A printed shell loop
##      `for v in a b c; do ... "tests/$v.nim" ...; done` is expanded, so a
##      recipe that loops over stems is read as the files it runs.
##   3. Every `tests/test_*.nim` on disk must be counted, except the suites in
##      `TestAllOnly`.  Those need the `../isonim` sibling's full component
##      set and render through it, or need Xcode's iOS simulator (and, for
##      the iOS task app entry, the `../isonim-examples` and
##      `../isonim-render-serve` siblings), so they
##      run in `just test-all`, not `just test`; for them the same probe is
##      run on `just --dry-run test-all`, and each must be reached there.  A
##      file reached by neither
##      fails the test by name.
##   4. CONTROL.  The probe must count this file and `test_objc_runtime.nim`.
##      If it counts neither, it parsed nothing from `just`, every verdict
##      above would be vacuous, and the run fails saying so.
##
## Requires `just` on PATH (the flake dev shell provides it).  A missing `just`
## is a failure, not a skip: this suite exists to check the recipe and cannot
## do that without the tool that runs it.
##
## Imports only the standard library, so it needs neither AppKit nor the
## isonim sibling.  NO MOCKS: the real `just` and the real Justfile.

import std/[algorithm, os, osproc, re, sets, strutils]

const
  SelfSource = currentSourcePath()
  ControlSuite = "tests/test_objc_runtime.nim"
  TestAllOnly = ["tests/test_cross_renderer.nim",
                 "tests/test_scenario_snapshots.nim",
                 "tests/test_uikit_renderer.nim",
                 "tests/test_css_capabilities_uikit.nim",
                 "tests/test_uikit_loading_boundary_conformance.nim",
                 "tests/test_run_loop_pump.nim",
                 "tests/test_ios_task_entry.nim",
                 "tests/test_ios_settings_entry.nim"]
    ## Suites run by `just test-all` instead of `just test`.  Keep this list
    ## short and say why a suite is on it:
    ## - cross renderer and scenario snapshots (`test-cross`,
    ##   `test-scenarios`): render through the isonim sibling's components;
    ## - the UIKit suites (`test-ios-sim`): import UIKit, or drive the main
    ##   run loop the way the iOS app does (`test_run_loop_pump`), so they
    ##   run on the iOS simulator, which `just test`'s hosts (the CI legs)
    ##   lack;
    ##   the iOS task and settings app entries also need the
    ##   isonim-examples and isonim-render-serve siblings.
  IosSimRunner = "scripts/test-ios-sim.sh"
    ## Runs every `tests/test_*.nim` it is given, on the iOS simulator.

var failures = 0

proc fail(msg: string) =
  inc failures
  echo "  FAIL  ", msg

proc pass(msg: string) =
  echo "  ok    ", msg

proc normal(p: string): string =
  ## Checkout-relative with forward slashes, the form `just` prints.
  p.replace('\\', '/')

proc runsSuites(cmd: string): bool =
  ## True when `cmd` compiles AND runs what it names: `nim c -r` / `nim r`,
  ## or the iOS simulator runner.
  let toks = cmd.splitWhitespace()
  for t in toks:
    if t.strip(chars = {'"', '\''}).normal.endsWith(IosSimRunner):
      return true
  let i = toks.find("nim")
  if i < 0 or i + 1 >= toks.len: return false
  toks[i + 1] == "r" or (toks[i + 1] in ["c", "compile"] and "-r" in toks)

proc testFilesNamedIn(cmd: string): seq[string] =
  ## Every `tests/test_*.nim` token of one command that runs its files.
  if not runsSuites(cmd): return
  for raw in cmd.splitWhitespace():
    let tok = raw.strip(chars = {'"', '\'', ';'}).normal
    if tok.startsWith("tests/test_") and tok.endsWith(".nim"):
      result.add tok

proc expandLoop(line: string): seq[string] =
  ## `for v in a b c; do BODY; done` becomes BODY once per item, with `$v`
  ## and `${v}` substituted.  Any other line is returned as it is.
  var m: array[3, string]
  if line.match(re"^for\s+(\w+)\s+in\s+(.*?);\s*do\s+(.*?);?\s*done\s*$", m):
    for item in m[1].splitWhitespace():
      result.add m[2].multiReplace(("${" & m[0] & "}", item),
                                   ("$" & m[0], item))
  else:
    result.add line

proc reachedBy(justExe, recipe: string): HashSet[string] =
  ## The `tests/test_*.nim` files `just <recipe>` runs, from its dry run.
  result = initHashSet[string]()
  let (dry, code) = execCmdEx(quoteShell(justExe) & " --dry-run " & recipe,
                              options = {poStdErrToStdOut, poUsePath})
  if code != 0:
    fail "`just --dry-run " & recipe & "` exited " & $code & ":\n" & dry
    return
  for line in dry.splitLines():
    for cmd in expandLoop(line.strip()):
      for f in testFilesNamedIn(cmd):
        result.incl f

proc main() =
  let root = SelfSource.parentDir.parentDir
  setCurrentDir(root)

  let justExe = findExe("just")
  if justExe.len == 0:
    echo "just-test-coverage: no `just` on PATH; cannot ask what `just test` runs"
    quit 1

  var onDisk: seq[string]
  for path in walkFiles("tests/test_*.nim"):
    onDisk.add path.normal
  onDisk.sort()

  let reached = reachedBy(justExe, "test")

  # 4. Control: the probe recognises the files it must recognise.
  let selfRel = "tests/" & SelfSource.extractFilename
  if selfRel notin reached and ControlSuite notin reached:
    fail "the probe counted neither " & selfRel & " nor " & ControlSuite &
      " in `just --dry-run test`; it parsed nothing, so the check is vacuous"

  # 3. Every suite on disk is reached by `test`, or by `test-all` if listed.
  var missing: seq[string]
  var deferred: seq[string]
  for f in onDisk:
    if f in reached: continue
    if f in TestAllOnly: deferred.add f
    else: missing.add f
  if missing.len == 0:
    pass "`just test` runs " & $(onDisk.len - deferred.len) & " of " &
      $onDisk.len & " tests/test_*.nim files; the rest are test-all only: " &
      deferred.join(", ")
  else:
    fail "`just test` does not run: " & missing.join(", ")

  if deferred.len > 0:
    let all = reachedBy(justExe, "test-all")
    var lost: seq[string]
    for f in deferred:
      if f notin all: lost.add f
    if lost.len == 0:
      pass "`just test-all` runs " & deferred.join(", ")
    else:
      fail "listed as test-all only but not run by `just test-all`: " &
        lost.join(", ")

  # A stale entry in TestAllOnly would hide nothing, but say so.
  for f in TestAllOnly:
    if f notin onDisk:
      fail "TestAllOnly names " & f & ", which is not in tests/"

  if failures > 0:
    echo "just-test-coverage: FAIL (", failures, ")"
    quit 1
  echo "just-test-coverage: PASS"

main()
