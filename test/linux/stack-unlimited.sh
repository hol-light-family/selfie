#!/bin/bash
# A checkpoint can be taken with an unlimited stack (ulimit -s unlimited).
#
#   test/linux/stack-unlimited.sh <HOL Light directory> <work directory>
#
# The stack segment is written with the size of RLIMIT_STACK; RLIM_INFINITY
# gives a size close to 2^64, and selfie writes zeros until the disk is full.
# The test caps the image at 2 GB (ulimit -f), which also bounds the time.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

( trap '' XFSZ; ulimit -s unlimited; ulimit -f 2000000
  setarch "$(uname -m)" -R "$HOL/hol.sh" ) > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
Selfie.snap "$IMG";;
END
status $? "hol_start with an unlimited stack (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "bool = false" "snapshot with an unlimited stack"
[ -f "$IMG" ] && echo "  image: $(du -h "$IMG" | cut -f1)"

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let th = ARITH_RULE `2 + 2 = 4`;;
END
status $? "hol_restore (2.log)"
check "$WORK/2.log" "|- 2 + 2 = 4" "image resumes"
rm -f "$IMG"

finish
