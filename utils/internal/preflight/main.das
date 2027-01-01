options gen2
options indenting = 4
options persistent_heap

// preflight — run CI's gates locally before pushing. Gate ↔ CI-lane mapping
// and the manual commands this tool automates: skills/internal/preflight.md.
//
// Fast tier (default): format --verify, lint on changed .das and .md, clang
// frontend (syntax-only) pass on changed C++ — escalates to a full
// src+tests-cpp sweep when a header changed, since a header edit can break
// template instantiation in TUs the diff never touched. --full adds the
// untracked-files gate, dasgen freshness, the CI-only-das compile sweep, the
// six doc gates, tests-cpp (ctest -L small), interpreter/JIT/AOT suites, and
// the sequence smoke.
//
// Cross-platform: Windows / macOS / Linux+WSL. Subprocesses go through
// popen_argv (no shell, no quoting trap), with one exception: the sequence
// gate runs CI's own smoke scripts under pwsh/bash by design. A gate whose
// host tool or module is missing reports SKIP with an install/rebuild hint,
// never a silent pass.

require daslib/clargs
require daslib/fio
require daslib/strings_boost
require strings
require math
require ../../common/parallel_workers.das
require ../../common/verify_pool.das
require ../../common/git_signature.das
require ../../common/log_floor.das
require ../../common/text_lines.das
require ../../common/cmake_cache.das
require ../../../dastest/worker_policy.das
require config
require compile_db
require daslib/cmp


[CommandLineArgs]
struct Config {
    @clarg_doc = "Fast tier, then the lanes at once; modules: --only"
    full : bool

    @clarg_doc = "Lanes run serially instead of concurrently (diagnosis; the wall becomes the sum)"
    serial : bool

    @clarg_doc = "Diff base for changed-file detection (default: origin/master)"
    base : string = "origin/master"

    @clarg_doc = "Gates to run, comma-separated, whatever the tier (--list-gates); lanes at once"
    only : string

    @clarg_doc = "Comma-separated gates to skip"
    skip : string

    @clarg_name = "daslang"
    @clarg_doc = "daslang binary for child invocations (default: DASLANG env, then bin/, build/ probe)"
    daslang_bin : string

    @clarg_doc = "CMake build directory (default: build)"
    build_dir : string = "build"

    @clarg_doc = "clang / clang-cl binary for the C++ syntax pass (default: probe PATH)"
    clang : string

    @clarg_short = "j"
    @clarg_doc = "Parallel width for the C++ syntax pass and cmake builds; 0 = physical cores, at most 16"
    jobs : int

    @clarg_doc = "Per-user preflight TOML (default: platform config directory)"
    config_file : string

    @clarg_doc = "JIT isolated workers; -1 = config/default, 0 = automatic, positive = explicit"
    jit_jobs : int = -1

    @clarg_doc = "JIT per-file wall-time guard in seconds; -1 = config/default, 0 = disabled"
    jit_max_file_time : float = -1.0

    @clarg_doc = "Folder a lane holds around its cmake build; the lanes of one run share it"
    build_lock : string

    @clarg_doc = "Stop at the first failing gate"
    fail_fast : bool

    @clarg_doc = "List gates with tier and description, then exit"
    list_gates : bool

