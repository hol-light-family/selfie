#!/bin/bash
# A snapshot that fails does not destroy the image that was at its path.
#
#   test/linux/failed.sh <HOL Light directory> <work directory>
#
# The second snapshot is made to fail with a file size limit (SIGXFSZ ignored,
# so write fails with EFBIG). The image is written in place, so the failed
# snapshot leaves a mix of the new and the old image. (The macOS port writes
# <path>.tmp and renames it.)

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let v = "first";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
sum1=$(md5sum < "$IMG")

( trap '' XFSZ; ulimit -f 50000; hol_start > "$WORK/2.log" 2>&1 ) <<END
$HOL_LOAD
let v = "second";;
Selfie.snap "$IMG";;
END
check "$WORK/2.log" "File too large" "second snapshot fails (file size limit)"

if [ "$(md5sum < "$IMG")" = "$sum1" ]; then echo "  ok: first image unchanged"
else echo "  FAIL: first image was overwritten by the failed snapshot"; fail=1; fi

hol_restore "$IMG" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("v: " ^ v);;
END
status $? "hol_restore (3.log)"
check "$WORK/3.log" "v: first" "first image still resumes"

finish
