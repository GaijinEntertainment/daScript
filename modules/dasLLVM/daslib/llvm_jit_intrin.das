options gen2
options force_inscope_pod
options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false
options relaxed_pointer_const
options unsafe_table_lookup = false
// intrinsic emitters carry per-function lowering contracts (gates, exactness preconditions,
// saturation bounds) that don't compress to the 3-line cap — keep them at the emitters
options _comment_hygiene = false
options no_global_variables = false

module llvm_jit_intrin shared private

require llvm/daslib/llvm_boost
require daslib/cpu_class
require llvm/daslib/llvm_jit_common
require llvm/daslib/llvm_jit_runtime
require llvm/daslib/ir_dsl
require daslib/ast_boost
require jit
require strings

struct public JitCtx {
    ctx : LLVMContextRef
    types : PrimitiveTypes -const? -const
    builder : LLVMOpaqueBuilder -const? -const
    target : JitTarget
}

let g_intrin_lookup <- {
    "$::prefetch" => @@intrinsic_prefetch,
    "$::zip_low" => @@intrinsic_zip_low,
    "$::zip_high" => @@intrinsic_zip_high,
    "$::unzip_even" => @@intrinsic_unzip_even,
    "$::unzip_odd" => @@intrinsic_unzip_odd,
// $, aka builtin
    // misc
        "$::length" => @@intrinsic_builtin_length,
        "$::empty" => @@intrinsic_builtin_empty,
        "$::is_standalone_exe" => @@intrinsic_is_standalone_exe,
        "builtin::jit_converts_halves" => @@intrinsic_jit_converts_halves,
        "builtin::vload" => @@intrinsic_vload,
        "builtin::vstore" => @@intrinsic_vstore,
        "$::hash" => @@intrinsic_builtin_hash,
    // pointer math
        "$::i_das_ptr_set_add" => @@intrinsic_das_ptr_set_add,
        "$::i_das_ptr_add" => @@intrinsic_das_ptr_add,
        "$::i_das_ptr_set_sub" => @@intrinsic_das_ptr_set_sub,
        "$::i_das_ptr_sub" => @@intrinsic_das_ptr_sub,
        "$::i_das_ptr_inc" => @@intrinsic_das_ptr_inc,
        "$::i_das_ptr_dec" => @@intrinsic_das_ptr_dec,
        "$::i_das_ptr_diff" => @@intrinsic_das_ptr_diff,
        "$::memcpy" => @@intrinsic_memcpy,
        "$::memmove" => @@intrinsic_memmove,
        "$::memset8" => @@intrinsic_memset8,
        "$::memset16" => @@intrinsic_memset16,
        "$::memset32" => @@intrinsic_memset32,
        "$::memset64" => @@intrinsic_memset64,
        "$::memset128" => @@intrinsic_memset128,
    // type c-tors
    // vector type c-tors
        "$::range" => @@intrinsic_builtin_range,
        "$::urange" => @@intrinsic_builtin_range,
        "$::range64" => @@intrinsic_builtin_range,
        "$::urange64" => @@intrinsic_builtin_range,
        "$::interval" => @@intrinsic_builtin_range,
        "$::float2" => @@intrinsic_builtin_float_vec,
        "$::float3" => @@intrinsic_builtin_float_vec,
        "$::float4" => @@intrinsic_builtin_float_vec,
        "$::int2" => @@intrinsic_builtin_int_vec,
        "$::int3" => @@intrinsic_builtin_int_vec,
        "$::int4" => @@intrinsic_builtin_int_vec,
        "$::uint2" => @@intrinsic_builtin_int_vec,
        "$::uint3" => @@intrinsic_builtin_int_vec,
        "$::uint4" => @@intrinsic_builtin_int_vec,
        "$::vfloat8" => @@intrinsic_builtin_float_vec,
        "$::vfloat16" => @@intrinsic_builtin_float_vec,
        "$::vint8" => @@intrinsic_builtin_int_vec,
        "$::vint16" => @@intrinsic_builtin_int_vec,
        "$::vuint8" => @@intrinsic_builtin_int_vec,
        "$::vuint16" => @@intrinsic_builtin_int_vec,
    // 16/8-bit int-lattice c-tors + converts (fp16 family lives in the gated table below)
        "$::short2" => @@intrinsic_builtin_lattice_vec,
        "$::short3" => @@intrinsic_builtin_lattice_vec,
        "$::short4" => @@intrinsic_builtin_lattice_vec,
        "$::short8" => @@intrinsic_builtin_lattice_vec,
        "$::ushort2" => @@intrinsic_builtin_lattice_vec,
        "$::ushort3" => @@intrinsic_builtin_lattice_vec,
        "$::ushort4" => @@intrinsic_builtin_lattice_vec,
        "$::ushort8" => @@intrinsic_builtin_lattice_vec,
        "$::byte2" => @@intrinsic_builtin_lattice_vec,
        "$::byte3" => @@intrinsic_builtin_lattice_vec,
        "$::byte4" => @@intrinsic_builtin_lattice_vec,
        "$::byte8" => @@intrinsic_builtin_lattice_vec,
        "$::byte16" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte2" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte3" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte4" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte8" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte16" => @@intrinsic_builtin_lattice_vec,
        "$::byte32" => @@intrinsic_builtin_lattice_vec,
        "$::byte64" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte32" => @@intrinsic_builtin_lattice_vec,
        "$::ubyte64" => @@intrinsic_builtin_lattice_vec,
        "$::short16" => @@intrinsic_builtin_lattice_vec,
        "$::short32" => @@intrinsic_builtin_lattice_vec,
        "$::ushort16" => @@intrinsic_builtin_lattice_vec,
        "$::ushort32" => @@intrinsic_builtin_lattice_vec,
        "$::half16" => @@intrinsic_builtin_lattice_vec,
        "$::half32" => @@intrinsic_builtin_lattice_vec,
    // the idot family (integer dots on the 8-bit lattice) + the byte table select
        "$::idot4" => @@intrinsic_lattice_idot4,
        "$::idot" => @@intrinsic_lattice_idot,
        "$::idot2" => @@intrinsic_lattice_idot2,
        "$::cmp_eq" => @@intrinsic_vector_cmp,
        "$::cmp_ne" => @@intrinsic_vector_cmp,
        "$::cmp_lt" => @@intrinsic_vector_cmp,
        "$::cmp_le" => @@intrinsic_vector_cmp,
        "$::cmp_gt" => @@intrinsic_vector_cmp,
        "$::cmp_ge" => @@intrinsic_vector_cmp,
        "$::select" => @@intrinsic_vector_select,
        "$::avg" => @@intrinsic_lattice_avg,
        "$::sub_sat" => @@intrinsic_lattice_sub_sat,
        "$::shuffle" => @@intrinsic_lattice_shuffle,
    // saturating narrows (clamp+trunc — backends select sqxtn/packs natively)
        "$::short8_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ushort8_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte16_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte16_sat" => @@intrinsic_builtin_lattice_sat,
        "$::short16_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ushort16_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte32_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte32_sat" => @@intrinsic_builtin_lattice_sat,
        "$::short2_sat" => @@intrinsic_builtin_lattice_sat,
        "$::short3_sat" => @@intrinsic_builtin_lattice_sat,
        "$::short4_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ushort2_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ushort3_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ushort4_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte2_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte3_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte4_sat" => @@intrinsic_builtin_lattice_sat,
        "$::byte8_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte2_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte3_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte4_sat" => @@intrinsic_builtin_lattice_sat,
        "$::ubyte8_sat" => @@intrinsic_builtin_lattice_sat,
    // basic type c-tor
            "$::float" => @@intrinsic_builtin_float,
            "$::double" => @@intrinsic_builtin_float,
            "$::int8" => @@intrinsic_builtin_int,
            "$::uint8" => @@intrinsic_builtin_int,
            "$::int16" => @@intrinsic_builtin_int,
            "$::uint16" => @@intrinsic_builtin_int,
            "$::int" => @@intrinsic_builtin_int,
            "$::uint" => @@intrinsic_builtin_int,
            "$::int64" => @@intrinsic_builtin_int,
            "$::uint64" => @@intrinsic_builtin_int,
            "$::bitfield" => @@intrinsic_builtin_int,
            "$::bitfield8" => @@intrinsic_builtin_int,
            "$::bitfield16" => @@intrinsic_builtin_int,
            "$::bitfield64" => @@intrinsic_builtin_int,
    // bits
        "$::clz" => @@intrinsic_bit_nzp_op1,
        "$::ctz" => @@intrinsic_bit_nzp_op1,
        "$::popcnt" => @@intrinsic_bit_op1,
    // mul
        "$::mul128" => @@intrinsic_mul_128,
    // variant
        "$::set_variant_index" => @@intrinsic_builtin_set_variant_index,
        "$::variant_index" => @@intrinsic_builtin_variant_index,
// math
    "math::sign" => @@intrinsic_math_sign,
    "math::saturate" => @@intrinsic_math_saturate,
    "math::abs" => @@intrinsic_math_abs,
    "math::mad" => @@intrinsic_math_mad_op3,
    "math::lerp" => @@intrinsic_math_lerp_op3,
    "math::rcp" => @@intrinsic_math_rcp,
    "math::rcp_est" => @@intrinsic_math_rcp,
    "math::exp" => @@intrinsic_math_exp,
    "math::log" => @@intrinsic_math_log,
    "math::exp2" => @@intrinsic_math_exp2,
    "math::log2" => @@intrinsic_math_log2,
    "math::sqrt" => @@intrinsic_math_float_op1,
    "math::rsqrt" => @@intrinsic_math_rsqrt,
    "math::rsqrt_est" => @@intrinsic_math_rsqrt,
    "math::tan" => @@intrinsic_math_tan,
    "math::sin" => @@intrinsic_math_sincos,
    "math::cos" => @@intrinsic_math_sincos,
    "math::pow" => @@intrinsic_math_pow,
    "math::pow_est" => @@intrinsic_math_pow_est,
    "math::min" => @@intrinsic_math_minmax,
    "math::max" => @@intrinsic_math_minmax,
    "math::hmin" => @@intrinsic_math_hminmax,
    "math::hmax" => @@intrinsic_math_hminmax,
    "math::hadd" => @@intrinsic_math_hadd,
    "math::clamp" => @@intrinsic_math_clamp,
    "math::step" => @@intrinsic_math_step,
    "math::smoothstep" => @@intrinsic_math_smoothstep,
    "math::radians" => @@intrinsic_math_radians,
    "math::degrees" => @@intrinsic_math_degrees,
    "math::fmod" => @@intrinsic_math_fmod,
    "math::sinh" => @@intrinsic_math_sinh_cosh_tanh,
    "math::cosh" => @@intrinsic_math_sinh_cosh_tanh,
    "math::tanh" => @@intrinsic_math_sinh_cosh_tanh,
    "math::round" => @@intrinsic_math_float_op1,
    "math::fract" => @@intrinsic_math_fract,
    "math::floor" => @@intrinsic_math_float_op1,
    "math::ceil" => @@intrinsic_math_float_op1,
    "math::floori" => @@intrinsic_math_float_op1_to_int,
    "math::ceili" => @@intrinsic_math_float_op1_to_int,
    "math::roundi" => @@intrinsic_math_roundi,
    "math::trunci" => @@intrinsic_math_trunci,
    "math::length" => @@intrinsic_math_length,
    "math::length_sq" => @@intrinsic_math_length_sq,
    "math::dot" => @@intrinsic_math_dot,
    "math::cross" => @@intrinsic_math_cross,
    "math::distance" => @@intrinsic_math_distance,
    "math::distance_sq" => @@intrinsic_math_distance_sq,
    "math::inv_distance" => @@intrinsic_math_inv_distance,
    "math::inv_distance_sq" => @@intrinsic_math_inv_distance_sq,
    "math::inv_length" => @@intrinsic_math_inv_length,
    "math::fast_normalize" => @@intrinsic_math_fast_normalize,
    "math::normalize" => @@intrinsic_math_normalize
}

// AArch64 NEON intrinsics (the daslib/aarch64_neon module), consulted only when the JIT target is
// aarch64. On any other target has_intrinsic returns false for these keys and the call's own
// daslang body — the portable fallback in the declaring module — compiles as a normal function.
// That silent degrade-to-fallback contract holds for every table in this section.
let g_aarch64_intrin_lookup <- {
    "aarch64_neon::tbl16_lo" => @@intrinsic_tbl16,
    "aarch64_neon::tbl16_hi" => @@intrinsic_tbl16,
    "aarch64_neon::ushl" => @@intrinsic_ushl
}
let g_aarch64_dotprod_intrin_lookup <- {   // ARMv8.2 DotProd
    "aarch64_neon::sdot4" => @@intrinsic_sdot4,
    "aarch64_neon::sdot4_laneq" => @@intrinsic_sdot4_laneq,
    "aarch64_neon::sdot4_w" => @@intrinsic_sdot4_w,
    "aarch64_neon::sdot4_laneq_w" => @@intrinsic_sdot4_laneq_w
}
let g_aarch64_i8mm_intrin_lookup <- {   // ARMv8.6 i8mm
    "aarch64_neon::smmla" => @@intrinsic_smmla
}

// x86-64 intrinsics (the llvm/x64_avx header) — same fallback
// contract, gated on JitTarget.features.avx2: NOT just the arch,
// because AVX2 is not universal on x86-64 and emitting
// llvm.x86.avx2.* against a target without +avx2 is a fatal "Cannot
// select" at codegen. Exactness precondition of the dot family (x in
// [-127,127], the Q8 quantizer's range) is documented at the
// x64_avx.das declarations.
let g_x64_intrin_lookup <- {
    "x64_avx::dot4" => @@intrinsic_dot4_x64,
    "x64_avx::dot32" => @@intrinsic_dot32_x64,
    "x64_avx::dot32_ps" => @@intrinsic_dot32_ps_x64,
    "x64_avx::dot32_acc8" => @@intrinsic_dot32_acc8_x64,
    "x64_avx::dot32_mx4" => @@intrinsic_dot32_mx4_x64,
    "x64_avx::mx4_dequant32" => @@intrinsic_mx4_dequant32_x64,
    "x64_avx::maddubs" => @@intrinsic_maddubs_x64,
    "x64_avx::sign_apply" => @@intrinsic_sign_apply_x64
}

// AVX kernel-matrix tiers — same contract, finer gates (see the
// JitTarget x64_* fields in llvm_jit_common). A name whose gate is
// false compiles its daslang body, which delegates to the tier below
// (dot32 / dot32_acc8 / mx4_dequant32), so the call degrades to the
// proven ymm path rather than to scalar code.
let g_x64_vnni256_intrin_lookup <- {   // 256-bit VPDPBUSD (VEX AVX-VNNI, or EVEX AVX512-VNNI+VL)
    "x64_avx::dot32_vnni" => @@intrinsic_dot32_vnni_x64,
    "x64_avx::dot32_acc8_vnni" => @@intrinsic_dot32_acc8_vnni_x64,
    "x64_avx::dot32_mx4_vnni" => @@intrinsic_dot32_mx4_vnni_x64
}
let g_x64_avx512bw_intrin_lookup <- {   // zmm byte ops (VPABSB/VPMADDUBSW/VPSHUFB at 512 need BW)
    "x64_avx::dot64_acc16" => @@intrinsic_dot64_acc16_x64,
    "x64_avx::mx4_dequant64" => @@intrinsic_mx4_dequant64_x64
}
let g_x64_avx512vnni_intrin_lookup <- {   // zmm VPDPBUSD (the bw gate is a prerequisite)
    "x64_avx::dot64_acc16_vnni" => @@intrinsic_dot64_acc16_vnni_x64
}
let g_x64_avx512bf16_intrin_lookup <- {
    "x64_avx::to_bf16" => @@intrinsic_to_bf16_x64
}
let g_x64_amx_bf16_intrin_lookup <- {
    "x64_amx::tile_config" => @@intrinsic_tile_config_x64,
    "x64_amx::tile_zero" => @@intrinsic_tile_zero_x64,
    "x64_amx::tile_load" => @@intrinsic_tile_load_x64,
    "x64_amx::tile_store" => @@intrinsic_tile_store_x64,
    "x64_amx::tile_dot_bf16" => @@intrinsic_tile_dot_bf16_x64
}
let g_x64_amx_linux_intrin_lookup <- {
    "x64_amx::tile_permission" => @@intrinsic_tile_permission_x64
}
let g_x64_avx512vbmi_intrin_lookup <- {
    "x64_avx::multishift" => @@intrinsic_multishift_x64,
    "x64_avx::permute2" => @@intrinsic_permute2_x64
}

let g_f16_cvt_intrin_lookup <- {
    "f16_cvt::f16_to_f32" => @@intrinsic_f16_to_f32,
    "f16_cvt::f32_to_f16" => @@intrinsic_f32_to_f16
}

let g_f16_soft_intrin_lookup <- {
    "f16_cvt::f16_to_f32" => @@intrinsic_f16_to_f32_soft
}

let g_f16_lattice_intrin_lookup <- {
    "$::float16" => @@intrinsic_builtin_float16,
    "$::half2" => @@intrinsic_builtin_lattice_vec,
    "$::half3" => @@intrinsic_builtin_lattice_vec,
    "$::half4" => @@intrinsic_builtin_lattice_vec,
    "$::half8" => @@intrinsic_builtin_lattice_vec,
    "$::half8_lo" => @@intrinsic_half8_lo_hi,
    "$::half8_hi" => @@intrinsic_half8_lo_hi
}

