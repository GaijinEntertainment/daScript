options gen2

module _every_value_type shared public

require daslib/apply
require daslib/ast_boost
require daslib/enum_trait
require daslib/rtti

enum ValueEnum {
    first
    second
}

enum ValueEnum8 : uint8 {
    first
    second
}

enum ValueEnum16 : uint16 {
    first
    second
}

enum ValueEnum64 : uint64 {
    first
    second
}

bitfield ValueBits {
    low
    high
}

bitfield ValueBits8 : uint8 {
    low
    high
}

bitfield ValueBits16 : uint16 {
    low
    high
}

bitfield ValueBits64 : uint64 {
    low
    high
}

//! One field per value type the compiler knows - scalar, string,
//! enum, bitfield, vector of any width - for serializer round trips.
struct EveryValueType {
    s_bool : bool
    s_int8 : int8
    s_uint8 : uint8
    s_int16 : int16
    s_uint16 : uint16
    s_int : int
    s_uint : uint
    s_int64 : int64
    s_uint64 : uint64
    s_float : float
    s_double : double
    s_float16 : float16
    s_string : string
    s_enum : ValueEnum
    s_enum8 : ValueEnum8
    s_enum16 : ValueEnum16
    s_enum64 : ValueEnum64
    s_bits : ValueBits
    s_bits8 : ValueBits8
    s_bits16 : ValueBits16
    s_bits64 : ValueBits64
    v_int2 : int2
    v_int3 : int3
    v_int4 : int4
    v_uint2 : uint2
    v_uint3 : uint3
    v_uint4 : uint4
    v_float2 : float2
    v_float3 : float3
    v_float4 : float4
    v_range : range
    v_urange : urange
    v_range64 : range64
    v_urange64 : urange64
    v_half2 : half2
    v_half3 : half3
    v_half4 : half4
    v_half8 : half8
    v_half16 : half16
    v_half32 : half32
    v_short2 : short2
    v_short3 : short3
    v_short4 : short4
    v_short8 : short8
    v_short16 : short16
    v_short32 : short32
    v_ushort2 : ushort2
    v_ushort3 : ushort3
    v_ushort4 : ushort4
    v_ushort8 : ushort8
    v_ushort16 : ushort16
    v_ushort32 : ushort32
    v_byte2 : byte2
    v_byte3 : byte3
    v_byte4 : byte4
    v_byte8 : byte8
    v_byte16 : byte16
    v_byte32 : byte32
    v_byte64 : byte64
    v_ubyte2 : ubyte2
    v_ubyte3 : ubyte3
    v_ubyte4 : ubyte4
    v_ubyte8 : ubyte8
    v_ubyte16 : ubyte16
    v_ubyte32 : ubyte32
    v_ubyte64 : ubyte64
    v_vfloat8 : vfloat8
    v_vfloat16 : vfloat16
    v_vint8 : vint8
    v_vint16 : vint16
    v_vuint8 : vuint8
    v_vuint16 : vuint16
}

def private with_last(v : auto(VT); lane) : VT {
    var ret = v
    ret[typeinfo vector_dim(type<VT>) - 1] = lane
    return ret
}

