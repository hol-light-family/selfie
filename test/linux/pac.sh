#!/bin/bash
# arm64 with pointer authentication: an image resumes even if selfie is built
# with CFLAGS that sign return addresses (-mbranch-protection=standard, the
# default of some distributions).
#
#   test/linux/pac.sh <HOL Light directory> <work directory>
#
# selfie() and caml_snap() are entered before the checkpoint and return after
# the resume. The image is a new exec, which the kernel gives new keys, so a
# return address that they signed before the checkpoint does not authenticate
# after the resume (SIGILL, or a crash). They are declared SELFIE_NOPAC
# (selfie.h), which turns pac-ret off for them whatever CFLAGS says. Skipped
# unless the CPU has pointer authentication (paca in /proc/cpuinfo).

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
if [ "$(uname -m)" != aarch64 ] || ! grep -qw paca /proc/cpuinfo; then
  echo "SKIP: needs arm64 with pointer authentication"
  exit "$SKIP"
fi
test_init "$@"
IMG=$WORK/hol.img
rm -rf "$IMG" "$WORK/selfie"
mkdir "$WORK/selfie"
cp "$SELFIE"/Makefile "$SELFIE"/*.c "$SELFIE"/*.h "$SELFIE"/selfie.ml "$WORK/selfie/"
rm -f "$WORK/selfie/.dev"
# CFLAGS replaces the Makefile's own flags (-std=c99 ...), so they are given too
if ! make -s -C "$WORK/selfie" CFLAGS="-std=c99 -D_DEFAULT_SOURCE -fpic -O2 -mbranch-protection=standard" \
     > "$WORK/make.log" 2>&1; then
  echo "  FAIL: cannot build selfie with -mbranch-protection=standard"; cat "$WORK/make.log"; exit 1
fi
# the other functions may sign: they return before the checkpoint, or never
signs() { objdump -d "$1" | awk -v f="<$2>:" '$2 == f {p = 1; next} /^$/ {p = 0} p' | grep -qE 'auti[ab]sp|retaa|retab'; }
if ! objdump -d "$WORK/selfie/selfie.o" | grep -qE 'paci[ab]sp'; then
  echo "  FAIL: -mbranch-protection=standard had no effect (nothing is signed)"; fail=1
fi
for f in selfie.o:selfie caml_snap.o:caml_snap; do
  if signs "$WORK/selfie/${f%%:*}" "${f##*:}"; then
    echo "  FAIL: ${f##*:}() signs its return address"; fail=1
  else
    echo "  ok: ${f##*:}() does not sign its return address"
  fi
done

hol_start > "$WORK/1.log" 2>&1 <<END
#directory "$WORK/selfie";;
#load "selfie.cma";;
let v = "signed CFLAGS";;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
print_endline ("v: " ^ v);;
let th = ARITH_RULE `2 * 21 = 42`;;
END
st=$?
status $st "hol_restore (2.log)"
[ "$st" = 132 ] && echo "  (status 132 is SIGILL: a return address failed to authenticate)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "v: signed CFLAGS" "image resumes"
check "$WORK/2.log" "|- 2 * 21 = 42" "proof after the resume"

finish
