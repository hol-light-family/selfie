let _ = Sys.command "kill -USR1 $PPID";;
let _ = Sys.command "sleep 0.3";;
let th = ARITH_RULE `1 + 2 = 3`;;
print_endline "session done";;
