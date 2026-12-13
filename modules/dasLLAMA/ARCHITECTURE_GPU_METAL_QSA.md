# dasLLAMA Architecture - the QSA indexer on the Metal home

Companion to `ARCHITECTURE_GPU_PREFILL_WINDOW.md`; a section is cited by its anchor. This document carries the QSA
indexer as the Metal home serves it (`ARCHITECTURE_ENGINE.md#qsa` states the indexer itself): its planes in a stream's
mirror slice, the keys' moves between the slice and the session's host rows, the dispatches of a decode step's rows,
and the attention over a row's pick list.

### The indexer's planes and a step's dispatches {#metal-qsa}

**The Metal home serves an indexer model over an f16 mirror and over each block codec's** (`metal_qsa_on`: the indexer
kernels built, the pick-list stamps of the session's codec built - `qsa_gather_codec_ok`; an f32 mirror has none -, the
projection rows in the blob as halves - `Model.qsa16blob`, the plane the Vulkan image holds - and a key of whole
32-lanes). Elsewhere an indexer layer attends to every key, and so does every layer under the seat off (`set_metal_qsa`),
its slices then holding no indexer planes. The indexer's own planes are halves under every K/V codec.

**A stream's mirror slice holds the indexer's two planes behind its V plane** (`KVMirror.qoff`, `qpool`;
`mirror_slice_shape`): the raw key of every position and the pooled key of every block, a slot an indexer layer,
both half floats. They are part of the slice, so the arena's allocation, eviction, regrow and adoption carry them with
the K/V rows. The host is the keys' source of truth as it is the rows': a step's and a window's raw keys are written
back to the session's host rows - a flat session's own, a paged one's plane of its pool (`mirror_qsa_writeback`,
`qsa_host_keys`) - and a slice that takes rows up from the host takes their raw keys with them and pools the blocks
they complete on the host, the planes being host-visible memory (`mirror_upload_qsa`, `qsa_pool_halves`). Only raw keys
are stored off the slice. A session that brings rows up with no keys of its own - pages a writer that kept none wrote -
is refused by name: past the dense rows its attention would pick off keys no row of it wrote.

**The key and query kernels rotate by the model's rope table over every position a slice reaches**
(`metal_qsa_rope_tab`): a block's key rotates at the block's first position, which a step's own rope rows do not hold.
The table holds a power of two of rows from 4096 (`qsa_rope_tab_rows`) and is rebuilt at twice the rows when a deeper
position is asked, so a decode step one row past the last does not build it: a build walks every position's sines on the
host, 24 ms at 120K positions on the M5 Max, and a table built to the row asked would pay it on every step past the deepest row seen.

**The key, query, score and pick kernels are stamps of templates in the Metal kernel file** (`MetalQsaRowT`,
`MetalQsaKeyT`, `MetalQsaQueryT`, `MetalQsaScoreT`, `MetalQsaPickT` over `MetalWgRadix`); the pick template has three
stamps, `MetalQsaSelect` writing a row's pick list, `MetalQsaSelectRouted` the lists of several streams' rows and
`MetalQsaSelectBits` a row's bit mask (`#metal-qsa-mask`), and the query and matrix-unit score templates a routed stamp
each beside their plain one. The
projection is a stamp of the shared router GEMV. The discrete homes' indexer templates stay theirs: the Metal kernel file cannot require the
discrete kernel file (both define the lane reductions), those templates index a plane from its buffer's start in 32
bits where a stream's planes sit at an offset in the mirror, and their key and query rows take no window row offset.
The score keeps its dispatch name on both homes (`qsa_score`), each with its own body, and `REVIEW.das`'s
twin-body check (`TWIN_BODY_RULED`) names it with this section.

