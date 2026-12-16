#!/bin/bash
# Resume from another directory and environment, checkpoint again from the resumed process, and resume that.
#
#   S2N_BIGNUM=<s2n-bignum directory> test/s2n-bignum/chain.sh <HOL Light directory> <work directory>
#
# Skipped (exit 77) if S2N_BIGNUM is not set, or on Linux.

set -u
. "$(dirname "$0")/../lib.sh"

if [ -z "${S2N_BIGNUM:-}" ] || [ "$(uname -s)" != "Darwin" ]; then
  echo "skipped: needs S2N_BIGNUM and macOS"
  exit $SKIP
fi
test_init "$@"
S2N=$(cd "$S2N_BIGNUM" && pwd)

now() { python3 -c 'import time; print(time.time())'; }
elapsed() { python3 -c "print('%.1f' % ($2 - $1))"; }
rm -f "$WORK/base.img" "$WORK/second.img"

echo "== 1. load base.ml and checkpoint"
(cd "$S2N" && hol_start > "$WORK/1.log" 2>&1 <<END
loadt "arm/proofs/base.ml";;
let selfie_marker = ref "made before the checkpoint";;
Selfie.snap "$WORK/base.img";;
END
)
status $? "HOL Light"
[ -f "$WORK/base.img" ] || { echo "  FAIL: no image"; exit 1; }

echo "== 2. resume elsewhere, prove, checkpoint again"
t0=$(now)
(cd / && env -i HOME="$HOME" PATH="$PATH" SOME_NEW_VARIABLE=1 LINE_EDITOR=env \
   "$HOL/hol.sh" -restore "$WORK/base.img" > "$WORK/2.log" 2>&1 <<END
print_endline ("cwd: " ^ Sys.getcwd ());;
print_endline ("env: " ^ Sys.getenv "SOME_NEW_VARIABLE");;
loadt "arm/proofs/word_min.ml";;
selfie_marker := "made after the first restore";;
Selfie.snap "$WORK/second.img";;
END
)
status $? "HOL Light"
t1=$(now)
echo "  resume + proof + checkpoint: $(elapsed $t0 $t1) s"
check "$WORK/2.log" "cwd: $S2N" "working directory of the checkpoint"
check "$WORK/2.log" "env: 1" "environment of the new process"
check "$WORK/2.log" "val WORD_MIN_SUBROUTINE_CORRECT : thm" "word_min.ml proved"
check "$WORK/2.log" "bool = false" "second Selfie.snap returned false"

echo "== 3. resume the second checkpoint"
(cd "$S2N" && hol_restore "$WORK/second.img" > "$WORK/3.log" 2>&1 <<'END'
print_endline ("marker: " ^ !selfie_marker);;
WORD_MIN_SUBROUTINE_CORRECT;;
loadt "arm/proofs/word_ctz.ml";;
END
)
status $? "HOL Light"
check "$WORK/3.log" "marker: made after the first restore" "state of the second checkpoint"
check "$WORK/3.log" "val WORD_CTZ_SUBROUTINE_CORRECT : thm" "word_ctz.ml proved"

finish
