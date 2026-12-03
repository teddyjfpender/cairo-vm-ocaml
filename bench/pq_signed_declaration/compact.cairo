%builtins output range_check bitwise keccak PROFILE sha3_384_bytes
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin
from starkware.cairo.common.memcpy import memcpy
from pstc.bounds import assert_nn_le
from pq_base.byte_ops import read_be
from types import eq32
from class_binding import Declared
from state_body import execute
from tx_body import execute_tx

func primary_and_alias(records: Declared*) -> (full: Declared*, alias: Declared*) {
    if (records.source_size == 38) {
        return (full=records + Declared.SIZE, alias=records);
    }
    return (full=records, alias=records + Declared.SIZE);
}

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*,
    PROFILE_ptr: felt*, sha3_384_bytes_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    // 72-byte block header, 4-byte record size, 10-byte PVDC header, 371-byte signed frame,
    // and the four-byte Sierra length. The following forest contains the single Sierra copy.
    assert_nn_le(461,input_size);
    assert_nn_le(input_size, 461 + 1048576);
    let (count) = read_be(input + 68,4,0);
    assert count = 1;
    let (tag) = read_be(input + 76,6,0);
    assert tag = 0x505644430001;
    local public_start: felt* = output_ptr;
    let output_ptr = output_ptr + 142;
    local physical_bitwise: BitwiseBuiltin* = bitwise_ptr;
    let bitwise_ptr = cast(PROFILE_ptr, BitwiseBuiltin*);
    let (local records) = execute(input + 461, input_size - 461);
    local PROFILE_ptr: felt* = cast(bitwise_ptr, felt*);
    let bitwise_ptr = physical_bitwise;
    let (local full, local alias) = primary_and_alias(records);
    let (declared_size) = read_be(input + 457,4,0);
    assert full.source_size = declared_size;
    eq32(input + 86 + 229, full.key);
    eq32(input + 86 + 261, alias.executable + 6);
    let output_ptr = public_start;
    execute_tx(input, 461 + full.source_size, full.source);
    assert output_ptr = public_start + 142;
    let output_ptr = public_start + 252;
    memcpy(output_ptr, public_start, 14);
    memcpy(output_ptr + 14, public_start + 62, 48);
    memcpy(output_ptr + 62, public_start + 188, 32);
    let output_ptr = output_ptr + 94;
    return ();
}
