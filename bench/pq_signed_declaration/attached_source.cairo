from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.memcpy import memcpy
from pstc.bounds import assert_nn_le

func payload_hash{range_check_ptr,sha3_384_bytes_ptr: felt*}(prefix: felt*, size: felt, source: felt*) -> (out: felt*) {
    alloc_locals;
    assert_nn_le(461,size);
    assert_nn_le(size,8 * 1024 * 1024);
    let (local first) = alloc();
    tempvar domain: felt* = new (76,49,80,81,47,118,49,47,112,97,121,108,111,97,100,0);
    memcpy(first,domain,16);
    memcpy(first+16,prefix,461);
    assert sha3_384_bytes_ptr[0] = cast(first,felt);
    assert sha3_384_bytes_ptr[1] = 477;
    assert sha3_384_bytes_ptr[2] = cast(source,felt);
    assert sha3_384_bytes_ptr[3] = size - 461;
    let out = sha3_384_bytes_ptr + 4;
    let sha3_384_bytes_ptr = sha3_384_bytes_ptr + 52;
    return (out=out);
}
