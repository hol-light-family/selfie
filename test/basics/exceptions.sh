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

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
Printexc.record_backtrace true;;
exception My_error of string;;
let thrower () = raise (My_error "from thrower");;
let nested n = let rec go k = if k = 0 then raise Not_found else 1 + go (k - 1) in go n;;
let with_cleanup () = try thrower () with e -> print_endline "cleanup"; raise e;;
(* a checkpoint inside a try block *)
let inside () =
  try
    if Selfie.snap "$IMG" then raise (Failure "after the resume")
    else raise (Failure "in the original session")
  with Failure m -> m;;
let r_inside = inside ();;
END
status $? "hol_start (1.log)"
check "$WORK/1.log" 'val r_inside : string = "in the original session"' "handler of a try block around the checkpoint (original)"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let r1 = (try thrower () with My_error m -> m);;
thrower ();;
let r2 = (try ignore (nested 1000); "" with Not_found -> "not found");;
let r3 = (try with_cleanup () with My_error m -> "reraised " ^ m);;
let r4 = (try ignore (Sys.getenv "SELFIE_NO_SUCH_VARIABLE"); "" with Not_found -> "getenv");;
let r5 = (try ignore (open_in "/nonexistent/file"); "" with Sys_error _ -> "sys_error");;
let r6 = (try ignore (1 / (Array.length [||])); "" with Division_by_zero -> "div0");;
let r7 = (try ignore ([|1|].(Array.length [|1|])); "" with Invalid_argument _ -> "bounds");;
let r8 = (try failwith "boom" with Failure m -> m);;
let r9 = (try assert false with Assert_failure _ -> "assert");;
let r10 = (try ignore (Selfie.snap "/nonexistent/dir/x.img"); "" with Sys_error _ -> "snap error");;
let bt = (try thrower () with _ -> Printexc.get_backtrace ());;
print_endline ("backtrace: " ^ (if String.length bt > 0 then "present" else "empty"));;
thrower ();;
Not_found |> raise;;
print_endline "session done";;
END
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