typedef IntrinsicFn = function<(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue?>

//! the intrinsic `name` lowers to on this target: the generic table, then the tables of its features
[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#wasm-lowerings"), arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#isa-verb-rows")]
def private get_intrinsic(target : JitTarget; name : string) : IntrinsicFn {
    var fn : IntrinsicFn
    let find_in = $(tab : table<string; IntrinsicFn>) {
        if (fn == null) {
            tab |> get(name) $(f) {
                fn = f
            }
        }
    }
    invoke(find_in, g_intrin_lookup)
    if (target_aarch64(target)) {
        invoke(find_in, g_aarch64_intrin_lookup)
    }
    if (target.features.dotprod) {
        invoke(find_in, g_aarch64_dotprod_intrin_lookup)
    }
    if (target.features.i8mm) {
        invoke(find_in, g_aarch64_i8mm_intrin_lookup)
    }
    if (target.features.avx2) {
        invoke(find_in, g_x64_intrin_lookup)
    }
    let tiers = x64_tiers(target.features)
    if (tiers.vnni256) {
        invoke(find_in, g_x64_vnni256_intrin_lookup)
    }
    if (tiers.avx512bw) {
        invoke(find_in, g_x64_avx512bw_intrin_lookup)
    }
    if (tiers.avx512vnni) {
        invoke(find_in, g_x64_avx512vnni_intrin_lookup)
    }
    if (tiers.avx512vbmi) {
        invoke(find_in, g_x64_avx512vbmi_intrin_lookup)
    }
    if (tiers.avx512bw && target.features.avx512bf16) {
        invoke(find_in, g_x64_avx512bf16_intrin_lookup)
    }
    if (tiers.amx_bf16) {
        invoke(find_in, g_x64_amx_bf16_intrin_lookup)
        if (target.os_linux) {
            invoke(find_in, g_x64_amx_linux_intrin_lookup)
        }
    }
    invoke(find_in, target_has_half_converts(target) ? g_f16_cvt_intrin_lookup
        : g_f16_soft_intrin_lookup)
    invoke(find_in, g_f16_lattice_intrin_lookup)
    return fn
}

//! true for a builtin that answers a wide vector of int, uint or
//! float lanes
def private makes_wide_words(expr : ExprCallFunc?) : bool {
    return false if (expr.func._module.name != "$" || !expr._type.isWideVectorType)
    let lane = expr._type.vectorBaseType
    return lane == Type.tInt || lane == Type.tUInt || lane == Type.tFloat
}

//! a wide constructor its row builds: every argument is a lane
//! scalar, or the lanes are 32-bit and the one argument is a vector
//! or a scalar of any type
def private row_builds_wide(expr : ExprCallFunc?) : bool {
    return false if (!expr._type.isVectorType)
    return true if (length(expr.arguments) == 1 && makes_wide_words(expr))
    for (arg in expr.arguments) {
        return false if (arg._type.baseType != expr._type.vectorBaseType)
    }
    return true
}

let private g_wide_intrin_rows <- {
    "builtin::vload",
    "builtin::vstore",
    "math::mad",
    "math::abs",
    "x64_avx::maddubs",
    "x64_avx::sign_apply",
    "x64_avx::multishift",
    "x64_avx::permute2",
    "x64_avx::to_bf16",
    "$::cmp_eq",
    "$::cmp_ne",
    "$::cmp_lt",
    "$::cmp_le",
    "$::cmp_gt",
    "$::cmp_ge",
    "$::select",
    "$::avg",
    "$::sub_sat",
    "$::idot4",
    "$::idot2",
    "$::shuffle",
    "$::half8",
    "$::short8",
    "$::ushort8",
    "$::byte8",
    "$::ubyte8",
    "$::byte16",
    "$::ubyte16",
    "$::byte32",
    "$::byte64",
    "$::ubyte32",
    "$::ubyte64",
    "$::short16",
    "$::short32",
    "$::ushort16",
    "$::ushort32",
    "$::half16",
    "$::half32",
    "$::byte8_sat",
    "$::ubyte8_sat",
    "$::short8_sat",
    "$::ushort8_sat",
    "$::byte16_sat",
    "$::ubyte16_sat",
    "$::short16_sat",
    "$::ushort16_sat",
    "$::byte32_sat",
    "$::ubyte32_sat"
}

//! true for a constructor of a 32-bit-lane wide vector out of halves
//! or quarters of its own lane type, low first: `vfloat16(lo8, hi8)`
def private is_wide_join(expr : ExprCallFunc?) : bool {
    return false if (length(expr.arguments) < 2 || !makes_wide_words(expr))
    var lanes = 0
    for (arg in expr.arguments) {
        return false if (!arg._type.isVectorType
            || arg._type.vectorBaseType != expr._type.vectorBaseType)
        lanes += arg._type.vectorDim
    }
    return lanes == expr._type.vectorDim
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def private intrinsic_wide_join(var ctx : JitCtx; _expr : ExprCallFunc?;
                                arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var parts := arguments
    while (length(parts) > 1) {
        let n = int(LLVMGetVectorSize(LLVMTypeOf(parts[0])))
        var inscope mask <- [for (i in range(n * 2)); i]
        let pairs = length(parts) / 2
        for (i in range(pairs)) {
            parts[i] = LLVMBuildShuffleVector(ctx.builder, ctx.types, parts[i * 2],
                parts[i * 2 + 1], mask, "join")
        }
        parts |> resize(pairs)
    }
    return parts[0]
}

//! the name the table knows a call by: `module::name` of a builtin,
//! and of the generic an instance was made from
def private intrinsic_name(expr : ExprCallFunc?) : string {
    return "{expr.func._module.name}::{expr.func.name}" if (expr.func.flags.builtIn)
    let origin = root_generic(expr.func)
    return "{origin._module.name}::{origin.name}"
}

def private is_three_lanes(b : Type) : bool =>
    (b == Type.tFloat3 || b == Type.tInt3 || b == Type.tUInt3 || b == Type.tHalf3
        || b == Type.tShort3 || b == Type.tUShort3 || b == Type.tByte3 || b == Type.tUByte3)

//! true for a type `vload` and `vstore` move as one value: a scalar
//! or a vector, a 3-lane vector aside
def private moves_as_one_value(t : TypeDeclPtr) : bool {
    let raw = peel_distinct(t)
    return (!t.isRef && (raw.isWorkhorseType || raw.isWideVectorType)
        && !is_three_lanes(raw.baseType))
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def public has_intrinsic(target : JitTarget; expr : ExprCallFunc?) {
    return true if (is_wide_join(expr))
    let call_name = intrinsic_name(expr)
    if (expr.func.hasWideSignature && !row_builds_wide(expr)
        && !key_exists(g_wide_intrin_rows, call_name)) return false
    assume argType = expr.arguments[0]._type

    // Name match alone is not enough — argument types narrow it:
    // $::length only handles arrays (not table<...> or dasvector
    // wrappers), intrinsics never take handle types (int64(clock)),
    // and $::hash inlines for a string, a number and an address,
    // never for the overload that takes any value. lookup_intrinsic
    // asserts the residual consistency.
    if ((call_name == "$::length" && !argType.isGoodArrayType)
        || (call_name == "$::empty" && !(argType.isGoodArrayType || argType.isGoodTableType))
        || (call_name == "$::hash" && !hashes_in_place(expr))
        || (call_name == "builtin::vload" && !moves_as_one_value(expr._type))
        || (call_name == "builtin::vstore" && !moves_as_one_value(expr.arguments[1]._type))
        || (!expr.arguments |> empty() && argType.isHandle)) return false
    return get_intrinsic(target, call_name) != null
}

def public lookup_intinsic(target : JitTarget; g_ctx : LLVMContextRef;
                           g_builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?;
                           expr : ExprCallFunc?;
                           arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var result : LLVMOpaqueValue?
    let fn = (is_wide_join(expr) ? @@intrinsic_wide_join
        : get_intrinsic(target, intrinsic_name(expr)))
    if (fn != null) {
        var jit = JitCtx(ctx = g_ctx, builder = g_builder, types = types, target = target)
        result = fn |> invoke(jit, expr, arguments)
    }
    // Check initrinsic consistency
    verify(result != null == has_intrinsic(target, expr))
    return result
}

// intrinsics, $ aka builtin

def intrinsic_builtin_variant_index(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    return LLVMBuildLoad2(ctx.builder, ctx.types.t_int32, arguments[0], "$::variant_index")
}

def intrinsic_builtin_set_variant_index(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMBuildStore2(ctx.builder, ctx.types, ctx.types.t_int32, arguments[1], arguments[0])

def intrinsic_builtin_length(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    assume argType = expr.arguments[0]._type
    if (argType.isGoodArrayType) {
        var arr = LLVMBuildLoad2(ctx.builder, type_to_llvm_type(expr.arguments[0]._type), arguments[0], "arr")
        var size_i64 = LLVMBuildExtractValue(ctx.builder, arr, uint(JIT_ARRAY.SIZE), "array.size")
        // builtin length() returns int32; Array.size is uint64. Truncate — the >INT_MAX panic
        // matching C++ builtin_array_size is emitted by make_call before this intrinsic runs
        // (it needs basic blocks + the exception rail, which live with the visitor).
        return LLVMBuildTruncOrBitCast(ctx.builder, size_i64, ctx.types.t_int32, "array.size.i32")
    } else {
        return null
    }
}

// empty(array) / empty(table) -> size == 0. SIZE is field 1 in both the Array and Table LLVM
// structs (Table inherits Array), so one body covers both. Returns i1 directly (no truncation).
def intrinsic_builtin_empty(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    assume argType = expr.arguments[0]._type
    if (argType.isGoodArrayType || argType.isGoodTableType) {
        var cont = LLVMBuildLoad2(ctx.builder, type_to_llvm_type(expr.arguments[0]._type), arguments[0], "cont")
        var size_i64 = LLVMBuildExtractValue(ctx.builder, cont, uint(JIT_ARRAY.SIZE), "cont.size")
        return LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, size_i64, LLVMConstInt(ctx.types.t_int64, 0ul, 0), "cont.empty")
    } else {
        return null
    }
}

def intrinsic_is_standalone_exe(var ctx : JitCtx; _expr : ExprCallFunc?; _arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    return LLVMConstInt(ctx.types.t_int1, g_jit_exe_mode ? 1ul : 0ul, 0)
}

def intrinsic_jit_converts_halves(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                                  _expr : ExprCallFunc?;
                                  _arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMConstInt(ctx.types.t_int1, target_has_half_converts(ctx.target) ? 1ul : 0ul, 0)

// Inlined hash(string) -> uint64, reproducing hash_blockz64 (anyhash.h) bit-for-bit:
// FNV-1a over a zero-terminated 16-bit word stream; null -> FNV basis; final clamp
// h<=1 -> prime. is_safe_hash() picks the round body to match the host runtime exactly:
// the fast path does one unaligned 2-byte load per round (over-reading 1 byte past the
// null, as DAS_SAFE_HASH==0 does), the safe path loads byte-by-byte (no over-read, for
// ASAN/DAS_SAFE_HASH==1). Both compute the same value. Shared by the $::hash intrinsic
// and the string-keyed table lookup lowering; for a constant key the optimizer folds the
// whole loop to an immediate (item 4).
def public build_string_hash(var ctx : JitCtx; strPtr : LLVMOpaqueValue?) : LLVMOpaqueValue? =>
    is_safe_hash() ? build_string_hash_safe(ctx, strPtr) : build_string_hash_fast(ctx, strPtr)

def build_string_hash_fast(var ctx : JitCtx; strPtr : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let i8ptr = LLVMPointerType(ctx.types.t_int8, 0u)
    let i16ptr = LLVMPointerType(ctx.types.t_int16, 0u)
    var ptr = LLVMBuildPointerCast(ctx.builder, strPtr, i8ptr, "hash.str")
    var basis = LLVMConstInt(ctx.types.t_int64, 14695981039346656037ul, 0)
    var prime = LLVMConstInt(ctx.types.t_int64, 1099511628211ul, 0)
    var one64 = LLVMConstInt(ctx.types.t_int64, 1ul, 0)
    var c256 = LLVMConstInt(ctx.types.t_int64, 256ul, 0)
    var lowmask = LLVMConstInt(ctx.types.t_int64, 255ul, 0)
    var zero64 = LLVMConstInt(ctx.types.t_int64, 0ul, 0)

    var entry = LLVMGetInsertBlock(ctx.builder)
    var ffunc = LLVMGetBasicBlockParent(entry)
    var bb_loop = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.loop")
    var bb_body = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.body")
    var bb_cont = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.cont")
    var bb_merge = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.merge")

    // entry: null string -> basis, else enter loop
    var is_null = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, ptr, LLVMConstPointerNull(i8ptr), "hash.isnull")
    LLVMBuildCondBr(ctx.builder, is_null, bb_merge, bb_loop)

    // loop: v = *(uint16_t*)p (unaligned, zero-extended); if (v & 0xff)==0 break with h
    LLVMPositionBuilderAtEnd(ctx.builder, bb_loop)
    var h_phi = LLVMBuildPhi(ctx.builder, ctx.types.t_int64, "hash.h")
    var p_phi = LLVMBuildPhi(ctx.builder, i8ptr, "hash.p")
    var p16 = LLVMBuildPointerCast(ctx.builder, p_phi, i16ptr, "hash.p16")
    var v16 = LLVMBuildLoad2(ctx.builder, ctx.types.t_int16, p16, "hash.v16")
    LLVMSetAlignment(v16, 1u)
    var v = LLVMBuildZExt(ctx.builder, v16, ctx.types.t_int64, "hash.v")
    var lo = LLVMBuildAnd(ctx.builder, v, lowmask, "hash.lo")
    var lo_is_zero = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, lo, zero64, "hash.lo0")
    LLVMBuildCondBr(ctx.builder, lo_is_zero, bb_merge, bb_body)

    // body: h = (h ^ v) * prime; if v < 0x100 (high byte 0) break with hmul
    LLVMPositionBuilderAtEnd(ctx.builder, bb_body)
    var hx = LLVMBuildXor(ctx.builder, h_phi, v, "hash.hx")
    var hmul = LLVMBuildMul(ctx.builder, hx, prime, "hash.hmul")
    var v_lt_256 = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntULT, v, c256, "hash.vlt")
    LLVMBuildCondBr(ctx.builder, v_lt_256, bb_merge, bb_cont)

    // cont: advance two bytes, loop
    LLVMPositionBuilderAtEnd(ctx.builder, bb_cont)
    var idx2 = LLVMConstInt(ctx.types.t_int64, 2ul, 0)
    var p2 = LLVMBuildGEP2(ctx.builder, ctx.types.t_int8, p_phi, idx2, "hash.p2")
    LLVMBuildBr(ctx.builder, bb_loop)

    LLVMAddIncoming(h_phi, fixed_array(basis, hmul), fixed_array(entry, bb_cont))
    LLVMAddIncoming(p_phi, fixed_array(ptr, p2), fixed_array(entry, bb_cont))

    // merge: pick the hash at whichever exit fired, then clamp h<=1 -> prime
    LLVMPositionBuilderAtEnd(ctx.builder, bb_merge)
    var hres = LLVMBuildPhi(ctx.builder, ctx.types.t_int64, "hash.res")
    LLVMAddIncoming(hres, fixed_array(basis, h_phi, hmul), fixed_array(entry, bb_loop, bb_body))
    var clamp = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntULE, hres, one64, "hash.clamp")
    return LLVMBuildSelect(ctx.builder, clamp, prime, hres, "hash")
}

def build_string_hash_safe(var ctx : JitCtx; strPtr : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let i8ptr = LLVMPointerType(ctx.types.t_int8, 0u)
    var ptr = LLVMBuildPointerCast(ctx.builder, strPtr, i8ptr, "hash.str")
    var basis = LLVMConstInt(ctx.types.t_int64, 14695981039346656037ul, 0)
    var prime = LLVMConstInt(ctx.types.t_int64, 1099511628211ul, 0)
    var one64 = LLVMConstInt(ctx.types.t_int64, 1ul, 0)
    var zero8 = LLVMConstInt(ctx.types.t_int8, 0ul, 0)

    var entry = LLVMGetInsertBlock(ctx.builder)
    var ffunc = LLVMGetBasicBlockParent(entry)
    var bb_loop = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.loop")
    var bb_body = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.body")
    var bb_cont = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.cont")
    var bb_merge = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "hash.merge")

    // entry: null string -> basis, else enter loop
    var is_null = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, ptr, LLVMConstPointerNull(i8ptr), "hash.isnull")
    LLVMBuildCondBr(ctx.builder, is_null, bb_merge, bb_loop)

    // loop: a = p[0]; if a==0 break with h (never reads past the null)
    LLVMPositionBuilderAtEnd(ctx.builder, bb_loop)
    var h_phi = LLVMBuildPhi(ctx.builder, ctx.types.t_int64, "hash.h")
    var p_phi = LLVMBuildPhi(ctx.builder, i8ptr, "hash.p")
    var a = LLVMBuildLoad2(ctx.builder, ctx.types.t_int8, p_phi, "hash.a")
    var a_is_zero = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, a, zero8, "hash.a0")
    LLVMBuildCondBr(ctx.builder, a_is_zero, bb_merge, bb_body)

    // body: b = p[1]; v = a | (b<<8); h = (h ^ v) * prime; if b==0 break with hmul
    LLVMPositionBuilderAtEnd(ctx.builder, bb_body)
    var a64 = LLVMBuildZExt(ctx.builder, a, ctx.types.t_int64, "hash.a64")
    var idx1 = LLVMConstInt(ctx.types.t_int64, 1ul, 0)
    var p1 = LLVMBuildGEP2(ctx.builder, ctx.types.t_int8, p_phi, idx1, "hash.p1")
    var bbyte = LLVMBuildLoad2(ctx.builder, ctx.types.t_int8, p1, "hash.b")
    var b64 = LLVMBuildZExt(ctx.builder, bbyte, ctx.types.t_int64, "hash.b64")
    var sh8 = LLVMConstInt(ctx.types.t_int64, 8ul, 0)
    var bsh = LLVMBuildShl(ctx.builder, b64, sh8, "hash.bsh")
    var v = LLVMBuildOr(ctx.builder, a64, bsh, "hash.v")
    var hx = LLVMBuildXor(ctx.builder, h_phi, v, "hash.hx")
    var hmul = LLVMBuildMul(ctx.builder, hx, prime, "hash.hmul")
    var b_is_zero = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, bbyte, zero8, "hash.b0")
    LLVMBuildCondBr(ctx.builder, b_is_zero, bb_merge, bb_cont)

    // cont: advance two bytes, loop
    LLVMPositionBuilderAtEnd(ctx.builder, bb_cont)
    var idx2 = LLVMConstInt(ctx.types.t_int64, 2ul, 0)
    var p2 = LLVMBuildGEP2(ctx.builder, ctx.types.t_int8, p_phi, idx2, "hash.p2")
    LLVMBuildBr(ctx.builder, bb_loop)

    LLVMAddIncoming(h_phi, fixed_array(basis, hmul), fixed_array(entry, bb_cont))
    LLVMAddIncoming(p_phi, fixed_array(ptr, p2), fixed_array(entry, bb_cont))

    // merge: pick the hash at whichever exit fired, then clamp h<=1 -> prime
    LLVMPositionBuilderAtEnd(ctx.builder, bb_merge)
    var hres = LLVMBuildPhi(ctx.builder, ctx.types.t_int64, "hash.res")
    LLVMAddIncoming(hres, fixed_array(basis, h_phi, hmul), fixed_array(entry, bb_loop, bb_body))
    var clamp = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntULE, hres, one64, "hash.clamp")
    return LLVMBuildSelect(ctx.builder, clamp, prime, hres, "hash")
}

let private WY_P0 = 0xa0761d6478bd642ful
let private WY_P1 = 0xe7037ed1a0b428dbul
let private WY_SEED = 0x1234567890abcdeful

//! the seed the runtime's hash of a number starts its last round from
let private WY_LAST_ROUND_SEED = WY_SEED ^ folded_product(WY_SEED ^ WY_P0, WY_P1)

def private folded_product(a, b : uint64) : uint64 {
    let halves = mul128(a, b)
    return halves.x ^ halves.y
}

//! the low and the high half of the 128-bit product of two 64-bit
//! numbers
def private wide_product(a, b : Ir) : tuple<Ir; Ir> {
    let both = zext(a, g_prim_t.t_int128) * zext(b, g_prim_t.t_int128)
    let high = both >> const_int(g_prim_t.t_int128, 64)
    return (trunc(both, g_prim_t.t_int64), trunc(high, g_prim_t.t_int64))
}

//! the runtime's hash of the 64-bit `value` with one multiplication,
//! `hash_uint64`, which its tables use; never 0 or 1
def public table_hash(value : Ir) : Ir {
    let (low, high) = wide_product(value, ir(WY_SEED))
    return never_0_or_1(low ^ high)
}

//! a hash as the runtime answers it, which keeps 0 and 1 for itself
def private never_0_or_1(h : Ir) : Ir => select(below(h, ir(2ul)), ir(JIT_FNV_PRIME), h)

//! the bytes the runtime's `hash` of a value of type `t` reads, none
//! for a type it does not hash as one number
def private hashed_bytes(t : Type) : int {
    return 1 if (t == Type.tInt8 || t == Type.tUInt8)
    return 2 if (t == Type.tInt16 || t == Type.tUInt16)
    return 4 if (t == Type.tInt || t == Type.tUInt || t == Type.tFloat)
    return 8 if (t == Type.tInt64 || t == Type.tUInt64 || t == Type.tDouble || t == Type.tPointer)
    return 0
}

//! true for a `hash` of a string, a number or an address. Told by the
//! overload's parameter, not the argument: a pointer the caller may
//! write through goes to the overload that hashes what it points at
def private hashes_in_place(expr : ExprCallFunc?) : bool {
    let taken = expr.func.arguments[0]._type.baseType
    return taken == Type.tString || hashed_bytes(taken) != 0
}

//! the bits of a value of type `t`, zero-extended to 64; an address
//! of a 32-bit target is a signed number there, as in the runtime
def public bits64(ctx : JitCtx; value : Ir; t : Type) : Ir {
    if (t == Type.tPointer) {
        return (target_wasm(ctx.target)
            ? sext(ptrtoint(value, ctx.types.t_int32), ctx.types.t_int64)
            : ptrtoint(value, ctx.types.t_int64))
    }
    return bits_as(value, ctx.types.t_int64) if (t == Type.tDouble)
    return zext64(as_bits(value)) if (t == Type.tFloat)
    return hashed_bytes(t) == 8 ? value : zext64(value)
}

//! wyhash of the `len` low bytes of `x`, the rest of it zero, with
//! the runtime's seed
def private number_hash(x : Ir; len : int) : Ir {
    var a = x
    var b = ir(0ul)
    if (len == 1) {
        a = x * ir(0x10101ul)
    } elif (len == 2) {
        a = ((x & ir(255ul)) << ir(16ul)) | ((x >> ir(8ul)) * ir(0x101ul))
    } elif (len == 4) {
        a = x | (x << ir(32ul))
        b = a
    } else {
        a = (x << ir(32ul)) | (x >> ir(32ul))
        b = x
    }
    let (low, high) = wide_product(a ^ ir(WY_P1), b ^ ir(WY_LAST_ROUND_SEED))
    let (last_low, last_high) = wide_product(low ^ ir(WY_P0 ^ uint64(len)), high ^ ir(WY_P1))
    return never_0_or_1(last_low ^ last_high)
}

def intrinsic_builtin_hash(var ctx : JitCtx; expr : ExprCallFunc?;
                           arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let taken = expr.func.arguments[0]._type.baseType
    return build_string_hash(ctx, arguments[0]) if (taken == Type.tString)
    var hash : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        hash = number_hash(bits64(ctx, ir(arguments[0]), taken), hashed_bytes(taken)).v
    }
    return hash
}

def intrinsic_builtin_int(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    let intType = base_type_to_llvm_type(expr._type.baseType)
    if (empty(arguments)) return LLVMConstInt(intType, 0ul, 0)
    assume argType = expr.arguments[0]._type
    if (argType.baseType == expr._type.baseType) {
        return arguments[0] // ctor of the same type is the same value, i.e int(a:int) is a
    } elif (argType.baseType == Type.tFloat || argType.baseType == Type.tDouble) {
        if (expr._type.isSignedInteger) {
            return LLVMBuildFPToSI(ctx.builder, arguments[0], intType, string(expr.name))
        } else {
            return LLVMBuildFPToUI(ctx.builder, arguments[0], intType, string(expr.name))
        }
    } elif (argType.isInteger || argType.isEnum) {
        return LLVMBuildTruncOrBitCast(ctx.builder, arguments[0], intType, string(expr.name)) if (argType.sizeOf >= expr._type.sizeOf)
        // For enums, the sign of the underlying type drives sign vs zero extension —
        // uint8/uint16/uint64-backed enums must zero-extend (200u8 → 0xc8u, not 0xffffffc8u).
        var widenSigned = argType.isSignedInteger
        if (argType.isEnum) {
            let ebt = argType.enumType.baseType
            widenSigned = ebt == Type.tInt8 || ebt == Type.tInt16 || ebt == Type.tInt || ebt == Type.tInt64
        }
        if (widenSigned) {
            return LLVMBuildSExtOrBitCast(ctx.builder, arguments[0], intType, string(expr.name))
        } else {
            return LLVMBuildZExtOrBitCast(ctx.builder, arguments[0], intType, string(expr.name))
        }
    } else {
        return null
    }
}

def any2int(var ctx : JitCtx; val : LLVMOpaqueValue?; argType : Type; _outType : LLVMOpaqueType?; inbytes, outbytes : int; outSigned : bool) : LLVMOpaqueValue? {   // nolint:LINT014 — private helper called from intrinsics that share the table signature
    var outType = _outType != null ? _outType : ctx.types.t_int32
    if (argType == Type.tFloat || argType == Type.tDouble) {
        if (outSigned) {
            return LLVMBuildFPToSI(ctx.builder, val, outType, "")
        } else {
            return LLVMBuildFPToUI(ctx.builder, val, outType, "")
        }
    } else {
        return val if (inbytes == outbytes)
        let baseSInt = argType == Type.tInt8 || argType == Type.tInt16 || argType == Type.tInt || argType == Type.tInt64
        let baseUInt = argType == Type.tUInt8 || argType == Type.tUInt16 || argType == Type.tUInt || argType == Type.tUInt64
        if (baseSInt || baseUInt) {
            if (inbytes >= outbytes) {
                return LLVMBuildTruncOrBitCast(ctx.builder, val, outType, "")
            } elif (baseSInt) {
                return LLVMBuildSExtOrBitCast(ctx.builder, val, outType, "")
            } else {
                return LLVMBuildZExtOrBitCast(ctx.builder, val, outType, "")
            }
        } else {
            panic("unsupported any2int base type {argType}")
        }
    }
}

//! the float or double `v` cut toward zero to a 32-bit integer. The
//! cast of the IR has no answer for a number past the range and makes
//! garbage of a constant one, so it is the instruction of the target
def private cut_number(ctx : JitCtx; v : Ir; from : Type; signed : bool) : Ir {
    return to_int_sat(v, ctx.types.t_int32, signed) if (!target_x64(ctx.target))
    let single = from == Type.tFloat
    let name = single ? "llvm.x86.sse.cvttss2si" : "llvm.x86.sse2.cvttsd2si"
    let zero = const_null(LLVMVectorType(single ? ctx.types.t_float : ctx.types.t_double,
        single ? 4u : 2u))
    let low = with_element(zero, v, ir(0u))
    return (signed ? intrinsic(name, null, [low])
        : trunc(intrinsic("{name}64", null, [low]), ctx.types.t_int32))
}

//! `cut_number` to ints of the `n` lanes of `floats` on x86-64, by as
//! many instructions as the target's width takes
def private cut_lanes(ctx : JitCtx; floats : Ir; n : int) : Ir {
    let name = x64_width_name(ctx.target, n * 4, "llvm.x86.sse2.cvttps2dq",
        "llvm.x86.avx.cvtt.ps2dq.256", "llvm.x86.avx512.mask.cvttps2dq.512")
    if (empty(name)) {
        let half = n / 2
        let low_lanes <- [for (i in range(half)); i]
        let high_lanes <- [for (i in range(half)); half + i]
        let all_lanes <- [for (i in range(n)); i]
        let low = shuffle(floats, floats, low_lanes)
        let high = shuffle(floats, floats, high_lanes)
        return shuffle(cut_lanes(ctx, low, half), cut_lanes(ctx, high, half), all_lanes)
    }
    return intrinsic(name, null, [floats]) if (n < 16)
    let zero = const_null(LLVMVectorType(ctx.types.t_int32, uint(n)))
    return intrinsic(name, null, [floats, zero, const_int(ctx.types.t_int16, -1), ir(4u)])
}

