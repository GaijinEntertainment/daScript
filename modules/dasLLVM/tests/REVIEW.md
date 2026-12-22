# dasLLVM Tests Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE.md` (beside this file), `../ARCHITECTURE.md`.

**A `[test]` file that carries a `require dasllama/...` line of its own answers to
`modules/dasLLAMA/REVIEW.md` as well.**

**A diff that adds a `[test]` anywhere under `modules/dasLLVM/` puts it in an existing file of
this folder that holds tests of the same topic, or in `uncategorized.das`, never in a new file.**

**A `[test]` a diff adds or changes that builds an executable or a library, spawns a child
daslang, or runs the tuner carries `timeout = 1200`.**

**Weakening the `check_test_shape` call in `REVIEW.das` (beside this file) - removing it, raising
its `cap` argument, or passing `tests_only = true` - is a defect.**

In every rule below, a diff changes a test when it changes the test's body, a helper it calls or a
fixture it uses.

**A test a diff adds or changes never creates, overwrites, or deletes a git-tracked path - it works
on a temp copy it makes itself.**

**A test a diff adds or changes that writes - through its own filesystem calls, not a child
process's and not the JIT cache an in-process JIT run writes - writes only under `test_temp_dir()`
(`dastest/testing_boost`, repo root), which is this process's own and which dastest removes when the
run ends, or to paths it created uniquely for this process (a temp file or a temp directory), and
removes those** - two runs at once collide on a shared path under `build/` (repo root).

**A test a diff adds or changes that deletes a directory recursively deletes only a directory it
created itself, or the folder `round_cache_folder` (`_llvm_cache_common.das`) returns for a script
it copied into such a directory.** A failed in-process JIT run returns an empty `output_path`, and
`dir_name` of an empty path can be the working directory.

**A test a diff adds or changes that spawns a daslang child keeps inside a directory `<dir>` the test
created uniquely for this process every path the child writes outside the module-cache folder dastest
names in `DAS_MODULE_CACHE_DIR`.** A working directory inside `<dir>` is enough for both caches. From
any other, `-no-module-cache`, `-module-cache <dir>/...` or a `DAS_MODULE_CACHE_DIR` in `<dir>` covers
the front-end cache; `-jit-no-cache`, `-output <dir>/...` for a `-jit` run, or `--jit-obj-cache=0` for
an `-exe` build with `--jit-split-modules` covers the JIT cache. A `DAS_JIT_MANIFEST` the test sets
names a folder in `<dir>`.

**A test a diff adds or changes whose child compiles through the front-end module cache - any child
but a `-compile-only`, `-documentation`, debugger or AOT run - and asserts a line a macro
prints at compile time, or its absence, spawns that child with `-no-module-cache`; a test that
checks the cache itself spawns it with `-module-cache` naming its own temp file, or
`DAS_MODULE_CACHE_DIR` naming its own temp folder, never with `-no-module-cache`.** A cache hit
runs no macro, so that line prints only on a cold cache
(`../ARCHITECTURE.md#macro-line-cache-replay`).

**Weakening `llvm_env_registry.das` (beside this file) is a defect** - dropping a scan, narrowing
its `STRICT_ROOTS`, or widening its `SKIP_FILES` weakens it.

**Weakening `llvm_tune_manifest.das` (beside this file) is a defect** - deleting a `[test]`, or
dropping or loosening an assertion weakens it.

**A test a diff adds or changes that searches the text of the LLVM IR the JIT emits matches an
instruction by its opcode and flags (`fmul reassoc`), never by a numbered register (`%12`).** The
numbering shifts with any unrelated change to the emitted function.

**A `[test]` a diff adds or changes that compares the JIT's result with the interpreter's for an
operation that answers a float or a float vector also asserts both answer NaN in the same lanes.** A
clamp or a conversion written with ordered compares turns a NaN lane into a number, and an accuracy
bound reads that as success.
