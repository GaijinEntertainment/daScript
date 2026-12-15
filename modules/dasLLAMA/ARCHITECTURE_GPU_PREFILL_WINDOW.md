# dasLLAMA Architecture - the Metal prefill window's device forms

Companion to `ARCHITECTURE_GPU_PREFILL.md`; a section is cited by its anchor. This document
carries the third form of the prefill attention - the pair of device-direct tensor GEMMs around a
row softmax written in place - the region-fed window that pair reads its keys from and the
adoption of a released session's region, the region arena's growth and route entries, the segmented window that holds several sessions' chunks,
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
It serves under the `attn_dev` crown. Over the f32 K/V panels it asks both attention classes on
the 64 lattice (`mmattn`) and a query panel of 256 rows or more; the region-fed window asks the 32
lattice and no row floor, since its keys are the region's.

Five dispatches a layer replace the trio's three:

- **The K/V twin passes** (`enc_kv_twin`, `MetalHalfRows` twice) convert the layer's K and V
  panels to halves over all `nk64` rows, the softmax scale folded into K, for a segment with a row
  that reads them (`#prefill-kv-region`). The twins are one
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

**A region-fed segment whose layer has a head of 256 and plain causal rows - no window, soft cap, sinks, uniform span or
ring - runs its attention as one dispatch with no score slab** (`MetalAttnFlash`, `pf_attn_flash_serves`,
`DASLLAMA_METAL_PF_ATTN_FLASH`). A panel-fed segment takes the form's masked stamp alone, over its panels' twins, where an
indexer's picks mask its rows (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa-mask`). A threadgroup is four simdgroups: two pairs, a pair a tile of sixteen rows of one query
head, each simdgroup one half of the head's 256 dims. A lane keeps its part of Q in the score product's left operand for
the whole walk and 64 floats of O in registers; a step is sixteen keys, read straight off the region's K and V halves by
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
  starts sixteen keys before its last and masks the keys the step before took: the region's rows past the window's last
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

### The region-fed window {#prefill-kv-region}

A window's K/V rows land in the session's region of the device arena (`#kv-region-arena`) - the session's only K/V - and no
row of them comes to the host. Two forms store them.

**The region-fed form: an f16 session's window keeps no K/V panel past its own rows.** Each layer's K and V rows convert to
halves straight into the region (`MetalHalfRows`, at the window's first row of the layer's slab), and the device pair reads
every key there, the slab bound at its byte offset in the arena. It serves at any row count: the pair's 256-row floor prices
the whole-panel twin pass, and this form has none. The region's K carries no softmax scale, so the Q twin does -
`QkRopeArgs.hscale` on the fused rope, a `MetalHalfRows` pass after the unfused one. It needs the forward's twin scratch
panels, key rows that pad to 64 inside `seq_len`, and a form to read the region's keys: the `attn_dev` crown's pair, or none
where no row attends densely - an indexer model's window whose segments all start past the dense rows, every row over its
picks (`pf_qsa_all_picked`, `ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`), which a box without the tensor lane takes too. On a
model with ringed layers the window is at most the ring's slack (`kv_region_ring_slack`), so its rows sit in a ring whole while
its queries read them (`ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`). `DASLLAMA_METAL_PF_REGION=0` takes the panel form.