//! the lanes of a wide vector of type `to` made of `value`, a float
//! or a double for every lane or a float vector of as many
[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def private build_wide_ints(ctx : JitCtx; from, to : TypeDeclPtr;
                            value : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let signed = to.vectorBaseType == Type.tInt
    let n = to.vectorDim
    var ints : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let v = ir(value)
        if (!from.isVectorType) {
            let lane = cut_number(ctx, v, from.baseType, signed)
            ints = build_broadcast_vector(ctx.builder, to, lane.v)
        } elif (!target_x64(ctx.target)) {
            ints = to_int_sat(v, type_to_llvm_type(to), signed).v
        } elif (signed) {
            ints = cut_lanes(ctx, v, n).v
        } else {
            let limit = const_real(ctx.types.t_float, 2147483648.0lf)
            let limits = ir(build_broadcast_vector(ctx.builder, from, limit.v))
            let top = ir(build_broadcast_vector(ctx.builder, to, ctx.types.ConstU32(0x80000000u)))
            let large = fcmp(v, limits, LLVMRealPredicate.LLVMRealOGE)
            let taken_off = select(large, limits, const_null(type_to_llvm_type(from)))
            let put_back = select(large, top, const_null(type_to_llvm_type(to)))
            ints = (cut_lanes(ctx, fsub(v, taken_off), n) ^ put_back).v
        }
    }
    return ints
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def intrinsic_builtin_int_vec(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume resType = expr._type
    assume argType = expr.arguments[0]._type
    if (empty(arguments)) return build_broadcast_vector(ctx.builder, resType, ctx.types.ConstI32(0))
    let outSigned = resType.vectorBaseType == Type.tInt
    let given = argType.isVectorType ? argType.vectorBaseType : argType.baseType
    return build_wide_ints(ctx, argType, resType, arguments[0]) if (resType.isWideVectorType
        && length(arguments) == 1 && (given == Type.tFloat || given == Type.tDouble))
    // this works around the bug of fp2ui not working correctly for vectors on some values
    let isFloatToUintVec = argType.isVectorType && (argType.vectorBaseType == Type.tFloat) && !outSigned
    if (length(arguments) == 1 && !isFloatToUintVec) {
        if (argType.isVectorType) {
            // source element size decides widen-vs-trunc inside any2int (the lattice widen converts)
            assume srcBt = argType.vectorBaseType
            var srcElemBytes = 4
            if (srcBt == Type.tInt16 || srcBt == Type.tUInt16) {
                srcElemBytes = 2
            } elif (srcBt == Type.tInt8 || srcBt == Type.tUInt8) {
                srcElemBytes = 1
            }
            return any2int(ctx, arguments[0], argType.vectorBaseType, type_to_llvm_type(expr._type), srcElemBytes, 4, outSigned)
        } else {
            var val = any2int(ctx, arguments[0], argType.baseType, null, argType.sizeOf, 4, outSigned)
            return build_broadcast_vector(ctx.builder, resType, val)
        }
    }
    var vres = LLVMGetUndef(LLVMVectorType(ctx.types.t_int32, uint(expr._type.vectorDim)))
    var elemIndex = 0
    for (earg, arg in expr.arguments, arguments) {
        if (earg._type.isVectorType) {
            for (ei in range(earg._type.vectorDim)) {
                var eval = LLVMBuildExtractElement(ctx.builder, arg, ctx.types.ConstI32(ei), "")
                var val = any2int(ctx, eval, earg._type.vectorBaseType, null, 4, 4, outSigned)
                vres = LLVMBuildInsertElement(ctx.builder, vres, val,
                    ctx.types.ConstI32(elemIndex++), "")
            }
        } else {
            var val = any2int(ctx, arg, earg._type.baseType, null, earg._type.sizeOf, 4, outSigned)
            vres = LLVMBuildInsertElement(ctx.builder, vres, val, ctx.types.ConstI32(elemIndex++),
                "")
        }
    }
    if (elemIndex != resType.vectorDim) {
        failed_E(expr, "vector ctor {expr.name}({describe(expr._type)}) has {elemIndex} elements, but {resType.vectorDim} are expected")
    }
    return vres
}

def any2float(var ctx : JitCtx; val : LLVMOpaqueValue?; argType : Type; _outType : LLVMOpaqueType? = null) {
    let outType = _outType != null ? _outType : ctx.types.t_float
    return val                                              if (argType == Type.tFloat)
    return build_fp_convert(ctx.target, ctx.builder, val, outType, "") if (argType == Type.tFloat16)
    return LLVMBuildFPTrunc(ctx.builder, val, outType, "") if (argType == Type.tDouble)
    return LLVMBuildSIToFP(ctx.builder, val, outType, "") if (argType == Type.tInt8 || argType == Type.tInt16 || argType == Type.tInt || argType == Type.tInt64)
    return LLVMBuildUIToFP(ctx.builder, val, outType, "") if (argType == Type.tUInt8 || argType == Type.tUInt16 || argType == Type.tUInt || argType == Type.tUInt64)
    panic("unsupported any2float base type {argType}")
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def intrinsic_builtin_float_vec(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume resType = expr._type
    if (empty(arguments)) return build_broadcast_vector(ctx.builder, resType, LLVMConstReal(ctx.types.t_float, 0.0lf))
    if (length(arguments) == 1) {
        if (expr.arguments[0]._type.isVectorType) {
            let outType = type_to_llvm_type(expr._type)
            return any2float(ctx, arguments[0], expr.arguments[0]._type.vectorBaseType, outType)
        } else {
            var val = any2float(ctx, arguments[0], expr.arguments[0]._type.baseType)
            return build_broadcast_vector(ctx.builder, resType, val)
        }
    }
    var vres = LLVMGetUndef(LLVMVectorType(ctx.types.t_float, uint(expr._type.vectorDim)))
    var elemIndex = 0
    for (earg, arg in expr.arguments, arguments) {
        if (earg._type.isVectorType) {
            for (ei in range(earg._type.vectorDim)) {
                var eval = LLVMBuildExtractElement(ctx.builder, arg, ctx.types.ConstI32(ei), "")
                var val = any2float(ctx, eval, earg._type.vectorBaseType)
                vres = LLVMBuildInsertElement(ctx.builder, vres, val,
                    ctx.types.ConstI32(elemIndex++), "")
            }
        } else {
            var val = any2float(ctx, arg, earg._type.baseType)
            vres = LLVMBuildInsertElement(ctx.builder, vres, val, ctx.types.ConstI32(elemIndex++),
                "")
        }
    }
    if (elemIndex != resType.vectorDim) {
        failed_E(expr, "vector ctor {expr.name}({describe(expr._type)}) has {elemIndex} elements, but {resType.vectorDim} are expected")
    }
    return vres
}

def intrinsic_builtin_float(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let floatType = base_type_to_llvm_type(expr._type.baseType)
    if (empty(arguments)) return LLVMConstReal(floatType, 0.0lf)
    assume argType = expr.arguments[0]._type
    if (argType.baseType == expr._type.baseType) {
        return arguments[0]
    } elif (argType.isSignedInteger) {
        return LLVMBuildSIToFP(ctx.builder, arguments[0], floatType, string(expr.name))
    } elif (argType.isUnsignedInteger) {
        return LLVMBuildUIToFP(ctx.builder, arguments[0], floatType, string(expr.name))
    } elif (argType.isFloatOrDouble) {
        if (argType.sizeOf > expr._type.sizeOf) {
            return LLVMBuildFPTrunc(ctx.builder, arguments[0], floatType, string(expr.name))
        } else {
            return LLVMBuildFPExt(ctx.builder, arguments[0], floatType, string(expr.name))
        }
    } elif (argType.baseType == Type.tFloat16) {
        return build_fp_convert(ctx.target, ctx.builder, arguments[0], floatType, string(expr.name))
    } else {
        return null
    }
}

// ===== 16/8-bit lattice ctors / converts =====

def lattice_scalar_to_elem(var ctx : JitCtx; val : LLVMOpaqueValue?; srcBt : Type; dstBt : Type) : LLVMOpaqueValue? {
    // one ctor/splat scalar argument -> one lattice lane, matching SVecConv semantics
    if (dstBt == Type.tFloat16) {
        // SVecConv<float16_t> is float16_t(float(v)) — always promote through float32
        if (srcBt == Type.tFloat16) {
            return val
        }
        var f = val
        if (srcBt == Type.tDouble) {
            f = LLVMBuildFPTrunc(ctx.builder, val, ctx.types.t_float, "")
        } elif (srcBt == Type.tInt) {
            f = LLVMBuildSIToFP(ctx.builder, val, ctx.types.t_float, "")
        } elif (srcBt == Type.tUInt) {
            f = LLVMBuildUIToFP(ctx.builder, val, ctx.types.t_float, "")
        }
        return build_fp_convert(ctx.target, ctx.builder, f, ctx.types.t_half, "")
    }
    let dstT = base_type_to_llvm_type(dstBt)
    if (srcBt == Type.tFloat || srcBt == Type.tDouble) {
        let dstSigned = dstBt == Type.tInt16 || dstBt == Type.tInt8
        if (dstSigned) {
            return LLVMBuildFPToSI(ctx.builder, val, dstT, "")
        }
        return LLVMBuildFPToUI(ctx.builder, val, dstT, "")
    }
    return LLVMBuildTruncOrBitCast(ctx.builder, val, dstT, "")      // int/uint -> C truncation
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#wide-intrinsic-rows")]
def intrinsic_builtin_lattice_vec(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume resType = expr._type
    let dstVecT = type_to_llvm_type(resType)
    if (empty(arguments)) {
        return LLVMConstNull(dstVecT)       // zero ctor (also the default<T> lowering)
    }
    assume argType = expr.arguments[0]._type
    let dstBt = resType.vectorBaseType
    if (length(arguments) == 1) {
        if (argType.baseType == resType.baseType) {
            return arguments[0]             // pass-through ctor
        }
        if (argType.isVectorType) {
            // lane-matched converts (the das_sv_cvt externs share the ctor name)
            assume srcBt = argType.vectorBaseType
            if (dstBt == Type.tFloat16 && srcBt == Type.tFloat) {
                return build_fp_convert(ctx.target, ctx.builder, arguments[0], dstVecT,
                                        string(expr.name))
            }
            if ((srcBt == Type.tInt || srcBt == Type.tUInt) ||
                    (srcBt == Type.tInt16 && dstBt == Type.tInt8) ||
                    (srcBt == Type.tUInt16 && dstBt == Type.tUInt8)) {
                return LLVMBuildTrunc(ctx.builder, arguments[0], dstVecT, string(expr.name))    // C-truncating narrow
            }
            if (srcBt == Type.tInt8 && dstBt == Type.tInt16) {
                return LLVMBuildSExt(ctx.builder, arguments[0], dstVecT, string(expr.name))     // byte -> short widen
            }
            if (srcBt == Type.tUInt8 && dstBt == Type.tUInt16) {
                return LLVMBuildZExt(ctx.builder, arguments[0], dstVecT, string(expr.name))     // ubyte -> ushort widen
            }
            let bytes = srcBt == Type.tInt8 || srcBt == Type.tUInt8
            let same_width = (bytes ? (dstBt == Type.tInt8 || dstBt == Type.tUInt8)
                : (dstBt == Type.tInt16 || dstBt == Type.tUInt16))
            if (same_width) {
                return arguments[0]
            }
            failed_E(expr, "unsupported lattice convert {expr.name}({describe(argType)})")
            return null
        }
        let lane = lattice_scalar_to_elem(ctx, arguments[0], argType.baseType, dstBt)
        return build_broadcast_vector(ctx.builder, resType, lane)   // scalar splat
    }
    if (resType.baseType == Type.tHalf8 && length(arguments) == 2 && argType.baseType == Type.tFloat4) {
        // half8(float4 lo, float4 hi) pack
        let half4T = LLVMVectorType(ctx.types.t_half, 4u)
        var lo = build_fp_convert(ctx.target, ctx.builder, arguments[0], half4T, "half8_pack_lo")
        var hi = build_fp_convert(ctx.target, ctx.builder, arguments[1], half4T, "half8_pack_hi")
        return LLVMBuildShuffleVector(ctx.builder, ctx.types, lo, hi, [0, 1, 2, 3, 4, 5, 6, 7], "half8_pack")
    }
    if (length(arguments) == 2 && argType.isVectorType) {
        let mask <- [for (i in range(resType.vectorDim)); i]
        return LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[1], mask,
            "join")
    }
    // per-lane ctor (registrations are scalar-args-only for the lattice families)
    var vres = LLVMGetUndef(dstVecT)
    var elemIndex = 0
    for (earg, arg in expr.arguments, arguments) {
        let lane = lattice_scalar_to_elem(ctx, arg, earg._type.baseType, dstBt)
        vres = LLVMBuildInsertElement(ctx.builder, vres, lane, ctx.types.ConstI32(elemIndex++), "")
    }
    if (elemIndex != resType.vectorDim) {
        failed_E(expr, "vector ctor {expr.name}({describe(expr._type)}) has {elemIndex} elements, but {resType.vectorDim} are expected")
    }
    return vres
}

def build_const_int_splat(elemT : LLVMOpaqueType?; lanes : int; value : int) : LLVMOpaqueValue? {
    var elems <- [for (_i in range(lanes)); LLVMConstInt(elemT, uint64(value), 1)]
    return LLVMConstVector(array_data_ptr(elems), uint(lanes))
}

def build_int_minmax_call(var ctx : JitCtx; iname : string; a, b : LLVMOpaqueValue?; vecT : LLVMOpaqueType?) : LLVMOpaqueValue? {
    var argTypes <- [vecT]
    let id = intrinsic_id(iname)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    var typ = LLVMFunctionType(vecT, fixed_array(vecT, vecT))
    var args <- [a, b]
    return LLVMBuildCall2(ctx.builder, typ, decl, args, "")
}

def intrinsic_builtin_lattice_sat(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    // saturating narrow: clamp to the target range, then trunc. The clamp+trunc shape is
    // what both backends pattern-match to native saturating narrows (aarch64 sqxtn/uqxtn,
    // x64 packs/packus) — no target-specific gate needed, semantics match das_sv_cvt_sat.
    assume resType = expr._type
    assume argType = expr.arguments[0]._type
    let dstBt = resType.vectorBaseType
    let srcVecT = type_to_llvm_type(argType)
    let srcElemT = base_type_to_llvm_type(argType.vectorBaseType)
    let lanes = resType.vectorDim
    var clamped = arguments[0]
    if (dstBt == Type.tInt16 || dstBt == Type.tInt8) {
        let lim = dstBt == Type.tInt16 ? 32767 : 127
        clamped = build_int_minmax_call(ctx, "llvm.smin", clamped, build_const_int_splat(srcElemT, lanes, lim), srcVecT)
        clamped = build_int_minmax_call(ctx, "llvm.smax", clamped, build_const_int_splat(srcElemT, lanes, -lim - 1), srcVecT)
    } else {
        let lim = dstBt == Type.tUInt16 ? 65535 : 255
        clamped = build_int_minmax_call(ctx, "llvm.umin", clamped, build_const_int_splat(srcElemT, lanes, lim), srcVecT)
    }
    return LLVMBuildTrunc(ctx.builder, clamped, type_to_llvm_type(resType), string(expr.name))
}

def intrinsic_builtin_float16(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    // scalar float16(float) — the only registered scalar fp16 ctor
    return build_fp_convert(ctx.target, ctx.builder, arguments[0], ctx.types.t_half,
                            string(expr.name))
}

def intrinsic_half8_lo_hi(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let base = expr.func.name == "half8_lo" ? 0 : 4
    let mask <- [for (i in range(4)); base + i]
    var quad = LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[0], mask, string(expr.name))
    return build_fp_convert(ctx.target, ctx.builder, quad,
                            LLVMVectorType(ctx.types.t_float, 4u), "")
}

def intrinsic_builtin_range(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var x, y : LLVMOpaqueValue?
    assume argType = expr.arguments[0]._type
    assume exprBaseType = expr._type.baseType
    let outSigned = exprBaseType == Type.tRange || exprBaseType == Type.tRange64
    let outBytes = (exprBaseType == Type.tRange64 || exprBaseType == Type.tURange64) ? 8 : 4
    let intType = (exprBaseType == Type.tRange64 || exprBaseType == Type.tURange64) ? ctx.types.t_int64 : ctx.types.t_int32
    if (expr.arguments |> length == 1) {
        if (argType.isVectorType) {
            return any2int(ctx, arguments[0], argType.vectorBaseType, type_to_llvm_type(expr._type), 4, outBytes, outSigned)
        } else {
            x = LLVMConstInt(intType, 0ul, 0)
            y = any2int(ctx, arguments[0], argType.baseType, intType, argType.sizeOf, outBytes, outSigned)
        }
    } else {
        x = any2int(ctx, arguments[0], argType.baseType, intType, argType.sizeOf, outBytes, outSigned)
        y = any2int(ctx, arguments[1], argType.baseType, intType, argType.sizeOf, outBytes, outSigned)
    }
    return LLVMBuildAnyInt2_xy(ctx.builder, ctx.types, type_to_llvm_type(expr._type), x, y, string(expr.name))
}

let private bit_op1_name <- {
    "clz" => "ctlz",
    "ctz" => "cttz",
    "popcnt" => "ctpop"
}

def build_op_name(op_name : string; opType : TypeDeclPtr) : string {
    if (opType.isInteger || (opType.isVectorType && (opType.vectorBaseType == Type.tInt || opType.vectorBaseType == Type.tUInt))) {
        if (opType.baseType == Type.tInt64 || opType.baseType == Type.tUInt64) {
            return "llvm.{op_name}.i64"
        } else {
            return "llvm.{op_name}.i32"
        }
    } elif (opType.isFloatOrDouble || (opType.isVectorType && opType.vectorBaseType == Type.tFloat)) {
        if (opType.baseType == Type.tDouble) {
            return "llvm.{op_name}.f64"
        } else {
            return "llvm.{op_name}.f32"
        }
    } else {
        failed("{op_name}({describe(opType)}) is not supported (yet?)")
    }
    return ""
}

def intrinsic_bit_nzp_op1(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var op_name : string
    bit_op1_name |> get(string(expr.func.name)) $(pname) {
        op_name = pname
    }
    if (op_name == "") {
        failed_E(expr, "intrinsic {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    let sqrt_name = build_op_name(op_name, opType)
    if (sqrt_name == "") {
        failed_E(expr, "intrinsic type for {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    var args <- [ arguments[0], LLVMConstInt(ctx.types.t_int1, 0ul, 0)]
    var argTypes <- [ type_to_llvm_abi_type(expr.arguments[0]._type)]
    let id = intrinsic_id(sqrt_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {sqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], fixed_array(argTypes[0], ctx.types.t_int1))
    return LLVMBuildCall2(ctx.builder, typ, decl, args, string(expr.name))
}

def intrinsic_bit_op1(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var op_name : string
    bit_op1_name |> get(string(expr.func.name)) $(pname) {
        op_name = pname
    }
    if (op_name == "") {
        failed_E(expr, "intrinsic {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    let sqrt_name = build_op_name(op_name, opType)
    if (sqrt_name == "") {
        failed_E(expr, "intrinsic type {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    var args <- [ arguments[0]]
    var argTypes <- [ type_to_llvm_abi_type(expr.arguments[0]._type)]
    let id = intrinsic_id(sqrt_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {sqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], argTypes)
    return LLVMBuildCall2(ctx.builder, typ, decl, args, string(expr.name))
}

let private op2_name <- {
    "min" => "minimum",
    "max" => "maximum",
    "pow" => "pow"
}

def intrinsic_op2(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var op_name : string
    op2_name |> get(string(expr.func.name)) $(pname) {
        op_name = pname
    }
    if (op_name == "") {
        failed_E(expr, "intrinsic {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    let sqrt_name = build_op_name(op_name, opType)
    if (sqrt_name == "") {
        failed_E(expr, "intrinsic type {expr.name}({describe(opType)}) is not supported (yet?)")
        return null
    }
    var args <- [ arguments[0], arguments[1]]
    var argTypes <- [ type_to_llvm_abi_type(expr.arguments[0]._type)]
    let id = intrinsic_id(sqrt_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {sqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], fixed_array(argTypes[0], argTypes[0]))
    return LLVMBuildCall2(ctx.builder, typ, decl, args, string(expr.name))
}

def build_math_minmax(g_builder : LLVMOpaqueBuilder?; math_op : string; expr : ExprCallFunc?; arg0, arg1 : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var op_name : string
    if (opType.isFloatOrDouble || (opType.isVectorType && opType.vectorBaseType == Type.tFloat)) {
        let pred = math_op == "min" ? LLVMRealPredicate.LLVMRealOLT : LLVMRealPredicate.LLVMRealOGT
        var cond = LLVMBuildFCmp(g_builder, pred, arg0, arg1, "")
        return LLVMBuildSelect(g_builder, cond, arg0, arg1, "{math_op}")
    } elif (opType.isInteger || (opType.isVectorType && (opType.vectorBaseType == Type.tInt || opType.vectorBaseType == Type.tUInt))) {
        op_name = math_op == "min" ? "min" : "max"
        if (opType.isSignedIntegerOrIntVec) {
            op_name = "s{op_name}"
        } else {
            op_name = "u{op_name}"
        }
    } else {
        failed_E(expr, "{math_op} {describe(expr._type)} is not supported (yet?)")
        return null
    }
    let sqrt_name = build_op_name(op_name, opType)
    var args <- [ arg0, arg1]
    var argTypes <- [ type_to_llvm_abi_type(expr.arguments[0]._type)]
    let id = intrinsic_id(sqrt_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {sqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], fixed_array(argTypes[0], argTypes[0]))
    return LLVMBuildCall2(g_builder, typ, decl, args, math_op)
}

def intrinsic_math_minmax(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    build_math_minmax(ctx.builder, string(expr.func.name), expr, arguments[0], arguments[1])

def intrinsic_math_clamp(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var mini = build_math_minmax(ctx.builder, "max", expr, arguments[0], arguments[1])
    return build_math_minmax(ctx.builder, "min", expr, mini, arguments[2])
}

// intrinsics, math

def intrinsic_math_rcp(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        var one = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 1.0lf))
        return LLVMBuildFDiv(ctx.builder, one, arguments[0], "rcp")
    } elif (argType.baseType == Type.tDouble) {
        var one = LLVMConstReal(ctx.types.t_double, 1.0lf)
        return LLVMBuildFDiv(ctx.builder, one, arguments[0], "rcp")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_rsqrt(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        var one = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 1.0lf))
        var sq = intrinsic_math_any_float_op1("sqrt", ctx.builder, expr, arguments)
        return null if (sq == null)
        return LLVMBuildFDiv(ctx.builder, one, sq, "rsqrt")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_any_float_op1(math_op : string; g_builder : LLVMOpaqueBuilder?; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var sqrt_name = "llvm.{math_op}.f32"
    assume opType = expr.arguments[0]._type
    if (opType.isFloatOrDouble || (opType.isVectorType && opType.vectorBaseType == Type.tFloat)) {
        if (opType.baseType == Type.tDouble) {
            sqrt_name = "llvm.{math_op}.f64"
        }
    } else {
        failed_E(expr, "{math_op}({describe(opType)}) is not supported (yet?)")
        return null
    }
    var args <- [ arguments[0]]
    var argTypes <- [ type_to_llvm_abi_type(expr.arguments[0]._type)]
    let id = intrinsic_id(sqrt_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {sqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], argTypes) // type : a -> a
    return LLVMBuildCall2(g_builder, typ, decl, args, math_op)
}

//! `v` as a constant of `opType`, splat over a vector's lanes
def private vmath_fsplat(ctx : JitCtx; opType : TypeDeclPtr; v : double) : LLVMOpaqueValue? {
    if (opType.baseType == Type.tDouble) return LLVMConstReal(ctx.types.t_double, v)
    return build_broadcast_vector(ctx.builder, opType, LLVMConstReal(ctx.types.t_float, v))
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#wasm-lowerings")]
def private build_round(var ctx : JitCtx; expr : ExprCallFunc?;
                        arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    if (!target_wasm(ctx.target)) {
        return intrinsic_math_any_float_op1("round", ctx.builder, expr, arguments)
    }
    assume opType = expr.arguments[0]._type
    let whole = intrinsic_math_any_float_op1("trunc", ctx.builder, expr, arguments)
    return null if (whole == null)
    let x = arguments[0]
    let fracArgs <- [LLVMBuildFSub(ctx.builder, x, whole, "")]
    let dist = intrinsic_math_any_float_op1("fabs", ctx.builder, expr, fracArgs)
    let far = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOGE, dist,
        vmath_fsplat(ctx, opType, 0.5lf), "")
    let down = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOLT, x,
        vmath_fsplat(ctx, opType, 0.0lf), "")
    let step = LLVMBuildSelect(ctx.builder, down, vmath_fsplat(ctx, opType, -1.0lf),
        vmath_fsplat(ctx, opType, 1.0lf), "")
    return LLVMBuildSelect(ctx.builder, far, LLVMBuildFAdd(ctx.builder, whole, step, ""),
        whole, "round")
}

def intrinsic_math_float_op1(var ctx : JitCtx; expr : ExprCallFunc?;
                             arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    if (expr.func.name == "round") return build_round(ctx, expr, arguments)
    return intrinsic_math_any_float_op1(string(expr.func.name), ctx.builder, expr, arguments)
}

def intrinsic_math_float_op1_to_int(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var op_name = ""
    peek(expr.func.name) $(s) {
        op_name = slice(s, 0, -1)
    }
    var res = intrinsic_math_any_float_op1(op_name, ctx.builder, expr, arguments)
    return null if (res == null)
    return LLVMBuildFPToSI(ctx.builder, res, type_to_llvm_abi_type(expr._type), "")
}

def intrinsic_math_fract(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var fl = intrinsic_math_any_float_op1("floor", ctx.builder, expr, arguments)
    return null if (fl == null)
    return LLVMBuildFSub(ctx.builder, arguments[0], fl, "fract")
}

def intrinsic_math_lerp_op3(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var a = arguments[0]
    var b = arguments[1]
    var t = arguments[2]
    if (expr.arguments[0]._type.isVectorType && !expr.arguments[2]._type.isVectorType) {
        t = expand_scalar(ctx.builder, t, expr.arguments[0]._type)
    }
    var b_sub_a = LLVMBuildFSub(ctx.builder, b, a, "")
    var b_a_mul_t = LLVMBuildFMul(ctx.builder, b_sub_a, t, "")
    return LLVMBuildFAdd(ctx.builder, b_a_mul_t, a, "lerp")
}

def intrinsic_math_step(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        var zero = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 0.0lf))
        var one = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 1.0lf))
        // GLSL step(edge,x) = x<edge ? 0 : 1. fcmp OLT(x,edge) -> select(cmp, 0, 1).
        var cmp = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOLT, arguments[1], arguments[0], "")
        return LLVMBuildSelect(ctx.builder, cmp, zero, one, "step")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_smoothstep(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        var zero = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 0.0lf))
        var one = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 1.0lf))
        var two = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 2.0lf))
        var three = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 3.0lf))
        // t = clamp((x-e0)/(e1-e0), 0, 1)
        var x_minus_e0 = LLVMBuildFSub(ctx.builder, arguments[2], arguments[0], "")
        var e1_minus_e0 = LLVMBuildFSub(ctx.builder, arguments[1], arguments[0], "")
        var t_raw = LLVMBuildFDiv(ctx.builder, x_minus_e0, e1_minus_e0, "")
        var cmp_lo = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOGT, t_raw, zero, "")
        var t_lo = LLVMBuildSelect(ctx.builder, cmp_lo, t_raw, zero, "")
        var cmp_hi = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOLT, t_lo, one, "")
        var t = LLVMBuildSelect(ctx.builder, cmp_hi, t_lo, one, "")
        // t*t*(3 - 2*t)
        var two_t = LLVMBuildFMul(ctx.builder, two, t, "")
        var three_minus_two_t = LLVMBuildFSub(ctx.builder, three, two_t, "")
        var t_sq = LLVMBuildFMul(ctx.builder, t, t, "")
        return LLVMBuildFMul(ctx.builder, t_sq, three_minus_two_t, "smoothstep")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_radians(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        let k = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 3.14159265358979323846lf / 180.0lf))
        return LLVMBuildFMul(ctx.builder, arguments[0], k, "radians")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_degrees(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        let k = build_broadcast_vector(ctx.builder, argType, LLVMConstReal(ctx.types.t_float, 180.0lf / 3.14159265358979323846lf))
        return LLVMBuildFMul(ctx.builder, arguments[0], k, "degrees")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_fmod(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    assume argType = expr.arguments[0]._type
    if (argType.baseType == Type.tFloat || argType.baseType == Type.tDouble || (argType.isVectorType && argType.vectorBaseType == Type.tFloat)) {
        return LLVMBuildFRem(ctx.builder, arguments[0], arguments[1], "fmod")
    } else {
        failed_E(expr, "{expr.name}({describe(argType)}) is not supported (yet?)")
        return null
    }
}

def private vmath_fma(builder : LLVMOpaqueBuilder?; decl : LLVMOpaqueValue?; fty : LLVMOpaqueType?;
                      a, b, c : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    if (decl != null) {
        // @llvm.fmuladd: a*b+c
        return LLVMBuildCall2(builder, fty, decl, fixed_array(a, b, c), "")
    }
    return LLVMBuildFAdd(builder, LLVMBuildFMul(builder, a, b, ""), c, "")
}

def private vmath_isplat(ctx : JitCtx; dim : int; v : uint) : LLVMOpaqueValue? {
    var res = LLVMGetUndef(LLVMVectorType(ctx.types.t_int32, uint(dim)))
    let cv = ctx.types.ConstU32(v)
    for (d in range(dim)) {
        res = LLVMBuildInsertElement(ctx.builder, res, cv, ctx.types.ConstI32(d), "")
    }
    return res
}

// ===== the inline-polynomial rail =====
def private vmath_vector_float(opType : TypeDeclPtr) : bool =>
    opType.isVectorType && opType.vectorBaseType == Type.tFloat

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def private vmath_poly_gate(target : JitTarget; opType : TypeDeclPtr) : bool =>
    vmath_vector_float(opType) && cpu_class_arch(target.klass) != CpuClass.none

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def private vmath_exp_gate(target : JitTarget; opType : TypeDeclPtr) : bool =>
    (vmath_vector_float(opType)
        && (target_aarch64(target) || x64_tiers(target.features).avx512bw))

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def private vmath_hyper_gate(target : JitTarget; opType : TypeDeclPtr;
                             name : string) : bool {
    if (name == "cosh") return vmath_vector_float(opType) && target_aarch64(target)
    if (name == "sinh" && target_x64(target)) return false
    return vmath_poly_gate(target, opType)
}

def private vmath_fma_decl(opType : TypeDeclPtr; lt : LLVMOpaqueType?) : LLVMOpaqueValue? {
    let fid = intrinsic_id(build_op_name("fmuladd", opType))
    return fid != 0u ? LLVMGetIntrinsicDeclaration(g_mod, fid, fixed_array(lt)) : null
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion")]
def private vmath_poly_step(bld : LLVMOpaqueBuilder?; a, b, c : LLVMOpaqueValue?) : LLVMOpaqueValue? =>
    LLVMBuildFAdd(bld, LLVMBuildFMul(bld, a, b, ""), c, "")

def private vmath_call1(ctx : JitCtx; opType : TypeDeclPtr; op_name : string; x : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let lt = type_to_llvm_type(opType)
    let intrin_name = build_op_name(op_name, opType)
    let id = intrinsic_id(intrin_name)
    let decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, fixed_array(lt)) : null
    if (decl == null) {
        failed("missing intrinsic {intrin_name}")
        return null
    }
    let fty = LLVMFunctionType(lt, fixed_array(lt))
    return LLVMBuildCall2(ctx.builder, fty, decl, fixed_array(x), "")
}

// overloaded on result AND operand type: the declaration takes both, result first (llvm.fptosi.sat.v4i32.v4f32)
def private vmath_call1_2t(ctx : JitCtx; intrin_name : string; resTy, argTy : LLVMOpaqueType?; x : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let id = intrinsic_id(intrin_name)
    var declTypes <- [ resTy, argTy]
    let decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, declTypes) : null
    if (decl == null) {
        failed("missing intrinsic {intrin_name}")
        return null
    }
    let fty = LLVMFunctionType(resTy, fixed_array(argTy))
    return LLVMBuildCall2(ctx.builder, fty, decl, fixed_array(x), "")
}

