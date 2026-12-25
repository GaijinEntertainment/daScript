options gen2
// the shapes under test compile in-process or run in a spawned
// interpreter child; the UnitTest ABI probes are not declared in AOT
// headers; the copy-order test pins the order the interpreter and JIT
// evaluate a copy in, and AOT takes the C++ compiler's
options no_aot

require UnitTest
require dastest/testing_boost public
require daslib/ast_boost
require daslib/debugger
require daslib/fio
require daslib/strings_boost
require daslib/command_line

def fixture_path() : string => path_join(get_das_root(), "tests/language/_virtual_dead_arm.das")

def fixture_source() : string {
    return [
        "options gen2",
        "",
        "let NC = 4",
        "let RSI = 1",
        "",
        "def body : float \{",
        "    var s0, s1 : float[NC]",
        "    s0[0] = 1.0",
        "    static_if (RSI == 2) \{",
        "        s1[0] = 2.0",
        "    \}",
        "    return s0[0]",
        "\}",
        ""
    ] |> join("\n")
}

class LetMarks : AstVisitor {
    marked : table<string; bool>
    def override preVisitExprLetVariable(_expr : ExprLet?; arg : VariablePtr; _last : bool) : void {
        marked[string(arg.name)] = arg.flags.marked_used
    }
}

[test(description = "with infer-time folding off, a local of the late-resolved type float[NC] used only inside a dead static_if arm is still marked used")]
def test_dead_arm_marks_let_typed_later(t : T?) {
    var inscope access <- make_file_access("")
    set_file_source(access, fixture_path(), fixture_source())
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.export_all = true
            cop.no_optimizations = true
            cop.no_infer_time_folding = true
            compile_file(fixture_path(), access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "the fixture compiles: {issues}")
                return if (!ok)
                var marks = new LetMarks()
                for_each_function(get_this_module(program), "body") $(fn) {
                    make_visitor(*marks) $(adapter) {
                        visit(fn, adapter)
                    }
                }
                t |> equal(marks.marked?["s1"] ?? false, true)
                unsafe {
                    delete marks
                }
            }
        }
    }
}

//! a return that leaves only the inner loop hangs the child, and only
//! a parent process can time a hang out
[test(description = "a private function ending in a nested while-true loop returns from it, so the child exits 0 and prints its accumulated value", timeout = 1200)]
def test_a_private_function_ending_in_a_nested_while_true_returns(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/language/_fixture_nested_while_private.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output, child_deadline(20.0))
    t |> equal(0, rc, "the child returned from run and exited, got:\n{output}")
    t |> success(output |> contains("2129000"),
                 "the child printed the accumulated value, got:\n{output}")
}

def jit_test_abi_mad(a, b, c) => test_abi_mad(a, b, c)

def test_vec_abi(t : T?) {
    {
        t |> success(!jit_enabled()
                     || is_jit_function(@@ < (a, b, c : float2) : float2 > jit_test_abi_mad))
        let a = float2(1, 2)
        let b = float2(3, 4)
        let c = float2(5, 6)
        let tt = test_abi_mad(a, b, c)
        let jt = jit_test_abi_mad(a, b, c)
        t |> equal(tt, jt)
    }

    {
        t |> success(!jit_enabled()
                     || is_jit_function(@@ < (a, b, c : float3) : float3 > jit_test_abi_mad))
        let a = float3(1, 2, 3)
        let b = float3(4, 5, 6)
        let c = float3(7, 8, 9)
        let tt = test_abi_mad(a, b, c)
        let jt = jit_test_abi_mad(a, b, c)
        t |> equal(tt, jt)
    }

    {
        t |> success(!jit_enabled()
                     || is_jit_function(@@ < (a, b, c : float4) : float4 > jit_test_abi_mad))
        let a = float4(1, 2, 3, 4)
        let b = float4(5, 6, 7, 8)
        let c = float4(9, 10, 11, 12)
        let tt = test_abi_mad(a, b, c)
        let jt = jit_test_abi_mad(a, b, c)
        t |> equal(tt, jt)
    }
}

[sideeffects]
def dummy {
    assert(false)
}

def test_func_abi(t : T?) {
    let fnA = @@dummy
    let fnB = test_abi_func(fnA)
    t |> equal(fnA, fnB)
}

[test(description = "a daslang wrapper of the C++ float2, float3 and float4 ABI probe returns the same value as the direct call, JIT-compiled when JIT is on, and a function pointer round-trips through C++ unchanged")]
def test_jit_abi(t : T?) {
    test_vec_abi(t)
    test_func_abi(t)
}

[test(description = "a constant derived from another module's constant, read in an array dimension by three functions under the lint profile, still folds after the node collector has run between the functions", timeout = 1200)]
def test_folded_const_survives_a_node_collect(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("the fixtures sit outside the web build das root")
        return
    }
    let path = path_join(get_das_root(), "tests/language/_fold_memo_fixture.das")
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.export_all = true
            cop.lint_check = true
            cop.no_optimizations = true
            cop.no_infer_time_folding = true
            cop.no_fold_unsafe = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                t |> success(ok, "the fixture compiles: {issues}")
            }
        }
    }
}