**A decode step runs an indexer layer's dispatches between its K/V store and its attention** (`encode_qsa`): the
projection over the step's rows, then a stream's rows at a time the raw keys into its plane with the blocks they complete
pooled (`MetalQsaKey`), and - where the deepest row is past the dense rows - the query heads, every seen block's score and
a pick list a row (`metal_qsa_enc_picks`). One row is a single step, several rows of one stream a verify round, and a
batched step or a joint verify's groups are several streams, each an entry of `g_qsa_rows` with its own planes and
position (`qsa_rows_of_batch`, `qsa_rows_of_groups`). Such a step runs each stream's keys as that
stream's dispatch, then one dispatch each over every row for the query heads (`MetalQsaQueryRouted`), the scores
(`MetalQsaScoreMtRouted`) and the pick lists (`MetalQsaSelectRouted`). A routed stamp reads a row's position, its stream's
planes and its slice's rows off the step's indexer routes (`qsa_routes`), four words a row, one table for every indexer
layer; the routed scores move the arena to the row's pooled keys by its route entry. Where the routed scores do not serve
(`metal_qsa_score_mt_routed_serves`) each stream's scores are its own dispatch, landing at its rows of the step's score plane.
The routed score gives a threadgroup one row, where the plain form's tile is eight rows of one stream, and scores no row
that keeps every block it sees: its selection reads no score. A selection is one threadgroup a row and a stream's scores
a few, so a dispatch a stream runs the streams in turn where one dispatch runs them side by side: at sixteen streams of
the Qwen4-35B behind 30K positions on the M5 Max a step's selections take 0.37 ms in one dispatch a layer and 5.5 ms in
sixteen, its scores 0.61 ms and 1.1 ms, its query heads 0.02 ms and 0.18 ms. A step where any stream's slice holds no
planes runs no indexer
dispatch and attends to every key on every stream. The draft head's layer is an indexer layer as the trunk's are - its
draft step, its rows of a verify round and its prompt warm, which writes keys alone. Past the dense rows the layer's
attention is the gather (`metal_qsa_enc_gather`): the queries staged as halves (`MetalSqAttnGatherQ`), then the
all-queries template under `QSA` at a head of 128 or 256, one row a group, walking the cells of the row's pick list in
pieces of 64 keys (`metal_qsa_gather_pieces`), its records joined as the tile form's. Over a block codec's mirror the
stamp is that codec's (`enc_attn_gather`), which decodes a picked cell's elements at its staging
(`ARCHITECTURE_GPU_BATCH.md#metal-attn-all`).

