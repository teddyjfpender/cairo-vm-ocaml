(* Execution-only SLH-DSA-SHA2-128s chain. The public seed, compressed
   address and node occupy ordinary write-once byte segments. *)
external fused : int array -> string -> string -> int -> bytes -> bool
  = "cvm_slh_sha2_chain" [@@noalloc]

(* The public seed occupies the entire first SHA-256 block. Reuse its
   midstate across rounds and only compress the padded address/node block. *)
let portable_chain state address node digit out =
  let block = Bytes.make 64 '\000' in
  Bytes.blit_string address 0 block 0 22;
  Bytes.blit_string node 0 block 22 16;
  Bytes.set_uint8 block 38 0x80;
  Bytes.set_uint16_be block 62 ((64 + 22 + 16) * 8);
  for round = digit to 14 do
    Bytes.set_int32_be block 18 (Int32.of_int round);
    let words = Array.init 16 (fun i ->
      Option.get (Int32.unsigned_to_int (Bytes.get_int32_be block (4 * i)))) in
    let digest = Sha256.compress state words in
    for i = 0 to 3 do
      Bytes.set_int32_be block (22 + 4 * i) (Int32.of_int digest.(i))
    done
  done;
  Bytes.blit block 22 out 0 16

let copy_input vm pointer length bytes dst =
  let seg, off, size = Pq_byte_span.span vm pointer (Felt.of_int length) in
  if Pq_byte_span.copy_span vm.Vm.segs.(seg) off size bytes dst <> -1 then
    Errors.fail "WOTS+ input contains missing or invalid bytes";
  Pq_byte_span.mark vm seg off size

let input vm pointer length =
  let bytes = Bytes.create length in
  copy_input vm pointer length bytes 0;
  Bytes.unsafe_to_string bytes

(* Validate the seed bytes in VM memory for every instance. Only the pure
   compression result is reusable, including across the two builtin kinds. *)
let seed_state vm seed =
  match vm.Vm.slh_seed_state with
  | Some (previous, state) when String.equal seed previous -> state
  | _ ->
      let words = Array.make 16 0 in
      for i = 0 to 3 do
        words.(i) <- Option.get (Int32.unsigned_to_int (String.get_int32_be seed (4*i)))
      done;
      let state = Sha256.compress Sha256.iv words in
      vm.slh_seed_state <- Some (seed, state);
      state

let run vm (b : Builtin.builtin) inst =
  let read i = Vm.read vm b.base (inst + i) in
  let seed = read 0 and address = read 1 and node = read 2 and first = read 3 in
  if List.exists ((=) Felt.empty) [seed; address; node; first] then None else begin
    if not (Felt.is_small first) then Errors.fail "Invalid WOTS+ digit";
    let digit = Felt.small_val first in
    if digit < 0 || digit > 15 then Errors.fail "Invalid WOTS+ digit";
    let work = (16 - digit) * 64 in
    if inst / 20 >= Pq_byte_span.max_instances ||
       work > Pq_byte_span.max_work - vm.pq_byte_work then Errors.fail "WOTS+ work limit";
    let seed = input vm seed 16 in
    let address = input vm address 22 and node = input vm node 16 in
    let state = seed_state vm seed in
    let out = Bytes.create 16 in
    if not (fused state address node digit out) then portable_chain state address node digit out;
    vm.pq_byte_work <- vm.pq_byte_work + work;
    Some out
  end

external seeded_hash : int array -> string -> bytes -> bool = "cvm_slh_sha2_thash" [@@noalloc]

(* The four inputs are the seed pointer, compressed address pointer, node-list
   pointer and number of 16-byte nodes. F, H, FORS roots and WOTS+ endpoints
   are the four tweakable hash shapes in SHA2-128s. *)
let thash vm (b : Builtin.builtin) inst =
  let read i = Vm.read vm b.base (inst + i) in
  let seed = read 0 and address = read 1 and nodes = read 2 and count = read 3 in
  if List.exists ((=) Felt.empty) [seed; address; nodes; count] then None else begin
    if not (Felt.is_small count) then Errors.fail "Invalid SLH node count";
    let n = Felt.small_val count in
    if not (List.mem n [1; 2; 14; 35]) then Errors.fail "Invalid SLH node count";
    let length = 22 + 16*n in
    let work = 64 * (1 + (length + 9 + 63) / 64) in
    if inst / 20 >= Pq_byte_span.max_instances ||
       work > Pq_byte_span.max_work - vm.pq_byte_work then Errors.fail "SLH hash work limit";
    let seed = input vm seed 16 in
    let buffer = Bytes.create length in
    copy_input vm nodes (16*n) buffer 22;
    copy_input vm address 22 buffer 0;
    let body = Bytes.unsafe_to_string buffer in
    let out = Bytes.create 16 in
    if Sha256.native_available () then begin
      let state = seed_state vm seed in
      if not (seeded_hash state body out) then Errors.fail "Invalid seeded hash state"
    end else Bytes.blit_string (Sha256.digest (seed ^ String.make 48 '\000' ^ body)) 0 out 0 16;
    vm.pq_byte_work <- vm.pq_byte_work + work;
    Some out
  end
