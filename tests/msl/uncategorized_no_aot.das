options gen2
options no_aot     // invokes the compiler at runtime (compile_file) — not AOT-linkable

require dastest/testing_boost public
require daslib/ast
require strings

// Phase-2 fail-closed gate (mirrors tests/spirv/test_fail_closed.das): the emitter must reject
// every kernel-illegal construct with a CLEAN compile error (annotation fixup fails, errors
// non-empty, no crash, no silent wrong kernel). Each fixture holds exactly one unsupported
// construct; we compile it with compile_file and assert the error text carries the specific
// diagnostic. The fixtures span the rejection surface: a WRITTEN @uniform (write-set scan),
// an ARRAY @uniform (member scan), a VALUE return in the kernel (statement emit), a BOUND
// @workgroup, and a dynamic-array @workgroup; the user-function surface: a RECURSIVE helper,
// an un-lowerable helper PARAMETER type, and a @workgroup member bound to a thread-space `&`
// parameter; the Phase-5 simdgroup_matrix surface: `.data` access in a kernel, an @ssbo of
// tiles, and a non-member load source; the flatten surface: recursive
// methods in BOTH positions (the value one is refused while binding arguments, the statement
// one only by the scan — emit lowers a splice by recursion), the value-position body shape, a
// discarded value return, a non-tail `return`, the state-member kinds (bound, initialized
// pointer, unbound pointer, dual-root pointer), and the splice argument binder (writable scalar
// and writable pointer in value position, an un-lowerable parameter type, a twice-named
// parameter, an untraceable pointer space, a non-pointer argument, a non-aliasable `&`
// argument); and the Metal-4 tensor-op surface: an unlicensed FLOAT A operand, a staged K-chunk
// depth that names no generated helper, and a deva step streaming the element type the begin's
// witness did not type.
// what both member rejections say of a type with no lowering
let private NO_FORM = ("has no MSL form (int/uint/float scalars, " +
    "the 16/8-bit lattice, their 2/3/4 vectors, int64/uint64)")

let private LATTICE_CPU_ONLY = "is CPU-only (8/16-lane lattice forms do not exist in shaders"

def private check_rejects(t : T?; fixture, needle : string) {
    // fixtures live in a non-globbed subdir so the tests/msl/*.das AOT glob never tries to compile
    // these intentionally-failing kernels
    let r = compile_issues("{get_das_root()}/tests/msl/_fail_closed/{fixture}.das")
    t |> success(!r.ok, "{fixture}: compilation fails (fail-closed, no silent kernel)")
    t |> success(find(r.issues, needle) >= 0, "{fixture}: error mentions '{needle}'")
    if (r.ok || find(r.issues, needle) < 0) {
        to_log(LOG_ERROR, "FAIL-CLOSED {fixture}: ok={r.ok}, issues=\n{r.issues}\n")
    }
}

