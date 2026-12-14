# tree-sitter-daslang Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `CLAUDE.md`.

**A diff that makes `grammar.js` or `src/scanner.c` accept input it rejected adds a
`test/corpus/` case that parses that input, in the same change.**

**A diff that changes the tree `grammar.js` or `src/scanner.c` builds for accepted input adds a
`test/corpus/` case pinning the new tree.**

**A diff that makes `grammar.js` or `src/scanner.c` reject input it accepted adds an `:error`
case of that input to `test/corpus/errors.txt`.**

**A diff adding a keyword, token or production to `grammar.js` or `src/scanner.c` adds a
`CanarySection` using it in `modules/dasImgui/tests/test_text_tree_sitter.das` (repo root).**
