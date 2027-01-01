options gen2
options indenting = 4

module jit_x64_intrin shared public

require daslib/cpu_class
require asm/jit_x64_frame
require asm/jit_x64_intrin_bits
require asm/jit_x64_intrin_convert
require asm/jit_x64_intrin_math
require asm/jit_x64_intrin_mem
require asm/jit_x64_intrin_cmp
require asm/jit_x64_intrin_idot
require asm/jit_x64_intrin_vmath
require asm/jit_x64_intrin_x64_avx
require daslib/ast_boost

//! a builtin lowered to instructions instead of a call. The table
//! names each by module and name, the way the LLVM JIT's does; a
//! handler looks at the argument types and answers false when the
//! call is not one it lowers, which sends the call to the builtin's C
//! address
typedef IntrinsicFn = function<(var f : JitFrame; expr : ExprCall const?) : bool>

def private intrinsic_key(mod, name : string) : uint64 => hash_combine64(hash(mod), hash(name))

let private INTRINSICS <- {
    intrinsic_key("$", "range") => @@make_range,
    intrinsic_key("$", "urange") => @@make_range,
    intrinsic_key("$", "range64") => @@make_range,
    intrinsic_key("$", "urange64") => @@make_range,
    intrinsic_key("$", "interval") => @@make_range,
    intrinsic_key("$", "vfloat8") => @@vector_of,
    intrinsic_key("$", "vfloat16") => @@vector_of,
    intrinsic_key("$", "vint8") => @@vector_of,
    intrinsic_key("$", "vint16") => @@vector_of,
    intrinsic_key("$", "vuint8") => @@vector_of,
    intrinsic_key("$", "vuint16") => @@vector_of,
    intrinsic_key("$", "float") => @@convert,
    intrinsic_key("$", "double") => @@convert,
    intrinsic_key("$", "int") => @@convert,
    intrinsic_key("$", "int64") => @@convert,
    intrinsic_key("$", "uint") => @@convert,
    intrinsic_key("$", "uint64") => @@convert,
    intrinsic_key("$", "int8") => @@convert,
    intrinsic_key("$", "uint8") => @@convert,
    intrinsic_key("$", "int16") => @@convert,
    intrinsic_key("$", "uint16") => @@convert,
    intrinsic_key("$", "bitfield") => @@convert,
    intrinsic_key("$", "bitfield8") => @@convert,
    intrinsic_key("$", "bitfield16") => @@convert,
    intrinsic_key("$", "bitfield64") => @@convert,
    intrinsic_key("$", "float2") => @@vector_of,
    intrinsic_key("$", "float3") => @@vector_of,
    intrinsic_key("$", "float4") => @@vector_of,
    intrinsic_key("$", "int2") => @@vector_of,
    intrinsic_key("$", "int3") => @@vector_of,
    intrinsic_key("$", "int4") => @@vector_of,
    intrinsic_key("$", "uint2") => @@vector_of,
    intrinsic_key("$", "uint3") => @@vector_of,
    intrinsic_key("$", "uint4") => @@vector_of,
    intrinsic_key("$", "byte2") => @@vector_of,
    intrinsic_key("$", "byte3") => @@vector_of,
    intrinsic_key("$", "byte4") => @@vector_of,
    intrinsic_key("$", "byte8") => @@vector_of,
    intrinsic_key("$", "byte16") => @@vector_of,
    intrinsic_key("$", "byte32") => @@vector_of,
    intrinsic_key("$", "byte64") => @@vector_of,
    intrinsic_key("$", "ubyte2") => @@vector_of,
    intrinsic_key("$", "ubyte3") => @@vector_of,
    intrinsic_key("$", "ubyte4") => @@vector_of,
    intrinsic_key("$", "ubyte8") => @@vector_of,
    intrinsic_key("$", "ubyte16") => @@vector_of,
    intrinsic_key("$", "ubyte32") => @@vector_of,
    intrinsic_key("$", "ubyte64") => @@vector_of,
    intrinsic_key("$", "short2") => @@vector_of,
    intrinsic_key("$", "short3") => @@vector_of,
    intrinsic_key("$", "short4") => @@vector_of,
    intrinsic_key("$", "short8") => @@vector_of,
    intrinsic_key("$", "short16") => @@vector_of,
    intrinsic_key("$", "short32") => @@vector_of,
    intrinsic_key("$", "ushort2") => @@vector_of,
    intrinsic_key("$", "ushort3") => @@vector_of,
    intrinsic_key("$", "ushort4") => @@vector_of,
    intrinsic_key("$", "ushort8") => @@vector_of,
    intrinsic_key("$", "ushort16") => @@vector_of,
    intrinsic_key("$", "ushort32") => @@vector_of,
    intrinsic_key("$", "byte2_sat") => @@vector_of,
    intrinsic_key("$", "byte3_sat") => @@vector_of,
    intrinsic_key("$", "byte4_sat") => @@vector_of,
    intrinsic_key("$", "byte8_sat") => @@vector_of,
    intrinsic_key("$", "byte16_sat") => @@vector_of,
    intrinsic_key("$", "byte32_sat") => @@vector_of,
    intrinsic_key("$", "ubyte2_sat") => @@vector_of,
    intrinsic_key("$", "ubyte3_sat") => @@vector_of,
    intrinsic_key("$", "ubyte4_sat") => @@vector_of,
    intrinsic_key("$", "ubyte8_sat") => @@vector_of,
    intrinsic_key("$", "ubyte16_sat") => @@vector_of,
    intrinsic_key("$", "ubyte32_sat") => @@vector_of,
    intrinsic_key("$", "short2_sat") => @@vector_of,
    intrinsic_key("$", "short3_sat") => @@vector_of,
    intrinsic_key("$", "short4_sat") => @@vector_of,
    intrinsic_key("$", "short8_sat") => @@vector_of,
    intrinsic_key("$", "short16_sat") => @@vector_of,
    intrinsic_key("$", "ushort2_sat") => @@vector_of,
    intrinsic_key("$", "ushort3_sat") => @@vector_of,
    intrinsic_key("$", "ushort4_sat") => @@vector_of,
    intrinsic_key("$", "ushort8_sat") => @@vector_of,
    intrinsic_key("$", "ushort16_sat") => @@vector_of,
    intrinsic_key("$", "half2") => @@vector_of,
    intrinsic_key("$", "half3") => @@vector_of,
    intrinsic_key("$", "half4") => @@vector_of,
    intrinsic_key("$", "half8") => @@vector_of,
    intrinsic_key("$", "half16") => @@vector_of,
    intrinsic_key("$", "half32") => @@vector_of,
    intrinsic_key("$", "half8_lo") => @@half_vectors,
    intrinsic_key("$", "half8_hi") => @@half_vectors,
    intrinsic_key("builtin", "jit_converts_halves") => @@converts_halves,
    intrinsic_key("builtin", "jit_asm_features") => @@asm_features,
    intrinsic_key("$", "length") => @@length_of,
    intrinsic_key("$", "ctz") => @@bit_scan,
    intrinsic_key("$", "clz") => @@bit_scan,
    intrinsic_key("$", "i_das_ptr_add") => @@pointer_step,
    intrinsic_key("$", "i_das_ptr_sub") => @@pointer_step,
    intrinsic_key("$", "i_das_ptr_set_add") => @@pointer_move,
    intrinsic_key("$", "i_das_ptr_set_sub") => @@pointer_move,
    intrinsic_key("$", "i_das_ptr_inc") => @@pointer_bump,
    intrinsic_key("$", "i_das_ptr_dec") => @@pointer_bump,
    intrinsic_key("$", "i_das_ptr_diff") => @@pointer_distance,
    intrinsic_key("$", "memcpy") => @@mem_copy,
    intrinsic_key("$", "memmove") => @@mem_copy,
    intrinsic_key("$", "memset8") => @@mem_fill,
    intrinsic_key("$", "memset16") => @@mem_fill,
    intrinsic_key("$", "memset32") => @@mem_fill,
    intrinsic_key("$", "memset64") => @@mem_fill,
    intrinsic_key("$", "memset128") => @@mem_fill,
    intrinsic_key("$", "prefetch") => @@prefetch_line,
    intrinsic_key("$", "empty") => @@is_empty,
    intrinsic_key("$", "is_standalone_exe") => @@standalone_exe,
    intrinsic_key("$", "variant_index") => @@variant_number,
    intrinsic_key("$", "set_variant_index") => @@set_variant_number,
    intrinsic_key("$", "popcnt") => @@bit_scan,
    intrinsic_key("$", "mul128") => @@wide_product,
    intrinsic_key("$", "hash") => @@hash_of,
    intrinsic_key("math", "sqrt") => @@square_root,
    intrinsic_key("math", "rcp_est") => @@rcp_est,
    intrinsic_key("math", "length") => @@vector_dot,
    intrinsic_key("math", "length_sq") => @@vector_dot,
    intrinsic_key("math", "dot") => @@vector_dot,
    intrinsic_key("math", "inv_length") => @@vector_dot,
    intrinsic_key("math", "distance") => @@vector_dot,
    intrinsic_key("math", "distance_sq") => @@vector_dot,
    intrinsic_key("math", "inv_distance") => @@vector_dot,
    intrinsic_key("math", "inv_distance_sq") => @@vector_dot,
    intrinsic_key("math", "hadd") => @@vector_reduce,
    intrinsic_key("math", "hmin") => @@vector_reduce,
    intrinsic_key("math", "hmax") => @@vector_reduce,
    intrinsic_key("math", "cross") => @@vector_cross,
    intrinsic_key("$", "cmp_eq") => @@lane_compare,
    intrinsic_key("$", "cmp_ne") => @@lane_compare,
    intrinsic_key("$", "cmp_lt") => @@lane_compare,
    intrinsic_key("$", "cmp_le") => @@lane_compare,
    intrinsic_key("$", "cmp_gt") => @@lane_compare,
    intrinsic_key("$", "cmp_ge") => @@lane_compare,
    intrinsic_key("$", "select") => @@lane_select,
    intrinsic_key("$", "avg") => @@unsigned_lanes,
    intrinsic_key("$", "sub_sat") => @@unsigned_lanes,
    intrinsic_key("$", "idot4") => @@integer_dot,
    intrinsic_key("$", "idot") => @@integer_dot,
    intrinsic_key("$", "idot2") => @@integer_dot,
    intrinsic_key("$", "shuffle") => @@byte_shuffle,
    intrinsic_key("$", "zip_low") => @@byte_interleave,
    intrinsic_key("$", "zip_high") => @@byte_interleave,
    intrinsic_key("$", "unzip_even") => @@byte_interleave,
    intrinsic_key("$", "unzip_odd") => @@byte_interleave,
    intrinsic_key("math", "abs") => @@abs_of,
    intrinsic_key("math", "sign") => @@sign_of,
    intrinsic_key("math", "min") => @@min_max,
    intrinsic_key("math", "max") => @@min_max,
    intrinsic_key("math", "clamp") => @@clamp_of,
    intrinsic_key("math", "saturate") => @@saturate_of,
    intrinsic_key("math", "mad") => @@mad_of,
    intrinsic_key("math", "lerp") => @@lerp_of,
    intrinsic_key("math", "step") => @@step_of,
    intrinsic_key("math", "smoothstep") => @@smoothstep_of,
    intrinsic_key("math", "radians") => @@angle_of,
    intrinsic_key("math", "degrees") => @@angle_of,
    intrinsic_key("math", "rcp") => @@reciprocal,
    intrinsic_key("math", "rsqrt") => @@root_reciprocal,
    intrinsic_key("math", "rsqrt_est") => @@root_reciprocal,
    intrinsic_key("math", "floor") => @@rounding,
    intrinsic_key("math", "ceil") => @@rounding,
    intrinsic_key("math", "round") => @@rounding,
    intrinsic_key("math", "fract") => @@rounding,
    intrinsic_key("math", "floori") => @@rounding_to_int,
    intrinsic_key("math", "ceili") => @@rounding_to_int,
    intrinsic_key("math", "roundi") => @@rounding_to_int,
    intrinsic_key("math", "trunci") => @@rounding_to_int,
    intrinsic_key("math", "normalize") => @@normalized,
    intrinsic_key("math", "fast_normalize") => @@normalized,
    intrinsic_key("math", "pow_est") => @@power_estimate,
    intrinsic_key("math", "pow") => @@power_estimate,
    intrinsic_key("math", "exp") => @@exponent_logarithm,
    intrinsic_key("math", "exp2") => @@exponent_logarithm,
    intrinsic_key("math", "log") => @@exponent_logarithm,
    intrinsic_key("math", "log2") => @@exponent_logarithm,
    intrinsic_key("math", "sin") => @@sine_cosine,
    intrinsic_key("math", "cos") => @@sine_cosine,
    intrinsic_key("math", "tan") => @@tangent,
    intrinsic_key("math", "tanh") => @@hyperbolic_tangent,
    intrinsic_key("x64_avx", "maddubs") => @@byte_pairs,
    intrinsic_key("x64_avx", "sign_apply") => @@byte_pairs,
    intrinsic_key("x64_avx", "dot4") => @@byte_dots,
    intrinsic_key("x64_avx", "dot32") => @@byte_dots,
    intrinsic_key("x64_avx", "dot32_ps") => @@byte_dots,
    intrinsic_key("x64_avx", "dot32_mx4") => @@byte_dots,
    intrinsic_key("x64_avx", "dot32_acc8") => @@byte_dots_to_floats,
    intrinsic_key("x64_avx", "mx4_dequant32") => @@nibble_bytes,
    intrinsic_key("f16_cvt", "f16_to_f32") => @@half_bits,
    intrinsic_key("f16_cvt", "f32_to_f16") => @@half_bits,
    intrinsic_key("builtin", "vload") => @@unaligned_load,
    intrinsic_key("builtin", "vstore") => @@unaligned_store
}

