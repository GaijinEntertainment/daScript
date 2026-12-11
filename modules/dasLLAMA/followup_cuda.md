# CUDA follow-up - the CUDA home's open items

> Sibling of `followup_vulkan.md` and `followup_metal.md`: what the CUDA home's hybrid and resident serving of the
> routed families leaves open. Each item names the code, what is missing or unmeasured, and what done looks like.
> Measured rows go to `PERF_LEDGER.md`; an item here is work, not a reading.

1. **Most of the CUDA home's new kernel stamps have no kernel cell.** `tests/test_cuda_kernels.das` holds cells for
   the fused gate-up GEMVs (`test_cud_kq_gemv_gu`), the cross-block down GEMVs (`test_cud_kq_gemv_xb`), the int8 MMQ
   expert leaves (`test_cud_mmq_moe`) and the FP8 n-gram gather (`test_cud_ngram_gather`). No cell runs: the twelve
   region-skipping GEMV stamps (`cud_gemv_rskip_enc`), `q8_mmq_y16`, `q8_gemv_row`, `q8_gemv_gu_n1w`,
   `router_gemv_v4`, the indexer's stamps on this home (`qsa_proj`, `qsa_store`, `qsa_pool`, `qsa_query`,
   `qsa_query_f16`, `qsa_score`, `qsa_score_wide`, `qsa_score_dots`, `qsa_select`, `qsa_list`, `qsa_list_tok`), the
   indexer's attention stamps (`da_attn*_qsa`, `fa_mma_h256*_qsa`, `fa_gather_h256*`), the chunked scan's
   `dn_chunk_intra` and `dn_scan_chunk_pre`, `dn_step_sig_hold`, the mixer's `hc_norm_inj`, `hc_scat_norm_q`,
   `hc_mix_f16`, `hc_mix_g16` and `hc_lo_rq_k`, `combine_wide`, `topk_ring`, `moe_gather_fp4`, `ngram_gather_nl4`,
   and the token graph's `mark_word`, `wait_word`, `wait_words`, `words_mark`, `xf_claim` and `xf_combine`. Done = a
   kernel-unit cell a stamp, each against a CPU oracle with its control, in the `gpu-kernels` suite on a CUDA box.
2. **The new kernel cells fall short of the cell rules.** In `test_cud_kq_gemv_gu` the fused rows are held to the
   split path and to no CPU oracle at those shapes; the bit-for-bit compares of `test_cud_kq_gemv_gu`,
   `test_cud_kq_gemv_xb`, `test_cud_ngram_gather` and `test_vkd_kq_gemv_xb` log their distance only on a failure and
   ship no control; three controls count a NaN as a miss; `xb_case` sizes its outputs to the live rows with no
   sentinel past them. `_deltanet_cells.das`'s `session_buffers_reuse_cell` claims its prompt and step counts in a
   comment and asserts neither, logs no argmax piece, and has no control; the cells whose bar `home_routed_fuses`
   picks do not name the knobs that pick it. Done = each cell meets `tests/REVIEW_KERNEL_CELLS.md` and
   `tests/REVIEW.md`, proven by a run on a CUDA and a Vulkan box.
3. **No test loads a file in one of the int8 MMQ expert formats on this home.** The leaves for IQ4_XS, IQ4_NL,
   iq3s4, IQ3_XXS, IQ2_S and Q2_0 and the FP4 feed are held by kernel cells alone. Done = a stocked cell a format
   that loads such a file on the CUDA home and reads the home's launch counter for the leaf.
4. **The new served paths have no parity run on record.** The hyper-connection chain and the hybrid cache-ring
   serving on this home are held by served benches and by the model-free suite. Done = the CUDA and the Vulkan home
   against the CPU on a Q8_0 file, a K-quant file and one more format, with the kernel census naming the new Vulkan
   gate-up and cross-block stamps.
5. **A speculating hybrid slot is slower than a plain one.** On a routed model whose experts the host sums, a NextN
   round loses to plain decode on a 16 GB card; the cause is not found. Done = the round's cost split by stage off
   the decode clock, and the default (`serve_mtp`) set from it a family.
6. **Several streams do not scale on a hybrid slot.** The combined rate of two or four streams sits at or under
   one stream's, and a prompt at that width runs at about half one stream's rate; the cause is not found. Done = an
   N-row step's time split between the device and the host's sums, and the rows measured again after the fix.
