# Refuted ideas

This file keeps ideas that were tried and measured slower or worse, so nobody spends the time on them again. A reader
about to try a new kernel form or serving change greps this file for the kernel's or function's name first. An entry
whose code no longer exists is deleted.

# CPU

## The smmla tile seats on Apple cores

**Code:** `harness/smmla_probe.das`, `performance/defaults/arm-i8mm.tune-defaults.json`.
**Idea:** run the q8q8 and kq tiles on the i8mm `smmla` instruction instead of the NEON `sdot` tiles on Apple M-series,
over a k-group-8 plane (kg8: each row pair's eight k bytes side by side, the operand `smmla`'s 2x2 multiply reads), at
four and eight rows, two or four K blocks a step and one or two row groups a tile.
**Lost because:** an Apple core issues `smmla` on one NEON pipe (32 MACs a cycle) while `sdot` issues across four pipes
(16 MACs each), and the tile's memory traffic and the kg8 re-layout eat the rest of `smmla`'s register-level lead. The
`arm-i8mm` profile picks an `sdot` perm for every tile, so the stamped families carry no `smmla` perm and no kg8 plane.
**Where it lost:** Apple M3 and M5 CPU, the q8q8 tile race - the best `smmla` seat about 21% slower than the NEON seat
on M5.

## Byte-expanded K5 and K6 planes in memory

**Code:** `unpack_kq_panel_grp` in `dasllama/dasllama_repack.das`.
**Idea:** store K5 and K6 weight planes one byte a weight in memory, so neither prefill nor decode unpacks bits.
**Lost because:** CPU decode is bound by the plane bytes it streams, so wider planes cost decode in direct proportion;
the batch walk instead unpacks a per-token-block byte panel from the packed planes and gets the same prefill.
**Where it lost:** Apple M1 Max CPU, Qwen3-4B Q5_K and Q6_K - prefill level, decode 20 to 30% slower.

## Padding a two-row verify to the four-token tile

**Code:** `kq_batch_cell_gen` and `kq_tile4_gen` in `dasllama/dasllama_math_gen_kq_walk.das`.
**Idea:** pad the speculative round's two-row verify to the four-token kq tile with zero rows instead of running two
single-row GEMV passes.
**Lost because:** the kq batch path is compute-bound, about half dequant and half dots a row, so the two padded rows
cost nearly as much as real ones.
**Where it lost:** Apple M5 CPU, Qwen3.8-27B Q4_K_M verify - the verify's `mm_gemm` about 23% longer.

## One walk order for the f32 GEMM

**Code:** `gemm_f32` and `gemm_f32_jo` in `dasllama/dasllama_math.das`.
**Idea:** fold the row-blocks-outer and column-blocks-outer f32 GEMM walks into one.
**Lost because:** the column-blocks-outer walk wins where B is wide and streamed once (the ASR scores), and the
row-blocks-outer walk wins tall square shapes, so neither serves the other's shapes.
**Where it lost:** Apple M5 and Zen 4, the deltanet chunk and ASR attention shapes - each walk leads the other by up to
about 17% on its own shapes.

## A blocked CPU prefill attention form

**Code:** `AttnPrefillMode` (`classic`, `flash`) in `dasllama/dasllama_common.das`.
**Idea:** reuse each K/V row across a block of eight queries in CPU prefill attention.
**Lost because:** the classic form's score-row reuse already gets what the K/V reuse would, so the blocked form adds
nothing and only classic (the bit-exact reference) and flash (the default) exist.
**Where it lost:** gemma-4-E2B Q8_0 prefill at 2048 tokens - within about 5% of classic on Apple M5, level on Zen 4.

## One slice over every kv head in decode attention

**Code:** `harness/cpu_asr_race.das` (`kpass_heads`, `kpass_rows`), the `attn_chain` stage in
`dasllama/dasllama_blocks.das`.
**Idea:** re-order the CPU decode attention chain's work units from (kv head, slice) to one slice over every kv head,
since that order streams the K pass twice as fast.
**Lost because:** the chain's wall time sits outside the K pass, so a faster K pass does not shorten the chain.
**Where it lost:** Granite Rapids, the ASR decode with f16 K/V - `attn_chain` level, within the run's noise.

## The AMX bf16 perm over the bias-128 plane

**Code:** the `amx_bf16` perms and the `vpdpbusd` `bias = 128` perms in `dasllama/dasllama_math_gen_q8.das`.
**Idea:** stamp the `amx_bf16` perm over the bias-128 int8 plane, because the vnni512 class's bias-128 lattice leads
the amx class's.
**Lost because:** the amx perm's panel must un-bias the plane and its GEMV and `tile4` companion ride the biased lattice,
which costs more than the bias saves.
**Where it lost:** Granite Rapids, gemma-4-E2B Q8_0 - about 5% slower on both tg128 and tg128 at four streams.

## Folding the iq1 offset term per superblock

**Code:** `iq1sq8_rm_gemv_gen` and `iq1mq8_rm_gemv_gen` in `dasllama/dasllama_math_gen_rows_kq.das`.
**Idea:** take the iq1 row-major GEMV's offset term as one vector product a superblock, or load iq1s's strip scales
with one vector load.
**Lost because:** the per-strip fold of the offset term (`9 x` the strip's activation sum) is already cheap, and
either reshaping costs more than it saves.
**Where it lost:** Zen 5, one lane - 13 to 25% slower.

## The int8 matrix-unit tile

**Code:** `amx_bf16_tile` in `dasllama/dasllama_gemm_tile_amx.das`, the q8 and superblock tile families in
`dasllama/dasllama_math_gen_q8.das` and `dasllama/dasllama_math_gen_kq_*.das`, `performance/defaults/x86-amx.tune-defaults.json`.
**Idea:** run the q8 and superblock tiles on the AMX int8 tile multiply (`TDPBSSD`): a value form, a `latch` form that
names fixed tile registers and leaves the tile config to a companion, and a `pipe` form that folds one block's scales
while the next block multiplies.
**Lost because:** the int8 tile sums in int32 and every quant format carries a scale every 32 weights, so the tile is
stored and its sum scale-folded every block (`ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile`), where the bf16 tile
folds every scale into its panel once and keeps its sum in the unit across all of K.
**Where it lost:** CPU, the `x86-amx` class, the q8 and superblock tiles - its profile picks no int8 matrix perm; the
margin is not kept.

## Other digit extractions in the x64 TQ1_0 tile

**Code:** `tq1q8_tile_gen` in `dasllama/dasllama_math_gen_kq_nibble.das`, `tsb_trits` in `dasllama/dasllama_gemm_tile_sb.das`.
**Idea:** take a TQ1_0 trit on the 256- and 512-bit perms by a 16-bit multiply-high (`mulhi`) or by nibble tables
(`shuf`), in place of the two rounding byte averages (`ARCHITECTURE_ENGINE_FORMATS_TQ2.md#tq1-trit-columns`).
**Lost because:** the rounding averages and the saturated subtract are the target's own byte instructions (VPAVGB,
VPSUBUSB), where the multiply-high (VPMULHUW) works in 16-bit lanes and the tables add a shuffle a nibble.
**Where it lost:** CPU, the `x86-avx2` and `x86-vnni512` classes - each profile picks the rounding-average perm; the
margin is not kept.

