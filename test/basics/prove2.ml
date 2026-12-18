let th2 = ARITH_RULE `3 * 3 = 9`;;
let th3 = prove(`!x:num. x + 0 = x`, ARITH_TAC);;
let th4 = REAL_ARITH `!x:real. x + x = &2 * x`;;
print_endline "session done";;
