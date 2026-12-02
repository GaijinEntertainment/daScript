# tests/module_cache - the module cache's process tests

Contract: `ARCHITECTURE_COMMON.md` (repo root). These tests exercise the module cache the
daslang host installs unasked - its per-compile key, and the front end's record-by-record read;
this document states what the folder is and why its tests take the shape they do.

## 1. File charters {#file-charters}

- `test_default_cache_path.das` - the default cache as the host installs it with no flag: that
  it stays silent on every read outcome, that its file is keyed per compile input, that each
  flag which turns it off or makes it loud does so, and that the loud verdict names the served
  count and the cutoff; on an explicit cache it also pins the two stamps a record carries - the
  compile's policies, whose change reparses every module in place and rewrites the file, and
  the module's source, stamped by content so a byte-identical rewrite serves and a same-size
  edit cuts off; and the directory's size cap - children run inside a temp directory, so the
  default cache they fill and prune is their own, never the tree's.
- `test_default_cache_keys_on_shared_modules` in `test_default_cache_path.das` - the shared
  modules in the default cache's key (`src/builtin/ARCHITECTURE.md#default-module-cache-path`),
  under a das root the test writes, the children inside the temp directory. A probe module
  registers an artifact that is no shared module, so its row stays pending: the artifact that
  appears, changes size or changes mtime keys a record of its own each time. On a host built as
  a DLL, a copy of the tree's pugixml module, which a traced run shows loading, keys a record
  per mtime twice over: when the run registered it (`-ignore-manifest` compiles the descriptor
  on every run) and when the manifest replay deferred it, which a traced replay shows, and the
  deferred module keys the record the registered one wrote. The probe's artifact is removed
  first, since a pending row whose file is on disk makes the scan load every deferred module.
  A build with no pugixml module logs that and leaves this part out.
- `test_default_cache_keys_on_static_host` in `test_default_cache_path.das` - a statically
  linked daslang is the one binary in its own key: a copy of the executable, run inside the temp
  directory, keys one more record once its mtime changed. A host built as a DLL skips it; its
  libraries in the key are tested beside the relocated-host fixture, in
  `utils/daslang/tests/test_relocated_host.das`.