**The panel form: the window's attention reads the K/V panels and the window's own rows go from the panels into the
region.** An f16 session whose window the region-fed form does not take, and every q8_0, tq4, nvfp4 and f32 session, reads
its attention off the f32 panels (or their half twins on the device pair). After each layer's rope the window's rows - not
the cached ones, which the region already holds - go from the panel into the region's slab at the window's first row: an f16
slab through the `MetalHalfRows` pair, a q8_0 slab through `MetalKvRowsQ8`, a simdgroup a 32-block and a lane an element on
the decode's q8 store shell (`quantize_q8kv_row`'s scale and rounding), a tq4 slab through `MetalKvRowsTq4`, a threadgroup a
(head, row) rotating the head by the signed transform and quantizing it on the decode's tq4 shell, an nvfp4 slab through
`MetalKvRowsNv4` on the q8 feed's grid (`quantize_nvfp4kv_row`'s bytes), an f32 slab a row copy (`pf_enc_kv_feed`). Under a
block codec the window then decodes those rows back into the panels (`pf_enc_kv_load`: `MetalKvLoadQ8`, `MetalKvLoadTq4` -
which rotates a head back out of the store's basis -, `MetalKvLoadNv4`), so its attention reads its own rows as the region
stores them, as the CPU chain's and every later step's does: one window over a prompt and the same prompt in several land the
same row. A tq4 head is a power of two of 32 to 512 elements - the rotation's span inside one threadgroup
(`pf_kv_feed_codec_ok`). A ringed layer's rows land in ring pieces (`kv_region_ring_pieces`), so a window of more rows than the
ring leaves the ring holding its last positions.

**A continuation's cached rows come into the panels off the region.** Under a block codec they come on the device, through
the codec's load stamp (`pf_cached_on_device`, decided once a layer a window; `set_metal_prefill_cached_dev(false)` takes the
host's decode, the same row to the bit). The load runs where a row of the segment reads the panel's keys - a row that attends
to every key, or one the masked flash serves: a segment whose rows all attend over their picks, which read the region, brings
no cached row in and converts no twin, and the draft head's layer, which attends in no window, none either. An f16 and an f32
session's rows, and a ringed layer's, whose slots are not their positions, the host decodes off the region's memory into the
panels once every step that writes the region has retired (`pf_gather_cached_host`, which counts every row it reads:
`REVIEW.das`'s `check_metal_host_kv_codec` fails a Metal driver function that decodes K/V rows on the host and counts none;
it licenses no name). A ringed layer brings its last `ring` positions, the rows its queries' windows reach.

**The watermark moves to the window's end, and a window that fails leaves it at the window's first row** - the rows before it
stand. A window that stores no row - an output-only window (`keep_hidden` with the logits skipped), a codec no store stamp
serves - serves from a history's start alone and declines a continuation (`kv_rows`).

### The region arena and its route entries {#kv-region-arena}

**A Metal-image model's session holds no host K/V: its region - a slice of one device buffer, the arena - is its only copy.**
`create_session` allocates no cache for it (the paged constructor takes no page), every step and window writes its rows in
the region, and nothing reads them back. The slice is cut at the session's first step (`kv_region_prepare`) for the model's
whole context - a flat layer's rows at `seq_len`, a sliding layer's ring past them
(`ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`), an indexer model's key planes behind the V plane - and held until the
session's release gives it back (`kv_region_session_released`) or another session takes it. A session's history is the rows the
device wrote, `[0, watermark)`: a call under the watermark steps the history back, which moves nothing since a row sits at its
position; a call past it panics (`kv_region_gap_panic`), because no copy exists to bring the rows between from - and a session
that holds no slice panics there before it takes one, so a call that cannot be served costs no other session its rows.

**The arena is cut for the sessions asked, and under a held slice it grows by a device copy.** It is one buffer, so the device's largest
buffer bounds every asked session's slice together, and its whole length weighs on the process once a pass binds it,
whatever rows were written - an arena of 48 slices with one in use weighs 48 - so it is cut for the asked sessions and no
more, at the slice of the session that opens it. The count is the regions a program asked (`set_gpu_resident_regions`,
one by default) or the streams the live schedulers stated (`gpu_kv_fixed_room`; `create_scheduler` states a Metal-image
model's streams, and its delete withdraws them, `KvFixedRoom`), whichever is more (`metal_kv_sessions_asked`). The arena is
made anew at a first slice while no slice is held (`arena_open`); a session that finds no room while fewer slices are held than
sessions asked - a scheduler stated its streams since - grows it (`arena_grow`: a new buffer, each held slice copied across at its own offset). A session that finds every asked slice held takes the least recently prepared session's (`kv_region_bind`), as a discrete home's
session takes the least recently used region: the loser's rows are gone with its slice, so it starts again from position 0
or its next step panics naming the ask, and a session kept alive but never stepped again costs no region. One command's
sessions - a batched step's rows, a window's segments - never take a slice from each other (`kv_region_joint_begin`), and a
command over more sessions than slices panics. A Metal-image session whose whole
context's slice passes the device's own bound is refused at its creation naming the rows the device holds
(`kv_region_session_admit`), and an arena for the asked count past it panics at its opening.

**A device-home session on Metal is pinned to its slice, and a finished one parks its rows under a claim.**
`create_device_session` on a Metal-image model makes the host-less session with `Session.kv_pinned` set and not the whole-model
driver's `device_kv`, whose riders (streams made on the card, no window captures) are that driver's: no other session takes a
pinned slice, so an outsider that finds every slice pinned panics and the holder steps on. The device-home verbs reach the
Metal home through the facade by what they are handed (`DeviceHomeSeat`: a pinned session, or a negative claim - the driver's
are positive): `gpu_device_kv_park` moves the slice from the session's uid to its claim (`g_parked`), where it outlives the
session until a session takes it, least recently prepared first with the unpinned live ones, or a weights drop gives it back (`parked_drop_all`); `gpu_device_kv_adopt` hands a
fresh session the claim's first `npos` rows by re-keying the slice - no row moves - and refuses more rows than the claim holds,
another codec's, a position under the claim's ring floor, and a claim already adopted or taken. The scheduler's device mode
(`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`) rides that on Metal with the home's own prompt window and the
scheduler's codec: a conversation's next turn adopts the rows the turn before parked and prefills its new suffix alone. A
recurrent model's state is parked with the rows and adopted where it stands (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`); its
prefill window ends at each checkpoint stop, where the window's end keeps the state. A prompt's media rows park with the
rest: a span's positions are ids of its rows' content, so a claim matches a later prompt across the same media and stops at
other media's first row; a hit that ends inside a span is no hit, and the session starts at its region's first row.

**A page pool stands behind the regions** (`ARCHITECTURE_ENGINE_SERVING.md#device-home-pool`, `Scheduler.pooled`). A scheduler
asked for pages over a Metal-image model keeps its `KVPool` and prefix cache while its streams take no page, and in device mode
the scheduler's pool path runs as on the discrete homes: a parked claim's rows go down into the pool's pages before another
session takes its region (`DeviceHomeSeat.victims`, `pool_down`), and a returning conversation's opening comes up into a
fresh region (`pool_up`). The pool's blobs are wrapped in place as device buffers for a move (`pool_blob_buffer`), so the rows move as
device copies (`MetalCopyBytes` through `register_device_copy`, a run a span of pages back to back, cut at a ring's wrap) and stand once. A recurrent
state enters the prefix cache as a host snapshot off its slot or its checkpoint row (`dn_slot_snapshot`) and returns
through the session's host arrays, which its next step syncs into the slot. A context file saves and restores that pool. A
draft head's rows are a layer among the rest and move with them. An indexer slice's raw keys ride the moves as the pool's key
plane holds them, a position's slots together (`MetalQsaRowsMove` through `register_qsa_pool_keys`), and its pooled keys are
built off them once they are up (`MetalQsaKeyPool`); rows that go down with no keys mark the pool keyless, and an indexer slice
takes no rows up from a keyless pool (`KVPool.qsa_keyless`).

**A route entry counts 32-byte steps from the arena's start.** A route table - the batch step's, the verify's and
the single row's fused attention - names each row's K and V slice, or under a per-layer table the layer's slab inside
it, as a 32-bit count of 32-byte steps (`route_entry`, `ROUTE_STEP_BYTES`): 2^32 steps are 128 GiB, past any arena a
device holds, so every slice is addressed wherever it lies and no step asks whether its streams fit a table. A kernel
moves its arena planes to the row's entry once a thread, the product taken in 64 bits (the shader DSL's `arena_step`),
and indexes inside the slice in 32 bits as its body is written; the index inside one K or V plane is what a 32-bit
element index still bounds, 8 GiB of halves a plane. Every slice starts on a step (`arena_alloc`) and every layer's
slab lies on one: a K/V row is a multiple of 32 elements and a ring a multiple of 32 rows. The window's half-row conversion
binds each plane's destination at its own byte offset, so neither plane's rows count from the other's.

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
- **K/V.** The window's K/V panel takes every chunk's rows at the window rows. The region-fed form
  converts each segment's rows into that session's own region slab at the chunk's position. The
  panel form over several segments keeps a gathered panel a segment, filled with its cached rows
  as a window of one session fills its panel (`#prefill-kv-region`: off the region on the device under a block codec,
  decoded off it on the host otherwise), and copies the chunk's roped rows into it behind the rope (`enc_copy_row`), so
  one segment's gathered panel is the window's panel, as a window of one session has it.
- **Regions.** Every segment's session holds its own region (`#kv-region-arena`), prepared at the segment's first row. The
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
