# dasLLAMA Architecture - the Vulkan whole-model driver's recurrent decode

Companion to `ARCHITECTURE_GPU_VULKAN.md`; a section is cited by its anchor. This
document carries the deltanet decode step's per-session resident state and the whole-model
driver's hybrid token command. The prefill window chain and byte stores these build on are in
`ARCHITECTURE_GPU_VULKAN.md`; a streamed expert layer's prefill - its GPU/CPU split and the
per-expert chain - is in `ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split`; the routed block an MoE
layer takes - the prefill window's and the token command's - is in
`ARCHITECTURE_GPU_VULKAN_MOE.md`; the cm2 tile pick and the MoE expert chain on the tiles are in
`ARCHITECTURE_GPU_VULKAN_GEMM.md`, the KHR arm's kq tile is `ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile` and the
decode GEMV family's lane split is `ARCHITECTURE_GPU_SHARED_GEMM.md#kq-gemv-lanes`; the
model's residency on the card is in `ARCHITECTURE_GPU_VULKAN_RESIDENCY.md`, the token command's
logits landing on the transfer queue in `ARCHITECTURE_GPU_VULKAN_LANDING.md`, the NextN draft head is
`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head`, and the N-row token command is
`ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command`.

### The deltanet decode step's resident state follows its session {#dn-step-owner}

**The deltanet decode step keeps one device copy of a recurrent layer's state and conv ring,
and that copy belongs to one session at a time.** A recurrent layer's device slot records the host address of the session state it uploaded (`DnStep.own`, a `DnSlotOwner` record of
`dasllama_gpu_tier` - the state and conv history addresses, the ring image the row reads, `valid`
and `dirty` - which the CUDA home's slots carry too, bound, read and dropped through the record's
verbs `dn_slot_bind` / `dn_slot_holds` / `dn_slot_advance` / `dn_slot_in` / `dn_slot_drop`): a step
from the owner runs on the resident copy; a step from a
different session sends the resident copy home to its owner's buffers when it is dirty, then
cold-uploads its own state and takes the slot. A flush request (`vk_dn_step_flush`) writes only
when the requester is the owner - a foreign session's state is already on its host, so the
request is a no-op there. The whole-model driver keeps a slot per mirror region
(`ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command`), so sessions on their own regions never
flush each other's state. The resident prefill takes its region's
slot the same way: a prompt from position zero zeroes that slot, so the chain first sends home
whatever another session left dirty in it (`vk_rdec_dn_flush_owners`).

**A session's identity outlives nothing.** Every Session with deltanet state carries a
`DnOwner` token whose range is that state's host addresses; the token's finalizer - run by the
Session's own finalizer, at every `delete` - releases the device copies the range owns without
writing them (`vk_dn_step_release`), so a later switch never flushes into freed memory and a
new session at the same addresses never inherits a dead one's copy. The token and its
finalizer live beside Session in the engine module: a struct's finalizer is resolved in the
scope of the module that deletes it, and a Session dies in modules that see the engine and
never the tier (the scheduler reaps its streams through the facade). A session's own
position-zero reset releases its own copies the same way (`dn_reset`), and so does its
speculative-round restore on the CPU rail (`mtp_state_restore`): the session's host state is
authoritative, and the other sessions' copies stay theirs; the device rollback of a rejected verify
keeps the slots, valid and dirty (`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback`). The whole-device invalidate
(`vk_dn_step_invalidate`) remains the seam for a dropped model, where every host copy is
authoritative at once. The engine reaches those seams through the tier's forwarders:
`dn_flush_layer` per layer before any CPU read of `dn_state` or the conv history,
`moe_gpu_dn_release` for one session's copies, and `moe_gpu_dn_invalidate` for every copy at
once.

