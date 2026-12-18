@HOL_LOAD@
let catch f = try ignore (f ()); "no exception" with
  | Sys_error m -> "Sys_error: " ^ m
  | Invalid_argument m -> "Invalid_argument: " ^ m;;
print_endline ("dir: " ^ catch (fun () -> Selfie.snap "@WORK@/no/such/dir/x.img"));;
print_endline ("empty: " ^ catch (fun () -> Selfie.snap ""));;
print_endline ("nul: " ^ catch (fun () -> Selfie.snap "a\000b"));;
print_endline ("directory: " ^ catch (fun () -> Selfie.snap "@WORK@"));;
let v = "still here";;
Selfie.snap "@IMG@";;
