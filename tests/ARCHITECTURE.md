# tests/ - how the suite is laid out

The architecture doc for the daslang test tree; the common contract is `ARCHITECTURE_COMMON.md`
at the repo root.

## File charters

- `REVIEW.das` - the mechanical half of the checklist: the write-path scan, and the file-shape
  rules of `dastest/test_shape.das` (repo root) over the census in `dastest/file_census.das`.
  The shape binds every test root the same way - this tree, each tool's suite under `utils/`,
  `dastest/tests`, a module's `tests/` - and each root's own `REVIEW.das` calls the same
  check; a tool tree calls it in tests-only mode, where a `.das` with neither `[test]` nor
  `expect` is a source or a fixture the suite feeds the tool, and a compile-fail fixture keeps
  the tool's own naming.
- `.das_test` - per-folder gating dastest consults at the `--test` root: module availability and
  the per-mode skips (`--use-aot`, `-jit`, `--ser`/`--deser`). It skips `watchdog/` in every
  mode: those tests wait on supervised children for minutes, so the `run_tests_watchdog` target
  (`CMakeLists.txt`) runs the folder by name - on the nightly and in preflight's watchdog lanes.
- `aot/CMakeLists.txt` - what `test_aot` compiles, folder by folder.
- `<folder>/` - one topic area each; the folder is the first level of categorization, and
  `.das_test` gates on the folder name.

## The run file {#run-file}

dastest runs every `.das` under the `--test` root whose name, and the name of every directory
on its path, does not start with `_`. A `_` name is a data file or a helper module another test
reads or requires; it never runs on its own. The census - `dastest/file_census.das` (repo root),
the one scan that classifies each run file and reads its `[test]` annotations for the gate -
applies the same rule and also skips `REVIEW.das`: dastest runs it, but it is the
folder's gate, not a test.

## The three classes of run file {#file-classes}

A **suite** holds one or more `[test]` functions. A **compile-fail fixture** carries an `expect`
directive, or a name starting `failed_`, `cant_` or `invalid_`, and proves that a program does
not compile. Nothing in it runs, so any `[test]` it holds never runs. `REVIEW.das` requires the
name on every fixture, so tools that skip files with no compilable AST can tell it apart. One
fixture is one file, because a compile error cascades through the whole file. The census names
a third class, a
**script**: a run file with neither, which passes when it runs to the end. `REVIEW.das` rejects
a script, since its claim has no `[test]` to carry a description and no `run("...")` subtest name
to report what failed.

## Where a test lives {#file-shape}

A folder's tests sit in **category files**, each holding three or more `[test]` functions on
one topic, and in **uncategorized files** - the plain `uncategorized.das` and one
`uncategorized_<signature>.das` per fence signature (the fence signature section below) - which
hold every test the folder has no category for yet. A new test goes into an existing category
file when one fits, and into the uncategorized file of its signature otherwise. When three or
more tests in an uncategorized file, plain or fenced, belong together, they move into a category
file, new or existing, so `uncategorized.das` shrinks as topics get files.

A folder's gate lifts the three-tests floor from the files it names (`check_test_shape_floorless`,
`dastest/test_shape.das`) where one `[test]` runs many cells: dasLLAMA's lifts it from a file whose `[test]`
holds a model's load-once block.

A file holds at most 100 `[test]` functions. An uncategorized file past the cap continues in
`<base>_2.das`, then `_3`, with the same fence signature (`uncategorized_2.das`,
`uncategorized_no_aot_2.das`), and `REVIEW.das` rejects a continuation whose base is missing or
under the cap. A category file past the cap splits into `<base>.das`, `<base>_2.das`, ... of
three or more tests each (`test_linq_from_decs_2.das`).

Ledgered: `test_lsp_protocol` in `lsp/uncategorized.das` reads the default module cache folder
for the record the server's validation wrote, outside `module_cache/`: the read is one step of
one ordered LSP session on one pipe, which only that file starts.

This shape wins because a run pays for every file it opens, not for every test: compile,
module load, and in isolated mode (dastest `--isolated-mode`, one subprocess per file) a process.
A file per test multiplies the suite's fixed cost by its test count; a file per topic keeps each
file readable and each failure attributable.

