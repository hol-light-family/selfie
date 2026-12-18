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
OCAMLRUNPARAM=l=200000 hol_start > "$WORK/1.log" 2>&1 < "$(phrases 1)"
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "val r1 : bool = true" "Stack_overflow before the checkpoint"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "val r2 : bool = true" "Stack_overflow after the resume"
check "$WORK/2.log" "count: 50000" "recursion after the resume"
check "$WORK/2.log" "val r3 : bool = true" "Stack_overflow again"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
