options gen2
options indenting = 4

require dastest/testing_boost public

require strings
require math
require daslib/fio
require daslib/strings_boost
require _mc_common

def aot_host_skips(t : T?) : bool {
    let hostArgs <- get_command_line_arguments()
    if (find_index(hostArgs, "--use-aot") < 0) return false
    t |> skip("an AOT-consuming host runs no child script")
    return true
}

let CACHE_DIR = ".cache/daslang/module_cache"

[arch(at="ARCHITECTURE.md#process-startup")]
def run_stem(stem, tmp : string) : string => "{stem}_{base_name(tmp)}"

//! the cache files written for one root: `<CACHE_DIR>/<stem>-<hash>.dascache`
def cache_files(stem : string) : int => records_in(CACHE_DIR, stem)

def cache_file_path(stem : string) : string => record_path_in(CACHE_DIR, stem)

//! the path of one root's record in `dir`; "" with none
def record_path_in(dir, stem : string) : string {
    let paths <- record_paths_in(dir, stem)
    return empty(paths) ? "" : paths[0]
}

//! keeps the first half of the file - the stream header survives, a record in the middle does not
def truncate_file(path : string) {
    var half : array<uint8>
    fopen(path, "rb") $(f) {
        if (f != null) {
            half |> resize(int64(fstat(f).size / 2ul))
            fread(f, half)
        }
    }
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, half)
        }
    }
}

def remove_cache_files(stem : string) {
    let victims <- record_paths_in(CACHE_DIR, stem)
    for (victim in victims) {
        remove(victim)
    }
}

def quiet(out : string) : bool => find(out, "deser:") < 0 && find(out, "ser:") < 0

//! an explicit -module-cache says how many modules the cache served and where the cutoff fell
[test(description = "An explicit -module-cache reports how many modules it served and which module was the cutoff", timeout = 1200)]
def test_fallback_verdict_names_the_cutoff(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_verdict", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let leafB = path_join(tmp, "mc_leaf_b.das")
    fwrite(path_join(tmp, "mc_leaf_a.das"), "options gen2\nmodule mc_leaf_a\ndef leaf_a() : int \{\n    return 1\n\}\n")
    fwrite(leafB, "options gen2\nmodule mc_leaf_b\ndef leaf_b() : int \{\n    return 2\n\}\n")
    fwrite(path_join(tmp, "mc_root.das"), "options gen2\nrequire mc_leaf_a\nrequire mc_leaf_b\n[export]\ndef main \{\n    print(\"MARK_verdict \{leaf_a() + leaf_b()\}\\n\")\n\}\n")
    let cmd = "{das_exe()} -dasroot {get_das_root()} -module-cache {path_join(tmp, "explicit.dascache")} {path_join(tmp, "mc_root.das")}"
    var cold : string
    t |> success(run_child_reported(t, "verdict cold", cmd, cold, "ser: wrote"),
        "the cold run writes the explicit cache")
    fwrite(leafB, "options gen2\nmodule mc_leaf_b\ndef leaf_b() : int \{\n    return 20\n\}\n")
    var warm : string
    t |> success(run_child_reported(t, "verdict warm", cmd, warm, "MARK_verdict 21"),
        "the edited leaf is recompiled")
    //! two served: daslib/builtin's record and mc_leaf_a's, then the cutoff at mc_leaf_b
    t |> success(find(warm, "deser: FALLBACK - 2 module(s) served from cache") >= 0, "the verdict counts the modules served before the cutoff:\n{warm}")
    t |> success(find(warm, "mc_leaf_b.das") >= 0 && find(warm, "(file changed)") >= 0, "the verdict names the cutoff file and its reason:\n{warm}")
    var err : string
    rmdir_rec(tmp, err)
}

//! a record written under one set of compile policies serves nothing to a compile under another:
//! the same explicit cache read by a -no-lint run reparses every module in place and is rewritten
[test(description = "A record written under one set of compile policies serves nothing to a compile under another", timeout = 1200)]
def test_policy_change_refuses_the_cache(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_policy", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    fwrite(path_join(tmp, "mc_pol_leaf.das"), "options gen2\nmodule mc_pol_leaf\ndef leaf() : int \{\n    return 3\n\}\n")
    fwrite(path_join(tmp, "mc_pol_root.das"), "options gen2\nrequire mc_pol_leaf\n[export]\ndef main \{\n    print(\"MARK_policy \{leaf()\}\\n\")\n\}\n")
    let base = "{das_exe()} -dasroot {get_das_root()}"
    let tail = "-module-cache {path_join(tmp, "explicit.dascache")} {path_join(tmp, "mc_pol_root.das")}"
    var cold : string
    t |> success(run_child_reported(t, "policy cold", "{base} {tail}", cold, "ser: wrote"),
        "the cold run writes the explicit cache")
    var same : string
    t |> success(run_child_reported(t, "policy same", "{base} {tail}", same, "deser: clean"),
        "the same policies serve every module")
    var changed : string
    t |> success(run_child_reported(t, "policy changed", "{base} -no-lint {tail}", changed,
            "MARK_policy 3"),
        "a -no-lint run over the plain run's cache still executes")
    t |> success(find(changed, "compile policies changed at") >= 0 && find(changed, "mc_pol_leaf.das") >= 0, "the leaf's record names the policy change:\n{changed}")
    t |> success(find(changed, "deser: partial") >= 0, "the mismatch reparses in place rather than cutting the stream:\n{changed}")
    t |> success(find(changed, "ser: wrote") >= 0, "the cache is rewritten under the new policies")
    var rewritten : string
    t |> success(run_child_reported(t, "policy rewritten", "{base} -no-lint {tail}", rewritten,
            "deser: clean"),
        "the rewritten cache serves the -no-lint compile")
    var err : string
    rmdir_rec(tmp, err)
}

