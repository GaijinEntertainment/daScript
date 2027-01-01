# Preflight - CI lane <-> local mirror

`daslang utils/internal/preflight/main.das` runs the **fast tier**: format, lint,
ast-verify, cpp-syntax, review-md, review-md-tests, md-ascii, hash-refs,
untracked, dasgen, ci-das,
ci-matrix (`python3 ci/test_ci_matrix.py`, when the diff touches `.github/` or `ci/`)
and compile-sweep (every program root under `utils/`, `examples/`, `tutorials/`
and the modules' examples and utils, compile-only, in parallel - the per-PR form
of CI's examples and tutorial runs), serially, and a red stops the run. `-- --full`
then runs the **lanes** at once - docs, tests-cpp, tests-interp, tests-jit,
watchdog-interp, watchdog-jit, tests-aot, utils-tests - so the wall is the longest lane
(`--serial` for diagnosis). What takes turns among them, which binaries are built before the
first gate, and when the docs lane starts, are `utils/internal/preflight/README.md#build-turn`,
`#build-first` and `#docs-early`. The two watchdog lanes
run `tests/watchdog`, which no sweep of `tests/` runs (`tests/.das_test` skips the folder):
its tests wait on supervised children for minutes. **Module gates** never run from a tier: `--only imgui`, `--only
sequence`, `--only dasllama-model-free` when the module is the work. A gate
with a **reach set** skips, with the reason, when nothing under its paths or the
core (`src/`, `include/`, `daslib/`, `dastest/`, `CMakeLists.txt`, `cmake/`)
changed; `--only` runs a gate whatever changed, and is otherwise the same run with the
unnamed gates left out - the lanes it names run at once. `--list-gates` prints tier, reach
and description; `--skip <names>` drops gates. A gate whose host tool or module is missing
reports `SKIP` with an install/rebuild hint. The budget the tiers serve: a full
run fits 20 minutes on the M5 box, or the gate is not in preflight.

Each gate line carries its breakdown indented underneath, on PASS as well as FAIL: the
build/run split for a gate that builds before it sweeps (`tests-aot`, `sequence`, `imgui`),
and dastest's `Top 10 slowest files` table for a suite sweep (preflight passes
`--timing-outliers 10`). The run closes with a time-by-gate table, largest first, so the gate
holding the wall clock names itself.

These gates mirror no CI lane:

- **dasllama-model-free / dasllama-stocked** - `<daslang> -jit modules/dasLLAMA/tests/run.das
  -- --suite model-free` and `--suite stocked` (the module's per-PR gates,
  `modules/dasLLAMA/tests/CLAUDE.md`), module tier: no tier runs them, `--only
  dasllama-model-free` / `--only dasllama-stocked` does, one at a time (two dasLLAMA suites
  never share a box). `model-free` is tens of minutes; `stocked` is tens of minutes on a box
  with models and a run of skips without them. On a failure (or under `--verbose`) the gate
  prints the runner's output; each file's log path is on its `DONE` line.
- **untracked** - `git ls-files --others --exclude-standard` must print nothing:
  commit, delete, or ignore each leftover (`.gitignore` when every clone mints
  it, `.git/info/exclude` for box-local keeps).
- **hash-refs** - a bare `#N` in `origin/master..HEAD` commit messages far below
  the repo's newest issue/PR number, which GitHub mislinks permanently once
  pushed (spelling: `skills/internal/make_pr.md`, the PR body section). SKIPs without `gh`.

**review-md** - the `REVIEW.das` gates of every folder the diff touches, the walk
`utils/internal/review-md/main.das` runs. CI's extended_checks `Run REVIEW.das gates` step runs
every gate in the tree; this gate is that lane's pre-push half, scoped to the diff.

`--full` is Release-only and fails immediately on a Debug host. Debug serves
`--only`/`--skip` subset diagnosis only - never as a substitute when a Windows
MCP process locks the Release runtime DLL: stop the worktree's
`utils/mcp/main.das` host and rebuild Release (the MCP watcher restarts it).

`<daslang>` = `bin/Release/daslang.exe` (Windows MSVC multi-config),
`bin/daslang` (Ninja single-config - what CI's extended_checks uses on all three
OSes), or `build/daslang` (Make/Ninja without `EXECUTABLE_OUTPUT_PATH`).
Commands are platform-neutral unless marked. "WSL" = the verbatim-CI recipe in
`skills/internal/wsl_ci_repro.md` - fresh clone at the CI ref, never a
working-tree copy.

## What CI runs (per-PR + nightly)