// v_min / v_max as the rest of this file already spells them - fcmp + select, not @llvm.minnum:
// build_math_minmax lowers math::min the same way, so the NaN edge stays one behaviour per binary
def private vmath_fminmax(ctx : JitCtx; wantMin : bool; a, b : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let pred = wantMin ? LLVMRealPredicate.LLVMRealOLT : LLVMRealPredicate.LLVMRealOGT
    return LLVMBuildSelect(ctx.builder, LLVMBuildFCmp(ctx.builder, pred, a, b, ""), a, b, "")
}

// Vectorized expf emitted as inline IR — ggml_v_expf (ARM optimized-routines), max rel err ~2 ulp.
// The default lowering (@llvm.exp.vNf32) scalarizes to N libm expf calls on targets without a vector
// libm (Darwin-ARM, most others) — ~7x slower. The |n|>126 overflow/underflow path is a branchless
// select tree (correct inf/0), so this is a full-range drop-in: callers need no clamp. The always-
// computed guard costs ~2.4x of the throughput (~2.9x vs M1 scalar).
// A ggml-style fast-path branch over the |n|>126 mask would recover ~7x on the common case (unclaimed).
def private build_vector_expf(ctx : JitCtx; opType : TypeDeclPtr; x : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let dim = opType.vectorDim
    let lt = type_to_llvm_type(opType)
    let fty = LLVMFunctionType(lt, fixed_array(lt, lt, lt))
    let fma_decl = vmath_fma_decl(opType, lt)
    let R = vmath_fsplat(ctx, opType, 12582912.0lf); let LE = vmath_fsplat(ctx, opType, 1.4426950216293335lf)
    let NH = vmath_fsplat(ctx, opType, -0.693145751953125lf); let NL = vmath_fsplat(ctx, opType, -1.428606765330187e-06lf)
    let C0 = vmath_fsplat(ctx, opType, 0.9999994039535522lf); let C1 = vmath_fsplat(ctx, opType, 0.4999912679195404lf)
    let C2 = vmath_fsplat(ctx, opType, 0.16668395698070526lf); let C3 = vmath_fsplat(ctx, opType, 0.04189976677298546lf)
    let C4 = vmath_fsplat(ctx, opType, 0.008247390389442444lf)
    let z = vmath_fma(bld, fma_decl, fty, x, LE, R)                          // x*log2e + magic
    let n = LLVMBuildFSub(bld, z, R, "")                                     // round(x*log2e)
    let bred = vmath_fma(bld, fma_decl, fty, n, NL, vmath_fma(bld, fma_decl, fty, n, NH, x))  // x - n*ln2
    let u = LLVMBuildFMul(bld, bred, bred, "")
    let inner = vmath_fma(bld, fma_decl, fty, vmath_fma(bld, fma_decl, fty, C4, bred, C3), u,
        vmath_fma(bld, fma_decl, fty, C2, bred, C1))
    let poly = vmath_fma(bld, fma_decl, fty, inner, u, LLVMBuildFMul(bld, C0, bred, ""))
    let e = LLVMBuildShl(bld, LLVMBuildBitCast(bld, z, LLVMVectorType(ctx.types.t_int32, uint(dim)), ""),
        vmath_isplat(ctx, dim, 23u), "")                                   // exponent field of 2^n
    let k = LLVMBuildBitCast(bld, LLVMBuildAdd(bld, e, vmath_isplat(ctx, dim, 0x3f800000u), ""), lt,
        "")
    let fast = vmath_fma(bld, fma_decl, fty, poly, k, k)                     // k*(1+poly), normal range
    let nabs = vmath_call1(ctx, opType, "fabs", n)
    let c126 = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOGT, nabs, vmath_fsplat(ctx, opType, 126.0lf), "")
    let c192 = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOGT, nabs, vmath_fsplat(ctx, opType, 192.0lf), "")
    let nlez = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOLE, n, vmath_fsplat(ctx, opType, 0.0lf), "")
    let d = LLVMBuildSelect(bld, nlez, vmath_isplat(ctx, dim, 0x82000000u), vmath_isplat(ctx, dim,
        0u), "")
    let s1 = LLVMBuildBitCast(bld, LLVMBuildAdd(bld, d, vmath_isplat(ctx, dim, 0x7f000000u), ""),
        lt, "")
    let s2 = LLVMBuildBitCast(bld, LLVMBuildSub(bld, e, d, ""), lt, "")
    let mid = LLVMBuildFMul(bld, vmath_fma(bld, fma_decl, fty, s2, poly, s2), s1, "")  // |n|>126 underflow/overflow
    let big = LLVMBuildFMul(bld, s1, s1, "")                                 // |n|>192 saturates to inf/0
    return LLVMBuildSelect(bld, c192, big, LLVMBuildSelect(bld, c126, mid, fast, ""), "")
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-rail")]
def intrinsic_math_exp(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (vmath_exp_gate(ctx.target, opType)) {
        return build_vector_expf(ctx, opType, arguments[0])
    }
    if (vmath_poly_gate(ctx.target, opType)) {
        let log2e = vmath_fsplat(ctx, opType, 1.4426950408889634lf)
        return build_vector_exp2(ctx, opType, LLVMBuildFMul(ctx.builder, arguments[0], log2e, ""))
    }
    return intrinsic_math_any_float_op1("exp", ctx.builder, expr, arguments)
}

// Vectorized sinf/cosf emitted as inline IR — the same v_sincos the interpreter and AOT run
// (vecmath, include/vecmath/dag_vecMath_trig.h): quadrant q = round(x*2/pi), a two-constant
// Cody-Waite reduction where the target fuses (KC1 + KC2 sums to
// pi/2 within 1.8e-15, so the reduction still holds at |x| = 1e5)
// and an unfused three-constant one where it does not, a
// degree-3-in-x^2 minimax pair for sin and cos of the reduced
// argument, and a
// branchless quadrant select. Both polynomials are always evaluated — the select is per lane —
// so sin and cos cost the same.
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion")]
def private build_vector_sincos(ctx : JitCtx; opType : TypeDeclPtr; x : LLVMOpaqueValue?; wantCos : bool) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let dim = opType.vectorDim
    let lt = type_to_llvm_type(opType)
    let it = LLVMVectorType(ctx.types.t_int32, uint(dim))
    let fty = LLVMFunctionType(lt, fixed_array(lt, lt, lt))
    let fma_decl = vmath_fma_decl(opType, lt)
    let TWO_DIV_PI = vmath_fsplat(ctx, opType, 0.63661977lf)
    let KC1 = vmath_fsplat(ctx, opType, -1.57079625129lf); let KC2 = vmath_fsplat(ctx, opType, -7.54978995489e-8lf)
    let DP1 = vmath_fsplat(ctx, opType, -1.5703125lf)
    let DP2 = vmath_fsplat(ctx, opType, -4.837512969970703125e-4lf)
    let CC0 = vmath_fsplat(ctx, opType, -0.0013602249lf); let CC1 = vmath_fsplat(ctx, opType, 0.0416566950lf)
    let CC2 = vmath_fsplat(ctx, opType, -0.4999990225lf)
    let SC0 = vmath_fsplat(ctx, opType, -0.0001950727lf); let SC1 = vmath_fsplat(ctx, opType, 0.0083320758lf)
    let SC2 = vmath_fsplat(ctx, opType, -0.1666665247lf)
    let sgn = LLVMBuildAnd(bld, LLVMBuildBitCast(bld, x, it, ""), vmath_isplat(ctx, dim,
        0x80000000u), "")
    let half = LLVMBuildBitCast(bld, LLVMBuildOr(bld, sgn, vmath_isplat(ctx, dim, 0x3f000000u), ""),
        lt, "")
    let xl = LLVMBuildFAdd(bld, LLVMBuildFMul(bld, x, TWO_DIV_PI, ""), half, "")  // x*2/pi + copysign(0.5,x)
    let q = vmath_call1_2t(ctx, "llvm.fptosi.sat", it, lt, xl)                    // round(x*2/pi), the quadrant
    let qf = vmath_call1(ctx, opType, "trunc", xl)
    var xr = x                                                                    // x - q*pi/2
    if (target_aarch64(ctx.target) || ctx.target.features.fma) {
        xr = vmath_fma(bld, fma_decl, fty, qf, KC2, vmath_fma(bld, fma_decl, fty, qf, KC1, x))
    } else {
        for (k in [DP1, DP2, KC2]) {
            let p = LLVMBuildFMul(bld, qf, k, "")
            xr = LLVMBuildFAdd(bld, xr, p, "")
            LLVMSetFastMathFlags(p, 0x40u)   // afn: no stamp, no reassoc or contract
            LLVMSetFastMathFlags(xr, 0x40u)
        }
    }
    let x2 = LLVMBuildFMul(bld, xr, xr, "")
    let x3 = LLVMBuildFMul(bld, x2, xr, "")
    let ct = vmath_fma(bld, fma_decl, fty, vmath_fma(bld, fma_decl, fty, CC0, x2, CC1), x2, CC2)
    let st = vmath_fma(bld, fma_decl, fty, vmath_fma(bld, fma_decl, fty, SC0, x2, SC1), x2, SC2)
    let cx = vmath_fma(bld, fma_decl, fty, ct, x2, vmath_fsplat(ctx, opType, 1.0lf))
    let sx = vmath_fma(bld, fma_decl, fty, st, x3, xr)
    var off = LLVMBuildAnd(bld, q, vmath_isplat(ctx, dim, 3u), "")
    if (wantCos) {                                                                // cos(x) == sin(x + pi/2)
        off = LLVMBuildAdd(bld, off, vmath_isplat(ctx, dim, 1u), "")
    }
    let zero = vmath_isplat(ctx, dim, 0u)
    let even = LLVMBuildICmp(bld, LLVMIntPredicate.LLVMIntEQ,
        LLVMBuildAnd(bld, off, vmath_isplat(ctx, dim, 1u), ""), zero, "")
    let res = LLVMBuildSelect(bld, even, sx, cx, "")
    let pos = LLVMBuildICmp(bld, LLVMIntPredicate.LLVMIntEQ,
        LLVMBuildAnd(bld, off, vmath_isplat(ctx, dim, 2u),
            ""), zero, "")  // offsets 2,3 flip the sign
    return LLVMBuildSelect(bld, pos, res, LLVMBuildFNeg(bld, res, ""), "")
}

def intrinsic_math_sincos(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    let func_name = string(expr.func.name)
    if (vmath_poly_gate(ctx.target, opType)) {
        return build_vector_sincos(ctx, opType, arguments[0], func_name == "cos")
    }
    return intrinsic_math_any_float_op1(func_name, ctx.builder, expr, arguments)
}

// Vectorized tanf as inline IR - vecmath v_tan (dag_vecMath_trig.h), NOT sin/cos then divide:
// v_tan has its own reduction (octant q = trunc(|x|*4/pi) rounded up to even, a three-constant
// Cody-Waite split DP1/DP2/DP3) and its own degree-6-in-x^2 minimax, so dividing the sin/cos
// polynomials would give a different answer than the interpreter. Odd octants take -1/y; the
// |x| <= 1e-4 lane keeps the reduced argument, which is what tan(x) == x means here.
def private build_vector_tan(ctx : JitCtx; opType : TypeDeclPtr; ang : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let dim = opType.vectorDim
    let lt = type_to_llvm_type(opType)
    let it = LLVMVectorType(ctx.types.t_int32, uint(dim))
    let fty = LLVMFunctionType(lt, fixed_array(lt, lt, lt))
    let fma_decl = vmath_fma_decl(opType, lt)
    let sgn = LLVMBuildAnd(bld, LLVMBuildBitCast(bld, ang, it, ""), vmath_isplat(ctx, dim,
        0x80000000u), "")
    let ax = vmath_call1(ctx, opType, "fabs", ang)
    let big = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOGT, ax, vmath_fsplat(ctx, opType, 1.0e-4lf), "")
    let oct = vmath_call1_2t(ctx, "llvm.fptosi.sat", it, lt,
        LLVMBuildFMul(bld, ax, vmath_fsplat(ctx, opType, 1.27323954lf), ""))
    let q = LLVMBuildAnd(bld, LLVMBuildAdd(bld, oct, vmath_isplat(ctx, dim, 1u), ""),
        vmath_isplat(ctx, dim, 0xfffffffeu), "")  // round the octant up to even
    let qf = LLVMBuildSIToFP(bld, q, lt, "")
    let r1 = vmath_fma(bld, fma_decl, fty, qf, vmath_fsplat(ctx, opType, -0.78515625lf), ax)
    let r2 = vmath_fma(bld, fma_decl, fty, qf, vmath_fsplat(ctx, opType, -2.4187564849853515625e-4lf), r1)
    let xr = vmath_fma(bld, fma_decl, fty, qf, vmath_fsplat(ctx, opType, -3.77489497744594108e-8lf), r2)
    let x2 = LLVMBuildFMul(bld, xr, xr, "")
    var y = vmath_fma(bld, fma_decl, fty, x2, vmath_fsplat(ctx, opType, 9.38540185543e-3lf), vmath_fsplat(ctx, opType, 3.11992232697e-3lf))
    y = vmath_fma(bld, fma_decl, fty, y, x2, vmath_fsplat(ctx, opType, 2.44301354525e-2lf))
    y = vmath_fma(bld, fma_decl, fty, y, x2, vmath_fsplat(ctx, opType, 5.34112807005e-2lf))
    y = vmath_fma(bld, fma_decl, fty, y, x2, vmath_fsplat(ctx, opType, 1.33387994085e-1lf))
    y = vmath_fma(bld, fma_decl, fty, y, x2, vmath_fsplat(ctx, opType, 3.33331568548e-1lf))
    y = vmath_fma(bld, fma_decl, fty, LLVMBuildFMul(bld, y, x2, ""), xr, xr)
    let poly = LLVMBuildSelect(bld, big, y, xr, "")
    let even = LLVMBuildICmp(bld, LLVMIntPredicate.LLVMIntEQ,
        LLVMBuildAnd(bld, q, vmath_isplat(ctx, dim, 2u), ""), vmath_isplat(ctx, dim, 0u), "")
    let recip = LLVMBuildFDiv(bld, vmath_fsplat(ctx, opType, -1.0lf), poly, "")
    let res = LLVMBuildSelect(bld, even, poly, recip, "")
    return LLVMBuildBitCast(bld, LLVMBuildXor(bld, LLVMBuildBitCast(bld, res, it, ""), sgn, ""), lt, "")
}

def intrinsic_math_tan(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (vmath_poly_gate(ctx.target, opType)) {
        return build_vector_tan(ctx, opType, arguments[0])
    }
    var sin_a = intrinsic_math_any_float_op1("sin", ctx.builder, expr, arguments)
    var cos_a = intrinsic_math_any_float_op1("cos", ctx.builder, expr, arguments)
    return LLVMBuildFDiv(ctx.builder, sin_a, cos_a, "tan")
}

// Vectorized exp2f as inline IR - vecmath v_exp2 (dag_vecMath_common.h): clamp to the
// representable exponent window, split off the integer part with
// floor, build 2^i straight into the exponent field, and take a
// degree-5 minimax of 2^f on [0, 1). The final
// select is vecmath's, not an optimization: it forces exp2(integer) to be exact.
def private build_vector_exp2(ctx : JitCtx; opType : TypeDeclPtr; x0 : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let dim = opType.vectorDim
    let lt = type_to_llvm_type(opType)
    let it = LLVMVectorType(ctx.types.t_int32, uint(dim))
    let hi = vmath_fminmax(ctx, true, x0, vmath_fsplat(ctx, opType, 128.5lf))
    let x = vmath_fminmax(ctx, false, hi, vmath_fsplat(ctx, opType, -126.99999lf))
    let whole = vmath_call1(ctx, opType, "floor", x)
    let ipart = LLVMBuildFPToSI(bld, whole, it, "")
    let fpart = LLVMBuildFSub(bld, x, whole, "")
    let expipart = LLVMBuildBitCast(bld, LLVMBuildShl(bld,
        LLVMBuildAdd(bld, ipart, vmath_isplat(ctx, dim, 127u), ""), vmath_isplat(ctx, dim,
            23u), ""), lt, "")
    var p = vmath_poly_step(bld, vmath_fsplat(ctx, opType, 1.8775767e-3lf), fpart, vmath_fsplat(ctx, opType, 8.9893397e-3lf))
    p = vmath_poly_step(bld, p, fpart, vmath_fsplat(ctx, opType, 5.5826318e-2lf))
    p = vmath_poly_step(bld, p, fpart, vmath_fsplat(ctx, opType, 2.4015361e-1lf))
    p = vmath_poly_step(bld, p, fpart, vmath_fsplat(ctx, opType, 6.9315308e-1lf))
    p = vmath_poly_step(bld, p, fpart, vmath_fsplat(ctx, opType, 9.9999994e-1lf))
    let isInt = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOEQ, fpart, vmath_fsplat(ctx, opType, 0.0lf), "")
    return LLVMBuildSelect(bld, isInt, expipart, LLVMBuildFMul(bld, expipart, p, ""), "")
}

def intrinsic_math_exp2(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (vmath_poly_gate(ctx.target, opType)) {
        return build_vector_exp2(ctx, opType, arguments[0])
    }
    return intrinsic_math_any_float_op1("exp2", ctx.builder, expr, arguments)
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-log2-estimate")]
def private build_vector_log2(ctx : JitCtx; opType : TypeDeclPtr; x : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let dim = opType.vectorDim
    let lt = type_to_llvm_type(opType)
    let it = LLVMVectorType(ctx.types.t_int32, uint(dim))
    let i = LLVMBuildBitCast(bld, x, it, "")
    let e = LLVMBuildSIToFP(bld, LLVMBuildSub(bld,
        LLVMBuildLShr(bld, LLVMBuildAnd(bld, i, vmath_isplat(ctx, dim, 0x7f800000u), ""),
            vmath_isplat(ctx, dim, 23u), ""),
        vmath_isplat(ctx, dim, 127u), ""), lt, "")
    let m = LLVMBuildBitCast(bld, LLVMBuildOr(bld,
        LLVMBuildAnd(bld, i, vmath_isplat(ctx, dim, 0x007fffffu), ""), vmath_isplat(ctx, dim,
            0x3f800000u), ""), lt, "")
    var p = vmath_poly_step(bld, vmath_fsplat(ctx, opType, -3.4436006e-2lf), m, vmath_fsplat(ctx, opType, 3.1821337e-1lf))
    p = vmath_poly_step(bld, p, m, vmath_fsplat(ctx, opType, -1.2315303lf))
    p = vmath_poly_step(bld, p, m, vmath_fsplat(ctx, opType, 2.5988452lf))
    p = vmath_poly_step(bld, p, m, vmath_fsplat(ctx, opType, -3.3241990lf))
    p = vmath_poly_step(bld, p, m, vmath_fsplat(ctx, opType, 3.1157899lf))
    return vmath_poly_step(bld, p, LLVMBuildFSub(bld, m, vmath_fsplat(ctx, opType, 1.0lf), ""), e)
}

def intrinsic_math_log2(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (vmath_vector_float(opType)) {
        return build_vector_log2(ctx, opType, arguments[0])
    }
    return intrinsic_math_any_float_op1("log2", ctx.builder, expr, arguments)
}

// v_log is v_log2_est_p5 scaled by ln2 - the natural log inherits the estimate's error
def intrinsic_math_log(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (vmath_vector_float(opType)) {
        return LLVMBuildFMul(ctx.builder, build_vector_log2(ctx, opType, arguments[0]),
            vmath_fsplat(ctx, opType, 0.6931471805599453lf), "")
    }
    return intrinsic_math_any_float_op1("log", ctx.builder, expr, arguments)
}

// v_pow: exp2(log2_est_p5(x) * y), with vecmath's y == 0 guard on top (0^0 and inf^0 give 1).
// Inherits the log2 estimate's error, amplified by |y|.
def private build_vector_pow(ctx : JitCtx; opType : TypeDeclPtr; x, y : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let l2 = build_vector_log2(ctx, opType, x)
    let r = build_vector_exp2(ctx, opType, LLVMBuildFMul(ctx.builder, l2, y, ""))
    let y0 = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOEQ, y, vmath_fsplat(ctx, opType, 0.0lf), "")
    return LLVMBuildSelect(ctx.builder, y0, vmath_fsplat(ctx, opType, 1.0lf), r, "")
}

def intrinsic_math_pow(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (!vmath_vector_float(opType)) {
        return intrinsic_op2(ctx, expr, arguments)
    }
    let bld = ctx.builder
    let it = LLVMVectorType(ctx.types.t_int32, uint(opType.vectorDim))
    let odd = LLVMBuildShl(bld, LLVMBuildAnd(bld, vmath_call1_2t(ctx, "llvm.fptosi.sat", it, type_to_llvm_type(opType), arguments[1]),
        vmath_isplat(ctx, opType.vectorDim, 1u), ""), vmath_isplat(ctx, opType.vectorDim, 31u), "")
    let sgn = LLVMBuildAnd(bld, odd, LLVMBuildBitCast(bld, arguments[0], it, ""), "")
    let r = build_vector_pow(ctx, opType, arguments[0], arguments[1])
    return LLVMBuildBitCast(bld, LLVMBuildXor(bld, LLVMBuildBitCast(bld, r, it, ""), sgn, ""), type_to_llvm_type(opType), "")
}

def intrinsic_math_pow_est(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    return build_vector_pow(ctx, opType, arguments[0], arguments[1])
}

