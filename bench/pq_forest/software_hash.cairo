// Ordinary Cairo checker for the same two-span wire and the same forest relation.
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.memcpy import memcpy
from pq_os.blake2s import hash_words as blake2s
from pstc.blake3 import subtree, compress
from pq_os.bytes import words
from pstc.byte_ops import words_bytes
from suite import SUITE

func span_digest{range_check_ptr,bitwise_ptr: BitwiseBuiltin*}(
    algorithm: felt,prefix: felt*,prefix_len: felt,data: felt*,data_len: felt
) -> (out: felt*) {
    alloc_locals;
    assert algorithm = SUITE;
    let (local bytes) = alloc();
    memcpy(bytes,prefix,prefix_len);
    memcpy(bytes+prefix_len,data,data_len);
    local size = prefix_len+data_len;
    let (local packed) = alloc();
    words(bytes,size,packed);
    local result: felt*;
    local rc;
    local bw: BitwiseBuiltin*;
    if (SUITE == 1) {
        let (tree) = subtree(packed,size,0);
        let (digest) = compress(tree,8);
        assert result = digest;
        assert bw = bitwise_ptr;
        assert rc = range_check_ptr;
    } else {
        let (digest) = blake2s(packed,size);
        assert result = digest;
        assert bw = bitwise_ptr;
        assert rc = range_check_ptr;
    }
    let bitwise_ptr = bw;
    let range_check_ptr = rc;
    let (local out) = alloc();
    words_bytes(result,out,8);
    return (out=out);
}
