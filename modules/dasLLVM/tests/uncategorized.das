options gen2
require dastest/testing_boost public
require daslib/module_path
require daslib/fio
require daslib/strings_boost
require daslib/ast_boost
require daslib/rtti
require daslib/debugger
require strings
require math
require llvm/daslib/llvm_jit_common
require llvm/daslib/llvm_jit_lower
require daslib/cpu_class
require llvm/bindings/llvm_func
require llvm/bindings/llvm_enum
require llvm/bindings/llvm_struct
require daslib/safe_addr
require daslib/jit_cli
require llvm/daslib/llvm_jit_run
require _llvm_cache_common
require _spawn_common
require _exe_test_common
require asm/jit_x64
require ../../dasAsm/tests/_vector_forms.das
require ../../dasAsm/tests/_vector_values.das

// The module cache's corruption self-heal, end to end and interpreter-only (no jit gate -
// this runs in every dastest sweep): a damaged record resumes (skip + reparse in place,
// later records still served) AND triggers the writeback, so the NEXT run reads clean.
// Drift-flavored partials (the dasbind case) deliberately do NOT rewrite - that arm is
// covered by llvm_jit_cache.das's warm rounds; this test is the
// damage arm.

// stomp printable garbage across the first record's PAYLOAD: past the stream header +
// record header (hash+size+filename+deps+len - the temp-dir filename varies in length, hence
// the spread), far before the record's end (records here are >100KB), so the length field
// stays intact and the skip lands true. Many spots on purpose: a single spot could land
// inside a serialized string's CONTENT, which reads back silently - hitting structural
// bytes (lengths, tags, counts) is what forces the THROWING failure flavor
def private corrupt_first_record(path : string) : bool {
    var ok = false
    fopen(path, "rb+") $(f) {
        if (f != null) {
            var at = 300
            while (at < 8000) {
                f |> fseek(int64(at), seek_set)
                f |> fwrite("################################################################")
                at += 400
            }
            ok = true
        }
    }
    return ok
}

[test(description = "a module cache whose first record is corrupted resumes past it, rewrites the stream, and reads clean within two more runs", timeout = 1200)]
def test_cache_corruption_selfheal(t : T?) {
    let args <- get_command_line_arguments()  // locked view - do not delete
    let bin = get_full_file_name(args[0])
    let fixtures = get_this_module_dir()
    var terr : string
    let tmp = create_temp_directory("das_heal", terr)
    if (empty(tmp)) {
        t |> success(false, "create_temp_directory: {terr}")
        return
    }
    t |> success(copy_fixture(fixtures, tmp, "_llvm_split_modules_client.das"), "stage client fixture")
    t |> success(copy_fixture(fixtures, tmp, "_llvm_split_modules_mod_a.das"), "stage mod_a fixture")
    t |> success(copy_fixture(fixtures, tmp, "_llvm_split_modules_mod_b.das"), "stage mod_b fixture")
    let host = "{shell_cd(tmp)} && \"{bin}\" -dasroot \"{get_das_root()}\""
    let client = "{tmp}/_llvm_split_modules_client.das"
    let base = "{host} -module-cache \"{tmp}/mc.bin\" -compile-only \"{client}\""
    // round 1: cold - builds the cache
    expect_round(t, "heal round 1 cold", base, ["ser: wrote"])
    // round 2: damage the first record's payload - the run must resume past it (reparse in
    // place, everything later served) AND repair the stream (corruption-flavored writeback)
    t |> success(corrupt_first_record("{tmp}/mc.bin"), "stomp record payload")
    expect_round(t, "heal round 2 corrupt", base,
        ["ser: reparsing in place", "deser: partial", "ser: wrote"])
    // rounds 3-4: the heal converges in at most TWO rounds - a record re-serialized from a
    // program that was itself served during the corrupt read (second generation) can fail
    // one more read; that round resumes it and rewrites from the fresh parse. Every round
    // still compiles correctly (rc 0) - only the verdict is allowed one extra 'partial'
    expect_round(t, "heal round 3", base, [], ["deser: clean", "deser: partial"])
    expect_round(t, "heal round 4 converged", base, ["deser: clean"])
    var err : string
    rmdir_rec(tmp, err)
}

[test(description = "class_target sets a JitTarget copy's class and features to the x86-avx2 class and leaves the target it copies, its arch and its OS unchanged; a class of another arch gives the copy no features")]
def test_class_target_gates(t : T?) {
    t |> run("the copy takes the class's gates, the original keeps its own") @(t : T?) {
        let every = (jit_cpu_class_row(CpuClass.x86_amx).features |
            jit_cpu_class_row(CpuClass.arm_sve).features)
        let all = JitTarget(klass = CpuClass.x86_generic, os_linux = true, features = every)
        let klass = class_target(all, CpuClass.x86_avx2)
        t |> success(all.features == every, "the original keeps its own set")
        t |> success(target_x64(klass) && klass.os_linux,
            "the copy keeps the arch and the OS")
        t |> success(klass.klass == CpuClass.x86_avx2 && klass.features.avx2,
            "the copy is the x86-avx2 class with its avx2 gate")
        let tiers = x64_tiers(klass.features)
        t |> success(!tiers.amx_bf16 && !tiers.amx && !tiers.avx512bw,
            "the x86-avx2 class has no amx and no avx512 gate")
        t |> success(!klass.features.dotprod && !klass.features.i8mm
                     && !klass.features.fullfp16,
            "an x64 target takes no arm64 gate from any class")
        let foreign = class_target(all, CpuClass.arm_i8mm)
        t |> success(foreign.klass == CpuClass.x86_generic && uint(foreign.features) == 0u,
            "a class of another arch keeps the copy's class and gives it no features")
    }
}

// Machine-enforces REVIEW.md's GEP rule: no dasLLVM source outside bindings/ may call
// LLVMSetIsInBounds - a constant-folded GEP is a ConstantExpr, and the setter's cast writes
// the flag through the wrong type into it (ARCHITECTURE.md#gep-constant-fold). Build the GEP
// in-bounds with LLVMBuildInBoundsGEP2 instead. Weakening this test is a defect.

//! spelled in two halves so this file does not name its own quarry
let private SET_IS_IN_BOUNDS_CALL = "LLVMSetIsInBounds" + "("

def private scan_dir(dir : string; var offenders : array<string>) {
    fio::dir(dir) $(name : string) {
        if (name == "." || name == "..") {
            return
        }
        let path = "{dir}/{name}"
        let st = stat(path)
        if (st.is_dir) {
            if (name != "bindings") {
                scan_dir(path, offenders)
            }
            return
        }
        if (!(name |> ends_with(".das"))) {
            return
        }
        let text = fread(path)
        var ln = 1
        for (line in split(text, "\n")) {
            let cmt = line |> find("//")
            let code = cmt >= 0 ? slice(line, 0, cmt) : line   // a mention in a comment is not a call
            if (code |> find(SET_IS_IN_BOUNDS_CALL) >= 0) {
                offenders |> push("{path}:{ln}")
            }
            ln++
        }
    }
}

[test(description = "no dasLLVM source outside bindings/ calls LLVMSetIsInBounds, whose cast writes the in-bounds flag into a constant-folded GEP through the wrong type")]
def test_no_llvm_set_is_in_bounds(t : T?) {
    var offenders : array<string>
    scan_dir("{get_this_module_dir()}/..", offenders)
    for (o in offenders) {
        t |> failure("LLVMSetIsInBounds called at {o} - build the GEP in-bounds with LLVMBuildInBoundsGEP2 (REVIEW.md; ARCHITECTURE.md#gep-constant-fold)")
    }
    t |> success(empty(offenders), "no LLVMSetIsInBounds call sites outside bindings/")
}

