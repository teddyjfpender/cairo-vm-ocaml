%builtins output range_check bitwise
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from pq_os.blake3 import Output, compress

// Independent blocks chain through their changing CV so each result is needed.
func chain{range_check_ptr, bitwise_ptr: BitwiseBuiltin*}(
    cv: felt*, block: felt*, remaining: felt
) -> (result: felt*) {
    if (remaining == 0) {
        return (result=cv);
    }
    let (next) = compress(Output(cv, block, remaining, 64, 0), 0);
    return chain(next, block, remaining - 1);
}

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    tempvar block: felt* = new (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    let (out) = chain(block, block, 256);
    assert output_ptr[0] = out[0];
    assert output_ptr[1] = out[1];
    assert output_ptr[2] = out[2];
    assert output_ptr[3] = out[3];
    assert output_ptr[4] = out[4];
    assert output_ptr[5] = out[5];
    assert output_ptr[6] = out[6];
    assert output_ptr[7] = out[7];
    let output_ptr = output_ptr + 8;
    return ();
}