def return_path_errors(fixture : string; lint_profile : bool) : tuple<ok : bool; count : int> {
    var res = (ok = false, count = 0)
    let path = path_join(get_das_root(), "tests/language/{fixture}")
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.export_all = true
            cop.no_optimizations = lint_profile
            cop.no_infer_time_folding = lint_profile
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                res.ok = ok
                res.count = length(split(string(issues), "error[30310]")) - 1
            }
        }
    }
    return res
}

[test(description = "the return-path check reports every loop a function can fall out of, in the folded profile and the lint profile alike")]
def test_loops_that_fall_off_the_end_are_reported(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("the fixtures sit outside the web build das root")
        return
    }
    for (lint_profile in [false, true]) {
        let r = return_path_errors("_fixture_loops_fall_off.das", lint_profile)
        t |> success(!r.ok, "the fixture does not compile, lint profile {lint_profile}")
        t |> equal(r.count, 13, "one error per function, lint profile {lint_profile}")
    }
}

[test(description = "a for over non-empty constant ranges and a while (true) with only a dead break need no trailing return, folded or not")]
def test_loops_that_always_return_compile(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("the fixtures sit outside the web build das root")
        return
    }
    for (lint_profile in [false, true]) {
        let r = return_path_errors("_fixture_loops_return.das", lint_profile)
        t |> success(r.ok, "the fixture compiles, lint profile {lint_profile}")
        t |> equal(r.count, 0)
    }
}

struct CopyOrderSmall {
    a, b, c : int
}

struct CopyOrderBig {
    a, b, c, d, e, f, g, h, i, j : int
}

def copy_order_mark(var order : array<int>; mark, index : int) : int {
    order |> push(mark)
    return index
}

[test(description = "interpreter and JIT: a copy between two elements evaluates the right side, then the left")]
def test_copy_evaluates_right_then_left(t : T?) {
    var order : array<int>
    var ints <- [10, 20]
    ints[copy_order_mark(order, 1, 0)] = ints[copy_order_mark(order, 2, 1)]
    t |> equal(ints[0], 20)
    var small : array<CopyOrderSmall>
    small |> resize(2)
    small[1].c = 7
    small[copy_order_mark(order, 3, 0)] = small[copy_order_mark(order, 4, 1)]
    t |> equal(small[0].c, 7)
    var big : array<CopyOrderBig>
    big |> resize(2)
    big[1].j = 9
    big[copy_order_mark(order, 5, 0)] = big[copy_order_mark(order, 6, 1)]
    t |> equal(big[0].j, 9)
    t |> equal(length(order), 6)
    t |> equal(order[0], 2)
    t |> equal(order[1], 1)
    t |> equal(order[2], 4)
    t |> equal(order[3], 3)
    t |> equal(order[4], 6)
    t |> equal(order[5], 5)
}

struct CopyOrderBox {
    v : CopyOrderBig
}

[sideeffects]
def copy_order_retarget(var q : CopyOrderBox?&; var other : CopyOrderBox?; index : int) : int {
    q = other
    return index
}

[unsafe_deref]
def copy_order_into_retargeted(var first, second : CopyOrderBox?; src : array<CopyOrderBig>) {
    var q = first
    q.v = src[copy_order_retarget(q, second, 1)]
}

[test(description = "interpreter and JIT: a copy through a pointer that the right side re-aims writes where the pointer aims after the right side ran")]
def test_copy_destination_follows_the_right_side(t : T?) {
    var first, second : CopyOrderBox
    var src : array<CopyOrderBig>
    src |> resize(2)
    src[1].j = 9
    copy_order_into_retargeted(unsafe(addr(first)), unsafe(addr(second)), src)
    t |> equal(second.v.j, 9)
    t |> equal(first.v.j, 0)
}

[test(description = "a build that fuses two-source nodes also fuses an unchecked field compare, an unchecked field read behind a reference, an if over a compare, a copy between two elements, == and != on enumeration values of every width and sign, and an if over one", timeout = 1200)]
def test_fused_node_shapes(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/language/_fixture_fused_nodes.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output, child_deadline(20.0))
    t |> equal(0, rc, "the child ran, got:\n{output}")
    t |> success(output |> contains("fused 3 true 1 1 6") && output |> contains("enums true 1")
                 && output |> contains("widths 12"),
                 "the child printed its values, got:\n{output}")
    if (!(output |> contains("(AddArgArg_TT<int>"))) {
        t |> skip("this build does not fuse two-source nodes")
        return
    }
    let names = fixed_array("LessArgroArgro_TT<int>", "FieldDerefR2VArg_TT<int>",
        "IfLessThenElseArgArg_TT<int>", "CopyRefValueAnyAny", "EquArgArg_TT<enumeration>",
        "IfNotEquThenElseArgConst_TT<enumeration8>")
    for (name in names) {
        t |> success(output |> contains("({name}"), "{name} is in the node dump, got:\n{output}")
    }
    let of_enums = fixed_array("NotEquArgConst_TT<enumeration>", "EquArgArg_TT<enumeration8>",
        "NotEquArgArg_TT<enumeration8>", "EquArgConst_TT<enumeration8>",
        "EquArgArg_TT<enumeration16>", "NotEquArgArg_TT<enumeration16>",
        "EquArgConst_TT<enumeration16>", "NotEquArgConst_TT<enumeration16>",
        "EquArgArg_TT<enumeration64>", "NotEquArgArg_TT<enumeration64>",
        "EquArgConst_TT<enumeration64>", "NotEquArgConst_TT<enumeration64>")
    for (name in of_enums) {
        t |> success(output |> contains("({name}"), "{name} is in the node dump, got:\n{output}")
    }
}