// A das global reaches JIT code through a jit_get_global_mnh lookup at function entry. The emitter
// resolves each global ONCE per function: every access then shares one base pointer, so LLVM sees
// xs[j] and xs[j + 1] as adjacent (vectorizable, alias-analyzable) and the runtime pays one hash
// lookup per global per call instead of one per access.

def private count_of(s : string; needle : string) : int {
    var n = 0
    peek_data(s) $(d) {
        var at = find(d, needle, 0)
        while (at >= 0) {
            n++
            at = find(d, needle, at + length(needle))
        }
    }
    return n
}

//! a block label that opens a loop body: daslang's loop header, or
//! the vectorizer's; a preheader of either runs once, before it
def private is_loop_header(block_label : string) : bool {
    return false if (find(block_label, ".preheader") >= 0)
    for (prefix in ["for_start", "while_start", "vector.ph", "vector.body"]) {
        return true if (block_label |> starts_with(prefix))
    }
    return false
}

//! the `callee` lookups of a dumped function from its first loop
//! header on: a hoisted lookup sits in the entry block or in one of
//! the run-once blocks (`.preheader`, `iter.check`) before the loop
def private lookups_inside_loop(fn_ir : string; callee = "jit_get_global_mnh") : int {
    var n = 0
    var in_loop = false
    let blocks <- split(fn_ir, "\n\n")
    for (blk, ix in blocks, count()) {
        let block_label = slice(blk, 0, max(0, find(blk, ":")))
        in_loop = in_loop || (ix > 0 && is_loop_header(block_label))
        if (in_loop) {
            n += count_of(blk, "@{callee}(")
        }
    }
    return n
}

[test(description = "JIT code looks each das global up once per function, never inside a loop or ahead of an untaken branch, and a solid-context global takes no lookup at all", timeout = 1200)]
def test_global_lookup_once_per_function(t : T?) {
    with_child_log_info() {
        t |> run("four accesses to two globals emit one lookup per global") @(t : T?) {
            let out = jit_dump(t, "modules/dasLLVM/tests/_global_lookup_root.das", [])
            t |> success(find(out, "FOUR_SUMS ") >= 0, "the fixture printed its sum: {tail(out)}")
            let ir = function_ir(out, "`four_sums")
            t |> success(!empty(ir), "the dump carries four_sums: {tail(out)}")
            let lookups = count_of(ir, "@jit_get_global_mnh(")
            t |> equal(2, lookups, "one jit_get_global_mnh per global (xs, ys) in four_sums, not one per access:\n{ir}")
            //! the lazy half: a global written on one branch only is never looked up ahead of the branch - the
            //! entry block carries no constant-hash lookup (LLVM may fold both branches into ONE lookup whose
            //! hash is a select, which still probes once per call and never for the untaken global)
            let bir = function_ir(out, "`branchy Cb")
            t |> success(!empty(bir), "the dump carries branchy: {tail(out)}")
            let total = count_of(bir, "@jit_get_global_mnh(")
            t |> success(total >= 1 && total <= 2, "at most one lookup per branch global (ga, gb) in branchy, got {total}:\n{bir}")
            let entry = entry_block_ir(bir)
            let hoisted = count_of(entry, "@jit_get_global_mnh(") - count_of(entry, "@jit_get_global_mnh(i64 %")
            t |> equal(0, hoisted, "no constant-hash lookup in branchy's entry block - an untaken branch pays nothing:\n{bir}")
        }
        t |> run("a lookup under a branch in a loop leaves the loop") @(t : T?) {
            let out = jit_dump(t, "modules/dasLLVM/tests/_global_lookup_root.das", [])
            t |> success(find(out, "SUM_SCALED ") >= 0,
                "the fixture printed its scaled sum: {tail(out)}")
            let ir = function_ir(out, "`sum_scaled Ci")
            t |> success(!empty(ir), "the dump carries sum_scaled: {tail(out)}")
            t |> equal(2, count_of(ir, "@jit_get_global_mnh("),
                "one lookup per global (lut, scale) in sum_scaled:\n{ir}")
            t |> equal(0, lookups_inside_loop(ir),
                "no lookup is left inside the loop or the branch:\n{ir}")
        }
        t |> run("a shared-global lookup under a branch in a loop leaves the loop") @(t : T?) {
            let out = jit_dump(t, "modules/dasLLVM/tests/_global_lookup_root.das", [])
            t |> success(find(out, "SUM_SHARED_SCALED ") >= 0,
                "the fixture printed its shared scaled sum: {tail(out)}")
            let ir = function_ir(out, "`sum_shared_scaled Ci")
            t |> success(!empty(ir), "the dump carries sum_shared_scaled: {tail(out)}")
            t |> equal(1, count_of(ir, "call ptr @jit_get_shared_mnh("),
                "one lookup of shared_scale in sum_shared_scaled:\n{ir}")
            t |> equal(0, lookups_inside_loop(ir, "jit_get_shared_mnh"),
                "no shared lookup is left inside the loop or the branch:\n{ir}")
        }
        t |> run("a solid-context global is one base load per function and no lookup") @(t : T?) {
            let out = jit_dump(t, "modules/dasLLVM/tests/_global_lookup_solid_root.das", [])
            t |> success(find(out, "FOUR_SUMS ") >= 0, "the solid fixture printed its sum: {tail(out)}")
            let ir = function_ir(out, "`four_sums")
            t |> success(!empty(ir), "the dump carries four_sums: {tail(out)}")
            t |> equal(0, count_of(ir, "@jit_get_global_mnh("), "a solid-context global never goes through the hash lookup:\n{ir}")
            t |> equal(1, count_of(ir, "load ptr, ptr"), "one load of the context's globals base serves every access of both globals:\n{ir}")
        }
    }
}

// the hit path and its misses: ARCHITECTURE_JIT_ENTRY.md (dasLLVM),
// "Three modules where there was one" and
// "The key folds the candidate set"

//! the fixture prints its answer; `options log_compile_time` is
//! what turns the backend's phase line on
def private fixture(bound : int) : string =>
    ("options gen2\noptions log_compile_time\n[export]\ndef main \{\n" +
     "    var s = 0\n    for (i in range({bound})) \{\n        s += i * i\n" +
     "    \}\n    print(\"PROBE \{s\}\\n\")\n\}\n")

//! a helper the DLL holds; `no_jit` on it after the cold run makes the DLL hold a function the
//! plan disables, which the probe calls a miss
def private fixture_with_helper(no_jit_helper : bool) : string {
    let ann = no_jit_helper ? "[no_jit]\n" : ""
    return ("options gen2\noptions log_compile_time\n{ann}def sq(i : int) : int \{\n" +
            "    return i * i\n\}\n\n[export]\ndef main \{\n    var s = 0\n" +
            "    for (i in range(10)) \{\n        s += sq(i)\n    \}\n" +
            "    print(\"PROBE \{s\}\\n\")\n\}\n")
}

//! nothing to jit: the only function is `[no_jit]`, so the plan's candidate set is empty
def private fixture_nothing_to_jit() : string =>
    ("options gen2\noptions log_compile_time\n[no_jit, export]\ndef main \{\n" +
     "    print(\"PROBE none\\n\")\n\}\n")

def private jit_argv(script, cache, pinned : string; in_memory : bool) : array<string> {
    var argv <- [das_exe(), "-jit", "-log-compile-time", "-module-cache", cache, "-output", pinned, script]
    if (in_memory) {
        argv |> push("-jit-no-cache")
    }
    return <- argv
}

