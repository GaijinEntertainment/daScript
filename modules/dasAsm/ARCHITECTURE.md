# dasAsm architecture

This document follows `ARCHITECTURE_COMMON.md` (repo root). Planned work is in `LEDGER.md`.

## File charters

- `asm/asm_x64.das` - the x86-64 assembler: registers, memory operands, labels, the
  general-purpose instructions, and the native memory a blob of code is placed in. It knows
  nothing of daslang.
- `asm/asm_x64_vec.das` - the assembler's vector instructions: their rows and encodings.
- `asm/jit_x64_frame.das` - what one compile of a program holds (`JitProgram`) and the
  per-function emitter state (`JitFrame`); the records of the data area.
- `asm/jit_x64_ops.das` - the operators of the language as rows: what each does and the
  instruction, condition or shift that does it.
- `asm/jit_x64_vec.das` - the emitter's vector half (`JitVec`, between `JitFrame` and the
  visitor): the constants, swizzles and operators of vectors. An operator that falls back to a
  call of the runtime is decided in the visitor, which owns the calls.
- `asm/jit_x64.das` - the emitter: the AST visitor, the planner's use, install.
- `asm/jit_x64_plan.das` - which variable lives in which register.
- `asm/jit_x64_intrin.das` - the table of the builtins the emitter lowers inline; the handlers
  sit one family a file: `_bits`, `_mem`, `_convert` (constructors and conversions), `_math`
  (lane-by-lane float and integer math), `_vmath` (the functions the runtime computes by
  polynomial), `_cmp` (lane compares and select), `_idot` (the integer lattice: dots, shuffle,
  interleaves, average), and `_common` (what the families share).
- `asm/jit_x64_type_info.das` - the blob's copy of the runtime's type descriptions.
- `asm/jit_x64_externs.das` - what each address the code reads stands for.
- `asm/jit_x64_blob.das` - the saved blob of a JIT run, its key and its load.
- `asm/jit_x64_link.das` - the simulate macro that compiles a program.
- `asm/jit_x64_map.das`, `asm/jit_x64_unwind.das` - the dump map and the Windows frame table.

## The data area {#data-area}

The native code holds no address of the process or the context. Every address it reads sits in
a record of a writable data area laid on the pages after the code, and the code reaches the
record relative to rip: a call of the runtime or of a builtin is a call through an 8-byte slot,
and a function's record (`@@fn`, a thunk's callee) is a slot too. A late extern's slot is there,
null until its first call fills it; a source place is a `LineInfo` record there. The code pages
are protected executable; the data stays writable, because the runtime writes a late slot and
an annotation record after install. Only the data area differs between two processes that run
the same code, so saving the code is saving the image, and loading it is filling the data area.

## Records copied from the runtime {#runtime-records}

A record of the data area is written field by field, and each writer puts its field on the
boundary C gives it, so a record written in the order of a runtime structure's fields has that
structure's layout. The blob's copies of `TypeInfo`, `StructInfo`, `VarInfo`, `EnumInfo`,
`EnumValueInfo` and `AnnotationInfo` are read by the runtime as its own; a copy longer than the
runtime's structure is an emitter error. The copy of an `AnnotationInfo` names its annotation and
the annotation's module, and its last word, where the runtime keeps the annotation once found,
is null: the runtime looks the annotation up by name on first use, so no record holds the
address of an annotation. Native code reads its own copy of a type's description, so a pointer
to it differs from the interpreter's; the runtime compares descriptions by hash.

## What a slot stands for {#extern-identity}

Each slot records what its address stands for (`ExternId`): a runtime helper by name, a builtin
by module and mangled name, a handled type's helper by operation and type, a table helper by
operation and key type, a function's record by mangled name hash. The emitter takes every address
through `extern_address` of that identity, so the identity and the address cannot name different
things, and a load asks the same identity again in its own process. The runtime's helpers are
listed once, in `jit_x64_externs.das`.

## The blob and its key {#blob-key}

A JIT run saves the code of the context it compiled as one blob - the image as laid, the offsets
the load fills, and each compiled function's mangled name hash and entry - under
`.cache/daslang/_anon_jit_x64/`, a folder the JIT cache's sweep tends; a run under
`DAS_JIT_MANIFEST` records each blob it writes or loads. The key is the record key of the
context's program (`program_record_key`, `src/ast/ARCHITECTURE_COMPILE_MODULES.md`, the record
key of a module and of a program), folded with the switches the command line passes after `--`.
The record key covers the sources of every module the program reaches, the binaries, the host's
command line, the `DAS*` environment and dasAsm's own modules, so an edit of the emitter keys a
new blob with no version to bump. `BLOB_FORMAT` names the layout of the
file itself and is folded into the key too. No blob is saved or loaded for a program with no record key,
under `-jit-no-cache` (which clears the `jit_dll_mode` policy), under the debugger or the
profiler, whose code holds addresses of the context, or for code that holds an address of the
process (a pointer constant other than null, or a call of an extern no name finds again - a
dasbind extern of the program's own module). A macro context
of a module the compile parses from source is simulated before its module has a key, so it has
no key that run: after an edit of dasAsm its own blob is saved on the next run and loaded from
the one after, and a compile with no module cache parses dasAsm every run and saves none.

## The load owns the context {#blob-load}

The loader is a simulate macro of its own module (`jit_x64_blob`), which the JIT's module
requires, so it is asked before any body of a context is simulated - the program's, a macro
module's, and the JIT's own, whose macro does not exist until after its bodies. A blob of the
key places the image, fills each slot by its identity and each place by its file, and points
every function's record at its entry; the loader then owns the context and no body of a function
it holds is simulated. A slot whose identity this process lacks, or a file the program does not
see, refuses the blob, and the JIT compiles as if there were none. The JIT's own simulate step
leaves its context alone once the loader has given it code.

## The contexts the JIT takes {#jit-wanted}

A program whose compile the LLVM JIT's driver runs stays that JIT's, even when it requires dasAsm
too: the LLVM JIT keys its cache by hashes of the nodes simulate builds, and a context this JIT
owns has none. Neither this JIT nor the loader of a blob takes such a context. A macro context is
taken only when the policies ask: the JIT's own under `jit_self`, any other under
`jit_macro_modules`.