## Four-lane sums in the disk-order Q4_K dot

**Code:** the `KqTag_k4` arm of `dot_kq` (`dasllama/dasllama_math_default.das`).
**Idea:** keep each sub-block's dot in four int lanes with `idot4`, multiply the lanes by the scale, and add the four
lanes together once per superblock. The shipped dot calls `idot`, which returns one sum, for each 16-byte vector.
**Lost because:** on x86-64 the 16-byte `idot4` is generic IR that LLVM turns into widening multiplies and shuffles,
where `idot` is one VPDPBUSD and a lane sum. dasAsm, which has the instruction for both, gains from it.
**Where it lost:** CPU, Zen 4, Q4_K, the LLVM JIT - the row takes 2.9 times as long.

## Other ways to bring the NVFP4 scale decode into the disk-order dot

**Code:** the `KqTag_nv4` arm of `dot_kq` (`dasllama/dasllama_math_default.das`), `ue4m3_half_f32`
(`dasllama/dasllama_gpu_math.das`).
**Idea:** keep one scalar decode per sub-block and remove the call into another module: put `[inline]` on
`ue4m3_half_f32`, or on it and `ue4m3_mag_half`, or make both generics.
**Lost because:** each superblock still needs sixteen scalar decodes, where `sb_ue4m3_halves` decodes them as two vectors.
`[inline]` also splices into every shader that calls the function.
**Where it lost:** CPU, Zen 4, NVFP4, the LLVM JIT - the row takes 1.6 to 1.9 times as long.

# Vulkan

## Reading a shared routed expert once for all rows

**Code:** the routed down GEMV `iq4nl32_gemv_n_cls` in `dasllama/dasllama_vulkan_classes.das`, the
`DASLLAMA_MOE_TRACE` pick trace.
**Idea:** decode each routed expert's weight row once for every slot of a step that picked the expert, dotting it
against each member slot's hidden row.
**Lost because:** a routed slot's cost on this device is its dots and its activation loads, not its expert's bytes,
and the cache does not serve repeated picks as it does on Apple GPUs.
**Where it lost:** Radeon 8060S, Flash-Next Coder IQ1_M (IQ4_NL down stacks) - 12 to 20% slower at two to four rows,
and at most a third of the down stage saved at sixteen rows.

## Other shapes of the one-row IQ4_NL down GEMV

**Code:** `iq4nl32_gemv_cls` (`Blk32GemvRunT`) in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** hold a lane's activation block in registers over a run of 32 rows, also fetch four rows' weight words
together, or run sixteen lanes a row and two rows a subgroup.
**Lost because:** the one-row down GEMV on this device is bound by what it reads, and none of the three shapes reads
less; each only adds work to a row.
**Where it lost:** Radeon 8060S, Flash-Next Coder IQ1_M at one row - 13 to 62% slower.

## Summing the host's routed experts on more threads

**Code:** `vk_rdec_set_host_experts` in `dasllama/dasllama_vulkan_decode.das`, `DAS_JOBQUE_THREADS`.
**Idea:** sum the routed experts the host serves on 64 threads instead of 16.
**Lost because:** the host's expert sums are DRAM-bound and 16 lanes already draw the bandwidth, so extra lanes only
pay in the per-layer joins between the token command's segments.
**Where it lost:** Threadripper 3990X (64 cores), Flash-Next UD-IQ4_XS - about 14% slower.

## A 256-row flash tile at a head of 256

**Code:** `FaH256WT` in `dasllama/dasllama_vulkan_classes.das`, `DASLLAMA_VK_FA_WIDE`.
**Idea:** widen the cm2 flash-attention tile at a head of 256 from 128 query rows to 256.
**Lost because:** the 256-row tile is slower, not faster, so the wide stamps stop at 128 rows.
**Where it lost:** RTX PRO 4500, Qwen3.8-27B, a 3785-row window behind 61k keys - the flash stage twice as long.

## A tile that reads sixteen token rows at once

**Code:** `q8_batch_cmi8_cls` and the N-column GEMVs (`q8_gemv_n8_cls`) in `dasllama/dasllama_vulkan_classes.das`,
`harness/vk_gemv_probe.das`, `harness/vk_gemm_probe.das`.
**Idea:** serve sixteen token rows with one tile form, or a sixteen-column stamp of the N-column shell, instead of two
eight-column N-column passes.
**Lost because:** the int8 KHR tile spills its 32-k products to shared memory for the scales, the cm2 tile is bound by
its weight decode to f16 rather than by its columns, and a sixteen-column stamp takes no less than two passes.
**Where it lost:** RTX PRO 4500, a 5120 x 17408 plane - the int8 tile about 10% slower than two passes on Q8_0, the cm2
tile about the same as two passes on Q4_K.

## Removing the verify's recurrent rollback copies

**Code:** `rd_encode_roll_copy` in `dasllama/dasllama_vulkan_decode.das`.
**Idea:** take the recurrent rollback copies out of the speculative verify command.
**Lost because:** the copies are a small part of the verify, so removing them buys too little to replace a device
rollback that needs no host snapshot and no replayed step.
**Where it lost:** a hybrid MoE's three-row verify on the 35B - the copies are about 2% of it.

## The greedy chain on the Vulkan home

**Code:** `vk_rdec_chain_wanted` and `rd_chain_settle` in `dasllama/dasllama_vulkan_decode.das`, `DASLLAMA_VK_CHAIN`.
**Idea:** submit the next greedy step behind the running one before the host reads its pick, so the GPU never idles
between steps.
**Lost because:** the served decode reads slower under the chain than without it, and a warm request's first token
waits longer; the chain ships off.
**Where it lost:** the Vulkan home, the 35B served decode - about 1.5% slower.

