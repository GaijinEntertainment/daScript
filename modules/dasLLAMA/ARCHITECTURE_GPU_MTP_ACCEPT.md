# dasLLAMA Architecture - the sampled stream's acceptance

Companion to `ARCHITECTURE_GPU_MTP.md`; a section is cited by its anchor. This document carries
what a sampled stream's speculative round does with its drafts on both GPU homes: the three
acceptance modes, the seams the sampler installs for them, the drafter distribution a
rejection-sampling round records, the DFlash2 block drafter's and the NextN head's drafts under each mode, the block drafter's rounds over a tick's streams (`#dflash-tick-rounds`), and the chain cut. The round itself and the greedy walk every
stream shares are `ARCHITECTURE_GPU_MTP.md#mtp-round-one-join`; the sampler's own cuts and draws
are the sampling file's charter in `ARCHITECTURE_ENGINE.md`.

### The three acceptances of a sampled walk {#mtp-accept-modes}

**A greedy stream's walk is the argmax match; a sampled stream's walk is one of three
acceptances, a process-wide setting (`set_mtp_accept`, the `--mtp-accept` flag), rejection
sampling by default - the lossless walk that uses the head's whole distribution, where exact
stays the seeded decode's twin the parity cells compare against.** Each walks the verify's k+1
rows in order, judges draft i against row i, stops at
the first row that does not accept its draft, and parks that row's draw as the stream's next
token (`s.mtp_pre_tok`), so a round draws once and the sampler the caller runs afterwards returns
the parked token instead of drawing again. One walk (`mtp_walk_judged`) serves the three
acceptances: it judges every row through the one judge seam the sampling file installs at its
`[init]` (`register_mtp_judge`, the acceptance passed per row; the drafter's draw is the other
seam, `register_mtp_draft_draw`), so the engine file never reads `SamplingParams` past the argmax
test; a sampled stream reaching a walk with no seam installed panics, since the program forgot to
require the sampling module.

- **exact** draws each row through the session's sampler and accepts the draft where the draw
  equals it. The committed stream is a seeded sampled decode's twin token for token, and the
  acceptance rate is the chance a draw lands on the head's greedy pick: on the 35B at
  temperature 0.7 under a 0.9 nucleus, about half.
- **typical** accepts the draft where the sampler's cuts (penalties, top-k, the nucleus, min-p,
  at the temperature) admit it on its row, whatever the draw, and draws the first cut draft's row
  over its survivors, never landing on the cut draft. Every committed token is one the sampler
  would have admitted, but the stream leans toward the head's picks; a sampler with no cut admits
  every draft, so a typical stream carries a nucleus or a top-k.
- **rejection** is speculative rejection sampling. The head draws its draft through the
  sampler's chain over its own row and records that chain's distribution as q; the verify row's
  post-cut p accepts the draft with probability min(1, p[d] / q[d]), and a rejected row draws from
  the residual max(0, p - q) renormalized, which never lands on the rejected draft. The committed
  stream is distributed as the sampler's, with the head's whole distribution used instead of its
  argmax; the drafts themselves are sampled, so at depth 1 the round does not delegate to the
  greedy eval.

**The drafter distribution is recorded per draft row, capped.** `s.mtp_q` holds draft row i's q
at `i * MTP_Q_CAP`, `s.mtp_qn[i]` entries, id ascending, renormalized to sum to one. The
candidate-list path records its survivors whole; the vocab-wide path records its `MTP_Q_CAP`
largest survivors with the tail's mass renormalized into them, so a flat row's tail is folded into
its head rather than carried. A greedy or constrained sampler records its argmax as a point mass,
which the rejection judge accepts wherever the row gives it any mass. The residual draw walks
the row's survivors with q subtracted, and where the residual is empty - the row holds q whole -
it falls back to the row's own draw. A round whose drafts recorded no q at all - the assistant
drafter's, picked on the device by argmax - walks typical under the rejection knob
(`mtp_walk_by_accept`): the greedy draft is what typical acceptance judges, and there is no q row to
read.

