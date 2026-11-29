## The non-macOS arms of the capture and encoder suites report SKIPPED.
##
## WHY.  The Metal capture and VideoToolbox suites are the build graph's test
## edges (`repro.nim`'s `hostRunnableTestSpecs`), and the reprobuild CI runs
## them on Linux and Windows too.  AppKit, Metal and VideoToolbox do not exist
## there, so each file is `when defined(macosx): <suite> else: <placeholder>`.
## The placeholder once was `test "skipped on non-macOS hosts": check true`,
## which `std/unittest` counts as a PASS: those legs reported six passing
## tests that checked nothing.  A platform limit is a skip, so each
## placeholder must call `skip()`, which is counted as `[SKIPPED]`.
##
## WHAT THIS CHECKS, for every `tests/test_*.nim` whose top level is
## `when defined(macosx):` ... `else:` (this host is macOS, so the `else:` arm
## cannot run here; it is read and type-checked instead):
##   1. the `else:` arm calls `skip()` and holds no `check true`;
##   2. the `else:` arm compiles for a non-macOS target: `nim check
##      --os:linux` on the file (semantic check only, no C compiler, so it
##      runs on this host), so a placeholder that does not build off macOS
##      fails here rather than on the Linux leg;
##   3. CONTROL: every file `repro.nim` names in `hostRunnableTestSpecs` is
##      one of the files found, so a change in how the files are written
##      cannot make this test pass by finding none of them.
##
## Requires `nim` on PATH (the flake dev shell provides it); a missing `nim`
## is a failure, not a skip.  Imports only the standard library.  NO MOCKS:
## the real test sources and the real compiler.

import std/[algorithm, os, osproc, sets, strutils]

const SelfSource = currentSourcePath()

var failures = 0

proc fail(msg: string) =
  inc failures
  echo "  FAIL  ", msg

proc pass(msg: string) =
  echo "  ok    ", msg

proc nonMacosArm(source: string): string =
  ## The text of the file's top-level `else:` arm of a top-level
  ## `when defined(macosx):`, or "" when the file has no such pair.
  var inWhen = false
  var armStart = -1
  let lines = source.splitLines()
  for i, line in lines:
    if line.startsWith("when defined(macosx):"):
      inWhen = true
    elif inWhen and line == "else:":
      armStart = i + 1
  if armStart < 0: return ""
  lines[armStart .. ^1].join("\n")

proc hostRunnableSpecs(recipe: string): seq[string] =
  ## The `source:` paths of `repro.nim`'s `hostRunnableTestSpecs`.
  for line in recipe.splitLines():
    let at = line.find("CocoaTestSpec(source: \"")
    if at >= 0:
      let start = at + "CocoaTestSpec(source: \"".len
      let stop = line.find('"', start)
      if stop > start: result.add line[start ..< stop]

proc main() =
  let root = SelfSource.parentDir.parentDir
  setCurrentDir(root)
  let nimExe = findExe("nim")
  if nimExe.len == 0:
    echo "non-macos-placeholders: no `nim` on PATH"
    quit 1

  var gated: seq[string]
  for path in walkFiles("tests/test_*.nim"):
    let file = path.replace('\\', '/')
    let arm = nonMacosArm(readFile(file))
    if arm.len == 0: continue
    gated.add file
    if "skip()" in arm and "check true" notin arm:
      pass file & ": the non-macOS arm calls skip()"
    else:
      fail file & ": the non-macOS arm must call skip() and hold no " &
        "`check true` (a placeholder that passes counts as a passing test)"
    # Type-check the file for Linux, where the `else:` arm is the program.
    let cmd = quoteShell(nimExe) & " check --hints:off --os:linux " &
      "--nimcache:" & quoteShell("nimcache/non_macos_check") & " " &
      quoteShell(file)
    let (output, code) = execCmdEx(cmd, options = {poStdErrToStdOut})
    if code == 0:
      pass file & ": compiles with --os:linux"
    else:
      fail file & ": `nim check --os:linux` exited " & $code & ":\n" & output
  gated.sort()

  # 3. Control.
  let specs = hostRunnableSpecs(readFile("repro.nim"))
  if specs.len == 0:
    fail "found no hostRunnableTestSpecs entry in repro.nim; the control " &
      "cannot run"
  let found = gated.toHashSet()
  for spec in specs:
    if spec in found:
      pass "control: " & spec & " was found and checked"
    else:
      fail "control: " & spec & " (a repro.nim test edge) was not found " &
        "as a `when defined(macosx): ... else:` file"

  if failures > 0:
    echo "non-macos-placeholders: ", failures, " failure(s)"
    quit 1
  echo "non-macos-placeholders: ", gated.len, " file(s) checked"

main()
