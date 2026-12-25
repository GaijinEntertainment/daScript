options gen2
options indenting = 4

// Phase-11 user-defined shader functions. Each function called (transitively) from a shader is emitted
// as its own OpFunction; a value parameter binds an SSA OpFunctionParameter, a by-reference parameter
// binds a Function pointer with caller-side copy-in/copy-out temps. These tests assert the opcode shape
// (function/param/call/return counts), the single-emission of a SHARED helper (one OpFunction even when
// called from several sites), and that every blob is spirv-val-clean — the real oracle for the
// structured-CFG + copy-in/out correctness opcode-presence can't catch.

require dastest/testing_boost public
require _spirv_common
require spirv/spirv_shader
require spirv/spirv_builtins public
require spirv/spirv_dis
require spirv/spirv_grammar
require daslib/math_bits

def private validate(t : T?; words : array<uint>; lbl : string) {
    let r = validate_spirv(words)
    if (r.ran) {
        t |> success(r.ok, "{lbl}: spirv-val: {r.msg}")
    } else {
        feint("spirv-val not found locally; skipping (CI enforces)\n")
    }
}

[test(description = "User functions with value parameters, transitive and shared helpers and vector in/out lower to OpFunctionCalls.")]
def test_userfn_value(t : T?) {
    t |> run("user functions: value params, transitive + shared helper, vector in/out") <| @(t : T?) {
        var words <- userfn_words()
        // entry + uf_add1 + uf_muladd + uf_double + uf_grade = 5 OpFunctions. uf_add1 is called from the
        // entry AND from inside uf_double, but is emitted exactly ONCE -> the count proves single-emission.
        t |> equal(count_op(words, SpvOp.Function), 5)
        // direct call sites: entry calls add1/muladd/double/grade (4) + uf_double calls add1 twice (2) = 6.
        t |> equal(count_op(words, SpvOp.FunctionCall), 6)
        // parameters: add1(1) + muladd(3) + double(1) + grade(1) = 6 OpFunctionParameter.
        t |> equal(count_op(words, SpvOp.FunctionParameter), 6)
        // every helper returns a value -> 4 OpReturnValue; the void entry keeps OpReturn.
        t |> equal(count_op(words, SpvOp.ReturnValue), 4)
        t |> success(has_op(words, SpvOp.Return), "userfn: void entry still emits OpReturn")
        validate(t, words, "userfn")
        delete words
    }
}

[test(description = "By-reference parameters lower through copy-in and copy-out temporaries.")]
def test_userfn_ref(t : T?) {
    t |> run("user functions: by-reference params (copy-in / copy-out temps)") <| @(t : T?) {
        var words <- userfn_ref_words()
        // entry + uf_accumulate + uf_scale_inplace = 3 OpFunctions.
        t |> equal(count_op(words, SpvOp.Function), 3)
        // uf_accumulate called twice + uf_scale_inplace once = 3 OpFunctionCall.
        t |> equal(count_op(words, SpvOp.FunctionCall), 3)
        // accumulate(acc&, x) = 2 + scale_inplace(v&, s) = 2 -> 4 OpFunctionParameter.
        t |> equal(count_op(words, SpvOp.FunctionParameter), 4)
        // both helpers are void -> no OpReturnValue (they keep OpReturn).
        t |> equal(count_op(words, SpvOp.ReturnValue), 0)
        // copy-in (Store into temp) + copy-out (Load temp, Store back) leave Loads and Stores present.
        t |> success(has_op(words, SpvOp.Store), "userfn_ref: copy-in/out emit OpStore")
        t |> success(has_op(words, SpvOp.Load), "userfn_ref: copy-out emits OpLoad")
        validate(t, words, "userfn_ref")
        delete words
    }
}

[test(description = "spirv_inline helpers are visited in place instead of called.")]
def test_userfn_inline(t : T?) {
    t |> run("[spirv_inline] helpers: visited in place, " +
            "no OpFunction or OpFunctionCall of their own") <| @(t : T?) {
        var words <- userfn_inline_words()
        t |> equal(words[1], 0x00010300u, "userfn_inline: SPIR-V 1.3")
        // entry + uf_inl_called (the plain helper an inlined body
        // calls) = 2; the three inline helpers emit none.
        t |> equal(count_op(words, SpvOp.Function), 2)
        // the one call left is the inlined uf_inl_outer's call to
        // uf_inl_called.
        t |> equal(count_op(words, SpvOp.FunctionCall), 1)
        // uf_inl_called's single x; the inline helpers bind their
        // parameters to the call's values and lvalues.
        t |> equal(count_op(words, SpvOp.FunctionParameter), 1)
        // only uf_inl_called returns a value; an inlined tail return
        // is the call's result id.
        t |> equal(count_op(words, SpvOp.ReturnValue), 1)
        // uf_inl_acc's loop lands in the entry: a loop merge for its while.
        t |> success(has_op(words, SpvOp.LoopMerge),
            "userfn_inline: the inlined loop's OpLoopMerge")
        validate(t, words, "userfn_inline")
        delete words
    }
}

[test(description = "A helper that [template] takes the tag argument from lowers in a shader, also when it keeps a generic argument: its clone holds no local for a type.")]
def test_userfn_template(t : T?) {
    var words <- userfn_template_words()
    t |> equal(words[1], 0x00010300u, "userfn_template: SPIR-V 1.3")
    t |> equal(count_op(words, SpvOp.Function), 1, "both helpers are inlined")
    t |> equal(count_op(words, SpvOp.FMul), 2, "one product per helper")
    validate(t, words, "userfn_template")
    delete words
}