## Landing logits in uncached host memory

**Code:** `rd_xlog`, `xfer_submit_after` and `RDec.log_xfer` in `dasllama/dasllama_vulkan_decode.das`.
**Idea:** land the token command's logits in uncached host memory, or have the classifier write straight into host
memory, instead of a copy into cached host memory.
**Lost because:** an uncached target leaves the copy as slow as before and makes the host's read of the logits slow,
and the classifier's scattered writes across the bus cost far more than the copy.
**Where it lost:** RTX PRO 4500 - the classifier writing into host memory costs about eight times the whole step.

## Splitting the E-series branch past some column count

**Code:** `RLayer.ple_fused` in `dasllama/dasllama_vulkan_decode.das`, `Q8GemvPleAct` in
`dasllama/dasllama_vulkan_classes.das`, `DASLLAMA_VK_FUSE`.
**Idea:** let the N-row command split the E-series fused act + requant + proj branch once the column count grows.
**Lost because:** the fused branch wins at both ends of the admission, so the N-row command takes the one-row command's
pick at every column count.
**Where it lost:** gemma-4 E4B on the cm2 arm - the split form about 5% slower at two streams and 3% at eight.

## A float4 layout of the deltanet scan's lane shards

**Code:** `dn_scan_cls` in `dasllama/dasllama_vulkan_classes.das`, the `DnScanT` template both discrete homes stamp.
**Idea:** keep each lane's 16 state rows contiguous and read them with four float4 loads an operand.
**Lost because:** the interleaved rows of the scalar form (and of the reference shader) load better than the
contiguous float4 rows.
**Where it lost:** the Vulkan window on the deltanet hybrids - both the scan and the window slower; the margin is not
kept.

## A guard inside each unrolled state load

**Code:** `dn_step_cls` in `dasllama/dasllama_vulkan_classes.das` (its body in
`dasllama/dasllama_gpu_kernels_discrete.das`).
**Idea:** unroll the deltanet step's 64 state loads with a bounds guard on each copy.
**Lost because:** a guard per copy puts each load in its own block, so the sums wait on the loads one by one; the step
issues its loads unguarded and straight-line, a short part re-reading its last row.
**Where it lost:** the Vulkan decode on the deltanet hybrids - slower than even the rolled loop; the margin is not kept.

## The deltanet step computing its own beta and alpha

**Code:** `dn_step_cls` and the `RouterGemv` beta/alpha dispatch in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** compute the beta and alpha dots inside the deltanet step instead of in a separate GEMV dispatch.
**Lost because:** the beta/alpha GEMV already co-runs under the qkv and z GEMVs for free, so moving its dots into the
step only lengthens the step.
**Where it lost:** the 0.8B and 9B hybrids on the Vulkan decode - slower; the margin is not kept.

## A cheaper barrier form between dependent dispatches

**Code:** the `barform` and `lastwg` arms of `harness/vk_gemm_probe.das`, `cls_ar`.
**Idea:** chain the decode token's dependent dispatches through a lighter barrier - compute-only, shader access bits
alone, a buffer barrier on the row, execution-only, or a hazard barrier naming only the op's own stage.
**Lost because:** the hop's cost is the dependent dispatch itself, not the barrier's scope, so every form costs the same
hop and the chained-dispatch floor does not move.
**Where it lost:** RTX PRO 4500 - every form about 4.7 us a hop at dim 1152; only the RTX 5060 Ti charges the global
barrier about a fifth more than a compute-only one.

## Row kernels over 32-element register arrays

**Code:** `ArBase` and `quant32` in `dasllama/dasllama_gpu_kernels_discrete.das`.
**Idea:** unroll the row kernels (the residual step, `quant32`, the gemma-4 combine) over 32-element register arrays
with their loads first, to shorten each hop of the decode chain.
**Lost because:** the arrays spill at wide rows, so the loads go through memory anyway.
**Where it lost:** gemma-4 26B (dim 2816) - the combine more than twice as slow, the residual step about 40% slower.

## The q8 GEMV taking two block steps a turn

**Code:** `q8_gemv_cls` in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** have each turn of the q8 GEMV's loop take two block steps.
**Lost because:** the wider turn adds register pressure without reading the plane faster.
**Where it lost:** gemma-3-1b - the down GEMV about 13% slower, the classifier about 9% slower.

## The E-series step riding the act GEMV

**Code:** `Q8GemvPleAct` in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** run the E-series branch's residual step as the last-arriving workgroup's epilogue of `Q8GemvPleAct`, saving
a hop.
**Lost because:** eighty workgroups publish and the last one runs a 2560-wide step alone, which costs the token more than
the hop it saves.
**Where it lost:** gemma-4 E4B and E2B - tg128 about 1 to 1.5% slower.

## Other block terms for the low-bit decode GEMV

**Code:** `q20_gemv_cls` and `q10_gemv_cls` in `dasllama/dasllama_vulkan_classes.das`, `ProbeLowbitGemvT` (`UNS`,
`SEL`) in `harness/vk_gemv_probe.das`.
**Idea:** dot the q20 and q10 codes as unsigned lanes with the activation sum taken off the integer dot, or (q10) keep or
negate each activation byte by its bit.
**Lost because:** the signed lanes (q20's q - 1, q10's +-1) need no correction term; the unsigned form ties at best and
the per-bit select makes the kernel ALU-bound.
**Where it lost:** Radeon 8060S, summed over the served shapes - unsigned q20 about 7% slower, the q10 select about half
again slower.

## Splitting a low-bit GEMV row over fewer lanes

**Code:** `q20_gemv_cls` and `q10_gemv_cls` in `dasllama/dasllama_vulkan_classes.das`, `ProbeLowbitGemvT` in
`harness/vk_gemv_probe.das`.
**Idea:** run a q20 or q10 decode GEMV row on 16 or 8 lanes instead of the whole subgroup.
**Lost because:** a whole subgroup a row reads the plane faster on most served widths; the 8-lane split leads only on
the narrow expert-down widths.
**Where it lost:** Radeon 8060S, summed over the served shapes - the 16-lane split 4 to 16% slower, the 8-lane split 15
to 30% slower.

## Low-bit window columns on the f16 KHR tile

