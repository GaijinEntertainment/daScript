# dasLLAMA Architecture - the Metal prefill window's device forms

Companion to `ARCHITECTURE_GPU_PREFILL.md`; a section is cited by its anchor. This document
carries the window's attention - the one-pass flash with a key split, on the matrix unit or on simdgroup matrices - the
device pair the FastConformer towers take, the region-fed window the flash reads its keys from, the segmented window that
holds several sessions' chunks, the recurrent scan over half rows, and how a kernel's hot loads are addressed. The score slab
and its kernels, which the towers take, stay in `ARCHITECTURE_GPU_PREFILL.md#prefill-attn-slab`. Its companion:

- `ARCHITECTURE_GPU_METAL_KV_REGION.md` - the region arena: its growth, the pinned and parked slices, the page pool behind it and the route entries.

### A hot load is a pointer and a constant offset {#kernel-load-addressing}

A kernel loop that reads `buf[base + i]` under a `uint` index asks the Metal compiler for a 32-bit
sum a load: unsigned wrap is defined, so the sums do not fold into one address and adjacent loads
do not merge into a wide one. Taking the address once - `let p = unsafe(addr(buf[base]))` - and
reading `p[i]` at a constant `i` gives it a base and constant offsets. The recurrent scan reads its
64 row values a token this way (`harness/dn_scan_race.das` holds both forms), and the K-quant
stamps their quant words a staged run. Every fully unrolled loop of a Metal kernel reads this way:
`REVIEW.das`'s `check_metal_kernel_load_addressing` flags a bound buffer indexed in such a loop by
a run-time base plus a constant of the loop variable, and licenses no names. A load whose offset
steps with a run-time loop gains nothing from the pointer, its offset no constant. A store keeps
the indexed form - the kernel lens lowers no pointer store.

### The recurrent scan {#prefill-dn-scan}

The gated delta rule walks a window's tokens in order inside one dispatch, a simdgroup holding
eight state columns in registers, so the walk is bound by what it reads a token: 32 key and 32
query values a lane. Four lanes share a state column, each holding a quarter of its rows (32 at a
head of 128) in registers; a column's reductions are a pairwise tree inside each lane, then two
lane shuffles. Three things follow.

- **The window's stamp reads half rows** (`MetalDnScanH`). The conv and the q/k norm store the
  rows' halves beside their f32 rows (`MetalDnConvHX`, `MetalDnL2NormHX`: the norm's halves over
  the conv's on the q/k heads), so the walk reads half the bytes and no pass converts the rows -
  the convert cost the 35B's 4096-token window 12 ms, the twin stores 6; the fused short-row forms
  store f32 alone and the window converts after them. The state is the region pool's element - halves or floats, `ARCHITECTURE_GPU_MTP.md#dn-slot-pool` - widened into the lanes' float registers. The decode step's
  stamp (`MetalDnScan`) keeps f32 rows: one row is no stream.
