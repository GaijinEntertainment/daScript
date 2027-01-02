# Package Manager (daspkg)

Read this skill file before running daspkg commands or working with `.das_package` manifests.

## CLI Usage

Run daspkg via the daslang interpreter:

```bash
bin/daslang utils/daspkg/main.das -- <command> [args] --root <project_root>
```

The `--root` flag sets the project root directory (default: current directory). All commands operate relative to this root.

## Commands

| Command | Usage | Description |
|---|---|---|
| `search` | `search [query] [--json]` | Search the package index. Empty query lists all |
| `install` | `install <source> [--force] [--global]` | Install a package. Without source, installs all deps from `.das_package` |
| `remove` | `remove <name> [--global]` | Remove an installed package |
| `update` | `update [name] [--global]` | Re-install at pinned version. Without name, updates all |
| `upgrade` | `upgrade [name] [--global]` | Upgrade to latest version. Without name, upgrades all |
| `list` | `list [--json] [--global]` | List installed packages |
| `check` | `check [--json] [--global]` | Verify installed packages match lockfile |
| `build` | `build [name] [--global]` | Build native (CMake) packages, or only the named one |
| `build --wasm` | `build --wasm [--wasm-lib-dir <dir>]` | Build the wasm64 runtime + module archives `release wasm` links against (see WebAssembly section) |
| `cleanup` | `cleanup [--force] [--global]` | Remove `modules/` and `daspkg.lock` to reset a project |
| `doctor` | `doctor` | Check environment (git, cmake, gh) |
| `release` | `release [--out <dir>]` | Bundle project as a redistributable standalone (exe + shared modules + assets) |
| `release --fat` | `release --fat <class> [--out <dir>]` | The same bundle as a fat exe: plain code for the CPU class, one clone per profiled class of every `[tune]` kernel, no mint, no sidecar - see "A fat release" below |
| `release wasm` | `release wasm --root <dir> [--out <dir>] [--wasm-lib-dir <dir>]` | Cross-compile the project to a standalone wasm64 web app (`<name>.{html,js,wasm}`) - see WebAssembly section |
| `introduce` | `introduce` | Register package in the public index (creates PR on daspkg-index) |
| `withdraw` | `withdraw` | Remove package from the public index |
| `update-index` | `update-index [--commit \| --dry-run]` | Re-read every index entry's manifest and refresh the index: a PR by default, `--commit` pushes to the index's main, `--dry-run` prints the diff |

## Install Sources

- **GitHub:** `install github.com/user/repo` - NO `https://` prefix (daspkg prepends it)
- **With version:** `install github.com/user/repo@1.0` (also accepts `@v1.0` - the `v` prefix is stripped automatically)
- **Local path:** `install ./path/to/package`
- **Index name:** `install my-package` (looks up in package index)

## Options

| Flag | Description |
|---|---|
| `--root <path>` | Project root directory (default: current directory) |
| `--force` | Force reinstall (overrides duplicate/version checks); also lets `install`, `update` and `upgrade` take a package whose manifest declares other platforms only |
| `--global`, `-g` | Operate on global modules in `{das_root}/modules/` (see below) |
| `--fat <class>` | `release` only: build a fat exe for the CPU class (`x86-avx2`, `arm-neon`, ...) - no mint, no sidecar; a kernel with no profile for its baseline clone refuses |
| `--compile-threads <n\|auto>` | `release` only: threads each exe's das modules compile on, a count or `auto` (default: one) |
| `--split` | `release` only: one codegen unit per das module, built in parallel - faster to build, no inlining across modules; a build check, not the exe to ship |
| `--color` | Enable colored output |
| `--no-color` | Disable colored output (useful for capturing output) |
| `--verbose`, `-v` | Print detailed progress |
| `--json` | Machine-readable JSON output (`search`, `list`, `check`) |
| `--out <path>` | Output directory for `release` / `release wasm` (default: current directory) |
| `--wasm` | (on `build`) Build the wasm64 runtime + module archives instead of native CMake packages |
| `--wasm-lib-dir <path>` | Directory holding the wasm64 archives (`liblibDaScript_runtime.a` + `liblibDasModule*.a`); default `<das_root>/web/output64/lib` |

## Key Details

- Packages install to `{root}/modules/<RepoName>/` (e.g. `modules/dasAnthropic/`)
- Lock file: `daspkg.lock` in the `--root` directory
- Package name (in `.das_package`) can differ from repo name
- Code locates data files sitting beside its own `.das` source with `get_this_module_dir()`
  (`require daslib/module_path`) - **never** `dir_name(get_module_file_name("X"))`, which bakes
  the build-machine path. Resolution tiers and the call-site rule: *Runtime asset paths* below