**Code:** `Q20MmqT`, `Q10MmqT` and `MMQ_SKIP` in `dasllama/dasllama_vulkan_classes.das`, `harness/vk_gemm_probe.das`.
**Idea:** serve q20 and q10 routed window columns on the f16 KHR tile instead of their int8 stamps.
**Lost because:** the int8 tile leads at every expert shape, so q20 and q10 stay off `MMQ_SKIP`.
**Where it lost:** Radeon 8060S, Qwen1.5-MoE and Flash-Next expert shapes - the f16 KHR tile 2.5 to 2.9 times as long.

## Staging q10 sign bits as 0/1 lanes

**Code:** `Q10MmqT` (`BITS01`) in `dasllama/dasllama_vulkan_classes.das`, `ProbeQ10Mmq01` in `harness/vk_gemm_probe.das`.
**Idea:** stage Q1_0's sign bits in the int8 window tile as 0/1 lanes, with 2d on the products and -d on the activation
sum.
**Lost because:** the extra term over the activation sum costs more than the staging saves; the tile ships `BITS01` off.
**Where it lost:** Radeon 8060S, the expert shapes summed - about 5% slower.

## Other forms of the Vulkan window flash over a block codec's mirror

**Code:** `FaT`'s `stage_step`, `KvBlkRunT` in `dasllama/dasllama_gpu_kernels_discrete.das`, `FaBlkT` in
`dasllama/dasllama_vulkan_classes.das`.
**Idea:** decode the blocks of a q8_0, tq4 or nvfp4 K/V mirror inside the flash tile in another way: one stamp for the f16
mirror and the codecs; a codec branch at run time instead of a specialization constant; a decode at each matrix load; K and V
loaded together, or their pairs written in one loop; loads and decodes interleaved; a branch around a dead row's loads; no
pad between the staged rows; K staged turned; one stage buffer refilled for V; 128 query rows a workgroup at a head of 512;
the KHR form on a cm2 device.
**Lost because:** the tile waits on its loads, so anything that keeps a step's loads from flying together costs the most: a
branch, a decode between two loads, or a buffer that has to drain before it refills. The staged rows without a pad fall on
each other's shared-memory banks.
**Where it lost:** Vulkan, RTX 5060 Ti, 512 query rows behind 8192 keys, time over an f16 copy of the rows and the f16 tile.
At a head of 256, where the served form reads 0.82 to 0.85: one stamp 2.3 to 3.1, the run-time branch 0.92, the decode at
the load 1.48 to 2.09, K and V together 1.92, no pad 1.65 to 2.15, K turned 1.34 to 1.56. At a head of 512, where it reads
1.01: the refilled buffer 1.75 to 1.80, decodes between loads 1.23, the dead-row branch 1.14 to 1.21, one loop for the pairs
1.07, 128 query rows 1.12 to 1.25, the KHR form 14% over the served one.

# CUDA

## Other N-column GEMV forms on the CUDA home

**Code:** the N-column leaves (`NCMAX`) in `dasllama/dasllama_cuda_classes.das`, `harness/cuda_rows_mma_probe.das`.
**Idea:** take block sums off the leaf's feed, give a lane group four weight rows, or load a K-quant block's words a step
ahead of their decode.
**Lost because:** each form is slower than the kept one, which issues a step's activation loads ahead of its dots and
gives a lane group two weight rows.
**Where it lost:** RTX PRO 4500, the probe's planes - slower; the margin is not kept.

## Other forms of the rows tensor leaf

**Code:** `w_pair_raw` in `dasllama/dasllama_cuda_classes_rows.das`, `harness/cuda_rows_mma_probe.das`.
**Idea:** a leaf block of four warps, the pair's plane words through lane shuffles, the Q8_0 quants as one 64-bit load a
lane, or Q4_0's leaf on signed bytes.
**Lost because:** each form is slower than the kept leaf, which loads a pair's plane words once.
**Where it lost:** RTX PRO 4500, the probe's planes and the batched rows - slower; the margin is not kept.

## The recurrent commit as one graph, deferred state writes

**Code:** `dn_step_cls` and `REREAD` in `dasllama/dasllama_cuda_classes.das`.
**Idea:** replay the recurrent commit's launches as one graph, or defer the recurrent state's write by appending each
step's rank-one update to pending pairs and writing the state every fourth or eighth step.
**Lost because:** the graph is slower than the launches it replaces, and the deferred write runs its deferred steps
faster but its folding step slower; the low-register state read (`REREAD`) reaches the same eight-stream rate with one
state form.
**Where it lost:** RTX PRO 4500, Qwen3.8-27B Q4_K_M - the deferred write ahead at sixteen streams and behind at two and
four; the margin is not kept.

## The greedy chain on the CUDA home

**Code:** `crd_chain_submit` and `cud_rdec_chain_wanted` in `dasllama/dasllama_cuda_decode.das`, `DASLLAMA_CUDA_CHAIN`.
**Idea:** launch the next greedy step's graph behind the running one before the host reads its pick.
**Lost because:** the GPU idles only about 5% of a one-row decode, the plain decode still reads slower under the chain
on real prompts, and a fed id that misses the pick runs a step twice; the chain ships off.
**Where it lost:** the CUDA home, Qwen3.5-0.8B Q8_0 one-row decode on real prompts - about 5% slower.

## Other forms of the token step's indexer scores

**Code:** `QsaScoreHeadsCuT` and `QsaScoreMmaCuT` in `dasllama/dasllama_cuda_classes.das`,
`harness/cuda_qsa_score_lab.das`.
**Idea:** decode an FP8 key an element at a time by hand under the scalar stamp, issue the scalar stamp's key loads a
step ahead, give a workgroup a stride of its row's blocks in a loop, or widen the workgroup to 512 or 1,024 threads.
**Lost because:** the scalar stamp's time is its convert and multiply-add an element a head, which neither the bytes
nor the loads cut; the loop makes the compiler hold the query head in registers, 100 a thread where the stamp takes 44,
so half the blocks stay resident; the f16 product is the kept form.
**Where it lost:** the CUDA home, RTX PRO 6000, the Qwen4-35B's sixteen-row step - the hand decode level with half keys,
the strided loop about twice the scalar stamp's time, the wider workgroups slower; their margin is not kept.

## Other forms of the indexer's selection

**Code:** `QsaSelectT` in `dasllama/dasllama_gpu_kernels_discrete.das`, `QsaSelectWideCuT` in
`dasllama/dasllama_cuda_classes.das`, `harness/cuda_qsa_select_lab.das`.
**Idea:** narrow a full bin through two further histograms, leave early on a bar of zero, or count the ties ahead of a
thread off a subgroup prefix and one barrier in place of the shared scan.
**Lost because:** a row's selection is one workgroup on one SM and its time is its passes: the further histograms add
passes, and a barrier among idle threads costs next to nothing, so the early exit and the prefix save none.
**Where it lost:** the CUDA home, RTX PRO 6000 and RTX 5060 Ti, sixteen rows of 4,000 seen blocks - the three-level
histogram about 45% slower in the served step and 25% in the lab; the other two level.

