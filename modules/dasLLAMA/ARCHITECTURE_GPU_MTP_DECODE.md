# dasLLAMA Architecture - the Metal decode driver's kernel forms and layer encoder

Companion to `ARCHITECTURE_GPU_MTP.md`; a section is cited by its anchor. This document
carries the argument-alignment contract a kernel declares on
its `[metal_dispatch]` - the contract the batch driver's fixed-B mul_mv forms carry - the
row-buffer pad a multi-row verify dispatches under, the
batch driver's pre-encoded step, the decode layer encoder, the fused fat chain, the rows' expert union, the recurrent replay's form, and the rotated
prefix a rope-store kernel takes; the K-quant small-batch form and the rows8 matrix-unit form are
`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md`; the single-row driver's greedy chain and the Metal selection landing are
`ARCHITECTURE_GPU_MTP_DECODE_PICK.md`; the multi-row mixer form `ARCHITECTURE_GPU_MTP_DECODE_HC.md`. The speculative round these
forms serve is `ARCHITECTURE_GPU_MTP.md`. The GPU backend role table these sections build on
stays in `ARCHITECTURE_GPU.md#gpu-backends`.

### The kernel argument-alignment contract {#metal-dispatch-requires}

**A kernel's argument-alignment contract is declared on its `[metal_dispatch]` and enforced at
every dispatch.** `requires = "lhs % N, ..."` (lhs a `params=` name or a kargs field) makes the
generated builder check each item before it binds and call `metal_requires_failed` on a miss -
a panic naming the builder and the broken contract, or the test hook installed with
`set_metal_requires_hook`. The check is one integer modulo per dispatch, so the kernel keeps its
tail-guard-free main loop and the DRIVER does the shape routing: the fixed-B mul_mv forms stripe
K in 256 (B2) / 128 (B4) element chunks, and the batched decode driver gates each mv site on its
own K (`mv_kdim`, `mv_wo`, `mv_w2`), falling to the tail-exact GEMV form where the alignment
fails (gemma-4-26B-A4B's dense hidden 2112 on the w2 site). Every `[metal_dispatch]` GEMM form
carries its grid divisors the same way - the production mul_mm `mp % 32, d % 64`, the non-tensor
K-quant mul_mm builders `mp % 32`, the 32- and 64-wide GEMM-B forms and their tensor twins `ka.ndim % 32|64` with the q8 block `ka.kdim % 32`,
the split-K pair `d % 32` - so a grid that would have truncated silently now names the site.
The non-tensor `enc_kq_mm_*_c` family (`dasllama/dasllama_metal_kernels.das`) declares `mp % 32`
alone: its `rows % 64` half stays undeclared until the site census (followup 83) settles which
sites clear it and which take a driver gate, and the drivers' own shape routing carries it
meanwhile - the one contract these forms hold that the builder does not yet check. The prefill
tensor twins and the MoE split stamps declare their `rows % 64` beside their own mp divisor.
A contract on a value that reaches the builder only as a bound uniform BUFFER (the mul_mm's K)
stays with the caller: the dispatch never pays a readback.

### The verify's row buffers are padded to the GEMV form's row tile {#verify-row-pad}

**A multi-row verify sizes every row buffer to a whole 4-row tile, and the pad rows are owned
scratch.** `acquire_step` takes `mp = ceil(nrows / 4) * 4` (a single-row step stays at 1) and sizes
`bx`, `bxb`, `bqkv`, `bh12`, `blog` and the deltanet rows to `mp` rows; the rope tables stay at the
live `nrows`. The fixed-B GEMV forms write a full tile - `enc_rows_tiles`, the ladder `enc_gemv_rows`, `enc_gemv_w13sw_rows` and `enc_mv_site` share, dispatches the B2 form at
one or two rows, the B4 form at three or four, two B4 tiles at five to eight and three at nine to
twelve, and the same ladder again for every twelve rows past that (the draft head's per-stream
eh_proj rows of a hyper-connection model run nrows x hc of them), each tile past the first
offsetting x by its first row's count of n floats and y by the same rows of the site's y stride -
so the spare rows of the last tile compute garbage that must
land inside an allocation this step owns and nobody reads. A row buffer sized to the live count puts that garbage on whatever the pool put next to it.

The attention partials follow the same ownership rule along the position axis, and so does the
attention form: `acquire_step` sizes `bpart` for the DEEPEST row's chunk count -
`ceil((deepest + nrows) / 64)` chunks per (row, head), where `deepest` is the largest position
any of the step's rows reaches (a joint round's groups sit at different positions, so the callers
pass it) - and picks the chunked form off that same depth, never off row 0's. The layer chain
dispatches its chunks off the deepest group's position too (`encode_verify_step` passes it as the
chain position), so every row's partials are written before the combine reads them; the combine
kernel's batched arm clamps a row's chunk count to the dispatched plane besides, so a row deeper
than the plane reads a prefix rather than its neighbours' partials. A buffer sized for the first
row's count is short by one chunk per (row, head) whenever the rows straddle a 64-row boundary,
and the chunked attention then writes past its end into the pool's neighbour - a corruption that
surfaces rounds later, on whatever the heap put there. Each group's layer bases inside its mirror
slice follow that group's own cap (`group_routes`): a deeper stream's slice is taller than group
0's, and a base computed from another group's cap addresses the wrong layer.

