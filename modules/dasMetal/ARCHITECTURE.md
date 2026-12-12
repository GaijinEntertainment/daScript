# dasMetal - native Metal compute: platform-gated binding + pure-daslang MSL backend

**Read `ARCHITECTURE_COMMON.md` (repo root) first - its contract binds this document.** The
checklists that bind a diff here are `REVIEW.md` (this folder) and
`modules/REVIEW_SHADER_EMITTERS.md`.

## Why

dasVulkan owns graphics on every platform (including macOS via MoltenVK). What it cannot
give on Apple Silicon is the **native compute fast path**: no Vulkan-emulation layer under
every dispatch, unified-memory `MTLBuffer`s that are plain pointers on both CPU and GPU,
and Metal-only features (simdgroup reductions, `simdgroup_matrix`). The target profile is
dasLLAMA-class GPU compute offload on the M-boxes. Scope is **compute only** - graphics
stays dasVulkan's job.

The shader-language facts that shape the design: **LLVM cannot emit MSL** (no backend; AIR,
Metal's binary form, is a private version-unstable LLVM-IR dialect) and **Metal does not
ingest SPIR-V** - its sanctioned inputs are MSL source and DXIL. Translation libraries
exist (SPIRV-Cross is the shader translator MoltenVK itself uses), but vendoring one is a
third-party C++ dependency that contradicts this module's premise - Metal.framework ships with
the OS, so there is nothing to vendor.

So dasMetal uses the house pattern: dasGlsl emits **GLSL text** from the daslang AST
(`GlslExport`), dasSpirv emits **SPIR-V words**, and `daslib/aot_cpp.das`
emits **C++ for the entire language**. MSL is a C++14 dialect; a compute-only MSL text
emitter is squarely inside the established pattern. Just as `[compute_shader]` lowers
daslang->SPIR-V->Vulkan, `[metal_kernel]` lowers daslang->MSL->Metal.

What makes it cheap: Metal's in-process runtime compiler (`newLibraryWithSource`) does all
GPU optimization; text is the easiest backend to emit and debug; and the authoring frontend
(`@ssbo`/`@binding` field annotations + builtin globals) already exists in dasSpirv and is
reused as-is.

## Settled decisions

1. **Lives in the main tree as `modules/dasMetal`.** The C++ binding is APPLE-gated; the
   `metal/` daslang files (emitter + annotation) are **pure das and registered on every
   platform** - emitter/text tests run on every CI lane; only GPU execution is Apple-only.
2. **Compute only.** No render pipelines, no drawables, no CAMetalLayer. Graphics = dasVulkan.
3. **Zero third-party code.** No metal-cpp, no SPIRV-Cross, no MoltenVK, no committed
   `.msl`/`.metallib`, no external SDK. The binding is a hand-written Obj-C++ shim
   (`src/dasMetal.mm`) over the system Metal.framework - the compute subset only (*Files and lowering mechanism*).
   (metal-cpp + dasClangBind rejected: vendored headers and binder churn for a surface this
   small.)
4. **Class-based authoring: kernels are class methods, resources are class members.** A
   compute pass is a `class` whose `@ssbo @binding = N` members declare the buffers and
   whose `[metal_kernel]` methods are the kernels - no module-scope resource globals (they
   pollute the namespace and don't scale to two kernels with different buffer sets in one
   file), and members->kernel-parameters is exactly MSL's own model. Multiple kernels over
   one buffer set = multiple methods in one class. Builtin globals
   (`gl_GlobalInvocationID`, ...) come from the shared `daslib/shader_lingua_franca`, which
   `metal/metal_builtins.das` re-exports. Because the body is ordinary daslang, the same
   method also executes on the CPU - the primary correctness oracle (*Test architecture*).
5. **Naming.** C++ module `das_metal` (`Module("das_metal")`, class `Module_DasMetal`). das
   files under `metal/`: `require metal/msl_shader`, `require metal/das_metal_boost`.
   Consumers guard: `require ?das_metal metal/das_metal_boost` +
   `static_if (typeinfo builtin_module_exists(das_metal))` (the sql_boost provider pattern).
6. **Coverage of the emitter is the construct census (gate B), not LCOV.** LCOV covers runtime
   files only - the emitter runs at compile time, invisible to line coverage.
7. **MSL exists only as text the emitter produces at compile time.**
8. **`fastmath` is a `[metal_kernel]` property, ON by default.** daslang's own posture is
   fastmath-on, so we are not chasing bit-exact float parity; Metal's runtime compiler also
   defaults fast-math ON and we keep it. Float oracles compare with tolerance (ints
   bit-exact). `[metal_kernel(fastmath=false)]` per kernel when isolating a divergence
   needs strict IEEE.
9. **`relaxed_precision = false` keeps a `matmul2d` off the M5 tensor unit's fast path** -
   2-3x across the tmm2d families. The cooperative-tensor register layout the fast path uses
   is what relaxed precision licenses.

## Files and lowering mechanism

`modules/dasMetal` = one APPLE-gated Obj-C++ shim + pure-daslang emitter files:

| File | Gen/Hand | Purpose |
|---|---|---|
| `src/dasMetal.h` | hand | The C++ header `src/dasMetal.mm` and any embedder share: the opaque handle struct declarations and the `DAS_MOD_API` prototype of every extern below. Declarations only - no implementation, no Obj-C, no binding registration. |
| `src/dasMetal.mm` | hand | `Module("das_metal")` - Obj-C++ shim over Metal.framework. Opaque annotated handles (device, queue, command buffer, compute encoder, pipeline state, library, function, buffer) + the extern surface below. Compiled with ARC; handles cross to das as `__bridge_retained void*`; `metal_release` = `__bridge_transfer`. Shim-side live-object counter for the leak gate. APPLE-only; links `-framework Metal -framework Foundation`. |
| `metal/msl_types.das` | hand | The two layout units MSL adds over `daslib/shader_emit_common`'s spellings: `msl_tg_elem_bytes`, a threadgroup element at MSL's plain stride (a 3-lane vector strides four lanes), and `msl_buffer_elem_name`, the buffer element spelling, where a 3-lane element takes MSL's `packed_T3` (das packs tightly; unified memory means the das array IS the buffer). |
| `metal/metal_builtins.das` | hand | Metal-only builtin surface over the shared lingua franca (the spirv_builtins pattern): re-exports `daslib/shader_lingua_franca` (whence `gl_WorkGroupSize` and the four `gl_Subgroup*` IDs, shared with dasSpirv) and adds the `simd_sum`/`simd_max`/`simd_shuffle*` intrinsics (Metal spellings, float/int/uint). The CPU bodies return their argument unchanged - on the CPU a simdgroup is one lane. The int and uint `atomicAdd` both emitters lower sit in the lingua franca with a CPU body that adds and returns the old value. |
| `metal/msl_emit.das` | hand | The text emitter: `generate_msl(fn, var errors, cfg, var census, var tgmem) : string`. Manual recursion (`emit_value`/`emit_stmt`, mirroring `spirv_emit`). Kernel-signature synthesis from `@ssbo` globals (the one structural novelty - below). Records the construct census at every emit site. An `atomicAdd` on an `@ssbo` or `@workgroup` element lowers to a relaxed `atomic_fetch_add_explicit` through the element's address space; a local, a state member or a float element is refused by name. |
| `metal/msl_shader.das` | hand | `[metal_kernel]` function-macro (`MetalKernel : AstFunctionAnnotation`, modeled on `SpirvShader`), applied to a **class method**; args: `name`, `fastmath` (default **true**), `max_threads` (absent: none; any value but a positive count is refused; a positive count declares `[[max_total_threads_per_threadgroup(N)]]` on the entry, so the compiler fits the threadgroup - spilling registers - where it would cap the pipeline under it, as the M1 family does to a 1024-lane kernel holding 64 floats a lane). `apply` declares the public MSL-text global - the `name=` argument, or `<Class>_<method>_msl` derived from the method - plus a `<name>_fastmath : bool` companion feeding the pipeline-compile options; **`fixup` fills `glob.init = new ExprConstString(...)`** - the initializer is a constant string, so nothing has to be called to build it and the late `fixup` pass is enough. Does `require msl_emit public` + `require metal_builtins public`. |
| `metal/das_metal_boost.das` | hand | Host sugar over `das_metal`: `with_metal_device`, `pipeline_from_kernel` (compile + error surfacing), unified-memory buffer helpers, `run_compute_1d` one-liner, live-object leak assert. `require das_metal` -> usable only where the C++ module exists. |
| `CMakeLists.txt` | hand | `ADD_MODULE_DAS_FROM_DESCRIPTOR(metal metal)` unconditional (rows derived from `.das_module`, emitter everywhere); `IF(APPLE)`: `ADD_MODULE_CPP(DasMetal)` + `ADD_MODULE_LIB` + frameworks. Install rule mirrors dasSpirv's. |

**Extern surface.** `src/dasMetal.mm` binds the compute subset of Metal.framework in eight families: device+queue,
library+pipeline, buffers, encoding+dispatch, errors+timing, events, residency, lifetime. `metal_dispatch_threads` is the
exact-grid fast path; `metal_buffer_contents(buf) : void?` is the unified-memory pointer the host reads and writes, no map/unmap,
read in its own autorelease pool - `contents` autoreleases the buffer and no pool drains on a daslang host thread.

**Kernel-signature lowering (the one structural novelty).** MSL has no module-scope device
globals - and the authoring class's members map onto its model exactly: each `@ssbo`
member lowers to a kernel parameter `device T* name [[buffer(N)]]` (`device const T*` when
no kernel body writes it; member write-set collected in a pre-scan), and each referenced
builtin global lowers to a builtin-attributed parameter (`gl_GlobalInvocationID` ->
`uint3 gl_GlobalInvocationID [[thread_position_in_grid]]`). Member access in the method
body (bare `a` / `self.a`) emits as the bare parameter name, so the body needs no other
rewriting. A global name the emitter meets that is not a builtin is a compile error naming it:
a kernel reaches data only through its members and the builtin IDs. `@binding` = the flat `[[buffer(N)]]` index; `@set` must be absent or 0 (clean
error - Metal has no descriptor sets); duplicate bindings within one class are a clean
error. Identifiers colliding with MSL keywords (`kernel`, `device`, `constant`, `thread`,
`half`, ...) are mangled. A `@uniform` member lowers to one `constant KArgs&` parameter
(*`@uniform` structs - the kargs form*) and a `@workgroup` member to a threadgroup pointer derived from the entry's `_tgmem`
companion.

## Test architecture

Three behavioral layers + enforcement gates:

1. **Text-assertion units** (`tests/msl/`, repo root, every platform). Each test compiles a tiny
   `[metal_kernel]` fixture, calls `generate_msl`, asserts structural facts (signature
   shape, attribute per binding, const-ness, statement forms), plus a golden snapshot of
   *our own* emitted text as a forward regression guard.
2. **Compile gate** (the spirv-val analog). Every emitted MSL must compile through the
   **real Metal frontend**: in-process `metal_new_library_from_source` where `das_metal`
   exists (no Xcode required - the OS MTLCompilerService), soft-skip elsewhere,
   hard-required on the macOS CI lane. (`xcrun metal` offline compile is a secondary local
   oracle only - it needs full Xcode, not CLT.)
3. **Real-GPU behavioral gate vs the CPU-reference oracle** (`tests/metal/`, repo root,
   Apple-only). The kernel body is ordinary daslang, so the **same method runs on the CPU**:
   a driver loop sets `gl_GlobalInvocationID` and calls the method on a class instance whose
   members are plain arrays - that CPU run (interp/JIT) produces the expected buffer contents
   with zero second-source effort. GPU results compare against it: ints bit-exact, floats with
   tolerance (fastmath on both sides - the `fastmath` decision in *Settled decisions*). Files are `require ?das_metal` +
   `static_if builtin_module_exists` guarded, so they compile and no-op cleanly on non-Apple
   lanes. Primary gate = **local M-boxes**; the macOS CI lane runs the compile gate, because
   its Apple Paravirtual device is unproven for execution.

- **Gate A - LCOV** on runtime-reached files (`das_metal_boost`, `msl_types` where runtime
  code exists). The emitter is compile-time -> census is its coverage proxy.
- **Gate B - construct census.** `generate_msl` records every construct kind it emits
  (`table<string>` set: `"kernel_sig"`, `"param.buffer"`,
  `"param.builtin.thread_position_in_grid"`, `"op.mul.f32"`, ...). A meta-test unions the
  census across all fixtures and asserts equality with the declared supported set, both
  directions. Census-record and emit are fused in one helper so they cannot drift; the
  golden-snapshot layer catches emissions that bypass it. The declared set is
  `declared_msl_census` and the fixtures' censuses are the list `all_msl_censuses`, both in
  `tests/msl/_msl_common.das`; the two-way assertion is in `tests/msl/uncategorized.das`.
- **Gate C - fail-closed sync.** The `tests/msl/_fail_closed/` fixture list and the
  `check_rejects` assert list in `uncategorized_no_aot.das` (keyed by fixture name; the
  needle text is the suite's to judge) are both hand-maintained;
  `check_fail_closed_sync` (`REVIEW.das`) holds them equal in both directions, so an unpinned
  rejection or a stranded assert cannot pass as a green suite.
- **Leak gate.** The das leak detectors miss Metal objects, so the shim counts live handles (`metal_live_object_count()`);
  a handle Metal still holds counts zero, so a release cell reads phys_footprint, which counts device buffers, once the
  frees a release defers land (`metal_footprint_settled()`; `test_buffer_release_returns_memory`).

## Cross-backend parity - the kernel-model asymmetry ledger {#kernel-model-asymmetry-ledger}

The [shared asymmetry ledger](ARCHITECTURE_PARITY.md) records capabilities one shader
backend has and the other lacks, including whether each difference is deliberate or pending.
`modules/REVIEW_SHADER_EMITTERS.md` routes cross-backend capability changes to that ledger.

## `@uniform` structs - the kargs form

A kernel with a dozen scalars would otherwise cost a dozen binds.
`@uniform @binding = N ka : KArgs`, where `KArgs` is a plain das struct, costs one: the struct
definition emits into the MSL preamble, the member becomes `constant KArgs& ka [[buffer(N)]]`,
and `ka.field` is one hop.

**Fields are `int`/`uint`/`float` only.** That restriction is the whole feature: a struct of
4-byte scalars is the same bytes in das and in MSL, with no padding rules to keep in sync, so
the host writes its own struct straight through `setBytes` (`metal_set_bytes`, already bound -
Metal caps it at 4KB and a kargs struct is well under). A `float4` field would be 16-byte
aligned in MSL and shift every field after it; a nested struct brings its own alignment. Both
are refused (`tests/msl/_fail_closed/_fc_ustruct_{field,nested}.das`, repo root).

Host side: `run_compute_1d_kargs` for tests, and dasLLAMA's `kn_bytes` / `kn_kargs`, which copy
the bytes into a pool under graph capture - the caller's kargs is a stack local, long gone by
replay time.

**It costs the GPU nothing.** Every field was already a runtime `constant uint&`; the fold trades
N bindings for one argument-buffer read and the kernel branches on exactly the values it did
before. Metal inlining a passed shape value back into a constant is an assumption, not a
guarantee.

Tests: `tests/msl/test_msl_functions.das` (repo root - definition placement, the single
`constant&` parameter, no per-scalar parameter survives) and
`tests/metal/test_metal_functions.das` (repo root - GPU vs CPU-oracle, the only thing that
can prove the layout claim; mutation-verified by inserting one pad field into the emitted
struct).

## Pointer parameters

A helper takes a raw pointer: `def stage(var p : half4 const?; n : uint)`. This is what lets the
kernels that stream `unsafe(addr(buf[i]))` through a loop share one skeleton: the advancing
pointer is the shape, and rewriting it as index math changes AGX register allocation.

**MSL requires an address space in the signature** (`device half4*` vs `threadgroup half4*`) and
the das type `half4?` carries none - the same type can name an @ssbo interior or a @workgroup
interior. The parameter declares it and the call site proves it:

- **Unmarked is `device`.** Every pointer stream in the zoo is device, so the common case is
  plain das with no marker to learn.
- **`@threadgroup p : T?`** opts into threadgroup memory. Parameter annotations already parse
  and keep their values, so this needs no grammar.
- **The emitter derives the space from the argument's provenance and cross-checks it** - an
  inline `addr(member[i])`, a pointer local, a pointer parameter being forwarded, or `p + n`
  over any of those. Disagreement is a das error naming both sides; provenance it cannot trace
  (a thread-space local) is refused rather than guessed. The declared space is never trusted on
  its own, so a wrong marker cannot reach the runtime MSL compile as a null pipeline.
- **The pointee's const is the MSL const.** `T const?` lowers `device const T*` and reads only;
  `T?` lowers `device T*` and marks the source member written, exactly as a `var array<T>`
  parameter does. (Writing through it in das additionally needs the handle non-const - `var o :
  T?` - because das flows the handle's const onto the dereference.)

`arena_step(member, units)` moves a buffer member `units` 32-byte steps on for its thread, the product in 64 bits: later indices and helpers count from there, a 32-bit entry reaching 128 GiB (GPU-only; `test_arena_step_gpu`).

Tests (all repo root): `tests/msl/_msl_common.das` + `tests/msl/test_msl_functions.das` (signatures, forwarding, inline `addr` arguments, census),
`tests/metal/test_metal_functions.das` (GPU advancing dot + threadgroup slab max vs a directly-computed expectation),
`tests/msl/_fail_closed/_fc_ptr_space_{tg,dev}.das` and `tests/msl/_fail_closed/_fc_ptr_untraceable.das` (both mismatch directions + the untraceable
case).

## tmm2d staged-W threadgroup tiles {#tmm2d-staging}

The q8u/q8uh GEMM helpers dequantize the interleaved-q8_0 W tile into threadgroup memory and
stream activations from device memory. The staged tile's threadgroup layout is a contract with
two parties, and `tmm2d_q8u_f32` is neither of them - its das body never touches `wt`, so it
replays the GEMM and says nothing about staging. The first party is `tmm2d_tg_step_deva`, whose
das body carries an `ldb` that must equal the emitted step's B extent. The second is every
caller: the `@workgroup` array handed in as `wt` is sized by the caller against a stride only
this document and the emitter know.

**A 64-deep staged row is padded, not packed.** A 64-deep row of halves is 128 bytes, which is
the threadgroup bank-conflict worst case: every row then starts in the same bank. In `bk = 64`
and `bk = 128` modes, rows pad to 72 halves and the 32-deep tail row pads to 40, so consecutive
rows walk the banks instead; `bk = 32` stages packed 32-half rows, 64 bytes, off that worst case.
The pad is the row stride the `matmul2d` tensor carries, so the emitter passes the stride
explicitly rather than letting it default to the packed width. A reduction width known
only at run time reaches a Metal kernel the same way, as `dynamic_extent` on that tensor
descriptor - this emitter's runtime-extent descriptor.

**`bk` names the resident staging footprint, not the chunk depth.** `bk = 32` stages one
32-deep chunk between barriers. `bk = 64` stages one 64-deep chunk and halves the barriers per
K walk (raced 5-11% per GEMM on M5). `bk = 128` is 64-deep double-buffered: two ping-pong
tiles in an `n*144`-half `wt`, costing ONE barrier per chunk. That single barrier does both
jobs - it orders the previous `op.run` against the overwrite of the tile that run consumed,
and it publishes the tile staged during the previous iteration. Staging chunk `b+1` therefore
overlaps `op.run` on chunk `b`, because the two touch disjoint halves of `wt`. A
`kk % 64 == 32` remainder runs one 32-deep tail chunk in every mode.

**`bk = 128`'s initial preload is guarded on `nb > 0`.** A `kk` under 64 has no 64-deep chunk to
preload, and running the preload anyway reads W blocks past the panel's `ldwb` stride and writes
`wt` bytes the tail chunk then writes again with no barrier between the two.

**The destination cooperative tensor arrives zeroed.** `get_destination_cooperative_tensor` hands
back the accumulator already zero, held in the register layout the tensor unit's fast path uses.
A walk that writes it element by element before the first `run` makes the compiler materialize
every element as an addressable per-thread value outside that layout, and the `matmul2d` then runs
off its fast path for the whole accumulation loop.

## tmm2d device-pair steps {#tmm2d-device-pair}

The `devab` steps hand `matmul2d` two device tensors of half and stage nothing: no threadgroup
tile, no barrier, the reduction width a run-time extent. `devab` reads B in the weight layout, one
row an output column; `devabnt` reads B in its natural layout, one row a reduction step. A float
operand is refused, since the pair exists for the native half x half path.

## tmm2d register-left products {#tmm2d-register-left}

The `rx` flavor hands `matmul2d` a LEFT operand the lanes fill from registers - a cooperative input tensor of half, `tmm2d_rx_left(acc, i, v)` an element a call - and a right operand that is a device half table of `n` rows, read
`kk` deep a run (`tmm2d_rx_run(acc, koff)`, a slice at k offset `koff`), each run overwriting the product (`mode::multiply`), which the lanes read back by owned element (`tmm2d_rx_dest`, `tmm2d_rx_dest_valid`, the counts
`tmm2d_rx_left_count` / `tmm2d_rx_dest_count`). Nothing is staged and no barrier runs: a weight that decodes to a few exact halves per lane goes straight from its bytes into the matrix unit, the form a small-M GEMM (the eight-row
verify) takes, where a staged tile pays the threadgroup memory round trip for every weight. The `rxp` begins (`tmm2d_rxp_begin`, `_nt` for a right operand in its natural layout - `kk` rows, each `n` wide -, `_tg` and `_tg_nt` for
one in threadgroup memory) open the same product with no table bound: each `tmm2d_rxp_run(acc, b, ldb)` names its right operand by pointer and row stride, so a walk steps a plane's rows a run and one left operand serves every
step.

`tmm2d_rx_begin_i8` opens the same product over a LEFT operand of int8 elements, filled four signed bytes a word (`tmm2d_rx_left4(acc, i0, u)`, elements `i0` .. `i0 + 3`, lowest byte first): a code that is an exact small integer
but whose product with its scale is not an exact half enters as the code, and the kernel applies the scale to the product. The two fills are each other's refusal - a half fill on an int8 product, or the reverse, is a shader error,
since the packed word would land converted into elements of the other type.

`tmm2d_dt_begin` opens a product with no register operand: each `tmm2d_dt_run(acc, a, lda, b, ldb)` names a LEFT device half table of `m` rows and a right tile in threadgroup memory in the weight layout, and overwrites the product
- a tile the threadgroup staged once, scored against rows that never leave device memory. `tmm2d_rr_begin` opens one whose operands are BOTH registers: the left filled by `tmm2d_rx_left`, the right in its natural
layout four halves a word off threadgroup memory (`tmm2d_rr_right4`), the destination loaded by element (`tmm2d_rr_dest_put`) and accumulated onto by `tmm2d_rr_run`. Both descriptors are relaxed, as every descriptor of the emitter is; over half operands and a float destination the products read the same bits relaxed or not on the M5 Max. The matrix unit takes two register operands
only with a 32 among `m`, `n` and `kk`, which the begin checks. `tg_copy_half8` is the staging copy both lean on: eight device halves into a float16 threadgroup array as one 16-byte word.

Which (row, k) a lane's left element `i` is, and which (row, column) its destination element, is the DEVICE's layout, not the API's: the index is `get_multidimensional_index`'s answer on that GPU, and another Apple generation
answers differently. A kernel on this flavor assumes a layout, and the engine that dispatches it probes the layout on the box first and keeps the kernel off where the probe disagrees. The destination pads `n` to 16 columns; a
lane's element in a pad column reads `tmm2d_rx_dest_valid` false. The CPU twins are inert - a kernel on this flavor is GPU-only, its oracle a plain CPU product.

## The q8 simdgroup block product {#sgmma-q8-blk2}

`sgmma_q8_blk2(wq, q0, q1, x, x0, x1, lane)` is a few-row GEMM's inner product on the 8x8 simdgroup matrix: one q8_0
32-block of two weight rows (the int8 codes at `wq[q0 ..]`, `wq[q1 ..]`) against two token rows (the floats at
`x[x0 ..]`, `x[x1 ..]`), returned as `float4(q0 . x0, q0 . x1, q1 . x0, q1 . x1)` for the caller to scale. Every lane
of a simdgroup calls it in step with the rows whose elements it owns in the `thread_elements()` layout - weight rows
`((lane / 4) & 4) + ((lane / 2) % 4)` of their 8-row tile, token rows `((lane / 4) & 2) * 2 + (lane % 2) * 2` and the
next - and the preamble helper `__das_sgmma_q8_blk2` moves its 8 code bytes a weight row and 4 values a token row from
registers into those slots, four steps a block of a product a weight row. A code enters the matrix unit as an exact half: its byte, offset by 128, fills the mantissa of 1024, and subtracting 1152 leaves the code. The sums are
integer-by-float in f32, so the CPU body's plain dots are the oracle up to rounding order. The helper reads through `const device` views, so both arguments are `@ssbo` members: a `@workgroup` or `@uniform` member, or an argument that is no member, is
refused by name. It reads the codes as signed bytes and the rows as floats, so a weight member that is not int8, or a row member that is not float, is refused too.

## Shim autorelease pools {#shim-autorelease-pools}

Every Objective-C property read in `src/dasMetal.mm` - `obj.prop`, or `[obj prop]` with no
argument - sits inside an `@autoreleasepool` block, in its own function or in every caller of the
`static` helper it sits in. A getter that returns an object or an inner pointer (`contents`)
autoreleases, and no pool drains on a daslang host thread, so an unpooled read leaks the object
without a message. A getter that returns a scalar autoreleases nothing; `REVIEW.das` lists those
in `SCALAR_GETTERS`, the reads it lets sit outside a pool.
