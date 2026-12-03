// FIPS 202 SHA3-384 over the 16-byte envelope domain and the exact signed payload.
from pstc.bounds import assert_nn_le

func payload_hash{range_check_ptr, sha3_384_bytes_ptr: felt*}(bytes: felt*, size: felt) -> (out: felt*) {
    assert_nn_le(size, 8 * 1024 * 1024);
    tempvar domain: felt* = new (76,49,80,81,47,118,49,47,112,97,121,108,111,97,100,0);
    assert sha3_384_bytes_ptr[0] = cast(domain, felt);
    assert sha3_384_bytes_ptr[1] = 16;
    assert sha3_384_bytes_ptr[2] = cast(bytes, felt);
    assert sha3_384_bytes_ptr[3] = size;
    let result = sha3_384_bytes_ptr + 4;
    let sha3_384_bytes_ptr = sha3_384_bytes_ptr + 52;
    return (out=result);
}
