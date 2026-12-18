#!/bin/bash
# Files that are open when the checkpoint is taken are open again, on the same
# descriptors and at the same offsets, in the resumed session; the descriptors
# that cannot be opened again by path are closed.
#
#   test/linux/files.sh <HOL Light directory> <work directory>
#
# The OCaml channels are in the heap, so they are in the image with their
# buffers, but their descriptors belong to the kernel. Without the files, a
# channel works from its buffer and then fails with EBADF, or, worse, uses a
# file that the resumed session opened later on the same descriptor. Checked
# here: an in_channel read beyond its buffer, an out_channel with unflushed
# data, Unix descriptors (O_APPEND, an lseek position, close-on-exec), a file
# opened after the resume, and the descriptors that are not restored (a pipe, a
# file deleted before the checkpoint, one deleted before the resume, and the
# image being written): they are closed, even if the program that starts the
# image passes a descriptor of its own on the same number.

set -u
. "$(dirname "$0")/../lib.sh"
linux_only
test_init "$@"
IMG=$WORK/hol.img
cd "$WORK" || exit 1
rm -f "$IMG" ./*.txt
seq 1 200000 > lines.txt      # 1.3 MB, much more than a channel buffer
printf 'abcdefghij' > seek.txt
printf 'log:' > append.txt
: > deleted.txt; : > later.txt

hol_start > "$WORK/1.log" 2>&1 <<END
$HOL_LOAD
#load "unix.cma";;
let num (fd : Unix.file_descr) : int = Obj.magic fd;;
let ic = open_in "$WORK/lines.txt";;
let first = List.init 1000 (fun _ -> input_line ic);;
let oc = open_out "$WORK/out.txt";;
output_string oc "flushed\n";; flush oc;;
output_string oc "buffered\n";;
(* HOL Light's lexer reads names in capitals (Unix.O_RDONLY) as values, so
   the descriptors are opened through Stdlib channels *)
let sfd = Unix.descr_of_in_channel (open_in "$WORK/seek.txt");;
let _ = Unix.read sfd (Bytes.create 4) 0 4;;
let afd = Unix.descr_of_out_channel (open_out_gen [Open_wronly; Open_append] 0o644 "$WORK/append.txt");;
let cfd = Unix.descr_of_in_channel (open_in "$WORK/seek.txt");;
let () = Unix.set_close_on_exec cfd; Unix.clear_close_on_exec sfd;;
let dfd = Unix.descr_of_in_channel (open_in "$WORK/deleted.txt");;
let () = Unix.unlink "$WORK/deleted.txt";;
let lfd = Unix.descr_of_in_channel (open_in "$WORK/later.txt");;
let (pr, pw) = Unix.pipe ();;
Printf.printf "fds: ic=%d oc=%d sfd=%d afd=%d cfd=%d pw=%d.\n%!" (num (Unix.descr_of_in_channel ic)) (num (Unix.descr_of_out_channel oc)) (num sfd) (num afd) (num cfd) (num pw);;
Selfie.snap "$IMG";;
END
status $? "hol_start (1.log)"
noerrors "$WORK/1.log"
absent "$WORK/1.log" "Error:" "no errors in the phrases before the checkpoint"
check "$WORK/1.log" "bool = false" "checkpoint with open files"
[ -f "$IMG" ] || { echo "  FAIL: no image"; cat "$WORK/1.log"; exit 1; }
rm -f later.txt
pw=$(sed -n 's/.* pw=\([0-9]*\)\..*/\1/p' "$WORK/1.log")
[ -n "$pw" ] || { echo "  FAIL: no descriptor numbers in 1.log"; exit 1; }
: > victim.txt