**The chain cut stops drafting at the first draft the head holds under a probability floor**
(`set_mtp_chain_min_p`, the `--mtp-min-p` flag). The head's own softmax over its row gives a
greedy draft's probability (off the landed selection where the draft command landed one); a
sampled draft's is its q - the draw consumed the head's row, and the sampler's chain over it is
the distribution the draft came from. A draft under the floor still enters the verify (the row past it is the
round's draw), but no draft is chained behind it, so a round spends its verify rows where the head
is confident. The floor is read on every acceptance; on the exact walk at depth 3 on the 35B it
buys a few percent where the uncut depth-3 round loses to depth 2 (`PERF_LEDGER.md`, the MTP
section). Where neither a caller nor `DASLLAMA_MTP_CHAIN_MIN_P` set a floor, a greedy round over a
hyper-connection trunk of routed experts runs `MTP_HC_CHAIN_MIN_P` (`mtp_round_chain_min_p`), as
the block drafter's cut does there: each of its verify rows reads its own experts, so a row behind a
doubted draft costs a quarter of a plain token's step and is rarely kept (`PERF_LEDGER.md`, the entry on the
NextN chain cut on the Flash-Next Coder). A round whose drafts are sampled (`mtp_drafts_sampled`: rejection with a draft draw) and every other trunk draft the whole depth.

### The block drafter's drafts under the three acceptances {#dflash-sampled-drafts}

**The DFlash2 round judges its block's drafts with the same walk, and only rejection sampling changes what the drafter
does.** The verify's rows are the trunk's, so row i's p is the sampler's post-cut distribution (temperature, top-k, the
nucleus, min-p, penalties) whatever drafted; the drafter decides only which d each row is judged against and what q the
judge reads.

- **greedy** (a bare argmax sampler): the draft is accepted while it equals the row's argmax - the walk the device
  selector and the device accept serve.
- **exact** (`set_mtp_accept(MtpAccept.exact)`): the drafter walks greedy and records no q; each row is drawn through
  the sampler with the session's rng and the draft accepted while the draw equals it, the first miss's draw committed.
  The draws are one a committed token in stream order, the drafter draws none, so a seeded speculative stream is the seeded
  plain sampled stream (`generate_mtp_sampled` against `generate_`) token for token wherever the verify's rows and the plain
  steps' rows give the draw the same distribution. Acceptance is p(d) for the greedy d.
- **rejection** (the default): draft d is accepted with probability min(1, p(d) / q(d)); a miss draws from the normalized
  max(0, p - q) over the row's survivors, which never lands on d. The drafter's temperature (`set_dflash_draft_temp`)
  defaults to the stream's own sampler temperature; pinned at 0 the drafts stay greedy and the land records each as a
  point mass q = 1 at d, so a row accepts with probability p(d) - the exact walk's rate - and the residual is p with d
  removed. Above 0 the drafter samples: position r's q is the softmax at that temperature over its top-k candidates'
  selector scores
  (`dflash_scores`: logit + sum_i A[pred][i] H[r][i] B[cand][i]), the draft is one draw of the session's rng from it
  (`dflash_soft_pick`, the host's; `MetalDflashWalkSoft`, the device's), and the pick is the next position's predecessor as on
  the greedy walk (`dflash_walk_sampled`).
  q is nonzero on the top-k candidates alone, so the residual is p with those masses reduced and renormalized. A row
  accepts with probability sum_x min(p(x), q(x)), which beats the point mass's p(d) where q spreads its mass over the
  candidates p holds and loses where q leans on tokens p does not; the drafter's temperature is the lever. The stream is
  distributed as the sampler's under every temperature, but its draws are not the plain stream's, so a seeded rejection
  stream is not token-equal to the plain one.

