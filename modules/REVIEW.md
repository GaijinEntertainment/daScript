# Modules Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.**

**Some module folders carry their own `REVIEW.md`; a diff applies the `REVIEW.md` of every folder
between this one and each file it changes.**

**A `.das` or `.cpp` under this folder but outside `modules/<M>/` that generates the C++ binding of
a module registered under `modules/<M>/` answers to `modules/<M>/REVIEW.md` too.**

**A `.das` under this folder but outside `modules/<M>/` that requires at least one module outside
`daslib/`, every such module registered under that one `modules/<M>/`, answers to
`modules/<M>/REVIEW.md` too - except a file under `modules/dasLLAMA_LLM/`, which never answers to
`modules/dasLLAMA/REVIEW.md` or a checklist that one routes to.**

**A `[test]` file under `modules/<M>/`, wherever the diff puts it there, answers to
`modules/<M>/tests/REVIEW.md` when that checklist exists, and to `tests/REVIEW.md` (repo root) when
it does not.**

**A diff that changes a `.das` file that declares a kernel, or a `.das` file such a file
requires - directly or through other requires - applies `REVIEW_SHADER_EMITTERS.md` too.** A
kernel here is a function that carries an annotation whose name ends in `_kernel` or `_shader`,
where a module under this folder registers that annotation.

**A diff that changes a `.das` under this folder that the full `test_aot` binary compiles, and
that is not marked `options no_aot`, names in the PR body the run that showed that binary pass on
the diff's head commit: `utils/internal/preflight/main.das` (repo root) run with `--full` in a
build configured with `DAS_LLVM_DISABLED=OFF`, a `--target run_tests_aot` build so configured, or
a link to a `.github/workflows/nightly.yml` (repo root) run whose Nightly Tests step passed.** The
full `test_aot` binary compiles every file `tests/aot/CMakeLists.txt` (repo root) feeds to the
`test_aot` target with dasLLVM enabled, directly or through a module's `*_AOT_FILES` list, and
every file such a file requires, directly or through other requires. Per-PR CI builds a smaller
AOT subset instead.

**A diff that links an in-tree module into the CMake target of a C++ module whose
`initDependencies` is hand-written calls `Module::require` with the linked module's registered
name in that `initDependencies`, and calls `initDependencies()` on the module that call returns,
in the same change.** A module no other module requires is left unloaded, so the linking
module's next load fails on the missing sibling.

**A diff that makes a `dasClangBind`-generated binding depend on another in-tree module declares
that dependency in the module's binder - the `bind_*.das` that generates the module's binding -
`require_modules` when the binding uses the other module's types, `require_load_modules` when
only the shared library links against the other's - never by hand in the generated file.** The
binder regenerates that file, and it emits `initDependencies` from those two lists.

**A diff that hand-binds a function in a module's own C++ - a function the `bind_*.das` that
generates the module's binding would otherwise generate - makes that binder's `skip_function`
override return true for the function, and deletes the function's generated registration from
the module's `src/`, in the same change.** Otherwise the generated registration sits beside the
hand-bound one and the module registers the name twice.

**A diff that weakens the test-shape check in `REVIEW.das` (beside this file) - its
`check_test_shape` call over every folder in `TEST_ROOTS` - is a defect.**