//! the function the table names a call of `func` by: the generic an
//! instance was made from, any other function itself
def private named_by(func : Function const?) : Function const? =>
    func.flags.builtIn ? func : root_generic(func)

//! true for a daslang function with a portable body that a handler
//! here lowers to the instruction it stands for: a verb of
//! `daslib/x64_avx`, named after its instruction, a half float
//! conversion of `daslib/f16_cvt`, and of `daslib/builtin` the
//! unaligned load and store and the two questions about the JIT
def is_isa_verb(func : Function const?) : bool {
    return false if (func.flags.builtIn)
    let origin = named_by(func)
    let mod = string(origin._module.name)
    return (mod == "x64_avx" || mod == "f16_cvt"
        || (mod == "builtin" && (origin.name == "vload" || origin.name == "vstore"
            || origin.name == "jit_converts_halves" || origin.name == "jit_asm_features")))
}

//! the rows of `math` whose handlers take a vector of floats and
//! nothing else: for a float the runtime calls the C library, and
//! under strict math its strict body
let private FLOAT_LANES_ONLY <- {
    intrinsic_key("math", "pow_est"), intrinsic_key("math", "pow"),
    intrinsic_key("math", "exp"), intrinsic_key("math", "exp2"),
    intrinsic_key("math", "log2"), intrinsic_key("math", "tanh")
}

