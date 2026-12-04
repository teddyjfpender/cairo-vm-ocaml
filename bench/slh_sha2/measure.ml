(* Deterministic chained compression workload, including arbitrary non-IV state. *)
let () =
  let runs = 500_000 in
  let block = Array.init 16 (fun i -> (i * 0x1020304) land 0xffffffff) in
  let state = ref (Array.copy Cairovm.Sha256.iv) in
  let start = Unix.gettimeofday () in
  for i = 1 to runs do
    block.(i land 15) <- i;
    state := Cairovm.Sha256.compress !state block
  done;
  Printf.printf "%d blocks, %.1f ns/block, state " runs ((Unix.gettimeofday () -. start) *. 1e9 /. float runs);
  Array.iter (Printf.printf "%08x") !state;
  print_newline ()
