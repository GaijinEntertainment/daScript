options gen2
//! no_aot: every test here drives the JIT or a JIT-built artifact
options no_aot

require daslib/ast
require daslib/fio
require strings
require dastest/testing_boost
require daslib/strings_boost
require daslib/clargs
require _jit_children
require daslib/ast_boost
require daslib/rtti

[test(description = "an x86 class with no F16C widens halves through the 2^112 scale, vectorized, and the half tests hold under it", timeout = 1200)]
def test_half_widen_without_f16c(t : T?) {
    if (!llvm_jit_enabled() || get_architecture_name() != "x86_64") {
        t |> skip("the x86-base class needs an x86_64 host under the JIT")
        return
    }
    let bin = get_host_binary()
    let windows = get_platform_name() == "windows"
    let baseEnv = windows ? "set DAS_JIT_BASELINE=x86-base&& " : "DAS_JIT_BASELINE=x86-base "
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "half_soft_{ref_time_ticks()}")
    var out : array<string>
    spawn_in_temp("{baseEnv}\"{bin}\" {NO_DLL_CACHE_JIT} \"{WASM_LOWERING_FIXTURE}\" -- "
        + "--jit-compile-only "
        + "--jit-dump=\"{dump}.base\"", out)
    let ln <- split(fread("{dump}.base"), "\n")
    let scales = count_with(ln, "fmul ", "splat (float {TWO_POW_112})")
    t |> success(scales >= 1, "the widening loop vectorizes over the 2^112 scale ({scales} lines)")
    t |> success(count_with(ln, "x half>") == 0 && count_with(ln, "fpext") == 0,
        "no half type reaches the IR")
    remove("{dump}.base", terr)
    var run : array<string>
    let half_tests = "{get_das_root()}/tests/jit_tests/half_convert.das"
    let rc = spawn_in_temp("{baseEnv}\"{bin}\" {NO_DLL_CACHE_JIT} "
        + "\"{get_das_root()}/dastest/dastest.das\" -- --test \"{half_tests}\"", run)
    t |> equal(rc, 0, "the half tests pass under x86-base: {join(run, " | ")}")
}

let BASELINE_FMA_FIXTURE = "{get_das_root()}/tests/jit_tests/_baseline_fma_fixture.das"

[test(description = "under x86-avx2 the uncached JIT emits FMA: float4 sin reduces fused", timeout = 1200)]
def test_baseline_class_reaches_uncached_jit(t : T?) {
    if (!llvm_jit_enabled() || get_architecture_name() != "x86_64" || !cpu_supports("fma")) {
        t |> skip("the x86-avx2 class runs on an x86_64 host with FMA under the JIT")
        return
    }
    let bin = get_host_binary()
    let windows = get_platform_name() == "windows"
    let avx2Env = windows ? "set DAS_JIT_BASELINE=x86-avx2&& " : "DAS_JIT_BASELINE=x86-avx2 "
    var out : array<string>
    let rc = spawn_in_temp("{avx2Env}\"{bin}\" {NO_DLL_CACHE_JIT} \"{BASELINE_FMA_FIXTURE}\"", out)
    t |> equal(rc, 0, "the fixture runs under x86-avx2: {join(out, " | ")}")
    t |> success(count_with(out, "fused") >= 1 && count_with(out, "unfused") == 0,
        "the uncached JIT builds for the class, FMA included: {join(out, " | ")}")
}

[test(description = "under x86-base float4 sin reduces unfused, and the vector math tests hold", timeout = 1200)]
def test_vector_math_under_x86_base(t : T?) {
    if (!llvm_jit_enabled() || get_architecture_name() != "x86_64") {
        t |> skip("the x86-base class needs an x86_64 host under the JIT")
        return
    }
    let bin = get_host_binary()
    let windows = get_platform_name() == "windows"
    let baseEnv = windows ? "set DAS_JIT_BASELINE=x86-base&& " : "DAS_JIT_BASELINE=x86-base "
    var out : array<string>
    let rc = spawn_in_temp("{baseEnv}\"{bin}\" {NO_DLL_CACHE_JIT} \"{BASELINE_FMA_FIXTURE}\"", out)
    t |> equal(rc, 0, "the fixture runs under x86-base: {join(out, " | ")}")
    t |> success(has(out, "unfused"), "the JIT reduces unfused for the class: {join(out, " | ")}")
    if (HOST_FAST_MATH) {
        return
    }
    var run : array<string>
    let math_tests = "{get_das_root()}/modules/dasLLVM/tests/llvm_vector_math.das"
    let rcTests = spawn_in_temp("{baseEnv}\"{bin}\" {NO_DLL_CACHE_JIT} "
        + "\"{get_das_root()}/dastest/dastest.das\" -- --test \"{math_tests}\"", run)
    t |> equal(rcTests, 0, "the vector math tests pass under x86-base: {join(run, " | ")}")
}

