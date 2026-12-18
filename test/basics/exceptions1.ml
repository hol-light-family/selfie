@HOL_LOAD@
Printexc.record_backtrace true;;
exception My_error of string;;
let thrower () = raise (My_error "from thrower");;
let nested n = let rec go k = if k = 0 then raise Not_found else 1 + go (k - 1) in go n;;
let with_cleanup () = try thrower () with e -> print_endline "cleanup"; raise e;;
(* a checkpoint inside a try block *)
let inside () =
  try
    if Selfie.snap "@IMG@" then raise (Failure "after the resume")
    else raise (Failure "in the original session")
  with Failure m -> m;;
let r_inside = inside ();;