7. **A prompt of one window is about half as fast as a longer one on a hybrid slot.** The cause is not found. Done =
   the first window's time split between the experts' landings and the chain, and the slower part fixed.
8. **Window planes sit outside the plan's count.** Where the cache ring cannot lend a prompt's window all of its
   planes (`ResidentPlan.window_ring_over`), the rest take device room the plan did not count, with the ring's
   warning; planes that fit no single span of the ring do the same where the ring lends the whole window; and a
   ring-form model with no decode pool takes its window out of the scratch while the ring is told the window does
   not ride. Done = the plan counts every window plane, and the window's width is picked where the count fits.
9. **A window between the narrow and the wide width is slower than both.** A 3,584-row window runs longer than a
   4,096-row one on a hybrid slot. The cause is not found. Done = the cause found, and the pick free
   to take any multiple of the chain's 128 rows.
10. **The routed gate-up fusion skips formats the split path serves.** `cud_gemv_gu_fmt` and the Vulkan
    `GEMV_SHELL_SKIP` list name the formats the fused step leaves to the split one. Done = a fused stamp a format the
    split path serves, or the format named with the reading that keeps it split.
11. **The sweep's row threshold stands between two readings.** A window sweeps a streamed layer whole from 1,536
    rows (`resident_sweep_want`); the readings behind it are at 1,024 and 2,048. Done = the threshold raced at
    1,536 and at its neighbours.
14. **The cache ring's simulator retypes the ring's placement.** `harness/hot_pool_sim.das` copies `cring_fits`,
    `cring_would_fit`, `cring_front_single`, `cring_room`, `cring_window`, `cring_layer`, `cring_land_at` and the
    run queue by hand, so it measures a copy of the shipped policy. Done = one device-free placement module both
    drive, the device's actions behind hooks.
15. **Driver code the two discrete homes could share is written twice.** The GEMV shell helpers
    (`cud_gemv_{gu,rskip,xb}_{fmt,ensure,enc}` against the Vulkan `gemv_shell_*(fmt, shell)`), the indexer's geometry
    and sizing (`crd_qsa_args`, `cud_rdec_set_qsa`, `cud_rdec_home_scratch`, `crd_window_qsa_keys` against their
    Vulkan twins), the two layers-first walkers (`crd_prefill_layers_first`, `crd_prefill_hc_layers_first`), and the
    mixer's `HcNormInjCuT` and `HcScatNormQCuT`, which do the work of the discrete templates `HcNormFuseT` and
    `HcScatNormT`. Done = each pair folded onto one body, or ruled per home in its section with the reading.
16. **`mma_k16_acc` has no oracle case.** `tests/cuda/test_cuda_oracle.das` holds no case for the two m16n8k16
    products of one k half. Done = a case with its own computed reference, run on a CUDA box.
17. **The nvfp4 store encodes in arithmetic on a card that has the converts.** `KvNv4StoreT` writes its scale byte
    and nibbles through `f32_to_ue4m3` and `f32_to_e2m1`, the bodies dasCUDA's oracle holds equal to the card's
    `cvt.rn.satfinite` converts (`cvt_ue4m3`, `cvt_e2m1x2`). Done = the store raced with the converts in its CUDA
    leaves, the store cell still holding the device's bytes to the CPU cache's.
18. **A trained model's indexer windows read an nvfp4 mirror themselves, and no other window tile does.** The
    gathering window scores K through the product and decodes V in the tile, with no shadow pass; the masked wide
    tile under the gather's knee scores K through the product where the card's race picked it and reads V off the
    shadow (`ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels`), behind a shadow pass that still decodes the K rows no
    tile of that window reads. The gather tile's form is not raced, and on an RTX PRO 6000 Blackwell (188 SMs) its
    product stamp reads 6% ahead of the f16 stamp under NVRTC 12.8 where it reads 2.3 times ahead under 13
    (`PERF_LEDGER.md`, the 2026-12-08 pod entry on the 35B NVFP4). The flash stamps of a dense model, the chunked tiles
    and an untrained model's masked and gathering windows multiply f16 fragments off the shadow, where the gather's V
    decode alone would serve an untrained model's V side. The wide tile's block index is a divide by the ratio a key,
    2-3% of the tile in the lab on an RTX 5060 Ti (`PERF_LEDGER.md`, the 2026-12-08 zen2 entry on the nvfp4 K/V
    mirror). Done = the shadow pass decoding only the side a window's tile reads, the flash and chunked
    tiles raced reading the mirror, an untrained gather raced with V decoded in the tile, and the block index raced
    with one divide a lane.
