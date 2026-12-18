#!/bin/bash
# New proofs can be done in a resumed session.
#
#   test/basics/prove.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let th2 = ARITH_RULE `3 * 3 = 9`;;
let th3 = prove(`!x:num. x + 0 = x`, ARITH_TAC);;
let th4 = REAL_ARITH `!x:real. x + x = &2 * x`;;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "|- 3 * 3 = 9" "ARITH_RULE in the resumed session"
check "$WORK/2.log" "val th3 : thm" "tactic proof in the resumed session"
check "$WORK/2.log" "val th4 : thm" "real arithmetic in the resumed session"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
