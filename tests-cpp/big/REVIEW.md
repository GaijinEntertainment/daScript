# tests-cpp/big Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `skills/internal/writing_cpp_tests.md`.

**A diff that adds or changes a test carrying the `big` ctest label - its sources, its labels or its
registration in `CMakeLists.txt` - names in the PR the command that ran it and passed on the
author's machine (`ctest -L big` or the test's own binary) and the pass count it printed.** No
per-PR lane runs a big-labelled test, and `ctest -L big` on a tree configured without the test's
module finds no tests and still exits 0.
