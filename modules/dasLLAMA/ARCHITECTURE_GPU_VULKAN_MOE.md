# dasLLAMA Architecture - the Vulkan resident driver's MoE block

Companion to `ARCHITECTURE_GPU_VULKAN.md`; a section is cited by its anchor. This
document carries the resident driver's routed block in its two eras:
the MoE block of the prefill window with its Q8-fed chain, the whole-model driver's MoE token
command, and the gemma-4 form both eras
take. The kernels the block runs that more than one home stamps - the combine on the residual step
(`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-combine-row`), its gemma-4 form (`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-g4-combine`),
the select that reaches 512 experts two logits a thread (`ARCHITECTURE_GPU_SHARED_ROWS.md#vk-topk-depth`), the routed
weights' scales (`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-wscale`), the fused gate-up GEMV
(`ARCHITECTURE_GPU_SHARED_GEMM.md#moe-gate-up-fused`) and the mx4 tile decode (`ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-mx4-decode`) -
are in `ARCHITECTURE_GPU_SHARED_ROWS.md` and `ARCHITECTURE_GPU_SHARED_GEMM.md`. The window
chain the prefill block runs inside (`ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain`), the recurrent block beside it (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block`), the decode GEMV family's grid codebook buffer (`ARCHITECTURE_GPU_VULKAN.md#kq-gemv-grid-buffer`) and the
tile probe's shared descriptor set layout (`ARCHITECTURE_GPU_VULKAN.md#khrx-shared-set-layout`) are `ARCHITECTURE_GPU_VULKAN.md`'s; the Q8
requant byte store is `ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store`. The
token command's attention and recurrent heads this block's tail follows are
`ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command`. The cooperative-matrix tiles the expert GEMMs run on and
the streamed layers' expert chain are in `ARCHITECTURE_GPU_VULKAN_GEMM.md`, and the lane split
of the decode GEMV family the token command's expert GEMVs take is
`ARCHITECTURE_GPU_SHARED_GEMM.md#kq-gemv-lanes`. What a model has to fit on the card before any
of this runs is in `ARCHITECTURE_GPU_VULKAN_RESIDENCY.md`. The GPU backend
role table these sections build on stays in `ARCHITECTURE_GPU.md#gpu-backends`.

### The MoE block of the prefill window {#vk-prefill-moe-block}

**An MoE layer's window block replaces the dense FFN tail with a routed block on the device;
the attention head and the residual steps are shared.** The whole-model driver admits a MoE
whose expert stacks fit the arena beside its attention quads (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`), and the window then never leaves the device between layers: the routing,
bucketing and combine - the host's on a streamed layer (`ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-expert-chain`) - become
five device stages over the window's FFN-normed rows. The CUDA home runs the same five stages on
the same templates (`ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-kernel-pairs`, the routing kernels'
paragraph) in `crd_window_moe`, its expert pieces on the cm2 tiles (the m pieces on the e column, the
s pieces on the s column; the mx4 stacks on the schedule-fed FP4 leaf,
`ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries`) - the f16-GEMM router route and the KHR arm below
are this home's. Every window millisecond and per-layer
microsecond below is the `DASLLAMA_GPU_PROF=1` window profile (`vk_rdpf`) on the RTX 5060 Ti,
except where a probe arm is named.

- **The router GEMM** rides the cm2 tile where the split-k scratch exists (an f16 feed on a
  cm2 device) and the model width is a 512-multiple: the FFN-normed rows are converted to f16
  into the x feed plane, then `F16GemmCm2` - an f16 x f16 GEMM on the workgroup-scope 128 x 128
  tile with an f32 accumulator, its weights the router plane's f16 rows, the one router form
  on the device - runs eight k chunks into the split-k scratch planes and
  the reduce sums them into the logits (`pf_f16g_enc`). The grid of such a GEMM alone (four
  position tiles by two row tiles on the 35B) leaves the device under-filled, which is what the
  chunks are for. The same class computes the E-series' per-layer-embedding projection, which
  off cm2 takes `F16GemmKhr` instead - the whole-K twin on subgroup-scope 16x16x16 fragments, a
  64 x 64 output tile a workgroup with the x and w^T fragments loaded straight from the planes
  (`ple_proj_shape_ok`: a KHR device at subgroup 32, `dim` and the projected width 16-multiples); its
  store stages each fragment in workgroup memory and lands only the elements inside `rows` and `d`,
  so a width off the 16-lattice (the tower's rel-plane GEMM at 2 npos - 1 columns) never spills a
  fragment's tail into the next row. On a KHR-mode device the same class is the router's route off the split-k one
  (`pf_router_khr`: no gemma-4 router, `dim` a 16-multiple, the window a 32-multiple) over the same f16 feed and rows.
  Off both routes, and on every host layer, `RouterGemmHalf` serves, the span's router
  GEMV batched on the shared tile (`ARCHITECTURE_GPU_SHARED_KERNELS.md#moe-routing-kernels`)
  over the same f16 rows, each x row rounded to a half as the f16 feed rounds it,
  whose 64-wide K step is why the MoE seats ask for a 64-multiple row width.
- **The per-row select** (`TopKRows`, one workgroup per position) is the decode top-k's records
  without the GEMV meta (`TopKRecords` with `META` off) over each row: the softmax, k picks largest-first with ties to the lower index, the
  renormalized or scaled weights - the host `moe_select_core`'s arithmetic - written
  position-major as the picked expert and its weight per slot.
- **The bucket schedule** (`MoeSched`, one workgroup; the 512-thread stamp `MoeSched2` past 256
  experts, `moe_sched_enc`) writes the shared schedule's records and maps
  (`ARCHITECTURE_GPU_SHARED_KERNELS.md#moe-routing-kernels`: a bucket within the s column is one s
  piece, a bigger one whole m columns with the last partial or the s column for the remainder).
  The s pieces run the s stamp and the m pieces the e stamp - the m
  tile's column at the format's own k step, keyed `CM2_TC_E` in the class ladders
  (`ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default`). In mm mode both piece kinds run the KHR
  128 x 128 tile (`ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile`) over the same records and maps -
  a 32-row s piece is an edge tile there, and the workgroup counts agree because a column is one
  tile either way - so a KHR-mode card serves the resident MoE block (`vk_rdec_moe_ok`). The
  per-32 expert rails ride the same pieces through their own `<Fmt>Cm2T` stamps; the mx4 one's
  decode is `ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-mx4-decode`. A real
  window's router is skewed - on the Qwen3-30B-A3B at 512 tokens, 69 of 128 experts route, nine
  hold over 128 rows (the largest 467) - so the ladder runs about 90 column tiles where the s
  column alone ran 175 (`DASLLAMA_GPU_PROF=1` prints the last MoE layer's buckets and both
  counts): the expert planes at 563 / 652 us against 815 / 896 on the s column alone
  (`harness/vk_gemm_probe.das -- moesk:iq2xxs`, that window's profile).
- **The gather, the expert tiles and the act** are the streamed layers' chain's
  (`ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-expert-chain`): the f16 gather scatters
  each position's row into its bucket rows, gate and up run the cm2 tiles over the gathered
  image - each plane's m dispatch then its s dispatch, the two writing disjoint rows of one
  plane under separate hazard bits (`VHZ_GATE_M`, `VHZ_UP_M`, `VHZ_MDN_M`) so they co-run and the
  reader's barrier covers both - the act writes the f16 hidden rows, and down runs the tiles
  again. The window planes carry 128 rows of read slack past the last bucket row (the s and m
  tiles load a partial column unclamped, `ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default`) and hold a
  whole window of `pf_window_rows() x k` bucket rows, so the block never chunks. In mm mode a column the served set
  names runs the int8 tile in place of the KHR one (`pf_expert_cols`, a plane's m pieces then its s pieces, each on the
  tile of its column): an int8 gate or up column reads the window's rows through the int8 feed and the row map, and the
  gather is dispatched only while one of the two columns is f16 (`ARCHITECTURE_GPU_VULKAN_KHR.md#khr-int8-tiles`).
- **The combine rides the residual step:** `ARCHITECTURE_GPU_SHARED_ROWS.md#moe-combine-row`.

The router reads the f32 normed rows, so an MoE layer takes the split add+rms arm at the FFN
site (the fused twins never store `xb`), and the last-layer FFN slice of
`ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain` does not apply to the routed block. The arm's requant of
the normed rows feeds the dense triple alone - the gather takes the f32 rows - so a layer with
no shared expert skips it. On a coopmat2 device in cm2 mode, or in mm mode with the KHR tile, the
expert pieces run on the f16-fed tiles (`rdec_moe_ok` admits every expert format the f16 feed
admits); on any other device - an sdot4, f16 or int8 card, or `DASLLAMA_COOPMAT=sdot4` - they run on
the Q8-fed chain (`#vk-moe-q8-chain`). Q5_1 rides the schedule's s and e stamps (`Q51Cm2T`, the
per-32 plane verbatim, `BLKW` 32) and the token command's `Q51Gemv` over Q8_0 activations
(`Blk32GemvT`, one lane a block), so a 704-wide down stack rides its own format where the K-quant
rails' 256-multiple rule would demote it to q8; a dense q51 plane takes the same GEMV and the s tile
(`ARCHITECTURE_GPU_VULKAN.md#vk-b32-window-gemm`). The per-32 IQ4_NL plane (`iq4nl32`) rides the
same admission on its own stamps (`Iq4nl32Cm2T`, the codebook staged as the kq iq4 tiles stage it;
`Iq4nl32Gemv` through `iq4_word`), the 640-wide down stacks of Qwen3.8-Flash-Next.

### The routed block's Q8-fed chain {#vk-moe-q8-chain}

Where no f16-fed tile serves the expert pieces (`pf_moe_tiles` false, `RDec.pf_moe_q8`), the window's
routed block keeps the router, the select, the bucket schedule and the combine, and runs the expert
GEMMs over Q8 rows: the gather copies each slot row's normed row into its bucket row as floats
(`MoeGatherF32`), one requant takes the gathered rows to the gate plane's feed (Q8_K for a superblock
format, Q8_0 otherwise), the gate and up GEMMs run the sdot4 batch tiles - `Q8Batch` on a q8 plane,
the kq batch leaves on a superblock plane, `Blk32BatchT` on a per-32 plane (`pf_q8_tile_ok`) - the
act + requant (`Q8ActRq` / `Q8KActRq`, the biased `Q8ActRqB` on gpt-oss's stacks) takes the hidden
rows to the down plane's feed, and the down tile writes the routed rows the combine reads. The
sdot4 tile is 32 rows by 32 columns, so the schedule runs s-only (`SchedArgs.s_only`): every bucket a
run of 32-row tiles on the s column, no m piece, the column tiles 32 wide (`pf_moe_bounds`).

### The whole-model driver's MoE token command {#resident-moe-token}

**An MoE layer rides the same recorded token command as a dense layer; its FFN tail is a routed
block over arena expert planes.** (The CUDA home's token step runs the same tail in `crd_moe_tail`
over its captured graph, the top-k's records as its GEMV regions.) After the layer's attention head and the FFN norm, a layer
with a shared expert runs the dense tail over the shared triple (gate, up, the act, down into
`ffnout`), then the routed block: the router GEMV (`RouterGemvHalf`) rounds the f32 normed row
to a half and reads the driver's router plane - every MoE layer's rows as f16 and, when the shared
expert is gated, its gate row last - into one logits row, so the token step and the window score a
row on the same 16-bit operands (a lane's rows are minted as halves off the file, `Model.router16blob`,
and uploaded as stored; a model holding none is declined by name); the top-k (`TopKN` at one workgroup, the span's kernel over the decode's core)
writes the k routing weights and the three expert GEMVs' slot regions, each a `(block, feed
block)` pair whose block is the expert plane's slab-local base plus the pick's stride; gate and
up run the class GEMV over k regions, the act writes k hidden rows (Q4_K, IQ4_XS, iq3s4 or IQ2_S gate and up stacks in one
slab feeding a per-32 down take the leaf template's fused arm for the three - `KqGemvLeafT.gu_shell`, stamped `KqGemvK4Gu`,
`KqGemvIq4xsGu`, `KqGemvIq3s4Gu`, `KqGemvIq2sGu` (a grid format's codebook staged over the 256 lanes first): both dots, the act
and its requant a 32-row block a workgroup, one dispatch where three
ran; `RLayer.egu`), down runs k regions into the
routed rows; and the residual step that follows folds the combine in (`ClsArComb`, the prefill's
`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-combine-row` kernel at one row): the shared expert's row in `ffnout` at the sigmoid of its gate
logit, the k weighted routed rows through the top-k's slot map, then the next layer's norm - a
layer without a shared expert takes the same step with the add partner off. A one-row dispatch is
latency, not bandwidth: the step's row pass is the `ARCHITECTURE_GPU_SHARED_ROWS.md#moe-combine-row` form - the first eight slots' metas
read once a thread, four columns a round with the loads written ahead of the adds, the sums still in slot
order - so an element waits on one load round per four columns rather than one per column; on
the `DASLLAMA_GPU_PROF=1` token profile (`vk_rdec moe avg/token`, `benchmarks/lcpp_bench.das`
under `-jit` with `DASLLAMA_ALLOW_UNTUNED=1`, cm2 mode) gpt-oss-20b's 24 layers at four slots
read 272 us a token in the step on the RTX PRO 4500 where the column-a-round form read 719, and
the fused norm+requant before the routed block 247 where it read 344. **A model without expert
biases still binds a down-bias plane: one ZERO ROW of the model dim.** The combine reads it at
row base 0 for every slot, so its column loop adds the bias unconditionally and carries no
branch a load waits behind; the prepare allocates and uploads that row whatever the model
carries. **gpt-oss's softmax-weight gate rides the renormalized-softmax arm.** The gate picks its
k on the raw logits (under the router bias) and softmaxes over the picks alone, which is the
softmax over every expert renormalized over the picks - the weights the `norm_topk` arm already
computes - so the host passes `norm_topk` for it and the top-k kernels carry no second gate.
Native-MXFP4 routed stacks take `KqGemvK4Gu`'s fusion (`ARCHITECTURE_GPU_SHARED_GEMM.md#moe-gate-up-fused`). The slot regions are
device buffers the top-k fills each token; the dense triple's host-filled regions stay what they are.

**An AMD device runs the one-row gate and up as two GEMVs, not the fused arm** (`VK_ALT_EGU_SPLIT`, `vk_alt_egu_by_vendor`,
`vk_egu_split`; no race, `DASLLAMA_VK_ALT_STAMPS` pins the other form). The fused arm saves two dispatches, which is what a
device bound by launches wants; the Radeon 8060S is bound by what a step reads, and it reads the two stacks faster as two
GEMVs and an act, on gemma-4 26B's Q4_K stacks and on gpt-oss-20b's MXFP4 stacks alike, and the token step is the shorter
for it (`PERF_LEDGER.md`, the entry on the one-row routed gate and up as two GEMVs). The N-row command
never takes the fused arm, so the rule moves the one-row step alone.

**An AMD device walks a wide step's routed down GEMV a region at a time** (`VK_ALT_B32_RMAJOR`, `vk_alt_b32_by_vendor`,
`vk_b32_rmajor`; no race). The per-32 one-column GEMV interleaves its regions a row at a time (`Blk32GemvRunT.b32_body`);
`GemvArgs.rmajor` has a subgroup's (region, row) pairs run a region's rows together, and every row's sum is the same either
way. From `RD_RMAJOR_REGIONS` routed regions a step the Radeon 8060S reads the IQ4_NL down stacks faster that way, and under
them slower, so a narrow step keeps the interleaved walk (`PERF_LEDGER.md`, the entry on the region-major routed down GEMV).

**A recurrent MoE layer takes the routed block after its deltanet head** (the hybrid MoE,
`ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command`'s head with this section's tail): the deltanet
registration builds the layer, its shared expert rides as the dense triple, and the routed block
registers on the built layer through its own seat (`vk_rdec_set_moe_experts`, the seat the
attention form calls after its quad); the window chain's recurrent block precedes the same
routed block (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block`, the tail every head shares).

**The routed block runs the router GEMV over the f16 router plane** (`router_gemv_half_cls`: one workgroup per
expert row, the f32 normed row rounded to a half, f32 out - the operands the window's router reads), the softmax + top-k, the FFN chain over the
arena's expert planes and the routed combine onto the resident driver's activation row. The resident
prefill (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block`) fills the one mirror the token
command reads.

The experts' feed is the layer's quantized row when their form is the dense triple's, else a
second requant of the normed row in their own form (a K-quant expert stack beside a shared
expert the loader could only transcode to q8; a shared expert kept in the file's K-quant form
shares the experts' feed). The fused add+rms+requant twins are off on a MoE: the router reads the
normed row those twins never store. The MoE seats install separately
(`install_moe_gpu_resident_moe`), so a tier without them declines a MoE by name, and the plan
declines a router the top-k kernels do not serve - a gate off the two softmax forms, an expert
selection bias, more than 512 experts or more picks a row than the 160 routed slots - by name too; the router bias, the
biased stacks and the mx4 stacks are gpt-oss's served form (`ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token`).

### The gemma-4 form of the routed block {#vk-gemma4-moe-block}

**A gemma-4 MoE layer (`RdecLayerGeom.moe_g4`, the config's dense shared expert) is the routed
block of `ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block` and `ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token` with three of its rows re-sourced and its combine re-normed; no
kernel of the block changes but the combine.** The dense triple is the layer's own FFN planes
(`ffn_gate` / `ffn_up` / `ffn_down` at the FFN width, placed on the dense rail like a dense
layer's) and runs as the `ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token` dense tail: x under the FFN norm, requantized, gate, up, act,
down into `ffnout`. The routed branch does not read that normed row: its feed is x under the
layer's own routed pre norm, so the feed is always the experts' own image (`xe_own`) - the norm
step reuses the layer's add+rms set with the add off and the pre-norm row named in the push
(`RD_NORM_PRE_FFN2`), then the experts' requant (the token command) or the f16 gather (the window
chain) reads it - the token command takes the norm and the requant as one `ArRq` stamp with the add
off (`RLayer.pre2_fused`). The router reads a third row: a weightless rms of x under the router's
learned input scale over sqrt(dim), which the norms plane carries as one weight row
(`RD_NORM_ROUTER`: scale[i] / sqrt(dim)); the window chain produces it with the add+rms kernel, the
token command's router GEMV takes that rms itself, every expert workgroup over the same x
(`RouterArgs.norm_on`, `rtn_fused`), so no norm dispatch precedes it.
The top-k folds the checkpoint's per-expert down scale into each routing weight after the
renormalization (`GkTopKArgs.dsoff`, in the decode's and the window's top-k alike, names the layer's row in the
`[n_moe x ne]` scale plane `rdec_prepare_moe` uploads; `GK_NO_DSCALE` on every other model, the
binding filled and never read), where the CPU chain scales the picked weights before the expert
GEMVs - the select's `DSCALE` arm both homes stamp (`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-wscale`). The combine
(`ClsArCombG4`, the f16 normed-row twin `ClsArCombG4F16B`) is `ARCHITECTURE_GPU_SHARED_ROWS.md#moe-g4-combine`. Where the down experts are a
per-32 format (Q5_1, IQ4_NL off the lattice, Q4_0, Q5_0, MXFP4) the token commands' down GEMV folds the k rows itself
(`Blk32GemvT.sum_shell`, stamped `Q51GemvSum` and its four twins: a subgroup a (token row, model-dim row), the row's k
regions' dots summed under the routing weights), so the combine reads that row
(`GkMoeCombArgs.presummed`) where it read k through the slot map; and where the next head's feed is Q8_0
the token command's combine quantizes it itself (`ClsArCombG4Rq`, `RLayer.comb_rq`), so the requant
dispatch that opened the next layer (or the classifier) goes. The norms plane grows by the
four rows (`RDEC_NORM_ROWS` 10 with the output-bias row of `ARCHITECTURE_GPU_VULKAN_ATTN.md#vk-attn-planes`; zero on every other model). The plan's unserved list names the
dense shared expert only where no backend installed the MoE seats; the plan sizes an MoE layer
at its expert triple plus the FFN triple, and the layer decline reads the FFN triple's formats on
the dense rail.

**A gemma-4 layer whose experts serve on the host keeps the rest of the block on the device.** Where the plan moves the
first routed layers' experts to the host (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`), such a layer runs the dense
triple, writes the routed feed into xb and runs the router GEMV off its own rms of x (`norm_on`, so xb keeps the feed), and the
segment lands the feed and the logits (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`; the window chain the same over its rows).
The host selects, folds the down scale into the weights (`moe_down_scale_fold`, the CPU `gemma4_moe_ffn`'s own fold) and sums the
experts; the next segment's combine reads that sum as one routed row of weight one (`ArArgs.slots` 1 over the ramp map and the
ones row) under the same three norms. The hot expert pool serves such a layer like any host layer's
(`ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`): the fold precedes the pool's split, so a hit's weight carries the down scale as a
miss's does, the hit chain requantizes `xb`, which holds the routed feed, and the resumed segment accumulates the hit rows onto
the host's sum before the gemma-4 combine reads it as the one routed row.