**A device-home session of a discrete home has no host copy of its state.** Its K/V lives in its region and nothing on the
CPU ever steps it, so `make_run_state` leaves `dn_state` and `dn_conv_state` empty (`hostless`, from
`create_device_session_`; the Metal blob's session keeps its arrays) and gives the session a key a layer instead
(`Session.dn_keys`): the address a slot records as its owner, and the range the `DnOwner` token releases. Such an owner is
`hostless` in its `DnSlotOwner` record (a null history address at the bind), and a slot never writes back to it
(`dn_slot_writes_back`): taking the slot from it, or the prefill's send-home, drops its copy unwritten. Its state reaches
a slot three ways and no other. From zero - a fresh session, or `dn_reset` - the driver's first ownership call zeroes the
slot on the card (`Session.dn_from_zero`, the `rdec_dn_own_zero` seat; the window chain zero-fills a fresh prompt's slots
itself). From a prefill or a restored checkpoint row, the slot is already the session's and the bind names its key
(`rdec_dn_prefill_own`). From the host pool, the checkpoint's own arrays are uploaded and the slot rebound to the key
(`gpu_device_dn_import_`). An ownership call for a slot the session does not hold, with none of the three behind it,
panics by name (`dn_require_host_copy`): the state is in no array to bring up. `dn_state_len` / `dn_conv_len` answer the
state's size for either kind of session, and a host snapshot of such a session is refused by name (`dn_state_to_host`) -
its snapshot is the region's (`gpu_device_kv_snapshot`).

### The whole-model driver's hybrid token command {#hybrid-token-command}

**A recurrent layer rides the same recorded token command as an attention layer.** The
whole-model driver (`ARCHITECTURE_GPU.md#gpu-backends`, `dasllama_gpu_resident.das`) records one
command per model whose per-layer body is one of two heads followed by the shared FFN tail (a q8 triple with a Q8_0 feed runs `Q8GemvGuN1` - the gate and up dots, the activation and the hidden row's Q8_0 requant in one dispatch, a workgroup a 32-row block - else the gate and up GEMVs as ONE two-region dispatch where the two planes share a format and a slab (`RLayer.gu_merged`: [gate | up] landing in the gate buffer, the act reading its up side `hid` past the gate's; a GEMV a plane in the rows form, whose y rows sit `hid` apart a column) and the act+requant kernel; then the down GEMV; a q8 wo or down GEMV whose residual step quantizes to Q8_0 carries that step as its last-arriving workgroup's epilogue (`Q8GemvAr`: the rows into a `@coherent` plane, an arrival counter, the `ArRq` math over the whole row by the last workgroup) so no dependent dispatch follows it; an E-series layer's per-layer-embedding branch follows in three dispatches - the FFN residual step quantizes the row it writes as it is (`ArArgs.no_norm`, the gate's feed), the gate GEMV, and `Q8GemvPleAct`, which builds gelu(gate) x the side row and its Q8_0 blocks in workgroup memory and runs the proj GEMV over them, `DASLLAMA_VK_FUSE=0` keeping the five; where the driver holds the pre-step's projection (`RDec.ple_gpu`: the file's bf16 rows, or its f32 rows) the token command opens with the whole pre-step - each token command gathers its rows' side rows off their token ids through the table's `emb_cls` stamp, the row GEMV projects the embedded row (`RouterGemvF16`, the f16 word form of `GkRouterGemv` over the image's f16 rows under the 1/sqrt(dim) `YSCALE`; a workgroup a projected element row) and the finish (`PleFinish`, `GkPleFinish`'s stamp) norms the [layers] slices of ple, so the `forward()` gate takes the same offer the prefill's does): an
attention head (the q, k and v GEMVs as ONE region dispatch where the three planes share a format and a slab - q in kv-width pieces, then k, then v, the projection row landing whole, the ungated q buffer being that row's front - else a GEMV a plane; the fused qk-norm and rope storing the mirror row, decode attention
over the mirror, the wo requant and GEMV) or a recurrent head - the fused qkv GEMV and the z
GEMV into one projection row (z at offset `cd`; the two halves under their own hazard classes,
`VHZ_DNP` and `VHZ_DNZ`, so the GEMVs co-run and the step waits on both), the beta and alpha rows (F32 rows as ONE
`RouterGemv` dispatch over the file's floats, the alpha half landing at the smalls' g rows through the
push block's second base: a dispatch and a hazard barrier fewer a layer), the fused deltanet step
(`dn_step_cls`: one workgroup a
head - the conv preamble over the head's channels, the q and k norms and the raw q.k by subgroup
adds, then the delta rule with each of the 256 threads owning one state column's row part, 64
rows at ds 128, held in registers from the k.S / q.S pass through the update so the state
streams once each way with a row's loads coalesced across the columns, the out-norm's sum by a
subgroup add, and the o row) and the out GEMV. Both heads leave the block output
in `xb2`, so the residual add, the FFN and the next layer's norm never know which head ran. The
deltanet qkv and z planes ride their file formats - the loader tags every hybrid's deltanet
planes with the file's format on every load (a grouped file's out plane alone is the q8
transcode: its input columns permute across superblocks), and the Metal drivers read each by its tag; each GEMV dispatches per format and a superblock plane takes the Q8_K x feed. The out plane rides its
file format too: for a q8 plane the step writes the o row as Q8_0 blocks, for a superblock plane
it writes the f32 row and the Q8_K requant - the attention head's wo twin - makes the out GEMV's
feed, billed to the out role so the stamp count stands; the beta and alpha rows are arena planes in their
tags' formats (`dnbeta_fmt` / `dnalpha_fmt`), each through its format's GEMV leaf - a plane of the other
activation class than the qkv plane's requantizes the row into its own feed first - or, the F32-on-disk case,
the file's f32 `[beta ; alpha]` rows of every recurrent layer that the f32 router-form GEMV reads with an
output base into the smalls. The fused add+rms+requant serves every site on every model: each site's
stamp (`RqStamp`, picked by `rd_ensure_fused_sets` once all layers are registered) is Q8_0 or
Q8_K by the consumer's block form (the layer's triple, a bare MoE layer's experts, the next
layer's head, the classifier), storing the normed row too where a consumer reads it as floats (a
recurrent head's beta/alpha GEMV, a MoE router); a MoE layer's residual step stays the combine,
so the layer after it requants on its own.

**Each recurrent layer owns a device state slot per mirror region**
(`RLayer.dn`: a `DnStep` a region over one state and one smalls buffer - the slot's state at
`state_byte_off`, its parity-double-buffered conv ring at `hist_off`, the owner's host addresses), and
the ownership rule of `ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner` holds per slot: before a token the driver binds the selected
region's slot in every recurrent layer to the calling session (`vk_rdec_dn_own` - the owner's path
is one pointer compare; a foreign dirty slot flushes home first, then the session's state and
history come up), the flush, release and invalidate seams walk every slot, and a position-zero reset releases the session's slots. The ring parity is a word per region
(`RDec.dn_parity`), riding the row's `TokMeta` with its slot index (`parity`, `dnslot`): a region's
slots step once per row, so the driver flips its word after each row it submits. A slot is
`nvh x ds x ds` state elements - halves where the load keeps them (`RDec.dn_state_f16`), else floats - and a ring pair of `2 x cd x (dconv - 1)` floats; the step kernel
binds every slot and indexes the row's own from `dnslot` and the head count its geometry pins. Two regions step
with no flush between them, so the N-row command takes a recurrent layer (`ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command`).

**The K/V mirror has one slot per ATTENTION layer.** A recurrent layer keeps no K/V, so the
mirror is sized `n_attn x seq_cap x kv_dim` elements and each attention layer carries its slot index
(`RLayer.mir_idx`); the K/V sync, readback and hydrate seams address by slot and return at
once on a recurrent layer. The attention geometry (head size, q and kv widths) is the first
attention layer's - on qwen35 layer 0 is recurrent.

The mirror holds that layout once per region, a region a session's whole history, and the token
command records once per region (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`).

The attention-side planes the driver uploads beside its norms - the q/k/v projection bias, the
sink logits and the output bias - are `ARCHITECTURE_GPU_VULKAN_ATTN.md#vk-attn-planes`.

**Gated attention and partial rotary ride the fused qk-norm+rope kernel and the decode attention
kernel, not a detour.** On a gated model the q GEMV writes `2 x qd` rows in the loader's per-head
`[q | gate]` layout; the fused kernel reads and writes q head-strided (`qstride = 2 x hs`) and
leaves the gate half in place, and the attention kernel reads q by the same stride and multiplies
each head's output by the sigmoid of its gate half before the store. On a partial-rope model the
rotation half is `rot / 2`, the cos and sin row is built over `rot` (the CPU form's frequencies),
and the normed unrotated tail of a head is stored back in place (q) or into the mirror (k). The
split qk-rms + rope pair carries neither arm, so a gated or partial-rope model takes the fused
kernel whatever the lever says (`DASLLAMA_VK_FUSE=0` pins the split pair only on a plain qk-norm
model); the two arms need qk-norm, and a model with either but without it declines by name.

**The prefill window chain carries the same three arms** (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block`): a recurrent layer's window block runs the qkv and z batch GEMMs, the beta and alpha
rows into the layer's own smalls, the conv, the sequential scan over the layer's own device
state slot (the raw o rows in the tier's workspace), the o requant and the out GEMM into the block
output, so the window command needs no host round trip per layer. The state slots are the
decode's (`RLayer.dn`): a position-zero prefill zeroes them at window 0 with transfer fills inside the window
command (the forward-only state starts fresh - the engine's `dn_reset` on the host, the fills on the device),
a continuation steps them on from the state the session's slots hold, and after the last window the chain hands each
layer's slot to the session (`vk_rdec_prefill_dn_own`: valid, dirty, owned, the history in the ring image the parity word names), so the first
decode's owner bind finds the state in place and a host read syncs it down through `dn_flush_layer`;
no state crosses the bus at the seam. The session's deltanet position is the prompt's end after the prefill.

**A session whose rows the mirror lacks takes the mirror from the host cache.** A session that
prefilled on the CPU rails (a pinned-off resident prefill, a CPU-only session) or that another
session's prefill superseded is hydrated on the host; the decode override uploads the attention
layers' rows `[0, pos)` into its region (`rdec_take_mirror`), mints a generation and serves. The
batch decode does the same sync for a row whose region does not already hold `[0, pos)`, and
steps a row in place where it does. The gap decline remains for a session that owns its
region and asks past its rows.

**The token command's profile bills its intervals by the recorder's stamp names.** Under
`DASLLAMA_GPU_PROF=1` the recorder stamps a bottom-of-pipe timestamp after each named group of
dispatches (`rd_ts`), and the sampler sums every interval under the name the recorder gave it: a
name's prefix picks its table - `a:` an attention head's, `d:` a recurrent head's, `m:` the MoE
tail's, `p:` the prologue's, `t:` the tail's - a name two stamps share sums both (the attention
head's two `a:kv`), and a bare name is the anchor no interval bills to. What one stamp costs the
command, and why a Linux driver's per-role figures are standalone, is `ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain`'s.