    @clarg_short = "v"
    @clarg_doc = "Print child output for passing gates too"
    verbose : bool

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

enum GateStatus {
    Pass
    Fail
    Skip
}

struct GateResult {
    name : string
    status : GateStatus
    seconds : double
    detail : string                 // one-line summary: skip reason / failure hint
    output : string                 // child output, printed on FAIL or --verbose
    breakdown : string
}

struct PreflightCtx {
    daslang : string
    build_dir : string              // "" when no configured build tree found
    multi_config : bool
    config : string                 // Release / Debug / RelWithDebInfo
    clang : string                  // "" when not found
    clang_is_cl : bool
    base : string
    changed_das : array<string>
    changed_md : array<string>      // the lint gate reads these beside changed_das, as CI does
    changed_cpp : array<string>         // the translation units the cpp-syntax gate compiles
    changed_cxx_other : array<string>   // every other changed C-family file - headers, .c, .cxx, .mm - the lint gate's [arch] pass reads; `changed_hdr` counts the core-scope headers
    changed_all : array<string>     // every changed path vs base, any extension, plus untracked files - the reach tests read this
    changed_hdr : int
    jobs : int
    jit_jobs : int
    jit_max_file_time : float
    verbose : bool
    build_lock : string
}

// ===== subprocess + small helpers =====

def run_argv(args : array<string>; timeout : float) : tuple<rc : int; out : string> {
    var output : string
    let rc = unsafe(popen_argv(args, timeout) $(f) {
        if (f != null) {
            output = fread(f)
        }
    })
    return (rc = rc, out = output)
}

def run_argv(args : array<string>) : tuple<rc : int; out : string> => run_argv(args, 0.0)

let private BUILD_LOCK_MAX_WAIT = 7200.0lf

def private lock_wait_ran_out(ctx : PreflightCtx) : tuple<rc : int; out : string> =>
    (rc = 1, out = "waited {int(BUILD_LOCK_MAX_WAIT)} s for the build lock {ctx.build_lock}")

[arch(at="README.md#build-turn")]
def run_in_turn(ctx : PreflightCtx; args : array<string>) : tuple<rc : int; out : string> {
    return lock_wait_ran_out(ctx) if (!take_build_lock(ctx.build_lock, BUILD_LOCK_MAX_WAIT))
    let r = run_argv(args)
    drop_build_lock(ctx.build_lock)
    return r
}

[arch(at="README.md#build-turn")]
def run_build(ctx : PreflightCtx; args : array<string>) : tuple<rc : int; out : string> {
    return lock_wait_ran_out(ctx) if (!take_build_lock(ctx.build_lock, BUILD_LOCK_MAX_WAIT))
    var r = run_argv(args)
    if (r.rc != 0 && regenerated_mid_build(r.out)) {
        let conf = run_argv(["cmake", "-S", ".", "-B", ctx.build_dir])
        let again = run_argv(args)
        let note = "cmake regenerated part way; configured again, then the build ran again"
        r = (rc = again.rc, out = "{r.out}\n{note}\n{conf.out}\n{again.out}")
    }
    drop_build_lock(ctx.build_lock)
    return r
}

//! a no-such-target failure, in MSBuild's, Ninja's or Make's words
def unknown_target(out : string) : bool {
    for (pat in ["MSB1009", "unknown target", "No rule to make target"]) {
        if (find(out, pat) >= 0) return true
    }
    return false
}

def tool_available(exe, probe_flag : string) : bool {
    let r = run_argv([exe, probe_flag], 30.0)
    return r.rc == 0
}

def tool_available(exe : string) : bool => tool_available(exe, "--version")

def seconds_since(t0 : int64) : double => double(get_time_nsec(t0)) / 1000000000.0lf

def temp_dir_or_cwd() : string {
    var err : string
    let td = temp_directory(err)
    return empty(td) ? "." : td
}

// unique per run — the system temp dir is shared across checkouts, so a
// fixed name lets concurrent preflights clobber each other's files
def unique_temp_path(prefix, suffix : string) : string =>
    path_join(temp_dir_or_cwd(), "{prefix}_{ref_time_ticks()}{suffix}")

// ===== environment discovery =====

def find_daslang(cli_path : string) : string {
    if (!empty(cli_path)) {
        return fexist(cli_path) ? cli_path : ""
    }
    // Repo-local binaries FIRST. daslang derives its module root from the executable's location,
    // so a DASLANG env var pointing at ANOTHER checkout silently resolves in-tree modules
    // (spirv/, ...) against THAT tree — any PR changing them then fails child gates with
    // phantom errors (the worktree trap). The env var is only a fallback for treeless setups.
    // Among the local candidates the NEWEST wins: a tree often carries several flavors (the MSVC
    // bin/Release binary next to an MCP-setup bin/daslang stub), and a stale stub paired with
    // newer-relinked runtime DLLs fails the try/recover-heavy suites with phantom errors.
    let candidates = [
        "bin/daslang", "bin/daslang.exe",
        "bin/Release/daslang.exe", "bin/RelWithDebInfo/daslang.exe", "bin/Debug/daslang.exe",
        "build/daslang", "build/bin/daslang"
    ]
    var best = ""
    var best_mtime = 0l
    for (c in candidates) {
        if (fexist(c)) {
            let mt = stat_mtime_or_zero(c)
            if (mt > best_mtime) {
                best_mtime = mt
                best = c
            }
        }
    }
    if (!empty(best)) {
        // absolutize: child gates spawn this via popen_argv, whose CreateProcess does not
        // resolve a bare relative exe path the way a shell does
        return get_full_file_name(best)
    }
    if (has_env_variable("DASLANG")) {
        let env = get_env_variable("DASLANG")
        if (fexist(env)) {
            to_log(LOG_WARNING, "preflight: no repo-local daslang found; falling back to DASLANG={env} — a binary from another checkout resolves in-tree modules against THAT tree\n")
            return env
        }
    }
    return ""
}

def detect_build_config(daslang : string) : string {
    let generic = to_generic_path(daslang)
    if (find(generic, "/Debug/") >= 0) return "Debug"
    if (find(generic, "/RelWithDebInfo/") >= 0) return "RelWithDebInfo"
    return "Release"
}

def find_vs_clang_cl() : string {
    // CI's clang-cl lane builds with the VS ClangCL toolset, i.e. the
    // VS-bundled clang — the most CI-faithful binary on a Windows box.
    // (A newer standalone LLVM emits diagnostics CI never sees: clang 22
    // rejects vecmath volatile-union passing that VS clang 19 accepts.)
    var pf86 = "C:/Program Files (x86)"
    if (has_env_variable("ProgramFiles(x86)")) {
        pf86 = get_env_variable("ProgramFiles(x86)")
    }
    let vswhere = path_join(pf86, "Microsoft Visual Studio/Installer/vswhere.exe")
    if (fexist(vswhere)) {
        let r = run_argv([vswhere, "-latest", "-products", "*", "-find", "VC\\Tools\\Llvm\\x64\\bin\\clang-cl.exe"], 60.0)
        if (r.rc == 0) {
            let lines <- non_empty_lines(r.out)
            if (!empty(lines) && fexist(lines[0])) return lines[0]
        }
    }
    return ""
}

def find_clang(cli_path, build_dir : string) : tuple<exe : string; is_cl : bool> {
    if (!empty(cli_path)) {
        let is_cl = find(base_name(cli_path), "clang-cl") >= 0
        return (exe = tool_available(cli_path) ? cli_path : "", is_cl = is_cl)
    }
    if (get_platform_name() == "windows") {
        let vs_clang = find_vs_clang_cl()
        if (!empty(vs_clang) && tool_available(vs_clang)) return (exe = vs_clang, is_cl = true)
        if (tool_available("clang-cl")) return (exe = "clang-cl", is_cl = true)
        // the prebuilt LLVM package dasLLVM fetches ships clang-cl next to
        // LLVM.dll — present on any Windows box that built with dasLLVM,
        // and /Zs needs no linker so the package's missing lld doesn't matter.
        // It must still carry clang's RESOURCE HEADERS (lib/clang/<ver>/include):
        // without them clang-cl falls back to MSVC's intrinsic headers, where
        // __m128 is not a clang vector type, and every vecmath TU false-fails
        // on __builtin_shufflevector — a header-less package (r4 ships only the
        // three exes) is a missing tool, not a code failure.
        if (!empty(build_dir)) {
            let bundled_dir = path_join(build_dir, "_deps/das_llvm_shared_lib-src")
            let bundled = path_join(bundled_dir, "clang-cl.exe")
            if (fexist(bundled) && tool_available(bundled) && stat(path_join(bundled_dir, "lib/clang")).is_valid) {
                return (exe = bundled, is_cl = true)
            }
        }
        if (tool_available("clang")) return (exe = "clang", is_cl = false)
    } else {
        if (tool_available("clang++")) return (exe = "clang++", is_cl = false)
        if (tool_available("clang")) return (exe = "clang", is_cl = false)
    }
    return (exe = "", is_cl = false)
}

// sphinx-build is often OFF PATH on dev boxes: pip --user puts it in
// ~/Library/Python/<ver>/bin (mac) / ~/.local/bin (linux). PATH wins when present.
def find_sphinx_build() : string {
    if (tool_available("sphinx-build")) return "sphinx-build"
    if (!has_env_variable("HOME")) return ""
    let home = get_env_variable("HOME")
    var candidates : array<string>
    if (get_platform_name() == "darwin") {
        expand_glob("{home}/Library/Python/*/bin/sphinx-build", candidates)
    }
    candidates |> push("{home}/.local/bin/sphinx-build")
    for (p in candidates) {
        if (fexist(p) && tool_available(p)) return p
    }
    return ""
}

// TUs the clang frontend pass can compile standalone: core + tests-cpp.
// Module/util TUs need external or build-generated headers; CI's clang-cl
// lane covers those.
def in_core_scope(path : string) : bool {
    let g = to_generic_path(path)
    return starts_with(g, "src/") || starts_with(g, "include/") || starts_with(g, "tests-cpp/")
}

def collect_changed_files(base : string; var das_files, md_files, cpp_files, cxx_other : array<string>&; var hdr_count : int&) {
    var seen : table<string>
    let probe = run_argv(["git", "rev-parse", "--verify", "--quiet", base])
    var ranges : array<string>
    if (probe.rc == 0) {
        ranges |> push("{base}...HEAD")
    } else {
        to_log(LOG_WARNING, "preflight: diff base '{base}' not found; only uncommitted changes are considered\n")
    }
    ranges |> push("HEAD")          // staged + unstaged vs HEAD
    for (r in ranges) {
        let d = run_argv(["git", "diff", "--name-only", "--diff-filter=ACMR", r])
        continue if (d.rc != 0)
        for (f in non_empty_lines(d.out)) {
            continue if (key_exists(seen, f))
            seen |> insert(f)
            continue if (!fexist(f))
            let ext = extension(f)
            if (ext == ".das") {
                das_files |> push(f)
            } elif (is_lint_input(f)) {
                md_files |> push(f)
            } elif (ext == ".cpp" || ext == ".cc") {
                cpp_files |> push(f)
            } elif (ext == ".c" || ext == ".cxx" || ext == ".mm" || ext == ".h" || ext == ".hpp" || ext == ".inc" || ext == ".inl") {
                cxx_other |> push(f)
                // the COUNT is core-scope headers only — its consumer is the cpp-syntax
                // full-sweep trigger, and module headers don't ripple into
                // core TUs (modules depend on core, not the other way)
                if ((ext == ".h" || ext == ".hpp" || ext == ".inc") && in_core_scope(f)) {
                    hdr_count ++
                }
            }
        }
    }
}

//! every changed path vs `base` (committed and working tree) plus untracked files, as git prints them
def collect_changed_paths(base : string) : array<string> {
    var seen : table<string>
    var out : array<string>
    let probe = run_argv(["git", "rev-parse", "--verify", "--quiet", base])
    var ranges : array<string>
    if (probe.rc == 0) {
        ranges |> push("{base}...HEAD")
    }
    ranges |> push("HEAD")
    for (r in ranges) {
        let d = run_argv(["git", "diff", "--name-only", r])
        continue if (d.rc != 0)
        for (f in non_empty_lines(d.out)) {
            continue if (key_exists(seen, f))
            seen |> insert(f)
            out |> push(f)
        }
    }
    let u = run_argv(["git", "ls-files", "--others", "--exclude-standard"])
    if (u.rc == 0) {
        for (f in non_empty_lines(u.out)) {
            continue if (key_exists(seen, f))
            seen |> insert(f)
            out |> push(f)
        }
    }
    return <- out
}

// ===== gate runners =====

// PR-time hygiene: leftover session goo must not ride into or linger past a PR.
def gate_untracked() : GateResult {
    let t0 = ref_time_ticks()
    let ls = run_argv(["git", "ls-files", "--others", "--exclude-standard"])
    if (ls.rc != 0) {
        return GateResult(name = "untracked", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "git ls-files failed", output = ls.out)
    }
    var inscope files <- non_empty_lines(ls.out)
    if (empty(files)) {
        return GateResult(name = "untracked", status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    return GateResult(name = "untracked", status = GateStatus.Fail, seconds = seconds_since(t0),
        detail = "{length(files)} untracked file(s) — commit, delete, or ignore each (.gitignore pattern, or .git/info/exclude for box-local)",
        output = ls.out)
}

// A bare #N in a commit message renders on GitHub as a link to issue/PR N and posts a
// permanent backlink there (make_pr, the PR body section). Ledger
// cites spell out or ride backticks; a
// reference far below the repo's newest number is a ledger number in disguise - the incident
// class resolves to a REAL ancient issue, so existence is the wrong predicate.
let HASH_REF_WINDOW = 500l

def private bare_hash_refs(msg : string; var hits : array<int64>) {
    peek_data(msg) $(d) {
        var inTick = false
        let n = length(d)
        var i = 0
        while (i < n) {
            let c = int(d[i])
            if (c == '`') {
                inTick = !inTick
                i ++
                continue
            }
            if (inTick || c != '#') {
                i ++
                continue
            }
            if (i > 0) {
                let prev = int(d[i - 1])
                if (is_alpha(prev) || is_number(prev) || prev == '_') {
                    i ++
                    continue
                }
            }
            var j = i + 1
            var v = 0l
            while (j < n && int(d[j]) >= '0' && int(d[j]) <= '9') {
                v = v * 10l + int64(int(d[j]) - '0')
                j ++
            }
            if (j > i + 1) {
                hits |> push(v)
            }
            i = j
        }
    }
}

def private all_digits(s : string) : bool {
    var ok = !empty(s)
    peek_data(s) $(d) {
        for (b in d) {
            let c = int(b)
            ok = ok && c >= '0' && c <= '9'
        }
    }
    return ok
}

def gate_review_md(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let r = run_argv([ctx.daslang, "utils/internal/review-md/main.das", "--", "--base", ctx.base])
    if (r.rc == 0) {
        return GateResult(name = "review-md", status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    let findings <- [for (l in non_empty_lines(r.out)); l; where !(l |> ends_with(": OK")) && !(l |> ends_with("REVIEW.md"))]
    return GateResult(name = "review-md", status = GateStatus.Fail, seconds = seconds_since(t0),
        detail = "a REVIEW.das gate of a folder the diff touches is red (mirrors CI's extended_checks step) - fix the finding, re-run this gate",
        output = join(findings, "\n"))
}

//! CI's `Test review-md discovery` step, suite for suite
let REVIEW_MD_TEST_SUITES <- ["utils/internal/review-md/test_scan.das",
    "utils/internal/review-md/uncategorized.das",
    "utils/internal/review-md/test_walkers.das", "utils/internal/make-pr/test_gates.das",
    "utils/internal/preflight/tests"]

def gate_review_md_tests(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (!review_md_tests_reach(ctx.changed_all)) {
        return GateResult(name = "review-md-tests", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no REVIEW.das, kernel census, walker, make-pr, preflight or dastest change "
                + "vs {ctx.base}")
    }
    for (suite in REVIEW_MD_TEST_SUITES) {
        let r = run_argv([ctx.daslang, "dastest/dastest.das", "--", "--failures-only", "--test", suite], 600.0)
        if (r.rc != 0) {
            return GateResult(name = "review-md-tests", status = GateStatus.Fail, seconds = seconds_since(t0),
                detail = "{suite} is red (mirrors CI's extended_checks 'Test review-md discovery' step) - a gate or walker change needs its fixture updated too",
                output = r.out)
        }
    }
    return GateResult(name = "review-md-tests", status = GateStatus.Pass, seconds = seconds_since(t0))
}

def gate_md_ascii(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let changed = run_argv(["git", "diff", "--name-only", "{ctx.base}..HEAD"])
    if (changed.rc != 0) {
        return GateResult(name = "md-ascii", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "git diff {ctx.base}..HEAD failed - fetch origin first")
    }
    var touches_md = false
    for (f in non_empty_lines(changed.out)) {
        if (f |> ends_with(".md")) {
            touches_md = true
        }
    }
    if (!touches_md) {
        return GateResult(name = "md-ascii", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no .md changed vs {ctx.base}")
    }
    let r = run_argv(["python3", "ci/fix_md_ascii.py", "--check"])
    if (r.rc == 0) {
        return GateResult(name = "md-ascii", status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    return GateResult(name = "md-ascii", status = GateStatus.Fail, seconds = seconds_since(t0),
        detail = "non-ascii markdown (mirrors CI's Markdown ASCII gate) - `python3 ci/fix_md_ascii.py` fixes in place",
        output = r.out)
}

def gate_hash_refs() : GateResult {
    let t0 = ref_time_ticks()
    let shas = run_argv(["git", "log", "origin/master..HEAD", "--format=%H"])
    if (shas.rc != 0) {
        return GateResult(name = "hash-refs", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "git log origin/master..HEAD failed - fetch origin first")
    }
    var found_sha : array<string>
    var found_n : array<int64>
    for (sha in non_empty_lines(shas.out)) {
        let body = run_argv(["git", "log", "-1", "--format=%B", sha])
        continue if (body.rc != 0)
        var inscope hits : array<int64>
        bare_hash_refs(body.out, hits)
        found_n |> push_from(hits)
        found_sha |> reserve(long_length(found_sha) + long_length(hits))
        for (_h in hits) {
            found_sha |> push(sha)
        }
        delete hits
    }
    if (empty(found_n)) {
        return GateResult(name = "hash-refs", status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    let gh = run_argv(["gh", "api", "repos/:owner/:repo/issues?per_page=1&state=all", "--jq", ".[0].number"])
    let latest_str = strip(gh.out)
    if (gh.rc != 0 || !all_digits(latest_str)) {
        return GateResult(name = "hash-refs", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "{length(found_n)} bare #N found but gh is unavailable - verify each by " +
                "hand (make_pr, the PR body section)")
    }
    var latest = 0l
    peek_data(latest_str) $(d) {
        for (b in d) {
            latest = latest * 10l + int64(int(b) - '0')
        }
    }
    let offenders <- [for (sha, n in found_sha, found_n);
        "{slice(sha, 0, 9)}: #{n} - a ledger number? spell it out or backtick; a real old issue takes its full URL";
        where n < latest - HASH_REF_WINDOW]
    if (empty(offenders)) {
        return GateResult(name = "hash-refs", status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    return GateResult(name = "hash-refs", status = GateStatus.Fail, seconds = seconds_since(t0),
        detail = "{length(offenders)} bare #N far below the repo's newest number ({latest}) - " +
            "GitHub will mislink them (make_pr, the PR body section)",
        output = join(offenders, "\n"))
}

def gate_format(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    // verify TRACKED files only (CI's own scope), so gitignored scratch that
    // never reaches CI can't fail the gate
    let ls = run_argv(["git", "ls-files", "--cached", "--", "*.das"])
    if (ls.rc != 0) {
        return GateResult(name = "format", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "git ls-files failed", output = ls.out)
    }
    let list_file = unique_temp_path("preflight_fmt_list", ".txt")
    if (!fwrite(list_file, ls.out)) {
        return GateResult(name = "format", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "cannot write {list_file}")
    }
    let r = run_argv([ctx.daslang, "utils/das-fmt/dasfmt.das", "--", "--files-from", list_file, "--verify"])
    remove(list_file)
    return GateResult(name = "format", status = r.rc == 0 ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = r.rc == 0 ? "" : "unformatted files — run the MCP format_file tool (or dasfmt without --verify)",
        output = r.out)
}

// CI's lint verdict is rendered by the linux lane (extended_checks
// gates the step on matrix.target == 'linux'), in the linux MODULE
// WORLD (no dasMetal — platform static_if halves compile out, so
// their requires/args read unused there and nowhere else; dasVulkan
// is in-tree and present on linux, so it is NOT disabled), and the
// darwin core lane compiles the whole tree with NO dasVulkan (off by
// default on Apple), where a `?vulkan` symbol used outside
// `static_if (typeinfo builtin_module_exists(vulkan))` fails. A
// host-flavor pass alone is structurally blind to both — so this
// gate runs host, linux-mirror, then the darwin-mirror on a box
// whose build carries dasVulkan (a box without it already ran that
// world as its host pass). LINT019 is OFF on every rail (mirrors
// CI): a changed-set ledger cannot see consumers outside the PR —
// staleness belongs to the nightly whole-tree -j 1 pass.
def gate_lint(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let line_check = run_argv(line_length_argv(ctx.daslang, ctx.base))
    let line_fail = line_length_fail_detail(line_check.rc, ctx.base)
    if (!empty(line_fail)) {
        return GateResult(name = "lint", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = line_fail, output = line_check.out)
    }
    // a C/C++ positional compiles nothing; it arms its folder's [arch] pass, whose pointers it may carry
    var files <- lint_gate_files(ctx.changed_das, ctx.changed_md, ctx.changed_cpp, ctx.changed_cxx_other)
    if (empty(files)) {
        return GateResult(name = "lint", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = ("no .das, .md or C/C++ files changed vs {ctx.base} outside " +
                      "tree-sitter-daslang/; added lines within CI's length limits"))
    }
    var host_args <- [ctx.daslang, "utils/lint/main.das", "--"]
    host_args |> push_from(files)
    host_args |> push("--quiet")
    host_args |> push("--fix")
    host_args |> push("--disable")
    host_args |> push("LINT019")
    let host = run_argv(host_args)
    let fixed = count_fixed_files(host.out)
    if (host.rc != 0) {
        return GateResult(name = "lint", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "host-flavor lint warnings — fix or nolint each " +
                "(see the Lint row of skills/internal/make_pr.md)", output = host.out)
    }
    if (fixed > 0) {
        let relined = run_argv(line_length_argv(ctx.daslang, ctx.base))
        let relined_fail = line_length_fail_detail(relined.rc, ctx.base)
        if (!empty(relined_fail)) {
            return GateResult(name = "lint", status = GateStatus.Fail, seconds = seconds_since(t0),
                detail = "after --fix rewrote {fixed} file(s): {relined_fail}",
                output = relined.out)
        }
    }
    var mirror_args <- [ctx.daslang, "--disable-module", "dasMetal",
                        "utils/lint/main.das", "--"]
    mirror_args |> push_from(files)
    mirror_args |> push("--quiet")
    mirror_args |> push("--disable")
    mirror_args |> push("LINT019")
    let mirror = run_argv(mirror_args)
    if (mirror.rc != 0) {
        return GateResult(name = "lint", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "LINUX-lane lint warnings (host pass was clean — a platform static_if half hides the symbol here; nolint:...,LINT019 both-worlds spelling, see skills/internal/preflight.md)", output = mirror.out)
    }
    if (!module_absent(VULKAN_GATE)) {
        var darwin_args <- [ctx.daslang, "--disable-module", "dasVulkan",
                            "utils/lint/main.das", "--"]
        darwin_args |> push_from(files)
        darwin_args |> push("--quiet")
        darwin_args |> push("--disable")
        darwin_args |> push("LINT019")
        let darwin = run_argv(darwin_args)
        if (darwin.rc != 0) {
            return GateResult(name = "lint", status = GateStatus.Fail, seconds = seconds_since(t0),
                detail = ("DARWIN core lane lint warnings (host pass was clean — a `?vulkan` " +
                          "symbol or type is used outside " +
                          "`static_if (typeinfo builtin_module_exists(vulkan))`, " +
                          "see skills/internal/preflight.md)"), output = darwin.out)
        }
    }
    return GateResult(name = "lint", status = GateStatus.Pass, seconds = seconds_since(t0),
        detail = lint_pass_detail(length(files), fixed, lint_rails()),
        output = fixed == 0 ? "" : host.out)
}

// ===== ast-verify on changed .das (mirrors extended_checks "Run ast-verify on changed .das files") =====

def gate_ast_verify(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    // the CI step's set: changed .das minus the negative fixtures, plus the qmacro canary
    var files : array<string>
    for (f in ctx.changed_das) {
        continue if (ast_verify_skips(f, true))
        files |> push(f)
    }
    if (empty(files)) {
        return GateResult(name = "ast-verify", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = ast_verify_empty_detail(length(ctx.changed_das), ctx.base))
    }
    files |> push("tests/linq/test_linq_fold.das")
    // each item is a whole-engine compile under the verifier (2-3x a plain compile, hundreds of MB),
    // so the width is physical cores halved, not hardware threads - -j caps it further, never raises it
    let heavy = max(1, get_total_hw_cores() / 2)
    let workers = compute_worker_count(length(files), ctx.jobs > 0 ? min(ctx.jobs, heavy) : heavy)
    let results <- run_verify_pool(ctx.daslang, files, workers, 600.0, "")
    var red = 0
    var unverifiable = 0
    let output = build_string() $(w) {
        for (i in range(length(files))) {
            if (results[i].unverifiable) {
                unverifiable ++
                w |> write("--- {files[i]}: in the verifier's own require closure - not verifiable via --ast-verify (error 20510)
")
                continue
            }
            continue if (empty(results[i].findings))
            red ++
            w |> write("=== {files[i]} ===
{results[i].findings}
")
        }
    }
    if (red > 0) {
        return GateResult(name = "ast-verify", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "{red} of {length(files)} file(s) report AST verify findings, crashed, or timed out (skills/das_macros.md)", output = output)
    }
    return GateResult(name = "ast-verify", status = GateStatus.Pass, seconds = seconds_since(t0),
        detail = unverifiable == 0 ? "{length(files)} file(s) verify clean ({workers} workers)"
            : "{length(files) - unverifiable} file(s) verify clean, {unverifiable} not verifiable (the verifier's own require closure; see output) ({workers} workers)",
        output = output)
}

struct SweepPlan {
    argvs : array<array<string>>
    from_build : int
    origin : string
    configure_error : string
}

[arch(at="README.md#cpp-flags")]
def private plan_sweep(ctx : PreflightCtx; in_scope : array<string>) : SweepPlan {
    // parse + analyze only, warnings off: this gate reports errors, and a -Werror carried in
    // from the real compile line must not promote a warning into one
    var syntax_flags : array<string>
    if (ctx.clang_is_cl) {
        syntax_flags <- ["/Zs", "/W0"]                  // nolint:PERF030 — fresh empty target, branch-initialized
    } else {
        syntax_flags <- ["-fsyntax-only", "-w"]         // nolint:PERF030 — fresh empty target, branch-initialized
    }
    var fallback_flags : array<string>
    if (ctx.clang_is_cl) {
        fallback_flags <- ["/EHsc", "/std:c++17"]       // nolint:PERF030 — fresh empty target, branch-initialized
    } else {
        fallback_flags <- ["-std=c++17"]                // nolint:PERF030 — fresh empty target, branch-initialized
    }
    var includes <- ["include", "3rdparty/fmt/include", "3rdparty/uriparser/include", "tests-cpp/3rdparty"]
    if (!empty(ctx.build_dir)) {
        // configure-time generated headers (modules/external_*.inc) — without
        // this root, TUs like src/simulate/fs_file_info.cpp false-fail
        includes |> push(path_join(ctx.build_dir, "include"))
    }
    fallback_flags |> reserve(length(fallback_flags) + length(includes))
    for (inc in includes) {
        fallback_flags |> push("-I{inc}")
    }
    var plan : SweepPlan
    var inscope built <- load_build_flags(ctx.build_dir, ctx.config, ctx.clang_is_cl) $ {
        return run_in_turn(ctx, ["cmake", "-S", ".", "-B", ctx.build_dir]).rc
    }
    plan.origin = built.origin
    plan.configure_error = built.configure_error
    let cwd = getcwd()
    // run_chunk_workers spawns one thread per argv, so per-TU flags must not become per-TU
    // argvs: group the sweep by identical flag set first (the whole tree collapses to a
    // handful of sets), then chunk inside each group
    var groups, group_flags : table<string; array<string>>
    for (f in in_scope) {
        let abs = cc_file_key(cwd, f)
        var inscope flags : array<string>
        if (built.flags |> key_exists(abs)) {
            flags := built.flags[abs]
            plan.from_build++
        } else {
            flags := fallback_flags
        }
        let key = join(flags, "\n")
        if (!(group_flags |> key_exists(key))) {
            var inscope gf : array<string>
            gf := flags
            group_flags[key] <- gf
            groups[key] |> reserve(length(in_scope))
        }
        groups[key] |> push(f)
    }
    let workers = compute_worker_count(length(in_scope), ctx.jobs)
    let total = length(in_scope)
    plan.argvs |> reserve(workers + length(group_flags))
    for (key, files in keys(groups), values(groups)) {
        let share = max(1, (workers * length(files) + total - 1) / total)
        var inscope chunks <- chunk_files(files, share)
        for (chunk in chunks) {
            var inscope av : array<string>
            av |> reserve(1 + length(group_flags[key]) + length(syntax_flags) + length(chunk))
            av |> push(ctx.clang)
            av |> push_from(group_flags[key], syntax_flags, chunk)
            plan.argvs |> emplace(av)
        }
    }
    return <- plan
}


def gate_cpp_syntax(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.changed_cpp) && ctx.changed_hdr == 0) {
        return GateResult(name = "cpp-syntax", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no C++ changed vs {ctx.base}")
    }
    if (empty(ctx.clang)) {
        return GateResult(name = "cpp-syntax", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "clang not found — install the VS ClangCL component (CI-faithful) or LLVM clang-cl on PATH, or pass --clang <path>; the dasLLVM prebuilt's clang-cl has no resource headers and is skipped")
    }
    var in_scope, skipped : array<string>
    var sweep_note = ""
    if (ctx.changed_hdr > 0) {
        // a changed header can break template instantiation in any TU that
        // includes it — frontend-sweep ALL core TUs instead of just the
        // changed ones (no codegen, so the full sweep stays in seconds)
        let ls = run_argv(["git", "ls-files", "--", "src", "tests-cpp"])
        if (ls.rc != 0) {
            return GateResult(name = "cpp-syntax", status = GateStatus.Fail, seconds = seconds_since(t0),
                detail = "git ls-files failed (rc={ls.rc}) — cannot enumerate TUs for the header-change sweep", output = ls.out)
        }
        for (f in non_empty_lines(ls.out)) {
            let ext = extension(f)
            continue if ((ext != ".cpp" && ext != ".cc") || starts_with(f, "tests-cpp/3rdparty/"))
            in_scope |> push(f)
        }
        sweep_note = "{ctx.changed_hdr} changed header(s) → full sweep: "
        for (f in ctx.changed_cpp) {
            if (!in_core_scope(f)) {
                skipped |> push(f)
            }
        }
    } else {
        for (f in ctx.changed_cpp) {
            if (in_core_scope(f)) {
                in_scope |> push(f)
            } else {
                skipped |> push(f)
            }
        }
    }
    if (empty(in_scope)) {
        return GateResult(name = "cpp-syntax", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "changed C++ is outside src/include/tests-cpp ({join(skipped, ", ")}) — needs module/external deps; no local clang gate compiles it, CI's clang-cl lane does")
    }
    var inscope sweep <- plan_sweep(ctx, in_scope)
    var results <- run_chunk_workers(sweep.argvs)
    var failed = false
    for (r in results) {
        if (r.exit_code != 0) {
            failed = true
        }
    }
    let output = build_string() $(w) {
        for (r in results) {
            if (!empty(r.stdout)) {
                w |> write(r.stdout)
                w |> write("\n")
            }
        }
    }
    var detail = "{sweep_note}{length(in_scope)} file(s) via {ctx.clang}"
    if (!empty(sweep.origin)) {
        detail = "{detail}; {sweep.from_build} from {sweep.origin}"
    }
    let from_fallback = length(in_scope) - sweep.from_build
    detail = "{detail}; {from_fallback} via the fallback include list"
    if (!empty(sweep.configure_error)) {
        detail = "{detail}; {sweep.configure_error}"
    }
    if (!empty(skipped)) {
        detail = "{detail}; out of scope: {join(skipped, ", ")}"
    }
    return GateResult(name = "cpp-syntax", status = failed ? GateStatus.Fail : GateStatus.Pass,
        seconds = seconds_since(t0), detail = detail, output = output)
}

def gate_dasgen(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let r = run_argv([ctx.daslang, "utils/internal/dasgen/gen_bind.das"])
    if (r.rc != 0) {
        return GateResult(name = "dasgen", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "gen_bind.das failed", output = r.out)
    }
    let d = run_argv(["git", "diff", "--exit-code", "--stat", "--",
        "src/builtin/ast_gen.inc", "src/builtin/debugapi_gen.inc"])
    return GateResult(name = "dasgen", status = d.rc == 0 ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = d.rc == 0 ? "" : "generated .inc files out of date — commit the regenerated files",
        output = d.out)
}

// ===== docs gates (mirror doc.yml) =====

def skip_gates(names : array<string>; reason : string; var results : array<GateResult>&) {
    results |> reserve(length(results) + length(names))
    for (g in names) {
        results |> emplace(GateResult(name = g, status = GateStatus.Skip, detail = reason))
    }
}

def skip_sphinx_gates(reason : string; var results : array<GateResult>&) {
    skip_gates(["docs/sphinx-html"], reason, results)
}

def docs_skip_all(reason : string; var results : array<GateResult>&) {
    skip_gates(["docs/das2rst", "docs/imgui2rst", "docs/vulkan2rst", "docs/stubs", "docs/uncategorized", "docs/untracked", "docs/sphinx-html"], reason, results)
}

def gate_docs(ctx : PreflightCtx; var results : array<GateResult>&) { // nolint:STYLE037,STYLE038 — the doc.yml gates in CI order; splitting hides the sequence
    var t0 = ref_time_ticks()
    // gate 1: das2rst runs clean (positional handmade-doc validation)
    let digest = (empty(ctx.build_dir)
        ? unique_temp_path("everything", ".md")
        : path_join(ctx.build_dir, "doc/everything.md"))
    mkdir_rec(dir_name(digest))
    let r1 = run_argv([ctx.daslang, "-documentation", "doc/reflections/das2rst.das",
        "--", "--digest", digest])
    let missing_at = find(r1.out, "missing prerequisite '")
    if (r1.rc != 0 && missing_at >= 0) {
        let name_at = missing_at + length("missing prerequisite '")
        let missing = slice(r1.out, name_at, find(r1.out, "'", name_at))
        docs_skip_all("daslang lacks the module '{missing}' the generator requires — rebuild with it enabled (its DAS_*_DISABLED=OFF; HV, PUGIXML and CRYPTO are the usual ones)", results)
        return
    }
    let tuned_docs = find("\n{r1.out}", "\ntune: ") >= 0
    let das2rst_ok = r1.rc == 0 && !tuned_docs
    results |> emplace(GateResult(name = "docs/das2rst", status = das2rst_ok ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = (das2rst_ok ? "" : (tuned_docs
            ? ("documentation compile entered daslib/tune — keep -documentation/" +
                "is_building_documentation wired")
            : "handmade-doc validation panic — fix and re-run; CI stops at the FIRST panic, more may follow")),
        output = r1.out))

    // gate 1a: the shipped digest matches what the generator just wrote
    if (!empty(ctx.build_dir)) {
        t0 = ref_time_ticks()
        let built = fread(path_join(ctx.build_dir, "doc/everything.md"))
        let tracked = fread("skills/daslang/references/everything.md")
        let digest_ok = !empty(built) && built == tracked
        results |> emplace(GateResult(name = "docs/digest", status = digest_ok ? GateStatus.Pass : GateStatus.Fail,
            seconds = seconds_since(t0),
            detail = digest_ok ? "" : (empty(built)
                ? "{ctx.build_dir}/doc/everything.md missing — das2rst wrote no digest"
                : "the shipped digest is stale — cmake --build {ctx.build_dir} --target regen_docs_digest")))
    }

    // gate 1b: imgui2rst — dasImgui's stdlib pages (doc.yml runs it right after
    // das2rst; without them sphinx -W fails on the generated imgui toctree refs)
    t0 = ref_time_ticks()
    let r1b = run_argv([ctx.daslang, "modules/dasImgui/utils/imgui2rst.das"])
    let imgui_pages_ok = r1b.rc == 0
    if (!imgui_pages_ok && find(r1b.out, "missing prerequisite") >= 0) {
        results |> emplace(GateResult(name = "docs/imgui2rst", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "daslang lacks dasImgui — rebuild with -DDAS_IMGUI_DISABLED=OFF", output = r1b.out))
    } else {
        results |> emplace(GateResult(name = "docs/imgui2rst", status = imgui_pages_ok ? GateStatus.Pass : GateStatus.Fail,
            seconds = seconds_since(t0),
            detail = imgui_pages_ok ? "" : "imgui2rst failed — the generated imgui stdlib pages are stale/missing",
            output = r1b.out))
    }

    // gate 1c: vulkan2rst — dasVulkan's stdlib pages, same rail as imgui2rst
    t0 = ref_time_ticks()
    let r1c = run_argv([ctx.daslang, "modules/dasVulkan/utils/vulkan2rst.das"])
    let vulkan_pages_ok = r1c.rc == 0
    if (!vulkan_pages_ok && find(r1c.out, "missing prerequisite") >= 0) {
        results |> emplace(GateResult(name = "docs/vulkan2rst", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "daslang lacks dasVulkan — rebuild with -DDAS_VULKAN_DISABLED=OFF", output = r1c.out))
    } else {
        results |> emplace(GateResult(name = "docs/vulkan2rst", status = vulkan_pages_ok ? GateStatus.Pass : GateStatus.Fail,
            seconds = seconds_since(t0),
            detail = vulkan_pages_ok ? "" : "vulkan2rst failed — the generated vulkan stdlib pages are stale/missing",
            output = r1c.out))
    }

    // gate 2: no `// stub` in handmade docs
    t0 = ref_time_ticks()
    var stubs : array<string>
    dir("doc/source/stdlib/handmade") $(name) {
        return if (extension(name) != ".rst")
        let p = path_join("doc/source/stdlib/handmade", name)
        if (find(fread(p), "// stub") >= 0) {
            stubs |> push(p)
        }
    }
    results |> emplace(GateResult(name = "docs/stubs", status = empty(stubs) ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = empty(stubs) ? "" : ("stub docs need real text " +
            "(skills/internal/make_pr.md, Documentation)"),
        output = join(stubs, "\n")))

    // gate 3: no Uncategorized sections in generated docs
    t0 = ref_time_ticks()
    var uncategorized : array<string>
    dir("doc/source/stdlib/generated") $(name) {
        return if (extension(name) != ".rst")
        let p = path_join("doc/source/stdlib/generated", name)
        for (line in split(fread(p), "\n")) {
            if (strip(replace(line, "\r", "")) == "Uncategorized") {
                uncategorized |> push(p)
                break
            }
        }
    }
    results |> emplace(GateResult(name = "docs/uncategorized", status = empty(uncategorized) ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = empty(uncategorized) ? "" : "add the function(s) to a group_by_regex in the generator that owns the page (das2rst / imgui2rst / vulkan2rst)",
        output = join(uncategorized, "\n")))

    // gate 4: no untracked generated RST
    t0 = ref_time_ticks()
    let r4 = run_argv(["git", "ls-files", "--others", "--exclude-standard", "doc/source/stdlib/"])
    let untracked <- non_empty_lines(r4.out)
    let untracked_ok = r4.rc == 0 && empty(untracked)
    results |> emplace(GateResult(name = "docs/untracked", status = untracked_ok ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = untracked_ok ? "" : (r4.rc != 0 ? "git ls-files failed (rc={r4.rc})" : "das2rst generated new files — git add them"),
        output = r4.rc != 0 ? r4.out : join(untracked, "\n")))

    // final gate: sphinx -W html. Delete the doctree cache first — CI builds
    // from a fresh clone, a stale local cache hides warnings.
    let sphinx = find_sphinx_build()
    if (empty(sphinx)) {
        skip_sphinx_gates("sphinx-build not found (PATH, ~/Library/Python/*/bin, ~/.local/bin) — pip install -r doc/requirements.txt", results)
        return
    }
    if (!imgui_pages_ok) {
        skip_sphinx_gates("generated imgui pages unavailable (see docs/imgui2rst) — sphinx -W would red on their toctree refs", results)
        return
    }
    if (!vulkan_pages_ok) {
        skip_sphinx_gates("generated vulkan pages unavailable (see docs/vulkan2rst) — sphinx -W would red on their toctree refs", results)
        return
    }
    rmdir_rec("doc/sphinx-build")
    if (stat("doc/sphinx-build").is_valid) {
        // running sphinx against a cache we failed to delete would be an
        // untrustworthy PASS — refuse instead
        skip_sphinx_gates("cannot delete doc/sphinx-build (locked?) — remove it and re-run", results)
        return
    }

    // doc.yml stages the docs-assets recordings before sphinx. Stage once per
    // tree — any staged .mp4 counts, so no per-run re-download.
    var staged_recordings = false
    if (stat("doc/source/_static/tutorials").is_valid) {
        dir("doc/source/_static/tutorials") $(name) {
            if (extension(name) == ".mp4") {
                staged_recordings = true
            }
        }
    }
    if (!staged_recordings) {
        let _ = mkdir("doc/source/_static/tutorials")
        let rf = run_argv(["gh", "release", "download", "docs-assets", "--repo", "GaijinEntertainment/daScript",
            "--pattern", "*.mp4", "--dir", "doc/source/_static/tutorials", "--clobber"], 600.0)
        staged_recordings = rf.rc == 0
    }

    t0 = ref_time_ticks()
    let sphinx_args <- [sphinx, "-W", "--keep-going", "-j", "auto",
        "-b", "html", "-d", "doc/sphinx-build", "doc/source", "build/site"]
    let r5 = (get_platform_name() == "windows"
        ? run_argv(sphinx_args)
        : run_in_turn(ctx, sphinx_args))
    let html_ok = r5.rc == 0
    // A missing `.. video::` target is a -W warning like any other, so name the
    // unstaged recordings when they are the likely cause rather than leaving the
    // reader to decode a toctree error.
    results |> emplace(GateResult(name = "docs/sphinx-html", status = html_ok ? GateStatus.Pass : GateStatus.Fail,
        seconds = seconds_since(t0),
        detail = html_ok ? "" : (staged_recordings ? "html builder warnings (warnings-as-errors)"
            : "html builder warnings — tutorial recordings are NOT staged (gh auth login, then utils/internal/docs-assets/fetch)"),
        output = r5.out))
}

// ===== CI-only das compile sweep =====

def gate_ci_das(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let list_path = "utils/internal/preflight/ci_only_das.txt"
    let list_text = fread(list_path)
    if (empty(list_text)) {
        return GateResult(name = "ci-das", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "{list_path} not found or empty")
    }
    var checked = 0
    var skipped_mods : table<string>
    var fail_parts : array<string>
    for (raw_line in split(list_text, "\n")) {
        let line = strip(replace(raw_line, "\r", ""))
        continue if (empty(line) || starts_with(line, "#"))
        var inscope parts <- split(line, "|")
        continue if (length(parts) < 3)
        let pattern = strip(parts[0])
        var inscope allow_skip <- split_trimmed(parts[1], ",")
        let hint = strip(parts[2])
        var inscope files : array<string>
        expand_glob(pattern, files)
        if (empty(files)) {
            fail_parts |> push("{pattern}: no files matched (stale ci_only_das.txt entry?)\n")
            continue
        }
        for (f in files) {
            let r = run_argv([ctx.daslang, "-compile-only", f], 300.0)
            if (r.rc == 0) {
                checked ++
                continue
            }
            // a missing NATIVE module from the entry's allow-skip list means the
            // local binary was built without it — environment gap, not a failure
            var module_gap = ""
            for (m in allow_skip) {
                if (find(r.out, "missing prerequisite '{m}'") >= 0 || find(r.out, "module {m} not found") >= 0) {
                    module_gap = m
                    break
                }
            }
            if (!empty(module_gap)) {
                if (!key_exists(skipped_mods, "{module_gap} ({hint})")) {
                    skipped_mods |> insert("{module_gap} ({hint})")
                }
            } else {
                fail_parts |> push("=== {f} ===\n{r.out}\n")
            }
        }
    }
    var detail = "{checked} file(s) compile-checked"
    if (!empty(skipped_mods)) {
        let mods <- [for (k in keys(skipped_mods)); k]
        let mods_text = join(mods, "; ")
        detail = "{detail}; skipped entries needing: {mods_text}"
    }
    if (!empty(fail_parts)) {
        return GateResult(name = "ci-das", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "compile errors in CI-only das surface", output = join(fail_parts, ""))
    }
    return GateResult(name = "ci-das", status = checked > 0 ? GateStatus.Pass : GateStatus.Skip,
        seconds = seconds_since(t0), detail = detail)
}

//! the CI matrix test: ci/ci_matrix.py's per-event cells and the extended_checks role conditions
def gate_ci_matrix() : GateResult {
    let t0 = ref_time_ticks()
    if (!tool_available("python3", "--version")) {
        return GateResult(name = "ci-matrix", status = GateStatus.Skip, seconds = seconds_since(t0), detail = "python3 not found on PATH")
    }
    let r = run_argv(["python3", "ci/test_ci_matrix.py"], 120.0)
    return GateResult(name = "ci-matrix", status = r.rc == 0 ? GateStatus.Pass : GateStatus.Fail, seconds = seconds_since(t0),
        detail = r.rc == 0 ? "" : "ci/test_ci_matrix.py red - a workflow matrix cell or an extended_checks role condition (must be matrix.role != '<other>')",
        output = r.out)
}

//! the trees whose program roots the compile sweep compiles
let SWEEP_TREES <- ["utils", "examples", "tutorials"]

def private collect_das_files(dir : string; var out : array<string>&) {
    fio::dir(dir) $(name) {
        return if (name == "." || name == "..")
        let p = "{dir}/{name}"
        var st : FStat
        if (stat(p, st) && st.is_dir) {
            collect_das_files(p, out)
        } elif (name |> ends_with(".das")) {
            out |> push(p)
        }
    }
}

struct SweepRoots {
    roots : array<string>
    engine_left_out : int
    //! a daspkg.lock folder with uninstalled packages -> its install line
    uninstalled : table<string; string>
}

def collect_sweep_roots() : SweepRoots {
    var files : array<string>
    for (tree in SWEEP_TREES) {
        collect_das_files(tree, files)
    }
    fio::dir("modules") $(mod) {
        return if (mod == "." || mod == "..")
        for (sub in ["examples", "tutorials", "utils"]) {
            let p = "modules/{mod}/{sub}"
            var st : FStat
            if (stat(p, st) && st.is_dir) {
                collect_das_files(p, files)
            }
        }
    }
    var sweep : SweepRoots
    for (f in files) {
        continue if (sweep_excluded(f) || !is_sweep_root_path(f))
        let text = fread(f)
        continue if (!is_sweep_root_text(text))
        let gap = package_gap(f)
        if (!empty(gap.missing)) {
            let names = join(gap.missing, ", ")
            let install = "daslang utils/daspkg/main.das -- install --root {gap.dir}"
            sweep.uninstalled[gap.dir] = "{names} - {install}"
        } elif (is_engine_sweep_root(text)) {
            sweep.engine_left_out++
        } else {
            sweep.roots |> push(f)
        }
    }
    sort(sweep.roots)
    return <- sweep
}

struct SweepItem {
    index : int
    path : string
}

struct SweepResult {
    index : int
    rc : int
    out : string
}

//! one `daslang -compile-only` per root, `workers` in flight - the pooled shape of run_verify_workers
def private run_sweep_workers(daslang : string; files : array<string>; workers : int; timeout : float) : array<SweepResult> {
    let n = length(files)
    var results : array<SweepResult>
    results |> resize(n)
    return <- results if (n == 0)
    let nw = clamp(workers, 1, n)
    with_channel(n) $(inCh) {
        with_channel(n) $(outCh) {
            with_job_status(nw) $(done) {
                for (_t in range(nw)) {
                    new_thread <| @ {
                        for_each_clone(inCh) $(item : SweepItem#) {
                            var out : string
                            let path = string(item.path)
                            let argv <- [daslang, "-compile-only", "-dasroot", ".", path]
                            let rc = unsafe(popen_argv(argv, timeout, $(f) {
                                if (f != null) {
                                    out := fread(f)
                                }
                            }))
                            outCh |> push_clone(SweepResult(index = item.index, rc = rc, out = out))
                            outCh |> notify()
                        }
                        inCh |> release()
                        outCh |> release()
                        done |> notify_and_release()
                    }
                }
                for (i in range(n)) {
                    inCh |> push_clone(SweepItem(index = i, path = files[i]))
                    inCh |> notify()
                }
                for (r in each_clone(outCh, type<SweepResult>)) {
                    if (r.index >= 0 && r.index < n) {
                        results[r.index].index = r.index
                        results[r.index].rc = r.rc
                        results[r.index].out := r.out
                    }
                }
                done |> join()
            }
        }
    }
    return <- results
}

//! the per-PR form of CI's examples and tutorial runs: does every program root still compile
def gate_compile_sweep(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let sweep <- collect_sweep_roots()
    let total = length(sweep.roots)
    if (total == 0) {
        return GateResult(name = "compile-sweep", status = GateStatus.Skip,
            seconds = seconds_since(t0),
            detail = "no program roots found under {join(SWEEP_TREES, ", ")}")
    }
    //! cores, not get_total_hw_threads(): the latter is the jobque's own worker count (5 on an 18-core M5)
    let workers = compute_worker_count(total, ctx.jobs > 0 ? ctx.jobs : get_total_hw_cores())
    let runs <- run_sweep_workers(ctx.daslang, sweep.roots, workers, 300.0)
    var red = 0
    let output = build_string() $(w) {
        for (root, r in sweep.roots, runs) {
            continue if (r.rc == 0)
            red ++
            w |> write("=== {root} (exit {r.rc}) ===\n{r.out}\n")
        }
    }
    let shape = build_string() $(w) {
        w |> write("a {workers}-wide pool; {sweep.engine_left_out} dasLLAMA root(s) left to CI,")
        w |> write(" {length(SWEEP_EXCLUDED)} trees excluded")
        for (dir, why in keys(sweep.uninstalled), values(sweep.uninstalled)) {
            w |> write("; SKIP {dir}, packages not installed: {why}")
        }
    }
    if (red > 0) {
        return GateResult(name = "compile-sweep", status = GateStatus.Fail, seconds = seconds_since(t0),
            detail = "{red} of {total} program root(s) fail to compile - {shape}", output = output)
    }
    return GateResult(name = "compile-sweep", status = GateStatus.Pass, seconds = seconds_since(t0),
        detail = "{total} program root(s) compile - {shape}")
}

//! CI's "Run utils tests" step: every utils/*/tests suite through the cmake target
def gate_utils_tests(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.build_dir)) {
        return GateResult(name = "utils-tests", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no configured build dir — cmake -B build first")
    }
    let built = build_gate_target(ctx, "utils-tests", "run_utils_tests_products",
        "run_utils_tests is not in this build config (it needs dasLLVM)",
        "run_utils_tests_products did not build", t0)
    if (built.status != GateStatus.Pass) return built
    let build_s = seconds_since(t0)
    let list_file = path_join(ctx.build_dir, "run_utils_tests.txt")
    let suites <- utils_suites(fread(list_file))
    if (empty(suites)) {
        return GateResult(name = "utils-tests", status = GateStatus.Fail,
            seconds = seconds_since(t0),
            detail = "{list_file} names no suite - configure the build again")
    }
    var argvs : array<array<string>>
    argvs |> reserve(length(suites))
    for (suite in suites) {
        var inscope argv <- [ctx.daslang, "dastest/dastest.das", "--", "--failures-only"]
        if (suite.compile_only) {
            argv |> push("--compile-only")
        }
        argv |> push("--test")
        argv |> push(suite.path)
        argvs |> emplace(argv)
    }
    let runs <- run_chunk_workers(argvs)
    var outputs, failed : array<string>
    var timed : array<tuple<secs : float; path : string>>
    outputs |> reserve(length(suites))
    timed |> reserve(length(suites))
    for (suite, r in suites, runs) {
        timed |> push((secs = r.seconds, path = suite.path))
        let verb = suite.compile_only ? "Compiling" : "Running"
        outputs |> push("{verb} tests {suite.path}\n{r.stdout}")
        if (r.exit_code != 0) {
            failed |> push(suite.path)
        }
    }
    let total_s = seconds_since(t0)
    let run_s = total_s - build_s
    var rows <- ["build {fmt(":.1f", float(build_s))}s + run {fmt(":.1f", float(run_s))}s"]
    sort(timed) <| cmp_by(-_.secs)
    for (t, i in timed, count()) {
        break if (i == 5)
        rows |> push("{fmt(":8.1f", t.secs)}s  {t.path}")
    }
    let all_pass = empty(failed)
    return GateResult(name = "utils-tests", status = all_pass ? GateStatus.Pass : GateStatus.Fail,
        seconds = total_s, detail = all_pass ? "" : "utils suites failed: {join(failed, ", ")}",
        output = join(outputs, "\n"), breakdown = join(rows, "\n"))
}

// ===== test suites =====

def slowest_files_block(out : string) : string {
    var rows : array<string>
    var inside = false
    for (raw in split(out, "\n")) {
        var ln = strip(raw)
        if (ln |> starts_with("[I] ")) {
            ln = slice(ln, 4)
        }
        if (find(ln, "slowest files:") >= 0) {
            inside = true
            rows |> push(ln)
            continue
        }
        if (inside) {
            break if (empty(ln) || !is_number(first_character(ln)) || find(ln, "s  ") <= 0)
            rows |> push(ln)
        }
    }
    return join(rows, "\n")
}

//! Runs a test sweep as one gate. `t_gate`, when set, is the gate's own start - a build ran
//! ahead of the sweep, and the gate's seconds must count it, with the split in the breakdown.
def run_test_gate(name : string; args : array<string>; fail_hint : string; t_gate : int64 = 0l) : GateResult {
    let t0 = ref_time_ticks()
    let r = run_argv(args, 3600.0)
    let run_s = seconds_since(t0)
    let total_s = t_gate != 0l ? seconds_since(t_gate) : run_s
    var breakdown = slowest_files_block(r.out)
    if (t_gate != 0l) {
        let build_line = "build {fmt(":.1f", float(total_s - run_s))}s + run {fmt(":.1f", float(run_s))}s"
        breakdown = empty(breakdown) ? build_line : "{build_line}\n{breakdown}"
    }
    return GateResult(name = name, status = r.rc == 0 ? GateStatus.Pass : GateStatus.Fail,
        seconds = total_s, detail = r.rc == 0 ? "" : fail_hint, output = r.out, breakdown = breakdown)
}

// build-gate failure triage. LNK1104 on bin outputs = a live daslang process
// holds the file (make_pr's AOT build row). The unavoidable case:
// a DLL-flavor daslang
// import-links libDaScriptDyn*.dll, so the daslang HOSTING preflight pins
// them and no child build can ever relink — SKIP with a two-step hint
// (CI's static daslang doesn't have this; fresh targets skip the relink).
def classify_build_fail(gate, base : string; r : tuple<rc : int; out : string>; daslang : string; t0 : int64) : GateResult {
    var detail = base
    var status = GateStatus.Fail
    if (find(r.out, "LNK1104") >= 0) {
        if (fexist(path_join(dir_name(daslang), "libDaScriptDyn_runtime.dll"))) {
            status = GateStatus.Skip
            detail = "DLL-flavor daslang pins libDaScriptDyn*.dll, so preflight's own host blocks the relink — build the gate's targets from a plain shell once, then re-run (fresh targets skip the relink)"
        } else {
            detail = "{base} — LNK1104: a running daslang/daslang-live/MCP process is locking build outputs; stop it and re-run"
        }
    }
    return GateResult(name = gate, status = status, seconds = seconds_since(t0), detail = detail, output = r.out)
}

//! Builds `target` for `gate`: Pass when it built, Skip with `absent`
//! when this build has no such target, else what `failed` came to.
def private build_gate_target(ctx : PreflightCtx; gate, target, absent, failed : string;
                              t0 : int64) : GateResult {
    let b = run_build(ctx, ["cmake", "--build", ctx.build_dir, "--config", ctx.config,
        "--target", target, "--parallel", cmake_jobs(ctx)])
    if (b.rc == 0) {
        return GateResult(name = gate, status = GateStatus.Pass, seconds = seconds_since(t0))
    }
    if (unknown_target(b.out)) {
        return GateResult(name = gate, status = GateStatus.Skip, seconds = seconds_since(t0),
            output = b.out, detail = absent)
    }
    return classify_build_fail(gate, failed, b, ctx.daslang, t0)
}

def gate_tests_interp(ctx : PreflightCtx) : GateResult {
    let workers = default_isolated_threads(get_total_hw_threads())
    // 2x CI's per-file cap: the chained run executes suites while other gates load the
    // same cores, and CI's 30 measures scheduler pressure there, not the test
    return run_test_gate("tests-interp",
        [ctx.daslang, "dastest/dastest.das", "--", "--failures-only", "--timing-outliers", "10",
            "--max-file-time", "60", "--isolated-mode", "--isolated-mode-threads", "{workers}",
            "--batch", "20", "--test-timeout", "60", "--timeout", "1800", "--test", "tests"],
        "interpreter suite failures")
}

typedef ProbeResult = tuple<ok : bool; out : string>

//! runs a no-op main after the `requires` lines, -jit when `jit`
def private probe_program(ctx : PreflightCtx; jit : bool; requires : string) : ProbeResult {
    let probe_file = unique_temp_path("preflight_probe", ".das")
    let program = "options gen2\n{requires}[export]\ndef main() \{\n    print(\"ok\\n\")\n\}\n"
    if (!fwrite(probe_file, program)) {
        return (ok = false, out = "cannot write the probe file {probe_file}")
    }
    var argv <- [ctx.daslang]
    if (jit) {
        argv |> push("-jit")
    }
    argv |> push(probe_file)
    let probe = run_argv(argv, 600.0)
    remove(probe_file)
    return (ok = probe.rc == 0, out = probe.out)
}

def gate_watchdog(ctx : PreflightCtx; jit : bool) : GateResult {
    let t0 = ref_time_ticks()
    let name = jit ? "watchdog-jit" : "watchdog-interp"
    let probe = probe_program(ctx, jit, "require dashv\nrequire stddlg\nrequire stbimage\n")
    if (!probe.ok) {
        let needs = "{jit ? "dasLLVM, " : ""}dasHV, dasStdDlg and dasStbImage"
        return GateResult(name = name, status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "the probe failed (see output) - tests/watchdog needs a daslang with {needs}",
            output = probe.out)
    }
    var argv <- [ctx.daslang, "dastest/dastest.das"]
    if (jit) {
        argv |> push_from(["-jit", "--", "--jit-opt-level=3"])
    } else {
        argv |> push("--")
    }
    argv |> push_from(["--failures-only", "--timing-outliers", "10", "--timeout", "1800",
        "--test", "tests/watchdog"])
    return run_test_gate(name, argv, "tests/watchdog failures")
}

def gate_tests_jit(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    let probe = probe_program(ctx, true, "")
    if (!probe.ok) {
        return GateResult(name = "tests-jit", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "JIT probe failed (see output) — most common cause: daslang built without dasLLVM (-DDAS_LLVM_DISABLED=OFF)", output = probe.out)
    }
    // Isolated-parallel like CI's run_tests_jit (~3x faster than sequential, identical
    // pass/fail set; workers mint the dll cache themselves). Timeout matches CI's 1800.
    return run_test_gate("tests-jit",
        [ctx.daslang, "dastest/dastest.das", "-jit", "--", "--jit-opt-level=3", "--failures-only", "--timing-outliers", "10",
            "--max-file-time", "{ctx.jit_max_file_time}", "--isolated-mode",
            "--isolated-mode-threads", "{ctx.jit_jobs}", "--batch", "20",
            "--test-timeout", "60", "--timeout", "1800", "--test", "tests"],
        "JIT suite failures")
}

def gate_tests_cpp(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.build_dir)) {
        return GateResult(name = "tests-cpp", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no configured build dir — cmake -B build first")
    }
    let b = run_build(ctx, ["cmake", "--build", ctx.build_dir, "--config", ctx.config,
        "--target", "tests-cpp-small", "--parallel", cmake_jobs(ctx)])
    if (b.rc != 0) {
        return classify_build_fail("tests-cpp", "the small C++ test binaries did not build",
            b, ctx.daslang, t0)
    }
    var args <- ["ctest", "--test-dir", ctx.build_dir]
    if (ctx.multi_config) {
        args |> push("--build-config")
        args |> push(ctx.config)
    }
    args |> push("-L")
    args |> push("small")
    args |> push("--no-tests=error")
    args |> push("--output-on-failure")
    return run_test_gate("tests-cpp", args, "ctest -L small failures")
}

//! The build fan-out for every cmake invocation: the user's ``-j`` when set, else hardware
//! threads. A bare ``--parallel`` is unlimited ``make -j`` on the Makefile generator.
def cmake_jobs(ctx : PreflightCtx) : string => "{ctx.jobs > 0 ? ctx.jobs : get_total_hw_threads()}"

def gate_tests_aot(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.build_dir)) {
        return GateResult(name = "tests-aot", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no configured build dir — cmake -B build first")
    }
    let absent = ("test_aot target not in this build config (DAS_AOT_EXAMPLES_DISABLED, " +
        "or 32-bit Windows) — the AOT suite runs on 64-bit CI lanes")
    let built = build_gate_target(ctx, "tests-aot", "test_aot", absent,
        "test_aot build failed (new test dirs need tests/aot/CMakeLists.txt registration)", t0)
    if (built.status != GateStatus.Pass) return built
    var test_aot = path_join(dir_name(ctx.daslang), "test_aot")
    if (!fexist(test_aot) && fexist("{test_aot}.exe")) {
        test_aot = "{test_aot}.exe"
    }
    if (!fexist(test_aot)) {
        return GateResult(name = "tests-aot", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "test_aot binary not found next to daslang ({test_aot})")
    }
    let workers = default_isolated_threads(get_total_hw_threads())
    // 2x CI's per-file cap - same chained-load reasoning as gate_tests_interp
    var g <- run_test_gate("tests-aot",
        [test_aot, "dastest/dastest.das", "--", "--use-aot", "--failures-only",
            "--timing-outliers", "10", "--max-file-time", "60", "--isolated-mode",
            "--isolated-mode-threads", "{workers}", "--batch", "20", "--test-timeout", "60",
            "--timeout", "1800", "--test", "tests"],
        "AOT suite failures", t0)
    if (g.status == GateStatus.Fail) {
        if (find(g.output, "error[50101]") >= 0) {
            g.detail = "AOT link failed: error[50101] → skills/internal/aot_hash_desync_debugging.md"
        } else {
            g.detail = "AOT-only failures in {failed_files_block(g.output)} — green under -jit/interp means the AOT emitter (daslib/aot_cpp.das) or aot.h"
        }
    }
    return <- g
}

def gate_sequence(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.build_dir)) {
        return GateResult(name = "sequence", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no configured build dir — cmake -B build first")
    }
    let b = run_argv(["cmake", "--build", ctx.build_dir, "--config", ctx.config, "--target",
        "dasModuleGlfw", "dasModuleLiveHost", "dasModuleHV", "dasModuleAudio",
        "dasModulePUGIXML", "dasModuleStbImage", "--parallel", cmake_jobs(ctx)])
    if (b.rc != 0) {
        let lower = to_lower(b.out)
        if (find(lower, "unknown target") >= 0 || find(lower, "no rule to make target") >= 0 || find(lower, "does not exist") >= 0) {
            return GateResult(name = "sequence", status = GateStatus.Skip, seconds = seconds_since(t0),
                detail = "module targets missing — configure with release modules ON (ci/release_modules.txt)", output = b.out)
        }
        return classify_build_fail("sequence", "module build failed", b, ctx.daslang, t0)
    }
    let cwd = getcwd()
    // both smoke scripts honor $BIN (multi-config layouts put daslang in
    // bin/<Config>); daslang has no setenv, so inject via the shell
    let bin_dir = dir_name(ctx.daslang)
    var args : array<string>
    if (get_platform_name() == "windows") {
        let shell = tool_available("pwsh") ? "pwsh" : "powershell"
        // single-quoted PS literals: escape embedded quotes by doubling
        let bin_dir_ps = replace(bin_dir, "'", "''")
        let cwd_ps = replace(cwd, "'", "''")
        let cmd = "$env:BIN = '{bin_dir_ps}'; & 'examples/games/sequence/ci_smoke_test.ps1' '{cwd_ps}'; exit $LASTEXITCODE"
        args <- [shell, "-NoProfile", "-Command", cmd]   // nolint:PERF030 — fresh empty target, branch-initialized
    } else {
        args <- ["env", "BIN={bin_dir}", "bash", "examples/games/sequence/ci_smoke_test.sh", cwd]   // nolint:PERF030 — fresh empty target, branch-initialized
        if (get_platform_name() == "linux" && !has_env_variable("DISPLAY")) {
            // xvfb-run is a wrapper script: -h is its documented flag; --version
            // support varies by distro version
            if (tool_available("xvfb-run", "-h")) {
                var wrapped <- ["xvfb-run", "-a"]
                wrapped |> push_from(args)
                delete args
                args <- wrapped
            } else {
                return GateResult(name = "sequence", status = GateStatus.Skip, seconds = seconds_since(t0),
                    detail = "headless linux without xvfb-run — apt-get install xvfb")
            }
        }
    }
    return run_test_gate("sequence", args, "sequence smoke failed (examples/games/sequence/ci_smoke_test.*)", t0)
}

def gate_imgui(ctx : PreflightCtx) : GateResult {
    let t0 = ref_time_ticks()
    if (empty(ctx.build_dir)) {
        return GateResult(name = "imgui", status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "no configured build dir — cmake -B build first")
    }
    let b = run_argv(["cmake", "--build", ctx.build_dir, "--config", ctx.config, "--target",
        "daslang-live", "dasModuleLiveHost", "dasModuleGlfw", "dasModuleHV", "dasModuleClipboard",
        "dasModulePUGIXML", "dasModuleStbImage", "dasModuleImgui", "imguiApp", "imguiAppHeadless", "--parallel", cmake_jobs(ctx)])
    if (b.rc != 0) {
        let lower = to_lower(b.out)
        if (find(lower, "unknown target") >= 0 || find(lower, "no rule to make target") >= 0 || find(lower, "does not exist") >= 0) {
            return GateResult(name = "imgui", status = GateStatus.Skip, seconds = seconds_since(t0),
                detail = "imgui module targets missing — configure with DAS_IMGUI_DISABLED=OFF (needs dasGlfw + dasClipboard on)", output = b.out)
        }
        return classify_build_fail("imgui", "imgui module build failed", b, ctx.daslang, t0)
    }
    // modules/dasImgui/tests lies outside tests/, so --test tests/ sweeps
    // never reach it — the gate targets the folder directly.
    // glfw_synth cannot pass headless (no GLFW event queue);
    // embedded_terminal needs the Windows-only ConPTY backend, so only Windows runs it
    var argv <- [ctx.daslang, "dastest/dastest.das", "--", "--test", "modules/dasImgui/tests", "--headless",
        "--isolated-mode", "--isolated-mode-threads", "4", "--timeout", "600", "--failures-only",
        "--exclude", "glfw_synth"]
    if (get_platform_name() != "windows") {
        argv |> push("--exclude")
        argv |> push("embedded_terminal")
    }
    return run_test_gate("imgui", argv,
        "dasImgui playwright suite failed (nightly_imgui.yml is its only CI lane — this local gate is the only pre-merge check)", t0)
}

//! Diff-scoped: nothing outside modules/dasLLAMA/ reaches these suites.
def gate_dasllama(ctx : PreflightCtx; suite : string) : GateResult {
    let name = "dasllama-{suite}"
    let t0 = ref_time_ticks()
    let changed = run_argv(["git", "diff", "--name-only", "{ctx.base}..HEAD"])
    if (changed.rc != 0) {
        return GateResult(name = name, status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "git diff {ctx.base}..HEAD failed - fetch origin first")
    }
    if (!has_path_under(non_empty_lines(changed.out), "modules/dasLLAMA/")) {
        return GateResult(name = name, status = GateStatus.Skip, seconds = seconds_since(t0),
            detail = "nothing under modules/dasLLAMA/ changed vs {ctx.base}")
    }
    return run_test_gate(name, [ctx.daslang, "-jit", "modules/dasLLAMA/tests/run.das", "--", "--suite", suite],
        "dasLLAMA {suite} suite failures - each file's log path is on its DONE line", t0)
}

// ===== orchestration =====

//! tiers: `fast` runs serially first on every run and a red stops
//! the run; `lane` runs under --full or when --only names it,
//! every lane at once (their `cmake --build` steps in turn), so the
//! wall is the longest lane; `module` never runs from a tier -
//! `--only <gate>`
//! runs it when the module is the work. `reach`: the path prefixes whose change reaches the gate (the core
//! reaches everything; empty = the gate runs whatever changed)
struct GateInfo {
    name : string
    tier : string
    doc : string
    reach : array<string>
}

def gate_table() : array<GateInfo> {
    return <- [
        GateInfo(name = "untracked", tier = "fast", doc = "no untracked files at PR time — commit, delete, or ignore each"),
        GateInfo(name = "format", tier = "fast", doc = "formatter --verify on tracked .das (mirrors CI)"),
        GateInfo(name = "lint", tier = "fast",
                 doc = "lint changed .das and .md on two rails (host, linux-mirror), zero warnings;"
                     + " added .das lines within CI's length limits (code 100, comments 70)"),
        GateInfo(name = "hash-refs", tier = "fast", doc = "no bare #N in branch commit messages that GitHub would mislink - ledger cites spell out or backtick"),
        GateInfo(name = "review-md", tier = "fast", doc = "REVIEW.das gates of every folder the diff touches (utils/internal/review-md; CI's extended_checks step runs every gate)"),
        GateInfo(name = "review-md-tests", tier = "fast",
            doc = ("the review-md discovery suites (walker fixtures, make-pr gate tests,"
                + " preflight's own) when the diff touches a REVIEW.das, the kernel census"
                + " or those tools (mirrors CI's extended_checks step)")),
        GateInfo(name = "md-ascii", tier = "fast", doc = "ci/fix_md_ascii.py --check when the diff touches .md (mirrors CI's Markdown ASCII gate in extended_checks)"),
        GateInfo(name = "ast-verify", tier = "fast",
            doc = ("daslang -dry-run --ast-verify-batch on changed .das (parallel, 600s/file;"
                + " mirrors CI) - an AST verify line, a crash, or a timeout fails")),
        GateInfo(name = "cpp-syntax", tier = "fast", doc = "clang frontend pass on changed C++; header change → full src+tests-cpp sweep"),
        GateInfo(name = "dasgen", tier = "fast",
            doc = "gen_bind.das freshness vs src/builtin/*_gen.inc",
            reach <- ["src/builtin/", "utils/internal/dasgen/"]),
        GateInfo(name = "ci-das", tier = "fast", doc = "compile-only sweep of CI-only das surface (ci_only_das.txt)"),
        GateInfo(name = "ci-matrix", tier = "fast", doc = "python3 ci/test_ci_matrix.py - the CI job matrices per event and the extended_checks role conditions (mirrors CI's core-role step)", reach <- [".github/", "ci/"]),
        GateInfo(name = "compile-sweep", tier = "fast", doc = "compile-only of every program root under utils/, examples/, tutorials/ and the modules' examples and utils, in parallel (the per-PR form of CI's examples and tutorial runs)"),
        GateInfo(name = "docs", tier = "lane",
            doc = "the seven doc.yml gates (das2rst, imgui2rst, vulkan2rst, stubs, " +
                "uncategorized, docs/untracked, sphinx html)",
            reach <- ["doc/", "daslib/", "src/builtin/", "modules/dasImgui/", "modules/dasVulkan/",
                "modules/dasLLAMA/dasllama/"]),
        GateInfo(name = "tests-cpp", tier = "lane", doc = "build tests-cpp-small + ctest -L small"),
        GateInfo(name = "tests-interp", tier = "lane", doc = "full interpreter suite"),
        GateInfo(name = "tests-jit", tier = "lane", doc = "full JIT suite (skips when dasLLVM absent)"),
        GateInfo(name = "watchdog-interp", tier = "lane",
            doc = "tests/watchdog under the interpreter - the sweeps skip the folder"
                + " (CI: the nightly's run_tests_watchdog)"),
        GateInfo(name = "watchdog-jit", tier = "lane",
            doc = "tests/watchdog under -jit (skips when dasLLVM absent)"),
        GateInfo(name = "tests-aot", tier = "lane",
            doc = "build test_aot + full AOT suite (per-PR CI compiles only the subset; " +
                "the sweep is nightly's)"),
        GateInfo(name = "utils-tests", tier = "lane",
            doc = "the suites of run_utils_tests - every utils/*/tests suite"
                + " (mirrors CI's extended_checks step)",
            reach <- ["utils/"]),
        GateInfo(name = "sequence", tier = "module",
            doc = "sequence game release smoke; nightly CI - run it when working on the game",
            reach <- ["examples/games/sequence/"]),
        GateInfo(name = "imgui", tier = "module",
            doc = "dasImgui playwright suite; nightly CI - run it when working on dasImgui",
            reach <- ["modules/dasImgui/", "modules/dasGlfw/", "modules/dasClipboard/"]),
        GateInfo(name = "dasllama-model-free", tier = "module", doc = "dasLLAMA model-free suite via tests/run.das - the module's every-change gate (run.das -- --changed while working)", reach <- ["modules/dasLLAMA/"]),
        GateInfo(name = "dasllama-stocked", tier = "module", doc = "dasLLAMA stocked suite - every model-gated file; a PR's run on a box with models is run.das -- --changed, which has no lane", reach <- ["modules/dasLLAMA/"])
    ]
}

//! --only and --skip name gates outright; otherwise the fast tier always runs, the lane tier under --full,
//! and the module tier never
def want_gate(cfg : Config; info : GateInfo) : bool {
    let only_list <- split_trimmed(cfg.only, ",")
    let skip_list <- split_trimmed(cfg.skip, ",")
    for (s in skip_list) {
        if (s == info.name) return false
    }
    if (!empty(only_list)) {
        for (o in only_list) {
            if (o == info.name) return true
        }
        return false
    }
    return tier_runs(info.tier, cfg.full)
}

def private lane_child_argv(ctx : PreflightCtx; cfg : Config;
                            name, build_lock : string) : array<string> {
    var av <- lane_child_head(ctx.daslang, name)
    av |> push_from(["--base", cfg.base,
               "--daslang", ctx.daslang, "--build-dir", cfg.build_dir,
               "--build-lock", build_lock])
    if (cfg.jobs > 0) {
        av |> push("-j")
        av |> push("{cfg.jobs}")
    }
    if (cfg.jit_jobs >= 0) {
        av |> push("--jit-jobs")
        av |> push("{cfg.jit_jobs}")
    }
    if (cfg.jit_max_file_time >= 0.0) {
        av |> push("--jit-max-file-time")
        av |> push("{cfg.jit_max_file_time}")
    }
    if (!empty(cfg.config_file)) {
        av |> push("--config-file")
        av |> push(cfg.config_file)
    }
    if (cfg.verbose) {
        av |> push("-v")
    }
    return <- av
}

//! a lane child's own verdict lines are the lane's result
def private lane_verdicts(name, out : string; exit_code : int; verbose : bool) : array<GateResult> {
    var results : array<GateResult>
    var inscope reports <- parse_gate_reports(out)
    if (empty(reports)) {
        results |> emplace(GateResult(name = name, status = GateStatus.Fail,
            detail = "lane child exited {exit_code} without a verdict", output = out))
        return <- results
    }
    results |> reserve(length(reports))
    for (rep in reports) {
        var r = GateResult(name = rep.name, seconds = rep.seconds, detail = rep.detail,
            breakdown = rep.breakdown)
        r.status = (rep.tag == "PASS" ? GateStatus.Pass
            : (rep.tag == "SKIP" ? GateStatus.Skip : GateStatus.Fail))
        if (r.status == GateStatus.Fail || verbose) {
            r.output = out
        }
        results |> emplace(r)
    }
    return <- results
}

//! every lane at once (one thread per child), so the wall is the
//! longest lane
def private run_lanes(ctx : PreflightCtx; cfg : Config; names : array<string>;
                      build_lock : string) : array<GateResult> {
    var argvs : array<array<string>>
    argvs |> reserve(length(names))
    for (name in names) {
        var inscope av <- lane_child_argv(ctx, cfg, name, build_lock)
        argvs |> emplace(av)
    }
    let children <- run_chunk_workers(argvs)
    var results : array<GateResult>
    results |> reserve(length(names) + 8)   // the docs lane reports its seven gates
    for (name, child in names, children) {
        results |> push_from(lane_verdicts(name, child.stdout, child.exit_code, cfg.verbose))
    }
    return <- results
}

def private gate_will_run(ctx : PreflightCtx; cfg : Config; info : GateInfo) : bool =>
    want_gate(cfg, info) && gate_reached(!empty(cfg.only), ctx.changed_all, info.reach)

def private skip_gate(var results : array<GateResult>; name : string; verbose : bool;
                      why : string) {
    var r = GateResult(name = name, status = GateStatus.Skip, detail = why)
    report_gate(r, verbose)
    results |> emplace(r)
}

[arch(at="README.md#docs-early")]
def private docs_starts_early(ctx : PreflightCtx; cfg : Config) : bool {
    return false if (get_platform_name() != "windows")
    for (info in gate_table()) {
        continue if (info.name != "docs")
        return gate_will_run(ctx, cfg, info) && runs_in_child(info.tier, cfg.serial)
    }
    return false
}

[arch(at="README.md#build-first")]
def private builds_test_hosts_first(ctx : PreflightCtx; cfg : Config) : bool {
    return false if (empty(ctx.build_dir) || !empty(cfg.build_lock))
    for (info in gate_table()) {
        if (relinks_test_hosts(info.name) && gate_will_run(ctx, cfg, info)) return true
    }
    return false
}

def private builds_standalone_tools_first(ctx : PreflightCtx; cfg : Config) : bool {
    for (info in gate_table()) {
        if (rewrites_standalone_tools(info.name) && gate_will_run(ctx, cfg, info)) return true
    }
    return false
}

def private build_test_hosts(ctx : PreflightCtx; standalone_tools : bool) : GateResult {
    let t0 = ref_time_ticks()
    var built = build_gate_target(ctx, "build", "das_test_hosts",
        "das_test_hosts is not in this build config", "das_test_hosts did not build", t0)
    if (built.status != GateStatus.Pass) return built
    if (standalone_tools) {
        let tools = build_gate_target(ctx, "build", "check_standalone_exes", "",
            "the standalone das-fmt and das-lint did not build", t0)
        if (tools.status == GateStatus.Fail) return tools
    }
    built.seconds = seconds_since(t0)
    built.detail = "the binaries the gates run are up to date"
    return built
}

def status_tag(s : GateStatus) : string {
    if (s == GateStatus.Pass) return "PASS"
    if (s == GateStatus.Fail) return "FAIL"
    return "SKIP"
}

def report_gate(r : GateResult; verbose : bool) {
    let secs = fmt(":.1f", float(r.seconds))
    var timing = ""
    if (r.seconds > 0.05lf) {
        timing = " ({secs}s)"
    }
    var detail = ""
    if (!empty(r.detail)) {
        detail = " — {r.detail}"
    }
    let level = r.status == GateStatus.Fail ? LOG_ERROR : LOG_INFO
    let tag = status_tag(r.status)
    to_log(level, "[{tag}] {r.name}{timing}{detail}\n")
    for (ln in split(r.breakdown, "\n")) {
        if (!empty(ln)) {
            to_log(level, "       {ln}\n")
        }
    }
    if ((r.status == GateStatus.Fail || verbose) && !empty(r.output)) {
        to_log(level, "{r.output}\n")
    }
}

[export]
def main() : int { // nolint:STYLE037,STYLE038 — the gate loop + CLI surface; the phases ARE the readability
    default_log_floor_to_info()
    var args_r <- parse_args(type<Config>)
    if (args_r |> is_err) {
        to_log(LOG_ERROR, "error: {args_r |> unwrap_err}\n\n")
        print_help(get_command_info(type<Config>), "preflight")
        return 1
    }
    let cfg <- args_r |> move_unwrap
    if (cfg.help) {
        print_help(get_command_info(type<Config>), "preflight")
        return 0
    }
    if (cfg.list_gates) {
        for (info in gate_table()) {
            let reach = empty(info.reach) ? "any change" : "reach: {join(info.reach, " ")} (+core)"
            to_log(LOG_INFO, "{info.name}\t{info.tier}\t{reach}\t{info.doc}\n")
        }
        return 0
    }
    if (!fexist("dastest/dastest.das") || !fexist("CMakeLists.txt")) {
        to_log(LOG_ERROR, "preflight must run from the daslang repo root (dastest/dastest.das not found in cwd)\n")
        return 1
    }

    if (cfg.jit_jobs < -1) {
        to_log(LOG_ERROR, "--jit-jobs must be -1 (config/default), 0 (automatic), or positive\n")
        return 1
    }
    if (!valid_jit_max_file_time_override(cfg.jit_max_file_time)) {
        to_log(LOG_ERROR, "--jit-max-file-time must be -1 (config/default) or non-negative\n")
        return 1
    }

    let settings_path = empty(cfg.config_file) ? default_preflight_config_path() : cfg.config_file
    var settings_error : string
    let settings = load_preflight_settings(settings_path, settings_error)
    if (!empty(settings_error)) {
        to_log(LOG_ERROR, "invalid preflight config {settings_path}: {settings_error}\n")
        return 1
    }
    let automatic_jit_jobs = default_isolated_threads(get_total_hw_threads())
    let configured_jit_jobs = settings.jit_threads > 0 ? settings.jit_threads : automatic_jit_jobs
    let jit_jobs = (cfg.jit_jobs < 0
        ? configured_jit_jobs
        : (cfg.jit_jobs == 0 ? automatic_jit_jobs : cfg.jit_jobs))
    let jit_max_file_time = (cfg.jit_max_file_time < 0.0
        ? settings.jit_max_file_time
        : cfg.jit_max_file_time)

    var ctx = PreflightCtx(base = cfg.base, jobs = cfg.jobs,
                           jit_jobs = jit_jobs,
                           jit_max_file_time = jit_max_file_time,
                           verbose = cfg.verbose,
                           build_lock = cfg.build_lock)
    ctx.daslang = find_daslang(cfg.daslang_bin)
    if (empty(ctx.daslang)) {
        to_log(LOG_ERROR, "daslang binary not found — build it (cmake --build build --target daslang) or pass --daslang / set DASLANG\n")
        return 1
    }
    ctx.config = detect_build_config(ctx.daslang)
    // A complete full run executes every interpreter/JIT/AOT file. Debug
    // is useful for focused diagnosis, but turns that matrix into a tens-of-
    // minutes trap and does not represent CI performance. Subset runs remain
    // available with --only/--skip when Debug coverage is intentional.
    if (cfg.full && empty(cfg.only) && empty(cfg.skip) && ctx.config != "Release") {
        to_log(LOG_ERROR,
            "full preflight requires a Release daslang; got {ctx.config} at {ctx.daslang}\n" +
            "rebuild Release first (on Windows, stop a locking utils/mcp/main.das host; its watcher restarts it)\n")
        return 1
    }
    if (fexist(path_join(cfg.build_dir, "CMakeCache.txt"))) {
        ctx.build_dir = cfg.build_dir
        ctx.multi_config = is_multi_config_generator(cmake_build_generator(cfg.build_dir))
    }
    let clang_info = find_clang(cfg.clang, ctx.build_dir)
    ctx.clang = clang_info.exe
    ctx.clang_is_cl = clang_info.is_cl
    collect_changed_files(cfg.base, ctx.changed_das, ctx.changed_md, ctx.changed_cpp, ctx.changed_cxx_other, ctx.changed_hdr)
    ctx.changed_all <- collect_changed_paths(cfg.base)

    let tier = cfg.full ? "full" : "fast"
    let n_das = length(ctx.changed_das)
    let n_md = length(ctx.changed_md)
    let n_cpp = length(ctx.changed_cpp)
    to_log(LOG_INFO, "preflight: {tier} tier; daslang={ctx.daslang}; base={cfg.base}; {n_das} das / {n_md} md / {n_cpp} cpp changed\n")
    let settings_label = fexist(settings_path) ? settings_path : "built-in defaults"
    to_log(LOG_INFO, "preflight: JIT workers={ctx.jit_jobs}; max-file-time={ctx.jit_max_file_time}s; settings={settings_label}\n")

    var results : array<GateResult>
    let t_all = ref_time_ticks()
    var lanes : array<string>
    let lanes_build_lock = unique_temp_path("preflight_build", ".lock")
    var hosts_failed = false
    if (builds_test_hosts_first(ctx, cfg)) {
        to_log(LOG_INFO, "[RUN ] build\n")
        var built <- build_test_hosts(ctx, builds_standalone_tools_first(ctx, cfg))
        hosts_failed = built.status == GateStatus.Fail
        report_gate(built, cfg.verbose)
        results |> emplace(built)
    }
    var early_docs : process
    var early_docs_out : array<string>
    if (!hosts_failed && docs_starts_early(ctx, cfg)) {
        to_log(LOG_INFO, "[RUN ] docs, beside the fast tier\n")
        let noenv : array<string>
        let docs_argv <- lane_child_argv(ctx, cfg, "docs", lanes_build_lock)
        early_docs = unsafe(spawn_process(docs_argv, "", noenv))
    }
    for (info in gate_table()) {
        break if (cfg.fail_fast && hosts_failed)
        continue if (!want_gate(cfg, info))
        if (!gate_reached(!empty(cfg.only), ctx.changed_all, info.reach)) {
            results |> skip_gate(info.name, cfg.verbose,
                "nothing under {join(info.reach, ", ")} or the core changed vs {cfg.base}")
            continue
        }
        if (held_by_failed_build(info.tier, hosts_failed)) {
            results |> skip_gate(info.name, cfg.verbose, "not run: build failed")
            continue
        }
        if (runs_in_child(info.tier, cfg.serial)) {
            // deferred to run with the lanes; docs may be running already
            let docs_running = info.name == "docs" && early_docs != null
            if (!docs_running) {
                lanes |> push(info.name)
            }
            continue
        }
        to_log(LOG_INFO, "[RUN ] {info.name}\n")
        if (info.name == "docs") {
            var inscope doc_results : array<GateResult>
            gate_docs(ctx, doc_results)
            for (r in doc_results) {
                report_gate(r, cfg.verbose)
            }
            results |> push_from(doc_results)
        } else {
            var r = GateResult(name = info.name)
            if (info.name == "untracked") {
                r <- gate_untracked()
            } elif (info.name == "format") {
                r <- gate_format(ctx)
            } elif (info.name == "lint") {
                r <- gate_lint(ctx)
            } elif (info.name == "hash-refs") {
                r <- gate_hash_refs()
            } elif (info.name == "review-md") {
                r <- gate_review_md(ctx)
            } elif (info.name == "review-md-tests") {
                r <- gate_review_md_tests(ctx)
            } elif (info.name == "md-ascii") {
                r <- gate_md_ascii(ctx)
            } elif (info.name == "ast-verify") {
                r <- gate_ast_verify(ctx)
            } elif (info.name == "cpp-syntax") {
                r <- gate_cpp_syntax(ctx)
            } elif (info.name == "dasgen") {
                r <- gate_dasgen(ctx)
            } elif (info.name == "ci-das") {
                r <- gate_ci_das(ctx)
            } elif (info.name == "ci-matrix") {
                r <- gate_ci_matrix()
            } elif (info.name == "tests-cpp") {
                r <- gate_tests_cpp(ctx)
            } elif (info.name == "tests-interp") {
                r <- gate_tests_interp(ctx)
            } elif (info.name == "tests-jit") {
                r <- gate_tests_jit(ctx)
            } elif (info.name == "watchdog-interp") {
                r <- gate_watchdog(ctx, false)
            } elif (info.name == "watchdog-jit") {
                r <- gate_watchdog(ctx, true)
            } elif (info.name == "tests-aot") {
                r <- gate_tests_aot(ctx)
            } elif (info.name == "sequence") {
                r <- gate_sequence(ctx)
            } elif (info.name == "imgui") {
                r <- gate_imgui(ctx)
            } elif (info.name == "dasllama-model-free") {
                r <- gate_dasllama(ctx, "model-free")
            } elif (info.name == "dasllama-stocked") {
                r <- gate_dasllama(ctx, "stocked")
            } elif (info.name == "compile-sweep") {
                r <- gate_compile_sweep(ctx)
            } elif (info.name == "utils-tests") {
                r <- gate_utils_tests(ctx)
            }
            report_gate(r, cfg.verbose)
            results |> emplace(r)
        }
        var any_fail = false
        for (r in results) {
            if (r.status == GateStatus.Fail) {
                any_fail = true
                break
            }
        }
        if (early_docs != null) {
            unsafe(process_drain(early_docs) $(line) {
                early_docs_out |> push(line)
            })
        }
        break if (cfg.fail_fast && any_fail)
    }
    if (!empty(lanes) || early_docs != null) {
        let red <- [for (r in results); r.name; where r.status == GateStatus.Fail]
        if (!empty(red)) {
            results |> reserve(length(results) + length(lanes))
            if (early_docs != null) {
                unsafe(close_process(early_docs))
                lanes |> push("docs")
            }
            for (name in lanes) {
                results |> skip_gate(name, cfg.verbose, "not run: {join(red, ", ")} failed")
            }
        } else {
            if (!empty(lanes)) {
                to_log(LOG_INFO, "[RUN ] lanes at once: {join(lanes, ", ")}\n")
            }
            var lane_results <- run_lanes(ctx, cfg, lanes, lanes_build_lock)
            rmdir(lanes_build_lock)
            if (early_docs != null) {
                var rc = process_running
                while (rc == process_running) {
                    unsafe(process_drain(early_docs) $(line) {
                        early_docs_out |> push(line)
                    })
                    rc = unsafe(process_wait(early_docs, 0.5))
                }
                unsafe(process_drain(early_docs) $(line) {
                    early_docs_out |> push(line)
                })
                unsafe(close_process(early_docs))
                let docs_out = join(early_docs_out, "\n")
                lane_results |> push_from(lane_verdicts("docs", docs_out, rc, cfg.verbose))
            }
            for (r in lane_results) {
                report_gate(r, cfg.verbose)
            }
            results |> push_from(lane_results)
        }
    }

    var n_pass = 0
    var n_fail = 0
    var n_skip = 0
    for (r in results) {
        if (r.status == GateStatus.Pass) {
            n_pass ++
        } elif (r.status == GateStatus.Fail) {
            n_fail ++
        } else {
            n_skip ++
        }
    }
    let total_d = seconds_since(t_all)
    let total_s = fmt(":.1f", float(total_d))
    to_log(n_fail > 0 ? LOG_ERROR : LOG_INFO,
        "\npreflight: {n_pass} passed, {n_fail} failed, {n_skip} skipped in {total_s}s\n")
    var timed <- [for (r in results); (name = r.name, secs = r.seconds); where r.seconds > 0.05lf]
    sort(timed) <| cmp_by(-_.secs)
    if (length(timed) > 1 && total_d > 0.0lf) {
        to_log(LOG_INFO, "preflight: time by gate:\n")
        for (t in timed) {
            let pct = fmt(":3.0f", float(t.secs * 100.0lf / total_d))
            to_log(LOG_INFO, "  {fmt(":8.1f", float(t.secs))}s {pct}%  {t.name}\n")
        }
    }
    delete timed
    for (r in results) {
        if (r.status != GateStatus.Pass) {
            let tag = status_tag(r.status)
            var detail = ""
            if (!empty(r.detail)) {
                detail = " — {r.detail}"
            }
            to_log(r.status == GateStatus.Fail ? LOG_ERROR : LOG_INFO, "  [{tag}] {r.name}{detail}\n")
        }
    }

    return n_fail > 0 ? 1 : 0
}