def private run_disabled_helper_and_nothing_to_jit(t : T?; tmp : string) {
    t |> run("a held `[no_jit]` function is a miss; nothing to jit emits nothing") @(t : T?) {
        let helper = path_join(tmp, "use_helper.das")
        let helperPin = path_join(tmp, "jit_helper")
        fwrite(helper, fixture_with_helper(false))
        let helperCache = path_join(tmp, "mc_helper.dascache")
        var out = ""
        var rc = run_and_capture(jit_argv(helper, helperCache, helperPin, false), out, 300.0)
        t |> equal(0, rc, "the helper fixture runs: {tail(out)}")
        t |> success(find(out, "PROBE 285") >= 0 && find(out, "(codegen") >= 0,
                     "the cold run emits the helper: {tail(out)}")
        fwrite(helper, fixture_with_helper(true))
        rc = run_and_capture(jit_argv(helper, helperCache, helperPin, false), out, 300.0)
        t |> equal(0, rc, "the fixture with the disabled helper runs: {tail(out)}")
        t |> success(find(out, "LLVM JIT: DLL cache miss") >= 0 && find(out, "(codegen") >= 0,
                     "a DLL holding a now-disabled function is a miss: {tail(out)}")
        t |> success(find(out, "LLVM JIT time: plan ") >= 0 && find(out, " probe ") >= 0,
                     "the miss prints the link side's plan and probe times: {tail(out)}")
        let nothing = path_join(tmp, "use_nothing.das")
        fwrite(nothing, fixture_nothing_to_jit())
        let nothingCache = path_join(tmp, "mc_nothing.dascache")
        let nothingPin = path_join(tmp, "jit_nothing")
        rc = run_and_capture(jit_argv(nothing, nothingCache, nothingPin, false), out, 300.0)
        t |> equal(0, rc, "the fixture with nothing to jit runs: {tail(out)}")
        t |> success(find(out, "PROBE none") >= 0 && find(out, "marked no_jit) - the WHOLE") >= 0 &&
                     find(out, "(codegen") < 0,
                     "an empty candidate set is answered with no codegen: {tail(out)}")
    }
}

[test(description = "a warm run binds the pinned JIT DLL with no codegen, while a cold, stale, disabled-function or other program's DLL is a miss that emits", timeout = 1200)]
def test_jit_link(t : T?) {
    with_child_log_info() {
        var terr : string
        let tmp = create_temp_directory("das_jit_link", terr)
        if (empty(tmp)) {
            t |> failure("create_temp_directory: {terr}")
            return
        }
        let script = path_join(tmp, "use_jit.das")
        let cache = path_join(tmp, "mc.dascache")
        let pinned = path_join(tmp, "jit_probe")
        fwrite(script, fixture(10))
        t |> run("a cold run misses the pinned DLL and emits") @(t : T?) {
            var out = ""
            let rc = run_and_capture(jit_argv(script, cache, pinned, false), out, 300.0)
            t |> equal(0, rc, "the fixture runs: {tail(out)}")
            t |> success(find(out, "PROBE 285") >= 0, "the fixture answered: {tail(out)}")
            t |> success(find(out, "LLVM JIT: DLL cache miss") >= 0 && find(out, "(codegen") >= 0, "the cold run is a miss that emits: {tail(out)}")
            t |> success(find(out, "LLVM JIT time: plan ") >= 0 && find(out, " probe ") >= 0,
                         "the link side's plan and probe print their times: {tail(out)}")
        }
        t |> run("a warm run binds the pinned DLL from the link module alone") @(t : T?) {
            var out = ""
            let rc = run_and_capture(jit_argv(script, cache, pinned, false), out, 300.0)
            t |> equal(0, rc, "the fixture runs: {tail(out)}")
            t |> success(find(out, "PROBE 285") >= 0, "the fixture answered: {tail(out)}")
            t |> success(find(out, "LLVM JIT: DLL cache hit") >= 0 && find(out, "(cache") >= 0, "the warm run is a hit: {tail(out)}")
            t |> success(find(out, "(codegen") < 0, "the hit emits nothing: {tail(out)}")
            t |> success(find(out, "LLVM JIT time: plan ") < 0,
                         "the hit never takes the codegen path: {tail(out)}")
            t |> success(find(out, "LLVM JIT time: hash ") >= 0 && find(out, " probe ") >= 0 && find(out, " install ") >= 0, "the hit path prints its phases: {tail(out)}")
        }
        t |> run("an in-memory run emits and its finalizer frees the engine") @(t : T?) {
            var out = ""
            let rc = run_and_capture(jit_argv(script, cache, pinned, true), out, 300.0)
            t |> equal(0, rc, "the fixture runs and exits cleanly: {tail(out)}")
            t |> success(find(out, "PROBE 285") >= 0 && find(out, "(codegen") >= 0,
                         "in-memory codegen ran: {tail(out)}")
        }
        t |> run("a changed fixture makes the pinned DLL stale, and the miss re-emits") @(t : T?) {
            fwrite(script, fixture(11))
            var out = ""
            let rc = run_and_capture(jit_argv(script, cache, pinned, false), out, 300.0)
            t |> equal(0, rc, "the fixture runs: {tail(out)}")
            t |> success(find(out, "PROBE 385") >= 0, "the new body answered: {tail(out)}")
            t |> success(find(out, "LLVM JIT: DLL cache miss") >= 0 && find(out, "(codegen") >= 0,
                         "the stale DLL is a miss that emits: {tail(out)}")
        }
        run_disabled_helper_and_nothing_to_jit(t, tmp)
        t |> run("a pinned DLL another program wrote holds none of this one's functions, and that is a miss") @(t : T?) {
            let other = path_join(tmp, "use_other.das")
            fwrite(other, ("options gen2\n[export]\ndef main \{\n    var p = 1\n" +
                           "    for (i in range(12)) \{\n        p = (p * 3) % 1000\n    \}\n" +
                           "    print(\"OTHER \{p\}\\n\")\n\}\n"))
            var out = ""
            let rc = run_and_capture(jit_argv(other, path_join(tmp, "mc_other.dascache"), pinned, false), out, 300.0)
            t |> equal(0, rc, "the other program runs: {tail(out)}")
            t |> success(find(out, "OTHER ") >= 0, "the other program answered: {tail(out)}")
            t |> success(find(out, "LLVM JIT: DLL cache miss") >= 0 &&
                         find(out, "0 functions in") < 0,
                         "another program's DLL is a miss, not a hit binding nothing: {tail(out)}")
        }
        var err : string
        rmdir_rec(tmp, err)
    }
}

//! a pointer difference lowers to i_das_ptr_diff(a, b, stride),
//! which the interpreter and the AOT inline; the dump shows the
//! JIT's form
[test(description = "the JIT lowers a pointer difference to inline subtraction instead of a call through the i_das_ptr_diff slot, divides by the stride exact, and a backward distance divides signed", timeout = 1200)]
def test_a_pointer_difference_is_arithmetic_not_a_call(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_ptr_diff_root.das", [])
    t |> success(find(out, "DIST 5 -5") >= 0, "the fixture printed both distances: {tail(out)}")
    t |> success(find(out, "DIST64 -5") >= 0,
        "the unnarrowed backward distance divides signed: {tail(out)}")
    let ir = function_ir(out,
        "`distance C1`Lt`S`Lt`S`Gt``Gt`? C1`Lt`S`Lt`S`Gt``Gt`? implementation")
    t |> success(!empty(ir), "the dump carries distance: {tail(out)}")
    t |> equal(-1, find(ir, "i_das_ptr_diff"),
        "the difference is inline arithmetic, not a call through the i_das_ptr_diff slot:\n{ir}")
    t |> success(find(ir, "sub i64") >= 0, "the difference subtracts the two addresses:\n{ir}")
    let wide = function_ir(out,
        "`distance64 C1`Lt`S`Lt`S`Gt``Gt`? C1`Lt`S`Lt`S`Gt``Gt`? implementation")
    t |> success(find(wide, "ashr exact i64") >= 0,
        "the division by the 16-byte stride is one exact shift:\n{wide}")
}

