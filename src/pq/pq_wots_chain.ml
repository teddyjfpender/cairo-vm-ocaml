(* Execution-only SLH-DSA-SHA2-128s chain. The public seed, compressed
   address and node occupy ordinary write-once byte segments. *)
external fused : int array -> string -> string -> int -> bytes -> bool
  = "cvm_slh_sha2_chain" [@@noalloc]

let input vm pointer length =
  let seg, off, size = Pq_byte_span.span vm pointer (Felt.of_int length) in
  let bytes = Bytes.create size in
  if Pq_byte_span.copy_span vm.Vm.segs.(seg) off size bytes 0 <> -1 then
    Errors.fail "WOTS+ input contains missing or invalid bytes";
  Pq_byte_span.mark vm seg off size;
  Bytes.unsafe_to_string bytes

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
    let prefix = input vm seed 16 ^ String.make 48 '\000' in
    let address = input vm address 22 and node = input vm node 16 in
    let state = Sha256.compress Sha256.iv (Array.init 16 (fun i ->
      Option.get (Int32.unsigned_to_int (String.get_int32_be prefix (4*i))))) in
    let out = Bytes.create 16 in
    if not (fused state address node digit out) then begin
      let addr = Bytes.of_string address in
      Bytes.blit_string node 0 out 0 16;
      for round = digit to 14 do
        Bytes.set_int32_be addr 18 (Int32.of_int round);
        let digest = Sha256.digest (prefix ^ Bytes.to_string addr ^ Bytes.to_string out) in
        Bytes.blit_string digest 0 out 0 16
      done
    end;
    vm.pq_byte_work <- vm.pq_byte_work + work;
    Some (Array.init 16 (fun i -> Felt.of_int (Bytes.get_uint8 out i)))
  end