**The device selector draws the sampled drafts; the judge stays the host's.** A sampled round asks no device accept
(`mtp_seat_accept_asked`), so its verify rows land - their logits, or the selection landing - and the judge reads them on
the host; its pass holds for the verify as the greedy one does (`ARCHITECTURE_GPU_MTP_ROUND.md#verify-ahead`). A
round drafting above temperature 0 ends its pass in the sampled walk stamp (`MetalDflashWalkSoft`, under
`DASLLAMA_METAL_DFLASH_SOFT_PICK`): the session's LCG state rides in a word buffer, each drawn position steps it once as
`random_float` does, and the round lands the picks, every position's candidates and q, and the stepped state, so the host
records q exactly as its own walk does and the judge's draws follow on the same stream. The scores are the greedy walk's
bit for bit and the draw is the host's integer arithmetic, so the device and host drafts are the same ids from the same
state; q parts from the host's by the transcendental's ulp alone. The knob off takes the pass with no selector on the device
(`DflashDeviceSeams.draft_pass`, its rows' logits landed), the top-k and the walk on the host - the reference the device draw
is held to. A round at 0 keeps the greedy selector, whose picks land before the walk and are recorded as point masses then.

### The block drafter's confidence cut {#dflash-confidence-cut}

**A greedy block round keeps its drafts while the running product of their confidences stays at or above
the cut, and its verify runs one row a kept draft** (`set_dflash_confidence`, `DASLLAMA_DFLASH_CONFIDENCE`,
`dflash_conf_keep`). A draft's confidence is its pick's share of the softmax over its position's scored
candidates (`dflash_pick_conf`), so a draft the drafter itself doubts costs no verify row. A cut at 0 or
under keeps every draft, and a round that draws its drafts (a draft temperature above 0) is not cut.
A round over a trunk of routed experts asks five drafts where no cut is set (`DFLASH_ROUTED_DRAFTS`: each
verify row pays its own experts); under a cut a caller or the environment set, or the trunk's own on a discrete
home, it asks the whole block, and the cut ends it (`dflash_default_drafts`).

Where neither a caller nor the environment set a cut, a greedy round over routed experts runs
`DFLASH_ROUTED_CUT` (`dflash_trunk_cut`) - a hyper-connection trunk's on any home, as the NextN chain cut does
there (`#mtp-accept-modes`), and any routed trunk's on a discrete home: each of its verify rows pays its own experts. It does so only where the selector's
confidences reach the host - the host's own selector, or a device selector that lands them
(`DflashDeviceSeams.select_conf`); every other trunk keeps every draft.

### The cut applied on the device {#dflash-device-depth}

**On Metal a held greedy round applies the cut on the device, so a cut round holds its pass like any other**
(`DflashDeviceSeams.select_depth`, `MetalDflashWalkConf`, `MetalDflashDepth`, `df_encode_select_held`). The walk's
`CONF` stamp - the chase of a split walk, `MetalDflashChase` - lands each pick's confidence past the picks, and a pass of one thread writes the round's live rows -
the anchor and the leading drafts whose confidences' running product stays at or above the cut, the first draft
always - into one word. The verify is encoded ahead at the block's whole rows and reads that word on the device:
the routed block's tile list takes the live rows' picks alone (`#moe-row-tiles` of
`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md`), the fused gate and up's live stamp skips the rows past them, and the device
accept stops at them. Every other kernel runs the block's rows, the rows past the live ones holding values no pass
reads. The host learns the depth after the join and marks the drafts past it unverified; they leave the round's drafted
count (`dflash_unverified`), so a session's drafted and accepted counts read the same on a home that cuts on the host and
on one that cuts on the device.

A row past the first therefore costs its experts alone, and that sets two defaults where the seat serves: a routed
trunk drafts its whole block (`dflash_default_drafts`, in place of `DFLASH_ROUTED_DRAFTS`), and its round runs
`DFLASH_DEPTH_CUT` where no cut is set. On the Apple M5 Max the model bench's DFlash2 rows over the 35B read level
between a cut of 0.12 and 0.25 and lower at 0.5, which drops drafts that land.

**A default round's rows fill one tile of the verify.** The Metal verify's dense products run their rows a tile of
eight at a time (`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`), so a ninth row runs every product a second
tile over the same weights. The home states its tile (`DflashDeviceSeams.verify_tile`) and a round with no depth set
drafts the tile less the anchor at most, seven: on the 27B a round of eight drafts took 56 ms and one of seven 46, the
eighth draft landing three more tokens of 223.

### The NextN head's drafts under the three acceptances {#nextn-draft-temp}

**The NextN head drafts as the block drafter does under greedy and exact; under rejection its temperature is its own
knob, defaulting to the stream's.** Under greedy and exact the head's chain is its argmax and records no q - exact
draws each verify row and accepts while the draw equals the draft. Under rejection every draft goes through the
drafter's draw seam (`mtp_draft_sample`), which records q, so the walk never meets a sampled stream's draft without
one. `set_mtp_draft_temp` picks q: 0 drafts the head's penalized argmax as a point mass, the exact walk's acceptance
p(d) with the residual draw; above 0 the stream's chain (penalties, top-k, the nucleus, min-p) at that temperature
over the head's row; below 0, the default, at the stream's own temperature - the rejection round of
`#mtp-accept-modes`. The block drafter's default is the point mass instead (`set_dflash_draft_temp`). A constrained
stream's draft records a point mass whatever the knob; the scheduler keeps a constrained stream out of the round.

### The block drafter's captures off a hyper-connection trunk {#dflash-hc-capture}

**A hyper-connection trunk hands the block drafter the plain mean of its streams, because that is the layer output its
draft was trained on.** The drafter's context is the concatenation of its target layers' output rows through `fc`; a
trunk with one residual stream captures the row as it stands after the layer's FFN add (`s.x`, the window's `s.x_b`, the
device step's `bx`). Under hyper-connections a layer's output is its wide residual - `hc_count` streams of `dim` after the
FFN's scatter (`hc_res`, `hc_res_b`, the device's `bhc`), before the next layer's side input and mixer - and the row the
drafter reads is the arithmetic mean over the streams, the sum scaled once by 1 / hc_count: on the CPU `stream_mean_row`,
on the device the shared `GkHcStreamMean` at the decode step's and the window's layer-end seams - Metal's stamp into the capture image's slot, Vulkan's into the attention output plane, copied to the capture block (`rd_hc_cap`, `pf_hc_cap`).
The gated means the mixers form (`GkHcMix`, the head mixer) are not it: they weight each stream by its sigmoid gate, and
the Flash-Next draft (`Qwen3.8-Flash-Next-DFlash2`) was distilled against the unweighted mean. The drafter's width stays
the trunk's `dim`, so the same `fc`, ring and selector serve; the carry the NextN head reads stays the wide row
(`mtp_h_dim`).

