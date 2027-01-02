options gen2
//! no_aot: every test here drives the JIT or a JIT-built artifact
options no_aot

require daslib/ast
require daslib/fio
require strings
require dastest/testing_boost
require daslib/strings_boost
require daslib/clargs
require jit
require _jit_children

let SHARED_FIXTURE = "{get_das_root()}/tests-cpp/big/standalone_ctx/standalone_init_fixture.das"

def private lib_command(bin, source, stem, flags, jit_flags : string) : string {
    return ("\"{bin}\" -lib \"{source}\" -output \"{OUTPUT_DIR}/{stem}\" {flags}" +
        " -- {jit_flags} --jit-lib-bindings \"{OUTPUT_DIR}/_{stem}_c.das\"")
}

def private build_lib(bin, source, stem, flags, jit_flags : string;
                      var lines : array<string>) : int =>
                          spawn_in_root(lib_command(bin, source, stem, flags, jit_flags), lines)


//! the host is copied beside its generated bindings, because
//! `require` resolves relative to the requiring file - and because
//! writing either into tests/jit_tests would have the sweep reading
//! that directory while this test writes it, which Windows answers
//! with a sharing violation
def private run_host(bin, host : string; var lines : array<string>) : int {
    mkdir_rec(OUTPUT_DIR)
    var copy_error : string
    copy_file("{FIXTURE_DIR}/{host}", "{OUTPUT_DIR}/{host}", true, copy_error)
    if (!empty(copy_error)) {
        lines |> push("cannot stage {host}: {copy_error}")
        return -1
    }
    return spawn_in_root("\"{bin}\" \"{OUTPUT_DIR}/{host}\"", lines)
}


def private report(lines : array<string>; what : string) {
    for (ln in lines) {
        to_log(LOG_ERROR, "{what}: {ln}\n")
    }
}


def private lib_tier_ready(t : T?) : bool {
    if (!llvm_jit_enabled() || !das_is_dll_build()) {
        to_log(LOG_WARNING, "jit_lib: SKIPPED - -lib needs the LLVM backend and a shared runtime\n")
        t |> success(true, "-lib needs the LLVM backend and a shared runtime to link against")
        return false
    }
    return true
}


[test(description = "daslang -lib builds a shared library a daslang host loads and calls correctly, with a C header that calls the shutdown call optional", timeout = 1200)]
def test_jit_lib_shared(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var lines : array<string>
    let rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_probe.das", "jit_lib_probe", "", "", lines)
    report(lines, "build")
    t |> success(rc == 0, "daslang -lib exits clean")
    t |> success(fexist("{OUTPUT_DIR}/jit_lib_probe.h"),
                 "the C header is written beside the library")
    t |> success(fread("{OUTPUT_DIR}/jit_lib_probe.h") |> find("Optional, and final") >= 0,
                 "the C header of a shared library calls the shutdown call optional")
    t |> success(fexist(shared_artifact("{OUTPUT_DIR}/jit_lib_probe")),
                 "the shared library is written")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_probe_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0,
        "a struct, a renamed call, a lambda-using body and a table all answer through C")
    var lib = load_dynamic_library(shared_artifact("{OUTPUT_DIR}/jit_lib_probe"))
    t |> success(lib != null, "the shared library loads")
    if (lib != null) {
        t |> success(get_function_address(lib, "jit_lib_probe_tally") != null,
            "jit_lib_probe_tally is exported")
        t |> success(get_function_address(lib, "`jit`table_at`tInt` glob") == null,
            "the int-key table_at slot is not exported")
        t |> success(get_function_address(lib, "__das_clone_init_script") == null,
            "__das_clone_init_script is not exported")
        close_dynamic_library(lib)
    }
}


[test(description = "a static -lib-export-all build writes its archive and a C header that asks for the shutdown call, and a shared one exports a bare public function to its host", timeout = 1200)]
def test_jit_lib_static_and_export_all(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var static_lines : array<string>
    let static_rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_probe.das", "jit_lib_probe_s",
        "-lib-export-all", "--jit-static", static_lines)
    report(static_lines, "static build")
    t |> success(static_rc == 0, "a static export-all build exits clean")
    t |> success(fexist(static_artifact("{OUTPUT_DIR}/jit_lib_probe_s")), "the archive is written")
    let static_header = fread("{OUTPUT_DIR}/jit_lib_probe_s.h")
    let asks_shutdown = "Call it once if jit_lib_probe_s_create was called at all"
    t |> success(find(static_header, asks_shutdown) >= 0,
                 "the C header of an archive asks for the shutdown call")

    var lines : array<string>
    let rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_probe.das", "jit_lib_probe_all",
        "-lib-export-all", "", lines)
    report(lines, "build")
    t |> success(rc == 0, "a shared export-all build exits clean")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_export_all_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0,
                 "export-all reaches a bare public function, under the output name's prefix")
}


