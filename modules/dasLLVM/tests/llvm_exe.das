options gen2
require dastest/testing_boost public
require daslib/fio
require daslib/clargs
require daslib/env_registry
require daslib/strings_boost
require strings
require ../../../utils/daspkg/utils.das
require llvm/daslib/llvm_jit_common   // lto_linker_args: the LTO link's flags
require llvm/daslib/llvm_jit_sweep
require jit   // host_jit_triple: whether the link is a native one
require _exe_test_common
require _llvm_cache_common

// A standalone exe registers its functions and globals one at a time and seals the lookup tables
// before its init script runs; by-name lookup - has_function, invoke by name, a global by name -
// then answers from the sealed tables, the same way it does in the interpreter.

let private NAME_LOOKUP_ROOT = "modules/dasLLVM/tests/_name_lookup_root.das"

def private expect_name_lookup_lines(t : T?; out : string; what : string) {
    t |> success(find(out, "ROWS -7 true -7 false") >= 0, "{what}: row defaults: {tail(out)}")
    t |> success(find(out, "HAS_FOO true") >= 0, "{what}: has_function finds an overloaded name: {tail(out)}")
    t |> success(find(out, "HAS_BUMP true") >= 0, "{what}: has_function finds a unique name: {tail(out)}")
    t |> success(find(out, "HAS_NOPE false") >= 0, "{what}: has_function misses an unknown name: {tail(out)}")
    t |> success(find(out, "BUMP 8") >= 0, "{what}: invoke by name reaches the unique function: {tail(out)}")
    t |> success(find(out, "G_COUNTER 8") >= 0, "{what}: a global resolves by name after the bump: {tail(out)}")
    t |> success(find(out, "G_NOPE true") >= 0, "{what}: an unknown global name answers null: {tail(out)}")
}

[test(description = "has_function, invoke by name and a global by name answer the same in a standalone exe as interpreted", timeout = 1200)]
def test_exe_name_lookup(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_name_lookup")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("the fixture answers the same by-name lookups interpreted and as a standalone exe") @(t : T?) {
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", NAME_LOOKUP_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        expect_name_lookup_lines(t, hout, "interpreted")
        let out = build_and_run(t, dir, "lookup", NAME_LOOKUP_ROOT, [], [])
        expect_name_lookup_lines(t, out, "exe")
    }
    rmdir_rec_result(dir)
}

// A standalone exe carries the host's require-resolver rows (register_native_path) only when it
// links the whole compiler library - the resolver they feed lives there. A runtime-only exe has
// no compiler, so it registers none; a --jit-register-all-modules exe (the jit.exe shape,
// which compiles at run time) still carries every row.

let private NATIVE_PATHS_ROOT = "modules/dasLLVM/tests/_exe_native_paths_root.das"

def private native_path_rows(out : string) : int {
    let rows = text_between(out, "NATIVE_PATHS ", "\n")
    return empty(rows) ? -1 : to_int(rows)
}

[test(description = "a runtime-only exe registers no require-resolver rows, and a --jit-register-all-modules exe registers the host's rows exactly once each", timeout = 1200)]
def test_exe_native_paths(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_native_paths")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("a runtime-only exe registers no require-resolver rows") @(t : T?) {
        let out = build_and_run(t, dir, "plain", NATIVE_PATHS_ROOT, [], [])
        t |> equal(0, native_path_rows(out), "no register_native_path row at startup: {tail(out)}")
    }
    t |> run("a whole-lib exe (--jit-register-all-modules) carries the host's rows, each once") @(t : T?) {
        let out = build_and_run(t, dir, "whole", NATIVE_PATHS_ROOT,
            ["--jit-register-all-modules"], [])
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", NATIVE_PATHS_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        t |> success(native_path_rows(hout) > 0, "the host scan registered rows: {tail(hout)}")
        t |> equal(native_path_rows(hout), native_path_rows(out), "the exe registers the host's row count - two emission sites would double it: {tail(out)}")
    }
    rmdir_rec_result(dir)
}

