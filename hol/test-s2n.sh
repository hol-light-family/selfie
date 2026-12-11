#!/bin/bash
# Checkpoint test with s2n-bignum (macOS arm64):
#
#   hol/test-s2n.sh <hol.sh made by mkhol.sh> <s2n-bignum directory> <work directory>
#
# 1. loads arm/proofs/base.ml and writes a checkpoint;
# 2. resumes it and checks two proofs that need base.ml;
# 3. resumes it again from another directory and environment, runs a proof,
#    and writes a second checkpoint from the resumed process;
# 4. resumes the second checkpoint.

set -u
HOLSH=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
S2N=$(cd "$2" && pwd)
WORK=$3
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
export LINE_EDITOR=env
fail=0

now() { python3 -c 'import time; print(time.time())'; }
elapsed() { python3 -c "print('%.1f' % ($2 - $1))"; }

check() {  # check <log> <pattern> <what>
  if grep -q "$2" "$1"; then echo "  ok: $3"; else echo "  FAIL: $3 (see $1)"; fail=1; fi
}

rm -f "$WORK/base.img" "$WORK/second.img"

echo "== 1. load base.ml and checkpoint"
t0=$(now)
(cd "$S2N" && "$HOLSH" > "$WORK/1.log" 2>&1 <<EOF
loadt "arm/proofs/base.ml";;
let selfie_marker = ref "made before the checkpoint";;
Selfie.snap "$WORK/base.img";;
print_endline "after snap";;
EOF
)
t1=$(now)
echo "  load + checkpoint: $(elapsed $t0 $t1) s, image $(du -h "$WORK/base.img" | cut -f1)"
check "$WORK/1.log" "bool = false" "Selfie.snap returned false in the original process"

echo "== 2. resume and prove"
t0=$(now)
(cd "$S2N" && "$HOLSH" -restore "$WORK/base.img" > "$WORK/2.log" 2>&1 <<'EOF'
print_endline ("marker: " ^ !selfie_marker);;
let restore_t = Sys.time ();;
loadt "arm/proofs/word_max.ml";;
loadt "arm/proofs/bignum_nonzero_4.ml";;
print_endline "proofs done";;
EOF
)
t1=$(now)
echo "  resume + 2 proofs: $(elapsed $t0 $t1) s"
check "$WORK/2.log" "marker: made before the checkpoint" "state from before the checkpoint"
check "$WORK/2.log" "val WORD_MAX_SUBROUTINE_CORRECT : thm" "word_max.ml proved"
check "$WORK/2.log" "val BIGNUM_NONZERO_4_SUBROUTINE_CORRECT : thm" "bignum_nonzero_4.ml proved"
check "$WORK/2.log" "# proofs done" "session continues"
if grep -q "Exception\|Error\|Fatal" "$WORK/2.log"; then
  echo "  FAIL: errors in $WORK/2.log"; fail=1
fi

echo "== 3. resume elsewhere, prove, checkpoint again"
t0=$(now)
(cd / && env -i HOME="$HOME" PATH="$PATH" SOME_NEW_VARIABLE=1 LINE_EDITOR=env \
   "$HOLSH" -restore "$WORK/base.img" > "$WORK/3.log" 2>&1 <<EOF
print_endline ("cwd: " ^ Sys.getcwd ());;
print_endline ("env: " ^ Sys.getenv "SOME_NEW_VARIABLE");;
loadt "arm/proofs/word_min.ml";;
selfie_marker := "made after the first restore";;
Selfie.snap "$WORK/second.img";;
EOF
)
t1=$(now)
echo "  resume + proof + checkpoint: $(elapsed $t0 $t1) s"
check "$WORK/3.log" "cwd: $S2N" "working directory of the checkpoint"
check "$WORK/3.log" "env: 1" "environment of the new process"
check "$WORK/3.log" "val WORD_MIN_SUBROUTINE_CORRECT : thm" "word_min.ml proved"
check "$WORK/3.log" "bool = false" "second Selfie.snap returned false"

echo "== 4. resume the second checkpoint"
(cd "$S2N" && "$HOLSH" -restore "$WORK/second.img" > "$WORK/4.log" 2>&1 <<'EOF'
print_endline ("marker: " ^ !selfie_marker);;
WORD_MIN_SUBROUTINE_CORRECT;;
loadt "arm/proofs/word_ctz.ml";;
EOF
)
check "$WORK/4.log" "marker: made after the first restore" "state of the second checkpoint"
check "$WORK/4.log" "val WORD_CTZ_SUBROUTINE_CORRECT : thm" "word_ctz.ml proved"

[ $fail = 0 ] && echo "PASS" || echo "FAILED"
exit $fail