### The streams a tick's rounds carry {#mtp-tick-streams}

**A tick runs its speculative rounds only while they carry its streams together; past that it is one plain batched
step.** Rounds that run a stream at a time - the NextN head's, and a block drafter's on a home with no joint round - hold
a tick's total at one stream's rate, where the batched step's weights stream once for every stream: on the Vulkan home
two streams of rounds summed under two rows of the batched step, and sixteen at little more than half of it
(`PERF_LEDGER.md`). A home answers how many streams its rounds carry (`register_mtp_tick_streams`): the resident rail
passes on its installed tier's word, asked at the tick (`install_rdec_tick_streams`) - on a hyper-connection chain the
Vulkan tier's two where it serves the chain whole on several regions and one where it does not; no word off that chain
and on the CUDA home, whose rows are not measured - the scheduler counts the tick's free streams - decoding, with no constraint and no forced
close pending - and asks `mtp_tick_rounds`: the assistant drafter's rounds and a block drafter's joint round take any
width, a home with no word rounds every stream. A stream that stepped plain comes back to its rounds cold - its carried hidden row is another
position's - so its next round is one plain step that carries the row again.

**Where a home verifies a tick's streams together, the rounds of the tick are one joint round** (`mtp_joint_rounds`, the
home's `register_mtp_verify_groups_override` seat). Every stream that asks for a pick and is warm drafts in turn - the
NextN head's chain under the chain cut, or the block drafter's block where its context reaches the stream's position;
one verify carries those streams' rows (`ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-groups`); each stream then walks its
own rows, rolls its own reject back and commits, a block drafter's context taking the rows that stand. A stream's share of
the verify's rows bounds its drafts (`MTP_JOINT_ROWS` over the tick's streams). A stream the joint round does not take -
cold, sampled, penalized - runs its own round after them, and where the seat passes the tick each stream verifies its own
rows. The scheduler asks for a joint tick only where every free stream asks for a pick, since rounds in turn read under
the plain batched step. On the Coder on a Radeon 8060S (rizen) two streams of NextN rounds read 52.6 tok/s summed against the batched step's 50.1,
and 57.8 under the draft cut (`#vk-draft-rows`); two streams of the block drafter's read 56.6 under the cut. Four streams
read under the batched step's 69.9 with either drafter - 61.6 the head's at its whole depth, 63.5 the block drafter's -
so the tier joins two: a verify row costs what a row of the batched step costs, a draft lands about four times in five,
and the step's rows get no cheaper past eight (`PERF_LEDGER.md`, the NextN and the block drafter's joint round entries).