[test(description = "a register-all exe started beside an unrelated descriptor whose module is missing still runs, and runs again once the descriptor is gone", timeout = 1200)]
def register_all_executable_keeps_unrelated_missing_modules_optional(t : T?) {
    let made = create_temp_directory_result("llvm_optional_module")
    if (!(made is value)) { t |> failure("could not create temporary SDK"); return }
    let root = made as value
    {
        let source = path_join(get_das_root(), "modules/dasLLVM/tests/_exe_optional_module_root.das")
        let output = path_join(root, "driver")
        var log : string
        let compiled = run_and_capture([get_executable_path(), "-no-module-cache", "-jit",
            "-jit-no-cache", "-exe", "-output", "{output}.exe", source, "--",
            "--jit-register-all-modules"], log, 180.0)
        t |> equal(compiled, 0, log)
        if (compiled != 0) return
        t |> success(copy_dir_rec(path_join(get_das_root(), "daslib"), path_join(root, "daslib")))
        let optional = path_join(root, "modules/OptionalAbsent")
        t |> success(mkdir_rec(optional))
        let copied = copy_file_result(path_join(get_das_root(), "modules/dasLLVM/tests/_exe_optional_descriptor.das"), path_join(optional, ".das_module"), false)
        t |> success(copied is value && copied as value)
        // The temporary executable still links the producing SDK's runtime DLLs.
        let path_separator = get_platform_name() == "windows" ? ";" : ":"
        let runtime_env <- ["PATH={dir_name(get_executable_path())}{path_separator}{env_value_of("PATH")}"]
        let first = run_and_capture(["{output}.exe"], root, runtime_env, log, 30.0)
        t |> equal(first, 0, "an unrelated Quiet descriptor must not abort a register-all tool: {log}")
        t |> success(find(log, "VALID") >= 0)
        rmdir_rec(optional)
        let control = run_and_capture(["{output}.exe"], root, runtime_env, log, 30.0)
        t |> equal(control, 0, log)
        t |> success(find(log, "VALID") >= 0)
    } finally { rmdir_rec_result(root) }
}

// A standalone exe whose main panics while a job is parked on a
// channel exits with the panic code -2: jit_run_main_guarded asks the
// que to quiesce and exits without the teardown that would join the
// parked worker forever. The fixture is the interpreter test's, under
// tests/jobque, built here as an exe.

[test(description = "a standalone exe whose main panics exits with the panic code -2, with a job parked on a channel (no teardown) and with nothing running (regular teardown) alike", timeout = 1200)]
def test_exe_panic_with_parked_job_exits(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_panic_teardown")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let panicCode = get_running_platform_name() == "windows" ? -2 : 254
    let root = "tests/jobque/_fixture_panic_parked_job.das"
    let exe = path_join(dir, "panic_teardown.exe")
    var bout = ""
    let brc = run_and_capture([das_exe(), "-jit", "-exe", "-output", exe, root], bout, 300.0)
    t |> equal(0, brc, "the -exe build succeeds: {tail(bout)}")
    if (brc == 0 && stat(exe).is_valid) {
        t |> run("a parked job: the exe prints the panic and exits -2 within the bound") @(t : T?) {
            var out = ""
            let rc = run_standalone(exe, "", out, 60.0)
            t |> equal(panicCode, rc, "the exe exits with the panic code: {tail(out)}")
            t |> success(find(out, "EXCEPTION: boom") >= 0, "the panic is printed: {tail(out)}")
            t |> success(find(out, "exiting without teardown") >= 0,
                         "and the host says why it skipped teardown: {tail(out)}")
        }
        t |> run("nothing running: the exe tears down and still exits -2") @(t : T?) {
            var out = ""
            let rc = run_standalone(exe, "-- clean", out, 60.0)
            t |> equal(panicCode, rc, "the exe exits with the panic code: {tail(out)}")
            t |> success(find(out, "EXCEPTION: boom") >= 0, "the panic is printed: {tail(out)}")
            t |> success(find(out, "exiting without teardown") < 0,
                         "the regular teardown ran: {tail(out)}")
        }
    }
    rmdir_rec_result(dir)
}

// A shared module's global initializer that takes a function's address (`@@ fn`) fills the
// same Func in a standalone exe as it does interpreted: the exe's startup walk over global
// initializers covers a promoted das module, so the address global the emitter left null is
// stored before the init script runs.

let private SHARED_ADDR_ROOT = "modules/dasLLVM/tests/_exe_shared_addr_root.das"

def private expect_shared_addr_lines(t : T?; out : string; what : string) {
    t |> success(find(out, "SHARED_ADDR_TABLE 11") >= 0, "{what}: the catalog's addresses dispatch through the table: {tail(out)}")
    t |> success(find(out, "SHARED_ADDR_DIRECT 21") >= 0, "{what}: the bare function-pointer global invokes: {tail(out)}")
}

[test(description = "function addresses a shared module's global initializers take dispatch the same in a standalone exe as interpreted", timeout = 1200)]
def test_exe_shared_module_function_address(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_shared_addr")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("a shared module's global function addresses answer the same interpreted and as a standalone exe") @(t : T?) {
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", SHARED_ADDR_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        expect_shared_addr_lines(t, hout, "interpreted")
        let out = build_and_run(t, dir, "shared_addr", SHARED_ADDR_ROOT, [], [])
        expect_shared_addr_lines(t, out, "exe")
    }
    rmdir_rec_result(dir)
}

let private WIDE_VECTORS_ROOT = "modules/dasLLVM/tests/_exe_wide_vectors_root.das"