| Workflow | Trigger | Jobs |
|---|---|---|
| `build.yml` (per-PR) | every PR commit (`pull_request`) + pushes to `master`, `workflow_dispatch` | `build` matrix (`build_matrix.yml`, lane `build`: Debug + Release on linux (linux Debug prints vector lanes with `", "`, a host's separator), linux_arm, darwin15, darwin26; windows 32 Release, windows 64 Release (self-hosted label `dasci-win` - section `Self-hosted runners`)), `bundle_smoke`, `build_linux_gcc` |
| `nightly.yml` | `schedule` cron (daily 02:00 UTC), `workflow_dispatch`, and a `pull_request` whose body says `#nightly`, that carries `run-nightly` / `nightly-failure`, or that changes a file under `include/` or `src/` | `build` matrix (`build_matrix.yml`, lane `build_nightly`: the per-PR Release cells running `run_build_nightly` - the full AOT sweep and the three backend sweeps - plus the sanitizer cells - each three jobs, `tests`, `slow`, `backend`; `tests` and `backend` share one sccache slot, `slow` keeps its own - the fast-math cell, which runs `run_build` alone, and windows 64 Debug, which compiles and runs no test), `build_windows_relwithdebinfo_nightly`, `build_windows_release_llvm_nightly`, `build_windows_mingw`, `build_windows_clangcl`, `build_windows_hv_no_openssl`, `dasllama_seed` (the linux and macOS sccache slots of `dasllama_server_release.yml`; never on a pull request), and calls to `extended_checks.yml` (lane `extended_nightly`, and `extended_seed` when the linux job runs on the self-hosted runner), `nightly_daspkg_index.yml`, `nightly_imgui.yml`, `nightly_playground.yml` and `nightly_vulkan.yml` - the only cron. `nightly_playground.yml` drives the deployed site, which no pull request's tree reaches before a deploy, so a pull request armed only by its `include/` or `src/` paths does not run it; the cron, a manual run and a pull request armed by tag or label do. Breaks surface within ~24 h, not at PR time |
| `build_matrix.yml` | `workflow_call` from `build.yml` and `nightly.yml`, with the lane | the build matrix job - section below |
| `nightly_imgui.yml` | `workflow_call` from `nightly.yml` + `workflow_dispatch` | dasImgui playwright suite on ubuntu + macos - section below |
| `extended_checks.yml` (per-PR) | every PR, a push to `master`, `workflow_dispatch` | linux x86_64, ALL release modules ON: one job, `pr`, on the self-hosted label `dasci`, or two, `core` and `modules`, on hosted runners (`ci/ci_matrix.py extended` - section `Self-hosted runners`); plus small ubuntu jobs with no build (`commit_messages` and the others) - sections below |
| `extended_checks.yml` (nightly) | `workflow_call` from `nightly.yml` | one job on linux (role `all`) and two on windows (`all_core`, `all_modules`), the windows jobs leaving out the platform-independent checks; between them every step runs, including the ones too slow for a PR: tutorial dry-runs, the run form of examples, coverage, the nano cross-compile, the AST verify tree sweep, doc-verify. Lane `extended_seed` is one linux job that only compiles (section `Self-hosted runners`) |
| `wasm_build.yml` | every PR | emscripten build of `web/` on 3 OSes, the vecmath backend battery, `tests/language` and the strict math checks under node, + `wasm_cross`: the four games and storyteller built for wasm64 the deploy's way |
| `build_eastl.yml` | every PR | EASTL shadow-config build + no-fileio build (linux clang) |
| `doc.yml` | `pull_request` and a `master` push, each touching `doc/**`, `daslib/**`, `skills/daslang/references/everything.md`, `src/builtin/**`, `modules/dasLLAMA/dasllama/**`, `modules/dasCrypto/**`, `modules/dasHV/**`, `modules/dasImgui/**`, `modules/dasVulkan/**`, `modules/dasAudio/audio/**`, `modules/dasAudio/strudel/**`, `modules/dasGLTF/gltf/**`, `modules/dasOPENAI/openai/**`, `modules/dasPEG/peg/**`, `modules/dasPUGIXML/pugixml/**`, `modules/dasSpirv/spirv/**`, or `modules/dasStbImage/stbimage/**`; `release: prereleased` of a daslang tag (a `dasllama-*` tag runs nothing) | the doc gates |
| `playground-e2e.yml` | `pull_request` and a non-`master` branch push, each touching `site/**`, `web/examples/ui/**`, `utils/internal/bench-stand/site/**`, or the workflow file itself; `workflow_dispatch` | `playwright`: the `site/tests/playground` suite except the specs tagged `@wasm` (`nightly_playground.yml` runs those), against a staged `_site` - section below |
| `dasweb-verify-browser.yml` | `pull_request` touching `utils/internal/dasweb-verify/browser/**`, `web/examples/ui/samples/data.json`, or the workflow file itself; `workflow_dispatch` | `node_test`: `node --test` in `utils/internal/dasweb-verify/browser` - section below |
| `dasllama_server_release.yml` | `release: prereleased` of a `dasllama-v*` tag (a daslang tag runs nothing), `workflow_dispatch` (`publish` input), and a pull request editing a non-`.md` file the workflow's `paths:` filter names (the workflow itself, what the bundle carries - the server, the watchdog, daspkg, dasHV, the bench rows `modules/dasLLAMA/dasllama/dasllama_bench.das` that `dasllama-cli bench` runs, the model bench `utils/serverbench/` that `dasllama-cli server-bench` runs, the model bench's HTTP client dasOPENAI and corpus `modules/dasLLAMA/benchmarks/data/python_context.txt`, and the class profiles under `modules/dasLLAMA/performance/defaults/` a fat build clones its kernels from - `ci/packaging/**` and `ci/dasllama_tree.sh`) | four cells (linux x86_64 on ubuntu-22.04, linux arm64 on ubuntu-22.04-arm, darwin arm64, windows x64): daslang with the release modules, `daspkg release --fat x86-avx2 \| arm-neon` of `utils/dasllama-server`, the smoke run from a copy with a fresh HOME (write-protected off Windows), the `dasllama` archive, `.deb` + `.rpm` (linux) and pip wheel with their smokes; a release or a `publish` dispatch uploads the archives to the rolling `dasllama-server` release, and a release also uploads every asset to the dasllama release being cut; then, on a release event only, `pypi_route` + `publish_pypi` by tag shape (`dasllama-vX.Y.Z` to PyPI, any other to TestPyPI), and `publish_manifests` - section below |
| `release.yml` | `release: prereleased` of a daslang tag (`v*`; a `dasllama-*` tag runs nothing) and `workflow_dispatch` (build + smoke; publishes nothing) | four cells (linux x86_64 on ubuntu-24.04, linux arm64 on ubuntu-24.04-arm, darwin26 arm64, windows x86_64): build, the `run_build` lane target, bundle + smoke, `.deb` / `.rpm` / pip wheel, sha256 per asset, the `.rpm` and wheel smokes, upload; then `pypi_route` + `publish_pypi` by tag shape - section below |
| `cpp_mcp_release.yml` | `pull_request` touching `utils/mcp/**`, `utils/common/**`, `ci/make_cpp_mcp_bundle.sh`, `ci/smoke_test_cpp_mcp.sh`, the workflow file or `CMakeLists.txt`, and a `master` push touching the same paths (linux cell only; the push seeds the cell's sccache slot); `workflow_dispatch` (all four cells, no upload); `release: prereleased` of a daslang tag (a `dasllama-*` tag runs nothing) | per cell: a lean build of `cpp-mcp` with every external module off, the bundle assembly + smoke, the archive; a release uploads it to the daslang release being cut - section below |
| `llvm_release.yml` | `workflow_dispatch` only (input `llvm_version`, default 23.1.7) | `build`, four cells (linux_64 on ubuntu-22.04, linux_arm64 on ubuntu-22.04-arm, mac_arm64 on macos-26, win64 on windows-2022): the LLVM C-API build the dasLLVM module links, one `<name>_llvm.tar.gz` plus its sha256 per cell; then `release` publishes every archive to the `llvm-v<llvm_version>` prerelease - a dispatch is never a dry run - section below |
| `tree_sitter_daslang.yml` | `pull_request` and a `master` push, each touching `tree-sitter-daslang/**` or the workflow file itself | `test` (ubuntu, windows, macos-15), `lint`, and `fuzz` - section below |
| `tree_sitter_daslang_sources.yml` | `pull_request` and a `master` push, each touching a `.das` file, `tree-sitter-daslang/**`, `ci/tree_sitter_parse_sources.sh`, `ci/tree_sitter_compiler_rejected_sources.txt`, or the workflow file itself | `sources` (ubuntu) - section below |
| `nightly_issue.yml` | `workflow_call`, from `nightly.yml` once a `schedule` run has a failed job | keeps ONE open `nightly-failure` issue for the whole nightly, titled `The nightly is red`: the first red night files it with a link to each failed job, and every red night after that comments on it with its own while it is open. Close the issue when the nightly is green. No local mirror |

> A manual **`workflow_dispatch`** of `nightly.yml` runs every nightly lane; `build.yml` carries no cron.

## Self-hosted runners

The box has three runners with the label `dasci` (linux) and two with `dasci-win`. A job that can
run there runs there when a runner is free for it, and on a hosted runner otherwise. It never runs
there in a fork's pull request, or while the repository variable `DASCI_RUNNERS` is anything but
`on` - setting the variable moves every job to hosted runners without a code change.
`ci/test_ci_matrix.py` asserts the fork check and the `DASCI_RUNNERS` test in each routed
workflow's `runs-on`.

GitHub has no "this runner, or else a hosted one", so the first job of each workflow counts the free
runners before the others start: `ci/box_free.py` reads the jobs of the other active runs, and a job
that waits for the box counts as one that holds a runner. When it cannot read them it prints a
warning and every job goes to a hosted runner. A runner the box adds or loses changes `RUNNERS` in
that script. The choice is made once: a job sent to the box waits there if its runner is gone.

The workflows of one push count at the same moment and see the same free runners. So each per-PR job
has a claim, a number of its own (`PR_CLAIMS` in `ci/ci_matrix.py`), and job n takes a runner only
when n are free. On `dasci` they are the extended checks, the linux 64 Release cell and
`build_linux_gcc`, in this order; on `dasci-win` the windows 64 Release cell. `bundle_smoke` would be
the fourth linux job for three runners, so it is always hosted.

On a master push the jobs of `build.yml` are hosted, because that run saves the GitHub cache entries
that forks, releases and the other hosted runs restore.

Two nightly jobs can run on the box: extended checks linux `all` on `dasci`, and the windows 64
Release cell on `dasci-win`. On the cron and on a manual dispatch each needs one free runner. A
nightly that a pull request armed first leaves the runners the per-PR jobs claim, so there `all` is
hosted, and the Windows cell takes the second Windows runner. Both
`build_windows_release_llvm_nightly` jobs are hosted, and the cron saves the entries they and the
Windows release cell restore.

A job on the box saves no GitHub cache entry. Forks' pull requests restore the linux entry that the
`all` job would save, so a nightly that no pull request armed also runs a hosted job that compiles,
runs no test and saves it: `extended_seed` (`ci/ci_matrix.py extended_seed`, target
`run_extended_seed`). A master push saves the windows 64 Release entry, which the per-PR cell and the
nightly one restore. The x64 vcpkg entry is saved by the windows 64 Debug cell, which is hosted.

On the self-hosted runner every cache a job keeps between runs - its sccache objects, the result
caches under `.cache/daslang/` - lives in the folder the runner's `DASCI_CACHE` environment
variable names, not in GitHub cache entries. vcpkg and its x64 openssl are no cache there: the
Windows runner's image carries them at `C:/vcpkg`, and the openssl step installs into that copy.
Each "Restore local ..." step copies its local slot - its folder under `DASCI_CACHE` - into the checkout with
`bash ci/local_slot.sh restore`, each "Save local ..." step writes it back with
`bash ci/local_slot.sh save` on every run of any branch, and the GitHub cache restore, save and
prune steps run on hosted runners only. The linux runners share one folder and can use one slot at
the same time, so the script locks the slot: a save waits for every other job's restore and save of
it. Each Windows runner has a cache disk of its own. CI tests the
script in `check_local_slot` (`DAS_EXTENDED_CORE`); its local mirror is
`python3 ci/test_local_slot.py`.

## build_matrix.yml - the build matrix

Per-lane steps: build -> JIT sweep (loads the DLLs the restored slot carries and compiles the
rest) -> interpreter sweep -> `ctest -L small` -> JIT cache sweep. A cell that runs `run_build` builds
`test_aot_subset` and sweeps `tests/language` and `tests/optimization` with it
(`run_tests_aot_subset`); the full AOT suite is the nightly's.

**On the build lane a cell runs `run_build` (`run_tests_sweeps`, `test-small`,
`run_tests_aot_subset`, `check_aot_prebuilt`, on darwin Release `run_tests_llvm_vector_math`, in a
cell that sweeps the dasAsm JIT `run_tests_dasasm`, and in a cell that is neither Debug nor
fast-math `run_tests_math_bits`), retried as `run_build_isolated` (the same with
`run_tests_sweeps_isolated`, and `test-small_isolated`, which replays the first pass's ctest result
instead of rerunning it) when it fails. On the nightly
lane the per-PR Release cells run `run_build_nightly` (`run_tests_slow`, `run_backend_sweeps`,
`test_aot_subset`, `run_tests_watchdog`) instead, the fast-math cell runs `run_build`, and a
sanitizer cell's `tests` job runs `run_build_sanitizers` (`run_tests_interpreter`,
`test-small`).** The members of each group are its `das_lane_group` line in
`ci/CMakeLists.txt`. The retry is the workflow's `||`, not a cmake target. The linux Debug cell
configures with `-DDAS_PRINT_VEC_SEPARATOR='", "'`, the C literal with its quotes (`HOST_VEC_SEPARATOR` in `ci/ci_matrix.py`): a host's
`das_config.h` can print vector lanes with its own separator, so a test builds its expected text
with `VEC_SEP`, never a literal `,`. Mirror: add the flag to any local configure. The sanitizer cells
configure with raised watchdogs (`SLOW_SWEEP_BUDGETS` in `ci/ci_matrix.py`: 3600 s for a sweep
and the full AOT suite, 7200 s isolated) - their sweeps run at half speed on their own and the
default budgets fired on runner variance alone. The windows 64 Debug cell runs the `Compile`
step alone (`phase` compile in `ci/ci_matrix.py`): the default build, no sweep, no sccache. The fast-math
cell (linux Release, clang 23, `-DDAS_FAST_MATH=ON`, nightly lane) runs `run_build` and no
`Nightly Tests` step: its interpreter sweep takes all of `tests/`, its JIT sweep the folders
whose tests have a `HOST_FAST_MATH` arm (`_DAS_FAST_MATH_JIT_DIRS` in `tests/CMakeLists.txt`),
and its AOT subset `tests/language`, `tests/optimization` and `tests/math`. No cell runs the full
AOT suite, the backend sweeps or the big C++ tests on a fast-math build. Every cell's
sccache slot is bounded by `SCCACHE_CACHE_SIZE` (1500M) - an
unbounded slot grows to sccache's 10G default and evicts the slots the nightly cells save once
a day. A cell on a self-hosted runner keeps its objects on the runner's own disk instead, bounded
at 50000M (section `Self-hosted runners`). Which sweeps
`run_tests_sweeps` runs is decided in cmake, not in the workflow: no JIT where dasLLVM is off (the
sweep targets live under `if(NOT DAS_LLVM_DISABLED)`) or on Debug; no interpreter sweep under a
sanitizer.

**The JIT sweeps of the linux x86_64 cells build for the `x86-avx2` class, not for the runner's own
CPU** (`-DDAS_TEST_JIT_CPU_CLASS=x86-avx2`, set in `ci/ci_matrix.py`). Hosted runners come on several
CPU models, and a DLL built for one model never serves another, so without it the slot's DLLs are
rebuilt on most runs. To mirror a JIT failure of these cells, configure with the same option. JIT code
for the host's own CPU is still swept by the nightly's `build_windows_release_llvm_nightly`.

**A cell that runs the `Test` step deletes the JIT artifacts it did not use, after a green run.**
The job sets `DAS_JIT_MANIFEST` to a directory. Every JIT run of the job records in it the cached
DLLs it loads or writes, and every split `-exe` build that uses the object cache records its exe. The
`Sweep the JIT cache` step then runs `jit_cache_sweep` (`jit.exe --sweep`), which keeps the files
under `.cache/daslang/_anon_*` that belong to a recorded DLL or exe and deletes the rest
(`modules/dasLLVM/ARCHITECTURE_CODEGEN_IDENTITY.md#jit-cache-sweep`). The step needs the manifest
directory to exist: a cell whose tests ran no JIT - dasLLVM off, Debug, or a sanitizer cell -
recorded nothing and skips it. On `master` the slot is saved after the step; a red run skips the step and saves
its slot as it is. A nightly Release cell the per-PR lane also runs skips `Test`, so it never runs
the step, and it saves into the slot of the per-PR cell with the same key: it runs no
`run_tests_jit`, so its manifest would name few of the DLLs that cell's next run loads, and the
step would delete the rest.

**The configure is one command for every cell.** The flags a cell varies by value -
`CMAKE_BUILD_TYPE`, `DAS_LLVM_DISABLED`, `DAS_USE_SANITIZER`, `DAS_FAST_MATH` - are on that
line; the rest is `matrix.cmake_extra`, one string per cell in `ci/ci_matrix.py`: the compiler
on posix, the arm module flags, the darwin architecture, and the sccache launchers plus the
vcpkg toolchain on windows. Mirror a cell locally by pasting its `cmake_extra` into your own
configure.

| CI step | Local mirror | Notes |
|---|---|---|
| Interpreter sweep | `cmake --build build --config Release --target run_tests_sweeps` - the whole per-PR sweep, JIT then interpreter, each retried isolated; alone: `cmake --build build --config Release --target run_tests_interpreter` | fails if a completed test file exceeded 30 s |
| JIT sweep | `cmake --build build --config Release --target run_tests_jit` (`run_tests_sweeps` runs it first, then the interpreter sweep) | Windows-local `clang-cl` link failures are env noise; the catchable class is LLVM verifier errors, end-to-end JIT needs WSL/mac. 2-test smoke: `skills/internal/make_pr.md`, the JIT smoke row |
| dasAsm JIT sweep | `cmake --build build --config Release --target run_tests_jit_asm` (`run_tests_sweeps` runs it after the interpreter sweep); by hand, `bin/daslang dastest/dastest.das -jit -jit-driver <root>/modules/dasAsm/asm/just_in_time_x64_asm.das -- --test tests` | x86-64 Linux and Windows only, and it needs no LLVM: the driver is named, so a build that has LLVM sweeps the x86-64 JIT too |
| Sweep the JIT cache | with `DAS_JIT_MANIFEST` set to an empty directory for the `run_tests_jit` (or `run_tests_sweeps`) run and for this command: `cmake --build build --config Release --target jit_cache_sweep`; to count without deleting, `DAS_LOG_LEVEL=info bin/Release/jit.exe --sweep --sweep-dry-run` from the repo root (`bin/jit.exe` on a single-config generator) | deletes what the recorded run did not use, so on a dev box it removes every other program's cached DLLs too - run the dry form first. With the variable unset, or a manifest that names no DLL, it deletes nothing and fails |
| Build time by target | on a Ninja build: `python3 ci/ninja_log_report.py build/.ninja_log` | one table per ninja invocation: edge-minutes by target, compiles and links folded into one row each. Prints a note and passes where there is no log |
| Watchdog tests - **nightly** | `cmake --build build --config Release --target run_tests_watchdog` - `tests/watchdog` under the interpreter, then under `-jit` where dasLLVM is built (not on a single-config Debug build); preflight's `watchdog-interp` and `watchdog-jit` lanes | a member of `run_build_nightly`; the target exists where dasHV, dasStdDlg and dasStbImage are built |
| Small C++ tests | `cmake --build build --config Release --target test-small` | drop `--build-config` on single-config generators. **Run after touching `tests-cpp/`** - MSVC tolerates C++ clang/gcc reject; `skills/internal/writing_cpp_tests.md` |
| Compile (windows 64 Debug, nightly) | `cmake --build build --config Debug` | the default build as MSVC Debug; no test runs in this cell |
| AOT sweep (full) | `cmake --build build --config Release --target run_tests_slow` - the full `test_aot` build, the AOT sweep over tests/, then the big C++ tests | nightly + manual dispatch only, so this is the **only** pre-push gate for AOT regressions outside tests/language and tests/optimization - don't skip it; the sweep closes with its 30 slowest files (`--timing-outliers 30`). Under a sanitizer it leaves out `tests/lsp`, `tests/lint`, `tests/module_cache`, `tests/dastest` and `tests/mcp` - compiler and tool tests the cell's interpreter sweep already runs |
| AOT subset gate | `cmake --build build --config Release --target test_aot_subset` (add `--target run_tests_aot_subset` to sweep tests/language and tests/optimization too) | what every cell that runs `run_build` builds and sweeps |
| Math bits, every tier against the interpreter | `cmake --build build --config Release --target run_tests_math_bits` | `run_build` runs it outside Debug; it builds `test_aot_subset` first; a fast-math build has no such target |
| LLVM-AOT sweep | `cmake --build build --config Release --target run_backend_sweeps` runs all three; alone: `cmake --build build --config Release --target run_tests_llvm_aot` | nightly + dispatch. Emits a native `.o` per test through the LLVM backend instead of the C++ proxy, then sweeps tests/ against them - tests/language only under tsan, where the whole corpus outruns the suite watchdog |
| Standalone sweep - C++ (`-ctx`) | `cmake --build build --config Release --target run_backend_sweeps`; alone: `cmake --build build --config Release --target run_standalone_sweep_aot` | nightly + dispatch. Emits, compiles, links and launches a standalone context per file of test_aot's corpus. `-DDAS_STANDALONE_SWEEP_FILTER=<regex>` narrows it |
| Standalone sweep - LLVM (`-lib`) | `cmake --build build --config Release --target run_backend_sweeps`; alone: `cmake --build build --config Release --target standalone_sweep_jit` | nightly + dispatch. Same corpus through `daslang -lib`: emits each as a native library, loads it back through its generated bindings and drives it. Needs LLVM |
| Debug lanes | `cmake --build build --config Debug --target daslang`, then the sweep against `bin/Debug/daslang.exe` - Debug coexists in-checkout with Release (`bin/Debug/`, `_debug.shared_module`) | Debug bypasses the fused interpreter permutations: a fused-path-only fix passes Release everywhere and trips Debug, and fused-path bugs need Release. Touched `src/simulate/simulate_fusion_*`? run both |
| Fast-math lane (linux Release, clang 23 `-ffast-math`) - nightly | Linux/WSL: `CC=clang-23 CXX=clang++-23 cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DDAS_FAST_MATH=ON -DDAS_LLVM_DISABLED=OFF`, then `cmake --build build --target run_build` | the tree gets the host's relaxed-float flag, the way an embedder passing `-ffast-math` builds it (dagor does), and on such a host the JIT turns its own fast-math on. A clang of 22 or later, the compiler such an embedder builds with: it folds more under the flag than gcc or an older clang does. Its `-Wnan-infinity-disabled` fires on every inf literal the tree and its vendored third-party spell, so a fast-math build turns that warning off for the C++ of the `-Werror` targets (`DAS_APPLY_STRICT_WARNINGS` in `CMakeCommon.txt`). Vector-vs-scalar bit equality legitimately diverges here - gate such an arm on the `HOST_FAST_MATH` constant and skip. A fast-math build narrows the JIT sweep and the LLVM-AOT sweep to the folders whose tests have such an arm (`ci/test_ci_matrix.py` fails when an arm appears in a folder the list lacks), and its `test_aot_subset` carries and sweeps `tests/language`, `tests/optimization` and `tests/math`. On MSVC the flag is `/fp:fast`. Nightly + dispatch only |
| Sanitizer lanes (linux Release asan/tsan/ubsan) - nightly | WSL: `CC=clang CXX=clang++ cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DDAS_USE_SANITIZER=<asan\|tsan\|ubsan>`, then the JIT sweep on `tests/language`. A sanitizer build narrows every backend sweep to `tests/language`: `test_llvm_aot` carries only it and the dastest harness, and both standalone sweeps take only it. Under asan the jitted code is instrumented with `address` by default (`--jit-sanitize=none` turns it off; add `--jit-sanitize=address,undefined` for the ubsan checks too), and run the interpreter sweep too - the das heap poisons what it has not handed out (`src/misc/ARCHITECTURE.md`, the section on AddressSanitizer), and CI runs neither | not mirrorable on Windows/mac. CI applies LSan suppressions (`format_error`, `uriParseSingleUriA`, `uriMakeOwner`). Nightly + dispatch only (40-55 minute jobs); force one early with `gh workflow run nightly.yml` |
| linux_arm / darwin lanes | mac: same commands as linux; from Windows not mirrorable | ARM reds (LLVM SelectionDAG, alignment) are CI-only signals |

## build.yml - bundle_smoke (linux)

Release-modules build -> `cmake --install --prefix ./daslang_bundle --strip` ->
`bash ci/smoke_test_bundle.sh ./daslang_bundle`. WSL-mirrorable verbatim; the
install-layout gate - run it when touching CMake `install(...)` rules,
`ci/release_modules.txt`, or module loading.

An `install(DIRECTORY ... PATTERN "<glob>" EXCLUDE)` clause matches without regard to case on
Windows and with it on Linux, so a glob written for one name can drop another there
(`REVIEW*.md` also matches `review_md.md`). Exclude one file by an exact-name `REGEX`. A rule
is checked without a build by copying it into a scratch project (`project(x NONE)`, the tree
passed as a variable), running `cmake --install --prefix` there, and comparing the installed
names with the source folder - on Windows and in WSL both.

## build.yml - build_linux_gcc

gcc with LLVM and GLFW off, two checks, no test run. `Configure: tools disabled` configures the
embedder shape - `-DDAS_TOOLS_DISABLED=ON -DDAS_AOT_EXAMPLES_DISABLED=ON` - and builds nothing:
no `daslang` target exists there, so a lane target that names it fails the generate step. Run it
when touching a `CMakeLists.txt` or `cmake/das_lane.cmake`. `Build: Daslang (gcc -Werror)` is
the strict-warning compile of the default targets.

| CI step | Local mirror | Notes |
|---|---|---|
| Configure: tools disabled | `cmake -B build-tools-off -DDAS_TOOLS_DISABLED=ON -DDAS_AOT_EXAMPLES_DISABLED=ON`, plus the module flags of the tree's own build | any platform and generator, in a build directory of its own. Keep the module flags: a configure removes the `.shared_module` of every in-tree module it leaves off |
| Build: Daslang (gcc -Werror) | Linux/WSL: `CC=gcc CXX=g++ cmake -B build-gcc -G Ninja -DCMAKE_BUILD_TYPE=Release -DDAS_GLFW_DISABLED=ON -DDAS_HV_DISABLED=OFF -DDAS_SQLITE_DISABLED=OFF -DDAS_LLVM_DISABLED=ON`, then `cmake --build build-gcc --parallel` | the warnings only gcc emits; no MSVC mirror |

## nightly.yml - build_windows_relwithdebinfo_nightly and build_windows_release_llvm_nightly

Both configure Ninja in `build/`. `build_windows_relwithdebinfo_nightly` builds RelWithDebInfo
and its `Test` step runs `run_build_sanitizers`; `build_windows_release_llvm_nightly` builds
Release and its `Test` step runs `run_build`, retried as `run_build_isolated` when it fails. It is
a matrix over `DAS_CPP_EXCEPTIONS` (`OFF`, `ON`); the `ON` job also runs `run_tests_jit_in_memory`
(step `Test: in-memory JIT`): JIT code stays in memory and a panic is a C++ throw that unwinds
through it. That needs Windows to mirror; on Linux and mac the unwinder finds JIT frames on its own.

| CI step | Local mirror | Notes |
|---|---|---|
| Test | `cmake --build build --config <type> --target <lane>` | the job's build type and lane target, named above |
| Test: in-memory JIT | `cmake --build build --config Release --target run_tests_jit_in_memory` | exceptions `ON` job only |
| Build time by target | `python3 ci/ninja_log_report.py build/.ninja_log` | red or green; what it prints is in the build matrix table |

## nightly.yml - dasllama_seed

Compiles the four trees of `dasllama_server_release.yml` as a pull request does and saves their
sccache slots; runs on the cron and on a dispatch only. Its mirror is that
workflow's build: `RUNNER_OS=<Linux, macOS or Windows> bash ci/dasllama_tree.sh build-check`, with
`sccache` on PATH, and on Windows `VCPKG_ROOT` set in an MSVC environment.

## nightly.yml - build_windows_mingw

msys2 CLANG64 build with dasClangBind + dasLLVM ON, full interp/JIT/AOT sweeps,
plus two things no other lane runs: the `bind_clangbind.das` self-binder
freshness check (`git diff --exit-code -- modules/dasClangBind/src/`) and
`test_const_preproc.das`. No msys2 mirror - use the clang-cl frontend pass
below. After regenerating dasClangBind bindings run the self-binder per
`skills/internal/clang_bind_build.md`.

| CI step | Local mirror | Notes |
|---|---|---|
| Build time by target | `python3 ci/ninja_log_report.py build-mingw/.ninja_log` | red or green; what it prints is in the build matrix table |

## nightly.yml - build_windows_clangcl

preflight's `cpp-syntax` gate mirrors this lane's frontend: clang-cl `/Zs`
(parse + semantic analysis + template instantiation, no codegen) on changed C++,
escalating to every tracked `src` + `tests-cpp` TU (~15-30 s) when a core header changed
(a header edit breaks instantiation in untouched TUs). It catches neither
link-stage nor codegen-only divergence. Each file is compiled with the flags of the
local build tree (`utils/internal/preflight/README.md#cpp-flags`); a verdict line that
counts files "via the fallback include list" names files the tree does not build.

A full local mirror is **destructive in the main checkout**: all build dirs of
one source tree share `bin/`, `lib/`, and `modules/<X>/*.shared_module` (only
Debug gets a `_debug` suffix), so the configure+build below overwrites your MSVC
Release binaries and shared modules. Separate clone/worktree only:

```powershell
# CI drives clang-cl through Ninja, NOT the VS generator / "ClangCL" toolset (spurious MSB8066 -1 reds)
cmake -B build-clangcl -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-cl -DCMAKE_CXX_COMPILER=clang-cl
cmake --build build-clangcl --parallel
```

CI passes the compiler by path, `%VCINSTALLDIR%\Tools\Llvm\x64\bin\clang-cl.exe`: the hosted
image also has a standalone LLVM on `PATH`, and the STL of a Visual Studio update refuses a
clang older than the one that update ships (`STL1000`). Do the same on a box with two clangs.

| CI step | Local mirror | Notes |
|---|---|---|
| Build time by target | `python3 ci/ninja_log_report.py build-clangcl/.ninja_log` | red or green; what it prints is in the build matrix table |

Single file, from a VS dev prompt with clang-cl on PATH
(mac/WSL: `clang -fsyntax-only -std=c++17 ...`):

```powershell
clang-cl /Zs /EHsc /std:c++17 -Iinclude -I3rdparty/fmt/include -I3rdparty/uriparser/include -Itests-cpp/3rdparty -Ibuild/include <changed>.cpp
```

`-Ibuild/include` matters - the configure-generated `modules/external_*.inc`
headers live there, and TUs like `src/simulate/fs_file_info.cpp` include them.

## nightly.yml - build_windows_hv_no_openssl

Builds dasHV with `DAS_HV_OPENSSL_DISABLED=ON` and runs `tests/dasHV` on it: the TLS tests skip, and
`build_without_tls_fails_every_https_call` runs nowhere else. All build dirs of one source tree share
`modules/dasHV/hv` and the shared modules, so mirror it in a separate worktree:

| CI step | Local mirror | Notes |
|---|---|---|
| Build: dasHV without OpenSSL | `cmake -B build-notls -G Ninja -DCMAKE_BUILD_TYPE=Release -DDAS_HV_OPENSSL_DISABLED=ON -DDAS_LTO_DISABLED=ON -DDAS_LLVM_DISABLED=ON`, then `cmake --build build-notls --target daslang dasModuleHV watchdog` | CI also turns off the modules the tests do not need |
| Check: the build has no TLS | a script that panics when `has_tls()` is true | a build that got TLS from anywhere would skip the no-TLS test, and the lane would stay green |
| Test: dasHV without OpenSSL | `bin/daslang dastest/dastest.das -- --test tests/dasHV` | |

## extended_checks.yml

Per PR the workflow is one linux job on the self-hosted runner, `extended_checks (linux, pr)`. When
no such runner is free, or the run may not use one (section `Self-hosted runners`), the same checks
are two hosted jobs, `extended_checks (linux, core)` and `extended_checks (linux, modules)`, because
one job on a hosted runner takes far longer than the 35-minute budget. `pre_job` decides. No cell runs on
macOS, whose hosted runner (3 cores, 7 GB) took about twice linux's time on the same steps. `core` runs the
tree's own gates - dasgen, utils tests, standalone exes, formatter, lint, line length, ast-verify, the
python gates, review-md discovery, dastest's own suite, the REVIEW.das gates, ci-das -
and `modules` the module and service suites - ser/deser, MCP tools, boulder-dash,
dasllama-server, env-knob registries, facade lint,
dasweb-playground, dasllama-ladder, dasweb-buildd, dasweb-verify, the sequence smoke, the
dasGlfw touch layer, the daslang_static sweep. The role names a group target, so on the nightly
the linux job (role `all`) runs every check plus the nightly-only ones, and windows
runs the ones the lists hold on Windows, less `DAS_EXTENDED_HOST_INDEPENDENT`
(`ci/CMakeLists.txt`): the checks whose answer does not depend on the platform, which the
linux job gives. Windows runs them as two jobs, because its build step alone is the length of
a linux job: `all_modules` takes the module suites and `all_core` the rest, the nightly-only
checks among them. Both restore one slot - sccache objects, the lint result cache and the
dastest result cache - and only `all_core` saves it, so the windows module suites' test
results are not kept from night to night. The nightly-only ones are
tutorial dry-runs and the run form of examples (preflight's `compile-sweep`
is their per-PR mirror), the AST verify tree sweep and doc-verify (policy), coverage (a report,
not a gate), and the nano cross-compile - its arm-none-eabi toolchain is an apt
package no developer box carries, so it has no local mirror. The dasLLVM vector-math rail is
Apple-only and runs in the darwin build cells' `run_build` lane (`DAS_BUILD_LANE_APPLE` in
`ci/CMakeLists.txt`). The cells are `ci/ci_matrix.py extended <event>`; `ci/test_ci_matrix.py` pins them and
the condition spelling.