- **The gates are prepared, not walked.** `MetalDnPrep` writes beta and the decay over the raw
  projections once a (position, value head); the decode stamp computes them in every lane of
  every state column, where one row makes that free. The raw projections come as ONE site
  where the window can make them one (`pf_dn_ba_one`): the beta and alpha planes of one format
  taken adjacently at the load, or the f32 slabs concatenated under the exact f32 tile, project
  into a `[beta | alpha]` row plane that the prep and the walk read at `DnArgs.bstr` = 2 x
  dt_rank with the decay `goff` = dt_rank past each row's beta (`DnStages.ba_rows`, the decode
  step's own layout) - a 64-row site on the dense twin where two 32-row planes each ran a
  one-expert GEMV stream a row (the 35B's 11 ms a window to 1.8). The adjacent take moved the
  planes' bytes, so `IMAGE_VERSION` pins it: an image minted under the earlier order declines
  and re-mints, and `pf_dn_ba_one` still reads the adjacency off the layer's offsets.
- **Two simdgroups a threadgroup.** The walk shares nothing across simdgroups; four a threadgroup
  read slower than two or one.
- **A capture is one more store.** After each row the walk compares the row against its group's capture records
  (`ARCHITECTURE_GPU_MTP.md#dn-group-stages`; none on most groups) and, at a match, writes its registers to the
  arena at the record's base - the window's checkpoint stops cost the compare, not a second walk.

### The device attention pair {#prefill-attn-device}

The staged forms copy K, P and V into threadgroup memory a tile at a time, and that copy - not
the multiply - is what a window on a long context pays for (`harness/attn_depth_race.das` holds
both forms). The device pair hands `matmul2d` device tensors of half on both sides - the kernel DSL's `devab`
steps, which take a row stride and a run-time reduction width - so nothing is staged and no barrier runs.
The FastConformer towers' all-heads attention takes it (`fc_dev_attach`); the prompt window takes the one-pass flash
(`#prefill-attn-flash`) and dispatches no pair stamp.

Five dispatches a layer replace the trio's three:

- **The K/V twin passes** (`MetalHalfRows` twice) convert the layer's K and V
  panels to halves over all `nk64` rows, the softmax scale folded into K. The twins are one
  scratch pair every layer rewrites: the K/V panels are themselves rebuilt each window, so no
  twin outlives its layer.
- **QK** (`MetalAttnQKDev`) multiplies the Q twin by the K twin into the score slab, a tile of
  query rows by 64 keys, skipping the tiles the causal and window rules empty.
- **The row softmax** (`MetalAttnPExp`) reads a row's maximum, then writes `exp(s - max)` over
  the scores and the row's reciprocal sum into the stat plane. The slab holds the unnormalized
  weights: their largest is 1, so a small weight keeps more of the half's mantissa than the
  normalized one the staged forms round.
- **AV** (`MetalAttnAVDev`) multiplies the slab's rows by the V twin in its natural layout and
  scales each output row by its reciprocal sum before the store. A tile is 64 of the head's
  columns, and the grid carries the head's whole tiles (`ntile`, never a ceiling: a tile past the
  head would write the next head's columns); a head off the 64 lattice (phi-3's 96) takes its last
  32 columns through the TAIL stamp (`MetalAttnAVDevTail`), one 32-column tile at the head's
  last whole-64 boundary. QK needs no tail: its reduction width is the head, a run-time extent.
  A row tile's key span goes to the tensor a run at a time: `matmul2d` takes only `int`-indexed views (the dasMetal
  matrix-unit document's rule), so one view counts its extents, strides and offsets in 32 bits, and a long context's
  span times the K/V width passes them. One view of V spans `AV_VIEW_ELEMS` (2^25) elements at the most. That is not
  the 32-bit bound: views of 2^28 elements and up gave wrong results over more than one row at a wide stride, and why
  is not known; 2^25 is the size cells and served windows have run.

**The reduction span is live rows only.** An AV tile reduces over `[pf_av_lo, pf_av_hi)`: from
the first key the tile's first row's window admits to the tile's causal reach, clamped to `npos`.
A V row past `npos` is stale pool bytes, and a zero weight times a non-finite value is not zero,
so the span - not a zero guard - keeps pad rows out.

**The softmax pass writes the widest span any AV tile of the row can read.** It walks the row's
128-row tile's span and writes zero outside the row's own `[jlo, cnt)`. A 32-row tile's span is a
part of the 128-row tile's, so one softmax stamp serves both AV heights.

**Two tile heights, picked by the query panel.** The 128-row stamps serve a panel that divides
by 128, the 32-row stamps any other; a panel pads to 32 rows, never to 128, and a 128-row tile
over a shorter panel would read and write past it.

### The one-pass window attention {#prefill-attn-flash}

**A window's attention is a key-split flash with no score slab: every head, every model feature, every codec, its keys read
where they are stored** - the session's region in its codec, or an output-only window's own rows as halves
(`#prefill-kv-region`) - on a box with the matrix unit one template,
`MetalAttnFlashT`, and where the unit's flash does not serve `MetalAttnFlashSgT` (below). On the matrix unit a
threadgroup is `RG` tiles of sixteen rows of one query head, a tile `SPD` simdgroups of `DS` of the head's dims; a lane keeps
its part of Q in the score product's left operand for the whole walk and `DS / 2` floats of O in registers. A step is sixteen
keys: each simdgroup's partial score tile meets the tile's others in threadgroup memory, the row softmax runs across a row's
four lanes under a running max and sum, and P is the left operand of `DS / 16` products against V. The products are the shader
DSL's register-left forms (`tmm2d_rxp_begin`, `tmm2d_rxp_run`).

