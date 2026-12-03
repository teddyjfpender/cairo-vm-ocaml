(* Four consecutive ordinary BLAKE2s ABI records. A repeated source span can
   be checked and gathered once because the two physical addresses are equal.
   Every logical message is charged and still occupies a separate scalar claim. *)
open Felt
open Vm

let stride = 36
let threshold = 4096
let cap = 524292

let try_digest vm (b : Builtin.builtin) inst =
  let descriptor lane field = read vm b.base (inst + stride * lane + field) in
  let large lane =
    let n = descriptor lane 3 in
    is_small n && small_val n >= threshold && small_val n <= cap in
  let same a c field = descriptor a field = descriptor c field in
  if b.kind <> Blake2s_bytes || not vm.allow_pq_blake2s_batch || inst / stride + 4 > Pq_byte_span.max_instances
     || inst + 3*stride + 4 > used_size vm b.base
     || not (large 0 && large 1)
     || descriptor 0 1 <> of_int 58 || descriptor 1 1 <> of_int 58
     || descriptor 2 1 <> of_int 25 || descriptor 3 1 <> of_int 25
     || not (same 0 2 2 && same 0 2 3 && same 1 3 2 && same 1 3 3)
     || List.exists (fun i ->
          let k = inst + i * stride + 4 in k < Array.length b.cache && b.cache.(k) <> empty)
          [0;1;2;3]
  then None
  else begin
    (* A later descriptor or byte can legitimately be unassigned until later
       in execution. A failed lookahead leaves all scalar state untouched. *)
    let prepare () =
      let ranges = Array.init 4 (fun lane ->
        Pq_byte_span.span vm (descriptor lane 0) (descriptor lane 1),
        Pq_byte_span.span vm (descriptor lane 2) (descriptor lane 3)) in
      let charge = Array.fold_left (fun n ((_,_,p),(_,_,s)) -> n + p + s) 0 ranges in
      if charge > Pq_byte_span.max_work - vm.pq_byte_work then None else
      let gather (seg,off,len) =
        let out = Bytes.create len in
        if Pq_byte_span.copy_span vm.segs.(seg) off len out 0 <> -1 then raise Exit;
        out in
      let bodies = Array.init 2 (fun i -> gather (snd ranges.(i))) in
      let messages = Array.mapi (fun i (p,_) -> gather p, bodies.(i mod 2)) ranges in
      Some (ranges, charge, messages) in
    match (try prepare () with Errors.Vm_error _ | Exit -> None) with
    | None -> None
    | Some (ranges, charge, messages) ->
        let out = Pq_blake2s_batch.digest messages in
        let mark (seg,off,len) = Pq_byte_span.mark vm seg off len in
        Array.iter (fun (p,s) -> mark p; mark s) ranges;
        vm.pq_byte_work <- vm.pq_byte_work + charge;
        vm.pq_blake2s_batches <- vm.pq_blake2s_batches + 1;
        Some out
  end
