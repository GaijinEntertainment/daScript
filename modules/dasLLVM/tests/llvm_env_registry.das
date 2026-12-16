options gen2

require dastest/testing_boost public
require daslib/jit_env
require daslib/fio
require strings
require daslib/strings_boost

// Keeps ENVIRONMENT.md and the [EnvConfig] declarations honest:
// dasLLVM code may not read the environment outside
// daslib/jit_env.das — JIT knobs are g_env_jit fields, tune knobs go
// through the live-read env_value_of/env_is_set (the set-then-latch
// contract), and every literal name must be declared. The scanners
// and marker lists are daslib/env_registry's; this file supplies the
// roots.

let STRICT_ROOTS = [
    "modules/dasLLVM", "daslib/tune.das", "daslib/cpu_class.das", "daslib/jit_cli.das",
    "daslib/jit_env.das"
]

// The declarations themselves name every knob but read none of them; the test names them all.
let SKIP_FILES = [
    "jit_env.das",
    "llvm_env_registry.das"
]

[test(description = "no dasLLVM source outside daslib/jit_env.das reads the environment raw")]
def test_no_env_reads_outside_the_declarations(t : T?) {
    t |> run("dasLLVM reads knobs as g_env_jit fields or the sanctioned live-read helpers") @(t : T?) {
        var offenders <- scan_env_raw_reads(STRICT_ROOTS, SKIP_FILES)
        t |> success(empty(offenders),
            ("raw environment read(s) outside daslib/jit_env.das: {join(offenders, "; ")} - " +
                "declare the knob as an [EnvConfig] field; read g_env_jit (or env_value_of/" +
                "env_is_set for the live-read tune knobs)"))
        delete offenders
    }
}

[test(description = "every environment variable dasLLVM reads or arms has an [EnvConfig] declaration, over a walk that visits more than 40 files")]
def test_every_env_read_is_declared(t : T?) {
    t |> run("every environment variable read or armed anywhere has a declaration") @(t : T?) {
        var used : table<string>
        let files_scanned = scan_env_used_names(STRICT_ROOTS, SKIP_FILES, used)
        t |> success(files_scanned > 40, "walk visited {files_scanned} files under modules/dasLLVM - a real walk sees dozens; a broken walk must not let both enforcement tests pass vacuously")
        t |> success(!empty(used), "scan found {length(used)} names - zero means even the sanctioned-spelling scan broke")
        var names <- registered_env_names()
        var missing <- env_undeclared_names(used, names)
        t |> success(empty(missing),
            ("undeclared environment variable(s): {join(missing, ", ")} - add the field to " +
                "the area struct in daslib/jit_env.das (ambient names get an ambient_rows entry)"))
        delete names
        delete missing
    }
}

[test(description = "no dasLLVM source re-declares a private environment reader")]
def test_no_ad_hoc_env_helpers(t : T?) {
    t |> run("nobody re-declares a private env reader") @(t : T?) {
        var offenders <- scan_env_banned_helpers(STRICT_ROOTS, SKIP_FILES)
        t |> success(empty(offenders),
            ("re-declared env helper(s): {join(offenders, "; ")} - knobs are [EnvConfig] " +
                "fields in daslib/jit_env.das"))
        delete offenders
    }
}

[test(description = "the checked-in ENVIRONMENT.md matches what the [EnvConfig] declarations render")]
def test_environment_md_is_current(t : T?) {
    t |> run("the checked-in ENVIRONMENT.md matches what the declarations render") @(t : T?) {
        let path = "{get_das_root()}/modules/dasLLVM/ENVIRONMENT.md"
        let onDisk = fread(path)
        t |> success(!empty(onDisk), "cannot read {path}")
        // \r\n on a Windows checkout: the comparison is about content, not line endings
        let want = replace(env_markdown(), "\r\n", "\n")
        let got = replace(onDisk, "\r\n", "\n")
        t |> success(want == got,
            "ENVIRONMENT.md is stale - regenerate with `daslang modules/dasLLVM/harness/gen_env_doc.das`")
    }
}

[test(description = "every knob is declared once across the area structs, and more than 14 are declared")]
def test_registry_has_no_duplicates(t : T?) {
    t |> run("each knob is declared once across the area structs") @(t : T?) {
        var names <- registered_env_names()
        t |> success(length(names) > 14, "only {length(names)} declared names - an area struct dropped out")
        var dupes <- env_duplicate_names(names)
        t |> success(empty(dupes), "duplicate declarations: {join(dupes, ", ")}")
        delete names
        delete dupes
    }
}

[test(description = "every knob's rendered ENVIRONMENT.md row carries a non-empty Effect column")]
def test_every_knob_is_documented(t : T?) {
    t |> run("every rendered doc row carries a non-empty Effect column") @(t : T?) {
        var undocumented <- env_undocumented_rows(env_markdown())
        t |> success(empty(undocumented), "undocumented knob(s): {join(undocumented, ", ")}")
        delete undocumented
    }
}