[test(description = "a break inside a try arm of a loop whose recover arm can panic leaves the loop under -jit on a cold cache and again on the warm one", timeout = 1200)]
def test_break_inside_a_try_arm_leaves_the_loop_under_jit(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let bin = get_host_binary()
    let cwd = "{OUTPUT_DIR}/break_in_try_{ref_time_ticks()}"   // fresh: round one's cache is cold
    mkdir_rec(cwd)
    let fixture = "{FIXTURE_DIR}/_fixture_break_in_try.das"
    let root = get_das_root()
    for (round in range(2)) {
        var inscope lines : array<string>
        let rc = spawn_child("{shell_cd(cwd)} && \"{bin}\" -dasroot \"{root}\" "
            + "-jit \"{fixture}\"", lines, 600.0)
        let out = join(lines, "\n")
        t |> equal(0, rc, "round {round}: the child runs under -jit, got:\n{out}")
        t |> success(lines |> has("BREAK_IN_TRY 2"),
                     "round {round}: the loop leaves at i == 2, got:\n{out}")
    }
}

[test(description = "a load through an odd int? that a parity test guards is skipped under -jit: the pointer parameter carries no alignment the fold could use", timeout = 1200)]
def test_guarded_load_through_an_odd_pointer_is_skipped(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let bin = get_host_binary()
    let fixture = "{FIXTURE_DIR}/_fixture_misaligned_pointer.das"
    var lines : array<string>
    let rc = spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{fixture}\"", lines)
    let out = join(lines, "\n")
    t |> equal(0, rc, "the guarded load through an odd pointer is skipped, got:\n{out}")
}

[test(description = "a program that calls a builtin taking and returning a wide vector by value with no JIT intrinsic runs interpreted, and under -jit its compile fails with an error that names the builtin", timeout = 1200)]
def test_wide_builtin_with_no_intrinsic_fails_the_jit_compile(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let bin = get_host_binary()
    let fixture = "{FIXTURE_DIR}/_fixture_wide_builtin_no_intrinsic.das"
    var interpreted : array<string>
    let rcInterpreted = spawn_in_temp("\"{bin}\" -dasroot \"{get_das_root()}\" \"{fixture}\"",
                                      interpreted)
    t |> equal(0, rcInterpreted, "the program runs interpreted, got:\n{join(interpreted, "\n")}")
    t |> success(interpreted |> has("WIDE_BUMP 2,3,4,5,6,7,8,9"), "every lane is bumped")
    var lines : array<string>
    let rc = spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{fixture}\"", lines)
    let out = join(lines, "\n")
    t |> success(rc != 0, "the compile under -jit fails, got:\n{out}")
    let expectedError = ("`UnitTest::wide_bump_no_intrinsic` takes or returns a wide vector "
        + "by value and has no JIT intrinsic")
    t |> success(out |> find(expectedError) >= 0, "the error names the builtin, got:\n{out}")
}

def private launder_calls(dump : string) : int {
    let ln <- split(fread(dump), "\n")
    return count_with(ln, "call ptr @llvm.launder.invariant.group")
}

//! the launder calls of a one-module and a split build of `fixture`
def private hidden_bases(t : T?; fixture : string) : tuple<one : int; split : int> {
    let bin = get_host_binary()
    let root = get_das_root()
    let cwd = "{OUTPUT_DIR}/solid_base_{ref_time_ticks()}"   // fresh: a cold cache
    mkdir_rec(cwd)
    var out : array<string>
    let rc_one = spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{fixture}\" "
        + "-- --jit-dump=\"{cwd}/one.ll\"", out)
    t |> equal(rc_one, 0, "the one-module child runs, got:\n{join(out, "\n")}")
    var split_out : array<string>
    let rc_split = spawn_child("{shell_cd(cwd)} && \"{bin}\" -dasroot \"{root}\" -no-module-cache "
        + "-jit \"{fixture}\" -- --jit-dump=split.ll", split_out, 600.0)
    t |> equal(rc_split, 0, "the split child runs, got:\n{join(split_out, "\n")}")
    let res = (one = launder_calls("{cwd}/one.ll"), split = launder_calls("{cwd}/split.ll"))
    rmdir_rec_result(cwd)
    return res
}

[test(description = "under solid_context the address of a global array a loop indexes - shared or not, the first global of its block or a later one - reaches code generation hidden in the one-module and the split build, and a scalar global's does not", timeout = 1200)]
def test_solid_array_base_is_hidden_from_codegen(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let hidden = hidden_bases(t, "{FIXTURE_DIR}/_fixture_solid_array_base.das")
    t |> equal(hidden.one, 3, "the one-module build hides the three arrays alone")
    t |> equal(hidden.split, 3, "the split build hides them too")
}

