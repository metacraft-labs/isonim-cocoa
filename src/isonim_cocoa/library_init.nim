## Initialising the Nim modules of a library whose host never calls
## `NimMain`.
##
## The iOS apps link their Nim code as a static library built with
## `--app:staticlib --noMain` (`build-nim-ios-lib.sh`), and their Swift
## shells call its C entry points directly. In such a library nothing calls
## `NimMain`, the procedure that runs every module's initialiser: the
## top-level statements and the initialisers of global variables (isonim's
## reactive graph wires up its flush in one, so without it no write ever
## reaches an effect). Nim's backend guide leaves calling it to the host
## ("Nim invocation example from C"): https://nim-lang.org/docs/backends.html
##
## Rather than make every host remember to, each C entry point calls
## `ensureNimInitialised` first. It calls `NimMain` once per process: the
## first entry call to arrive does, and every later one, whichever entry it
## is (the Stream app links two entries into one library), finds the
## modules initialised. In a full Nim program, such as a test binary,
## `NimMain` has already run before any entry is called, and this does
## nothing.
##
## Main thread only: the entries are UIKit calls, which a host makes on the
## main thread, so the check needs no lock.

proc nimMain() {.importc: "NimMain", cdecl.}
  ## Nim's generated program initialiser, defined in the main module's C
  ## file of every program and library Nim builds.

proc initialiserRan(): bool = true
  ## Called only by the initialiser of `modulesInitialised` below. A call,
  ## not a literal, so that the value is assigned by this module's
  ## initialiser at run time rather than placed in the C data section, where
  ## it would read true without any initialiser having run.

var modulesInitialised = initialiserRan()
  ## True once this module's initialiser has run, which `NimMain` does with
  ## every other module's: zero (false) in a process where `NimMain` has
  ## not run yet.

proc ensureNimInitialised*() =
  ## Run `NimMain` unless it has already run in this process. A library's C
  ## entry point calls this before anything else.
  if not modulesInitialised:
    nimMain()