- `test_compile_file_cache` in `uncategorized.das` - a script's `compile_file` under `CodeOfPolicies.module_cache`
  reads and refreshes the default cache as the host does for its own script: the cold compile
  parses and writes one record for the compiled file, the warm one serves the leaf and the root
  (read off the `cache read took` lines `log_module_compile_time` prints, matched on the file
  since the compiled file's own module has no name), an edited root reparses while the leaf
  before it still serves, the policy off parses from source beside the record, and other
  policies, other host arguments, or a `--jit-target` after the separator compile cold into
  records of their own - the target beside other policies too, since the occurrence list the
  key folds is NUL-separated and the key is hashed as a C string; the children run inside the
  temp directory, so the default cache they write is under it.
- `test_macro_dep_invalidate` in `test_macro_cache.das` - a compile-time input a macro pinned through
  `add_module_cache_dependency` is compared by content, not mtime: a byte-identical rewrite
  serves the record, a changed file re-parses from that module on and says so.
- `test_apply_macro_reparse` in `test_macro_cache.das` - a module whose compile registered a call macro into itself
  (a function annotation's `apply` on a def of the module) is never served from the cache: its
  record is skipped and the module reparses in place, the warm read says so and serves the
  rest, and a driver edited after it parses from source against the macro the reparse
  registered - the site the macro rewrites still reads 42.
- `test_generic_call_macro_cache` in `test_macro_cache.das` - a script whose function annotation registers a call
  macro into it, and whose generic body still holds that call uninferred, writes its record: the
  cold run writes the cache and prints the result, and the warm run reparses the script in place.
- `test_extern_registrar_reparse` in `test_macro_cache.das` - a module whose compile registered an extern proxy into
  `dasbind` (a `late` `[extern]` def, so no library is needed) carries the same mark: the warm
  read skips its record and reparses it in place without reading the payload, so no cumulative
  hash warning and no failed read, and the driver still serves.
- `test_builtin_embedded_not_cached` in `uncategorized.das` - a builtin module's embedded source (`UnitTest`'s
  `unit_test.das`) leaves no record in the cache, and a program requiring the module serves
  clean on the warm run with no cumulative hash warning.
- `test_generic_instance_origin` in `uncategorized.das` - a generic instance restored from the cache keeps its
  origin generic, so a fresh program compiled in the same process after the restore resolves it.
- `test_type_backref_record` in `uncategorized.das` - one host process compiles two scripts requiring `json_boost`,
  a `shared` module, under the default cache in the temp directory: on the warm run the first
  script's compile holds it, so the second script's stream reads its record into a throwaway
  copy, and the second script's `JV` call - a main-module type equal to one in that record -
  still serves and runs; the stream's type table restarts at each module's record, so no
  back-reference reaches the copy.
- `test_require_name_from_throwaway_record` in `uncategorized.das` - the same shape over
  `mc_throwaway_shared`, whose function takes a tuple with an element named
  `mc_throwaway_helper`: the second script then requires the module of that name, so on the
  warm run its require's name is first read in the throwaway copy and read again in the
  record's require list after the modules, and the copy's nodes must still hold it there.
- `test_shared_typename` in `uncategorized.das` - compound type-name folding across cold,
  warm and obsolete-version cache reads, retaining the invoking host's
  static or dynamic kind outside AOT-consuming runs.
- `test_descriptor_manifest` in `test_module_loading.das` - the manifest the module scan keeps beside each `.das_module`
  descriptor, replaying its registrations instead of compiling the descriptor, on a project root
  the test writes, three modules in it: one whose descriptor registers
  a require path, one whose descriptor registers an absent C++ artifact (the `dm` row, replayed
  and retried), one whose descriptor does not compile (no manifest, the run goes on). Over the
  first: the first start compiles the descriptor and writes the manifest beside it, the second
  replays it, an edited descriptor recompiles once, every rejection the reader knows - a table
  over each mutated line - recompiles and rewrites, an edited module the descriptor requires
  recompiles it once, a `--jit-target` run keys apart from a native one, the other binary kind
  (`daslang_static` beside `daslang`, or back) writes its own manifest file and each kind replays
  its own after the other ran, a das root spelled another way (`..`, a trailing slash, relative
  to the cwd) replays the manifest the full path wrote, a `no_manifest()` descriptor compiles on every start, a recorded argument with a
  tab or a recorded path that already starts with the das root mark leaves the manifest
  unwritten, and a directory sitting where the `.tmp` or the manifest
  goes fails the create or the rename so the start just compiles. The last arms run under a
  das root the test writes - the tree's top-level daslib and six probe modules under its
  `modules/` (`src/ast/ARCHITECTURE_MODULE_SCAN.md#manifest-relocation`): the first module's
  manifest names no place on disk, the root renamed to another folder replays it, a key line
  that names a place is refused, and a project root whose path only continues the das root's
  characters keeps its key paths absolute; three more record the das root inside a longer
  string, upper-cased and with backslashes, keep the absolute das root as their key, replay
  while the root stays and recompile once it moved; one registers a C++ artifact, whose marked
  row replays and retries the artifact at the new place; and one continues the das root with a
  backslash, which is inside the root on Windows only. Each verdict is read from
  the `DAS_TRACE_MODULE_LOAD=1` line the child prints.
- `test_deferred_modules` in `test_module_loading.das` - a replayed `dm` row is not loaded by the scan. The project root
  holds a copy of the tree's `dasUnitTest` (descriptor and artifact), which shadows the tree's,
  so the copy's manifest is the test's to make cold or warm: a cold start compiles the
  descriptor, loads the module to record its name, and a `require ?UnitTest x` is taken; a
  warm start defers the row and loads nothing for a program that requires nothing; the first
  `require UnitTest` loads it and the program calls into it; `typeinfo builtin_module_exists`
  loads it with no require naming it, while rtti `has_module` answers true and loads nothing;
  a lazy start and an eager start count the same functions in `$`, so a load adds nothing
  to `$`; a guard alone loads the module
  and is taken, as it is with a `require UnitTest` above it, below it, or in the entry while
  the guard sits in a module walked earlier;
  `-ignore-manifest` compiles every descriptor, loads every C++ module on start and writes no
  manifest; a manifest row hand-edited to an artifact that exists but is no shared module still
  replays and defers, and the require's failed dlopen brings every deferred module in and then
  fails on the missing prerequisite; a `dm` row whose artifact is gone makes the manifest stale,
  so the descriptor recompiles and `has_module` answers absent; a module-cache record folded
  with the module present is refused once it is gone, and the other way; a nameless `dm` row added by
  hand whose path is a file that exists and is no shared module fails at the scan and, its
  artifact present, makes the scan bring every deferred module in before any require; the real
  `dm` row with its name blanked loads at the scan, gets its name written back, and the next start
  defers it; a module
  cache an eager start wrote serves a lazy start, with `-log-compile-time` printing the reads
  and the startup
  timeline; a dastest `--ser` stream of a test requiring the module is read by a `--deser`
  child that nothing made require it, and the reader loads it; and, where the tree holds dasImgui and dasGlfw, `require imgui_app` brings every
  deferred module in because its `initDependencies` asks for two more, and a half-warm tree -
  copies of dasImgui and dasGlfw under the fixture, the imgui copy's manifest removed so its
  modules load on start while glfw's row waits - initializes by bringing the rest in; a build
  whose copied artifact cannot find its libraries from the copy has nothing to observe there
  and the arm says so. A static host - the AOT
  test binary, whose descriptors register no shared module, or a tree holding no
  `.shared_module` - has nothing to observe and the test says so and returns.
- `test_module_groups` in `test_module_loading.das` - `require [group]` on a project root the test writes: two pure-das
  modules whose descriptors register themselves under one group (one guarded on a module the
  build has) and under a second group behind path guards, one the fixture has and one it lacks;
  a third whose descriptor registers a member no require path serves; and a fourth that joins
  under a guard the build lacks with no file behind it and registers the first member a second
  time. A cold start writes each descriptor's group rows, their guards with them, beside its
  path row and the group brings both members in, the guarded-out row adding and resolving
  nothing; a warm start replays the rows; `require[group]` with no space and the name on its
  own line are the same require; the path-guarded group takes the member whose guard resolves
  in the walk, the parse and the calls alike; a guard the build lacks drops the group and one it
  has takes it; a group nothing registered adds nothing; `public` on the group re-exports every
  member and its absence keeps them private; the unserved member fails as a hand-written
  require would; `call_module_group` (`daslib/module_group`) calls both members' entry with its
  argument, sorted by member path, once per member however many times a member registered, an
  argument with a side effect evaluated once, and a member without the entry or a call without
  its entry name is a compile error; a descriptor registering an empty member is refused by
  name while the run goes on; the lint reads a group require as one unit - one used member
  draws nothing, no used member is a single STYLE030 naming every member; and, on an explicit
  module cache, a member joining the group after a requirer's record was written cuts the cache
  off at that requirer (`require set changed`) while the unchanged tree and the rewritten cache
  serve.
- `test_require_module_now` in `test_module_loading.das` - a `require` issued after the walk (`daslib/cross_context`),
  from the test module's own `[init]` for the API - a require after the walk is a compile's, and
  a test body runs after the compile - and in a child for the cache: a `shared` fixture with a
  macro context compiles at the call and the same module answers after; `macro_context_of` and
  `invoke_in_context` reach an `[export]`ed function there by name, the result through a pointer,
  and a name two of the context's functions share is refused rather than picked;
  a shared module without a macro context is required and `macro_context_of` answers null for
  it; a file nothing serves, a module that is not `shared`, one that does not compile and one
  whose declared name is not its file's answer null with the reason in the issues; a child whose
  `[init]` requires the fixture under an explicit `-module-cache` writes the fixture's record
  into that one file (no `late~` cache beside it), serves it from there on the second run
  without rewriting, and compiles it under `-no-module-cache`, read off the fixture's own
  per-module compile-time lines; a child calling the wrapper or the block form from `main`
  fails with the no-compile reason; and a child whose call macro issues the late require during
  its own compile reads clean on two warm runs, rewrites nothing, and keeps the good cache when
  a later edit breaks the compile.
- `_fixtures/` - the driver and module scripts the spawned children compile (`mc_dep_*`,
  `mc_generic_origin_*`, `mc_backref_*` - the two scripts one process compiles over `json_boost`, `mc_generic_call_macro` - a script whose `[mc_kind]`
  annotation registers a call macro into it and whose generic body still holds that call,
  `mc_throwaway_*` - a shared module, a module named for one of its tuple's elements and the
  two scripts one process compiles over them,
  `mc_gcm_mod` with `mc_gcm_drv` - the same shape as a shared module and the script that requires
  it, `mc_cf_drv` - the `compile_file` driver, the file it compiles and
  whether it caches on its argv; `mc_hidden_require_*` - a driver compiling one file under one
  cache key first with every require allowed, then under the project forbidding a public `fio_core`; the `mc_late_*` set a late require targets: a shared module with a
  macro context, one without, one that is not shared, one that does not compile, one declaring
  another name, and a macro module whose call macro requires the first from inside a compile);
  a case needing a macro-bearing module graph puts it here instead of writing the script inline.
- `_mc_common.das` - the spawn helpers every test here shares (the name is the folder's, since
  a sweep worker holds every shared module it met under one name and `tests/linq` has a
  `_common` already): the binary to spawn (`das_exe`),
  the scan-trace command prefix (`trace_prefix`), the stderr-joining child run (`run_child`), which skips the shell when `child_command`
  can read the command (`ARCHITECTURE.md#child-start`),
  the failure report that echoes the child's output (`report_child`), and the two joined
  (`run_child_reported`): the order a call's arguments are evaluated in is not defined
  (LINT030), and a `run_child(cmd, out)` nested beside `out` in one argument list reads that
  output before the child wrote it on some tiers and after on others. It also holds what a test
  builds a tree of its own from: the command prefix that runs a child inside a folder
  (`enter_dir`), the tree's top-level daslib copied under a das root (`copy_tree_daslib`), and
  one of the tree's module folders copied under a root's modules (`copy_module`), both over
  `copy_files`.

## Why every case is a spawned process {#process-startup}

The host installs the cache before `compileDaScript` and finishes it after
`simulate`; the default path, the quiet flag and the verdict are host
decisions (`utils/daslang/main.cpp`). A test compiling in-process sees none
of them. Each case therefore spawns an interpreter - all but `test_child_command`
(`uncategorized.das`), which checks in-process how `_mc_common.das` reads a
command line and judges no child. The shared-type-name
case uses the running executable's absolute path, or the sibling
interpreter when dastest consumes AOT. The default-path case runs scripts
it writes to a temp directory, asserting on the child's stdout and stderr and on the
files under `.cache/daslang/module_cache/` in the cwd; the explicit-cache
cases run a driver under `_fixtures/` with `-module-cache` pointed into a
temp directory, asserting on the child's stdout; the manifest case runs a
project root under a temp directory, asserting on the scan trace. Each
removes what it wrote under its own directory, with one ledgered write
outside it: the default-path case's child writes the default cache, which
is `.cache/daslang/module_cache/` under the cwd it shares with dastest by
definition, and the test removes what that child wrote before it returns.
The manifest sidecars every child's module scan warms beside the tree's
descriptors - `.das_module.manifest` from the dynamic-module build,
`.das_module.static.manifest` from `daslang_static` - are the scan's,
gitignored, and stay; a test names the one its own kind writes
(`manifest_file_name`), since the static suite runs this folder too, and
the default-path case names its stems after the run's own temp folder
(`run_stem`), because several suites run that file at once in one tree and
each counts only the cache files its own children wrote. A child's stdout is echoed on failure,
because the exit code alone would turn a one-line answer into an exit-code
hunt.

## How a test starts its child {#child-start}

`run_child` (`_mc_common.das`) starts a child without a shell when `child_command`
can read the whole command: the `trace_prefix` and `enter_dir` prefixes and
`NAME=value` assignments, then a program named by a path, then plain or quoted
words. A trailing ` 2>&1` is dropped first: a direct spawn joins stderr to stdout
by itself. That command becomes a program, its arguments, a working folder and an
environment, and is spawned directly. A command holding anything else only a shell
reads - a redirection, a variable, a pipe, a later `&&` - or naming a bare program,
which only the shell finds on `PATH`, runs through the shell. A process start is
what a loaded Windows box runs out of first, and a shell costs every child one
start more, so only the commands that need a shell get one.
