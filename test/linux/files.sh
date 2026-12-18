#!/bin/bash
# Files that are open when the checkpoint is taken are open again, on the same
# descriptors and at the same offsets, in the resumed session; the descriptors
# that cannot be opened again by path are closed.
#
#   test/linux/files.sh <HOL Light directory> <work directory>
#
# The OCaml channels are in the heap, so they are in the image with their
# buffers, but their descriptors belong to the kernel. Without the files, a
# channel works from its buffer and then fails with EBADF, or, worse, uses a
# file that the resumed session opened later on the same descriptor. Checked
# here: an in_channel read beyond its buffer, an out_channel with unflushed
# data, Unix descriptors (O_APPEND, an lseek position, close-on-exec), a file
# opened after the resume, and the descriptors that are not restored (a pipe, a
# file deleted before the checkpoint, one deleted before the resume, and the
# image being written): they are closed, even if the program that starts the
# image passes a descriptor of its own on the same number.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
cd "$WORK" || exit 1
rm -f "$IMG" ./*.txt
seq 1 200000 > lines.txt      # 1.3 MB, much more than a channel buffer
printf 'abcdefghij' > seek.txt
printf 'log:' > append.txt
: > deleted.txt; : > later.txt

hol_start > "$WORK/1.log" 2>&1 < "$(phrases 1)"
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
absent "$WORK/1.log" "Error:" "no errors in the phrases before the checkpoint"
check "$WORK/1.log" "bool = false" "checkpoint with open files"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
rm -f later.txt
pw=$(sed -n 's/.* pw=\([0-9]*\)\..*/\1/p' "$WORK/1.log")
[ -n "$pw" ] || { echo "  FAIL: no descriptor numbers in 1.log"; exit 1; }
: > victim.txt

# The image is started with a descriptor of the shell on the number of the
# pipe (victim.txt). The fds of the new process are listed before anything
# is opened in it, and the descriptors that are not restored are used before
# a new file can take their numbers.
eval "hol_restore \"\$IMG\" $pw>>victim.txt" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "new fd is fresh: true" "a file opened after the resume gets a descriptor of its own"
check "$WORK/2.log" "first: 1000, rest: 199000 lines, last 200000" "in_channel reads on from its offset, past its buffer"
check "$WORK/2.log" "seek: efg" "Unix descriptor keeps its lseek offset"
check "$WORK/2.log" "append: 7" "O_APPEND descriptor writes"
check "$WORK/2.log" "cloexec: 1, inherited: 0" "close-on-exec flag kept (and only there)"
check "$WORK/2.log" "deleted before: error Bad file descriptor" "file deleted before the checkpoint is closed"
check "$WORK/2.log" "deleted after: error Bad file descriptor" "file deleted before the resume is closed"
check "$WORK/2.log" "pipe: error Bad file descriptor" "pipe is closed, though the new process had a descriptor there"
[ ! -s victim.txt ] && echo "  ok: nothing written to the descriptor of the new process" \
  || { echo "  FAIL: the old pipe wrote into victim.txt"; fail=1; }
check "$WORK/2.log" "session done" "resumed session ends normally"
absent "$WORK/fds.txt" "hol.img" "the image being written is not open in the resumed process"

# the original session flushed "buffered" at exit; the resumed one wrote it
# again, at the same offset, then "after"
if [ "$(cat out.txt)" = "$(printf 'flushed\nbuffered\nafter')" ]; then
  echo "  ok: out_channel: buffered data and new data at the right offsets"
else
  echo "  FAIL: out.txt is: $(cat out.txt)"; fail=1
fi
[ "$(cat append.txt)" = "log:resumed" ] && echo "  ok: O_APPEND appends" \
  || { echo "  FAIL: append.txt is: $(cat append.txt)"; fail=1; }
[ "$(cat new.txt)" = "new" ] && echo "  ok: file opened after the resume" \
  || { echo "  FAIL: new.txt is: $(cat new.txt)"; fail=1; }
[ "$(cat seek.txt)" = "abcdefghij" ] && echo "  ok: read-only files unchanged" \
  || { echo "  FAIL: seek.txt is: $(cat seek.txt)"; fail=1; }

finish
