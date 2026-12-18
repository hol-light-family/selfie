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
#   phrases <n>          the input of session <n> of the test (see below):
#                        writes it to $WORK/<n>.ml and prints that path
#   HOL_LOAD             the lines that make Selfie.snap available, to be put
#                        first in the input of hol_start (empty on macOS)
#   check <log> <text> <what>   note a failure if <log> lacks <text>
#   absent <log> <text> <what>  note a failure if <log> has <text>
#   status <exit status> <what>  note a failure if the status is not 0
#   noerrors <log>       note a failure if <log> has an exception or a crash
#   finish               print PASS or FAILED and exit
#   linux_only           skip the test unless on Linux (call before test_init)
#
# The phrases that a test types into HOL Light are in files next to it:
# test/<suite>/<topic><n>.ml for session <n> (whose log is usually <n>.log),
# used as
#
#   hol_start < "$(phrases 1)" > "$WORK/1.log" 2>&1
#
# In these files, @NAME@ (NAME in capitals) stands for the value of the shell
# variable NAME of the test, e.g. @HOL_LOAD@, @IMG@ or @WORK@; an unset
# variable is an error.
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
    # selfie.cma is built with the ocamlc in PATH and loaded into ocaml-hol,
    # so both must come from the same OCaml (with another one, #load fails
    # with "inconsistent assumptions over interface Stdlib").
    local hv ov
    hv=$("$hol/ocaml-hol" -version 2>/dev/null | sed -n 's/^The OCaml toplevel, version //p')
    ov=$(ocamlc -version 2>/dev/null)
    if [ -z "$hv" ]; then
      echo "cannot run $hol/ocaml-hol -version: HOL Light is not built, or" \
        "its OCaml is not the one of this shell (activate its opam switch:" \
        "eval \$(opam env --switch <switch> --set-switch))" >&2
      return 1
    fi
    if [ "$hv" != "$ov" ]; then
      echo "$hol/ocaml-hol is OCaml $hv but ocamlc in PATH is OCaml" \
        "${ov:-(none)}, so selfie.cma could not be loaded; activate the opam" \
        "switch HOL Light was built with:" \
        "eval \$(opam env --switch <switch> --set-switch)" >&2
      return 1
    fi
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
  PHRASES=$(cd "$(dirname "$0")" && pwd)/$(basename "$0" .sh)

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

phrases() {  # phrases <n>: see above
  local src="$PHRASES$1.ml" dst="$WORK/$1.ml" line out name
  local re='@([A-Z][A-Z0-9_]*)@'
  if [ ! -f "$src" ]; then
    echo "  FAIL: no file $src" >&2; return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    out=""
    while [[ $line =~ $re ]]; do
      name=${BASH_REMATCH[1]}
      if ! declare -p "$name" > /dev/null 2>&1; then
        echo "  FAIL: $src: @$name@, but $name is not set" >&2; return 1
      fi
      out=$out${line%%"${BASH_REMATCH[0]}"*}${!name}
      line=${line#*"${BASH_REMATCH[0]}"}
    done
    printf '%s\n' "$out$line"
  done < "$src" > "$dst" || return 1
  echo "$dst"
}

check() {  # check <log> <text> <what>
  if grep -qF -- "$2" "$1"; then
    echo "  ok: $3"
  else
    echo "  FAIL: $3 (see $1)"
    fail=1
  fi
}

absent() {  # absent <log> <text> <what>
  if grep -qF -- "$2" "$1"; then
    echo "  FAIL: $3 (see $1)"
    fail=1
  else
    echo "  ok: $3"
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

linux_only() {
  if [ "$(uname -s)" != Linux ]; then
    echo "SKIP: Linux only"
    exit "$SKIP"
  fi
}

finish() {
  if [ "$fail" = 0 ]; then echo PASS; else echo FAILED; fi
  exit "$fail"
}
