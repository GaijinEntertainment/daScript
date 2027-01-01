options gen2
require dastest/testing_boost public
require strings
require jit
require daslib/strings_boost
require daslib/rtti
require daslib/ast
require llvm/daslib/llvm_jit_plan
require _exe_test_common

// The JIT cache keys fold the annotations only the backend reads - the AOT hash never sees them
// (modules/dasLLVM/ARCHITECTURE_JIT_ENTRY.md#hint-folds). Each annotation folds after its function's
// name, so the same annotation on a different function is a different key.

def private fold_source_function_hints(t : T?; src : string) : uint64 {
    var h = 0ul
    compile("fold_source_function_hints", src, CodeOfPolicies()) $(ok; prog; errors) {
        t |> success(ok, "the probe source compiles: {errors}")
        if (ok) {
            var funcs : array<FunctionPtr>
            get_this_module(prog) |> for_each_function("") $(fn) {
                funcs |> push(fn)
            }
            h = fold_function_hints(funcs, 0ul)
        }
    }
    return h
}

//! the typed model's verdicts over `src`, folded as a cache key
//! takes them
def private fold_source_exclusions(t : T?; src : string) : uint64 {
    var h = 0ul
    compile("fold_source_exclusions", src, CodeOfPolicies()) $(ok; prog; errors) {
        t |> success(ok, "the probe source compiles: {errors}")
        if (ok) {
            var funcs : array<FunctionPtr>
            get_this_module(prog) |> for_each_function("") $(fn) {
                funcs |> push(fn)
            }
            compute_strict_aliasing_exclusions(funcs)
            h = fold_strict_aliasing_exclusions(funcs, 0ul)
        }
    }
    return h
}

//! two functions over a float buffer; `pun_first` puts the int view
//! in the first, else the second
def private two_views(pun_first : bool) : string {
    let pun = "        let bits & = unsafe(reinterpret<int&>(fa[0]))\n        return float(bits)\n"
    let plain = "        return fa[0]\n"
    let first = pun_first ? pun : plain
    let second = pun_first ? plain : pun
    let head = "options gen2\ndef first_view(var fa : float?) : float \{\n    unsafe \{\n"
    let mid = "{first}    \}\n\}\ndef second_view(var fa : float?) : float \{\n    unsafe \{\n"
    return "{head}{mid}{second}    \}\n\}\n"
}

//! two functions with identical bodies; `on_first` puts `ann` on the first, else on the second
def private two_functions(ann : string; on_first : bool) : string {
    let first = on_first ? "{ann}\n" : ""
    let second = on_first ? "" : "{ann}\n"
    return "options gen2\n{first}def first_mac(a, b, c : double) : double \{\n    return a * b + c\n\}\n{second}def second_mac(a, b, c : double) : double \{\n    return a * b + c\n\}\n"
}

[test(description = "the [hint] fold is a function of the source, and the same hint moved to another function changes the key")]
def test_hint_folds_bind_to_their_function(t : T?) {
    let hint = "[hint(noinline)]"
    t |> equal(fold_source_function_hints(t, two_functions(hint, true)), fold_source_function_hints(t, two_functions(hint, true)), "the fold is a function of the source")
    t |> success(fold_source_function_hints(t, two_functions(hint, true)) != fold_source_function_hints(t, two_functions(hint, false)), "a [hint] moved to another function changes the key")
}

//! a function's typed-model verdict is not in its AOT hash, and it
//! can change through another partition's body
[test(description = "the strict-aliasing exclusion fold is a function of the source, and the punning view moved to another function changes the key")]
def test_an_aliasing_exclusion_rekeys_the_jit_cache(t : T?) {
    let pun_first = fold_source_exclusions(t, two_views(true))
    t |> equal(pun_first, fold_source_exclusions(t, two_views(true)),
        "the fold is a function of the source")
    t |> success(pun_first != fold_source_exclusions(t, two_views(false)),
        "the punning view moved to the other function changes the key")
}