//! the record stamps a module's file by content: a rewrite that leaves the bytes alone serves the
//! cache, and a same-size edit is a cutoff - the stamp never reads mtime
[test(description = "The record stamps a module's file by content, so a byte-identical rewrite serves and a same-size edit is a cutoff", timeout = 1200)]
def test_source_stamp_is_content(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_stamp", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let leaf = path_join(tmp, "mc_stamp_leaf.das")
    let leafSrc = "options gen2\nmodule mc_stamp_leaf\ndef leaf() : int \{\n    return 2\n\}\n"
    fwrite(leaf, leafSrc)
    fwrite(path_join(tmp, "mc_stamp_root.das"), "options gen2\nrequire mc_stamp_leaf\n[export]\ndef main \{\n    print(\"MARK_stamp \{leaf()\}\\n\")\n\}\n")
    let cmd = "{das_exe()} -dasroot {get_das_root()} -module-cache {path_join(tmp, "explicit.dascache")} {path_join(tmp, "mc_stamp_root.das")}"
    var cold : string
    t |> success(run_child_reported(t, "stamp cold", cmd, cold, "ser: wrote"),
        "the cold run writes the explicit cache")
    sleep(1100u)    //! past the mtime's one-second grain, so the rewrite below moves the mtime
    fwrite(leaf, leafSrc)
    var touched : string
    let touched_ok = run_child_reported(t, "stamp touched", cmd, touched, "deser: clean")
    t |> success(touched_ok, "a rewrite that leaves the bytes alone still serves every module:\n{touched}")
    fwrite(leaf, "options gen2\nmodule mc_stamp_leaf\ndef leaf() : int \{\n    return 3\n\}\n")
    var edited : string
    t |> success(run_child_reported(t, "stamp edited", cmd, edited, "MARK_stamp 3"),
        "a same-size edit is recompiled")
    //! daslib/builtin's record serves first, so the cutoff verdict takes its served-count form
    t |> success(find(edited, "deser: FALLBACK - 1 module(s) served from cache") >= 0 && find(edited, "mc_stamp_leaf.das") >= 0 && find(edited, "(file changed)") >= 0, "the same-size edit is a cutoff at the leaf:\n{edited}")
    t |> success(find(edited, "ser: file content changed") >= 0, "the loud cache names the content change:\n{edited}")
    var err : string
    rmdir_rec(tmp, err)
}

//! a module's `options gen2` derives its syntax policy from the source; the policy compare sees the
//! same derivation, so a -v1syntax host serves a gen2 module instead of rewriting the cache every run
[test(description = "A gen2 module is served by a -v1syntax host and does not rewrite the cache every run", timeout = 1200)]
def test_source_derived_syntax_policy_serves(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_gen2", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    fwrite(path_join(tmp, "mc_gen2_leaf.das"), "options gen2\nmodule mc_gen2_leaf\ndef leaf() : int \{\n    return 5\n\}\n")
    fwrite(path_join(tmp, "mc_gen2_root.das"), "options gen2\nrequire mc_gen2_leaf\n[export]\ndef main \{\n    print(\"MARK_gen2 \{leaf()\}\\n\")\n\}\n")
    let cmd = "{das_exe()} -dasroot {get_das_root()} -v1syntax -module-cache {path_join(tmp, "explicit.dascache")} {path_join(tmp, "mc_gen2_root.das")}"
    var cold : string
    t |> success(run_child_reported(t, "gen2 cold", cmd, cold, "MARK_gen2 5"),
        "a -v1syntax host compiles a module that opts into gen2")
    var warm : string
    let warm_ok = run_child_reported(t, "gen2 warm", cmd, warm, "deser: clean")
    t |> success(warm_ok, "the warm run serves the gen2 module - no policy mismatch on a source-derived flag:\n{warm}")
    var err : string
    rmdir_rec(tmp, err)
}

def has_artifact(folder, prefix : string) : bool {
    var found = false
    fio::dir(folder) $(name) {
        found ||= name == prefix || name |> starts_with("{prefix}.")
    }
    return found
}

