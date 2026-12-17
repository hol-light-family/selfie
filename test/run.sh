#!/bin/bash
# Run the tests, in parallel.
#
#   test/run.sh [-v] [-j <jobs>] [-w <work directory>] <HOL Light directory> [<test>...]
#
# A test is an executable script test/<suite>/<topic>.sh, which is called with
# the HOL Light directory and a work directory of its own
# (<work directory>/<suite>/<topic>); see test/lib.sh. By default all tests
# are run, all at once. Tests are named <suite>/<topic>; a test or a whole
# suite (<suite>) can be given instead. The output of each test is in
# <work directory>/<suite>/<topic>/test.log. Only one line per test is printed,
# with the path of the log of a failed test; with -v, the logs of the failed
# tests are printed too.
# Exit status: 0 if no test failed.

set -u
DIR=$(cd "$(dirname "$0")" && pwd)

JOBS=0
WORKDIR=""
VERBOSE=0
while [ $# -gt 0 ]; do
  case "$1" in
    -v) VERBOSE=1; shift;;
    -j) JOBS=$2; shift 2;;
    -w) WORKDIR=$2; shift 2;;
    --one) break;;
    *) break;;
  esac
done

# Internal: run one test and record its status.
#   run.sh --one <work directory> <HOL Light directory> <name>
if [ "${1:-}" = "--one" ]; then
  work=$2; hol=$3; name=$4
  mkdir -p "$work/$name"
  start=$SECONDS
  bash "$DIR/$name.sh" "$hol" "$work/$name" > "$work/$name/test.log" 2>&1
  st=$?
  echo "$st $((SECONDS - start))" > "$work/$name/status"
  exit 0
fi

if [ $# -lt 1 ]; then
  echo "usage: $0 [-v] [-j <jobs>] [-w <work directory>] <HOL Light directory> [<test>...]" >&2
  exit 1
fi
HOL=$(cd "$1" && pwd)
shift
TESTS=()
if [ $# -eq 0 ]; then set -- ""; fi
for a in "$@"; do
  if [ -f "$DIR/$a.sh" ]; then
    TESTS+=("$a")
  else
    found=0
    if [ -z "$a" ]; then pat=("$DIR"/*/*.sh); else pat=("$DIR/$a"/*.sh); fi
    for t in "${pat[@]}"; do
      [ -f "$t" ] || continue
      t=${t#"$DIR"/}
      TESTS+=("${t%.sh}")
      found=1
    done
    if [ $found = 0 ]; then echo "no such test: $a" >&2; exit 1; fi
  fi
done
[ ${#TESTS[@]} -gt 0 ] || { echo "no tests" >&2; exit 1; }
[ "$JOBS" -gt 0 ] || JOBS=${#TESTS[@]}

[ -n "$WORKDIR" ] || WORKDIR=$(mktemp -d)
mkdir -p "$WORKDIR"
WORKDIR=$(cd "$WORKDIR" && pwd)

# once for all tests, so that they do not build selfie at the same time
. "$DIR/lib.sh"
prepare "$HOL" || exit 1
echo "OCaml $(ocamlc -version), $(uname -sm), HOL Light in $HOL"
echo "running ${#TESTS[@]} test(s), $JOBS at a time; work directory $WORKDIR"

for t in "${TESTS[@]}"; do rm -rf "${WORKDIR:?}/$t"; done
printf '%s\n' "${TESTS[@]}" | xargs -P "$JOBS" -I{} "$DIR/run.sh" --one "$WORKDIR" "$HOL" {}

failed=0
for t in "${TESTS[@]}"; do
  read -r st secs < "$WORKDIR/$t/status" 2>/dev/null || { st=1; secs=0; }
  case "$st" in
    0)  r=PASS;;
    77) r=SKIP;;
    *)  r=FAIL; failed=1;;
  esac
  printf '%-4s %-28s %4ss\n' "$r" "$t" "$secs"
  if [ "$r" = FAIL ]; then
    if [ "$VERBOSE" = 1 ]; then sed 's/^/     | /' "$WORKDIR/$t/test.log"
    else echo "     log: $WORKDIR/$t/test.log"; fi
  fi
done
exit $failed
