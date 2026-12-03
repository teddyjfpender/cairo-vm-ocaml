%builtins output blake3

// Independent blocks chain through their changing CV so each result is needed.
func chain{blake3_ptr: felt*}(
    cv: felt*, block: felt*, remaining: felt
) -> (result: felt*) {
    if (remaining == 0) {
        return (result=cv);
    }
    assert blake3_ptr[0] = cv[0];
    assert blake3_ptr[1] = cv[1];
    assert blake3_ptr[2] = cv[2];
    assert blake3_ptr[3] = cv[3];
    assert blake3_ptr[4] = cv[4];
    assert blake3_ptr[5] = cv[5];
    assert blake3_ptr[6] = cv[6];
    assert blake3_ptr[7] = cv[7];
    assert blake3_ptr[8] = block[0];
    assert blake3_ptr[9] = block[1];
    assert blake3_ptr[10] = block[2];
    assert blake3_ptr[11] = block[3];
    assert blake3_ptr[12] = block[4];
    assert blake3_ptr[13] = block[5];
    assert blake3_ptr[14] = block[6];
    assert blake3_ptr[15] = block[7];
    assert blake3_ptr[16] = block[8];
    assert blake3_ptr[17] = block[9];
    assert blake3_ptr[18] = block[10];
    assert blake3_ptr[19] = block[11];
    assert blake3_ptr[20] = block[12];
    assert blake3_ptr[21] = block[13];
    assert blake3_ptr[22] = block[14];
    assert blake3_ptr[23] = block[15];
    assert blake3_ptr[24] = remaining;
    assert blake3_ptr[25] = 0;
    assert blake3_ptr[26] = 64;
    assert blake3_ptr[27] = 0;
    let next = blake3_ptr + 28;
    let blake3_ptr = blake3_ptr + 44;
    return chain(next, block, remaining - 1);
}

func main{output_ptr: felt*, blake3_ptr: felt*}() {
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
