#!/bin/bash
# Signal handlers installed with Sys.signal work in the resumed session.
#
#   test/basics/signal.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
Sys.set_signal Sys.sigusr1 (Sys.Signal_handle (fun _ -> print_endline "handler: got USR1"));;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let _ = Sys.command "kill -USR1 $PPID";;
let _ = Sys.command "sleep 0.3";;
let th = ARITH_RULE `1 + 2 = 3`;;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "handler: got USR1" "OCaml signal handler runs after the resume"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