[test(description = "[never_fast_math] changes the fold both JIT cache keys take, and moving it to another function changes it again")]
def test_never_fast_math_rekeys_the_jit_cache(t : T?) {
    let marker = "[never_fast_math]"
    t |> success(fold_source_function_hints(t, two_functions("", true)) != fold_source_function_hints(t, two_functions(marker, true)), "[never_fast_math] changes the fold both cache keys take, so a cached DLL built with the stamp is not served back")
    t |> success(fold_source_function_hints(t, two_functions(marker, true)) != fold_source_function_hints(t, two_functions(marker, false)), "[never_fast_math] moved to another function changes the key")
}

//! checks the dumped IR, not a result: the stamp shows on every
//! host, the numeric failure only on AVX-512
def private expect_unstamped(t : T?; ir, what : string) {
    t |> success(!empty(ir), "the dump carries {what}")
    t |> success(find(ir, "fmul double") >= 0, "{what} keeps its multiply:\n{ir}")
    t |> equal(-1, find(ir, "reassoc"), "{what} carries no fast-math flag:\n{ir}")
}

[test(description = "under options fast_math an unmarked function's multiply is stamped reassoc nsz contract, while a [never_fast_math] function and a block literal in it carry no flag, and pow(x, 2.0) is a product, not a call of the C library", timeout = 1200)]
def test_never_fast_math_keeps_flags_off(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_never_fast_math_root.das", [])
    t |> success(find(out, "MACS 4 4 4") >= 0, "the fixture printed its three results: {tail(out)}")
    t |> success(find(out, "SQUARE 9") >= 0, "the fixture printed the square: {tail(out)}")
    let square = function_ir(out, "`fast_square Cf implementation")
    t |> success(find(square, "fmul reassoc nsz contract float") >= 0,
        "pow(x, 2.0) is a product:\n{square}")
    let fast = function_ir(out, "`fast_mac Cd Cd Cd implementation")
    t |> success(!empty(fast), "the dump carries fast_mac: {tail(out)}")
    t |> success(find(fast, "fmul reassoc nsz contract double") >= 0, "an unmarked function is stamped under options fast_math:\n{fast}")
    expect_unstamped(t, function_ir(out, "`precise_mac Cd Cd Cd implementation"), "the [never_fast_math] function")
    expect_unstamped(t, function_ir(out, "_block_ Cd implementation"), "a block literal in a [never_fast_math] function")
}

[test(description = "in a program with options fast_math a module with options strict_math still calls the runtime for exp, exp2, log2, pow and tanh of a float: the dump holds no LLVM intrinsic for them, and log2 of -1 in a global's initializer is the 0 of the strict body, where the intrinsic answers a NaN", timeout = 1200)]
def test_strict_floats_call_the_runtime_under_fast_math(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_strict_under_fast_math_root.das", [])
    t |> success(find(out, "LOG2 0\n") >= 0, "log2 of -1 is the strict body's: {tail(out)}")
    t |> success(find(out, "REST ") >= 0, "the fixture printed the other four: {tail(out)}")
    for (name in ["exp", "log2", "pow", "tanh"]) {
        t |> equal(-1, find(out, "@llvm.{name}"), "no intrinsic for {name} in the dump")
    }
}

[test(description = "under options fast_math f32_to_f16(float(d)) keeps both its roundings: no fptrunc or fpext carries a flag, the program runs under -jit, and the double whose float is a tie between two halves rounds to the even half 0x3C00", timeout = 1200)]
def test_fast_math_keeps_every_conversion_rounding(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_fast_math_conversions_root.das", [])
    t |> success(find(out, "HALF 0x3c00") >= 0,
        "the tie rounds to the even half 0x3c00, one rounding gives 0x3c01: {tail(out)}")
    let ir = function_ir(out, "`half_of_double Cd implementation")
    t |> success(!empty(ir), "the dump carries half_of_double: {tail(out)}")
    t |> success(find(ir, "fptrunc double") >= 0, "the double-to-float conversion stays:\n{ir}")
    t |> equal(-1, find(ir, "fptrunc reassoc"), "no narrowing carries a fast-math flag:\n{ir}")
    let wide = function_ir(out, "`widened Cf implementation")
    t |> success(!empty(wide), "the dump carries widened: {tail(out)}")
    t |> success(find(wide, "fpext float") >= 0, "the float-to-double conversion stays:\n{wide}")
    t |> equal(-1, find(wide, "fpext reassoc"), "no widening carries a fast-math flag:\n{wide}")
}

