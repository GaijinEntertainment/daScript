# dasLLAMA Architecture - the speculative round's host seams

Companion to `ARCHITECTURE_GPU_MTP.md`; a section is cited by its anchor. This document carries how the Metal DFlash2 round
keeps the host off the device's critical path: the verify encoded while the pass runs, the next round's pass committed behind
the verify, and the n-gram model's commit stage folded into the buffers it follows; how the NextN round of an n-gram model does the same with its draft; and the n-gram
heads' gather on the device, which takes the host out from between a pick and the step that reads it.
The selector's greedy walk scores every predecessor side by side (`#walk-split`).
A single stream's recurrent verify stores no state: its kept rows fold (`#mtp-dn-fold`).
The round itself, its two command buffers and the device accept are
`ARCHITECTURE_GPU_MTP.md#mtp-round-one-join`; the replay's own form is `ARCHITECTURE_GPU_MTP_DECODE.md#mtp-replay-form`.

### The verify is encoded while the pass runs {#verify-ahead}

**A round whose verify reads no drafted id on the host before its join holds its pass under every acceptance, because the
picks the host would read are needed only by the walk after the verify.** The pass with its selector is committed with no
wait and the verify's command buffer, embedding its rows off the selector's id list, is encoded and committed behind it on
the same queue (`metal_verify_rows_on_device`), so the device runs pass then verify with no gap and the host's seat prep
and encode overlap the pass. A sampled round qualifies wherever its selection ask lists no draft (`sel_ask_reads_drafts`:
a penalty window over the drafts is the one ask that does); a drawing pass (`MetalDflashWalkSoft`) writes the session's
LCG state into its word buffer before the commit and lands its candidates, q and the stepped state after the verify, in
the round's land (`DflashDeviceSeams.land`), where the host records q - nothing between the pass and the walk reads the
rng, the q record or the picks, so the stream is the waited round's draw for draw. The greedy round of a model whose verify
takes device rows (`metal_verify_takes_device_rows`) always held; `DASLLAMA_METAL_VERIFY_AHEAD` = 1 adds the sampled round,
0 holds the greedy round alone. A round that lands its drafts ahead of its verify holds nothing - the home's joint round,
whose verify reads every stream's ids on the host (`mtp_block_draft_landed`): its pass is waited, since no verify seat
follows to embed its rows off the device.