[test(description = "a standalone exe that computes with wide vectors - arithmetic, constructors, lanes, halves, a struct field, an array, a global, a block, a function pointer and a lambda - prints what the interpreter prints, and refuses a by-name call of a function with a wide result, which the interpreter runs", timeout = 1200)]
def test_exe_wide_vectors(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_wide_vectors")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    var hout = ""
    let hrc = run_and_capture([das_exe(), "-no-module-cache", WIDE_VECTORS_ROOT], hout, 300.0)
    t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
    t |> success(find(hout, "lambda 13,16,19,22,25,28,31,34") >= 0,
                 "the interpreted run computes its last value: {tail(hout)}")
    t |> success(find(hout, "by-name call refused false") >= 0,
                 "the interpreter runs the by-name call: {tail(hout)}")
    let out = build_and_run(t, dir, "wide_vectors", WIDE_VECTORS_ROOT, [], [])
    t |> success(find(out, "by-name call refused true") >= 0,
                 "the exe keeps no type info and refuses the by-name call: {tail(out)}")
    t |> equal(replace(hout, "call refused false", "call refused true"), out,
               "the exe prints the interpreter's text but for the by-name line")
    rmdir_rec_result(dir)
}

let private STRICT_CALLS_ROOT = "modules/dasLLVM/tests/_exe_strict_calls_root.das"

[test(description = "a standalone exe of a strict_math root beside a module without the option prints what the interpreter prints, built as one unit, split by module and, off Windows, linked with the runtime (--jit-static): sincos in a function and inv_length_sq in a global's initializer take their strict bodies in the strict module and the runtime's own in the other, and a NaN argument gives a NaN in each of them", timeout = 1200)]
def test_exe_strict_calls(t : T?) {
    if (HOST_FAST_MATH) {
        t |> skip("a fast-math runtime promises no bits")
        return
    }
    with_temp_dir(t, "llvm_exe_strict_calls_") $(dir) {
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", STRICT_CALLS_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        t |> success(find(hout, "strict sine 0x3f41bdd0 inverse 0x32362228") >= 0,
                     "the interpreted run takes the strict bodies: {tail(hout)}")
        t |> success(find(hout, "strict nan sine true cosine true inverse true") >= 0,
                     "a NaN goes in and a NaN comes out: {tail(hout)}")
        let one = build_and_run(t, dir, "one", STRICT_CALLS_ROOT, [], [])
        t |> equal(hout, one, "the one-unit exe prints the interpreter's text")
        let split = build_and_run(t, dir, "split", STRICT_CALLS_ROOT,
            ["--jit-split-modules=-1", "--jit-obj-cache=0"],
            ["split codegen (--jit-split-modules)"])
        t |> equal(hout, split, "the split exe prints the interpreter's text")
        if (get_platform_name() != "windows") {
            let linked = build_and_run(t, dir, "static", STRICT_CALLS_ROOT, ["--jit-static"], [])
            t |> equal(hout, linked, "the exe that links the runtime prints the interpreter's text")
        }
    }
}

let private STRICT_UNDER_FAST_MATH_ROOT = "modules/dasLLVM/tests/_strict_under_fast_math_root.das"

[test(description = "a standalone exe of a fast-math program calls the runtime for the floats of its strict module, in a function and in a global's initializer: it prints the four a function computes, and log2 of -1 in an initializer is the 0 of the strict body", timeout = 1200)]
def test_exe_strict_floats_under_fast_math(t : T?) {
    with_temp_dir(t, "llvm_exe_strict_fast_math_") $(dir) {
        let out = build_and_run(t, dir, "one", STRICT_UNDER_FAST_MATH_ROOT, [], [])
        t |> success(find(out, "LOG2 0\n") >= 0, "log2 of -1 in an initializer: {tail(out)}")
        t |> success(find(out, "REST ") >= 0, "the four a function computes: {tail(out)}")
    }
}

// A standalone exe built split (`--jit-split-modules`: one partition a das module, the entry in a
// partition of its own) and split-plus-LTO (`--jit-lto`: bitcode partitions, the link inlines across
// them) runs the fixture the way the one-unit exe does, and leaves no partition object beside itself.
// Off Windows the flags build also links the runtime archives in
// (`--jit-static`), which the link announces as an executable rather
// than a library.

let private SPLIT_LTO_ROOT = "modules/dasLLVM/tests/_exe_split_lto_root.das"

//! an empty `out` is a build or run that already failed above; its lines are not checked again
def private expect_split_lines(t : T?; out : string; tag : string) {
    if (empty(out)) return
    t |> success(find(out, "WORDS 3") >= 0, "{tag}: the strings_boost partition serves the split: {tail(out)}")
    t |> success(find(out, "MIX 4901") >= 0, "{tag}: the fixture's own partition folds the word lengths: {tail(out)}")
    t |> success(find(out, "SQRT 12") >= 0, "{tag}: the math partition answers: {tail(out)}")
    t |> success(find(out, "ADDR 42") >= 0, "{tag}: a function address taken in a body resolves through its partition's slot: {tail(out)}")
    t |> success(find(out, "TABLE 8") >= 0, "{tag}: the entry's global table literal reaches the accessor slot a partition collected first: {tail(out)}")
    t |> success(find(out, "VEC 211") >= 0, "{tag}: vector-constant literals at, past and below the constant-data floor read back whole: {tail(out)}")
}

