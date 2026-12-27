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
  sit one family a file: `_bits`, `_mem`, `_convert` (constructors and conversions), `_build`
  (the constructors made in vector registers), `_math`
  (lane-by-lane float and integer math), `_vmath` (the functions computed by
  polynomial), `_cmp` (lane compares and select), `_idot` (the integer lattice: dots, shuffle,
  interleaves, average), `_x64_avx` (the verbs of `daslib/x64_avx` and the half float
  conversions of `daslib/f16_cvt`), and `_common` (what the families share).
- `asm/jit_x64_type_info.das` - the blob's copy of the runtime's type descriptions.
- `asm/jit_x64_externs.das` - what each address the code reads stands for.
- `asm/jit_x64_blob.das` - the saved blob of a JIT run, its key and its load.
- `asm/jit_x64_link.das` - the simulate macro that compiles a program.
- `asm/jit_x64_map.das`, `asm/jit_x64_unwind.das` - the dump map and the frame tables a C++
  exception walks (`UNWIND_INFO` under Windows, `.eh_frame` under Linux).
- `asm/jit_x64_walk.das` - the rewrite of loops a file asks for with `options _optimize_loops`.
  It works on the AST and needs nothing of the emitter.
- `asm/jit_x64_hints.das` - the hints for LLVM turned into ones the compiler's own passes read,
  and `compiled_by_asm_jit`, which tells whether dasAsm compiles a program.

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
file itself and is folded into the key too, and so are the features the code is built for
(`host_features`, `asm/asm_x64.das`): a blob made for one set is not loaded for another. No blob is saved or loaded for a program with no record key,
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

A program compiled under `policies.aot` in a binary with AOT code (`links_aot`) is not owned:
simulate builds every body, because a function finds its AOT code by the hash of its nodes, and
links it. The JIT compiles in its `simulate` step after that, and takes only the functions that
got no AOT code. The set depends on the AOT code of the binary, so no blob is
saved or loaded for such a program.

## Where a wide vector lives {#wide-values}

A wide vector of 32 bytes is a value in a ymm register when the code is built for the
instructions that work its lanes 32 bytes a step: AVX for lanes of floats, AVX2 for integer
lanes. Any other wide vector - one of 64 bytes, or one of code built without those features - is
a place in memory, worked 16 or 32 bytes a step. The features are the program's, not the
host's, so one emitter serves both and the blob key names them.

A value in a register is a `Loc` of kind `reg` whose register is a ymm one. A consumer that
asks for it with `take_loc` gets the register. Every other consumer asks with `take_ref` and
gets a place: the register is stored to bytes of the frame first. A handler written for memory
is therefore correct as it stands, and reading the register is an optimization of that handler
alone.

A result stays in a register unless its consumer named the memory it is built in (`making`):
then the one store goes there.

A wide local lives in a ymm register, from xmm15 down beside the floats, when every use reads
it whole or writes it whole and no call sits in its scope. Every vector register is the
caller's to save, so a value in the pool is stored before a call as any pool value is, and a
variable with a call in its scope lives in memory. The compiler marks every written wide
variable as address-taken, so the planner decides from the uses themselves: a lane, an address
or a reference keeps the variable in memory.

A function that works on wide vectors clears the upper halves of the ymm registers before a
call that takes no ymm parameter and before a return that hands back no ymm result: the code it
calls and returns to may be SSE-encoded. A call that takes one or a return that hands one back
keeps them, and the code on the other side, which works on wide vectors too, clears them before
it reaches any other.

## How a vector is built {#built-vectors}

A constructor of a vector, a swizzle and a shift by a vector are made in vector registers, 16 or
32 bytes a step. `vector_of` (`asm/jit_x64_intrin_convert.das`) is the one entry of the
constructors: it asks each way in turn - halves, a vector of the same bits, scalars of the
result's own lanes, `built_vector` (`asm/jit_x64_intrin_build.das`), one scalar for every lane -
and a form none of them takes is laid in memory a lane at a time. That leaves code built without
an instruction the form needs, F16C for a half float made of a number or AVX2 for unsigned
numbers made into eight of them, and a pool with no register to give.

A swizzle is made in a register when its lanes sit in one 16 bytes of its source and its result
is no wide vector; a shift by a vector needs AVX2. `JitProgram.by_lanes` counts the forms made a
lane at a time.