[test(description = "under options fast_math tanh of a float4 built for a class without FMA is a tanh: the constant it rounds by is not cancelled", timeout = 1200)]
def test_fast_math_keeps_the_rounding_of_tanh(t : T?) {
    let x64 = get_architecture_name() == "x86_64"
    with_env_variables([(name = "DAS_JIT_BASELINE", value = x64 ? "x86-base" : "")]) {
        let out = jit_dump(t, "modules/dasLLVM/tests/_fast_math_tanh_root.das", [])
        t |> success(find(out, "CLOSE true") >= 0, "tanh is within 1e-6: {tail(out)}")
    }
}

let private TWO_ARRAYS = " C1`Lt`f`Gt`A C1`Lt`f`Gt`A implementation"

let private ONE_INTO_OTHER = " C1`Lt`f`Gt`A 1`Lt`f`Gt`A implementation"

//! runs the loops of _vectorized_math_root.das in the CPU class
//! `baseline`, "" for the host's own
def private check_loop_values(t : T?; baseline : string) : string {
    var out = ""
    with_env_variables([(name = "DAS_JIT_BASELINE", value = baseline)]) {
        out = jit_dump(t, "modules/dasLLVM/tests/_vectorized_math_root.das", [])
        t |> success(find(out, "\nNAN false") >= 0, "a NaN is not close: {tail(out)}")
        t |> success(find(out, "\nROUNDS 37 37") >= 0,
            "'{baseline}' a mad gives the count of rounds: {tail(out)}")
        t |> success(find(out, "\nSUMS true") >= 0, "'{baseline}' sums are exact: {tail(out)}")
        t |> success(find(out, "\nNEAR true true true true") >= 0,
            "'{baseline}' sin, tan, rcp_est and rsqrt_est are close: {tail(out)}")
    }
    return out
}

[test(description = "the loops of _vectorized_math_root.das give the right values in the host's CPU class and, on x86_64, in x86-base, which has neither FMA nor eight lanes", timeout = 1200)]
def test_vectorized_loops_give_the_right_values(t : T?) {
    check_loop_values(t, "")
    if (get_architecture_name() == "x86_64") {
        let out = check_loop_values(t, "x86-base")
        t |> equal(-1, find(out, "llvm.x86.avx."), "x86-base has no eight-lane estimate")
        t |> equal(-1, find(out, "llvm.fmuladd"), "x86-base fuses no mad")
    }
}

[test(description = "on an aarch64 compile rcp_est and rsqrt_est carry no fast-math flag into a [never_fast_math] loop", timeout = 1200)]
def test_a_lane_function_takes_no_fast_math(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_vectorized_math_root.das",
        ["--jit-target=aarch64-unknown-linux-gnu", "--jit-compile-only"])
    for (name in ["`reciprocals", "`reciprocal_roots"]) {
        let ir = function_ir(out, "{name}{ONE_INTO_OTHER}")
        t |> success(find(ir, "fmul <4 x float>") >= 0, "{name} vectorizes:\n{ir}")
        t |> equal(-1, find(ir, "reassoc"), "{name} carries no fast-math flag:\n{ir}")
    }
}

[test(description = "on an x86-avx2 compile loops of sin, tan, rcp_est and rsqrt_est of a float run eight lanes, and no call of a lane function is left in the module", timeout = 1200)]
def test_math_in_a_loop_vectorizes(t : T?) {
    let root = "modules/dasLLVM/tests/_vectorized_math_root.das"
    let out = jit_dump(t, root, x86_avx2_compile_only())
    for (name in ["`sines", "`tangents", "`reciprocals", "`reciprocal_roots"]) {
        let ir = function_ir(out, "{name}{ONE_INTO_OTHER}")
        t |> success(find(ir, "<8 x float>") >= 0, "{name} vectorizes:\n{ir}")
    }
    t |> equal(-1, find(out, "@das."), "every lane function is inlined where it is called")
    let cut = function_ir(out, "`sines{ONE_INTO_OTHER}")
    t |> success(find(cut, "<8 x i32> splat (i32 -2147483648)") >= 0,
        "a number past the range of int is cut to INT_MIN:\n{cut}")
}

