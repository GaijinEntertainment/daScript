# Build & Debug

Repo-internal build, run, and crash-diagnostic reference. Read this when running `cmake`, debugging a `daslang` crash, flipping module flags, or tracking down an AOT hash mismatch. Day-to-day editing doesn't require it - only operations that touch the build system or runtime exit codes.

The repo builds on **Windows, Linux, macOS, iOS, Android, and WASM** (CI runs the full matrix). Most commands below are platform-neutral. Where a platform detail differs, it's noted.

## Build & run

- **Build system:** CMake. On Windows the default generator is MSVC (Visual Studio 2022); on Linux/macOS use Ninja or Make; on Android/iOS/WASM see the platform docs.
- **Generate**:
  - Windows: `cmake -B build` (default generator is MSVC; creates `build/DAS.sln`)
  - Linux/macOS: `cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release` (or omit `-G Ninja` to use the system default)
- **Build:** `cmake --build build --config Release -j 64 -- /nodeReuse:false` (the `/nodeReuse:false` is MSBuild-only; drop it on Ninja/Make)
- **Compiler binary:**
  - Windows MSVC (multi-config): `bin/Release/daslang.exe`
  - Linux/macOS (single-config): `build/daslang`
- **Live-reload host:** `bin/Release/daslang-live.exe` (Windows) / `build/daslang-live` (Linux/macOS) - same script runs in both; see `utils/daslang-live/main.cpp`
- **Run a script:** `<daslang-binary> path/to/script.das`
- **Compile-only check:** `<daslang-binary> -compile-only path/to/script.das` - compiles without simulation or execution, useful for syntax/type checking without needing a window or GL context. Use `-dry-run` to also simulate (but not execute).
- **Run tests:** `<daslang-binary> dastest/dastest.das -- --test path/to/test.das`
- **AOT tests (full):** `cmake --build build --config Release --target test_aot` then `<test_aot-binary> dastest/dastest.das -- --use-aot --test tests`. The full binary is `EXCLUDE_FROM_ALL` (~1080 AOT TUs); the default build only makes `test_aot_subset` (tests/language and tests/optimization - the per-PR CI gate; `--target run_tests_aot_subset` sweeps it)
- **dasLLAMA on the AOT tier:** `cmake --build build --target dasllama_aot` (opt-in, `EXCLUDE_FROM_ALL`, ~90 engine TUs) then `bin/dasllama_aot examples/dasLLAMA/run.das -- <model.gguf>`. The host is `daslang` with the CPU engine's C++ stubs linked in; it compiles the script with `policies.aot` so they bind, and a function without a stub interprets. `options log_aot` in the script root lists every function as linked or `NOT FOUND` with its hash - the coverage probe for a stub set
- **IMPORTANT:** When adding a new test directory under `tests/`, register it in `tests/aot/CMakeLists.txt` for AOT compilation. See `skills/internal/aot_testing.md` for the step-by-step pattern. The nightly CI + `preflight --full` run ALL tests with AOT enabled - unregistered test directories cause `error[50101]: AOT link failed` there (per-PR CI won't catch it)

This skill uses `bin/Release/daslang.exe` in examples below (the dominant local-dev case); substitute the right path on other platforms.

## Build timing

- **Builds are slow** - clean builds take **15-25 minutes**, incremental builds take **2-10 minutes** depending on what changed
- **Start a long `cmake --build` in the background** with its output in a log file; read the log after 1 minute, then at least every 5 minutes, and act on what each read shows. A build that hasn't finished is not stuck or broken, it's just compiling - never kill it for being quiet. A build killed mid-compile is worse than slow - it leaves truncated `.obj` files (see Build failures by symptom below)
- **Do not assume build failure** from lack of output - MSVC and most generators are silent during compilation and only print when there are warnings/errors or when it finishes
- For incremental builds after editing a single `.cpp` file, expect ~2-5 minutes. For changes touching headers, expect longer

### Shared OpenSSL cache (Windows/MSVC) - the big first-build lever

On **Windows/MSVC**, the dominant cost of a *fresh* build dir is **dasHV building OpenSSL 3.5.1 from source** (~15 min of the clean build): `modules/dasHV/CMakeLists.txt` defaults `OPENSSL_ROOT_DIR` to `${CMAKE_BINARY_DIR}/openssl` (per build dir), so every new `build*/` and every worktree rebuilds it. The configure prints which path it took - `dasHV: ... building 3.5.1 from source` vs `dasHV: using prebuilt OpenSSL <version> (include: <dir>) - skipping source build`.

To build OpenSSL **once and reuse it everywhere**, point it at a shared cache (it's an `IF(NOT OpenSSL_FOUND)` gate - first build populates the dir, all later builds `find_package` -> skip):
- **Env (covers CLI + VS Code):** set `DASLANG_OPENSSL_DIR=%LOCALAPPDATA%/daslang/openssl` once in your environment.
- **Per-configure:** `cmake ... -DOPENSSL_ROOT_DIR=<shared-dir>`.

The default (no env, no flag) stays per-build-dir, so **CI is unchanged** - its lanes use vcpkg (`vcpkg install openssl` + the vcpkg toolchain) or a cached from-source `build-clangcl/openssl` for the same effect. Linux/macOS use the system OpenSSL (brew/apt/mingw sysroot), so this is MSVC-only.

## Build failures by symptom

Each entry is symptom -> cause -> fix. Never `rm -rf build` as a first move - every one of these has a targeted repair.

- **MSVC `C1001` / `LNK1000` during "Generating code"** (Windows) - link-time codegen (LTCG) choking on a **stale incremental database** (`.ipdb`/`.iobj`) in a long-lived `build/`, *not* a code bug. The line `"no usable IPDB/IOBJ from previous compilation ... fall back to full compilation"` on a clean retry confirms it. Fix: clean-rebuild just the offending target - `cmake --build build --target <name> --clean-first` - rather than nuking `build/`. Commonly triggered when a config change (e.g. flipping a `DAS_*_DISABLED` flag) forces a recompile of an object whose stale LTCG state no longer matches.
- **MSVC `LNK1103` "debugging information corrupt" / `LNK1136`** (Windows) - a build killed mid-compile (tool timeout, manual interrupt) left a **truncated `.obj`** whose fresh timestamp incremental builds trust forever. Fix: `powershell utils/internal/build-heal/heal.ps1 [-Target <name>]` - it runs the build, deletes the `.obj` files named by corrupt-obj link errors, and retries.
- **MSVC `LNK1104` on `libDaScriptDyn*.dll`** (Windows) - the DLL is loaded by a live process: the MCP server host, a stray `daslang`/`daslang-live`. Shut the MCP server down (`mcp__daslang__shutdown`) and kill strays **by path, never by image name** - details in `skills/internal/make_pr.md`.
- **daslang crashes on every script run - even after a full clean rebuild - while `tests-cpp-small` stays green**: a **stale external-module `shared_module`** (built in its own `modules/<name>/_build` against pre-change headers) is ABI-drifted; shared-module auto-discovery loads it into every compile, `tests-cpp` never scans them. Find it by mtime (`ls -lt modules/*/[a-zA-Z]*.shared_module` - the odd one out predates the header change) and rebuild that module's `_build`. Under cdb the giveaway is the `ModLoad` of the stale `.shared_module` right before the AV (see Native crash triage below).

## Debugging runtime crashes

- **Always check the exit code** after running `daslang` - a crash may produce no output, looking like a silent success
  - Windows / PowerShell: `$LASTEXITCODE`
  - Bash / zsh (Linux, macOS, Git Bash): `$?`
- Exit code `-1073741819` (`0xC0000005`) on Windows = **Access Violation** - native crash (segfault). On Linux/macOS the equivalent shows up as exit code `139` (SIGSEGV) or similar. The bug is in C++ bindings or smart-pointer misuse
- Exit code `-2` (`254` as a POSIX shell reads it) = an **uncaught runtime exception** (`panic`, a failed `assert`, a null dereference) in `main`, from `daslang` and from a standalone `-exe` build alike; under `daslang` it survives a `GC COMPILE LEAK` or `GC APP LEAK` report, either one (an `-exe` prints no leak report), while the shutdown `FATAL: ... smart pointer(s) still alive` exit still replaces it with `1`. `daslang` prints `EXCEPTION: <message> at <file:line>` to stdout; an `-exe` prints `EXCEPTION: <message>` with no location; neither prints a stack. A job or thread still running after the panic adds `a job or thread is still running after the panic - exiting without teardown`
- Exit code `1` = the host failed before or after `main` ran: a compile or simulate error, no `main` or several, a module run as a program, or a `GC COMPILE LEAK` report (printed before `main`) or a `GC APP LEAK` report (printed after it) when `main` did not panic - the leak verdict overrides `main`'s own return value, and a `-dry-run` keeps a compile leak's `1` too - or a `FATAL: ... smart pointer(s) still alive at shutdown` line, which exits `1` after every `main` result, a panic's `-2` included. Without one of these leak verdicts an `int` main's return value is the exit code, so a script returning `1` or `-2` reads like the host's codes; a `bool` main maps `false` to `-1` (`255`) under `daslang` and to `1` from an `-exe`
- **Don't truncate output** with `head`/`tail` - daslang stack traces and `DAS_GC_BREAK_ON_ID` traces are easily clipped. Capture full output, then `grep` if needed
- **`options log_infer_passes`** - append at the end of a failing `.das` file to dump per-pass infer activity (which generics got reified, when finalize ran, where lookups missed). Smaller and more targeted than `options log` for template/generic reification bugs. `options log` stays the right tool when you need the final program text

### Native crash triage (Windows)

When daslang itself AVs, get the faulting instruction before theorizing:

```text
"C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe" -o -c ".lines; g; .exr -1; ln @rip; kc 20; q" bin\Release\daslang.exe <args>
```

- `ln @rip` names the nearest symbol and source line; `kc` gives the call stack. Release LTCG inlines aggressively, so a thin stack (`daslang!main` only) means the attribution is useless - go to the faulting instruction instead.
- Watch the `ModLoad` lines just before the AV - a `.shared_module` loading right before the crash points at ABI drift (see Build failures by symptom above).
- **Heap corruption** (`RtlFreeHeap`/`RtlpHeapHandleError` in the stack - the crash site is the *victim*, not the culprit): arm full PageHeap so the corrupting WRITE faults instead - `gflags /p /enable daslang.exe /full` (elevated; gflags sits beside cdb), re-run under cdb, and **always disarm after** with `gflags /p /disable daslang.exe /full` - the IFEO entry is machine-wide, keyed by image name, and taxes every daslang run ~4x on memory until removed.

### JIT crash debugging

Use both debug rails for a long-running JIT repro:

```text
bin/Release/daslang.exe -jit -jit-stack path/to/main.das -- --jit-debug
```

- `-jit-stack` is a host flag placed before the script. It retains a logical daslang frame for every generated function and block so `Context::getStackWalk()` has useful JIT state.
- `--jit-debug` is an LLVM JIT option passed after the script separator. It emits CodeView/PDB debug information, generated function names, and `.das` file/line locations. On Windows the PDB lands beside the content-addressed DLL under `.cache/daslang/`.
- **Before declaring a JIT regression, rerun with the program's JIT folder moved aside** - every directory under `.cache/daslang/` except `module_cache/`, the front-end AST cache, which keys itself. The JIT DLL's cache key folds every input the build can see that the generated code depends on: each function's AOT hash, the source of every module the program reaches, the JIT-only tuning annotations, the codegen options and host CPU, the runtime's Context offsets and bound C++ types' sizes and field offsets, and the name of every runtime function the DLL calls through an address slot. So source edits, tune-sidecar edits, and rebuilds that rename a binding or move a layout re-key on their own. A change in what generated code does for the same inputs - emitter code, an `[llvm_code]` generator, either side of the call contract between generated code and the runtime, a bound type's behavior behind an unchanged layout - bumps `LLVM_JIT_CODEGEN_VERSION` in the same diff. A pinned `jit_output_path` bypasses the key - its cache probe compares each function's AOT hash and nothing else - so move the pinned DLL aside as well. Symptom of a missed input or bump: a `-jit` run crashes inside a JIT block (SIGSEGV/SIGBUS, an access violation on Windows) where the interpreter passes. A pass with the folder moved aside means the key misses an input: find that input and fold it into the key. The test is not the defect.
- JIT crash bundles should preserve the matching `.dll`, `.pdb`, `.map`, and retained `.o` together. The content hash changes when debug info is toggled, so artifacts from a non-debug cache entry do not decode a debug run.
- Windows Release C/C++ builds use `/Z7` plus linker `/DEBUG /OPT:REF /OPT:ICF`, producing side PDBs without changing optimized code. Keep the PDB that matches every shipped exe/DLL when diagnosing native runtime frames.

The implementation and remaining debugger roadmap are in `modules/dasLLVM/DEBUGGING.md`.

## Fast JIT iteration

Dev-tier rails that cut the edit-compile-run loop. Never benchmark through `--jit-opt-level=0`; a `-jit` benchmark that must see one-unit codegen passes `--jit-split-modules=0`. An `-exe` is one codegen unit unless its build passed `--jit-split-modules=-1` or `--jit-lto`, each of which partitions it per das module; `--jit-lto` also recovers the one-unit form's cross-module inlining, and its POSIX link needs a `clang++` on PATH whose LLVM is not older than the one daslang bundles (an older driver reads no newer bitcode; the exe tests skip the LTO cell on such a box, Apple's clang included).

- **`--jit-opt-level=0`** (after the script separator) disables the LLVM IR pass pipeline AND drives the DLL path's codegen-side target machine (fast isel) - a true end-to-end O0 for `-jit` runs, several-fold faster to build. Exe (`-exe`) and AOT-object emission still pin codegen level 3 deliberately (shipped artifacts). At level 0 the injected tune-policy default becomes `fallback` (winners are raced under O3 codegen); `DAS_TUNE_POLICY` still overrides.
- **Split-module JIT is the default for the DLL path** (`--jit-split-modules=-1`; `=0` after the `--` separator selects the monolith, `options _jit_split_modules = N` pins a script): codegen is partitioned per das-module - parallel emit makes the cold build several-fold faster, and the per-module obj cache (on by default under split; `--jit-obj-cache=0` disables) re-emits only from the FIRST CHANGED MODULE onward on a warm edit. The cache folder is the program's own, so two programs that share a module each emit it. **Invalidation is positional, so require order is the cache layout: place the module you are actively editing as LATE in the require chain as its dependencies allow** - a hot-edit module required early drags everything after it into every rebuild, one required last rebuilds nearly alone (canonical: the dasLLAMA umbrella requires the vulkan drivers last for exactly this reason). A run whose link succeeds deletes only objects it wrote itself, so an earlier run's stay until a sweep (`modules/dasLLVM/daslib/llvm_jit_sweep.das`) and reverting an edit links them again; a failed link deletes every object it was given. Split partitions lose cross-module inlining; AOT emission is always one unit, and an `-exe` is one unit unless its build asks for the split, so the default touches `-jit` runs only. A split `-exe` without `--jit-lto` keeps its objects in the program's same folder (`.cache/daslang/_anon_<hash>/` under the working directory), under keys a `-jit` run does not share, so building it again re-emits from the first changed module on.

## Unoptimized runs

`-no-optimization` (host flag, before the script) compiles every module unoptimized - the whole-program form of `options optimize = false` (also spelled `options no_optimization` or `options no_optimizations`; `Program::getOptimize` reads all three, and an unknown option name is a compile error). A debugger session wants it when a breakpoint sits inside a call the optimizer evaluates at compile time: the DAP bridge's `debug_launch` passes it for `optimize=false`.

## Front-end (AST) module cache

`daslang` and `daslang-live` cache the compiled AST module graph through the env-serializer rail, silently, at `.cache/daslang/module_cache/<stem>-<hash>.dascache` relative to the cwd, or in the folder `DAS_MODULE_CACHE_DIR` names, a variable the key leaves out (dastest names one in the system temp folder, so a child a test starts in a fresh temp folder is still warm). The first run writes the file; later runs deserialize the post-infer modules instead of parsing them - roughly an order of magnitude on a large module graph, measured with an explicit `-module-cache`. Benchmarking a number that includes compile time? Pass `-no-module-cache`. The directory is capped at `DAS_MODULE_CACHE_LIMIT` megabytes (4096 by default; an engine root's record is ~200 MB): after each write the oldest records by mtime go, a record a run read counts as fresh, and an explicit `-module-cache` path is never pruned.

- **The hash keys the compile, not just the script.** It folds the normalized script path. It folds the host's arguments up to `--`, minus the depfile flags and `-output <folder>` (only the JIT reads it, after the compile), plus any `--jit-target` after `--`: `-v1syntax`, `-jit`, `-project` and a cross target are different compiles. It folds every `DAS*` environment variable but `DAS_MODULE_CACHE_LIMIT` and the depfile controls, because macros read the tune and JIT environment at compile time. It folds the mtime and size of the host, the compiler library, the runtime library, and every `.shared_module` the startup scan registered, required or not. The host is the daslang library the launcher loads, never the launcher, found through the OS, so a launch through `PATH` keys the same file as a launch by path. A changed flag or variable, a rebuilt binary, or a shared module that appears where none was built gets a new file. Mechanism: `src/builtin/ARCHITECTURE.md#default-module-cache-path`.
- **Off:** `-no-module-cache` turns it off and beats an explicit `-module-cache <path>` on the same command line, so a tool that spawns `daslang` appends `-no-module-cache` as an override. Beside `-ser`/`-deser` the binary rejects the command line instead. It is off on its own under `-compile-only` (preflight and lint spawn one daslang process per file, each on a different root, so no run is ever warm), `-documentation` (a one-shot generator - there is no second run for a cache to serve) and `--das-wait-debugger` (the serializer refuses a program that requires the debugger, so the cache would only print that refusal).
- **From a script:** `compile_file` reads and refreshes the same default cache when the compile's `CodeOfPolicies` sets `module_cache = true` (the LSP subtools do); the key is the host's key above, with the running executable (the launcher itself under one) as the host and this process's arguments plus a hash of the policies as the command line, so a lint-profile compile and a plain one never share a record. Off by default: a nested compile parses from source.
- **`-module-cache <path>`** (host flag, before the script) names the file explicitly, rides every mode including `-exe`, and prints the verdict: `deser: clean|partial|FALLBACK` and `ser: wrote <n> bytes` under `daslang`, `daslang-live: module cache ...` under `daslang-live`. It cannot be combined with `-ser`/`-deser`; the binary rejects that too. An explicit path is not keyed: a rebuilt compiler or shared module, a changed flag or a changed `DAS*` variable is served the old record unless it changes the policies or an input a macro pinned. Delete the file after such a change.
- **Invalidation** is content, never a stat: on the sources, the size + hash of the bytes the compile's `FileAccess` serves; on the compile-time inputs a macro pins (`add_module_cache_dependency` - a file such as a tune sidecar or a config, read from the path itself, or a virtual input: `env:NAME` pins an environment variable's value, `arg:--flag` a command-line flag's occurrences; `daslib/build_const` pins every carrier it reads), the size + hash of that content. It is positional like the obj cache: an edited module recompiles itself and everything after it, and the cache rewrites itself. Content rather than mtime is why a byte-identical rewrite - a sidecar on exit, a `touch`, a checkout that restores the same bytes - does not churn the cache. A record also carries the `CodeOfPolicies` of the compile that wrote it and is never served to a compile with different policies, `jit_output_path` aside (the per-record line says `compile policies changed`, the verdict `partial`, and the rewrite carries the new policies) - so an explicit `-module-cache` path shared between a plain run and a `-no-lint`, `-jit` or lint-tool compile rewrites itself on each switch rather than serving the other compile's modules. A served module's source lines come from the compile's `FileAccess` (file system, `.das_project` hook or in-memory access), never from the cache file.
- **`deser: partial`** - a record whose file is unchanged but which is not served reparses in place, and the records after it still serve, as long as the record's length word can skip it: a record marked never-served (`src/ast/ARCHITECTURE.md#module-cache-read`: an entry script that declares an `[extern]`, a module whose compile registered a call macro into itself from an annotation's `apply`), one written by a compile with different policies (above), or one whose payload fails to read back.
- **`-ser <path>` / `-deser <path>`** are the explicit write and read halves - the round-trip test instrument.
- **Composes with the split obj cache:** a warm `-jit` edit deserializes the unchanged prefix and re-emits only the tail partitions. The cache is one file you own - delete it when in doubt.
- **Size and time breakdown of a record:** set `DAS_SERIALIZE_PROFILE` to 1 in `include/daScript/ast/ast_serializer.h` (compile-time, off by default; rebuild `daslang` - ten TUs) and run with an explicit `-module-cache <path>`: `ModuleFileCache::finish` prints, for the writer and the reader, self and inclusive bytes per serializer frame, a frame tree, the string and TypeDecl histograms with their table-dedup estimates, and per-record sizes. The frames cost ~30% of serialization time, so profile speed with the rail off - a native sampler over a loop of `serialize_program`/`deserialize_program` (the `rtti` das API) sees the real distribution.

## Build configurations (module flags)

Optional modules are controlled by CMake flags (`DAS_*_DISABLED`). The active configuration lives in `.vscode/settings.json` under `cmake.configureSettings` (the "WIP" block is the active one; others are commented-out presets).

Key flags (defaults are MIXED - see the `option(DAS_*_DISABLED ...)` block near the top of CMakeLists.txt):
- Default `OFF` (module ENABLED by default): `DAS_HV_DISABLED` (dasHV - HTTP/WebSocket via libhv; `DAS_HV_OPENSSL_DISABLED=ON` keeps it and drops OpenSSL, so no `https://` or `wss://`), `DAS_GLFW_DISABLED` (GLFW/OpenGL windowing), `DAS_PUGIXML_DISABLED` (XML), `DAS_AUDIO_DISABLED`, `DAS_STBIMAGE_DISABLED`, `DAS_STDDLG_DISABLED`, `DAS_CUDA_DISABLED` (dasCUDA - pure das over the driver and NVRTC, no toolkit at build time; its `cuda` witness module is what `require ?cuda` reads, and the package is skipped on 32-bit hosts whatever the flag says)
- Default `ON` (module DISABLED by default): `DAS_LLVM_DISABLED` (LLVM JIT), `DAS_CLANG_BIND_DISABLED` (Clang bindings), `DAS_SQLITE_DISABLED`
- dasImgui is in-tree (`modules/dasImgui`) with `DAS_IMGUI_DISABLED` (default `OFF` = enabled). It needs dasGlfw + dasClipboard - a derived gate in `modules/dasImgui/CMakeLists.txt` drops it when either is disabled. Its still-external dependents (dasImguiImplot, dasImguiNodeEditor) are cloned into `modules/` by consumers like the wasm playground (see `.github/workflows/wasmboy.yml`)

**To change modules:** edit the active `cmake.configureSettings` in `.vscode/settings.json`, then reconfigure. Or pass `-DFLAG=VALUE` to your `cmake -B build ...` command. VSCode CMake Tools will pick up settings changes automatically.

**Documentation generation** (`doc/reflections/das2rst.das`) requires `DAS_HV_DISABLED=OFF` and `DAS_PUGIXML_DISABLED=OFF` (both the default) because it documents all modules. If your local config disabled them, re-enable, rebuild `daslang`, run das2rst, then revert.

## AOT hash mismatches

When AOT fails with `error[50101]: AOT link failed`, the issue is a **semantic hash mismatch** between the generated C++ stubs and runtime. Each generated `.cpp` file has hash comments showing function hashes and dependency hashes. The runtime error also prints the same breakdown. Compare them to find the diverging function or dependency.

For the full debugging workflow, see `skills/internal/aot_hash_desync_debugging.md` (side-by-side SimNode dumps via `options log_nodes`/`log_nodes_aot_hash`, common shapes, C++ debug switches).

The AOT C++ emitter lives in **`daslib/aot_cpp.das`**, not in C++. When codegen output diverges, edit `daslib/aot_cpp.das`.