The answers are the interpreter's bit for bit, except for a float an integer lane does not hold,
or a NaN. C leaves that undefined, and the C++ compiler that built the interpreter picks its
answer. Here a float scalar is cut to a whole number of 64 bits for a uint lane and of 32 for any
other, INT_MIN past the range, and the lane is its low bits. In a vector of floats made a vector
of uints, one from -2^31 to 0 wraps the same way, and one below that, one of 2^32 and up and a NaN
are 0x80000000.

The processor converts signed lanes only. A float of 2^31 and up is converted less 2^31 and gets
its top bit from the conversion of the float itself, which answers 0x80000000; the high and the
low 16 bits of an unsigned lane each convert exactly, and their sum rounds once.

The pack instructions clamp, so a lane that keeps its low bits is masked before the pack, and an
unsigned lane that saturates is cut to the most the narrow lane holds. A signed one that saturates
needs neither.

A vector of three small lanes is put together in a register and stored to its slot at once: a read
of 16 bytes waits for a shorter store under it to leave the store queue.

## The native entry {#native-entry}

A compiled function has the interpreter's entry, which C++ calls with the context, an argument
array of 16-byte slots and the address of a result built in memory. It also has a native entry,
which compiled code alone calls, unless the program runs under the debugger or the function
takes, and reads, a vector of three small lanes by value.

At a native entry the context is in r12. A whole number, a pointer, a float as its bits and the
address of a value that lives in memory take the general registers rdi, rsi, rdx, rcx, r8 and
r9, the same under every host. A vector of 12 or 16 bytes takes an xmm register and a 32-byte
wide vector that rides a ymm one, from xmm2: six of them, four under Windows, where xmm6 and up
are kept for the C++ that calls the interpreter's entry. A wide vector that does not ride
travels as the address of the caller's value, and the callee copies it into its own argument
array, since the parameter is the callee's to write. A parameter past the registers of its kind
is in the caller's outgoing arguments. A parameter nothing reads is not passed - a `type<T>`
handed to a generic is one - unless the function runs as something other than its own code: one
a JIT is told to leave alone, or one bound to a C function.

The result comes back in rax, in xmm0, in ymm0 for a wide vector that rides, or is built at an
address that takes the first general register.

The interpreter's entry of such a function is a wrapper laid after it: it moves each parameter
from the array to where the native entry takes it, and writes a ymm result to the address it
was given. A call of a function that did not compile lands on a thunk that does the reverse and
hands the call to the interpreter.

## Pointers that walk {#loop-walk}

The emitter lowers an index where it stands: `p[y * A + x * B + C]` is its products and sums on
every pass, and a loop that reads two such places spends most of its instructions on addresses.
A file with `options _optimize_loops = true` has the innermost `for` loops of its functions
rewritten: the memory is reached through a pointer of its own that starts at `p + y * A + C`
and moves `B` elements after each pass. The option is off unless a file sets it, and it does not
reach the modules that file requires. The rewrite is loaded with the driver and visible
everywhere (`!inscope`), so a file names the option alone and compiles the same without dasAsm.

The rewrite is an optimization macro, so it sees a function after inlining and builds typed nodes
itself: nothing infers them again. It acts only when the JIT driver of the program is dasAsm.
LLVM does the same work in its own passes, and the interpreter runs a walking pointer slower than
an index, because it fuses `p[x]` into one node and each step is a node more.

What makes an index readable without following the flow of data is the language: nothing but the
`for` writes the variable of a range, and a `let` never changes. An index is a sum of products of
constants, loop variables, `let`s, which are looked through, and variables the loop leaves alone;
a product holds the loop's own variables once at most and no more than eight variables in all.
The `let`s are worked out once a loop, in the order they stand, so one that reads another many
times costs no more than one that reads it once. A variable is left alone when it is a constant,
or a local or an argument, not a reference, that the loop only reads - its sources too, which run
after a pointer has got its start - and whose address the compiler has not marked as taken; a
global that can change is not. Pointer sums (`p + y * A + x`) are read the same way. Accesses
whose indices differ by a constant below 2^20 elements share one pointer and keep the constant as
an offset.

