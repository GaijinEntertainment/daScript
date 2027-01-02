options gen2
options indenting = 4

require _lint_child public
require _lint_cli

require strings
require daslib/fio
require daslib/lint_config
require daslib/style_lint
require daslib/command_line   // get_das_exe

//! A tree of three files: `a.das` requires the module `b.das`, `c.das` carries a LINT003 finding
def private build_cache_tree(name : string) : string {
    let root = path_join(test_temp_dir(), name)
    mkdir_rec(root)
    plant(root, "b.das", "options gen2\n\nmodule b public\n\ndef public twice(x : int) : int => x * 2\n")
    plant(root, "a.das", "options gen2\n\nrequire b\n\n[export]\ndef main \{\n    print(\"\{twice(2)\}\\n\")\n\}\n")
    plant(root, "c.das", "options gen2\n\n[export]\ndef main \{\n    var x = 13\n    print(\"\{x\}\\n\")\n\}\n")
    return root
}

[test(description = "the result cache serves unchanged clean files and never a file with findings, and misses on an edited module, config path, host module set, lint version or --no-cache", timeout = 1200)]
def test_lint_result_cache(t : T?) {
    t |> run("a second run takes clean files from the cache, never a file with findings") @(t : T?) {
        let root = build_cache_tree("repeat")
        let first = run_lint(root, [], [])
        t |> equal(status_of(first, root, "a.das"), "PASS", "a cold run lints\n{first}")
        let second = run_lint(root, [], [])
        t |> equal(status_of(second, root, "a.das"), "CACHED", "an unchanged clean file is a hit\n{second}")
        t |> equal(status_of(second, root, "c.das"), "WARN", "a file with findings is linted every run\n{second}")
    }
    t |> run("an edit to a required module re-lints its users") @(t : T?) {
        let root = build_cache_tree("edit")
        run_lint(root, [], [])
        plant(root, "b.das", "options gen2\n\nmodule b public\n\ndef public twice(x : int) : int => x + x\n")
        let out = run_lint(root, [], [])
        t |> equal(status_of(out, root, "a.das"), "PASS", "the require graph changed\n{out}")
        t |> equal(entry_count(root), 2, "a re-lint rewrites the file's entry in place: one per clean file")
    }
    t |> run("a run under another config path misses and overwrites the entry, never adds one") @(t : T?) {
        let root = build_cache_tree("config")
        plant(root, "alt.lint_config", fread("{get_das_root()}/.lint_config"))
        run_lint(root, [], [])
        set_env_variable("DAS_LINT_CONFIG_PATH", path_join(root, "alt.lint_config"))
        let out = run_lint(root, [], [])
        set_env_variable("DAS_LINT_CONFIG_PATH", "")
        t |> equal(status_of(out, root, "a.das"), "PASS", "the config path is part of the entry\n{out}")
        t |> equal(entry_count(root), 2, "one entry per clean file, whatever ran before")
    }
    t |> run("a host started without a module misses the entry a host with it wrote") @(t : T?) {
        let root = build_cache_tree("modules")
        run_lint(root, [], [])
        let out = run_lint(root, [], ["--disable-module", "dasSQLITE"])
        t |> equal(status_of(out, root, "a.das"), "PASS",
            "the host's disabled-module set is part of the entry\n{out}")
        t |> equal(entry_count(root), 2, "one entry per clean file, whatever host ran before")
        let again = run_lint(root, [], ["--disable-module", "dasSQLITE"])
        t |> equal(status_of(again, root, "a.das"), "CACHED", "the same host set is a hit\n{again}")
    }
    t |> run("a cache another lint version wrote is emptied, then refilled") @(t : T?) {
        let root = build_cache_tree("version")
        run_lint(root, [], [])
        let stamp = path_join(path_join(root, "cache"), "lint_hash.txt")
        let current = fread(stamp)
        t |> success(!empty(current), "a run records the lint tool's semantic hash")
        plant(path_join(root, "cache"), "lint_hash.txt", "older")
        let out = run_lint(root, [], [])
        t |> equal(status_of(out, root, "a.das"), "PASS", "nothing survives a version change\n{out}")
        t |> equal(fread(stamp), current, "the new version's hash is recorded")
        t |> equal(entry_count(root), 2, "one entry per clean file")
    }
    t |> run("a version change removes the entries and the stamp, nothing else") @(t : T?) {
        let root = build_cache_tree("foreign")
        let cache = path_join(root, "cache")
        mkdir_rec(cache)
        plant(cache, "keep.txt", "not a lint entry")
        plant(cache, "0xb8dba33ea09a874b", "an entry")
        plant(cache, "0xzz", "not an entry either")
        reset_lint_cache_in(cache, "v1")
        t |> success(!stat(path_join(cache, "0xb8dba33ea09a874b")).is_valid, "the entry goes")
        t |> success(stat(path_join(cache, "keep.txt")).is_valid, "a foreign file stays")
        t |> success(stat(path_join(cache, "0xzz")).is_valid, "so does a near miss")
        t |> equal(fread(path_join(cache, "lint_hash.txt")), "v1", "and the stamp is written")
        reset_lint_cache_in(cache, "v1")
        t |> success(stat(path_join(cache, "keep.txt")).is_valid, "a match touches nothing")
        t |> success(is_lint_cache_entry("0x0") && !is_lint_cache_entry("0x")
                     && !is_lint_cache_entry("lint_hash.txt"), "the entry shape")
    }
    t |> run("--no-cache lints every file") @(t : T?) {
        let root = build_cache_tree("off")
        run_lint(root, [], [])
        let out = run_lint(root, ["--no-cache"], [])
        t |> equal(status_of(out, root, "a.das"), "PASS", "the cache is not read\n{out}")
    }
}

