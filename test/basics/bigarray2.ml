let () = print_endline ("ba: " ^ string_of_int ba.{4_999_999} ^ " " ^ string_of_int ba.{12345});;
let () = print_endline ("bytes: " ^ string_of_int (Bytes.length bytes) ^ " " ^ String.make 1 (Bytes.get bytes 19_999_999));;
let ba2 = Bigarray.Array1.create Bigarray.int Bigarray.c_layout 2_000_000;;
let () = Bigarray.Array1.fill ba2 7;;
let () = Gc.full_major ();;
let () = print_endline ("ba2: " ^ string_of_int ba2.{1_999_999} ^ " ba again: " ^ string_of_int ba.{4_999_999});;