### The batch driver's pre-encoded step {#batch-pre-encode}

**The batch driver encodes the next step under the current one's GPU run and commits it when the
caller arrives with the tokens.** A batched step's landing state is a `BatchLanding` (the pooled
buffers, the command buffers, the rows' sessions, positions and slice offsets, and the poke
handles) in one of two slots: the pending step's and the pre-encoded step's, never the same slot.
After a step commits, `batch_pre_encode_next` builds the step at every row's position plus one into
the free slot with every command buffer ended and none committed, and only while each row's mirror
slice is on `mirror_prepare`'s fast path (the slice holds the position, the codec matches, the
watermark covers it) - a grow, an eviction or an upload would touch arena slices the in-flight
step is writing; the watermark must sit exactly at the row's position, since below it a prepare
uploads and above it a rewind re-uploads from row 0. The next call matches the pre-encoded step
against its rows - the same sessions by uid (a session pointer is not identity: the scheduler's reap
moves its streams) at the same positions, the model shape and KV codec, the arena epoch, every
slice still where the row table names it, and every row's zero-copy logits wrap where the scatter
was encoded - pokes the token-dependent inputs the caller's CPU pre-step produced - the rows'
embeds, their rope rows, the E-series' per-layer side rows - commits the command buffers in order
and lands the step like a freshly built one; a step that does not match is retired unrun. The
same-slab verify, a hyper-connection model's rows and a knockout run stay on the build-at-call path.
A recurrent row's mirror moves with the K/V watermark at commit (`mark_rows_committed`), so the
pre-encoded step's group table names each row's state where it will stand
(`ARCHITECTURE_GPU_MTP.md#dn-group-stages`); the match also holds the pool's generation and every
row's live state base, and a failed step drops its rows' mirrors, whose state is then neither live
nor re-derivable. The single-row driver, the speculative round's draft and verify
steps, a knob setter that changes what a step encodes, a dispatch failure's CPU rerun and
`metal_decode_flush` all retire the pre-encoded step: each advances the rows past the positions it
was built for or moves the slices under it. The rail ships off - `DASLLAMA_METAL_BATCH_PRE=1` arms
it: on the E4B four-row step it times the same as building at the call, and it holds a second
step's pooled buffers (`PERF_LEDGER.md`, the server-MTP section).

**A landing writes through its rows' session pointers, so no step outlives a session it could
name.** A `BatchLanding` keeps each row's `Session?` beside its uid, and the landing copies the K/V
rows and logits into the session. Any session's release (`landing_session_released`) lands the step
in flight and retires the step encoded ahead - a scheduler's erase of one stream moves the sessions
stored after it - while the released session still stands: the owner field that fires the listeners
is the first a `Session` finalizes. A pre-encoded step the next call commits takes that call's
pointers (`batch_take_pre`): the match is by uid, and a session the caller's array moved sits at a
new address. A step in flight has no such call, so the pipelined rail's caller keeps its sessions
in place until the step lands. The watermark marks read the uids alone.

