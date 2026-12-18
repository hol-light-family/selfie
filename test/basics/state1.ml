@HOL_LOAD@
let marker = ref "set before the checkpoint";;
let th1 = ARITH_RULE `2 + 2 = 4`;;
Selfie.snap "@IMG@";;
print_endline "after snap";;
