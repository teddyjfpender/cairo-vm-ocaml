func hash_frame_words{range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}(
    algorithm: felt, kind: felt, domain: felt, owner: felt*, payload: felt*, size: felt
) -> (digest: felt*) {
    alloc_locals;
    let (local desc, local version) = descriptor(algorithm);
    tempvar magic: felt* = new (80, 83, 84, 67, 47, 72, 47, 118, 48 + version, 0);
    let (local header) = alloc();
    memcpy(header, magic, 10);
    memcpy(header + 10, desc, 14);
    assert header[24] = domain;
    assert header[25] = kind;
    memcpy(header + 26, owner, 32);
    unpack(size, header + 58, 4);
    local range_check_ptr = range_check_ptr;
    let (out) = span_digest(algorithm, header, 62, payload, size);
    return (digest=out);
}