## A ranked top-k for a routed layer's picks

**Code:** `GkTopKRow` in `dasllama/dasllama_gpu_kernels_common.das`.
**Idea:** take each subgroup's eight largest logits by shuffles, then rank the 64 candidates in one pass - two barriers
a launch where the kept form takes two a pick.
**Lost because:** the rank pass costs what the barriers it removes cost.
**Where it lost:** the CUDA home, RTX PRO 6000, the Qwen4-35B's routed layers at eight picks of 256 - about 10% slower.

## Other forms of the token step's router and indexer projection

**Code:** `TokRouterCuT`, `TokRouterMmaCuT` and `tok_router_lanes` in `dasllama/dasllama_cuda_classes.das`,
`harness/cuda_router_lab.das`.
**Idea:** run the router on the window's `RouterGemmHalf` or on the f16 tensor tile (`F16GemmCm2T`) over rows re-laid as
halves, unroll its column loops under a live-count guard, take 512 threads a row only where every row stays resident,
or run the indexer's projection on the f16 product.
**Lost because:** the tiles are sized for a window's rows, not sixteen; the guard costs more than the dead columns it
skips; beside the other stream's q/k/v projection a second wave of 512-thread rows costs less than a chain twice as
long; and the projection ends no sooner on the product, since the attention waits on the q/k/v leaf.
**Where it lost:** the CUDA home, RTX PRO 6000 (the guard on RTX 5060 Ti), the Qwen4-35B's sixteen-row step - the tiles
four to eight times slower, the guard about 50%, the resident-only rule about 40% on the projection, the product level.

## Other placements of the picked experts' launches

**Code:** `KqGemvNv4Xb` and `Q8kRequant` in `dasllama/dasllama_cuda_classes.das`, the routed layer's side stream in
`dasllama/dasllama_cuda_decode.das`, `harness/cuda_moe_lab.das`.
**Idea:** give the down launch four lanes a row (four blocks in flight a lane), issue its two last blocks together, fork
the shared expert's side stream after the router and the top-k, or run the experts' requant on a second side stream.
**Lost because:** the down launch is bound by its arithmetic, not by loads in flight; a side stream's launches queue
behind the picked experts' blocks and run after them, so forking later or adding a stream starts nothing sooner.
**Where it lost:** the CUDA home, RTX PRO 6000 and RTX 5060 Ti, the Qwen4-35B's NVFP4 experts - four lanes about 70%
slower, the paired blocks about 25%, the late fork about 5% of the step, the second stream level.

## The recurrent step writing the rows leaf's feed

**Code:** `DnStepFusedT` in `dasllama/dasllama_gpu_kernels_discrete.das`, `CuRowsMmaRelayQ8` in
`dasllama/dasllama_cuda_classes_rows.das`.
**Idea:** land the step's Q8_0 o rows in the rows leaf's feed inside the step, so no re-lay launches ahead of the out
projection.
**Lost because:** the out projection straight after the step takes longer than the re-lay and the projection together;
the cause is not established.
**Where it lost:** the CUDA home, RTX PRO 6000, the Qwen4-35B's sixteen-row step - forty launches fewer and the step
about 1.5% longer.

## Other load forms of the fused recurrent step

**Code:** `DnStepFusedT` and its `WIDE` stamp in `dasllama/dasllama_gpu_kernels_discrete.das`,
`harness/cuda_dn_step_lab.das`.
**Idea:** under eight halves a load, read each state row twice in place of holding its words, or lay a lane's threads
side by side and sum the columns by subgroup shuffles with no barrier between the sums and the write.
**Lost because:** eight held words a thread cost no groups in flight, so the second read buys nothing; under the
shuffle form a subgroup's loads spread over sixteen rows a step in place of two.
**Where it lost:** the CUDA home, RTX PRO 6000 and RTX 5060 Ti, a half state of 32 heads of 128 - the second read about
5% slower, the shuffle form about 20% on the larger card and 10% on the smaller.

## One tensor product a product in the chunked recurrent scan