//! the constants only the `n == 126` branches of the fixture's
//! `inner` and `leaf` add: the IR lines holding one count that branch
let INNER_MARKER = "123456789"
let LEAF_MARKER = "987654321"

//! what a child printed, and its IR dump
struct private FixtureRun {
    rc : int
    out : string
    ir : array<string>
}

//! runs `fixture` under the uncached JIT, or builds an exe of it and
//! deletes that, with `flags` after the separator
def private fixture_run(fixture : string; exe : bool; flags : string) : FixtureRun {
    let stem = path_join(OUTPUT_DIR, "{fixture}_{ref_time_ticks()}")
    let exe_mode = "-dasroot \"{get_das_root()}\" -exe -output \"{stem}.exe\""
    var lines : array<string>
    let rc = spawn_in_temp("\"{get_host_binary()}\" {exe ? exe_mode : NO_DLL_CACHE_JIT} "
        + "\"{FIXTURE_DIR}/{fixture}\" -- --jit-dump=\"{stem}.ll\" {flags}", lines)
    var ir <- split(fread("{stem}.ll"), "\n")
    var terr : string
    remove("{stem}.ll", terr)
    if (exe) {
        remove("{stem}.exe", terr)
    }
    return <- FixtureRun(rc = rc, out = join(lines, "\n"), ir <- ir)
}

//! what a panic wrapper child printed, and its marker line counts
struct private PanicWrapperRun {
    rc : int
    out : string
    inner_lines : int
    leaf_lines : int
}

def private panic_wrapper_child(fixture, flags : string) : PanicWrapperRun {
    let run <- fixture_run(fixture, false, flags)
    return PanicWrapperRun(rc = run.rc, out = run.out,
        inner_lines = count_with(run.ir, INNER_MARKER),
        leaf_lines = count_with(run.ir, LEAF_MARKER))
}

[test(description = "a function only JIT code calls gets a panic wrapper, so LLVM deletes its branch no caller reaches; one an interpreted function uses, or another module takes by @@, keeps its real wrapper; a panic wrapper forced on a function reports an outside call, and the flag announces itself", timeout = 1200)]
def test_panic_wrapper_leaves_llvm_the_real_callers(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let fixture = "_fixture_panic_wrapper.das"
    t |> run("a JIT run panic-wraps what only JIT code calls") @(t : T?) {
        let run = panic_wrapper_child(fixture, "--outside-call")
        t |> equal(run.rc, 0, "the interpreted caller runs, got:\n{run.out}")
        t |> success(find(run.out, "PANIC_WRAPPER 117") >= 0,
            "every caller adds up, got:\n{run.out}")
        t |> success(run.inner_lines > 0, "inner's wrapper may pass any value, so its branch stays")
        t |> equal(run.leaf_lines, 0, "LLVM sees every caller of leaf")
    }
    t |> run("the wrapper state keeps every real wrapper") @(t : T?) {
        let run = panic_wrapper_child(fixture, "--jit-wrappers=wrapper")
        t |> equal(run.rc, 0, "the child runs, got:\n{run.out}")
        t |> success(run.leaf_lines > 0, "leaf's wrapper may pass any value, so its branch stays")
        t |> success(find(run.out, "--jit-wrappers=wrapper replaces") >= 0,
            "the flag announces itself, got:\n{run.out}")
    }
    t |> run("the panic state looks for no caller and keeps a far @@ target") @(t : T?) {
        let run = panic_wrapper_child(fixture, "--jit-wrappers=panic")
        t |> equal(run.rc, 0, "the JIT callers and the invoke run, got:\n{run.out}")
        t |> success(find(run.out, "PANIC_WRAPPER 114") >= 0,
            "the JIT callers add up, got:\n{run.out}")
        t |> equal(run.inner_lines, 0, "LLVM sees every caller of inner")
    }
    t |> run("a panic wrapper reports a call from outside JIT code") @(t : T?) {
        let run = panic_wrapper_child(fixture, "--jit-wrappers=panic --outside-call")
        t |> success(run.rc != 0, "the child fails, got:\n{run.out}")
        t |> success(find(run.out, "inner was called from outside JIT code") >= 0,
            "the panic names the function, got:\n{run.out}")
    }
    t |> run("an unknown state is reported and the mode's own stays") @(t : T?) {
        let run = panic_wrapper_child(fixture, "--jit-wrappers=never --outside-call")
        t |> equal(run.rc, 0, "the child runs, got:\n{run.out}")
        t |> success(find(run.out, "--jit-wrappers takes wrapper, panic or auto, not 'never'") >= 0,
            "the flag's error names the value, got:\n{run.out}")
        t |> equal(run.leaf_lines, 0, "the JIT run's own state still gives leaf its panic wrapper")
    }
}

