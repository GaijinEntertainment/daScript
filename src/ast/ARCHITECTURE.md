# src/ast - the front end's AST

Contract: `ARCHITECTURE_COMMON.md` (repo root). This document carries the mechanisms of this folder that a
rule cites; `ARCHITECTURE_INFER.md` the inference mechanisms code cites, `ARCHITECTURE_BUILT.md` host-built
programs, `ARCHITECTURE_GC.md` gc roots, `ARCHITECTURE_SHARED.md` shared-module promotion,
`ARCHITECTURE_MODULE_SCAN.md` the module scan and the descriptor manifest, `ARCHITECTURE_INLINE.md` the
inliner's splices, `ARCHITECTURE_INLINE_PASS.md` its pass over a program, `ARCHITECTURE_LIBRARIES.md` which
library a source links into, `ARCHITECTURE_LOOP_SOURCE.md` a value made in a loop header, a call argument or
a move, `ARCHITECTURE_ALIASING.md` in-place builds, reads of their target and locals a call may point at,
`ARCHITECTURE_COMPILE_MODULES.md` compiling the required modules, `ARCHITECTURE_TEMP_STRINGS.md` which call
is a temporary string site, `ARCHITECTURE_LITERAL_MOVE.md` a literal or comprehension element that moves its
source, `ARCHITECTURE_STATIC_MEMBERS.md` a static member reached through its type, `ARCHITECTURE_SIMULATE.md`
who builds a function's code, when a macro heap is collected, `ARCHITECTURE_CLOSURES.md` closure blocks and
the literals made from them, `ARCHITECTURE_SEMANTIC_HASH.md` the hash of a type's data,
`ARCHITECTURE_STRICT_MATH.md` what `options strict_math` reaches and covers, `ARCHITECTURE_STRUCT_FUNCTIONS.md`
finding a struct's `finalize` and `clone`; the rest: `skills/internal/cpp_codebase_notes.md` (repo-only).

## Returned locals captured by blocks or heap literals {#return-local-storage}

`VarCMRes` can alias a returned local to the caller's result buffer. That storage is addressed
through the current context's `abiCMRES`. A heap-mode array literal temporarily redirects
`abiCMRES` to its element buffer. A block invoked by another function can run with that function's
result buffer; its captured stack frame does not restore the defining function's `abiCMRES`.
Locals referenced inside either shape therefore retain stack storage and are copied or moved on
return. The check covers both reads and writes, including references nested in another block. The
variable of a `for` loop keeps its storage too: the loop writes it there.

## The module-cache read in `trySerializeProgramModule` (`ast_parse.cpp`) {#module-cache-read}

