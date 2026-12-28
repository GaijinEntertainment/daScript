options gen2

require dastest/testing_boost
require daslib/tune
require daslib/module_path
require daslib/strings_boost
require daslib/fio
require daslib/ast_boost
require daslib/rtti
require strings
require _spawn_common
require _exe_test_common   // function_ir / signature_ir - a dumped function's IR
require daslib/cpu_class

// [tune] framework (daslib/tune): normal mode stamps the fallback
// perm's [llvm_code] onto the function itself; the add_plus_k
// selftest generator emits a+b+k so the stamped perm is observable at
// runtime. Same tolerance contract as llvm_code.das: dastest's
// in-process multi-program execution can serve a reference-tier
// result with jit instrumentation live, so the probe asserts
// "stamped-perm result or reference tier, never garbage". The grid
// modes and the manifest round-trip are compile-time-env driven
// (DAS_TUNE_MODE / DAS_TUNE_MANIFEST) and are gated by the CLI probes
// instead — see gemm_generator_plan.md M3.

// companion sibling (the two-function stamp): stamped with tadd_tuned's winner from the same
// entry — k_value emits `return k`, so the stamped perm is observable on the sibling too.
// Declared before the tuned function (the [tune_companion] declare-before rule).
def tadd_kv() : int => -1  // reference tier sentinel

[tune_perm(k = 0), tune_perm(k = 2), tune_perm(suffix = "declined", decline = true),
 tune_companion(fn = "tadd_kv", gen = "llvm_code_selftest::k_value"),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k2")]
def tadd_tuned(a, b : int) : int => a + b

[tune_perm(k = 1), tune(gen = "llvm_code_selftest::add_plus_k")]  // no fallback: reference body
def tadd_reference(a, b : int) : int => a + b

// per-ISA fallback chain: ';'-list walked in order, first perm whose requires= hint passes
// on this box wins. k9 requires a feature no box has (also pins that requires= is stripped
// from the auto-derived suffix — the row still keys as "k9"); k4 has no requires and stamps.
[tune_perm(k = 9, requires = "__no_such_cpuid_feature"), tune_perm(k = 4),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k9;k4")]
def tadd_chain(a, b : int) : int => a + b

[test(description = "a [tune] function runs its stamped fallback tier or the reference body and nothing else, its companion follows the same perm, a fallback chain skips an ineligible perm, and no fallback means the reference body")]
def test_llvm_tune(t : T?) {
    var n = 2  // nolint:LINT003 — var defeats const-fold so the calls survive to codegen
    let r = tadd_tuned(n, 3)
    t |> success(r == 7 || r == 5)  // stamped k2 tier (jit) or reference tier — never anything else
    let kv = tadd_kv()
    t |> success(kv == 2 || kv == -1)  // the companion carries the same winner perm (k2) or reference
    if (!jit_enabled()) {
        t |> equal(r, 5)   // interpreted lane always runs the reference body
        t |> equal(kv, -1)
    }
    t |> equal(tadd_reference(n, 3), 5)  // no manifest + no fallback = reference body everywhere
    let rc = tadd_chain(n, 3)
    // chain skipped ineligible k9 -> stamped k4 (2+3+4=9, jit tier) or reference (5) — a k9
    // stamp would yield 14, so the tolerant pair still pins the chain choice
    t |> success(rc == 9 || rc == 5)
    if (!jit_enabled()) {
        t |> equal(rc, 5)
    }
}

// daslib/ARCHITECTURE_TUNE_TEMPLATES.md#tune-template-stamp: a stamp
// fills each trailing parameter from the row, else the bind, else the
// default. Here k: row, mode: bind, w: default, tag: row over bind.

enum TplMode {
    add
    mul
}

def template tpl_sum_template(a, b : int; k : int = 100; mode : TplMode = TplMode.add;
                              w : int = 1000; tag : string = "default") : int {
    let base = mode == TplMode.mul ? a * b : a + b
    let tagged = tag == "row" ? 10000 : (tag == "bound" ? 20000 : 0)
    return base + k + w + tagged
}

def template tpl_kv_template(k : int = 100) : int => k

def template tpl_halves_template(a : int; probe : bool = false) : int =>
    probe && jit_converts_halves() ? a + 1 : a - 1

def tpl_kv() : int => -1  // reference tier sentinel

[tune_perm(k = 1), tune_perm(k = 2, tag = "row"),
 tune_companion(fn = "tpl_kv", src = "tpl_kv_template"),
 tune(src = "tpl_sum_template", bind = "mode=mul;tag=bound", fallback = "k2_tag_row")]
def tpl_sum(a, b : int) : int => a + b

[tune_perm(k = 1), tune(src = "tpl_sum_template", bind = "tag=bound", fallback = "k1")]
def tpl_sum_bound(a, b : int) : int => a + b

[tune_perm(suffix = "probe", probe = true), tune(src = "tpl_halves_template", fallback = "probe")]
def tpl_halves(a : int) : int => a

def template tpl_scale_template(a : int; scale : float = 1.0) : int => int(float(a) * scale)

[tune_perm(suffix = "half", scale = 0.5), tune(src = "tpl_scale_template", fallback = "half")]
def tpl_scale(a : int) : int => a

[sideeffects]
def jit_converts_halves_here() : bool => jit_converts_halves()

[test(description = "a template family's stamp computes the template with the row's value, else the bind's, else the default in each trailing parameter under -jit, a float row value included, its companion follows the perm, jit_converts_halves answers inside a stamp, and the interpreter runs every reference body")]
def test_llvm_tune_template(t : T?) {
    var n = 2  // nolint:LINT003 - var defeats const-fold; the calls reach codegen
    if (!jit_enabled()) {
        t |> equal(tpl_sum(n, 3), 5, "the interpreter runs the reference body")
        t |> equal(tpl_sum_bound(n, 3), 5)
        t |> equal(tpl_kv(), -1)
        t |> equal(tpl_halves(n), n)
        t |> equal(tpl_scale(n * 4), n * 4)
        return
    }
    t |> equal(tpl_sum(n, 3), n * 3 + 2 + 1000 + 10000,
        "mode from the bind, k and tag from the row ahead of the bind, w from the default")
    t |> equal(tpl_sum_bound(n, 3), n + 3 + 1 + 1000 + 20000,
        "mode and w from the defaults, k from the row, tag from the bind")
    t |> equal(tpl_kv(), 2, "the companion is stamped with the same perm")
    t |> equal(tpl_halves(n), jit_converts_halves_here() ? n + 1 : n - 1,
        "the stamp reads the target's own answer")
    t |> equal(tpl_scale(n * 4), n * 2, "a float value from the row")
}

let private STAMP_CALL_ROOT = "_llvm_tune_stamp_call_root.das"
let private STAMP_CALL_ROW = "[tune_perm(k = 1), tune("

[test(description = "a template stamp that still calls a helper after the optimizer fails the JIT compile naming the kernel and the callee, a split -exe build of it fails the same way, and the same stamp hinted cold compiles and runs", timeout = 1200)]
def test_llvm_tune_stamped_kernel_call(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    let root = "{get_this_module_dir()}/{STAMP_CALL_ROOT}"
    let cleared <- [for (v in tune_env_vars("", "", "")); "{v._0}={v._1}"]
    let out = jit_compile_fails(t, root, cleared)
    t |> success(find(out, "a stamped kernel makes a call:") >= 0,
        "the error says why: {tail(out)}")
    t |> success(find(out, "`stamp_call Ci calls ") >= 0 &&
            find(out, "`stamp_call_helper Ci implementation (1)") >= 0,
        "the error names the kernel, the callee and the count: {tail(out)}")
    let text = fread(root)
    t |> success(find(text, STAMP_CALL_ROW) >= 0,
        "{STAMP_CALL_ROOT} carries the row the copy marks")
    let dirRes = create_temp_directory_result("llvm_tune_stamp_call_")
    if (dirRes is error) {
        t |> failure("could not create a temp dir: {dirRes as error}")
        return
    }
    let work = dirRes as value
    var split = ""
    var split_rc = 0
    with_child_log_info() {
        split_rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", "-exe", "-output",
            path_join(work, "split.exe"), root, "--", "--jit-split-modules=-1",
            "--jit-obj-cache=0"],
            "", cleared, split, 300.0)
    }
    t |> success(split_rc != 0 && find(split, "a stamped kernel makes a call:") >= 0,
        "a split -exe build checks each partition: {tail(split)}")
    let cold = path_join(work, STAMP_CALL_ROOT)
    t |> success(fwrite(cold, replace(text, STAMP_CALL_ROW,
        "[tune_perm(k = 1), hint(cold), tune(")), "the cold copy is written")
    var lines : array<string>
    let child = ("{tune_env_prefix("", "", "")}\"{das_exe()}\"" +
        " -no-module-cache -jit -jit-no-cache \"{cold}\"")
    let rc = spawn_child(child, lines)
    t |> equal(rc, 0, "the cold stamp compiles: {join(lines, "\n")}")
    t |> success(lines |> has("CALL 1"), "and runs the template, k = 1: {join(lines, "\n")}")
    rmdir_rec(work)
}

