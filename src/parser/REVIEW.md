# Parser Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`src/ARCHITECTURE.md` (repo root). A diff that adds, removes or renames a token in
`ds2_lexer.lpp` or an assignment rule in `ds2_parser.ypp` applies `daslib/REVIEW.md` (repo root)
too.

**A diff that changes what `ds2_parser.ypp` or `ds2_lexer.lpp` accept or reject, other than which
words are reserved, makes `tree-sitter-daslang` (repo root) accept and reject the same, in the same
change.** The editor and the MCP search tools parse with tree-sitter, not bison, so syntax it lacks
is missing from folding, outline and `grep_usage`.

**Weakening `REVIEW.das` (beside this file) is a defect.**