[test(description = "on an x86-avx2 compile a loop that sums through mad runs eight lanes under fast math and under each loop hint that asks for the vectorizer, a loop inside included, and stays scalar in a [never_fast_math] function without a hint; the mad that gives a hinted loop its count of rounds stays llvm.fma, or a plain product and sum beside a runtime that does not fuse; a sum of dots adds one number a step", timeout = 1200)]
def test_sums_in_a_loop_vectorize(t : T?) {
    let root = "modules/dasLLVM/tests/_vectorized_math_root.das"
    let out = jit_dump(t, root, x86_avx2_compile_only())
    for (name in ["`fast_sum", "`hinted_sum", "`wide_sum",
                  "`nested_sum", "`nested_while_sum", "`hinted_while_sum"]) {
        let ir = function_ir(out, "{name}{TWO_ARRAYS}")
        t |> success(find(ir, "<8 x float>") >= 0, "{name} vectorizes:\n{ir}")
    }
    for (name in ["`ordered_sum", "`one_wide_sum"]) {
        let ir = function_ir(out, "{name}{TWO_ARRAYS}")
        t |> success(!empty(ir), "the dump carries {name}: {tail(out)}")
        t |> equal(-1, find(ir, " x float>"), "{name} stays scalar:\n{ir}")
        t |> equal(-1, find(ir, "llvm.fmuladd"), "{name} has no llvm.fmuladd:\n{ir}")
    }
    let fused = math_is_fused() || !cpu_supports("fma")
    let step = fused ? "llvm.fma.f32" : "= fmul float %a, %b"
    for (name in ["`hinted_bound", "`hinted_condition"]) {
        let ir = function_ir(out, "{name} Cf Cf Cf implementation")
        t |> success(find(ir, step) >= 0,
            "{name}: a hint leaves the count of rounds alone, {step}:\n{ir}")
        t |> equal(-1, find(ir, "llvm.fmuladd"), "{name} has no llvm.fmuladd:\n{ir}")
    }
    let dots = function_ir(out, "`dot_sum C1`Lt`f4`Gt`A C1`Lt`f4`Gt`A implementation")
    t |> equal(1, length(split(dots, "fadd reassoc")) - 1,
        "a step adds one number to the running sum:\n{dots}")
}

[test(description = "[never_fast_math] sets the function's neverInline flag, so no AST splice moves its arithmetic into an unmarked caller")]
def test_never_fast_math_implies_never_inline(t : T?) {
    let marked = "options gen2\n[never_fast_math]\ndef mac(a, b, c : double) : double \{\n    return a * b + c\n\}\n"
    compile("never_inline_probe", marked, CodeOfPolicies()) $(ok; prog; errors) {
        t |> success(ok, "the probe source compiles: {errors}")
        if (ok) {
            var found = 0
            get_this_module(prog) |> for_each_function("mac") $(fn) {
                found++
                t |> success(fn.moreFlags.neverInline, "an AST splice would move the arithmetic into an unmarked caller, so the marker keeps the function out of it")
            }
            t |> equal(1, found, "the probe defines mac")
        }
    }
}