**Code:** `DnScanChunkCuT` in `dasllama/dasllama_cuda_classes.das` (the `a1 b0`, `a0 b1`, `a0 b0` products of every
site, over `split_pair`'s halves and the halves of their residues).
**Idea:** keep the halves' product alone, one tensor product a product where the scan runs three - a delta rule computed in one half-width product a site.
**Lost because:** the products are not what the scan waits on, and the residues are what keeps the state a float's:
the scan's launch moved 12%, a prompt add 1%, and the rows moved further than the model's own tolerances.
**Where it lost:** RTX PRO 6000, Qwen4-35B NVFP4, an add of 3,800 tokens behind 39,500 - `dn_scan_chunk_pre_st16` 646
us a layer to 567, the add 206.1 ms to 203.7; a 50,000-token prompt and sixteen fed steps against the three-product
rows - a logit off by 1.4 to 4.5 a row, where a step's rows sit 8 to 22 apart, and the argmax changed on two of the
seventeen rows.

# Metal

## Reshaping the fused routed-expert pair's dispatch

**Code:** `routed_experts_fused` in `dasllama/dasllama_metal_decode.das`, `harness/moe_pair_race.das`,
`harness/moe_pair.metal`.
**Idea:** four rows a simdgroup with gate and up in one loop, dedupe shapes that decode a shared expert once, the (stream,
slot) pairs as the fastest grid dimension, or the slot loop unrolled or split over simdgroups.
**Lost because:** the pair already streams its distinct bytes near the fabric's rate and its repeated picks cost little,
so the routed block is at its byte floor; the four-rows form's raw lead does not survive the step.
**Where it lost:** M5 Max, the 35B's eight-row verify - four rows a simdgroup about 5% faster in the raw race and about
1% slower in the step; every dedupe shape slower.

## The NextN round over a routed-expert trunk

**Code:** `serve_mtp` in `performance/model_specs.das`.
**Idea:** run the NextN self-speculative round on Metal over a routed-expert trunk, as on a dense one.
**Lost because:** each verify row reads its own routed experts, which are most of the step's bytes, so a verify row
costs about one plain step and the round loses at every depth; a dense trunk's rows stay cheap to four.
**Where it lost:** M5 Max, `Qwen3.6-35B-A3B-MTP-IQ4_XS-pure.gguf` - about 17% slower than plain decode at depth 1, and
worse deeper. The UD-Q4_K_M file (`Qwen3.6-35B-A3B-MTP-UD-Q4_K_M.gguf`) is another file, which this reading does not cover.

## Other mappings of the block-codec decode attention

**Code:** `harness/attn_d_codec_race.das` (`enc_attnd_codec`).
**Idea:** read the block-codec K/V quants as 16-bit words, or map eight lanes a key with shuffle reductions, instead of
the per-key loop.
**Lost because:** the hardware reduction is the cheap part of the per-key loop, so a remapping has nothing to save.
**Where it lost:** Apple M-series, the 30B shape over q8_0 and tq4 K/V - neither beats the per-key loop; the margin is
not kept.

## Register-resident x over several weight rows

**Code:** `MetalKqMvB8K4` and `MetalKqMvB2K4R2` in `dasllama/dasllama_metal_kernels.das`,
`benchmarks/matmul/bench_metal_kq_race.das`.
**Idea:** hold x in registers and walk it over four or eight weight rows, the qmv_wide shape, for the K-quant
small-batch GEMV.
**Lost because:** sixty-four floats of x spill, and the four-row two-column form that holds its registers only reaches
the production form.
**Where it lost:** M1 Max and M5 Max, Qwen3.6-27B's k4 shapes - 0.17 to 0.87 of the single-row passes' rate.

## Codebook and staging variants of the 4-bit expert GEMVs

**Code:** `MetalMoeGemvIq3sF4` in `dasllama/dasllama_metal_kernels.das`, `enc_moe_gemv`.
**Idea:** sixteen rows a threadgroup, the grid read from constant memory, the q40 codebook folded to arithmetic, or the
iq4 codebook held in registers as four packed words.
**Lost because:** a 4-bit expert GEMV's time is not in its codebook read or staging; constant reads scatter, and seven
ALU ops a nibble lose to one threadgroup read.
**Where it lost:** Apple M-series, the gathered expert GEMVs - from level to about a quarter slower.

## Telling a tensor op its tile's live row count

**Code:** the `ADAPT` arm of the routed tile walk in `dasllama/dasllama_metal_prefill.das`.
**Idea:** set the A tensor's row extent to the tile's live rows, so a short tile costs less.
**Lost because:** a partial extent takes the op's edge path, which is slower, so a short tile is served by a smaller op
(8, 16 or 32 rows) instead.
**Where it lost:** Apple M-series, a 2048 x 2048 x 2048 half GEMM - a 32-row tile at 24 live rows about twice the time
of 32.

## A whole-map anchor buffer for the post-idle ramp

**Code:** `metal_residency_set_heartbeat` in `dasllama/dasllama_metal_common.das`, `harness/residency_ramp_probe.das`.
**Idea:** pin the whole mapping as one no-copy anchor buffer, or audit per-buffer tracking, to cut the GPU's slow first
step after an idle spell.
**Lost because:** neither the residency collect nor the residual ramp is host-page work, and the resource count is not
the lever; the residency-set heartbeat alone removes the ramp.
**Where it lost:** Apple M1 Max, after a 3 s CPU burn - the anchor buffer level with no anchor.

## Fusing a norm with an add that arrives late

**Code:** `MetalPreAddRms` in `dasllama/dasllama_metal_kernels.das`, `DASLLAMA_METAL_FUSE`.
**Idea:** fuse the shared branch's post-FFN rms with the add that follows it, as `MetalPreAddRms` fuses the pre-norm pair.
**Lost because:** the add waits on the routed branch, so the fusion serializes the norm behind the branch it used to
overlap, and removes no barrier level; a fusion off the critical path cannot help.
**Where it lost:** gemma-4 26B Q4_K_M decode - about 1% slower.

## An integer-compose decode of the Q5_1 fifth bit

**Code:** `RP_Q51IC` in `benchmarks/matmul/bench_metal_moe_lab.das`.
**Idea:** compose the Q5_1 MoE GEMV's fifth bit with an integer or-shift before the convert instead of the select chain.
**Lost because:** the dot is issue-bound in its shift and mask decode whatever the compose shape; a win needs a
different decode strategy, such as amortizing over several blocks a thread.
**Where it lost:** the Q5_1 MoE down GEMV in the lab - level, about 1%.

## Vector loads of the q8 weight bytes

**Code:** `MetalQ8Gemv` in `dasllama/dasllama_metal_kernels.das`.
**Idea:** read the one-row q8 GEMV's weight bytes as two aligned ushort loads and unpack them, instead of four scalar
loads.
**Lost because:** the one-row q8 GEMV is bandwidth-bound near the device's ceiling, so fewer load issues save nothing and
the unpack adds ALU.
**Where it lost:** Apple M1 Max, gemma3-1b one-row decode - about 2% slower.

## Other layouts for the window flash at a head of 512

**Code:** `harness/flash_split_race.das`, `harness/_flash_split_kernels.das`; the engine's stamp is `MetalAttnFlashSplit512`.
**Idea:** beat the score slab's pair at gemma-4's head-512 layers with another one-pass layout than four simdgroups of 128
dims summing their partial scores every sixteen keys: the scores exchanged once per 64 keys (`KS = 4`); the tile's rows the
query heads that share one K/V head; each simdgroup scoring its own sixteen keys over the whole head; the
step's K and V staged into threadgroup memory once for 32 or 48 rows (the CUDA home's wide tile).
**Lost because:** the 64-key exchange holds 32 scores a lane and spills; head-sharing gains nothing, the cache already serves
the K/V re-reads; a whole-head score row is a 256-element left operand a lane and spills; staging takes four barriers a
step, and 32 KB of threadgroup memory leaves no room to double-buffer it.
**Where it lost:** Metal, the M5 Max, 16 query heads over 2 KV heads, 64 to 4096 rows behind 8K and 120K keys - 1.1 to 4.6 times
the four-part stamp.

## A sixteen-row tile for the window flash's small heads

**Code:** `harness/flash_split_race.das`.
**Idea:** halve the key-split flash's tile to sixteen rows at heads of 128 and 256, for more threadgroups on short windows.
**Lost because:** every row group re-reads the step's K and V, and the split rule already fills the grid.
**Where it lost:** Metal, the M5 Max, 64 to 4096 rows behind 8K and 120K keys - 1.1 to 1.36 times the 32-row tile.

