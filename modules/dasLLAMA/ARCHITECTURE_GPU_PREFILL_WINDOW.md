# dasLLAMA Architecture - the Metal prefill window's device forms

Companion to `ARCHITECTURE_GPU_PREFILL.md`; a section is cited by its anchor. This document
carries the third form of the prefill attention - the pair of device-direct tensor GEMMs around a
row softmax written in place - the mirror-fed window that pair reads its keys from and the
adoption of a released session's mirror, the mirror arena's growth and route entries, the segmented window that holds several sessions' chunks,
the recurrent scan over half rows, and how a kernel's hot loads are addressed. The score slab the attention pair shares with the other two forms, and their
kernels, stay in `ARCHITECTURE_GPU_PREFILL.md#prefill-attn-slab`.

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
  store f32 alone and the window converts after them. The state is the mirror pool's element - halves or floats, `ARCHITECTURE_GPU_MTP.md#dn-mirror-pool` - widened into the lanes' float registers. The decode step's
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
It serves under the `attn_dev` crown. Over the f32 K/V panels it asks both attention classes on
the 64 lattice (`mmattn`) and a query panel of 256 rows or more; the mirror-fed window asks the 32
lattice and no row floor, since its keys are the mirror's.

Five dispatches a layer replace the trio's three:

- **The K/V twin passes** (`enc_kv_twin`, `MetalHalfRows` twice) convert the layer's K and V
  panels to halves over all `nk64` rows, the softmax scale folded into K, for a segment with a row
  that reads them (`#prefill-kv-mirror`). The twins are one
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

### The one-pass window attention at a head of 256 {#prefill-attn-flash}

**A mirror-fed segment whose layer has a head of 256 and plain causal rows - no window, soft cap, sinks, uniform span or
ring - runs its attention as one dispatch with no score slab** (`MetalAttnFlash`, `pf_attn_flash_serves`,
`DASLLAMA_METAL_PF_ATTN_FLASH`). A panel-fed segment takes the form's masked stamp alone, over its panels' twins, where an
indexer's picks mask its rows (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa-mask`). A threadgroup is four simdgroups: two pairs, a pair a tile of sixteen rows of one query
head, each simdgroup one half of the head's 256 dims. A lane keeps its part of Q in the score product's left operand for
the whole walk and 64 floats of O in registers; a step is sixteen keys, read straight off the mirror's K and V halves by
each pair. The pair's two partial score tiles meet in threadgroup memory, each simdgroup runs the row softmax across its
lanes - a row's four lanes differ in bits 0 and 3 - under a running max and sum, and P, a lane's own eight scores, is the
left operand of eight 16-dim products against V, O rescaled as the max moves.

- **The products are simdgroup-scope, their right operand named by pointer a run** (the shader DSL's register-left forms
  `tmm2d_rxp_begin`, `tmm2d_rxp_run`): K's rows in the weight layout 128 deep, V's in their natural layout.
- **What sets its time is the accumulator a lane holds, not the rows a key walk serves.** The same walk on
  threadgroup-scope products, whose O is 128 or 256 floats a lane, runs 1.4 to 4 times the three-pass pair; at 64 floats a
  lane this form runs 0.87 of the pair behind 3K keys, even with it behind 32K, and 60 ms against the pair's 65 to 93 behind
  120K (a 1024-row window of 16 heads of 256, the M5 Max; `benchmarks/attn/bench_metal_pf_flash_race.das`). Eight
  simdgroups a threadgroup run 2 to 6% slower than four and sixteen 30 to 40%; a row that is a token of one head and a
  row that is one of the eight heads sharing a KV head time the same; a step's K and V tiles copied once a threadgroup
  into threadgroup memory run 15 to 20% slower than each pair's own read, and K and V laid head-major time the same.
- **No step reads a row past the tile's last key.** The last step of a tile whose key count is not a multiple of sixteen
  starts sixteen keys before its last and masks the keys the step before took: the mirror's rows past the window's last
  key are stale pool bytes, and a zero weight times a non-finite value is not zero. A segment whose keys do not fill one
  step stays on the pair.
- **A window this form serves whole takes no score slab.** The slab is 512 MB per 4096 keys of a 4096-row window of 16
  heads and is wired at its first use; the window takes it when its first three-pass piece is encoded.
- **A segment under 256 rows stays on the pair** (`DASLLAMA_METAL_PF_ATTN_FLASH_MIN_ROWS`). A tile walks every key in
  series, so a segment of a few tiles pays the whole walk with nothing beside it, where the pair's cost follows the rows:
  behind 60K keys the 35B's 3-row window runs 114 ms on this form and 26 on the pair, its 92-row window 158 and 95; from
  256 to 768 rows the two time alike, and past 1024 this form leads.
- **The lane layout is the device's.** Which lane holds which element of a product's operands is the rows8 matrix unit's
  geometry (`rows8_m0`, `rows8_kq`); `pf_attn_flash_probe` runs the stamp on one head against a double reference at
  init, and a box where it misses keeps the pair.