//! level 0: a higher level inlines the private FileInfo pair
def private dump_lib_ir(t : T?; fixture, stem, jit_flags : string) : array<string> {
    let path = "{OUTPUT_DIR}/{stem}.ll"
    return <- child_ir(t, lib_command(get_host_binary(), "{FIXTURE_DIR}/{fixture}", stem,
        "-no-module-cache",
        "--jit-compile-only --jit-opt-level=0 \"--jit-dump={path}\" {jit_flags}"), path)
}


//! only a `call void` counts: every callee here returns nothing
def private ir_calls(ir : array<string>; caller, callee : string) : bool {
    var inside = false
    for (ln in ir) {
        if (ln |> starts_with("define ")) {
            inside = find(ln, "@{caller}(") >= 0
        } elif (ln |> starts_with("\}")) {
            inside = false
        } elif (inside && find(ln, "call void @{callee}(") >= 0) {
            return true
        }
    }
    return false
}


[test(description = "a static library and a cross-target object construct and free FileInfo in create and shutdown_runtime, a shared library in its load hooks, which have priority 0, and each frees the text of a failed create in shutdown_runtime", timeout = 1200)]
def test_jit_lib_fileinfo_lifetime(tt : T?) {
    if (!llvm_jit_enabled()) {
        tt |> success(true, "-lib needs the LLVM backend")
        return
    }
    let kinds = [
        (stem = "fileinfo_shared", flags = "", runs_fileinfo = false),
        (stem = "fileinfo_static", flags = "--jit-static", runs_fileinfo = true),
        (stem = "fileinfo_cross", flags = "--jit-target=x86_64-unknown-linux-gnu",
            runs_fileinfo = true)
    ]
    for (kind in kinds) {
        var inscope ir <- dump_lib_ir(tt, "_jit_lib_probe.das", kind.stem, kind.flags)
        let shutdown = "{kind.stem}_shutdown_runtime"
        tt |> equal(ir_calls(ir, "__das_lib_runtime_init", "__das_fileinfo_constructor"),
            kind.runs_fileinfo,
            "{kind.stem}: create constructs FileInfo")
        tt |> equal(ir_calls(ir, shutdown, "jit_lib_free_fileinfo"), kind.runs_fileinfo,
            "{kind.stem}: shutdown_runtime frees FileInfo")
        let hands_destructor = count_with(ir, "call void @jit_lib_free_fileinfo(",
            "@__das_fileinfo_destructor")
        tt |> equal(hands_destructor, kind.runs_fileinfo ? 1 : 0,
            "{kind.stem}: the free takes the FileInfo destructor")
        tt |> success(ir_calls(ir, shutdown, "jit_lib_free_error"),
            "{kind.stem}: shutdown_runtime frees the text of a failed create")
        let load_hooks = count_with(ir, "@llvm.global_ctors =", "@__das_fileinfo_constructor,")
        tt |> equal(load_hooks, kind.runs_fileinfo ? 0 : 1,
            "{kind.stem}: a load hook constructs FileInfo")
        let unload_hooks = count_with(ir, "@llvm.global_dtors =", "@__das_fileinfo_destructor,")
        tt |> equal(unload_hooks, kind.runs_fileinfo ? 0 : 1,
            "{kind.stem}: an unload hook frees FileInfo")
        let load_at_zero = count_with(ir, "@llvm.global_ctors =",
            "i32 0, ptr @__das_fileinfo_constructor,")
        let unload_at_zero = count_with(ir, "@llvm.global_dtors =",
            "i32 0, ptr @__das_fileinfo_destructor,")
        tt |> equal(load_at_zero + unload_at_zero, load_hooks + unload_hooks,
            "{kind.stem}: every FileInfo hook has priority 0")
    }
}


