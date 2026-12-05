(* Off-chain benchmark of the devnet SHA2-128s signature, using the VM's
   arbitrary-state SHA-256 compression. The account fixture uses an empty context. *)
module Sha = Cairovm.Sha256
let words s off = Array.init 16 (fun i ->
  Int32.unsigned_to_int (String.get_int32_be s (off + 4*i)) |> Option.get)
(* Use a linear memory segment for inputs and let the syscall allocate each output. *)
let syscall_compressor () =
  let open Cairovm in
  let vm = Vm.create ~trace:false in
  let segment = Vm.add_segment vm and offset = ref 0 in
  let append words =
    let start = !offset in
    Array.iteri (fun i w -> Vm.write vm segment (start+i) (Felt.small w)) words;
    offset := start + Array.length words;
    Felt.reloc segment start
  in
  fun state block ->
    let state_ptr = append state and block_ptr = append block in
    let out = Os_sha.process vm Os_sha.Sha256 state_ptr block_ptr in
    Array.init 8 (fun i -> Hintrt.u32 (Hintrt.z_at vm out i))

let hash16 compress state body =
  let len = String.length body in
  let b = Bytes.make (((len + 9 + 63) / 64) * 64) '\000' in
  Bytes.blit_string body 0 b 0 len;
  Bytes.set b len '\x80';
  Bytes.set_int64_be b (Bytes.length b - 8) (Int64.of_int ((64 + len) * 8));
  let blocks = Bytes.unsafe_to_string b in
  let h = ref state in
  for i = 0 to String.length blocks / 64 - 1 do
    h := compress !h (words blocks (i * 64))
  done;
  let out = Bytes.create 16 in
  for i = 0 to 3 do Bytes.set_int32_be out (i*4) (Int32.of_int !h.(i)) done;
  Bytes.unsafe_to_string out

let addr layer tree kind a b c =
  let s = Bytes.create 22 in
  Bytes.set_uint8 s 0 layer;
  Bytes.set_int64_be s 1 tree;
  Bytes.set_uint8 s 9 kind;
  List.iteri (fun i x -> Bytes.set_int32_be s (10+4*i) (Int32.of_int x)) [a;b;c];
  Bytes.unsafe_to_string s

external fused_chain : int array -> string -> string -> int -> bytes -> bool
  = "cvm_slh_sha2_chain" [@@noalloc]

external native_thash : int array -> string -> bytes -> bool = "cvm_slh_sha2_thash" [@@noalloc]

let checked_hashes ~bulk program seed layout builtins =
  let open Cairovm in
  let vm = (Runner.initialize {Cairo_run.default_config with layout}
    {program with builtins}).vm in
  let storage = Vm.add_segment vm in
  let offset = ref 0 in
  let input s =
    let start = !offset in
    String.iter (fun c -> Vm.write vm storage !offset (Felt.of_int (Char.code c)); incr offset) s;
    Felt.reloc storage start in
  let input = if bulk then Vm.append_bytes vm storage else input in
  let seed_ptr = input seed in
  fun builtin ->
  let b = List.find (fun b -> Builtin.bname b.Builtin.kind = builtin) vm.builtins in
  let record = ref 0 in
  fun address node digit ->
    let inputs = [seed_ptr; input address; input node; Felt.of_int digit] in
    let start = !record in
    List.iteri (fun i v -> Vm.write vm b.base (start+i) v) inputs;
    record := start + 20;
    String.init 16 (fun i ->
      Char.chr (Felt.small_val (Deduce.deduce_builtin vm b b.base (start+4+i))))

let checked_program = lazy (Cairovm.Program.load_file Sys.argv.(3))