The front end parses modules in require order. When a module cache is installed
(`ModuleFileCache`), each module first tries `trySerializeProgramModule`. The reader stands at
the next record and checks that the record names this file, that the size and content hash of
the bytes the compile's `FileAccess` serves for that name match (never a stat, so a file that is
not on disk under that name is covered, and identical rewrites serve).
The header also stamps every textual include through that same access. Its include count is
bounded before allocation, and served records retain those stamps for writeback. A changed or
missing include cuts off the stream. The reader checks that every compile-time input the
record's macros pinned (`add_module_cache_dependency` - a file's bytes, an environment
variable's value under `env:NAME`, a command-line flag's occurrences under `arg:--flag`; and the
builtin module's presence under `module:NAME`, which the `builtin_module_exists` fold pins
itself, so a build that gains or loses a witness module refuses the record a compile folded
under the other answer; `ARCHITECTURE_SHARED.md#shared-promotion` says when a promoted module
counts as present) still has the same content. A
match deserializes the module and counts it as served; the module object is a `ModuleDas`, the
class the parser builds, because the AOT emitter asks each module whether it can be AOT'd and a
plain `Module` answers no. A served module's file record carries the file's name and length,
not its text; the reader resolves the name through the compile's `FileAccess` - the file system,
`.das_project` hook or in-memory access a parse would have gone through - and every line
reference in the module points at the object the access returns, source included, so a lint
reading a `nolint:` marker or an error printing a source line sees the bytes the access serves.
The module takes its own file from the access the way a parse leaves it (`letGoOfFileInfo`);
a name the access cannot produce keeps the record's source-less object. The record also carries
the `CodeOfPolicies` of the compile that wrote it, and a record whose policies differ from the
reading compile's is never served - a lint compile and a run compile of one graph never share a
record. The mismatch fails the record the way damage does, reparsed in place rather than cutting
the stream (damage landing on the policy bytes must not cut it either), and the writeback that
repairs it carries the new policies. The record header also carries the text collector's
answer for the file when the record was written (`collectRequireNames` over `getAllRequire`,
guards and groups already applied, names sorted), and the reader runs the same collector over the
file it is about to serve and compares: a member a group gained or a guard a build flipped changes
a module's dependencies without touching its bytes, and a record served then would carry the old
dependency set. Both sides are one function, so a require only the walk knows - a host's
`parseCustomRequire` - compares equal to itself instead of cutting the stream on every warm read.
That mismatch is a cutoff (`require set changed`), since the modules after it may have moved too.
The header also carries every require the parser declared - module and `public` - and the
reader asks the compile's `canBeRequired` about each for the record's file before it serves: the
collector misses a require a comment hides (`require/*c*/m`, `require m /*c*/public`), and a
served module skips the parser that asks. A refusal is a cutoff; the module reparses and the
parser reports it. The parser, like the scan, names the parsed file - never a `#line` directive's.
The first mismatch is the cutoff: the reader marks the stream failed, the
module and everything after it parse from source, and the writer rewrites the whole file - the
served records re-serialized from the modules the reader restored, then the freshly parsed
ones. A record whose header matched but whose payload fails to deserialize reparses in place,
without cutting the stream, whenever the record carries a usable payload length.
A record that fails to write leaves the compiled program as it is - only a failed read marks the
program failed. The writer warns (gated like the read's lines) and `ModuleFileCache::finish`
writes no file, since the stream stops inside the failed record; the next run finds the cache it
found before.

A served module replays what its own init registered - the macro classes a `[call_macro]` or
`[reader_macro]` annotation adds through the module's init function come back when the record
re-instantiates its macro program. It also replays a function the compile registered into the
module, when the annotation that registered it can do so again from the function it sits on.
`registeredFunction` (`FunctionAnnotation`, `ast.h`) answers the function an annotation
registered for the function it sits on, and `replayRegistration` registers it again. The
`[extern]` binder answers with the function's proxy, the function every call site is retargeted
to, so a module of `[extern]` functions is served. A proxy is a C++ function object the record
cannot carry: after the module's functions the record lists each registration - the function,
which of its annotations made it, and the node number of what it registered - and the module's
own code refers to a registered function by that number. The reader replays each listed
registration once the module's functions are read and gives the number to the function the
replay made. A registration that does not replay fails the record, which reparses in place.
A module that holds a registered function none of its annotations answers for carries the mark
described next: an entry script drops its unused functions, an `[extern]` declaration among
them since every call goes to the proxy, and keeps the proxy.

A registration no annotation replays is a mark on the module instead: an annotation's `apply`,
running in another module's macro context, that calls `add_call_macro` (or any other
`add_*_macro` / `add_*_annotation`) on `compiling_module()`. The registering site marks the
compiling module (`Module::registersAtCompile` - the adapters set it when the target has no macro
context yet, which is what a module being compiled looks like), the writer marks a module that
holds a registered function no annotation answers for, and the record header carries the
mark. A marked record is never served: it reparses in
place, the records after it still serve, and the cache is not rewritten for it; a marked record
whose length word cannot skip it cuts the stream like a changed file. The writer gives a marked
record its header and a one-byte payload in place of the module: nothing reads that payload, and
the module's own would name what only its compile registered - a generic's body is stored
uninferred, so a call macro registered into the module survives there as an `ExprCallMacro`, a
reference the payload cannot carry. Serving it would leave any
module parsed from source against it - after a cutoff in the same read, or in a later compile of
the same process once a `shared` module is promoted - without the registrations, and its call
sites would fail to resolve.

