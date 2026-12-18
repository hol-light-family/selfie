#!/bin/bash
# Selfie.snap raises Sys_error (or Invalid_argument for a string with a NUL
# character) when it cannot write the image, and the session goes on and can
# still take a checkpoint.
#
#   test/basics/errors.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let catch f = try ignore (f ()); "no exception" with
  | Sys_error m -> "Sys_error: " ^ m
  | Invalid_argument m -> "Invalid_argument: " ^ m;;
print_endline ("dir: " ^ catch (fun () -> Selfie.snap "$WORK/no/such/dir/x.img"));;
print_endline ("empty: " ^ catch (fun () -> Selfie.snap ""));;
print_endline ("nul: " ^ catch (fun () -> Selfie.snap "a\000b"));;
print_endline ("directory: " ^ catch (fun () -> Selfie.snap "$WORK"));;
let v = "still here";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "dir: Sys_error: selfie:" "missing directory: Sys_error"
check "$WORK/1.log" "no/such/dir/x.img" "the message names the file"
check "$WORK/1.log" "empty: Sys_error: selfie:" "empty path: Sys_error"
check "$WORK/1.log" "nul: Invalid_argument: Selfie.snap" "NUL character: Invalid_argument"
check "$WORK/1.log" "directory: Sys_error: selfie:" "a directory: Sys_error"
check "$WORK/1.log" "bool = false" "checkpoint after the errors"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
if ls "$WORK"/*.tmp > /dev/null 2>&1; then
  echo "  FAIL: temporary file left in $WORK"; fail=1
else
  echo "  ok: no temporary file left"
fi

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
print_endline ("v: " ^ v);;
END
status $? "hol_restore (2.log)"
check "$WORK/2.log" "v: still here" "image taken after the errors resumes"

finish
