(* Local, synchronous length-prefixed protocol. Every structurally complete
   frame belongs to one ordinal; a framing failure terminates the stream. *)
let send fields =
  let json = Yojson.Safe.to_string (`Assoc fields) in
  output_binary_int stdout (String.length json);
  output_string stdout json;
  flush stdout

let serve ~pin ~layout ~steps ~count ~max_tape verify =
  send ["status",`String "ready"; "protocol",`String "PSDV/1"; "program_sha256",`String pin;
        "layout",`String layout; "max_steps",`Int steps; "requests",`Int count];
  let rejected = ref 0 in
  for index = 1 to count do
    let length = input_binary_int stdin in
    if length < 350 || length > 350 + max_tape then failwith "invalid session frame length";
    if input_binary_int stdin <> index then failwith "unexpected session request index";
    let expected = really_input_string stdin 346 in
    let tape = really_input_string stdin (length-350) in
    let reply =
      try ["status",`String "verified"; "receipt",verify tape expected]
      with Failure _ | Cairovm.Errors.Vm_error _ ->
        incr rejected;
        ["status",`String "rejected"] in
    send (("index",`Int index)::reply)
  done;
  (match input_char stdin with
   | exception End_of_file -> ()
   | _ -> failwith "trailing session data");
  send ["status",`String "complete"; "requests",`Int count; "rejected",`Int !rejected]
