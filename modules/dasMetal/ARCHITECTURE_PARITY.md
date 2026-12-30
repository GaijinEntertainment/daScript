# Cross-backend kernel-model asymmetry ledger

Companion to [ARCHITECTURE.md](ARCHITECTURE.md#kernel-model-asymmetry-ledger).

This ledger holds every kernel-model capability one emitter has and the other lacks, for both
backends; `modules/REVIEW_SHADER_EMITTERS.md` routes a diff here. The primary correctness oracle
is the CPU-reference run of the same das body - cheaper and stricter than a second GPU.
Cross-GPU parity of one source is secondary. Current entries:

- **`textureGrad` sampling is SPIR-V/GLSL-only; native MSL support is pending.** The shared
  sampler2D/3D/Cube/2DArray overloads lower to explicit gradient operands in SPIR-V.
  Native `metal_kernel` rejects the call by name; it must not execute the marker-type CPU stub.

- **Ray tracing is SPIR-V-only, deliberate.** The raygen, miss and closest-hit stages, `traceRayEXT`, the ray
  queries and `accelerationStructureEXT`, alone or as a runtime-sized array, belong to `spirv_builtins`; the shared
  vocabulary and the other two emitters have no form of them.

- **The 64-bit integer scalars are not level across the emitters; pending, not deliberate.** `msl_emit` lowers `int64` and
  `uint64` - locals, literals, the casts across the 32-bit line, the integer operators, buffer elements, uniform members and
  threadgroup memory - to MSL's `long` and `ulong` (`msl_wide_int_name`, `metal/msl_types.das`). The CUDA emitter lowers the same set except uniform members - and struct fields, constant tables, a function's parameters and result - to `int64`
  and `uint64`, its prelude's types over `long long` (`cuda_type_name`, `cuda/cuda_types.das`;
  `dasCUDA/ARCHITECTURE_EMIT.md`, the emitted kernel). `spirv_emit` takes the two on a path of its own - buffer elements, atomics, constants, conversions, the shift and
  bitwise operators, uniform-block members; a kernel-argument struct takes 4-byte scalars and the 64-bit integers on every emitter, each aligned to its size (`scalar_args_struct`; dasLLAMA's Vulkan lens sizes the push range from the struct). The shared type-name
  rail (`daslib/shader_emit_common.das`) stops at 32 bits, so the MSL and the CUDA emitter each carry the 64-bit names,
  census classes and das spellings as their own. The two 64-bit-arithmetic builtins on 32-bit operands, `umulhi` (the high word of a 32-bit product)
  and `umod64` (a `hi:lo` pair modulo a 32-bit divisor), are SPIR-V-only: `spirv_emit` lowers them to `OpUMulExtended`
  and a 64-bit `OpUMod`, and neither `msl_emit` nor the CUDA emitter lowers either name. Done = one set of forms on the
  three emitters, spelled through the shared rail.

- **A specialization constant (`@constant_id`) is SPIR-V-only, deliberate on the CUDA side, pending on Metal.** `spirv_emit`
  lowers a `var @constant_id = N` global to an `OpSpecConstant` the pipeline sets; `msl_emit` has no function-constant form
  and the CUDA emitter's target has no such link step. No stamp off SPIR-V reads one: the only reader is the Vulkan
  block-codec flash family, whose CUDA twin reads an f16 copy of the K/V rows instead.

- **A `uint8` literal is not level across the emitters; pending, not deliberate.** The CUDA emitter lowers one to an
  `unsigned char` constant and `spirv_emit` to an 8-bit constant; `msl_emit` lowers none - its literal fixed-array path
  admits 8- and 16-bit elements and `emit_value` then refuses them.
- **`family=` surface sharing is Vulkan-only.** Both emitters accept N kernel methods per class
  with `kernel=` picking per instance (the sibling fixtures are
  `modules/dasLLAMA/tests/_mtl_toy.das` and `modules/dasLLAMA/tests/_vkd_toy.das`); `family=`
  has no Metal counterpart because Metal's `enc_*` builder is the whole generated surface, so a
  family has nothing to share.
- **Method flattening, scope splicing, and plain-member thread-local state are Metal-only.**
  `msl_emit` splices method bodies inline (statically devirtualized, value and statement
  position) and lowers plain class members to kernel-entry thread-locals (scalar-with-init,
  fixed array, carried pointer walk - the state contract is per-thread); `spirv_emit` rejects an unannotated member and
  lowers a call as a call, but a `[spirv_inline]` helper's body in place (`msl_emit` ignores the mark). Deliberate.
- **The SSBO access decorations - `@readonly`, `@maybe_readonly`, `@coherent` - are Vulkan-only, and
  the asymmetry is deliberate.** `spirv_emit` decorates the `OpVariable` (`NonWritable`, `Coherent`);
  MSL has no per-buffer qualifier for either - a `device` buffer's stores reach another threadgroup
  through the device-scope fence the kernel already issues, so the last-arriving-workgroup hand-off
  needs no decoration there, and `msl_emit` reads the three annotations as no-ops.
- **`arena_step` is Metal-only; the asymmetry is pending, not deliberate.** It moves a bound buffer on by a count of
  32-byte steps for the thread, so a 32-bit index reaches a region of one buffer past 4 GiB; `msl_emit` lowers it as
  pointer arithmetic. The CUDA emitter could lower it the same way and does not; `spirv_emit` has no buffer pointer to
  move.
- **The tmm2d tensor-GEMM builtin family is Metal-only; the asymmetry is pending, not
  deliberate.** The family - whole-GEMM helpers plus the staged threadgroup protocol - lowers
  MPP `matmul2d` cooperative tensors, and the CPU-replay bodies are its only cross-checked
  twin.
- **Grid-literal validation is asymmetric; pending, not deliberate.** Vulkan rejects a
  non-int64 ceil-div grid parameter at macro apply; the Metal emitter accepts it and infers a
  type silently.
- **cm2 decode-in-load is Vulkan-only by hardware.** `[spirv_decode]`'s callback form lowers
  SPV_NV_cooperative_matrix2 tensor loads. Metal-4 tensors have no decode-callback analogue, so
  the Metal quant GEMMs stage dequant through threadgroup memory instead. Deliberate,
  target-specific - not a pending port.
- **The workgroup-scope cooperative-matrix tile family is Vulkan-only by hardware.** The
  `coopmatWg{A|B|Acc}_*` marker structs, their `coopmatMulAdd` / `coopmatConvert` overloads and
  the tensor-layout loads and stores lower SPV_NV_cooperative_matrix2 workgroup tiles; Metal-4
  tensors carry no workgroup-scope tile of that form, so the Metal GEMMs stage through
  threadgroup memory. Deliberate, target-specific - a new tile shape (a marker struct and the
  overload that types its call) is a member of this family, not a new asymmetry, and so is
  `coopmatScaleAcc`, the block-scaled int8 fold over a workgroup-scope accumulator pair (SPIR-V's
  per-element function the emitter synthesizes, CUDA's lane walk over the fragment layout).
- **The KHR s8 16 x 16 tile pair and the accumulator's element read are Vulkan-only.** The marker
  structs `coopmatA_s8_16x16` and `coopmatB_s8_16x16` with their `coopmatLoad` and `coopmatMulAdd`
  overloads, and `coopmatElem`, a lane's read of one element of an s32 accumulator
  (`modules/dasSpirv/ARCHITECTURE_COOPMAT.md#coopmat-elem`), lower SPV_KHR_cooperative_matrix.
  The CUDA emitter has neither: its s8 fragment types are the 16 x 32 pair (`coopmatA_s8_16x32`,
  `coopmatB_s8_32x16`), and its accumulator's lane elements are the intrinsics tier's `mma_acc_get`. Metal has no
  KHR tile. A body that uses them is a Vulkan-only kernel (dasLLAMA's int8 window tile
  `KqMmqKhrT`); the CUDA home's int8 tile is its own `MmqT`.
- **The KHR f16 16 x 16 tile pair is the discrete emitters'.** The marker structs `coopmatA_f16_16x16` and
  `coopmatB_f16_16x16` lower SPV_KHR_cooperative_matrix on Vulkan and an `mma.sync` fragment set on CUDA; Metal has no
  lowering. A body that uses them is a discrete-home kernel (dasLLAMA's f16 GEMM tile and its indexer score and gather tiles).
- **The simdgroup-matrix family is Metal-only by hardware.** The marker structs
  `simdgroup_float8x8` and `simdgroup_half8x8`, their `simdgroup_load` / `simdgroup_store` /
  `simdgroup_multiply` / `simdgroup_multiply_accumulate` overloads with `sgmat_to_half`, and the
  q8 block product `sgmma_q8_blk2` ([ARCHITECTURE_MATRIX_UNIT.md](ARCHITECTURE_MATRIX_UNIT.md#sgmma-q8-blk2)) lower
  Metal's simdgroup matrices; they are declared in this module, and neither the SPIR-V nor the
  CUDA emitter has a lowering for them. The CPU bodies of the same declarations are the
  reference a kernel is held to. A body that calls one is a Metal-only kernel (dasLLAMA's rows8 matrix
  forms and the block drafter's matrix attention). Deliberate, target-specific.
- **`simdgroup_barrier` is Metal-only; the asymmetry is pending, not deliberate.** It meets a simdgroup's lanes over
  threadgroup memory without the whole threadgroup (`simdgroup_barrier(mem_flags::mem_threadgroup)`); a body that calls it
  is a Metal-only kernel (dasLLAMA's per-simdgroup staged codec flash). SPIR-V could lower it as a subgroup-scope
  `OpControlBarrier` and CUDA as `__syncwarp`; neither emitter has the builtin.
- **A kernel body calling a `[spirv_decode]` method directly is Vulkan-only; pending, not
  deliberate.** dasSpirv emits the call as an ordinary function - on a plane element the
  callee takes the element's index and chains through the plane, on a copy the struct
  parameter spills to a local (`dasSpirv/ARCHITECTURE_COOPMAT.md#direct-decode-call`). An MSL function takes a
  struct by value with its members addressable as written, so Metal needs no spill; the
  direct-call form itself has no MSL fixture yet, and a Metal kernel wanting one decode body
  for a staged tile is what would land it.
- **Literal fixed-array hoisting is Metal-only; pending, not deliberate.** `msl_emit` lowers a
  `let` fixed-array local whose elements are all literals to a program-scope `constant` table
  (renamed on a same-name/different-content collision); `spirv_emit` keeps such a local in
  Function storage, where a dynamically indexed read spills to private memory - the codebook
  and grid quant kernels on Vulkan therefore pack their tables into `uint4` words by hand.
  Done = the SPIR-V twin (a constant-storage array for the same shape) or a lint on a
  dynamically indexed fixed-array local inside a kernel class.
- **No-contraction is a compile option on Metal and a decoration on Vulkan; deliberate.** Metal
  carries it by `[metal_kernel(fastmath=false)]`, the library's `fastmath=false` compile option,
  and writes no MSL text for it; the SPIR-V emitter's `precise` mark decorates each float result
  `NoContraction` (`modules/dasSpirv/ARCHITECTURE.md`, the `precise` section), so the mark has no
  Metal twin - a body ported between the emitters carries the property on its annotation.

**The CUDA home (`dasCUDA`) against the two rows above.** Its emitter reads the Vulkan kernel
vocabulary and lowers to C++ text, so each asymmetry lands on it as follows: method flattening
and plain-member thread-locals - CUDA takes the SPIR-V side, a method is a `__device__`
function taking the members it touches as hidden parameters, a plain member is rejected;
`@readonly` - honored, a buffer no statement writes is `const T* __restrict__`; `tmm2d` and the
simdgroup matrices - no; the coopmat families - yes, less the s8 16 x 16 pair and `coopmatElem`
of the entry above and the loads off the workgroup's memory (a subgroup accumulator's, and a workgroup K or V tile's off
staged words), which only the Vulkan block-codec flash family uses: the KHR subgroup tiles as `mma.sync` fragment sets and the cm2
workgroup tiles as shared arrays over per-warp fragment grids, both by inline PTX
(`modules/dasCUDA/ARCHITECTURE.md`); `[spirv_decode]` - the decode-in-load callback is
lowered, a direct call is a plain method call; literal fixed-array hoisting - present, to a
`__constant__` table; no-contraction - `--use_fast_math` on every compile unless the kernel's
annotation carries `fastmath=false` (Metal's spelling), which compiles that text without it, while
`precise=` emits the scalar f32 operators as the correctly rounded intrinsics; `textureGrad` and
`family=` - absent, the module is compute-only, and its dispatch lens is `[cuda_dispatch]` over
the same bindings the other two lenses read. Its second vocabulary tier, `cuda_intrinsics`
(`modules/dasCUDA/ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers`: the `cp.async` copies,
`ldmatrix` and its transposing form `ldmatrix_trans`, the accumulator's lane elements `mma_acc_get` /
`mma_acc_set` with their map `mma_acc_row` / `mma_acc_col`, the block-scale fixup `mma_scale_acc`,
`bar_sync`, `byte_perm`, the clock and inline PTX, and the FP4 tensor rung - the e2m1 fragments,
`mma_block_scaled`, `mma_block_scaled_mx`, `mma_scale_cols`, `cvt_e2m1x2`, `cvt_ue4m3`, the
`__DAS_ARCH_A__` arch suffix a text that uses them takes), is CUDA-only by construction - every
declaration of the module is a member, a new one included - a body that calls one is a CUDA-only
kernel, and the dasLLAMA bodies that do (the codebook word map's permute and the nv4 GEMV's
`Nv4GemvPrmtT`, the int8 MMQ tile `MmqT`, the FP4 leaf `MmqFp4T` with its feeds `Fp4FeedT` and
`ArRqFp4T`, the chunked deltanet scan `DnScanChunkCuT`) are the CUDA home's own. Deliberate, target-specific.
