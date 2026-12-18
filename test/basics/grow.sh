#!/bin/bash
# A big heap survives the checkpoint, and the resumed session can allocate more and run the garbage collector.
#
#   test/basics/grow.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 < "$(phrases 1)"
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
echo "  image: $(du -h "$IMG" | cut -f1)"

hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "sum: 49999995000000" "array from before the checkpoint"
check "$WORK/2.log" "strings: 200000 199999" "list from before the checkpoint"
check "$WORK/2.log" "sum after gc: 49999995000000" "array after a full major GC and compaction"
check "$WORK/2.log" "more: 99999990000000" "array allocated after the restore"
check "$WORK/2.log" "strings after gc: 199999" "list after GC"
check "$WORK/2.log" "|- 7 * 6 = 42" "proof after the GC"

finish
