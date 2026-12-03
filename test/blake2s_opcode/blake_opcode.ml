open Cairovm

external batch : int array -> int array -> Segment.seg array -> Builtin.flag array -> int array ->
  Segment.seg -> Felt.pool -> int -> bytes array -> Felt.t array -> int
  = "cvm_cpu_batch_watched_byte" "cvm_cpu_batch_watched" [@@noalloc]

let opcode final inc =
  let open Z in
  let bits = if inc then 0x810 else 0x10 in
  logor (shift_left (of_int (if final then 2 else 1)) 63)
    (of_int64 (Int64.logor (Int64.shift_left (Int64.of_int bits) 48) 0x800380028001L))

let make raw =
  let vm = Vm.create ~trace:false in
  let sizes = [|4;16;64;16|] in
  let vm = {vm with segs=Array.map Segment.seg_make sizes; nsegs=4;
    seg_flag=Array.make 4 Builtin.k_plain; seg_builtin=Array.make 4 None; hi=Array.make 4 0;
    trace_on=true; trace=Segment.seg_make 8; icache=[|Instruction.cache_word (Instruction.decode_word raw)|]} in
  Vm.write vm 0 0 (Felt.of_z raw);
  List.iteri (Vm.write vm 1) [Felt.reloc 3 0; Felt.of_int 0xffffffff; Felt.reloc 2 0; Felt.reloc 2 8];
  for i = 0 to 23 do Vm.write vm 2 i (Felt.of_int ((i * 0x93beb273 + 0x90000000) land 0xffffffff)) done;
  vm

let signature vm =
  let record seg = Array.init (Segment.slen seg) (fun i -> Vm.value_to_string (Segment.sget seg i)) in
  vm.Vm.pc_seg, vm.pc, vm.ap, vm.fp, vm.steps, vm.hi, Array.map record vm.segs,
  vm.tlen, Array.init vm.tlen (Segment.raw_get vm.trace), vm.watched

let result f = try f (); None with Errors.Vm_error message -> Some message

let case = ref 0
let compare raw ~fast input =
  incr case;
  let vm = make raw and reference = make raw in
  let d = Instruction.decode_word raw in
  input vm; input reference;
  let expected = result (fun () -> Opcode_ext.step reference d) in
  let reg = [|0;0;0;vm.hi.(1);0;!Felt.pool_n;0;0;0;0;0;0;0;0;1|] in
  let n = batch reg vm.icache vm.segs vm.seg_flag vm.hi vm.trace Felt.pool 4 vm.watched [||] in
  if n <> Bool.to_int fast then
    failwith (Printf.sprintf "case %d expected fast=%b, executed %d" !case fast n);
  let actual =
    if n = 0 then result (fun () -> Cpu.step vm)
    else begin
      vm.pc <- reg.(0); vm.ap <- reg.(1); vm.fp <- reg.(2); vm.hi.(1) <- reg.(3);
      vm.tlen <- reg.(4); vm.steps <- n; None
    end in
  if expected <> actual || signature vm <> signature reference then
    failwith (Printf.sprintf "case %d differs from scalar executor (actual %s, expected %s)"
      !case (Option.value actual ~default:"ok") (Option.value expected ~default:"ok"))


let poke vm seg i v = Segment.sset vm.Vm.segs.(seg) i v

let () =
  Opcode_ext.install ();
  List.iter (fun final -> List.iter (fun inc ->
    let raw = opcode final inc in
    compare raw ~fast:true ignore;
    compare raw ~fast:true (fun vm -> vm.Vm.watched <- [|Bytes.empty; Bytes.empty; Bytes.empty; Bytes.make 8 '\000'|]);
    (* Input/output aliasing uses a snapshot; a conflict may leave a written prefix. *)
    compare raw ~fast:false (fun vm -> poke vm 1 0 (Felt.reloc 2 0));
    compare raw ~fast:false (fun vm -> Vm.write vm 3 3 Felt.zero);
    compare raw ~fast:false (fun vm -> poke vm 1 0 (Felt.reloc 3 14));
    compare raw ~fast:false (fun vm -> vm.Vm.seg_flag.(3) <- Builtin.k_rc);
    List.iter (fun (seg,off) -> List.iter (fun value ->
      compare raw ~fast:false (fun vm -> poke vm seg off value))
      [Felt.empty; Felt.reloc 0 0; Felt.of_int (-1); Felt.of_int 0x100000000])
      [1,1; 2,0; 2,23];
    List.iter (fun (seg,off) -> compare raw ~fast:false (fun vm -> poke vm seg off (Felt.reloc 10 0)))
      [1,0; 1,2; 1,3]) [false;true]) [false;true]
