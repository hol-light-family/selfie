@HOL_LOAD@
let ba = Bigarray.Array1.create Bigarray.int Bigarray.c_layout 5_000_000;;
let () = for i = 0 to 4_999_999 do ba.{i} <- i * 3 done;;
let bytes = Bytes.make 20_000_000 'x';;
Selfie.snap "@IMG@";;