[test(description = "a size build at level 1 marks its functions optsize and at level 2 minsize too, under the JIT, in an exe of one unit and in a split one; an optnone function takes neither, and the program runs", timeout = 1200)]
def test_size_build_marks_its_functions(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let split_exe = "--jit-split-modules=1 --jit-obj-cache=0"
    for (exe, build in [false, true, true], ["", "", split_exe]) {
        for (level in range(1, 3)) {
            let flags = "--jit-size-level={level} {build}"
            let run <- fixture_run("_fixture_size_build.das", exe, flags)
            t |> equal(run.rc, 0, "exe {exe} {flags}: the child succeeds, got:\n{run.out}")
            if (!exe) {
                t |> success(find(run.out, "SIZE_BUILD 4950 7") >= 0, "{flags}: got:\n{run.out}")
            }
            let marked = count_with(run.ir, "attributes #", " optsize ")
            t |> success(marked > 0, "exe {exe} {flags}: functions ask for small code")
            let smallest = count_with(run.ir, "attributes #", " minsize ")
            t |> equal(smallest > 0, level == 2, "exe {exe} {flags}: level 2 asks for the smallest")
            let plain = count_with(run.ir, "attributes #", " optnone ")
            t |> success(plain > 0, "exe {exe} {flags}: the optnone function is in the dump")
            t |> equal(count_with(run.ir, " optnone ", " optsize "), 0,
                "exe {exe} {flags}: it takes no size mark")
        }
    }
}

//! the constant only the `mode == 126` branch of `rare` adds
let RARE_MARKER = "192837465"

//! the IR lines of a build of the one-caller fixture under `flags`
def private one_caller_ir(t : T?; exe : bool; flags : string) : array<string> {
    var run <- fixture_run("_fixture_one_caller.das", exe, flags)
    t |> equal(run.rc, 0, "exe {exe} {flags}: the child succeeds, got:\n{run.out}")
    t |> success(count_with(run.ir, "define ") > 0, "exe {exe} {flags}: the dump holds the program")
    return <- run.ir
}

[test(description = "a function over the inline threshold that a loop calls from one place stays a private function in a one-unit JIT build and in an exe with either kind of wrapper, internal with debug info, and a size build inlines it; the branch its caller never takes is gone, a function called from two places and a noinline one still get the struct they read by value, and a small function with one caller leaves no body", timeout = 1200)]
def test_one_caller_is_inlined_by_cost(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    for (exe, flags in [false, true, true], ["", "", "--jit-wrappers=wrapper"]) {
        var inscope ir <- one_caller_ir(t, exe, flags)
        let what = "exe {exe} {flags}"
        t |> equal(count_with(ir, "define private", "`rare "), 1, "{what}: rare has its body")
        t |> equal(count_with(ir, RARE_MARKER), 0, "{what}: LLVM sees rare's one caller")
        for (name in ["`twice ", "`kept "]) {
            t |> equal(count_with(ir, name, "%step.0"), 1, "{what}: {name} takes a value")
        }
        t |> equal(count_with(ir, "define ", "`spin Ci implementation"), 0,
            "{what}: spin is inlined and deleted")
    }
    let debug <- one_caller_ir(t, false, "--jit-debug")
    t |> equal(count_with(debug, "define internal", "`rare "), 1, "rare is internal again")
    let sized <- one_caller_ir(t, false, "--jit-size-level=1")
    t |> equal(count_with(sized, "define private", "`rare "), 0, "a size build inlines rare")
}

[test(description = "under solid_context a function that only reads the block gets it as an argument, and the array it indexes through that argument is hidden too", timeout = 1200)]
def test_solid_array_base_is_hidden_behind_a_promoted_argument(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the child runs under -jit, which this build does not carry")
        return
    }
    let hidden = hidden_bases(t, "{FIXTURE_DIR}/_fixture_solid_promoted_block.das")
    t |> equal(hidden.one, 1, "the one-module build hides the array")
    t |> equal(hidden.split, 1, "the split build hides it too")
}

//! the lines of a child that runs `fixture` of this folder under
//! `-jit` with `flags`, its module cache in the file `cache`
def private jit_fixture_lines(fixture : string; flags : array<string>;
                              cache : string) : array<string> {
    var args <- [get_host_binary(), "-dasroot", get_das_root(), "-jit", "-jit-no-cache",
        "-module-cache", cache]
    args |> push_from(flags)
    args |> push("{FIXTURE_DIR}/{fixture}")
    var output : string
    mkdir_rec(OUTPUT_DIR)
    run_and_capture(args, OUTPUT_DIR, ["DAS_LOG_LEVEL=info"], output, 300.0)
    return <- split(output, "\n")
}

