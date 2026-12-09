# dasLLAMA Architecture - the speculative round's host seams

Companion to `ARCHITECTURE_GPU_MTP.md`; a section is cited by its anchor. This document carries how the Metal DFlash2 round
keeps the host off the device's critical path: the verify encoded while the pass runs, and the n-gram model's commit stage
folded into the buffers it follows; how the NextN round of an n-gram model does the same with its draft; and the n-gram
heads' gather on the device, which takes the host out from between a pick and the step that reads it. The round itself, its two command buffers and the device accept are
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
`DASLLAMA_METAL_NGRAM_DEV=0`, or an image past three quarters of the device's working set
(`metal_ngram_dev_fits`, `metal_device_recommended_max_working_set_size`). The device's gather binds the table whole, so
the image then stands on the device entire; a quarter of the working set is what a serving model binds past its image -
the K/V mirror, a prefill window's scratch, a drafter - and a table the device cannot hold beside them fails a later
command buffer, where the host's gather binds none of it.