**A model whose n-gram side input reads ids the host lands - the contexts its rows' heads hash - encodes the verify ahead and
commits it late** (`DASLLAMA_METAL_VERIFY_AHEAD` = 2, `metal_verify_takes_device_rows_late`, the hyper-connection trunk with it): the
seat encodes the whole verify while the pass runs, then waits the pass and lands its picks (`df_land_early`, the pass kept
held so the round's land still lands what it owes), pokes the rows' contexts off the window and the picks into the verify's
gather input (`verify_ple_rows_poke`; the gathered side rows themselves where the host gathers), and only then commits. The poke is a shared buffer's contents written before its command
buffer is committed, so the device reads the rows the ids name; the seam left is the commit-to-start of one buffer instead
of the encode of ~1600 dispatches.

### The next round's pass is committed behind the verify {#pass-ahead}

**A greedy held round commits the next round's pass before it waits its verify, because a pass encoded after the verify lands
leaves the device idle through the host's wake, walk and encode** (`DASLLAMA_METAL_PASS_AHEAD`, `set_metal_pass_ahead`; a
single stream's round over a model whose verify takes its rows off the device, `metal_verify_takes_device_rows`). What the
next pass needs from the round is its accepted count n: the commit stores rows 0..n, and the block stands at `pos + n + 1`
off row n's pick. The count is the device's (`MetalDflashNext`, the verify's tail after its rows' picks): the leading run of
picks that equal the id the next row verified, under the round's live rows, cut past the first accepted draft among the
stream's stop ids - the host walk's count (`mtp_accept_walk`), which the round's commit must repeat for the pass to stand.

**The pass is encoded once and its count-dependent arguments are chosen on the device.** Before the verify is encoded
(`MetalVerifyNext.prepare`, `df_next_prepare`) the drafter encodes the pass into a command buffer of its own with every kargs
struct bound from a device block in place of inline bytes (`kargs_block_begin`), and records one block of those structs a
count the round can land: the real encode at the full count, and a dry encode a count that issues nothing and sums the
encode's shape - its pipelines, bound buffers and offsets, grids - from the split-K scratch turn the real encode started at
(`pf_split_k_turn`), since a site takes the two scratch planes in turn. A count whose shape differs from the real encode's (the
matrix attention's pieces crossing a step, a ring run that wraps) builds no pass that round, and the round after encodes its
own. The verify's tail copies the landed count's block into the bound one, writes row n's pick as the pass's anchor
(`btok[0]`: the pass's embed and its walk read it there), and lays the verify's capture image out as the commit's rows
(`MetalDflashCapRows`), so the commit reads no host copy. The commit computes every verified row and stores the first n + 1:
the ring store's element count is a kargs field apart from its grid (`tw_half`'s `grid_n`), and a slot past the count
keeps the row a windowed layer still attends.

**The round's order.** The verify is committed; the held pass is waited and its picks read off the device
(`df_next_committed`: the pass behind the verify writes the same lists, so the round's land takes them from the host copy);
the next pass is committed; the verify is waited. The device then runs the next pass as the verify ends, and the host walks,
commits and encodes the next verify under it. The round's commit seam finds its rows stored (`df_commit`: the position and
the count match the pass's), and the next round's select takes the pass as its held pass where the ask is the one it encoded
- the anchor, the position, the rows, the drafts, the span and the cut (`df_next_adopt`). Any other ask waits the pass and
drops it (`df_next_settle`), as does every seam that pokes the drafter's buffers or moves a ring: a waited pass, a joint
round, a ring's growth, a session's drop. A commit that does not match starts the stream's context over past its rows.
With the pass behind the verify the device has no idle window after it, so a reject's fold is left to the next verify's
head (`#mtp-dn-fold`).

### The selector's greedy walk scores every predecessor side by side {#walk-split}

**The greedy walk's positions run side by side, because a position's scores wait on nothing but which candidate the position
before it picked, and that is one of its `k` candidates** (`DASLLAMA_METAL_DFLASH_WALK_SPLIT`, `set_metal_dflash_walk_split`).
The walk every home stamps (`GkDflashWalk`) is one threadgroup stepping the positions in series: the predecessor's codebook
row, the candidates' products, their sums, the pick, then the next position. The split form (`MetalDflashWalkSplit`) runs
that position body in a threadgroup a (position, predecessor slot) - the anchor the one predecessor of position 0, the
position before's candidates the predecessors past it - with the same staged products summed in element order, and lands
each pair's first best slot and that pick's confidence (`bst`, `cnf`). The walk itself (`MetalDflashChase`) is then a load a
position: from the anchor, the best slot under the slot picked before, the picks and - where the round cuts on confidence -
their confidences into the id list as `GkDflashWalk` lays them, so the depth rule and the verify read them unchanged. An
empty candidate slot is no predecessor: its threadgroup stages nothing, and no pick reaches it. A sampled walk keeps the
series form, since its draw steps the stream's rng a position at a time.

### The n-gram model's commit stage rides the buffers it follows {#commit-one}

**An n-gram model's conv-ring copies are encoded into the verify's and the replay's command buffers, because each was a
buffer of its own the host waited.** The verify's land saves the ring and writes the verify's rows into it, and a rejected
round restores the save and writes rows 0..a; the save reads the ring after the verify's conv reads and before its rows
land, which the verify's own tail orders (`encode_verify_step`'s `ple_tail`: the save, then the rows, after the
classifier), and the restore and the committed rows follow the recurrent replay in its encoder (`encode_dn_replay`), whose
buffer then commits unwaited as every other model's replay does - the parked step keeps the save and the conv-input rows
alive until the unpark retires the replay. `DASLLAMA_METAL_COMMIT_ONE`; off, the copies run in buffers of their own, each
waited, and the n-gram model's replay is waited.

### The n-gram model's depth-1 NextN round holds its draft {#nextn-held-draft}

**On an n-gram side-input model the depth-1 greedy NextN round commits its draft as a command buffer of its own and the
verify behind it, the verify's gather reading the drafted id on the device** (`#ngram-device-gather`). The draft seat
commits the draft step ending in the device argmax into `btok` (`g_v_chain_held`) and answers the committed token as the
placeholder; the verify seat pokes the stream up to the round's own token as its gather's host ids, names the draft's
`btok` as the id past them (`verify_ple_seat_poke`), encodes its rows - row 1 embedded off `btok` too - and commits with no
wait, so the device runs the draft then the verify with no gap and the round's land reads the winner into
`s.mtp_vbatch[1]` (`metal_mtp_held_rounds` counts the rounds). The draft is a buffer of its own because it starts while
the host encodes the verify: parked in the verify's buffer (`ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain`) it would wait
that encode. Where the host gathers the heads the verify commits late instead
(`chain_draft_late_commit`): it waits the draft's buffer, writes the winner into `s.mtp_vbatch[1]`, pokes the side rows
and commits. A verify that grows a slice, refuses, or takes other than two rows settles the held draft first, as the slow
draft lands. `DASLLAMA_METAL_MTP_HOLD_DRAFT`; off, the draft is waited and its logits row read back before the verify is
encoded.

### The n-gram heads gather on the device {#ngram-device-gather}

**A decode step's n-gram heads are hashed and gathered by one dispatch ahead of the side input's projections
(`MetalNgramGather`, `ple_side_step`), because a gather on the host puts the host between a pick and the step that reads
it.** The step's gather input holds the hash constants - the multipliers, each head's row count and its first row - and a
context of `ngram_size` ids a row, oldest first (`StepRes.bple_ids`, `ngram_meta_poke`, `ngram_ctx_poke`). A threadgroup
is up to 64 floats of one head of one row: it hashes the row's context in 64-bit integers, an EOS id cutting the context as the
CPU hash cuts it, and decodes its span of the table row into `bple_emb`. The table is the mapped image's plane wrapped in
place (`plane_buffer`), never copied, in the two forms the kernel decodes: IQ4_NL blocks and the sharded 4-bit affine
table. A step's rows each hold their own context (`ngram_rows_poke` writes a verify's). Where a pick the device wrote is
among a row's ids, the rows are one stream's list at a stride of one, split over two buffers (`NgramGatherArgs.nhost`,
`StepRes.bple_tok`): the stream's first `nhost` ids are the host's, the rest the device's. That is how the greedy chain's next step
(`ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain`) and the held NextN round's verify (`#nextn-held-draft`) hash a token
the host has not seen. A verify's context poke first takes the round's window snapshot (`mtp_ple_window_snapshot`), as
the host's gather does: a rejected round restores the window from it. The host gathers instead, said once a model with
its reason (`ngram_dev_why`): a table that is no
page-aligned plane of a mapped image or is in another form, a head's row that is not whole 32-groups,
`DASLLAMA_METAL_NGRAM_DEV=0`, the table's home `host` (`ngram_table`, `DASLLAMA_GPU_NGRAM=0`), or an image past three quarters of the device's working set
(`metal_ngram_dev_fits`, `metal_device_recommended_max_working_set_size`). The device's gather binds the table whole, so
the image then stands on the device entire; a quarter of the working set is what a serving model binds past its image -
the K/V mirror, a prefill window's scratch, a drafter - and a table the device cannot hold beside them fails a later
command buffer, where the host's gather binds none of it.

