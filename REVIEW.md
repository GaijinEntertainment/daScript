# Repository Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `ARCHITECTURE.md`.

**Subfolders of this repository carry their own `REVIEW.md` checklists - a diff applies the
`REVIEW.md` of every folder between this one and each file it changes.**

**A file also answers, by kind, to the checklists the folder walk finds starting from a second
folder: a `.h` or `.inc` header under `include/daScript/` from the folder of the same path under
`src/` (`include/daScript/<dir>/` from `src/<dir>/`, a top-level header from `src/`); a `[test]`
file outside `modules/`, wherever the diff puts it, from `tests/`; a `.cpp` that includes doctest
from `tests-cpp/small/`.**

**A `.das` outside `modules/` whose own `require` lines name modules under exactly one
`modules/<M>/` folder, or a `.cpp` outside `modules/` whose own includes name headers under
exactly one `modules/<M>/` folder, answers to `modules/<M>/REVIEW.md` too, when that file exists.**

**A `[test]` file with a `require` line of its own naming a `cuda/` module - `require cuda/<m>` or
the guarded `require ?cuda cuda/<m>` - wherever the diff puts it, answers to `tests/cuda/REVIEW.md`
too.**

**A diff that adds or changes a routing rule of this checklist that the path of a file or the
text of its own lines decides without resolving a `require` to a folder changes
`utils/internal/review-md/scan.das` to match, in the same change - `routed_paths` for a routing
that starts a folder walk, `routed_checklists` for one that names a single checklist.** Only the
compiler resolves a `require` to a folder.

**A guard on the `dasCUDA` package in a file outside `modules/dasCUDA/` tests for the `cuda`
builtin module through `require ?cuda <target>`, `has_module("cuda")` or
`builtin_module_exists(cuda)`, never through a `cuda/` path.** The `cuda/` files of the package
are on disk in a build configured without it, so a path guard reads that build as having CUDA.

**Weakening `REVIEW.das` (beside this file) is a defect: dropping a check it runs, narrowing
what a check walks, or rewording a finding so it no longer names what failed.**

**A diff that adds or changes a `TOLERATED_SHARED_TWINS` row of `REVIEW.das` (beside this file)
names in its `why` the test compiling the files under its name together, or what keeps other
processes from compiling two of them.** Once a process loads one of these files as
a shared module, a `require` spelled like the one that loaded it but resolving to another of them
is a compile error.

**A diff that makes one process compile two files `TOLERATED_SHARED_TWINS` in `REVIEW.das` (beside
this file) lists under one name - by adding a `require`, direct or through other modules, or a
command that compiles one - renames the module one of them declares, or names that process in the
`why` of a row of that name.**

**A diff that adds a `.cpp` to `LIBDASCRIPT_RUNTIME_SRC` in `CMakeLists.txt` - directly or through
any list it expands - names in the PR description the runtime caller that needs it: a builtin
module's runtime half, a standalone context, a JIT or AOT exe. A `.cpp` with no such caller goes
into `LIBDASCRIPT_COMPILER_SRC` instead.**

**A diff that removes the last runtime caller of a `.cpp` that `LIBDASCRIPT_RUNTIME_SRC` holds,
directly or through any list it expands, so that only the compiler, the interpreter, or a binding
that only compile-time code calls still reaches it, moves that `.cpp` to `LIBDASCRIPT_COMPILER_SRC`
in the same change.** Every runtime source links into every JIT exe, standalone context and `-lib`
library.

**A diff that adds a read of a program option, or changes a read's option name - `find_arg` on
`_options` in daslang, a `get...Option` method on a program's `options` in C++ - adds a test
that sets the option on a script's own `options` line, with no command-line flag for it, and
fails when the read misspells the name.** A misnamed read compiles and silently keeps its
default.
