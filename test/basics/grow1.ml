@HOL_LOAD@
let big = Array.init 10_000_000 (fun i -> i);;
let strs = List.init 200_000 string_of_int;;
Selfie.snap "@IMG@";;