def private has_float_constant(words : array<uint>; value : float) : bool {
    let bits = float_bits_to_uint(value)
    var found = false
    foreach_inst(words) $(opcode : uint; w : array<uint>; opStart : int; opCount : int) {
        if (opcode == uint(SpvOp.Constant) && opCount >= 3 && w[opStart + 2] == bits) {
            found = true
        }
    }
    return found
}

[test(description = "A helper whose clone names the tag that [template] took lowers in a shader, for a generic, an exact and an aliased tag: the local that keeps the type is gone after inference.")]
def test_userfn_template_named(t : T?) {
    var words <- userfn_template_named_words()
    t |> equal(words[1], 0x00010300u, "userfn_template_named: SPIR-V 1.3")
    t |> equal(count_op(words, SpvOp.Function), 1, "the three helpers are inlined")
    t |> equal(count_op(words, SpvOp.FMul), 3, "one product per helper")
    for (size in fixed_array(8.0f, 12.0f, 16.0f)) {
        t |> success(has_float_constant(words, size), "sizeof the tag is the constant {size}")
    }
    validate(t, words, "userfn_template_named")
    delete words
}

var @ssbo @binding = 0 unr_data : array<float>

//! an inlined tail return inside a caller's `for [unroll_full]`
//! body is the call's value, not a return out of the unrolled copy
[compute_shader(local_size_x=64, name="userfn_inline_unrolled_spv"), marker(no_coverage)]
def userfn_inline_unrolled {
    let i = int(gl_GlobalInvocationID.x)
    var acc = 0.0f
    for [unroll_full] (k in range(3)) {
        acc += uf_inl_scaled(unr_data[i], k)
    }
    unr_data[i] = acc
}

[test(description = "An inlined tail return inside a caller's unroll_full loop lowers correctly.")]
def test_userfn_inline_unrolled(t : T?) {
    t |> run("an inlined tail return inside a caller's for [unroll_full]") <| @(t : T?) {
        var words <- clone_to_move(userfn_inline_unrolled_spv)
        t |> equal(count_op(words, SpvOp.Function), 1, "the helper emits no OpFunction")
        t |> equal(count_op(words, SpvOp.ReturnValue), 0, "its tail return is the call's value")
        t |> success(!has_op(words, SpvOp.LoopMerge), "the loop unrolled at emission")
        validate(t, words, "userfn_inline_unrolled")
        delete words
    }
}

[test(description = "spirv_inline kernel-class methods inline a self-method chain.")]
def test_userfn_inline_method(t : T?) {
    t |> run("[spirv_inline] kernel-class methods: a self-method chain " +
            "and a by-reference method, inlined into the kernel") <| @(t : T?) {
        var words <- userfn_inline_method_words()
        t |> equal(words[1], 0x00010300u, "userfn_inline_method: SPIR-V 1.3")
        t |> equal(count_op(words, SpvOp.Function), 1)
        t |> equal(count_op(words, SpvOp.FunctionCall), 0)
        t |> equal(count_op(words, SpvOp.FunctionParameter), 0)
        validate(t, words, "userfn_inline_method")
        delete words
    }
}

[test(description = "A private kernel class's self-method calls lower to its public twin's words.")]
def test_userfn_private_method(t : T?) {
    t |> run("a closed class family's direct method calls lower like the invoke: " +
            "one inlined value method, one called void method") <| @(t : T?) {
        var words <- userfn_private_method_words()
        var twin <- userfn_public_method_words()
        t |> equal(words[1], 0x00010300u, "userfn_private_method: SPIR-V 1.3")
        t |> equal(count_op(words, SpvOp.Function), 2, "the kernel and the called method")
        t |> equal(count_op(words, SpvOp.FunctionCall), 1, "the void method is one call")
        t |> equal(count_op(words, SpvOp.FunctionParameter), 2, "its two parameters, no self")
        t |> equal(length(words), length(twin), "the private family's module is its twin's size")
        var same = length(words) == length(twin)
        for (a, b in words, twin) {
            same = same && a == b
        }
        t |> success(same, "the private family's words are the public twin's")
        validate(t, words, "userfn_private_method")
        delete words
        delete twin
    }
}

[test(description = "A spirv_inline self-method whose ternary arm indexes a member array stays lazy.")]
def test_userfn_inline_lazy(t : T?) {
    t |> run("[spirv_inline] self-method: a ternary arm indexing a member array " +
            "branches under the method's own self") <| @(t : T?) {
        var words <- userfn_inline_lazy_words()
        t |> equal(words[1], SPV_VERSION_1_3, "userfn_inline_lazy: SPIR-V 1.3")
        t |> equal(count_op(words, SpvOp.SelectionMerge), 1,
            "userfn_inline_lazy: the guarded load is a branch")
        t |> equal(count_op(words, SpvOp.Select), 0,
            "userfn_inline_lazy: no eager OpSelect over the member load")
        validate(t, words, "userfn_inline_lazy")
        delete words
    }
}

[test(description = "A helper that reads a module global lowers and validates.")]
def test_userfn_global(t : T?) {
    t |> run("user functions: a helper that reads a module global") <| @(t : T?) {
        var words <- userfn_global_words()
        // entry + uf_lane_seed = 2 OpFunctions.
        t |> equal(count_op(words, SpvOp.Function), 2)
        t |> equal(count_op(words, SpvOp.FunctionCall), 1)
        // uf_lane_seed takes no parameters.
        t |> equal(count_op(words, SpvOp.FunctionParameter), 0)
        t |> equal(count_op(words, SpvOp.ReturnValue), 1)
        validate(t, words, "userfn_global")
        delete words
    }
}
