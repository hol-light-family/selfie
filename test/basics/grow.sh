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

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let big = Array.init 10_000_000 (fun i -> i);;
let strs = List.init 200_000 string_of_int;;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
echo "  image: $(du -h "$IMG" | cut -f1)"

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let sum a = Array.fold_left (+) 0 a;;
print_endline ("sum: " ^ string_of_int (sum big));;
print_endline ("strings: " ^ string_of_int (List.length strs) ^ " " ^ List.nth strs 199_999);;
let more = Array.init 10_000_000 (fun i -> 2 * i);;
Gc.full_major ();;
Gc.compact ();;
print_endline ("sum after gc: " ^ string_of_int (sum big));;
print_endline ("more: " ^ string_of_int (sum more));;
print_endline ("strings after gc: " ^ List.nth strs 199_999);;
let th = ARITH_RULE `7 * 6 = 42`;;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "sum: 49999995000000" "array from before the checkpoint"
check "$WORK/2.log" "strings: 200000 199999" "list from before the checkpoint"
check "$WORK/2.log" "sum after gc: 49999995000000" "array after a full major GC and compaction"
check "$WORK/2.log" "more: 99999990000000" "array allocated after the restore"
check "$WORK/2.log" "strings after gc: 199999" "list after GC"
check "$WORK/2.log" "|- 7 * 6 = 42" "proof after the GC"

finish