//! a split build leaves its exe and the linker's map alone: the partition objects, bitcode and response file go with the link, and an exe that exports nothing gets no import library or export file
def private expect_no_partition_files(t : T?; dir : string; tag : string) {
    let link_only = [".o", ".bc", ".rsp", ".lib", ".exp"]
    var left : array<string>
    fio::dir(dir) $(name) {
        if (name |> starts_with("{tag}.")) {
            for (suffix in link_only) {
                if (name |> ends_with(suffix)) {
                    left |> push(name)
                }
            }
        }
    }
    t |> equal(0, length(left), "the split build ({tag}) removed its partition files and exported nothing: {join(left, ", ")}")
}

[test(description = "a split -exe (one partition per das module) runs the fixture like the one-unit exe and leaves no partition files beside it; two partitions that each call rcp_est link, and a global's initializer shares the slot of a handled clone with a body", timeout = 1200)]
def test_exe_split(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_split")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("a split -exe (one partition a das module, the entry in its own) runs the fixture like the one-unit exe") @(t : T?) {
        let one = build_and_run(t, dir, "one", SPLIT_LTO_ROOT, [], [])
        expect_split_lines(t, one, "one unit")
        let split = build_and_run(t, dir, "split", SPLIT_LTO_ROOT,
            ["--jit-split-modules=-1", "--jit-obj-cache=0"],
            ["split codegen (--jit-split-modules)", "obj cache off - all"])
        expect_split_lines(t, split, "split")
        expect_no_partition_files(t, dir, "split")
    }
    t |> run("a body and a global's initializer clone one handled type") @(t : T?) {
        let out = build_and_run(t, dir, "handles",
            "modules/dasLLVM/tests/_exe_handle_slots_root.das",
            ["--jit-split-modules=-1", "--jit-obj-cache=0"],
            ["split codegen (--jit-split-modules)"])
        t |> success(out |> contains("CLONED 12"), tail(out))
    }
    t |> run("two partitions that each call rcp_est link and answer") @(t : T?) {
        let out = build_and_run(t, dir, "lanes",
            "modules/dasLLVM/tests/_exe_lane_functions_root.das",
            ["--jit-split-modules=-1", "--jit-obj-cache=0"],
            ["split codegen (--jit-split-modules)"])
        t |> success(find(out, "RCP 100 100") >= 0, "both answer a third: {tail(out)}")
    }
    rmdir_rec_result(dir)
}

//! builds the fixture to `<dir>/<tag>.exe` with the module cache
//! under `dir`: how many modules the build read from it, -1 when the
//! build failed or reports no cache reads
def private build_and_count_cached_modules(t : T?; dir, tag : string) : int {
    let no_jit_args : array<string>
    let log = build_exe(t, dir, tag, SPLIT_LTO_ROOT, "",
        ["DAS_MODULE_CACHE_DIR={dir}/module_cache"], ["-log-compile-time"], no_jit_args)
    let count = text_between(text_between(log, "\tcache read ", " modules"), "(", " ")
    t |> success(!empty(count), "{tag}: the build reports its cache reads: {tail(log)}")
    return empty(count) ? -1 : to_int(count)
}

[test(description = "an -exe build writes the default module cache, and building it again to another -output reads its modules from there and gives an exe that runs the same", timeout = 1200)]
def test_exe_module_cache(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_module_cache")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let cold = build_and_count_cached_modules(t, dir, "cold")
    t |> equal(cold, 0, "a cold build reads nothing")
    let warm = build_and_count_cached_modules(t, dir, "warm")
    t |> success(warm > 1, "the next build reads its modules from the cache: {warm}")
    for (tag in ["cold", "warm"]) {
        expect_split_lines(t, run_exe(t, dir, tag), tag)
    }
    rmdir_rec_result(dir)
}

struct private CachedRun {
    cached : int = -1
    partitions : int = -1
    out : string
}

//! builds `<dir>/root.das` split, from `dir` so its cache folder
//! lands there, and runs the exe; both counts are -1 when the build
//! fails or announces no object cache
def private build_and_run_cached(t : T?; dir, tag : string) : CachedRun {
    let log = build_exe(t, dir, tag, path_join(dir, "root.das"), dir,
        ["DAS_JIT_MANIFEST={dir}/used_{tag}"], ["-no-module-cache"], ["--jit-split-modules=-1"])
    let counts <- split(text_between(log, "obj cache - ", " partitions cached"), "/")
    t |> equal(length(counts), 2, "{tag}: the build announces its object cache: {tail(log)}")
    return CachedRun() if (length(counts) != 2)
    let out = run_exe(t, dir, tag)
    expect_no_partition_files(t, dir, tag)
    return CachedRun(cached = to_int(counts[0]), partitions = to_int(counts[1]), out = out)
}

