@HOL_LOAD@
Sys.set_signal Sys.sigusr1 (Sys.Signal_handle (fun _ -> print_endline "handler: got USR1"));;
Selfie.snap "@IMG@";;