| head | stamp | `DS` x `SPD` | rows a threadgroup |
| --- | --- | --- | --- |
| 64, 96, 128 | `MetalAttnFlashSplit64` / `96` / `128` | the head x 1 | 32 |
| 256 | `MetalAttnFlashSplit256` | 128 x 2 | 32 |
| 512 | `MetalAttnFlashSplit512` | 128 x 4 | 16 |

- **The keys split across threadgroups.** A tile's walk is cut into `nsplit` runs of `split_keys` keys, a threadgroup a
  run, the splits bringing the grid to `PF_ATTN_SPLIT_TGS` threadgroups (`attn_flash_split_plan`): a long window takes one
  split, a short one many, and the partial plane stays tens of MB at any depth. A split walks at least 128 keys over one
  row tile and 256 over more (`attn_flash_split_floor`): a sliding window's walk is about its window, and thinner splits pay
  more in setup and merge than they walk. Each run writes its rows' unnormalized sums, max and total into the decode's
  partial layout, and the decode combine merges them (`MetalAttnFlashComb`: `MetalSqAttnCombDT` under `NO_ROUTE`, every row
  `nchmax` entries, no route). One split with no sinks writes the rows itself and runs no merge.
- **What sets its time is the accumulator a lane holds and the grid's fill, not the rows a walk serves.** On the M5 Max
  (Metal), at 1 to 4096 rows behind 8K to 120K keys (`harness/flash_split_race.das -- sweep`, `-- floors`), it runs 0.2 to
  0.8 of the score slab's pair at heads of 64 to 128 and 0.4 to 1.0 at 256, the sliding window and the sinks included; a
  grid of 512 or 2048 threadgroups times within noise of 1024. At 512 a head's four parts sum their scores in threadgroup
  memory every step: under 64 rows it runs 0.4 to 0.9 of the pair, at 64 to 4096 rows 1.3 to 1.7 behind 8K keys and 0.9 to
  1.7 behind 120K, the forms it lost to in `refuted_ideas.md`. That loss is taken for the slab the pair holds - heads x
  window rows x keys halves, up to 8 GiB - and lands mid-context: gemma-4-E2B's prefill runs 0.97 to 0.99 of the pair's to
  8K, 0.94 at 16K, 0.88 at 64K and 1.12 at 128K, where the pair's slab is cut into pieces. Against the unsplit one-pass
  stamp at a head of 256 it runs 0.68 at 256 rows behind 8K and 120K keys, 0.91 at 1024 and even at 4096
  (`harness/flash_one_split_race.das`).
- **Every feature rides the walk.** A sliding window starts a tile's walk at its first row's window (`pf_av_lo`) and masks
  each row's own; a ringed layer reads a key's row as its position mod the ring; the soft cap applies to the summed score; a
  media span's rows see the span whole; sinks join in the merge, so a layer with sinks always merges.
- **No step reads a row no store wrote.** The last step of a walk whose key count is not a multiple of sixteen starts sixteen
  keys before its last and masks the keys the step before took; past a full ring the step stays on its boundary, where every
  ring row is written, a ring being whole 64-row runs. A segment under one key step from its history's start runs the
  decode's fused attention instead (`pf_enc_attn_tiny`, `MetalSqAttnD` a route row a window row, Q at its byte offset), off the
  slice in its codec, a media span's row counting the span's keys and flooring its sliding window at its own position;
  an indexer layer's dense rows that end under one key step take it too, and its picked rows the gather;
  it times 0.54 to 0.89 of the pair there on the M5 Max (`harness/tiny_window_race.das`).
