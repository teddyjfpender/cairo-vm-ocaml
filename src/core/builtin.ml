type bkind =
  | Output
  | Pedersen
  | Range_check
  | Ecdsa
  | Bitwise
  | Ec_op
  | Keccak
  | Poseidon
  | Range_check96
  | Add_mod
  | Mul_mod
  | Blake3
  | Blake3_bytes
  | Blake2s_bytes
  | Sha3_384_bytes
  | Byte_ops
  | Path_ops
  | Wots_chain
  | Slh_thash

let bname = function
  | Output -> "output"
  | Pedersen -> "pedersen"
  | Range_check -> "range_check"
  | Ecdsa -> "ecdsa"
  | Bitwise -> "bitwise"
  | Ec_op -> "ec_op"
  | Keccak -> "keccak"
  | Poseidon -> "poseidon"
  | Range_check96 -> "range_check96"
  | Add_mod -> "add_mod"
  | Mul_mod -> "mul_mod"
  | Blake3 -> "blake3"
  | Blake3_bytes -> "blake3_bytes"
  | Blake2s_bytes -> "blake2s_bytes"
  | Sha3_384_bytes -> "sha3_384_bytes"
  | Slh_thash -> "pq_slh_thash"
  | Wots_chain -> "pq_wots_chain"
  | Path_ops -> "pq_path_ops"
  | Byte_ops -> "pq_byte_ops"

let is_byte_hash = function Blake3_bytes | Blake2s_bytes | Sha3_384_bytes -> true | _ -> false
let is_experimental k = k = Blake3 || k = Byte_ops || k = Path_ops || k = Slh_thash || k = Wots_chain || is_byte_hash k

let experimental_name = function
  | Blake3 -> "BLAKE3"
  | Blake2s_bytes -> "BLAKE2s byte hash"
  | Blake3_bytes -> "BLAKE3 byte hash"
  | k -> bname k

let all_builtins =
  [ Output; Pedersen; Range_check; Ecdsa; Bitwise; Ec_op; Keccak; Poseidon; Range_check96; Add_mod; Mul_mod ]

let bkind_of_name s =
  let s = if String.length s > 8 && String.sub s (String.length s - 8) 8 = "_builtin" then String.sub s 0 (String.length s - 8) else s in
  match s with
  | "sha3_384_bytes" -> Some Sha3_384_bytes
  | "pq_slh_thash" -> Some Slh_thash
  | "pq_wots_chain" -> Some Wots_chain
  | "pq_path_ops" -> Some Path_ops
  | "pq_byte_ops" -> Some Byte_ops
  | "blake3" -> Some Blake3
  | "blake3_bytes" -> Some Blake3_bytes
  | "blake2s_bytes" -> Some Blake2s_bytes
  | _ -> List.find_opt (fun k -> bname k = s) all_builtins

let cells_per_instance = function
  | Output | Range_check | Range_check96 -> 1
  | Pedersen -> 3
  | Ecdsa -> 2
  | Bitwise -> 5
  | Ec_op -> 7
  | Sha3_384_bytes -> 52
  | Slh_thash | Wots_chain -> 20
  | Path_ops | Byte_ops -> 9
  | Blake3 -> 44
  | Blake3_bytes | Blake2s_bytes -> 36
  | Keccak -> 16
  | Poseidon -> 6
  | Add_mod | Mul_mod -> 7

let n_input_cells = function
  | Output | Range_check | Range_check96 -> 1
  | Pedersen -> 2
  | Ecdsa -> 2
  | Bitwise -> 2
  | Ec_op -> 5
  | Slh_thash | Wots_chain | Path_ops | Byte_ops | Sha3_384_bytes -> 4
  | Blake3 -> 28
  | Blake3_bytes | Blake2s_bytes -> 4
  | Keccak -> 8
  | Poseidon -> 3
  | Add_mod | Mul_mod -> 7

type builtin = {
  kind : bkind;
  base : int; (* segment index *)
  mutable stop_ptr : int;
  mutable cache : Felt.t array; (* deduced outputs by offset, [Felt.empty] = none *)
}

(* Segment flags. cpu_kernel.c relies on these codes: 1 and 2 are the range
   checks, 5..11 the deducing builtins. *)
type flag = int

let k_plain = 0
let k_rc = 1
let k_rc96 = 2
let k_ecdsa = 4

let flag_of = function
  | Range_check -> k_rc
  | Range_check96 -> k_rc96
  | Ecdsa -> k_ecdsa
  | Bitwise -> 5
  | Pedersen -> 6
  | Poseidon -> 7
  | Keccak -> 8
  | Ec_op -> 9
  | Blake3 -> 10
  | Slh_thash | Wots_chain | Path_ops | Byte_ops | Sha3_384_bytes | Blake3_bytes | Blake2s_bytes -> 11
  | Output | Add_mod | Mul_mod -> k_plain

let[@inline] is_deducing k = k >= 5 && k <= 11
