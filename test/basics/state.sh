#!/bin/bash
# The state of a session (values, theorems) is there after the checkpoint is resumed.
#
#   test/basics/state.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let marker = ref "set before the checkpoint";;
let th1 = ARITH_RULE \`2 + 2 = 4\`;;
Selfie.snap "$IMG";;
print_endline "after snap";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "bool = false" "Selfie.snap returned false"
check "$WORK/1.log" "after snap" "original session continues"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
echo "  image: $(du -h "$IMG" | cut -f1)"

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
print_endline ("marker: " ^ !marker);;
th1;;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "bool = true" "Selfie.snap returned true after the restore"
check "$WORK/2.log" "marker: set before the checkpoint" "value from before the checkpoint"
check "$WORK/2.log" "|- 2 + 2 = 4" "theorem from before the checkpoint"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