// Near zero the exp forms of sinh and tanh cancel catastrophically, so |x| < 0.25 takes the odd
// Taylor series instead; cosh is well conditioned everywhere and needs no such arm. tanh clamps
// to +-9 first: exp(18) cannot overflow, and (t-1)/(t+1) there already rounds to exactly +-1.
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#vector-hyperbolic-divergence")]
def private build_vector_hyper(ctx : JitCtx; opType : TypeDeclPtr; x : LLVMOpaqueValue?; op_name : string) : LLVMOpaqueValue? {
    let bld = ctx.builder
    let lt = type_to_llvm_type(opType)
    let fty = LLVMFunctionType(lt, fixed_array(lt, lt, lt))
    let fma_decl = vmath_fma_decl(opType, lt)
    if (op_name != "tanh") {
        let half = vmath_fsplat(ctx, opType, 0.5lf)
        let ep = build_vector_expf(ctx, opType, x)
        let en = build_vector_expf(ctx, opType, LLVMBuildFNeg(bld, x, ""))
        if (op_name == "cosh") {
            return LLVMBuildFMul(bld, LLVMBuildFAdd(bld, ep, en, ""), half, "")
        }
        let u = LLVMBuildFMul(bld, x, x, "")
        var s = vmath_fma(bld, fma_decl, fty, vmath_fsplat(ctx, opType, 2.7557319223985893e-6lf), u, vmath_fsplat(ctx, opType, 1.984126984126984e-4lf))
        s = vmath_fma(bld, fma_decl, fty, s, u, vmath_fsplat(ctx, opType, 8.333333333333333e-3lf))
        s = vmath_fma(bld, fma_decl, fty, s, u, vmath_fsplat(ctx, opType, 0.16666666666666666lf))
        s = vmath_fma(bld, fma_decl, fty, s, u, vmath_fsplat(ctx, opType, 1.0lf))
        let near = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOLT, vmath_call1(ctx, opType, "fabs", x), vmath_fsplat(ctx, opType, 0.25lf), "")
        return LLVMBuildSelect(bld, near, LLVMBuildFMul(bld, x, s, ""),
            LLVMBuildFMul(bld, LLVMBuildFSub(bld, ep, en, ""), half, ""), "")
    }
    let cl = vmath_fminmax(ctx, false, vmath_fminmax(ctx, true, x, vmath_fsplat(ctx, opType, 9.0lf)), vmath_fsplat(ctx, opType, -9.0lf))
    let t = build_vector_expf(ctx, opType, LLVMBuildFAdd(bld, cl, cl, ""))
    let one = vmath_fsplat(ctx, opType, 1.0lf)
    let far = LLVMBuildFDiv(bld, LLVMBuildFSub(bld, t, one, ""), LLVMBuildFAdd(bld, t, one, ""), "")
    let u = LLVMBuildFMul(bld, x, x, "")
    var s = vmath_fma(bld, fma_decl, fty, vmath_fsplat(ctx, opType, 0.021869488536155203lf), u, vmath_fsplat(ctx, opType, -0.05396825396825397lf))
    s = vmath_fma(bld, fma_decl, fty, s, u, vmath_fsplat(ctx, opType, 0.13333333333333333lf))
    s = vmath_fma(bld, fma_decl, fty, s, u, vmath_fsplat(ctx, opType, -0.3333333333333333lf))
    s = vmath_fma(bld, fma_decl, fty, s, u, one)
    let near = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealOLT, vmath_call1(ctx, opType, "fabs", x), vmath_fsplat(ctx, opType, 0.25lf), "")
    let res = LLVMBuildSelect(bld, near, LLVMBuildFMul(bld, x, s, ""), far, "")
    let unord = LLVMBuildFCmp(bld, LLVMRealPredicate.LLVMRealUNO, x, x, "")
    return LLVMBuildSelect(bld, unord, x, res, "")
}

def intrinsic_math_sinh_cosh_tanh(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    let func_name = string(expr.func.name)
    if (vmath_hyper_gate(ctx.target, opType, func_name)) {
        return build_vector_hyper(ctx, opType, arguments[0], func_name)
    }
    return intrinsic_math_any_float_op1(func_name, ctx.builder, expr, arguments)
}

// ===== the idot family: exact integer dots on the 8-bit lattice =====
// The unsigned x signed form needs USDOT (i8mm — absent on M1); it rides the i8mm un-gate item.
def private idot_products(var ctx : JitCtx; expr : ExprCallFunc?; a, b : LLVMOpaqueValue?; aIdx : int) : LLVMOpaqueValue? {   // nolint:LINT014 — shared by the idot intrinsics
    let v16i32 = LLVMVectorType(ctx.types.t_int32, 16u)
    let aUnsigned = expr.arguments[aIdx]._type.vectorBaseType == Type.tUInt8
    var wa = aUnsigned ? LLVMBuildZExt(ctx.builder, a, v16i32, "") : LLVMBuildSExt(ctx.builder, a, v16i32, "")
    var wb = LLVMBuildSExt(ctx.builder, b, v16i32, "")
    return LLVMBuildMul(ctx.builder, wa, wb, "idot_prod")
}

// One @llvm.aarch64.neon.sdot(acc, a, b) over byte16 values (the idot ss form). Returns null
// when the intrinsic is unavailable so callers fall through to the generic lowering.
def private idot_sdot_aarch64(var ctx : JitCtx; acc, a, b : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
    var declTypes <- [v4i32, v16i8]                 // sdot is overloaded on result + operand vector types
    var decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, declTypes) : null
    if (decl == null) {
        return null
    }
    var fnArgTypes <- [v4i32, v16i8, v16i8]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    var callArgs <- [acc, a, b]
    return LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "idot4")
}

//! Null when this LLVM lacks `llvm.wasm.extadd.pairwise.signed`: the caller falls through to the generic lowering.
[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def private idot_wasm_simd128(var ctx : JitCtx; acc, a, b : LLVMOpaqueValue?;
                              aUnsigned, foldQuadLanes : bool) : LLVMOpaqueValue? {
    let v8i16 = LLVMVectorType(ctx.types.t_int16, 8u)
    let v4i32 = ctx.types.LLVMInt4Type()
    let id = LLVMLookupIntrinsicID("llvm.wasm.extadd.pairwise.signed")
    var declTypes <- [v4i32]                        // overloaded on the widened result vector type
    var decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, declTypes) : null
    if (decl == null) {
        return null
    }
    var fnArgTypes <- [v8i16]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    let aloRaw = LLVMBuildShuffleVector(ctx.builder, ctx.types, a, a, [0, 1, 2, 3, 4, 5, 6, 7], "")
    let ahiRaw = LLVMBuildShuffleVector(ctx.builder, ctx.types, a, a, [8, 9, 10, 11, 12, 13, 14, 15], "")
    let alo = aUnsigned ? LLVMBuildZExt(ctx.builder, aloRaw, v8i16, "") : LLVMBuildSExt(ctx.builder, aloRaw, v8i16, "")
    let ahi = aUnsigned ? LLVMBuildZExt(ctx.builder, ahiRaw, v8i16, "") : LLVMBuildSExt(ctx.builder, ahiRaw, v8i16, "")
    let blo = LLVMBuildSExt(ctx.builder, LLVMBuildShuffleVector(ctx.builder, ctx.types, b, b, [0, 1, 2, 3, 4, 5, 6, 7], ""), v8i16, "")
    let bhi = LLVMBuildSExt(ctx.builder, LLVMBuildShuffleVector(ctx.builder, ctx.types, b, b, [8, 9, 10, 11, 12, 13, 14, 15], ""), v8i16, "")
    var plo <- [LLVMBuildMul(ctx.builder, alo, blo, "idot_lo")]
    var phi <- [LLVMBuildMul(ctx.builder, ahi, bhi, "idot_hi")]
    let qlo = LLVMBuildCall2(ctx.builder, fnTy, decl, plo, "idot_pairs_lo")
    let qhi = LLVMBuildCall2(ctx.builder, fnTy, decl, phi, "idot_pairs_hi")
    var s : LLVMOpaqueValue?
    if (foldQuadLanes) {
        let even = LLVMBuildShuffleVector(ctx.builder, ctx.types, qlo, qhi, [0, 2, 4, 6], "")
        let odd = LLVMBuildShuffleVector(ctx.builder, ctx.types, qlo, qhi, [1, 3, 5, 7], "")
        s = LLVMBuildAdd(ctx.builder, even, odd, "idot4")
    } else {
        s = LLVMBuildAdd(ctx.builder, qlo, qhi, "idot_pairs")
    }
    if (acc != null) {
        s = LLVMBuildAdd(ctx.builder, acc, s, "idot4_acc")
    }
    return s
}

//! one VPDPBUSD: multiplies the unsigned bytes of `a` by the signed
//! bytes of `b` and adds each four products into one of `acc`'s
//! `lanes` int32s
[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def private ir_dpbusd(lanes : int; acc, a, b : Ir) : Ir =>
    intrinsic("llvm.x86.avx512.vpdpbusd.{lanes * 32}", null, [acc, a, b])

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def private idot_vnni(ctx : JitCtx; a, b : LLVMOpaqueValue?; a_unsigned : bool) : LLVMOpaqueValue? {
    var v4i32 = ctx.types.LLVMInt4Type()
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var zero = ir(LLVMConstNull(v4i32))
        var ia = ir(a)
        var ib = ir(b)
        var sums : Ir
        if (a_unsigned) {
            sums = ir_dpbusd(4, zero, ia, ib)
        } else {
            var bias = ir(build_const_int_splat(ctx.types.t_int8, 16, -128))
            sums = ir_dpbusd(4, zero, ia + bias, ib) - ir_dpbusd(4, zero, bias, ib)
        }
        res = intrinsic("llvm.vector.reduce.add", v4i32, [sums]).v
    }
    return res
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def intrinsic_lattice_idot(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let aUnsigned = expr.arguments[0]._type.vectorBaseType == Type.tUInt8
    if (target_wasm(ctx.target)) {
        let v4i32 = ctx.types.LLVMInt4Type()
        let foldQuadLanes = false
        var s = idot_wasm_simd128(ctx, null, arguments[0], arguments[1], aUnsigned, foldQuadLanes)
        if (s != null) {
            let rid = intrinsic_id("llvm.vector.reduce.add")
            var rtys <- [v4i32]
            var rdecl = rid != 0u ? LLVMGetIntrinsicDeclaration(g_mod, rid, rtys) : null
            if (rdecl != null) {
                var rtyp = LLVMFunctionType(ctx.types.t_int32, fixed_array(v4i32))
                var rargs <- [s]
                return LLVMBuildCall2(ctx.builder, rtyp, rdecl, rargs, "idot")
            }
        }
    }
    if (ctx.target.features.dotprod && !aUnsigned) {
        let v4i32 = ctx.types.LLVMInt4Type()
        var s = idot_sdot_aarch64(ctx, LLVMConstNull(v4i32), arguments[0], arguments[1])
        if (s != null) {
            let rid = intrinsic_id("llvm.vector.reduce.add")
            var rtys <- [v4i32]
            var rdecl = rid != 0u ? LLVMGetIntrinsicDeclaration(g_mod, rid, rtys) : null
            if (rdecl != null) {
                var rtyp = LLVMFunctionType(ctx.types.t_int32, fixed_array(v4i32))
                var rargs <- [s]
                return LLVMBuildCall2(ctx.builder, rtyp, rdecl, rargs, "idot")
            }
        }
    }
    let vnni = x64_tiers(ctx.target.features).vnni256
    return idot_vnni(ctx, arguments[0], arguments[1], aUnsigned) if (vnni)
    var prod = idot_products(ctx, expr, arguments[0], arguments[1], 0)
    let v16i32 = LLVMVectorType(ctx.types.t_int32, 16u)
    let id = intrinsic_id("llvm.vector.reduce.add")
    var tys <- [v16i32]
    var decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, tys) : null
    if (decl == null) {
        failed_E(expr, "idot: llvm.vector.reduce.add unavailable on this LLVM")
        return null
    }
    var ftyp = LLVMFunctionType(ctx.types.t_int32, fixed_array(v16i32))
    var fargs <- [prod]
    return LLVMBuildCall2(ctx.builder, ftyp, decl, fargs, "idot")
}

//! the call of the intrinsic `name` over the first `arity` of
//! `arguments`; `overload` is the type an overloaded intrinsic is
//! declared for
def private call_intrinsic(ctx : JitCtx; name : string; arguments : array<LLVMOpaqueValue?>;
                           arity : int; var overload : LLVMOpaqueType? = null) : LLVMOpaqueValue? {
    let args <- [for (i in range(arity)); ir(arguments[i])]
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        res = intrinsic(name, overload, args).v
    }
    return res
}

def intrinsic_maddubs_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                          _expr : ExprCallFunc?;
                          arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.x86.avx2.pmadd.ub.sw", arguments, 2)

def intrinsic_sign_apply_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                             _expr : ExprCallFunc?;
                             arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.x86.avx2.psign.b", arguments, 2)

def intrinsic_to_bf16_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                          _expr : ExprCallFunc?;
                          arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let narrow = fptrunc(ir(arguments[0]),
            LLVMVectorType(LLVMBFloatTypeInContext(ctx.ctx), 16u))
        res = bits_as(narrow, LLVMVectorType(ctx.types.t_int16, 16u)).v
    }
    return res
}

//! a tile's register number as the immediate its instruction takes;
//! null, with an error, unless it is a literal
def private tile_number(ctx : JitCtx; v : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    if (LLVMIsAConstantInt(v) == null) {
        failed("x64_amx: a tile is named by a literal 0 .. 7")
        return null
    }
    return LLVMConstInt(ctx.types.t_int8, LLVMConstIntGetZExtValue(v), 0)
}

//! null where an argument is null; else the call itself, the
//! caller's "emitted" marker though the das call is void
def private tile_instruction(ctx : JitCtx; name : string;
                             args : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    for (a in args) {
        return null if (a == null)
    }
    return call_intrinsic(ctx, name, args, length(args))
}

def intrinsic_tile_config_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                              _expr : ExprCallFunc?;
                              arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [arguments[0]]
    return tile_instruction(ctx, "llvm.x86.ldtilecfg", args)
}

def intrinsic_tile_zero_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                            _expr : ExprCallFunc?;
                            arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [tile_number(ctx, arguments[0])]
    return tile_instruction(ctx, "llvm.x86.tilezero", args)
}

def intrinsic_tile_load_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                            _expr : ExprCallFunc?;
                            arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [tile_number(ctx, arguments[0]), arguments[1], arguments[2]]
    return tile_instruction(ctx, "llvm.x86.tileloadd64", args)
}

def intrinsic_tile_store_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                             _expr : ExprCallFunc?;
                             arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [tile_number(ctx, arguments[0]), arguments[1], arguments[2]]
    return tile_instruction(ctx, "llvm.x86.tilestored64", args)
}

def intrinsic_tile_dot_bf16_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                                _expr : ExprCallFunc?;
                                arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [tile_number(ctx, arguments[0]), tile_number(ctx, arguments[1]),
        tile_number(ctx, arguments[2])]
    return tile_instruction(ctx, "llvm.x86.tdpbf16ps", args)
}

def intrinsic_tile_permission_x64(var ctx : JitCtx; _expr : ExprCallFunc?;
                                  _arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var types <- [ctx.types.t_int64, ctx.types.t_int64, ctx.types.t_int64]
    var call_type = LLVMFunctionType(ctx.types.t_int64, types)
    var syscall = LLVMGetNamedFunction(g_mod, "syscall")
    if (syscall == null) {
        syscall = LLVMAddFunction(g_mod, "syscall", call_type)
    }
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var args <- [ir(ctx.types.ConstI64(158ul)), ir(ctx.types.ConstI64(0x1023ul)),
            ir(ctx.types.ConstI64(18ul))]
        res = (call(call_type, ir(syscall), args) == ir(ctx.types.ConstI64(0ul))).v
    }
    return res
}

def intrinsic_unzip_even(var ctx : JitCtx; _expr : ExprCallFunc?;
                         arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[1],
        [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], "unzip_even")

def intrinsic_unzip_odd(var ctx : JitCtx; _expr : ExprCallFunc?;
                        arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[1],
        [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31], "unzip_odd")