[test(description = "a cache file replaced under a lint that has it open still reads whole, and no temporary stays behind")]
def test_lint_cache_file_replaced_whole(t : T?) {
    t |> run("a reader of the stamp or an entry gets the old text whole") @(t : T?) {
        let cache = path_join(test_temp_dir(), "replace")
        mkdir_rec(cache)
        for (name in ["lint_hash.txt", "0x1"]) {
            let path = path_join(cache, name)
            t |> success(publish_lint_cache_file(path, "old"), "{name} is written")
            var seen = ""
            fopen(path, "rb") $(f) {
                publish_lint_cache_file(path, "newer")
                seen = fread(f)
            }
            t |> equal(seen, "old", "{name} is never rewritten under its reader")
            t |> success(publish_lint_cache_file(path, "newer"),
                "{name} is replaced once nobody holds it")
            t |> equal(fread(path), "newer", "and holds the new text")
        }
        dir(cache) $(name) {
            t |> success(!ends_with(name, ".tmp"), "{name} is left behind")
        }
    }
}

[test(description = "an entry another lint version wrote is never a hit, even under the current stamp", timeout = 1200)]
def test_lint_cache_entry_names_its_version(t : T?) {
    t |> run("an entry of another version is linted again and replaced") @(t : T?) {
        let root = build_cache_tree("entry_version")
        let cache = path_join(root, "cache")
        run_lint(root, [], [])
        let version = fread(path_join(cache, "lint_hash.txt"))
        var entries : array<string>
        dir(cache) $(name) {
            entries |> push(name) if (is_lint_cache_entry(name))
        }
        t |> equal(length(entries), 2, "one entry per clean file")
        for (name in entries) {
            let text = fread(path_join(cache, name))
            t |> success(starts_with(text, "version {version} "), "it names its writer\n{text}")
            plant(cache, name, replace(text, "version {version} ", "version older "))
        }
        let out = run_lint(root, [], [])
        t |> equal(status_of(out, root, "a.das"), "PASS",
            "another version's entry is not read\n{out}")
        let again = run_lint(root, [], [])
        t |> equal(status_of(again, root, "a.das"), "CACHED", "its own entry is\n{again}")
    }
}