**CI configures with ALL release modules ON** - `ci/release_modules.txt` flips
`DAS_HV/LLVM/AUDIO/PUGIXML/SQLITE/GLFW_DISABLED=OFF`. A local build with several
OFF compiles none of the module-gated `.das` and C++ (dasOpenGL helpers,
dasHV-dependent daslib) that CI does. Mirror the configure for any change to
daslib generics or the type system:

```bash
cmake -B build -DDAS_HV_DISABLED=OFF -DDAS_LLVM_DISABLED=OFF -DDAS_AUDIO_DISABLED=OFF \
  -DDAS_PUGIXML_DISABLED=OFF -DDAS_SQLITE_DISABLED=OFF -DDAS_GLFW_DISABLED=OFF
```

**`extended_checks.yml` runs one target per job:** `run_extended_${{ matrix.role }}`, so
`run_extended_pr` per PR - or its two halves `run_extended_core` and `run_extended_modules` on hosted
runners - and, on the nightly, `run_extended_all` on linux and its two halves
`run_extended_all_core` and `run_extended_all_modules` on windows.
`ci/CMakeLists.txt` holds the three membership lists and defines every check as its own target,
so the local mirror is either the group or a single check by name. A platform that does not
define a member drops it, and the configure prints which. A Windows configure also drops
`DAS_EXTENDED_HOST_INDEPENDENT` from `run_extended_all` and its halves and prints that list: mirror those on
Windows with `run_extended_pr`, either of its halves, or one check by name. A new check
lands as a target there
and joins a list; `ci/test_ci_matrix.py` pins all three sets, so one that joins none is a red
test rather than a check that silently stopped running.