[test(description = "[hint(no_auto_vectors)] gives the function's implementation the noimplicitfloat attribute and its loop stays scalar, while the same loop unhinted carries neither and vectorizes", timeout = 1200)]
def test_no_auto_vectors_hint(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_no_auto_vectors_root.das", [])
    t |> success(find(out, "ADDS 6 6") >= 0, "both loops add: {tail(out)}")
    let lines <- split(out, "\n")
    let hinted = "`scalar_add 1`Lt`i`Gt`? C1`Lt`Ci`Gt`? Ci implementation"
    let plain = "`vector_add 1`Lt`i`Gt`? C1`Lt`Ci`Gt`? Ci implementation"
    t |> success(find(attr_group_of(lines, hinted), "noimplicitfloat") >= 0,
        "the hinted function carries noimplicitfloat: {attr_group_of(lines, hinted)}")
    let plain_attrs = attr_group_of(lines, plain)
    t |> success(!empty(plain_attrs), "the dump carries vector_add: {tail(out)}")
    t |> equal(-1, find(plain_attrs, "noimplicitfloat"),
        "the unhinted function does not: {plain_attrs}")
    t |> equal(-1, find(function_ir(out, hinted), "x i32>"), "the hinted loop is scalar")
    t |> success(find(function_ir(out, plain), "x i32>") >= 0,
        "the unhinted loop vectorizes, at the target's width")
}

[test(description = "under the keep_alive policy a loop over a range calls the host's hook and still vectorizes, and the log names the policy; without it the same loop calls no hook and the log does not", timeout = 1200)]
def test_keep_alive_loop_vectorizes(t : T?) {
    let root = "modules/dasLLVM/tests/_no_auto_vectors_root.das"
    let loop = "`vector_add 1`Lt`i`Gt`? C1`Lt`Ci`Gt`? Ci implementation"
    let counted = jit_dump(t, root, array<string>(), ["-policy", "keep_alive"])
    let ir = function_ir(counted, loop)
    t |> success(find(counted, "ADDS 6 6") >= 0, "the loop adds: {tail(counted)}")
    t |> success(find(ir, "@jit_keep_alive") >= 0, "the loop calls the hook:\n{ir}")
    t |> success(find(ir, "x i32>") >= 0, "and vectorizes, at the target's width:\n{ir}")
    t |> success(find(counted, "LLVM JIT: keep_alive") >= 0, "the log names the policy")
    let plain = jit_dump(t, root, array<string>())
    t |> equal(-1, find(function_ir(plain, loop), "@jit_keep_alive"), "no hook without the policy")
    t |> equal(-1, find(plain, "LLVM JIT: keep_alive"), "and no line in the log")
}

[test(description = "under the keep_alive policy a short loop is counted when the function or the operator it runs holds a large nest, and not when it runs neither", timeout = 1200)]
def test_keep_alive_counts_a_nest_behind_an_operator(t : T?) {
    let root = "modules/dasLLVM/tests/_keep_alive_nest_root.das"
    let out = jit_dump(t, root, array<string>(), ["-policy", "keep_alive"])
    t |> success(find(out, "NEST true true true") >= 0, "the fixture ran: {tail(out)}")
    let loops = fixed_array("nest_by_call", "nest_by_operator", "nest_by_unary", "short_loop")
    for (name in loops) {
        let counted = name != "short_loop"
        let ir = function_ir(out, "`{name} CS`Lt`Seed`Gt` implementation")
        t |> success(!empty(ir), "the dump carries {name}: {tail(out)}")
        t |> equal(find(ir, "@jit_keep_alive") >= 0, counted, "{name}:\n{ir}")
    }
}

let VEC3_LDU_ROOT = "modules/dasLLVM/tests/_vec3_ldu_root.das"

[test(description = "under [hint(vec3_ldu)] a float3 read from an array leaves the emitter as one four-lane load and an x86-avx2 compile keeps it, and without the hint no four-lane load is emitted", timeout = 1200)]
def test_vec3_ldu_reads_four_lanes(t : T?) {
    let emitted = jit_dump(t, VEC3_LDU_ROOT, ["--jit-opt-level=0"])
    t |> success(find(emitted, "READS 1,2,3 1,2,3") >= 0,
        "both reads return the vector: {tail(emitted)}")
    let wide_read = "`wide_read C1`Lt`f3`Gt`A Ci implementation"
    let wide = function_ir(emitted, wide_read)
    t |> success(!empty(wide), "the dump carries wide_read: {tail(emitted)}")
    t |> success(find(wide, "load <4 x float>") >= 0,
        "the hinted read is one four-lane load:\n{wide}")
    let exact = function_ir(emitted, "`exact_read C1`Lt`f3`Gt`A Ci implementation")
    t |> success(!empty(exact), "the dump carries exact_read: {tail(emitted)}")
    t |> equal(-1, find(exact, "load <4 x float>"),
        "the read without the hint stays inside the vector:\n{exact}")
    let kept = function_ir(jit_dump(t, VEC3_LDU_ROOT, x86_avx2_compile_only()), wide_read)
    t |> success(find(kept, "load <4 x float>") >= 0,
        "an x86-avx2 compile keeps the four-lane load:\n{kept}")
}