[test(description = "a cache temporary is created only where no file stands, so two writers never share one")]
def test_lint_cache_temporary_is_exclusive(t : T?) {
    t |> run("the second writer of one name is refused and the first text stays") @(t : T?) {
        let path = path_join(test_temp_dir(), "exclusive.tmp")
        t |> success(create_lint_cache_file(path, "first"), "a free name is taken")
        t |> success(!create_lint_cache_file(path, "second"), "a taken name is refused")
        t |> equal(fread(path), "first", "and its text is left alone")
    }
}

//! a program whose `main` is a lint entry, `globals` above it
def private lint_entry_program(globals : string) : string {
    return ("options gen2\nrequire daslib/lint_config\n\n{globals}\n\n"
        + "[export, lint_tool_entry]\ndef main() \{\n"
        + "    print(\"value \{lint_tool_version\}\\n\")\n\}\n")
}

[test(description = "[lint_tool_entry] writes only its own module's uint64 var, else refuses", timeout = 1200)]
def test_lint_tool_entry_checks_its_global(t : T?) {
    let root = path_join(test_temp_dir(), "entry_global")
    mkdir_rec(root)
    plant(root, "shown.das",
        "options gen2\nmodule shown public\nvar public lint_tool_version = 7ul\n")
    plant(root, "hidden.das",
        "options gen2\nmodule hidden public\nvar private lint_tool_version = 7ul\n"
        + "[export]\ndef public bump() : uint64 \{\n    return ++lint_tool_version\n\}\n")
    let refused = [
        "var lint_tool_version = 1.0lf",
        "let lint_tool_version = 1ul",
        "require shown",
        "require hidden\nvar lint_tool_version = 0ul"
    ]
    for (globals, i in refused, count()) {
        t |> run("refused: {globals}") @(t : T?) {
            let script = "refused_{i}.das"
            plant(root, script, lint_entry_program(globals))
            var out : string
            let rc = run_and_capture([get_das_exe(), "-dasroot", get_das_root(),
                path_join(root, script), "--", "--no-cache"], out)
            t |> success(rc != 0, "the program does not run\n{out}")
            let told = find(out, "[lint_tool_entry] needs one global") >= 0
            t |> success(told, "and is told why\n{out}")
        }
    }
    t |> run("a uint64 var receives the version") @(t : T?) {
        plant(root, "taken.das", lint_entry_program("var lint_tool_version = 0ul"))
        var out : string
        let rc = run_and_capture([get_das_exe(), "-dasroot", get_das_root(),
            path_join(root, "taken.das"), "--", "--no-cache"], out)
        t |> equal(rc, 0, out)
        t |> success(find(out, "value 0x") >= 0 && find(out, "value 0x0\n") < 0, out)
    }
}

[test(description = "a standalone lint started by bare name versions by its exe file", timeout = 1200)]
def test_standalone_lint_from_path(t : T?) {
    let exe = lint_exe()
    if (empty(exe)) {
        t |> skip("no fresh bin/das-lint.exe here - build check_standalone_exes")
        return
    }
    let root = build_cache_tree("bare_name")
    let windows = get_platform_name() == "windows"
    let path = get_env_variable("PATH")
    set_env_variable("PATH", "{dir_name(exe)}{windows ? ";" : ":"}{path}")
    var out : string
    let rc = run_and_capture([base_name(exe), root, "--cache-dir", path_join(root, "cache")], out)
    set_env_variable("PATH", path)
    t |> success(rc != -1, "the bare name starts")
    let stamp = fread(path_join(path_join(root, "cache"), "lint_hash.txt"))
    let st = stat(exe)
    t |> equal(stamp, "exe {st.size} {int64(st.mtime)}", "the stamp names the file\n{out}")
}

