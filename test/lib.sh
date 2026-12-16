# Common code of the tests. Source it from a test:
#
#   . "$(dirname "$0")/../lib.sh"
#   test_init "$@"            # <HOL Light directory> <work directory>
#
# test_init sets HOL (HOL Light directory), WORK (a work directory of the test
# alone, so that tests can run in parallel) and SELFIE (this repository), and
# defines:
#
#   hol_start            start HOL Light with the input on stdin
#   hol_restore <image>  resume a checkpoint, with the input on stdin
#   HOL_LOAD             the lines that make Selfie.snap available, to be put
#                        first in the input of hol_start (empty on macOS)
#   check <log> <text> <what>   note a failure if <log> lacks <text>
#   status <exit status> <what>  note a failure if the status is not 0
#   noerrors <log>       note a failure if <log> has an exception or a crash
#   finish               print PASS or FAILED and exit
#
# A test exits with 0 if it passes, 77 if it is skipped and anything else if
# it fails.

SELFIE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SKIP=77

# Done once for all tests (test/run.sh does it before starting them): use the
# OCaml of the HOL Light directory, check that HOL Light is ready, and build
# selfie.cma on Linux.
prepare() {
  local hol=$1
  if [ -d "$hol/_opam" ]; then
    eval "$(opam env --switch "$hol/" --set-switch)"
  fi
  case "$(uname -s)" in
  Darwin)
    # ocaml-hol must have been linked with selfie: HOL Light built with
    # HOLLIGHT_SELFIE=<this directory> and hol-light-selfie.patch applied.
    if ! grep -q '^export HOLLIGHT_SELFIE=.' "$hol/hol.sh"; then
      echo "$hol was not built with HOLLIGHT_SELFIE (see README.md)" >&2
      return 1
    fi;;
  Linux)
    make -s -C "$SELFIE" clean all > /dev/null || return 1;;
  *) echo "unsupported system" >&2; return 1;;
  esac
  export SELFIE_TEST_PREPARED=1
}

test_init() {
  if [ $# -ne 2 ]; then
    echo "usage: $0 <HOL Light directory> <work directory>" >&2
    exit 1
  fi
  HOL=$(cd "$1" && pwd)
  mkdir -p "$2"
  WORK=$(cd "$2" && pwd)
  if [ -z "${SELFIE_TEST_PREPARED:-}" ]; then
    prepare "$HOL" || exit 1
  fi
  export LINE_EDITOR=env
  fail=0

  case "$(uname -s)" in
  Darwin)
    hol_start()   { "$HOL/hol.sh"; }
    hol_restore() { "$HOL/hol.sh" -restore "$1"; }
    HOL_LOAD=""
    ;;
  Linux)
    # selfie.cma is loaded into the usual ocaml-hol. ASLR is disabled for
    # the original program and for the image, since the vDSO is not
    # preserved by an image (see NOTES). An image is an executable.
    hol_start()   { setarch "$(uname -m)" -R "$HOL/hol.sh"; }
    hol_restore() { setarch "$(uname -m)" -R "$1"; }
    HOL_LOAD="#directory \"$SELFIE\";;
#load \"selfie.cma\";;"
    ;;
  esac
}

check() {  # check <log> <text> <what>
  if grep -qF -- "$2" "$1"; then
    echo "  ok: $3"
  else
    echo "  FAIL: $3 (see $1)"
    fail=1
  fi
}

status() {  # status <exit status> <what>: the program must exit normally
  if [ "$1" != 0 ]; then
    echo "  FAIL: $2 exited with status $1"
    fail=1
  fi
}

noerrors() {  # noerrors <log>: no uncaught exception or crash in the log
  if grep -q "Exception\|Fatal error\|Segmentation\|Illegal instruction\|Bus error" "$1"; then
    echo "  FAIL: errors in $1"
    fail=1
  fi
}

finish() {
  if [ "$fail" = 0 ]; then echo PASS; else echo FAILED; fi
  exit "$fail"
}