//! the rows whose handlers take a float too: the runtime gives it one
//! lane of its vector function
let private FLOAT_OR_LANES <- {
    intrinsic_key("math", "log"), intrinsic_key("math", "sin"),
    intrinsic_key("math", "cos"), intrinsic_key("math", "tan")
}

//! true for a builtin that converts between half floats and lanes of
//! another kind, or compares half floats into a mask: a constructor,
//! a conversion, `half8_lo`, `half8_hi` or a lane compare, with half
//! floats on one side and none on the other. Code built without F16C
//! leaves each to the runtime
def private mixes_halves(func : Function const?) : bool {
    return false if (func.name == "select" || empty(func.arguments))
    var halves = lane_kind(func.result).half
    let first = halves
    for (arg in func.arguments) {
        let k = lane_kind(arg._type)
        return true if (k.bytes != 0 && k.half != first)
        halves ||= k.half
    }
    return false
}

//! true for a row of the two sets called with a value its handler
//! does not take, such as a double or a wide vector
def private shape_declines(row : uint64; func : Function const?) : bool {
    let takes_float = key_exists(FLOAT_OR_LANES, row)
    return false if (!takes_float && !key_exists(FLOAT_LANES_ONLY, row))
    let shape = math_shape(func.arguments[0]._type)
    return shape != MathShape.lanes && !(takes_float && shape == MathShape.f32)
}

