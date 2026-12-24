# src Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `ARCHITECTURE.md`.

**A file whose subfolder carries its own `REVIEW.md` answers to that checklist too.**

**C++ a diff adds or changes here that compiles on Windows never passes a `char *` path that is not
a string literal to a C runtime, C++ library (`std::ofstream`, `std::filesystem::path`) or OS call
that `REVIEW.das` (beside this file) does not report - use the UTF-8 file API in
`include/daScript/misc/sysos.h` instead.** On Windows such a call, a Win32 `...A` function included,
reads it in the ANSI codepage.

**A diff that adds or changes a `NARROW_PATH_FILES` row of `REVIEW.das` (beside this file) names
in its `why` the platforms that compile the file's narrow calls - C runtime or OS calls that take
a `char *` file path - and a row whose `why` lists Windows among the compiling platforms is a
defect: those calls move to the UTF-8 file API in `include/daScript/misc/sysos.h` instead.**

**A diff that changes `REVIEW.das` (beside this file) keeps it reporting every narrow call - a C
runtime or OS call that takes a `char *` file path - it reported before in each file the changed
`REVIEW.das` leaves without a `NARROW_PATH_FILES` row, each finding naming the call and the API
to use.**

**A diff after which the compile rejects source it accepted before bumps
`AstSerializer::getVersion()` (`include/daScript/ast/ast_serializer.h`, repo root) in the same
change - a new builtin function or overload is such a diff, since a call to a user function of the
same name and argument types then matches both.** A cached module skips the compile, so without
the bump a rebuilt `daslang` serves what the old compile accepted.

**A diff after which the compile leaves a different AST for unchanged source - a node, name, type or
flag that `AstSerializer` writes and that any compile pass now adds, removes or changes - bumps
`AstSerializer::getVersion()` (`include/daScript/ast/ast_serializer.h`, repo root) in the same
change.** A cached module skips the compile, so without the bump a rebuilt `daslang` serves what the
old compile produced.

**A diff that adds an object with static storage duration that code writes after the object's own
initializer and the global constructors have run makes it a `thread_local`, a field reached through
`daScriptEnvironment`, a lock, an atomic, or an object read and written only under one named lock
(`ARCHITECTURE.md#static-storage-homes`).**

**A diff that adds or changes a statement that reads or writes an existing object with static storage
duration, one that code writes after its own initializer and the global constructors have run, moves
the object into one of those homes when it has none, in the same change.**

**A diff that changes which text a grammar (`parser/ds2_parser.ypp`, `parser/ds_parser.ypp`), a
lexer (`parser/ds2_lexer.lpp`, `parser/ds_lexer.lpp`) or the source-text collector `scanRequires`
(`ast/ast_parse.cpp`) reads as a `require` makes the grammars and the collector accept the same
text, in the same change (`ARCHITECTURE.md#require-sites`).**

**A diff that changes how a require guard is evaluated - the `?m` in `require ?m x`, or the guard a
member of a `require [group]` carries - makes the same change in all three evaluators, in the same
change: the collector `scanRequires` (`ast/ast_parse.cpp`), the parser's `ast_requireGuardAvailable`
(`parser/parser_impl.cpp`), and the member walk `moduleGroupMemberAvailable`
(`builtin/module_builtin_rtti.cpp`) (`ARCHITECTURE.md#require-sites`).**

**A diff that adds or changes an `addExtern*` call under `builtin/`, or the signature of a
function such a call binds, wherever it is declared, states in the PR description that
`builtin/REVIEW.das` ran on a binary built from the diff** - the bind-flavor scan in
`builtin/review_nttp.das` reads the binds compiled into the running binary, so an older binary
passes binds the diff broke.
