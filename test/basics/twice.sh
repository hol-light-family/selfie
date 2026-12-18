#!/bin/bash
# A resumed session can be checkpointed again, and that checkpoint resumed.
#
#   test/basics/twice.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/first.img
IMG2=$WORK/second.img
rm -f "$IMG" "$IMG2"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let marker = ref "first";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<END
marker := "second";;
Selfie.snap "$IMG2";;
print_endline "after second snap";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "bool = true" "first resume"
check "$WORK/2.log" "after second snap" "session continues after the second checkpoint"
[ -f "$IMG2" ] || { echo "  FAIL: no second image"; cat "$WORK/2.log"; exit 1; }

hol_restore "$IMG2" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("marker: " ^ !marker);;
let th = ARITH_RULE `1 + 1 = 2`;;
END
status $? "hol_restore (3.log)"
noerrors "$WORK/3.log"
check "$WORK/3.log" "marker: second" "state of the second checkpoint"
check "$WORK/3.log" "|- 1 + 1 = 2" "proof after the second resume"

finish
