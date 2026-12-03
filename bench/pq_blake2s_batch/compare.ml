(* Input is the canonical two-span VM audit wire. Keep only the two Class
   source and two Class executable messages with their independent pins. *)
open Cairovm

let load path = In_channel.with_open_bin path (fun ic ->
  let span () = let n = input_binary_int ic in Bytes.of_string (really_input_string ic n) in
  let rec loop kept =
    if pos_in ic = in_channel_length ic then Array.of_list (List.rev kept) else
    let left = span () in let right = span () in
    let expected = Bytes.of_string (really_input_string ic 32) in
    let family = Bytes.to_string left in
    let selected = (String.starts_with ~prefix:"PSTC/H/v1" family && Bytes.length left=58)
                || (String.starts_with ~prefix:"PVID" family && Bytes.length left=25) in
    loop (if selected && Bytes.length right > 100000 then ((left,right),expected)::kept else kept)
  in loop [])

let () =
  let records = load Sys.argv.(1) in let pairs = Array.map fst records in
  if Array.length pairs <> 4 then failwith "expected four real messages";
  let combined = Array.map (fun (a,b) -> Bytes.cat a b) pairs in
  let scalar () = Array.map (Pq_byte_hash.digest ~blake3:false) combined in
  let copy_scalar () = Array.map (fun (a,b) -> Pq_byte_hash.digest ~blake3:false (Bytes.cat a b)) pairs in
  let batch () = Pq_blake2s_batch.digest pairs in
  let expected = Array.map snd records in
  List.iter (fun f -> if f () <> expected then failwith "wrong emitted identifiers") [scalar;copy_scalar;batch];
  let time f =
    let t = Unix.gettimeofday () in
    for _=1 to 25 do ignore (Sys.opaque_identity (f ())) done;
    (Unix.gettimeofday () -. t) /. 25. in
  for n=0 to 32 do
    let values = Array.make 3 0. in
    let fs=[|scalar;batch;copy_scalar|] in
    for k=0 to 2 do let i=(n+k) mod 3 in values.(i)<-time fs.(i) done;
    if n>=2 then Printf.printf "%.9f %.9f %.9f\n" values.(0) values.(1) values.(2)
  done