| CI step | Local mirror | Notes |
|---|---|---|
| Markdown ASCII gate | preflight's `md-ascii` gate (fast tier, runs when the diff touches any `.md`); the CI target is `cmake --build build --config Release --target check_md_ascii`, fix in place with `python3 ci/fix_md_ascii.py` | em-dashes/arrows/ellipses in new markdown are the usual trip |
| dasgen freshness | `<daslang> utils/internal/dasgen/gen_bind.das` then `git diff --exit-code -- src/builtin/ast_gen.inc src/builtin/debugapi_gen.inc` | regen + commit if dirty; `skills/internal/visitor_gen_bind.md` |
| Run examples - **nightly** | `cmake --build build --config Release --target run_examples`; per PR, preflight's `compile-sweep` gate compiles every example root | the run form is 5-8 minutes a lane |
| Utils tests | `cmake --build build --config Release --target run_utils_tests` - preflight's `utils-tests` lane builds `run_utils_tests_products` and runs the same suites itself, all at once, from `<build>/run_utils_tests.txt` | under MSBuild the target fails on an `error :` line a suite prints by design; the lane reads only each suite's exit code |
| Tutorial dry-runs - **nightly** | `cmake --build build --config Release --target dry_run_tutorials`; per PR, preflight's `compile-sweep` gate compiles every tutorial root | compile rot in `tutorials/` after daslib API changes; the run form is 8-11 minutes a lane |
| Standalone exes | `cmake --build build --config Release --target check_standalone_exes` | `-exe` codegen check: needs dasLLVM + lld-link on PATH; das-lint is built, not run - an exe carries the host's module paths without the modules, so its lint world is not one in-tree files answer to. The shipped `lint.exe` is a copy of daslang, exercised by the bundle smoke test on daslib |
| Sequence smoke | `cmake --build build --config Release --target run_sequence_smoke` | on Windows the target runs `pwsh` (PowerShell 7), and with a multi-config generator it needs `BIN=bin/Release` in the environment (CI builds single-config and sets `BIN=./bin`) - without it the script stops at `missing: <root>/bin/daslang.exe`. Build the runtime modules first: `cmake --build build --config Release --target dasModuleGlfw dasModuleLiveHost dasModuleHV dasModuleAudio dasModulePUGIXML dasModuleStbImage`. **The only pre-merge lane compiling GLFW-gated `.das` like dasOpenGL** - run it for type-system / daslib-generics changes |
| Formatter `--verify` | preflight's `format` gate runs it exactly (tracked files via `--files-from`); the CI targets are `cmake --build build --config Release --target check_format` then `check_format_exe` | CI's second verify pass uses an `-exe`-compiled `bin/das-fmt-standalone.exe`; the mask skips generated `.das` under the build dir (nightly doc-verify extracts RST snippets there) |
| Lint changed `.das` and `.md` | preflight's `lint` gate - the line-length check (next row), then THREE rails: host-flavor interp with `--fix` (every finding a rule can rewrite is rewritten in place; a fix that breaks the compile is rolled back), the LINUX-lane mirror (`--disable-module dasMetal` - on linux dasMetal's platform `static_if` halves compile out so its requires/args read unused there and nowhere else; dasVulkan is in-tree on linux, so NOT disabled), then the DARWIN core lane mirror (`--disable-module dasVulkan` - dasVulkan is off by default on Apple, so a `?vulkan` symbol or type used outside `static_if (typeinfo builtin_module_exists(vulkan))` fails there; a box whose build has no dasVulkan already ran that world as its host pass and skips the rail); it leaves out `tree-sitter-daslang/`, a byte-for-byte mirror of the grammar repository whose `.das` highlight fixtures do not compile. CI lints the whole tree instead: `cmake --build build --config Release --target check_lint_tree` (in `run_extended_core`) - up to 128 `DAS_CHUNKS` targets in parallel, every file the lint result cache (`.cache/daslang/lint_cache`, restored per platform, saved on master - on a self-hosted runner by every run) cannot vouch for | zero warnings on EVERY rail, and the `FIXED` files reviewed and committed; a mirror-only STYLE030/LINT012 takes the both-worlds `nolint:...,LINT019` spelling |
| Line length of added `.das` lines | preflight's `lint` gate runs it first, and a failure ends the gate before the rails; unlike the rails it reads every added `.das` line, `tree-sitter-daslang/` included, as CI does. The CI target is `cmake --build build --config Release --target check_line_length` (in `run_extended_core`), which diffs against `origin/master`; alone: `<daslang> utils/internal/line-length/main.das -- --base <ref>` uses `<ref>` as given, `--base-ref <branch>` uses `origin/<branch>`, and with neither flag it uses `origin/master` | every line a `.das` file in the working tree adds over HEAD's merge-base with that base (every line of an untracked `.das` file that git's ignore rules do not exclude counts as added; an added line whose stripped text is a line the same diff removes or deletes is a move and is not measured; a one-line `[...]` annotation is exempt from the code width, since a `[test]` description cannot be split): the whole line within `CODE_LIMIT` (a tab counts `TAB_WIDTH` columns), and any comment on it - a `//` line, a trailing `//`, a block-comment line - within `COMMENT_LIMIT` counted from where the comment starts to the end of the line, so code after a closing `*/` counts (the tool's closing summary line prints both limits) - or within the limits the nearest `.lint_config` up the file's folders sets in its `[line_length]` table (`code = N`, `comment = N`; `0` leaves that measure unchecked there; `daslib/lint_config.das`'s `line_length_policy_for`, whose field defaults are the repo limits); a file whose first `GENERATED_HEADER_LINES` lines contain one of the `GENERATED_MARKERS` phrases, matched in any case, is skipped - the three remaining constants live in `utils/internal/line-length/line_length.das` |
| ast-verify changed `.das` | preflight's `ast-verify` gate; the CI target is `DAS_CI_BASE_REF=<base> cmake --build build --config Release --target check_ast_verify_changed` - `-dry-run --ast-verify-batch` per changed `.das` plus the `tests/linq/test_linq_fold.das` qmacro canary, 600 s per file, skipping `cant_`/`failed_`/`invalid_`, `utils/internal/ast-fuzz/selftest/` and the whole-stack compiles - every path that names dasllama in any case, and `doc/reflections/das2rst.das` (one predicate, `ast_verify_skips` in `utils/common/verify_pool.das`, shared with `utils/ast-verify --changed` and make-pr; `--file` verifies what it names). An `AST verify` line, crash or timeout fails; a compile error belongs to whoever owns the file; a file inside the verifier's own require closure (`daslib/ast*.das`, `daslib/rtti.das`, `daslib/strings_boost.das` - `error[20510]` under the force-include) is reported *not verifiable*, never clean | mirrors the workflow's "Run ast-verify on changed .das files". Batch mode is the ruled gate form (`skills/das_macros.md`); with no pre-infer walk, a tree a macro breaks mid-inference surfaces as a compiler crash instead of a located report - hence crash = red, and plain `--ast-verify` on that file locates it. Each item is a whole-engine compile (2-3x a plain one). Width is physical cores halved; `-j` only lowers it |
| REVIEW.das gates | `cmake --build build --config Release --target check_review_gates` | every `REVIEW.das` in the tree, fail-fix; also run per-diff in the walk of make_pr's REVIEW audit row |
| review-md discovery | the CI target is `cmake --build build --config Release --target run_tests_review_md` | `test_walkers.das` copies `utils/REVIEW.das` into a planted fixture, so a gate that starts reading a new file is red only there - the fixture grows with the gate |
| dastest own suite | `cmake --build build --config Release --target run_tests_dastest` | framework suite + `review_gate` library tests; whole-directory, so a new file needs no CI row |
| daslang_static sweep | `cmake --build build --config Release --target run_tests_static` | the `modules` role; catches static-registration / no-dynamic-modules divergence, which no preflight gate mirrors |
| CI matrix test | preflight's `ci-matrix` gate (fast tier, reach `.github/` and `ci/`); the CI target is `cmake --build build --config Release --target check_workflow_matrix` | the per-event cells of `ci/ci_matrix.py` and the `matrix.role != '<other>'` spelling of every `extended_checks.yml` step condition |
| Ser/deser sweep | `cmake --build build --config Release --target run_tests_serdeser` | after touching AST serialization (`ast_serializer.cpp`, flag-bit additions) |
| AST verify tree sweep - **not a PR gate** (the per-PR arm is the row above) | `cmake --build build --config Release --target check_ast_verify_tree` - one daslang per file, 120 s each; an `AST verify` line, a crash or a timeout fails, compile errors are expected (many tests assert one) | runs on `extended_checks.yml`'s 04:00 cron: one daslang process per test file, each re-parsing daslib. Force it early with `gh workflow run extended_checks.yml`. Run locally after touching macro or AST-building code - `skills/das_macros.md` |
| Authored-doc code blocks - **not a PR gate** | `cmake --build build --config Release --target check_doc_verify` (exit 0 = every authored RST page's das blocks compile; report at `build/doc_verify/report.json`) | nightly cron + `workflow_dispatch`, posix cells only: ~35 min, one daslang spawn per page. Run locally after editing `doc/source/reference/**` or `doc/source/stdlib/handmade/**`, or after daslib/module API changes docs quote - `skills/internal/doc_sweep.md` |
| MCP tools test | `cmake --build build --config Release --target run_tests_mcp_tools` (it builds `tree_sitter_daslang` first - the grammar library plus the `sgconfig.yml` its post-build step stamps, without which ast-grep knows no `daslang` language) | the `modules` role; MCP signature changes break it silently - run after editing `utils/mcp/` |
| DAP MCP bridge | `cmake --build build --config Release --target run_tests_dap_bridge` | posix only |
| boulder-dash samples | `cmake --build build --config Release --target run_tests_boulder_dash` | both copies - `examples/games/` and the playground's |
| Example games wired to the site | `cmake --build build --config Release --target check_example_games` | `examples/games/REVIEW.das`; the card id every place it is written down |
| Shipped-skills gate | `cmake --build build --config Release --target check_shipped_skills` | |
| pip wheel repack | `cmake --build build --config Release --target check_wheel_repack` | |
| ninja log report | `cmake --build build --config Release --target check_ninja_log_report` | the tables `ci/ninja_log_report.py` prints for a staged log |
| Build time by target | on a Ninja build: `python3 ci/ninja_log_report.py build/.ninja_log` | runs after the checks, red or green; the same step as the build matrix's |
| rpm spec render | `cmake --build build --config Release --target check_rpm_spec` | the spec `rpm_build.sh` emits under `--spec-only` - no rpmbuild, so it runs on every posix cell |
| Runner info cache sizes | `cmake --build build --config Release --target check_runner_info` | posix only; the `runner: cache` lines `ci/runner_info.sh` prints for a staged tree |
| tree-sitter source selection | `cmake --build build --config Release --target check_tree_sitter_parse_sources` | posix only; the files `ci/tree_sitter_parse_sources.sh` hands to the parser, against a stub `tree-sitter` - the real parse is `tree_sitter_daslang_sources.yml` |
| Benchmark results updater | `cmake --build build --config Release --target run_tests_bench_updater` | |
| pr-babysit verdict core | `cmake --build build --config Release --target run_tests_pr_babysit` | |
| dasllama.io news + metadata | `cmake --build build --config Release --target check_dasllama_site` | needs python `markdown` |
| Browser model-set mint | `cmake --build build --config Release --target check_model_mint` | needs python `numpy` |
| dasllama-server suites | `cmake --build build --config Release --target run_tests_dasllama_server` | the `modules` role; the model-gated suites are `--compile-only` |
| dasllama-convert carrier sniff | `cmake --build build --config Release --target run_tests_dasllama_convert` | the `modules` role; a cell whose model is absent skips |
| dasOPENAI client tests | `cmake --build build --config Release --target run_tests_dasopenai` | the `modules` role; a cell that talks to a server the repo does not start skips without it |
| env-knob registries | `cmake --build build --config Release --target run_tests_dasllama_env_registry` | |
| dasLLVM inline-polynomial rail | `cmake --build build --config Release --target run_tests_llvm_vector_math` | the darwin build cells run it inside `run_build` and pin vecmath's answers; needs `-jit` |
| dasllama facade lint | `cmake --build build --config Release --target run_tests_dasllama_facade_lint` | the DASLLAMA001 smokes |
| dasweb-playground / ladder / buildd / verify | `cmake --build build --config Release --target run_tests_dasweb_playground`, `run_tests_dasllama_ladder`, `run_tests_dasweb_buildd`, `run_tests_dasweb_verify` | in-dir suites `--test ./tests` never reaches; each server suite binds a loopback port and shuts itself down |
| CI-only das surface | `cmake --build build --config Release --target check_gated_das` | reads the same `ci_only_das.txt` preflight's `ci-das` gate does |
| nano cortex-m4 cross-compile - **nightly** (linux) | `cmake --build build --config Release --target check_nano_arm` | its arm-none-eabi toolchain is an apt package no developer box carries |
| Bundle smoke (build.yml) | `cmake --build build --config Release --target check_bundle_smoke` | installs to `<build>/daslang_bundle` and runs `ci/smoke_test_bundle.sh` |
| dasClangBind self-binder (mingw nightly) | `DAS_CLANG_INCLUDE=<libclang include> cmake --build build --config Release --target check_clangbind_fresh`, then `run_tests_cbind_const_preproc` | needs `DAS_CLANG_BIND_DISABLED=OFF` |
| dasGlfw touch layer | `cmake --build build --config Release --target run_tests_glfw_touch` | the `modules` role; the EM_JS bodies run under node against fake GLFW/Browser fixtures, no browser and no window |
| dasImgui build | nothing to install - dasImgui is in-tree (`modules/dasImgui`), built like any default-ON module | external ABI canaries (dasImguiImplot, dasImguiNodeEditor + the rest of the daspkg-index) run in `nightly_daspkg_index.yml`; `skills/internal/abi_break_sweep.md` |
| Coverage - **nightly** (linux) | `cmake --build build --config Release --target run_coverage` | |

## extended_checks.yml - commit_messages

One ubuntu job beside the matrix, on a direct `pull_request` run only (not the nightly call), no build: `wagoid/commitlint-github-action` lints every
non-merge commit of the PR against `ci/commitlint.json` - a subject of at most 72
characters, a blank line before any body, body lines at most 80 wide, a body of at most 1500
characters. The limits live in that file.

A second job beside it, `no_merge_commits`, fails on any merge commit in the PR's range
(`ci/check_branch_history.py merges`): commitlint skips merges, and a branch takes master
by a rebase.

| CI step | Local mirror | Notes |
|---|---|---|
| `commit_messages` (job) | the `git log` + `awk` check below (no node needed; `npx @commitlint/cli@19 -g ci/commitlint.json --from origin/master --to HEAD` is the exact one) | silent = clean; reword with `git commit --amend` or a rebase |
| `no_merge_commits` (job) | `python3 ci/check_branch_history.py merges $(git merge-base origin/master HEAD) HEAD` | silent = clean; rebase onto origin/master |

```bash
git log --no-merges --format='@commit %h%n%B' origin/master..HEAD | awk '
function done_() { if (body > 1500) print sha ": body over 1500 characters" }
/^@commit / { done_(); sha = $2; n = 0; body = 0; next }
{ n++ }
n == 1 && length > 72 { print sha ": subject over 72 characters" }
n == 2 && length { print sha ": line 2 not blank" }
n > 2 && length > 80 { print sha ": body line " n " over 80 characters" }
n > 2 { body += length + 1 }
END { done_() }'
```

The numbers repeat `ci/commitlint.json`'s; a limit changes in both.

## extended_checks.yml - cpp_dupes

One ubuntu job on a direct `pull_request` run only, no build: `ci/check_cpp_dup.sh` downloads PMD
(version and sha256 pinned in the script), counts the clones of 100+ tokens in `src` and `include`
at the merge base and at the PR head, and fails when the head has more, printing the clone list
diff. A commit message line `Allow-Cpp-Clone: <reason>` anywhere in the PR lets it pass.

| CI step | Local mirror | Notes |
|---|---|---|
| `cpp_dupes` (job) | `bash ci/check_cpp_dup.sh origin/master HEAD` | needs curl, unzip and java |

## extended_checks.yml - cpp_tidy

One ubuntu job on a direct `pull_request` run only: a clang configure (no build) gives
`compile_commands.json`, then `clang-tidy-diff` with the root `.clang-tidy` checks the lines the PR
adds to `.c`/`.cc`/`.cpp` files under `src` and `utils`. Headers are not checked (a daScript
header does not compile on its own), nor are `modules` (a module off or without its sources
has no compile command).

| CI step | Local mirror | Notes |
|---|---|---|
| `cpp_tidy` (job) | `git diff -U0 origin/master...HEAD -- src utils \| clang-tidy-diff -p1 -path <build> -quiet -iregex '.*\.(c\|cc\|cpp)'` | `<build>` configured with clang (`CC=clang CXX=clang++`); exits 1 on a finding |

## doc.yml - the gates

**Any** daslib edit runs them all, and so does a daslang prerelease (a `dasllama-*` tag is
dasllama's own cut and skips the job). Needs a daslang built with
`DAS_HV_DISABLED=OFF` and `DAS_PUGIXML_DISABLED=OFF` (das2rst documents those
modules). CI stops at the FIRST das2rst panic, so one CI round can hide N-1
further issues - loop the das2rst gate locally until clean. Workflow:
`skills/internal/make_pr.md`, its Documentation section; conventions:
`skills/internal/documentation_rst.md`.

| # | Gate | Local mirror |
|---|---|---|
| 1 | das2rst runs clean (positional handmade-doc validation panics on count mismatch) | `<daslang> -documentation doc/reflections/das2rst.das` - repeat until no panic; the host policy keeps per-box transforms inert |
| 2 | imgui2rst regenerates clean | `<daslang> modules/dasImgui/utils/imgui2rst.das` |
| 3 | vulkan2rst regenerates clean | `<daslang> modules/dasVulkan/utils/vulkan2rst.das` |
| 4-6 | the generated docs are fresh: no `// stub` in handmade docs, no `Uncategorized` sections, no untracked generated RST | `cmake --build build --target check_docs_fresh` - names the offending file and the fix (a `group_by_regex` in the owning generator for Uncategorized, `git add` for an untracked page). This is the same target doc.yml runs |
| 7 | the tracked digest `skills/daslang/references/everything.md` is byte-equal to the one das2rst wrote | none: the digest carries the symbols of the modules the build loaded, so only the doc lane's configuration (`DAS_BUILD_DOCUMENTATION=ON`) arms the compare. On a mismatch the lane prints the diff, and its `Upload the generated module digest` step uploads its copy as the `everything-md` artifact - commit that file |
| 8 | HTML sphinx, warnings-as-errors | `sphinx-build -W --keep-going -j auto -b html -d doc/sphinx-build doc/source build/site` - delete `doc/sphinx-build` first; cached builds hide errors |

preflight finds sphinx-build on PATH, then in `~/Library/Python/*/bin` +
`~/.local/bin`, and stages the docs-assets release once per tree: a `.. video::`
whose recording is missing from `doc/source/_static/tutorials/` is a `-W`
warning like any other, and the gate detail says so when staging failed and the
build then went red. `-j auto` spreads the read and write phases over every
core on Linux and macOS; Sphinx parallelizes only where it can fork, so on
Windows the same flag runs one process and changes nothing.

## wasm_build.yml

`wasm_build`: emsdk build of `web/` (at the emsdk version the workflow pins), then under the emsdk node
(`"$EMSDK_NODE"`, the system node may be older) three things - the `tests/language` suite
through `web/test/dastest_wasm.js`, the strict math checks (the target `run_web_math_tests`:
`tests/math/strict_math.das`, then the strict rows of `tests/math_bits` against
`_strict_bits.txt`), and the vecmath backend battery, which runs the same C++
rows twice: `test_vecmath_native` on the wasm SIMD128 backend and `test_vecmath_scalar` on the
per-lane fallback it is checked against; `test_vecmath_unfused` compares the unfused bodies with
vecmath built without FMA. Build the three in `web/cmake_temp`
(`ninja test_vecmath_native test_vecmath_scalar test_vecmath_unfused` - `web/` adds the repo tree
`EXCLUDE_FROM_ALL`, so plain `ninja` builds none of them), then from `web/`:

```
"$EMSDK_NODE" --experimental-wasm-exnref output/tests/test_vecmath_native.js
"$EMSDK_NODE" --experimental-wasm-exnref output/tests/test_vecmath_scalar.js
"$EMSDK_NODE" --experimental-wasm-exnref output/tests/test_vecmath_unfused.js
```

Mirror = that job's own emsdk commands verbatim, its version included (on Windows
`EMSDK_PYTHON` must point at a python >= 3.10, the emsdk-bundled one is older); for most
changes let CI carry the lane.

`wasm_cross`: builds the cross-compile host with `web/build_wasm_host.sh`, then the
`check_site_wasm` target - the site deploy's own script (`web/build_site_wasm.cmake`) in its
gate mode - builds the four deployed games and storyteller for wasm64 and fails when one does
not build. The deploy does not run on a pull request, so this job is where one learns that it
breaks one of these five; the playground and the site's other wasm programs are built by the
deploy alone. The job builds the programs and runs none.

| CI step | Local mirror |
|---|---|
| Build the wasm cross-compile host | `HOST_CC=/usr/bin/clang HOST_CXX=/usr/bin/clang++ sh web/build_wasm_host.sh build`, before emsdk is activated and in a worktree of its own - it needs clang with libc++ and overwrites the tree's `bin/daslang` |
| Build the site's wasm games and storyteller | with emsdk 5.0.7 active, `cmake --build build --target check_site_wasm`; one program alone is `bin/daslang utils/daspkg/main.das -- release wasm --root examples/games/<game> --out <dir>` once `build --wasm` has built the archives |

## build_eastl.yml

Builds daslang against EASTL (`cmake/das_config_eastl/` shadow config) and again
with `DAS_NO_FILEIO=1`, where a shadow `<filesystem>` header `#error`s on any
stray include. WSL-mirrorable with the workflow's exact commands; otherwise keep
`<filesystem>` includes inside the fio layer.

## release.yml

Each Release cell: release-modules build -> "Run tests" (`run_build`, the lane target every
per-PR cell and the nightly Windows LLVM job run: the JIT sweep in 16-file chunks with `jit.exe`
pre-filling the DLL cache under Ninja's job count, the interpreter sweep, `test-small`, the AOT
subset; the isolated retry on a red pass) -> `cmake --install
--prefix ./daslang_bundle --strip` + zip -> "Smoke-test installed bundle" -> "Build .deb"
(linux x86_64) -> "Build .rpm" + "Smoke-test .rpm" (both linux cells; `rpm` and `cpio` come
from apt, no Fedora runner) -> "Set up Python for the wheel" -> "Build pip wheel" ->
"Checksum every release asset" ->
"Smoke-test pip wheel" -> "Upload wheel for the PyPI publish job" (every run) -> "Upload
release assets" (release events only). The build job runs for a daslang tag only: a
`dasllama-*` prerelease is dasllama's own cut (`dasllama_server_release.yml`) and skips the job
and everything that needs it. `pypi_route` reads the tag shape, `publish_pypi`
uploads the wheel set, `publish_manifests` (release events only) pushes the Homebrew formula and
the scoop manifest to `borisbat/homebrew-daslang` and `borisbat/scoop-daslang` with the
`PACKAGING_TOKEN` secret, a token that can push to both. The packaging scripts are `ci/packaging/`
(`README.md` there is the per-release ritual).

A release cell builds and tests cold on a 4-core hosted runner, so it restores, read-only (a
save from a release ref lands on `refs/tags/...` where nothing reads it), the master-seeded
slot of the lane whose configure is nearest the release-modules build, listing exactly the
paths that lane saves - the path set is part of a cache's version, a different list is a miss.
Windows reads `nightly.yml`'s `build_windows_release_llvm_nightly` slot and linux x86_64
`build.yml`'s `bundle_smoke` slot: sccache objects only, so those two cells' JIT sweeps fill the
DLL cache themselves through the chunked `jit.exe` prefill. The linux x86_64 cell and
`bundle_smoke` both pin `ubuntu-24.04`, never `ubuntu-latest`: a bundle carries the glibc floor
of the image that built it (`manylinux_2_38` on the wheel, `ci/packaging/README.md`), and
sccache objects from another image's compiler never hit. Linux arm64 and macOS read the build
matrix's Release slot: sccache objects, the JIT DLL directories (`.cache/daslang/_anon_*`) and
the dastest result cache, and the next step deletes the result cache - a release runs every
test against its own binary. The configure passes `DAS_TEST_BUDGETS` (the job env), the four
dastest whole-suite watchdogs: 3600 s for a first pass, double `tests/CMakeLists.txt`'s
defaults, which fired near the end of a green cold pass; 5400 s isolated, the interpreter
default and 1.5x the JIT one.

| CI step | Local mirror |
|---|---|
| Run tests | `cmake --build build --config Release --target run_build` (the `build.yml` cells' Test step) |
| Install binaries + Smoke-test installed bundle | `cmake --build build --config Release --target check_bundle_smoke` (the `build.yml` `bundle_smoke` gate) |
| Build .deb | linux only: `bash ci/packaging/deb_build.sh build/daslang_bundle <tag> <out>`; the control file alone, any unix: `cmake --build build --config Release --target check_deb_control` |
| Build .rpm + Smoke-test .rpm | linux with `rpm`: `bash ci/packaging/rpm_build.sh build/daslang_bundle <tag> <out>`, then the smoke by hand - `rpm -qpl` naming `/usr/bin/daslang` and `/usr/bin/daslang-live`, `rpm2cpio <rpm> \| cpio -idm` in a scratch dir, `./opt/daslang/bin/daslang --version`, `readlink usr/bin/daslang` = `/opt/daslang/bin/daslang`; the spec alone, any unix: `cmake --build build --config Release --target check_rpm_spec` |
| Build pip wheel + Smoke-test pip wheel | `python ci/packaging/wheel_build.py build/daslang_bundle <tag> <out>` + `pip install <out>/*.whl` in a venv; the repack rules alone: `cmake --build build --config Release --target check_wheel_repack` |
| Checksum every release asset | `bash ci/packaging/checksum_assets.sh <out>` |
| the uploads, `pypi_route`, `publish_pypi` | none - runner-side plumbing over the assets above |
| `publish_manifests` | `bash ci/packaging/publish_manifests.sh daslang <tag>` - renders from the release's `.sha256` assets and prints the diff against the tap and bucket without pushing; the render alone: `cmake --build build --config Release --target check_manifest_render` |

The workflow's wiring - step order, conditions, the runner-side smokes - has no per-PR lane;
the packaging scripts do - the `check_*` targets above.
Prove a wiring change with a `workflow_dispatch` of `release.yml` on the branch - it builds and
smokes every cell and publishes nothing - or with the next RC cut.

## dasllama_server_release.yml

`ci/dasllama_tree.sh` installs the packages and builds the tree, for every cell and for
`nightly.yml`'s `dasllama_seed`, so the job that saves a compiler cache slot compiles with the
flags of the jobs that restore it. Every cell restores the slot `dasllama_seed` saves, except the
Windows cell of a release or a dispatch, which restores the nightly's `windows-64-Release-llvm` one.
Every cell passes `--compile-threads auto`. A pull request also passes `--split`, and its Windows
tree is built without LTO (`build-check`), so it is not the form a release ships - a dispatch
builds that form.

Each cell: release-modules build -> "Compiler cache hits" -> "Release the server as a fat <class> bundle" -> "Smoke-test
the bundle" (from a copy with a fresh HOME: the bundle unchanged after, the logs under
`<home>/.dasllama`, nothing in the working directory) -> "Package" -> "Build .deb and .rpm" +
"Smoke-test the .deb and .rpm" (linux: apt installs the `.deb`, the commands run from PATH, the
server boots through its `/usr/bin` link) -> "Set up Python for the wheel" -> "Build pip wheel"
-> "Smoke-test pip wheel" -> "Checksum every asset" -> "Upload wheel for the PyPI publish job"
-> "Upload workflow artifact" -> "Upload to the dasllama release being cut" (release events) ->
"Publish to the rolling dasllama-server release" (release events and a `publish` dispatch).
The build job's release path runs for a `dasllama-v*` tag only - dasllama releases on its own
tags, `dasllama-vX.Y.Z` and `dasllama-vX.Y.Z-RCn`, and a daslang tag runs nothing here.
`pypi_route` + `publish_pypi` publish the `dasllama` wheels (exactly `dasllama-vX.Y.Z` to PyPI,
any other tag to TestPyPI), `publish_manifests` pushes the dasllama formula, cask and scoop
manifest - all three on release events only, the last with `PACKAGING_TOKEN`.

| CI step | Local mirror |
|---|---|
| Release the server as a fat bundle + Smoke-test the bundle | `bin/daslang utils/daspkg/main.das -- release --fat <class> --root utils/dasllama-server --out <dir>`, then from a write-protected copy with `HOME` pointed at a scratch dir: `watchdog --help`, `dasllama-cli --help`, `dasllama-cli server-bench --help`, `dasllama-cli server-bench --url http://127.0.0.1:1` from another folder exiting non-zero with `calibration turns` in its output, `utils/serverbench/model_bench.json` and `modules/dasLLAMA/benchmarks/data/python_context.txt` present, the server and then the watchdog each answering `/v1/stats` in setup mode; `licenses/LICENSE`, `licenses/LLAMA_CPP.LICENSE` and `licenses/OPENSSL.LICENSE` present and no `*.o`, `*.map`, `*.lib` or `*.exp` beside the exes; the copy's `find` listing identical before and after, `$HOME/.dasllama/logs/libhv.*.log` present, no `libhv.*.log` or `logs/` in the working directory |
| Build .deb and .rpm + Smoke-test the .deb and .rpm | `bash ci/packaging/deb_build.sh --package dasllama <dir>/dasllama-server <tag> <out>` (Debian-family linux) and `rpm_build.sh` the same (`rpm` installed); the renders, any unix: `cmake --build build --config Release --target check_deb_control check_rpm_spec`; the install smoke needs a Debian-family linux box |
| Build pip wheel + Smoke-test pip wheel | `python ci/packaging/wheel_build.py --package dasllama <dir>/dasllama-server <tag> <out>` (`<dir>` itself on a Mac) + `pip install` in a venv; the repack rules: `check_wheel_repack` |
| Checksum every asset | `bash ci/packaging/checksum_assets.sh <out>` |
| Compiler cache hits, Upload to the dasllama release being cut, Publish to the rolling dasllama-server release, `pypi_route`, `publish_pypi` | none - runner-side plumbing |
| `publish_manifests` | `bash ci/packaging/publish_manifests.sh dasllama <tag>` (dry run: the diff, no push); the render: `check_manifest_render` |

A pull request that touches the carried paths runs every cell but the upload to the dasllama
release being cut, the rolling `dasllama-server` publish and the three publish jobs; a `publish`
dispatch adds the rolling publish, and nothing else.

## cpp_mcp_release.yml

Each cell: "Configure + build cpp-mcp" (every external module off, tests, tutorials and the AOT
examples off, the committed parser) -> "Assemble and smoke-test bundle" -> "Package (zip)" on
Windows or "Package (tar.gz)" elsewhere -> "Upload workflow artifact (dispatch / PR
inspection)" off a release, "Upload release asset" on a release. A PR and a `master` push build
the linux cell only; dispatch and a release build all four. The build job runs for a daslang tag only: a
`dasllama-*` prerelease skips it.