let private ASM_DRIVER = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"

//! the same under the x86-64 JIT of dasAsm
def private asm_fixture_lines(fixture : string; flags : array<string>;
                              cache : string) : array<string> {
    var driven <- ["-jit-driver", ASM_DRIVER]
    driven |> push_from(flags)
    return <- jit_fixture_lines(fixture, driven, cache)
}

//! true where the x86-64 JIT of dasAsm runs: an x86_64 host that is
//! not macOS
def private asm_jit_host() : bool =>
    get_architecture_name() == "x86_64" && get_platform_name() != "darwin"

[test(description = "the x86-64 JIT of dasAsm compiles a program before its bodies are simulated, itself only under -jit-self and a macro module made after it only under -jit-macro-modules, on a cold compile and on one the module cache serves, a served macro module under the policies of the compile", timeout = 1200)]
def test_asm_jit_takes_macro_contexts_on_request(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let caches = path_join(OUTPUT_DIR, "asm_macro_{ref_time_ticks()}")
    let main = "_fixture_jit_macro_main.das"
    let no_flags : array<string>
    let plain <- asm_fixture_lines(main, no_flags, "{caches}_plain.cache")
    t |> success(has(plain, "answer=42"), "the fixture runs: {join(plain, " | ")}")
    t |> equal(count_with(plain, "jit_x64: before bodies,"), 1,
        "the program is compiled before its bodies")
    t |> equal(count_with(plain, "functions native"), 1, "and it is compiled once")
    t |> equal(count_with(plain, "jit_x64: macro module"), 0,
        "no macro context is compiled unasked")
    for (served in range(2)) {
        var inscope own <- asm_fixture_lines(main, ["-jit-self"], "{caches}_self.cache")
        t |> success(has(own, "answer=42"), "the fixture runs under -jit-self: {join(own, " | ")}")
        t |> equal(count_with(own, "deser: clean"), served,
            "the module cache serves the second run alone, run {served}")
        t |> equal(count_with(own, "jit_x64: macro module jit_x64_link:"), 1,
            "the JIT compiles itself, run {served}")
        t |> equal(count_with(own, "macro module jit_x64_link: before bodies"), 0,
            "its own context is compiled after its bodies, run {served}")
        t |> equal(count_with(own, "macro module _fixture_jit_macro_module"), 0,
            "and no other macro context, run {served}")
        var inscope both <- asm_fixture_lines(main, ["-jit-self", "-jit-macro-modules"],
            "{caches}_both.cache")
        t |> success(has(both, "answer=42"),
            "the macro of a compiled macro module runs: {join(both, " | ")}")
        t |> equal(count_with(both, "deser: clean"), served,
            "the module cache serves the second run alone, run {served}")
        let taken = "jit_x64: macro module _fixture_jit_macro_module: before bodies,"
        t |> equal(count_with(both, taken), 1,
            "the macro module is compiled before its bodies, run {served}")
        var inscope picky <- asm_fixture_lines(main, ["-jit-macro-modules", "-policy",
            "jit_jit_all_functions=false"], "{caches}_picky.cache")
        t |> equal(count_with(picky, "{taken} 0 functions native"), 1,
            "the macro module is compiled under the compile's policies, run {served}")
    }
    var terr : string
    for (name in ["plain", "self", "both", "picky"]) {
        remove("{caches}_{name}.cache", terr)
    }
}

[test(description = "a function with typeinfo ast_typedecl in a program without rtti is left to the interpreter by the x86-64 JIT of dasAsm, so the compile fails with the interpreter's error as it does with no JIT", timeout = 1200)]
def test_asm_jit_leaves_ast_typedecl_without_rtti(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let cache = path_join(OUTPUT_DIR, "asm_typedecl_{ref_time_ticks()}.cache")
    let no_flags : array<string>
    let lines <- asm_fixture_lines("_fixture_jit_typedecl_no_rtti.das", no_flags, cache)
    t |> equal(count_with(lines, "ast_typedecl requires `options rtti`"), 1,
        "the interpreter's error: {join(lines, " | ")}")
    t |> equal(count_with(lines, "is_int=true"), 0, "the program does not run")
    var terr : string
    remove(cache, terr)
}