//! the files under the program's cache folder in `dir` whose name
//! ends in `suffix`
def private cached_files(dir, suffix : string) : array<string> {
    var found : array<string>
    let cache = path_join(dir, ".cache/daslang")
    fio::dir(cache) $(folder) {
        if (folder |> starts_with("_anon_")) {
            fio::dir(path_join(cache, folder)) $(name) {
                if (name |> ends_with(suffix)) {
                    found |> push(path_join(path_join(cache, folder), name))
                }
            }
        }
    }
    return <- found
}

//! the names the build `tag` left in its DAS_JIT_MANIFEST folder
def private recorded_names(dir, tag : string) : string {
    var names : array<string>
    fio::dir(path_join(dir, "used_{tag}")) $(name) {
        if (name != "." && name != "..") {
            names |> push(name)
        }
    }
    return join(names, " ")
}

[test(description = "a split -exe whose cached object lost its slot list emits that object again; one whose -output cannot be replaced fails to link and keeps its objects; one whose cached object is broken fails to link, drops its objects and builds the next time", timeout = 1200)]
def test_exe_split_damaged_obj_cache(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_damaged_cache")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let root = path_join(dir, "root.das")
    t |> success(fwrite(root, fread(SPLIT_LTO_ROOT)), "the fixture is staged")
    let cold = build_and_run_cached(t, dir, "cold")
    let lists <- cached_files(dir, ".slots")
    let objects <- cached_files(dir, ".o")
    t |> equal(length(lists), cold.partitions, "every cached object has its slot list")
    t |> equal(length(objects), cold.partitions, "every partition's object is cached")
    if (!empty(lists) && !empty(objects)) {
        remove(lists[0])
        let relisted = build_and_run_cached(t, dir, "relisted")
        t |> equal(relisted.cached, cold.partitions - 1,
            "the object with no slot list is emitted again")
        expect_split_lines(t, relisted.out, "relisted")
        let no_env : array<string>
        t |> success(mkdir_rec(path_join(dir, "taken.exe")), "a folder sits at the -output")
        let taken = spawn_exe_build(dir, "taken", root, dir, no_env,
            ["-no-module-cache"], ["--jit-split-modules=-1"])
        t |> success(taken.rc != 0,
            "an -output that cannot be replaced fails the build: {tail(taken.log)}")
        t |> equal(length(cached_files(dir, ".o")), cold.partitions,
            "that failed link keeps every cached object")
        t |> success(fwrite(objects[0], "not an object"), "an object is broken")
        let broken = spawn_exe_build(dir, "broken", root, dir, no_env,
            ["-no-module-cache"], ["--jit-split-modules=-1"])
        t |> success(broken.rc != 0, "a broken object fails the build: {tail(broken.log)}")
        t |> equal(length(cached_files(dir, ".slots")), 0, "the failed link leaves no slot list")
        let healed = build_and_run_cached(t, dir, "healed")
        t |> equal(healed.cached, 0, "the failed link dropped every object")
        expect_split_lines(t, healed.out, "healed")
    }
    rmdir_rec_result(dir)
}

[test(description = "a split -exe built with --jit-static takes no object a build that links the runtime cached", timeout = 1200)]
def test_exe_split_static_obj_cache(t : T?) {
    if (get_platform_name() == "windows") {
        t |> skip("--jit-static is refused on Windows")
        return
    }
    let dir_r = create_temp_directory_result("llvm_exe_static_cache")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let root = path_join(dir, "root.das")
    t |> success(fwrite(root, fread(SPLIT_LTO_ROOT)), "the fixture is staged")
    build_and_run_cached(t, dir, "shared")
    let no_env : array<string>
    let log = build_exe(t, dir, "static", root, dir, no_env,
        ["-no-module-cache"], ["--jit-split-modules=-1", "--jit-static"])
    t |> success(find(log, "obj cache - 0/") >= 0,
        "the static build takes nothing from the cache: {tail(log)}")
    expect_split_lines(t, run_exe(t, dir, "static"), "static")
    rmdir_rec_result(dir)
}

