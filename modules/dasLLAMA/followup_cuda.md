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
12. **Alternate kernel bodies and rail partitionings stand unmeasured in the tree.** `DASLLAMA_CUDA_ALT`'s second
    bodies (`Q8GemvRowCuT`, `QsaScoreWideCuT`, `MoeCombineWideCuT`, `MoeGatherFp4CuT`) and the host rail's three
    partitionings (`rail_staged`, `rail_expert_jobs`, the pass pair) are A/B arms. Done = each raced on a record in
    `PERF_LEDGER.md`, the winner the default, the loser deleted.
13. **Three defaults wait on those races.** `DASLLAMA_CUDA_ALT` is 0, the n-gram table sits on the host
    (`ngram_table`), and the indexer's seat is off (`DASLLAMA_CUDA_QSA`), so an indexer model attends to every key
    on this home. Done = each default set from its race, `auto` for the table where it wins.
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