[test(description = "under [hint(vec3_ldu)] a float3 the function keeps in its own frame, or in a field of a struct there, is never read four lanes wide, so a loop that sums an array carries three lanes", timeout = 1200)]
def test_vec3_ldu_leaves_frame_slots_alone(t : T?) {
    let emitted = jit_dump(t, VEC3_LDU_ROOT, ["--jit-opt-level=0"])
    t |> success(find(emitted, "SUM 5,7,9") >= 0, "the sum is right: {tail(emitted)}")
    let wide_sum = "`wide_sum C1`Lt`f3`Gt`A implementation"
    let sum = function_ir(emitted, wide_sum)
    t |> success(!empty(sum), "the dump carries wide_sum: {tail(emitted)}")
    t |> success(find(sum, "load <4 x float>") >= 0,
        "the array element is still one four-lane load:\n{sum}")
    t |> equal(-1, find(sum, "load <4 x float>, ptr %variable_acc"),
        "the accumulator is not read four lanes wide:\n{sum}")
    t |> success(find(emitted, "FIELDS 5,7,9") >= 0, "the field sum is right: {tail(emitted)}")
    let fields = function_ir(emitted, "`wide_local_fields C1`Lt`f3`Gt`A implementation")
    t |> success(!empty(fields), "the dump carries wide_local_fields: {tail(emitted)}")
    t |> equal(2, count(fields, "load <4 x float>"),
        "only the two array elements are read four lanes wide, no field of the local:\n{fields}")
    let carried = function_ir(jit_dump(t, VEC3_LDU_ROOT, x86_avx2_compile_only()), wide_sum)
    t |> success(!empty(carried), "the x86-avx2 dump carries wide_sum")
    t |> equal(-1, find(carried, "phi <4 x float>"),
        "the loop carries three lanes:\n{carried}")
}

//! the first line of `ir` that holds `what`, "" when none does
def private line_with(ir, what : string) : string {
    for (ln in split(ir, "\n")) {
        return ln if (find(ln, what) >= 0)
    }
    return ""
}

[test(description = "vload and vstore of a vector in an inlined helper with [hint(noalias)] are one load and one store aligned to 1 that carry the helper's alias scope, with no memcpy; a scalar vload and vstore carry no TBAA class; a bool and an enumeration move in place too", timeout = 1200)]
def test_vload_and_vstore_keep_the_alias_scope(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_vload_scope_root.das", [])
    t |> success(find(out, "SCALE 10 30 STORED true 0x7") >= 0, "the program runs: {tail(out)}")
    let scale = function_ir(out, "`scale 1`Lt`f`Gt`? C1`Lt`f`Gt`? Ci Cf implementation")
    let load = line_with(scale, "load <8 x float>")
    let store = line_with(scale, "store <8 x float>")
    t |> success(find(load, "align 1") >= 0 && find(load, "!alias.scope") >= 0,
        "the load keeps the scope: {load}")
    t |> success(find(store, "align 1") >= 0 && find(store, "!alias.scope") >= 0,
        "the store keeps the scope: {store}")
    t |> equal(-1, find(scale, "llvm.memcpy"), "no copy through a local is left")
    let punned = function_ir(out, "`reads_what_it_stored 1`Lt`u`Gt`? implementation")
    let float_load = line_with(punned, "load float")
    let uint_store = line_with(punned, "store i32 7")
    t |> success(!empty(float_load) && find(float_load, "!tbaa") < 0,
        "the float read of a uint has no class: {float_load}")
    t |> success(!empty(uint_store) && find(uint_store, "!tbaa") < 0,
        "the store has no class: {uint_store}")
    t |> success(find(out, "FLAGS 11 0 2") >= 0, "the bool and the enumeration move: {tail(out)}")
    let flags = function_ir(out, "`flags_and_tones 1`Lt`u8`Gt`? implementation")
    t |> success(find(flags, "!das.untyped") >= 0, "they are the emitter's own accesses: {flags}")
}

