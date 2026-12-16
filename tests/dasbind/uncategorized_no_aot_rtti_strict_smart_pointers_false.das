options gen2
options no_aot // [extern] calls have no AOT form
options rtti = true
options strict_smart_pointers = false

require dastest/testing_boost public
require dasbind
require daslib/ast
require daslib/rtti
require daslib/fio
require daslib/clargs
require strings
require jit
require _extern_library_module

//! every probe sums its arguments under distinct multipliers, so one argument landing in the
//! wrong register or stack slot changes the total; the library is tests/dasbind/probe

//! declares this file's probe_stack14 again, so compiling it re-applies the extern in the process
let REAPPLY_FIXTURE = "{get_das_root()}/tests/dasbind/_reapply_fixture.das"

//! each alias there fails: undeclared, untagged, computed
let UNKNOWN_ALIAS_FIXTURE = "{get_das_root()}/tests/dasbind/_unknown_alias_fixture.das"

//! binds the probe by bare name; exit 0 = the tree's probe answered
let TREE_LIBRARY_FIXTURE = "{get_das_root()}/tests/dasbind/_tree_library_fixture.das"

//! binds the probe by bare name; exit 0 = the decoy answered
let DECOY_LIBRARY_FIXTURE = "{get_das_root()}/tests/dasbind/_decoy_library_fixture.das"

let @extern_library probe = "dasbind_probe"

//! no such library: the test sets DAS_EXTERN_LIB_PROBE_ENV first
let @extern_library probe_env = "dasbind_no_such_probe"

[extern(cdecl, name="dasbind_probe_dbl_at45", lib=probe)]
def probe_dbl_at45_alias(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, late, name="dasbind_probe_dbl_at45", lib=probe_env)]
def probe_dbl_at45_env_alias(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

//! the test sets DAS_EXTERN_LIB_PROBE_EMPTY to ""
let @extern_library probe_empty = "dasbind_probe"

[extern(cdecl, late, name="dasbind_probe_dbl_at45", lib=probe_empty)]
def probe_dbl_at45_empty_env(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, name="dasbind_probe_dbl_at45", library="dasbind_no_such_probe", lib=probe)]
def probe_dbl_at45_lib_and_library(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, name="dasbind_probe_dbl_at45", library="dasbind_probe")]
def probe_dbl_at45(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, late, name="dasbind_probe_dbl_at45", library="dasbind_no_such_probe;dasbind_probe")]
def probe_dbl_at45_candidates(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, name="dasbind_probe_ref_write", library="dasbind_probe")]
def probe_ref_write(var out : int64&; v : int64) : int => 0

[extern(cdecl, late, name="dasbind_probe_no_such_function", library="dasbind_probe")]
def probe_late_missing(a : int64) : int64 => 0l

[export, sideeffects]
def late_missing_call(n : int64) : int64 => probe_late_missing(n) + 1l

[extern(stdcall, late, name="GetTickCount64", library="kernel32")]
def windows_tick_count64() : uint64 => 0ul

[extern(cdecl, name="dasbind_probe_dbl_at6", library="dasbind_probe")]
def probe_dbl_at6(a0, a1, a2, a3, a4, a5 : int64; a6 : double; a7 : int64) : double => 0.0lf

[extern(cdecl, name="dasbind_probe_dbl_at67", library="dasbind_probe")]
def probe_dbl_at67(a0, a1, a2, a3, a4, a5 : int64; a6, a7 : double) : double => 0.0lf

[extern(cdecl, name="dasbind_probe_regs7", library="dasbind_probe")]
def probe_regs7(a0 : int8; a1 : int16; a2 : int; a3 : int64; a4 : float; a5 : double; a6 : int) : int64 =>
    0l