## Fewer rows a tile for the simdgroup window flash

**Code:** `harness/flash_sg_race.das`, `harness/_flash_sg_kernels.das`; the engine's stamps are `MetalAttnFlashSg*`.
**Idea:** give the key-split flash on 8x8 simdgroup matrices eight or sixteen rows a threadgroup instead of 32, the
eight-query tile, for more threadgroups on short windows.
**Lost because:** a threadgroup loads each step's K and V matrices from device memory once for all its rows, so fewer rows
load them more often, and the split rule already fills the grid.
**Where it lost:** Metal, the M5 Max under `DASLLAMA_METAL_TENSOR=0` and the M1 Max, 64 to 4096 rows behind 8K and 120K
keys - eight rows 0.38 to 1.01 of the staged trio and sixteen 0.27 to 0.84 on the M5 Max against the 32-row stamp's 0.24 to
0.57, at heads of 64 to 256; on the M1 Max sixteen rows tie 32 at 64 to 128.

## Four simdgroups for the simdgroup window flash at a head of 512

**Code:** `harness/flash_sg_race.das`, `harness/_flash_sg_kernels.das`; the engine's stamp is `MetalAttnFlashSg512`.
**Idea:** run head 512 on the same four simdgroups as the smaller heads, each a quarter of the head's columns.
**Lost because:** a lane holds 16 accumulator matrices a row group, and the M1's register file spills them.
**Where it lost:** Metal, the M1 Max, 64 to 4096 rows behind 8K and 120K keys - 1.9 to 3.3 times the staged trio at 8 and 16
rows, against the eight-simdgroup stamp's 0.48 to 0.66; on the M5 Max under `DASLLAMA_METAL_TENSOR=0` it ran 0.56 to 0.72
at 16 rows, the eight-simdgroup stamp 0.50 to 0.73.

## A 16-byte copy kernel for the region <-> pool device copies

