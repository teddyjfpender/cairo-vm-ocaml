open Cairovm

let rejected needle f =
  match f () with
  | exception Errors.Vm_error detail ->
      if not (try ignore (Str.search_forward (Str.regexp_string needle) detail 0); true
              with Not_found -> false) then failwith detail
  | _ -> failwith ("expected failure: " ^ needle)

let program = Program.load_file "../pq_blake3_vm/empty.json"
let config kind = {Cairo_run.default_config with layout="perseverance_" ^ Builtin.bname kind}
let initialize kind =
  let p = {program with builtins=[Builtin.bname kind]} in
  let r = Runner.initialize (config kind) p in
  r, List.hd r.Runner.vm.builtins

let run_suite kind =
  let r,b = initialize kind in
  let vm = r.vm in
  let segment bytes =
    let seg = Vm.add_segment vm in
    String.iteri (fun i c -> Vm.write vm seg i (Felt.of_int (Char.code c))) bytes;
    seg in
  let header = segment "xabc" and body = segment "defy" in
  let new_case p n q m inst =
    List.iteri (fun i v -> Vm.write vm b.base (36*inst+i) v) [p;n;q;m] in
  let record p n q m = new_case p (Felt.of_int n) q (Felt.of_int m) in
  let at inst idx = Deduce.deduce_cell vm b.base (36*inst+4+idx) in
  let prefix = Felt.reloc header 1 and suffix = Felt.reloc body 0 in
  let digest inst text =
    let expected = Pq_byte_hash.digest ~blake3:(kind = Builtin.Blake3_bytes) (Bytes.of_string text) in
    Bytes.iteri (fun i byte ->
      assert (at inst i = Felt.of_int (Char.code byte))) expected in
  Vm.watch_segment vm body 4;
  record prefix 3 suffix 3 0;
  digest 0 "abcdef";
  assert (vm.pq_byte_work = 64);
  digest 0 "abcdef";
  assert (vm.pq_byte_work = 64);
  assert (Vm.watched_range vm suffix 3);
  assert (not (Vm.watched_range vm (Felt.reloc body 3) 1));
  record (Felt.reloc body 4) 0 suffix 0 1;
  digest 1 "";
  record prefix 0 prefix 3 2;
  digest 2 "abc";
  assert (vm.pq_byte_work = 192);
  rejected "Inconsistent" (fun () -> Vm.write vm body 0 Felt.zero);
  rejected "Inconsistent" (fun () -> Vm.write vm b.base 1 Felt.zero);
  Vm.write vm b.base 4 (Felt.of_int 300);
  rejected "Inconsistent auto-deduction" (fun () -> Resources.verify_auto_deductions vm);
  record (Felt.reloc b.base 4) 1 suffix 0 3;
  rejected "ordinary non-temporary" (fun () -> at 3 0);
  let temp = Vm.add_temp_segment vm in
  record (Felt.reloc temp 0) 0 suffix 0 4;
  rejected "ordinary non-temporary" (fun () -> at 4 0);
  record (Felt.reloc vm.nsegs 0) 0 suffix 0 5;
  rejected "ordinary non-temporary" (fun () -> at 5 0);
  record (Felt.reloc header 3) 2 suffix 0 6;
  rejected "extent" (fun () -> at 6 0);
  record prefix (-1) suffix 0 7;
  rejected "length exceeds" (fun () -> at 7 0);
  record prefix (Pq_byte_span.max_message+1) suffix 0 8;
  rejected "length exceeds" (fun () -> at 8 0);
  record Felt.zero 1 suffix 0 9;
  rejected "pointer" (fun () -> at 9 0);
  let sparse = segment "" in
  Vm.write vm sparse 2 (Felt.of_int 256);
  record (Felt.reloc sparse 0) 3 suffix 0 10;
  rejected "assigned u8" (fun () -> at 10 0);
  record (Felt.reloc sparse 2) 1 suffix 0 11;
  rejected "assigned u8" (fun () -> at 11 0);
  assert (at 12 0 = Felt.empty);
  let large = segment "" in
  let half = Pq_byte_span.max_message / 2 + 1 in
  Vm.write vm large (half-1) Felt.zero;
  let start = Felt.reloc large 0 in
  record start half start half 13;
  rejected "combined message exceeds" (fun () -> at 13 0);
  (* Bad tags in either span must report the first offending address, even
     when a native scanner has already validated a long prefix. *)
  let payload = segment (String.make 1025 'a') in
  let invalid_codes = [Felt.of_int (-1); Felt.of_int 256; Felt.reloc payload 0] in
  List.iteri (fun i invalid ->
    let seg = Vm.add_segment vm in
    for j = 0 to 513 do
      Vm.write vm seg j (if j = 511 || j = 513 then invalid else Felt.of_int 255)
    done;
    let pos = Felt.reloc seg 3 in
    let first = 30 + 2*i in
    record pos 511 (Felt.reloc payload 0) 1025 first;
    record (Felt.reloc payload 1) 1024 pos 511 (first + 1);
    let error = Printf.sprintf "assigned u8 at %d:511" seg in
    rejected error (fun () -> at first 0);
    rejected error (fun () -> at (first + 1) 0)) invalid_codes;
  for lane = 0 to 7 do
    let seg = Vm.add_segment vm in
    for j = 0 to 23 do
      if j <> 8 + lane then Vm.write vm seg j (Felt.of_int (j * 7))
    done;
    record (Felt.reloc seg 0) 24 suffix 0 (40 + lane);
    rejected (Printf.sprintf "assigned u8 at %d:%d" seg (8 + lane))
      (fun () -> at (40 + lane) 0)
  done;
  let current_charge = vm.pq_byte_work in
  record (Felt.reloc sparse 0) 3 suffix 0 14;
  vm.pq_byte_work <- Pq_byte_span.max_work;
  rejected "execution budget" (fun () -> at 14 0);
  assert (vm.pq_byte_work = Pq_byte_span.max_work);
  vm.pq_byte_work <- current_charge;
  rejected "assigned u8" (fun () -> at 14 0);
  assert (vm.pq_byte_work = current_charge + 64);
  record Felt.zero 3 (Felt.reloc vm.nsegs 0) 0 15;
  rejected "source must be a segment pointer" (fun () -> at 15 0);
  vm.pq_byte_work <- Pq_byte_span.max_work - 64;
  record prefix 2 suffix 3 16;
  digest 16 "abdef";
  assert (vm.pq_byte_work = Pq_byte_span.max_work);
  record prefix 3 suffix 3 12;
  rejected "execution budget" (fun () -> at 12 0);
  digest 0 "abcdef";
  rejected "instance limit" (fun () -> at Pq_byte_span.max_instances 0);
  let other = if kind = Builtin.Blake3_bytes then Builtin.Blake2s_bytes else Builtin.Blake3_bytes in
  let p = {program with builtins=[Builtin.bname kind]} in
  List.iter (fun layout -> rejected "requires the secure" (fun () ->
    Runner.initialize {(config kind) with layout;allow_missing_builtins=true} p))
    ["starknet";"all_cairo";"perseverance_blake3";(config other).layout];
  rejected "requires the secure" (fun () -> Runner.initialize {(config kind) with secure_run=false} p);
  rejected "no Cairo proof layout" (fun () -> Runner.initialize ~proof:true (config kind) p);
  rejected "no Cairo PIE encoding" (fun () -> Pie.write r ~main:0 ~secure:true ~merge_extra_segments:false "bad.zip");
  let fresh,desc = initialize kind in
  assert (fresh.vm.pq_byte_work = 0 && Array.length desc.cache = 0);
  Vm.write fresh.vm desc.base 0 Felt.zero;
  assert (Deduce.deduce_cell fresh.vm desc.base 4 = Felt.empty);
  rejected "Incomplete byte hash instance" (fun () -> Finalize.end_run fresh ~secure:true ~allow_missing:false);
  let fresh,desc = initialize kind in
  let bytes = Vm.add_segment fresh.vm in
  Vm.write fresh.vm bytes 0 (Felt.of_int 256);
  List.iteri (fun i value -> Vm.write fresh.vm desc.base i value)
    [Felt.reloc bytes 0; Felt.one; Felt.reloc bytes 0; Felt.zero];
  rejected "assigned u8" (fun () -> Finalize.end_run fresh ~secure:true ~allow_missing:false);
  let fresh,desc = initialize kind in
  let tmp = Vm.add_temp_segment fresh.vm in
  Vm.add_relocation_rule fresh.vm (Felt.reloc tmp 0) (Felt.reloc desc.base 0);
  rejected "temporary relocation" (fun () -> Finalize.end_run fresh ~secure:true ~allow_missing:false)

let () = List.iter run_suite [Builtin.Blake2s_bytes; Builtin.Blake3_bytes]
