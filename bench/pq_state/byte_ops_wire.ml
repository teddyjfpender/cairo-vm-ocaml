open Cairovm

(* Observed execution transcript; independent consumers compare against the
   externally supplied private input and public pins. Offsets are unrelocated. *)
let write (runner : Runner.t) input_segment path =
  Out_channel.with_open_bin path (fun oc ->
    output_string oc "PQBO\000\001";
    output_binary_int oc input_segment;
    let vm = runner.vm in
    let bytes_at ptr len =
      output_binary_int oc (Felt.rseg ptr);
      output_binary_int oc (Felt.roff ptr);
      for j = 0 to len - 1 do
        output_byte oc (Felt.to_nat (Vm.read vm (Felt.rseg ptr) (Felt.roff ptr + j)))
      done in
    List.iter (fun (b : Builtin.builtin) ->
      if b.kind = Byte_ops then
        for i = 0 to b.stop_ptr / 9 - 1 do
          let cell k = Vm.read vm b.base (i * 9 + k) in
          let mode = Felt.to_nat (cell 0) and len = Felt.to_nat (cell 3) in
          output_byte oc mode;
          output_binary_int oc len;
          bytes_at (cell 1) len;
          if mode = 1 then bytes_at (cell 2) len;
          for j = 0 to 4 do
            let word = Felt.to_z (Deduce.deduce_builtin vm b b.base (i * 9 + 4 + j)) in
            for k = 0 to 31 do output_byte oc (Z.to_int (Z.extract word (k*8) 8)) done
          done
        done) vm.builtins)