[test(description = "A -jit run under a second -output folder is served the record the first folder's run wrote, keys no second record, and writes under the second folder whatever JIT output the first run wrote under the first", timeout = 1200)]
def test_output_folder_keys_no_record(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_output", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let leaf = path_join(tmp, "mc_out_leaf.das")
    let root = path_join(tmp, "mc_out_root.das")
    let cacheDir = path_join(tmp, CACHE_DIR)
    fwrite(leaf, "options gen2\nmodule mc_out_leaf\ndef leaf() : int \{\n    return 7\n\}\n")
    fwrite(root, ("options gen2\nrequire mc_out_leaf\n[export]\n"
        + "def main \{\n    print(\"MARK_output \{leaf()\}\\n\")\n\}\n"))
    let exe = get_full_file_name(das_exe())
    let base = "{enter_dir(tmp)} {exe} -dasroot {get_das_root()} -jit -log-compile-time"
    var first : string
    let firstRc = run_child("{base} -output {path_join(tmp, "out_a")} {root}", first)
    if (find(first, "error[20605]") >= 0) {
        t |> skip("this build has no JIT driver to run -jit with")
    } else {
        t |> success(report_child(t, "first folder", firstRc, first, "MARK_output 7"),
            "the run under the first -output folder executes")
        t |> equal(records_in(cacheDir, "mc_out_root"), 1, "the first run writes one record")
        var second : string
        let secondRun = "{base} -output {path_join(tmp, "out_b")} {root}"
        t |> success(run_child_reported(t, "second folder", secondRun, second, "MARK_output 7"),
            "the run under a second -output folder executes")
        t |> success(served(second, "mc_out_leaf", leaf) && served(second, "", root),
            "the second folder's run is served the first run's record:\n{second}")
        t |> equal(records_in(cacheDir, "mc_out_root"), 1,
            "the -output folder keys no second record")
        t |> equal(has_artifact(tmp, "out_b"), has_artifact(tmp, "out_a"),
            "the second run's JIT output goes under its own -output folder")
    }
    var err : string
    rmdir_rec(tmp, err)
}

[test(description = "DAS_MODULE_CACHE_DIR moves the default cache: a child inside one folder writes its record under the named folder and none under its own, a child inside another folder is served it, and the record keeps the name it has without the variable", timeout = 1200)]
def test_cache_dir_variable_moves_the_cache(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_dir", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let cacheDir = path_join(tmp, "named")
    let inA = path_join(tmp, "a")
    let inB = path_join(tmp, "b")
    mkdir_rec(inA)
    mkdir_rec(inB)
    let leaf = path_join(tmp, "mc_dir_leaf.das")
    let root = path_join(tmp, "mc_dir_root.das")
    fwrite(leaf, "options gen2\nmodule mc_dir_leaf\ndef leaf() : int \{\n    return 9\n\}\n")
    fwrite(root, ("options gen2\nrequire mc_dir_leaf\n[export]\n"
        + "def main \{\n    print(\"MARK_dir \{leaf()\}\\n\")\n\}\n"))
    let env = env_prefix("DAS_MODULE_CACHE_DIR={cacheDir}")
    let run = "{get_full_file_name(das_exe())} -dasroot {get_das_root()} -log-compile-time {root}"
    var out : string
    let runInA = "{enter_dir(inA)} {env} {run}"
    t |> success(run_child_reported(t, "dir a", runInA, out, "MARK_dir 9"),
        "the child inside the first folder executes")
    t |> equal(records_in(cacheDir, "mc_dir_root"), 1, "the record goes under the named folder")
    t |> equal(records_in(path_join(inA, CACHE_DIR), "mc_dir_root"), 0,
        "and none under the child's own folder")
    var second : string
    let runInB = "{enter_dir(inB)} {env} {run}"
    t |> success(run_child_reported(t, "dir b", runInB, second, "MARK_dir 9"),
        "the child inside the second folder executes")
    t |> success(served(second, "mc_dir_leaf", leaf) && served(second, "", root),
        "the second folder's child is served the record:\n{second}")
    t |> equal(records_in(cacheDir, "mc_dir_root"), 1,
        "the second folder keys no second record")
    t |> success(run_child_reported(t, "dir unset", "{enter_dir(inB)} {run}", out, "MARK_dir 9"),
        "the child without the variable executes")
    let movedName = base_name(record_path_in(cacheDir, "mc_dir_root"))
    let ownName = base_name(record_path_in(path_join(inB, CACHE_DIR), "mc_dir_root"))
    t |> success(!empty(ownName) && movedName == ownName,
        "the variable keys nothing: '{movedName}' under the named folder, '{ownName}' without it")
    var err : string
    rmdir_rec(tmp, err)
}

def check_off_modes(t : T?; base, b, c, sb, sc : string) {
    var off : string
    let offRc = run_child("{base} -no-module-cache {b}", off)
    t |> success(report_child(t, "no-module-cache", offRc, off, "MARK_{sb}"), "-no-module-cache still executes")
    t |> equal(cache_files(sb), 0, "-no-module-cache writes no cache")
    var co : string
    let coRc = run_child("{base} -compile-only {c}", co)
    t |> success(coRc == 0, "-compile-only compiles:\n{co}")
    t |> equal(cache_files(sc), 0, "-compile-only writes no cache")
}