A builtin module's embedded source (`compileBuiltinModule`, the `unit_test.das` of `UnitTest`)
compiles with the stream hidden: its program is never read from or written to the cache. That
compile runs inside the module's constructor, and every record pins each builtin module it
references by the module's cumulative hash, a sum over the functions, globals and types it
binds. With the stream visible the embedded program would be a record like any other,
written by a cold run and served by a warm one, and the module's hash would then differ between the
two kinds of run - so every record naming the module would fail its read on the other kind, the
entry program's included, and the hash-drift resume would reparse each of them on every start.

Every diagnostic the read prints - a record for another file, a changed file, a changed
dependency, changed policies, a truncated or version-mismatched stream, a failed payload, a
reparse in place - is
gated on the serializer's `quietCache`. The host sets that flag for the default cache, which is
on unasked for an ordinary run; ungated, each of those lines would be output every user sees on
an ordinary edit. An explicit `-module-cache` leaves the flag off, so those runs get the lines
together with the host's verdict.

A served record's time splits three ways: the decode, the finalize (`finalizeModule` -
annotations, macro-module re-simulation, `gc_collect`) and the setup `Program::serialize` runs
after the stream (symbol marking, stack allocation). The serializer accumulates the last two over
every program it read, das reading them back through `ast_serializer_finalize_usec` and
`ast_serializer_setup_usec`, and the decode is the read minus both; `-log-compile-time`'s cache
line prints decode against finalize, with the macro simulate named inside finalize.

## A compile nested in a compile (`CompileEnvScope`, `ast_parse.cpp`) {#nested-compile}

A macro, a simulate macro or an `[init]` can start a compile while another program is bound to
the environment: `compile`, `compile_file`, `make_program`, `make_module`, `make_main_module`.
Every compile entry (`compileDaScript`, `requireDefaultModules`, `buildDaScriptModule`) holds the
bound program in a scope object and puts it back on every exit, an unwind included. The compile
log and the compiling file and module names are the program's own, so they come back with it, and
a simulate macro of the outer program that runs after the nested compile finds its program bound.
The symbol state the nested compile's passes compute lives on its own `Program`
(`#program-scoped-symbol-state`), so the outer program's is untouched.

Every macro context carries a context mutex from its creation (`makeMacroModule`), because
`invoke_in_context` locks its target and a mutex created at the first call would be created
twice by two callers.

## The file access a program holds (`Program::access`) {#program-access}

A program holds the file access it was compiled through: `parseDaScriptEx` sets it for a parse,
and `deserialize_program`'s access argument for a program a reader restores, since a stream
carries none. `get_jit_driver`, a module group's member guard and a `.das_project` access
(`ModuleFileAccess`, `ast_file_access.cpp`) read it.

## Program-scoped symbol state (`ast.h`, `ast_export.cpp`, `ast_link.cpp`, `ast_allocate_stack.cpp`) {#program-scoped-symbol-state}