# The image is started with a descriptor of the shell on the number of the
# pipe (victim.txt). The fds of the new process are listed before anything
# is opened in it, and the descriptors that are not restored are used before
# a new file can take their numbers.
eval "hol_restore \"\$IMG\" $pw>>victim.txt" > "$WORK/2.log" 2>&1 <<END
let () = ignore (Sys.command "ls -l /proc/\$PPID/fd > $WORK/fds.txt");;
let catch f = try f () with Unix.Unix_error (e, _, _) -> "error " ^ Unix.error_message e | Sys_error m -> "Sys_error " ^ m;;
print_endline ("deleted before: " ^ catch (fun () -> string_of_int (Unix.read dfd (Bytes.create 1) 0 1)));;
print_endline ("deleted after: " ^ catch (fun () -> string_of_int (Unix.read lfd (Bytes.create 1) 0 1)));;
print_endline ("pipe: " ^ catch (fun () -> string_of_int (Unix.write_substring pw "x" 0 1)));;
(* opened before the old channels are used: must not take their descriptors *)
let newc = open_out "$WORK/new.txt";;
Printf.printf "new fd is fresh: %b\n" (List.for_all (fun fd -> num (Unix.descr_of_out_channel newc) <> num fd) [Unix.descr_of_in_channel ic; Unix.descr_of_out_channel oc; sfd; afd; cfd]);;
let rest = let n = ref 0 and last = ref "" in (try while true do last := input_line ic; incr n done with End_of_file -> ()); (!n, !last);;
Printf.printf "first: %s, rest: %d lines, last %s\n" (List.nth first 999) (fst rest) (snd rest);;
output_string oc "after\n";; close_out oc;;
output_string newc "new\n";; close_out newc;;
print_endline ("seek: " ^ catch (fun () -> let b = Bytes.create 3 in let n = Unix.read sfd b 0 3 in Bytes.sub_string b 0 n));;
print_endline ("append: " ^ catch (fun () -> string_of_int (Unix.write_substring afd "resumed" 0 7)));;
Printf.printf "cloexec: %d, inherited: %d\n" (Sys.command (Printf.sprintf "test -e /proc/self/fd/%d" (num cfd))) (Sys.command (Printf.sprintf "test -e /proc/self/fd/%d" (num sfd)));;
print_endline "session done";;
END
status $? "hol_restore (2.log)"
noerrors "$WORK/2.log"
check "$WORK/2.log" "new fd is fresh: true" "a file opened after the resume gets a descriptor of its own"
check "$WORK/2.log" "first: 1000, rest: 199000 lines, last 200000" "in_channel reads on from its offset, past its buffer"
check "$WORK/2.log" "seek: efg" "Unix descriptor keeps its lseek offset"
check "$WORK/2.log" "append: 7" "O_APPEND descriptor writes"
check "$WORK/2.log" "cloexec: 1, inherited: 0" "close-on-exec flag kept (and only there)"
check "$WORK/2.log" "deleted before: error Bad file descriptor" "file deleted before the checkpoint is closed"
check "$WORK/2.log" "deleted after: error Bad file descriptor" "file deleted before the resume is closed"
check "$WORK/2.log" "pipe: error Bad file descriptor" "pipe is closed, though the new process had a descriptor there"
[ ! -s victim.txt ] && echo "  ok: nothing written to the descriptor of the new process" \
  || { echo "  FAIL: the old pipe wrote into victim.txt"; fail=1; }
check "$WORK/2.log" "session done" "resumed session ends normally"
absent "$WORK/fds.txt" "hol.img" "the image being written is not open in the resumed process"

# the original session flushed "buffered" at exit; the resumed one wrote it
# again, at the same offset, then "after"
if [ "$(cat out.txt)" = "$(printf 'flushed\nbuffered\nafter')" ]; then
  echo "  ok: out_channel: buffered data and new data at the right offsets"
else
  echo "  FAIL: out.txt is: $(cat out.txt)"; fail=1
fi
[ "$(cat append.txt)" = "log:resumed" ] && echo "  ok: O_APPEND appends" \
  || { echo "  FAIL: append.txt is: $(cat append.txt)"; fail=1; }
[ "$(cat new.txt)" = "new" ] && echo "  ok: file opened after the resume" \
  || { echo "  FAIL: new.txt is: $(cat new.txt)"; fail=1; }
[ "$(cat seek.txt)" = "abcdefghij" ] && echo "  ok: read-only files unchanged" \
  || { echo "  FAIL: seek.txt is: $(cat seek.txt)"; fail=1; }

finish