def count_lines_with(text, needle : string) : int {
    var n = 0
    for (ln in split(text, "\n")) {
        if (find(ln, needle) >= 0) {
            n++
        }
    }
    return n
}

//! the AOT generator is a daslang script whose shared modules a warm default cache serves; a
//! deserialized module must still read as AOT-capable, or every stub it emits is empty
[test(description = "A deserialized module still reads as AOT-capable, so the AOT generator emits non-empty stubs", timeout = 1200)]
def test_aot_generation_reads_cached_modules(t : T?) {
    var terr : string
    let tmp = create_temp_directory("das_mc_aot", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let root = get_das_root()
    let fixture = path_join(tmp, "mc_aot_fixture.das")
    fwrite(fixture, "options gen2\nrequire daslib/strings_boost\n[export]\ndef main \{\n    print(join([\"a\", \"b\"], \",\"))\n\}\n")
    let gen = "{das_exe()} -dasroot {root} {path_join(root, "utils/aot/main.das")} -- -aot {fixture}"
    var cold : string
    let cold_rc = run_child("{gen} {path_join(tmp, "cold.cpp")}", cold)
    t |> equal(cold_rc, 0, "the cold generator run exits clean:\n{cold}")
    let coldCpp = fread(path_join(tmp, "cold.cpp"))
    let coldHashes = count_lines_with(coldCpp, "hash=")
    t |> success(coldHashes > 0, "the cold run emits functions")
    t |> success(find(coldCpp, "AOT disabled due to this module") < 0, "no module reads as AOT-disabled on the cold run")
    var warm : string
    let warm_rc = run_child("{gen} {path_join(tmp, "warm.cpp")}", warm)
    t |> equal(warm_rc, 0, "the warm generator run exits clean:\n{warm}")
    let warmCpp = fread(path_join(tmp, "warm.cpp"))
    t |> success(find(warmCpp, "AOT disabled due to this module") < 0, "no module reads as AOT-disabled when the generator's modules came from the cache")
    t |> equal(count_lines_with(warmCpp, "hash="), coldHashes, "the warm run emits the same functions as the cold run")
    var err : string
    rmdir_rec(tmp, err)
}

//! overwrites the file's first 64 bytes - the stream header and version - with 0xff
def scramble_header(path : string) {
    var bytes : array<uint8>
    fopen(path, "rb") $(f) {
        if (f != null) {
            bytes |> resize(int64(fstat(f).size))
            fread(f, bytes)
        }
    }
    for (i in range(min(64, length(bytes)))) {
        bytes[i] = 0xffu8
    }
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, bytes)
        }
    }
}