Whether a program uses a function or a global, and the slot each holds in that program's
context, are decided per program - the symbol-use pass (`markSymbolUse` and its variants,
`ast_export.cpp`) walks the whole library from the program's roots, and `linkProgram`
(`ast_link.cpp`), the first step of `Program::simulate`, numbers what it marked;
`markFunctionDependencies`, which `collect_dependencies` runs for a macro, walks
one function's closure only, refreshing the use-edges it reaches and leaving the rest of the
program's symbol state as it found it - while the `Function` and `Variable` objects of a shared module are one instance
for every program in the process. The state therefore lives on `Program`, one record per object:
`functionStates` maps a function to its `FunctionSymbolState`, `variableStates` a global to its
`VariableSymbolState`, read through `isUsed` and `indexOf` and written through `setUsed` and
`setIndex`; `clearSymbolUse` drops every use flag and `clearIndices` every slot.
An index is `-1` for an object the link keeps no record of, `-2` for one it saw and found
unused, and the context slot otherwise. The link keeps no record of an object it never saw, nor
of a builtin function: a builtin never takes a slot, a library holds thousands of them, and a
record for each would sit in every program's table. The constant folder is the one reader that
tells `-1` from the rest, and it asks only about calls to non-builtin functions. Simulate reads
the tables through `context.thisProgram`, and das code through the `ast` module's `is_used`,
`function_index` and `variable_index`, each taking the program - a null program there is a
holder nobody filled and throws, never an answer. `Program::simulate` binds itself to the
context it fills, and clears the binding at the end when the `rtti` option is off; a macro
context's binding is cleared after its simulate whatever the option, since the context lives in
the module for the process while its program is a temporary. A context that simulates an
expression outside that call takes the compiling program from the bound environment instead:
`eval_single_expression` sets it on the context it makes, and on a caller's context only when
that context has none, putting back what was there. A context that still has no program answers
-1 for every function and variable (`programIndexOf`, `ast_simulate.cpp`) - with no tables to
read, nothing is used and nothing holds a slot. The index tables are per link: `linkProgram`
clears both before numbering, so -1 means this link keeps no record of the object, and a
folding round's slots do not survive into the final pass. A compile nested inside another - a
macro calling `compile` (`#nested-compile`), the folding program - fills its own tables
and leaves the outer program's answers standing. The stream a module-cache record carries has
no flag, slot or hash: the reading program recomputes them. Three per-compile
values still live on the objects: `Variable::stackTop` and `Function::totalStackSize` /
`totalGenLabel`, which `allocateStack` writes and the same program's simulate reads before any
nested compile can run. The JIT's selection - which functions of a program a DLL holds - is a
flag of the same record, read through `is_jit_selected` and written through
`set_jit_selected` / `clear_jit_selection`; `Function::requestJit` is the `[jit]` annotation
only, an author's request the selection reads and never writes. A fourth table,
`usedTypeNameModules`, holds every other module one of whose types - a structure, an enumeration, a
handled or distinct type, a typedef - the program's own module wrote as a type. The typed tree can lose the
name: a `typeinfo` folds to a constant, a `static_if` branch that is not taken is dropped, and a
constructor call through an alias keeps nothing of the module the alias came from. So
`Program::makeTypeDeclaration`, through which the parser resolves a name written as a type, records the module.
Inference asks through `lookupTypeDeclaration`, which records nothing: a call's name may be a function's
that a type of another module shares. It records (`recordTypeNames`) once it rewrites the call into a
constructor of the type. `is_type_name_used` reads the table; an enumeration or bitfield named only in front of a value (`E.one`) and a parent
class resolve elsewhere and record nothing; the module-cache record
carries the table, since a served program never runs that lookup. For an alias the module recorded is the
one the lookup found the alias in, never the alias type's own module pointer, which a typedef
restored from the cache does not carry, and two modules declaring the same alias of one type
are both recorded. A name inference looks up from
another module's scope - a constructor call inside `with (module X)`, written or wrapped around an
inlined body - records nothing. An alias of a structure, enumeration or handled type the same lookup already found
under that name resolves as the type itself, and the type's module is the one recorded.
A function's semantic hash is
in the record too: simulate hashes the nodes the program built for it (`setHash`), so the hash
says how this program calls what the body calls, and das code reads it through
`function_hash`. The AOT hash folds the hashes of the function's dependency closure; it is
cached in the record by `getFunctionAotHash`, which takes the program; `hashFunctions`, the one
writer of the hashes, drops every cached AOT hash before it rehashes. The records are compile state: after
the main simulate the program frees every function record and every global's slot, keeping only a
global's use flag, which hosts read. A reader after that point declares itself - a host that
inspects the program sets `keep_symbol_tables`; `rtti`, which leaves the program bound to the
context, the AOT generator, the JIT, the folder and a macro compile keep the tables by the same
test.

## Two lookups into one table in one statement (`ast_lint.cpp`) {#table-lookup-collision}

`tab[k]` on a mutable table inserts, and an insert can move every slot. A statement holding a
reference to one slot while it looks up another reads freed memory, so two non-dereferenced
lookups into the same table (same source text) inside one statement are error 30250. Lint
reports it, and lint runs before any splice (`#lint-before-rewrites`), so the inliner cannot
erase the error and keep the defect.