[test(description = "a template stamp with a loop compiles under the keep_alive policy, where its loop calls the host's hook, and runs, and the build names the policy in its log", timeout = 1200)]
def test_llvm_tune_stamped_kernel_hook(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    let client = "{get_this_module_dir()}/_llvm_tune_stamp_loop_client.das"
    let child = ("{tune_env_prefix("", "", "")}\"{das_exe()}\" -no-module-cache" +
        " -policy keep_alive -jit -jit-no-cache \"{client}\"")
    with_child_log_info() {
        var lines : array<string>
        let rc = spawn_child(child, lines)
        let log = join(lines, "\n")
        t |> equal(rc, 0, "the stamp compiles: {log}")
        t |> success(lines |> has("LOOP 1"), "and runs the template, k = 1: {log}")
        t |> success(find(log, "LLVM JIT: keep_alive") >= 0, "the log names the policy: {log}")
    }
}

// The same [tune] shape as the grid-mode child fixture
// _llvm_tune_modes_client.das, compiled here in normal mode: the
// [test] below checks its fallback contract. The child keeps its own
// copy because a grid-mode run compiles it as a program root.

// companion sibling - grid modes clone it per perm too (modes_kv__k0)
def modes_kv() : int => -1  // reference tier sentinel

[tune_perm(k = 0), tune_perm(k = 1), tune_perm(k = 2),
 tune_perm(suffix = "declined", decline = true),
 tune_companion(fn = "modes_kv", gen = "llvm_code_selftest::k_value"),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k1")]
def modes_add(a, b : int) : int => a + b

[test(description = "a [tune] function with a declined row and fallback k1 runs the k1 tier or the reference body, and its companion follows the same perm")]
def test_modes_client_fallback(t : T?) {
    var n = 2  // nolint:LINT003 - var defeats const-fold for codegen
    let r = modes_add(n, 3)
    t |> success(r == 6 || r == 5)  // stamped fallback k1 tier (jit) or reference tier
    let kv = modes_kv()
    t |> success(kv == 1 || kv == -1)  // companion carries the same fallback perm (k1) or reference
    if (!jit_enabled()) {
        t |> equal(r, 5)
        t |> equal(kv, -1)
    }
}

// The [tune] grid modes are compile-time-env driven (DAS_TUNE_MODE) —
// a hosted test cannot set that for its own compile, so this test
// spawns a child daslang (the same binary that launched this run,
// argv[0]) on _llvm_tune_modes_client.das with the env set, and
// asserts the streamed per-variant results: reference row, per-perm
// generated values (k0/k1/k2 -> 5/6/7 — distinct values prove
// per-perm args reached the generator), and the declined row falling
// back to the reference body. The manifest round-trip is CLI-gated
// (gen_tune_probe) — see gemm_generator_plan.md M3.

[test(description = "under DAS_TUNE_MODE=test every grid perm runs its own generated body, the reference and declined rows run the reference body, the companion's grid follows per perm, and a template row whose requires= the box fails keeps the reference body", timeout = 1200)]
def test_llvm_tune_grid_mode(t : T?) {
    if (!jit_enabled()) {
        // the generator only fires under the LLVM JIT; the child needs -jit too
        t |> success(true)
        return
    }
    let args <- get_command_line_arguments()  // locked view — do not delete
    let bin = args[0]
    let client = "{get_this_module_dir()}/_llvm_tune_modes_client.das"
    let inner = "\"{bin}\" -no-module-cache -jit -jit-no-cache \"{client}\""
    // popen goes through cmd.exe / /bin/sh — set the env inside the command line
    let cmd = get_platform_name() == "windows" ? "set DAS_TUNE_MODE=test&& {inner}" : "DAS_TUNE_MODE=test {inner}"
    var lines : array<string>
    let rc = unsafe(popen_timeout(cmd, 300.0) $(f) {
        if (f == null) {
            return
        }
        while (!feof(f)) {
            let ln = fgets(f)
            if (ln |> starts_with("VARIANT ") || ln |> starts_with("KVARIANT ") ||
                    ln |> starts_with("TVARIANT ")) {
                lines |> push("{ln}")
            }
        }
    })
    t |> equal(rc, 0)
    var seen : table<string>
    for (ln in lines) {
        seen |> insert(strip(ln))
    }
    t |> success(seen |> key_exists("VARIANT reference -> 5"))
    t |> success(seen |> key_exists("VARIANT k0 -> 5"))
    t |> success(seen |> key_exists("VARIANT k1 -> 6"))
    t |> success(seen |> key_exists("VARIANT k2 -> 7"))
    t |> success(seen |> key_exists("VARIANT declined -> 5"))
    // the [tune_companion] grid: per-perm args reach the companion generator, and the
    // declined row's companion falls back to its reference body in lockstep
    t |> success(seen |> key_exists("KVARIANT reference -> -1"))
    t |> success(seen |> key_exists("KVARIANT k0 -> 0"))
    t |> success(seen |> key_exists("KVARIANT k1 -> 1"))
    t |> success(seen |> key_exists("KVARIANT k2 -> 2"))
    t |> success(seen |> key_exists("KVARIANT declined -> -1"))
    // a template family's grid: the row this box can run is the
    // template's body, the row whose requires= no box passes keeps the
    // reference body
    t |> success(seen |> key_exists("TVARIANT reference -> 5"))
    t |> success(seen |> key_exists("TVARIANT k1 -> 15"))
    t |> success(seen |> key_exists("TVARIANT k2 -> 5"))
    delete seen
    delete lines
}

//! the cross-grid fixture's command line, up to its `--`: a test-mode
//! build under `baseline`
def private cross_grid_run(baseline : string) : string {
    let args <- get_command_line_arguments()  // locked view — do not delete
    let client = "{get_this_module_dir()}/_llvm_tune_cross_grid_client.das"
    let env = child_env([("DAS_TUNE_MODE", "test"), ("DAS_JIT_BASELINE", baseline)])
    return "{env}\"{args[0]}\" -no-module-cache -jit \"{client}\" --"
}

[test(description = "a cross class's tune grid holds only the rows the class can run", timeout = 1200)]
def test_llvm_tune_cross_grid(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    let run = cross_grid_run("")
    var native : array<string>
    let nativeRc = spawn_child("{run} --jit-compile-only", native)
    t |> equal(nativeRc, 0, join(native, " | "))
    t |> success(native |> has_value("MIXED reference,k1,k2"),
        "a native grid holds every row: {join(native, " | ")}")
    t |> success(native |> has_value("SEATLESS reference,k3"), "a gated family's too")
    var cross : array<string>
    let wasm = "--jit-target=wasm64-unknown-emscripten --jit-compile-only"
    let crossRc = spawn_child("{run} {wasm}", cross)
    t |> equal(crossRc, 0, join(cross, " | "))
    t |> success(cross |> has_value("MIXED reference,k1"),
        "the wasm grid holds the simd128 row alone: {join(cross, " | ")}")
    t |> success(cross |> has_value("SEATLESS reference"),
        "a family with no wasm seat keeps its reference row alone")
    t |> success(cross |> has_value("BYCLASS reference,k5"),
        "a row gated on a feature's absence is a wasm seat: {join(cross, " | ")}")
    t |> success(cross |> has_value("BOX emscripten|wasm64|||wasm-simd128"),
        "a wasm artifact's identity names its class: {join(cross, " | ")}")
    let wasmNote = "--jit-target=wasm64-unknown-emscripten builds for the class wasm-simd128"
    t |> success(cross |> has("cross_mixed: {wasmNote}"),
        "the narrowed grid names the triple and its class: {join(cross, " | ")}")
}

[test(description = "a build under DAS_JIT_BASELINE keeps the grid rows its class can run, and under a cross triple is a cross build for that class: its grid, its identity", timeout = 1200)]
def test_llvm_tune_baseline_cross_grid(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    let x86 = get_architecture_name() == "x86_64"
    let klass = x86 ? "x86-avx2" : "arm-neon"
    let arch = x86 ? "x86_64" : "arm64"
    let triple = x86 ? "x86_64-unknown-linux-gnu" : "aarch64-unknown-linux-gnu"
    let run = cross_grid_run(klass)
    var cross : array<string>
    let rc = spawn_child("{run} --jit-target={triple} --jit-compile-only", cross)
    t |> equal(rc, 0, join(cross, " | "))
    t |> success(cross |> has_value("MIXED reference"),
        "no row gated on another class's features is in the grid: {join(cross, " | ")}")
    t |> success(cross |> has_value("BYCLASS reference,k4"),
        "the grid holds the row the baseline's class passes, and not the one gated on its absence")
    t |> success(cross |> has_value("BOX {triple}|{arch}|||{klass}"),
        "the identity names the triple and the class, never the build box: {join(cross, " | ")}")
    let crossNote = "--jit-target={triple} under DAS_JIT_BASELINE={klass} builds for that class"
    t |> success(cross |> has("cross_mixed: {crossNote}"),
        "the narrowed grid names the triple and the baseline: {join(cross, " | ")}")
    var native : array<string>
    let nativeRc = spawn_child("{run} --jit-compile-only", native)
    t |> equal(nativeRc, 0, join(native, " | "))
    t |> success(native |> has_value("MIXED reference"),
        "a native build under the baseline holds no row of another class: {join(native, " | ")}")
    t |> success(native |> has_value("BYCLASS reference,k4"),
        "a native build under the baseline holds the class's own row: {join(native, " | ")}")
    t |> success(!(native |> has("|||{klass}")),
        "with no triple the identity is the build box's own: {join(native, " | ")}")
    t |> success(native |> has("cross_mixed: DAS_JIT_BASELINE={klass} builds for that class"),
        "the narrowed grid names the baseline alone: {join(native, " | ")}")
}

// The fat mode (DAS_TUNE_MODE=fat under DAS_JIT_BASELINE=<class>, -exe) through child daslang
// processes: the build stamps one clone per class the scope ships a profile for, the exe picks
// the clone from cpuid at startup (the companion switching with it), DAS_TUNE_FAT_CLASS pins the
// pick and refuses a class the box is not in, and the mode refuses a non-exe build and a build
// with no baseline. The fixture set is COPIED into a per-process temp directory, the scope's
// defaults dir redirected into the copy, so the tracked fixtures beside this file are never
// written. Profiles are written for the ladder's lowest class (the baseline, k0) and its top
// class (k2); which clone RESULT reports depends on whether this box is in the top class.

def private tune_env_vars(mode, baseline, pin : string; forced : string = "";
                          manifest : string = "") : array<tuple<string; string>> =>
    <- [("DAS_TUNE_MODE", mode), ("DAS_JIT_BASELINE", baseline), ("DAS_TUNE_FAT_CLASS", pin),
        ("DAS_TUNE_FORCE", forced), ("DAS_TUNE_MANIFEST", manifest),
        ("DAS_TUNE_VERBOSITY", "verbose"), ("DAS_TUNE_POLICY", ""), ("DAS_LOG_LEVEL", "info")]

def private tune_env_prefix(mode, baseline, pin : string;
                            forced : string = ""; manifest : string = "") : string =>
    child_env(tune_env_vars(mode, baseline, pin, forced, manifest))

def private has(lines : array<string>; needle : string) : bool {
    for (ln in lines) {
        if (find(ln, needle) >= 0) {
            return true
        }
    }
    return false
}

def private write_profile(dir, klass, winner : string; kernels : array<string>) {
    mkdir(dir)
    let features = cpu_features_text(jit_cpu_class_row(cpu_class_of(klass)).features, ";")
    let rows = join([for (k in kernels); "\"{k}\" : \"{winner}\""], ", ")
    let body = ("\{ \"kernels\" : \{ {rows} \}, " +
        "\"provenance\" : \{ \"features\" : \"{features}\" \} \}")
    fwrite(path_join(dir, "{klass}.tune-defaults.json"), body)
}

def private write_profile(dir, klass, winner : string; kernel : string = "fat_add") {
    write_profile(dir, klass, winner, [kernel])
}

//! this arch's class ladder by name, most capable class first
def private ladder_names() : array<string> {
    return <- [for (c in jit_cpu_class_ladder(cpu_arch_of(get_architecture_name())));
        cpu_class_name(c)]
}

//! the log of a fat build of `client` at `low`, which names a clone
//! of every kernel per class: `classes[i]` ships `winners[i]`
def private build_fat_exe(t : T?; work, client, exe, low, jit_arg : string;
                          kernels, classes, winners : array<string>) : array<string> {
    for (c, w in classes, winners) {
        write_profile(path_join(work, WORK_DEFAULTS), c, w, kernels)
    }
    var lb : array<string>
    let rc = spawn_child("{tune_env_prefix("fat", low, "")}\"{das_exe()}\" -no-module-cache "
        + "-exe -output \"{exe}\" \"{client}\" -- {jit_arg}", lb)
    t |> equal(rc, 0, "the fat exe builds\n{join(lb, "\n")}")
    let clones = join([for (c, w in classes, winners); "{c}={w}/profile"], ", ")
    for (kernel in kernels) {
        t |> success(lb |> has("{kernel} (DAS_TUNE_MODE=fat): fat clones {clones}"),
            "{kernel} gets a clone per class: {clones}\n{join(lb, "\n")}")
    }
    return <- lb
}

//! runs `exe` pinned to each class where this platform can load it
def private run_pinned(t : T?; exe : string; classes : array<string>;
                       blk : block<(klass : string; lines : array<string>) : void>) {
    return if (get_platform_name() == "windows" || !das_is_dll_build() || !fexist(exe))
    for (c in classes) {
        var inscope lr : array<string>
        let rc = spawn_child("{tune_env_prefix("", "", c)}\"{exe}\"", lr)
        t |> equal(rc, 0, "the exe runs pinned to {c}\n{join(lr, "\n")}")
        invoke(blk, c, lr)
    }
}

let private WORK_DEFAULTS = "tune_defaults"
let private STAMPED_KERNEL_MARK = "\"das-stamped-kernel\""
let private SCOPE_FIXTURE = "_llvm_tune_fat_lib.das"
let private DECLARED_DEFAULTS = "defaults = \"./"

def private copy_fixture(t : T?; name, dstdir : string) {
    let text = fread("{get_this_module_dir()}/{name}")
    t |> success(!empty(text), "fixture {name} is unreadable")
    t |> success(fwrite(path_join(dstdir, name), text), "could not copy {name} into {dstdir}")
}

def private redirect_defaults(src : string) : string {
    let at = find(src, DECLARED_DEFAULTS)
    return src if (at < 0)
    let from = at + length(DECLARED_DEFAULTS)
    let close = find(src, "\"", from)
    return src if (close < 0)
    return "{slice(src, 0, at)}{DECLARED_DEFAULTS}{WORK_DEFAULTS}{slice(src, close)}"
}

def private copy_scope_fixture(t : T?; dstdir : string; name : string = SCOPE_FIXTURE) {
    let src = fread("{get_this_module_dir()}/{name}")
    let text = redirect_defaults(src)
    t |> success(text != src,
        "{name} declares no relative {DECLARED_DEFAULTS}...\" for the copy to redirect")
    t |> success(fwrite(path_join(dstdir, name), text), "could not copy {name} into {dstdir}")
}

[test(description = "a fat -exe stamps one clone per profiled CPU class and dispatches by cpuid at startup, DAS_TUNE_FAT_CLASS pins or refuses the pick, fat mode refuses a -jit run and a build with no baseline, a family no shipped class has a seat in gets no clone and no status row, and a fat -lib picks its classes when a host creates it", timeout = 1200)]
def test_llvm_tune_fat(t : T?) { // nolint:STYLE038 - one flat spawn-and-assert rail per scenario; a split would hide the sequence the scenarios build on
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    // aliases a process-global Array header - do not delete
    let args <- get_command_line_arguments()
    let bin = args[0]
    let dirRes = create_temp_directory_result("llvm_tune_fat_")
    if (dirRes is error) {
        t |> failure("could not create a temp dir: {dirRes as error}")
        return
    }
    let work = dirRes as value
    copy_fixture(t, "_llvm_tune_fat_client.das", work)
    copy_scope_fixture(t, work)
    let client = path_join(work, "_llvm_tune_fat_client.das")
    let exe = path_join(work, "_llvm_tune_fat_client")
    let defdir = path_join(work, WORK_DEFAULTS)
    var ladder <- ladder_names()
    t |> success(length(ladder) >= 2, "this arch has a class ladder to be fat over")
    let top = ladder[0]
    let low = ladder[length(ladder) - 1] == "x86-base" ? "x86-avx2" : ladder[length(ladder) - 1]
    let boxInTop = tune_fat_box_in_class(cpu_class_of(top))
    write_profile(defdir, low, "k0")
    write_profile(defdir, top, "k2")

    // 1. the fat build: one clone per class with a profile, the baseline's from its own profile;
    //    the IR dump shows each clone a noinline function lowered for its own class
    var lb : array<string>
    let build_rc = spawn_child("{tune_env_prefix("fat", low, "")}\"{bin}\" -no-module-cache -exe "
        + "-output \"{exe}.exe\" \"{client}\" -- --jit-dump", lb)
    t |> equal(build_rc, 0, "case 1: the fat exe builds\n{join(lb, "\n")}")
    t |> success(lb |> has("fat clones {top}=k2/profile, {low}=k0/profile"), "case 1: the build names every class clone and its source")
    t |> success(lb |> has("DAS_JIT_BASELINE={low}"), "case 1: the build targets the baseline class")
    t |> success(!(lb |> has("targeting the current box")), "case 1: a fat exe never targets the box")
    let topAttrs = attr_group_of(lb, "fat_add__fat_{replace(top, "-", "_")}")
    let lowAttrs = attr_group_of(lb, "fat_add__fat_{replace(low, "-", "_")}")
    let topOnly = get_architecture_name() == "x86_64" ? "+avx512vnni" : "+i8mm"
    let topFeatures = cpu_features_text(jit_cpu_class_row(cpu_class_of(top)).features, ",", "+")
    t |> success(find(topAttrs, "\"target-features\"=\"{topFeatures}\"") >= 0,
        "case 1: the {top} clone carries its class's features: {topAttrs}")
    t |> success(find(topAttrs, "noinline") >= 0, "case 1: the {top} clone is a function, never inlined into the baseline: {topAttrs}")
    let lowCpu = jit_cpu_class_row(cpu_class_of(low)).cpu
    t |> success((find(lowAttrs, "\"target-cpu\"=\"{lowCpu}\"") >= 0 &&
            find(lowAttrs, topOnly) < 0),
        ("case 1: the {low} clone carries the baseline's cpu and none of the top class's " +
            "features: {lowAttrs}"))
    t |> success(!(lb |> has("fat_seatless (DAS_TUNE_MODE=fat)")),
        "case 1: a family no shipped class has a seat in gets no clone: the build names none")

    let can_run = get_platform_name() != "windows" && das_is_dll_build()
    if (can_run && fexist("{exe}.exe")) {
        // 2. the exe dispatches from cpuid: the top clone when this box is in the class, else the baseline's
        var lr : array<string>
        let run_rc = spawn_child("{tune_env_prefix("", "", "")}\"{exe}.exe\"", lr)
        t |> equal(run_rc, 0, "case 2: the fat exe runs\n{join(lr, "\n")}")
        t |> success(lr |> has(boxInTop ? "RESULT 6 KV 2 VOID 2 FORK 6" : "RESULT 4 KV 0 VOID 2 FORK 4"), "case 2: the {boxInTop ? top : low} clone and its companion ran, the void kernel's arm dispatched, and a pooled fork whose init never ran dispatched to the same clone (box in {top}: {boxInTop})\n{join(lr, "\n")}")
        t |> success(lr |> has("STATUS fat_add|{low}|k0|profile|active"), "case 2: the baseline clone is always active")
        t |> success(lr |> has("STATUS fat_add|{top}|k2|profile|{boxInTop ? "active" : "idle"}"), "case 2: the top clone's row says whether this box runs it")
        t |> success(lr |> has("fat kernels - this box runs the"), "case 2: the init announces the classes")
        t |> success(lr |> has("fat_add [{low} <- this box]: k0 (profile)"), "case 2: the status log marks the classes this box runs")
        t |> success(lr |> has("SEATLESS 3") && !(lr |> has("STATUS fat_seatless")),
            "case 2: a seatless family runs its reference body, no status row\n{join(lr, "\n")}")
        delete lr

        // 3. DAS_TUNE_FAT_CLASS pins the pick to the baseline whatever cpuid says
        var lp : array<string>
        t |> equal(spawn_child("{tune_env_prefix("", "", low)}\"{exe}.exe\"", lp), 0, "case 3: the pinned exe runs")
        t |> success(lp |> has("RESULT 4 KV 0 VOID 2 FORK 4"), "case 3: the pinned baseline clone ran, in the pooled fork too\n{join(lp, "\n")}")
        t |> success(lp |> has("DAS_TUNE_FAT_CLASS={low} pins the class"), "case 3: the pin announces itself")
        delete lp

        // 4. a pin to a class this box is not in refuses to start
        if (!boxInTop) {
            var lf : array<string>
            t |> success(spawn_child("{tune_env_prefix("", "", top)}\"{exe}.exe\"", lf) != 0, "case 4: a pin outside the box refuses")
            t |> success(lf |> has("pins a CPU class this box is not in"), "case 4: the refusal names the pin\n{join(lf, "\n")}")
            delete lf
        }

        // 4b. a pin to a class the box is in but the exe carries no clone for refuses to start -
        //     only the top and the baseline are profiled, so a middle class of the ladder has none
        if (length(ladder) > 2 && tune_fat_box_in_class(cpu_class_of(ladder[1]))) {
            var lm : array<string>
            t |> success(spawn_child("{tune_env_prefix("", "", ladder[1])}\"{exe}.exe\"", lm) != 0, "case 4b: a pin the exe carries no clone for refuses")
            t |> success(lm |> has("carries no clone for"), "case 4b: the refusal says the exe carries no such clone\n{join(lm, "\n")}")
            delete lm
        }
    }

    // 7. a profile's explicit `reference` entry is a decision: the main's
    //    clone and its companion's both read as profiled, which is what a
    //    fat release and the exe's own gate count
    write_profile(defdir, low, "reference")
    let exeRef = path_join(work, "_llvm_tune_fat_client_ref")
    var lref : array<string>
    let ref_rc = spawn_child("{tune_env_prefix("fat", low, "")}\"{bin}\" -no-module-cache -exe "
        + "-output \"{exeRef}.exe\" \"{client}\"", lref)
    t |> equal(ref_rc, 0, "case 7: the fat exe builds on a reference entry\n{join(lref, "\n")}")
    t |> success(lref |> has("fat clones {top}=k2/profile, {low}=reference/profile"),
        "case 7: the build names the reference entry as the profile's pick\n{join(lref, "\n")}")
    if (can_run && fexist("{exeRef}.exe")) {
        var lrr : array<string>
        let ref_run_rc = spawn_child("{tune_env_prefix("", "", low)}\"{exeRef}.exe\"", lrr)
        t |> equal(ref_run_rc, 0, "case 7: the exe runs pinned to the baseline\n{join(lrr, "\n")}")
        t |> success(lrr |> has("STATUS fat_add|{low}||profile|active"),
            "case 7: the main's reference clone reads as profiled\n{join(lrr, "\n")}")
        t |> success(lrr |> has("STATUS fat_kv|{low}||profile|active"),
            "case 7: the companion's clone follows its main's entry\n{join(lrr, "\n")}")
        delete lrr
    }
    delete lref

    // 5. fat is a standalone mode: a -jit run refuses by name
    var lj : array<string>
    let jit_fat_rc = spawn_child("{tune_env_prefix("fat", low, "")}\"{bin}\" -no-module-cache "
        + "-jit -jit-no-cache \"{client}\"", lj)
    t |> success(jit_fat_rc != 0, "case 5: fat under -jit refuses")
    t |> success(lj |> has("is a standalone mode"),
        "case 5: the refusal names the mode\n{join(lj, "\n")}")

    // 6. fat needs the baseline class
    var ln : array<string>
    let fat_rc = spawn_child("{tune_env_prefix("fat", "", "")}\"{bin}\" -no-module-cache -exe "
        + "-output \"{exe}.exe\" \"{client}\"", ln)
    t |> success(fat_rc != 0, "case 6: fat without a baseline refuses")
    t |> success(ln |> has("needs DAS_JIT_BASELINE"), "case 6: the refusal names the knob\n{join(ln, "\n")}")

    // 8. a fat -lib has no main: the library's own [init] picks
    //    the classes when a host creates it
    if (das_is_dll_build()) {
        copy_fixture(t, "_llvm_tune_fat_clib.das", work)
        copy_fixture(t, "_llvm_tune_fat_clib_host.das", work)
        write_profile(defdir, low, "k0")
        var ll : array<string>
        let lib_rc = build_clib(bin, work, "fatclib", tune_env_prefix("fat", low, ""), ll)
        t |> equal(lib_rc, 0, "case 8: the fat library builds\n{join(ll, "\n")}")
        t |> success(ll |> has("fat clones {top}=k2/profile, {low}=k0/profile"),
            "case 8: the library carries one clone per profiled class\n{join(ll, "\n")}")
        var box_mask = 0
        for (c in ladder) {
            if (tune_fat_box_in_class(cpu_class_of(c))) {
                box_mask |= tune_fat_class_bit(cpu_class_of(c))
            }
        }
        let host = path_join(work, "_llvm_tune_fat_clib_host.das")
        var lh : array<string>
        let run_host = "\"{bin}\" -no-module-cache \"{host}\""
        let host_rc = spawn_child("{tune_env_prefix("", "", "")}{run_host}", lh)
        t |> equal(host_rc, 0, "case 8: a host loads the fat library\n{join(lh, "\n")}")
        t |> success(lh |> has("LIBRESULT {13 + (boxInTop ? 2 : 0)} MASK {box_mask} LIBRARY true"),
            "case 8: the library picked this box's classes at create\n{join(lh, "\n")}")
        // a pin to a class of another architecture: the create fails
        // and says why, the host goes on
        let foreign_class = get_architecture_name() == "x86_64" ? "arm-neon" : "x86-avx2"
        var lp : array<string>
        let pinned_rc = spawn_child("{tune_env_prefix("", "", foreign_class)}{run_host}", lp)
        t |> equal(pinned_rc, 1,
            "case 8: a pin this box is not in fails the create\n{join(lp, "\n")}")
        t |> success(lp |> has("create failed") && lp |> has("DAS_TUNE_FAT_CLASS={foreign_class}"),
            "case 8: the failed create names the pin\n{join(lp, "\n")}")
        delete ll
        delete lh
        delete lp
    }

    delete ladder
    rmdir_rec(work)
}

//! what a template clone of `_llvm_tune_fat_tpl_lib.das` answers
//! under `klass` for argv length `n` and the row's `k`: its helper
//! converts halves in hardware on aarch64 and in classes with F16C
def private fat_tpl_answer(klass : string; n, k : int) : int {
    let features = cpu_features_text(jit_cpu_class_row(cpu_class_of(klass)).features, ",")
    let halves = get_architecture_name() != "x86_64" || find(features, "f16c") >= 0
    return (n + 3) * 10 + (halves ? 1 : 0) + k * 100
}

//! the `N <n>` the template fat client printed, -1 when absent
def private fat_tpl_n(lines : array<string>) : int {
    for (ln in lines) {
        let at = find(ln, " N ")
        if (find(ln, "TPL ") >= 0 && at >= 0) return to_int(slice(ln, at + 3))
    }
    return -1
}

// ARCHITECTURE_STAMPED_KERNELS.md#fat-class-copies: a fat -exe of a
// template over a generic always-inline helper. Box classes profiled
// (k1 baseline, k5 above): a pinned clone runs its row, class copy.

[test(description = "a fat -exe of a template family whose body calls an always-inline generic helper stamps one checked kernel clone per profiled class, and each clone pinned by DAS_TUNE_FAT_CLASS runs its own row with its class's answer from the helper", timeout = 1200)]
def test_llvm_tune_fat_template(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    with_temp_dir(t, "llvm_tune_fat_tpl_") $(work) {
        copy_fixture(t, "_llvm_tune_fat_tpl_client.das", work)
        copy_scope_fixture(t, work, "_llvm_tune_fat_tpl_lib.das")
        let client = path_join(work, "_llvm_tune_fat_tpl_client.das")
        let exe = path_join(work, "_llvm_tune_fat_tpl_client.exe")
        var ladder <- ladder_names()
        let low = ladder[length(ladder) - 1]
        var box_classes <- [for (c in ladder); c; where tune_fat_box_in_class(cpu_class_of(c))]
        var winners <- [for (c in box_classes); c == low ? "k1" : "k5"]
        var lb <- build_fat_exe(t, work, client, exe, low, "--jit-dump", ["fat_tpl"],
            box_classes, winners)
        for (c in box_classes) {
            let attrs = attr_group_of(lb, "fat_tpl__fat_{replace(c, "-", "_")} Ci Ci implementation")
            t |> success(find(attrs, STAMPED_KERNEL_MARK) >= 0,
                "the {c} clone is a checked kernel: {attrs}")
        }
        run_pinned(t, exe, box_classes) $(c, lr) {
            let n = fat_tpl_n(lr)
            let k = c == low ? 1 : 5
            let want = fat_tpl_answer(c, n, k)
            t |> success(n > 0 && lr |> has("TPL {want} N {n}"),
                ("the {c} clone runs k{k} with its class's helper copy: " +
                    "TPL {want}\n{join(lr, "\n")}"))
        }
        delete lb
        delete winners
        delete box_classes
        delete ladder
    }
}

[test(description = "a fat split -exe whose two modules each hold a kernel over one always-inline helper links and keeps no wrapper of a block nothing calls through, every clone answers, and the helper of a strict_math module keeps its two multiplies in each class copy, in an options fast_math program", timeout = 1200)]
def test_llvm_tune_fat_split_shared_helper(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    with_temp_dir(t, "llvm_tune_fat_shared_") $(work) {
        copy_scope_fixture(t, work, "_llvm_tune_fat_shared_lib.das")
        copy_fixture(t, "_llvm_tune_fat_shared_lib2.das", work)
        copy_fixture(t, "_llvm_tune_fat_shared_client.das", work)
        let client = path_join(work, "_llvm_tune_fat_shared_client.das")
        let exe = path_join(work, "_llvm_tune_fat_shared_client.exe")
        var ladder <- ladder_names()
        var box_classes <- [for (c in ladder); c; where tune_fat_box_in_class(cpu_class_of(c))]
        var winners <- [for (_c in box_classes); "k5"]
        var lb <- build_fat_exe(t, work, client, exe, ladder[length(ladder) - 1],
            "--jit-split-modules=-1 --jit-dump", ["fat_one", "fat_two"], box_classes, winners)
        t |> success(empty(function_ir(join(lb, "\n"), "_block_ Ci")),
            "the wrapper of a block nothing calls through is dropped")
        for (c in box_classes) {
            continue if (c == ladder[length(ladder) - 1])
            let clone = function_ir(join(lb, "\n"),
                "fat_two__fat_{replace(c, "-", "_")} Ci Ci implementation")
            t |> success(find(clone, ", 2.500000e+00") >= 0 && find(clone, ", 4.000000e+00") >= 0,
                "the {c} copy is strict:\n{clone}")
        }
        run_pinned(t, exe, box_classes) $(c, lr) {
            t |> success(lr |> has("SHARED 530 470 0"),
                "both {c} clones answer through the helper\n{join(lr, "\n")}")
        }
        delete lb
        delete winners
        delete box_classes
        delete ladder
    }
}

//! The fat-mode C library fixture built with `-lib` under `env`, its
//! bindings beside it.
def private build_clib(bin, work, stem, env : string; var lines : array<string>) : int {
    let source = path_join(work, "_llvm_tune_fat_clib.das")
    let output = path_join(work, stem)
    let bindings = path_join(work, "_{stem}_c.das")
    return spawn_child("{env}\"{bin}\" -no-module-cache -lib \"{source}\" -output \"{output}\""
        + " -- --jit-lib-bindings \"{bindings}\"", lines)
}

[test(description = "DAS_TUNE_FORCE stamps a library and a -jit program from a sidecar another box minted before this binary and says so by name, no saver writes that file, and the same file named as an ordinary sidecar is refused", timeout = 1200)]
def test_llvm_tune_forced_file(t : T?) {
    if (!jit_enabled() || !das_is_dll_build()) {
        t |> success(true)
        return
    }
    // aliases a process-global Array header - do not delete
    let args <- get_command_line_arguments()
    let bin = args[0]
    let dirRes = create_temp_directory_result("llvm_tune_forced_")
    if (dirRes is error) {
        t |> failure("could not create a temp dir: {dirRes as error}")
        return
    }
    let work = dirRes as value
    copy_scope_fixture(t, work)
    copy_fixture(t, "_llvm_tune_fat_clib.das", work)
    copy_fixture(t, "_llvm_tune_fat_clib_host.das", work)
    var ladder <- ladder_names()
    let low = ladder[length(ladder) - 1] == "x86-base" ? "x86-avx2" : ladder[length(ladder) - 1]
    write_profile(path_join(work, WORK_DEFAULTS), low, "k0")
    let foreign = path_join(work, "foreign.tune.json")
    fwrite(foreign, "\{ \"kernels\" : \{ \"fat_add\" : \"k2\" \}, "
        + "\"provenance\" : \{ \"box\" : \"elsewhere|none|another-box|0|no such cpu\" \} \}")
    t |> success(!(set_mtime_result(foreign, mktime(2020, 1, 1, 0, 0, 0)) is error),
        "the forced file is dated before this binary")
    let host = path_join(work, "_llvm_tune_fat_clib_host.das")

    var lf : array<string>
    let forced_rc = build_clib(bin, work, "fatclib", tune_env_prefix("", low, "", foreign), lf)
    t |> equal(forced_rc, 0, "the forced library builds\n{join(lf, "\n")}")
    t |> success(lf |> has("DAS_TUNE_FORCE={foreign} - kernels stamp from this file"),
        "the build names the knob where it takes effect\n{join(lf, "\n")}")
    t |> success(!(lf |> has("was minted on")),
        "a forced file is not judged by its box\n{join(lf, "\n")}")
    let run_host = "{tune_env_prefix("", "", "")}\"{bin}\" -no-module-cache \"{host}\""
    var lh : array<string>
    let forced_host_rc = spawn_child(run_host, lh)
    t |> equal(forced_host_rc, 0, "a host loads it\n{join(lh, "\n")}")
    t |> success(lh |> has("LIBRESULT 15 MASK 0 LIBRARY true"),
        "the library runs the forced file's winner (10+3+2)\n{join(lh, "\n")}")

    var lm : array<string>
    copy_fixture(t, "_llvm_tune_fat_client.das", work)
    var lj : array<string>
    let jit_rc = spawn_child("{tune_env_prefix("", low, "", foreign)}\"{bin}\" -no-module-cache "
        + "-jit -jit-no-cache \"{path_join(work, "_llvm_tune_fat_client.das")}\"", lj)
    t |> equal(jit_rc, 0, "a -jit program runs under the force\n{join(lj, "\n")}")
    t |> success(lj |> has("fat_add <- k2") && lj |> has(" KV 2 "),
        "and stamps and runs the forced file's winner\n{join(lj, "\n")}")

    let before_save = fread(foreign)
    copy_fixture(t, "_llvm_tune_force_save.das", work)
    var ls : array<string>
    let save_rc = spawn_child("{tune_env_prefix("", low, "", foreign)}\"{bin}\" -no-module-cache "
        + "\"{path_join(work, "_llvm_tune_force_save.das")}\"", ls)
    t |> equal(save_rc, 0, "a saver runs under the force\n{join(ls, "\n")}")
    t |> success(ls |> has("SAVED false") && ls |> has("nothing writes it"),
        "the saver is refused by name\n{join(ls, "\n")}")
    t |> equal(fread(foreign), before_save, "and the forced file keeps its bytes")

    let named_rc = build_clib(bin, work, "fatclib", tune_env_prefix("", low, "", "", foreign), lm)
    t |> equal(named_rc, 0, "the same file as an ordinary sidecar still builds\n{join(lm, "\n")}")
    t |> success(lm |> has("was minted on"),
        "an ordinary sidecar from another box is refused by name\n{join(lm, "\n")}")
    var lr : array<string>
    let named_host_rc = spawn_child(run_host, lr)
    t |> equal(named_host_rc, 0, "a host loads it\n{join(lr, "\n")}")
    t |> success(lr |> has("LIBRESULT 13 MASK 0 LIBRARY true"),
        "refused, the class profile's winner stamps (10+3+0)\n{join(lr, "\n")}")

    delete ladder
    delete lf
    delete lh
    delete lm
    delete lr
    rmdir_rec(work)
}

// _llvm_tune_fast_math_client.das prints `<ROW> <bits>` per call:
// FAST (an unmarked body), PRECISE (a [never_fast_math] body nothing
// clones), and the [never_fast_math, hint(noalias)] [tune] functions
// directly and through their registries

//! the fixture's rows, row name -> the bits it printed
def private bit_rows(lines : array<string>) : table<string; string> {
    var rows : table<string; string>
    for (ln in lines) {
        let s = strip(ln)
        let sp = rfind(s, " ")
        if (sp > 0 && find(s, " 0x") == sp) {
            rows[slice(s, 0, sp)] = slice(s, sp + 1)
        }
    }
    return <- rows
}

//! the fixture's rows `names` against its PRECISE row, after the FAST
//! row shows fast math is on
def private expect_precise(t : T?; rows : table<string; string>; names : array<string>;
                           what : string) {
    let precise = rows?["PRECISE"] ?? ""
    t |> success(!empty(precise), "{what}: the fixture printed its precise row")
    t |> success((rows?["FAST"] ?? precise) != precise,
        "{what}: the unmarked body differs, so fast math is on")
    for (name in names) {
        t |> equal(precise, rows?[name] ?? "", "{what}: {name} keeps the k-ordered sum")
    }
    t |> equal(rows?["FAST"] ?? "", rows?["HAND"] ?? "",
        "{what}: a hand-written function named like a clone carries nothing")
}

[test(description = "a [tune] function's grid clones and fat clones carry its [never_fast_math] and hint(...): under options fast_math each returns the k-ordered sum bit for bit, a stamped and a reference-body fat clone alike, and the fat clone's impl takes the hinted noalias parameter and the never-fast-math attribute", timeout = 1200)]
def test_llvm_tune_clones_keep_codegen_annotations(t : T?) {
    if (!jit_enabled()) {
        t |> success(true)
        return
    }
    // aliases a process-global Array header - do not delete
    let args <- get_command_line_arguments()
    let bin = args[0]
    let dirRes = create_temp_directory_result("llvm_tune_nfm_")
    if (dirRes is error) {
        t |> failure("could not create a temp dir: {dirRes as error}")
        return
    }
    let work = dirRes as value
    let fixture = "_llvm_tune_fast_math_client.das"
    copy_fixture(t, fixture, work)
    let client = path_join(work, fixture)
    var lg : array<string>
    let grid_rc = spawn_child("{tune_env_prefix("test", "", "")}\"{bin}\" -no-module-cache -jit "
        + "-jit-no-cache \"{client}\"", lg)
    t |> equal(grid_rc, 0, "the grid child runs\n{join(lg, "\n")}")
    let grid <- bit_rows(lg)
    expect_precise(t, grid, ["DIRECT", "VARIANT reference", "VARIANT k0", "VARIANT k1",
        "RVARIANT reference", "RVARIANT k0"], "the grid")
    var ladder <- ladder_names()
    let low = ladder[length(ladder) - 1] == "x86-base" ? "x86-avx2" : ladder[length(ladder) - 1]
    let exe = path_join(work, "_llvm_tune_fast_math_client")
    var lb : array<string>
    let build_rc = spawn_child("{tune_env_prefix("fat", low, "")}\"{bin}\" -no-module-cache -exe "
        + "-output \"{exe}.exe\" \"{client}\" -- --jit-dump", lb)
    t |> equal(build_rc, 0, "the fat exe builds\n{join(lb, "\n")}")
    let ref_clone = "precise_ref_sum (DAS_TUNE_MODE=fat): fat clones {low}=reference/reference"
    t |> success(lb |> has(ref_clone),
        "precise_ref_sum's fat clone is its reference body\n{join(lb, "\n")}")
    let clone = "precise_sum__fat_{replace(low, "-", "_")}"
    t |> success(find(attr_group_of(lb, "{clone} C1"), "das-never-fast-math") >= 0,
        "the stamped fat clone's impl carries the never-fast-math attribute")
    let sig = signature_ir(function_ir(join(lb, "\n"), "`{clone} C1`Lt`f`Gt`? Ci implementation"))
    let params = slice(sig, find(sig, "("), find(sig, "%p") + 2)
    t |> success(find(params, "noalias") >= 0, "the fat clone's p is noalias: {params}")
    if (get_platform_name() != "windows" && das_is_dll_build() && fexist("{exe}.exe")) {
        var lr : array<string>
        let run_rc = spawn_child("\"{exe}.exe\"", lr)
        t |> equal(run_rc, 0, "the fat exe runs\n{join(lr, "\n")}")
        let fat <- bit_rows(lr)
        expect_precise(t, fat, ["DIRECT", "REFERENCE", "VARIANT reference", "RVARIANT reference"],
            "the fat exe")
    }
    delete ladder
    rmdir_rec(work)
}

[test(description = "carrying a [tune] function's annotations onto a clone copies each one the clone lacks and only once: a clone that already holds the hint still takes never_fast_math and its never-inline flag, and a second pass adds nothing", timeout = 1200)]
def test_llvm_tune_carry_into_per_annotation(t : T?) {
    // aliases a process-global Array header - do not delete
    let args <- get_command_line_arguments()
    var lines : array<string>
    let client = "{get_this_module_dir()}/_llvm_tune_carry_client.das"
    let child = "\"{args[0]}\" -no-module-cache \"{client}\""
    let rc = spawn_child(child, lines)
    t |> equal(rc, 0, "the carry client compiles and runs\n{join(lines, "\n")}")
    t |> success(lines |> has("CARRY never_fast_math 1 hint 1 never_inline true"),
        "one never_fast_math, one hint, never-inline set, after two passes\n{join(lines, "\n")}")
}

def private stamped_under(t : T?; jit : bool; driver : string) : bool {
    var stamped = false
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.jit_enabled = jit
            cop.jit_driver := driver
            let client = "{get_this_module_dir()}/_llvm_tune_driver_client.das"
            compile_file(client, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                return if (!ok)
                program |> get_ptr() |> for_each_module() $(mod) {
                    mod |> for_each_function("driver_add") $(fn) {
                        for (ann in fn.annotations) {
                            stamped ||= ann.annotation.name == "llvm_code"
                        }
                    }
                }
            }
        }
    }
    return stamped
}

[test(description = "a [tune] function is stamped under the LLVM JIT driver, under no driver and where jit_enabled is off, and keeps its reference body under another JIT driver", timeout = 1200)]
def test_llvm_tune_other_jit_driver(t : T?) {
    let twin = "{get_this_module_dir()}/_llvm_tune_driver_twin.das"
    t |> success(stamped_under(t, true, "{get_das_root()}/daslib/just_in_time.das"),
        "the LLVM driver: stamped")
    t |> success(stamped_under(t, true, ""),
        "no driver, a host may run the LLVM JIT itself: stamped")
    t |> success(!stamped_under(t, true, twin), "another driver: the reference body")
    t |> success(stamped_under(t, false, twin), "no JIT, so the driver is not asked: stamped")
}

[export]
def main {
    return
}