//! A tree of five files over one shared module: `a.das` and `c.das`
//! require the shared `b.das`, `sub/e.das` requires it by file path,
//! `c.das` carries a LINT003 finding, `d.das` requires only a builtin
//! module; the directory walk visits `a` before `b`, so the require
//! order has to move `b` ahead
def private build_shared_tree(name : string) : string {
    let root = path_join(test_temp_dir(), name)
    mkdir_rec(root)
    plant(root, "b.das", "options gen2\n\nmodule b shared public\n\n" +
        "def public twice(x : int) : int => x * 2\n")
    plant(root, "a.das", "options gen2\n\nrequire b\n\n[export]\ndef main \{\n" +
        "    print(\"\{twice(2)\}\\n\")\n\}\n")
    plant(root, "c.das", "options gen2\n\nrequire b public\n\n[export]\ndef main \{\n" +
        "    var x = twice(13)\n    print(\"\{x\}\\n\")\n\}\n")
    plant(root, "d.das", "options gen2\n\nrequire strings\n\n[export]\ndef main \{\n" +
        "    print(\"\{to_upper(\"d\")\}\\n\")\n\}\n")
    mkdir_rec(path_join(root, "sub"))
    plant(path_join(root, "sub"), "e.das", "options gen2\n\nrequire ../b.das\n\n[export]\n" +
        "def main \{\n    print(\"\{twice(3)\}\\n\")\n\}\n")
    return root
}

//! the promoted-module count on a file's status line, -1 where the
//! line carries none
def private promoted_of(out, root, file : string) : int {
    var line = ""
    return -1 if (line_of(out, root, file, ["PASS ", "WARN "], line) < 0)
    let at = find(line, "(promoted ")
    return at < 0 ? -1 : to_int(slice(line, at + 10, find(line, ")", at)))
}

//! the position of `file`'s "checking" line in the run's output, -1
//! when the run never reached it
def private checked_at(out, root, file : string) : int {
    var line = ""
    return line_of(out, root, file, ["checking "], line)
}

def private run_lint(root : string; extra : array<string>) : string => run_lint(root, extra, [])