def intrinsic_ushl(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                   _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.aarch64.neon.ushl", arguments, 2, LLVMTypeOf(arguments[0]))

def intrinsic_zip_low(var ctx : JitCtx; _expr : ExprCallFunc?;
                      arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[1],
        [0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23], "zip_low")

def intrinsic_zip_high(var ctx : JitCtx; _expr : ExprCallFunc?;
                       arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    LLVMBuildShuffleVector(ctx.builder, ctx.types, arguments[0], arguments[1],
        [8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31], "zip_high")

def intrinsic_prefetch(var ctx : JitCtx; _expr : ExprCallFunc?;
                       arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let args <- [arguments[0], ctx.types.ConstI32(0), ctx.types.ConstI32(3),
        ctx.types.ConstI32(1)]
    return call_intrinsic(ctx, "llvm.prefetch", args, 4, ctx.types.LLVMVoidPtrType())
}

def intrinsic_permute2_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                           _expr : ExprCallFunc?;
                           arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.x86.avx512.vpermi2var.qi.512", arguments, 3)

def intrinsic_multishift_x64(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                             _expr : ExprCallFunc?;
                             arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.x86.avx512.pmultishift.qb.512", arguments, 2)

//! float lanes compare ordered, so a NaN lane is false - and true
//! under `cmp_ne`, as `!=` is
def intrinsic_vector_cmp(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                         expr : ExprCallFunc?;
                         arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let op = "{expr.func.name}"
    let bt = expr.arguments[0]._type.vectorBaseType
    let is_float = bt == Type.tFloat || bt == Type.tFloat16
    let signed = bt == Type.tInt || bt == Type.tInt8 || bt == Type.tInt16
    var fpred = LLVMRealPredicate.LLVMRealOGE
    var ipred = signed ? LLVMIntPredicate.LLVMIntSGE : LLVMIntPredicate.LLVMIntUGE
    if (op == "cmp_eq") {
        fpred = LLVMRealPredicate.LLVMRealOEQ
        ipred = LLVMIntPredicate.LLVMIntEQ
    } elif (op == "cmp_ne") {
        fpred = LLVMRealPredicate.LLVMRealUNE
        ipred = LLVMIntPredicate.LLVMIntNE
    } elif (op == "cmp_lt") {
        fpred = LLVMRealPredicate.LLVMRealOLT
        ipred = signed ? LLVMIntPredicate.LLVMIntSLT : LLVMIntPredicate.LLVMIntULT
    } elif (op == "cmp_le") {
        fpred = LLVMRealPredicate.LLVMRealOLE
        ipred = signed ? LLVMIntPredicate.LLVMIntSLE : LLVMIntPredicate.LLVMIntULE
    } elif (op == "cmp_gt") {
        fpred = LLVMRealPredicate.LLVMRealOGT
        ipred = signed ? LLVMIntPredicate.LLVMIntSGT : LLVMIntPredicate.LLVMIntUGT
    }
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let a = ir(arguments[0])
        let b = ir(arguments[1])
        res = sext(is_float ? fcmp(a, b, fpred) : icmp(a, b, ipred),
            type_to_llvm_type(expr._type)).v
    }
    return res
}

//! the x64 intrinsic of a `bytes`-wide vector out of the three an
//! operation has - `xmm`, `ymm` under AVX2, `zmm` under AVX-512 BW;
//! empty off x64 and where the target lacks the tier
def private x64_width_name(target : JitTarget; bytes : int; xmm, ymm, zmm : string) : string {
    return "" if (!target_x64(target))
    if (bytes == 16) {
        return xmm
    } elif (bytes == 32) {
        return target.features.avx2 ? ymm : ""
    }
    return bytes == 64 && x64_tiers(target.features).avx512bw ? zmm : ""
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def intrinsic_lattice_avg(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                          _expr : ExprCallFunc?;
                          arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var lanes = LLVMTypeOf(arguments[0])
    let count = LLVMGetVectorSize(lanes)
    let bits = int(LLVMGetIntTypeWidth(LLVMGetElementType(lanes)))
    return call_intrinsic(ctx, "llvm.aarch64.neon.urhadd", arguments, 2,
        lanes) if (target_aarch64(ctx.target) && int(count) * bits == 128)
    let lane = bits == 8 ? "b" : "w"
    let name = x64_width_name(ctx.target, int(count) * bits / 8, "llvm.x86.sse2.pavg.{lane}",
        "llvm.x86.avx2.pavg.{lane}", "llvm.x86.avx512.pavg.{lane}.512")
    return call_intrinsic(ctx, name, arguments, 2) if (!empty(name))
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var wide_lane = bits == 8 ? ctx.types.t_int16 : ctx.types.t_int32
        var wide = LLVMVectorType(wide_lane, count)
        var one = ir(build_const_int_splat(wide_lane, int(count), 1))
        res = trunc((zext(ir(arguments[0]), wide) + zext(ir(arguments[1]), wide) + one) >> one,
            lanes).v
    }
    return res
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def intrinsic_lattice_sub_sat(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                              _expr : ExprCallFunc?;
                              arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    call_intrinsic(ctx, "llvm.usub.sat", arguments, 2, LLVMTypeOf(arguments[0]))

def intrinsic_vector_select(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                            _expr : ExprCallFunc?;
                            arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let lanes = LLVMTypeOf(arguments[0])
        var mask = ir(arguments[0])
        var picked = ((mask & bits_as(ir(arguments[1]), lanes))
            | (!mask & bits_as(ir(arguments[2]), lanes)))
        res = bits_as(picked, LLVMTypeOf(arguments[1])).v
    }
    return res
}

//! lane j of the result: the sum of lanes j * group ..
//! j * group + group - 1 of `prod`
def private ir_group_sums(prod : Ir; lanes, group : int) : Ir {
    var sum : Ir
    for (g in range(group)) {
        var inscope mask <- [for (j in range(lanes)); j * group + g]
        let part = shuffle(prod, prod, mask)
        sum = g == 0 ? part : sum + part
    }
    return sum
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def private wide_idot4(ctx : JitCtx; expr : ExprCallFunc?;
                       arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let first = length(arguments) - 2
    let lanes = expr._type.vectorDim
    let a_unsigned = expr.arguments[first]._type.vectorBaseType == Type.tUInt8
    let tiers = x64_tiers(ctx.target.features)
    let vni32 = LLVMVectorType(ctx.types.t_int32, uint(lanes))
    let vnni = a_unsigned && (lanes == 8 ? tiers.vnni256 : tiers.avx512vnni)
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var acc = ir(first == 1 ? arguments[0] : LLVMConstNull(vni32))
        var a = ir(arguments[first])
        var b = ir(arguments[first + 1])
        if (vnni) {
            res = ir_dpbusd(lanes, acc, a, b).v
        } else {
            let wide = LLVMVectorType(ctx.types.t_int32, uint(lanes * 4))
            var prod = (a_unsigned ? zext(a, wide) : sext(a, wide)) * sext(b, wide)
            res = (acc + ir_group_sums(prod, lanes, 4)).v
        }
    }
    return res
}

def intrinsic_lattice_idot4(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    return wide_idot4(ctx, expr, arguments) if (expr._type.isWideVectorType)
    let hasAcc = length(arguments) == 3
    let aIdx = hasAcc ? 1 : 0
    let aUnsigned = expr.arguments[aIdx]._type.vectorBaseType == Type.tUInt8
    if (target_wasm(ctx.target)) {
        let foldQuadLanes = true
        var s = idot_wasm_simd128(ctx, hasAcc ? arguments[0] : null, arguments[aIdx],
            arguments[aIdx + 1], aUnsigned, foldQuadLanes)
        if (s != null) {
            return s
        }
    }
    if (ctx.target.features.dotprod && !aUnsigned) {
        let v4i32 = ctx.types.LLVMInt4Type()
        var acc = hasAcc ? arguments[0] : LLVMConstNull(v4i32)
        var s = idot_sdot_aarch64(ctx, acc, arguments[aIdx], arguments[aIdx + 1])
        if (s != null) {
            return s
        }
    }
    var prod = idot_products(ctx, expr, arguments[aIdx], arguments[aIdx + 1], aIdx)
    // per-dword-lane partial sums: stride-4 shuffles of the products, summed pairwise
    var p0 = LLVMBuildShuffleVector(ctx.builder, ctx.types, prod, prod, [0, 4, 8, 12], "")
    var p1 = LLVMBuildShuffleVector(ctx.builder, ctx.types, prod, prod, [1, 5, 9, 13], "")
    var p2 = LLVMBuildShuffleVector(ctx.builder, ctx.types, prod, prod, [2, 6, 10, 14], "")
    var p3 = LLVMBuildShuffleVector(ctx.builder, ctx.types, prod, prod, [3, 7, 11, 15], "")
    var s = LLVMBuildAdd(ctx.builder, LLVMBuildAdd(ctx.builder, p0, p1, ""), LLVMBuildAdd(ctx.builder, p2, p3, ""), "idot4")
    if (hasAcc) {
        s = LLVMBuildAdd(ctx.builder, arguments[0], s, "idot4_acc")
    }
    return s
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def intrinsic_lattice_idot2(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                            expr : ExprCallFunc?;
                            arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let first = length(arguments) - 2
    let lanes = expr._type.vectorDim
    let name = (target_wasm(ctx.target) ? (lanes == 4 ? "llvm.wasm.dot" : "")
        : x64_width_name(ctx.target, lanes * 4, "llvm.x86.sse2.pmadd.wd", "llvm.x86.avx2.pmadd.wd",
            "llvm.x86.avx512.pmaddw.d.512"))
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var sum : Ir
        if (!empty(name)) {
            sum = intrinsic(name, null, [ir(arguments[first]), ir(arguments[first + 1])])
        } else {
            let wide = LLVMVectorType(ctx.types.t_int32, uint(lanes * 2))
            var prod = sext(ir(arguments[first]), wide) * sext(ir(arguments[first + 1]), wide)
            sum = ir_group_sums(prod, lanes, 2)
        }
        res = first == 1 ? (ir(arguments[0]) + sum).v : sum.v
    }
    return res
}

//! a byte shuffle a lane at a time: lane i of the result is
//! `args[0]` at its 16-byte block's start plus `args[1]`'s lane i
def private shuffle_by_lane(ctx : JitCtx; args : array<LLVMOpaqueValue?>;
                            lanes : int) : LLVMOpaqueValue? {
    var res : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        var out = ir(LLVMGetUndef(LLVMTypeOf(args[0])))
        for (i in range(lanes)) {
            let from = zext32(element(ir(args[1]), ir(uint(i)))) + ir(uint(i & ~15))
            out = with_element(out, element(ir(args[0]), from), ir(uint(i)))
        }
        res = out.v
    }
    return res
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def private wide_shuffle(ctx : JitCtx; expr : ExprCallFunc?;
                         arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let lanes = expr._type.vectorDim
    var idx = LLVMBuildAnd(ctx.builder, arguments[1],
        build_const_int_splat(ctx.types.t_int8, lanes, 15), "shuffle_idx")
    let callArgs <- [arguments[0], idx]
    let name = x64_width_name(ctx.target, lanes, "", "llvm.x86.avx2.pshuf.b",
        "llvm.x86.avx512.pshuf.b.512")
    return (empty(name) ? shuffle_by_lane(ctx, callArgs, lanes)
        : call_intrinsic(ctx, name, callArgs, 2))
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings")]
def intrinsic_lattice_shuffle(var ctx : JitCtx; // nolint:LINT014 — g_intrin_lookup signature
                              expr : ExprCallFunc?;
                              arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    return wide_shuffle(ctx, expr, arguments) if (expr._type.isWideVectorType)
    var idx = LLVMBuildAnd(ctx.builder, arguments[1], splat_v16i8(ctx, 15), "shuffle_idx")
    let callArgs <- [arguments[0], idx]
    return call_intrinsic(ctx, "llvm.aarch64.neon.tbl1", callArgs, 2,
        LLVMTypeOf(idx)) if (target_aarch64(ctx.target))
    return call_intrinsic(ctx, "llvm.x86.ssse3.pshuf.b.128", callArgs, 2) if (target_x64(ctx.target)
        && ctx.target.features.avx2)
    return shuffle_by_lane(ctx, callArgs, 16)
}

def intrinsic_math_mad_op3(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var a = arguments[0]
    var b = arguments[1]
    if (expr.arguments[0]._type.isVectorType && !expr.arguments[1]._type.isVectorType) {
        b = expand_scalar(ctx.builder, b, expr.arguments[0]._type)
    }
    var c = arguments[2]
    assume rt = expr._type
    if (rt.isFloatOrDouble || (rt.isVectorType && rt.vectorBaseType == Type.tFloat)) {
        // a*b+c as @llvm.fmuladd — the backend fuses to one fmla (mad is a MAC by contract)
        let lt = type_to_llvm_abi_type(expr._type)
        let id = intrinsic_id(build_op_name("fmuladd", expr._type))
        var fatys <- [ lt]
        var decl = id != 0u ? LLVMGetIntrinsicDeclaration(g_mod, id, fatys) : null
        if (decl != null) {
            var fargs <- [ a, b, c]
            var ftyp = LLVMFunctionType(lt, fixed_array(lt, lt, lt))
            return LLVMBuildCall2(ctx.builder, ftyp, decl, fargs, "mad")
        }
        var a_mul_b = LLVMBuildFMul(ctx.builder, a, b, "")   // fallback: fmuladd unavailable
        return LLVMBuildFAdd(ctx.builder, a_mul_b, c, "mad")
    } else {
        var a_mul_b = LLVMBuildMul(ctx.builder, a, b, "")
        return LLVMBuildAdd(ctx.builder, a_mul_b, c, "mad")
    }
}

def intrinsic_math_abs(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var int_name = ""
    if (opType.baseType == Type.tUInt || opType.baseType == Type.tUInt64
        || (opType.isVectorType && opType.vectorBaseType == Type.tUInt)) return arguments[0]
    if (opType.isVectorType && (opType.vectorBaseType == Type.tInt8
            || opType.vectorBaseType == Type.tInt16)) {
        return intrinsic_math_abs_int("llvm.abs", ctx, expr, arguments)
    }
    if (opType.isInteger || (opType.isVectorType && opType.vectorBaseType == Type.tInt)) {
        if (opType.baseType == Type.tInt64 || opType.baseType == Type.tUInt64) {
            int_name = "llvm.abs.i64"
        } else {
            int_name = "llvm.abs.i32"
        }
        return intrinsic_math_abs_int(int_name, ctx, expr, arguments)
    } elif (opType.isFloatOrDouble || (opType.isVectorType && opType.vectorBaseType == Type.tFloat)) {
        if (opType.baseType == Type.tDouble) {
            int_name = "llvm.fabs.f64"
        } else {
            int_name = "llvm.fabs.f32"
        }
        return intrinsic_math_abs_float(int_name, ctx.builder, expr, arguments)
    } else {
        failed("abs({describe(opType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_math_abs_float(int_name : string; g_builder : LLVMOpaqueBuilder?; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var args <- [ arguments[0]]
    var argTypes <- [ type_to_llvm_abi_type(opType)]
    let id = intrinsic_id(int_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {int_name}")
        return null
    }
    var typ = LLVMFunctionType(argTypes[0], argTypes) // type : a -> a
    return LLVMBuildCall2(g_builder, typ, decl, args, string(expr.name))
}

def intrinsic_math_abs_int(abs_name : string; ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    var args <- [ arguments[0], LLVMConstInt(ctx.types.t_int1, 0ul, 0)]
    var argTypes <- [ type_to_llvm_abi_type(opType)]
    let id = intrinsic_id(abs_name)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed_E(expr, "missing intrinsic {abs_name}")
        return null
    }
    // type : (a, LLVMInt1Type) -> a
    var typ = LLVMFunctionType(argTypes[0], fixed_array(argTypes[0], ctx.types.t_int1))
    return LLVMBuildCall2(ctx.builder, typ, decl, args, string(expr.name))
}

def intrinsic_math_saturate(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    if (opType.isFloatOrDouble || (opType.isVectorType && opType.vectorBaseType == Type.tFloat)) {
        let lane = base_type_to_llvm_type(opType.isFloatOrDouble
            ? opType.baseType : opType.vectorBaseType)
        var v_0 = LLVMConstReal(lane, 0.0lf)
        var v_1 = LLVMConstReal(lane, 1.0lf)
        if (!opType.isFloatOrDouble) {
            v_0 = expand_scalar(ctx.builder, v_0, opType)
            v_1 = expand_scalar(ctx.builder, v_1, opType)
        }
        var cond_max = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOGT, arguments[0], v_0, "")
        var val_max  = LLVMBuildSelect(ctx.builder, cond_max, arguments[0], v_0, "")
        var cond_min = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOLT, val_max, v_1, "")
        return LLVMBuildSelect(ctx.builder, cond_min, val_max, v_1, "saturate")
    } else {
        failed_E(expr, "missing intrinsic {expr.name}({describe(opType)})")
        return null
    }
}

//! the order the runtime's vecmath adds a float vector's lanes in
enum private LaneOrder {
    in_order        //! x + y, then z
    third_first     //! x + z, then y
    neighbours      //! x + y and z + w, then the two sums
    crossed         //! x + z and y + w, then the two sums
}

//! the order of the sum of `lanes` lanes in the runtime the code for
//! `target` runs beside: of `products` in a dot product, of the lanes
//! themselves in `hadd`
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#lane-sum-order")]
def private lane_order(target : JitTarget; lanes : int; products : bool) : LaneOrder {
    let x64 = target_x64(target)
    let sse4 = x64 && DAS_VECMATH_SSE >= 4
    if (lanes == 4) {
        let near = sse4 || (products && x64) || target_aarch64(target)
        return near ? LaneOrder.neighbours : LaneOrder.crossed
    }
    return sse4 && products && lanes == 3 ? LaneOrder.third_first : LaneOrder.in_order
}

//! the sum of the lanes of `value`, a float vector of type `opType`
[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#lane-sum-order")]
def build_fadd(var ctx : JitCtx; opType : TypeDeclPtr; value : LLVMOpaqueValue?; products : bool;
               name : string) : LLVMOpaqueValue? {
    let order = lane_order(ctx.target, opType.vectorDim, products)
    let near = order == LaneOrder.neighbours
    var lanes = type_to_llvm_abi_type(opType)
    var sum : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let v = ir(value)
        if (near && target_aarch64(ctx.target)) {
            var overloads <- [ctx.types.t_float, lanes]
            sum = intrinsic("llvm.aarch64.neon.faddv", overloads, [v]).v
        } elif (near || order == LaneOrder.crossed) {
            let two = fadd(v, shuffle(v, v, near ? [1, -1, 3, -1] : [2, 3, -1, -1]))
            sum = fadd(element(two, ir(0u)), element(two, ir(near ? 2u : 1u))).v
        } else {
            let taken = order == LaneOrder.third_first ? shuffle(v, v, [0, 2, 1]) : v
            sum = intrinsic("llvm.vector.reduce.fadd", lanes,
                [const_real(ctx.types.t_float, -0.0lf), taken]).v
        }
    }
    LLVMSetValueName(sum, name)
    return sum
}

def build_fsqrt(var ctx : JitCtx; v2 : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let fsqrt_name = "llvm.sqrt.f32"
    var args_fsqrt <- [ v2]
    var argTypes_fsqrt <- [ ctx.types.t_float]
    let id = intrinsic_id(fsqrt_name)
    var decl_fsqrt = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes_fsqrt)
    if (decl_fsqrt == null) {
        failed("missing intrinsic {fsqrt_name}")
        return null
    }
    var typ = LLVMFunctionType(ctx.types.t_float, argTypes_fsqrt)
    return LLVMBuildCall2(ctx.builder, typ, decl_fsqrt, args_fsqrt, name)
}

def build_frcp(var ctx : JitCtx; v2 : LLVMOpaqueValue?; _name : string) : LLVMOpaqueValue? {   // nolint:LINT014 — private helper called from intrinsics that share the table signature
    var one = LLVMConstReal(ctx.types.t_float, 1.0lf)
    var fdiv = LLVMBuildFDiv(ctx.builder, one, v2, "")
    return fdiv
}

def build_dot(var ctx : JitCtx; opType : TypeDeclPtr; a, b : LLVMOpaqueValue?;
              name : string) : LLVMOpaqueValue? {
    //! the sum of a * b over the lanes
    if (opType.baseType == Type.tFloat2) {
        return LLVMBuildFloat2Dot(ctx.builder, ctx.types, a, b, name)
    }
    let products = LLVMBuildFMul(ctx.builder, a, b, "")
    return build_fadd(ctx, opType, products, true, name)
}

def build_float_op(var ctx : JitCtx; opType : TypeDeclPtr; op : LLVMOpcode;
                   a, b : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    //! a binary float operator on two vectors of type opType
    if (opType.baseType == Type.tFloat2) {
        return LLVMBuildFloat2Op(ctx.builder, ctx.types, op, a, b, name)
    }
    return LLVMBuildBinOp(ctx.builder, op, a, b, name)
}

def intrinsic_math_length(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let len_sq = build_dot(ctx, opType, arguments[0], arguments[0], "")
    return build_fsqrt(ctx, len_sq, "length")
}

def intrinsic_math_length_sq(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    return build_dot(ctx, opType, arguments[0], arguments[0], "length_sq")
}

def intrinsic_math_dot(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    return build_dot(ctx, opType, arguments[0], arguments[1], "dot")
}

// hmin/hmax: horizontal min/max via llvm.vector.reduce.fmin/fmax (one IR op, no extern call).
def intrinsic_math_hminmax(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let op = expr.func.name == "hmin" ? "fmin" : "fmax"
    let iname = "llvm.vector.reduce.{op}.v{opType.vectorDim}f32"
    var argTypes <- [ type_to_llvm_abi_type(opType)]
    let id = intrinsic_id(iname)
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, argTypes)
    if (decl == null) {
        failed("missing intrinsic {iname}")
        return null
    }
    var args <- [ arguments[0]]
    var typ = LLVMFunctionType(ctx.types.t_float, fixed_array(type_to_llvm_abi_type(opType)))
    return LLVMBuildCall2(ctx.builder, typ, decl, args, string(expr.name))
}

def intrinsic_math_hadd(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    return build_fadd(ctx, opType, arguments[0], false, "hadd")
}

def intrinsic_math_fast_normalize(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let len_sq = build_dot(ctx, opType, arguments[0], arguments[0], "")
    let len = build_fsqrt(ctx, len_sq, "")
    let ilen = build_frcp(ctx, len, "")
    let vilen = build_broadcast_vector(ctx.builder, opType, ilen)
    return build_float_op(ctx, opType, LLVMOpcode.LLVMFMul, arguments[0], vilen, "fast_normalize")
}


def intrinsic_math_normalize(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let len_sq = build_dot(ctx, opType, arguments[0], arguments[0], "")
    let len = build_fsqrt(ctx, len_sq, "")

    let zero_val = LLVMConstNull(ctx.types.t_float)
    let is_zero = ctx.builder |> LLVMBuildFCmp(LLVMRealPredicate.LLVMRealOEQ, len_sq, zero_val, "isVecZero")

    let ffunc       = LLVMGetBasicBlockParent(LLVMGetInsertBlock(ctx.builder))
    let if_zero     = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "if.zero")
    let if_not_zero = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "if.notzero")
    let merge_bb    = LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, "merge")
    LLVMBuildCondBr(ctx.builder, is_zero, if_zero, if_not_zero)

    LLVMPositionBuilderAtEnd(ctx.builder, if_zero)
    let zero_vec = build_broadcast_vector(ctx.builder, opType, zero_val)
    LLVMBuildBr(ctx.builder, merge_bb)

    LLVMPositionBuilderAtEnd(ctx.builder, if_not_zero)
    let ilen     = build_frcp(ctx, len, "")
    let vilen    = build_broadcast_vector(ctx.builder, opType, ilen)
    let norm_vec = build_float_op(ctx, opType, LLVMOpcode.LLVMFMul, arguments[0], vilen,
        "normalize")
    LLVMBuildBr(ctx.builder, merge_bb)

    LLVMPositionBuilderAtEnd(ctx.builder, merge_bb)
    let phi = LLVMBuildPhi(ctx.builder, type_to_llvm_type(opType), "result")
    LLVMAddIncoming(phi, fixed_array(norm_vec, zero_vec), fixed_array(if_not_zero, if_zero))

    return phi
}

def intrinsic_math_cross(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    //! a.yzx * b.zxy - a.zxy * b.yzx
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType && opType.vectorDim == 3)
    let a = arguments[0]
    let b = arguments[1]
    var a_yzx = LLVMBuildShuffleVector(ctx.builder, ctx.types, a, a, [ 1, 2, 0, -1], "a_yzx")
    var b_zxy = LLVMBuildShuffleVector(ctx.builder, ctx.types, b, b, [ 2, 0, 1, -1], "b_zxy")
    var a_yzx_b_zxy = LLVMBuildFMul(ctx.builder, a_yzx, b_zxy, "a_yzx_b_zxy")
    var a_zxy = LLVMBuildShuffleVector(ctx.builder, ctx.types, a, a, [ 2, 0, 1, -1], "a_zxy")
    var b_yzx = LLVMBuildShuffleVector(ctx.builder, ctx.types, b, b, [ 1, 2, 0, -1], "b_yzx")
    var a_zxy_b_yzx = LLVMBuildFMul(ctx.builder, a_zxy, b_yzx, "a_zxy_b_yzx")
    var cross = LLVMBuildFSub(ctx.builder, a_yzx_b_zxy, a_zxy_b_yzx, "cross")
    return LLVMBuildShuffleVector(ctx.builder, ctx.types, cross, cross, [ 0, 1, 2], "cross")
}

def intrinsic_math_distance_sq(var ctx : JitCtx; expr : ExprCallFunc?;
                               arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let v = build_float_op(ctx, opType, LLVMOpcode.LLVMFSub, arguments[0], arguments[1], "")
    return build_dot(ctx, opType, v, v, "distance_sq")
}

def intrinsic_math_distance(var ctx : JitCtx; expr : ExprCallFunc?;
                            arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    build_fsqrt(ctx, intrinsic_math_distance_sq(ctx, expr, arguments), "distance")

def intrinsic_math_inv_distance(var ctx : JitCtx; expr : ExprCallFunc?;
                                arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    build_frcp(ctx, intrinsic_math_distance(ctx, expr, arguments), "inv_distance")

def intrinsic_math_inv_distance_sq(var ctx : JitCtx; expr : ExprCallFunc?;
                                   arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    build_frcp(ctx, intrinsic_math_distance_sq(ctx, expr, arguments), "inv_distance_sq")

def intrinsic_math_inv_length(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isVectorType)
    let len_sq = build_dot(ctx, opType, arguments[0], arguments[0], "")
    let len = build_fsqrt(ctx, len_sq, "")
    return build_frcp(ctx, len, "inv_length")
}

def intrinsic_das_ptr_set_add(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isPointer)
    var arg1 = arguments[1]
    var arg2 = arguments[2]
    if (expr.arguments[1]._type.baseType != Type.tInt) {
        arg2 = LLVMBuildZExtOrBitCast(ctx.builder, arguments[2], type_to_llvm_type(expr.arguments[1]._type), "")
    }
    var value_stride = LLVMBuildMul(ctx.builder, arg1, arg2, "")
    value_stride = LLVMBuildSExt(ctx.builder, value_stride, ctx.types.t_int64, "")
    var ptr_value = LLVMBuildLoad2(ctx.builder, type_to_llvm_type(expr.arguments[0]._type), arguments[0], "")
    var ptr_value_i8 = LLVMBuildPointerCast(ctx.builder, ptr_value, LLVMPointerType(ctx.types.t_int8, 0u), "")
    var ptr_value_stride = LLVMBuildGEP2(ctx.builder, ctx.types.t_int8, ptr_value_i8, value_stride, "", false)
    var vptr_value_stride = LLVMBuildPointerCast(ctx.builder, ptr_value_stride, type_to_llvm_type(expr.arguments[0]._type), "")
    return LLVMBuildStore(ctx.builder, vptr_value_stride, arguments[0])
}

def intrinsic_das_ptr_set_sub(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var args := arguments
    args[1] = LLVMBuildNeg(ctx.builder, args[1], "")
    return intrinsic_das_ptr_set_add(ctx, expr, args)
}

//! i_das_ptr_inc(ptr&, stride) is i_das_ptr_set_add(ptr&, 1, stride): the same load, GEP and store
def intrinsic_das_ptr_inc(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var args := arguments
    var stride = args[1]
    args |> push(stride)
    args[1] = LLVMConstInt(ctx.types.t_int32, 1ul, 0)
    return intrinsic_das_ptr_set_add(ctx, expr, args)
}

def intrinsic_das_ptr_dec(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var args := arguments
    var stride = args[1]
    args |> push(stride)
    args[1] = ctx.types.ConstI32(-1)
    return intrinsic_das_ptr_set_add(ctx, expr, args)
}

def intrinsic_das_ptr_add(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isPointer)
    var arg1 = arguments[1]
    var arg2 = arguments[2]
    if (expr.arguments[1]._type.baseType != Type.tInt) {
        arg2 = LLVMBuildZExtOrBitCast(ctx.builder, arg2, type_to_llvm_type(expr.arguments[1]._type), "")
    }
    var value_stride = LLVMBuildMul(ctx.builder, arg1, arg2, "")
    value_stride = LLVMBuildSExt(ctx.builder, value_stride, ctx.types.t_int64, "")
    var ptr_value = arguments[0]
    if (expr.arguments[0]._type.flags.ref) {
        ptr_value = LLVMBuildLoad2(ctx.builder, type_to_llvm_type(expr.arguments[0]._type), arguments[0], "")
    }
    var ptr_value_i8 = LLVMBuildPointerCast(ctx.builder, ptr_value, LLVMPointerType(ctx.types.t_int8, 0u), "")
    var ptr_value_stride = LLVMBuildGEP2(ctx.builder, ctx.types.t_int8, ptr_value_i8, value_stride, "", false)
    var vptr_value_stride = LLVMBuildPointerCast(ctx.builder, ptr_value_stride, type_to_llvm_type(expr.arguments[0]._type), "")
    return vptr_value_stride
}

def intrinsic_das_ptr_sub(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var args := arguments
    args[1] = LLVMBuildNeg(ctx.builder, args[1], "")
    return intrinsic_das_ptr_add(ctx, expr, args)
}

def intrinsic_das_ptr_diff(var ctx : JitCtx; _expr : ExprCallFunc?; // nolint:LINT014 - table shape
                           arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let a = LLVMBuildPtrToInt(ctx.builder, arguments[0], ctx.types.t_int64, "")
    let b = LLVMBuildPtrToInt(ctx.builder, arguments[1], ctx.types.t_int64, "")
    let bytes = LLVMBuildSub(ctx.builder, a, b, "")
    let stride = LLVMBuildSExt(ctx.builder, arguments[2], ctx.types.t_int64, "")
    return LLVMBuildExactSDiv(ctx.builder, bytes, stride, "ptr_diff")
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#unaligned-access")]
def intrinsic_vload(var ctx : JitCtx; // nolint:LINT014 - g_intrin_lookup signature
                    expr : ExprCallFunc?;
                    arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let loaded = type_to_llvm_abi_type(expr._type)
    let is_bool = loaded == ctx.types.t_int1
    let in_memory = is_bool ? ctx.types.t_int8 : loaded
    let value = LLVMBuildLoad2Aligned(ctx.builder, in_memory, arguments[0], 1u, "vload")
    mark_untyped_access(ctx.ctx, value)
    return value if (!is_bool)
    let zero = LLVMConstInt(ctx.types.t_int8, 0ul, 0)
    return LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntNE, value, zero, "")
}

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#unaligned-access")]
def intrinsic_vstore(var ctx : JitCtx; // nolint:LINT014 - g_intrin_lookup signature
                     _expr : ExprCallFunc?;
                     arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var value = arguments[1]
    if (LLVMTypeOf(value) == ctx.types.t_int1) {
        value = LLVMBuildZExt(ctx.builder, value, ctx.types.t_int8, "")
    }
    let stored = LLVMBuildStore(ctx.builder, value, arguments[0])
    LLVMSetAlignment(stored, 1u)
    mark_untyped_access(ctx.ctx, stored)
    return stored
}

def intrinsic_memcpy(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? { // nolint:LINT014 - mutable context matches the intrinsic table signature.
    return LLVMBuildMemCpy(ctx.builder, arguments[0], 1u, arguments[1], 1u, arguments[2])
}

def intrinsic_memmove(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? { // nolint:LINT014 - mutable context matches the intrinsic table signature.
    return LLVMBuildMemMove(ctx.builder, arguments[0], 1u, arguments[1], 1u, arguments[2])
}

def intrinsic_memset8(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    assume opType = expr.arguments[0]._type
    assert(opType.isPointer)
    return LLVMBuildMemSet(ctx.builder, arguments[0], arguments[1], arguments[2], 1u)
}

def build_cmove_nz(var ctx : JitCtx; val : LLVMOpaqueValue?; blk : block) {   // nolint:LINT014 — private helper called from intrinsics that share the table signature
    let cb = LLVMGetInsertBlock(ctx.builder)
    var write = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "write")
    var skip = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "skip")
    var cond = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntNE, val, LLVMConstInt(ctx.types.t_int64, 0ul, 0), "")
    LLVMBuildCondBr(ctx.builder, cond, write, skip)
    LLVMPositionBuilderAtEnd(ctx.builder, write)
    invoke(blk)
    LLVMBuildBr(ctx.builder, skip)
    LLVMPositionBuilderAtEnd(ctx.builder, skip)
}

def build_write_n_values(var ctx : JitCtx; iptr, value, ival, isize : LLVMOpaqueValue?; count : int) {
    var ptr = LLVMBuildLoad2(ctx.builder, LLVMPointerType(ctx.types.LLVMInt4Type(), 0u), iptr, "")
    for (_i in range(count)) {
        var st = LLVMBuildStore(ctx.builder, value, ptr)
        LLVMSetAlignment(st, 4u)
        mark_untyped_access(ctx.ctx, st)
        ptr = LLVMBuildGEP2(ctx.builder, ctx.types.LLVMInt4Type(), ptr, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    }
    LLVMBuildStore(ctx.builder, LLVMBuildSub(ctx.builder, ival, LLVMConstInt(ctx.types.t_int64, uint64(count), 0), ""), isize)
    LLVMBuildStore(ctx.builder, ptr, iptr)
}

def build_memset_128(var ctx : JitCtx; _ptr, value, _size : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var isize = LLVMBuildAlloca(ctx.builder, ctx.types.t_int64, "isize")
    LLVMSetAlignment(isize, 8u)
    LLVMBuildStore(ctx.builder, _size, isize)
    var iptr = LLVMBuildAlloca(ctx.builder, LLVMPointerType(ctx.types.LLVMInt4Type(), 0u), "iptr")
    LLVMSetAlignment(iptr, 8u)
    LLVMBuildStore(ctx.builder, _ptr, iptr)
// if ( size & 1 ) write 1 value
    var ival = LLVMBuildLoad2(ctx.builder, ctx.types.t_int64, isize, "")
    var size_and_1 = LLVMBuildAnd(ctx.builder, ival, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    build_cmove_nz(ctx, size_and_1) {
        build_write_n_values(ctx, iptr, value, ival, isize, 1)
    }
// if ( size & 3 ) write 2 values
    ival = LLVMBuildLoad2(ctx.builder, ctx.types.t_int64, isize, "")
    var size_and_3 = LLVMBuildAnd(ctx.builder, ival, LLVMConstInt(ctx.types.t_int64, 3ul, 0), "")
    build_cmove_nz(ctx, size_and_3) {
        build_write_n_values(ctx, iptr, value, ival, isize, 2)
    }
// if ( size & 7 ) write 4 values
    ival = LLVMBuildLoad2(ctx.builder, ctx.types.t_int64, isize, "")
    var size_and_7 = LLVMBuildAnd(ctx.builder, ival, LLVMConstInt(ctx.types.t_int64, 7ul, 0), "")
    build_cmove_nz(ctx, size_and_7) {
        build_write_n_values(ctx, iptr, value, ival, isize, 4)
    }
// loop body
    let cb = LLVMGetInsertBlock(ctx.builder)
    var loop = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "loop")
    var loop_cont = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "loop_cont")
    var exit = LLVMInsertBasicBlockInContext(ctx.ctx, loop, "exit")
    var izero = LLVMConstInt(ctx.types.t_int64, 0ul, 0)
// loop:
    LLVMBuildBr(ctx.builder, loop)
    LLVMPositionBuilderAtEnd(ctx.builder, loop)
// while size
    ival = LLVMBuildLoad2(ctx.builder, ctx.types.t_int64, isize, "")
    var cond = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntNE, ival, izero, "")
    LLVMBuildCondBr(ctx.builder, cond, loop_cont, exit)
    LLVMPositionBuilderAtEnd(ctx.builder, loop_cont)
