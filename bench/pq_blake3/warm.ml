(* Reuse decoded programs. Each timed run still initializes fresh VM memory,
   executes all 256 changing CVs and finishes secure builtin checks. *)
open Cairovm

let measure prog layout =
  let start = Unix.gettimeofday () in
  let r = Cairo_run.run ~config:{ Cairo_run.default_config with layout } prog in
  let elapsed = Unix.gettimeofday () -. start in
  Artifacts.output_lines r, r.vm.steps, elapsed

let median xs = let a = Array.of_list xs in Array.sort Float.compare a; a.(Array.length a / 2)

let () =
  if Array.length Sys.argv <> 3 then failwith "usage: warm SOFTWARE_PROGRAM BUILTIN_PROGRAM";
  let software = Program.load_file Sys.argv.(1) and builtin = Program.load_file Sys.argv.(2) in
  let warm = ref [] and accelerated = ref [] in
  for i = 0 to 31 do
    let left () = measure software "all_cairo" and right () = measure builtin "perseverance_blake3" in
    let (a, sa, ta), (b, sb, tb) =
      if i mod 2 = 0 then let a = left () in a, right () else let b = right () in left (), b in
    if a <> b || List.length a <> 8 then failwith "public chaining value differs";
    if i > 0 then begin
      warm := ta :: !warm;
      accelerated := tb :: !accelerated;
      Printf.printf "%d,%d,%d,%.9f,%.9f\n" i sa sb ta tb
    end
  done;
  Printf.printf "software_median_s=%.9f builtin_median_s=%.9f speedup=%.3f\n"
    (median !warm) (median !accelerated) (median !warm /. median !accelerated)