### The mirror-fed window {#prefill-kv-mirror}

A host-cached session with f16 K and V keeps no K/V panel past the window's own rows. Each layer's
K and V rows convert to halves straight into the session's KV mirror (`MetalHalfRows`, at the
window's first row of the layer's slab), and the device pair reads every key there, the slab bound
at its byte offset in the arena. It serves at any row count: the pair's 256-row floor prices the
whole-panel twin pass, and this form has none. The mirror's K carries no softmax scale, so the Q
twin does - `QkRopeArgs.hscale` on the fused rope, a `MetalHalfRows` pass after the unfused one.
The host cache takes the window's rows from the mirror byte for byte and the watermark moves to
the window's end, so a continuation gathers no cached row and the first decode step uploads none. A
window that fails leaves the watermark at its own first row: the prepare uploaded the rows
before it, so they stand. It needs the forward's twin scratch panels, key rows that pad to 64 inside `seq_len`, and a
form to read the mirror's keys: the `attn_dev` crown's pair, or none where no row attends densely - an indexer model's
window whose segments all start past the dense rows, every row over its picks (`pf_qsa_all_picked`,
`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`), which a box without the tensor lane takes too. `DASLLAMA_METAL_PF_MIRROR=0`
keeps the panels.

**The panel forms feed the mirror too.** An f16 host-cached session whose window the mirror-fed
form does not take reads its attention off the K/V panels, f32 or their half twins on the device
pair. A continuation fills the panels with every cached row from the host. After each layer's rope
the whole panel, the gathered rows and the window's, converts to halves into the mirror's slab
from its first row (`mirw`: the same `MetalHalfRows` pair, from element zero), the mirror prepared
for the capacity alone (`mirror_prepare_rows` at position zero uploads nothing). The gathered rows
round-trip through f32 exactly, so host and mirror agree byte for byte. The host store then takes
the window's rows from the mirror as the mirror-fed form does, and the watermark moves to the
window's end; a window that fails leaves it at zero, since the panel wrote every row. Without this
the first decode step after a window uploads the whole context's rows into the mirror, a cost
that grows with the context and that the client reads as a slow second token.

**A q8_0, tq4, nvfp4 or f32 session's window feeds its mirror through the codec's store.** The window's
attention reads the f32 panels as it does for any codec. Under a block codec a continuation's cached rows come into
the panels off the mirror, on the device, through the codec's load stamp (`pf_cached_on_device`, decided once a layer
a window; `set_metal_prefill_cached_dev(false)` keeps the host's gather, the same row to the bit), so the window reads
no row of the host cache. The load runs where a row of the segment reads the panel's keys - a row that attends to
every key, or one the masked flash serves: a segment whose rows all attend over their picks, which read the mirror,
brings no cached row in and converts no twin, and the draft head's layer, which attends in no window, none either. An
f32 session's rows, and a ringed layer's, whose slots are not their positions, are the
host's gather (`pf_gather_cached_host`, which counts every row it reads: `REVIEW.das`'s
`check_metal_host_kv_codec` fails a Metal driver function that decodes host K/V rows and counts none; it licenses no
name).
After each layer's rope its own rows - not
the cached ones, which the mirror already holds byte for byte - go from the panel into the mirror's
slab at the window's first row, prepared there (`mirror_prepare_rows` at the window's position): a
q8_0 slab through `MetalKvRowsQ8`, a simdgroup a 32-block and a lane an element on the decode's q8 store shell
(`quantize_q8kv_row`'s scale and rounding), a tq4 slab through `MetalKvRowsTq4`, a threadgroup a
(head, row) rotating the head by the signed transform and quantizing it on the decode's tq4 shell, an
nvfp4 slab through `MetalKvRowsNv4` on the q8 feed's grid (`quantize_nvfp4kv_row`'s bytes), an
f32 slab a row copy (`pf_enc_kv_feed`). Under a block codec the window then decodes those rows back into the panels
(`pf_enc_kv_load`: `MetalKvLoadQ8`, `MetalKvLoadTq4` - which rotates a head back out of the store's basis -,
`MetalKvLoadNv4`), so its attention reads its own rows as the mirror stores them, as the CPU chain's and every later
step's does: one window over a prompt and the same prompt in several land the same row. The rows are the bytes the CPU codec store writes, so the host
store takes them from the mirror byte for byte, the watermark moves to the window's end, and a window
that fails leaves it at the window's first row. A tq4 head is a power of two of 32 to 512 elements -
the rotation's span inside one threadgroup (`pf_kv_feed_codec_ok`).

A prepare that moves an arena slice or uploads rows first retires every step encoded ahead
(`mirror_quiesce`); one that finds the mirror standing at the window's first row
(`mirror_stands`) leaves them. The panel form's prepare at row zero on a standing mirror moves
nothing and uploads nothing either, and its conversion is GPU work on the one queue, ordered
after every step committed before it, so the rows below the window are rewritten with the bytes
they already hold and no step reads a moved slice or a half-written row.