[extern(cdecl, name="dasbind_probe_stack14", library="dasbind_probe")]
def probe_stack14(a0 : int8; a1 : int16; a2 : int; a3 : int64; a4 : float; a5 : double; a6 : int;
                  a7 : int8; a8 : int8; a9 : int16; a10 : int; a11 : int64; a12 : bool; a13 : int) : int64 =>
                      0l

[extern(cdecl, name="dasbind_probe_stack_narrow", library="dasbind_probe")]
def probe_stack_narrow(a0, a1, a2, a3, a4, a5, a6, a7 : float; a8, a9, a10, a11, a12, a13, a14, a15 : int64;
                       a16 : int8; a17 : int16; a18 : float; a19 : int) : float => 0.0

[extern(cdecl, name="dasbind_probe_ref_short", library="dasbind_probe")]
def probe_ref_short(r0 : float const&; a1 : int64; r2 : int const&) : int64 => 0l

[extern(cdecl, name="dasbind_probe_ref_args", library="dasbind_probe")]
def probe_ref_args(r0 : float const&; a1, a2, a3, a4, a5, a6, a7 : int64; r8 : int const&) : int64 =>
    0l

[extern(cdecl, name="dasbind_probe_ref_result", library="dasbind_probe")]
def probe_ref_result(a0, a1, a2, a3, a4, a5, a6 : int64; src : float const&) : float const& => src

[extern(cdecl, name="dasbind_probe_stack_dbl_result", library="dasbind_probe")]
def probe_stack_dbl_result(a0 : double; a1, a2, a3, a4, a5, a6, a7, a8 : int64; a9 : int) : double =>
    0.0lf

[test(description = "a late [extern] whose library lacks the function panics at its call with the interpreter's message naming it; under -jit the calling function is native code")]
def test_late_extern_missing(t : T?) {
    if (jit_enabled()) {
        t |> success(has_jit_fastpath(@@late_missing_call), "a JIT compiled the call")
    }
    var message = ""
    try {
        late_missing_call(1l)
    } recover {
        message = clone_string(this_context().last_exception)
    }
    t |> success(find(message, "dasbind_probe_no_such_function") >= 0,
                 "the panic names the function: {message}")
}