//! the rows of `math` whose runtime functions are sums of products
//! that a runtime which fuses rounds once each
let private FUSED_UNLESS_STRICT <- {
    intrinsic_key("math", "sin"), intrinsic_key("math", "cos"), intrinsic_key("math", "tan"),
    intrinsic_key("math", "tanh"), intrinsic_key("math", "mad")
}

let private FUSED_IN_STRICT_TOO <- { intrinsic_key("math", "rsqrt_est") }

//! true where the runtime fuses this row and code built without FMA
//! cannot: only the runtime's own function has its bits, so the
//! call stays
def private fused_declines(row : uint64; func : Function const?; features : CpuFeatures;
                           fuses, vecmath_fma : bool) : bool {
    return false if (features.fma)
    let rounds_once = ((fuses && FUSED_UNLESS_STRICT |> key_exists(row))
        || (vecmath_fma && FUSED_IN_STRICT_TOO |> key_exists(row)))
    return (rounds_once && (math_shape(func.arguments[0]._type) != MathShape.none
        || wide_floats(func.arguments[0]._type)))
}

//! true for a verb whose handler works in ymm registers whatever the
//! types of its arguments, in code built for `features`
def is_ymm_verb(func : Function const?; features : CpuFeatures) : bool {
    return false if (func.flags.builtIn || !features.avx2)
    let origin = named_by(func)
    return origin._module.name == "x64_avx" && takes_ymm_bytes(string(origin.name))
}

