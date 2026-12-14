# dasLLAMA Architecture - the whole-model driver's hyper-connection chain

Companion to `ARCHITECTURE_GPU_VULKAN.md`; a section is cited by its anchor. This document carries the
whole-model driver's form for a hyper-connection model (qwen4exp, Qwen3.8-Flash-Next): the wide residual
and its mixer seams on the device, the n-gram side input, the split token command whose routed
experts run on the host, the CUDA home's form of that command as one graph with its device-side wait, and several
streams' rows in one command; the hot expert
pool beside the split command is `ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`. The heads the chain
runs between its seams are
`ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command`'s; the residency plan that admits the model is
`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`.

- `ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md` - the prompt window's chain, and the streamed prompt window the host and the device meet in.
- `ARCHITECTURE_GPU_VULKAN_HC_MTP.md` - the NextN head riding the chain, and its verify's rows.
- `ARCHITECTURE_GPU_VULKAN_HC_QSA.md` - the QSA indexer on the chain.

### The hyper-connection chain and the split token command {#hc-token-command}

**A hyper-connection model's residual is `hc` parallel streams, and every block reads one mixed row and
scatters one output row.** The driver holds the wide residual on the device (`RDec.hcres_dev`, [hc x dim],
started as hc copies of the embedded row) and runs each block seam as a mixer: the grouped rms of the
streams under the site's gamma rows (`HcNorm`, a workgroup a stream), the scatter logits as a router-form
GEMV over the site's f32 inject rows (`RouterGemv` with `ne = hc`, `dim = hc x dim`), the normed streams'
quantized image, the down GEMV into the low-rank row, `silu(lo / hc)` requantized (`HcLoRq`), the up GEMV
back to the streams' width, and the gated stream mean into the block input row `xb` (`HcMix`). The block
output - the wo row after a head, the FFN's row after the FFN - scatters back into every stream under
`2 sigmoid(inject_c / hc)` (`HcCombine`); the head mixer is the same chain with no inject rows, into the
classifier's feed. The block norms a plain model reads off the norms plane do not exist on this
model - its mixers carry them - so those rows stay zero and no head reads them. The mixer planes are the
site's arena planes (`RDec.hc_sites`, `2 x layers` sites and the head's) beside two f32 device
buffers, the norm rows and the inject rows. A site's down and up planes are q8 or a superblock format
(`HcSite.fdown`, `fup`; `vk_rdec_hc_fmt_ok` admits them, `vk_rdec_set_hc_fmts` hands them over ahead of the seat):
the GEMVs are the dense layers' family at the plane's format, a superblock plane's feed the Q8_K requant's
(`rq_enc`, and `HcLoRqK` for the low-rank row, `hc_lo_rq_enc`).