[test(description = "lint shares modules across a run without changing any file status, lints a module ahead of its users, honors --exclude, and shares inside each parallel worker", timeout = 1200)]
def test_lint_shared_modules(t : T?) {
    t |> run("a run reads as one without sharing, counts its promoted modules, caches") @(t : T?) {
        let root = build_shared_tree("same")
        let plain = run_lint(root, ["--no-cache", "--no-shared-modules"])
        let pooled = run_lint(root, [])
        for (file in ["a.das", "b.das", "c.das", "d.das"]) {
            t |> equal(status_of(pooled, root, file), status_of(plain, root, file),
                "{file} reads alike\nplain:\n{plain}\nshared:\n{pooled}")
        }
        t |> equal(status_of(pooled, root, "c.das"), "WARN", "the finding survives\n{pooled}")
        t |> success(find(pooled, "LINT003") >= 0, "the finding is the same rule\n{pooled}")
        t |> equal(entry_count(root), 4, "the clean files' entries land: a, b, d and sub/e")
        let again = run_lint(root, [])
        t |> equal(status_of(again, root, "a.das"), "CACHED", "a clean file is a hit\n{again}")
        t |> equal(status_of(again, root, "c.das"), "WARN", "a finding lints every run\n{again}")
        let d_took = promoted_of(pooled, root, "d.das")
        t |> equal(d_took, 0, "d.das requires none of the set; builtin counts nothing\n{pooled}")
        t |> success(promoted_of(pooled, root, "a.das") > d_took,
            "a.das's compile took its module promoted from the process\n{pooled}")
        t |> success(promoted_of(pooled, root, "c.das") > d_took,
            "c.das's compile took its module promoted from the process\n{pooled}")
        t |> equal(promoted_of(plain, root, "a.das"), -1, "no sharing, no count\n{plain}")
    }
    t |> run("a module lints ahead of the files that require it") @(t : T?) {
        let root = build_shared_tree("order")
        let pooled = run_lint(root, [])
        let b_at = checked_at(pooled, root, "b.das")
        t |> success(b_at >= 0, "b.das was linted\n{pooled}")
        t |> success(b_at < checked_at(pooled, root, "a.das"), "b.das before a.das\n{pooled}")
        t |> success(b_at < checked_at(pooled, root, "c.das"), "b.das before c.das\n{pooled}")
        t |> success(b_at < checked_at(pooled, root, "sub/e.das"),
            "b.das before sub/e.das, which requires it by file path\n{pooled}")
        t |> equal(status_of(pooled, root, "sub/e.das"), "PASS", "the file-path require\n{pooled}")
        t |> equal(status_of(pooled, root, "b.das"), "PASS",
            "the module lints clean after its users' compiles promote it\n{pooled}")
    }
    t |> run("--exclude leaves a folder out of the walk") @(t : T?) {
        let root = build_shared_tree("exclude")
        mkdir_rec(path_join(root, "skip"))
        plant(path_join(root, "skip"), "e.das", "options gen2\n\n[export]\ndef main \{\n" +
            "    var x = 13\n    print(\"\{x\}\\n\")\n\}\n")
        let walked = run_lint(root, ["--no-cache"])
        t |> equal(status_of(walked, root, "skip/e.das"), "WARN", "the finding is seen\n{walked}")
        let left_out = run_lint(root, ["--no-cache", "--exclude", path_join(root, "skip")])
        t |> equal(status_of(left_out, root, "skip/e.das"), "?", "never linted\n{left_out}")
        t |> equal(status_of(left_out, root, "c.das"), "WARN", "the rest lints\n{left_out}")
    }
    t |> run("a parallel run shares inside each worker") @(t : T?) {
        let root = path_join(test_temp_dir(), "wide")
        mkdir_rec(root)
        plant(root, "b.das", "options gen2\n\nmodule b shared public\n\n" +
            "def public twice(x : int) : int => x * 2\n")
        for (i in range(16)) {   // past the floor below which a run stays serial
            plant(root, "a{i}.das", "options gen2\n\nrequire b\n\n[export]\ndef main \{\n" +
                "    print(\"\{twice({i})\}\\n\")\n\}\n")
        }
        let out = run_lint(root, ["--no-cache", "--workers", "2"])
        t |> equal(status_of(out, root, "b.das"), "PASS", "the module in its worker\n{out}")
        for (i in range(16)) {
            t |> equal(status_of(out, root, "a{i}.das"), "PASS", "a{i}.das in its worker\n{out}")
            t |> success(promoted_of(out, root, "a{i}.das") >= 1,
                "a{i}.das's compile took its module promoted from its worker's process\n{out}")
        }
    }
}

[test(description = "a file that requires its own module under a name a shared module of the run holds lints as it does without sharing, cold cache and warm: the runner lints it again without sharing", timeout = 1200)]
def test_lint_sharing_keeps_a_twin_module(t : T?) {
    let root = build_shared_tree("shared_name")
    let twin = path_join(root, "twin")
    mkdir_rec(twin)
    plant(twin, "b.das", "options gen2\n\nmodule b public\n\n" +
        "def public thrice(x : int) : int => x * 3\n")
    plant(twin, "f.das", "options gen2\n\nrequire b\n\n[export]\ndef main \{\n" +
        "    print(\"\{thrice(2)\}\\n\")\n\}\n")
    let pooled = run_lint(root, ["--no-cache"])
    t |> equal(status_of(pooled, root, "twin/f.das"), "PASS", "its own b, not the run's\n{pooled}")
    t |> success(promoted_of(pooled, root, "a.das") > 0, "the run shares b\n{pooled}")
    t |> equal(promoted_of(pooled, root, "twin/f.das"), 0, "linted without sharing\n{pooled}")
    t |> success(find(pooled, "several modules with the same name") < 0, pooled)
    let stored = run_lint(root, ["--no-shared-modules"])
    t |> equal(status_of(stored, root, "twin/f.das"), "PASS", "the entry lands\n{stored}")
    let warm = run_lint(root, [])
    t |> equal(status_of(warm, root, "c.das"), "WARN", "c.das compiles and shares b\n{warm}")
    t |> equal(status_of(warm, root, "twin/f.das"), "CACHED", "the entry stands\n{warm}")
}