Only the innermost loop walks: a pointer that also walked the outer loops costs a register for
the whole nest and saves one address each time the inner loop starts. A loop with a `continue` or a
finally section stays as it is, because the step is the last statement of the body. An index
expression in an unsigned type stays too: it may wrap on purpose, and a pointer does not wrap
with it. An `int` index is summed in 64 bits, so one that overflows 32 bits reaches other memory
than it does without the option. `p[x]` is rewritten only in a function without null checks -
`[unsafe_deref]` or `hint(unsafe_range_check)` - since a pointer that has moved off a null one no
longer compares equal to null.

The step `B` is a constant or a value the loop leaves alone. A constant is added as it is. Any
other step is computed once in front of the loop, in bytes, and lives in a register of its own
when the planner has one, so the pointer moves by one add either way.

A pointer costs a register for the whole loop and its start in front of it, and a variable step
one more. A loop of many passes earns that back, and a loop of one pass does not: the row-major
kernels of dasLLAMA go over the tokens in their inner loop, one pass in a GEMV, and lose by it.
That is why the option is a file's own. An access under a condition (`if`, `?:`, the right side
of `&&`, `||`, `&&=`, `||=` and `??`) may not happen in a pass, or in any: it joins a pointer that
walks for another access and never starts one.

## Hints written for LLVM {#llvm-hints}

A kernel written for the LLVM JIT relies on LLVM to inline and unroll it: small functions carry
`hint(alwaysinline)` and loops of known passes `[unroll_full]`. dasAsm has no optimizer behind its
emitter. If nothing reads the hint, the kernel keeps the call, or keeps the loop with its counter,
compare and branch. An infer macro hands both to the compiler's own passes, which run after it: the
function gets the flag of `[try_inline]`, and the program gets `options loop_unroll_full` unless it
sets that option itself. The loop keeps the hints its author wrote and gets no other, because the
emitters of GPU kernels read them: the SPIR-V emitter refuses `[unroll]` beside `[unroll_full]`.

It acts only when the JIT driver of the program is dasAsm. LLVM knows the costs of the target and
decides better when the tree is not unrolled yet. The function gets the flag of `[try_inline]` and
not of `[inline]`, because a hint is a request: a call that cannot be spliced stays a call and is
no error. `[inline]` and `[never_inline]` on the same function win over the hint.

A loop in a stamped kernel keeps its counter, also one that came with a spliced helper:
`[llvm_code]` and the other annotations that own the shape of a function switch the unroller off
in it. An instance of another module's generic keeps its loops as well.

The flag stays on the function. A shared module is compiled once a process, so a program that
takes it later under another driver takes the flag too, and the loops already unrolled. Both change
the speed of its code and not its results.

## Strict math on request {#strict-math}

By default the JIT builds for the CPU it runs on: where the code is built for FMA, `mad` and the
polynomials of `sin`, `cos` and `tan` round each product and sum once, so the answer can differ
between PCs. A function that must give the same bits on each PC asks for strict math with
`[never_fast_math]`, its module with `options never_fast_math`, or a host for a whole compile
with `policies.never_fast_math`; none of them stops inlining, but the AST inliner never
splices a strict body into a default caller. In strict code each product
and each sum is rounded on its own, in the order of the source. Both modes add lane sums in the
SSE4.1 order and round with roundps, and the JIT does not read `options fast_math`. The rest of
this section is about strict code. The interpreter and AOT code are C++ that can be built with
fast math, FMA, AVX (whose sin and cos differ for an infinity and from |x| = 2^31 * pi / 2) or
SSE2 only, and then can differ from the JIT. AOT code follows the C++ build flags, and under
`options fast_math` it wraps each function in `DAS_FAST_MATH_PUSH` but a strict one, as the LLVM
JIT stamps no strict function. Outside this claim are: a function the JIT leaves interpreted,
such as a refused candidate that native code calls through the interpreter thunk; a call into a
C++ builtin, also a half float operation other than a compare in code without F16C, which gives
the bits of the runtime's build (a half compare gives the same result in each mode); a call
into a das function of the default mode, which the JIT builds for the CPU; `rcp_est` and
`rsqrt_est`, whose rcpps and rsqrtps tables differ between CPU vendors (test them by relative
error); a constant that the compiler folds or a global initializer, which the interpreter runs;
and the MXCSR of the calling thread, whose rounding and FTZ/DAZ the code uses.
