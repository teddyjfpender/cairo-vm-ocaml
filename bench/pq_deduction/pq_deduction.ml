(* Measure fresh instances, including their VM memory and all 16 cached outputs.
   Run the same executable source on the initial builtin and the candidate. *)
open Cairovm

let n = 8192
let words = Array.init (28*n) (fun index ->
  let i = index mod 28 in
  Felt.of_int (if i = 26 then 64 else if i = 27 then 11 else
    (index * 2654435761 + 2246822519) land 0xffffffff))

let fill vm seg =
  for instance = 0 to n-1 do
    for i = 0 to 27 do
      Vm.write vm seg (44*instance+i) words.(28*instance+i)
    done
  done

let sample include_writes =
  let vm = Vm.create ~trace:false in
  let seg = Vm.add_segment vm in
  let b = {Builtin.kind=Blake3; base=seg; stop_ptr=(-1); cache=[||]} in
  if not include_writes then fill vm seg;
  Gc.full_major ();
  let alloc = Gc.allocated_bytes () and start = Unix.gettimeofday () in
  if include_writes then fill vm seg;
  let checksum = ref 0 in
  for instance = 0 to n-1 do
    for i = 0 to 15 do
      let offset = 44*instance + 28 + i in
      let word = Deduce.deduce_builtin vm b seg offset in
      if include_writes then Vm.write vm seg offset word;
      checksum := !checksum lxor ((word :> int) + i)
    done
  done;
  let nanos = (Unix.gettimeofday () -. start) *. 1e9 /. float n in
  let bytes = (Gc.allocated_bytes () -. alloc) /. float n in
  Printf.printf "%s %.2f %.1f %x\n%!" (if include_writes then "write-deduce-write" else "deduce-read") nanos bytes !checksum

let () =
  for _ = 1 to 7 do sample false; sample true done
