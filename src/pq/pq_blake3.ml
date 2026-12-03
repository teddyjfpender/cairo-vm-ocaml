let mask = 0xffff_ffff
let iv = [|0x6a09e667; 0xbb67ae85; 0x3c6ef372; 0xa54ff53a|]
let permutation = [|2; 6; 3; 10; 7; 0; 4; 13; 1; 11; 12; 5; 9; 14; 15; 8|]

let validate cv msg counter_lo counter_hi block_len flags =
  let u32 n = n >= 0 && n <= mask in
  if Array.length cv <> 8 || Array.length msg <> 16 ||
     not (Array.for_all u32 cv && Array.for_all u32 msg &&
          u32 counter_lo && u32 counter_hi) ||
     block_len < 0 || block_len > 64 || flags < 0 || flags > 255 then
    invalid_arg "BLAKE3 compression operands"

let ror v n = (v lsr n) lor ((v lsl (32 - n)) land mask)

let mix s a b c d x y =
  s.(a) <- (s.(a) + s.(b) + x) land mask;
  s.(d) <- ror (s.(d) lxor s.(a)) 16;
  s.(c) <- (s.(c) + s.(d)) land mask;
  s.(b) <- ror (s.(b) lxor s.(c)) 12;
  s.(a) <- (s.(a) + s.(b) + y) land mask;
  s.(d) <- ror (s.(d) lxor s.(a)) 8;
  s.(c) <- (s.(c) + s.(d)) land mask;
  s.(b) <- ror (s.(b) lxor s.(c)) 7

let compress_portable cv msg ~counter_lo ~counter_hi ~block_len ~flags =
  validate cv msg counter_lo counter_hi block_len flags;
  let s = Array.concat [cv; iv; [|counter_lo; counter_hi; block_len; flags|]] in
  let rec rounds remaining m =
    for i = 0 to 3 do
      mix s i (4 + i) (8 + i) (12 + i) m.(2*i) m.(2*i+1)
    done;
    for i = 0 to 3 do
      mix s i (4 + (i+1) mod 4) (8 + (i+2) mod 4) (12 + (i+3) mod 4)
        m.(8+2*i) m.(9+2*i)
    done;
    if remaining > 1 then rounds (remaining-1) (Array.map (Array.get m) permutation)
  in
  rounds 7 msg;
  Array.init 16 (fun i -> if i < 8 then s.(i) lxor s.(i+8) else s.(i) lxor cv.(i-8))

external compress_into : int array -> int array -> int -> int -> int -> int -> int array -> unit
  = "cvm_pq_blake3_byte" "cvm_pq_blake3" [@@noalloc]

let compress cv msg ~counter_lo ~counter_hi ~block_len ~flags =
  validate cv msg counter_lo counter_hi block_len flags;
  let out = Array.make 16 0 in
  compress_into cv msg counter_lo counter_hi block_len flags out;
  out
