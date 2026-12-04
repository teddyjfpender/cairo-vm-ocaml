// Fixed SHA2-128s WOTS+ relation for a zero public seed, address and input node.
// The hint supplies compression outputs. finalize_sha256 checks every record.
%builtins output range_check bitwise

from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import unsigned_div_rem
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256
from starkware.cairo.common.memcpy import memcpy
from starkware.cairo.common.memset import memset

from wots_relation import chain

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    alloc_locals;
    let (local records) = alloc();
    let (local node) = alloc();
    memset(node, 0, 4);
    // SHA-256 IV compressed with the 64-byte zero public-seed prefix.
    tempvar state = new (0xda5698be, 0x17b9b469, 0x62335799, 0x779fbeca, 0x8ce5d491, 0xc0d26243, 0xbafef9ea, 0x1837a9d8);
    let (local address) = alloc();
    memset(address, 0, 5);
    let (local end, local endpoint) = chain(records, cast(state, felt*), node, address, 0);
    finalize_sha256(records, end);
    memcpy(output_ptr, endpoint, 4);
    let output_ptr = output_ptr + 4;
    return ();
}
