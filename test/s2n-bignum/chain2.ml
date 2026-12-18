print_endline ("cwd: " ^ Sys.getcwd ());;
print_endline ("env: " ^ Sys.getenv "SOME_NEW_VARIABLE");;
loadt "arm/proofs/word_min.ml";;
selfie_marker := "made after the first restore";;
Selfie.snap "@WORK@/second.img";;
