options gen2
options indenting = 4

module jit_x64_intrin shared public

require asm/jit_x64_frame
require asm/jit_x64_intrin_bits
require asm/jit_x64_intrin_convert
require asm/jit_x64_intrin_math
require asm/jit_x64_intrin_mem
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
    intrinsic_key("$", "vfloat8") => @@make_wide,
    intrinsic_key("$", "vfloat16") => @@make_wide,
    intrinsic_key("$", "vint8") => @@make_wide,
    intrinsic_key("$", "vint16") => @@make_wide,
    intrinsic_key("$", "vuint8") => @@make_wide,
    intrinsic_key("$", "vuint16") => @@make_wide,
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
    intrinsic_key("$", "float2") => @@make_vector,
    intrinsic_key("$", "float3") => @@make_vector,
    intrinsic_key("$", "float4") => @@make_vector,
    intrinsic_key("$", "int2") => @@make_vector,
    intrinsic_key("$", "int3") => @@make_vector,
    intrinsic_key("$", "int4") => @@make_vector,
    intrinsic_key("$", "uint2") => @@make_vector,
    intrinsic_key("$", "uint3") => @@make_vector,
    intrinsic_key("$", "uint4") => @@make_vector,
    intrinsic_key("$", "length") => @@array_length,
    intrinsic_key("$", "ctz") => @@bit_scan,
    intrinsic_key("$", "clz") => @@bit_scan,
    intrinsic_key("$", "i_das_ptr_add") => @@pointer_step,
    intrinsic_key("$", "i_das_ptr_sub") => @@pointer_step,
    intrinsic_key("$", "i_das_ptr_set_add") => @@pointer_move,
    intrinsic_key("$", "i_das_ptr_set_sub") => @@pointer_move,
    intrinsic_key("$", "i_das_ptr_inc") => @@pointer_bump,
    intrinsic_key("$", "i_das_ptr_dec") => @@pointer_bump,
    intrinsic_key("$", "i_das_ptr_diff") => @@pointer_distance,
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
    intrinsic_key("math", "cross") => @@vector_cross
}

//! true for a builtin that has a handler: a call of it compiles to
//! code of its own, with no call in it
def is_jit_intrinsic(func : Function const?) : bool =>
    INTRINSICS |> key_exists(intrinsic_key(string(func._module.name), string(func.name)))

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