| CI step | Local mirror |
|---|---|
| Configure + build cpp-mcp, Assemble and smoke-test bundle | `cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DDAS_BUILD_CPP_MCP=ON` with the workflow's `*_DISABLED=ON` set, then `cmake --build build --target check_cpp_mcp_bundle` |
| the packaging and the uploads | none - runner-side plumbing |

## llvm_release.yml

Dispatch only. Each `build` cell configures and builds the LLVM C-API for its platform and
packages `<name>_llvm.tar.gz` with its sha256; `release` then publishes every archive to the
`llvm-v<llvm_version>` prerelease, the tag the dasLLVM builds download. A dispatch on any ref
publishes, so a run meant as a proof of a cell is cancelled before its `release` job. No local
mirror.

## tree_sitter_daslang.yml

`test` (ubuntu-latest, windows-latest, macos-15): copies `tree-sitter-daslang/` to the
workspace root, then regenerates the parser and fails on a difference under `src/`, runs the
corpus, highlight and tags tests, tests the Rust, Node, Python, Go and Swift bindings, parses
`examples/`, and, on Linux, compares incremental parses with fresh parses. `lint`
(ubuntu-latest): ESLint over `grammar.js`. `fuzz` (ubuntu-latest): libFuzzer over the parser
and the scanner for 60 s.

