# src/ast architecture notes - the module scan

Companion to `ARCHITECTURE.md` in this folder; section numbers are unique across the family.

## The module scan and the descriptor manifest (`dyn_modules.cpp`) {#module-scan-manifest}

`require_dynamic_modules` walks `<dasroot>/modules/`, then the project root's, then each
`-load_module` folder, and for every `.das_module` it finds calls `init_dyn_modules`. A
descriptor is a daslang program whose `initialize(project_path)` registers require paths
(`register_native_path`) and C++ modules (`register_dynamic_module`); those two builtins in
`module_builtin_fio.cpp` are the whole surface a descriptor's effect reaches. A descriptor compiles
under `ignore_shared_modules`: the shared daslib modules it requires neither come from nor land in
the environment's promoted set, so the program compiled after the scan has the same module set -
and the same module-cache records, `daslib/builtin` first - whether the scan compiled, replayed
or was skipped with `-no-dynamic-modules`. Compiling and running the descriptors is the scan's
cost, and it grows with the number of descriptors in the tree, so the scan keeps a manifest beside each descriptor, holding the rows the
registry received from it.

The manifest is a property of the module tree, not of the script or the cwd: the rows depend on
the descriptor's bytes and on four process-wide inputs a descriptor can read - its folder
(`project_path`), the das root (`get_das_root()`), the binary kind (`das_is_dll_build()`) and the
cross-compile target (`get_cross_platform_name()`, which `dasOpenGL`'s descriptor consults to
register its module for the web target only) - so the file sits next to the descriptor. A
read-only tree replays the manifests it holds and compiles a descriptor that has none on every
start. The binary kind and the compile target pick the
file's name - `.das_module.manifest`, `.das_module.static.manifest` for `daslang_static`, the
platform name before `.manifest` for a `--jit-target` run (`.das_module.emscripten.manifest`) -
so the kinds and targets sharing one tree (both suites at once, a sweep mixing native and wasm
runs) never rewrite each other's rows, and each replays its own from its second start on. Its key
is the descriptor's size and content hash (`hash_block64`, no stat) plus those four inputs, one
line each (`root`, `dll`, `dasroot`, `target`), plus one `dep` line per file the descriptor's
compile read - every module in its program with a file name, the daslib ones included - carrying
that file's size and hash as the scan's `FileAccess` serves it (hashed once per file per
access, whatever the descriptor count); a mismatch on any of them recompiles that descriptor
and rewrites its manifest, so a descriptor whose rows come from a module it requires recompiles
when that module changes. A named `dm` row's artifact is part of the key too: a row whose file
is gone - the package was configured out and the reconfigure removed its `.shared_module` -
makes the manifest stale, so the scan reruns the descriptor and the Quiet register fails as on
a cold start, and `has_module` answers absent rather than vouching for a row it would defer.
The file is line-oriented, tab-separated, with a
format version (`MANIFEST_HEADER`) on its first line and an `end` line carrying the row count
(`dep` lines are key, not rows); a missing `end`, a count mismatch, an unknown row kind, a wrong
field count or a `dm` row whose `on_error` is not one of `RegisterOnError`'s three values is
damage, and the reader answers damage with a recompile and a rewrite, not a partial replay. The
writer refuses a descriptor whose recorded string holds a tab or newline (`field_ok`), rather
than an escaped form the reader would have to decode, and goes through a `.tmp` and a rename.

