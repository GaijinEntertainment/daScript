options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends
options fast_math = true   // the shipped programs' option (transcribe example, tutorial 07, the server): the cells hold the engine under it

require dastest/testing_boost public
require dasllama/dasllama_gigaam_zap

//! the Zapformer rope tables of (qd 64, 300 positions, base 10000) as the fill writes them without fast math: FNV-1a 64 over
//! the cosine table's f32 bits, then the sine table's
let private ZAP_ROPE_PIN = 0xdc6a682a0b503f25ul

//! FNV-1a 64 over the f32 bits of `a`, from `h`
def private bits_hash(a : array<float>; h : uint64) : uint64 {
    var r = h
    for (v in a) {
        r = (r ^ uint64(unsafe(reinterpret<uint>(v)))) * 0x100000001b3ul
    }
    return r
}

[test(description = "Under a program's fast math the Zapformer's rotary tables are the halves the fill writes without it, bit for bit: the double-to-f32 and f32-to-f16 roundings stay two, and the program links")]
def test_zap_rope_fill_fast_math(t : T?) {
    var zs = ZapState()
    zap_rope_fill(zs, 64l, 300l, 10000.0)
    t |> equal(length(zs.rope_cos), 9600, "300 positions of 32 pairs")
    t |> equal(bits_hash(zs.rope_sin, bits_hash(zs.rope_cos, 0xcbf29ce484222325ul)), ZAP_ROPE_PIN, "the tables' bits are the fill's without fast math")
}