//! the remarks are stderr lines of a child: a second child in the
//! same directory proves they print past the DLL cache the first one
//! minted
[test(description = "--jit-remarks, --jit-remarks-missed and --jit-remarks-analysis each print their vectorizer remarks past a DLL cache hit, and under --jit-debug a remark names the loop's source line", timeout = 1200)]
def test_jit_remarks_print_the_vectorizer_decisions(t : T?) {
    var terr : string
    let dir = create_temp_directory("llvm_jit_remarks", terr)
    if (empty(dir)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let root = get_full_file_name("modules/dasLLVM/tests/_remarks_root.das")
    let noenv : array<string>
    var out = ""
    var rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", root], dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit: {tail(out)}")
    t |> success(find(out, "HALVED 1 ") >= 0, "the fixture printed its result: {tail(out)}")
    t |> equal(-1, find(out, "remark:"), "no remark prints without a remark flag: {tail(out)}")
    rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", root, "--",
            "--jit-remarks=loop-vectorize"], dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit --jit-remarks alone: {tail(out)}")
    t |> success(find(out, "remark: <unknown>:0:0: vectorized loop") >= 0,
        "--jit-remarks alone prints past the cache: {tail(out)}")
    rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", root, "--",
            "--jit-remarks-missed=loop-vectorize"], dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit --jit-remarks-missed alone: {tail(out)}")
    t |> success(find(out, "remark: <unknown>:0:0: loop not vectorized") >= 0,
        "--jit-remarks-missed alone prints past the cache: {tail(out)}")
    t |> equal(-1, find(out, "loop not vectorized:"),
        "--jit-remarks-missed prints no analysis remark: {tail(out)}")
    rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", root, "--",
            "--jit-remarks-analysis=loop-vectorize"], dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit --jit-remarks-analysis alone: {tail(out)}")
    t |> success(find(out, "remark: <unknown>:0:0: loop not vectorized: ") >= 0,
        "--jit-remarks-analysis alone prints the analysis remarks past the cache: {tail(out)}")
    rc = run_and_capture(
        [das_exe(), "-no-module-cache", "-jit", root, "--", "--jit-remarks=loop-vectorize",
            "--jit-remarks-missed=loop-vectorize"],
        dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit with remarks: {tail(out)}")
    t |> success(find(out, "remark: <unknown>:0:0: vectorized loop") >= 0,
        "the counted loop's remark prints past the cache: {tail(out)}")
    t |> success(find(out, "remark: <unknown>:0:0: loop not vectorized") >= 0,
        "the data-exit loop's missed remark prints: {tail(out)}")
    rc = run_and_capture(
        [das_exe(), "-no-module-cache", "-jit", root, "--", "--jit-debug",
            "--jit-remarks-missed=loop-vectorize"],
        dir, noenv, out, 300.0)
    t |> equal(0, rc, "the fixture runs under -jit --jit-debug with remarks: {tail(out)}")
    t |> success(find(out, "_remarks_root.das:18:") >= 0,
        "under --jit-debug a remark names the loop's .das line: {tail(out)}")
    t |> equal(-1, find(out, "vectorized loop"), "only the missed remarks print: {tail(out)}")
    rmdir_rec(dir, terr)
}

let private SECOND_CONTEXT_FIXTURE = "modules/dasLLVM/tests/_second_context_root.das"

typedef HolesTwice = tuple<compiled : bool; jit_ok : bool; first : int; second : int>

//! the fixture's hole counts from two contexts of one program: the
//! first runs the JIT, generating the DLL into `out_dir`, the second
//! simulates the program again, as dastest's `--together` does
def private holes_twice(out_dir : string) : HolesTwice {
    var res = (compiled = false, jit_ok = false, first = -1, second = -1)
    ast_gc_guard() {
        var inscope access <- make_file_access("")
        access |> add_extra_module("llvm_jit_finalizer",
            "{get_das_root()}/modules/dasLLVM/daslib/llvm_jit_finalizer.das")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                cop.jit_enabled = true
                cop.version_2_syntax = true
                cop.aot_module = true
                cop.threadlock_context = true
                cop.jit_dll_mode = true
                cop.jit_output_path := "{out_dir}/second_context"
                let root = "{get_das_root()}/{SECOND_CONTEXT_FIXTURE}"
                compile_file(root, access, unsafe(addr(mg)), cop) $(ok, program, _errors) {
                    return if (!ok || program == null)
                    res.compiled = true
                    for (round in range(2)) {
                        simulate(program) $(sok, context, _serrors) {
                            return if (!sok)
                            if (round == 0) {
                                let jit = run_jit(get_ptr(program), get_ptr(context),
                                    JitCliOptions())
                                res.jit_ok = jit.ok
                            }
                            var holes = -1
                            unsafe {
                                invoke_in_context(context, "literal_holes", addr(holes))
                            }
                            if (round == 0) {
                                res.first = holes
                            } else {
                                res.second = holes
                            }
                        }
                    }
                }
            }
        }
    }
    return res
}

