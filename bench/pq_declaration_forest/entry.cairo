%builtins output range_check PROFILE
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.memcpy import memcpy
from pq_base.byte_ops import read_be
from pstc.bounds import assert_nn_le
from suite import SUITE
from span import span_digest
from types import Leaf, Frontier
from relation import Write, parse, frontiers
from class_binding import Declared, bind
from join import join
from walk import forest

func execute{output_ptr: felt*,range_check_ptr,bitwise_ptr: BitwiseBuiltin*}(input: felt*,size: felt) {
    alloc_locals;
    assert_nn_le(4,size);
    assert_nn_le(size,1048576);
    assert input[0] = 0;
    assert_nn_le(input[1],15);
    assert_nn_le(input[2],255);
    assert_nn_le(input[3],255);
    local n = 65536*input[1]+256*input[2]+input[3];
    assert_nn_le(20,n);
    assert_nn_le(n+4+68,size);
    local body: felt* = input+4;
    let (local h) = span_digest(SUITE,body,n,body,0);
    tempvar magic: felt* = new (80,83,84,67,47,85,80,68,65,84,69,83,47,118,49,0);
    memcpy(magic,body,16);
    let (local count) = read_be(body+16,4,0);
    assert_nn_le(count,128);

    let (p) = alloc();
    local w: Write* = cast(p,Write*);
    let (p) = alloc();
    local records: Declared* = cast(p,Declared*);
    parse(body+20,body+n,count,w,2,records);
    bind(records);
    let (p) = alloc();
    local old: Leaf* = cast(p,Leaf*);
    let (p) = alloc();
    local new_: Leaf* = cast(p,Leaf*);
    let (p) = alloc();
    local a: Frontier* = cast(p,Frontier*);
    let (p) = alloc();
    local b: Frontier* = cast(p,Frontier*);
    let tape = body+n;

    let leaf = old;
    let front = a;
    local old_end: Leaf*;
    local a_end: Frontier*;
    local src: felt*;
    local next: felt*;
    with tape,leaf,front {
        let (r) = forest(input+size);
        assert src = r;
        assert old_end = leaf;
        assert a_end = front;
        assert next = tape;
    }
    let tape = next;
    let leaf = new_;
    let front = b;
    local new_end: Leaf*;
    local target: felt*;
    local route: felt*;
    with tape,leaf,front {
        let (r) = forest(input+size);
        assert target = r;
        assert new_end = leaf;
        assert (front-b) = (a_end-a);
        assert tape = route;
    }
    assert_nn_le((old_end-old)/Leaf.SIZE,128);
    assert_nn_le((new_end-new_)/Leaf.SIZE,128);
    frontiers(a,b,a_end);
    join(old,(old_end-old)/Leaf.SIZE,new_,(new_end-new_)/Leaf.SIZE,w,count,route,input+size);
    tempvar desc: felt* = new (80,83,84,67,0,1,0,SUITE,0,32,1,0,0,1);
    memcpy(output_ptr,desc,14);
    memcpy(output_ptr+14,src,32);
    memcpy(output_ptr+46,h,32);
    memcpy(output_ptr+78,target,32);
    let output_ptr = output_ptr+110;
    return ();
}
func main{output_ptr: felt*,range_check_ptr,PROFILE_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    let bitwise_ptr = cast(PROFILE_ptr, BitwiseBuiltin*);
    local last: felt*;
    with bitwise_ptr {
        execute(input,input_size);
        assert last = cast(bitwise_ptr,felt*);
    }
    let PROFILE_ptr = last;
    return ();
}