def match_rules(x : int; blk : block<(r : int) : void>) {
    invoke(blk, x)
}

def call_named_match(x : int) : string {
    var res = ""
    match_rules(x) $(r) {
        if (r == 3) {
            res = "three"
        }
    }
    return res
}

[test(description = "--cop name=value sets that CodeOfPolicies field for every compile: with no_aliasing=true an assignment whose value reads its own target fails, the same value through a local and a file with options no_aliasing = false pass, without it the file passes, and an unknown field is an error", timeout = 1200)]
def test_lint_cop_override(t : T?) {
    let root = path_join(test_temp_dir(), "cop_override")
    mkdir_rec(root)
    let pair = "struct Pair \{\n    a : int\n    b : int\n\}\n\n"
    let open_main = "[export]\ndef main \{\n    var p = Pair(a = 1, b = 2)\n"
    let close_main = "    print(\"\{p.a\}\\n\")\n\}\n"
    let swapped = "{open_main}    p = Pair(a = p.b, b = p.a)\n{close_main}"
    let through_local = "{open_main}    let q = Pair(a = p.b, b = p.a)\n    p = q\n{close_main}"
    plant(root, "aliases.das", "options gen2\n\n{pair}{swapped}")
    plant(root, "opted_out.das", "options gen2\noptions no_aliasing = false\n\n{pair}{swapped}")
    plant(root, "local_first.das", "options gen2\n\n{pair}{through_local}")
    let plain = run_lint(root, [], [])
    t |> equal(status_of(plain, root, "aliases.das"), "PASS", "no override, no check\n{plain}")
    let out = run_lint(root, ["--cop", "no_aliasing=true"], [])
    t |> equal(status_of(out, root, "aliases.das"), "FAIL",
        "the struct reads p while it is built into p\n{out}")
    t |> success(find(out, "30151") >= 0, "the failure is the aliasing error\n{out}")
    t |> equal(status_of(out, root, "local_first.das"), "PASS", "a local breaks the alias\n{out}")
    t |> equal(status_of(out, root, "opted_out.das"), "PASS", "the file's own option wins\n{out}")
    var bad : string
    var no_host : array<string>
    var after <- [root, "--cop", "no_such_policy=true"]
    let rc = run_and_capture(lint_cli_argv(no_host, after), bad)
    t |> equal(rc, 1, "an unknown field stops the run\n{bad}")
    t |> success(find(bad, "error: --cop no_such_policy=true") >= 0,
        "an unknown field is refused\n{bad}")
}

[test(description = "LINT037 passes a compiler option and an option the linted module registers itself, reports a misspelled one, and leaves no AST node behind in the runner: a clean tree exits 0", timeout = 1200)]
def test_lint_option_reads(t : T?) {
    let root = path_join(test_temp_dir(), "option_reads")
    mkdir_rec(root)
    let head = "options gen2\nmodule m public\nrequire daslib/ast_boost\n\n"
    let read = "def public reads(p : ProgramPtr) : bool =>\n    p._options |> find_arg("
    let tail = ") ?as tBool ?? false\n"
    let register = ("[_macro, macro_function]\ndef register \{\n" +
        "    if (is_compiling_macros_in_module(\"m\")) \{\n" +
        "        this_module() |> add_module_option(\"my_own\", Type.tBool)\n    \}\n\}\n\n")
    plant(root, "known.das", "{head}{read}\"no_aot\"{tail}")
    // the module lints itself while it compiles, before `register` runs
    plant(root, "registers.das", "{head}require daslib/lint\n\n{register}{read}\"my_own\"{tail}")
    var output : string
    let no_host : array<string>
    let rc = run_and_capture(lint_cli_argv(no_host, [root, "--no-cache"]), output)
    t |> equal(status_of(output, root, "known.das"), "PASS", "a compiler option\n{output}")
    t |> equal(status_of(output, root, "registers.das"), "PASS",
        "the module's own option\n{output}")
    t |> equal(rc, 0, "a clean run exits 0\n{output}")
    plant(root, "misspelled.das", "{head}{read}\"no_aott\"{tail}")
    let bad = run_lint(root, ["--no-cache"], [])
    t |> equal(status_of(bad, root, "misspelled.das"), "WARN", "no such option\n{bad}")
    t |> success(find(bad, "LINT037: `no_aott`") >= 0, "the finding names the option\n{bad}")
}

