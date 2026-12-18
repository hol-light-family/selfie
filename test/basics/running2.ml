marker := "second";;
Selfie.snap "@IMG@";;
Gc.compact ();;
let th = ARITH_RULE `5 + 5 = 10`;;
print_endline ("still running: " ^ !marker);;
