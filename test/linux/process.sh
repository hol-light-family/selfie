#!/bin/bash
# What the README says of the resumed process on Linux: with ASLR off,
# gettimeofday works; the arguments and environment are those of the original
# process; shared libraries can be loaded and child processes started.
#
#   test/linux/process.sh <HOL Light directory> <work directory>

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

SELFIE_TEST_VAR=original hol_start > "$WORK/1.log" 2>&1 < "$(phrases 1)"
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

SELFIE_TEST_VAR=new hol_restore "$IMG" > "$WORK/2.log" 2>&1 < "$(phrases 2)"
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "var: original" "environment of the original process"
check "$WORK/2.log" "argv0: ocaml-hol" "arguments of the original process"
check "$WORK/2.log" "gettimeofday ok" "gettimeofday (ASLR off)"
check "$WORK/2.log" "from-child" "child process (Sys.command)"
check "$WORK/2.log" "child: 0" "child process exit status"
check "$WORK/2.log" "a+b" "shared library loaded after the resume (str.cma)"
check "$WORK/2.log" "|- 3 + 4 = 7" "proof after loading libraries"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
