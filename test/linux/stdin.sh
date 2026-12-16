#!/bin/bash
# The resumed session reads its own input, not the input that the original
# session had buffered for stdin when the checkpoint was taken.
#
#   test/linux/stdin.sh <HOL Light directory> <work directory>
#
# The OCaml toplevel reads stdin through a buffer in the heap. When the input
# is a pipe or a file, the phrases after Selfie.snap are already in it, so the
# image would run them again at every resume. A script that ends with
# "exit 0;;" then gives an image that exits as soon as it starts. (The macOS
# port drops the buffered input; see README.md.)

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let x = 42;;
Selfie.snap "$IMG";;
print_endline "typed before the checkpoint";;
exit 0;;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
check "$WORK/1.log" "typed before the checkpoint" "original session runs its own input"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
print_endline ("resumed input: x = " ^ string_of_int x);;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
absent "$WORK/2.log" "typed before the checkpoint" "input buffered before the checkpoint is not run again"
check "$WORK/2.log" "resumed input: x = 42" "resumed session runs the new input (not the old exit 0)"

finish