[test(description = "Each _fail_closed fixture fails to compile with an error naming the rejected construct.", timeout = 1200)]
def test_fail_closed_rejections(t : T?) {   // nolint:STYLE038 - one check_rejects line a fixture
    t |> run("emitter rejects kernel-illegal constructs cleanly") <| @(t : T?) {
        check_rejects(t, "_fc_texture_grad", "call `textureGrad`")
        check_rejects(t, "_fc_uniform_written", "@uniform member `n` is written")
        check_rejects(t, "_fc_nan_literal", "non-finite float literal has no MSL form")
        check_rejects(t, "_fc_max_threads_nonpositive", "max_threads must be a positive int")
        check_rejects(t, "_fc_simdgroup_barrier_args", "simdgroup_barrier() takes no arguments")
        check_rejects(t, "_fc_math_mad_int", "mad lowers for float classes only")
        check_rejects(t, "_fc_math_ternary_class", "clamp lowers for numeric classes only")
        check_rejects(t, "_fc_math_binary_class", "pow lowers for numeric classes only")
        check_rejects(t, "_fc_uniform_array", "array members are @ssbo buffers")
        check_rejects(t, "_fc_array_init_nonconst", "must be an integer or float scalar literal")
        let atomic_target = "atomicAdd's target must be an element of an @ssbo or @workgroup member"
        check_rejects(t, "_fc_atomic_local", atomic_target)
        check_rejects(t, "_fc_atomic_state", atomic_target)
        check_rejects(t, "_fc_atomic_float",
            "atomicAdd lowers an int or uint element only, not f32")
        check_rejects(t, "_fc_return_value", "kernels return void")
        check_rejects(t, "_fc_recursion", "is recursive - MSL forbids recursion")
        check_rejects(t, "_fc_ufn_param", "type has no MSL form")
        check_rejects(t, "_fc_workgroup_ref", "address spaces differ")
        check_rejects(t, "_fc_ptr_space_tg", "is `threadgroup` but the argument points into device memory")
        check_rejects(t, "_fc_ptr_space_dev", "is `device` but the argument points into threadgroup memory")
        check_rejects(t, "_fc_ptr_untraceable", "has no traceable address space")
        check_rejects(t, "_fc_ustruct_field", "fields and 64-bit integers lower")
        check_rejects(t, "_fc_ustruct_nested", "fields and 64-bit integers lower")
        check_rejects(t, "_fc_ustruct_tile",
            "@uniform struct `coopmatA_f16_16x16` is an opaque shader type, not data")
        check_rejects(t, "_fc_method_recursion", "method `mrec` is recursive")
        check_rejects(t, "_fc_method_abstract", "has no resolvable body")
        check_rejects(t, "_fc_base_method_call",
            "names a base class's method the kernel class overrides")
        check_rejects(t, "_fc_wg_binding", "threadgroup memory is not a bindable buffer")
        check_rejects(t, "_fc_wg_type", "@workgroup member `tile` must be a scalar, vector, or single-dimension fixed array")
        check_rejects(t, "_fc_ssbo_elem_double", "@ssbo member `src` element type double {NO_FORM}")
        check_rejects(t, "_fc_uniform_elem_double", "@uniform member `k` type double {NO_FORM}")
        check_rejects(t, "_fc_lattice_wide", LATTICE_CPU_ONLY)
        check_rejects(t, "_fc_lattice_wide_local", LATTICE_CPU_ONLY)
        check_rejects(t, "_fc_lattice_wide32_local", LATTICE_CPU_ONLY)
        check_rejects(t, "_fc_packed_partial", "component or swizzle writes into a packed 3-lane buffer element")
        check_rejects(t, "_fc_sgmat_field", "field access `.data` is not a kernel-class member access")
        check_rejects(t, "_fc_sgmat_member", "element type metal_builtins::simdgroup_float8x8 has no MSL form")
        check_rejects(t, "_fc_sgmat_src", "simdgroup_load source must be an @ssbo or @workgroup member")
        // the flatten (method-splice) surface
        check_rejects(t, "_fc_method_recursion_stmt", "method `mrec` is recursive")
        check_rejects(t, "_fc_method_value_body", "used in value position must be a single `return <expr>` body")
        check_rejects(t, "_fc_method_discard", "returns a value its statement call discards")
        check_rejects(t, "_fc_method_nontail", "contains `return` but the call is not in kernel tail position")
        check_rejects(t, "_fc_state_binding", "plain members are thread-locals, not bindable buffers")
        check_rejects(t, "_fc_state_ptr_init", "pointer state member `cur` takes no initializer")
        check_rejects(t, "_fc_state_ptr_unbound", "is never assigned from a kernel buffer")
        check_rejects(t, "_fc_state_ptr_dual", "one root buffer per pointer member")
        check_rejects(t, "_fc_splice_writable_value", "writable parameter `v` cannot splice in value position")
        check_rejects(t, "_fc_splice_param_type", "parameter `p` type has no MSL form")
        check_rejects(t, "_fc_splice_param_multi", "names parameter `k` more than once")
        check_rejects(t, "_fc_splice_ptr_value", "writable parameter `p` cannot splice in value position")
        check_rejects(t, "_fc_splice_ptr_trace", "pointer parameter `p` has no traceable address space")
        check_rejects(t, "_fc_splice_ptr_arg", "buffer/pointer parameter `p` needs a member, pointer local, or addr() argument")
        check_rejects(t, "_fc_splice_ref_arg", "`&` parameter `acc` needs an lvalue argument")
        // the Metal-4 tensor-op surface
        check_rejects(t, "_fc_tmm2d_float_a", "FLOAT A operand")
        check_rejects(t, "_fc_tmm2d_bad_a_elem", "streams float or float16 activations, not int")
        check_rejects(t, "_fc_simd_bad_elem", "simd_sum: the operand is a float, int or uint scalar, not")
        check_rejects(t, "_fc_tmm2d_bk", "bk must be 32, 64, or 128 (= 64-deep double-buffered: two ping-pong tiles, an n*144-half wt)")
        check_rejects(t, "_fc_tmm2d_deva_witness", "begin_deva's witness typed")
        check_rejects(t, "_fc_tmm2d_devab_untyped", "tmm2d devab: the B operand is a device float16 stream, not an untyped pointer")
        check_rejects(t, "_fc_tmm2d_devab_argc", "tmm2d_tg_step_devab takes exactly 8 arguments")
        check_rejects(t, "_fc_tmm2d_rx8_left2",
            "tmm2d_rx_left2: `acc` was begun with int8 left elements")
        check_rejects(t, "_fc_tmm2d_rx_left_i8",
            "tmm2d_rx_left: `acc` was begun with int8 left elements")
        check_rejects(t, "_fc_tmm2d_rx_left4_half",
            "tmm2d_rx_left4: `acc` was not begun by tmm2d_rx_begin_i8")
        check_rejects(t, "_fc_tmm2d_rx_unbegun",
            "tmm2d_rx_left: `acc` was not begun by tmm2d_rx_begin")
        check_rejects(t, "_fc_tmm2d_rx_dest_unbegun",
            "tmm2d_rx_dest: `acc` was not begun by tmm2d_rx_begin")
        check_rejects(t, "_fc_tmm2d_rx_run_unbegun",
            "tmm2d_rx_run: `acc` was not begun by tmm2d_rx_begin")
        check_rejects(t, "_fc_tmm2d_rx_zero",
            "tmm2d_rx_begin: m, n and kk must be non-zero compile-time uint constants")
    }
}

[test(description = "sgmma_q8_blk2 refuses, by name, weights or rows that are not @ssbo members and a weight plane that is not int8.", timeout = 1200)]
def test_sgmma_operand_rejections(t : T?) {
    check_rejects(t, "_fc_sgmma_workgroup",
        "sgmma_q8_blk2 reads its weights and its rows from @ssbo members")
    check_rejects(t, "_fc_sgmma_workgroup_rows",
        "sgmma_q8_blk2 reads its weights and its rows from @ssbo members")
    check_rejects(t, "_fc_sgmma_uint8",
        "sgmma_q8_blk2 takes int8 weights and float rows (got uchar and float)")
}
