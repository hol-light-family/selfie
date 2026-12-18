#!/bin/bash
# Deep recursion raises Stack_overflow, in the original and in the resumed session, and the session goes on.
#
#   test/basics/stack-overflow.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

# a small limit for the OCaml stack (in words), so that the test is quick
OCAMLRUNPARAM=l=200000 hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let rec deep n = 1 + deep (n + 1);;
let overflowed () = try ignore (deep 0); false with Stack_overflow -> true;;
let r1 = overflowed ();;
let rec count n = if n = 0 then 0 else 1 + count (n - 1);;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "val r1 : bool = true" "Stack_overflow before the checkpoint"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let r2 = overflowed ();;
print_endline ("count: " ^ string_of_int (count 50000));;
let r3 = overflowed ();;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "val r2 : bool = true" "Stack_overflow after the resume"
check "$WORK/2.log" "count: 50000" "recursion after the resume"
check "$WORK/2.log" "val r3 : bool = true" "Stack_overflow again"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