## A test that cannot share a program {#standalone}

A few tests cannot share a program with any other, for a reason no `options` line expresses.
Two kinds of reason exist. A declaration of the test changes or breaks every other test
compiled into the same program: a program-wide registry the test fills (`[sql_migration]`), a
deliberate duplicate (a second `[sql_function]` of one name), a global conversion overload, a
check that another test's code in the same program would hide (a fresh `select` instantiation,
which any other select chain in the program compiles first). Or the file itself is the unit another
test or tool consumes: a corpus a fold test compiles by path, a conformance file a provider
copies per capability. Such a test declares `[test(standalone = "why")]`; its file may hold
fewer than three tests, and a reviewer judges the reason. A test that differs from its
neighbours only by its `options` is not standalone: it goes to the fenced file of its signature.

## The fence signature {#fence-signature}

Two files can share one program only when they compile under the same `options`. The **fence
signature** of a file is the sorted set of its `options` that change the program - everything
except the formatting and lint knobs `NON_FENCE_OPTIONS` in `dastest/file_census.das` (repo root)
lists. An option's value is part of the signature: `auto_inline_functions = false` and `= true`
are two programs, and `gen2 = false` (gen1 syntax) fences although `gen2` itself does not. A
module's own `_`-prefixed option (`_flatten_expand_lerp`) changes what the module compiles and
fences like any other.

A test whose signature differs from the folder's `uncategorized.das` lives in the existing file
with its signature, or starts the fenced uncategorized file of that signature. `REVIEW.das`
requires that file to be named by its signature: the options sorted and joined by `_`, every
value other than true joining its option's name, a `.` in a value spelled `_`:
`uncategorized_persistent_heap.das`, `uncategorized_no_aot_rtti_strict_smart_pointers_false.das`,
`uncategorized_stack_4096.das`, `uncategorized_unit_test_1_23.das`. The plain
`uncategorized.das` carries an empty signature, so any plain test can join it.

Ledgered: a file of one server route's tests takes `options _dasllama_internal` whole when one of
its tests holds the route's answer against the engine fact the route reports.

## Every test states its claim {#test-description}

Every `[test]` in a suite carries `description = "..."`: one sentence stating what the test proves, in
words that are not the function name again. dastest prints it under the test's `--- FAIL` line,
and the census reads it without compiling the file, so the whole annotation sits on
one line. A compile-fail fixture carries its claim as a `//!` line above its first declaration
instead.

## A test's own time budget {#test-timeout}