**A window's rows past the dense rows take their picks a chunk at a time** (`PfQsaPick`, `pf_qsa_pick_acquire`): a
chunk's rows are what a 16 MiB score plane holds at the deepest segment, 256 at most, and the gather splits a row's walk
into eight pieces at most, the chunk's rows filling the grid. A segment's keys are written ahead of its attention
(`pf_enc_qsa_keys`). The window attends to every key past the dense rows, said once, where the mirror does not hold
its keys ahead of its attention in a codec the pick-list stamps read - the mirror-fed form and a panel-fed window of an
f16 or block-codec session all do (`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-mirror`) -, the attention head is not
128 or 256, or a K/V head carries more than sixteen q heads (`pf_qsa_dense_why`). A picked row of a block-codec window
so attends its keys as the mirror stores them. A tq4 mirror's rows are rotated and the window's queries are not, so a
tq4 window rotates a chunk's queries into a scratch plane ahead of the gather (`MetalFwhtSign`) and rotates the chunk's
sums back after the combine (`MetalFwhtUnsign` at the rows' offset).

**The projection has two forms, and both write the rows the key, query and score kernels read** (window row r at
`r (hs + nh hs)`). Decode steps, verify rounds and a short window run the stamp (`MetalQsaProj`) over the f32 block
input, one dispatch a segment. A hyper-connection window of 64 rows or more, where the seat is on
(`set_metal_qsa_proj_tile`, `DASLLAMA_METAL_QSA_PROJ_TILE`) and the half tile's pipelines are built, runs the engine's half tile (`pf_enc_hmm`) once over
every window row (`pf_enc_qsa_proj_tile`). Its input is the attention site's f16 twin of the block input: from the convert
knee the mixer stores the twin (`pf_hc_twin`), else the input projections' convert pass writes it, and those projections
read the same halves. Under the knee the projection
converts the rows into halves of its own. The rows enter as halves, so a projection moves by up to the half rounding of x.
At 3866 rows the tile is twenty times the stamp's speed on the M5 Max. Below 64 rows the stamp's cost is close to the tile's fixed cost.

**The score has two forms on the Metal home, and a score dispatch picks one in `metal_qsa_enc_score`; a step over several
streams takes the matrix-unit form's routed stamp where that serves (`metal_qsa_enc_score_routed`).** The
matrix-unit form (`MetalQsaScoreMtT`, `enc_qsa_score_mt`) serves where its stamp built, its init probe
(`qsa_score_mt_probe`) passed, the seat is on (`set_metal_qsa_score_mt`, `DASLLAMA_METAL_QSA_SCORE_MT`), the key is 128 wide under four query heads and
the dispatch's first row sees sixteen blocks; the stamp `MetalQsaScore` serves everywhere else. The matrix form runs
`matmul2d` through the shader DSL's `dt` flavor: a 16 x 32 x 128 product of sixteen pooled keys, read straight off the
plane, against eight rows' four heads, which the threadgroup stages once as halves from the f32 projected rows. The staging
is a form change (f32 to half), so it is no pass-through staging, and the query kernel writes no half plane. The product
lands in the lane layout the rows8 kernels and the all-queries attention assume, where a lane holds a row's four heads for
a block, so a lane sums the rectified heads in its own registers. That layout is the device's, so the probe runs the stamp
against a double reference, and a box that lays its lanes out another way keeps the stamp. A run reads only blocks that
its tile's last row sees: a run that would cross that line starts sixteen blocks below it. The queries enter as halves, so
a score moves by up to the half rounding of its products.

### A window's two attention forms past the dense line {#metal-qsa-mask}

**A window's indexer rows past the dense line attend through one of two forms, split at a knee of keys a row**
(`PF_QSA_MASK_KNEE`, `pf_qsa_mask_end`). Rows whose keys are at most the knee take the one-pass flash under a bit mask a row
(`MetalAttnFlashMask`, the `MASK` stamp of the window flash's template, `pf_enc_qsa_mask`); deeper rows take the gather over
their pick lists (`pf_enc_qsa_attend`). A segment that straddles the knee splits at it. The flash walks every key under a
row, so its cost grows with the depth, while the gather's follows the picks alone; the knee is where the two cost the same.
On Flash-Next over the M5 Max a 2048-row window's twelve indexer layers run 38 ms faster masked at 12.3K keys a row, the
same at 14.3K, and 50 and 88 ms slower at 16.4K and 18.4K: the knee is 14336 keys. Decode steps and verify rounds take the gather at every depth.

**The masked form is one flash dispatch a segment.** Its picks come a chunk at a time - queries, scores, then the select's
bit stamp (`MetalQsaSelectBits`: `MetalQsaPickT` without `LIST`, a bit a block, `cap / 32` words a row) writing the chunk's
rows into the window's mask plane (`PfQsaPick.bmask`) from the segment's first picked row. The flash then covers the
segment's rows up to the split: a row under the dense line keeps every key, a row past it drops the keys of every block it
sees whole whose bit is clear, and a block the row has not finished is kept, its cells bounded by the causal test. A lane
holds each of its two rows' current mask word across the eight steps the word covers and reads the plane again only when
the word changes or its four keys span two blocks; a mask read a key costs the form 3% of its window time at 12K keys on the M5 Max. The
mask words ride the flash's uniform with `AttnArgs`' fields (`AttnFlashMaskArgs`). The form serves where the window's one-pass
flash serves the layer, its stamps built, the one-pass probe passed and a block a power of two of at least four keys - a
lane's four keys then span two blocks at most - and where the seat is on (`set_metal_qsa_mask`,
`DASLLAMA_METAL_QSA_MASK`). The queries enter as halves, as the flash's dense rows' do, where the gather reads f32 queries.

**The masked form reads K and V halves: the mirror's rows on a mirror-fed window, the panels' twins on a panel-fed one.** A
block codec's window is panel-fed: its panels hold the cached rows and its own rows as the mirror stores them
(`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-mirror`), and the device pair's twin pass (`enc_kv_twin`) has their halves
with the softmax scale on K, where a mirror-fed window's Q carries it. So a block codec's picked rows take the masked flash
for the segments an f16 window's do, with no stamp of their own and no rotation under tq4, and a panel-fed segment with no
row to mask keeps the device pair.

**No step of the masked flash is skipped for the tile's rows' picks.** On Flash-Next's own picks a 32-row tile's 16-key
steps that no row of the tile keeps are 1% of the steps at 4K keys, 7% at 8K and 15 to 20% at 16K, under the knee.
