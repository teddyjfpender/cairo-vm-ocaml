%builtins output range_check bitwise keccak PROFILE pq_byte_ops sha3_384_bytes
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin
from starkware.cairo.common.memcpy import memcpy
from pstc.bounds import assert_nn_le
from pq_base.byte_ops import read_be
from types import eq32
from class_binding import Declared
from state_body import execute
from tx_body import execute_tx

func signed_class{range_check_ptr, pq_byte_ops_ptr: felt*}(
    signed: felt*, size: felt, full: Declared*, alias: Declared*
) {
    alloc_locals;
    // PVBL header 72, outer record length 4, PVDC header 10, signed Declare 371, source length 4.
    let (count) = read_be(signed + 68, 4, 0);
    assert count = 1;
    let (tag) = read_be(signed + 76, 6, 0);
    assert tag = 0x505644430001;
    local tx: felt* = signed + 86;
    assert size = 461 + full.source_size;
    eq32(tx + 229, full.key);
    eq32(tx + 261, alias.executable + 6);
    assert pq_byte_ops_ptr[0] = 1;
    assert pq_byte_ops_ptr[1] = cast(tx + 375, felt);
    assert pq_byte_ops_ptr[2] = cast(full.source, felt);
    assert pq_byte_ops_ptr[3] = full.source_size;
    assert pq_byte_ops_ptr[4] = 1;
    let pq_byte_ops_ptr = pq_byte_ops_ptr + 9;
    return ();
}

func check_signed_class{range_check_ptr, pq_byte_ops_ptr: felt*}(signed: felt*, size: felt, records: Declared*) {
    if (records.source_size == 38) {
        return signed_class(signed, size, records + Declared.SIZE, records);
    }
    return signed_class(signed, size, records, records + Declared.SIZE);
}

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*,
    PROFILE_ptr: felt*, pq_byte_ops_ptr: felt*, sha3_384_bytes_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    assert_nn_le(4, input_size);
    assert_nn_le(input_size, 2**21);
    assert_nn_le(input[0],255);
    assert_nn_le(input[1],255);
    assert_nn_le(input[2],255);
    assert_nn_le(input[3],255);
    let (local size) = read_be(input,4,0);
    assert_nn_le(461,size);
    assert_nn_le(size + 4,input_size);
    local signed: felt* = input + 4;
    local public_start: felt* = output_ptr;
    execute_tx(signed, size);
    local physical_bitwise: BitwiseBuiltin* = bitwise_ptr;
    let bitwise_ptr = cast(PROFILE_ptr, BitwiseBuiltin*);
    let (local records) = execute(signed + size, input_size - 4 - size);
    let PROFILE_ptr = cast(bitwise_ptr, felt*);
    let bitwise_ptr = physical_bitwise;
    check_signed_class(signed, size, records);
    // The 94-byte join consists of the descriptor, signed-envelope ID and ordered-writes digest.
    memcpy(output_ptr, public_start, 14);
    memcpy(output_ptr + 14, public_start + 62, 48);
    memcpy(output_ptr + 62, public_start + 142 + 46, 32);
    let output_ptr = output_ptr + 94;
    return ();
}
