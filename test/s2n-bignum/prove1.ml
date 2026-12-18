loadt "arm/proofs/base.ml";;
let selfie_marker = ref "made before the checkpoint";;
Selfie.snap "@WORK@/base.img";;
print_endline "after snap";;