[test(description = "a program the LLVM JIT drives is left to it by the x86-64 JIT of dasAsm it also requires, and one the build's dasAsm driver drives is compiled once", timeout = 1200)]
def test_asm_jit_leaves_a_program_of_the_llvm_jit(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let cache = path_join(OUTPUT_DIR, "asm_required_{ref_time_ticks()}.cache")
    let no_flags : array<string>
    let lines <- jit_fixture_lines("_fixture_jit_requires_asm.das", no_flags, cache)
    let by_llvm = has(lines, "driver=[just_in_time]")
    t |> success(by_llvm || has(lines, "driver=[just_in_time_x64_asm]"),
        "the fixture runs under the build's JIT: {join(lines, " | ")}")
    t |> equal(count_with(lines, "jit_x64: "), by_llvm ? 0 : 1,
        "dasAsm compiles the program only where it is the driver")
    var terr : string
    remove(cache, terr)
}

[test(description = "a context another simulate macro owns is left to it by the x86-64 JIT of dasAsm the program also requires", timeout = 1200)]
def test_asm_jit_leaves_a_context_another_macro_owns(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let cache = path_join(OUTPUT_DIR, "asm_other_owner_{ref_time_ticks()}.cache")
    let lines <- jit_fixture_lines("_fixture_jit_requires_asm.das",
        ["-jit-driver", "{FIXTURE_DIR}/_fixture_jit_owner_driver.das"], cache)
    t |> success(has(lines, "driver=[_fixture_jit_owner_driver]"),
        "the fixture runs under the driver that owns it: {join(lines, " | ")}")
    t |> equal(count_with(lines, "jit_x64: "), 0, "dasAsm compiles nothing of it")
    var terr : string
    remove(cache, terr)
}

//! the semantic hash of `main` of the fixture that requires dasAsm,
//! compiled and simulated here under that JIT with every function
//! offered to it, or none
def private asm_main_hash(t : T?; everything : bool) : uint64 {
    var res = 0ul
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.keep_symbol_tables = true
            cop.jit_enabled = true
            cop.jit_driver := ASM_DRIVER
            cop.jit_jit_all_functions = everything
            let root = "{FIXTURE_DIR}/_fixture_jit_requires_asm.das"
            compile_file(root, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                return if (!ok)
                simulate(program) $(sok; _context; serrors) {
                    t |> success(sok, "{serrors}")
                    return if (!sok)
                    let main = find_unique_function(get_this_module(program), "main")
                    res = function_hash(program, main)
                }
            }
        }
    }
    return res
}

[test(description = "a context in which the x86-64 JIT of dasAsm compiled a function has no semantic hashes, and one in which it compiled nothing keeps them", timeout = 1200)]
def test_asm_jit_owns_only_a_context_it_compiled(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    t |> equal(asm_main_hash(t, true), 0ul, "an owned context has no semantic hash")
    t |> success(asm_main_hash(t, false) != 0ul, "a context nothing compiled in is not owned")
}

//! the size of the code the x86-64 JIT of dasAsm reports in `lines`,
//! or -1 when it reports none
def private asm_code_bytes(lines : array<string>) : int {
    for (ln in lines) {
        continue if (find(ln, "functions native") < 0)
        for (part in split(ln, ", ")) {
            let unit = " bytes of code"
            return to_int(slice(part, 0, length(part) - length(unit))) if (ends_with(part, unit))
        }
    }
    return -1
}

[test(description = "the options _jit_align, _jit_function_align and _jit_dump script pins of the x86-64 JIT of dasAsm take effect with no command-line flag: loop heads at 256 bytes grow the code, functions at no alignment shrink it, and only the dump pin writes the code and its map, under the -output folder", timeout = 1200)]
def test_asm_jit_script_pins(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    var sizes : table<string; int>
    var dumped : table<string; bool>
    for (pin in ["plain", "align", "function_align", "dump"]) {
        let out = path_join(OUTPUT_DIR, "asm_pins_{pin}_{ref_time_ticks()}")
        let cache = "{out}.cache"
        let fixture = "_fixture_jit_asm_pins_{pin}"
        var inscope lines <- asm_fixture_lines("{fixture}.das", ["-output", out], cache)
        t |> success(has(lines, "pins="), "the {pin} fixture runs: {join(lines, " | ")}")
        sizes |> insert(pin, asm_code_bytes(lines))
        let prefix = path_join(out, fixture)
        dumped |> insert(pin, stat("{prefix}.bin").is_valid && stat("{prefix}.map").is_valid)
        var terr : string
        remove(cache, terr)
    }
    t |> success(dumped?["dump"] ?? false,
        "the _jit_dump pin writes the code and its map under -output: {dumped}")
    for (pin in ["plain", "align", "function_align"]) {
        t |> success(!(dumped?[pin] ?? true), "the {pin} fixture dumps nothing: {dumped}")
    }
    let plain = sizes?["plain"] ?? -1
    t |> success(plain > 0, "the JIT reports the size of its code")
    t |> success((sizes?["align"] ?? -1) > plain, "the _jit_align pin pads the loop heads: {sizes}")
    t |> success((sizes?["function_align"] ?? -1) < plain,
        "the _jit_function_align pin packs the functions: {sizes}")
}