[test(description = "a split -exe built again takes every partition from the object cache and its accessor slots are still filled at startup; after an edit of the last module only that module is emitted again, and a cache sweep keeps the objects of the build its manifest names", timeout = 1200)]
def test_exe_split_obj_cache(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_obj_cache")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let root = path_join(dir, "root.das")
    let source = fread(SPLIT_LTO_ROOT)
    t |> success(fwrite(root, source), "the fixture is staged")
    let cold = build_and_run_cached(t, dir, "cold")
    t |> success(cold.partitions > 1, "the fixture spans several partitions: {cold.partitions}")
    t |> equal(cold.cached, 0, "a cold build emits every partition")
    expect_split_lines(t, cold.out, "cold")
    let again = build_and_run_cached(t, dir, "again")
    t |> equal(again.cached, cold.partitions,
        "an unchanged program takes every partition from the cache")
    expect_split_lines(t, again.out, "again")
    t |> success(fwrite(root, replace(source, "acc * 31", "acc * 7")),
        "the fixture's own module is edited")
    let edited = build_and_run_cached(t, dir, "edited")
    t |> equal(edited.cached, cold.partitions - 1,
        "an edit of the last module emits that module alone")
    t |> success(find(edited.out, "MIX 269") >= 0, "the edited body runs: {tail(edited.out)}")
    t |> equal(recorded_names(dir, "again"), recorded_names(dir, "cold"),
        "one program is recorded under one key")
    t |> success(recorded_names(dir, "edited") != recorded_names(dir, "cold"),
        "the edited program is recorded under its own key")
    let swept = jit_sweep(path_join(dir, ".cache/daslang"), path_join(dir, "used_edited"), false)
    t |> success(swept.files_removed > 0,
        "the sweep deletes the object the edit replaced: {jit_sweep_summary(swept, false)}")
    let after = build_and_run_cached(t, dir, "after_sweep")
    t |> equal(after.cached, cold.partitions,
        "the sweep keeps every object of the build its manifest names")
    t |> equal(after.out, edited.out,
        "the exe linked after the sweep prints what the edited build's exe printed")
    rmdir_rec_result(dir)
}

let private PARTITION_LOCAL_ROOT = "modules/dasLLVM/tests/_exe_partition_local_root.das"
[test(description = "a split -exe drops the standalone copy of an always-inline function only its own module calls and keeps the ones a call from another module, an address, a name, a global's initializer or an init reaches; a new call from another module brings the dropped one back past the object cache", timeout = 1200)]
def test_exe_split_partition_local(t : T?) {
    with_temp_dir(t, "llvm_exe_partition_local") $(dir) {
        let root = path_join(dir, "root.das")
        let source = fread(PARTITION_LOCAL_ROOT)
        t |> success(fwrite(root, source), "the fixture is staged")
        t |> success(copy_fixture(dir_name(PARTITION_LOCAL_ROOT), dir,
            "_exe_partition_local_lib.das"), "its library is staged")
        let no_env : array<string>
        let dump = build_exe(t, dir, "dumped", root, dir, no_env,
            ["-no-module-cache", "-jit-no-cache"], ["--jit-split-modules=-1", "--jit-dump"])
        t |> equal(run_exe(t, dir, "dumped"), PARTITION_LOCAL_LINES,
            "every way to reach a helper answers")
        t |> success(empty(function_ir(dump, "lib_inner Ci implementation")),
            "no standalone copy of lib_inner is emitted")
        t |> success(!empty(attr_group_of(split(dump, "\n"), "lib_called Ci implementation")),
            "the copy another module calls is defined: {tail(dump)}")
        let cold = build_and_run_cached(t, dir, "cold")
        t |> equal(cold.out, PARTITION_LOCAL_LINES, "the cached build answers the same")
        t |> success(fwrite(root, replace(source, "lib_outer(n)", "lib_outer(n) + lib_inner(n)")),
            "the root calls the dropped helper itself")
        let called = build_and_run_cached(t, dir, "called")
        t |> success(find(called.out, "OUTER 24\n") >= 0,
            "the new call answers: {tail(called.out)}")
    }
}

[test(description = "a split -exe build under -jit-no-cache, under DAS_TUNE_MODE=fat, or where the cache folder cannot be written says why it takes no object from the cache, and its exe runs", timeout = 1200)]
def test_exe_split_without_obj_cache(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_no_obj_cache")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let root = path_join(dir, "root.das")
    t |> success(fwrite(root, fread(SPLIT_LTO_ROOT)), "the fixture is staged")
    t |> success(fwrite(path_join(dir, ".cache"), "a file where the cache folder goes"),
        "the cache folder is blocked")
    for (tag, flags, env, reason in ["flag", "fat", "blocked"],
            [["-no-module-cache", "-jit-no-cache"], ["-no-module-cache"], ["-no-module-cache"]],
            ["DAS_TUNE_MODE=", "DAS_TUNE_MODE=fat", "DAS_TUNE_MODE="],
            ["-jit-no-cache - this split exe", "DAS_TUNE_MODE=fat - this split exe",
             "cannot write to .cache/daslang/"]) {
        let log = build_exe(t, dir, tag, root, dir, [env], flags,
            ["--jit-split-modules=-1", "--jit-obj-cache=1"])
        t |> success(find(log, reason) >= 0, "{tag}: the build says why: {tail(log)}")
        t |> success(find(log, "obj cache off - all") >= 0,
            "{tag}: every partition is emitted: {tail(log)}")
        t |> success(find(log, "--jit-obj-cache applies under") < 0,
            "{tag}: the flag applies to a split exe: {tail(log)}")
        expect_split_lines(t, run_exe(t, dir, tag), tag)
        expect_no_partition_files(t, dir, tag)
    }
    rmdir_rec_result(dir)
}

