#!/bin/bash
# Load s2n-bignum's arm/proofs/base.ml, checkpoint, and do proofs that need it in the resumed session.
#
#   S2N_BIGNUM=<s2n-bignum directory> test/s2n-bignum/prove.sh <HOL Light directory> <work directory>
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
rm -f "$WORK/base.img"

echo "== 1. load base.ml and checkpoint"
t0=$(now)
(cd "$S2N" && hol_start > "$WORK/1.log" 2>&1 <<END
loadt "arm/proofs/base.ml";;
let selfie_marker = ref "made before the checkpoint";;
Selfie.snap "$WORK/base.img";;
print_endline "after snap";;
END
)
status $? "HOL Light"
t1=$(now)
echo "  load + checkpoint: $(elapsed $t0 $t1) s, image $(du -h "$WORK/base.img" | cut -f1)"
check "$WORK/1.log" "bool = false" "Selfie.snap returned false in the original process"

echo "== 2. resume and prove"
t0=$(now)
(cd "$S2N" && hol_restore "$WORK/base.img" > "$WORK/2.log" 2>&1 <<'END'
print_endline ("marker: " ^ !selfie_marker);;
loadt "arm/proofs/word_max.ml";;
loadt "arm/proofs/bignum_nonzero_4.ml";;
print_endline "proofs done";;
END
)
status $? "HOL Light"
t1=$(now)
echo "  resume + 2 proofs: $(elapsed $t0 $t1) s"
check "$WORK/2.log" "marker: made before the checkpoint" "state from before the checkpoint"
check "$WORK/2.log" "val WORD_MAX_SUBROUTINE_CORRECT : thm" "word_max.ml proved"
check "$WORK/2.log" "val BIGNUM_NONZERO_4_SUBROUTINE_CORRECT : thm" "bignum_nonzero_4.ml proved"
check "$WORK/2.log" "# proofs done" "session continues"
if grep -q "Exception\|Error\|Fatal" "$WORK/2.log"; then
  echo "  FAIL: errors in $WORK/2.log"; fail=1
fi

finish