- `install` and `update`/`upgrade` can take 10+ minutes for packages with native builds - use long timeouts

## Global Modules

Large packages (e.g. dasImguiNodeEditor) can be installed **globally** - once under `{das_root}/modules/` - and shared across all projects using that daScript SDK. This avoids redundant clones and builds.

Note: **in-tree modules satisfy `require_package` automatically** - a package depending on dasImgui or dasVulkan resolves against `modules/dasImgui` / `modules/dasVulkan` ("part of this daslang tree - nothing to install").

### Usage

```bash
# Install globally (to das_root/modules/)
daspkg install --global dasImguiNodeEditor
daspkg install --global github.com/user/dasImguiNodeEditor@1.0

# List globally installed packages
daspkg list --global

# Update/upgrade globally
daspkg update --global dasImguiNodeEditor
daspkg upgrade --global dasImguiNodeEditor

# Remove globally
daspkg remove --global dasImguiNodeEditor

# Build all global native packages
daspkg build --global

# Check global packages
daspkg check --global
```

### Install behavior

- **Global install** (`--global`): clones and builds in `{das_root}/modules/`, records in `{das_root}/modules/.daspkg_global.lock`
- **Local install auto-uses global:** `daspkg install foo` checks the global lock file first. If a compatible global version exists, it records a reference (`"global": true` in project lock file) instead of cloning - zero network, zero build time
- **Version mismatch:** if the global version doesn't satisfy the project's requested version, daspkg errors with a suggestion. Use `--force` to install locally, or `--global` to update the global copy
- **Dependencies:** global packages' dependencies also install globally. Built-in SDK modules (already in `das_root/modules/`) are automatically skipped

### Coexistence (local + global)

A package can exist both locally and globally. The C++ runtime (`require_dynamic_modules`) handles this via **shadow detection**:

- If the same module directory exists in both `{das_root}/modules/` and `{project_root}/modules/`, the **local version wins**
- A warning is printed: `"Warning: local 'dasImguiNodeEditor' shadows global - using local"`
- This is safe - removing the local copy seamlessly falls back to the global one

### Remove behavior

- `daspkg remove --global foo` - deletes `{das_root}/modules/foo/` and removes from global lock file
- `daspkg remove foo` (where project entry has `"global": true`) - only removes the project lock file reference; the global directory is not deleted

### CMake integration

Global packages that use `cmake_build()` or `custom_build()` get a `.daspkg_standalone` marker file. The main daScript `CMakeLists.txt` skips directories with this marker during auto-discovery, preventing `FATAL_ERROR` from standalone CMakeLists.txt files (e.g. dasImguiNodeEditor requires `DASLANG_DIR` to be set explicitly).

## `.das_package` Manifest

Every package has a `.das_package` file - a daslang script declaring metadata:

```das
options gen2
require daslib/daspkg

[export]
def package() {
    package_name("my-package")
    package_author("username")
    package_description("What it does")
    package_source("github.com/user/repo")
    package_license("MIT")
    package_tag("networking")
    package_min_sdk("0.4")          // install refuses an older SDK (--force overrides)
    package_platform("windows")     // optional, repeatable; or package_platforms([...]); none = every platform
}

[export]
def resolve(sdk_version, version : string) {
    if (empty(version) || version == "latest") {
        download_branch("main")
    } else {
        download_tag("v{version}")
    }
}

[export]
def dependencies(version : string) {
    require_package("github.com/user/dep1")
    require_package("github.com/user/dep2", ">=1.0")
}

[export]
def build() {
    cmake_build()       // or: custom_build("make all"), or: no_build() (default)
}
```

**Platforms.** `package_platform(name)` names a platform the package installs and releases on -
`windows`, `darwin`, `linux`, `emscripten` (the `get_platform_name()` vocabulary; `wasm` and
`macos` are accepted spellings). No declaration means every platform. On a host outside the list
`install` refuses with exit code 3 before anything lands in `modules/`, for a dependency too;
`--force` installs anyway. `release wasm` checks the list against `emscripten`. The index sweep
skips such packages instead of failing.

## `.das_module` for Packages

Registers the module so projects can `require` it after `daspkg install`:

```das
options gen2
require daslib/fio

[export]
def initialize(project_path : string) {
    register_native_path("namespace", "module", "{project_path}/namespace/module.das")
}
```