**A released session's mirror goes to the next session on the same pages.** `release_kv_pages_`
announces a paged session before its groups return to the pool, and its mirror stays under a
signature: the allocation stamp (`KVPool.gen`) of each whole page below its watermark. A new
session's first prepare takes the released mirror that shares the most leading stamps with its
own block table, the watermark at their end (`mirror_adopt`). A stamp is process-wide and moves
each time a group is allocated, so a group freed and taken again matches nothing. The pages a
prefix-cache hit attaches are a finished stream's, so the rows a warm turn skips on the host it
skips on the device too; `DASLLAMA_METAL_MIRROR_ADOPT=0` uploads them.

### The mirror arena and its route entries {#kv-mirror-arena}

Every session's KV mirror is a slice of one device buffer, the arena, which grows by a release-all
rebuild. The arena has one bound, the device's largest buffer, since it is one buffer: a live step's
demand - a session's slice, a batch step's or a segmented window's reservation - grows the arena to
itself up to that bound (`mirror_fits_device`), because on unified memory what fits, serves. A batch step's demand past
it declines the batched step with one logged line and its rows step one at a time on the device; a single row's past it
fails the call naming `mirror` under the Metal mode. A Metal-image session whose whole context's slice passes the device's
own bound is refused at its creation naming the rows it holds (`mirror_session_admit`), so the single row's refusal is met
only under the tests' stand-in bound or an arena whose live pinned slices fill it. The cap (`DASLLAMA_METAL_KV_MIRROR_MB`,
`set_metal_decode_mirror_cap_mb`) is the idle budget alone: the size the mirrors no step holds evict
down to after a step is served (`mirror_evict_to_cap`), and the arena stays at the high-water mark it
grew to. A slice is the session's rows rounded up to a power of two, never past its context, so a
session's context in unified memory is what sizes its mirror. The rows-capacity sizes the flat
layers alone: a sliding layer holds a ring of its window past them (`ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`).

**A stated context sizes a slice once.** A session that outgrows its slice has it rebuilt at twice the rows and every
earlier row copied from the host cache again (`metal_mirror_regrows`), and an arena that outgrows its buffer is wired
anew. A scheduler that states its context (`create_scheduler`'s `kv_fixed`, `gpu_kv_fixed_room`, `mirror_fixed_room`) - a
server's slot does - has every slice made at the model's context, the arena opened for its streams' slices at once, and
that many idle slices kept past the idle budget: no prompt pays a rebuild. The stated rooms add up, since every slot's
sessions share the one arena: slices at the widest context stated, each model's own context bounding its own, and the
arena opened for every stated stream; a scheduler's delete withdraws its room (`KvFixedRoom`).

**A route entry counts 32-byte steps from the arena's start.** A route table - the batch step's, the verify's and
the single row's fused attention - names each row's K and V slice, or under a per-layer table the layer's slab inside
it, as a 32-bit count of 32-byte steps (`route_entry`, `ROUTE_STEP_BYTES`): 2^32 steps are 128 GiB, past any arena a
device holds, so every slice is addressed wherever it lies and no step asks whether its streams fit a table. A kernel
moves its arena planes to the row's entry once a thread, the product taken in 64 bits (the shader DSL's `arena_step`),
and indexes inside the slice in 32 bits as its body is written; the index inside one K or V plane is what a 32-bit
element index still bounds, 8 GiB of halves a plane. Every slice starts on a step (`arena_alloc`) and every layer's
slab lies on one: a K/V row is a multiple of 32 elements, a slice's rows a power of two and a ring a multiple of 32
rows. The window's half-row conversion binds each plane's destination at its own byte offset, so neither plane's rows
count from the other's.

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
  with no kernel change. The score slab and the stats are one scratch each segment uses in turn,
  sized for the largest; a segment's tiles read up to 31 query rows past its own, so the Q, output
  and twin panels carry 32 rows of slack past the window and the segments run in order, each
  overwriting the output rows the one before it padded into.
- **K/V.** The window's K/V panel takes every chunk's rows at the window rows. The mirror-fed form
  converts each segment's rows into that session's own mirror slab at the chunk's position. The
  panel form over several segments keeps a gathered panel a segment, filled with its cached rows
  as a window of one session fills its panel (`#prefill-kv-mirror`: off the mirror under a block codec, from the host
  otherwise), and copies the chunk's roped rows into it behind the rope (`enc_copy_row`), so
  one segment's gathered panel is the window's panel, as a window of one session has it.
  The host store reads each segment's slab or panel into its own cache.
- **Mirrors.** Every segment's slice is reserved before any is prepared and the uids are pinned
  meanwhile (`mirror_reserve`, `g_pin`, the batched decode's pattern), so one session's prepare
  never evicts another's rows; a reservation or a prepare that fails sends the whole window to the
  panels. The recurrent mirrors are prepared a segment at a time under `dn_mirror_room`.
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