Run each mirror in `tree-sitter-daslang/`, with tree-sitter CLI 0.27.1 on PATH.

| CI step | Local mirror |
|---|---|
| `test`: Verify generated parser, Check that the generated files match grammar.js | `tree-sitter generate`, then `git diff --exit-code -- src/` and `git status --porcelain -- src/` empty |
| `test`: Run parser tests | `tree-sitter test` |
| `test`: Run Rust, Node, Python, Go and Swift tests | `cargo test --all-features`; `npm install && node --test bindings/node/*_test.js`; `pip install -e .[core] && python -m unittest discover -s bindings/python/tests`; `go test`; `swift build --build-tests && swift test --skip-build` |
| `test`: Parse examples | `tree-sitter parse examples/*` |
| `test`: Compare incremental parses with fresh parses | `tree-sitter fuzz --iterations 30`, and no `failed fuzzing` line in its output - the command ends with status 0 when a test fails |
| `lint` | `npm ci --legacy-peer-deps && npm run lint` |
| `fuzz` | none off Linux - libFuzzer needs a Linux clang |

## tree_sitter_daslang_sources.yml

`sources` (ubuntu-latest): `ci/tree_sitter_parse_sources.sh` parses every gen2 `.das` file of
the tree with `tree-sitter-daslang/`, except those `ci/tree_sitter_compiler_rejected_sources.txt`
lists, and fails on an error, or on a listed file that git does not track.