[test(description = "--jit-obj-cache without the split announces that it is ignored, and the one-unit exe still runs", timeout = 1200)]
def test_exe_flags_outside_their_rail(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_flags")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let what = "--jit-obj-cache without the split is ignored, and the one-unit exe runs"
    t |> run(what) @(t : T?) {
        var jit_args <- ["--jit-obj-cache=1"]
        var says <- ["--jit-obj-cache applies under --jit-split-modules"]
        if (get_platform_name() != "windows") {
            jit_args |> push("--jit-static")
            says |> push("Executable {path_join(dir, "flags")}.exe linked - ok")
        }
        let out = build_and_run(t, dir, "flags", SPLIT_LTO_ROOT, jit_args, says)
        expect_split_lines(t, out, "flags outside their rail")
    }
    rmdir_rec_result(dir)
}

[test(description = "the LTO driver gate reads a clang driver's major version, 0 for a non-clang driver, and the bundled LLVM's major from the CMake pin")]
def test_lto_driver_gate_parsing(t : T?) {
    t |> run("the LTO driver gate reads a driver's major and the bundled LLVM's on every platform") @(t : T?) {
        t |> equal(18, driver_major("Ubuntu clang version 18.1.3 (1ubuntu1)\nTarget: x86_64-pc-linux-gnu\n"))
        t |> equal(22, driver_major("clang version 22.1.5\n"))
        t |> equal(0, driver_major("g++ (GCC) 13.2.0\n"))
        t |> success(bundled_llvm_major() >= 16, "the CMake pin names the bundled LLVM's major: {bundled_llvm_major()}")
    }
}

[test(description = "the LTO link's flags name the opt level and the inline threshold in the form this platform's native linker takes: lld-link's /mllvm on Windows, ld64's -mllvm and no -plugin-opt on macOS, lld's -plugin-opt elsewhere")]
def test_lto_linker_args(t : T?) {
    if (!empty(host_jit_triple())) {
        t |> skip("the host toolchain's triple is not LLVM's: the link is no native one")
        return
    }
    let args = lto_linker_args(2u)
    let platform = get_platform_name()
    if (platform == "windows") {
        t |> success(find(args, "/opt:lldlto=2 /mllvm:-inline-threshold=") >= 0,
            "lld-link's form: {args}")
    } elif (platform == "darwin") {
        t |> success(find(args, "-flto -O2 -Wl,-mllvm,-inline-threshold=") >= 0,
            "ld64's -mllvm: {args}")
        t |> success(find(args, "-plugin-opt") < 0, "ld64 takes no -plugin-opt: {args}")
    } else {
        t |> success(find(args, "-flto -O2 -Wl,-plugin-opt=-inline-threshold=") >= 0,
            "lld's -plugin-opt: {args}")
    }
}

[test(description = "an -exe with --jit-lto builds split and links with LTO, runs the fixture like the one-unit exe and leaves no partition files beside it", timeout = 1200)]
def test_exe_split_lto(t : T?) {
    let why_not = lto_driver_missing()
    if (!empty(why_not)) {
        t |> skip(why_not)
        return
    }
    let dir_r = create_temp_directory_result("llvm_exe_split_lto")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let what = "an -exe with --jit-lto links split with LTO and runs the fixture like one unit"
    t |> run(what) @(t : T?) {
        let out = build_and_run(t, dir, "lto", SPLIT_LTO_ROOT, ["--jit-lto"], ["the link runs LTO"])
        expect_split_lines(t, out, "split + LTO")
        expect_no_partition_files(t, dir, "lto")
    }
    rmdir_rec_result(dir)
}

// A standalone exe registers its functions with no argument types, so a job or thread lambda's
// capture block used to get a null type in its header and the first collect the thread ran
// walked it: the exe hands its context the capture type of every lambda body at init, and the
// thread's collect keeps the captured array.

let private THREAD_COLLECT_ROOT = "modules/dasLLVM/tests/_exe_thread_collect_root.das"

def private expect_thread_collect_lines(t : T?; out : string; what : string) {
    t |> success(find(out, "THREAD_COLLECT_SUM 2016") >= 0, "{what}: the captured array survives the thread's collect: {tail(out)}")
    t |> success(find(out, "JOB_COLLECT_SUM 992") >= 0, "{what}: the captured array survives the job's collect: {tail(out)}")
    t |> success(find(out, "THREAD_COLLECT_DONE") >= 0, "{what}: the thread is joined: {tail(out)}")
}