19. **The product stamps are the four-head slab's alone, and V is a decoded pair.** A two-head slab and a sink row of a
    trained model take the float stamps (`crd_nv4_product`), and every stamp accumulates V through `nv4_pair`.
    Done = a product stamp for each of those rows where a trained model has them,
    and V summed through a tensor product over quants decoded in the lane, raced against the pair.
20. **The decode attention's wave is raced at one head shape and for the row walk alone.** `cud_attn_wave_race`
    times 32 heads over 8 of 64 at 4,096 keys, a figure a mirror class; the f16 far row's decode tile form
    (`crd_tile_stamps`) keeps the rule over the SM count. The block-codec pick, raced on the q8_0 row stamp alone, also
    sets the pieces of the tq4 stamps and of nvfp4's two-head-slab and sink stamps (`crd_attn_nsplit`), and no served
    rows measure them under it: `PERF_LEDGER.md` (the 2026-12-08 zen2 entry on the nvfp4 K/V mirror) serves q8_0 and
    nvfp4's four-head slab alone. Done = the race at the armed model's head shape or a reading that one shape's pick
    holds across them, the tile form's piece count raced with it, an arm or a served row for each stamp class the pick
    drives, and a second card's picks on record (`ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave`).
21. **The nvfp4 training mark is a name prefix.** A hyper-connection file whose `general.name` starts with `Qwen4`,
    or whose first base model's name does, takes nvfp4 under `auto` (`kv_trained_nvfp4_name`). Done = the mark read
    from a metadata key that states the cache the model was trained under, where a file carries one.
22. **The split of a small grid's reduction is the Q8_0 MMQ leaf's alone.** The FP4 expert tile (`MmqFp4T`'s m and s
    stamps), the K-quant int8 leaves, `q8_mmq_y16` and the window's half router GEMM walk their whole width a block
    whatever the grid: of a 300-token window's 60 ms on an RTX PRO 6000 the expert s stamp is 9.9, the m stamp 3.7 and
    the router GEMM 3.3 (`PERF_LEDGER.md`, the 2026-12-08 pod entry). Done = a split stamp and a raced grid for each
    leaf class a window dispatches, the expert tiles first (`ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-mmq-split`).
23. **The N-row step's routed sites are a GEMV a pick, and no tensor form of them wins.** The GEMV is bound by its
    dots; the window's FP4 expert chain, the f16-fed tiles, and an expert's rows as one region of the N-column GEMV or
    of the int8 rows leaf each read under it at every row count (`PERF_LEDGER.md`, the same entry: the int8 leaf pays a
    float scale-and-add over every product twice a block, the FP4 tile its serial steps). Done = an expert tile for the
    step's buckets that decodes the stack's weights to halves under their scales in the registers and multiplies an
    f16 feed - no scaling after the product - an expert's rows one region, raced against the picks.
24. **The hyper-connection chain's N-row routed block takes no expert chain.** `crd_hc_routed` runs the picks at every
    row count, so `set_cuda_moe_fp4_rows` and `set_cuda_moe_tile_rows` move nothing on a hyper-connection model. Done =
    the block takes the form the command asks (`crd_moe_form`), the combine reading a slot's bucket row, with a cell.
