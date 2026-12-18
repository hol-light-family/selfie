@HOL_LOAD@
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
Selfie.snap "@IMG@";;