- **An indexer layer's picked rows** run the masked stamp (`MetalAttnFlashMask`, a codec's `MetalAttnFlashMaskQ8` / `Tq4` / `Nv4`
  / `F32`, head 256) over the rows to `pkn` and the gather past them (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa-mask`); the rows
  under the dense line take the split stamps.
- **A codec's region is read in its own form: each stamp decodes the K and V rows it stages.** A q8_0, tq4, nvfp4 or f32
  region has its own stamps of both templates under `STAGE` (`MetalAttnFlashQ8<hs>` ... `MetalAttnFlashSgF32<hs>`), which read
  the region as halfwords and decode a run of eight elements at a time into threadgroup memory (`kv_stage8w_q8`, `_tq4`,
  `_nv4`, `_f32`); the products then read the staged halves. On the matrix unit the threadgroup stages a step's sixteen K rows,
  then its V rows, behind a barrier each, over tiles of 64 rows (32 at a head of 512): a staged row is read by every row
  group of the tile, so the wider the tile the less the staging costs a row. A staged row carries 8 halves past the head
  (`KPAD`), its stride off the power of two whose rows would share the threadgroup memory's banks. On simdgroup matrices
  each simdgroup decodes only the rows it reads into its own 512 halves - K a run of dims of its keys (`DC`), V a run of
  keys of its columns (`VK`) - behind a simdgroup barrier, no threadgroup barrier. A codec's stamps compile at its first
  window (`pf_codec_flash_ready`): a box compiles only the codecs its sessions store. On the M5 Max, against the f16 flash
  over the same values in halves (`harness/flash_codec_race.das`), at 64 to 4096 rows behind 0 to 120K keys, the simdgroup
  stamps run about 0.8 to 1.2 of it and the matrix unit's 0.8 to 1.3 at heads of 64 to 128 and 1.1 to 1.6 at 256 and
  512 - the codecs are a memory saving, not a speed one; the forms they beat are in `refuted_ideas.md`.
- **The lane layout is the device's.** Which lane holds which element of a product's operands is the rows8 matrix unit's
  geometry (`rows8_m0`, `rows8_kq`); `attn_flash_probe` runs the stamp on one head against a double reference at init, and
  a box where it misses takes the simdgroup stamps below (`metal_prefill_attn_back_end`).
- **A box without the matrix unit's flash runs the same key split on 8x8 simdgroup matrices.** Every Apple GPU has them, and
  `MetalAttnFlashSgT` serves where the unit's stamps do not - no `attn_dev` crown (a box without the unit, the M5 under
  `DASLLAMA_METAL_TENSOR=0`) or a missed probe - behind the same plan, partial plane, merge, features and routing
  (`pf_attn_split_pso` and `attn_flash_split_layout` keyed by `AttnSplitBackEnd`; the plan and the gates read its step, `attn_flash_step`). A threadgroup is 32 rows of one query head in four
  groups of eight; a step is 64 keys: QK splits the block's keys across the simdgroups, every K matrix loaded once for the
  four row groups, the softmax a simdgroup a share of the rows in threadgroup memory, and AV splits the head's columns, each
  V matrix feeding the four groups, the accumulators rescaled by a diagonal matrix of the rows' corrections. A head of 512
  takes eight simdgroups over sixteen rows: a lane holds half the accumulators, and its Q tile fits the 32 KiB of
  threadgroup memory every Apple GPU has. The partials go out in parts of at most 128 dims, the
  merge's layout. The walk's last block shifts back to end at the window's last key, which needs 64 keys behind it: a
  segment under 64 keys from its history's start takes the decode's fused attention (`pf_seg_under_step`). On the M1 Max
  and on the M5 Max under `DASLLAMA_METAL_TENSOR=0`, at 64 to 4096 rows behind 8K to 120K keys, it runs 0.24 to 0.62 of the
  staged trio at heads of 64 to 256 and 0.48 to 0.73 at 512, before the f32 panel copy the trio also needs
  (`harness/flash_sg_race.das`); the layouts it beat are in `refuted_ideas.md`.
- **The two back ends race on the box, for the families of `modules/dasLLAMA_LLM`** (`race_attn_flash`, crowns
  `attn_flash_<cache format>_<head>`): a pair per head and cache format those families run, heads of 64 and 96 over a picture's rows,
  wider ones over a prompt's window at the end of a conversation whose keys no cache of the GPU's holds (`race_long_keys`); the race
  times one segment, where a window sends all of its own at once. The drivers here still go by `attn_dev`.
  `attn_back_end` reads a pair's own crown.

### The region-fed window {#prefill-kv-region}

A window's K/V rows land in the session's region of the device arena (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`) - the session's only K/V - and no
row of them comes to the host: no Metal driver decodes a K/V row on the host (`REVIEW.das`'s `check_metal_host_kv_codec`
fails a `dasllama_metal_*` function that calls the host codec's row decode).

**Every window that stores rows is region-fed: it keeps no K/V past its own rows, and its attention reads every key in place
in the region, in the session's codec.** A layer's K and V projections write the window's rows into ONE f32 panel pair every
layer shares (`pf_kv_panels_acquire`) - a layer's rows live from its projections to its store, and the dispatch tracker orders
the next layer's projections behind this layer's store. A projection tile is 32 rows by 64 columns and the split-K and
matrix-unit forms hold no finished row, while the norm and the rope need a whole head (a NEOX pair spans half of it), so the
rows reach the codec in a pass of their own: the fused store (`MetalPfKvStoreT`, `pf_enc_kv_store`), a threadgroup a (head,
row), normalizes K under its weight row and ropes it, takes V as it stands, under its own rms, or as the raw K row (a layer
with no v plane), and writes the head at its row's slot in the session's codec - halves, floats, a q8_0 block a simdgroup
(`quantize_q8kv_row`'s scale and rounding; a q8_0 or tq4 block scale past the half's range stores as 65504, where the CPU
codec's convert stores an infinity), an nvfp4 half-group a simdgroup (`quantize_nvfp4kv_row`'s bytes), a tq4 head
rotated by the signed transform and quantized on the decode's tq4 shell. Its pairs, sums and rotation are the q/k pass's
(`GkQknRopeKv`), so a stored value is the float that pass would have left; the q/k pass itself takes the Q heads alone. A
ringed layer's row lands at `kv_ring_row` of its position. The window flash then reads every key there, the slab bound at its byte offset in the
arena (`#prefill-attn-flash`): an f16 slab's halves as they are, another codec's rows decoded as the flash stages them. So
a window's attention reads its own rows as the region stores them, as the CPU chain's and every later step's does: one window
over a prompt and the same prompt in several cut on the flash's key step land the same row, where every window runs one key
split; a cut off the step moves its window's last step back over keys the one window sums in another step, a rounding apart.
The region's K carries no softmax scale, so the Q halves do -
`QkRopeArgs.hscale` on the fused rope, a `MetalHalfRows` pass after the unfused one - into a twin scratch panel, or where the
forward wants none (a toolchain that builds no twin stamp) the window's own Q scratch (`pf_q_half`). A tq4 slab's rows sit in
the store's rotated basis: the window's queries rotate into it ahead of the flash (`enc_fwht_sign`) and the sums rotate back
after (`enc_fwht_unsign`). A tq4 head is a power of two of 32 to 512 elements - the rotation's span inside one threadgroup.

The window needs a form to read the region's keys: the flash at its heads over its codec, or none where no row attends
densely - an indexer model's window whose segments all start past the dense rows, every row over its picks
(`pf_qsa_all_picked`, `ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`). A window with neither declines (`kv_rows`). A ringed
layer's rows land at their ring slots across the wrap.

**On a model with a ringed layer a window that stores K/V holds at most the ring's slack, and a longer prefill goes in
consecutive windows of it.** The Metal home registers the slack as the engine's window cap (`metal_prefill_window_cap`,
`register_prefill_window_cap`): `forward_prefill` and `forward_prefill_embd` send a longer prompt as consecutive calls of
that many rows, each through every layer - a cut moved off a non-causal span, a span past the cap refused -, and the
scheduler's chunks stop at it, so every ring holds every key a window's rows read - a layer sharing
another's K/V reads its donor's ring after the donor stored the window's rows, and those are all the window's - while each
layer reads them (`ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`). A segment past the slack declines (`kv_rows`). A window
that keeps its hidden rows is an output-only one, which stores none, and goes whole.

