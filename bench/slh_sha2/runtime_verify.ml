open Cairovm

(* Read fixed-size inputs before constructing the execution-only SLH layout. *)
let read path size =
  In_channel.with_open_bin path (fun channel ->
    if In_channel.length channel <> Int64.of_int size then invalid_arg ("invalid length: " ^ path);
    really_input_string channel size)

let () =
  if Array.length Sys.argv <> 5 then failwith "usage: runtime_verify PROGRAM PUBLIC_KEY DIGEST SIGNATURE";
  let program = Program.load_file Sys.argv.(1) in
  let pk = read Sys.argv.(2) 32 and message = read Sys.argv.(3) 32
  and signature = read Sys.argv.(4) 7856 in
  let rand = String.sub signature 0 16 and seed = String.sub pk 0 16 in
  let digest = Sha256.digest (rand ^ seed ^ Sha256.digest (rand ^ pk ^ "\000\000" ^ message) ^ String.make 4 '\000') in
  let input = pk ^ digest ^ String.sub signature 16 7840 in
  let register, compile_hint = Hints.extend () in
  let consumed = ref false in
  register Pq_input.hint (fun ctx vm ->
    if !consumed then Errors.fail "SLH input hint executed twice";
    consumed := true;
    Pq_input.assign vm ctx input);
  let config = {Cairo_run.default_config with layout = "perseverance_slh_sha2"} in
  let runner = Runner.initialize ~compile_hint config program in
  let start = Unix.gettimeofday () in
  Cpu.run ~stop:(runner.end_seg, 0) ~steps:500_000 runner.vm runner.hints;
  if not !consumed || runner.vm.pc_seg <> runner.end_seg || runner.vm.pc <> 0 then
    failwith "incomplete SLH execution";
  Finalize.end_run runner ~secure:true ~allow_missing:false;
  let expected = List.init 16 (fun i -> string_of_int (String.get_uint8 pk (16+i))) in
  if Artifacts.output_lines runner <> expected then failwith "public root mismatch";
  Printf.printf "steps=%d vm_us=%.0f\n" runner.vm.steps ((Unix.gettimeofday () -. start) *. 1e6)