**The mirror watermark moves at commit, not at landing.** `batch_mark_committed` marks every
row's mirror at its position plus one the moment the step's command buffers are committed. The
queue is in order, so the step writes each row before any later-committed work reads the mirror,
and the next step's `mirror_prepare` therefore finds the position covered and stays on its fast
path. A watermark moved only when the step lands would put every pre-encode behind a re-upload of
rows from a CPU cache the landing has not written back yet - the one thing the fast path exists
to avoid.

The rail is neutral on the board rows because the step's command buffers already commit
progressively (`DASLLAMA_METAL_BATCH_NCB`), so the GPU runs under the encode either way; what the
rows pay is the GPU's idle between the landing and the next commit (`followup_metal.md` row 23).

### The decode driver's layer encoder {#metal-layer-enc}

**A layer is one chain at every row shape, written once.** `LayerEncT`
(`dasllama/dasllama_metal_decode.das`) carries the phase order - QKV, the norms, rope plus the KV
store, attention, wo, the dense or routed FFN, the post norms and the residual adds - as one
`encode` method over a `StepRes` the stamp's driver owns. A row shape is a stamp that binds its own
adapters into the template's call slots: the weight site, the row totals, add_rms, rms and add, the
expert args, rope plus store, attention, the recurrent layer, the fused gate+up form and the FFN
panels. Three stamps exist - `SingleLayerEnc` (one row), `VerifyLayerEnc` (the MTP verify's k+1 rows
over one slab) and `BatchLayerEnc` (the batch step's B rows). `SINGLE` is the template's one
`@template_constant`: the single row alone serves the fused QKV form, the QK-norm prepass skip on an
f16 mirror, the fused pre-norm, PLE and the shared expert's single-row GEMV over its own `bh12s`
panel - a rows driver at one row keeps the rows forms, since only the single-row step acquires that
panel. What differs between row shapes is how a weight site
dispatches and which kernel family serves a phase, never the phase order, so the order cannot drift
between them.

**A hyper-connection model (qwen4exp) keeps the phase order and changes the seams.** The step
opens by copying the poked embed row into the `hc` streams of the wide residual (`StepRes.bhc`)
instead of norming it; each layer's chain then opens with the attention site's mixer
(`hc_mix_site`: the grouped norm over the streams, the scatter logits off the normed streams, the
q8 down and up GEMVs around `silu(lo / hc)`, the sigmoid-gated stream mean into `bxb`), the block
output in `bxb2` (wo, or the recurrent layer's ssm_out) scatters into the streams under those
logits (`hc_combine_step`), the ffn site's mixer makes the next block input and the FFN's output
scatters under the ffn site's logits; the head mixer with no scatter stands where the final norm
would (`encode_cls_tail`). The single row folds those seams into its q8 GEMVs under
`DASLLAMA_METAL_KQ_FAT` 1 or more (`hc_mixer_fused_serves`, `hc_gemv_scatter_serves`,
`hc_moe_scatters`; 0 keeps the seams' own dispatches): the mixer's down takes the grouped norm
and the inject rows in one dispatch (`MetalQ8GemvHcN` - a lane sums its x chunks' squares a stream
beside the dot, so the stream's inverse norm scales the row's per-stream partial at the reduce
and no pass reads the row ahead; each threadgroup stores its slice of the normed streams the up reads), the up
applies `silu(lo / hc)` as it reads the low-rank row and lands the gated stream mean itself - a
threadgroup's simdgroups own one column's rows across the streams (`MetalQ8GemvSgLo`), the out projection
(wo, or the recurrent layer's ssm_out past `GEMV_SG_MAX_N`) scatters each row into the streams
in its epilogue (`MetalQ8GemvHc`), and the routed block's combine scatters the routed sum with
the gated shared row (`MetalMoeCombineShHc`), so a layer's chain loses six dispatches. The folds
move no time on Flash-Next: its step is body-bound (the kernels summed alone run past the step),
not link-bound as the 35B's chain was. The n-gram side input runs before layer `ple_layer`'s attention mixer
(`ple_side_step`): the key and value GEMVs read the heads in `StepRes.bple_emb` - gathered on the device off the step's contexts (`ARCHITECTURE_GPU_MTP_ROUND.md#ngram-device-gather`),
or by the arch's CPU pre-stack hook and poked -, the per-stream gate writes the gated rows and the ring's slot, the
dilated conv adds its row. The conv history ring sits once in the session's `DnMirror` past every
region (`dn_mirror_prepare`'s `ple_off`), synced from the CPU prefix with the state and conv
planes; the ring is exactly the conv window, so slot `pos` aliases the oldest tap of `pos - 1`. The
single row writes its slot before its conv reads (the aliased tap belongs to a conv already run);
the verify's rows take the prefill's panel form (`direct = 1`: the gate lands every row's conv input
in `StepRes.bple_cin`, the conv reads the panel for positions at or past row 0 and the ring for
older ones), and only the accepted rows land in the ring after the walk (`commit_ple_rows`), so a
rejected row never clobbers a slot a later conv reads and the shadow flip retires no ring.
`finish_step` copies the wide residual back to `Session.hc_res`. `decode_shape_decline` admits
`hyper_conn` under `allow_hc` on the single decode, the mint-time gate, the verify and the batch
driver's distinct-session step (`batch_step_build` opens the rows' wide residual, runs the mixers
through the shared layer body, takes each row's n-gram context - or its heads, where the host gathers - through the arch's pre-stack
hook on that row's session, whose window advances there, and writes each row's ring in place, one row
a session, at `g_b_ple_bases`; the head mixer stands in the rows' classifier tail and the wide
row is the row's NextN carry); the same-slab verify keeps `graph`, since its rows are one session.
The prefill serves the same seams over the window's rows
(`ARCHITECTURE_GPU_PREFILL.md#prefill-hc-window`). The
deltanet gate's sigma(z) form is the `MetalDnGateSig` stamp of `MetalDnGateT`, picked on
`Config.dn_z_sigmoid` by every row form through `enc_dn_zgate`.

The row shapes share their adapters. `VerifyLayerEnc` and `BatchLayerEnc` bind one generic per
slot - `rms_rows`, `add_rows`, `residual_rows`, `moe_args_rows` and `total_rows` - each written
over `auto(ET)` and reading nothing but the stamp's `StepRes`, so a new row shape binds the set
instead of copying it. Their weight site is the batch ladder under `rows_tier`, one `BatchTier`
with every arm off (`use_mm` and `use_gemm` false, `mp = nrows`, no split-K buffer): a row chain
takes the K-quant plane GEMV or the row GEMVs, never the batch's tensor, mv, split-K or tile
forms.

**A dense q8 weight site picks its GEMV form by reduction width.** `enc_q8_site_gemv`
(`dasllama/dasllama_metal_kernels.das`) takes the row-per-simdgroup form (`MetalQ8GemvSg`, 8 rows
per 256-thread threadgroup, no cross-simdgroup reduce) at `n <= GEMV_SG_MAX_N` (1536) and the
reduction-split `MetalQ8Gemv` above it; the fused W1|W3 twin (`enc_gemv_w13sw`) follows the same
cut through its own `Sg` stamp. At a short reduction the split form's four simdgroups each see a
handful of blocks and its two barriers per row pair dominate: on the M4 Pro the row form wins
every short shape, and on the M5 Max it wins the projection shapes and loses the classifier by 6%
(`benchmarks/matmul/bench_metal_gemv_kernels.das` at the Qwen2.5-0.5B shapes, both boxes;
`PERF_LEDGER.md`, the M4 Metal pass). At 2048, classifier width, the split form is back ahead on
both parts, so `GEMV_SG_MAX_N` is a constant, not a crown. The pick reads n alone while the
crossover moves on n and d, which is why the M5 classifier takes the slower form
(`followup_metal.md` sec.12).

### The fused fat chain {#metal-fat-chain}

**On a model whose every trunk layer the fat family serves, the single row's layer has no seam
dispatch: the norms ride the GEMV prologues, the adds the GEMV epilogues.** `metal_fat_chain_why`
(`dasllama/dasllama_metal_decode.das`) admits a model when every layer's dense sites are planes of
the fat family's members within the stash - the attention's q, k, v and wo, the deltanet's qkv, z, out and a
[beta | alpha] pair stored contiguously (one slot of twice the rank's rows, `StepRes.dn_ba_rows`
set so the recurrent stages read alpha past beta), the shared expert's or the dense FFN's three
under the silu act - on a plain pre-norm layer: no sandwich norms, hyper-connections, per-layer
embeddings, gemma-4 dense branch, output bias or scale, and a routed block only with a gated
shared expert. `StepRes.fat` holds the verdict for a one-row, non-draft step with no knockout under
`DASLLAMA_METAL_KQ_FAT` at 2 (`ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-fat-gemv`), and at 3 for a two-row verify too where `metal_fat_rows_why` is empty: the same chain, its `N`, `A` and `NX` dispatches the row-grid family's over both rows (`#metal-row-grid-gemv` there; `enc_fat_out`, `enc_fat_act`), the NextN head's layer after it on the seamed chain. The layer
then runs: q, k and v (or qkv, z and [beta | alpha]) as one `N` dispatch a format over the residual stream
under the attention norm (`enc_fat_norm_site`); the attention stages as before, the deltanet's conv, delta rule and
gated out-norm as one dispatch a value head (`MetalDnStepFused`: 4 ds lanes, the head's q, k
and v channels convolved, activated and L2-normed into the stash with `GkDnConv`'s arithmetic,
the scan's lane map over the stash, the gate over the stash's o column - each phase's values the
separate kernels' bit for bit; the history advance stays beside it); wo (or the deltanet out)
as one `A` dispatch adding onto the stream in place; the router over the stream under the FFN
norm in its own prologue (`MetalMoeRouterHalfN`, `GkRouterGemv` under `NORM` and `XHALF_RMS` - an
element under the weight row and the rms, rounded to a half, on the blob's f16 rows; a router in the file's format reads the `NX` dispatch's stored row) beside - not after - the shared expert's gate and up, one `NX` dispatch
under the same norm whose act lands in the shared panel and whose normed row lands in the norm
scratch the routed gather reads; the select; the routed gate and up with the act in one dispatch
(`MetalMoeGemvGuIq4xs`: a simdgroup's row pair of both stacks, silu(gate) x up into the gate
rows' place); and the routed down with the shared expert's down and the combine in one dispatch
(`MetalMoeDown2Iq4xs`: a simdgroup's row pair walks the k slots in order, each slot's row under
its weight, then the shared down row under its gate logit's sigmoid, the sum added onto the
stream - the combine's own order, so the rows are the separate dispatches' bit for bit; its
`MoeGemvArgs.bys` is the stream's residual row stride, where the gathered stamps' is a stream's
slot rows). A dense
FFN runs gate and up as the `NX` dispatch and w2 as the `A` one. The step's own layer-0 norm and
both residual seams stand down; the classifier tail norms the stream as it always did. The chain's
rows are the plain chain's within the prologue norm's ulp (the kernel cell's bar).

**Two of the chain's pieces serve every row shape, outside the chain.** The deltanet step
runs as the one fused dispatch wherever a group holds one row - the single row of any model and
the batched step's rows - since it touches no weight format (`recurrent_layer`, mode 1 and up).
The routed pair serves any step whose expert stacks and shared expert its stamps carry
(`StepRes.moe_rt_fused`, `moe_rt_fused_ok` over `moe_gu_fused_serves` and `moe_down_fused_serves`:
iq4xs gate and up, or iq3s through the staged grid under the box's `kq_gemv_iq3s_f4` crown
(`MetalMoeGemvGuIq3sF4`); an iq4xs down with an iq4xs shared plane, or the 640-wide experts'
iq4nl32 down with an iq4nl32 or q8 shared plane (`MetalB32Down2T`'s four stamps)): the single
row of a model the chain declines, the batched step's rows and the verify's rows, through
`routed_experts_fused` - the routed gate, up and act into `bh12`, the shared expert's gate, up and
act into `bh12s` on every row shape (the rows chain's shared panel is `bh12` only after the routed
down has read it; here the routed activations still sit there), then the fused down in its
store form (`MoeGemvArgs.yadd` 0: the sum as the FFN-out panel's rows, which the layer's seam adds
and norms as it always did), so a rows chain keeps its seams and loses the act and the combine.
The single hyper-connection row's iq4nl32 or affine down lands the sum itself, scattered into the streams
under the ffn site's logits (`hc_moe_lands`, the `HC` stamps), and that layer's last seam stands
down.

**What the chain buys is links, not kernel time.** The step's wall is its GPU envelope, and that
envelope is the dependent-dispatch chain: a layer's serial dispatches at the per-link latency
(roughly 10 us on the M5 Max at Qwen3.6-35B's shapes) whatever their bodies weigh. Two
milliseconds of summed kernel time left the envelope where it was while the chain stayed twelve
links a layer; each link the fused stamps remove - the seam, the act, the combine, the router's
wait on the shared expert - is worth its latency times the layer count.

### The rows' expert union reads a routed expert once over the rows that picked it {#moe-union}

**A step of two to sixteen rows can serve its routed block over the union of the rows' picks; off by default, because the
fused pair already reads a shared expert near the union's bytes.** `MetalMoeUnion` (one threadgroup, a thread an expert)
writes the table the union's consumers read: the count, the picked experts ascending, each entry's 16-bit mask of the rows
that picked it, each (row, slot)'s entry, and the shared expert closing the list over every row. A consumer dispatches a
threadgroup an entry up to min(rows k, experts) and the entries past the count exit, since dasMetal has no indirect dispatch.
`routed_experts_fused` takes the union where `moe_union_serves` holds (`DASLLAMA_METAL_MOE_UNION`, the iq4xs stacks and
shared down the fused pair carries, no hyper-connection landing); `metal_moe_union_sites` counts the routed blocks it served.

**The union form is the oracle of the plumbing.** It runs the fused pair's arithmetic over each entry's rows - the gate and up
with the act into each (row, slot)'s gate rows (`MetalMoeGuUnionIq4xs`), the down into partial rows a (row, slot)
(`MetalMoeDnUnionIq4xs`), and the fused down's combine over them (`MetalMoeDown2PIq4xs`: the slots under their weights in slot
order, then the shared expert's down row under its gate's sigmoid) - every value the pair's bit for bit. A masked form over the
rows8 matrix unit was raced against it and lost.

**Why the fused pair stays the default.** The pair reads an expert once a (row, slot), but the rows' repeated picks land in
neighbouring threadgroups of one dispatch and hit in the cache, so its routed block already streams close to the union's
bytes; the union pays its table and its extra dispatches on top, and measures slower than the pair on the 35B's verify
(`PERF_LEDGER.md`, the 35B entry).

### The recurrent replay reads the tape in place and queues unwaited {#mtp-replay-form}

**A rejected round's replay (`ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay`) is two dispatches a recurrent layer in one command
buffer the host does not wait.** Its stages bind the parked verify's tape slot where it lies - the conv rows, the projections, beta
and alpha at their byte offsets in the slot (`DnStages.cv_off`, `qkv_off`, `b_off`, `g_off`, the history advance's and the scan's
`@off` binds) - so a layer replays as the history advance and the scan alone, with no copy back into the stage planes
(`DASLLAMA_METAL_REPLAY_TAPE`; 0 copies). A state kept a verify row instead would select the accepted row's state with no replay,
but it writes k copies of every recurrent layer's state a verify - more bytes than the replay's scans read and write - and holds k
mirror-pool slots besides, so the round replays. The replay's command buffer is committed with no host wait
(`DASLLAMA_METAL_REPLAY_UNWAITED`): the next pass and verify queue behind it on the device while the host encodes them, and the spent
parked step stays parked - its tape is what the replay reads, so its buffers must not return to the pool - until the next seat, plain
step, quiesce or shutdown unparks it, which waits the replay first; a host read or write of a mirror slot runs that quiesce. An
n-gram model's rollback waits its replay, since the ring's restore follows it on the host, unless the restore rides the replay's
buffer (`ARCHITECTURE_GPU_MTP_ROUND.md#commit-one`).

### A rope-store kernel rotates a partial carrier's prefix alone {#metal-rope-store-rot}

**A rope-store kernel takes the rotated prefix `rot`, and `rot` alone rotates.** `rot` is 0 or the
head size for a full head; a partial carrier (qwen3.5: 64 rotated dims of a 256-wide head) rotates
the NEOX pairs `(j, j + rot/2)` of the head's first `rot` dims and passes `[rot, hs)` through
unchanged - still adding the bias there - which is the CPU leaf `rope_scaled_neox_tab_part`'s rule,
and a partial carrier takes the pair form whatever `neox` says. The cos/sin table row is `rot / 2`
wide on a partial carrier and `hs / 2` otherwise, so a batched kernel strides its per-row table by
that width. The f16, q8_0, tq4 and nvfp4 mirrors take the same arm.