//! a served module keeps its source lines: the lint reads `nolint:` markers off them, so a
//! warm run of a module whose only defence against a lint finding is the marker must still compile
[test(description = "A served module keeps its source lines, so lint nolint markers still apply on a warm run", timeout = 1200)]
def test_source_lines_survive_the_cache(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_src", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    fwrite(path_join(tmp, "mc_marked.das"), "options gen2\nmodule mc_marked\ndef marked(x) \{\n    var v = x   // nolint:LINT003 - the marker is what this generic lives on, instantiated in the root\n    return v\n\}\n")
    let root = path_join(tmp, "mc_src_root.das")
    fwrite(root, "options gen2\nrequire daslib/lint\nrequire mc_marked\n[export]\ndef main \{\n    print(\"MARK_src \{marked(7)\}\\n\")\n\}\n")
    remove_cache_files("mc_src_root")
    let cmd = "{das_exe()} -dasroot {get_das_root()} {root}"
    var cold : string
    t |> success(run_child_reported(t, "marked cold", cmd, cold, "MARK_src 7"),
        "the cold run compiles past the marked variable")
    // the root changes so it re-parses and its lint pass runs, while the marked module is served
    fwrite(root, "options gen2\nrequire daslib/lint\nrequire mc_marked\n[export]\ndef main \{\n    print(\"MARK_src2 \{marked(7)\}\\n\")\n\}\n")
    var warm : string
    t |> success(run_child_reported(t, "marked warm", cmd, warm, "MARK_src2 7"),
        "the warm run still sees the nolint marker on the served module")
    t |> success(find(warm, "LINT003") < 0, "no LINT003 leaks through a served module:\n{warm}")
    remove_cache_files("mc_src_root")
    var err : string
    rmdir_rec(tmp, err)
}

//! a cache file cut in the middle, or one whose header is garbage, is read as far as it goes,
//! silently, and rewritten
def check_damaged_cache(t : T?; base, a, sa : string) {
    truncate_file(cache_file_path(sa))
    var damaged : string
    let damagedRc = run_child("{base} {a}", damaged)
    t |> success(report_child(t, "damaged cache", damagedRc, damaged, "MARK_{sa}"), "a run over a truncated cache file executes")
    t |> success(quiet(damaged), "the default cache says nothing over a truncated cache file:\n{damaged}")
    t |> equal(cache_files(sa), 1, "the truncated file is rewritten in place")
    scramble_header(cache_file_path(sa))
    var garbage : string
    let garbageRc = run_child("{base} {a}", garbage)
    t |> success(report_child(t, "garbage header", garbageRc, garbage, "MARK_{sa}"), "a run over a cache file with a garbage header executes")
    t |> success(quiet(garbage) && find(garbage, "das: ") < 0, "the default cache says nothing over a garbage header - no verdict, no serializer warning:\n{garbage}")
    t |> equal(cache_files(sa), 1, "the garbage file is rewritten in place")
}

//! the AST module cache is on by default - silent, at a path keyed by script, host flags and DAS* env - and the flags that turn it off or make it loud
[test(description = "The module cache is on by default, silent and keyed by script, host flags and environment, and the flags that turn it off or make it loud work", timeout = 1200)]
def test_default_module_cache(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_default", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let root = get_das_root()
    let sa = run_stem("mc_default_a", tmp)
    let sb = run_stem("mc_default_b", tmp)
    let sc = run_stem("mc_default_c", tmp)
    let stems <- [sa, sb, sc]
    for (stem in stems) {
        remove_cache_files(stem)
        fwrite(path_join(tmp, "{stem}.das"), "options gen2\n[export]\ndef main \{\n    print(\"MARK_{stem}\\n\")\n\}\n")
    }
    let base = "{das_exe()} -dasroot {root}"
    let a = path_join(tmp, "{sa}.das")
    let b = path_join(tmp, "{sb}.das")
    let c = path_join(tmp, "{sc}.das")
    var cold : string
    let coldRc = run_child("{base} {a}", cold)
    t |> success(report_child(t, "default cold", coldRc, cold, "MARK_{sa}"), "a plain run executes")
    t |> success(quiet(cold), "the default cache says nothing on the cold run:\n{cold}")
    t |> equal(cache_files(sa), 1, "the cold run wrote one cache file for the root")
    var warm : string
    let warmRc = run_child("{base} {a}", warm)
    t |> success(report_child(t, "default warm", warmRc, warm, "MARK_{sa}"), "the warm run executes")
    t |> success(quiet(warm), "the default cache says nothing on the warm run:\n{warm}")
    t |> equal(cache_files(sa), 1, "the warm run adds no second file")
    check_damaged_cache(t, base, a, sa)
    check_off_modes(t, base, b, c, sb, sc)
    var loud : string
    let loudRc = run_child("{base} -module-cache {path_join(tmp, "explicit.bin")} {a}", loud)
    t |> success(report_child(t, "explicit", loudRc, loud, "ser: wrote"), "an explicit -module-cache keeps the loud verdict")
    let win = get_platform_name() == "windows"
    var envRun : string
    let envRc = run_child("{env_prefix("DAS_MC_PROBE=1")} {base} {a}", envRun)
    t |> success(report_child(t, "env-keyed", envRc, envRun, "MARK_{sa}"), "a DAS* environment change still executes")
    t |> equal(cache_files(sa), 2, "a DAS* environment change keys a second cache file")
    var flagged : string
    let flaggedRc = run_child("{base} -v2syntax {a}", flagged)
    t |> success(report_child(t, "flag-keyed", flaggedRc, flagged, "MARK_{sa}"), "a different host flag set still executes")
    t |> equal(cache_files(sa), 3, "a host flag before the script keys a third cache file")
    var userArgs : string
    let userRc = run_child("{base} {a} -- --probe", userArgs)
    t |> success(report_child(t, "user-args", userRc, userArgs, "MARK_{sa}"), "script arguments after -- still execute")
    t |> equal(cache_files(sa), 3, "script arguments after -- do not key a cache file")
    let ignored = path_join(tmp, "ignored.bin")
    var both : string
    let bothRc = run_child("{base} -module-cache {ignored} -no-module-cache {b}", both)
    t |> success(report_child(t, "explicit+off", bothRc, both, "MARK_{sb}"), "-module-cache with -no-module-cache still executes")
    t |> success(quiet(both), "-no-module-cache wins over -module-cache - no verdict line:\n{both}")
    var ignoredStat : FStat
    t |> success(!stat(ignored, ignoredStat), "-no-module-cache wins over -module-cache - the explicit file is not written")
    var serOff : string
    let serOffRc = run_child("{base} -no-module-cache -ser {path_join(tmp, "explicit.ser")} {c}",
        serOff)
    t |> success(serOffRc != 0, "-no-module-cache beside -ser is rejected, not silently honoured either way")
    t |> success(find(serOff, "do not combine") >= 0, "the rejection names the conflict:\n{serOff}")
    let binDir = dir_name(das_exe())
    let exeName = base_name(das_exe())
    let viaPath = win ? "set \"PATH={binDir};%PATH%\"&& {exeName} -dasroot {root}" : "PATH={binDir}:$PATH {exeName} -dasroot {root}"
    var pathRun : string
    let pathRc = run_child("{viaPath} {a}", pathRun)
    t |> success(report_child(t, "via PATH", pathRc, pathRun, "MARK_{sa}"), "a PATH launch executes")
    t |> equal(cache_files(sa), 3, "a PATH launch keys the same file as the path launch - the binary is resolved, not read off argv[0]")
    for (stem in stems) {
        remove_cache_files(stem)
    }
    var err : string
    rmdir_rec(tmp, err)
}

def record_size_in(dir, stem : string) : uint64 => stat(record_path_in(dir, stem)).size

//! an explicit -module-cache path inside the default directory: its
//! write prunes nothing, and later default writes never take it
def explicit_inside_is_never_pruned(t : T?; base, cacheDir, tmp : string) {
    var out, err : string
    let overLimit = path_join(cacheDir, "ev_x-0000000a.dascache")
    let copied = copy_file(record_path_in(cacheDir, "ev_b"), overLimit, true, err)
    t |> success(copied, "a third default-named record puts the directory over the limit: {err}")
    let inside = path_join(cacheDir, "ev_explicit.dascache")
    sleep(1100u)
    let insideRun = "{base} -module-cache {inside} {path_join(tmp, "ev_c.das")}"
    t |> success(run_child_reported(t, "explicit inside", insideRun, out, "ser: wrote"),
        "an explicit cache writes into the default directory")
    let kept = (records_in(cacheDir, "ev_b") + records_in(cacheDir, "ev_d")
        + records_in(cacheDir, "ev_x"))
    t |> equal(kept, 3, "an explicit write prunes nothing, the directory over the limit")
    remove(overLimit)
    for (stem in ["ev_a", "ev_c"]) {
        sleep(1100u)
        let script = path_join(tmp, "{stem}.das")
        t |> success(run_child_reported(t, "evict {stem} again", "{base} {script}", out,
                "MARK_{stem}"),
            "a default write after the explicit one")
    }
    t |> equal(records_in(cacheDir, "ev_d"), 0, "the default records still evict oldest first")
    t |> success(stat(inside).is_valid,
        "eviction never takes an explicit record from the default directory")
}

//! roots whose records size so two fit the 1 MB limit, three do not
def write_ballast_roots(tmp : string; stems : array<string>) {
    let ballastA = "require daslib/strings_boost\nrequire daslib/fio\nrequire daslib/ast\n"
    let ballastB = "require daslib/functional\nrequire daslib/math_boost\n"
    let ballastC = "require daslib/utf8_utils\nrequire daslib/random\nrequire daslib/sort_boost\n"
    let sizeBallast = "{ballastA}{ballastB}{ballastC}"
    for (stem in stems) {
        let main = "[export]\ndef main \{\n    print(\"MARK_{stem}\\n\")\n\}\n"
        fwrite(path_join(tmp, "{stem}.das"), "options gen2\n{sizeBallast}{main}")
    }
}

//! the default cache directory holds at most DAS_MODULE_CACHE_LIMIT megabytes: past it the oldest
//! records go, a record read this run counts as fresh, the record just written stays, and an
//! explicit -module-cache path is never pruned
[test(description = "The default cache directory holds at most DAS_MODULE_CACHE_LIMIT megabytes, evicts oldest records first, keeps the one just written and never prunes an explicit path, inside the default directory or out of it", timeout = 1200)]
def test_default_cache_evicts_to_the_limit(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_evict", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    //! the children run inside the temp directory, so the default cache they prune is their own
    let enter = "{enter_dir(tmp)} {env_prefix("DAS_MODULE_CACHE_LIMIT=1")}"
    let base = "{enter} {get_full_file_name(das_exe())} -dasroot {get_das_root()}"
    let cacheDir = path_join(tmp, ".cache/daslang/module_cache")
    write_ballast_roots(tmp, ["ev_a", "ev_b", "ev_c", "ev_d"])
    var out : string
    t |> success(run_child_reported(t, "evict a", "{base} {path_join(tmp, "ev_a.das")}", out,
            "MARK_ev_a"),
        "the first root writes its record")
    let one = record_size_in(cacheDir, "ev_a")
    t |> success(one > 0ul && 2ul * one <= 1048576ul && 3ul * one > 1048576ul, "a record ({one} bytes) sizes so that two fit the 1 MB limit and three do not - retune the fixture's ballast requires if daslib or the stream format moved")
    sleep(1100u)    //! past the mtime's one-second grain, so the records order by age
    t |> success(run_child_reported(t, "evict b", "{base} {path_join(tmp, "ev_b.das")}", out,
            "MARK_ev_b"),
        "the second root writes its record")
    sleep(1100u)
    t |> success(run_child_reported(t, "evict c", "{base} {path_join(tmp, "ev_c.das")}", out,
            "MARK_ev_c"),
        "the third root writes its record")
    t |> equal(records_in(cacheDir, "ev_a"), 0, "the oldest record went when the third pushed the directory past the limit")
    t |> equal(records_in(cacheDir, "ev_b"), 1, "the middle record stays")
    t |> equal(records_in(cacheDir, "ev_c"), 1, "the record just written stays")
    sleep(1100u)
    t |> success(run_child_reported(t, "evict b warm", "{base} {path_join(tmp, "ev_b.das")}", out,
            "MARK_ev_b"),
        "a warm run reads the second record")
    sleep(1100u)
    t |> success(run_child_reported(t, "evict d", "{base} {path_join(tmp, "ev_d.das")}", out,
            "MARK_ev_d"),
        "a fourth root writes its record")
    t |> equal(records_in(cacheDir, "ev_b"), 1, "the record the warm run read counted as fresh and survived")
    t |> equal(records_in(cacheDir, "ev_c"), 0, "the record no run touched since was the oldest and went")
    t |> equal(records_in(cacheDir, "ev_d"), 1, "the record just written stays")
    let explicitDir = path_join(tmp, "explicit")
    for (stem in ["ev_a", "ev_b", "ev_c"]) {
        let cachePath = path_join(explicitDir, "{stem}.dascache")
        let script = path_join(tmp, "{stem}.das")
        t |> success(run_child_reported(t, "explicit {stem}",
                "{base} -module-cache {cachePath} {script}", out, "ser: wrote"),
            "an explicit cache writes under the limit too")
    }
    var explicitFiles = 0
    fio::dir(explicitDir) $(name) {
        if (name |> ends_with(".dascache")) {
            explicitFiles++
        }
    }
    t |> equal(explicitFiles, 3, "an explicit -module-cache directory is never pruned")
    explicit_inside_is_never_pruned(t, base, cacheDir, tmp)
    var err : string
    rmdir_rec(tmp, err)
}

[test(description = "The default module cache in the folder DAS_MODULE_CACHE_DIR names holds at most DAS_MODULE_CACHE_LIMIT megabytes and evicts its oldest record first, keeping the one just written", timeout = 1200)]
def test_named_folder_evicts_to_the_limit(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_evict_named", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    write_ballast_roots(tmp, ["ev_a", "ev_b", "ev_c"])
    let namedDir = path_join(tmp, "named")
    let limit = env_prefix("DAS_MODULE_CACHE_LIMIT=1")
    let named = env_prefix("DAS_MODULE_CACHE_DIR={namedDir}")
    let exe = get_full_file_name(das_exe())
    let base = "{enter_dir(tmp)} {limit} {named} {exe} -dasroot {get_das_root()}"
    var out : string
    for (stem in ["ev_a", "ev_b", "ev_c"]) {
        sleep(1100u)
        let script = path_join(tmp, "{stem}.das")
        t |> success(run_child_reported(t, "named {stem}", "{base} {script}", out, "MARK_{stem}"),
            "a root writes its record under the named folder")
    }
    t |> equal(records_in(namedDir, "ev_a"), 0,
        "the named folder drops its oldest record past the limit")
    t |> equal(records_in(namedDir, "ev_b"), 1, "the middle record stays")
    t |> equal(records_in(namedDir, "ev_c"), 1, "the record just written stays")
    var err : string
    rmdir_rec(tmp, err)
}

let KEY_PROBE_DESCRIPTOR = "options gen2
require daslib/fio
[export]
def initialize(project_path : string) \{
    let artifact = \"\{project_path\}/key_probe.shared_module\"
    register_dynamic_module(artifact, \"Module_KeyProbe\")
\}
"

def set_mtime_year(t : T?; path : string; year : int) {
    var err : string
    let set = set_mtime(path, mktime(year, 1, 1, 0, 0, 0), err)
    t |> success(set, "set_mtime {base_name(path)}: {err}")
}

struct ChildRun {
    cmd : string
    cacheDir : string
}

def expect_key_records(t : T?; child : ChildRun; totalAfter : int; why : string) {
    var out : string
    let ran = run_child_reported(t, why, child.cmd, out, "MARK_key_bin")
    t |> success(ran, "the run executes: {why}")
    t |> equal(records_in(child.cacheDir, "key_bin"), totalAfter, why)
}

//! `artifact` is no shared module, so its row never loads and stays
//! pending
def check_pending_module_keys(t : T?; child : ChildRun; artifact : string) {
    expect_key_records(t, child, 1, "the first run writes one record")
    expect_key_records(t, child, 1, "an unchanged tree keys the same record")
    fwrite(artifact, "one")
    set_mtime_year(t, artifact, 2020)
    expect_key_records(t, child, 2, "an artifact that appeared keys a second record")
    fwrite(artifact, "three")
    set_mtime_year(t, artifact, 2020)
    expect_key_records(t, child, 3, "another size at the same mtime keys a third")
    set_mtime_year(t, artifact, 2021)
    expect_key_records(t, child, 4, "the same size at another mtime keys a fourth")
    expect_key_records(t, child, 4, "an unchanged artifact keys the record it wrote")
}

//! `-ignore-manifest` compiles the descriptor on every run, so the
//! run registers the module; without it the second run replays the
//! manifest and defers the module. No pending row may have its file
//! on disk here: the scan would load every deferred module
def check_loaded_module_keys(t : T?; enter, exe, root, script, cacheDir : string) {
    let modDir = copy_module(root, "dasPUGIXML", ["dasModulePUGIXML"])
    let artifactName = "dasModulePUGIXML{shared_module_extension()}"
    let artifact = path_join(modDir, artifactName)
    if (!stat(artifact).is_valid) {
        to_log(LOG_INFO, "no pugixml shared module here: the loaded-module arm did not run\n")
        return
    }
    let host = "{enter} {exe}"
    let args = "-ignore-manifest -dasroot {root} {script}"
    var traced : string
    let tracedRan = run_child_reported(t, "traced load",
        "{enter} {trace_prefix()}{exe} {args}", traced, "MARK_key_bin")
    let loaded = tracedRan && find(traced, "{artifactName} : loaded") >= 0
    t |> success(loaded, "the copied pugixml module loads:\n{traced}")
    return if (!loaded)
    let registered = ChildRun(cmd = "{host} {args}", cacheDir = cacheDir)
    var total = records_in(cacheDir, "key_bin") + 1
    expect_key_records(t, registered, total, "a module this run registered keys a record")
    set_mtime_year(t, artifact, 2030)
    total++
    expect_key_records(t, registered, total, "a registered module with another mtime keys its own")
    let replayed = ChildRun(cmd = "{host} -dasroot {root} {script}", cacheDir = cacheDir)
    total++
    expect_key_records(t, replayed, total, "the run that writes the manifest keys a record")
    expect_key_records(t, replayed, total, "a module the replay deferred keys the same record")
    var replay : string
    let replayRan = run_child_reported(t, "traced replay",
        "{enter} {trace_prefix()}{exe} -dasroot {root} {script}", replay, "MARK_key_bin")
    let deferred = replayRan && find(replay, ", deferred 1)") >= 0
    t |> success(deferred, "the replay defers the pugixml module:\n{replay}")
    total++
    set_mtime_year(t, artifact, 2031)
    total++
    expect_key_records(t, replayed, total, "a deferred module with another mtime keys its own")
}

[test(description = "The default cache keys on every shared module the scan registered: an artifact that appears, or whose size or mtime changed, compiles into a record of its own, whether its module is pending, registered or deferred", timeout = 1200)]
def test_default_cache_keys_on_shared_modules(t : T?) {
    if (aot_host_skips(t)) return
    var terr : string
    let tmp = create_temp_directory("das_mc_binaries", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let root = path_join(tmp, "root")
    copy_tree_daslib(root)
    let modDir = path_join(root, "modules/key_probe")
    mkdir_rec(modDir, terr)
    fwrite(path_join(modDir, ".das_module"), KEY_PROBE_DESCRIPTOR)
    let script = path_join(tmp, "key_bin.das")
    fwrite(script, "options gen2\n[export]\ndef main \{\n    print(\"MARK_key_bin\\n\")\n\}\n")
    let cacheDir = path_join(tmp, ".cache/daslang/module_cache")
    let enter = enter_dir(tmp)
    let exe = get_full_file_name(das_exe())
    let pending = ChildRun(cmd = "{enter} {exe} -dasroot {root} {script}", cacheDir = cacheDir)
    let pendingArtifact = path_join(modDir, "key_probe{shared_module_extension()}")
    check_pending_module_keys(t, pending, pendingArtifact)
    remove(pendingArtifact)
    if (das_is_dll_build()) {
        check_loaded_module_keys(t, enter, exe, root, script, cacheDir)
    }
    var err : string
    rmdir_rec(tmp, err)
}

[test(description = "The default cache keys on a statically linked daslang's own file: a copy of it whose mtime changed compiles the script into a record of its own", timeout = 1200)]
def test_default_cache_keys_on_static_host(t : T?) {
    if (aot_host_skips(t)) return
    if (das_is_dll_build()) {
        t |> skip("a daslang built as a DLL keys on its libraries: utils/daslang/tests")
        return
    }
    var terr : string
    let tmp = create_temp_directory("das_mc_static_host", terr)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {terr}")
        return
    }
    let exe = path_join(tmp, base_name(das_exe()))
    let copied = copy_file(get_full_file_name(das_exe()), exe, true, terr)
    t |> success(copied, "copied the host: {terr}")
    let script = path_join(tmp, "key_bin.das")
    fwrite(script, "options gen2\n[export]\ndef main \{\n    print(\"MARK_key_bin\\n\")\n\}\n")
    let child = ChildRun(cmd = "{enter_dir(tmp)} {exe} -dasroot {get_das_root()} {script}",
        cacheDir = path_join(tmp, ".cache/daslang/module_cache"))
    expect_key_records(t, child, 1, "the first run writes one record")
    expect_key_records(t, child, 1, "an unchanged host keys the same record")
    set_mtime_year(t, exe, 2020)
    expect_key_records(t, child, 2, "the host with another mtime keys a record of its own")
    var err : string
    rmdir_rec(tmp, err)
}
