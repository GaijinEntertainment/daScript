# dasLLAMA Architecture - the speculative round's host seams

Companion to `ARCHITECTURE_GPU_MTP.md`; a section is cited by its anchor. This document carries how the Metal DFlash2 round
keeps the host off the device's critical path: the verify encoded while the pass runs, and the n-gram model's commit stage
folded into the buffers it follows; and how the NextN round of an n-gram model does the same with its draft. The round itself, its two command buffers and the device accept are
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

**A model whose n-gram side input reads the host's ids - its rows' hash gather - encodes the verify ahead and commits it
late** (`DASLLAMA_METAL_VERIFY_AHEAD` = 2, `metal_verify_takes_device_rows_late`, the hyper-connection trunk with it): the
seat encodes the whole verify while the pass runs, then waits the pass and lands its picks (`df_land_early`, the pass kept
held so the round's land still lands what it owes), gathers the side rows against the window and pokes them into the
verify's side-input buffer, and only then commits. The poke is a shared buffer's contents written before its command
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

**On an n-gram side-input model the depth-1 greedy NextN round commits its draft as a command buffer of its own and
encodes the verify while it runs, because the side input's rows for the drafted position are built on the host from the
drafted id** - so the draft cannot ride the verify's buffer as `ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain`'s parked draft
does. The draft seat commits the draft step ending in the device argmax into `btok` (`g_v_chain_held`) and answers the
committed token as the placeholder; the verify seat encodes its rows, embedding row 1 off `btok` on the device, and commits
late (`chain_draft_late_commit`): it waits the draft's buffer, writes the winner into `s.mtp_vbatch[1]`, pokes the side
rows (`verify_ple_rows_poke`) and commits. The host's encode of the verify overlaps the draft's device time and no logits
row is read back between them (`metal_mtp_held_rounds` counts the rounds). A verify that grows a slice, refuses, or takes
other than two rows settles the held draft first, as the slow draft lands. `DASLLAMA_METAL_MTP_HOLD_DRAFT`; off, the
draft is waited and its logits row read back before the verify is encoded.
