# dasLLAMA Architecture - the NextN head on the hyper-connection chain

Companion to `ARCHITECTURE_GPU_VULKAN_HC.md`; a section is cited by its anchor. This document carries the
NextN draft head riding the hyper-connection chain as one more routed layer, and the speculative verify's
rows through the split command's segments.

### The NextN head on the chain {#hc-draft-head}

**The draft head rides the chain as one more routed layer: its block's two mixer seams sit past the
trunk's in the site list, its routed experts run where the trunk's do, and it owns a slot set of
the hot expert pool.** The loader lays the head's seams at sites `2 x n_layers` and `2 x n_layers + 1`;
the trunk's head mixer follows them (`RDec.hc_final_site`), then the head's own head mixer
(`mtp_hc_head_*`, `hc_mtp_site`) and the carry's per-stream norm gammas (`Model.mtp_hnorm_off`, `hc_hnorm_row`).
The resident side admits a routed head on either chain (`resident_head_routed`; on the plain chain its experts ride the device,
`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head`), here with its experts where the chain's form puts the trunk's, counts
it in every routed walk (`resident_routed_layers`: the plan, the router plane's last slot, the biases, the
pool's `HotLayer`s), and reads its dense triple off the shared expert's planes (`resident_head_fmts`,
`resident_head_ffn_plane`). The carry is the trunk's WIDE residual before the head mixer (`hc x dim`
floats a row, `Session.mtp_h` at `mtp_h_dim`): every hc command copies it aside (`hccarry_out_dev`)
before the head mixer runs, and the landing reads that plane (`rd_carry_src`, `rd_carry_width`) as the
plain driver reads the post-norm row. The draft (`rd_record_hc_draft`) is two segments: the first opens on
the embed row and the wide carry (`head_cat_host`), norms the embed row under `mtp_enorm`, grouped-norms
the carry's streams under the hnorm gammas (`s_hc_norm_carry`), lays the pairs `[enorm ; hnorm_c]` out as
hc cat rows, runs eh_proj with the rows as columns into the head's own wide residual (`head_s_eh_hc`; the
N-column leaf ensured for hc columns), then the head's block as a trunk layer's - mixer, attention, scatter,
mixer, the shared expert, the router - and lands the FFN-mixed row and the router logits; the host sums
the head's picks (`rdec_host_experts_step` at layer `n_layers`, the pool's slots where they hit); the
second segment takes the sum, scatters it, copies the head's wide residual aside as the carry, runs the
head's head mixer, the classifier, its epilogue and the pick (the plain draft's tail,
`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head`). The seat passes the host step as `RdecDraftFn`'s
`experts`. The window chain warms the head's slab over the prompt in the hc form (`pf_hc_head_warm`
after the window's head mixer and tail): head row j pairs the window's embed row j + 1 - carry with the
trunk's wide residual at the row before it (the previous window's last row for row 0, kept in
`head_pf_hsrc_w`), norms the pair per stream, lays the hc pairs out stream-major as cat rows, runs eh_proj
with the rows as columns (`head_pf_wsm`), lays the head's wide rows row-major over the window's wide panel
(dead past the head mixer), runs the head's attention mixer over the head rows, an indexer head's key rows
(`pf_qsa_key_rows`) and its k and v projections,
q/k norm and rope store (`pf_head_kv_store`, the store the plain warm shares). The parity cell is
`tests/test_gpu_resident_hc.das`'s draft cell: the device draft against the CPU `forward_mtp` on the
same token, wide carry and row, the head's select pinned by the pick tape.