//! the lines of a dasAsm x86-64 JIT run of `source` in `work`, blob
//! cache on, module cache in `cache`; every run takes one
//! environment, which the blob's key folds
def private asm_blob_lines(work, source : string; flags : array<string>;
                           cache : string = "module.cache";
                           script_args : array<string> = array<string>()) : array<string> {
    var args <- [get_host_binary(), "-dasroot", get_das_root(), "-jit", "-jit-driver", ASM_DRIVER,
        "-module-cache", path_join(work, cache)]
    args |> push_from(flags)
    args |> push(source)
    args |> push_from(script_args)
    var output : string
    let env <- ["DAS_LOG_LEVEL=info", "DAS_JIT_MANIFEST={path_join(work, "manifest")}"]
    run_and_capture(args, work, env, output, 300.0)
    return <- split(output, "\n")
}

//! the line of `lines` that starts with `prefix`, empty when none
//! does
def private line_with(lines : array<string>; prefix : string) : string {
    for (ln in lines) {
        return ln if (starts_with(ln, prefix))
    }
    return ""
}

//! a new folder of `OUTPUT_DIR` holding the fixtures `files`, the
//! program first; the program's path
def private staged(name : string; files : array<string>) : tuple<work : string; source : string> {
    let work = path_join(OUTPUT_DIR, "{name}_{ref_time_ticks()}")
    mkdir_rec(work)
    for (file in files) {
        fwrite(path_join(work, file), fread("{FIXTURE_DIR}/{file}"))
    }
    return (work = work, source = path_join(work, files[0]))
}

def private asm_blob_work(name : string) : tuple<work : string; source : string> =>
    staged(name, ["_fixture_jit_asm_blob.das", "_fixture_jit_asm_blob_dep.das"])

//! a run that compiled its program and loaded no saved code
def private compiles_afresh(t : T?; lines : array<string>; what : string) {
    t |> equal(count_with(lines, "functions native"), 1, "{what} compiles: {join(lines, " | ")}")
    t |> equal(count_with(lines, "jit_x64: loaded"), 0, "{what} loads nothing")
}

[test(description = "the x86-64 JIT of dasAsm saves a program's native code keyed on its sources and switches: the next run loads it, runs it native, answers the same and records it for the cache sweep; -jit-no-cache, another module cache, a --jit-align switch, an edit of the program and an edit of a module it requires each compile again", timeout = 1200)]
def test_asm_jit_saves_and_loads_native_code(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let at = asm_blob_work("asm_blob")
    let no_flags : array<string>
    let first <- asm_blob_lines(at.work, at.source, no_flags)
    let answer = line_with(first, "blob=")
    t |> success(!empty(answer), "the program runs: {join(first, " | ")}")
    t |> equal(count_with(first, "functions native"), 1, "the first run compiles")
    t |> equal(count_with(first, "jit_x64: loaded"), 0, "and loads nothing")
    let second <- asm_blob_lines(at.work, at.source, no_flags)
    t |> success(has(second, answer), "the loaded code answers the same: {join(second, " | ")}")
    t |> equal(count_with(second, "jit_x64: loaded"), 1, "the second run loads the saved code")
    t |> equal(count_with(second, "functions native"), 0, "and compiles nothing")
    t |> success(has(second, "native=true"),
        "the loaded function runs native: {join(second, " | ")}")
    var recorded = 0
    dir(path_join(at.work, "manifest")) $(name) {
        recorded += starts_with(name, "_anon_jit_x64.") ? 1 : 0
    }
    t |> equal(recorded, 1, "the load is recorded for the cache sweep")
    var inscope uncached <- asm_blob_lines(at.work, at.source, ["-jit-no-cache"])
    compiles_afresh(t, uncached, "-jit-no-cache")
    var inscope aligned <- asm_blob_lines(at.work, at.source, no_flags, "module.cache",
                                          ["--", "--jit-align", "64"])
    compiles_afresh(t, aligned, "a --jit-align switch")
    var inscope elsewhere <- asm_blob_lines(at.work, at.source, no_flags, "other.cache")
    compiles_afresh(t, elsewhere, "another module cache")
    let dep = path_join(at.work, "_fixture_jit_asm_blob_dep.das")
    fwrite(dep, replace(fread(dep), "x + 1", "x + 2"))
    let edited <- asm_blob_lines(at.work, at.source, no_flags)
    let changed = line_with(edited, "blob=")
    t |> success(!empty(changed) && changed != answer,
        "an edit of a required module changes the answer: {join(edited, " | ")}")
    t |> equal(count_with(edited, "functions native"), 1, "and compiles again")
    t |> equal(count_with(edited, "jit_x64: loaded"), 0,
        "and loads nothing saved for the old module")
    fwrite(at.source, "{fread(at.source)}\n// edited\n")
    let main_edited <- asm_blob_lines(at.work, at.source, no_flags)
    t |> success(has(main_edited, changed), "the edited program runs: {join(main_edited, " | ")}")
    t |> equal(count_with(main_edited, "functions native"), 1, "an edited program compiles again")
    t |> equal(count_with(main_edited, "jit_x64: loaded"), 0,
        "and loads nothing saved for the old one")
    var error : string
    rmdir_rec(at.work, error)
}

