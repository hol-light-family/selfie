#!/bin/bash
# A resumed session can take a checkpoint to the path of its own image, which
# updates the image in place; the running session is not disturbed.
#
#   test/linux/running.sh <HOL Light directory> <work directory>
#
# The image is written to <path>.tmp and renamed to <path>: the running
# process keeps the old file (it maps it, and the kernel would refuse to open
# it for writing, ETXTBSY), and the path names the new image.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG" "$IMG.tmp"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let marker = ref "first";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<END
marker := "second";;
Selfie.snap "$IMG";;
Gc.compact ();;
let th = ARITH_RULE \`5 + 5 = 10\`;;
print_endline ("still running: " ^ !marker);;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "bool = false" "checkpoint onto the running image"
check "$WORK/2.log" "|- 5 + 5 = 10" "running session works after it"
check "$WORK/2.log" "still running: second" "session continues"
[ ! -e "$IMG.tmp" ] && echo "  ok: no temporary file left" || { echo "  FAIL: $IMG.tmp left"; fail=1; }

hol_restore "$IMG" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("marker: " ^ !marker);;
END
status $? "hol_restore (3.log)"
check "$WORK/3.log" "marker: second" "image now has the state of the second checkpoint"

finish
