# daspkg - daslang package manager

daspkg ships in the SDK as `bin/daspkg.exe`, a copy of daslang that runs this tool from source by
its name - the `DAS_UTILS_SHIPPED_EXES` entry in `utils/CMakeLists.txt` (repo root);
`utils/REVIEW.das` reads this line as the record of that decision.

Package manager for [daslang](https://daslang.io/). Installs, updates, builds, and manages daslang modules from git repositories or a central package index.

## Quick start

```bash
# run daspkg
daslang utils/daspkg/main.das -- <command> [args...]

# install a package by name (from the index)
daslang utils/daspkg/main.das -- install daspkg-test-pure

# install a package by URL
daslang utils/daspkg/main.das -- install github.com/borisbat/daspkg-test-pure

# install a specific version
daslang utils/daspkg/main.das -- install github.com/borisbat/daspkg-test-versions@1.0

# install all dependencies listed in .das_package
daslang utils/daspkg/main.das -- install

# install globally (shared across projects)
daslang utils/daspkg/main.das -- install --global dasImgui
```

## Commands

| Command | Description |
|---------|-------------|
| `install <url\|name\|path>[@version]` | Install a package from git, index, or local path |
| `install` (no args) | Install all dependencies from `.das_package` |
| `remove <name>` | Remove an installed package |
| `update [name]` | Re-install at pinned version (re-clone, rebuild) |
| `upgrade [name]` | Upgrade to latest version |
| `list` | List installed packages |
| `search <query>` | Search the package index |
| `build [name]` | Build all C/C++ packages (cmake), or only the named one |
| `check` | Verify installed packages are present |
| `doctor` | Check environment (git, cmake, gh) |
| `release [--out <dir>] [--paranoid \| --quick \| --fat <class>] [--compile-threads <n\|auto>] [--split]` | Bundle project as a redistributable standalone. A plain release mints the tune sidecar on the build box and ships it; `--quick` inherits a complete existing one instead of minting; `--fat <class>` builds a fat exe from the class profiles - no mint, no sidecar. The sidecar is the app's own `<stem>.tune.json`: `release_in_workspace` clears a `DAS_TUNE_MANIFEST` inherited from the environment daspkg was started in before its first build, and the tuner command `release_tuner_cmd` builds names the scope's manifest itself |
| `introduce [url]` | Submit a package to the index via PR |
| `withdraw <name>` | Remove a package from the index via PR |
| `update-index [--commit \| --dry-run]` | Re-read every index entry's manifest from its repo and refresh the entry. Default opens a PR on the index repo; `--commit` pushes straight to its main branch; `--dry-run` prints the diff and changes nothing. A package whose clone or manifest fails is reported and exits 1 after the rest refreshed |

All package commands accept `--global` / `-g` to operate on global modules.

### Options

| Flag | Description |
|------|-------------|
| `--root <path>` | Project root (default: current directory) |
| `--force` | Force reinstall (overrides duplicate/version checks); also lets `install`, `update` and `upgrade` take a package whose manifest declares other platforms only |
| `--global`, `-g` | Operate on global modules in `{das_root}/modules/` |
| `--color` / `--no-color` | Enable/disable ANSI colored output |
| `--verbose`, `-v` | Print debug details (git commands, resolve steps) |
| `--json` | Machine-readable JSON output (`search`, `list`, `check`) |
| `--branch <name>`, `-b <name>` | Install from a git branch (e.g. `master`) instead of a tag |
| `--out <path>` | Output directory for `release` (default: current directory) |
| `--wasm` | Target wasm64 (memory64, lowered to a 32-bit memory at link so every browser runs it): `build --wasm` builds the wasm64 runtime and module archives, `release wasm` ships compiled `.wasm` artifacts |
| `--wasm-lib-dir <path>` | Directory holding the wasm64 archives `release wasm` links (default `<das_root>/web/output64/lib`) |
| `--paranoid` | Accepted for compatibility; the tuner runs one margin-decided protocol and this flag no longer changes the budget |
| `--quick` | During `release`, accept a complete existing sidecar instead of re-minting (an incomplete or stale scope still mints - an exe never ships unmeasured). Forgetting it costs one re-mint, never correctness |
| `--commit` | During `update-index`, commit the refreshed index straight to the index repo's main branch (needs push access) |
| `--dry-run` | During `update-index`, print the refreshed `packages.json` as a diff and change nothing |
| `--fat <class>` | During `release`, build a fat exe for a CPU class (`x86-avx2`, `x86-vnni512`, `x86-amx`, `arm-neon`, `arm-i8mm`, ...): the plain code targets the class, every `[tune]` kernel ships one clone per class the library has a profile for, and the exe picks the clone from cpuid at startup. No mint and no shipped sidecar; a kernel with no profile entry for the class refuses the release. `skills/tune.md`, *The fat exe* |
| `--compile-threads <n\|auto>` | During `release`, threads each exe's das modules compile on: a count, or `auto` for the job queue's thread count (default: daslang's own, one) |
| `--split` | During `release`, build each exe as one codegen unit per das module, optimized and emitted in parallel: a faster build whose code does not inline across modules, so a build check and not the exe to ship |

## Global modules

Large packages (e.g. dasImgui) can be installed **globally** - once under `{das_root}/modules/` - shared across all projects using that SDK. Avoids redundant clones and builds.

```bash
daspkg install --global dasImgui        # install to das_root/modules/
daspkg list --global                    # list global packages
daspkg update --global dasImgui         # re-install at pinned version
daspkg remove --global dasImgui         # remove globally
```

- **Local install auto-uses global:** `daspkg install foo` checks the global lock file first. If compatible, records a reference instead of cloning.
- **Version mismatch:** errors with a suggestion. Use `--force` to install locally, or `--global` to update the global copy.
- **Shadow detection:** if a module exists both locally and globally, the local version wins (warning printed). Removing the local copy falls back to global.
- **CMake:** global packages with native builds get a `.daspkg_standalone` marker so the main CMake skips them during auto-discovery.

## `.das_package` manifest

Executable daslang script declaring metadata, version resolution, dependencies, and build info.

```das
options gen2
require daslib/daspkg

[export]
def package() {
    package_name("mymodule")
    package_author("username")
    package_description("What this module does")
    package_source("github.com/user/mymodule")
    package_license("MIT")
    package_tag("networking")
    package_min_sdk("0.4")
    package_platform("windows")     // optional; repeatable, or package_platforms(["windows", "wasm"]) - none declared = every platform
}

[export]
def resolve(sdk_version, version : string) {
    if (version == "" || version == "latest") {
        download_tag("v2.0")
    } else {
        download_tag("v{version}")
    }
    // alternatives: download_branch("main"), download_redirect("github.com/other/repo", "v3.0")
}

[export]
def dependencies(version : string) {
    require_package("github.com/user/dep-a", ">=1.0")
    require_package("github.com/user/dep-b")
}

[export]
def build() {
    cmake_build()       // or: custom_build("make all"), or: no_build()
}

[export]
def release() {
    release_main("main.das")
    release_include("assets/**")                 // release-owned; refreshed every time
    release_include_if_missing("app.toml")       // user-owned after initialization
    release_include_tool("watchdog")             // a built tool from bin/, shipped beside the exe
    release_launcher("watchdog")                 // macOS: the .app opens this tool, which starts the exe
    release_program("my-bench", "tools/bench.das")   // a companion exe baked beside the main one, same class, shared runtime
    release_disable_module("dasVulkan")          // every build of the release runs without this module
}
```

`release_include_from(source, dest)` copies an SDK-relative file into the bundle
on native and WASM releases. Omit `dest` to use the source filename. Both paths
use relative segments made of letters, digits, `_`, `-`, and `.`. The source can
use `..` to reach a neighboring tree; destination paths reject `..` segments.
A missing source or failed copy fails the release.

`release_disable_module(name)` keeps a module out of every build of a release: the main exe, each
`release_program` companion, the tuner and the `release wasm` cross-compile all run with
`--disable-module <name>`. `name` is the module's folder under `modules/`, in any letter case. The
module's guarded `require ?name` resolves as absent and its shared module does not ship. Only the
released package's own call counts.

`release_wasm_disable_module(name)` does the same for the `release wasm` cross-compile alone.
`release_wasm_disable_host_gpu_modules()` does that for dasVulkan, dasCUDA, dasMetal and
dasAccelerate in one call: none has a wasm build.

`release_wasm_policy("solid_context")` passes `-policy solid_context` to the WASM
cross-compiler for the whole application, including imported modules. Only the root
package contributes policies. Repeat the call to pass settings in declaration order.
A setting is a bare boolean name or a single `name=value` token such as
`"force_inscope_pod=false"`. Names use letters, digits and underscores. Values also
allow hyphens and dots, excluding `.` and `..`. The compiler checks policy names and types.
Native releases and the package runner keep their own policies.

Use `release_include_if_missing` for editable deployment files. They are copied only when absent,
excluded from `.daspkg_release.manifest`, and preserved even when upgrading from an older manifest
that previously treated the same path as release-owned.

All functions except `package()` are optional. A repo without `.das_package` gets a "dumb clone" - no version resolution, no deps, no build.

## Install flow

1. Shallow-clone from default branch
2. Run `.das_package` `resolve()` -> checkout resolved tag/branch (or re-clone on redirect)
3. Move to `modules/<name>/`
4. Record in `daspkg.lock`
5. Install transitive dependencies
6. Auto-build if `.das_package` has `build()`

A clone or fetch whose output says the connection failed - a timeout, an unresolved host, a
reset - runs once more after 5 seconds; a request the remote refuses fails at once.

## Project layout

```
my_project/
  main.das
  .das_package                   # project manifest (lists dependencies)
  daspkg.lock                    # installed packages, versions, sources
  modules/
    <package_name>/
      .das_module                # provided by package author
      .das_package               # package manifest
      _build/                    # cmake build directory (if C++ package)
      *.shared_module            # built C++ output (if applicable)
    .daspkg_cache/               # index cache (gitignored)
    .daspkg_tmp/                 # temp dir during install (gitignored)

{das_root}/                      # daScript SDK root (for global modules)
  modules/
    .daspkg_global.lock          # global lock file
    <global_package>/
      .daspkg_standalone         # marker: built by daspkg, skip in CMake
```

## Lock file (`daspkg.lock`)

```json
{
  "sdk_version": "",
  "packages": [
    {
      "name": "mymodule",
      "source": "github.com/user/mymodule",
      "version": "1.0",
      "tag": "v1.0",
      "branch": "",
      "root": true,
      "local": false,
      "global": false
    }
  ]
}
```

- **root** - `true` if user-installed, `false` if transitive dependency
- **tag/branch** - resolved git ref
- **local** - installed from local path
- **global** - resolved from global install (no local copy)

The global lock file (`{das_root}/modules/.daspkg_global.lock`) uses the same format.

## Architecture

| File | Description |
|------|-------------|
| `main.das` | CLI entry point - parses args, dispatches to commands |
| `commands.das` | Command implementations: install, remove, update, upgrade, build, check, doctor |
| `index.das` | Package index: fetch, search, introduce, withdraw |
| `lockfile.das` | `LockFile` / `PackageEntry` structs, JSON serialization |
| `package_runner.das` | In-process `.das_package` compiler - compiles, simulates, extracts metadata |
| `utils.das` | Shared utilities: `run_cmd`, `force_rmdir`, path helpers |
| `daslib/daspkg.das` | API module that `.das_package` scripts `require` |

The **package runner** compiles `.das_package` scripts in-process using `compile_file` + `simulate` + `invoke_in_context`. It calls exported functions and reads state from `daslib/daspkg` module globals via `get_context_global_variable`.

### Platform declaration

A manifest's `package_platform` list is a declaration, not a build probe: it names the
`get_platform_name()` values (`windows`, `darwin`, `linux`, `emscripten`; `wasm` and `macos` are
accepted spellings) the author supports, and an empty list means every platform. `install`
reads it from the cloned checkout before anything lands in `modules/` and refuses a host outside
the list with exit code 3 (`RC_UNSUPPORTED_PLATFORM`), the same for a dependency on the chain;
`--force` installs anyway with a warning, on `update` and `upgrade` too. `release` checks the
root package against the host and `release wasm` against `emscripten`. The index carries the
list as `platforms`, so `search` shows it and the nightly index sweep (`index_sweep.cmake`)
skips an entry whose list leaves out the sweep host instead of failing on it; an install that
exits 3 under the sweep is also a skip, flagged as a stale index entry until the next
`update-index`. A name outside the vocabulary fails the manifest outright, under `--force` too.

### Moving a clone into modules/

A git install clones into `modules/.daspkg_tmp/<name>` and then renames that directory into
place. Windows refuses to rename a directory while any process holds a file under it - an
editor's git watcher opening the new `.git`, antivirus, the search indexer - so the rename is
retried, then the tree is copied and the clone left for the next install's stale-tmp cleanup.
An existing `modules/<name>` that cannot be removed fails the install instead; that is the case
where a running daslang holds the package's `.shared_module`. A copy that meets a symlink or
junction fails rather than drop it. `update` and `upgrade` move the installed copy aside first
and put it and its lock entry back when the reinstall fails; a local `update` gates the source's
manifest before it removes anything.

### Manifest checks against this daslang

`install` runs the manifest's `package()` before anything lands in `modules/`. A manifest that
does not compile or throws under this daslang fails the install (exit 1), under `--force` too: its
build and dependencies are unknowable, and installing the files without them would report a
package that is not there. The usual cause is a manifest written against a newer daslang, so
the error says so. Inside the install, a `build()` that cannot run fails the install the same way.

A `package_min_sdk` newer than this daslang's version refuses the install with exit 1; `--force`
installs anyway with a warning. A floor that is not a version fails the manifest. A host the
platform declaration leaves out is refused first, so the sweep still reads exit 3 as a skip.

### Wasm archive staging {#wasm-archive-staging}

The web build pins every archive it produces - the runtime and each module - into its own
output directory, `web/output64/lib` (`das_pin_wasm_archives` in `web/CMakeLists.txt`), and
`build --wasm` stages from there alone. `<das_root>/lib` belongs to the desktop build and is
never read: an archive found there is stale by construction - a wasm archive an earlier web
configure wrote, or a native one - and staging it over the fresh build ships old code under the
new toolchain id. Staging still identifies each archive by content - it walks the archive's
members to the first object and asks for the wasm magic - and refuses a native one, so a web
build directory configured for another target is caught before `release wasm` fails to link.

### Wasm host daslang {#wasm-host-daslang}

The web build runs a host `daslang` to cross-compile. Given `DAS_HOST_DASLANG_OVERRIDE` it runs
that binary; without it, it builds one of its own with the box's default C++ compiler, which
need not be a compiler this tree builds with. `build --wasm` runs under a `daslang` that
already fits the tree, so it names that binary as the override in the full configure of a new
build directory. On an existing build directory whose `CMakeCache.txt` names no host or a
different one, it re-runs cmake with the override alone. The two paths match whichever slash
they use.

### Web build stamp {#web-build-stamp}

`release wasm` stamps the page it releases. Where the shell's markup carries the
`__DAS_BUILD_STAMP__` placeholder, wherever the shell puts it, the release replaces it with the
source revision (`git describe --always --dirty=+ --abbrev=9`, or `unknown` outside a git tree)
and the build time with its zone, after the external files have landed. The shells this
repository ships put the placeholder in a `das-build` meta tag in the page head, so the stamp
draws nothing and a tester reads which build answered from the page source, or from
`document.querySelector('meta[name=das-build]').content` in the console. A shell whose markup
lacks the placeholder ships unstamped, and so does a page the release cannot read; the release
is silent about both.

### Web gate {#web-gate}

`release wasm` inlines the browser gate into the page it releases. Where the shell's markup
carries the `<!-- @wasm-gate -->` marker, the release replaces it with a `<script>` holding
`site/files/wasm-gate.js` (repo root), after the stamp: the page then refuses a browser that
cannot run the build with the reason in words (a WebAssembly feature the link line emits and the
engine lacks, a 32-bit browser, a page without cross-origin isolation) before it loads a byte of
the program, and explains an abort the engine words as `out of memory` or `CompileError`. The
default canvas shell carries the marker, and so do the dasllama.io shells. A shell without the
marker ships without the gate, silently. A shell with the marker asks the gate before it starts
anything, so a tree without the gate script fails the release of that page.

### Wasm link defaults {#wasm-link-defaults}

`release wasm` links every app with `-O2` and `-sMAXIMUM_MEMORY=1GB`. Without an `-O` level
the emcc link is `-O0`: no wasm-opt pass, so the `-sMEMORY64=2` lowering stays unoptimized and
the engine compiles about a fifth more code, plus runtime assertions and unminified JS. At
`-O1` and above emcc also minifies the page shell, which strips the comments a shell carries
as slots for a later step to fill (the dasLLAMA examples' `/* @image-version */ 0`), so the
link adds `-sMINIFY_HTML=0`: the shell ships as written, and only the JS and wasm shrink. A
`-pthread` module's memory is shared, and a shared memory reserves its maximum up front, before
the code compiles - emscripten's default maximum of 2GB is address space a constrained browser
does not have. The link also sets `-sINITIAL_MEMORY=64MB`: a shared memory's initial size is fixed
at the link and must hold the program's static data and its 4MB stack, and emcc's 16MB default
fails the link (`wasm-ld: initial memory too small`) for a program whose static data has outgrown
it; the memory still grows on demand to the maximum.

The link line puts the defaults first, then each module's flags, then the app's
`release_emcc_arg` lines, and emcc keeps the last `-O` level and the last value of each `-s`
setting it reads. So an app overrides any default from its own `release()`:

```das
release_emcc_arg("-sMAXIMUM_MEMORY=2GB")    // an app that needs more than 1GB of heap
release_emcc_arg("-O0")                     // or -O1, -O3, -Os
```

## Tests

Review gates live in [REVIEW.md](REVIEW.md) - run the unit suite on every change.

| File | Count | Type |
|------|-------|------|
| `test_daspkg_<topic>.das` (names_versions, cli, lockfile, commands, install, index, manifest, release) and `uncategorized.das` | 102 | Unit tests (local operations, parsing, lock file, package_runner, release), one file per topic |
| `test_daspkg_git.das` | 35 | Integration tests (git clone, version resolve, index, global modules) |

```bash
# unit tests - fast, no network
daslang dastest/dastest.das -- --test utils/daspkg --exclude test_daspkg_git

# integration tests - requires network
daslang dastest/dastest.das -- --test utils/daspkg/test_daspkg_git.das
```

### Test repositories (GitHub)

| Repository | Purpose |
|------------|---------|
| [`borisbat/daspkg-test-pure`](https://github.com/borisbat/daspkg-test-pure) | Pure daslang module |
| [`borisbat/daspkg-test-versions`](https://github.com/borisbat/daspkg-test-versions) | Module with version tags (v1.0, v2.0) |
| [`borisbat/daspkg-test-deps`](https://github.com/borisbat/daspkg-test-deps) | Module with transitive dependency |
| [`borisbat/daspkg-index`](https://github.com/borisbat/daspkg-index) | Central package index |

## Design rationale

### Why git-based (like Go modules)?
- Packages are git repositories - no centralized registry server to maintain
- Version = git tag. `resolve()` maps version requests to tags.
- Index is a curated JSON file in a git repo. Authors add via PR (`daspkg introduce`).

### Why executable manifests?
- Authors can put version-conditional logic in `resolve()` and `dependencies()`
- Same pattern as `.das_module` - familiar to daslang authors
- daspkg provides registration functions via `daslib/daspkg`; `.das_package` just calls them

### Why per-project by default?
- Game projects need reproducible builds - `modules/` is self-contained
- Global install (`--global`) for large shared modules (dasImgui, etc.)
- Runtime already scans both `das_root/modules/` and project `modules/`

### Version model
- **Package version** - semver, resolved via `.das_package` `resolve()`
- **SDK version** - `resolve()` receives it, can return different tags per SDK
- **Dependency constraints** - operators `>=`, `>`, `<=`, `<`, `=`, comma AND: `">=1.0,<2.0"`
- **Diamond deps** - first installed wins (single `require` namespace). Manual upgrade with `--force`.

### Transport
- Only external dependency: `git` CLI. No HTTP library needed.
- Shallow clones (`--depth 1`) for speed.
- Local installs: filesystem copy, no git.

### External module forwarding {#external-module-forwarding}

When invoked through `daslang -load_module <directory>`, release compiler subprocesses
inherit those explicit module mounts (native programs, companions, tuning harnesses, and WebAssembly).
Repeat the option for multiple external modules; options after `--` belong to the
packager and are not forwarded as compiler options.

On Windows, module directory arguments reject percent signs and exclamation marks
because `cmd` can expand them inside double quotes. They also reject double quotes
and line breaks. On other platforms, single-quoted arguments escape embedded single
quotes so the shell passes each directory as one literal argument.

To exercise the external-mount and compiler-policy WebAssembly release fixtures
on an emsdk host with built wasm64 archives, set `DASPKG_TEST_WASM_LIB_DIR` to the
archive directory when running the daspkg unit suite. Both releases must produce
their WASM artifacts. The policy fixture also checks the effective setting inside
an imported module. The ordinary suite does not require emsdk.

## Requirements

- **git** - required for all remote operations
- **cmake** - required for building C/C++ packages
- **gh** (GitHub CLI) - optional, only for `introduce`/`withdraw`

Run `daspkg doctor` to check your environment.

For `release wasm`, `release_include_symbols()` enables `--jit-debug --jit-stack`
during cross-compilation and `-g3 --emit-symbol-map` during linking. The deployed
WASM retains generated debug information and function names, with an adjacent
`.html.symbols` map. Prebuilt archives contribute only their existing debug data.
Runtime assertions and heap instrumentation remain explicit `release_emcc_arg`
choices, so requesting symbols alone does not silently enable those checks. The
optimization level and memory cap the link uses by default are in
[Wasm link defaults](#wasm-link-defaults).

With emsdk active, `node utils/daspkg/test_wasm_external.cjs` checks the link defaults
and an app's override of them, external-file staging, and failure propagation through
real WASM releases. Set `DASLANG_BIN` and `DASLANG_WASM_LIB` to override the local
compiler and `web/output64/lib` defaults.

Optional manifest hooks may be absent. A hook that exists but throws is a failure;
its partial declarations are not returned to the caller. The diagnostic identifies
the manifest, hook and exception so a release cannot silently ship a partial bundle.