### A single stream's recurrent verify stores no state: its kept rows fold {#mtp-dn-fold}

**Where one stream's verify runs the fused rows step over a trunk with no n-gram side input, the verify writes no shadow
region and a reject replays nothing (`DASLLAMA_METAL_DN_FOLD`, `set_metal_dn_fold`; the shadow region's round,
`ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay`, serves every other verify).** The fold stamp of the fused step
(`MetalDnRowsFold`, `enc_dn_rows_fold`) runs the group's rows from its lanes' registers and tapes, a recurrent layer a slot,
what a later fold reads: each row's input row, its key row, its delta row and its decay. The landed verify's tape leaves the
step as the fold the session's mirror is owed (`DnOwed`): the mirror's position moves past the verify's rows while its stored
state stays at the verify's first row, and the walk's reject shortens the owed rows to the ones it kept
(`metal_mtp_rollback_seat`). The owed rows reach the state one of three ways. A reject commits the fold alone, in place and
with no host wait where replays run unwaited (`dn_fold_alone_commit`, `DASLLAMA_METAL_REPLAY_UNWAITED`): the device runs it while the host walks and encodes the next pass, the same
window the replay ran in. A round whose every row was accepted calls no rollback, so the session's next verify takes the fold
at its own head: the stamp folds the kept rows into the state and the history window, stores both in the mirror's second
region, which the seat flips live, and runs its rows on. Any other reader of a mirror - a plain step, a prefill, a snapshot, an
eviction, a quiesce - settles the fold first (`dn_fold_settle` through `dn_mirror_owes`: the fold alone, waited). A fold is one
fused multiply-add a state element a row, `st dec + k d` with the taped delta, and the rows step's update is written as the
same fused multiply-add in every recurrent stamp (`MetalDnStepT`, `MetalDnScanT`), so the folded state is the stepped state bit
for bit: a taped delta is a rounded value, and a step left to fast math does not round it. The fold alone runs no row, so a
key head's second value head reads no history window and the in-place store races nothing.
A reject behind whose verify the next pass already stands (`#pass-ahead`) has no idle window, so it leaves its fold to the next
verify's head as a full accept does.