// ptr[i] = values
    build_write_n_values(ctx, iptr, value, ival, isize, 8)
// goto loop
    LLVMBuildBr(ctx.builder, loop)
// end:
    LLVMPositionBuilderAtEnd(ctx.builder, exit)
    return ival
}

def build_write_if_cond(ctx : JitCtx; cond, ptr, value : LLVMOpaqueValue?) {
    let cb = LLVMGetInsertBlock(ctx.builder)
    var write = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "write")
    var skip = LLVMInsertBasicBlockInContext(ctx.ctx, cb, "skip")
// if cond
    LLVMBuildCondBr(ctx.builder, cond, write, skip)
// write:
    LLVMPositionBuilderAtEnd(ctx.builder, write)
    mark_untyped_access(ctx.ctx, LLVMBuildStore(ctx.builder, value, ptr))
// *ptr = value
    LLVMBuildBr(ctx.builder, skip)
// skip:
    LLVMPositionBuilderAtEnd(ctx.builder, skip)
}

def intrinsic_memset128(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume opType = expr.arguments[0]._type
    assert(opType.isPointer)
    var size = LLVMBuildZExtOrBitCast(ctx.builder, arguments[2], ctx.types.t_int64, "")
    var ptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(ctx.types.LLVMInt4Type(), 0u), "")
    return build_memset_128(ctx, ptr, arguments[1], size)
}

def build_memset_skip(var ctx : JitCtx; ptr_type : LLVMOpaqueType?; _ptr, val, _size : LLVMOpaqueValue?) {
    var ptr = _ptr
    var size = _size
// cond
    var size_and_1 = LLVMBuildAnd(ctx.builder, size, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    var cond = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntNE, size_and_1, LLVMConstInt(ctx.types.t_int64, 0ul, 0), "")
// if ( size & 1 ) write 1 value
    build_write_if_cond(ctx, cond, ptr, val)
// ptr += (size & 1)
    var ptr_add_1 = LLVMBuildGEP2(ctx.builder, ptr_type, ptr, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    ptr = LLVMBuildSelect(ctx.builder, cond, ptr_add_1, ptr, "")
// size &= ~1
    var size_sub_1 = LLVMBuildSub(ctx.builder, size, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    size = LLVMBuildSelect(ctx.builder, cond, size_sub_1, size, "")
// half size
    size = LLVMBuildLShr(ctx.builder, size, LLVMConstInt(ctx.types.t_int64, 1ul, 0), "")
    return (ptr, size)
}

def build_memset_64(var ctx : JitCtx; ptr_type : LLVMOpaqueType?; _ptr, val, _size : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var ps = build_memset_skip(ctx, ptr_type, _ptr, val, _size)
    var ptr = LLVMBuildPointerCast(ctx.builder, ps._0, LLVMPointerType(ctx.types.LLVMInt4Type(), 0u), "")
    var size = ps._1
    var value = LLVMGetUndef(LLVMVectorType(ctx.types.t_int64, 2u))
    value = LLVMBuildInsertElement(ctx.builder, value, val, ctx.types.ConstI32(0), "")
    value = LLVMBuildInsertElement(ctx.builder, value, val, ctx.types.ConstI32(1), "")
    value = LLVMBuildBitCast(ctx.builder, value, ctx.types.LLVMInt4Type(), "")
    return build_memset_128(ctx, ptr, value, size)
}

def intrinsic_memset64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var size = LLVMBuildZExtOrBitCast(ctx.builder, arguments[2], ctx.types.t_int64, "")
    var ptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(ctx.types.t_int64, 0u), "")
    return build_memset_64(ctx, ctx.types.t_int64, ptr, arguments[1], size)
}

def build_memset_32(var ctx : JitCtx; ptr_type : LLVMOpaqueType?; _ptr, val, _size : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var ps = build_memset_skip(ctx, ptr_type, _ptr, val, _size)
    var ptr = LLVMBuildPointerCast(ctx.builder, ps._0, LLVMPointerType(ctx.types.t_int64, 0u), "")
    var size = ps._1
    var value = LLVMBuildZExtOrBitCast(ctx.builder, val, ctx.types.t_int64, "")
    value = LLVMBuildOr(ctx.builder, value, LLVMBuildShl(ctx.builder, value, LLVMConstInt(ctx.types.t_int64, 32ul, 0), ""), "")
    return build_memset_64(ctx, ctx.types.t_int64, ptr, value, size)
}

def intrinsic_memset32(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var size = LLVMBuildZExtOrBitCast(ctx.builder, arguments[2], ctx.types.t_int64, "")
    var ptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(ctx.types.t_int32, 0u), "")
    return build_memset_32(ctx, ctx.types.t_int32, ptr, arguments[1], size)
}

def build_memset_16(var ctx : JitCtx; ptr_type : LLVMOpaqueType?; _ptr, val, _size : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var ps = build_memset_skip(ctx, ptr_type, _ptr, val, _size)
    var ptr = LLVMBuildPointerCast(ctx.builder, ps._0, LLVMPointerType(ctx.types.t_int32, 0u), "")
    var size = ps._1
    var value = LLVMBuildZExtOrBitCast(ctx.builder, val, ctx.types.t_int32, "")
    value = LLVMBuildOr(ctx.builder, value, LLVMBuildShl(ctx.builder, value, ctx.types.ConstI32(16),
        ""), "")
    return build_memset_32(ctx, ctx.types.t_int32, ptr, value, size)
}

def intrinsic_memset16(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var size = LLVMBuildZExtOrBitCast(ctx.builder, arguments[2], ctx.types.t_int64, "")
    var ptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(ctx.types.t_int16, 0u), "")
    return build_memset_16(ctx, ctx.types.t_int16, ptr, arguments[1], size)
}

// Emitters for f16_cvt::f16_to_f32 / f32_to_f16 (gate: g_f16_cvt_intrin_lookup — aarch64, or x64
// with F16C). The half IR lowers to scalar fcvt / vcvtph2ps+vcvtps2ph and the loop vectorizer widens
// it to the packed forms. NaN caveat (documented at the f16_cvt module): hardware quietens sNaN and
// keeps payloads where the daslang fallback flattens f32->f16 NaN to sign|0x7E00 — both stay NaN.
def intrinsic_f16_to_f32(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    let h16 = LLVMBuildTrunc(ctx.builder, arguments[0], ctx.types.t_int16, "")
    let hval = LLVMBuildBitCast(ctx.builder, h16, LLVMHalfTypeInContext(ctx.ctx), "")
    return LLVMBuildFPExt(ctx.builder, hval, ctx.types.t_float, "f16_to_f32")
}

[arch(at = "../ARCHITECTURE_TARGET_FEATURES.md#wasm-lowerings")]
def intrinsic_f16_to_f32_soft(var ctx : JitCtx; _expr : ExprCallFunc?;  // nolint:LINT014 - tables
                              arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let i32 = ctx.types.t_int32
    let f32 = ctx.types.t_float
    let h = arguments[0]
    let mag = LLVMBuildAnd(ctx.builder, h, LLVMConstInt(i32, 0x7FFFul, 0), "")
    let wide = LLVMBuildShl(ctx.builder, mag, LLVMConstInt(i32, 13ul, 0), "")
    let two112 = LLVMConstReal(f32, 5192296858534827628530496329220096.0lf)
    let scaled = LLVMBuildFMul(ctx.builder, LLVMBuildBitCast(ctx.builder, wide, f32, ""),
        two112, "")
    let subnormal = LLVMBuildFMul(ctx.builder, LLVMBuildSIToFP(ctx.builder, mag, f32, ""),
        LLVMConstReal(f32, 0.000000059604644775390625lf), "")
    let isSubnormal = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntULT, mag,
        LLVMConstInt(i32, 0x400ul, 0), "")
    let finite = LLVMBuildSelect(ctx.builder, isSubnormal, subnormal, scaled, "")
    let bits = LLVMBuildBitCast(ctx.builder, finite, i32, "")
    let infOrNan = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntUGE, mag,
        LLVMConstInt(i32, 0x7C00ul, 0), "")
    let ones = LLVMBuildOr(ctx.builder, wide, LLVMConstInt(i32, 0x7F800000ul, 0), "")
    let body = LLVMBuildSelect(ctx.builder, infOrNan, ones, bits, "")
    let sign = LLVMBuildShl(ctx.builder,
        LLVMBuildAnd(ctx.builder, h, LLVMConstInt(i32, 0x8000ul, 0), ""),
        LLVMConstInt(i32, 16ul, 0), "")
    return LLVMBuildBitCast(ctx.builder, LLVMBuildOr(ctx.builder, body, sign, ""),
        f32, "f16_to_f32")
}

def intrinsic_f32_to_f16(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {   // nolint:LINT014 — table-uniform signature required by g_intrin_lookup
    let hval = LLVMBuildFPTrunc(ctx.builder, arguments[0], LLVMHalfTypeInContext(ctx.ctx), "")
    let h16 = LLVMBuildBitCast(ctx.builder, hval, ctx.types.t_int16, "")
    return LLVMBuildZExt(ctx.builder, h16, ctx.types.t_int32, "f32_to_f16")
}

// aarch64_neon::sdot4(acc:int4; w,x:int8 const?):int4 — one @llvm.aarch64.neon.sdot: 16 int8·int8
// MACs into the 4 lanes of `acc`, exact int32 accumulate, NO horizontal reduce (the per-block addv
// is what drains the auto-vectorized path). Pointers arrive PRE-offset — just unaligned v16i8 loads.
def intrinsic_sdot4(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var wptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v16i8, 0u), "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var wvec = LLVMBuildLoad2(ctx.builder, v16i8, wptr, "")
    LLVMSetAlignment(wvec, 1u)
    var xvec = LLVMBuildLoad2(ctx.builder, v16i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
    var declTypes <- [v4i32, v16i8]                 // sdot is overloaded on result + operand vector types
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.sdot (non-ARM target?)")
        return null
    }
    var fnArgTypes <- [v4i32, v16i8, v16i8]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    var callArgs <- [arguments[0], wvec, xvec]
    return LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "sdot4")
}

// aarch64_neon::sdot4_laneq(acc:int4; w,x:int8 const?; lane:int):int4 — the lane-indexed SDOT:
// `w` is 4 interleaved weight rows, and `x`'s 32-bit group `lane` is splatted across all 4 lanes
// via the i32-view shufflevector the AArch64 backend folds into the `Vm.4b[lane]` indexed sdot
// form. No addv: each accumulator lane is a distinct output row.
def intrinsic_sdot4_laneq(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var wptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v16i8, 0u), "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var wvec = LLVMBuildLoad2(ctx.builder, v16i8, wptr, "")
    LLVMSetAlignment(wvec, 1u)
    var xvec = LLVMBuildLoad2(ctx.builder, v16i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    // lane is baked into the shuffle mask (the indexed SDOT has no runtime-lane form), and the
    // function is public — reject non-constant / out-of-range rather than assert or miscompile
    if (LLVMIsAConstantInt(arguments[3]) == null) {
        failed_E(_expr, "aarch64_neon::sdot4_laneq: lane must be a compile-time constant")
        return null
    }
    let lane = int(LLVMConstIntGetZExtValue(arguments[3]))
    if (lane < 0 || lane > 3) {
        failed_E(_expr, "aarch64_neon::sdot4_laneq: lane must be in 0..3")
        return null
    }
    var xi32 = LLVMBuildBitCast(ctx.builder, xvec, v4i32, "")
    var xspl = LLVMBuildShuffleVector(ctx.builder, ctx.types, xi32, xi32, [lane, lane, lane, lane], "xlane")
    var xbcast = LLVMBuildBitCast(ctx.builder, xspl, v16i8, "")
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
    var declTypes <- [v4i32, v16i8]
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.sdot (non-ARM target?)")
        return null
    }
    var fnArgTypes <- [v4i32, v16i8, v16i8]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    var callArgs <- [arguments[0], wvec, xbcast]
    return LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "sdot4_laneq")
}

// aarch64_neon::sdot4_w — sdot4 with the weight operand as a VALUE (a tbl16_lo/tbl16_hi result,
// bitcast v4i32->v16i8 in-register), so LUT-dequantized weights feed SDOT with no memory round-trip.
def intrinsic_sdot4_w(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var wvec = LLVMBuildBitCast(ctx.builder, arguments[1], v16i8, "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var xvec = LLVMBuildLoad2(ctx.builder, v16i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
    var declTypes <- [v4i32, v16i8]
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.sdot (non-ARM target?)")
        return null
    }
    var fnArgTypes <- [v4i32, v16i8, v16i8]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    var callArgs <- [arguments[0], wvec, xvec]
    return LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "sdot4_w")
}

// aarch64_neon::smmla (i8mm gate): a and b are each a 2x8 int8 matrix (rows 0/1 at bytes 0..7 /
// 8..15); the 2x2 int32 product a*bT accumulates into `acc` laid out [a0b0, a0b1, a1b0, a1b1] —
// 32 int8 MACs per instruction (2x sdot4), no horizontal reduce.
def intrinsic_smmla(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var aptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v16i8, 0u), "")
    var bptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var avec = LLVMBuildLoad2(ctx.builder, v16i8, aptr, "")
    LLVMSetAlignment(avec, 1u)
    var bvec = LLVMBuildLoad2(ctx.builder, v16i8, bptr, "")
    LLVMSetAlignment(bvec, 1u)
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.smmla")
    var declTypes <- [v4i32, v16i8]                 // smmla is overloaded on result + operand vector types
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.smmla (non-ARM / no i8mm target?)")
        return null
    }
    var fnArgTypes2 <- [v4i32, v16i8, v16i8]
    var fnTy2 = LLVMFunctionType(v4i32, fnArgTypes2)
    var callArgs <- [arguments[0], avec, bvec]
    return LLVMBuildCall2(ctx.builder, fnTy2, decl, callArgs, "smmla")
}

// aarch64_neon::sdot4_laneq_w — sdot4_laneq with the interleaved weight operand as a VALUE
// (bitcast in-register, as in sdot4_w); lane splat and const-lane contract as in sdot4_laneq.
def intrinsic_sdot4_laneq_w(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var wvec = LLVMBuildBitCast(ctx.builder, arguments[1], v16i8, "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var xvec = LLVMBuildLoad2(ctx.builder, v16i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    if (LLVMIsAConstantInt(arguments[3]) == null) {
        failed_E(_expr, "aarch64_neon::sdot4_laneq_w: lane must be a compile-time constant")
        return null
    }
    let lane = int(LLVMConstIntGetZExtValue(arguments[3]))
    if (lane < 0 || lane > 3) {
        failed_E(_expr, "aarch64_neon::sdot4_laneq_w: lane must be in 0..3")
        return null
    }
    var xi32 = LLVMBuildBitCast(ctx.builder, xvec, v4i32, "")
    var xspl = LLVMBuildShuffleVector(ctx.builder, ctx.types, xi32, xi32, [lane, lane, lane, lane], "xlane")
    var xbcast = LLVMBuildBitCast(ctx.builder, xspl, v16i8, "")
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
    var declTypes <- [v4i32, v16i8]
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.sdot (non-ARM target?)")
        return null
    }
    var fnArgTypes <- [v4i32, v16i8, v16i8]
    var fnTy = LLVMFunctionType(v4i32, fnArgTypes)
    var callArgs <- [arguments[0], wvec, xbcast]
    return LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "sdot4_laneq_w")
}

// v16i8 splat of a small constant (AND mask / shift amount for the nibble ops)
def private splat_v16i8(ctx : JitCtx; v : int) : LLVMOpaqueValue? {
    var elems <- [for (_i in range(16)); LLVMConstInt(ctx.types.t_int8, uint64(v), 0)]
    return LLVMConstVector(array_data_ptr(elems), 16u)
}

// v32i8 twin (the mx4_dequant64 two-block nibble ops)
def private splat_v32i8(ctx : JitCtx; v : int) : LLVMOpaqueValue? {
    var elems <- [for (_i in range(32)); LLVMConstInt(ctx.types.t_int8, uint64(v), 0)]
    return LLVMConstVector(array_data_ptr(elems), 32u)
}

// aarch64_neon::tbl16_lo / tbl16_hi — one @llvm.aarch64.neon.tbl1 nibble-LUT lookup; the int8
// result is bitcast to v4i32 so it flows as a das int4 straight into sdot4_w. The masked/shifted
// index is always 0..15, so TBL's out-of-range-to-zero path never fires.
def intrinsic_tbl16(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var tptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(v16i8, 0u), "")
    var nptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v16i8, 0u), "")
    var tvec = LLVMBuildLoad2(ctx.builder, v16i8, tptr, "")
    LLVMSetAlignment(tvec, 1u)
    var nvec = LLVMBuildLoad2(ctx.builder, v16i8, nptr, "")
    LLVMSetAlignment(nvec, 1u)
    var idx : LLVMOpaqueValue?
    if (_expr.func.name == "tbl16_lo") {
        idx = LLVMBuildAnd(ctx.builder, nvec, splat_v16i8(ctx, 15), "nib.lo")
    } else {
        idx = LLVMBuildLShr(ctx.builder, nvec, splat_v16i8(ctx, 4), "nib.hi")
    }
    let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.tbl1")
    var declTypes <- [v16i8]
    var decl = LLVMGetIntrinsicDeclaration(g_mod, id, declTypes)
    if (decl == null) {
        failed_E(_expr, "missing intrinsic llvm.aarch64.neon.tbl1 (non-ARM target?)")
        return null
    }
    var fnArgTypes <- [v16i8, v16i8]
    var fnTy = LLVMFunctionType(v16i8, fnArgTypes)
    var callArgs <- [tvec, idx]
    var tbl = LLVMBuildCall2(ctx.builder, fnTy, decl, callArgs, "tbl16")
    return LLVMBuildBitCast(ctx.builder, tbl, v4i32, "")
}

// x64_avx::dot4 — intrinsic_sdot4's contract on pre-VNNI x86, which has no s8xs8 dot, via the
// exact sign trick: uw = |w| as u8 (@llvm.abs poison-off, so |-128| wraps to bit pattern 0x80 =
// u8 128), sx = PSIGNB(x, w) (x with w's sign, 0 where w is 0), PMADDUBSW(uw, sx) sums u8xs8
// pairs into v8i16 — saturating, but it cannot fire: the dot4 precondition |x| <= 127 bounds every
// pair sum by 128*127*2 = 32512 < 32767 — then PMADDWD(pairs, 1) sums i16 pairs exactly into v4i32.
def intrinsic_dot4_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v8i16 = LLVMVectorType(ctx.types.t_int16, 8u)
    let v4i32 = ctx.types.LLVMInt4Type()
    var wptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v16i8, 0u), "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v16i8, 0u), "")
    var wvec = LLVMBuildLoad2(ctx.builder, v16i8, wptr, "")
    LLVMSetAlignment(wvec, 1u)
    var xvec = LLVMBuildLoad2(ctx.builder, v16i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    // uw = |w| — generic @llvm.abs.v16i8 (lowers to PABSB); is_int_min_poison = false keeps -128 defined
    var absTypes <- [v16i8]
    var abs_decl = LLVMGetIntrinsicDeclaration(g_mod, intrinsic_id("llvm.abs"), absTypes)
    var absArgTypes <- [v16i8, ctx.types.t_int1]
    var absTy = LLVMFunctionType(v16i8, absArgTypes)
    var absArgs <- [wvec, ctx.types.ConstI1(false)]
    var uw = LLVMBuildCall2(ctx.builder, absTy, abs_decl, absArgs, "dot4.absw")
    // sx = PSIGNB(x, w)
    let psign_id = LLVMLookupIntrinsicID("llvm.x86.ssse3.psign.b.128")
    var noTypes : array<LLVMOpaqueType?>
    var psign_decl = LLVMGetIntrinsicDeclaration(g_mod, psign_id, noTypes)
    if (psign_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.ssse3.psign.b.128 (non-x64 target?)")
        return null
    }
    var b2Types <- [v16i8, v16i8]
    var psignTy = LLVMFunctionType(v16i8, b2Types)
    var psignArgs <- [xvec, wvec]
    var sx = LLVMBuildCall2(ctx.builder, psignTy, psign_decl, psignArgs, "dot4.signx")
    // pairs = PMADDUBSW(uw, sx) : v8i16
    let madd_id = LLVMLookupIntrinsicID("llvm.x86.ssse3.pmadd.ub.sw.128")
    var madd_decl = LLVMGetIntrinsicDeclaration(g_mod, madd_id, noTypes)
    if (madd_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.ssse3.pmadd.ub.sw.128 (non-x64 target?)")
        return null
    }
    var maddTy = LLVMFunctionType(v8i16, b2Types)
    var maddArgs <- [uw, sx]
    var pairs = LLVMBuildCall2(ctx.builder, maddTy, madd_decl, maddArgs, "dot4.pairs")
    // quads = PMADDWD(pairs, splat(1)) : v4i32
    let maddwd_id = LLVMLookupIntrinsicID("llvm.x86.sse2.pmadd.wd")
    var maddwd_decl = LLVMGetIntrinsicDeclaration(g_mod, maddwd_id, noTypes)
    if (maddwd_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.sse2.pmadd.wd (non-x64 target?)")
        return null
    }
    let one16 = ctx.types.ConstI16(int16(1))
    var oneElems <- [one16, one16, one16, one16, one16, one16, one16, one16]
    var ones = LLVMConstVector(array_data_ptr(oneElems), uint(length(oneElems)))
    var w2Types <- [v8i16, v8i16]
    var maddwdTy = LLVMFunctionType(v4i32, w2Types)
    var maddwdArgs <- [pairs, ones]
    var quads = LLVMBuildCall2(ctx.builder, maddwdTy, maddwd_decl, maddwdArgs, "dot4.quads")
    return LLVMBuildAdd(ctx.builder, arguments[0], quads, "dot4")
}

// x64_avx::dot32 — the 256-bit dot4: one full Q8_0 block per call, dot4's exact sign-trick chain
// on ymm, then the v8i32 quads fold to int4 by adding the high 128-bit half onto the low. Lane j
// therefore sums quads j and j+4 — exactly the daslang fallback's grouping, so both paths agree
// bit for bit. Saturation analysis is dot4's, unchanged.
def intrinsic_dot32_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var folded = emit_dot32_folded(ctx, _expr, arguments[1], arguments[2], false)
    if (folded == null) {
        return null
    }
    return LLVMBuildAdd(ctx.builder, arguments[0], folded, "dot32")
}

// Emitter for x64_avx::dot32_vnni (gated by g_x64_vnni256_intrin_lookup): dot32's chain and fold
// with the VPMADDUBSW+VPMADDWD pair replaced by ONE VPDPBUSD — identical exact int4 result.
def intrinsic_dot32_vnni_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var folded = emit_dot32_folded(ctx, _expr, arguments[1], arguments[2], true)
    if (folded == null) {
        return null
    }
    return LLVMBuildAdd(ctx.builder, arguments[0], folded, "dot32_vnni")
}

// x64_avx::dot32_ps — dot32's exact chain and fold, then int->float convert (partials bounded
// < 2^24, so exact), scale-multiply, accumulate. Lane for lane the daslang fallback under strict
// FP; _jit_fast_math may contract the mul+add, the same laxity as every float kernel.
def intrinsic_dot32_ps_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var folded = emit_dot32_folded(ctx, _expr, arguments[1], arguments[2], false)
    if (folded == null) {
        return null
    }
    let v4f32 = LLVMVectorType(ctx.types.t_float, 4u)
    var fp = LLVMBuildSIToFP(ctx.builder, folded, v4f32, "dot32ps.cvt")
    var sv = LLVMGetUndef(v4f32)
    sv = LLVMBuildInsertElement(ctx.builder, sv, arguments[3], ctx.types.ConstI32(0), "")
    sv = LLVMBuildShuffleVector(ctx.builder, ctx.types, sv, sv, [0, 0, 0, 0], "dot32ps.splat")
    var scaled = LLVMBuildFMul(ctx.builder, fp, sv, "dot32ps.scale")
    return LLVMBuildFAdd(ctx.builder, arguments[0], scaled, "dot32_ps")
}

// x64_avx::dot32_acc8 — dot32's exact chain WITHOUT the fold: the 8 quads convert to float
// (exact, < 2^24), scale, and accumulate into the caller's 8-float memory accumulator (LICM
// promotes it to a ymm across a block loop — the llama.cpp vec_dot shape: no per-block fold or
// hsum, ONE reduce per row in the caller). The das call is void — the non-null return only marks
// "intrinsic emitted" for make_call.
def intrinsic_dot32_acc8_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot32_acc8(ctx, _expr, arguments, false)

// Emitter for x64_avx::dot32_acc8_vnni (gated by g_x64_vnni256_intrin_lookup): the acc8 shape with
// the quads from ONE VPDPBUSD — identical exact quads, identical float tail.
def intrinsic_dot32_acc8_vnni_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot32_acc8(ctx, _expr, arguments, true)