[test(description = "for [align = 64] puts llvm.loop.align of 64 bytes on the loop", timeout = 1200)]
def test_loop_align_reaches_the_loop(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_loop_align_root.das", [])
    t |> success(find(out, "SUM 160") >= 0, "the fixture printed its sum: {tail(out)}")
    t |> success(find(out, "!\"llvm.loop.align\", i32 64") >= 0,
        "the loop carries its alignment in bytes: {tail(out)}")
}

[test(description = "an align hint of 48, 0 or 8192 fails the compile with an error naming the value: not a power of two, below 1, above 4096", timeout = 1200)]
def test_loop_align_out_of_rule_fails_the_compile(t : T?) {
    let out = jit_compile_fails(t, "modules/dasLLVM/tests/_loop_align_bad_root.das")
    let rule = "the alignment is a power of two from 1 to 4096 bytes"
    for (bytes in fixed_array(48, 0, 8192)) {
        t |> success(find(out, "loop hint align = {bytes}: {rule}") >= 0,
            "the error names {bytes} and the rule: {tail(out)}")
    }
    t |> equal(-1, find(out, "SUM"), "the program does not run: {tail(out)}")
}

//! a for loop over `n` in each of two functions; `hint` sits on the
//! loop of the first function, else on the loop of the second
def private two_loop_functions(hint : string; on_first : bool) : string {
    let first = on_first ? hint : ""
    let second = on_first ? "" : hint
    let head = "options gen2\ndef first_sum(n : int) : int \{\n    var s = 0\n"
    let mid = "    for {first} (i in range(n)) \{\n        s += i\n    \}\n    return s\n\}\n"
    let next = "def second_sum(n : int) : int \{\n    var s = 0\n"
    let rest = "    for {second} (i in range(n)) \{\n        s += i\n    \}\n    return s\n\}\n"
    return "{head}{mid}{next}{rest}"
}

//! two for loops in one function; `hint` sits on the first loop,
//! else on the second
def private two_loops(hint : string; on_first : bool) : string {
    let first = on_first ? hint : ""
    let second = on_first ? "" : hint
    let head = "options gen2\ndef both_sums(n : int) : int \{\n    var s = 0\n"
    let one = "    for {first} (i in range(n)) \{\n        s += i\n    \}\n"
    let two = "    for {second} (i in range(n)) \{\n        s += i\n    \}\n    return s\n\}\n"
    return "{head}{one}{two}"
}

def private fold_source_loop_hints(t : T?; src : string) : uint64 {
    var h = 0ul
    compile("fold_source_loop_hints", src, CodeOfPolicies()) $(ok; prog; errors) {
        t |> success(ok, "the probe source compiles: {errors}")
        if (ok) {
            var funcs : array<FunctionPtr>
            get_this_module(prog) |> for_each_function("") $(fn) {
                funcs |> push(fn)
            }
            h = fold_loop_hints(funcs, 0ul)
        }
    }
    return h
}

[test(description = "the loop hint fold is a function of the source, and a hint moved to another function or to another loop of one function changes the key")]
def test_loop_hint_fold_binds_to_its_function_and_loop(t : T?) {
    let hint = "[unroll_count = 4]"
    let on_first = fold_source_loop_hints(t, two_loop_functions(hint, true))
    t |> equal(on_first, fold_source_loop_hints(t, two_loop_functions(hint, true)),
        "the fold is a function of the source")
    t |> success(on_first != fold_source_loop_hints(t, two_loop_functions(hint, false)),
        "a loop hint moved to another function changes the key")
    t |> success(fold_source_loop_hints(t, two_loops(hint, true))
        != fold_source_loop_hints(t, two_loops(hint, false)),
        "a loop hint moved to another loop of one function changes the key")
}
