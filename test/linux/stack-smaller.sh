#!/bin/bash
# A resumed session can be checkpointed with a smaller stack limit than the
# one of the original session.
#
#   test/linux/stack-smaller.sh <HOL Light directory> <work directory>
#
# The restored stack mapping has the size of the original RLIMIT_STACK (16 MB
# here). With an 8 MB limit, dumpmap() computes the padding of the stack as
# RLIMIT_STACK - mapping size, which wraps around, and writes zeros without end.
# The test caps the image at 2 GB (ulimit -f), which also bounds the time.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/first.img
IMG2=$WORK/second.img
rm -f "$IMG" "$IMG2"

( ulimit -s 16384; hol_start ) > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let marker = ref "first";;
Selfie.snap "$IMG";;
END
status $? "hol_start with a 16 MB stack (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

( trap '' XFSZ; ulimit -s 8192; ulimit -f 2000000
  setarch "$(uname -m)" -R "$IMG" ) > "$WORK/2.log" 2>&1 <<END
marker := "second";;
Selfie.snap "$IMG2";;
END
status $? "hol_restore with an 8 MB stack (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "bool = false" "second snapshot with a smaller stack limit"
[ -f "$IMG2" ] && echo "  second image: $(du -h "$IMG2" | cut -f1)"

hol_restore "$IMG2" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("marker: " ^ !marker);;
END
status $? "hol_restore second image (3.log)"
check "$WORK/3.log" "marker: second" "second image resumes"
rm -f "$IMG2"

finish
