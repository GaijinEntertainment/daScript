options gen2
options no_aot

require daslib/ast
require daslib/fio
require daslib/strings_boost
require daslib/debugger
require dastest/testing_boost
require jit

//! jit_keep_objects: a compile of a program whose library did not
//! change links the library's kept machine code, while the context
//! of the first compile still runs, as a hot reload does

let PROBE_PATH = "{test_temp_dir()}/keep_objects_probe.das"
let CACHE_DIR = "{test_temp_dir()}/keep_objects_cache"

def write_probe(add : int) {
    mkdir_rec(test_temp_dir())
    fopen("{test_temp_dir()}/keep_objects_lib.das", "w") $(f) {
        fprint(f, "options gen2\nmodule keep_objects_lib public\n\n")
        fprint(f, "def keep_objects_value(n : int) : int \{\n    var s = 0\n")
        fprint(f, "    for (i in range(n)) \{\n        s += i * 3 + 1\n    \}\n    return s\n\}\n")
    }
    fopen(PROBE_PATH, "w") $(f) {
        fprint(f, "options gen2\nrequire daslib/just_in_time\nrequire keep_objects_lib\n\n")
        fprint(f, "var g_n = 10\n\n[export]\ndef run(var out : int?) \{\n")
        fprint(f, "    *out = keep_objects_value(g_n) + {add}\n\}\n\n")
        fprint(f, "[export]\ndef jitted(var out : bool?) \{\n")
        fprint(f, "    *out = is_jit_function(@@keep_objects_value)")
        fprint(f, " && is_jit_function(@@run)\n\}\n")
    }
}

def with_probe(t : T?; add : int; keep : bool; blk : block<(ctx : Context?) : void>) {
    write_probe(add)
    var inscope access <- make_file_access("")
    access |> add_extra_module("just_in_time", "{get_das_root()}/daslib/just_in_time.das")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.jit_enabled = true
            cop.jit_dll_mode = false
            cop.jit_keep_objects = keep
            cop.threadlock_context = true
            cop.cache_dir := CACHE_DIR
            compile_file(PROBE_PATH, access, unsafe(addr(mg)), cop) $(ok, program, errors) {
                t |> success(ok, string(errors))
                return if (!ok)
                simulate(program) $(sok, context, serrors) {
                    t |> success(sok, string(serrors))
                    return if (!sok)
                    invoke(blk, unsafe(reinterpret<Context?>(context)))
                }
            }
        }
    }
}

def check_run(t : T?; ctx : Context?; expected : int) {
    var value = 0
    var jit = false
    unsafe {
        invoke_in_context(ctx, "run", addr(value))
        invoke_in_context(ctx, "jitted", addr(jit))
    }
    t |> equal(value, expected)
    t |> success(jit, "the probe runs jitted")
}

[test(description = "a second compile links the kept object of an unchanged library again while the first context still runs, and both contexts return their own results")]
def test_reload_links_kept_library(t : T?) {
    return if (!jit_enabled())
    let before = jit_kept_object_count()
    with_probe(t, 1, true) $(first) {
        check_run(t, first, 146)
        let first_new = jit_kept_object_count() - before
        t |> success(first_new >= 2, "the library and the probe are kept")
        with_probe(t, 2, true) $(second) {
            check_run(t, second, 147)
            check_run(t, first, 146)
            let second_new = jit_kept_object_count() - before - first_new
            let relinked = second_new >= 1 && second_new < first_new
            t |> success(relinked, "the library is linked again, not compiled")
        }
    }
    t |> equal(jit_kept_object_count(), before)
}

[test(description = "with jit_keep_objects off a compile keeps no object")]
def test_off_keeps_nothing(t : T?) {
    return if (!jit_enabled())
    let before = jit_kept_object_count()
    with_probe(t, 1, false) $(ctx) {
        check_run(t, ctx, 146)
        t |> equal(jit_kept_object_count(), before)
    }
}

def cached_objects() : int {
    var n = 0
    dir(CACHE_DIR) $(folder) {
        if (!starts_with(folder, ".")) {
            dir("{CACHE_DIR}/{folder}") $(name) {
                n += ends_with(name, ".o") ? 1 : 0
            }
        }
    }
    return n
}

[test(description = "kept objects are written under cache_dir, and a compile after the first context is gone still runs correctly")]
def test_cache_dir_holds_kept_objects(t : T?) {
    return if (!jit_enabled())
    let before = jit_kept_object_count()
    with_probe(t, 3, true) $(ctx) {
        check_run(t, ctx, 148)
    }
    t |> equal(jit_kept_object_count(), before)
    t |> success(cached_objects() >= 2, "the objects are in the cache_dir")
    with_probe(t, 3, true) $(ctx) {
        check_run(t, ctx, 148)
    }
}