| CI step | Local mirror |
|---|---|
| Parse every gen2 file | `ci/tree_sitter_parse_sources.sh` from the repo root, tree-sitter CLI 0.27.1 on PATH; the file selection alone: `cmake --build build --config Release --target check_tree_sitter_parse_sources` |

## nightly_imgui.yml

Each test spawns a `daslang-live` subprocess hosting a feature app
from `modules/dasImgui/examples/` and drives it over the HTTP live API. The
`modules/dasImgui/tests/.das_test` gate keeps the directory out of per-PR
`--test tests/` sweeps; targeting the folder directly (nightly, and the mirror
below) bypasses the gate. Dispatch `nightly_imgui.yml` itself to exercise an
imgui-touching branch.

Local mirror - also `preflight --full`'s `imgui` gate, the suite's only pre-push
check:

```bash
cmake --build build --config Release --target run_tests_imgui_integration
```

## dasweb-verify-browser.yml

`node_test` (ubuntu-latest, node 22): "SCM Checkout", `actions/setup-node`, "Install runner
dependencies", "Unit tests". `node --test` runs every `*.test.mjs` in the folder; one case fails
when a sample in `web/examples/ui/samples/data.json` has no `expectations.json` row, which is why
that manifest is a trigger path. The suite launches no browser and makes no network request; the
browser run against the deployed daslang.io is `nightly_playground.yml`.