In the whole form (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`) the head's routed experts ride the
device like the trunk's, and the draft is one command with its routed block inside it
(`rd_encode_hc_routed`); the two segments and the host step between them are the host form's.

### The verify's rows on the chain {#hc-verify-rows}

**The speculative verify is the split command over `n` rows: the seams' rows forms, every row's routed
sum on the host between the segments, the deltanet steps a row at a time with the roll copies between,
the n-gram side input in its panel form committed to the ring after the rows, and the head warmed over the
rows in the last segment.** Handed no head rope rows - a block drafter's round
(`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-block-caps`) - the same segments step the trunk's rows with no head warm, and
a headless trunk's rail makes its rollback copies at the first ask (`rd_ensure_hc_v_rail`). `rd_record_hc_segments_n` records the segments at the driver's verify row
count (`RDec.v_seg`, `nseg` command buffers a region and row count, recorded at a count's first use): the wide rows open as hc copies of every
embedded row, the mixers take `nrows` (`HcNorm` over `hc x nrows` workgroups, the inject `RouterGemv` and
the q8 down and up GEMVs with the rows as columns, `HcMix` and `HcCombine` over the rows), the attention
and deltanet blocks take the N-row command's rows forms (`seq`: the fused step a row with
`rd_encode_roll_copy` between, so a reject rolls back on the device as the plain hybrid's does), the
router lands every row's logits, and the host's rows step (`rdec_host_experts_rows`) selects and sums
each row. The pool serves the rows through the decode form's hit chain (`rdec_hot_rows_step`,
`vk_rdec_hot_submit_rows`): one chain over `nrows x k` regions, each row's hits first and its misses
padded with slot 0 at weight 0 (the combine skips a zero weight), each region reading its row's
quantized feed (`RdHotLayer.xnb1`), and the next segment's combine runs a row a workgroup over row r's
window of k slot rows (`r0 = 1`, `r1 = nrows x k + 1`) onto its accumulator row; `s.moe_exp_gpu` marks the
pooled experts and `s.moe_w_cpu` zeroes their weights, so `moe_routed_rows_sum` sums the misses alone.
The side input's rows form takes the panel (`PleGate` and `PleConv` at `rows > 0` with `pos0 =
PLE_POS_TOK`, the window's first position read off the token record so the recorded command serves every
position) and `PleCommit` lands the rows' normed gated rows in the ring's slots after the conv read them,
the ring copied whole into `RDec.ring_roll_dev` just before, so a reject can put it back
(`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback`); the CUDA home's verify writes no ring slot, and its
round's commit lands the kept rows alone (`crd_ring_commit`, `ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries`). After the rows'
classifier the head warms over them (`rd_encode_hc_verify_warm`): row i pairs its embed row (`hemb_dev`)
with the carry of the row before it - the parked carry for row 0, the rows' wide residual for the rest
(`hcsrc_dev`) - normed per stream, the pairs as hc cat rows a head row, eh_proj with `hc x nrows` columns
into the head's wide residual over the rows' wide panel (`hcres_dev`, dead past the head mixer once the
rows' carry is copied aside), the head's attention mixer and its attention at the head's slot storing the
rows' K/V. The seat (`vulkan_resident_verify_go`)
widens its rows to the carry's width, gathers the rows' side rows through the arch's pre-step (which
advances the n-gram window; `mtp_ple_window_snapshot` - the CPU round's own - and the rollback's re-advance
over the accepted rows put it back on a reject) and hands the rows step as `RdecVerifyFn`'s `experts`. The
rail (`rd_ensure_hc_v_rail`) serves every row count from two up to the rows the driver was prepared for -
each count recorded once per region on its first use, as the plain chain's - declines where the model has
an n-gram ring and no rollback copy of it, and builds the N-row command's stamps first (its GEMV leaves, the
rows requant, the per-row top-k) and the hc leaves past them.

**The plain chain's verify takes the same segments.** A plain MoE with host layers records its verify as the
one-row recorder's rows form over the segments (`rd_record_verify` from a segment base: `rd_encode_token` under the verify
flag with the segment base, the host cut at the rows' count, the resumed segment's combine over the host's rows
at one slot a row under the identity map, the deltanet steps a row at a time with the roll copies between),
once per (region, row count) in the verify segments both chains share (`RDec.v_seg`, `rd_v_seg_first`), so a
round of any depth the driver prepared for records its own; its rail (`rd_ensure_v_rail`) builds the N-row
rail's leaves alone and never asks the N-row command. The verify entry runs the
segments with the host rows step between them and lands the last as the N-row verify does
(`vk_rdec_verify`). The parity cell is `tests/test_gpu_resident_format_census.das`'s verify-rows cell on the
35B: one round's two rows and carry rows against the split command's one-row steps, and four rounds'
committed stream against the same tokens stepped, within the routed bar - and that cell compares two
sessions' rounds only while their drafts agree, since a routed near-tie flips on the device's bucket order
and the host sums' rounding run to run. On a box that holds one arm at a time the token step's parity runs
through files (`harness/parity_dump.das`: the device arm's rows and routing tape dumped, the CPU arm run on
them in its own process, the two files compared).
The parity cell is `tests/test_gpu_resident_hc.das`'s verify
cell: one round on the device against the split command's own one-row steps on the same picks
(`moe_pick_tape_lane`, a lane replay of a rows-form tape) at the split bar, and against the CPU's one-row
steps at the wide bar - the CPU compare is the parity evidence, the device-vs-device compare a rounding
control. Measured on the zen2, the round pays at depth 1 alone on this form - 1.07-1.11x
(21.6 off to 22.0-24.0 on, tok/s) with the Q8_0 head under the expert cache, every deeper row's host sums costing more than its acceptance
returns. A server slot arms it like any other whole-model slot (`mtp_auto_arms`), and with no depth set the round
drafts the discrete home's NextN depth, three (`MTP_DEPTH_NEXTN_DISCRETE`, `ARCHITECTURE_GPU_MTP.md#mtp-depth-knob`).

### The streams' joint verify: several streams' rows in one command {#hc-verify-groups}

**A tick's streams verify together in one recorded command of the chain, a stream's rows contiguous and the streams one
group after another** (`vk_rdec_verify_groups`, the resident rail's `vulkan_resident_verify_groups`). Every row carries
its own token block - its stream's region, its own position - so the weights stream once for every row of every stream,
as a batched step's do, and the parts that read a stream in order follow the row's own stream. A recurrent layer steps
the rows a dispatch a row, each row's slot its region's, and copies the slot after every row but a stream's last into
that stream's rollback rows, packed (`rd_row_roll`). The n-gram side's taps read a position an earlier row of the same
stream holds off the panel and every other tap off the stream's ring (`PleConv.tap`), each stream's ring saved before the
rows commit. The indexer scores a row against its own region's keys (`GkQsaArgs.treg`). The head warm seeds a stream's
first head row off that stream's own pre-draft carry and the rows after it off the trunk rows before them. A stream's
reject puts its own region back - its recurrent slots off its rollback rows, its ring, its committed rows again
(`PleCommitArgs.row0`) - and leaves the other streams' rows standing (`vk_rdec_rollback`, the record a region,
`RDec.roll_grp_rows`). The command records once a layout - the regions and the rows a stream - and sixteen layouts stay
recorded, the least recently used one recorded over (`rd_vj_cmd`). The rollback plane grows to the rows a joint verify
can copy, once (`rd_roll_room`): 116 MB a row on the Coder. The seat serves a chain whose head and routed experts sit on
the device; a routed layer on the host cuts the chain, and each stream then verifies its own rows.

**A block drafter's streams verify in the same command in its plain form**: the rows carry no head row (the call brings no
head rope rows), so the command is the trunk's rows alone, and each stream's captured layer rows land for the drafter's
context as its own verify lands them (`rdec_block_caps_land`). The plain form and the head's form record apart - a
switch between them records the layouts again.
