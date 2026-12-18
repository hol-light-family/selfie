#!/bin/bash
# Library files can be loaded before the checkpoint and after the restore.
#
#   test/basics/load.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
needs "Library/binary.ml";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "val FINITE_BITSET : thm" "library loaded before the checkpoint"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
FINITE_BITSET;;
needs "Library/iter.ml";;
ITER_1;;
needs "Library/binary.ml";;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "val it : thm" "theorem from the library loaded before the checkpoint"
check "$WORK/2.log" "val ITER_1 : thm" "library loaded after the restore"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