[test(description = "in a library named fileinfo the exported constructor and destructor are not the FileInfo pair", timeout = 1200)]
def test_jit_lib_exports_fileinfo_names(tt : T?) {
    if (!llvm_jit_enabled()) {
        tt |> success(true, "-lib needs the LLVM backend")
        return
    }
    for (kind in [(name = "shared", flags = ""), (name = "static", flags = "--jit-static")]) {
        var inscope ir <- dump_lib_ir(tt, "_jit_lib_fileinfo_names.das", "fileinfo", kind.flags)
        tt |> success(!ir_calls(ir, "fileinfo_constructor", "jit_initialize_fileinfo")
            && count_with(ir, "@llvm.global_ctors =", "@fileinfo_constructor,") == 0,
            "{kind.name}: the exported constructor is no load hook")
        tt |> success(!ir_calls(ir, "fileinfo_destructor", "jit_free_fileinfo"),
            "{kind.name}: the exported destructor frees no FileInfo")
        tt |> success(ir_calls(ir, "__das_fileinfo_constructor", "jit_initialize_fileinfo"),
            "{kind.name}: the internal constructor sets up FileInfo")
        tt |> success(ir_calls(ir, "__das_fileinfo_destructor", "jit_free_fileinfo"),
            "{kind.name}: the internal destructor frees FileInfo")
    }
}


[test(description = "a structure whose alignment exceeds the argument frame's crosses the library boundary intact", timeout = 1200)]
def test_jit_lib_result_slot_is_aligned(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var lines : array<string>
    let rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_align.das", "jit_lib_align", "", "", lines)
    report(lines, "build")
    t |> success(rc == 0, "the alignment fixture builds")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_align_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0,
                 "a structure whose alignment exceeds the argument frame's crosses intact")
}


[test(description = "a library's export_c comments reach both the C header and the generated daslang bindings, and a daslang host calls it", timeout = 1200)]
def test_jit_lib_binds_into_a_daslang_host(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var lines : array<string>
    let rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_bind.das", "bindlib", "", "", lines)
    report(lines, "build")
    t |> success(rc == 0, "the bind library builds")
    t |> success(fexist("{OUTPUT_DIR}/_bindlib_c.das"), "the daslang bindings are written")
    let comment = "// Doubles n.\n// Raises on a negative n.\n"
    t |> success(fread("{OUTPUT_DIR}/bindlib.h") |> find(comment) >= 0,
                 "the C header carries the export_c comment")
    t |> success(fread("{OUTPUT_DIR}/_bindlib_c.das") |> find(comment) >= 0,
                 "the daslang bindings carry the export_c comment")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_bind_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0,
                 "a global, a struct, a string and a panic all behave through the bindings")
}


[test(description = "the AOT standalone fixture also builds as a JIT library and answers the same values", timeout = 1200)]
def test_jit_lib_runs_the_standalone_fixture(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var lines : array<string>
    let rc = build_lib(bin, SHARED_FIXTURE, "standalone_init_fixture", "",
                       "--jit-lib-export-marked", lines)
    report(lines, "build")
    t |> success(rc == 0, "the AOT standalone fixture also builds as a JIT library")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_shared_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0, "both tiers answer the same values from the same source")
}


[test(description = "a library reaching its own modules works inside a host runtime that already holds modules", timeout = 1200)]
def test_jit_lib_is_a_guest_of_a_populated_runtime(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var lines : array<string>
    let rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_guest.das", "jit_lib_guest", "", "", lines)
    report(lines, "build")
    t |> success(rc == 0, "the guest library builds")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_guest_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0, "a library reaching its own modules survives a populated runtime")
}


[test(description = "two JIT libraries with different module sets coexist in one host", timeout = 1200)]
def test_jit_lib_carries_two_module_sets(t : T?) {
    if (!lib_tier_ready(t)) {
        return
    }
    let bin = get_host_binary()
    var fio_lines : array<string>
    let fio_rc = build_lib(bin, "{get_das_root()}/tests-cpp/big/standalone_ctx/standalone_modules_fixture.das",
        "standalone_modules_fixture", "", "--jit-lib-export-marked", fio_lines)
    report(fio_lines, "fio library")
    t |> success(fio_rc == 0, "the AOT modules fixture also builds as a JIT library")
    var guest_lines : array<string>
    let guest_rc = build_lib(bin, "{FIXTURE_DIR}/_jit_lib_guest.das", "jit_lib_guest", "", "",
                             guest_lines)
    report(guest_lines, "ast library")
    t |> success(guest_rc == 0, "the ast library builds")
    var host_lines : array<string>
    let host_rc = run_host(bin, "_jit_lib_two_module_sets_host.das", host_lines)
    report(host_lines, "host")
    t |> success(host_rc == 0, "two libraries with different module sets answer in one process")
}