26. **A window of a few rows costs most of a whole one.** A call past one window runs whole windows and then its odd
    part (`rdec_pf_window_take`): 127 rows behind 8,192 take 56 ms on an RTX PRO 6000 Blackwell (188 SMs). Even
    windows gain 2 to 5% just past a window's multiple and lose up to 2% between two, on that card and on an RTX 5060
    Ti (`PERF_LEDGER.md`, the 2026-12-08 pod entry on the 35B NVFP4, which holds both cards' rows). Done = the last two windows sharing
    their rows where the odd part is small, measured on a resident and a host-experts plan.
28. **The attention races time a mirror the card's cache holds.** The decode attention's wave race
    (`cud_attn_wave_of`) and the masked wide tile's form race (`cud_fa_masked_race`) read one mirror of 4,096 keys, 1
    to 4 MB, inside the card's last-level cache, where the knee and the MMQ split races stream a ring of copies
    (`knee_q8_ring`). The masked race prints both arms on one line, and neither race's header states the warmup rounds
    it drops. Done = both races over a ring of mirrors past the cache, or one mirror sized past it, one output line an
    arm, the dropped warmup rounds stated, and the picks read again on an RTX 5060 Ti and an RTX PRO 6000.
29. **Raced candidates whose figures stand in `PERF_LEDGER.md` cannot be run from the tree.** The FP4 expert tile's
    staged store, the nvfp4 decode stamp that scores through a packed integer dot over q8_0 query blocks, the mirror
    row as 18-byte units, and the gather and masked tile labs' arms ("model-free copies ... none in the engine") are
    gone, and the two 2026-12-08 entries name work-in-progress commits with no hash. Done = each candidate an arm a
    flag or a race script in the tree selects (the tile labs under `harness/`), and its figures run again from it with
    each build's commit named.
30. **The MMQ split race's arms write one output plane every step.** `mmq_knee_times` lands every step of both arms
    in the site's one `y` plane, so a step's write waits on the one before it. Done = the arms alternating two
    output planes, as `cud_attn_wave_race` does, and the pick read again on an RTX 5060 Ti and an RTX PRO 6000.
31. **No record holds what a Qwen4 session under `auto` holds on the host.** Under `auto` a Qwen4 model on a card
    at `FP4_RUNG_SM` makes its sessions and its mirror in nvfp4 (`default_kv_dtype_for`); `PERF_LEDGER.md` records the
    device mirror's megabytes alone. Done = a `PERF_LEDGER.md` row with the peak host footprint and the resident
    memory after the load, under f16 and under nvfp4.
32. **Two default routes have no spawned performance cell.** A Qwen4 model under `auto` serves an nvfp4 mirror on a
    CUDA Blackwell card, and a box that raced a grid splits its Q8_0 MMQ sites (`crd_mmq_split`); no cell
    `performance/gen_bench_records.das` spawns reaches either, and `performance/model_specs.das` stocks no model whose
    `general.name` starts with `Qwen4`. Done = a spawned cell a route - a Qwen4 spec served under `auto` on a CUDA
    Blackwell box, a window whose Q8_0 site splits - with its rows owed by the release re-mint.
33. **The nvfp4 kernels and the box races repeat blocks a helper would hold once.** The race loop (warmups, rounds,
    each arm's best time a launch) is written in `cud_attn_wave_of`, in `cud_fa_masked_race` and in the harness's
    `cuda_race_arms`; the sixteen-element quantize (largest magnitude, scale code, reciprocal, nibbles) in the store,
    the CPU codec and both query quantizes, its pair pack inline where `cvt_e2m1x2`'s CPU body has it;
    `nvfp4kv_quant2` decodes what `mx4_word` decodes; a head's word address is spelled four times in `DaAttnT`;
    `kv_amax16` is a third xor-shuffle beside `q8_amax3` and `q8k_amax5`; `fp4_amax4` is inline in the masked tile;
    the two knee sites free their rings and time their rungs in bodies that differ on the stamp launched. Done = one
    function each, the kernel cells bit-identical before and after.
34. **No test reaches the driver's nvfp4 branches a trained model alone takes.** The product stamps in decode
    (`crd_nv4_product`), the gather and masked windows' product arms and the shadow pass's skip
    (`crd_window_nv4_gathers`) run on a hyper-connection file named `Qwen4`, which no test loads; the Llama-3.2-1B
    nvfp4 cell stays green with the product stamps forced, so it does not tell the two stamp kinds apart. The split
    leaf's sizing (`crd_mmq_split`) and the key split's wave arm (`crd_attn_nsplit`) run under a raced knob no test
    serves a window with, and the nvfp4 two-head, sink and pick-list stamp choices under shapes Llama-3.2-1B lacks.
    Done = a pin of the query form and a count of the stamp dispatched on a stocked model, a window served under
    each knob, and the Qwen4 file's cells in its category.
35. **The side-stream fork serves three sites, and no cell pins one.** On the hyper-connection chain a routed
    layer's shared expert runs beside the picks (`ARCHITECTURE_GPU_VULKAN_HC.md#cuda-shared-side`), a recurrent
    head's beta and alpha beside its merged projection (`crd_dn_head`) and an indexer layer's key chain beside its
    q, k and v (`crd_attn_layer`); the plain routed tail (`crd_moe_tail`) keeps one stream, and so does an
    attention head's k and v beside its q. Done = each remaining site measured beside and after on
    `harness/cuda_moe_lab.das`'s pattern, the winner the default, and a cell that holds a step's rows equal under
    `DASLLAMA_CUDA_ALT` with bits 13, 15 and 16 set and cleared.
36. **The routed down launch runs under the card's read rate, and few-expert steps take a launch a pick.** At
    ninety distinct experts a step the down GEMV moves its bytes at 82% of a pure read where gate and up reach 96%,
    and under eight it is arithmetic-bound at twenty times the read (`PERF_LEDGER.md`, the 2026-12-09 expert
    entry). The hyper-connection chain never asks the by-expert chain (`crd_moe_wide`), so one stream's verify rows
    and a wave of alike prompts decode an expert a pick. Done = a down form at the read rate at ninety distinct
    experts, and the by-expert chain raced on the hyper-connection chain where a step touches few experts.
37. **A turn's prompt window costs 29 ms before its first row, and sixteen decoding streams wait it out.** Under the
    sixteen-agent server test a turn opens with a window of 110 to 2,400 rows two to three times a second, ahead of
    the next decode step (`ARCHITECTURE_ENGINE_SERVING.md#prefill-first`); with the decode step's card time level
    with SGLang's, this is what the test still loses to it, most on the seeds whose turns come fastest. A window is
    29.2 ms fixed and 48.3 ms a thousand rows on an RTX PRO 6000 Blackwell (188 SMs). The fixed part by kernel: the expert schedule's short column
    `Nv4Fp4MmqMoeS` 12.8 ms over 125 launches - every expert's tile once, at a third of the card's read rate, where
    the bytes are worth 4.5 ms -, `Q8MmqSk` 3.3, the router GEMM 3.0 at 71 us a launch whatever the rows (one
    workgroup a tile walks the whole row width in 32 stages, its sums in the scalar loop's order), the history
    attention's tile 2.0, 1.4 idle at the logits read, `F16GemmCm2` 1.1, 278 `SplitKReduce` launches 0.9
    (`PERF_LEDGER.md`, the 2026-12-10 entry on the step against SGLang). Done = the short column at the read rate, a
    router launch sized by its rows, no idle at the window's end, and the server test's seeds re-measured.
38. **The decode attention waits on the indexer's chain.** On an indexer layer of a sixteen-row step the attention
    starts as the pick list lands, 27 to 33 us after the main chain's K/V store ends (`crd_attn_layer`'s side
    stream). After the projection the chain is the key store, pool and query at 4 us, `QsaScoreWide` at 24 - near
    the read rate for a row's pooled keys as half floats -, `QsaSelect` at 21 - 32 workgroup reductions in a row, a
    bit of the bar a pass - and the list at 3.5. Two projection forms are measured dead ends at sixteen rows: the
    prompt window's f16 matrix tile (83.6 us a launch, the chain doubled) and an output of a row a subgroup (no
    change on the bench's rows; the projection's span is its wait for the mixed rows). The figures are an RTX PRO 6000 Blackwell (188 SMs)'s
    (`PERF_LEDGER.md`, the 2026-12-10 entry on the step against SGLang). Done = the bar found several
    bits a pass with the masks unchanged, and the pooled keys' read raced against a narrower key.
39. **A token command past sixteen rows buys nothing.** With `RDEC_NROW_MAX` at 32 the driver arms, serves and steps
    32 rows in one command, and 32 streams total what 16 do (1,553 against 1,519 to 1,557 tokens a second on the
    bench's wide pass, on an RTX PRO 6000 Blackwell (188 SMs); `PERF_LEDGER.md`, the 2026-12-10 entry on the step against SGLang): the step's cost is
    per row past sixteen. Done = a per-kernel capture of a 32-row step over
    different prompts naming the launches that stop sharing, before the per-row planes are widened.
40. **No model test arms this home's indexer seat, and a fresh program's first prompt window takes seconds.**
    `tests/test_gpu_resident_hc_micro.das` skips the indexer's device seat under the CUDA ask, so the seat's token
    step and window run in no test but the server's. And the first long prompt window of a process whose program
    or tune file just changed runs on one host core with the card idle before the card starts, where a rerun starts
    at once; the server's opening turns have waited the same way. Done = a cell that
    serves a micro model under the seat on this home, and the cold first window attributed.
41. **The kernel shapes a default replaced stay in the tree, and the host rail's partitionings stand unmeasured.**
    Each bit `DASLLAMA_CUDA_ALT` clears puts an older shape back (`CUD_ALT_*`); no shape loses on either card
    (`PERF_LEDGER.md`, the 2026-12-09 entry). The host rail's three partitionings (`rail_staged`, `rail_expert_jobs`,
    the pass pair) are A/B arms with no record. Done = the replaced shapes and their bits deleted, and each rail
    partitioning raced on a record, the winner the default, the loser deleted.
42. **The indexer's seat is off on this home with no answer compare behind it.** `qsa_indexer` (`set_qsa_indexer`)
    is `off`, so an indexer model attends to every key here; the seat on reads 4% to 11% slower a decode row on the
    pod (`PERF_LEDGER.md`, the 2026-12-09 entry). Done = the two seats' answers compared over long prompts, and the
    default set from that compare.
43. **The half recurrent state's draft rounds are unmeasured.** The CUDA home keeps the recurrent state as half
    floats where the load's `recurrent_state` is unset and no head's decay grows (`resident_dn_state_f16`): the
    sixteen-row step's state kernel takes 26.6 us a launch against 36.5 on floats on an RTX PRO 6000 Blackwell (188 SMs), the paired
    perplexity ratio over
    6,000-token prompts is 1.007 +- 0.006 (`PERF_LEDGER.md`, the 2026-12-10 entry on the step against SGLang). No run
    has drafted under it. Done = the draft rounds' acceptance on the 35B under halves against floats.
44. **A decode step's dense sites are a launch each, and a mixer site outside two format pairs is six.** A
    hyper-connection mixer site is one launch where its down plane is Q8_0 and its up plane Q8_0 or Q4_K
    (`ARCHITECTURE_GPU_VULKAN_HC.md#cuda-hc-mix-one`); any other pair keeps the chain of six, as do a step's rows
    past `HC_MIX_ONE_ROWS`. The scatter ahead of a site and the requant behind it are launches of their own. Done = a
    stamp for each plane pair a served file carries, the scatter and the requant folded into the site, and a count
    of the dense sites that merge.
45. **The CUDA home's defaults were picked from served runs, not from a one-process race.** `DASLLAMA_CUDA_ALT` at
    -1, the n-gram table's `auto` and the half recurrent state rest on a server run a mask or a setting on
    an RTX PRO 6000 Blackwell (188 SMs) and an RTX 5060 Ti (36 SMs) (`PERF_LEDGER.md`, the 2026-12-09 entry on the
    kernel shapes and the 2026-12-10 entry on the step against SGLang); bits 14, 15 and 16 were timed together and
    never one at a time. Done = each shape raced against the one it replaced in one process, a line a candidate
    (`REVIEW_RACE_PICKS.md`).
46. **Two settings of this home answer raw numbers.** `qsa_indexer_seat` answers 0, 1 or an unnamed 2 and its
    setter adds two negative sentinels; the recurrent state's precision is three `RECURRENT_STATE_*` constants and a
    sentinel; "seat" names both the home's installed hook and the on/off setting, and the load log prints the
    number. A state-precision flag is a bool named `half` beside fields named `state_f16`. Done = an enum a
    setting with a member for unset, the setting read through `qsa_indexer_asked`, the log printing the word, and
    the flag named `state_f16`.
47. **The nvfp4 K/V decode's replaced forms are in no lab.** `harness/cuda_nv4_decode_lab.das` times the shipped
    packed-table code and no-branch scale alone (`nvfp4kv_quant2`, `nvfp4kv_scale_half`); the arithmetic code decode and
    the branching scale they replaced, whose figures stand in `PERF_LEDGER.md` (the 2026-12-09 entry on the nvfp4 K/V
    bytes' decode), are in git alone. Done = the replaced forms as arms of that lab, the entry's figures run again
    from it.
48. **A hyper-connection model's window, one-row step and verify read the host's rows.** The N-row token command
    gathers its rows on the card (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-rows-each`); the window chain reads the pre-step's
    rows the host embeds, and the one-row step and the verify send theirs. Done = each of the three opening on rows
    gathered at their ids where the table has a plane on the card, the greedy chain admitted on the one-row step, and
    the section's last sentence narrowed to the Vulkan home.
49. **No stocked model arms the hyper-connection gather.** The micro model's token table is an untied F16 table, which
    a q8 load keeps as fp32 rows with no plane the card gathers off, so the cells reach the `auto` step-down and the
    `card` decline and never the gathered step; the 35B on the pod is the one model that arms it. Done = a stocked
    hyper-connection micro with a quantized token table, and a batched cell holding its gathered rows against the
    host-embedded step's with the gather witness counted.
