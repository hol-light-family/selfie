#!/bin/bash
# Bigarrays (memory from malloc, outside the OCaml heap) survive the checkpoint.
#
#   test/basics/bigarray.sh <HOL Light directory> <work directory>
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

hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "ba: 14999997 37035" "bigarray from before the checkpoint"
check "$WORK/2.log" "bytes: 20000000 x" "bytes from before the checkpoint"
check "$WORK/2.log" "ba2: 7 ba again: 14999997" "new bigarray after the resume, and GC"

finish
