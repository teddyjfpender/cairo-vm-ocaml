(* Private transfer layout. All numeric outputs are uniquely determined by
   the referenced, immutable bytes. Digest inputs may only reference the first
   output of a scalar BLAKE record whose own sources are ordinary segments. *)
open Felt
open Vm
open Errors

let max_instances = 131072
let charge vm n =
  let n = max 64 n in
  if n > Pq_byte_span.max_work - vm.pq_byte_work then fail "Path operation budget exhausted";
  vm.pq_byte_work <- vm.pq_byte_work + n

let bytes vm pointer length =
  let seg, off, size = Pq_byte_span.span vm pointer (of_int length) in
  let data = Bytes.create size in
  if Pq_byte_span.copy_span vm.segs.(seg) off size data 0 <> -1 then fail "Path requires assigned bytes";
  Pq_byte_span.mark vm seg off size;
  data

let packed data bits =
  let len=Bytes.length data in
  let padding=len*8-bits in
  if padding<0 || padding>7 then fail "Path byte width";
  if len>0 && Char.code(Bytes.get data (len-1)) land ((1 lsl padding)-1) <> 0 then fail "Path padding";
  let little=String.init len (fun i->Bytes.get data (len-i-1)) in
  let value=Z.shift_right (Z.of_bits little) padding in
  of_z value,of_int(Z.to_int(Z.extract value 0 8))

let run vm (b:Builtin.builtin) inst deduce =
  if inst/9 >= max_instances then fail "Path instance limit";
  let mode=read vm b.base inst and a=read vm b.base (inst+1)
  and c=read vm b.base (inst+2) and n=read vm b.base (inst+3) in
  if mode=empty || a=empty || c=empty || n=empty then None else
  if mode=zero then begin
    if not(is_small c && is_small n) then fail "Path width";
    let bits=small_val c and len=small_val n in
    if bits<0 || bits>256 || len<>(bits+7)/8 then fail "Path width";
    charge vm len;
    let data=bytes vm a len in
    let high,low=packed data bits in
    Some [|high;low;zero;zero;zero|]
  end else if mode=of_int 1 then begin
    if n<>of_int 32 || not(is_reloc a) then fail "Path equality width or pointer";
    let right=bytes vm c 32 in
    let seg=rseg a and off=roff a in
    if not(seg_ok vm seg) then fail "Path equality segment";
    charge vm 64;
    let equal = match vm.seg_builtin.(seg) with
      | None -> Bytes.equal (bytes vm a 32) right
      | Some other when (other.kind=Builtin.Blake2s_bytes || other.kind=Builtin.Blake3_bytes) &&
                        off mod 36=4 && off/36<Pq_byte_span.max_instances &&
                        off <= used_size vm seg ->
          let rec matches i = i=32 ||
            (deduce other (off+i)=of_int(Char.code(Bytes.get right i)) && matches (i+1)) in
          matches 0
      | _ -> fail "Path equality requires ordinary bytes or a BLAKE digest" in
    if not equal then fail "Path byte equality";
    Some [|of_int 1;zero;zero;zero;zero|]
  end
  else fail "Unknown path operation"