A test may carry `timeout = seconds`: a test that finishes past it is reported failed, naming
the budget, and the file's limits grow by the same amount - the `--max-file-time` cap the lanes
pass and, in isolated mode (dastest `--isolated-mode`, one subprocess per file), the
`--test-timeout` deadline. One slow test raises its own file's limits, not every file's, which is
what lets slow tests merge into a topic file at all. The value is the suite default, `1200`
(CI's dastest `--timeout`): CI has no per-test or per-file cap of its own and runs several times
slower than a workstation, so a budget measured locally fails there and a budget nobody measured
costs nothing - the annotation marks a slow test, it does not time it.

## Files a test writes {#test-writes}

CI's extended job runs the suite under `daslang` and under `daslang_static` at the same time, in
one checkout, so two runs of the same test file can overlap. A test writes only under
`test_temp_dir()` (`dastest/testing_boost`, repo root), a directory private to its run and
removed when the run ends, or under its own `create_temp_directory` (`daslib/fio`, repo root).
Some tests that put paths of their own directory on a child's command line give the directory a
name with a space: a path such a command leaves unquoted then fails on every box, not only where
the system temp path has a space.

`REVIEW.das` finds a write call in a test file - fio's file and directory calls, a writing
`fopen`, `stbi_write_*`, an image `save` - whose path is built from `get_das_root()` directly,
through a helper that returns such a path, or through a variable or field bound to one, and a
writing `fopen` of a relative literal path. The gate treats the result of any call other than
`get_das_root`, `path_join`, `join_path`, `dir_name`, `string` and the file's own root-path
helpers as a path outside the tree, whatever its arguments name. `--root <dir>` points the gate
at another folder, which the gate's own test in `dastest/review_gate.das` (this folder) uses
to run it over `dastest/_tests_gate_fixture/` and `dastest/_tests_shape_fixture/`.

Ledgered: a test of `jit_tests/jit_artifacts.das` or `jit_tests/jit_cross.das` whose assertions read what a default cache
or a default output path holds writes under the tree on purpose. The DLL-cache test names `.cache/daslang/<namespace>/`:
the default JIT DLL cache names each DLL by a hash of its content and cleans its DLLs only at
that default home - an explicitly set `jit_output_path` turns both off - and its probe script
sits under `test_temp_dir()`, so the namespace (a hash of the script's path) is private to the
run and the test removes that directory when it ends. Such a test starts its `-jit` children
without a module-cache flag for the same reason: the default caches they fill are the subject.
A test of that file that reads no default cache is not ledgered.

Ledgered: a default module-cache record a test's child compile writes in the folder dastest
names in `DAS_MODULE_CACHE_DIR` for the run (`dastest/dastest.das`), one folder in the system
temp folder; a folder a test names itself is not covered. A child started inside a fresh temp
folder is then served the records earlier children and earlier runs wrote instead of compiling
its whole module graph again. Two runs writing there at once are safe: a record's name hashes
the binary stamps, so two builds never share a record, and each write goes to a per-process temp
file renamed into place, so a reader sees a whole record or none.

Ledgered: the two refused-write tests of `fio/fio_file.das` write to `/dev/full`, a device that keeps nothing and
refuses every write, so no two runs share a file through it.

Ledgered: a pass of an external validator. `dastest/check_cache.das` (repo root) records it as an
empty file under `.cache/daslang/checks/` in the tree, named by a hash of the input, the
arguments and the tool, so that the interpreter, JIT and AOT sweeps share one record and a later
run starts no validator for it. Two runs that record the same pass write the same empty file.
The record is the subject of that write, so it stays; the cache's own test points it at
`test_temp_dir()`.

Ledgered: a cubin a CUDA kernel cell compiles. `cubin_cached` (`modules/dasCUDA`) keeps it under
`.cache/daslang/cuda/` in the working directory, named by a hash of the NVRTC and driver versions,
the options and the kernel text, so two runs that compile the same kernel write the same file. The
dasLLAMA runner's prewarm fills that folder ahead of its first child so that no cell's wall pays a
compile, which a cache folder a run would defeat; a test whose subject is the cache itself names
its own folder under `test_temp_dir()`.

## What `test_aot` compiles and runs {#test-aot}

`test_aot` compiles every file, neither marked `options no_aot` nor named `failed_*`, `cant_*`
or `invalid_*`, that an `AOT_*_FILES` variable of `aot/CMakeLists.txt` holds after its filters; a folder `tests/<name>/` that `DAS_AOT_SUITES` lists
is globbed for its top-level `*.das` files, only where no variable already covers it, and a
subfolder's files are compiled only when a variable lists them. It runs every file it compiles unless
`.das_test` skips the file's folder under `--use-aot`, or the build has a sanitizer and
`_DAS_AOT_SWEEP_EXCLUDE` (`CMakeLists.txt`, beside this file) lists the folder. Per-PR CI builds only the subset binary
(`test_aot_subset`: `tests/language` and `tests/optimization`, plus `tests/math` in a fast-math
build and `math_bits/_program.das` in any other, against the few `daslib` modules those need); the full `test_aot` runs in the
nightly and under `preflight --full`. A pull request arms the nightly when it changes a file under
`include/` or `src/` (repo root), carries the `run-nightly` or `nightly-failure` label, closes an
issue so labelled, or says `#nightly` in its body.

The `DAS_AOT_EXT` macro (`CMakeLists.txt`, repo root) drops every compile-fail fixture - a name
starting `failed_`, `cant_` or `invalid_` - from the files it is given, so no fixture is compiled
whatever a variable holds.

So a file stays out of the compile through `options no_aot` in the file, a name starting
`failed_`, `cant_` or `invalid_`, a filter on an `AOT_*_FILES` variable, its place in a subfolder
of a `DAS_AOT_SUITES` folder, or a `tests/<name>/` folder that neither `DAS_AOT_SUITES` nor any
variable covers. A file is compiled
and not run through a `--use-aot` skip of its folder in `.das_test`, or, in a sanitizer build,
through `_DAS_AOT_SWEEP_EXCLUDE`.

## The math bits check {#math-bits}

`math_bits/` holds no `[test]`. `_program.das` computes the functions of `math` over a fixed set of
inputs and writes the bits of the results, a file per function and argument type: the elementary
functions, the roundings, the arithmetic and the geometry of vectors, and the products, the inverse
and the determinant of matrices, the quaternion ones included. A function of one number is also
computed by a plain loop over an array, which a JIT may run several lanes wide, and sums of `mad`, of
products and of `dot` run over whole arrays: a vectorizer that reorders a sum, or rounds one step of
it apart, shows there. The `float3x4` forms have rows for the saved bits of the strict run, and
`look_at` has one that is not saved: on aarch64 it differs where `cross` multiplies a zero by an
infinity (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-covers`, repo root). The saved rows of
`determinant` and `inverse`, built on `cross` too, are a NaN there on aarch64 as well, with the
inputs the program has. `compose`, `decompose` and the quaternion functions have rows too, and
six of those are not saved. `quat_from_euler` of a vector and of three floats, `quat_of_axis_angle`
and `slerped` take a sine of an angle of 2^31 and above with the inputs the program has;
`quat_rotated` and `decomposed_scale` meet the same `cross`. Apart from those inputs and from a
NaN or an infinity, the six give the same bits on x86-64 and on aarch64.
`_compare.das` starts it on one box in the interpreter and in each tier its command line names -
LLVM's JIT, dasAsm's, an AOT binary - and fails on every row whose bits differ; a NaN equals any
other NaN. A process per tier is what a `[test]` cannot give: inside one JIT-compiled test file the
expected value is compiled by the tier under test. The target `run_tests_math_bits`
(`math_bits/CMakeLists.txt`) names the tiers the build has, and `run_build` runs it outside Debug.
Its second command is the strict run (`#math-bits-strict`).
A fast-math build has no such target: there the compiler may reorder the sums of any one tier.

## The strict run of the math bits check {#math-bits-strict}

`_compare.das --strict` runs `_program_strict.das`, the same program under `options strict_math`,
and adds a check no tier of one box can give: the interpreter's rows against `_strict_bits.txt`,
which is the same file on every box. A line of it is a row's name, a hash of all its values and 16
of them; a NaN counts as one NaN. The file holds the rows strict math gives the same bits for
on every box checked, and only those rows are compared. A row joins the file when its bits are the
same on x86-64 and aarch64 - a row at a time, so `tanh` of a vector is there and
`tanh` of a float is not (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-covers`, repo root). `--save` puts
this box's bits into the lines the file has, and writes every row when there is no file; a line
that differs on another box is deleted by hand. In the rows of `sin`, `cos` and `sincos` a value
whose angle is 2^31 or more, an infinity or a NaN counts as zero, in the comparison of the tiers too: strict
math leaves those to the box. The strict run has no AOT tier.

A WebAssembly build has one tier and starts no process, so its lane dumps and compares in runs of
its own: the target `run_web_math_tests` (`web/CMakeLists.txt`, repo root) runs
`tests/math/strict_math.das` under Node, then `_program_strict.das` with a folder of the build
mounted for the rows, then `_compare.das --dumped` over that folder. `_compare.das` finds
its program and `_strict_bits.txt` beside its own file, not under `get_das_root()` (`#web-lane`).
The rows of `hypot` are in the file and are not compared there: the C library of the WebAssembly
build rounds `hypot` of a float another way in the last place.

## What the web lane can read {#web-lane}

The WebAssembly build runs `tests/language` and the strict math checks (`#math-bits-strict`) under
Node with the repo mounted at `/repo`, beside a
das root that holds only the embedded `daslib` and `dastest`. A test finds its own file there,
and a path built from `get_das_root()` names nothing. In `tests/language`, `REVIEW.das` reports a
`compile_file` on such a path in a file with no `"emscripten"` skip, unless the function passes the source with
`set_file_source` - that source is read from memory, so the path names no file to miss.
