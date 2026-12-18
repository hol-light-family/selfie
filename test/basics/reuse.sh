#!/bin/bash
# The same image can be resumed several times, each time from the same state.
#
#   test/basics/reuse.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let counter = ref 0;;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

for i in 1 2; do
  hol_restore "$IMG" > "$WORK/resume$i.log" 2>&1 <<'END'
incr counter;;
print_endline ("counter: " ^ string_of_int !counter);;
END
  status $? "hol_restore (resume$i.log)"
  noerrors "$WORK/resume$i.log"
  check "$WORK/resume$i.log" "counter: 1" "resume $i starts from the checkpoint"
done

finish