## Release - bundle project as a standalone

`daspkg release` produces a redistributable folder under `<--out>/<bundle_name>/` containing:

- The standalone exe (`<bundle_name>.exe` - produced by `daslang -exe`).
- Every `.shared_module` dylib the program transitively requires, at the path the exe expects (`modules/<X>/<X>.shared_module`).
- Every asset matching the project's `release_include` globs.

The recipient can run the bundled exe **without daslang installed** - the runtime resolves dylibs against the exe's own directory first.

**Build-time tuning (the `[tune]` framework):** the `-exe` build's deps JSON reports every `[tune_scope]` with per-key completeness against the app tune sidecar; `cmd_release` always mints: it runs the tuners (`DAS_TUNE_MODE=tune`, `DAS_TUNE_MANIFEST=<sidecar>`), REBUILDS so the exe bakes the measured winners, and ships the sidecar beside the exe as `<bundle>.tune.json` (touched newer than the exe - a sidecar older than the binary reads as stale). A `DAS_TUNE_MANIFEST` the shell exports is ignored for the whole release (the mint, the rebuild, the ship). `--quick` is the only inheriting mode, and only from a complete, fresh sidecar; a tuner refusal (noise gate / validation) fails the release rather than shipping fallbacks. The exe self-reports its baked stamps via `tune_status()`. See `skills/tune.md`.

**A fat release (`--fat <class>`):** the exe is built under `DAS_JIT_BASELINE=<class>` and `DAS_TUNE_MODE=fat` - its plain code targets the class, every `[tune]` kernel carries one clone per class the library ships a profile for, at or above the baseline, and the exe picks the clone from cpuid at startup. Nothing mints and no sidecar ships: the deps JSON's `fat_unprofiled` list names any kernel whose baseline clone came from no profile, and one such kernel refuses the release. A library that registers a first-start hook (dasLLAMA's `set_runtime_race_hook`) races its runtime section - the Metal twin crowns among the knobs - at the exe's first start on the box it runs on and keeps it beside the exe; a library without one runs the knob defaults. `skills/tune.md`, *The fat exe*.

### `release()` hook in `.das_package`

A package's `.das_package` declares what `daspkg release` should ship:

```das
[export]
def release() {
    release_main("main.das")            // entry script (required for the project being released)
    release_name("MyApp")               // optional; defaults to package_name() / root dir
    release_include("data/**")          // ship matching files (glob; multiple calls accumulate)
    release_include("*.png")
    release_include_from("dastest/dastest.das")        // a file OUTSIDE the package
    release_include_from("dastest/dastest.das", "tools/dastest.das")  // ... with an explicit dest
    release_include_tool("watchdog")    // a built tool from the build's bin/, .exe added per platform
    release_launcher("watchdog")        // macOS: the .app opens this shipped tool, not the exe (a supervisor)
    release_program("my-bench", "tools/bench.das")   // a companion exe baked beside the main one under the same class, sharing the bundle's runtime libraries and modules
    release_exclude("data/secret/**")
    release_shared_module("dasSQLITE")  // force-include a dylib not auto-detected
    release_disable_module("dasVulkan") // every build of the release runs without this module
    release_include_symbols()           // ship debug symbols into <bundle>/symbols/
}
```

For a **dep package** (e.g. `dasCards`), only the asset-glob calls matter - its `release_main` is ignored when releasing a parent project that depends on it.

### Auto-detection - shared modules + transitive dep traversal

`daslang -exe --list-shared-modules <path>` writes a JSON file describing the program's deps. `cmd_release` then:

1. **Ships dylibs**: every `.shared_module` registered for a daslang module that the compiled program references. Detection is by program-module membership (not used-function set) - a `require`d module whose .das functions aren't called still gets shipped, because its native data may be loaded at runtime.
2. **Walks transitive deps**: for every program module whose .das source file lives under a `<root>/modules/<DepName>/` package (i.e. has a `.das_package` ancestor distinct from the project's own root), runs that dep's `release()` and copies its `release_include` files to `<bundle>/modules/<DepName>/<rel>`.

If a module is loaded only at runtime (e.g. data files read while the .das is never `require`d), use `release_shared_module(name)` to force-include it. Argument can be the daslang-side module name (`"sqlite"`) OR the package directory name (`"dasSQLITE"`).

### Leaving a module out - `release_disable_module()`

`release_disable_module(name)` builds the release as if the module were not installed. `name` is the
module's folder under `modules/` (`dasVulkan`, `dasCUDA`), in any letter case. Every build of the
release gets `--disable-module <name>`: the main exe, each `release_program` companion, the tuner
and the `release wasm` cross-compile. A guarded `require ?vulkan ...` then resolves as absent in
all of them, and the module's `.shared_module` does not ship. An unguarded `require` of the module
fails the build. `release()` is a script, so the call can sit under a condition - the platform, an
environment variable - and one package releases with or without the module. Only the released
project's own call counts; a dependency's is not read. The same flag works on a plain run:
`daslang --disable-module dasVulkan main.das`.

### Output layout

```
<out>/
+-- <bundle_name>/
    +-- <bundle_name>.exe                       # the standalone binary
    +-- modules/                                # auto-detected dylibs + transitive dep assets
    |   +-- dasGlfw/dasModuleGlfw.shared_module
    |   +-- dasStbImage/dasModuleStbImage.shared_module
    |   +-- dasCards/cards/svg-cards.svg        # from dasCards's release_include
    |   +-- ...
    +-- <asset paths from project's release_include>  # preserved relative to project root
    +-- ...
```

The bundle is the host platform only. Cross-compilation is deferred until daslang itself supports it; v1 has no platform-tag suffix or auto-archive (`--zip` etc.). Recipients can tar/zip the directory themselves.

### Shipping files from outside the package - `release_include_from()` / `release_include_tool()`

`release_include` globs **downward from the package root**, so it cannot reach shared tooling that
lives elsewhere in the tree. `release_include_from(source[, dest])` resolves `source` against
`<das_root>` and copies it to `dest` (relative to the bundle root; defaults to `source`'s file
name, and may name a subdirectory).

A built tool has a platform-dependent name and location - `bin/watchdog`, or the per-config
subdirectory and `.exe` on an MSVC tree - so `release_include_tool("watchdog")` names it once:
daspkg resolves the exe and copies it to the bundle root. This is how
`utils/dasllama-server` (and the dictation bot in the das-telegram package) ships the one
supervisor, `utils/watchdog/`'s static executable.

A missing source **fails the release** with exit 1 rather than shipping a bundle quietly short a
file - a `release_include` whose target has moved away silently ships nothing, which is the failure
this exists to prevent.

### Debug symbols - `release_include_symbols()`

Opt-in. Ships the `.pdb` for every binary the release ships - the app exe, `libDaScriptDyn*.dll`, and each `.shared_module` - into `<bundle>/symbols/`, flat:

```
<out>/<bundle_name>/
+-- symbols/
    +-- libDaScriptDyn.pdb            # 166 MB
    +-- libDaScriptDyn_runtime.pdb    # 153 MB
    +-- dasModuleHV.pdb  ...
```

Point a debugger straight at it - `cdb -y <bundle>\symbols` (or add the dir to `_NT_SYMBOL_PATH`) - and a minidump taken from the deployed tree resolves without the build machine.

**Why it is opt-in:** daslang's two runtime PDBs alone are ~320 MB, which dwarfs a typical ~25 MB bundle. Enable it for a deployment you intend to debug crashes in, not by default.

**Why it is needed at all:** a released tree contains no PDBs, so anything looking for `<program>.pdb` beside the *deployed* binary finds nothing - which is why crash bundlers that probe that path record an empty artifact list. The collector instead resolves each PDB beside the **source** binary in the build tree, which is where the linker wrote it.

Windows only. ELF carries DWARF inside the binary, and macOS `.dSYM` bundles need separate handling; on those platforms the flag logs a skip. The symbol files are recorded in `.daspkg_release.manifest`, so a re-release cleans them like any other shipped file.

Known gap: an app whose exe is produced by the JIT `write_exe` path gets no PDB - that link does not pass `/DEBUG` and emits only a `.map`. Runtime and module frames are still covered.

### Runtime asset paths - `get_this_module_dir()`

Dep code that loads data files via `dir_name(get_module_file_name("X"))` gets the **build-machine path**, not the bundle path - `get_module_file_name` returns the `.das` file path baked at compile time. Use `get_this_module_dir()` from `daslib/module_path` instead:

```das
require daslib/module_path

def load_assets() {
    let dir = get_this_module_dir()
    let svg = "{dir}/cards.svg"
    // ...
}
```

The macro captures the call-site source file path at expansion, then walks the same 3-tier resolution PR #2579 introduced for `.shared_module`:

1. `<exe_dir>/<rel>` - daspkg release standalone bundle
2. `<das_root>/<rel>` - SDK / cmake install
3. `dir_name(<call-site-baked>)` - dev (interpreted from source)

`<rel>` is the suffix starting at the last `/modules/` segment.

**Project-local code (no `/modules/` in path)** skips tiers 1+2 and goes straight to tier 3, which returns the baked dir if it still exists (dev) or `<exe_dir>` if it doesn't (relocated bundle). So `path_join(get_this_module_dir(), "asset.png")` from a project-local `main.das` works in both dev and shipped bundles, as long as the asset is shipped sitting next to the exe.

**Call from inside a function - not a top-level `let` initializer.** daslang's `-exe` JIT path has a known limitation: top-level `let`s that call Context-allocating builtins (like `get_this_module_dir()`, `get_das_root()`, `dir_name(get_module_file_name(...))`) emit JIT-process-baked function pointers that are wrong under ASLR in the standalone exe. The same call works fine inside any function body. Tracked separately; once the daslang fix lands, the top-level form will Just Work.

### What does **not** ship

- Source `.das` files compiled into the exe (daslib stdlib, project's own helpers, dep `.das` companions). The runtime exe doesn't need them - they're already baked in.
- Source files alongside `.shared_module` dylibs (CMakeLists, README, etc.).
- The `.das_package` and `daspkg.lock` files.
- Debug symbols, unless the package declares `release_include_symbols()`.
- Anything not matched by a `release_include` glob.

## WebAssembly (wasm64) - `build --wasm` / `release wasm`

`daspkg release wasm` cross-compiles a project to a **standalone wasm64 web app** (`<name>.{html,js,wasm}`) that runs compiled (not interpreted) in the browser. It is the web analogue of native `release`: one `.das_package` per example, driven by the same `release()` hook.

**wasm64 ONLY, lowered at link.** Every compiled web artifact is cross-compiled as memory64 (8-byte pointers). The wasm32 *cross-compile* target is unsupported - on a 64-bit host it bakes 8-byte-pointer layouts the wasm32 runtime reads as 4 (garbage); pure scripts only ever "worked" at wasm32 by dodging that bug class. wasm64 makes host-ptr-size == target-ptr-size, so the bug class vanishes with zero codegen changes. The link then runs emscripten's `-sMEMORY64=2`: the objects and archives keep their 8-byte pointers (the JS boundary still passes them as BigInt), and Binaryen lowers the memory itself to 32-bit, so the artifact runs on every engine - WebKit included, which has no memory64. The price is a 4 GB address space (2 GB by emscripten's default `MAXIMUM_MEMORY`). The feature string carries no `+relaxed-simd` for the same reason: WebKit refuses a module that uses any of it.

### Two-step workflow

```bash
# 1. Build the wasm64 runtime + module archives (once; emsdk must be active).
daspkg build --wasm
#    -> configures web/build64 (-DDAS_WASM_MEMORY64=ON), builds the runtime +
#       OpenGL/Glfw/StbImage/Audio/Minfft archives, consolidates into web/output64/lib

# 2. Release each example to a wasm64 web app.
daspkg release wasm --root examples/games/arcanoid --out _release
#    -> arcanoid.{html,js,wasm}
```

`release wasm` per example: cross-compiles the entry script to a wasm64 object, reads `--list-shared-modules` to know which module archives to link, runs `emcc` (memory64 + WebGL2 flags + each module's `release_emcc_arg`/`release_embed_file` + the shell file), and emits `<name>.{html,js,wasm}`.

### Prerequisites

- **emsdk active** - `emcc` + `cmake` on PATH (CI activates `emsdk_env` first).
- **wasm64 archives** - from `daspkg build --wasm` (in `web/output64/lib`, or pass `--wasm-lib-dir`). A module with a `release_wasm_build` hook (dasImgui) builds its archives on demand only while one of its declared archives is missing from that directory - a staged archive never refreshes, so after a change to that module's C++ delete its staged `liblib*.a` before `release wasm`, or the app links the stale one.
- **Host shared modules** (graphics examples only) - the host daslang must have `modules/dasGlfw/dasModuleGlfw.shared_module` + `modules/dasOpenGL/dasModuleOpenGL.shared_module` present, or GL silently falls back to the broken dasbind path (black canvas + runtime "Failed to find @dasbind::glCreateShader"). Guard before release: the cross-compile log must show `NEED_MODULE(Module_dasOpenGL) for opengl` (native), not a `@dasbind` binding. Pure compute scripts need no shared modules.

### `release()` hooks for web

```das
[export]
def release() {
    release_main("main.das")            // native bundle: desktop entry (e.g. live-reload stack)
    release_wasm_main("main_web.das")   // wasm entry; falls back to release_main if unset
}
```

`release_wasm_main` exists because the desktop entry often `require`s host-only stacks (live-reload, libhv HTTP, threaded jobque) that don't cross-compile. The web variant swaps those for a `live_stub` shim (plain GLFW window + frame clock + no-op `[live_command]`) and guards music off (threaded strudel needs the jobque worker; SFX is single-threaded and stays on). One `.das_package` drives both targets.

**Module-side hooks** (in a module's own `.das_package`, accumulated across all linked modules; an app's own `.das_package` may call `release_emcc_arg` too - its flags come last on the link line, so they win):

| Hook | Effect |
|---|---|
| `release_emcc_arg("-sUSE_GLFW=3")` | Append an emcc link flag (dasGlfw declares this) |
| `release_embed_file(src, dst)` | `--embed-file src@dst` into MEMFS (dasStbImage embeds its HUD font) |
| `release_web_shell("path.html")` | Override the default canvas shell (`web/templates/wasm_canvas_shell.html`). A shell that carries `<!-- @wasm-gate -->` gets the browser gate (`window.dasWasmGate`) inlined there at release. Put emcc's `{{{ SCRIPT }}}` in `<template id="loader">` and call `dasWasmGate.reason()`: an empty string means start the program with `dasWasmGate.loadProgram()`; `"wasm"` (a missing WebAssembly feature), `"32bit"` (a 32-bit browser) or `"isolation"` (the page lacks cross-origin isolation - the COOP/COEP headers a threaded build needs) means show the `title` and `text` of `dasWasmGate.refusal(reason)` instead - plain text, set through `textContent`. The default shell does all of this. The link exports `FS` and `ENV`, so a shell's `Module.preRun` can stage files into MEMFS (`Module.FS.writeFile`) and set environment knobs (`Module.ENV.X = ...` - the C environment is built from it at startup, later writes never reach `getenv`); hold the run with `addRunDependency` while fetching |
| `release_wasm_policy("solid_context")` | Pass a compiler policy to the WASM cross-compiler for the application and its imports. Repeat for multiple settings in order. |
| `release_wasm_disable_module("dasvulkan")` | Keep a host module (its folder name, case-insensitive) out of the cross-compile alone so its guarded `require ?name` resolves as absent, as the wasm build sees it (the rail disables dashv itself; the GPU modules go through `release_wasm_disable_host_gpu_modules()`; `release_disable_module` leaves a module out of the native release too) |
| `release_wasm_disable_host_gpu_modules()` | Disable dasVulkan, dasCUDA, dasMetal and dasAccelerate for the wasm build in one call - none has a wasm archive |

### Game source contract (cross-compiles UNCHANGED)

A game keeps its plain desktop `main` - on wasm the browser lifecycle auto-drives `init`/`update`/`shutdown` per `requestAnimationFrame` and **bypasses `main`**. No `eval_main_loop` / per-platform edits. (Graphics examples may need `options stack = 8_388_608` - decs nested queries overflow the 16 KB default context stack in the cross-compiled exe.)

A branch on the platform that must hold in the artifact reads `get_running_platform_name()` (`"emscripten"` in the browser). `get_platform_name()` is folded at compile time, so a cross-compiled artifact carries the build HOST's name (`"darwin"` on a Mac) - an `[init]` gated on it never fires in the browser.

## Resetting a Project (cleanup)

Use `cleanup` to wipe a consumer project's daspkg state so the next `install` starts from scratch - useful when auditing packages or recovering from a bad partial install.

```bash
# dry-run: show what would be removed
daspkg cleanup --root examples/graphics

# actually remove
daspkg cleanup --root examples/graphics --force
```

What `cleanup` removes:
- `{root}/modules/` (recursively)
- `{root}/daspkg.lock`
- `.gitignore` entries daspkg had added (one line per non-global package in the lockfile)

Safety rails:
- Refuses to run in a directory that has neither `.das_package` nor `daspkg.lock` - prevents nuking arbitrary `modules/` dirs
- `--force` is required to actually delete; without it, `cleanup` prints a plan and exits
- `--global --force` removes every globally-installed daspkg package from `{das_root}/modules/` and the global lockfile (in-tree SDK modules are left alone since they're never listed in the global lockfile)

## Running Package Tests

From the package root:

```bash
bin/daslang dastest/dastest.das -- --test test_module.das
```
