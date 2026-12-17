#!/bin/bash
# Selfie.snap over an existing file gives a correct, executable image.
#
#   test/linux/existing.sh <HOL Light directory> <work directory>
#
# The image is opened with O_CREAT|O_WRONLY, mode 0755 and no O_TRUNC: the mode
# is only applied when the file is created, and an older, larger file keeps its
# extra bytes at the end.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
cd "$WORK" || exit 1
rm -f plain.img fresh.img big.img
: > plain.img; chmod 644 plain.img            # e.g. made by touch
head -c 400M /dev/zero > big.img; chmod 755 big.img

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let v = "checkpointed";;
Selfie.snap "$WORK/plain.img";;
Selfie.snap "$WORK/big.img";;
Selfie.snap "$WORK/fresh.img";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f fresh.img ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
ls -l plain.img big.img fresh.img | sed 's/^/  /'

if [ -x plain.img ]; then echo "  ok: image over a 0644 file is executable"
else echo "  FAIL: image over a 0644 file is not executable"; fail=1; fi
fresh=$(stat -c %s fresh.img); big=$(stat -c %s big.img)
if [ "$big" -le $((fresh + 1048576)) ]; then echo "  ok: image over a larger file is truncated"
else echo "  FAIL: image over a 400 MB file is $big bytes, a new one is $fresh"; fail=1; fi

for f in plain big; do
  hol_restore "$WORK/$f.img" > "$WORK/$f.log" 2>&1 <<'END'
print_endline ("v: " ^ v);;
END
  status $? "hol_restore $f.img ($f.log)"
  check "$WORK/$f.log" "v: checkpointed" "$f.img resumes"
done

finish
