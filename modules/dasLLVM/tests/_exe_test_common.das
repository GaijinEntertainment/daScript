options gen2
module _exe_test_common shared public

require dastest/testing_boost public
require daslib/fio
require daslib/strings_boost
require strings
require math
require _spawn_common

// the exe tests' shared helpers: the daslang under test, a log tail, a shell capture, and the
// build-then-run of a fixture root as a standalone exe

def das_exe() : string {
    let argv <- get_command_line_arguments()
    return find(to_generic_path(argv[0]), "/") < 0 ? argv[0] : get_full_file_name(normalize(argv[0]))
}

def with_temp_dir(t : T?; tag : string; blk : block<(dir : string) : void>) {
    let dir_r = create_temp_directory_result(tag)
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    invoke(blk, dir)
    rmdir_rec_result(dir)
}

//! what `_exe_partition_local_root.das` prints, a line for each way
//! of reaching an always-inline function of its library
let PARTITION_LOCAL_LINES = ("OUTER 17\nCALLED 12\nPOINTER 17\nGLOBAL 48\nNAME 31\n"
    + "STARTED 6\n")

def tail(s : string) : string => slice(s, max(0, length(s) - 400))

//! what `text` holds between the first `open` and the `stop` after
//! it, or its end with no such `stop`; "" with no `open`
def text_between(text, open, stop : string) : string {
    let at = find(text, open)
    return "" if (at < 0)
    let rest = slice(text, at + length(open))
    let close = find(rest, stop)
    return close < 0 ? rest : slice(rest, 0, close)
}

//! the dumped IR of the function whose quoted name ends in
//! `name_end`; signature to closing brace
def function_ir(dump : string; name_end : string) : string {
    let start = find(dump, "{name_end}\"(")
    return "" if (start < 0)
    let body = slice(dump, start)
    let close = find(body, "\n}")
    return close < 0 ? body : slice(body, 0, close)
}

//! the `attributes #N = { ... }` line of the IR function whose
//! `define` line carries `needle`, "" when absent
def attr_group_of(lines : array<string>; needle : string) : string {
    for (i, ln in count(), lines) {
        continue if (!(ln |> starts_with("define")) || find(ln, needle) < 0)
        let hashAt = rfind(ln, " #")
        continue if (hashAt < 0)
        let rest = slice(ln, hashAt + 1)
        let sp = find(rest, " ")
        let group = sp < 0 ? rest : slice(rest, 0, sp)
        let key = "attributes {group} = "
        for (j in range(i + 1, length(lines))) {
            break if (lines[j] |> starts_with("; ModuleID"))
            if (lines[j] |> starts_with(key)) {
                return lines[j]
            }
        }
    }
    return ""
}

//! the signature line of a dumped function: everything before its
//! first newline
def signature_ir(fn_ir : string) : string {
    let nl = find(fn_ir, "\n")
    return nl < 0 ? fn_ir : slice(fn_ir, 0, nl)
}

//! the entry block of a dumped function: everything before its
//! first branch
def entry_block_ir(fn_ir : string) : string {
    let br = find(fn_ir, "\n  br ")
    return br < 0 ? fn_ir : slice(fn_ir, 0, br)
}

//! one labelled basic block of a dumped function, label line
//! through the blank line after it
def named_block_ir(fn_ir : string; block_name : string) : string {
    let start = find(fn_ir, "\n{block_name}:")
    return "" if (start < 0)
    let body = slice(fn_ir, start + 1)
    let close = find(body, "\n\n")
    return close < 0 ? body : slice(body, 0, close)
}

//! the implementation of the fixture function `name` taking
//! (float?, int?, int?), and its `while_body` block
def scale_loop_of(t : T?; out : string; name : string) : tuple<ir : string; body : string> {
    let ir = function_ir(out, "`{name} 1`Lt`f`Gt`? C1`Lt`i`Gt`? C1`Lt`i`Gt`? implementation")
    t |> success(!empty(ir), "the dump carries {name}: {tail(out)}")
    let body = named_block_ir(ir, "while_body")
    t |> success(!empty(body), "{name} keeps a while_body block:\n{ir}")
    return (ir = ir, body = body)
}

//! the output of `root` run under -jit with the `KEY=VALUE`
//! overrides of `env`, checked to exit non-zero: a fixture the JIT
//! must refuse to compile
def jit_compile_fails(t : T?; root : string; env : array<string>) : string {
    var out = ""
    var rc = 0
    with_child_log_info() {
        rc = run_and_capture([das_exe(), "-no-module-cache", "-jit", "-jit-no-cache", root],
            "", env, out, 300.0)
    }
    t |> success(rc != 0, "the compile fails: {tail(out)}")
    return out
}

def jit_compile_fails(t : T?; root : string) : string {
    let noenv : array<string>
    return jit_compile_fails(t, root, noenv)
}

def jit_dump(t : T?; root : string; extra : array<string>) : string =>
    jit_dump(t, root, extra, array<string>())

//! the output of `root` run under -jit with --jit-dump and `extra`
//! after the separator and `host_flags` ahead of the script, checked
//! to exit 0; -jit-no-cache, since a cache hit runs no codegen and
//! prints no dump
def jit_dump(t : T?; root : string; extra, host_flags : array<string>) : string {
    var args <- [das_exe(), "-no-module-cache", "-jit", "-jit-no-cache"]
    args |> push_from(host_flags, [root, "--", "--jit-dump"], extra)
    var out = ""
    var rc = 0
    with_child_log_info() {
        rc = run_and_capture(args, out, 300.0)
    }
    t |> equal(0, rc, "the fixture runs under -jit: {tail(out)}")
    return out
}