def emit_dot32_acc8(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>; use_vnni : bool) : LLVMOpaqueValue? {
    var quads = emit_dot32_quads(ctx, _expr, arguments[1], arguments[2], use_vnni)
    if (quads == null) {
        return null
    }
    let v8f32 = LLVMVectorType(ctx.types.t_float, 8u)
    var accPtr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(v8f32, 0u), "")
    var accVec = LLVMBuildLoad2(ctx.builder, v8f32, accPtr, "acc8.load")
    LLVMSetAlignment(accVec, 4u)
    var fp = LLVMBuildSIToFP(ctx.builder, quads, v8f32, "acc8.cvt")
    var sv = LLVMGetUndef(v8f32)
    sv = LLVMBuildInsertElement(ctx.builder, sv, arguments[3], ctx.types.ConstI32(0), "")
    sv = LLVMBuildShuffleVector(ctx.builder, ctx.types, sv, sv, [0, 0, 0, 0, 0, 0, 0, 0], "acc8.splat")
    var scaled = LLVMBuildFMul(ctx.builder, fp, sv, "acc8.scale")
    var sum = LLVMBuildFAdd(ctx.builder, accVec, scaled, "acc8.sum")
    var wrt = LLVMBuildStore(ctx.builder, sum, accPtr)
    LLVMSetAlignment(wrt, 4u)
    return sum
}

// x64_avx::dot32_mx4 — LUT dequant in-register (emit_mx4_dequant_v), then dot32's exact chain +
// fold on the dequantized bytes (|lut| <= 12 bounds PMADDUBSW pair sums to 3072 — no saturation).
// Integer arithmetic throughout, so this and the daslang fallback agree bit for bit.
def intrinsic_dot32_mx4_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot32_mx4(ctx, _expr, arguments, false)

// Emitter for x64_avx::dot32_mx4_vnni (gated by g_x64_vnni256_intrin_lookup): the mx4 LUT dequant
// unchanged, the dot step as ONE VPDPBUSD — identical exact int4 result.
def intrinsic_dot32_mx4_vnni_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot32_mx4(ctx, _expr, arguments, true)

def emit_dot32_mx4(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>; use_vnni : bool) : LLVMOpaqueValue? {
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    var wvec = emit_mx4_dequant_v(ctx, _expr, arguments[1], arguments[2])
    if (wvec == null) {
        return null
    }
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[3], LLVMPointerType(v32i8, 0u), "")
    var xvec = LLVMBuildLoad2(ctx.builder, v32i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    var quads = emit_dot32_quads_v(ctx, _expr, wvec, xvec, use_vnni)
    if (quads == null) {
        return null
    }
    var qlo = LLVMBuildShuffleVector(ctx.builder, ctx.types, quads, quads, [0, 1, 2, 3], "mx4.lo")
    var qhi = LLVMBuildShuffleVector(ctx.builder, ctx.types, quads, quads, [4, 5, 6, 7], "mx4.hi")
    var folded = LLVMBuildAdd(ctx.builder, qlo, qhi, "mx4.fold")
    return LLVMBuildAdd(ctx.builder, arguments[0], folded, "dot32_mx4")
}

// x64_avx::mx4_dequant32 — the same in-register LUT dequant, stored as one 32-byte write instead
// of feeding the dot chain (fills the mx4 batch kernels' Q8 strip scratch — ~8x fewer ops than the
// scalar loop). Void das call — the non-null return only marks "intrinsic emitted" for make_call.
def intrinsic_mx4_dequant32_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    var wvec = emit_mx4_dequant_v(ctx, _expr, arguments[0], arguments[1])
    if (wvec == null) {
        return null
    }
    var dptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v32i8, 0u), "")
    var wrt = LLVMBuildStore(ctx.builder, wvec, dptr)
    LLVMSetAlignment(wrt, 1u)
    return wvec
}

// The shared MXFP4 LUT-dequant front end: lo/hi nibble indices concat to v32i8 [lo | hi], looked
// up with ONE VPSHUFB against the LUT broadcast to both 128-bit lanes — indices are 0..15 with
// bit 7 clear, so PSHUFB's zeroing path never fires and its per-128-bit-lane semantics match the
// [lo | hi] layout exactly. Returns the dequantized v32i8, or null after failed_E.
def emit_mx4_dequant_v(var ctx : JitCtx; _expr : ExprCallFunc?; lutArg, wnArg : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    var tptr = LLVMBuildPointerCast(ctx.builder, lutArg, LLVMPointerType(v16i8, 0u), "")
    var nptr = LLVMBuildPointerCast(ctx.builder, wnArg, LLVMPointerType(v16i8, 0u), "")
    var tvec = LLVMBuildLoad2(ctx.builder, v16i8, tptr, "mx4.lut")
    LLVMSetAlignment(tvec, 1u)
    var nvec = LLVMBuildLoad2(ctx.builder, v16i8, nptr, "mx4.nib")
    LLVMSetAlignment(nvec, 1u)
    var lo = LLVMBuildAnd(ctx.builder, nvec, splat_v16i8(ctx, 15), "mx4.nib.lo")
    var hi = LLVMBuildLShr(ctx.builder, nvec, splat_v16i8(ctx, 4), "mx4.nib.hi")
    var idx = LLVMBuildShuffleVector(ctx.builder, ctx.types, lo, hi,
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
         16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31], "mx4.idx")
    var tbl = LLVMBuildShuffleVector(ctx.builder, ctx.types, tvec, tvec,
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
         0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], "mx4.tbl")
    // w = VPSHUFB(tbl, idx) : v32i8 — both 128-bit lanes index the same 16 LUT bytes
    let shuf_id = LLVMLookupIntrinsicID("llvm.x86.avx2.pshuf.b")
    var noTypes : array<LLVMOpaqueType?>
    var shuf_decl = LLVMGetIntrinsicDeclaration(g_mod, shuf_id, noTypes)
    if (shuf_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.avx2.pshuf.b (non-x64 target?)")
        return null
    }
    var b2Types <- [v32i8, v32i8]
    var shufTy = LLVMFunctionType(v32i8, b2Types)
    var shufArgs <- [tbl, idx]
    return LLVMBuildCall2(ctx.builder, shufTy, shuf_decl, shufArgs, "mx4.w")
}

// dot32's folded partials: emit_dot32_quads + the v8i32 → v4i32 fold (high 128-bit half added onto
// the low — VEXTRACTI128 + VPADDD). Lane j = quads j + j+4. Null propagates from the core.
def emit_dot32_folded(var ctx : JitCtx; _expr : ExprCallFunc?; wArg, xArg : LLVMOpaqueValue?; use_vnni : bool) : LLVMOpaqueValue? {
    var quads = emit_dot32_quads(ctx, _expr, wArg, xArg, use_vnni)
    if (quads == null) {
        return null
    }
    var lo = LLVMBuildShuffleVector(ctx.builder, ctx.types, quads, quads, [0, 1, 2, 3], "dot32.lo")
    var hi = LLVMBuildShuffleVector(ctx.builder, ctx.types, quads, quads, [4, 5, 6, 7], "dot32.hi")
    return LLVMBuildAdd(ctx.builder, lo, hi, "dot32.fold")
}

// The shared dot32 core: loads + sign-trick chain to the raw v8i32 quads (quad j = the dot of bytes
// 4j..4j+3), NO fold. Returns the quads, or null after failed_E on a missing target intrinsic.
def emit_dot32_quads(var ctx : JitCtx; _expr : ExprCallFunc?; wArg, xArg : LLVMOpaqueValue?; use_vnni : bool) : LLVMOpaqueValue? {
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    var wptr = LLVMBuildPointerCast(ctx.builder, wArg, LLVMPointerType(v32i8, 0u), "")
    var xptr = LLVMBuildPointerCast(ctx.builder, xArg, LLVMPointerType(v32i8, 0u), "")
    var wvec = LLVMBuildLoad2(ctx.builder, v32i8, wptr, "")
    LLVMSetAlignment(wvec, 1u)
    var xvec = LLVMBuildLoad2(ctx.builder, v32i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    return emit_dot32_quads_v(ctx, _expr, wvec, xvec, use_vnni)
}

// The dot32 sign-trick chain on already-materialized v32i8 VALUES (w may be an in-register
// dequant result). use_vnni replaces the VPMADDUBSW+VPMADDWD pair with ONE VPDPBUSD — identical
// exact quads, no 16-bit intermediate — reached only through the vnni gate. Returns the raw v8i32
// quads (quad j = the dot of bytes 4j..4j+3), or null after failed_E.
def emit_dot32_quads_v(var ctx : JitCtx; _expr : ExprCallFunc?; wvec, xvec : LLVMOpaqueValue?; use_vnni : bool) : LLVMOpaqueValue? {
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    let v16i16 = LLVMVectorType(ctx.types.t_int16, 16u)
    let v8i32 = LLVMVectorType(ctx.types.t_int32, 8u)
    // uw = |w| — generic @llvm.abs.v32i8 (lowers to VPABSB ymm); is_int_min_poison = false keeps -128 defined
    var absTypes <- [v32i8]
    var abs_decl = LLVMGetIntrinsicDeclaration(g_mod, intrinsic_id("llvm.abs"), absTypes)
    var absArgTypes <- [v32i8, ctx.types.t_int1]
    var absTy = LLVMFunctionType(v32i8, absArgTypes)
    var absArgs <- [wvec, ctx.types.ConstI1(false)]
    var uw = LLVMBuildCall2(ctx.builder, absTy, abs_decl, absArgs, "dot32.absw")
    // sx = VPSIGNB(x, w)
    let psign_id = LLVMLookupIntrinsicID("llvm.x86.avx2.psign.b")
    var noTypes : array<LLVMOpaqueType?>
    var psign_decl = LLVMGetIntrinsicDeclaration(g_mod, psign_id, noTypes)
    if (psign_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.avx2.psign.b (non-x64 target?)")
        return null
    }
    var b2Types <- [v32i8, v32i8]
    var psignTy = LLVMFunctionType(v32i8, b2Types)
    var psignArgs <- [xvec, wvec]
    var sx = LLVMBuildCall2(ctx.builder, psignTy, psign_decl, psignArgs, "dot32.signx")
    if (use_vnni) {
        // quads = VPDPBUSD(0, uw, sx) : v8i32 — the whole u8×s8 quad dot in one instruction
        let dp_id = LLVMLookupIntrinsicID("llvm.x86.avx512.vpdpbusd.256")
        var dp_decl = LLVMGetIntrinsicDeclaration(g_mod, dp_id, noTypes)
        if (dp_decl == null) {
            failed_E(_expr, "missing intrinsic llvm.x86.avx512.vpdpbusd.256 (non-x64 target?)")
            return null
        }
        var dpArgTypes <- [v8i32, v32i8, v32i8]
        var dpTy = LLVMFunctionType(v8i32, dpArgTypes)
        var dpArgs <- [LLVMConstNull(v8i32), uw, sx]
        return LLVMBuildCall2(ctx.builder, dpTy, dp_decl, dpArgs, "dot32.quads")
    }
    // pairs = VPMADDUBSW(uw, sx) : v16i16
    let madd_id = LLVMLookupIntrinsicID("llvm.x86.avx2.pmadd.ub.sw")
    var madd_decl = LLVMGetIntrinsicDeclaration(g_mod, madd_id, noTypes)
    if (madd_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.avx2.pmadd.ub.sw (non-x64 target?)")
        return null
    }
    var maddTy = LLVMFunctionType(v16i16, b2Types)
    var maddArgs <- [uw, sx]
    var pairs = LLVMBuildCall2(ctx.builder, maddTy, madd_decl, maddArgs, "dot32.pairs")
    // quads = VPMADDWD(pairs, splat(1)) : v8i32
    let maddwd_id = LLVMLookupIntrinsicID("llvm.x86.avx2.pmadd.wd")
    var maddwd_decl = LLVMGetIntrinsicDeclaration(g_mod, maddwd_id, noTypes)
    if (maddwd_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.avx2.pmadd.wd (non-x64 target?)")
        return null
    }
    let one16 = ctx.types.ConstI16(int16(1))
    var oneElems <- [one16, one16, one16, one16, one16, one16, one16, one16,
                     one16, one16, one16, one16, one16, one16, one16, one16]
    var ones = LLVMConstVector(array_data_ptr(oneElems), uint(length(oneElems)))
    var w2Types <- [v16i16, v16i16]
    var maddwdTy = LLVMFunctionType(v8i32, w2Types)
    var maddwdArgs <- [pairs, ones]
    return LLVMBuildCall2(ctx.builder, maddwdTy, maddwd_decl, maddwdArgs, "dot32.quads")
}

def intrinsic_dot64_acc16_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot64_acc16(ctx, _expr, arguments, false)

def intrinsic_dot64_acc16_vnni_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    emit_dot64_acc16(ctx, _expr, arguments, true)

// Core for x64_avx::dot64_acc16 / _vnni: TWO Q8 blocks per call on zmm. There is no VPSIGNB at
// 512 bits, so sign application is compare+negate+select — w==0 lanes keep x instead of zeroing,
// but they multiply |w| = 0 anyway, so the quads are unchanged. use_vnni swaps the madd pair for
// ONE VPDPBUSD (saturation headroom is dot32's, unchanged). The quads convert to float (exact,
// < 2^24) and accumulate against the [s0 x8 | s1 x8] scale vector into the caller's 16-float
// memory accumulator. Void das call — the non-null return only marks "intrinsic emitted".
def emit_dot64_acc16(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>; use_vnni : bool) : LLVMOpaqueValue? {
    let v64i8 = LLVMVectorType(ctx.types.t_int8, 64u)
    let v32i16 = LLVMVectorType(ctx.types.t_int16, 32u)
    let v16i32 = LLVMVectorType(ctx.types.t_int32, 16u)
    let v16f32 = LLVMVectorType(ctx.types.t_float, 16u)
    var wptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v64i8, 0u), "")
    var xptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v64i8, 0u), "")
    var wvec = LLVMBuildLoad2(ctx.builder, v64i8, wptr, "")
    LLVMSetAlignment(wvec, 1u)
    var xvec = LLVMBuildLoad2(ctx.builder, v64i8, xptr, "")
    LLVMSetAlignment(xvec, 1u)
    // uw = |w| — generic @llvm.abs.v64i8 (lowers to VPABSB zmm); is_int_min_poison = false keeps -128 defined
    var absTypes <- [v64i8]
    var abs_decl = LLVMGetIntrinsicDeclaration(g_mod, intrinsic_id("llvm.abs"), absTypes)
    var absArgTypes <- [v64i8, ctx.types.t_int1]
    var absTy = LLVMFunctionType(v64i8, absArgTypes)
    var absArgs <- [wvec, ctx.types.ConstI1(false)]
    var uw = LLVMBuildCall2(ctx.builder, absTy, abs_decl, absArgs, "dot64.absw")
    // sx = x with w's sign (no zeroing — see above): select(w < 0, -x, x)
    var zero64 = LLVMConstNull(v64i8)
    var wneg = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntSLT, wvec, zero64, "dot64.wneg")
    var xneg = LLVMBuildSub(ctx.builder, zero64, xvec, "dot64.negx")
    var sx = LLVMBuildSelect(ctx.builder, wneg, xneg, xvec, "dot64.signx")
    var quads : LLVMOpaqueValue?
    var noTypes : array<LLVMOpaqueType?>
    if (use_vnni) {
        // quads = VPDPBUSD(0, uw, sx) : v16i32
        let dp_id = LLVMLookupIntrinsicID("llvm.x86.avx512.vpdpbusd.512")
        var dp_decl = LLVMGetIntrinsicDeclaration(g_mod, dp_id, noTypes)
        if (dp_decl == null) {
            failed_E(_expr, "missing intrinsic llvm.x86.avx512.vpdpbusd.512 (non-x64 target?)")
            return null
        }
        var dpArgTypes <- [v16i32, v64i8, v64i8]
        var dpTy = LLVMFunctionType(v16i32, dpArgTypes)
        var dpArgs <- [LLVMConstNull(v16i32), uw, sx]
        quads = LLVMBuildCall2(ctx.builder, dpTy, dp_decl, dpArgs, "dot64.quads")
    } else {
        // pairs = VPMADDUBSW(uw, sx) : v32i16 ; quads = VPMADDWD(pairs, splat(1)) : v16i32
        let madd_id = LLVMLookupIntrinsicID("llvm.x86.avx512.pmaddubs.w.512")
        var madd_decl = LLVMGetIntrinsicDeclaration(g_mod, madd_id, noTypes)
        if (madd_decl == null) {
            failed_E(_expr, "missing intrinsic llvm.x86.avx512.pmaddubs.w.512 (non-x64 target?)")
            return null
        }
        var b2Types <- [v64i8, v64i8]
        var maddTy = LLVMFunctionType(v32i16, b2Types)
        var maddArgs <- [uw, sx]
        var pairs = LLVMBuildCall2(ctx.builder, maddTy, madd_decl, maddArgs, "dot64.pairs")
        let maddwd_id = LLVMLookupIntrinsicID("llvm.x86.avx512.pmaddw.d.512")
        var maddwd_decl = LLVMGetIntrinsicDeclaration(g_mod, maddwd_id, noTypes)
        if (maddwd_decl == null) {
            failed_E(_expr, "missing intrinsic llvm.x86.avx512.pmaddw.d.512 (non-x64 target?)")
            return null
        }
        var oneElems <- [for (_j in range(32)); ctx.types.ConstI16(int16(1))]
        var ones = LLVMConstVector(array_data_ptr(oneElems), uint(length(oneElems)))
        var w2Types <- [v32i16, v32i16]
        var maddwdTy = LLVMFunctionType(v16i32, w2Types)
        var maddwdArgs <- [pairs, ones]
        quads = LLVMBuildCall2(ctx.builder, maddwdTy, maddwd_decl, maddwdArgs, "dot64.quads")
    }
    var accPtr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(v16f32, 0u), "")
    var accVec = LLVMBuildLoad2(ctx.builder, v16f32, accPtr, "acc16.load")
    LLVMSetAlignment(accVec, 4u)
    var fp = LLVMBuildSIToFP(ctx.builder, quads, v16f32, "acc16.cvt")
    // scale vector = [s0 x8 | s1 x8]: block 0's quads scale by s0, block 1's by s1
    var sv = LLVMGetUndef(v16f32)
    sv = LLVMBuildInsertElement(ctx.builder, sv, arguments[3], ctx.types.ConstI32(0), "")
    sv = LLVMBuildInsertElement(ctx.builder, sv, arguments[4], ctx.types.ConstI32(1), "")
    let halves <- [for (j in range(16)); j / 8]
    sv = LLVMBuildShuffleVector(ctx.builder, ctx.types, sv, sv, halves, "acc16.splat")
    var scaled = LLVMBuildFMul(ctx.builder, fp, sv, "acc16.scale")
    var sum = LLVMBuildFAdd(ctx.builder, accVec, scaled, "acc16.sum")
    var wrt = LLVMBuildStore(ctx.builder, sum, accPtr)
    LLVMSetAlignment(wrt, 4u)
    return sum
}

// x64_avx::mx4_dequant64 — TWO MXFP4 blocks' nibbles in the zmm index layout [lo0 | hi0 | lo1 |
// hi1] (128-bit lane per 16-byte group), ONE VPSHUFB zmm against the LUT broadcast to all four
// lanes (indices 0..15, bit 7 clear — zeroing never fires, per-lane semantics match the layout),
// one 64-byte store. Byte-for-byte the daslang fallback (two mx4_dequant32 calls). Void das call —
// the non-null return only marks "intrinsic emitted".
def intrinsic_mx4_dequant64_x64(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let v16i8 = LLVMVectorType(ctx.types.t_int8, 16u)
    let v32i8 = LLVMVectorType(ctx.types.t_int8, 32u)
    let v64i8 = LLVMVectorType(ctx.types.t_int8, 64u)
    var tptr = LLVMBuildPointerCast(ctx.builder, arguments[0], LLVMPointerType(v16i8, 0u), "")
    var nptr = LLVMBuildPointerCast(ctx.builder, arguments[1], LLVMPointerType(v32i8, 0u), "")
    var tvec = LLVMBuildLoad2(ctx.builder, v16i8, tptr, "mx4z.lut")
    LLVMSetAlignment(tvec, 1u)
    var nvec = LLVMBuildLoad2(ctx.builder, v32i8, nptr, "mx4z.nib")
    LLVMSetAlignment(nvec, 1u)
    var lo = LLVMBuildAnd(ctx.builder, nvec, splat_v32i8(ctx, 15), "mx4z.nib.lo")
    var hi = LLVMBuildLShr(ctx.builder, nvec, splat_v32i8(ctx, 4), "mx4z.nib.hi")
    // idx byte j: 128-bit lane j/16 alternates lo/hi, advancing 16 source bytes every 2 lanes
    let nibble_lanes <- [for (j in range(64));
        ((j / 16) % 2 == 0 ? 0 : 32) + (j / 32) * 16 + (j % 16)]
    let table_lanes <- [for (j in range(64)); j % 16]
    var idx, tbl : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        idx = shuffle(ir(lo), ir(hi), nibble_lanes).v
        tbl = shuffle(ir(tvec), ir(tvec), table_lanes).v
    }
    // w = VPSHUFB(tbl, idx) : v64i8 — all four 128-bit lanes index the same 16 LUT bytes
    let shuf_id = LLVMLookupIntrinsicID("llvm.x86.avx512.pshuf.b.512")
    var noTypes : array<LLVMOpaqueType?>
    var shuf_decl = LLVMGetIntrinsicDeclaration(g_mod, shuf_id, noTypes)
    if (shuf_decl == null) {
        failed_E(_expr, "missing intrinsic llvm.x86.avx512.pshuf.b.512 (non-x64 target?)")
        return null
    }
    var b2Types <- [v64i8, v64i8]
    var shufTy = LLVMFunctionType(v64i8, b2Types)
    var shufArgs <- [tbl, idx]
    var w = LLVMBuildCall2(ctx.builder, shufTy, shuf_decl, shufArgs, "mx4z.w")
    var dptr = LLVMBuildPointerCast(ctx.builder, arguments[2], LLVMPointerType(v64i8, 0u), "")
    var wrt = LLVMBuildStore(ctx.builder, w, dptr)
    LLVMSetAlignment(wrt, 1u)
    return w
}

def intrinsic_math_roundi(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var res = build_round(ctx, expr, arguments)
    return null if (res == null)
    return LLVMBuildFPToSI(ctx.builder, res, type_to_llvm_abi_type(expr._type), "")
}

def intrinsic_math_trunci(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var res = intrinsic_math_any_float_op1("trunc", ctx.builder, expr, arguments)
    return LLVMBuildFPToSI(ctx.builder, res, type_to_llvm_abi_type(expr._type), "")
}

def intrinsic_math_sign(var ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    assume resType = expr._type
    if (resType.isSignedInteger || (resType.isVectorType && resType.vectorBaseType == Type.tInt)) {
        var itype = base_type_to_llvm_type(resType.isSignedInteger ? resType.baseType : resType.vectorBaseType)
        var zero = build_broadcast_vector(ctx.builder, resType, LLVMConstInt(itype, 0ul, 0))
        var one = build_broadcast_vector(ctx.builder, resType, LLVMConstInt(itype, 1ul, 0))
        var minus_one = build_broadcast_vector(ctx.builder, resType, LLVMConstAllOnes(itype))
        var cond_z = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, arguments[0], zero, "")
        var cond_gt = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntSGT, arguments[0], zero, "")
        var res = LLVMBuildSelect(ctx.builder, cond_gt, one, minus_one, "")
        res = LLVMBuildSelect(ctx.builder, cond_z, zero, res, "")
        return res
    } elif (resType.isUnsignedInteger || (resType.isVectorType && resType.vectorBaseType == Type.tUInt)) {
        var itype = base_type_to_llvm_type(resType.isUnsignedInteger ? resType.baseType : resType.vectorBaseType)
        var zero = build_broadcast_vector(ctx.builder, resType, LLVMConstInt(itype, 0ul, 0))
        var one = build_broadcast_vector(ctx.builder, resType, LLVMConstInt(itype, 1ul, 0))
        var cond = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, arguments[0], zero, "")
        var res = LLVMBuildSelect(ctx.builder, cond, zero, one, "")
        return res
    } elif (resType.isFloatOrDouble || (resType.isVectorType && resType.vectorBaseType == Type.tFloat)) {
        var ftype = base_type_to_llvm_type(resType.isFloatOrDouble ? resType.baseType : resType.vectorBaseType)
        var zero = build_broadcast_vector(ctx.builder, resType, LLVMConstReal(ftype, 0.0lf))
        var one = build_broadcast_vector(ctx.builder, resType, LLVMConstReal(ftype, 1.0lf))
        var minus_one = build_broadcast_vector(ctx.builder, resType, LLVMConstReal(ftype, -1.0lf))
        var cond_z = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOEQ, arguments[0], zero, "")
        var cond_gt = LLVMBuildFCmp(ctx.builder, LLVMRealPredicate.LLVMRealOGT, arguments[0], zero, "")
        var res = LLVMBuildSelect(ctx.builder, cond_gt, one, minus_one, "")
        res = LLVMBuildSelect(ctx.builder, cond_z, zero, res, "")
        return res
    } else {
        failed("sign({describe(resType)}) is not supported (yet?)")
        return null
    }
}

def intrinsic_mul_128(var ctx : JitCtx; _expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var halves : LLVMOpaqueValue?
    ir_at(ctx.builder, null, null) {
        let (low, high) = wide_product(ir(arguments[0]), ir(arguments[1]))
        let none = ir(LLVMGetUndef(ctx.types.LLVMRange64Type()))
        halves = with_element(with_element(none, low, ir(0u)), high, ir(1u)).v
    }
    return halves
}
