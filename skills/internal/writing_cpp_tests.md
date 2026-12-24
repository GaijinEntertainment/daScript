# Writing C++ tests for daslang

Companion to `skills/writing_tests.md` (which covers `.das` tests under `tests/`). Read BEFORE writing or editing any C++ test under `tests-cpp/`.

C++ tests live under `tests-cpp/`, use [doctest](https://github.com/doctest/doctest) (vendored in `tests-cpp/3rdparty/doctest/`), and are wired into `ninja test` / `ctest`.

## Layout & where things go

```
tests-cpp/
  CMakeLists.txt              entry point - top-level CMakeLists.txt has ONE line: add_subdirectory(tests-cpp)
  3rdparty/doctest/           vendored single-header doctest + cmake helpers (MIT/BSD-3)
  doctest_main.cpp            owns DOCTEST_CONFIG_IMPLEMENT, Module::Initialize/Shutdown, suite-end leak verification
  small/
    test_*.cpp                drop-in doctest tests; globbed into the single `tests-cpp-small` exe
    test_*.das                companion fixtures next to their .cpp (loaded via getDasRoot() + "/tests-cpp/small/...")
  big/
    <name>/
      CMakeLists.txt          auto-picked-up via glob; one or more standalone exes per dir
      *.cpp                   custom int main(), custom deps, custom link variants
```

**Companion `.das` fixtures live next to their `.cpp`** - never under `tests/` (that's dastest territory; mixing forces dastest-side maintenance for non-dastest files).

## Adding a small test (golden path)

Create `tests-cpp/small/test_my_feature.cpp`:

```cpp
#include <doctest/doctest.h>
#include "daScript/daScript.h"
using namespace das;

TEST_CASE("my feature does X") {
    CHECK(1 + 1 == 2);
}
```

Optionally drop `tests-cpp/small/test_my_feature.das` next to it; load via `getDasRoot() + "/tests-cpp/small/test_my_feature.das"`.

Rebuild - `cmake --build build`. The new test appears in `ctest -N` automatically; the glob needs no CMake edit. A test that must be compiled differently from the rest of the exe - a per-source flag such as the fast-math one on `test_isnan_fastmath.cpp` - adds its `set_source_files_properties` line to `tests-cpp/CMakeLists.txt`, and its TU `#error`s when built without the flag, so a moved or renamed file cannot silently build the ordinary way and stay green.

**Don't include doctest with `DOCTEST_CONFIG_IMPLEMENT`** - that's owned exclusively by `doctest_main.cpp`. Including the header without that macro is the right pattern for every other TU.

## Adding a big test

A "big" test is anything the single doctest exe can't host: a custom `int main()` (C++ or C), custom link deps, multiple link variants (static + dynamic), or no compiled source at all - `big/style_lint/` is just a `CMakeLists.txt` that registers ctest entries running a daslang script with a `PASS_REGULAR_EXPRESSION`. What makes it "big" is owning its own CMakeLists. The ctest LABEL, not the folder, decides which lane runs it: the default is `LABELS "big"` with `add_dependencies(test-big <exe>)`. A dir that must run on every PR carries `LABELS "small"` with `add_dependencies(test-small <exe>)` instead, so the local small run builds it; a dir whose tests only run `${CMAKE_COMMAND}` or `${CMAKE_CTEST_COMMAND}` and that declares no target builds nothing and wires nothing (`big/dashv_patch_libhv/`). Ledgered small-labelled dir: `big/vecmath_backend/` - its scalar arm compiles vecmath with a different `vec4f` than libDaScript was built with, so it cannot link libDaScript and cannot join the small glob exe. The canonical C++ example is `tests-cpp/big/concurrent_init/` - it has a thread-startup-barrier harness and is built as both `test_concurrent_init` (static) and `test_concurrent_init_dyn` (dynamic).

To add one:

```sh
mkdir tests-cpp/big/my_stress_test
# write CMakeLists.txt + sources, using big/concurrent_init/CMakeLists.txt as a template
```

The CMakeLists ends with:

```cmake
add_test(NAME my_stress_test COMMAND my_stress_test
         WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
set_tests_properties(my_stress_test PROPERTIES LABELS "big")
add_dependencies(test-big my_stress_test)
```

Big tests that are C++ executables **don't include doctest** - they keep their own `int main()` returning 0/1 to ctest.

**A big test's `int main()` owns its module lifetime** - nothing runs `doctest_main.cpp` for it. An exe that resolves modules through the registry calls `Module::Initialize()` / `Module::Shutdown()` itself. An exe whose only context comes from a generated standalone AOT constructor calls neither: a context that reaches no C++ module beyond the builtin one consults no registry (example: `big/standalone_ctx/test_standalone_ctx.cpp`), and one that does registers what it links itself and shuts it down when the last context is destroyed (example: `examples/standalone/06_full_runtime/`, which doubles as a small-lane test; `big/standalone_ctx/test_standalone_modules.cpp` puts two such contexts in one binary). A test that registered the builtin module - `NEED_ALL_DEFAULT_MODULES` or `NEED_MODULE(Module_BuiltIn)` - owns the registry: it registers every module the context links and calls `Module::Initialize()` before constructing it; a module it missed stops the program at construction, by name (`standalone_modules_host_partial` pins that as a `WILL_FAIL` test).

**A big test that starts many threads sizes itself to the address space.** `big/concurrent_init` runs 64 threads when pointers are 32-bit and 128 otherwise: each thread holds a full default-module set, about 12 MB, and a 32-bit Windows process has 2 GB of address space, so 128 threads peak at 1.6 GB and the process aborts with `0xC0000409` when a late round runs out.

A big-labelled test runs in CI only on the nightly and on a manual full-workflow run (`ctest -L big -E memory_model_4gb` on the Release cells); every per-PR ctest is `-L small`. Run `ctest -L big` locally before pushing one and say so in the PR (`tests-cpp/big/REVIEW.md`).

## Doctest assertion cheat sheet

| Macro | Behavior |
|---|---|
| `CHECK(cond)` | Non-fatal; test continues on failure |
| `REQUIRE(cond)` | Fatal; test stops on failure |
| `CHECK_FALSE(cond)` / `REQUIRE_FALSE(cond)` | Negated form |
| `CHECK_MESSAGE(cond, "msg")` | Adds a context message on failure |
| `CHECK_EQ(a, b)` / `CHECK_NE(a, b)` / `CHECK_LT` / `CHECK_LE` / `CHECK_GT` / `CHECK_GE` | Comparison helpers - better failure messages than `CHECK(a == b)` because doctest stringifies both sides |
| `CHECK_THROWS(expr)` / `CHECK_NOTHROW(expr)` | Exception assertions |
| `MESSAGE("...")` / `INFO("...")` | Log without checking |

**Bit-fields must be wrapped in `bool(...)`** - doctest's expression decomposition binds operands by reference, and C++ forbids binding a reference to a bit-field. `CHECK(t->ref)` on a `TypeDecl` flag compiles on MSVC but fails on clang/gcc ("non-const reference cannot bind to bit-field") - Release CI on Windows won't catch it, every other lane goes red. Write `CHECK(bool(t->ref))` / `CHECK_FALSE(bool(t->constant))`.

## TEST_CASE / SUBCASE pattern

One `TEST_CASE` per logical scenario. `SUBCASE`s for variations sharing setup. Each SUBCASE re-runs the TEST_CASE body from the top - so per-subcase fresh `Context`/state is automatic, at the cost of re-running setup per subcase (5 subcases = 5 `compileDaScript` calls).

```cpp
TEST_CASE("compile + run my script") {
    auto program = compileDaScript(...);   // runs once per SUBCASE
    Context ctx(...);
    REQUIRE(program->simulate(ctx, tout));

    SUBCASE("path A") { /* uses fresh ctx */ }
    SUBCASE("path B") { /* uses fresh ctx */ }
}
```

Don't try to share a `Context` across `TEST_CASE`s - modules can survive (they're process-global), but Context-level state will leak between tests and the leak guard will catch it.

See `tests-cpp/small/test_run_with_catch_clear.cpp` for a multi-subcase example.

## Environment & init (what's free, what's yours)

- `Module::Initialize()` runs **once** in `doctest_main.cpp` before any TEST_CASE. Don't call it again.
- `NEED_*` macros also live in `doctest_main.cpp::main()`. Don't add them at file scope - they're statement-form (expand to expression statements + a brace block) and won't compile there. If you need a non-default module, add the `NEED_MODULE(...)` line to `doctest_main.cpp`.
- YOU own `compileDaScript`, `Context` creation, and `simulate` in your TEST_CASE body.

## Leak detection (automatic, will fail your test)

The framework auto-checks these counters at the suite-end of every test process:

1. **gc_node count** - AST nodes (TypeDecl, Expression, Function, etc.) tracked by gc_node. Thread-local: only the suite-runner thread's root is sampled, so gc_nodes leaked on a worker thread that isn't joined-and-collected before the test ends are invisible to this check.
2. **JobQue / Channel / LockBox / Stream / Feature count** - anything in the `JobStatus` tracking list.
3. **Module-registered handle count** - sum of every `HandleRegistry<T>::live_count()` across every module that registered via `addHandleAnnotation<T>` (HV resources, dasSQLITE statements, etc.). Picked up automatically - no per-module wiring.

When run via ctest, each TEST_CASE is invoked in its own process (`bin/tests-cpp-small --test-case="..."`), so the suite-end check fires per-TEST_CASE and ctest attributes the failure to the right test name. When run directly (`bin/tests-cpp-small`), all tests share one process and the suite-end check reports cumulative state.

Implications when writing a test:
- Don't forget to clean up AST nodes you build in C++.
- Close any `Channel`/`LockBox`/`Feature`/`JobStatus` you create.
- Free any `HandleRegistry<T>` handles you `acquire`.

If a leak shows up that you believe is a false positive: suspect lazy initialization (JIT/RTTI growth on first use). The fix is usually to "warm up" once at suite start, not to disable the check.

## Running tests

| Command | What it does |
|---|---|
| `ninja test` (or bare `ctest` from build dir) | **Everything** - small *and* big. |
| `ninja test-small` (or `ctest -L small`) | Small tests only - this is what CI runs. |
| `ninja test-big` (or `ctest -L big`) | Big tests only. |
| `ctest -R "my feature"` | Single test by name regex. |
| `ctest -V` | Verbose; shows full output and per-test leak attribution. |
| `bin/tests-cpp-small --test-case="*my feature*"` | Direct binary, doctest filter syntax (also `--list-test-cases`). |

VSCode integration: install `matepek.vscode-catch2-test-adapter`, point at `build/`. Per-`TEST_CASE` Run/Debug gutter icons appear in the editor; subcase nesting in the Test Explorer panel.

## Sanitizers

Build with `-DDAS_USE_SANITIZER=address` (or `undefined`/`ubsan`, `thread`/`tsan`) in the `cmake` step. CI runs Linux **Release** x86-64 sanitizer lanes - ASAN, TSAN and UBSAN - in the nightly, which a PR that changes a file under `include/` or `src/` also runs; each lane runs dastest over `tests/`, both ctest groups, and `test_aot` over `tests/` without the folders that test the compiler and the tools (`_DAS_AOT_SWEEP_EXCLUDE` in `tests/CMakeLists.txt`). Release keeps walltime in budget; Debug + ASAN was prohibitive. If your test fails under a sanitizer, fix the sanitizer error - don't disable.

## Common gotchas

- `getDasRoot()` derives the root at runtime from the test executable's own path (it walks up past `bin/` / `bin/<config>/`), falling back to `"."` if the exe is not under a `bin` dir. It is not a configure-time constant - moving the binary moves the root. All `.das` fixture loads should use `getDasRoot() + "/tests-cpp/..."`, and tests must therefore run with the repo layout intact, which is why every `add_test` sets `WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}`.
- The doctest header is large (~7000 lines). Don't include it in non-test code.