[test(description = "interpreted [extern] calls place every argument in the right register or stack slot for mixed widths, doubles, references and results, and bind through library candidates and system names")]
def test_extern_argument_passing(t : T?) {
    t |> run("doubles in positions 4 and 5 reach the callee's float registers") @(t : T?) {
        t |> equal(probe_dbl_at45(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("a library candidate list binds through the first name that loads") @(t : T?) {
        t |> equal(probe_dbl_at45_candidates(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("a non-const reference argument carries the callee's write back " +
            "to the caller") @(t : T?) {
        var out = 0l
        t |> equal(probe_ref_write(out, 14l), 1)
        t |> equal(out, 42l, "the extern wrote through the reference")
    }
    t |> run("a bare system library name loads from the system directory") @(t : T?) {
        if (get_running_platform_name() != "windows") {
            t |> skip("kernel32 is a Windows library")
            return
        }
        t |> success(windows_tick_count64() > 0ul,
            "GetTickCount64 answered through a bare `kernel32` name")
    }
    t |> run("a double in position 6, followed by an integer so no register residue can stand in") @(t : T?) {
        t |> equal(probe_dbl_at6(1l, 2l, 3l, 4l, 5l, 6l, 1.5lf, 7l), 7654324.0lf)
    }
    t |> run("doubles in positions 6 and 7") @(t : T?) {
        t |> equal(probe_dbl_at67(1l, 2l, 3l, 4l, 5l, 6l, 1.5lf, 2.5lf), 654331.5lf)
    }
    t |> run("seven mixed-width arguments, all in registers") @(t : T?) {
        t |> equal(probe_regs7(int8(1), int16(2), 3, 4l, 0.5, 0.25lf, 6), 4367l)
    }
    t |> run("fourteen mixed-width arguments, the tail on the stack") @(t : T?) {
        t |> equal(probe_stack14(int8(1), int16(2), 3, 4l, 0.5, 0.25lf, 6, int8(7), int8(8), int16(9), 10, 11l, true, 13), 5576l)
    }
    t |> run("eight floats and eight integers fill the registers; int8, int16, float and int land on the stack; float result") @(t : T?) {
        t |> equal(probe_stack_narrow(0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8l, 9l, 10l, 11l, 12l, 13l, 14l, 15l, int8(16), int16(17), 18.5, 19), 2687.5)
    }
    t |> run("a double result from a call with a stack argument") @(t : T?) {
        t |> equal(probe_stack_dbl_result(0.5lf, 1l, 2l, 3l, 4l, 5l, 6l, 7l, 8l, 9), 54.5lf)
    }
    t |> run("a float reference is a pointer, not a float, in the wrapper table's mask") @(t : T?) {
        let fv = 1.5
        let iv = 7
        t |> equal(probe_ref_short(fv, 4l, iv), 50l)
    }
    t |> run("a float reference rides an integer register and an int reference an 8-byte stack slot") @(t : T?) {
        let fv = 1.5
        let iv = 7
        t |> equal(probe_ref_args(fv, 1l, 2l, 3l, 4l, 5l, 6l, 7l, iv), 269l)
    }
    t |> run("a reference result comes back in the integer register, whatever it points to") @(t : T?) {
        let fv = 1.5
        t |> equal(probe_ref_result(1l, 2l, 3l, 4l, 5l, 6l, 7l, fv), 1.5)
    }
    t |> run("an address-taken extern refuses at eval - transformCall rewrites call sites, not pointers") @(t : T?) {
        let fp = @@probe_regs7
        var caught = false
        try {
            invoke(fp, int8(1), int16(2), 3, 4l, 0.5, 0.25lf, 6)
        } recover {
            caught = true
        }
        t |> success(caught, "the body throws rather than answering uninitialized stack")
        t |> equal(probe_regs7(int8(1), int16(2), 3, 4l, 0.5, 0.25lf, 6), 4367l, "and the call site still goes through the binding")
    }

    t |> run("the call survives the extern being applied again by another program in the process") @(t : T?) {
        var inscope access <- make_file_access("")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                compile_file(REAPPLY_FIXTURE, access, unsafe(addr(mg)), cop) $(ok, program, issues) {
                    t |> success(ok, "the fixture compiles: {issues}")
                }
            }
        }
        t |> equal(probe_stack14(int8(1), int16(2), 3, 4l, 0.5, 0.25lf, 6, int8(7), int8(8), int16(9), 10, 11l, true, 13), 5576l)
    }
}

[test(description = "an [extern] lib= names an @extern_library global declared above it in its own module, also when another module calls it; lib= wins over library=; a non-empty DAS_EXTERN_LIB_<ALIAS> overrides the library; an undeclared, untagged or computed alias fails the compile")]
def test_extern_library_alias(t : T?) {
    t |> run("an alias declared in the same module binds its library") @(t : T?) {
        t |> equal(probe_dbl_at45_alias(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("a call from another module resolves the alias in the extern's module") @(t : T?) {
        t |> equal(probe_dbl_at45_other_module(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("lib= wins over library= on the same extern") @(t : T?) {
        t |> equal(probe_dbl_at45_lib_and_library(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("the environment variable replaces the declared library") @(t : T?) {
        set_env_variable("DAS_EXTERN_LIB_PROBE_ENV", "dasbind_probe")
        t |> equal(probe_dbl_at45_env_alias(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("an empty environment variable keeps the declared library") @(t : T?) {
        set_env_variable("DAS_EXTERN_LIB_PROBE_EMPTY", "")
        t |> equal(probe_dbl_at45_empty_env(1l, 2l, 3l, 4l, 1.5lf, 2.5lf), 4331.5lf)
    }
    t |> run("an undeclared, untagged or computed alias is a compile error naming it") @(t : T?) {
        var inscope access <- make_file_access("")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                compile_file(UNKNOWN_ALIAS_FIXTURE, access, unsafe(addr(mg)),
                             cop) $(ok, program, issues) {
                    t |> success(!ok, "the fixture must not compile")
                    peek(issues) $(text) {
                        for (alias in ["no_such_alias", "not_tagged", "not_literal"]) {
                            t |> success(find(text, "lib={alias} ") >= 0,
                                         "the error names {alias}: {text}")
                        }
                    }
                }
            }
        }
    }
}

//! the variable the system loader reads its search directories from,
//! as an environment entry with `dir` put first
def private system_path_led_by(dir : string) : string {
    let platform = get_running_platform_name()
    let windows = platform == "windows"
    let name = (windows ? "PATH"
        : (platform == "darwin" ? "DYLD_FALLBACK_LIBRARY_PATH" : "LD_LIBRARY_PATH"))
    let inherited = get_env_variable(name)
    return empty(inherited) ? "{name}={dir}" : "{name}={dir}{windows ? ";" : ":"}{inherited}"
}

//! runs `fixture` in a child given `flags`, whose system search path
//! leads with `system_dir` and whose DAS_DLL_PATH is `named_dir`; the
//! macOS loader's override is cleared, it outranks every directory
def private lookup_child(fixture : string; flags : array<string>;
                         system_dir, named_dir : string) : tuple<rc : int; output : string> {
    var child <- [get_host_binary(), "-no-module-cache", "-dasroot", get_das_root()]
    child |> push_from(flags)
    child |> push(fixture)
    var output : string
    let rc = run_and_capture(child, test_temp_dir(),
        [system_path_led_by(system_dir), "DAS_DLL_PATH={named_dir}", "DYLD_LIBRARY_PATH="],
        output)
    return (rc = rc, output = output)
}

[test(description = "dasbind looks for a library in the -dll-path directories, then those of DAS_DLL_PATH, then <das_root>/lib, then on the system search path, under -jit too: each child has two probes of one file name in two of those places and binds the one in the earlier place", timeout = 1200)]
def test_library_search_order(t : T?) {
    let platform = get_running_platform_name()
    let extension = platform == "windows" ? ".dll" : (platform == "darwin" ? ".dylib" : ".so")
    let tree_dir = "{get_das_root()}/lib"
    let decoy_dir = "{tree_dir}/dasbind_decoy"
    t |> success(stat("{decoy_dir}/dasbind_probe{extension}").is_valid,
                 "the decoy library is built")
    t |> run("<das_root>/lib wins over the system search path") @(t : T?) {
        let child = lookup_child(TREE_LIBRARY_FIXTURE, [], decoy_dir, "")
        t |> equal(child.rc, 0, "the child binds the tree's probe: {child.output}")
    }
    t |> run("DAS_DLL_PATH wins over <das_root>/lib and the system search path") @(t : T?) {
        let child = lookup_child(DECOY_LIBRARY_FIXTURE, [], tree_dir, decoy_dir)
        t |> equal(child.rc, 0, "the child binds the decoy: {child.output}")
    }
    t |> run("-dll-path wins over DAS_DLL_PATH and the system search path") @(t : T?) {
        let child = lookup_child(DECOY_LIBRARY_FIXTURE, ["-dll-path", decoy_dir],
                                 tree_dir, tree_dir)
        t |> equal(child.rc, 0, "the child binds the decoy: {child.output}")
    }
    t |> run("under -jit DAS_DLL_PATH still wins over <das_root>/lib") @(t : T?) {
        return if (!jit_enabled())
        let child = lookup_child(DECOY_LIBRARY_FIXTURE, ["-jit", "-jit-no-cache"],
                                 tree_dir, decoy_dir)
        t |> equal(child.rc, 0, "the child binds the decoy: {child.output}")
    }
}