**An output-only window from its histories' starts stores no row: its attention reads an f16 copy of its own rows.** A
window that keeps its hidden rows with the logits skipped - the embedding API's - stores each layer's K and V rows through the
fused store into a window-sized pair of halves, a key step of zeros behind them, and runs the f16 flash over the pair, a
segment at its rows' offset: a segment under one key step reads a whole step, the causal mask dropping the keys past its rows,
whose values must still be finite. The layers share one pair, which the next layer's store overwrites; a layer that lends
its K/V to a later one keeps its own, which the borrowers read after the shared pair has moved on (`pf_self_halves_acquire`).
No history is copied - the window has none - and the pairs go with the window.

**The watermark moves to the window's end, and a window that fails leaves it at the window's first row** - the rows before it
stand. An output-only window that continues a history declines (`kv_rows`).

### The segmented window {#prefill-segments}

A window holds several sessions' chunks at once: its rows are the segments' back to back, a
segment one session's `npos` rows from its own position (`PrefillSeg`; `eval_segments` on the
facade, `forward_prefill_segments` in the engine, the Metal driver's `metal_prefill_window` over
`PfSeg` records). The engine splits a prefill into a head, a body and a warm. The head
(`forward_prefill_head`) does everything the layer stack reads of one session's chunk: the KV
room, the scratch, the token embeddings into `x_b` - or, where the active override's gate takes
them, the token ids alone (`embed_gpu_tokens`) - the arch's residual shape and side inputs, and
the MTP seam row. The Metal window gathers the rows on the device when every segment's ids are
stashed (the warm's shifted rows off the same ids) and embeds a stashed segment on the host
otherwise (`embed_backfill_rows`). So `forward_prefill_segments` runs every segment's head first, then offers the
active override the window where its segments form serves every segment (`segs_served_by_override`:
a session roping from per-row tables or adding deepstack slices rides the window only on an
override registering that arm, as the one-session call decides); a declined window runs each segment's body (`forward_prefill_body`)
as `forward_prefill` does, and every segment's warm follows. A one-token chunk never rides the
window: `eval_segments` runs it as `eval` does - the decode step - since a segment costs the window
a layer's worth of dispatches whatever its row count, and the decode step is what a one-token
`eval` dispatches on every backend.

Inside the window the row-independent stages - the norms, the Q/K/V, output and FFN GEMMs, the
routed experts, the rope over its per-row tables, the biases - run once over the window, so two
tails cost about one window where two windows cost two; on prompts of thousands of rows the
window is compute-bound and the two cost the same either way. What a session owns runs a segment
at a time inside the layer:

- **Attention.** Each segment's dispatches bind its query rows at their byte offset of the Q
  panel or its half twin, its own keys - the session's cached rows and its chunk - and its rows
  of the output (`qboff`, `qhoff`, `xboff`); each segment carries an `AttnArgs` with its position
  and key extent. A row never sees another session's keys, so the mask is block-diagonal by construction,
  with no kernel change. The flash's partial plane is one scratch each segment uses in turn, sized for the largest; a
  segment's tiles read up to 31 query rows past its own, so the Q, output
  and twin panels carry 32 rows of slack past the window and the segments run in order, each
  overwriting the output rows the one before it padded into.
- **K/V.** The window's K/V rows take every chunk's rows at the window rows, and each segment's go into that session's
  own region slab at the chunk's position (`#prefill-kv-region`).
- **Regions.** Every segment's session holds its own region (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`), prepared at the segment's first row. The
  recurrent state slots are prepared a segment at a time; the window stamps every segment's region and slot into its
  command first (`kv_region_joint_hold`), so no segment takes another's.
- **The recurrent scan.** The conv, its history and the scan dispatch a segment at a time with
  `DnArgs.row` at the segment's first row and that session's state and history slices: the conv
  reads no row before the segment's first, the scan its own state. The row-wise passes between
  them - the normalization, the gates' preparation, the gate - run once over the window.
- **Outputs.** Each segment's last row runs the final norm and the classifier into the one-row
  scratches, copied into a per-segment plane, and lands in its session's logits, its hidden rows
  and MTP carry; the watermarks and recurrent advances move a session at a time.

The window serves segments of one codec and form alone: a media span, an mrope or deepstack
quantum, a hyper-connection model (its n-gram ring and wide residual stand for one session), and
segments that differ in codec, in where the K/V lives (`device_kv`), in a pending device PLE
pre-step, in `keep_hidden` or in pool decline it whole (`pf_segments_servable`), and the engine
then prefills the segments one at a time, as `eval` would. The witness is
`metal_prefill_segment_windows`; the stage log carries `segs=`.