**The n-gram side input lands before one layer's attention mixer.** The host gathers the token's hash
rows (`ngram_gather`, the arch's pre-step over the table in host memory) and hands the driver the row,
or, where the table's home puts the table on the device, the command gathers them there
(`ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain`); the command requantizes the row, runs the key and value q8 GEMVs, gates each stream's value by the sigmoid of
the signed root of the normed key . normed stream dot (`PleGate`, a workgroup a stream, which also writes
the grouped-normed gated row into the conv ring's slot of this position), and lands the dilated depthwise
causal conv's silu plus the gated value in the streams (`PleConv`). The ring is a device plane a region
(`[regions x rows x hc x dim]`, zero at rest: a tap before the sequence reads zero), its slot
`pos % rows` off the row's `TokMeta`. The deltanet heads take the sigmoid out-gate through the step and
scan kernels' `ZSIG` stamps (`dn_step_sig_cls`, `dn_scan_p3_sig_cls`), picked by `RdecDnGeom.zsig`.

**The routed experts ride the device where the tier runs the chain whole and the card holds them; else they
serve on the host, and the token command splits at every routed block.** The whole form is a tier's word and a fit
decision (`resident_hc_whole_plan`): the installed tier says whether its chain selects and sums on the device
(`install_rdec_hc_whole` - the Vulkan tier's and the CUDA home's yes), a layer's stacks
must sit in formats the routed block reads (`resident_hc_whole_decline`), and the card must hold them beside the mirror -
at a context cut down to the pool's floor where it was not asked whole. A host-layers ask keeps the host form
(`set_gpu_host_layers`), and the load says which form it took and why (`resident_hc_form_say`). In the whole form the
token command and the prompt window are one segment, a routed block the plain MoE's (router, select, the routed tiles),
and a batched step's rows go through one command (`#hc-rows-each`).

In the host form the plan leaves the expert stacks out. The plain MoE's fit decision is the host-layer form below. The layers register with no expert planes (`RLayer.experts_host`) and the routed block on the device is the
router GEMV alone. The command is recorded once per region as `nseg` = routed layers + 1 segments
(`RDec.cmd_seg`, `rd_record_segments`): a segment ends after a routed layer's router by landing the
FFN-mixed row and the router logits in host memory (`hx_host`, `hlog_host`); the host selects the top-k
and runs the plain q8 routed chain (`moe_routed_sum`, the CPU forward's own expert code over the
session's scratch) and writes the weighted sum into `hacc_host`; the next segment opens by copying it into
the routed rows' row 0 and scattering it with the shared expert's row at its gate (`HcCombine`'s
`moe_on`). The step (`vk_rdec_token_split`) submits and waits each segment in turn, the host's sum
between them, and the last segment lands the logits as the token command does. A segment boundary is a
full queue wait, so the segments share no hazard tracker; inside a segment the streams' scratch planes
ride other roles' hazard bits (the wide residual x's, the normed streams the wo row's, the low-rank row
the gate plane's, its quants the hidden's, the up projection the up plane's, the scatter logits the
routing smalls'), which only adds barriers. The host's select reaches any expert count, so the
256-expert reach of the device select kernels does not gate this form; its
N-row command is not written, and its NextN verify is the split command's rows form (`ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows`).

**A plain MoE the card does not hold whole at a context asked whole takes the same split, layer by
layer.** Where the plan puts some routed layers' experts on the host (`ResidentPlan.host_layers`: the first
that many in layer order, `ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`), those layers register with no expert blocks
and the one-row recorder (`rd_encode_token` with a segment base) cuts at each: the router alone, the
FFN-normed row and the logits landed, the command ended; the next segment opens on the host's sum
(`rd_encode_routed_sum`, the pool's hits added) and takes the plain residual step over it - the
combine-folded residual with one slot at the identity map under a weight of one (`RDec.ones_dev`), the
shared expert's row at its gate, the bias rows summed on the host. The layers whose experts the card
holds run the routed block as before, in the same command. The step is `vk_rdec_token_split` for every
model with host layers (`rd_record_segments` records the hyper-connection chain or the plain cut;
`vk_rdec_token` serves none), the host callback is the hyper-connection chain's (`rdec_host_experts_step`,
the hot pool's split inside it), the segments' commands are built at the first token
(`rd_host_segments_setup`). The split form of the attention is the one recorded (no unsplit or wide twin),
the N-row command off the chain cuts the same way (`RDec.n_seg`: a row count's segments, the host summing every
row between them, a pooled layer's picks through the rows' hit chain as the verify's), the speculative verify runs its
rows through the split command's segments (`ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows`), and the
prefill window cuts the same way (`ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain`). Regions are per segment, so a server's streams each
keep their mirror region through the split. The plain form takes a routed model that is not a
hyper-connection model (that model's own chain serves it) - the gemma-4 block among them, with its combine over the host's
sum (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-gemma4-moe-block`) - on a tier with the split seats installed and at most
`RDEC_HOT_PICKS` picks a row (`resident_host_layers_ok`). The plain form records the one-row command's layers, so its first
segment opens as that command does: under the device token gather it reads `EMB_ID_HOST` and the host's row beside it
(`rd_stage_row`), never a row in `x_host` the gather does not read.

**Under `DASLLAMA_GPU_PROF` the host's routed sum shows a stale feed.** Each routed row the host sums logs
one `moe_k` line - the layer, the session, the first pick and its weight, and the L1 of the feed row and of
the routed sum (`moe_trace_row`) - from the split command's host segment (`moe_routed_sum_k`) and from the
CPU forward (`moe_experts_apply`) alike. Over a forced feed, a split-command feed row whose L1 holds
constant across fed tokens while the CPU chain's moves says the device fed every step the same row.

### On the CUDA home the split token command runs as one graph {#cuda-token-graph}

Under `DASLLAMA_CUDA_TOKEN_GRAPH`, where every host layer's pool keeps a fixed hit chain (`crd_tg_on`), a token's whole
split command is one captured graph, launched once (`crd_tg_record`, `crd_launch_token`). The device and the host meet
on two words of page-locked mapped memory, with no launch between: segment `s` marks its cut at 2 s + 1 and its hits'
end at 2 s + 2 in the device's word, and waits for the host's word to reach the same two values. The host waits for the
device's word to show a segment's cut, runs the layer's host step (its hit records posted by `cud_rdec_hot_submit`),
posts the routed sum, and hands the cache its offers once the hits' end is marked, so those copies need no mark on the
device stream.

### On the CUDA home the token graph waits the host on the device {#cuda-host-wait}

**A device wait is one thread reading a word of a mapped host block until the word reaches a value** (`CuWaitWord`,
`cud_wait`): the chain waits the host with no launch between, so a token's segments run as one captured graph
(`#cuda-token-graph`). The word only grows, and the thread reads it through `volatile_load`, so every pass loads it
again. A wait that runs its pass limit (`CUD_WAIT_PASSES`) short of the value writes the value into an error word, and
a set error word ends every later wait at once.

### On the CUDA home a mixer site is one launch {#cuda-hc-mix-one}

**A token step's mixer site is one launch every sixteen rows, its blocks meeting on counters in device
memory** (`HcMixOneT`, `crd_hc_mix`; a step past sixteen rows launches a tile after a tile over the one feed scratch
and the one set of counters, each tile's rows bound at its first, `hc_mix_one_rows_enc`; `DASLLAMA_CUDA_ALT` with bit 12 cleared puts the chain of launches back) where
its planes have a stamp
(`hc_mix_one_stamped`: a Q8_0 down plane under a Q8_0 or a Q4_K up plane); a site with none keeps its chain of
launches, and the load says how many sites take the one launch. A meet is a barrier, one
thread's add to the meet's counter, that thread reading the counter through `volatile_load` until it holds the
grid's block count, and a second barrier: every block has stored its pass before any block reads it. The last
block out clears the counters, so a captured graph replays the launch. The grid is the widest pass's tile count
(`hc_mix_one_tiles`) under the blocks the card holds resident at once (`cud_kernel_grid_cap`, the kernel's
blocks an SM by the card's SMs): a block that waits for one the card has not started never ends. A meet that
runs its pass limit sets a mark word (`HC_MIX_ONE_STALL`) and goes on; the driver lands that word with the step's
results and the host's read of them fails by name on it (`crd_land_stall`, `crd_stall_check`). The kernel takes the stream count, the
stream width and the low rank as run-time arguments (`HcMixOneArgs`) and has no specialization path: one stamp
a plane pair serves every model.

**Every tile stores outputs no other tile writes, so no sum crosses blocks and no accumulator is zeroed.**
Pass A's tile is a (row, stream): the stream under its gammas into the down product's feed, its sum of squares,
its scatter dots. Pass B's is a (stream, sixteen down rows): the int8 tensor product over the stream's K, the
low-rank sums kept a stream. Pass C's is a row: `silu(lo / hc)` into the up product's feed, and the scatter
logits. Pass D's is two groups of sixteen outputs by the streams: the up product, the sigmoid gate on the
normed elements, the streams' mean. A pass issues its loads as one wave: the site's cost is its chained memory
round trips and its meets, not its products, so a form that sums across blocks with atomic adds, or that
quantizes the low-rank rows again in every block, is slower at every row count.

**The grouped norm's inverse is a scalar a stream, so it multiplies the sums afterwards.** Pass A quantizes a
stream under its gammas ahead of the norm - a Q8_0 block's codes do not change under a positive scale - and
passes C and D apply the inverse norms to the low-rank sums, the scatter dots and the gated elements. The down
product does not wait for the norm. The two orders round apart at a tie, so a feed quant of a row can sit one
step off the chain's: that row's outputs then differ from the chain's by up to a hundredth of the rows'
largest, where a row with no such quant holds 1e-4.

**An up plane with a min term takes it off the up feed's block sums.** Pass C stores, beside a block's scale,
its scale times the sum of its quants, and pass D subtracts the plane's min factor times that sum from the
block's product - the rows tensor leaf's read of a Q4_K plane over a Q8_0 feed.

**The feeds are the driver's own device scratch** (`CudRdec.hcmo_q`, `hcmo_f`), Q8_0 blocks in the rows tensor
leaf's lane order, zeroed when the driver arms. A row past the step's count keeps the feed an earlier step
wrote: the products multiply it into columns no pass stores.

### On the CUDA home a routed layer's shared expert runs beside the picks {#cuda-shared-side}

**A routed layer's picked experts wait on the card's memory, so the layer's shared expert runs on a side stream
while they do** (`crd_hc_routed`; `DASLLAMA_CUDA_ALT` with bit 13 cleared runs it after the picks on the one
stream). A step's picks read every byte of the distinct experts they touch - three stacks an expert - and from a
few dozen distinct experts up the gate and up launches move those bytes at the rate a kernel that only reads them
reaches (`harness/cuda_moe_lab.das`), with most of the card's arithmetic idle. The shared expert's dense tail
(`crd_shared_tail`) reads the same feed and writes rows no pick's launch touches, so it is encoded first on the
home's first side stream, behind the fork event the main stream records, and the main stream waits on the side
stream's join event after the picks' combine: inside a captured token graph the two streams are two branches of
the one graph. A layer whose shared gate and up stacks are of two feed classes keeps the one stream, since its
tail rewrites the feed the picks read (`crd_gu_mixed`). The join sits ahead of the next mixer site, whose one
launch needs every one of its blocks resident at once (`#cuda-hc-mix-one`).

### Several streams' rows in one command {#hc-rows-each}

Where no layer's experts are the host's, a batched step of several streams is one N-row command
(`vk_rdec_token_n` on the chain): the chain's one segment recorded with its rows as tokens of their
own regions (`rd_record_hc_segments_n` under `each`), every row's region off its token block. The
n-gram side input runs its panel form with a row a token: a row's taps read its own region's ring
but the tap at its own position, which the panel holds, and the commit lands each row in its
region's ring at its own position. The indexer's key rows are each row's region's (`GkQsaArgs.treg`).
The driver runs each session's pre-step for its side row and stages the rows' side rows together
(`rdec_batch_group`). A chain with host experts steps its rows one at a time through the split
command.

**On the CUDA home the command gathers its rows on the card where the model's token table has a plane there**
(`install_rdec_hc_emb_gather`, the home's word to `resident_emb_gather_want`; the table's home and the plane's fit are
`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-token-gather`'s). A plan with the experts on the host sets no table aside
(`resident_emb_plan_want`): the N-row command is the table's one reader and has no form there, so the room stays the
hot pool's. The chain's first segment then opens the streams off rows
gathered at the rows' ids (`crd_hc_chain` under `gathered`) in place of rows the host sends, on a step whose sessions
are all device-home: such a session's pre-step reads its token id alone, its host residual being a row nothing reads
(`pre_stack_decode_qwen4exp`), and the engine leaves the step's rows unembedded (`rdec_hc_rows_unembedded`, the batch
gate's test, whose answer the driver reads off the workspace's `embed_gpu_pending`). On a step with a host session, or
one the N-row command does not take, the driver embeds the rows itself (`rdec_rows_embed_late`) and the step opens on
the host's rows. The window, the one-row step and the verify open on the host's rows on
every home, and the Vulkan home's N-row command does too.