[test(description = "an array a thread or job lambda captures survives the collect that thread runs, in a standalone exe as interpreted", timeout = 1200)]
def test_exe_thread_lambda_collect(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_thread_collect")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("a thread lambda's capture survives the collect it runs, interpreted and as a standalone exe") @(t : T?) {
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", THREAD_COLLECT_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        expect_thread_collect_lines(t, hout, "interpreted")
        let out = build_and_run(t, dir, "thread_collect", THREAD_COLLECT_ROOT, [], [])
        expect_thread_collect_lines(t, out, "exe")
    }
    rmdir_rec_result(dir)
}

[test(description = "a thread loop collects between its steps and keeps its captures' ownership, interpreted and in a standalone exe", timeout = 1200)]
def thread_loop_collects_after_steps_and_preserves_capture_ownership(t : T?) {
    let root = get_das_root()
    let fixture = "{root}/tests/jobque/_fixture_thread_loop_collect.das"
    var output : string
    let interpreted = run_and_capture([get_host_binary(), "-no-module-cache", fixture], output, 60.0)
    t |> equal(interpreted, 0, output)
    t |> success(contains(output, "THREAD_LOOP_COLLECT_OK"), output)
    let temporary = create_temp_directory_result("thread_loop_collect")
    t |> success(temporary is value)
    if (!(temporary is value)) { return }
    let dir = temporary as value
    let built = run_and_capture([get_host_binary(), "-jit", "-exe", "-output", "{dir}/worker.exe",
        fixture], output, 180.0)
    t |> equal(built, 0, output)
    if (built == 0 && fexist("{dir}/worker.exe")) {
        let ran = run_standalone("{dir}/worker.exe", "", output, 60.0)
        t |> equal(ran, 0, output)
        t |> success(contains(output, "THREAD_LOOP_COLLECT_OK"), output)
    } else { t |> failure("standalone artifact missing") }
    let removed = rmdir_rec_result(dir)
    t |> success(removed is value && removed as value)
}

[test(description = "a thread loop that ends without channel release, or a nested one missing its release, fails by name interpreted and in a standalone exe", timeout = 1200)]
def thread_loop_requires_release_at_finish_and_keeps_nested_checks(t : T?) {
    let temporary = create_temp_directory_result("thread_loop_release")
    t |> success(temporary is value)
    if (!(temporary is value)) { return }
    let dir = temporary as value
    let fixture = "{get_das_root()}/tests/jobque/_fixture_thread_loop_release.das"
    var output : string
    let built = run_and_capture([get_host_binary(), "-jit", "-exe", "-output", "{dir}/worker.exe",
        fixture], output, 180.0)
    t |> equal(built, 0, output)
    for (mode in ["final", "nested"]) {
        let result = run_and_capture([get_host_binary(), "-no-module-cache", fixture, "--", mode], output, 20.0)
        t |> success(result != 0, output)
        t |> success(contains(output, mode == "final" ? "thread loop's final step" : "missing channel|>release"), output)
        if (built == 0 && fexist("{dir}/worker.exe")) {
            let native_result = run_standalone("{dir}/worker.exe", "-- {mode}", output, 20.0)
            t |> success(native_result != 0, output)
            t |> success(contains(output, mode == "final" ? "thread loop's final step" : "missing channel|>release"), output)
        } else { t |> failure("standalone artifact missing") }
    }
    let removed = rmdir_rec_result(dir)
    t |> success(removed is value && removed as value)
}

// `options threadlock_context` reaches a standalone exe: the exe's context is built with the
// mutex invoke_in_context needs, where only a [pinvoke] function or the policy used to buy it.

let private THREADLOCK_ROOT = "modules/dasLLVM/tests/_exe_threadlock_root.das"

def private expect_threadlock_lines(t : T?; out : string; what : string) {
    t |> success(find(out, "THREADLOCK_PING") >= 0, "{what}: invoke_in_context on the program's own context ran the function: {tail(out)}")
    t |> success(find(out, "THREADLOCK_DONE") >= 0, "{what}: the program ran to its end: {tail(out)}")
}

[test(description = "options threadlock_context gives a standalone exe's context the mutex invoke_in_context needs, as it does interpreted", timeout = 1200)]
def test_exe_threadlock_option(t : T?) {
    let dir_r = create_temp_directory_result("llvm_exe_threadlock")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    t |> run("options threadlock_context gives the context its mutex, interpreted and as a standalone exe") @(t : T?) {
        var hout = ""
        let hrc = run_and_capture([das_exe(), "-no-module-cache", THREADLOCK_ROOT], hout, 300.0)
        t |> equal(0, hrc, "the fixture runs interpreted on the host: {tail(hout)}")
        expect_threadlock_lines(t, hout, "interpreted")
        let out = build_and_run(t, dir, "threadlock", THREADLOCK_ROOT, [], [])
        expect_threadlock_lines(t, out, "exe")
    }
    rmdir_rec_result(dir)
}