//! true for a builtin that has a handler in code built for
//! `features`: a call of it compiles to code of its own, with no call
//! in it. No handler takes a value of a type the host binds, such as
//! das_string; the half float conversions of `daslib/f16_cvt` and
//! every builtin that converts or compares half floats have theirs
//! under F16C alone, the 32-byte verbs of `daslib/x64_avx` under
//! AVX2, and `mad`, `sin`, `cos`, `tan`, `tanh` and `rsqrt_est` under
//! FMA where the runtime fuses them
def is_jit_intrinsic(func : Function const?; features : CpuFeatures;
                     fuses, vecmath_fma : bool) : bool {
    return false if (!empty(func.arguments) && func.arguments[0]._type.isHandle)
    let origin = named_by(func)
    let mod = string(origin._module.name)
    let name = string(origin.name)
    let halves = mod == "f16_cvt" || (mod == "$" && mixes_halves(func))
    return false if ((halves && !features.f16c)
                     || (mod == "x64_avx" && !verb_is_built(name, features)))
    let row = intrinsic_key(mod, name)
    return (!shape_declines(row, func)
        && !fused_declines(row, func, features, fuses, vecmath_fma)
        && INTRINSICS |> key_exists(row))
}

//! lowers a call of a builtin that has a handler; the answer is
//! whether one took it
def jit_intrinsic(var f : JitFrame; expr : ExprCall const?) : bool {
    var taken = false
    let origin = named_by(expr.func)
    let row = intrinsic_key(string(origin._module.name), string(origin.name))
    return false if (shape_declines(row, expr.func)
                     || fused_declines(row, expr.func, f.prog.features, f.fuses,
                                       f.prog.vecmath_fma))
    INTRINSICS |> get(row) $(handler) {
        taken = invoke(handler, f, expr)
    }
    return taken
}
