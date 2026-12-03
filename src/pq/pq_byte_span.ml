open Errors
open Felt
open Vm

external copy_span : Segment.seg -> int -> int -> bytes -> int -> int =
  "cvm_pq_copy_span" [@@noalloc]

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

let digest vm (b : Builtin.builtin) inst =
  if inst / 36 >= max_instances then fail "Byte hash instance limit exceeded";
  let p0 = read vm b.base inst and n0 = read vm b.base (inst + 1) in
  let p1 = read vm b.base (inst + 2) and n1 = read vm b.base (inst + 3) in
  if p0 = empty || n0 = empty || p1 = empty || n1 = empty then None
  else begin
    let s0, o0, l0 = span vm p0 n0 in
    let s1, o1, l1 = span vm p1 n1 in
    let length = l0 + l1 in
    if length > max_message then fail "Byte hash combined message exceeds limit";
    let charge = max 64 length in
    if charge > max_work - vm.pq_byte_work then fail "Byte hash execution budget exhausted";
    vm.pq_byte_work <- vm.pq_byte_work + charge;
    let data = Bytes.create length in
    let copy seg off length dst =
      match copy_span vm.segs.(seg) off length data dst with
      | -1 -> ()
      | -2 -> fail "Byte hash span exceeds buffer bounds"
      | index -> fail "Byte hash requires an assigned u8 at %d:%d" seg (off + index) in
    copy s0 o0 l0 0;
    copy s1 o1 l1 l0;
    let mark seg off length =
      if seg < Array.length vm.watched then begin
        let map = vm.watched.(seg) in
        if off < Bytes.length map then
          Bytes.fill map off (min length (Bytes.length map - off)) '\001'
      end in
    mark s0 o0 l0;
    mark s1 o1 l1;
    Some (Pq_byte_hash.digest ~blake3:(b.kind = Blake3_bytes) data)
  end
