#!/bin/bash
# Exceptions work in a resumed session: functions defined before the
# checkpoint that raise (caught or not), exceptions raised by the runtime, a
# checkpoint taken inside a try block (the handler must still be there after
# the resume), and backtraces.
#
#   test/basics/exceptions.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 < "$(phrases 1)"
status $? "hol_start (1.log)"
check "$WORK/1.log" 'val r_inside : string = "in the original session"' "handler of a try block around the checkpoint (original)"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
absent_crash() { # no crash in the log (uncaught exceptions are expected here)
  if grep -q "Fatal error\|Segmentation\|Illegal instruction\|Bus error" "$1"; then
    echo "  FAIL: crash in $1"; fail=1
  else
    echo "  ok: no crash"
  fi
}
absent_crash "$WORK/2.log"
check "$WORK/2.log" 'val r1 : string = "from thrower"' "exception raised by a function from before the checkpoint"
check "$WORK/2.log" "Exception: My_error \"from thrower\"." "uncaught exception is reported, session continues"
check "$WORK/2.log" 'val r2 : string = "not found"' "exception from deep recursion"
check "$WORK/2.log" 'val r3 : string = "reraised from thrower"' "exception re-raised from a handler"
check "$WORK/2.log" 'val r4 : string = "getenv"' "Not_found from the runtime"
check "$WORK/2.log" 'val r5 : string = "sys_error"' "Sys_error from a C primitive"
check "$WORK/2.log" 'val r6 : string = "div0"' "Division_by_zero"
check "$WORK/2.log" 'val r7 : string = "bounds"' "Invalid_argument (bounds check)"
check "$WORK/2.log" 'val r8 : string = "boom"' "failwith"
check "$WORK/2.log" 'val r9 : string = "assert"' "assert false"
check "$WORK/2.log" 'val r10 : string = "snap error"' "Selfie.snap error in the resumed session"
check "$WORK/2.log" "backtrace: present" "backtrace in the resumed session"
check "$WORK/2.log" "Exception: Not_found." "second uncaught exception"
check "$WORK/2.log" 'val r_inside : string = "after the resume"' "handler around the checkpoint catches the exception after the resume"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