| CI step | Local mirror |
|---|---|
| Install runner dependencies + Unit tests | `npm ci && node --test` in `utils/internal/dasweb-verify/browser` |

## playground-e2e.yml

`playwright` (ubuntu-latest, node 20): stages `_site` from `site/` and the playground UI with no
WASM artifacts, serves it on port 8765, and runs the suite with `--grep-invert '@wasm'`. The
nightly page's spec routes `/bench/` to the viewer under `utils/internal/bench-stand/site/`,
which is why that folder is a trigger path.

| CI step | Local mirror |
|---|---|
| Install Python build deps + Stage _site (no WASM) | from the repo root, `pip install markdown`, then the "Stage _site (no WASM)" step's script (unix shell) |
| Serve _site and run tests | from the repo root, `python -m http.server 8765 --directory _site`; then in `site/tests/playground`, `npm ci`, `npx playwright install chromium`, `npx playwright test --grep-invert '@wasm'` (the config's base URL is port 8765). `performance-page`, `examples-phone` and `nightly-page` also run against `--directory site` with no staging |
| Upload Playwright report on failure | none - runner-side plumbing; locally the `list` reporter prints to the console, and `CI=1` also writes the html report to `site/tests/playground/playwright-report/` (and turns on CI's 2 retries and 2 workers) |

## pages.yml

`build-and-deploy` (ubuntu-latest), on a `master` push and `workflow_dispatch`: builds and
stages daslang.io into `_site` and dasllama.io into `_site_dasllama`; "Version the pages'
scripts and styles" appends to each local script and stylesheet reference on every page a `?v=`
of the file's content hash; "Deploy to daslang.io origin (VPS)" (master only) rsyncs both trees, then
POSTs every record store to the ladder service's `/admin/import-official` and
`modules/dasLLAMA/performance/records/annotations.json` to its `/admin/import-annotations`;
"List the placeholders this deploy shipped" hands the next job every page a staging step
replaced with a placeholder. A browser example whose image the tree's converter did not mint
fails the staging step, and nothing deploys.

`placeholders` (ubuntu-latest, a `master` run of the upstream repository only - the runs that
deploy) runs when that list is not empty and fails: the site is deployed and the build job's
caches are saved, and the run is red, so GitHub mails it to whoever pushed. It has no local
mirror.

| CI step | Local mirror |
|---|---|
| Stage dasllama.io for deployment: the metadata and asset-stamp tests | `python3 site-dasllama/test_metadata.py`, `python3 site-dasllama/test_stamp_assets.py` |
| Version the pages' scripts and styles | `python3 -I site-dasllama/stamp_assets.py <dir>` on a scratch copy of `site/` or `site-dasllama/` - it rewrites the pages in place; `python3 site-dasllama/serve.py` stamps the same references by mtime as it serves |
| Deploy: the annotations import | `DAS_TUNE_MANIFEST=modules/dasLLAMA/performance/gen_site_records.tune.json bin/daslang -jit dastest/dastest.das -- --test utils/internal/dasllama-ladder/test_ladder_server.das` (covers the `/admin/import-annotations` route); the rest of the deploy is runner-side plumbing |
