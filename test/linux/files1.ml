@HOL_LOAD@
#load "unix.cma";;
let num (fd : Unix.file_descr) : int = Obj.magic fd;;
let ic = open_in "@WORK@/lines.txt";;
let first = List.init 1000 (fun _ -> input_line ic);;
let oc = open_out "@WORK@/out.txt";;
output_string oc "flushed\n";; flush oc;;
output_string oc "buffered\n";;
(* HOL Light's lexer reads names in capitals (Unix.O_RDONLY) as values, so
   the descriptors are opened through Stdlib channels *)
let sfd = Unix.descr_of_in_channel (open_in "@WORK@/seek.txt");;
let _ = Unix.read sfd (Bytes.create 4) 0 4;;
let afd = Unix.descr_of_out_channel (open_out_gen [Open_wronly; Open_append] 0o644 "@WORK@/append.txt");;
let cfd = Unix.descr_of_in_channel (open_in "@WORK@/seek.txt");;
let () = Unix.set_close_on_exec cfd; Unix.clear_close_on_exec sfd;;
let dfd = Unix.descr_of_in_channel (open_in "@WORK@/deleted.txt");;
let () = Unix.unlink "@WORK@/deleted.txt";;
let lfd = Unix.descr_of_in_channel (open_in "@WORK@/later.txt");;
let (pr, pw) = Unix.pipe ();;
Printf.printf "fds: ic=%d oc=%d sfd=%d afd=%d cfd=%d pw=%d.\n%!" (num (Unix.descr_of_in_channel ic)) (num (Unix.descr_of_out_channel oc)) (num sfd) (num afd) (num cfd) (num pw);;
Selfie.snap "@IMG@";;
