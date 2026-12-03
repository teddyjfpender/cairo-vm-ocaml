open Errors
open Felt
open Vm

external copy_span : Segment.seg -> int -> int -> bytes -> int -> int =
  "cvm_pq_copy_span" [@@noalloc]

external pack_rate : Segment.seg -> int -> Felt.pool -> int -> Felt.t array -> int =
  "cvm_pq_pack_rate" [@@noalloc]

let max_instances = 65536
let max_message = 16 * 1024 * 1024
let max_work = 256 * 1024 * 1024

let span vm ptr len =
  if not (is_reloc ptr) then fail "Byte hash source must be a segment pointer";
  let seg = rseg ptr and off = roff ptr in
  if not (seg_ok vm seg) || Option.is_some vm.seg_builtin.(seg) then
    fail "Byte hash requires an ordinary non-temporary source segment";
  if not (is_small len) || small_val len < 0 || small_val len > max_message then
    fail "Byte hash length exceeds the supported range";
  let length = small_val len in
  if off > used_size vm seg - length then fail "Byte hash span exceeds assigned segment extent";
  seg, off, length

let charge vm length =
  let amount = max 64 length in
  if amount > max_work - vm.pq_byte_work then fail "Byte hash execution budget exhausted";
  vm.pq_byte_work <- vm.pq_byte_work + amount

let copy vm seg off length data dst =
  (match copy_span vm.segs.(seg) off length data dst with
   | -1 -> ()
   | -2 -> fail "Byte hash span exceeds buffer bounds"
   | index -> fail "Byte hash requires an assigned u8 at %d:%d" seg (off + index))

let mark vm seg off length =
  if seg < Array.length vm.watched then begin
    let map = vm.watched.(seg) in
    if off < Bytes.length map then
      Bytes.fill map off (min length (Bytes.length map - off)) '\001'
  end

let digest vm (b : Builtin.builtin) inst =
  if inst / Builtin.cells_per_instance b.kind >= max_instances then fail "Byte hash instance limit exceeded";
  let p0 = read vm b.base inst and n0 = read vm b.base (inst + 1) in
  let p1 = read vm b.base (inst + 2) and n1 = read vm b.base (inst + 3) in
  if p0 = empty || n0 = empty || p1 = empty || n1 = empty then None
  else begin
    let s0, o0, l0 = span vm p0 n0 in
    let s1, o1, l1 = span vm p1 n1 in
    let length = l0 + l1 in
    if length > max_message then fail "Byte hash combined message exceeds limit";
    charge vm length;
    let data = Bytes.create length in
    copy vm s0 o0 l0 data 0;
    copy vm s1 o1 l1 data l0;
    mark vm s0 o0 l0;
    mark vm s1 o1 l1;
    Some (match b.kind with
      | Sha3_384_bytes -> Pq_byte_hash.sha3_384 data
      | Blake2s_bytes | Blake3_bytes -> Pq_byte_hash.digest ~blake3:(b.kind = Blake3_bytes) data
      | _ -> invalid_arg "invalid byte hash builtin")
  end

(* Nine cells per instance. Pack one whole 104-byte SHA3-384 rate into four
   little-endian 200-bit words and one 32-bit word, or require exact equality
   of two bounded byte ranges. All five outputs are determined in both modes. *)
let max_ops = 131072

let ops vm (b : Builtin.builtin) inst =
  if inst / 9 >= max_ops then fail "Byte operation instance limit exceeded";
  let read_input n = read vm b.base (inst + n) in
  let mode = read_input 0 and left = read_input 1 and right = read_input 2 and n = read_input 3 in
  if mode = empty || left = empty || right = empty || n = empty then None
  else begin
    let seg, off, length = span vm left n in
    if mode = zero then begin
      if right <> zero || length <> 104 then fail "Invalid Keccak rate record";
      charge vm length;
      let words = Array.make 5 zero in
      (match pack_rate vm.segs.(seg) off Felt.pool !Felt.pool_n words with
       | -1 -> Array.iter Felt.commit words
       | -2 ->
           (* Use incremental allocation when fewer than five pool slots remain. *)
           let data = Bytes.create length in
           copy vm seg off length data 0;
           Array.iteri (fun i _ ->
             let size = if i = 4 then 4 else 25 in
             words.(i) <- of_z (Z.of_bits (Bytes.sub_string data (25*i) size))) words
       | index -> fail "Byte hash requires an assigned u8 at %d:%d" seg (off + index));
      mark vm seg off length;
      Some words
    end else if mode = of_int 1 then begin
      if length > 1024 * 1024 then fail "Byte equality length exceeds declaration limit";
      let other_seg, other_off, _ = span vm right n in
      charge vm (2 * length);
      let lhs = Bytes.create length and rhs = Bytes.create length in
      copy vm seg off length lhs 0;
      copy vm other_seg other_off length rhs 0;
      if not (Bytes.equal lhs rhs) then fail "Declaration source bytes differ";
      mark vm seg off length;
      mark vm other_seg other_off length;
      Some [|of_int 1; zero; zero; zero; zero|]
    end else fail "Unknown byte operation"
  end