[test(description = "STYLE044 does not treat a call whose name merely contains match as a match head")]
def test_a_call_named_like_match_is_no_match_head(t : T?) {
    t |> equal(call_named_match(3), "three")
}

//! A host project that gives the lint a style rule module whose only
//! rule panics on every `return`; the path of the project file
def private plant_panicking_style_rules(dir : string) : string {
    let rules = to_generic_path(path_join(dir, "style_lint_that_panics.das"))
    plant(dir, "style_lint_that_panics.das",
        "options gen2\n\nmodule style_lint shared private\n\n" +
        "require daslib/ast_boost public\nrequire daslib/lint_config public\n\n" +
        "class PanicsOnReturn : AstVisitor \{\n" +
        "    def override preVisitExprReturn(expr : ExprReturn?) : void \{\n" +
        "        panic(\"planted rule panic\")\n    \}\n\}\n\n" +
        "def public style_lint_collect_issues(prog : ProgramPtr; var issues : array<LintIssue>;\n" +
        "                                     disabled_codes, enabled_codes : table<string>;\n" +
        "                                     comment_hygiene : bool = false) : int \{\n" +
        "    var rule = new PanicsOnReturn()\n" +
        "    make_visitor(*rule) $(adapter) \{\n        visit(prog, adapter)\n    \}\n" +
        "    unsafe \{\n        delete rule\n    \}\n    return 0\n\}\n")
    plant(dir, "host.das_project",
        "options gen2\n\ntypedef module_info = tuple<string; string; string> const\n\n" +
        "[export]\ndef module_get(req, from : string) : module_info \{\n" +
        "    if (req == \"daslib/style_lint\") return (\"style_lint\", \"{rules}\", \"\")\n" +
        "    return (\"\", \"\", \"\")\n\}\n")
    return path_join(dir, "host.das_project")
}

[test(description = "a file on which a rule panics prints FAIL with the panic and the findings of the other rules, the run exits 1, and the file is never recorded in the cache", timeout = 1200)]
def test_lint_fails_a_file_on_a_rule_panic(t : T?) {
    let base = path_join(test_temp_dir(), "rule_panic")
    let root = path_join(base, "src")
    mkdir_rec(root)
    let host <- ["-project", plant_panicking_style_rules(base)]
    plant(root, "one.das", "options gen2\n\ndef one() : int \{\n    return 1\n\}\n\n" +
        "[export]\ndef main \{\n    var x = 13\n    print(\"\{x + one()\}\\n\")\n\}\n")
    plant(root, "clean.das", "options gen2\n\ndef two() : int \{\n    return 2\n\}\n\n" +
        "[export]\ndef main \{\n    print(\"\{two()\}\\n\")\n\}\n")
    let first = run_lint(root, [], host)
    t |> equal(status_of(first, root, "one.das"), "FAIL", "the rule panicked\n{first}")
    t |> success(find(first, "planted rule panic") >= 0, "the panic is printed\n{first}")
    t |> success(find(first, "LINT003") >= 0, "so is what the other rules found\n{first}")
    let second = run_lint(root, [], host)
    t |> equal(status_of(second, root, "clean.das"), "FAIL",
        "a panic alone keeps a file out of the cache\n{second}")
    var output : string
    let rc = run_and_capture(lint_cli_argv(host, [root, "--no-cache"], false), output)
    t |> equal(rc, 1, "a panic fails the run\n{output}")
}