### A draft scores the classifier's lowest rows {#vk-draft-rows}

**On the Vulkan home a speculative draft scores a prefix of the classifier, because the draft's classifier read is a
whole pass over the largest plane of the model and the verify scores every row anyway.** The NextN head's draft and the
block drafter's selected pass run the classifier GEMV, the pick and the device's selection over the lowest token ids
alone (`vk_draft_rows`); the verify's rows read the whole vocabulary, so a token past the cut is never drafted and the
verify's own pick stands at its position - a round's output is the uncut round's wherever both accept, and a draft the
cut withheld costs the round the rows after it. A tokenizer sorts its merges by rank, so the ids past the cut are the
rare tail and the special tokens. A draft that lands its logits row on the host reads the rows past the cut as never
proposed (`RD_UNDRAFTED`), and the block drafter's pass that lands whole rows for the host's walk keeps the vocabulary.

The cut is the device's own where the knob does not name one (`DASLLAMA_VK_DRAFT_ROWS`, `vk_draft_rows_by_vendor`):
98,304 rows on an AMD device, the whole vocabulary elsewhere - an integrated AMD device reads the classifier at its
memory's pace, and on the Coder (248,320 rows) on a Radeon 8060S (rizen) the cut takes one stream's 512-token row from 47.0 to 48.9 tok/s under
the head's rounds (42.5 to 44.7 behind 4,096 tokens) and from 53.2 to 57.5 under the block drafter's (`PERF_LEDGER.md`, the block drafter's joint round and draft row cut entry).

The Metal home cuts the NextN head's draft the same way (`metal_draft_rows`, `DASLLAMA_METAL_DRAFT_ROWS`, `StepRes.cls_rows`):
the draft's classifier GEMV, the chained draft's pick and a draft step's selection read the rows under the cut, and a draft
that lands its logits on the host reads the rows past it as never proposed. Its own cut is the AMD device's 98,304 rows.

### The block drafter's rounds of a tick {#dflash-tick-rounds}

**A tick's streams draft in one joint pass and verify in one joint step, each stream then walking its own accept.** The
scheduler hands every decoding stream to the round (`df_rounds_run`): the streams whose drafter context reaches their
position are gathered, their blocks run the drafter's layers together as row tiles of one weight pass - four blocks a
pass at most - and one classifier and selector tail picks every stream's drafts (`dflash_draft_joint`). The verify is one
step over every stream's [token, drafts] rows: on a trunk with no recurrent layers the batch rail's same-slab groups
(`verify_batch_groups`), on a hybrid the verify seat with each stream a group of its own shadow, tape and replay
(`metal_mtp_verify_groups`), so a rejected stream rolls back alone. A tick whose streams ask for different depths
drafts and verifies every stream at the shortest ask, keeping the pass and the step joint.

The round's rows are a budget, not the block: a row tile of eight for every two streams, about four rows a stream,
because a draft past that lands too seldom for the tile it opens. A drafter with no selector stage (a DFlash file:
its drafts are the trunk classifier's pick a row) asks for three drafts, a round over routed experts for five - each
verify row there pays its own experts - and a pinned depth takes the pass whole. Past the streams a round pays for,
the tick is one plain batched step (`eval_batch_`): two streams on a trunk with no recurrent layers and on a hybrid of
routed experts on one residual stream, four on a dense or hyper-connection hybrid (the M5 Max's counts). Off the
matrix-unit form (`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`; an M1 Max) a verify row costs near a plain
step, so a round there drafts three for one stream and stands down past it (`PERF_LEDGER.md`, the block drafter's entry);
the verify seat's own round holds the same three through its rows cap (`metal_verify_rows_for`, `METAL_ROWS_DRAFTS`).

A caller's own stream takes the same round a drawn id at a time (`generate_drafted_`): the ids that end the stream
are stops the round's walk ends at, and a stop the round accepted is evaled already - its row stands in the session and
the turn's close skips it, as the scheduler's does (`Stream.stop_row_tok`).