def every_value_type() : EveryValueType {
    //! Every value non-zero, the edge values of each lane type, and the
    //! last lane of a splat set apart.
    return EveryValueType(
        s_bool = true,
        s_int8 = int8(-128),
        s_uint8 = 255u8,
        s_int16 = int16(-32768),
        s_uint16 = uint16(65535),
        s_int = -2147483647,
        s_uint = 0xffffffffu,
        s_int64 = -9999999999l,
        s_uint64 = 9999999999ul,
        s_float = -1.5,
        s_double = 0.125lf,
        s_float16 = -0.25h,
        s_string = "text",
        s_enum = ValueEnum.second,
        s_enum8 = ValueEnum8.second,
        s_enum16 = ValueEnum16.second,
        s_enum64 = ValueEnum64.second,
        s_bits = ValueBits.high,
        s_bits8 = ValueBits8.high,
        s_bits16 = ValueBits16.high,
        s_bits64 = ValueBits64.high,
        v_int2 = int2(1, -2),
        v_int3 = int3(1, -2, 3),
        v_int4 = int4(1, -2, 3, 2147483647),
        v_uint2 = uint2(1u, 2u),
        v_uint3 = uint3(1u, 2u, 3u),
        v_uint4 = uint4(1u, 2u, 3u, 0xffffffffu),
        v_float2 = float2(1.5, -2.),
        v_float3 = float3(1.5, -2., 3.),
        v_float4 = float4(1.5, -2., 3., 0.25),
        v_range = range(-1, 5),
        v_urange = urange(1u, 5u),
        v_range64 = range64(-1l, 9999999999l),
        v_urange64 = urange64(1ul, 9999999999ul),
        v_half2 = half2(1.5h, -2.h),
        v_half3 = half3(1.5h, -2.h, 3.h),
        v_half4 = half4(1.5h, -2.h, 3.h, 0.25h),
        v_half8 = with_last(half8(1.5h), -0.25h),
        v_half16 = with_last(half16(1.5), -0.25h),
        v_half32 = with_last(half32(1.5), -0.25h),
        v_short2 = short2(-32768, 32767),
        v_short3 = short3(-32768, 32767, 1),
        v_short4 = short4(-32768, 32767, 1, -1),
        v_short8 = with_last(short8(-32768), int16(32767)),
        v_short16 = with_last(short16(-32768), int16(32767)),
        v_short32 = with_last(short32(-32768), int16(32767)),
        v_ushort2 = ushort2(65535u, 1u),
        v_ushort3 = ushort3(65535u, 1u, 2u),
        v_ushort4 = ushort4(65535u, 1u, 2u, 3u),
        v_ushort8 = with_last(ushort8(65535u), uint16(1)),
        v_ushort16 = with_last(ushort16(65535u), uint16(1)),
        v_ushort32 = with_last(ushort32(65535u), uint16(1)),
        v_byte2 = byte2(-128, 127),
        v_byte3 = byte3(-128, 127, 1),
        v_byte4 = byte4(-128, 127, 1, -1),
        v_byte8 = with_last(byte8(-128), int8(127)),
        v_byte16 = with_last(byte16(-128), int8(127)),
        v_byte32 = with_last(byte32(-128), int8(127)),
        v_byte64 = with_last(byte64(-128), int8(127)),
        v_ubyte2 = ubyte2(255u, 1u),
        v_ubyte3 = ubyte3(255u, 1u, 2u),
        v_ubyte4 = ubyte4(255u, 1u, 2u, 3u),
        v_ubyte8 = with_last(ubyte8(255u), 1u8),
        v_ubyte16 = with_last(ubyte16(255u), 1u8),
        v_ubyte32 = with_last(ubyte32(255u), 1u8),
        v_ubyte64 = with_last(ubyte64(255u), 1u8),
        v_vfloat8 = with_last(vfloat8(1.5), -2.),
        v_vfloat16 = with_last(vfloat16(1.5), -2.),
        v_vint8 = with_last(vint8(-1), 7),
        v_vint16 = with_last(vint16(-1), 7),
        v_vuint8 = with_last(vuint8(0xffffffffu), 7u),
        v_vuint16 = with_last(vuint16(0xffffffffu), 7u))
}

def value_types_missing(sample : EveryValueType) : array<string> {
    //! The value types of the `Type` enum that `EveryValueType` has no
    //! field of, then every type that is neither a workhorse or vector
    //! type nor in `non_value_types`.
    let non_value_types <- {Type.none, Type.autoinfer, Type.alias, Type.option, Type.typeDecl,
        Type.typeMacro, Type.fakeContext, Type.fakeLineInfo, Type.anyArgument, Type.tVoid,
        Type.tStructure, Type.tHandle, Type.tPointer, Type.tFunction, Type.tLambda,
        Type.tIterator, Type.tArray, Type.tTable, Type.tBlock, Type.tTuple, Type.tVariant,
        Type.tFixedArray, Type.tDistinct}
    var covered : table<Type>
    apply(sample) $(_name : string; field) {
        covered |> insert((typeinfo rtti_typeinfo(field)).basicType)
    }
    var missing : array<string>
    ast_gc_guard() {
        for (bt in each(Type.tVoid)) {
            continue if (key_exists(non_value_types, bt))
            let td = new TypeDecl(baseType = bt)
            if (!(td.isWorkhorseType || td.isVectorType)) {
                missing |> push("{das_to_string(bt)}: neither a value type nor in non_value_types")
            } elif (!key_exists(covered, bt)) {
                missing |> push(das_to_string(bt))
            }
        }
    }
    return <- missing
}
