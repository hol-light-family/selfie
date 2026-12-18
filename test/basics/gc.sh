#!/bin/bash
# The garbage collector works in the resumed session with the state that it
# had at the checkpoint: finalisers and GC alarms registered before the
# checkpoint run after the resume, weak pointers set before the checkpoint
# are cleared, bigarrays allocated before the checkpoint (memory from malloc,
# outside the OCaml heap) are freed, the parameters set with Gc.set are kept,
# and the heap, checkpointed full of garbage, can be collected and compacted.
#
#   test/basics/gc.sh <HOL Light directory> <work directory>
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
absent "$WORK/1.log" "Error:" "no errors in the phrases before the checkpoint"
check "$WORK/1.log" "val finalised0 : int = 0" "no finaliser ran before the checkpoint"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
absent "$WORK/2.log" "Error:" "no errors in the resumed session"
check "$WORK/2.log" "finalised: 1000, bigarrays collected: 20" "finalisers registered before the checkpoint run after the resume, bigarrays from before it are collected"
check "$WORK/2.log" "weak live: 0" "weak pointers set before the checkpoint are cleared"
check "$WORK/2.log" "alarm ran: true" "GC alarm created before the checkpoint runs"
check "$WORK/2.log" "table: 200000 20000300000 true" "hash table intact after GC and compaction"
check "$WORK/2.log" "space_overhead: 150" "Gc.set parameters kept"
check "$WORK/2.log" "collections: true" "GC counters go on from the checkpoint"
check "$WORK/2.log" "new finaliser: 1, new weak: false" "finalisers and weak pointers set after the resume"
check "$WORK/2.log" "|- 6 * 7 = 42" "proof after the GC"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
