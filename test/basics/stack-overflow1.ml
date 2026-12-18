@HOL_LOAD@
let rec deep n = 1 + deep (n + 1);;
let overflowed () = try ignore (deep 0); false with Stack_overflow -> true;;
let r1 = overflowed ();;
let rec count n = if n = 0 then 0 else 1 + count (n - 1);;
Selfie.snap "@IMG@";;
