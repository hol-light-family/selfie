#!/bin/bash
# The garbage collector works in the resumed session with the state that it
# had at the checkpoint: finalisers and GC alarms registered before the
# checkpoint run after the resume, weak pointers set before the checkpoint
# are cleared, bigarrays allocated before the checkpoint (memory from malloc,
# outside the OCaml heap) are freed, the parameters set with Gc.set are kept,
# and the heap, checkpointed full of garbage, can be collected and compacted.
#
#   test/basics/gc.sh <HOL Light directory> <work directory>
#
# Works on Linux (x86-64, arm64) and macOS arm64 (see test/lib.sh).

set -u
. "$(dirname "$0")/../lib.sh"
test_init "$@"
IMG=$WORK/hol.img
rm -f "$IMG"

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
let finalised = ref 0;;
let keep = ref [];;
let () = for i = 1 to 1000 do let v = ref i in Gc.finalise (fun _ -> incr finalised) v; keep := v :: !keep done;;
let weak = Weak.create 1000;;
let wkeep = ref (Array.init 1000 (fun i -> let s = String.make 10 (Char.chr (65 + i mod 26)) in Weak.set weak i (Some s); s));;
let alarms = ref 0;;
let alarm = Gc.create_alarm (fun () -> incr alarms);;
let tbl = Hashtbl.create 16;;
let () = for i = 0 to 199_999 do Hashtbl.replace tbl (string_of_int i) (i, [i; i + 1]) done;;
let ba_collected = ref 0;;
let bas = ref (List.init 20 (fun i -> let a = Bigarray.Array1.create Bigarray.char Bigarray.c_layout 1_000_000 in Bigarray.Array1.fill a (Char.chr (65 + i)); Gc.finalise (fun _ -> incr ba_collected) a; a));;
let small = ref (List.init 2000 (fun _ -> Bigarray.Array1.create Bigarray.int Bigarray.c_layout 10));;
let garbage () = for _ = 1 to 20 do ignore (Sys.opaque_identity (List.init 100_000 (fun i -> (i, string_of_int i)))) done;;
let () = garbage ();;
let () = Gc.set { (Gc.get ()) with Gc.space_overhead = 150 };;
let before = Gc.quick_stat ();;
let finalised0 = !finalised;;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
absent "$WORK/1.log" "Error:" "no errors in the phrases before the checkpoint"
check "$WORK/1.log" "val finalised0 : int = 0" "no finaliser ran before the checkpoint"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }

hol_restore "$IMG" > "$WORK/2.log" 2>&1 <<'END'
let alarms0 = !alarms;;
let () = keep := []; wkeep := [||]; bas := []; small := [];;
let () = Gc.full_major (); Gc.full_major ();;
Printf.printf "finalised: %d, bigarrays collected: %d\n" !finalised !ba_collected;;
let live = ref 0;;
let () = for i = 0 to 999 do if Weak.check weak i then incr live done;;
Printf.printf "weak live: %d\n" !live;;
Printf.printf "alarm ran: %b\n" (!alarms > alarms0);;
let () = garbage ();;
let () = Gc.compact ();;
let () = ignore (Gc.stat ());;
let sum = Hashtbl.fold (fun _ (i, l) acc -> acc + i + List.length l) tbl 0;;
Printf.printf "table: %d %d %b\n" (Hashtbl.length tbl) sum (Hashtbl.find tbl "123456" = (123456, [123456; 123457]));;
Printf.printf "space_overhead: %d\n" (Gc.get ()).Gc.space_overhead;;
let after = Gc.quick_stat ();;
Printf.printf "collections: %b\n" (after.Gc.minor_collections > before.Gc.minor_collections && after.Gc.major_collections > before.Gc.major_collections);;
(* finalisers and weak pointers set after the resume *)
let n2 = ref 0;;
let w2 = Weak.create 1;;
let () = let v = ref 0 in Gc.finalise (fun _ -> incr n2) v; Weak.set w2 0 (Some (String.make 5 'x'));;
let () = Gc.full_major ();;
Printf.printf "new finaliser: %d, new weak: %b\n" !n2 (Weak.check w2 0);;
let () = Gc.delete_alarm alarm;;
let bigs = List.init 20 (fun _ -> Bigarray.Array1.create Bigarray.char Bigarray.c_layout 1_000_000);;
let () = Gc.compact ();;
let th = ARITH_RULE `6 * 7 = 42`;;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
absent "$WORK/2.log" "Error:" "no errors in the resumed session"
check "$WORK/2.log" "finalised: 1000, bigarrays collected: 20" "finalisers registered before the checkpoint run after the resume, bigarrays from before it are collected"
check "$WORK/2.log" "weak live: 0" "weak pointers set before the checkpoint are cleared"
check "$WORK/2.log" "alarm ran: true" "GC alarm created before the checkpoint runs"
check "$WORK/2.log" "table: 200000 20000300000 true" "hash table intact after GC and compaction"
check "$WORK/2.log" "space_overhead: 150" "Gc.set parameters kept"
check "$WORK/2.log" "collections: true" "GC counters go on from the checkpoint"
check "$WORK/2.log" "new finaliser: 1, new weak: false" "finalisers and weak pointers set after the resume"
check "$WORK/2.log" "|- 6 * 7 = 42" "proof after the GC"
check "$WORK/2.log" "session done" "resumed session ends normally"

finish