A ternary's lookups are sequenced. Its condition is a
`bool` by the time an arm runs, so a lookup in the condition holds no reference an arm's lookup
could invalidate, and the arms never both run. A lookup in the condition does not collide with
one in an arm, and the arms do not collide with each other; all three still collide with the
rest of the statement.

An `if` condition is a statement of its own: it is a `bool` before any branch runs, so its lookups
collide only with each other, never with the next `elif` condition or a branch.

## Lint before rewrites (`inferAndFinalizeModule`, `ast_parse.cpp`) {#lint-before-rewrites}

A module's diagnostics read the program as written. Once infer converges and the annotation
patches are quiet, `Program::lint` runs before any pass that changes the shape of code:
`[inline]` and auto-inline splicing, escape analysis's `scope_free` insertion, the annotation
fixups, `foldUnsafe` and `optimizeProgram`. A rewrite is free to reshape a function - splice a
callee's body over a call, drop a read, merge statements - so a rule checked after it would
judge the rewrite rather than the source: a spliced `delete super.self` no longer reads as a
call to the parent finalizer, and a spliced read leaves its holder looking unused.

No inference visits a function after its splices: it would look the names of the spliced bodies
up again, at the call site, where another function, global or local of the same name can answer.
So escape analysis, which runs after `buildAccessFlags` because it reads final side-effect flags,
builds the `scope_free` calls it inserts with their types and their function.

`fixupAnnotations` runs after infer converges, when types are final, and before `foldUnsafe`
and `optimizeProgram`, so what a `fixup()` generates - the shader-blob globals dasGlsl, dasSpirv
and dasMetal fill - is folded and optimized like ordinary code. A call-shaped initializer a
fixup sets is uninferred; the gated dirty re-infer resolves it before `foldUnsafe`, and visits
only the functions a fixup left uninferred.

## What the lint switch turns off (`Program::lint`, `ast_lint.cpp`) {#lint-switch}

`options lint = false` and the `no_lint` policy turn off two things: the lint macros modules
register, and the compiler's style rules - an unused function argument, an unused block argument,
a call to a deprecated function, a write to a nameless temporary. Every other check in
`Program::lint` runs whatever the switch says. `checkSideEffects` runs first; `LintVisitor`
reports what inference leaves to it - a control path that returns no value, a duplicate key in a
table literal, a type past the 2 GB limit, two lookups into one table in one statement - and
enforces every other policy a host sets, `no_unsafe`, `no_global_variables`, `no_global_heap`
and `no_init` among them; the option check rejects a name `Program::findOptionType` does not know,
and LINT037 judges a read of an option by the same call; `Program::unsafe` is set from the same
walk. The switch silences advice, never an error the language defines, so a module that compiles
with the switch on compiles to the same program with it off, and a host reads the same `unsafe`
answer either way.

## Devirtualization (`ast_devirtualize.cpp`) {#devirtualization}

A class method is a function-pointer field every instance carries, and every class below the one
that first declares it - the family root - shares that slot. A call through static class `C`
becomes a direct call of `C`'s function only when, for every object whose class is `C` or below,
no class overrides the method and nothing assigns the field. A write through any class of the
family reaches those objects, so the guarantee covers the whole family, not `C` alone.

Two things give it. A promise: every class from `C` up to the family root seals the method - in
practice a method a `class sealed` declares, since `def sealed` always overrides a base field that
stays assignable. A closed world: a set of modules that holds every class of the family and every
write to it. `FixedMethods` takes the compiling module as that world, where a family is closed when
its root and every class deriving from it are private, since no other module can name them. The
scan covers the module's functions - its generic instances live there - and its global
initializers. A write is an assignment, a struct literal naming another function than the class's
own, or any use of the field other than a read or a method call.

Both proofs hold in every program that links the module, so `devirtualize` rewrites the invoke into
a typed direct call in the module's AST, in optimized builds, after lint and before inline
splicing: auto-inline splices it like a free function, and AOT and the JIT see a plain call.