Recording is armed around one descriptor run: each builtin appends the arguments it actually
received, in order, and `register_dynamic_module` records its call whatever the outcome and adds
the das-visible module name once the load succeeded. Replay registers every `np` row as
recorded. A `dm` row carrying that name is not loaded by the scan: the row waits under the name
(`defer_dynamic_module`), and the load happens at the first require that names it. The
prerequisite walk (`getPrerequisits`) finds no module under the name and asks the loader the
scan installed (`setDeferredModuleLoader`); the loader dlopens and registers the module, runs the
`initDependencies` fixed point that `Module::Initialize` runs (`Module::InitializeDependencies`) over
the grown list, and when a module reports it cannot initialize - what it needs is deferred too -
brings every deferred module in and runs the fixed point again, which is the set an eager start
has. A row whose own dlopen fails takes the same road - every deferred module comes in, the
pending retry runs - and the require then finds the module or fails as a cold start would.
The deserializer (`Program::serialize` reading, and the module-cache record header) fetches a
builtin module by name the same way: a stream written where a module had loaded lazily is read
where nothing required it yet. `Module::Initialize` takes it too: on a half-warm tree - one descriptor compiled cold, so its
module loaded on start, beside replayed ones whose rows wait - the eager fixed point fails on
the first pass, brings every deferred module in and runs once more. A tree is half-warm
whenever two processes warm it at once, which parallel AOT batches do. The
rows and the loader are the scan's: `require_dynamic_modules` clears the rows before its
walk and installs the loader, and `Module::Shutdown` clears both, so an environment that
follows sees neither the last one's rows nor its loader. A parse that no prerequisite walk
precedes - the `compile` of a string - meets a deferred module at the parser's own require
(`ast_requireModule`) and loads it there; the loader puts the parse's program back as the
bound one, since a module's builtin das part parses under a program of its own. The load runs under one gc root of its own with the thread root's nodes parked meanwhile,
because a constructor's nodes go to the active root while a builtin das module it compiles
dumps its leftovers on the thread root, and a collect stops at a node owned by another root;
after the load every module, not only the new ones, collects from that root, since a
constructor registers into modules that exist already, and the rest is swept. A `dm` row
with no name - the recording start's load failed - replays as recorded, so the Quiet deferral
and the post-scan retry of a sibling `DT_NEEDED` dlopen behave as on a compiled start. A row
still pending after that retry whose artifact is on disk failed on something other than a
missing file - on a platform that resolves a library's imports at load (Windows, Linux without
a RUNPATH), a sibling a deferred row holds, which the retry alone can never bring in - so the
scan brings every deferred module in and runs the retry once more, the set an eager start has;
a pending row whose artifact is absent stays pending and silent, as Quiet means, so a build
without a module's artifact pays nothing for it. A replayed nameless row whose module is
registered by the end of the scan - loaded at the scan, or by that fallback - gets the module's
name written back into its manifest (the same key and dependency stamps, the row named), so the
next start defers it as a start that recorded a clean load would; a row that never loads stays
nameless. A
require guard (`require ?mod`) and `builtin_module_exists` ask whether the build has the
module (`guardModuleAvailable`): linked in, or waiting in a manifest row, which the guard
loads then - so `require ?das_metal metal/das_metal_boost` still means "on a build with
Metal", a cold start and a warm start answer alike, and `llvm`, a witness module no das file
requires unguarded, comes in through the guards dasLLAMA places on it. A guard whose name
holds a `/` is a path instead: the guard is taken when the guard's own file resolves through the
compile's `FileAccess` - the rail for a pure-das package, which has nothing C++ to guard on, and
for a witness of a cross-package dependency. A guard the build does not have skips the require
silently and without resolving the target, so a skipped require probes no file paths; a guard the
build has over a target that does not resolve is the ordinary missing-module error. Neither form
falls back to the target's own resolvability: a module's source directory sits in every checkout
whatever the build configured. A load adds
nothing to `$`: a module-cache record carries each builtin module's cumulative hash of
its content, and a process that loaded a different set of C++ modules would otherwise fail
every record on `$`, so a `vector<T>` of a handled element registers into the element's
module (`vectorHomeModule`, `ast_handle.h`) whichever module builds it - a module that exists
already, when the element is another module's - and only a vector of a builtin element lands
in `$`, which every library lists first because
`ModuleLibrary::addModule` puts a module's dependencies before it. The described name of such
a vector carries that module - ``ast::dasvector`ptr`Expression``, not ``$::...`` - so code
that names one compares the part after `::` (`daslib/ast_boost`'s printer). `-ignore-manifest`
reads and writes no manifest: every descriptor compiles and every C++ module loads on start,
the form a tool that enumerates modules - the MCP server - runs under.
`no_manifest()` inside `initialize` marks the descriptor as one that runs on every start: its
manifest carries the stamp and the flag and no rows, and is not rewritten. A module group is a
name that `require [group]` expands to a list: `register_module_group(group, member, guard)` in
a descriptor - recorded as a `grp` row and replayed - or `registerModuleGroupMember` from a C++
module adds a member, once (`ast_module.cpp`, one process-wide registry under a mutex, kept for
the life of the process like the native paths: a descriptor registers once per process, so a
cleared registry could only lose members); the list comes back sorted by member path, since the
scan registers in `readdir` order, which no platform promises. A member's guard is the guard a
hand-written `require ?guard member` would carry - a module name, or a path when it holds a
`/` - and is evaluated wherever the list is read; a descriptor whose das files sit in every
checkout guards its row on the C++ module only a build configured with it has, since a member
requiring a module the build lacks fails every requirer of the group, and a manifest cannot
record what a build has - its key does not see the build's artifacts. The text collector
(`getAllRequireReq`) and the parser (`ast_requireModuleGroup`) expand the same list into one
require per member, the group's guard and `public` on each, a member's own guard on that member;
a member resolves and fails as a require spelled by hand would, and a group nothing registered
adds nothing. The collector reads `require[group]` with no space as the parser does. The
requirer calls the members through `daslib/module_group`, whose `call_module_group` reads the
same list at macro time (`module_group_for_each_member`, the `rtti` module, a path guard
resolved through the compiling program's own access) and emits one qualified call per member, so
the expansion and the calls agree on the set. Membership is tree-level, so the answer does not
depend on the walk order - a module joins from its own descriptor, and the requirer names only
the group; the module-cache record stamps the expansion (`ARCHITECTURE.md#module-cache-read`), so a member joining later
re-parses the modules that require the group. With
`DAS_TRACE_MODULE_LOAD=1` the scan prints one line per descriptor - `replayed N row(s) in <sec>
(shared module load <sec>, deferred K)`, `compiled (<why>), manifest written (N row(s))`,
`compiled (no_manifest)`, `compiled (manifests ignored)`, or why a manifest was not written -
and a deferred load prints `[module] require <name>: loading the deferred <class>`, the
fallback `[module] loading every deferred module (K)`, and the scan's own fallback announces
itself first with `[module] a pending module's artifact exists - loading every deferred module`.
A replayed descriptor's time is its manifest read plus its rows, and the second number is the
share the `.shared_module` dlopen and module constructor took.

## Manifest relocation {#manifest-relocation}

The writer replaces a leading das root with the mark `$DASROOT` (`to_portable`) in the `root`
line, in every `dep` path, in a `dm` row's artifact and in an `np` row's file, and the reader
puts the running process's das root back (`from_portable`) before it stamps a dependency, checks
an artifact or replays a row. A path is inside the das root when it equals it or continues it
with a separator (`dasPathIsInside`; a backslash separates on Windows only): `/opt/daslang2` is
not inside `/opt/daslang`.

The `dasroot` line is the mark itself when the module folder is inside the das root and nothing
the manifest holds still spells the root. The key of such a manifest is the module's place under
the root, not where the root sits on disk: a tree that is copied, moved, or installed under
another prefix replays the manifests it came with, and the content stamps - the descriptor's,
each `dep`'s, a `dm` row's artifact - still catch a real change. Every other manifest keeps the
absolute das root on that line, so a move of the das root recompiles its descriptor:

- A module folder outside the das root (a project root, a `-load_module` folder). Its `root`
  line is absolute too, and its `dep` lines on daslib files carry the mark all the same.
- A manifest in which a recorded string carries the das root where the writer does not mark it -
  inside a longer string, or in another spelling of case or separators (`names_das_root`). A
  replay under another root would hand back the old place, so the old root stays the key.

The writer refuses a manifest in which a row's recorded path already starts with the mark, since
the reader would expand it into a path the descriptor never registered.

An installed SDK ships its manifests. The install step runs the installed `daslang` once on an
empty program, so every descriptor under the install prefix writes its manifest into the tree
the packages are cut from, and a package extracted into a folder its user cannot write replays
from the first start.

## The shared-module vintage stamp {#shared-module-vintage}

`REGISTER_DYN_MODULE` (`include/daScript/ast/ast.h`) exports two C symbols from a shared
module: `register_dyn_<name>(buildId)`, which constructs the module, and `vintage_dyn_<name>()`,
which returns `das_abi_vintage()` as the headers the module was compiled against compute it.
`register_dynamic_module` (`src/builtin/module_builtin_fio.cpp`) reads the vintage first and
calls the registrar only when `dynamic_module_vintage_error` answers nothing: the registrar
constructs the module through the host's vtables, so a module from other headers is refused
before any of its code runs, on the same report-and-close path as a missing registrar, and a
module exporting no vintage symbol is refused the same way. The vintage folds `DAS_BUILD_ID`,
`DAS_ABI_VERSION` and the `sizeof` of the core classes a module derives from or holds by value
(`Module`, `Context`, `SimNode`, `TypeAnnotation`, ...): a field added to or removed from one of
them usually moves a size. Two changes move none: a vtable change - a virtual added as a new
slot, removed, reordered or re-signed, in any class the `include/daScript/ast` and
`include/daScript/simulate` headers declare, once the class has a vtable - and a member of a
folded class reordered, retyped, or added into padding. `DAS_ABI_VERSION` is the hand-bumped
counter for both, and those two headers' checklists bind the bump to every vtable change and
every data-member change of a folded class. A module built with another `DAS_BUILD_ID` fails the vintage check too,
since the vintage folds the build id; the registrar's own build-id argument is the guard for a
host that calls the registrar without reading the vintage first.

## One scan per process {#one-scan-per-process}

The scan's state belongs to the process, not to an environment: the deferred rows and their
loader, the rows still pending a retry, the registered modules and native paths, the shadowed
module folders, the module groups, and the replayed manifests waiting for a module name. A scan
starts by clearing the deferred rows, those manifests and the shadowed folders, and the shutdown
of any environment clears the deferred rows and removes the loader (`#module-scan-manifest` says what each is for). A process therefore
scans in one environment, on the thread that initializes it, before another thread compiles. A
second environment that scans drops the first one's deferred rows, and one that shuts down
takes the rows and the loader from the rest, so several environments that each scan a module
tree of their own are not a supported setup
(`doc/source/reference/embedding/external_modules.rst` says so to a host). What a thread other
than the scanning one reaches is guarded - the deferred rows and the module groups by a mutex
each, the loader as an atomic, a deferred load by a lock of its own - because a compile on one
thread loads a deferred module while a running script on another asks `has_module`. The
pending rows, the registered modules and paths, the shadowed folders and the waiting manifests
take no lock: the scan writes them. The registered paths and the shadowed folders stay as the
scan left them until the next scan: a compile reads both.

## A shadowed module folder {#shadowed-module-folder}

A `require top/name` is resolved by `FsFileAccess::getModuleInfo` in this order: the project
file's `module_get`, the file-path forms, `daslib/`, the `NATIVE_MODULE` rows compiled into the
binary, the rows a descriptor registered at run time (`register_native_path`), the host's extra
roots, `dastest/`. A compiled-in row names a module folder and a file inside it, and its file
is built when the row is asked: `<dasroot>/modules/<folder>/<subdir>/<name>.das`.

A module folder is shadowed when a folder of the same name is passed with `-load_module`, or
a folder of that name sits under `<project_root>/modules/`; `-load_module` wins over the project root. The scan
skips the shadowed folder's descriptor, and it records the pair in `g_shadowed_module_folders`,
folder name to shadowing folder. `native_module_file` answers every compiled-in row from that
map, so a row of a shadowed folder resolves under the folder that shadows it. Every require
the module serves then comes from one tree: the files the local descriptor registers, and the
files only the binary's rows name. A file the local folder lacks is a missing prerequisite, not
the installed file. Names compare as the file system does: folded to lower case on Windows and
macOS, exact on Linux. A folder named by `--disable-module` shadows nothing, by either route:
the scan loads no descriptor for it, and its rows stay on the installed folder. A folder with
no `.das_module` in it shadows nothing: it is not a copy of the module, only a folder of that
name - a test tree that mirrors `modules/<name>/tests` under its temporary root is one. The scan
loads the installed descriptor as if the folder were not there.

The rows are asked before the registered paths, so skipping the descriptor alone is half a
shadow: a name with a row stays on the installed folder, a name only the local descriptor
registers goes to the local one, and the program compiles against a mix of the two trees.
