#!/bin/bash
# A resumed session can be checkpointed with a larger stack limit than the one
# of the original session.
#
#   test/linux/stack-larger.sh <HOL Light directory> <work directory>
#
# The stack segment of the new image is extended down to the new RLIMIT_STACK
# (1 GB here). In the resumed process the shared libraries are where the
# original kernel put them, less than 1 GB below the stack, so the zero-filled
# stack segment overlaps them and the image crashes when it is resumed.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/first.img
IMG2=$WORK/second.img
rm -f "$IMG" "$IMG2"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let marker = ref "first";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

( ulimit -s 1048576; hol_restore "$IMG" ) > "$WORK/2.log" 2>&1 <<END
marker := "second";;
Selfie.snap "$IMG2";;
END
status $? "hol_restore with a 1 GB stack (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "bool = false" "second snapshot with a larger stack limit"
[ -f "$IMG2" ] || { echo "  FAIL: no second image"; exit 1; }
echo "  second image: $(du -h "$IMG2" | cut -f1)"

hol_restore "$IMG2" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("marker: " ^ !marker);;
END
status $? "hol_restore second image (3.log)"
check "$WORK/3.log" "marker: second" "second image resumes"
rm -f "$IMG2"

finish
