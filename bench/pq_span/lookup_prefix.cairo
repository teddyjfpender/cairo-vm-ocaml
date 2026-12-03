func prefix(records: Record*, last: Record*, stride: felt, key: felt) -> (
    record: Record*, found: felt
) {
    tempvar cursor: Record* = records;
    loop:
    let cursor = cast([ap - 1], Record*);
    if (cursor.candidate == key) {
        return (record=cursor, found=1);
    }
    if (cursor == last) {
        return (record=cursor, found=0);
    }
    tempvar next: Record* = cursor + stride;
    jmp loop;
}
