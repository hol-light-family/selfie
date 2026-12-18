let () = ignore (Sys.command "ls -l /proc/$PPID/fd > @WORK@/fds.txt");;
let catch f = try f () with Unix.Unix_error (e, _, _) -> "error " ^ Unix.error_message e | Sys_error m -> "Sys_error " ^ m;;
print_endline ("deleted before: " ^ catch (fun () -> string_of_int (Unix.read dfd (Bytes.create 1) 0 1)));;
print_endline ("deleted after: " ^ catch (fun () -> string_of_int (Unix.read lfd (Bytes.create 1) 0 1)));;
print_endline ("pipe: " ^ catch (fun () -> string_of_int (Unix.write_substring pw "x" 0 1)));;
(* opened before the old channels are used: must not take their descriptors *)
let newc = open_out "@WORK@/new.txt";;
Printf.printf "new fd is fresh: %b\n" (List.for_all (fun fd -> num (Unix.descr_of_out_channel newc) <> num fd) [Unix.descr_of_in_channel ic; Unix.descr_of_out_channel oc; sfd; afd; cfd]);;
let rest = let n = ref 0 and last = ref "" in (try while true do last := input_line ic; incr n done with End_of_file -> ()); (!n, !last);;
Printf.printf "first: %s, rest: %d lines, last %s\n" (List.nth first 999) (fst rest) (snd rest);;
output_string oc "after\n";; close_out oc;;
output_string newc "new\n";; close_out newc;;
print_endline ("seek: " ^ catch (fun () -> let b = Bytes.create 3 in let n = Unix.read sfd b 0 3 in Bytes.sub_string b 0 n));;
print_endline ("append: " ^ catch (fun () -> string_of_int (Unix.write_substring afd "resumed" 0 7)));;
Printf.printf "cloexec: %d, inherited: %d\n" (Sys.command (Printf.sprintf "test -e /proc/self/fd/%d" (num cfd))) (Sys.command (Printf.sprintf "test -e /proc/self/fd/%d" (num sfd)));;
print_endline "session done";;
