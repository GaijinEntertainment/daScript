# tests/language Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`../ARCHITECTURE.md`.

**A diff that adds or changes a test in this folder that reads a file by a path built from
`get_das_root()` skips on `get_running_platform_name() == "emscripten"`, or hands `compile_file`
its source with `set_file_source`.** The WebAssembly CI lane runs this folder, and its das root
does not hold the repo (`../ARCHITECTURE.md#web-lane`). `../REVIEW.das` reports only a
`compile_file` in a file with no emscripten skip anywhere; the reviewer checks every other read.
