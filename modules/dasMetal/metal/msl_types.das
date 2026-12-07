options gen2
options indenting = 4

// The MSL side of the type rail: the spellings are
// `daslib/shader_emit_common`'s (the 32-bit scalars, their 2/3/4
// vectors and the 16/8-bit lattice are MSL's own
// half/short/ushort/char/uchar); here the two layout units MSL adds -
// threadgroup elements at the plain stride and buffer elements at the
// packed one - and the 64-bit integer scalars, which the shared
// lattice does not carry. 8/16-lane lattice forms are CPU-only by
// design (shader vectors cap at 4 lanes) — callers key their
// dedicated fail-closed diagnostic on cpu_only_lattice_width.

module msl_types shared public

require daslib/ast
require daslib/rtti
require daslib/shader_block_layout public
require daslib/shader_emit_common public

//! MSL's spelling of a 64-bit integer scalar (`long`, `ulong`), ""
//! for any other type. The shared lattice stops at 32 bits: the name,
//! census class and das spelling of the two are this emitter's own.
def public msl_wide_int_name(bt : Type) : string
    => bt == Type.tInt64 ? "long" : (bt == Type.tUInt64 ? "ulong" : "")

//! `shader_type_name` over the lattice and the 64-bit integer scalars
def public msl_type_name(t : TypeDecl?) : string {
    let wide = t != null ? msl_wide_int_name(t.baseType) : ""
    return empty(wide) ? shader_type_name(t) : wide
}

//! `census_class` over the lattice and the 64-bit integers
def public msl_census_class(t : TypeDecl?) : string {
    if (t != null && !empty(msl_wide_int_name(t.baseType))) {
        let ni = numeric_info(t.baseType)
        return "{ni.cls == 0 ? "i" : "u"}{ni.width}"
    }
    return census_class(t)
}

//! `das_type_spelling` over the lattice and the 64-bit integers
def public msl_type_spelling(bt : Type) : string
    => bt == Type.tInt64 ? "int64" : (bt == Type.tUInt64 ? "uint64" : das_type_spelling(bt))

//! MSL byte size of a THREADGROUP-resident element — the dynamic-shmem layout unit. Unlike the
//! packed buffer path, threadgroup memory uses MSL's plain (non-packed) spellings, so 3-lane
//! vectors stride four lanes.
def public msl_tg_elem_bytes(t : TypeDecl?) : uint64 {
    if (t == null) {
        return 0ul
    }
    if (t.baseType == Type.tBool) {
        return 1ul
    }
    if (!empty(msl_wide_int_name(t.baseType))) {
        return uint64(block_scalar_size(t.baseType))
    }
    if (scalar_class(t.baseType) < 0) {
        return 0ul
    }
    let cc = component_count(t.baseType)
    return uint64(scalar_width(t.baseType) / 8) * uint64(cc == 3 ? 4 : cc)
}

//! MSL spelling for a buffer/uniform ELEMENT — the layout-bearing position. das packs vectors
//! tightly (float3 = 12B, half3 = 6B, byte3 = 3B) while non-packed MSL 3-vectors stride padded
//! (float3 = 16B, half3 = 8B); with unified memory the das array IS the buffer, so 3-lane
//! elements must take MSL's packed_T3 spelling (identical bytes to das). 1/2/4-lane sizes match
//! the plain spelling already.
def public msl_buffer_elem_name(t : TypeDecl?) : string {
    let plain = msl_type_name(t)
    if (empty(plain)) {
        return ""
    }
    return component_count(t.baseType) == 3 ? "packed_{plain}" : plain
}