//! the flags of a compile for the x86-avx2 class: what the
//! optimizer keeps there is the same on every host
def x86_avx2_compile_only() : array<string> {
    return <- ["--jit-target=x86_64-unknown-linux-gnu", "--jit-target-arch=x86-avx2",
        "--jit-compile-only"]
}

def run_capture(cmd : string; var out : string&; timeout = 300.0) : int {
    return unsafe(popen_timeout(cmd, timeout, $(f) {
        if (f != null) {
            out = fread(f)
        }
    }))
}

def run_standalone(exe, command_args : string; var out : string&; timeout = 300.0) : int {
    //! Run with the SDK runtime on PATH; command_args is a trusted, already-quoted shell tail.
    let bin_dir = dir_name(das_exe())
    var cmd = "PATH=\"{bin_dir}:$PATH\" \"{exe}\" {command_args} 2>&1"
    if (get_platform_name() == "windows") {
        cmd = "set \"PATH={bin_dir};%PATH%\"&& \"{exe}\" {command_args} 2>&1"
    }
    return run_capture(cmd, out, timeout)
}

//! the major in a clang driver's `--version` line, 0 when the text carries none
def driver_major(version_text : string) : int =>
    to_int(text_between(version_text, "clang version ", "."))

//! the major of the LLVM this tree bundles, read from the module's CMake pin; 0 when the file is not where an in-repo run keeps it
def bundled_llvm_major() : int {
    var text = ""
    fopen("modules/dasLLVM/CMakeLists.txt", "rb") $(f) {
        if (f != null) {
            text = fread(f)
        }
    }
    return to_int(text_between(text, "DAS_LLVM_TARGET_VERSION \"", "."))
}

//! why the POSIX LTO link cannot run on this box, or "" when it can: the driver is the clang++ on PATH, and it reads
//! the bundled LLVM's bitcode only when its own LLVM is not older (Apple's clang numbers its LLVM its own way and never qualifies)
def lto_driver_missing() : string {
    // windows links LTO through the bundled lld-link
    let versioned = "clang++-{bundled_llvm_major()}"
    if (get_platform_name() == "windows" || executable_on_path(versioned)) return ""
    if (!executable_on_path("clang++")) return "no clang++ on PATH: the POSIX LTO link needs a clang driver"
    var version_text = ""
    run_capture("clang++ --version 2>&1", version_text)
    if (find(version_text, "Apple") >= 0) return "Apple clang on PATH: its LLVM numbering does not say whether it reads the bundled LLVM's bitcode"
    let major = driver_major(version_text)
    let bundled = bundled_llvm_major()
    if (major < bundled) return "clang++ {major} on PATH is older than the bundled LLVM {bundled}: it reads no bitcode of a newer LLVM"
    return ""
}

//! builds `root` as `<dir>/<tag>.exe` from the directory `cwd`
//! ("" inherits) with the `KEY=VALUE` overrides of `env`,
//! `host_flags` ahead of `-jit` and `jit_args` after the separator:
//! the build's exit code and log
def spawn_exe_build(dir, tag, root, cwd : string;
                    env, host_flags, jit_args : array<string>) : tuple<rc : int; log : string> {
    var argv <- [das_exe()]
    argv |> push_from(host_flags, ["-jit", "-exe", "-output", path_join(dir, "{tag}.exe"), root])
    if (!empty(jit_args)) {
        argv |> push("--")
        argv |> push_from(jit_args)
    }
    var log = ""
    var rc = 0
    with_child_log_info() {
        rc = run_and_capture(argv, cwd, env, log, 300.0)
    }
    return (rc = rc, log = log)
}

//! the log of a `spawn_exe_build`, "" once a failure was reported
def build_exe(t : T?; dir, tag, root, cwd : string;
              env, host_flags, jit_args : array<string>) : string {
    let built = spawn_exe_build(dir, tag, root, cwd, env, host_flags, jit_args)
    let linked = stat(path_join(dir, "{tag}.exe")).is_valid
    t |> equal(0, built.rc, "the -exe build ({tag}) succeeds: {tail(built.log)}")
    t |> success(linked, "the exe artifact exists at -output ({tag})")
    return built.rc == 0 && linked ? built.log : ""
}

//! the output of `<dir>/<tag>.exe`, "" once a failure was reported
def run_exe(t : T?; dir, tag : string) : string {
    var out = ""
    let rc = run_standalone(path_join(dir, "{tag}.exe"), "", out)
    t |> equal(0, rc, "the exe ({tag}) runs clean: {tail(out)}")
    return rc == 0 ? out : ""
}

//! builds `root` as `<dir>/<tag>.exe` with `jit_args` after the separator, checks the build output for
//! each line of `build_says` (the form the build announces, so a dropped flag cannot pass), and runs
//! the exe with the daslang's runtime beside it on PATH; the run's output, or "" once a build or run
//! failure was reported
def build_and_run(t : T?; dir : string; tag : string; root : string; jit_args : array<string>; build_says : array<string>) : string {
    let noenv : array<string>
    let log = build_exe(t, dir, tag, root, "", noenv, ["-no-module-cache"], jit_args)
    return "" if (empty(log))
    for (says in build_says) {
        t |> success(find(log, says) >= 0, "the build ({tag}) announces `{says}`: {tail(log)}")
    }
    return run_exe(t, dir, tag)
}