//! how many files match `pattern` in `folder`, 0 when there is no
//! such folder
def private files_like(folder, pattern : string) : int {
    var count = 0
    return 0 if (!stat(folder).is_valid)
    glob(folder, pattern) $(_, is_dir) {
        count += is_dir ? 0 : 1
    }
    return count
}

[test(description = "with -output the x86-64 JIT of dasAsm saves a program's native code in that folder: the next run with the same folder loads it, the run's own .cache/daslang gets no saved code, and neither run leaves a record for the cache sweep", timeout = 1200)]
def test_asm_jit_saves_under_the_output_folder(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let at = asm_blob_work("asm_blob_output")
    let out = path_join(at.work, "out")
    let first <- asm_blob_lines(at.work, at.source, ["-output", out])
    let answer = line_with(first, "blob=")
    t |> success(!empty(answer), "the program runs: {join(first, " | ")}")
    compiles_afresh(t, first, "the first run")
    t |> equal(files_like(path_join(out, "_anon_jit_x64"), "*.blob"), 1,
        "the code is saved under -output")
    t |> success(!stat(path_join(at.work, ".cache/daslang/_anon_jit_x64")).is_valid,
        "and not under .cache/daslang")
    let second <- asm_blob_lines(at.work, at.source, ["-output", out])
    t |> success(has(second, answer), "the loaded code answers the same: {join(second, " | ")}")
    t |> equal(count_with(second, "jit_x64: loaded"), 1, "the second run loads the saved code")
    t |> equal(count_with(second, "functions native"), 0, "and compiles nothing")
    t |> equal(files_like(path_join(at.work, "manifest"), "_anon_jit_x64.*"), 0,
        "neither the save nor the load is recorded")
    var error : string
    rmdir_rec(at.work, error)
}

[test(description = "under -jit-self the x86-64 JIT of dasAsm saves the native code of its own macro context too: the run after the one that saves it loads both that and the program's, and compiles neither", timeout = 1200)]
def test_asm_jit_self_loads_its_own_saved_code(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let at = asm_blob_work("asm_blob_self")
    var last : array<string>
    for (_run in range(3)) {
        delete last
        last <- asm_blob_lines(at.work, at.source, ["-jit-self"])
    }
    t |> success(!empty(line_with(last, "blob=")), "the program runs: {join(last, " | ")}")
    t |> equal(count_with(last, "jit_x64: loaded"), 2,
        "the third run loads its own code and the program's")
    t |> equal(count_with(last, "jit_x64: macro module jit_x64_link:"), 0,
        "and compiles no macro context")
    t |> equal(count_with(last, "functions native"), 0, "nor the program")
    var error : string
    rmdir_rec(at.work, error)
}

[test(description = "the x86-64 JIT of dasAsm keeps no saved code for a macro module the compile parses from source: after an edit of the module the program gets the edited macro's answer", timeout = 1200)]
def test_asm_jit_runs_an_edited_macro_module(t : T?) {
    if (!asm_jit_host()) {
        t |> skip("the x86-64 JIT of dasAsm needs an x86_64 host that is not macOS")
        return
    }
    let at = staged("asm_blob_macro",
        ["_fixture_jit_macro_main.das", "_fixture_jit_macro_module.das"])
    let flags <- ["-jit-self", "-jit-macro-modules"]
    let first <- asm_blob_lines(at.work, at.source, flags)
    t |> success(has(first, "answer=42"), "the macro answers: {join(first, " | ")}")
    let macros = path_join(at.work, "_fixture_jit_macro_module.das")
    fwrite(macros, replace(fread(macros), "? 42 : 0", "? 43 : 0"))
    let edited <- asm_blob_lines(at.work, at.source, flags)
    t |> success(has(edited, "answer=43"), "the edited macro answers: {join(edited, " | ")}")
    var error : string
    rmdir_rec(at.work, error)
}
