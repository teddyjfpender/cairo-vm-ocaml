from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.math import unsigned_div_rem
from starkware.cairo.common.memcpy import memcpy
from starkware.cairo.common.registers import get_label_location
from prefixes import class_rows
from pq_base.byte_ops import read_be
from pstc.bounds import assert_nn_le
from span import span_digest
from suite import SUITE
from types import eq32, nonzero32

struct Declared {
    key: felt*,
    source: felt*,
    source_size: felt,
    executable: felt*,
    executable_size: felt,
    commitments: felt*,
}

func prefix(role: felt) -> (frame: felt*) {
    tempvar header: felt* = new (80,86,73,68,0,1,80,83,84,67,0,1,0,SUITE,0,32,1,0,0,1,role,0,0,0,0);
    return (frame=header);
}

func primary{range_check_ptr,bitwise_ptr: BitwiseBuiltin*}(full: Declared*, alias: Declared*) {
    alloc_locals;
    assert_nn_le(39,full.source_size);
    assert_nn_le(39,full.executable_size);
    assert alias.source_size = 38;
    assert alias.executable_size = 38;
    let (local s) = prefix(1);
    let (local c) = prefix(2);
    // The checked four-byte PSTC length in front of each source is the low half
    // of the uint64 PVID artifact length. The preceding four bytes are constant zero.
    let (local heads) = get_label_location(label_value=class_rows);
    // Fill four ordinary 36-cell descriptors before demanding any output.
    let (local pstc_src) = span_digest(SUITE,heads+7*58,58,full.source-4,4+full.source_size);
    let (local pstc_exe) = span_digest(SUITE,heads+8*58,58,full.executable-4,4+full.executable_size);
    let (local source) = span_digest(SUITE,s,25,full.source-4,full.source_size+4);
    let (local executable) = span_digest(SUITE,c,25,full.executable-4,full.executable_size+4);
    memcpy(full.commitments+33,pstc_src,32);
    memcpy(full.commitments+65,pstc_exe,32);
    let (local asrc) = span_digest(SUITE,heads+7*58,58,alias.source-4,4+alias.source_size);
    let (local aexe) = span_digest(SUITE,heads+8*58,58,alias.executable-4,4+alias.executable_size);
    memcpy(alias.commitments+33,asrc,32);
    memcpy(alias.commitments+65,aexe,32);
    eq32(full.key,source);
    let (sm) = read_be(alias.source,6,0);
    assert sm = 0x505653490001;
    let (em) = read_be(alias.executable,6,0);
    assert em = 0x505643490001;
    eq32(alias.source+6,source);
    eq32(alias.executable+6,executable);
    let (frame) = prefix(8);
    let (local digest) = span_digest(SUITE,frame,21,full.key,32);
    let (local handle) = alloc();
    let (_,low) = unsigned_div_rem(digest[0],4);
    assert handle[0] = low;
    memcpy(handle+1,digest+1,31);
    nonzero32(handle);
    let (frame) = prefix(10);
    let (key) = span_digest(SUITE,frame,21,handle,32);
    eq32(alias.key,key);
    return ();
}

func bind{range_check_ptr,bitwise_ptr: BitwiseBuiltin*}(records: Declared*) {
    if (records.source_size == 38) {
        return primary(records+Declared.SIZE,records);
    }
    return primary(records,records+Declared.SIZE);
}