let verify pk msg sigbytes =
  if String.length sigbytes <> 7856 || String.length msg <> 32 || String.length pk <> 32 then false else
  let seed = String.sub pk 0 16 and root = String.sub pk 16 16 in
  let compress = if Array.length Sys.argv > 2 && List.mem Sys.argv.(2) ["syscall"; "checked-syscall"] then syscall_compressor () else Sha.compress in
  let seed_state = compress Sha.iv (words (seed ^ String.make 48 '\000') 0) in
  let mode = if Array.length Sys.argv > 2 then Sys.argv.(2) else "original" in
  let combined = mode = "checked-combined" in
  let bulk = combined || mode = "checked-bulk" in
  let chain_name = "pq_wots_chain" and hash_name = "pq_slh_thash" in
  let shared = lazy (checked_hashes ~bulk (Lazy.force checked_program) seed
    "perseverance_slh_sha2" [chain_name; hash_name]) in
  let acquire layout name =
    if combined then (Lazy.force shared) name
    else checked_hashes ~bulk (Lazy.force checked_program) seed layout [name] name in
  let checked = if combined || List.mem mode ["checked"; "checked-syscall"; "checked-all"; "checked-bulk"] then
    Some (acquire "perseverance_wots_chain" chain_name) else None in
  let thash = if combined || List.mem mode ["checked-all"; "checked-bulk"] then begin
    let hash = acquire "perseverance_slh_thash" hash_name in
    fun body ->
      let length = String.length body - 22 in
      hash (String.sub body 0 22) (String.sub body 22 length) (length / 16)
  end else if mode = "native" || mode = "checked" then (fun body ->
    let out = Bytes.create 16 in
    if not (native_thash seed_state body out) then failwith "native SHA2 unavailable";
    Bytes.unsafe_to_string out) else hash16 compress seed_state in
  let pos = ref 0 in
  let take () = let n = String.sub sigbytes !pos 16 in pos := !pos + 16; n in
  let r = take () in
  let digest = Sha.digest (r ^ seed ^ Sha.digest (r ^ pk ^ "\000\000" ^ msg) ^ String.make 4 '\000') in
  let tree = ref (Int64.logand (String.get_int64_be digest 20) 0x3fffffffffffffL) in
  let leaf = ref (String.get_uint16_be digest 28 land 511) in
  let climb layer kind keypair index node height =
    let rec step level idx cur =
      if level = height then cur else
        let sib = take () in
        let pair = if idx land 1 = 0 then cur ^ sib else sib ^ cur in
        let parent = idx lsr 1 in
        step (level+1) parent (thash (addr layer !tree kind keypair (level+1) parent ^ pair))
    in step 0 index node
  in
  let roots = Array.init 14 (fun i ->
    let idx = ((String.get_uint16_be digest (12*i/8) lsr (if i land 1 = 0 then 4 else 0)) land 0xfff) + i*4096 in
    let n = thash (addr 0 !tree 3 !leaf 0 idx ^ take ()) in
    climb 0 3 !leaf idx n 12) in
  let node = ref (thash (addr 0 !tree 4 !leaf 0 0 ^ String.concat "" (Array.to_list roots))) in
  for layer = 0 to 6 do
    let digits = Array.make 35 0 in
    let sum = ref 0 in
    for i = 0 to 31 do
      let b = String.get_uint8 !node (i/2) in
      digits.(i) <- (if i land 1 = 0 then b lsr 4 else b land 15);
      sum := !sum + 15 - digits.(i)
    done;
    for i = 0 to 2 do digits.(32+i) <- (!sum lsr (8-4*i)) land 15 done;
    let ends = Array.mapi (fun i digit ->
      let value = ref (take ()) in
      if mode = "records" then Printf.printf "chain %d %d %d\n" layer i digit;
      match checked with
      | Some chain -> chain (addr layer !tree 0 !leaf i 0) !value digit
      | None -> if mode = "fused" || mode = "native" then begin
        let out = Bytes.create 16 in
        if not (fused_chain seed_state (addr layer !tree 0 !leaf i 0) !value digit out)
        then failwith "native SHA2 chain unavailable";
        Bytes.unsafe_to_string out
      end else begin
      for j = digit to 14 do
        let body = addr layer !tree 0 !leaf i j ^ !value in
        if mode = "records" then begin
          let block = words (body ^ "\x80" ^ String.make 23 '\000' ^ "\x03\x30") 0 in
          let digest = Sha.compress seed_state block in
          Array.iter (Printf.printf "%08x") (Array.concat [block; seed_state; digest]);
          print_newline ()
        end;
        value := thash body
      done;
      !value end) digits in
    let pk = thash (addr layer !tree 1 !leaf 0 0 ^ String.concat "" (Array.to_list ends)) in
    node := climb layer 2 0 !leaf pk 9;
    leaf := Int64.to_int (Int64.logand !tree 511L);
    tree := Int64.shift_right_logical !tree 9
  done;
  !pos = String.length sigbytes && !node = root

let () =
  let dir = Sys.argv.(1) in
  let read name = In_channel.with_open_bin (Filename.concat dir name) In_channel.input_all in
  let der = read "run.pub.der" in
  let pk = String.sub der (String.length der - 32) 32 in
  let msg = read "run.msg.bin" and signature = read "run.sig.bin" in
  if not (verify pk msg signature) then failwith "fixture signature rejected";
  if Array.length Sys.argv > 2 && Sys.argv.(2) = "records" then exit 0;
  let bad = Bytes.of_string signature in
  Bytes.set_uint8 bad 40 (Bytes.get_uint8 bad 40 lxor 1);
  if verify pk msg (Bytes.to_string bad) then failwith "tampered signature accepted";
  let iterations = Option.fold ~none:200 ~some:int_of_string (Sys.getenv_opt "OXC_SLH_ITERATIONS") in
  if iterations < 1 then invalid_arg "OXC_SLH_ITERATIONS must be positive";
  let start = Unix.gettimeofday () in
  for _ = 1 to iterations do if not (verify pk msg signature) then failwith "verification" done;
  Printf.printf "%.1f us/verification\n" ((Unix.gettimeofday () -. start) *. 1e6 /. float_of_int iterations)