def unsafe_mark_source(expression : string; method_body : string = "bump() + 1") : string {
    return [
        "options gen2",
        "",
        "struct Holder \{",
        "    value : int = 1",
        "    def bump() : int \{",
        "        return value_of(self)",
        "    \}",
        "    def bump_twice() : int \{",
        "        return {method_body}",
        "    \}",
        "\}",
        "",
        "class Maker \{",
        "    def static make() : int => 2",
        "\}",
        "",
        "def value_of(h : Holder) : int => h.value",
        "",
        "def operator +(a, b : Holder) : int => a.value + b.value",
        "",
        "def operator [](h : Holder; index : int) : int => h.value + index",
        "",
        "[export]",
        "def main() : int \{",
        "    var h = Holder()",
        "    return {expression}",
        "\}",
        ""
    ] |> join("\n")
}

//! the error text of compiling `source` under the no_unsafe policy,
//! empty when it compiles
def no_unsafe_errors(source : string) : string {
    var errors = ""
    var inscope access <- make_file_access("")
    let path = path_join(get_das_root(), "tests/language/_unsafe_mark_fixture.das")
    set_file_source(access, path, source)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.no_unsafe = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                errors = ok ? "" : string(issues)
            }
        }
    }
    return errors
}

[test(description = "an unsafe(...) wrap around a call keeps its mark when inference rewrites the call - a dot call into a plain call, a static method through its class, an operator into its function, a call in a method into a method call - so the no_unsafe policy still rejects it", timeout = 1200)]
def test_unsafe_mark_survives_call_rewrites(t : T?) {
    t |> equal(no_unsafe_errors(unsafe_mark_source("h.value_of()")), "")
    let wraps = ["unsafe(h.value_of())", "unsafe(Maker.make())", "unsafe(h + h)", "unsafe(h[1])"]
    for (wrapped in wraps) {
        let errors = no_unsafe_errors(unsafe_mark_source(wrapped))
        t |> success(find(errors, "31012") >= 0, "{wrapped}: {errors}")
    }
    let in_method = no_unsafe_errors(unsafe_mark_source("h.bump_twice()", "unsafe(bump()) + 1"))
    t |> success(find(in_method, "31012") >= 0, "unsafe(bump()) in a method: {in_method}")
}

[test(description = "an optimized generator resumes a module with inside a loop", timeout = 1200)]
def test_generator_module_with(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("the fixture sits outside the web build das root")
        return
    }
    let path = path_join(get_das_root(), "tests/language/_generator_module_with_fixture.das")
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "the fixture compiles: {issues}")
                return if (!ok)
                simulate(program) $(sok; ctx; errors) {
                    t |> success(sok, "the fixture simulates: {errors}")
                    if (sok) {
                        t |> equal(panic_text() $ { unsafe(invoke_in_context(ctx, "run")); }, "")
                    }
                }
            }
        }
    }
}

[test(description = "a field of an apply walk whose static_if arm folds away leaves no NOP node in the simulated function, with or without an annotation on the block", timeout = 1200)]
def test_folded_apply_field_leaves_no_nop(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/language/_fixture_apply_nodes.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output, child_deadline(20.0))
    t |> equal(0, rc, "the child ran, got:\n{output}")
    t |> success(output |> contains("only_b 4"), "the plain walk printed its value, got:\n{output}")
    t |> success(output |> contains("only_b_annotated 6"), "the annotated walk printed its value")
    t |> success(!(output |> contains("(NOP")), "no NOP node in the dump, got:\n{output}")
}

[test(description = "a program with options stack = 0 runs on the default stack", timeout = 1200)]
def test_zero_stack_option(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let path = path_join(test_temp_dir(), "zero_stack.das")
    let source = [
        "options gen2",
        "options stack = 0",
        "[export]",
        "def main \{",
        "    var values : int[64]",
        "    for (i in range(64)) \{",
        "        values[i] = i",
        "    \}",
        "    print(\"last \{values[63]\}\\n\")",
        "\}",
        ""
    ] |> join("\n")
    fwrite(path, source)
    var output : string
    let das_exe = get_command_line_arguments()[0]
    let code = run_and_capture([das_exe, "-dasroot", get_das_root(), path], output)
    t |> equal(code, 0, output)
    t |> success(find(output, "last 63") >= 0, output)
}