**Code:** none kept - a `MetalCopyWords` kernel beside `MetalCopyBytes` in `dasllama/dasllama_metal_kernels.das`, which
`device_copy_run` (`dasllama/dasllama_metal_decode.das`) split a run across: the body on the 16-byte grid, the ends a byte a
thread.
**Idea:** move the aligned body of each region <-> pool copy 16 bytes a thread, not one, to cut the cost a paged scheduler pays
when a wave of fresh streams evicts the parked regions.
**Lost because:** no measured cost was there to cut. The wide server bench's requests ask no prefix (`device prefix: none
asked for`), so no region parks and no row goes down to the pool: a pool-on pass logged no pool-down copy and matched the
pool-off pass within 1%. A copy form with no row that exercises it is not kept.
**Where it lost:** the Metal home, M5 Max, Qwen3.6-35B-A3B mlx 4-bit, model bench wide pass - pool on against
`DASLLAMA_DEVICE_POOL=0`: pp4096 at 8 and 16 streams 6054 / 6020 against 6062 / 6040 tok/s, tg128+4096 at 8 streams 536
against 538.

# Towers and media

## Folding TowerRms into ClsArAddRms

**Code:** `TowerRms` and `ClsArAddRms` in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** serve the tower's norm with the residual add-norm class, one class fewer.
**Lost because:** the norm class reads the row once, and the fold adds two plane passes and a 32 KB workgroup array to
the role.
**Where it lost:** the Vulkan audio towers - two extra plane passes a norm, on a role that is about 1% of the gemma4a
chain.

## Folding qwen3v's block chain into tower_ln_chain

**Code:** `tower_qwen3v_chain` and `tower_ln_chain` in `dasllama/dasllama_tower_chains.das`.
**Idea:** run the qwen3v vision tower's block chain through `tower_ln_chain`'s mul_mm arm.
**Lost because:** the fold puts the fused qkv GEMM, its bias row and the rope tables under branches in the whisper and
gemma3v hot chain, and it changes the dispatch order, so no differ gates it.
**Where it lost:** the whisper and gemma3v towers - new branches in their hot chain for no gain in theirs.

## One table for the GPU timestamp ledgers

**Code:** `vt_prof_report` in `dasllama/dasllama_vulkan_common.das`.
**Idea:** fold the tower's per-role ledger, the decode's per-stamp ledger and the prefill's per-layer table into one
table indexed by query-pool slot.
**Lost because:** the decode records its commands once and replays them, so it keeps per-form name lists, while the
prefill re-arms the shared query pool between commands; one slot-indexed table loses the decode's names.
**Where it lost:** the Vulkan home - the fold is a decode restructure plus naming the prefill's 53 positional stamps.

## The f16 tile's l column at 1500 rows

**Code:** `DASLLAMA_CM2_TILE`, `F16GemmCm2T` in `dasllama/dasllama_gpu_kernels_discrete.das`.
**Idea:** run the Vulkan f16 tower tile at the l column for whisper's 1500 rows instead of m.
**Lost because:** the l column reads no faster than m at 1500 rows.
**Where it lost:** the Vulkan home, whisper turbo and tiny on the f16 lane - level, within the run's spread.

## The KHR f16 tile on a cm2 device

**Code:** `F16GemmKhr` in `dasllama/dasllama_vulkan_classes.das`.
**Idea:** serve the f16 tower GEMMs with the KHR f16 tile on a device that has cm2.
**Lost because:** the cm2 tile is the faster tile wherever it exists.
**Where it lost:** a cm2 NVIDIA device, the whisper turbo f16 encode - about 60% slower.

## An unpadded whole-tile path in the f16 tile

**Code:** `F16GemmCm2T` in `dasllama/dasllama_gpu_kernels_discrete.das`.
**Idea:** take unpadded tensor loads where the tile lies wholly inside the plane, as the Q8_0 tiles do.
**Lost because:** the NVIDIA driver lowers the unpadded tensor loads far slower than the padded ones on the Vulkan home,
and the CUDA home gains nothing.
**Where it lost:** the Vulkan home, the whisper turbo GEMM roles - about 1.8 times as long; the CUDA home within -3% to
+5% by shape.

## Two blocks an SM on the CUDA f16 m tile

**Code:** `F16GemmCm2T` (its `min_blocks` bound) in `dasllama/dasllama_cuda_classes.das`, `f16_cm2_col` in
`dasllama/dasllama_cuda_rail.das`.
**Idea:** force two blocks an SM on the CUDA f16 m tile.
**Lost because:** the m tile already runs two blocks an SM at its register count, so the bound buys no occupancy and
constrains the code.
**Where it lost:** RTX 5060 Ti, the f16 audio tower lane - 3 to 5% slower.

## A forced k split at whisper turbo's fc2 site

**Code:** `cut_split_pays` in `dasllama/dasllama_cuda_tower_seat.das`, `DASLLAMA_CM2_SPLITK`.
**Idea:** split the whisper turbo fc2 GEMM's k two, three or four ways on the CUDA home.
**Lost because:** at 1500 rows the 120 m tiles' second partial wave costs less than the reduce.
**Where it lost:** the CUDA home, the whisper turbo encode - up to about 2.5% slower.

## Reading the VAD recurrence's gates a step ahead

**Code:** `GkVadLstm` in `dasllama/dasllama_gpu_kernels_common.das`.
**Idea:** read each step's input gates a step ahead in the silero VAD recurrence.
**Lost because:** the four more live floats a lane pass the 64 registers that a 1024-lane workgroup leaves each lane.
**Where it lost:** the recurrence kernel - about twice as slow on Vulkan, about 13% slower on CUDA.

# Serving

## Cutting the NextN chain on the running product

**Code:** `mtp_round_chain_min_p`, `mtp_draft_prob` and `set_mtp_chain_min_p` in `dasllama/dasllama_common.das`.
**Idea:** stop the NextN head's drafting where the running product of the drafts' probabilities falls under the floor,
instead of each draft's own probability.
**Lost because:** the head's probabilities overstate a deep draft's chance, so the product cuts in the wrong places; the
chain cut tests each draft's own probability.
**Where it lost:** Radeon 8060S, Flash-Next Coder IQ1_M at depths 3 and 6 - up to about 4% under the per-draft floor.

## Self-speculation on the CPU

**Code:** `mtp_auto_arms` in `utils/dasllama-server/openai_server.das`.
**Idea:** arm the MTP self-speculative round by default on the CPU, as on a one-stream GPU slot.
**Lost because:** on the CPU the round's second verify row costs about a second decode step, so the round loses on every
carrier; the server's default arms it only on a one-stream GPU slot.
**Where it lost:** CPU, Qwen3.5 0.8B to 9B and a 35B-A3B MoE at depth 1 - 0.69 to 0.89 of plain decode.

## Other piece counts for the indexer gather of a batched step

**Code:** `metal_qsa_gather_pieces` in `dasllama/dasllama_metal_kernels.das`, `harness/qsa_gather_race.das`.
**Idea:** split each row's walk of its picked keys into fewer or more pieces where a step's rows are sixteen streams', as
the CUDA home sizes its indexer attention's key split to the step's rows.
**Lost because:** the gather's time follows the keys it reads - a row costs the same 14 to 15 us at eight streams and at
sixteen - so the piece count moves it little.
**Where it lost:** the Metal home, M5 Max, Flash-Next's shape at 2051 keys a row - the walk of a model's dense rows, the
one length either stocked indexer model serves -, sixteen rows each over K/V planes of its own - 8 and 16 pieces within 3%
of the kept 33, 4 pieces 6% slower, 64 pieces 10% slower.

## Threadgroup-wide staging of a codec's rows on simdgroup matrices

**Code:** `MetalAttnFlashSgT` under `STAGE` in `dasllama/dasllama_metal_prefill.das`, `harness/flash_codec_race.das`.
**Idea:** decode a codec's K block into threadgroup memory 32 dims at a time and its V block a few eight-key slabs at a time,
every thread of the threadgroup staging, a threadgroup barrier around each stage.
**Lost because:** the barriers dominate: f16 rows copied through the same staging lose as much as the codecs do. Each
simdgroup staging only the rows it reads, behind a simdgroup barrier, runs at or under the f16 flash at heads of 128 to
512.
**Where it lost:** the Metal home, M5 Max, against the f16 flash over the same values, 64 to 4096 rows behind 0 to 120K keys -
1.0 to 1.47 of it, where the kept form runs 0.76 to 1.24.

## A codec's rows staged per simdgroup on the matrix unit

**Code:** `MetalAttnFlashT` under `STAGE` in `dasllama/dasllama_metal_prefill.das`, `harness/flash_codec_race.das`.
**Idea:** on the matrix unit's flash, each simdgroup decodes its own sixteen keys of its dims, as the simdgroup back end's
kept form does, with no threadgroup barrier.
**Lost because:** the matrix unit's tile has several row groups over the same keys, and each decodes them again; the
threadgroup-wide stage decodes a step once for every row group.
**Where it lost:** the Metal home, M5 Max, at a head of 64 - 1.27 to 1.82 of the f16 flash, where the threadgroup-wide stage
over 64-row tiles runs 0.9 to 1.2.

## A codec's matrix-unit flash over 32-row tiles

**Code:** `MetalAttnFlashQ8<hs>` and its siblings in `dasllama/dasllama_metal_prefill.das`, `harness/flash_codec_race.das`.
**Idea:** stage a codec's rows on the f16 flash's own tiles, 32 rows a threadgroup (16 at a head of 512).
**Lost because:** a staged K and V step serves the tile's rows alone, so half the rows pay the same staging twice; 64-row
tiles (32 at 512) halve it, and rows padded off the banks' power of two take heads of 128 to 512 another 0.1 to 0.3 down.
**Where it lost:** the Metal home, M5 Max - 1.04 to 1.45 at heads of 64 and 1.3 to 2.3 at 128 to 512 against the f16 flash,
where the kept form runs 0.8 to 1.3 and 1.1 to 1.6.

## Feeding the matrix unit a codec's K from registers

**Code:** none kept - the lab's register-fed flash (`tmm2d_rx_left` with K as the left operand; the emitter's `tmm2d_rr_*`
right operand filled from registers, its slots' coordinates read off `get_multidimensional_index`).
**Idea:** decode each lane's K elements straight into the matrix unit's operand, no threadgroup memory: K the left
operand with QK transposed, or K the right operand under Q's register left operand, the head's dims permuted so a lane's
slots are four consecutive dims of a key.
**Lost because:** both lose before any decode: the transposed form reads every row group's Q tile off device memory each step,
and the right-operand form runs a head's QK as several 32-dim runs where the device form runs one; every row group also
decodes the same keys. The f16 control of each runs 1.14 to 1.75 of the f16 flash.
**Where it lost:** the Metal home, M5 Max, head 256 - 1.2 to 2.1 of the f16 flash on the codecs, where the staged form
runs 1.1 to 1.6.
