#!/bin/bash
# Bigarrays (memory from malloc, outside the OCaml heap) survive the checkpoint.
#
#   test/basics/bigarray.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let ba = Bigarray.Array1.create Bigarray.int Bigarray.c_layout 5_000_000;;
let () = for i = 0 to 4_999_999 do ba.{i} <- i * 3 done;;
let bytes = Bytes.make 20_000_000 'x';;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let () = print_endline ("ba: " ^ string_of_int ba.{4_999_999} ^ " " ^ string_of_int ba.{12345});;
let () = print_endline ("bytes: " ^ string_of_int (Bytes.length bytes) ^ " " ^ String.make 1 (Bytes.get bytes 19_999_999));;
let ba2 = Bigarray.Array1.create Bigarray.int Bigarray.c_layout 2_000_000;;
let () = Bigarray.Array1.fill ba2 7;;
let () = Gc.full_major ();;
let () = print_endline ("ba2: " ^ string_of_int ba2.{1_999_999} ^ " ba again: " ^ string_of_int ba.{4_999_999});;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "ba: 14999997 37035" "bigarray from before the checkpoint"
check "$WORK/2.log" "bytes: 20000000 x" "bytes from before the checkpoint"
check "$WORK/2.log" "ba2: 7 ba again: 14999997" "new bigarray after the resume, and GC"

finish