[test(description = "a second context of one program, installing the JIT code the first generated, fills every nested literal at init as the first context did", timeout = 1200)]
def test_second_context_literals(t : T?) {
    var terr : string
    let tmp = create_temp_directory("llvm_second_context", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let r = holes_twice(tmp)
    var err : string
    rmdir_rec(tmp, err)
    if (!r.compiled) {
        t |> failure("the fixture {SECOND_CONTEXT_FIXTURE} did not compile")
        return
    }
    t |> run("the first context runs the JIT and its init fills every nested literal") @(t : T?) {
        t |> success(r.jit_ok, "run_jit over the fixture")
        t |> equal(r.first, 0, "holes in the context that generated the code")
    }
    t |> run("a second context's init fills them the same: the AST kept its layout") @(t : T?) {
        t |> equal(r.second, 0, "holes in the context that installed the cached code")
    }
}

//! each of pick's three instances bounds-checks `a[i]` at one source
//! location; the dump's LineInfo globals are keyed by their contents
[test(description = "a source location the module's code passes to the runtime more than once is one read-only LineInfo global, however many instances or clones reach it", timeout = 1200)]
def test_a_source_location_is_one_line_info_global(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_line_info_root.das", [])
    t |> success(find(out, "PICK 3 2.5 x") >= 0, "the fixture printed the three picks: {tail(out)}")
    var copies : table<string; int>
    for (ln in split(out, "\n")) {
        continue if (!starts_with(ln, "@li_"))
        let at = find(ln, " = ")
        continue if (at < 0)
        let contents = slice(ln, at + 3)
        t |> success(find(contents, " constant ") >= 0,
            "a LineInfo global is a constant: {ln}")
        copies[contents] = (copies?[contents] ?? 0) + 1
    }
    t |> success(length(copies) >= 3,
        "the dump carries the fixture's LineInfo globals: {tail(out)}")
    for (contents, n in keys(copies), values(copies)) {
        t |> equal(1, n, "one global for {contents}")
    }
}

[test(description = "a target's features keep only its own arch's bits, whatever is forced, and no generic class name names a class")]
def test_target_features_stay_in_their_arch(t : T?) {
    let x86 = target_features(CpuClass.x86_avx2, false,
        CpuFeatures.dotprod | CpuFeatures.avx512bw | CpuFeatures.simd128)
    t |> success(x86 == (jit_cpu_class_row(CpuClass.x86_avx2).features | CpuFeatures.avx512bw),
        "an x86 class keeps its forced x86 bit and drops the arm and wasm ones")
    let arm = target_features(CpuClass.arm_neon, false, CpuFeatures.avx2 | CpuFeatures.i8mm)
    t |> success(arm == (jit_cpu_class_row(CpuClass.arm_neon).features | CpuFeatures.i8mm),
        "an arm class keeps its forced arm bit and drops the x86 one")
    for (generic in fixed_array(CpuClass.x86_generic, CpuClass.arm_generic,
            CpuClass.wasm_generic)) {
        t |> equal(CpuClass.none, cpu_class_of(cpu_class_name(generic)),
            "{cpu_class_name(generic)} names no class")
        t |> success(!empty(jit_baseline_error(cpu_class_name(generic), generic)),
            "{cpu_class_name(generic)} is refused as a baseline")
    }
}

[test(description = "a non-wasm cross target's default machine is built for its triple, never the host's")]
def test_cross_default_machine_is_the_targets(t : T?) {
    let triple = "aarch64-linux-android"
    let tm = create_default_target_machine(make_jit_target(triple, CpuClass.none, false), 3u, false)
    let machine_triple = LLVMGetTargetMachineTriple(tm)
    t |> equal(triple, "{machine_triple}", "the default machine of {triple}")
    LLVMDisposeMessage(machine_triple)
    LLVMDisposeTargetMachine(tm)
}

[test(description = "the in-memory engine's optimizer keeps a switch over string constants as a table of full pointers, since a table of 32-bit offsets wraps once the engine maps the table and the strings more than 2 GB apart, while a compile for a linked artifact keeps the 32-bit offsets", timeout = 1200)]
def test_in_memory_string_table_holds_pointers(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_string_table_root.das", [])
    t |> success(find(out, "WORDS total=165") >= 0,
        "the fixture's eight shade_words strings total 165 characters: {tail(out)}")
    let words = function_ir(out, "`shade_words CE`Lt`::Shade`Gt` implementation")
    t |> success(!empty(words), "the dump carries shade_words: {tail(out)}")
    t |> success(find(words, "@\"switch.table.") >= 0,
        "the optimizer turns shade_words into a lookup table:\n{words}")
    t |> equal(-1, find(out, "llvm.load.relative"),
        "no read goes through a table of 32-bit offsets:\n{words}")
    let linked = jit_dump(t, "modules/dasLLVM/tests/_string_table_root.das",
        x86_avx2_compile_only())
    t |> success(find(linked, "llvm.load.relative") >= 0,
        "a linked artifact's shade_words reads a table of 32-bit offsets: {tail(linked)}")
}

[test(description = "the chain of a float2 carried through a loop gives the scalar formula's bits under the JIT, and an x86-avx2 compile leaves the add of that float2 as two scalar adds while a loop over float2 arrays keeps its packed add", timeout = 1200)]
def test_float2_is_emitted_lane_by_lane(t : T?) {
    let root = "modules/dasLLVM/tests/_float2_lanes_root.das"
    let ran = jit_dump(t, root, [])
    t |> success(find(ran, "LANES chain_matches_scalar=true sum=6.75") >= 0,
        "the chain equals the scalar formula and the array sum is right: {tail(ran)}")
    let out = jit_dump(t, root, x86_avx2_compile_only())
    let chain = function_ir(out, "`carried_chain Cf Cf Ci implementation")
    t |> success(!empty(chain), "the dump carries carried_chain: {tail(out)}")
    let steps = named_block_ir(chain, "for_start")
    t |> success(!empty(steps), "carried_chain keeps its loop block: {chain}")
    t |> equal(-1, find(steps, "fadd <2 x float>"),
        "inside the loop the add of the carried float2 is two scalar adds:\n{chain}")
    let float2_array = "1`Lt`f2`Gt`A"
    let arrays = function_ir(out,
        "`add_arrays {float2_array} C{float2_array} C{float2_array} implementation")
    t |> success(!empty(arrays), "the dump carries add_arrays: {tail(out)}")
    t |> success(find(arrays, "fadd <2 x float>") >= 0,
        "the array loop adds both lanes at once:\n{arrays}")
}

//! the packed float2 operations `fn_ir` holds
def private packed_float2_ops(fn_ir : string) : array<string> {
    return <- [for (op in fixed_array("fadd", "fsub", "fmul", "fdiv", "fneg")); op;
        where find(fn_ir, "{op} <2 x float>") >= 0]
}

[test(description = "every float2 arithmetic operator, its compound form, the negation, the dot product and the length family leave the emitter as scalar lane operations, and the operators give the scalar formula's bits", timeout = 1200)]
def test_every_float2_operator_is_emitted_lane_by_lane(t : T?) {
    let optimized = jit_dump(t, "modules/dasLLVM/tests/_float2_lanes_root.das", [])
    t |> success(find(optimized, "LANES operators_match_scalar=true lengths_positive=true") >= 0,
        "the operators equal the scalar formula: {tail(optimized)}")
    let emitted = jit_dump(t, "modules/dasLLVM/tests/_float2_lanes_root.das",
        ["--jit-opt-level=0"])
    for (name in fixed_array("every_operator", "every_length")) {
        let fn_ir = function_ir(emitted, "`{name} Cf Cf Cf Cf implementation")
        t |> success(!empty(fn_ir), "the unoptimized dump carries {name}: {tail(emitted)}")
        var inscope packed <- packed_float2_ops(fn_ir)
        t |> success(empty(packed),
            "{name} holds no packed float2 operation, found {join(packed, ", ")}:\n{fn_ir}")
    }
}

let private WIDE_IR_TYPES = ["<8 x float>", "<16 x float>", "<8 x i32>", "<16 x i32>"]

def private is_wide_access(line : string) : bool {
    for (ty in WIDE_IR_TYPES) {
        return true if (find(line, "load {ty}") >= 0 || find(line, "store {ty}") >= 0)
    }
    return false
}

[test(description = "every load and store of a wide vector in JIT IR carries 16-byte alignment, the alignment the interpreter gives a wide value", timeout = 1200)]
def test_wide_loads_and_stores_align_to_16(t : T?) {
    let out = jit_dump(t, "modules/dasLLVM/tests/_exe_wide_vectors_root.das", [])
    var wide = 0
    var loose = ""
    for (line in split(out, "\n")) {
        continue if (!is_wide_access(line))
        wide++
        if (find(line, ", align 16") < 0) {
            loose = line
        }
    }
    t |> success(wide > 0, "the dump carries wide loads and stores: {tail(out)}")
    t |> success(empty(loose), "a wide load or store is not 16-byte aligned: {loose}")
}

def private plan_of_pins(t : T?; tag, pins : string; blk : block<(plan : JitPlan) : void>) {
    let script = path_join(test_temp_dir(), "pins_{tag}.das")
    fopen(script, "wb") $(f) {
        fprint(f, "options gen2\n{pins}[export]\ndef main \{\n    pass\n\}\n")
    }
    var ran = false
    compile_for_jit(script, false) $(var program) {
        simulate(program) $(sok, context, _serrors) {
            return if (!sok)
            let plan <- make_jit_plan(get_ptr(program), get_ptr(context), false, JitCliOptions())
            ran = true
            invoke(blk, plan)
        }
    }
    t |> success(ran, "{tag}: the pinned script compiles and simulates")
}

[test(description = "each _jit_ script pin of llvm_jit_plan reaches the JIT plan with no command-line flag: split modules, the object cache, the library and its marked exports, the target triple, the sanitizer list, the wasm runtime library, the linker string and the vec3 read hint", timeout = 1200)]
def test_jit_script_pins_reach_the_plan(t : T?) {
    if (!jit_enabled()) {
        t |> skip("the JIT plan is made under -jit")
        return
    }
    let split = "options _jit_split_modules = 4\n"
    plan_of_pins(t, "split", split) $(plan) {
        t |> success(plan.split_requested, "the split pin is a request")
        t |> equal(plan.split_modules, 4)
        t |> equal(plan.obj_cache, das_is_dll_build(), "a DLL split caches objects by default")
    }
    plan_of_pins(t, "obj_cache", "{split}options _jit_obj_cache = false\n") $(plan) {
        t |> success(!plan.obj_cache, "the obj_cache pin turns the object cache off")
    }
    let lib = "options _jit_lib = true\noptions _jit_lib_export_marked = true\n"
    plan_of_pins(t, "lib", lib) $(plan) {
        t |> success(plan.gen_lib, "the lib pin builds a library")
        t |> success(plan.lib_export_marked, "the lib_export_marked pin exports marked functions")
    }
    let target = path_join(test_temp_dir(), "pins_target.das")
    fopen(target, "wb") $(f) {
        fprint(f, "options gen2\noptions _jit_target = \"wasm32-unknown-unknown\"\n")
        fprint(f, "[export]\ndef main \{\n    pass\n\}\n")
    }
    let out = jit_compile_fails(t, target)
    let refused = "the target triple `wasm32-unknown-unknown` is not on the command line"
    t |> success(find(out, refused) >= 0, "the target pin reaches the plan: {tail(out)}")
    let sanitize = "options _jit_sanitize = \"undefined\"\noptions _jit_compile_only = true\n"
    plan_of_pins(t, "sanitize", sanitize) $(plan) {
        t |> success(plan.sanitize.undefined, "the sanitize pin asks for ubsan")
    }
    let paths = "options _jit_runtime_lib = \"runtime.a\"\noptions _jit_linker_string = \"-lm\"\n"
    plan_of_pins(t, "paths", paths) $(plan) {
        t |> equal(plan.runtime_lib_override, "runtime.a")
        t |> equal(plan.linker_string, "-lm")
    }
    let was = LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS
    let flipped = !LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS_DEFAULT
    plan_of_pins(t, "vec3_ldu", "options _jit_vec3_ldu = {flipped}\n") $(_plan) {
        t |> equal(LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS, flipped)
    }
    LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS = was
}

def private filled_half_ir(t : T?; target : JitTarget;
                           module_text : string) : tuple<ir : string; count : int> {
    let ctx = LLVMContextCreate()
    let buf = LLVMCreateMemoryBufferWithMemoryRangeCopy(module_text,
        uint64(long_length(module_text)), "half_load")
    var mod : LLVMOpaqueModule?
    var why : string
    let failed = LLVMParseIRInContext(ctx, buf, unsafe(addr(mod)), safe_addr(why))
    t |> equal(0, failed, "the IR parses: {why}")
    return (ir = "", count = -1) if (failed != 0)
    let count = fill_zeroed_vectors_from_half_loads(target, mod)
    let action = LLVMVerifierFailureAction.LLVMReturnStatusAction
    t |> equal(0, LLVMVerifyModule(mod, action, safe_addr(why)), "the module verifies: {why}")
    let text = LLVMPrintModuleToString(mod)
    let ir = clone_string(text)
    LLVMDisposeMessage(text)
    LLVMDisposeModule(mod)
    LLVMContextDispose(ctx)
    return (ir = ir, count = count)
}

let private PACKED_WIDEN = "fpext <4 x half>"
let private LOAD_HALF = "%h = load half, ptr %p, align 2\n"
let private WIDEN_RET = "%f = fpext half %h to float\nret float %f"
let private F16C_X64 = JitTarget(klass = CpuClass.x86_generic, features = CpuFeatures.f16c)

def private half_fn(body : string; attrs = "") : string =>
    "define float @f(ptr %p, ptr %q, half %x) {attrs} \{\n{body}\n\}\n"

def private has_all(t : T?; ir : string; wanted : array<string>) {
    for (w in wanted) {
        t |> success(find(ir, w) >= 0, "'{w}' is in:\n{ir}")
    }
}

def private has_none(t : T?; ir : string; unwanted : array<string>) {
    for (w in unwanted) {
        t |> success(find(ir, w) < 0, "'{w}' is not in:\n{ir}")
    }
}

[test(description = "fill_zeroed_vectors_from_half_loads rewrites a widened half load in an x86-64 F16C function - loaded as a half or as an i16, shared or widened to double - and leaves a volatile or atomic load, a half from elsewhere, a function without F16C and another target alone")]
def test_half_loads_fill_zeroed_vectors(t : T?) {
    let bare = JitTarget(klass = CpuClass.x86_generic)
    t |> run("a loaded half fills a zeroed vector, whichever type it was loaded as") @(t : T?) {
        let as_i16 = "%i = load i16, ptr %p, align 2\n%h = bitcast i16 %i to half\n"
        for (load_text in [LOAD_HALF, as_i16]) {
            let res = filled_half_ir(t, F16C_X64, half_fn("{load_text}{WIDEN_RET}"))
            t |> equal(1, res.count, "one load rewritten")
            has_all(t, res.ir, [PACKED_WIDEN, "insertelement <4 x i16> zeroinitializer, i16"])
            has_none(t, res.ir, ["fpext half", "load half", "bitcast i16"])
            t |> equal(length(split(res.ir, "load i16")), 2, "one i16 load stands:\n{res.ir}")
        }
    }
    t |> run("a load with another use keeps it and gets a load of its own") @(t : T?) {
        let body = "{LOAD_HALF}store half %h, ptr %q, align 2\n{WIDEN_RET}"
        let res = filled_half_ir(t, F16C_X64, half_fn(body))
        t |> equal(1, res.count, "one load rewritten")
        has_all(t, res.ir, ["load i16, ptr %p", "load half, ptr %p"])
    }
    t |> run("the new load stays ahead of a store to the same address") @(t : T?) {
        let body = "{LOAD_HALF}store half %x, ptr %p, align 2\n{WIDEN_RET}"
        let res = filled_half_ir(t, F16C_X64, half_fn(body))
        t |> equal(1, res.count, "one load rewritten")
        let load_at = find(res.ir, "load i16, ptr %p")
        let store_at = find(res.ir, "store half %x")
        t |> success(load_at >= 0 && load_at < store_at, "the load comes first:\n{res.ir}")
    }
    t |> run("the new load keeps the old one's alignment") @(t : T?) {
        let body = "%h = load half, ptr %p, align 1\n{WIDEN_RET}"
        let res = filled_half_ir(t, F16C_X64, half_fn(body))
        has_all(t, res.ir, ["load i16, ptr %p, align 1"])
    }
    t |> run("a half widened to double goes through float") @(t : T?) {
        let body = "{LOAD_HALF}%d = fpext half %h to double\nret double %d"
        let res = filled_half_ir(t, F16C_X64, "define double @f(ptr %p) \{\n{body}\n\}\n")
        t |> equal(1, res.count, "one load rewritten")
        has_all(t, res.ir, [PACKED_WIDEN, "fpext float"])
    }
    t |> run("a volatile load, an atomic load and a half from elsewhere stay") @(t : T?) {
        let vector = ("%v = load <4 x half>, ptr %p, align 2\n"
            + "%w = fpext <4 x half> %v to <4 x float>\n"
            + "%f = extractelement <4 x float> %w, i64 0\nret float %f")
        for (body in ["%h = load volatile half, ptr %p, align 2\n{WIDEN_RET}",
                "%h = load atomic half, ptr %p monotonic, align 2\n{WIDEN_RET}",
                "%f = fpext half %x to float\nret float %f", vector]) {
            let res = filled_half_ir(t, F16C_X64, half_fn(body))
            t |> equal(0, res.count, "left alone:\n{body}")
        }
    }
    let plain = "{LOAD_HALF}{WIDEN_RET}"
    t |> run("a function's own feature list decides before the target's") @(t : T?) {
        let with_f16c = half_fn(plain, "\"target-features\"=\"+avx,+f16c\"")
        let without = half_fn(plain, "\"target-features\"=\"+sse4.2\"")
        t |> equal(0, filled_half_ir(t, bare, half_fn(plain)).count, "a target without F16C")
        t |> equal(1, filled_half_ir(t, bare, with_f16c).count, "a clone with F16C")
        t |> equal(0, filled_half_ir(t, F16C_X64, without).count, "a function without F16C")
    }
    t |> run("another architecture is untouched") @(t : T?) {
        let arm = JitTarget(klass = CpuClass.arm_generic, features = CpuFeatures.f16c)
        t |> equal(0, filled_half_ir(t, arm, half_fn(plain)).count, "an arm64 target")
    }
}

[test(description = "a scalar f16_to_f32 of a loaded uint16 leaves the optimizer as a zeroed-vector load in a one-module build and, where the JIT writes DLLs, in a split one", timeout = 1200)]
def test_half_load_fills_zeroed_vector_in_every_build(t : T?) {
    if (get_architecture_name() != "x86_64" || !cpu_supports("f16c")) {
        t->skipNow()
        return
    }
    var terr : string
    let dir = create_temp_directory("das_half_load", terr)
    if (empty(dir)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    var builds <- ["0"]
    if (das_is_dll_build()) {
        builds |> push("1")
    }
    for (parts in builds) {
        t |> run("--jit-split-modules={parts}") @(t : T?) {
            var out = ""
            var rc = 0
            let args <- [das_exe(), "-no-module-cache", "-jit", "-output", "{dir}/half{parts}",
                "modules/dasLLVM/tests/_half_load_root.das", "--", "--jit-dump",
                "--jit-split-modules={parts}", "--jit-obj-cache=0"]
            with_child_log_info() {
                rc = run_and_capture(args, "", ["DAS_JIT_BASELINE="], out, 300.0)
            }
            t |> equal(0, rc, "the fixture runs: {tail(out)}")
            t |> success(find(out, "HALF_CHAIN -0.375") >= 0, "it answers: {tail(out)}")
            let was_split = find(out, "LLVM JIT: split codegen") >= 0
            t |> equal(parts == "1", was_split, "the build is the one asked for: {tail(out)}")
            let ir = function_ir(out, "`half_chain C1`Lt`Cu16`Gt`? Ci64 implementation")
            t |> success(!empty(ir), "the dump carries half_chain: {tail(out)}")
            has_all(t, ir, [PACKED_WIDEN])
            has_none(t, ir, ["fpext half"])
        }
    }
    var err : string
    rmdir_rec(dir, err)
}

def private write_lane_sums_program(strict : bool) : string {
    let root = path_join(test_temp_dir(), strict ? "lane_sums_strict.das" : "lane_sums.das")
    fopen(root, "wb") $(f) {
        fprint(f, strict ? "options gen2\noptions strict_math\n" : "options gen2\n")
        fprint(f, "require math\n")
        fprint(f, "[export, never_inline]\ndef summed(a : float4) : float => hadd(a)\n")
        fprint(f, "[export, never_inline]\ndef dotted(a, b : float4) : float => dot(a, b)\n")
        fprint(f, "[export]\ndef main \{\n    pass\n\}\n")
    }
    return root
}

[test(description = "the four lanes hadd and dot add are paired as the target's vecmath pairs them: a compile for aarch64 adds them with the pairwise add, one for wasm adds x + z and y + w for hadd and x + y and z + w for dot, and one for wasm of a strict module x + y and z + w for both", timeout = 1200)]
def test_four_lanes_paired_for_another_target(t : T?) {
    let wasm = "wasm64-unknown-emscripten"
    let pairings = [
        (strict = false, triple = "aarch64-unknown-linux-gnu", opcode = " call ",
            pairing = "float @llvm.aarch64.neon.faddv.f32.v4f32(<4 x float> %", sums = 2),
        (strict = false, triple = wasm, opcode = " shufflevector ",
            pairing = "<4 x i32> <i32 2, i32 3, i32 poison, i32 poison>", sums = 1),
        (strict = false, triple = wasm, opcode = " shufflevector ",
            pairing = "<4 x i32> <i32 1, i32 poison, i32 3, i32 poison>", sums = 1),
        (strict = true, triple = wasm, opcode = " shufflevector ",
            pairing = "<4 x i32> <i32 1, i32 poison, i32 3, i32 poison>", sums = 2)
    ]
    for (p in pairings) {
        let root = write_lane_sums_program(p.strict)
        let out = jit_dump(t, root, ["--jit-target={p.triple}", "--jit-compile-only"])
        var inscope sums <- [for (line in split(out, "\n")); line;
            where find(line, p.opcode) >= 0 && find(line, p.pairing) >= 0]
        let mode = p.strict ? "strict" : "plain"
        t |> equal(length(sums), p.sums, "{p.triple}, {mode}, of hadd and dot: {tail(out)}")
    }
}

//! the LLVM math intrinsics x86-64 has no instruction for: each
//! leaves the code generator as a call into the C library
let private LIBRARY_MATH = ["sin", "cos", "tan", "exp", "exp2", "log", "log2", "pow", "sinh",
                            "cosh", "tanh"]

//! true for a line of optimized IR that is a call of a C or C++
//! function, not of the code of a das one
def private is_c_call(line : string) : bool {
    return true if (find(line, " frem ") >= 0)
    return false if (find(line, " call ") < 0 || find(line, " implementation\"(") >= 0)
    let intrinsic = find(line, "@llvm.")
    return true if (intrinsic < 0)
    for (name in LIBRARY_MATH) {
        return true if (find(line, "@llvm.{name}.") == intrinsic)
    }
    return false
}

enum private MadeBy {
    not_in_dump
    code_in_place
    c_call
}

//! how the IR `dump` makes each of the `count` functions `f_0` and
//! on. The code of a small one is inlined into the wrapper the
//! interpreter calls, so both count
def private forms_made(dump : string; count : int) : array<MadeBy> {
    var res <- [for (_ in range(count)); MadeBy.not_in_dump]
    var at = -1
    for (line in split(dump, "\n")) {
        if (line |> starts_with("define ")) {
            let name = find(line, "`f_")
            at = name >= 0 ? to_int(slice(line, name + 3)) : -1
            if (at >= 0 && res[at] == MadeBy.not_in_dump) {
                res[at] = MadeBy.code_in_place
            }
        } elif (at >= 0 && is_c_call(line)) {
            res[at] = MadeBy.c_call
        }
    }
    return <- res
}

[test(description = "every builtin function, every shift and every negation over numbers and vectors that the JIT of dasLLVM makes with a call of a C or C++ function is such a call under the JIT of dasAsm too, and one that either makes in place the other makes in place, both building for AVX2", timeout = 1200)]
def test_both_jits_call_the_same_builtins(t : T?) {
    let forms <- builtin_forms()
    let source = forms_program(forms, false)
    let root = path_join(test_temp_dir(), "builtin_forms.das")
    fopen(root, "wb") $(f) {
        fprint(f, "{source}[export]\ndef main \{\n    pass\n\}\n")
    }
    let made <- forms_made(jit_dump(t, root, x86_avx2_compile_only()), length(forms))
    let features = jit_cpu_class_row(CpuClass.x86_avx2).features | CpuFeatures.avx
    var calls = 0
    with_program(t, source) $(program) {
        simulate(program) $(ok; ctx; errors) {
            t |> success(ok, "{errors}")
            for (form, in_llvm, i in forms, made, count()) {
                var fun = function_named(program, "f_{i}")
                var prog = JitProgram(dump = true, features = features, win64 = false)
                jit_globals(prog, *ctx)
                t |> equal(jit_function(prog, fun), "", form.name)
                //! the one address the code of such a function loads is of
                //! a C++ function it calls
                let in_asm = empty(prog.externs) ? MadeBy.code_in_place : MadeBy.c_call
                t |> equal(in_asm, in_llvm, "{form.name}: dasAsm, then dasLLVM")
                calls += in_asm == MadeBy.c_call ? 1 : 0
            }
        }
    }
    t |> success(calls > 100, "{calls} forms are C++ calls")
}

//! the lines a child prints that start with `VALUE `, of a run of
//! `root` with `flags`
def private values_printed(t : T?; root : string; flags : array<string>) : array<string> {
    var args <- [das_exe(), "-no-module-cache"]
    args |> push_from(flags)
    args |> push(root)
    var out = ""
    let rc = run_and_capture(args, out, 600.0)
    t |> equal(rc, 0, tail(out))
    return <- [for (line in split(out, "\n")); strip(line); where line |> starts_with("VALUE ")]
}

//! the builtins that add the lanes of a float vector or products of
//! them and answer a number
let private LANE_SUMS = ["hadd", "dot", "length", "length_sq", "inv_length", "distance",
                         "distance_sq", "inv_distance", "inv_distance_sq"]

//! the constructors of the wide vectors of float, int and uint, the
//! hashes of a number and the sums of lanes
def private forms_made_in_place() : array<VectorForm> {
    return <- [for (form in builtin_forms()); clone_to_move(form);
               where(form.builtin == "hash" || find_index(LANE_SUMS, form.builtin) >= 0
                   || (is_constructor(form) && form.builtin |> starts_with("v")))]
}

[test(description = "every constructor of a wide vector of float, int or uint, the hash of every number and every sum of the lanes of a float vector - hadd, dot and the length and distance families - give the interpreter's bits under the JIT of dasLLVM, for small numbers of both signs, numbers past the range of int and NaNs of half floats, and the hash of every 8-bit one", timeout = 1200)]
def test_forms_made_in_place_as_the_interpreter(t : T?) {
    let forms <- forms_made_in_place()
    let count = length(forms)
    let root = path_join(test_temp_dir(), "made_forms.das")
    let values = "_vector_values.das"
    t |> success(copy_file_result("{get_das_root()}/modules/dasAsm/tests/{values}",
                                  path_join(test_temp_dir(), values), true) is value,
                 "the values are beside the program")
    fopen(root, "wb") $(f) {
        fprint(f, forms_program(forms, true))
        fprint(f, "[export]\ndef main \{\n    var got : array<uint64>\n")
        fprint(f, "    got |> resize({count})\n")
        fprint(f, "    var bytes = 0ul\n    for (i in range(256)) \{\n")
        fprint(f, "        bytes = fold(fold(bytes, hash(int8(i))), hash(uint8(i)))\n    \}\n")
        fprint(f, "    print(\"VALUE \{bytes\}\\n\")\n")
        fprint(f, "    for (seed in range(SEEDS)) \{\n")
        fprint(f, "        answers(seed, unsafe(addr(got[0])))\n")
        fprint(f, "        for (g in got) \{\n            print(\"VALUE \{g\}\\n\")\n")
        fprint(f, "        \}\n    \}\n\}\n")
    }
    let want <- values_printed(t, root, array<string>())
    let got <- values_printed(t, root, ["-jit", "-jit-no-cache"])
    t |> equal(length(want), 1 + SEEDS * count, "the interpreter answers for every form and seed")
    t |> equal(length(got), length(want), "the JIT answers as many times")
    for (g, w, i in got, want, count()) {
        t |> equal(g, w, i == 0 ? "the hashes of the 8-bit numbers"
            : "{forms[(i - 1) % count].name}, seed {(i - 1) / count}")
    }
}

//! a program that prints the wide vectors of int and of uint made of
//! numbers of any size and of a NaN: of a constant, of a variable,
//! and of a vector of each. Out of range, a uint vector of a float
//! one has no one answer: it is told only whether the constant's is
//! the variable's
def private any_number_program() : string {
    let numbers = ["-5.0", "3.0e9", "-3.0e9", "5.0e9", "1.0e20", "-2147483648.0", "4294967040.0",
        "7.75", "unsafe(reinterpret<float>(0x7fc00000))"]
    return build_string() $(var w) {
        w |> write("options gen2\noptions no_aot\n")
        w |> write("[never_inline, sideeffects]\ndef variable(x : float) : float => x\n")
        w |> write("def show(what : string; v) \{\n    print(\"VALUE \{what\} \{v\}\\n\")\n\}\n")
        w |> write("[export]\ndef main \{\n")
        for (x in numbers) {
            for (n in fixed_array(8, 16)) {
                for (made in ["vint{n}", "vuint{n}"]) {
                    let of_floats = "{made}(vfloat{n}"
                    let same = "{of_floats}({x})) == {of_floats}(variable({x})))"
                    w |> write("    show(\"{made} {x}\", {made}({x}))\n")
                    w |> write("    show(\"{made} {x}\", {made}(double({x})))\n")
                    w |> write("    show(\"{made} {x}\", {made}(variable({x})))\n")
                    w |> write("    show(\"{made} {x}\", {made}(double(variable({x}))))\n")
                    w |> write("    show(\"{made} {x}\", {same})\n")
                    if (starts_with(made, "vint") || x == "-5.0" || x == "3.0e9" || x == "7.75") {
                        w |> write("    show(\"{made} {x}\", {of_floats}({x})))\n")
                    }
                }
            }
        }
        w |> write("\}\n")
    }
}

[test(description = "a wide vector of int or of uint made of a float, a double or a vector of floats that no lane holds, or of a NaN, is under the JIT of dasLLVM what the interpreter makes, for a constant and for a variable; a uint vector of a float one, which has its own answer past the range of uint, has the same one for both", timeout = 1200)]
def test_wide_lanes_of_any_number(t : T?) {
    let root = path_join(test_temp_dir(), "any_number.das")
    fopen(root, "wb") $(f) {
        fprint(f, any_number_program())
    }
    let want <- values_printed(t, root, array<string>())
    let got <- values_printed(t, root, ["-jit", "-jit-no-cache"])
    t |> success(length(want) > 200, "{length(want)} answers of the interpreter")
    t |> equal(length(got), length(want), "the JIT answers as many times")
    for (g, w in got, want) {
        t |> equal(g, w)
    }
}
