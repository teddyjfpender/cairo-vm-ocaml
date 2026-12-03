func hash_frame_words{range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}(
    algorithm: felt, kind: felt, domain: felt, owner: felt*, payload: felt*, size: felt
) -> (digest: felt*) {
    alloc_locals;
    // This path is fixed to either 32-byte v1 PSTC descriptor. span_digest
    // checks algorithm against the selected suite in the same call.
    let (local length) = alloc();
    unpack(size, length, 4);
    tempvar header: felt* = new (
        80, 83, 84, 67, 47, 72, 47, 118,
        49, 0, 80, 83, 84, 67, 0, 1,
        0, algorithm, 0, 32, 1, 0, 0, 1,
        domain, kind, owner[0], owner[1], owner[2], owner[3], owner[4], owner[5],
        owner[6], owner[7], owner[8], owner[9], owner[10], owner[11], owner[12], owner[13],
        owner[14], owner[15], owner[16], owner[17], owner[18], owner[19], owner[20], owner[21],
        owner[22], owner[23], owner[24], owner[25], owner[26], owner[27], owner[28], owner[29],
        owner[30], owner[31], length[0], length[1], length[2], length[3],
    );
    local range_check_ptr = range_check_ptr;
    let (out) = span_digest(algorithm, header, 62, payload, size);
    return (digest=out);
}
