print_endline ("var: " ^ Sys.getenv "SELFIE_TEST_VAR");;
print_endline ("argv0: " ^ Filename.basename Sys.argv.(0));;
#load "unix.cma";;
print_endline (if Unix.gettimeofday () > 1e9 then "gettimeofday ok" else "bad time");;
print_endline ("child: " ^ string_of_int (Sys.command "echo from-child"));;
#load "str.cma";;
print_endline (String.concat "+" (Str.split (Str.regexp ",") "a,b"));;
let th = ARITH_RULE `3 + 4 = 7`;;
print_endline "session done";;
