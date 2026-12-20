options gen2
options indenting = 4

module jit_x64_intrin shared public

require asm/jit_x64_frame
require asm/jit_x64_intrin_bits
require asm/jit_x64_intrin_convert
require asm/jit_x64_intrin_math
require asm/jit_x64_intrin_mem
require asm/jit_x64_intrin_cmp
require asm/jit_x64_intrin_idot
require asm/jit_x64_intrin_vmath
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
    intrinsic_key("$", "vfloat8") => @@wide_of,
    intrinsic_key("$", "vfloat16") => @@wide_of,
    intrinsic_key("$", "vint8") => @@wide_of,
    intrinsic_key("$", "vint16") => @@wide_of,
    intrinsic_key("$", "vuint8") => @@wide_of,
    intrinsic_key("$", "vuint16") => @@wide_of,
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
    intrinsic_key("$", "byte2") => @@lane_vector,
    intrinsic_key("$", "byte3") => @@lane_vector,
    intrinsic_key("$", "byte4") => @@lane_vector,
    intrinsic_key("$", "byte8") => @@lane_vector,
    intrinsic_key("$", "byte16") => @@lane_vector,
    intrinsic_key("$", "byte32") => @@lane_vector,
    intrinsic_key("$", "byte64") => @@lane_vector,
    intrinsic_key("$", "ubyte2") => @@lane_vector,
    intrinsic_key("$", "ubyte3") => @@lane_vector,
    intrinsic_key("$", "ubyte4") => @@lane_vector,
    intrinsic_key("$", "ubyte8") => @@lane_vector,
    intrinsic_key("$", "ubyte16") => @@lane_vector,
    intrinsic_key("$", "ubyte32") => @@lane_vector,
    intrinsic_key("$", "ubyte64") => @@lane_vector,
    intrinsic_key("$", "short2") => @@lane_vector,
    intrinsic_key("$", "short3") => @@lane_vector,
    intrinsic_key("$", "short4") => @@lane_vector,
    intrinsic_key("$", "short8") => @@lane_vector,
    intrinsic_key("$", "short16") => @@lane_vector,
    intrinsic_key("$", "short32") => @@lane_vector,
    intrinsic_key("$", "ushort2") => @@lane_vector,
    intrinsic_key("$", "ushort3") => @@lane_vector,
    intrinsic_key("$", "ushort4") => @@lane_vector,
    intrinsic_key("$", "ushort8") => @@lane_vector,
    intrinsic_key("$", "ushort16") => @@lane_vector,
    intrinsic_key("$", "ushort32") => @@lane_vector,
    intrinsic_key("$", "byte2_sat") => @@lane_vector,
    intrinsic_key("$", "byte3_sat") => @@lane_vector,
    intrinsic_key("$", "byte4_sat") => @@lane_vector,
    intrinsic_key("$", "byte8_sat") => @@lane_vector,
    intrinsic_key("$", "byte16_sat") => @@lane_vector,
    intrinsic_key("$", "byte32_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte2_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte3_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte4_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte8_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte16_sat") => @@lane_vector,
    intrinsic_key("$", "ubyte32_sat") => @@lane_vector,
    intrinsic_key("$", "short2_sat") => @@lane_vector,
    intrinsic_key("$", "short3_sat") => @@lane_vector,
    intrinsic_key("$", "short4_sat") => @@lane_vector,
    intrinsic_key("$", "short8_sat") => @@lane_vector,
    intrinsic_key("$", "short16_sat") => @@lane_vector,
    intrinsic_key("$", "ushort2_sat") => @@lane_vector,
    intrinsic_key("$", "ushort3_sat") => @@lane_vector,
    intrinsic_key("$", "ushort4_sat") => @@lane_vector,
    intrinsic_key("$", "ushort8_sat") => @@lane_vector,
    intrinsic_key("$", "ushort16_sat") => @@lane_vector,
    intrinsic_key("$", "half2") => @@lane_vector,
    intrinsic_key("$", "half3") => @@lane_vector,
    intrinsic_key("$", "half4") => @@lane_vector,
    intrinsic_key("$", "half8") => @@lane_vector,
    intrinsic_key("$", "half16") => @@lane_vector,
    intrinsic_key("$", "half32") => @@lane_vector,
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
    intrinsic_key("math", "pow_est") => @@power_estimate
}

//! true for a builtin that has a handler: a call of it compiles to
//! code of its own, with no call in it. No handler takes a value of a
//! type the host binds, such as das_string
def is_jit_intrinsic(func : Function const?) : bool {
    return false if (!empty(func.arguments) && func.arguments[0]._type.isHandle)
    return INTRINSICS |> key_exists(intrinsic_key(string(func._module.name), string(func.name)))
}

//! lowers a call of a builtin that has a handler; the answer is
//! whether one took it
def jit_intrinsic(var f : JitFrame; expr : ExprCall const?) : bool {
    var taken = false
    INTRINSICS |> get(
                      intrinsic_key(string(expr.func._module.name),
                                    string(expr.func.name))) $(handler) {
        taken = invoke(handler, f, expr)
    }
    return taken
}
