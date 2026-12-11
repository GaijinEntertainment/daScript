# General follow-ups - CPU-side consistency items found during the reorg

> Sibling of `followup_vulkan.md`: things spotted while moving code that are NOT reorg work
> themselves. Each item names the code, the inconsistency, and what done looks like. Perf-only
> ideas without a consistency angle keep going to `PERF_LEDGER.md`; items here are "two ways of
> doing the same thing coexist - converge them".

1. **Some RoPE application paths still compute `sin`/`cos` directly instead of using tables.**
   `dasllama_math.das` has both forms: the direct `rope_scaled` / `rope_scaled_neox` /
   `rope_scaled_neox_part` (sec.2789-2924) pay `cos(angle)`/`sin(angle)` per pair per call, while
   the bit-identical table twins (`rope_scaled_tab`, `rope_scaled_neox_tab`,
   `rope_scaled_neox_tab_part`) read a prebuilt cos/sin row (angle generation now single-sourced
   in `dasllama_rope`). Done = audit every caller of the direct forms; each either (a) migrates
   to the `_tab` twin with a row from the decode/prefill rope tables it already has, or (b) gets
   a written reason it cannot hold a table (one-shot positions, no session). Direct forms that
   lose their last caller get deleted.

2. **Some activation loops pay libm `exp` per element where an `exp4` unroll exists next door.**
   `dasllama_math.das` carries `exp4` (vectorized expf, ~2 ulp, ~7x scalar - sec.2375) and uses it
   in softmax and the fast glu family (`swiglu4`, `geglu4`, `swiglu_oai4`, `silu4`-style bodies
   sec.2566-2654), but the scalar twins still loop libm `exp` per element: `silu` (sec.2453-2459), the
   scalar swiglu/swiglu_oai bodies (sec.2514, sec.2551), and the sigmoid gate multiply (sec.2684). Done =
   every per-element `exp` loop either gets the exp4 4-lane body + scalar tail (same shape as
   sec.2566), or carries a comment naming why it must stay scalar (bit-exactness contract with a
   parity oracle - the "NOT bit-exact" caveat on the fast forms is the known constraint; decide
   per call site which side of the contract it sits on).

5. **The metal kernel zoo carries four different rope addressing schemes.** Factoring the
   sq_attn family showed the rope-store family does NOT share one skeleton the way attention
   did - its eleven kernels split four ways: pair-per-thread WITH partial rotation
   (`rope_store16/32` + the b twins: `rot`/`halfr` with an identity-cover tail),
   pair-per-thread WITHOUT it (`rope_store_q8` + `b_q8`: whole-head rotation, `half` only),
   element-per-thread (`rope_store_tq4`/`b_tq4`/`h16`, threadgroup-wide, and `h16` restores
   partial rotation), and the fused-GEMV form (`q8_gemv_qkv_rs16/32`, index derived from the
   weight row). Only ~60 lines are mechanically shared, so deduping them buys little AND would
   paper over the question worth answering: are four schemes load-bearing (each tuned to its
   store) or is this drift that one scheme could serve? A wrong answer changes each kernel's
   lane mapping, so it needs a measurement, not a refactor. Done = each scheme either justified
   in a comment at its kernel or collapsed into the one that measures as fast.

6. **KqMv width merge RESOLVED by measurement (2026-08-08) - 9 classes -> 3 templates + the B8
   trio.** The A/B (bench_metal_gemv_kernels `kq_mvb*` arms, 3 launches, cls3b the honest cell)
   ruled: a live colbase on B2 costs +2% (k4) / +0.5% (k6) - the specialization was
   load-bearing, and NOT via the per-b mul (a hoisted form didn't recover it; occupancy
   unchanged; mechanism unresolved at ISA level, the number is the ruling) - while k5's
   colbase B2 measured neutral-to-BETTER (-1.4% cls3b, occupancy 448->512). Prediction outcome
   (Boris: "accidental, will merge"): k5 hit, k4/k6 miss. The merge landed anyway via form
   choice (46a6252f7): K4T/K6T carry a `TILED` static_if branch-duplicating only the
   b-loop/writeback (B4 byte-identical, B2 = production text + a dead colbase decl, measured
   free); K5T keeps one colbase spelling. K4<->K5 format merge stays ruled out (the qh
   overlay + hq staging would duplicate most of the body). B8 trio stays hand-written
   (different algorithm). 2026-08-09: adoption closed the A/B - the K4T/K6T `TILED=false`
   stamps and K5T's single spelling ARE the previewed lab forms, so the three prod-vs-lab B2
   pairs compiled byte-identical and were deleted (the measured ruling above stands as the
   record; recreate the arm pattern if the question reopens). The tripwire stands: the lab's
   surviving production arms reference the stamped globals.

7. **Pointer families - a language-level idea, parked.** (Boris, 2026-07-30: "interesting follow ...
   it maybe good - we are just not there yet.") Everything above about address spaces exists
   because `float4?` says what a pointer points AT and nothing about where it lives. MSL needs
   that (`device` vs `threadgroup` are different types there and do not implicitly convert), so
   today a helper cannot take a pointer at all, and the near-term fix is a parameter annotation
   the emitter cross-checks against the argument's provenance. The deeper version is to give
   daslang pointer FAMILIES - the memory family as part of the pointer type, so the checking is
   the type system's job rather than an emitter's. It would pay off beyond shaders (the same
   information a CPU backend wants for aliasing, and what any target with more than one memory
   wants), but it reaches inference, mangling, and every cast, so it is a language design task
   and not a step in this arc. Parked deliberately, not forgotten.

8. **MoE mul_mm family: COMPLETE - all six formats ride MetalMoeMulMmBase.** K6 joined
   2026-08-08 (021fffd87, stateless stage_a, -2.0%). Q8 and Mx4 joined the same day via
   msl_emit's flatten/scope-splice arc: Q8 keeps the carried-pointer
   walk (plain `scur`/`qp` members bound in `stage_init`, advanced in stage_a - the
   stateless index form measured OUT +3.4-3.6%), -0.5..-0.9% vs its deleted standalone;
   Mx4 rides `stage_init` (vtab staging) + `stage_acc` (per-expert bias seed into the
   accumulator array), +0.02% flat vs its standalone (DRAM-bound - the join is free). Both
   binding contracts moved to the family numbers (xf@3 y@4 cnt@7 basep@8 bkt@9;
   `kn_moe_mm_family_tail` spells the tail once; tensor twins keep their compact layouts).
   Side find from the gmm8 dump: the `addr()` escape for a pointer walk defeats the const
   analysis - Q8's weight buffers emit as non-const `device half*` (and win anyway, so
   constness is not the term).
   The per-site rot from the kargs migration (c45724dae) was REPAIRED in the lens-arc review
   round (2026-08-09): production arms bind MoeGemvArgs kargs, the pre-kargs lab twins keep
   their historical layouts behind per-arm bind splits, the dead tail-duplicate
   run_gmm4/gmm6_lab calls are gone, and main runs end-to-end to the leak assert - all 19
   correctness checks at rel 0, run_gmx4_lab reachable again (prod 300.6 wGB/s vs gmx4_lcppe
   302.1, prod = the gmx4_lcppe arm + an untaken bias branch). Don't trust rounds=1 numbers from this
   lab - warm-up dominates.

9. **Prefill compiles its own PSO for kernels decode already has - HALF RESOLVED by the lens
   arc.** The qk_norm half closed in P1: `MetalQkNorm` gained `@off` on x, prefill rides
   decode's generated builder, and `enc_qk_norm_pf` + `g_pf_pso_qknorm` are gone. The rope
   half remains in the new shape: both stages' rope encoders are lens-generated now, but
   prefill's `MetalRope` instance names `g_pf_pso_rope` compiled from the same
   `metal_rope_msl` source decode compiles into its own PSO. The ownership rule is written
   (REVIEW.md: the class-owning file compiles/releases; instances may share a pso handle -
   the MetalRmsNorm x3 / tensor-twin precedent), so Done = prefill's rope instance either
   names decode's pso global the shared-handle way or a comment says why stage-local is
   intended.

10. **The two fused QKV-GEMV twins are a D-family-shaped dedup that has not happened.**
    `MetalQ8GemvQkvRsF16` and `MetalQ8GemvQkvRsF32` are ~95 lines of near-identical body that
    differ only in the mirror's destination views - the same shape the split-K attention family
    had before it was split into `sqd_*` stages. Both are over the STYLE038 80-line cap and the
    kargs fold pushed them further (the seven unpacked fields are each used 3-19 times, so
    inlining `ka.field` instead would be noisier, not shorter). Done = the pair shares its GEMV,
    rope and store stages the way the D family shares `sqd_score_blk`/`sqd_vacc_blk`, and both
    bodies come back under the cap.

11. **Every cold mint streams; what is left is the vulkan flavor's SIZE, not its peak.**
    Peak `phys_footprint_peak` of one load, Meta-Llama-3.1-8B-Q8_0 (8 GB gguf -> 9.6 GB image),
    M1 Max:

        cold planar (streamed)   5,380 MB   4.5 s
        cold metal  (streamed)   4,848 MB   3.1 s
        cold vulkan (streamed)   6,570 MB   15.5 s   (mints TWO images)
        warm, any flavor           651 MB

    A mapped serve lands at ~0.07x the image, and Metal wraps the mapping with
    `metal_new_buffer_no_copy_untracked` exactly as Vulkan and the CPU do. The metal blob comes out
    *under* planar because a blob forbids CPU repack and so never needs the resident `qscales`
    plane. The vulkan bake rides the GPU walk of the model that is already serving - the warm path
    always did this off a mapping, and the cold path now does too instead of loading eagerly.

    What remains is that a **vulkan cold mint writes ~22 GB to produce an 11.8 GB artifact**: the
    planar image lands first (10.0 GB), then the flavor image re-writes all of that content plus
    the 1.6 GB bake blob. The flavor is a superset of the planar image, so the second write copies
    9.6 GB of bytes that already exist on disk a few hundred milliseconds earlier - 8.3 s of the
    15.5 s total. Done = either the flavor image references the planar one for its shared planes,
    or a vulkan mint skips writing the planar image it is about to supersede. Neither is a peak
    problem (the peak is fine), so this is wall-clock and disk, and it wants a decision about
    whether the two files should stay independently mappable before anything is built.

    A second, smaller item: the eager rail's own peak sits ~1.7 GB above the model's heap
    (11,264 MB peak vs 9,636 MB heap on the 8B; ~1.9 GB on the 3B, so roughly constant rather than
    proportional). That looks like the mapping's resident page window during the read, i.e.
    reclaimable file cache, but it has not been confirmed - worth naming before anyone reads it as
    an allocation the loader holds.

    Operationally, regardless: run big-model cells one model per process, and never read peak
    from `ps` (`rss` shows ~1 MB here - `footprint -p <pid>` is the metric). The earlier 70 GB
    reading on qwen35moe-35b was `load_model_`, the direct gguf path every non-image suite takes
    on purpose (`ab37e6984`), plus `DASLLAMA_PIN_PREFILL`'s readahead - not the rail.

12. **The tensor (tmm2d) kernel twins are never SELECTED, and the one path that does exercise
    them is in no suite.** `MetalQ8GemmBT` / `MetalQ8GemmBSkT` / `MetalQ8Gemm64BT` (and the
    prefill `MetalAttnQKMmT` / `MetalAttnAVMmT` / the moe and kq `*T` forms) are chosen for
    serving only when a tune manifest crowns their family (`metal_tensor_crowned("gemmb_q8")` etc.
    - `dasllama_metal_kernels.das` sec.4440-4452, crowns read from the sidecar's
    `runtime.metal_tensor`). No manifest crowns them: the M1's sidecar is stale so no crowns apply,
    and `m4.tune.json` crowns exactly `mulmm_bf16`. So no decode/prefill parity cell ever runs one.

    They ARE compiled and dispatched by the tensor-race harnesses (`metal_tensor_race_decode` /
    `metal_tensor_race`), which build both PSOs through `pipeline_from_source` independent of the
    crowns and compare base-vs-twin output with `race_envelope_ok` - a real numeric check. But the
    races run only under `--tune`, so nothing in `tests/` calls them. Done = the kernel-coverage
    suite invokes both race entry points and asserts every family returns a non-empty `winner` with
    an empty `note` (that pair means "both PSOs built, both dispatched, outputs within envelope").
    That is a handful of lines and closes the whole tensor lane at once.

13. **The kargs census checks one direction only, and the obvious fix does NOT work - measured.**
    `MetalManualDispatchCensus` (`dasllama_metal_lens.das` sec.557) errors when
    `nkargs > 0 && nkargs != ndispatch` - a builder that binds kargs on some dispatch paths but not
    all. It is silent on `nkargs == 0 && ndispatch > 0`, which is what the tensor-race harnesses
    were: `race_gemmb_family` and `race_attn_pair` hand-bound their families' old scalar uniforms
    instead of going through `enc_*`, so folding those families left them binding 4-byte buffers
    where the kernels read a struct. Both compiled clean; only `--tune` runs them.

    The natural fix - derive a PSO->class->has-kargs map from `g_pso_X = compile_pso(metal_Y_msl, ...)`
    plus `[metal_kernel(name=...)]`, then error on a function that pipelines a kargs-bearing PSO and
    dispatches without binding - was PROTOTYPED and **does not catch this bug**. It builds a good
    map (140 classes, 72 kargs-bearing, 133 PSO globals, 67 kargs-bearing) and the tree is green
    under it, but it reports ZERO at the broken commit: `race_gemmb_family` takes
    `base_pso, twin_pso : MetalComputePipeline?` as PARAMETERS, and their identity arrives through
    two levels of argument passing (`race_decode_family`'s `base_src` string parameter, bound at the
    top-level call site to `metal_q8_gemm_b_msl`). A per-function census cannot see that. Catching
    it precisely needs interprocedural constant propagation through direct calls.

    What IS checkable locally: **a dispatch site must NAME its PSO global.** `kn_pipeline(enc, X)`
    where X is not a `g_*pso*` global is an opaque dispatch the census cannot map to a class, so it
    cannot verify the kargs contract. Measured today: **17 of 89 dispatch sites are opaque, and 16
    are race harnesses** (`base_pso`/`twin_pso`/`q_pso`/`qt_pso`/`a_pso`/`at_pso`); the seventeenth
    is `enc_ew2`, which legitimately shares one builder across swiglu/geglu/add. Done = the census
    errors on an opaque dispatch unless the function carries an explicit opt-out annotation, which
    turns an invisible class of bug into an enumerated, reviewable list. Note this is ADVISORY - it
    flags "this function hand-binds", not "this function is wrong". Until it exists the rule is
    structural: nothing dispatches a kernel except its `enc_*` builder (REVIEW: "Nothing dispatches a kernel except its enc_* builder").

14. **`dasllama_blocks` / `dasllama_moe` / `dasllama_ple` have no direct tests.** All three
   are pointer-dispatched forward-loop internals moved out of `dasllama_common` during the reorg;
   today their only coverage is the forward/family matrix - exactly the "the model still runs"
   posture REVIEW's Tests section calls out. Their siblings from the same wave have direct
   suites (`test_batch_decode`/`test_matmul_batch`, `test_prefill`, `test_sampling`).
   Done = each of the three gets a feed-the-function suite (a block kernel against a reference
   forward step; `moe_ffn_core` routing against a hand-checked top-k case; the PLE pre-step
   against a fixture), or a written carve-out on the rule for pointer-dispatched move-outs.

15. **Accelerate (+AMX) arm for the audio-tower tables (Boris 2026-08-05; explicitly NOT the
   quant-lane arc).** Once the towers are q8-forced, the `--accel` flavor rows should serve the
   tower mms through the accelerate tier the way the LLM float-batch slots already do - the
   override hook (`g_mm_fp_batch_override`) and the tier plumbing exist, so the wiring is
   expected to be crazy cheap. Metal tower offload is explicitly deferred ("not metal (yet)").
   Done = accel-flavor audio cells dispatch tower mms through the accelerate driver with the
   crossover verdict recorded, default cpu rows unchanged.

16. **Profiling framework refactor - zero-overhead-when-off (Boris 2026-08-05, during the
   audio-tower probe work).** The current rails are runtime-gated hand sites: every
   `prof_add`/`asr_prof_add` call site takes `ref_time_ticks()` unconditionally and branches on
   a global inside the callee - "cute", but each new probe sprinkles more always-on ticks
   through hot loops (today's `g4a.enc.*` sites included), two parallel rails exist
   (`forward_profile` buckets vs `asr_prof` string table) with different arming and reporting,
   and the generic-path `mm_gemm` double-count chore is a symptom of sites living at the wrong
   level. Wanted: ONE macro-based rail where a profile site **compiles to nothing** unless
   profiling is armed at COMPILE time - under `-jit` every run compiles at launch, so the
   `--prof` decision can reach the macro (compile-time option/env read by the pass macro, or a
   lens-module require, the `dasllama_metal_lens` pattern), and the released bench app bakes
   the sites OUT of its timed paths entirely while a probe launch bakes them IN. Done = one
   site syntax for both rails, `--prof`-off builds contain zero profiling instructions
   (verified in emitted IR), the double-count chore resolved by construction, and the census +
   report surface preserved.

17. **Vision stills - DELIVERED for the first family (the vision arc, 2026-08-14).** gemma-4
    dense via `gemma4uv` shipped end to end: preprocessing, non-causal span, chat/scheduler/
    server splice, the `.dlim` rail, `ask --image`, and the `lcpp_bench --image` cell. What
    remains of this item folded into #23 (uniform-bound GPU prefill kernels) and the v2 ledger
    in `vision_plan.md` (the E-series `gemma4v` ViT, multi-image, remote fetch, video).
18. **Tutorials + documentation resync sweep (Boris 2026-08-05).** The ASR/audio tutorials and
   module documentation have desynced from the API as the q8/KV/lever work landed - a full
   pass over `tutorials/` (`.das` and `.rst`) and the dasLLAMA doc pages against the current
   facade surface (`set_asr_kv`, `--kv`, `--fp32-tower`, exec_fmt spellings, the q8 defaults).
   Going forward the new Documentation section in REVIEW.md makes this a per-change check;
   this item is the one-time catch-up.

19. **Oracle-suite hardening round 2 (PR #3653's review round, deferred by ruling).** The
    kernels suite is census-complete but the bug-scan agents mapped axis-coverage holes where
    a targeted kernel mutation stays green: the Part/PartB split-K softcap path (hardcoded 0.0
    in those gates - distinct from the fixed single/batched arms), the SqAttnB q8 K-vs-V base
    aliasing (rt.y = rt.x in the quant branch), the D-family khoff == 0 under kv_mul=2/nheads=2,
    gemm ndim=64 hiding the nBase column-tile term, gemv output buffers sized exactly (row
    guards unobservable - pair with sentinel-padded planes), the argmax tie pair never sharing
    a simdgroup (the simd_shuffle_xor tie-break unwitnessed), the misc softcap fixture spanning
    only +/-0.3*cap, rope bias planes zero-filled where production dummy-binds arbitrary bytes
    (fill non-zero when hasbias=0), the neoxxhasbias confound in the rope-store quant mirrors,
    kq gemv weight reads past exactly-sized buffers (blocks MTL_SHADER_VALIDATION=1 runs), the
    copy_row gate's tg=64 vs production 256, the dead b4 pad-column clamp cell, the q8 region
    fixture's sel collapsing to a k-slot function (routing untested, padding only).

20. **`vk_moe_would_accept` / resident probes vs the wg-cap decline.** The resident decline
    for an over-cap batched-attention class now lives in `vk_rdec_prepare` (live path only).
    The offline plan cannot see the cap (followup_vulkan item 19) and `vk_moe_would_accept`
    answers only format/geometry - a would-accept probe that consults device caps would let
    schedulers plan without a live ensure_ round-trip.

21. **`harness/tq4_probe.das` helpers have no tests.** `rotate_row` / `unrotate_row` /
    `row_dot` were rewritten to zip loops in the lint sweep (PR #3733) with no coverage
    before or after - feed each a known row, check the bytes. Note the zip form stops at
    the shorter operand where the old indexed form panicked on mismatched lengths;
    current callers pass equal lengths, so the test should pin the equal-length results,
    not the mismatch behavior.

22. **Tune-sidecar rejection under `--gpu metal` - RESOLVED (2026-08-15): the staleness rail
    working correctly behind an uninformative message.** Forensics: the refused
    `main.tune.json` was an Aug-10 mint whose mtime predated the Aug-13 rebuilt binary
    (stale reads as absent), while `ask.tune.json` was minted fresh by that binary - and
    `--gpu metal` was a pure confound: the demand set is arm-invariant (one compiled
    program; verified by an identical per-kernel stamp-line diff across cpu/metal server
    arms). Neither reading (a) nor (b) held. Fixed in llvm_tune: every untuned refusal now
    names its reason (stale-binary with both dates / foreign-box / version / missing
    entries / absent / unreadable), `DAS_TUNE_MANIFEST` at an untuned-reading file warns
    loudly instead of silently stamping fallbacks, and `[tune_scope] version_of=` pins the
    scope to `DASLLAMA_RELEASE` so a copy-restored old sidecar (fresh mtime, old winners -
    the trap the forensics surfaced) refuses by name. Metal-arm measurement is unblocked;
    the owed quiet-box mint landed with the release-scope re-mint
    (`performance/last_known_good_sidecar.json` and the rig sidecars are fresh under it).

23. **Uniform-bound non-causal prefill on the discrete homes.** The resident prefill refuses an
    image span by name (`rdec_prefill_gate`: `RdecPass.span` on `s.attn_uniform_end != 0`), so a
    non-causal image turn fails on Vulkan and CUDA, where Metal's trio takes the bound as
    `AttnArgs.uend`. Done = the resident prefill takes the uniform bound, the span pass is deleted,
    and the span parity arm runs on a discrete home.

24. **Stream the over-line audio-carrier mints (the 1 GiB staging rule, 2026-08-14).**
    `REVIEW.md` caps `cache_via_image_staged` at a 1 GiB source file; six carriers on the
    fleet stage over it today - mmproj-omni-3b-f32 (5.0 GB), canary-qwen-2.5b-encoder-f32
    (3.1 GB), mmproj-ultravox-1b-f32 (2.6 GB), voxtral-mini-mmproj-f32 (2.5 GB),
    qwen2audio-mmproj-f32 (2.4 GB), mmproj-Qwen3-Omni-30B bf16 (2.1 GB) - each paying a
    staged peak of roughly source + built image. A GPU home's GigaAM mint holds its source
    whole the same way (`gg_hold_source`): gigaam-multilingual-v2-e2e-rnnt-f16 (1.6 GB). Done = the audio-family mints size the
    image up front and write planes as produced (the decoder rail's shape), the staged
    entry points refuse a source over the line, and the mint-form-differs conversions
    restructure into per-plane producers. The vision carriers stay staged (gemma-4 12B
    mmproj 0.2 GB, E2B 0.9 GB).

25. **OpenAI-standard audio/image API surface - conformance, decisions, hygiene (2026-08-16).**
    The server implements `image_url`/`input_image` chat parts (data:-only) and
    `/v1/audio/transcriptions` (`json`/`text`/`verbose_json`, `language`, VAD segments).
    The rest of the standard surface, tiered:
    - CONFORMANCE DEBT (plumbing, no new capability): `input_audio` chat parts plus the
      ecosystem `audio_url` twin (accept both - audio-in-chat rides the existing
      `render_prompt_media` splice); `srt`/`vtt` transcription response formats;
      `timestamp_granularities[]` where the family has word timestamps; `prompt` biasing;
      `stream=true` transcription events; `/v1/audio/translations` for the whisper family
      (native decoder mode; other families decline); accept-and-ignore `image_url.detail`.
    - CAPABILITY DECISIONS (Boris's call, each a new model class): TTS `/v1/audio/speech` -
      DONE (the StyleTTS2 lineage: KittenTTS nano/mini and Kokoro-82M, `--tts`, wav/pcm).
      Still open: chat `modalities:["text","audio"]` - no served
      LLM artifact can speak; the two Omni families have Talkers upstream but the GGUF
      ecosystem carries only thinker + audio encoder, and a talker conditions on thinker
      HIDDEN STATES (not a bolt-on). Realtime API (WebSocket voice, barge-in) is the end-state
      the smaller audio choices point at; name it before choosing them.
    - DECLINE/PARK: `/v1/images/generations` (+edits/variations) - no roster model
      generates images even upstream; diffusion is a disjoint class (DiT/UNet + conv2d VAE,
      no upstream reference; the GGML reference is stable-diffusion.cpp, which shares
      our quants/GGUF/GEMMs but not the graph). `file`/`video_url` parts likewise parked.
    - HYGIENE: our `/v1/images` is the dlim-inventory/bake endpoint - a name squat on the
      standard image-API prefix; rename ours or accept the squat deliberately.

26. **ASR perf follow-ups after the Metal tower - MOSTLY RESOLVED by metal-media chunk 3
    (2026-08-16, the arc's slices M-R).** The decoder half SHIPPED (cross-KV +
    the q8-native decode step on Metal, part/comb attention, f16 KV - decode beats the
    q8-CPU rail 1.6x and serves by default above the `n_text_state >= 1024` floor); J-qwen3a
    SHIPPED (the conv2d frontend pads into the tile GEMM - encode 6.3x on the stage probe
    (`harness/asr_stage_probe.das`, no board cell), the q8 serving default included); the
    whisper conv frontend rides the GPU too (37x, same probe). gb1 large-v3-turbo lands
    4.04 s vs whisper-cli's 5.54 (both celled, `records/m1.json`). What remains:
    - **The q8 tower lane**: transform-vs-upload-dequant, measurement-driven - the encoder
      blocks still ride the f32 lane under `--ngl` (the one remaining fp32-forced half).
    - **Audio mmproj provenance**: `qwen2audio-mmproj-f32.gguf` and
      `voxtral-mini-mmproj-f32.gguf` are locally-converted fixtures with no
      `performance/fetch_models.das` entry - the tests that load them skip honestly without
      them, but the files are not re-fetchable from the manifest. Mint the entries (or a
      documented convert recipe) rather than inventing provenance.
    - **The whisper decode step's small-model floor**: tiny (d=384) loses ~3x to the
      per-dispatch latency floor and keeps the CPU rail by policy - a graph/ICB replay or
      megafusion round would move the floor; measured, ledgered, not urgent.

27. **The metal suites should catch a raw (runner-less) invocation (2026-08-17).** Running
    `dastest -- --test modules/dasLLAMA/tests` directly - without `tests/run.das` - drops the
    runner's env (`DASLLAMA_CPU_PREFILL=1`, `DASLLAMA_METAL_HAZARD_STRICT=1`,
    `DAS_TUNE_MANIFEST=m1.tune.json`) and produces phantom reds that read like real
    regressions: the CPU-truth A/B halves trip the CPU-prefill panic, untuned identities
    collide with the dlim flavor-lane fixtures, and the combined run even segfaulted. The
    prohibition exists in `tests/CLAUDE.md` but nothing ENFORCES it - a session that skips
    the doc burns an hour on fake failures. Add a guard test (or a `_model_tier` setup
    check) that detects the missing runner markers and fails IMMEDIATELY with "run through
    modules/dasLLAMA/tests/run.das", instead of letting the suite die deep. Design choice
    for implementation: refuse outright vs loud-warn; and keep single-file dastest runs
    OUTSIDE the metal-suite set (test_whisper.das etc.) unaffected.

29. **The f32-fallback REVIEW rule's form defects - parked for REVIEW.das (2026-08-17).**
    The rule as landed has a stale name census (misses `matmul`, `gemm_f32_jo`, `mm_fblob*`,
    `enc_f32_mm`), a twin-existence clause not decidable from a diff, and a self-exempting
    inline `unless`. The dragon's proposed repair - a `// f32: <reason>` marker on every
    f32-matmul call line, mechanically checkable like `// clock: control` - is sound but
    parked: the coming executable-checklist mechanism (REVIEW.das) is the better home for a
    rule that is really a lint. Revisit when that lands.

30. **REVIEW_GPU's derived-uniform clause - parked for REVIEW.das (2026-08-17).** The
    "no value reaches an encoder twice" rule condemns the file's own standing shape (the
    grid extent re-bound as the device-side tail guard) and cannot say so. Once REVIEW.das
    lands, the check is mechanical: the [metal_dispatch] lens knows every grid= param and
    binding, so "an argument other arguments determine is a defect, except the grid extent
    as the bounds guard" becomes an auto-test; the rule text then shrinks to the sanction.

31. **`pin_kernel_backend` is not load-sticky (2026-08-17).** A model load's internal
    selection overrode an `arm64-gen` pin mid-cell (portable pins survive - the asymmetry is
    availability-gated re-selection), which corrupted the wdec attach until the driver moved
    to the pure read. Decide the contract: the pin survives loads, or its doc states it pins
    only until the next load - then sweep the A/B seats that assume the stronger reading.

32. **`daspkg --quick` silently downgrades on an incomplete sidecar (2026-08-17).** Finding
    the scope incomplete, --quick re-mints in NORMAL mode - a quick rebuild can quietly strip
    the record-grade rig of its paranoid winners (observed: 5 tie-class winner flips, oracle
    INCOMPARABLE until the LKG restore). Safer contract: refuse and name the LKG restore, or
    re-mint in the sidecar's previous mode.

33. **Lint/test-cell candidates from the metal-asr review round (2026-08-17).**
    - `[hot_path]` region contracts are blind across `invoke`d function-pointer seams (the
      four new GPU hooks) - the PERF026-028 scan cannot traverse them.
    - The tests/REVIEW CMakeLists rule is a pure grep: a model-free cell walking every
      CMakeLists.txt for `modules/dasLLAMA/tests/` basenames.
    - Three `test_metadata.py` cells for site-dasllama: page metadata (title/description/
      OG/Atom), news-region idempotence (regenerate into tmp, byte-compare), and the `dl-*`
      prefix ban.
    - The site dl-* shared-selector parity check (parse both files, intersect selectors,
      assert identical bodies).

34. **ModelSpec unification - the staged README rendering (2026-08-18, remainder).** The
    catalog move SHIPPED: one `ModelSpec` table (`performance/model_specs.das`, re-exported
    by `profile_common`) carries catalog fields + `official` flag/note + provenance +
    companions + parity evidence as data; `llm_catalog` / `official_catalog` /
    `models_provenance` are views, `asr_catalog` specs carry their own provenance,
    `test_parity` runs one generic loop over evidence, and the board pregate
    (`lcpp_bench --parity`) refuses a model whose fixture does not reproduce, stamping
    `parity` into das rows. STAGED BEHIND: the README support-matrix table becomes a
    generated rendering of the table (gen_env_doc pattern; authored arch-prose rides as a
    field). Found while scoping it: the README matrix claims frozen `test_parity.das`
    fixtures for Phi-3.5, Mistral-Medium-3.5 and Gemma-4-31B that do not exist in the
    tree - the generation arc starts by reconciling those rows (re-mint or re-word).

35. **`@exact_size` - DONE as a lint contract, not a runtime mode (2026-08-18).** The
    declaration-site annotation landed on variables, fields and by-ref parameters (locals gained
    `@` metadata grammar for it); it changes nothing at runtime - PERF032 holds every
    `resize`/`resize_no_init` on an annotated array to a `reserve`/`ensure_capacity` earlier in
    the same function, helpers like `reserve_resize`/`grow_resize` staying
    transparent. Annotated: the deltanet state pair, `moe_gout`/`moe_eout`, every T-scaled
    `EncoderState` buffer, `VisionImage.rgb`, the k6 scale-split staging local, the ASR requant
    helper parameters, and `embq`/`embs`. The runtime exact-growth mode was judged not doable
    (an argument passed by reference, a copy-initialized variable - the flag has no home).

36. **DONE (2026-08-18) under #35:** the vulkan bake-trim `embq`/`embs` bare resizes in
    `dasllama_gpu_resident.das` were the first PERF032 hits - now `reserve_resize`.

38. **Large-tier parity fixtures have no CI lane (2026-08-18; narrowed).** The official
    set's evidence is now exercised by every board sweep (the parity pregate - the de facto
    liveness lane), and the invariants test pins official => evidence. What remains
    CI-blind: the non-official large-tier fixtures (the kq trios, the 26B Q8, the
    plain-stem 35B, Coder-Next) still run only under `DASLLAMA_PARITY_FULL` on dev boxes.
    Decide whether a nightly PARITY_FULL job on a model-stocked runner is worth standing up
    for that residue.

39. **The ASR reference receipt collapses a clip ladder to one argv (2026-08-18).** Reference
    ASR tools take one clip per invocation, and `gen_bench_records.das` stores only the LAST
    clip's command line ("they differ only in -f"), so the site renders hp0x2's receipt under
    every clip row of that run - a reader reproducing jfk gets the hp0x2 number. Fix is a
    per-clip `cmd` (schema addition) or a receipt template with the `-f` slot marked; the das
    rows are unaffected (one process serves the whole ladder).

41. **`add_user_audio` (samples in) serves the whisper-class `AudioTower` families only - the
    qwen3a conformer (Qwen3-Omni) has no chat splice, and gemma4a hears only through the
    pre-encoded rows seam (`add_user_audio_rows` off an `AudioEmbedder`).** Surfaced by the omni showcase test (the
    vision arc): `add_user_audio_`/`create_chat_(model, tower)` ride `AudioTower`
    (qwen2a/ultravox/voxtral); `load_audio_tower` reads the legacy `clip.projector_type` key
    the dual-tower Omni mmproj does not carry, and the qwen3a conformer is a different type
    (`Qwen3aTower`) served through the ASR route. Done = an audio-encoder seam the chat layer
    can hold for either type (the `VisionEmbedder` union pattern), `add_user_audio_` routed
    by family, and the Omni showcase upgraded to the one-session three-modality form.
    OWNED BY the qwen3vl arc (`qwen3vl_plan.md` sec.Arc followups) - it lands there, not here.

42. **The CPU decoder prefill chain carries no `[hot_path]` region entry, so its mid-runtime
    loops ride uncovered by the perf-lint contracts.** Surfaced by the qwen3vl review round:
    the region-entry rule now names the CPU decoder's `forward_*` entries as region entries,
    but annotating them (`forward_prefill_body` / `forward_prefill_embd` / `generate_`) arms
    the allocation contracts down a large existing call graph - a lint-burn-down of its own,
    not a ride-along on a feature arc. Done = `[hot_path]` (or the narrower contracts) on the
    CPU decoder entries with the findings triaged, covering the mrope/deepstack loops
    (`build_rope_tabs_imrope`/`_mrope`, `mrope_span_positions`, `ds_add_slice`,
    `prefill_rope_tables`, `eval_embd_span_mrope_`) the vision arc added.

43. **The tier-1 tower gates (test_qwen3v, test_qwen25v, and the gemma siblings) silently
    serve a prepared `.dlim` beside the mmproj, bypassing the gguf load path they claim.**
    Surfaced by the qwen3vl TDD round: dropping the conv-pair fold left both qwen tier-1
    gates bit-identically green on a box holding the prepared images; the same mutation reds
    at 10.1 under `DASLLAMA_IMAGE=0`. No in-process lever exists (`g_env_engine` loads once
    at context init, immutably - by design). Done = a `DASLLAMA_IMAGE=0` leg (runner or
    per-file env plumbing) or a cold-mint arm in the tier-1 gates, so a loader mutation reds
    on any box.

44. **The qwen25v (Qwen2.5-Omni/VL window ViT) portable-CPU encode - the board's `img:enc` row,
    the clip encoder stage of the patched `llama-mtmd-cli` run on the reference side - reads
    0.29 of the clean-cpu reference on the M5 Max and 0.49 on the M4 Pro (release 16 board: 9108
    / 5924 ms against 2619 / 2885), while the same f32 GEMMs through Accelerate's sgemm read
    2.84 / 1.36 of the stock reference's `img:enc` and the Metal tower 1.11 / 0.99 - the tower
    has no served CPU lane, only the exact f32 one.** The exact-only
    ruling (`ARCHITECTURE_MEDIA_VISION.md#vision-charters`, the qwen25v charter: a per-32-block activation requant cannot represent the
    tower's outlier rows; a q8q8 lane measured 2.0 x rms where a deleted layer measures less)
    is LIFTED as a serving rule: the exact f32 lane stays as the REFERENCE lane the tier-1 gate
    holds every served lane against, and a served CPU lane is open work. The candidates, in
    cost order: a bf16/f16 WEIGHT lane on the portable GEMMs (half the weight bandwidth, f32
    accumulate, no activation quant - the outlier rows stay intact; `dot_bf16` and the bf16
    widen path exist), then outlier-aware activation quant (SmoothQuant-style per-channel
    folds baked at stage - a calibration set and its own gate design). Not scheduled. Done =
    a served lane on the Omni-3B encode with a poison-discriminating tier-1 gate against the
    exact lane, and the board's cpu row reading it.

45. **RESOLVED (2026-08-30, the release-remint arc) - the fixture/assert sync is a
    `modules/dasMetal/REVIEW.das` cell.** `check_fail_closed_sync` walks
    `tests/msl/_fail_closed/*.das` and the `check_rejects` calls both directions; either
    drift is a finding (negative-controlled both ways at landing). The module's REVIEW.das
    already existed (the RP law) by the time this landed.

46. **The `// clock: control` marker (dasllama REVIEW.md's ad-hoc-profiling split) has no
    mechanical check.** Done = a `REVIEW.das` cell or lint: every `ref_time_ticks()` /
    `get_time_usec()` occurrence under `dasllama/` whose line carries neither a print of the
    elapsed interval nor the literal `// clock: control` is a finding; the four marked sites
    (`dasllama_prefix.das` x2, `dasllama_image.das`, plus the harness ramp probe) are the
    fixture.

47. **`REVIEW.das` run with a cwd outside the repo root reports OK with zero findings even
    when its checks should fire** (observed 2026-08-24 from a detached git worktree: the
    root-guard `fexist` passes there, the folder walk silently returns nothing). A gate that
    looks green off-root is a hazard for worktree-based auditors. Done = the walk either
    resolves against the repo root explicitly or the run REFUSES (exit 2) when the walk
    yields zero files - an empty scan is never a pass.

50. **`float_a_ok` licenses the whole kernel, so the float-A gate is disarmed on twin-stamped
    templates.** `ctx.float_a_ok` is one per-emit bool; a `[metal_kernel(float_a_ok=true)]`
    on a template method covers every stamp - including the `XT = float16` twins the gate
    exists to protect (a half family regressing to an f32 panel compiles clean). Nine of the
    ten production license sites sit on such templates, and the q8b form (no half twin by
    construction) FORCES the blanket switch onto any kernel that carries it. Done = make the
    license a property of the call (a call-site argument the emitter reads beside m/n/sgs, or
    a distinct builtin spelling for deliberate f32 forms) and exempt q8b by construction;
    the float-A gate's arms (`test_float_a_gate` in
    `uncategorized_persistent_heap_stack_524288.das`) then split per-stamp.

51. **`pool_release` cannot enforce its own postcondition - the handle survives the release.**
    The reviewer's point stands: after a release the caller still holds the pointer, and a
    double-release pushes a live buffer into the free list twice (two later frees of one
    buffer; the new null-guard cannot see it). The suggested in-place fix is a das no-op -
    `var buf : MetalBuffer?` is a by-value pointer copy, so nulling it never reaches the
    caller (the LINT023 class). Done = the signature becomes `var buf : MetalBuffer?&` and
    the body nulls after the push, with every call site audited for lvalue-ness in the same
    change - an API pass over das_metal_boost, not a babysit patch.

52. **`build_image`'s staging plane-group arm deletes nested fields unguarded** - the
    `image_planes` arm frees with `if (consume)` alone while its top-level and `image_map`
    siblings guard on `lock_count(field) == 0`. Unreachable today: `AudioTowerPlanes` embeds
    only in the mint-side staging structs (`Qwen3aStaging.core`, `WhisperStaging.enc`),
    which are always fresh-built and never parse targets, so no borrowed view can reach the
    arm. Done = the arm carries the same `lock_count` guard as its siblings, added when that
    arm is next touched for real work.

53. **RESOLVED (2026-08-28) - the MoE tensor twins ride one scaffold template.**
    `template_struct_instance` learned template CHAINS (a template deriving a template; the
    instance reifies the whole chain in one pass), and `MetalMoeMulMmKqTensorBase` now
    carries the shared shell with k45/k6/q51/mx4 deriving - kernel, PSO and global names all
    unchanged, the MSL audit read statement-identical (scoping, a folded pointer alias, and
    mx4's x/y renumber to the scaffold's 3/4). q8 stays its own template: its body IS the
    tuned `tmm2d_q8u_f32` helper, a different mechanism, not a copy. Original entry:
    five hand-split copies of one scaffold -
    `MetalMoeMulMmQ8/K45/K6/Mx4/Q51TensorT` share the expert prologue, the `while (work < 256u)`
    staging shell, the barrier pair, and the `tmm2d_tg_begin/step/store` epilogue verbatim,
    diverging only on the weight-format decode block and its buffer views
    (`REVIEW_GPU_KERNEL_CLASSES.md`: "kernel twins stamp one `class template`, whatever the
    stamp axis is"; the q5_1 twin made the count five). Done = one base class template
    carrying the scaffold with the decode behind an abstract method spliced flat at emission -
    the `MetalMoeMulMmBase` pattern - with every format's bit-exact gate green and the MSL of
    the pre-existing four stamps unchanged.

54. **The hardware probe stamps `remote_desktop` on daemon presence, not session activity.**
    The stored-run ban means an ACTIVE remote-desktop session (its encoder load taints the
    measurement); a dormant autostart daemon is harmless, yet the probe stamps its name,
    which is why 47 historical m1/zen2 rows read `parsec` and were hand-corrected to `off`
    (dormant by the box discipline). Done = the probe stamps `off` unless a session is live
    (a connected-client check per product), with the value naming the product only then.

56. **Four servable capabilities have no board cell.** The canary Q8_0 decoder lane, the
    canary Metal FastConformer tower, the gemma4a/qwen3a chat-decoder Metal rail, and the
    qwen25v Metal tower shipped cell-less; `gen_bench_records.das`'s
    `is_metal_served_family` still keys on Whisper alone, and `records/m1.json` /
    `records/m4.json` still carry canary rows pinning the retired
    `canary-qwen-2.5b-decoder-f16.gguf`. Done = metal-ASR rows spawn for the four (minted at
    the arc-end re-mint on the b10659 ref pin, fresh tune manifest), and the stale m1/m4
    canary rows re-mint or retire.

57. **RESOLVED (2026-08-30, verified no-work) - the Plane `length` overloads already return
    `int64`.** `dasllama_plane.das` sec.108-112: `def length(pl : PlaneF) : int64 => pl.n`
    (all five Plane types), so `uint64(length(t.blob) * 4l)` is int64 arithmetic end to end
    and no plane caps at 2^31. The ledger entry's premise ("return `int`") was wrong when
    written; the das-array staging twins cannot exceed 2^31 elements by the array limit.

58. **Per-entry kernel-identity hashes in llvm_tune - the fine invalidation the release
    split trades away.** With tune sidecars scoped to `DASLLAMA_RELEASE` (bumped only on a
    declared release), a kernel changed mid-release keeps its stale sidecar winner - accepted
    as perf-only drift (crowns pick among envelope-verified twins; races re-verify at mint).
    The principled hardening: each sidecar kernel entry carries its kernel's identity hash
    (the per-function AOT semantic hash the JIT dll cache already folds - in-tree precedent),
    and a mismatching entry alone re-races or falls back while the rest of the sidecar stays
    valid. A generic llvm_tune feature, useful beyond dasLLAMA. Done = entry-level staleness
    by kernel hash, the release scope untouched, and the refusal-reason rail naming
    "kernel-hash" beside the existing reasons.

59. **daslang's AST serializer could restore function-typed globals by name - retiring the
    boot-restore class outright.** A serialized exe restores globals as data, so function
    values arrive null; today every module carrying `var g_x = @@fn` declaration defaults
    owes a boot-restore `[init]` (the REVIEW.das restore check + test_facade.das's test_exe_smoke guard the
    dasLLAMA tree, minted after the vulkan decode-mirror claim shipped crashing every exe
    forward). The root fix is daslang-core: serialize a function value as its mangled name
    and re-resolve at restore - the whole hazard class disappears language-wide, and the
    restore inits + the gate collapse to history. das-core scope, its own arc.

60. **Crowned-lane strict parity: decide whether the tensor twins owe token-exactness, or
    the strict gates own the simdgroup lane only.** The release re-mint armed the box's
    crowns in the test suites for the first time in a while (the pre-remint sidecar was
    stale, so the crown-consuming gates had been silently measuring fallback), and two
    strict cells crossed their bars under crowned kernels: whisper's cross-lane
    token-identity (attn_qkmm - 10/25 flips on jfk) and gemma4uv's tier-1 rung (mulmm_bf16 -
    6e-05 past a scale-relative bar on one canvas). Both cells now pin the simdgroup lane
    via `pin_metal_tensor_crowns` (dasllama_common - a latch `apply_box_profile_runtime`
    respects, since every load re-applies profile crowns over a bare setter); the crowned
    lane's serving quality stays covered by the board's parity pregate (word-level). The
    open question: should the tensor twins' race envelope bar be tightened until the strict
    gates pass crowned, or is per-lane gating the honest end state? Also ride-along: the
    trio's crown flags cache at prefill init, so a crown pin needs
    tower+wdec+prefill shutdowns - a single `metal_crown_flags_reset()` seam would retire
    that triple-shutdown incantation.

60b. **Per-variant dispatch witnesses for the crowned word-level cell.** The cell's engage
    witnesses prove tower + wdec service, not WHICH variant served: a garble control on the
    tensor QK body did not move whisper-tiny's transcripts, so tiny's hs=64 attention likely
    never takes that route and the cell gates the crowned PIPELINE, not each twin.
    `metal_kernel_coverage()` rows (the per-kernel dispatch counts) are the per-variant witness - assert
    the expected crowned entries' counts moved, once the cell picks a carrier whose shapes
    actually ready the tensor variants.

57. **Plane types have no `long_length`.** `length(PlaneF)` / `length(PlaneU16)` return
    `int`, so every `uint64(length(t.blob) * 4l)` spelling caps a plane at 2^31 elements
    before the widening - headroom-only today (whisper large-v3's twin is ~632M elements).
    Done = `long_length` overloads in `dasllama_plane` and the buffer-sizing call sites
    moved onto them.

58. **The M5 pass on the IQ4_XS Metal kernels (Boris, 2026-08-30: "we'll ledger M5 pass on
    new kernels for later").** The format's Metal set is correctness-first: `MetalKqGemvIq4xs`,
    the `MetalKqMvIq4xsT` B2/B4 pair, `MetalKqMvB8Iq4xs` and the `IQ4XS` arm of
    `MetalKqMulMmK45T` copy the k4/k6 lane maps with a per-element `iq4_lut` (four packed
    words, select + shift + sign trick) and no measurement behind them; the prefill site takes
    the base mul_mm only - no tensor (`_t`), tall (`_th128`), double-buffered (`_thdb`) or dev-W
    dequant twins, and no MoE GEMV / mul_mm trio for the format. Done = the twins stamped on
    the existing templates, the LUT cost measured against a `constant` table and against a
    byte-pair decode on the M5, and `bench_metal_gemv_kernels` / `bench_metal_kq_mm_lab` rows
    for the format beside k4's. The same gap now covers every format this arc added: `k3`,
    `iq3s`, `iq3xxs`, `iq4nl`, `k2`, `iq2s`, `iq2xs` and `iq2xxs` take the base `mul_mm` at the
    prefill site - no tensor (`_t`), tall (`_th128`), double-buffered (`_thdb`) or dev-W dequant
    twins - and `pf_devw_panel_kq` declines all nine formats outright. Done = the twins stamped
    on the existing templates for whichever formats measure worth it, and that decline list
    shortened to match.

59. **DONE (2026-08-31, the unquirk pass): `--tune-only <family>` re-mints one family into the
    existing sidecar, and the shipped defaults profiles adopt-then-race only the residue.**
    Original ask - partial mint (Boris, 2026-08-30, for after the formats arc): "takes existing mint and
    mints new kernels only. at least in debug-only mode." Today a sidecar missing ANY demanded
    kernel re-tunes the whole scope (the completeness rule), so every new `[tune]` family - one
    per format in this arc - re-mints every application sidecar on the box on its next start,
    minutes each (the format recipe's step 4 gate), and the same rule keeps a stub-era
    `"reference"` pin alive after the emitter lands (item 134). The partial mint keeps the
    existing entries and races only the families the sidecar lacks (or names as reference),
    validating the merged file as one. Debug-only is the acceptable first form: a
    `DAS_TUNE_PARTIAL=1` (or `--tune-partial`) rail that the auto policy does not take, so a
    shipped box still mints whole. Done = the rail exists, a fresh family on a minted box
    costs one family's race, and the tuner's status line names the partial mint as such.

60. **Retroactive llama.cpp CPU-kernel audit for the arc's earlier formats (Boris,
    2026-08-30: "lets make sure we do for all new CPU kernels, and if we skipped for previous
    ones - lets ledger towards the end of this arc").** The IQ3_S CPU arm is the first written
    against llama.cpp's arch kernel (signs-on-activation, sllv index compose, scalar grid
    loads beating hardware gather); IQ4_XS and Q3_K were written from the disk format alone.
    Toward the end of the arc: read the reference exe's vec-dot and the reference exe's vec-dot
    (x86 + arm), list every technique ours does not measure, land the missing ones as
    `[tune_perm]` spellings and let the probe judge. Done = the PR body naming what was raced and
    what won, beside the existing bench rows.

61. **Grid-format CPU decode: the panel round trip, one shared cost (kernel-level 0.43x-0.91x).**
    Measured 2026-09-01 at one thread, m=4096 k=14336 (`benchmarks/matmul/kq_kernel_bench.das` vs
    the reference exe's `test-backend-ops perf`): iq3s 11406 us vs 10340 (0.91x), iq3xxs 11578 vs
    6590 (0.57x), iq2s 11732 vs 5074 (0.43x), iq2xs 11490 vs 5386 (0.47x), iq2xxs 11061 vs 5124
    (0.46x) - all five at 48-51 ns per superblock against k4/k2's 8.6-8.8, a flat cost independent
    of the format. Every one of the five gathers ends each decoded dword with a 4-byte store into the
    alloca panel and the dot reloads 32 bytes spanning eight such stores - a wide load over narrow
    stores, which x86 does not forward; llama.cpp composes grid words into registers on both
    arches. Signs-on-activation does NOT port to our 8-rows-per-vector
    layout (llama.cpp's own arm64 arms sign the weights for the same reason). The spellings, in
    order: `gather="reg"` (group-major compose, insertelement per row, no panel), `psign="mask"` (a
    vector sign mask replacing GPR sign math + abs), a `vpdpbssd` seat for AVX-VNNI-INT8 hosts, a
    repack-baked parity sign byte. Done = each of the five at or past the reference row at one thread,
    crowned by the probe.
    2026-09-01: `gather="reg"` measured 1.85x SLOWER (insertelement chains, 5x the code) and was
    dropped; `sign="vec"` landed for iq3s (7732 us = 1.34x the reference) and iq2s (7076 us =
    0.72x). Then all five: the sign column synthesized from the 7-bit codes (parity = the 8th bit,
    no plane change), the iq2 formats' u64 grid pair as one load, and the knob collapsed into the
    one gemv path (the tuner races the tile, where a gemv-only spelling ties). Kernel-level, one
    thread: iq3s 1.37x, iq2s 0.98x, iq2xxs 0.98x, iq2xs 0.86x, iq3xxs 0.83x of the reference.
    Open residue: the per-dword qs byte loads of iq2xs/iq3xxs.
    2026-09-01, ARM: the sdot lattice's decode composes row PAIRS straight from the grid words (two
    rows x 8 weights per vector, one u64 grid entry per iq2 row, the ksigns formats signed by a +-1
    table row per 7-bit code, iq3s/iq2s by the mask off the plane's sign column) - M1 one thread:
    iq2xs 1.24x, iq2xxs 1.20x, iq3xxs 1.36x, iq2s 1.51x, iq3s 1.15x, all five ahead. x86 is untouched
    (zen2 v3: iq3s 1.36x, iq2xs 1.13x, iq2xxs 1.04x, iq2s 1.01x, iq3xxs 1.00x) - its residue stays
    the qs byte loads; the M1 lesson: 3 loads against 4 NEON ops per cycle - count both.
    2026-09-01, x86: the same row-group form measured 1.2-1.5x SLOWER than the panel on zen2 (iq2xs
    4646 -> 6785 us; llama.cpp's AVX2 insert form does 5320 there) - killed for x86, kept for the sdot
    lattice; zen4's 0.77-0.88x waits on a port profile.

62. **IQ3_S Metal decode: the ~140 GB/s compose ceiling (tg 0.95x).** Eight GEMV forms raced
    at n=2048 d=8192 - gather placement x3, gather deleted, signs deleted, llama.cpp's exact
    1-lane-per-block geometry, row width, f4 magnitude slab - all land in 127-141 GB/s while
    k4 does 204 and k6 287 in the same harness; the 9-bit-index + per-nibble-sign compose is
    the cost, not any one instruction class (deleting the gather OR the signs moves it under
    10%). The f4 slab ships (+9%, tg128 0.82x -> 0.95x same-run). Candidates beyond kernel
    shape: emitted-MSL diffs vs llama.cpp's compiled kernel (half math, function constants),
    or fusing the sign flip into the staged slab per SITE via a second indexed table. Done =
    a form that clears 180 GB/s in the dispatch-loop probe (the format recipe's Metal step), or a note
    proving the ceiling is shared by llama.cpp's own kernel when isolated the same way.

63. **Reasoning-trace length under quantization: a rollback-and-ban sampler feature (Boris,
    2026-09-01).** Quantization noise raises the entropy of a reasoning model's intermediate steps,
    and a model trained to self-verify treats its own noisier steps as suspect - the "wait, let me
    recheck" branch fires more often and each firing adds a hundred tokens. The remedy in the field:
    detect the reconsideration n-grams (", but wait", "Wait,", "Hmm,", "Actually," - a table of a few
    dozen phrases) after they are emitted, rewind the KV cache to the position before the phrase and
    resample with the phrase's first tokens banned. The trigger is multi-token, so a per-token logit
    bias cannot express it; the rewind is what makes it exact. Ours: the decode loop owns the position
    counter, so the rewind is "n_past back k, drop k cache rows" plus a phrase table and a ban list in
    the sampler; expose it as a server/CLI knob. Done = the knob, a test that a forced ", but wait"
    stream rewinds and continues, and a before/after token count on a 27B reasoning prompt.
    2026-09-01 research: the phrase-level rollback is what
    Antislop does and costs 69-96% of throughput; the cheap form that the two 2026 papers measure is a
    SINGLE-TOKEN logit penalty on the reconsideration tokens ("wait", "but", "alternatively") at
    12-51% shorter traces with equal or better accuracy - build that first, the rollback only if the
    single-token penalty measures short.

64. **Qwen 3.8 thinking control: expose quick / normal / high (Boris, 2026-09-01).** The model's one
    first-party knob is `reasoning_effort` with exactly three legal values - `xhigh` (default),
    `medium`, `low` - which the chat template turns into one system-prompt sentence (`medium` injects
    nothing; anything else, OpenAI's usual `high` included, raises in the template). No budget exists in
    the model; `<think>` and `</think>` are single vocab tokens (248068 / 248069), so an early stop is a
    one-token force. What our stack lacks: a `dasllama_arch_qwen38.das`
    (the GGUF spec exists), the template's `<think>` prefill in `chatml_chat`, and the server drops
    `reasoning_effort`. The three levers, in order: (1) map quick/normal/high -> low/medium/xhigh in the
    template's effort sentence and accept `reasoning_effort` in the server (translate `high` to `xhigh`
    instead of raising); (2) a reasoning token budget in `SamplingParams` that forces `</think>` - the
    counter must see the PROMPT-side `<think>` (the template opens the block), so prefill tokens pass
    through the sampler's state; (3) the single-token reconsideration penalty of entry 63. Nobody
    publishes what the effort levels cost; measure our three rungs on the 27B before naming them.

65. **An in-process image-off seam for facade-knob test cells.** A cell whose subject is a
    facade lane knob (`load_asr_model` under `set_asr_tower_fp32`) must keep the facade
    loader, and on a cold box that load BAKES the pinned lane's `.dlim` and GC-purges the
    serving lane's flavor (`dlim_gc_stale`) - the class that broke `test_audio_embedder`
    once already. The tests checklist ledgers the residue; the fix is an in-process
    equivalent of `DASLLAMA_IMAGE=0` (`g_env_engine.image` is a `let` read at load), so such
    cells can run image-free instead of risking the purge.

66. **x86 hybrid core detection for the lane policy.** `get_num_perf_cores` / `is_slow_tier_compute`
    are Apple-only (`job_que.cpp`), so `dasllama_jobque_threads_cap` applies its split - every core
    for prefill, perf cores for the decode lanes - on darwin alone. A hybrid Intel client (12th-15th
    gen) runs its E-cores as decode team lanes and the join waits on their last chunk; prefill is
    fine there (homogeneous ISA, extra compute). Detection is small: Linux counts
    `/sys/devices/cpu_core/cpus` against `/sys/devices/cpu_atom/cpus` (hybrid Intel, kernel 5.13+),
    Windows reads `EfficiencyClass` from `GetLogicalProcessorInformationEx(RelationProcessorCore)`;
    the darwin branch then applies unchanged. No EC2 instance has such a part (server Xeons only);
    a Hetzner EX44 (i5-13500, 6P+8E) or EX101 (i9-13900) rents by the hour for the check.

67. **Per-format decode lane cap on SMT x86.** Figures: `benchmarks/matmul/kq_kernel_bench.das`
    (`--team --d 32768 --ntok 0 --base-align 4096`, DAS_JOBQUE_THREADS as stated) against `test-backend-ops perf`
    at m=32768/16t on the same box. zen4 (8 cores x 2 SMT) at the engine's decode shape (d=32768, DRAM-streamed): the light formats gain at one lane per core - iq4xs 3116 -> 3004 us,
    iq4nl 3049 -> 2946, q8s16 6339 -> 6120, k4 3169 -> 2891 - while the lattice grids halve without
    the SMT lanes (iq2xs 1412 -> 2714) and k5 does not move. Two siblings split one core's issue
    width on a kernel that is not ALU-bound; the reference streams the same bytes at 84-91 GB/s
    where ours sit at 79-82 with every lane busy. The darwin policy (`dasllama_jobque_threads_cap`:
    every core for prefill, perf cores for decode) is the right shape but one global cap; here it
    has to be per family: the tuner races the gemv seat at physical-core lanes beside the all-lane
    race it already runs, stores `decode_lanes` per family in the sidecar, and `matmul_chunks_gemv`
    applies the format's cap (its callers know the tensor's KqFmt). Ruled 2026-09-01: zen4's iq4xs
    0.92 / iq4nl 0.94 / k5 0.93-0.97 are accepted as they stand; pinned affinity is normally the
    faster arrangement and this may be the one case it is not - decide with a second SMT box in hand.

68. **iq2xs on arm-i8mm reads 0.90 one-thread / 0.95 at the engine shape - the format's true ARM standing,
    not a regression.** Figures: `benchmarks/matmul/kq_kernel_bench.das` (1T default shape; `--team --d 32768`
    at 10 lanes) against `test-backend-ops perf` on the same M4 Pro. An earlier mid-arc table read 1.46 (1530 us at 10 lanes), but neither today's emitter
    nor that commit's own `dasllama/` sources reproduce it on the same box (both measure ~2350; binary, bench
    and reference identical) - the old figure was an artifact of that session. The decode form is settled: the
    row-group form beats the panel on ARM for every grid format at both shapes (iq2xs panel 3885 vs rows 2365
    at 10 lanes), so the sdot gate is already right. What would actually lift iq2xs on ARM is a cheaper 9-bit
    index path in the row form (its u16 word costs two column-byte reads per site where iq2xxs reads one), or
    an ARM analog of the x86 symbol lattice over SMMLA - both open kernel work, not a gate flip.

69. **A class profile can carry winners a class member cannot run.** `tune_native_target().klass` puts every
    AVX512VNNI+BW host in `x86-vnni512`, and that class's shipped profile now carries `grid_vbmi`
    winners minted on zen4 (which has VBMI). On a member without VBMI (Cascade Lake, Ice Lake-SP
    predecessors), adoption marks the profile complete - nothing races - and every vbmi entry
    declines at stamp time to its `fallback=` chain, silently costing those boxes the grid formats'
    best seats. Two candidate fixes, unbuilt: split a `x86-vbmi512` class above `x86-vnni512` in
    `tune_target` / `tune_class_chain` (a re-mint renames the profile), or make `profile_try_adopt`
    race any family whose adopted winner names a perm `tune_requires_ok` rejects locally (general,
    no rename, needs the suffix -> requires mapping surfaced to the adopt layer). The woodpecker
    round raised the Cascade Lake case.

70. **Two FFTs in the tree: `dasllama_audio.das` carries its own power-of-two FFT
    (`build_fft_plan` / `fft_pow2_run` / `build_dft_twiddles`, the mel front end's kernel) while
    `modules/dasMinfft` binds a general FFT/DCT library.** The TTS path added a third shape - the
    N=20 STFT/ISTFT of the iSTFTNet generator, a direct 11-bin sum where a transform library
    buys nothing. Done = one decision: either the mel front end moves onto dasMinfft (racing the
    hand-rolled plan on the whisper 400-point and parakeet 512-point mels - the in-tree FFT was
    written to be bit-close to the reference, so the seam gates must stay green) or the ledger
    records why the mel kernel keeps its own (JIT-inlined, plan-cached, no module dependency on
    the CPU-only build) and the direct N=20 sum stays where it is.

71. **LINT candidate (approved 2026-09-02): a local container with no `inscope`, `delete`, or
    move-out in a `persistent_heap` program.** daslang frees a local container only under
    `var inscope`, an explicit `delete`, or a move-out; a plain `var a : array<T>` / `let a <- f()`
    / `var s = StructWithArrays()` is a per-call leak on the persistent heap. The TTS path carried
    155 of them: one synthesis allocates hundreds of MB of activations, Kitten mini grew ~1 GB per
    sentence, and the OS killed the 200-sentence rig at sentence 175. PERF030 (move-assign onto a
    live variable) covers none of these shapes. Done = a `daslib/perf_lint.das` rule that arms
    only when the program declares `options persistent_heap` (the linear heap is bulk-reset, so
    one-shot scripts are exempt) and `force_inscope_pod` is off; fires on a heap-carrying local
    (array, table, struct/tuple/variant holding one; strings excluded) declared without `inscope`
    when no path in its scope deletes it or moves it out (`return <- x`, `y <- x`, an `emplace` /
    move-`push`, a `<-` into a field); the fix text spells `var inscope x <- f()` for the `let`
    form (`let inscope` is rejected for containers) and keeps annotations after the keyword
    (`var inscope @exact_size y`). The error text stands alone: the leak, the three fixes, the
    exemption. Rig for the negative control: `heap_bytes_allocated()` per iteration, flat vs
    growing.

72. **One instrumentation rail (Boris, 2026-09-02): the jobque markers; every other timing
    accumulator in `dasllama/` is a defect, and building another timing rig is counterproductive.**
    dasLLAMA carries three sanctioned rails - the `jobque_profile` markers (`trace_tag` /
    `trace_marker`, `JOBQUE_PROFILING`-compiled, `utils/jobque-timeline` with per-category stats),
    the `prof_add` / `forward_profile_*` decode buckets (197 sites in 17 files) and the
    `asr_prof_add` encode buckets (147 sites in 12 files, the TTS generator's `tts.gen.*` among
    them) - and `REVIEW.md`'s clock rule plus `ARCHITECTURE_MEASUREMENT.md#sanctioned-instrumentation-rails` name all
    three, which is how the second and third were built without anyone noticing. Done, as its own
    PR: (1) every `prof_add` / `asr_prof_add` site becomes a marker category (a `TRACE_TAG_*` block
    per family beside the ASR ones); (2) the consumers of the bucket tables - the `PROF` rows in
    `harness/asr_stage_probe.das`, `q3omni_bench.das`, `qwen_encode_split_probe.das`, `asr_prof_ms`
    in the ASR store reader, `forward_profile_report` - read an aggregator over the saved
    `jobque_profile` trace that prints the same bucket table; (3) the two rule passages drop the
    retired rails and state the deliverable carve-out: a per-request wall the API returns
    (`TtsTimings`, the server's timings line) is a deliverable, not instrumentation.
    Lint candidate, the mechanical form of the clock rule that is prose today:
    a `dasllama/` file that adds a clock read (`ref_time_ticks` / `get_time_usec`) whose value
    reaches a log, an accumulator table or a struct field, outside a `// clock: control` mark, a
    cold load / bake / map log, or a marker call.

73. **`REVIEW.das` gates for four `REVIEW_TTS.md` rules (the dragon's census, 2026-09-02).**
    Each is decidable from tree state alone, so each retires its prose rule once it lands in
    `modules/dasLLAMA/REVIEW.das`: (1) every function reachable from `styletts2_synthesize`
    through the TTS files carries `[hot_path]` - a call-graph walk; (2) every rows kernel in
    `dasllama/dasllama_tts_blocks.das` has a cell naming it in `tests/test_tts_blocks.das` -
    list A equals list B; (3) a `set_*_q8` call in a function with no `defer` reaching the
    matching `reset_*_q8` - one grep-shaped cell that retires `REVIEW_AUDIO.md`'s twin rule
    with it; (4) no family BEHAVIOR in `dasllama/dasllama_tts_blocks.das` or
    `dasllama/dasllama_styletts2.das` - a family-keyed branch outside the carrier's reader
    (`stage_family_data`), a tensor quirk, a symbol or token rule; the family data records and
    the reader that fills them are the shared carrier's by `REVIEW_TTS.md` - `REVIEW.das`
    already runs `check_family_seams` for the audio and vision carriers, so a third
    registration with the reader exempted is the gate. Lint note from the same round: PERF026's remedy text advertises
    `@scratch` generically, but the mark is inert on a `var inscope @scratch` LOCAL (eight TTS
    findings sat on locals already carrying it) - the message should say "move it to a reused
    field", or the rule should honor a scope-lifetime local it can prove.

74. **TTS quality past the surpass program's first round.** The rig on the corrected scoring
    reads kitten-nano 3.23% / kitten-mini 2.77% / kokoro 2.73% WER against the reference
    front end's 4.50 / 4.09 / 3.32, heteronyms 32/38 against 24, kokoro's OOV category under
    the espeak arm's own (9.73 <= 10.90). Owed: (1) kitten-nano's OOV category sits one word
    over the espeak arm's 8.56 (8.95) - what remains is the transcriber spelling correct
    speech its own way (sirsha, kiva, dun leary, wynne, cerne, the American spelling of
    "anaesthesiologists"), so the fix is a scorer that folds spelling variants of one
    pronunciation, not more lexicon; (2) letters and acronyms (single letters, ALL-CAPS runs,
    GHz-class alphanumerics) have no fixture category - mint sentences with expected spoken
    forms into `tests/_tts_fixtures/g2p_corpus.json` through `harness/mint_tts_g2p_fixture.py`,
    then measure; (3) the tagger's four heteronym misses (dove VBD, invalid NN, moped JJ, the
    infinitive "entrance" after "to") - `harness/train_postag.py` retrained with silver prose
    sampled around those words, or a rule where the context decides; (4) two annotation
    spellings (object, subject with a different reduced vowel than the gold entry) stay as
    scorer notation; (5) the year 1776 reads "one thousand seven hundred seventy-six" on every
    arm - the pre-1900 year convention is a normalizer choice to make with a rig delta.

75. **The dasllama-server web page: the TTS route and the numbers.** `utils/dasllama-server`'s
    page does not yet show the `/v1/audio/speech` route, the three models, the q8 serving
    default, or the receipts above; its own PR, after this arc merges.

76. **The TTS teaching surface (Boris, 2026-09-02: "followup").** The facade's public defs
    (`load_tts_model`, `synthesize`, `synthesize_stream`, `caps`, `write_wav`) have no tutorial
    under `tutorials/dasLLAMA/` and no `utils/dasllama-server` speech demo; the module's TAUGHT
    duty is owed by both, in one PR with row 75.

77. **The TTS board cell (Boris, 2026-09-02: "ledger").** `REVIEW_MEASUREMENT.md` asks a new
    servable capability for its cell in the same change; the speech route landed with the rig's
    RTF receipts and no board row. Owed: a TTS leg of
    `performance/gen_bench_records.das` (or a `benchmarks/lcpp_bench.das` cell with its
    `PROFILE.md` section) reporting RTF per model on the q8 lane, minted with row 72's one
    timing rail.

78. **The three rows-kernel constants were reasoned, not swept.** `ROWS_STACK_BYTES` (4 MB, the
    stacked int8 chunk sized under the M1 Max per-cluster L2 beside the weight stream),
    `ROWS_OVERSPLIT` (2 row-block chunks per lane, so the taps' ragged ends balance) and
    `CONV_IM2COL_ROWS` (1024, the channel-major reference conv's im2col block) in
    `dasllama/dasllama_tts_blocks.das` never had an interleaved A/B. A `[tune_perm]` over
    {1,2,4} x {1,2,4,8 MB} on kokoro is about fifteen minutes; the im2col block is the
    reference lane's and carries no perf duty.

79. **Chunking on the token budget, the reference's design.** `tts_chunks` is the KittenTTS
    port: a 400-character budget measured on raw text before the front end, then a hard split
    of a whitespace-free run. Kokoro packs on the PHONEME string after spaces and punctuation
    are inserted - greedy to 510 with a punctuation-priority waterfall (sentence end, then
    clause, then comma) and a hard break as the fallback - so ordinary punctuation-dense text
    never reaches the encoder's truncation. Owed: the chunker moves behind the front end and
    packs token ids with the waterfall; the encoder's truncate-and-log stays the last resort.
    Both references measured in the review round.

80. **`das_get_architecture_name` on MSVC ARM64 (Boris, 2026-09-02: "no", ledger).**
    `src/builtin/module_builtin_runtime.cpp` tests `__aarch64__` alone, so a Windows-on-ARM
    build reports `unknown`; the JIT's aarch64 lowering, the NEON kernels and the tune box
    identity all key on that name and stay off there. One line (`|| defined(_M_ARM64)`) is a
    platform enablement of three subsystems on a target no CI lane builds, so it lands with
    that lane, not before.

81. **Review-round remainders the arc did not take (Boris, 2026-09-02: "ledger").** (1)
    kitten's tail trim (`TRIM_TAIL`, 5000 samples) runs per chunk, as the reference runs it per
    `generate` call - a listening-test item, since a chunked paragraph loses 208 ms per chunk;
    (2) `st2_bind` runs at three call sites instead of a post-bind hook in `parse_image`, so a
    fourth `load_image` path would get an unbound carrier that dies at the first GEMM; (4) the
    server caps `input` at 4096 characters but nothing caps the normalized length or the chunk
    count, and normalization expands numbers and currency about tenfold; (5)
    `tests/jit_tests/intrinsics.das` keeps its exp2/log2/pow JIT-vs-interpreter comparisons
    commented out - on aarch64 float vectors they now hold, and enabling them there would put
    the rail's contract in a file per-PR CI runs; (6) `mW` and `MW` collapse under the
    normalizer's lowercased unit lookup (Boris: keep megawatts) - a case-aware split is the
    refinement; (7) `g2p_phonemize` fed un-normalized text drops a bare decimal ("3.5 files"
    loses the number: `is_number_word` accepts it, `get_number` refuses the dot, and the
    fallback finds no letter run) - unreachable through the facade, which normalizes first.

82. **Gates the review-round fixes asked for - ruled 2026-09-03, landed on the post-land
    branch except (5).** (1) LANDED: `REVIEW.das` stamps the image layout closure (every
    `Archive` serializer body, `build_image`, `parse_image`, every `*_prepare` mint) and reds
    when it moves with `IMAGE_VERSION` unmoved - dropping the AdaIN affines' tiled twin needed
    31 -> 32, and only a spuriously red image cell would have said so. (2) LANDED: `REVIEW.das`
    reds a hand-listed `Archive` serializer with two or more field writes and no
    `verify(count_meta_fields(x) == K)`; the five TTS leaves and the tokenizer's were the ones
    without it. (3) LANDED: the split-invariance cell runs the jobque worker limit as a second
    axis, with a witness per axis that it moved the split - `adain_rows` and `attention_rows`
    shape their dispatch through `lanes_for_work(work, 0)` and the head count, which the batch
    lane cap never reaches. (4) LANDED: the tune-profiles test works on a temp copy of
    `llvm_tune_profiles_defaults/`, and `modules/dasLLVM/REVIEW.das` reds a test that writes
    or removes inside a tracked directory. Owed from it: the scanner is not dasLLVM's - a test
    that writes under the tracked tree it lives in bites any folder with checked-in fixtures,
    so it belongs in `dastest/review_gate.das` as `gate_no_tracked_writes(folder, dirs)` with
    the dasLLVM gate becoming one call; and the committed
    `llvm_tune_profiles_defaults/arm-neon.tune-defaults.json` is a run's output that nothing
    reads now - delete it and ignore the directory once its provenance is confirmed. (5) AUDIT-AGENT ITEM, never a code rule (Boris: a
    lint rule does not guess semantics from names): `length(<string>)` used as a character
    count - the chunker counted bytes, over-split em-dash text threefold and let a
    513-character run past a cap of 100. (6) LANDED as a LINT017 extension: `int64(to_int(x))`
    and the other sign combinations, remedy `to_int64(x, false)`; the eight pre-existing sites
    parse in 64 bits now.

83. **Kernel alignment contracts as `requires=` - the residue.** The sweep landed on every
   `[metal_dispatch]` GEMM form: the production mul_mm (`mp % 32, d % 64`), the 32-wide and 64-wide
   GEMM-B forms and their tensor twins (`ka.ndim % 32|64, ka.kdim % 32`), the split-K pair
   (`d % 32, ka.kdim % 32`), beside the two fixed-B mul_mv stripes; the header sentences went.
   Two contracts cannot take the attribute yet: `dasllama_metal_gemm.das`'s `MetalQ8Gemm64`
   ("Requires d % 64 == 0 and a big grid") is the legacy per-op path with a hand-written dispatch
   and no `[metal_dispatch]` seat - it keeps its sentence until that path either dies or gets a
   builder; and the float4-view `% 4` on kernels whose K reaches the builder only as a uniform
   BUFFER (`bk` on the mul_mm) is invisible to a scalar check - a `requires=` on a bound-buffer
   value needs a readback the dispatch must never pay, so that contract stays with the caller.
84. **gemma-26B: small-M prefill and decode attention past ~1k keys.** The context sweep
   dissolved the prefill half of the original item - the halving was the untuned dev rail
   serving no `runtime.metal_tensor` crowns,
   and on tuned kernels ours leads llama.cpp 3124/3965/4551 vs 2809/3037/3175 tok/s at
   256/700/2048 tokens (`lcpp_bench` -jit vs `llama-bench`, M5 Max, the tuned m5 mint;
   direction-grade). Two residuals, same instrument: pp35 reads 611 vs their 721 (the one-tile
   small-M regime of the GEMM ladder), and the plain step drops 11.5% from 35 to 2048 keys where
   theirs drops 6% (`ATTN_CHUNK_ROWS` = 64 keys per threadgroup plus the combine pass; ours still
   leads 110 vs 94 at 2048). Done = the small-M prefill profiled at M = 32/64/128 against their pp
   rows, and the decode attention microbenched at 512/1024/2048/4096 keys against
   `test-backend-ops` FLASH_ATTN_EXT rows.
85. **Dense 27B: the two-row verify streams the weights twice.** Records day (M5, Qwen3.8-27B +
   Q8_0 head, settled, exe-first): our round is 53.9 ms - draft 3 ms, verify 42 ms on a 36.2 ms
   plain step (**1.19x**) - for 1.78 tokens; llama.cpp's round is 54.4 ms on a 39.2 ms step for 1.85
   tokens (their acceptance on their own continuation). Equal rounds, our faster step, so the
   speculative gain reads 1.20x against their 1.34x. The lever is ours alone: a two-row verify
   that streams each weight plane once is ~1.05x a step, worth ~+12% on the dense carrier at the
   same acceptance. The Qwen3.6-27B-MTP in-file head (dev rail, 2026-09-02) is the case where THEIR
   rows come cheap: n_max 3 = 1.61-1.72x while ours lost at depth 3 (1.3-1.8x per extra row), so
   the rows probe at B = 1/2/4 with the per-kernel split (GEMV rail vs the mp-8 / GEMM crossover)
   is the first measurement, then the plain-step gap (28.4 vs 26.7 there) kernel by kernel.
86. **Metal twin crowns keyed by device plus MSL hash, raced lazily.** The binary-mtime staleness
   rule is the wrong key for the tensor twins in both directions: a C++ rebuild that changes no MSL
   wipes them, a `.das` emitter edit that changes the MSL leaves them standing. Step 1 landed with
   the MTP arc - a binary-stale sidecar keeps its `runtime` section, a foreign one applies nothing,
   `metal_decode_init` warns with the magnitude when a profile was declined and no crowns are set,
   and the bench stamps `untuned:` cells. Done (its own PR, ruled) = hash the MSL text at PSO
   compile, keep `(device, hash) -> base | tensor` in the sidecar's runtime section, race a twin on
   its first dispatch when the entry is missing (the mint's `METAL_TWIN` rows are 0.03-0.45 ms
   dispatches, best-of-3 - under a second for the twenty twins), and keep the serving-confirm crown
   (`kq_gemv_iq2xxs_f4`) mint-only with base as the safe side. Never the CPU class defaults: an M4
   is `arm-neon` with no tensor lane.
87. **The speculative round's remaining fat (the MTP arc's S5, ledgered).** The gemma round is
   one queue and one join; what is left: (a) one command buffer per round - draft chain, verify
   and the warm step encoded together (the in-graph argmax makes it possible; today the verify is
   its own buffer, a second commit); (b) the drafter's quant twins raced - Q8_0 serves, BF16 is a
   lever that measured 9-10% slower upstream, whole-head 2-bit collapses acceptance; (c) a compact
   draft vocabulary (98336 of 248320 rows on qwen38 upstream, +5.3% there); (d) the two-tier
   coarse/rerank draft; (e) replay-based rollback of the recurrent state instead of the snapshot
   pair; (f) tight-grid dispatch for the verify grids (launch only the causally valid
   threadgroups). Each is one measured lever on the S3 rail (`lcpp_bench --mtp-ab --prompts
   specbench4 --chat-prompts -n 128 -r 3`), promoted only on a win over the fused round.
88. **MoE verify rows dedup the expert union.** The two-row gemma verify costs 1.45x a step on
   the M5 and 1.51x on the M4 Pro (the round clocks, gemma-4-26B-A4B Q4_K_M, `--ngl 99`,
   SpecBench-4 chat) because the batched expert GEMV streams every (row, slot) plane
   and the shared experts twice; a gathered GEMV over the union of selected experts (the prefill
   bucket kernels at M = 2..9) streams each expert once. The physics that caps depth 2 on every
   MoE carrier measured - Qwen3-30B-A3B at B=2 already pays 1.37x.
89. **Lint: a state-scaled `resize` with no reserve, on an unannotated array (its own PR).**
   PERF032 guards only arrays annotated `@exact_size`; the speculative round's deltanet rollback
   buffers were not, grew from empty with a bare resize to another buffer's `long_length`, and the
   64 MB unreserved-growth guard killed the first CPU speculative step on Qwen3.8-27B (151 MB of
   state) - a runtime failure lint could have named at the diff. Candidate rule: a `resize` /
   `resize_no_init` whose size expression is `long_length(<array>)` / `length(<array>)` or a
   product of one, on a destination with no `reserve` / `ensure_capacity` / `overwrite_resize`
   earlier in the function, is a finding regardless of annotation; the fix text names
   `overwrite_resize`. Authoring: `skills/internal/perf_lint_authoring.md`. Ruled a follow-up PR.
90. **A box where the NextN round loses needs a depth-0 default.** The M4 Pro's Qwen3.8-27B round
   lost at depth 1 (12.7 -> 11.0) while its two-row verify cost 2.06x a step; the two-row k4 tile
   (`kq_mvb2_k4_r2`) turned that into 12.7 -> 13.9 (1.09x, round 1.62x a step), so no box of ours
   loses today. The gap stands: the box knobs `mtp_depth_nextn/assistant` clamp to 1..8, so a box
   whose round loses cannot mint the honest default of no speculation. Done = 0 admitted as "off" on
   both knobs and in `get_mtp_depth()` (the round takes the plain step), and the tuner's confirm
   racing the NextN carrier too (a Qwen vehicle with its `mtp-` head: 0 vs 1, the same 2% margin).
91. **The ruler's in-process CPU greedy dies on Qwen3.8-27B.** `mtp_ruler --ngl 0` renders and
   continues the corpus on the CPU rails for the text control; on the M5 it produced prompt 0's 128
   tokens and died mid prompt 1 (the 686-token prompt) with no exception text, twice. The release exe
   on the same CPU rails serves the same model (the CPU point's das row). Done = reproduce under the
   debugger (`gen_probe.das`-shaped, CPU mode, the summarization prompt), name the site, add its arm.
   Until then the CPU row's control text comes from a `--no-greedy` run (prompts render, no
   continuation) and the das CPU texts of the crashed run stand as printed.
92. **The batch rail has no hybrid-graph arm; a same-slab verify for the qwen35 round would need one.**
   The batch driver (`metal_batch_decode_forward`) runs std attention only - no deltanet layers, no
   2x-wide gated Q - and graph-declines hybrids (the rope_rows decline used to hide that it would
   otherwise serve them with plain attention: maxd 22.5, 47/48 argmax flips on head-less
   Qwen3.8-27B). The "31 ms same-slab two-row step vs the round's 42.5 ms verify" this entry once
   cited was that garbage rail; retracted. The round's own verify path (`acquire_step` with `nrows`,
   the dn tape and gated Q at nrows) is the only two-row verify on qwen35. Done = a per-phase split
   of the round's verify against a plain step on the same rows, to see what beyond the GEMVs the
   two-row step pays (the dn tape walk is the suspect); a batch-rail hybrid arm only if that split
   says the driver, not the kernels, is the cost.
93. **The k5 / k6 wide forms on an ALU-short GPU: no tile, no race.** The k4 pair walk
   (`enc_kq_mvb_k4_pairs`, the MTP arc) keeps three to eight k4 rows off the four- and eight-column
   forms where the tile is crowned; k5 and k6 have no two-row tile, so a box that crowned
   `kq_rows_k6` takes B single passes at every width and one that did not takes the wide ext forms
   unraced. Done = the tile written for k5 / k6 (the k4 body with their scale decode) and their form
   race, or the wide forms raced against B passes per format at four and eight rows. The same walk
   has an M5-class form: five to seven rows pad to two four-column groups (gemma-4-12B same-slab on
   the M5 Max: 1 / 2 / 3 / 4 / 5 / 8 rows = 1.00 / 0.83 / 1.19 / 1.19 / 2.03 / 2.06x a step) where
   four plus a tail (4+1, 4+2) would save 15-17% at five and six rows by the lab's per-column costs
   (single 0.373, twin 0.196, four-column 0.140 ms at cls); nothing at seven or eight, nothing for
   speculation at depth 1. Ruled not worth it on the M5 (2026-09-02) - multi-session batches only.
94. **The CPU speculative round runs depth 1 whatever the knob says.** M4 Pro, Qwen3.8-27B on the
   CPU rails (`--ngl` unset): `--mtp-depth 1` and `--mtp-depth 2` both report 228/290 drafts
   accepted "at depth 1 / 2" with identical per-prompt numbers (off 11.56 -> on 10.66, 0.92x). The
   round dispatches with `get_mtp_depth()`, so the CPU override either ignores k or caps it silently.
   Done = the CPU round honors k or clamps with a logged reason, and the bench's "at depth k" line
   prints the depth that ran.
95. **The assistant drafter's h reading is still an open A/B.** `set_metal_mtp_carry_hidden(on, pre)`
   / `set_gemma_carry_pre_norm` select the target's post-`output_norm` hidden (default) or the
   pre-norm residual as the drafter's `h` input, and the `mtp-count-pre` arm only proves output
   invariance, never which reading accepts more. Done = an acceptance-rate A/B of the two readings
   on the SpecBench chat corpus with a gemma-4 vehicle, the winner made the default, and the loser's
   knob deleted rather than left as a permanent lever.
96. **Fold the k4 two-row register tile into the K4 twin template.** `MetalKqMvB2K4R2`
   (`dasllama/dasllama_metal_kernels.das`) is the k4 twin body written a second time by hand for two
   weight rows per thread; `REVIEW_GPU_KERNEL_CLASSES.md`'s twin rule wants one `class template`
   with rows-per-thread as the stamp axis. The tile is crowned and measured as it stands (the m4 mint), so the fold is a
   refactor plus a re-race, not a kernel change. Done = one template stamps `MetalKqMvB2K4` and the
   tile, and the tile's emitted MSL is byte-identical or both boxes re-race it.
   A `ROWS` axis carried on `MetalKqMvShellT` - the per-row values staged in `uint[ROWS]` /
   `float[16 * ROWS]` locals so one unrolled decode serves both stamps - does NOT reach byte
   identity: the row arrays survive SROA in the two-row stamp, and the tile compiles to 467 AIR
   instructions with 15 allocas and 16 fused FP ops against the hand body's 324 / 3 / 27, while the
   one-row stamps of every `MetalKqMv*` format read MOVED. The `@off = "xoff"` on the tile's x
   binding, which the one-row stamps do not carry, additionally forces a `@template_gate`d field
   pair at binding 3 plus one accessor arm. So the fold is a kernel change and needs the re-race on
   both boxes; byte identity is not the route.
97. **The K-quant crown races time one width and check no CPU reference.** `race_kq_rows` and
   `race_kq_k4_form` (`dasllama/dasllama_metal_kernels.das`) time two rows only, while the
   `kq_rows_<fmt>` crown gates the four- and eight-column forms at 3..8 rows (`REVIEW_GPU_RACE.md`'s
   verify-width rule), and neither race checks its baseline arm against a CPU reference in-process
   (`benchmarks/REVIEW.md`). The kernels themselves are CPU-checked per format by `kq_mvb_gate` and
   the pair-walk gate in `tests/test_metal_gemv_kernels.das`. Done = the rows race times 2 / 4 / 8
   and crowns on all three, a CPU dot over each rig's planes checks the baseline arm, and both boxes
   re-mint (the m4 / m5 sidecars carry crowns from the two-row race).
98. **Branches the MTP arc left untested (the tdd audit).** (b) `generate_mtp_greedy`'s multi-accept loop runs only on the CPU rail,
   where a round returns 0 or 1; (c) `tune_gate_bypassed()` and the `untuned:` flavor stamp; (d) the
   lens tripwire's panic arm (no hook installed) needs a spawned must-panic fixture; (e)
   `site-dasllama/build_news.py`'s stale-page unlink and missing-slot exit; (f) the harness
   instruments' accept-rate arithmetic and llama-server client. Done = each has a test that fails
   without it, or is struck here as accepted.
99. **The split head is folded into the image PATH, not the baked identity.** `image_path_for` hashes
   `|mtp:<head>:<size>` into the `.dlim` filename, but `image_identity_of` / `dlim_identity` (the
   header string) do not carry it, so on the direct-`.dlim` route (`load_model_cached` on a `.dlim`
   path) a head-baked and a head-less image share one identity: the trunk-alone image loads silently
   on an MTP run, and `dlim_image_verdict` calls both CURRENT. Done = the head fold lives in
   `image_identity`, with the one-time re-mint of the headed images that implies.
100. **The K-quant mul_mm twins carry no `rows % 64` contract.** Their grid is `rows/64` and the
   kernel stores whole 64-column tiles (`dasllama/dasllama_metal_kernels.das`, `MetalKqMulMmK45T`),
   so a weight-row count off 64 drops the last columns silently at every kq mul_mm site: the batch
   driver's `use_mm` gate checks `% 64` for the q8 mm only, and `enc_kq_site_b` at nine rows and up
   takes the kq mm with no such gate. `mp % 32` is declared; `rows` is not. Done = a census of every
   kq mul_mm site's `rows` (decode, prefill, the `_t` / `_th` twins), `rows % 64` declared where the
   census clears, a site gate where it does not.
101. **DONE (2026-09-03): the speculative round serves sampled streams - sample-and-match.** The
   walk was an argmax compare, so the scheduler ran the MTP tick only at temp 0 with no penalties
   (`dasllama/dasllama_scheduler.das`) and a sampled stream decoded plain. The reference build's
   server speculates under temperature by sampling each verify row with the stream's own sampler
   and accepting while the sample equals the draft - every emitted token is a genuine draw from
   the target row, so the distribution is exact and no draft probabilities are needed. The acceptance rate becomes the target's probability of the draft
   token (lower than the argmax match: ~0.6 against 0.77 at depth 1), so the gain is (1 + a) / c
   with c the round's cost in steps - about 1.3x on a dense carrier at c = 1.2, a wash on
   Qwen3.8-27B at today's c = 1.5 until the verify gets cheaper. Done = the walk samples row i
   through `sample_` (the row copied into `s.logits`, `s.recent` advanced per accepted token) and
   accepts while the draw equals the draft, the scheduler gate drops to "MTP on", and a seeded
   counting run at temp 0.8 matches plain sampled decode token for token.
102. **The NextN draft chain at depth 2 and up, or on an embedding table that is not Q8_0, is k command
   buffers, a submit and a wait a draft** (depth 1 on a Q8_0 table rides the verify's command buffer,
   `ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain`).
   `metal_mtp_spec_round` runs k `metal_mtp_draft_forward` calls - a submit, a wait, a 1 MB logits
   readback and a CPU argmax each (about 0.4 ms of a 2.8 ms draft on Qwen3.8-27B, M5: `lcpp_bench
   --mtp-ab --prof --for-debug-purposes` under `JOBQUE_PROFILING=1`, the `mtp.draft.*` sections) - where the
   gemma round chains its drafts in one command buffer with `enc_argmax_two_pass` and `enc_embed` on the
   device. The NextN chain cannot: `embed_row` for an untied model reads the fp32 token table in
   `fblob` (`t.tok_emb_off`; 5 GB on Qwen3.8-27B, carried in the image), which the row gather
   (`MetalRowGather`) reads on the device beside the tied Q8 (`MetalEmbedQ8`) and tied K6 (`MetalEmbedK6`)
   gathers - so the gather is no longer what holds the chain to k buffers. Done = a K-quant embed
   gather over the token table's own plane (k4 first) that retires the fp32 table from blob
   images, then the round in the gemma shape: one command buffer, `bvtok` chaining, one wait.
103. **A sampled stream's round has no break-even guard.** The sampled accept walk (#101) pays the
   round cost c (about 1.45 steps on gemma-26B at depth 1) whether or not the draws match, and
   acceptance under sampling is the target's probability of the draft, which a hot sampler
   flattens: gemma-26B on the M5 at temp 0.8 accepts 74.7% (the greedy rate) and gains 1.26x, at
   temp 2.0 it accepts 29.9% (7.6% on one prompt) and LOSES, 0.93x (`PERF_LEDGER.md`, the sampled
   walk entry, carries the harness and flags). The round pays only
   while the acceptance a clears c - 1. Done = a per-stream running acceptance (the last N rounds)
   in the scheduler's tick, and the tick decodes plain while it sits under c - 1 - re-arming every
   M plain steps to re-measure - with the gemma-26B temp 2.0 corpus as the gate (on must not lose
   to off) and the temp 0.8 corpus as the control (the guard must not fire there).
104. **The CPU kq batch tile has no two-token form.** `kq_batch_cell_gen` (`dasllama_math_gen`)
   tiles four tokens and runs the token tail as one GEMV pass per row, so the speculative round's
   two-row verify streams and dequantizes every weight twice (`mm_gemm` 1.75x a step on Qwen3.8-27B,
   M5 CPU); padding two rows to the four-token tile with zero rows was timed against it
   (`lcpp_bench --mtp-ab --prof --ngl 0`, `-jit` debug rail, M5, `-n 64 -r 1`, SpecBench-4 chat):
   `mm_gemm` 5.17 -> 6.36 s over the profiled window, the round 0.78x -> 0.75x, so the tile costs
   2.46 GEMV passes for four tokens - the path is compute-bound, about half dequant and half dots
   per row (`PERF_LEDGER.md`, the CPU round split). Done = a
   two-token tile in the generator (`dasllama_gemm_gen::k4_tile` and its siblings take the token
   count as a perm), predicted ~1.5 passes for two rows, wired into the tail walk for ntok % 4 == 2
   (and 3 = 2 + 1), bit-exact vs the per-token GEMVs like the four-token form, with the CPU
   round's `mtp.verify` section as the witness.
105. **A rejected CPU verify on a recurrent hybrid re-forwards the whole step.** `mtp_spec_eval`
   snapshots the deltanet state before the two-row verify and, on a reject, restores it and runs a
   plain forward to re-advance it past row 0 - 0.24 step per round at 82% acceptance (the same
   ledger entry). Done = the verify's recurrent layers run the per-token core at npos 2 and copy
   each layer's state slice AFTER row 0 into the snapshot buffers (`mtp_snap.pos = pos + 1`), so a
   reject restores that snapshot and takes row 0's logits and hidden the verify already produced -
   the non-recurrent reject path's shape - with `mtp_reject_rollback_cell` (`tests/_mtp_cpu_cells.das`)
   as the gate.
106. **The server's boot-arming entry points: degrade on bad config everywhere, and a gate.**
   `configure_tts` now degrades on a missing file the way the roster does (2026-09-03), but the
   mirror image stands for vision and audio: `main.das` owns their missing-file check (it drops
   `image_mmproj` before calling) while `set_model_vision` / `set_model_audio` still panic on a
   mismatched pair - exactly as config-fixable as a missing pack. Owed: the same degrade there,
   and a `utils/dasllama-server/REVIEW.das` check that a `configure_*` / `set_model_*` body never
   reaches `panic(` from config input. Also owed: `main.das`'s `suppress_tune_for_setup` decides
   "no model configured" from argv alone (`--model` / `--config`), so a `--tts`-only start - a
   serving start that runs kernels - suppresses the tune mint.
108. **A style rule the speech studio round asked for.** (The byte-array fixture sweep the same
   round asked for landed with the text-to-speech follow-on: `utils/dasllama-server/REVIEW.das`
   reads every fixture as bytes and sweeps by kind.) A style rule:
   `js?["k"] == null` / `!= null` on a `JsonValue?` is always wrong and always compiles - the
   safe index answers a shared null NODE, never a null pointer (`skills/daslang/references/json.md`
   says so); the presence test is `is_null`-shaped. One AST shape, no name reading; it cost
   one red cycle in the studio work.
109. **Kokoro's other languages.** The weights and the vocabulary are shared; a voice pack needs
   only its language's phoneme strings, and the reference picks the phonemizer by the voice
   name's first letter. American English serves today and British English is the lexicon
   rung in flight (misaki `gb_gold`/`gb_silver`, Apache-2.0, merged into the v2 pack). The
   rest, ruled ledger: Mandarin (8 packs: jieba segmentation plus a pinyin dictionary and
   tone sandhi, MIT data) and Japanese (5 packs: a dictionary reading engine over
   OpenJTalk/unidic) are each their own project; Spanish, French, Hindi, Italian and
   Brazilian Portuguese (13 packs) sit behind a data question - the reference phonemizes them
   through espeak-ng, whose dictionaries are GPL-3, so a das port of that data cannot sit
   beside the Apache-2 and MIT packs without a licence ruling or another lexicon source.
   Every one of them also needs its own number and abbreviation normalizer. Until a language
   lands, `caps` lists only the voices the front end can drive and a request for another is
   refused with the reason. British landed as pack v2; its two known gaps: the bath-trap
   split reaches lexicon words only (the fallback rewrite always maps the trap vowel to its
   British symbol; 3% of the aligned pairs go to the long back vowel instead), and an
   unstressed medial "i" keeps the American value (the aligned data splits 59/17/15 between
   the short, plain and long forms, too weak to rule on).
110. **`tests/run.das` cannot run from a worktree.** Its children spawn `dastest/dastest.das`
   with no `-dasroot` pass-through, so a worktree session's suites resolve every module
   against the MAIN tree - the same silent cross-tree answer the MCP lint gives. Forwarding
   the parent's dasroot (the doc-verify fix's shape) closes it; until then a worktree runs
   each suite file under `dastest` with `-dasroot <worktree>` by hand.
107. **The tagger pack on a permissive corpus.** `tts_postag.bin` trains on UD English-EWT (CC
   BY-SA 4.0) plus spaCy-tagged Gutenberg prose; published on Hugging Face it carries the CC BY-SA
   label (Boris, 2026-09-03). Owed: a retrain on the permissive silver prose alone, scored by the
   rig's tagger agreement and heteronym cells against the 2422/2488 and 70/78 the mixed corpus
   gives; if the loss is a point or less, the permissive pack replaces it and the label goes.
111. **A lint fixture's `expect 50503:N` is hand-counted.** `utils/lint/tests/*.das` pin the
   number of findings a rule fires in a header line the fixture runner compares against the run;
   a fixture that adds cases and forgets the count reds honestly, but one whose count drifts the
   OTHER way (a case that stops firing while another starts) stays green. Owed: a
   `utils/lint/REVIEW.das` check that every fixture's per-case markers (the `bad_*` / `good_*`
   naming the folder already uses) sum to the header's count.
112. **Three copies of the speech files' bytes and hashes.** The model card
   (`harness/tts_model_card.md`), the publish script's verification and `performance/model_specs.das`
   each carry the size and sha256 of the five files; the publish script checks itself against
   the card, nothing checks the card against `serve_tts_set()`. Owed: a `harness/REVIEW.das` check
   that the card's table and the catalog rows agree byte for byte, so a re-publish cannot leave
   the catalog pinned to the previous upload.
113. **`lex_part` is decoded two to three times per resolved word.** `dasllama_g2p.das` decodes
   one merged value's dialect header in `grown_find -> lex_find_part -> lex_has -> lex_part`, again
   in `entry_ps -> lex_is_dict -> lex_part`, and again for the reading itself on the dict path.
   Each pass re-reads the flags byte and re-walks the American length prefix to find the British
   part. One decode returning `(kind, a, b)` - a small `LexPart` struct threaded from
   `lex_find_part` into `entry_ps` - collapses them. The front end sits outside `[hot_path]` and
   the binary search dominates, so this is a measure-it row, not a hot-path defect.
114. **The British `-ing` decline loses the GB stem vowel.** `suffix_ing` declines a British stem
   ending in a schwa or a length mark because the reference has no rule for the linking r such a
   stem wants; the word then falls to the fallback and reads as the AMERICAN word rewritten,
   throwing away the British stem the lexicon supplied - "mentoring" reads with the American
   r-coloured schwa where the GB stem "mentor" ends in the long open o. 61 words in the corpus
   fixtures' vocabulary hit it. The reference build
   does the same and carries its own TODO, so we do not diverge - but a linking-r rule (stem + r +
   ing when the stem ends so) reads all 61 correctly and is testable against the GB lexicon's own
   `-ing` entries, which spell exactly that (`anchoring`, `tutoring`, `harbouring`). Pinned today by
   `tests/test_tts_g2p.das`'s British `-ing` arm, whose two expectations move when the rule lands.
115. **Two `utils/dasllama-server/REVIEW.das` gates the fix batch asked for.** (1) Every file under
   `tests/fixtures/` has a row in `tests/fixtures/README.md`, and every row names a file that
   exists - a fixture with no capture rail cannot be re-captured, and a row describing a capture
   that cannot produce its file (the `stats_tts_failed.json` row once described a MISSING pack,
   which never yields a `tts` block) is worse than none. (2) A test that spawns `main.das` passes
   `--config` - without it the child adopts whatever `dasllama-server.toml` sits in the cwd or
   beside the program, a developer's own with `authoritative = true` included, so the test
   measures that config, not its flags (`with_spawned_boot` now writes a one-key TOML; the gate
   keeps the next spawn honest).
116. **Audit-agent item, not a lint rule: a cap whose message says "characters" but whose test is
   `length(<string>)`.** `length()` on a string is bytes; the server counted bytes against
   `TTS_MAX_INPUT_CHARS` while the page counted UTF-16 units, so one paste was accepted by one
   side and refused by the other. The engine already had `cpt_count` (`dasllama_unicode.das`) for
   exactly this and the server did not reach it. A rule would have to guess semantics from a name, so this is an item
   for the review-round auditors' checklist.
117. **Gate candidates the review round's dragons surfaced, one line each.** (a) dasLLAMA:
   `check_test_placement` - a `[test]` file requiring `dasllama/*` outside `tests/`, licensed
   set = the four ledgered files in `tests/CLAUDE.md`. (b) `tests/REVIEW.das` (new): every test
   file dastest runs is in a `run.das` suite or its header names `DASLLAMA_CPU_PREFILL`; every
   test file has a `CMakeLists.txt` row. (c) `performance/REVIEW.das`: a `url =` / `bytes =` /
   `sha256 =` literal in any `.das` under the folder other than `model_specs.das` and
   `profile_common.das`; every retired-box `records/<box>.json` row's `tune_sha` names an archive
   that exists (current-release rows are checked). (d)
   `harness/REVIEW.das` (new): `tune_kernels.das`'s `benches` list ends in `dot_q8q8_laneq4x4`.
   (e) `benchmarks/REVIEW.das` (new): nothing under `benchmarks/` or `performance/` but the two
   reference cells writes under `performance/records/`. (f) `daslib`: a `daslib/*.das` emitting a
   `RULE_ID` that `utils/lint/REVIEW.das`'s `RULE_MODULES` lacks, and the reverse sweep (a fixture
   or `lint.rst` section whose id no module still emits). (g) `utils/REVIEW.das`: a test file under
   `utils/` named in no workflow row, or only in a `--compile-only` row. (h) `site-dasllama`: a
   `_stories/*.md` entry with neither a figures comment nor a date and sha. (i) `dasLLVM`: every
   `[EnvConfig]` field of `llvm_env.das` named in `ARCHITECTURE_INVARIANTS.md#inherited-invariants`; every `requires=` /
   `g_target_x64_*` feature name present in `das_cpu_supports`. (j) `dasllama-server`: a fixture's
   top-level key absent from `README.md`. (k) `REVIEW_IMAGE`: an addition on the left of a
   `> msize` compare in `dasllama_image.das`; `REVIEW_TTS`: `styletts2_synthesize` carries
   `[hot_path]`; a family name or tag string in the two shared TTS files.
118. **A per-box profile for the M4/M5 - after dasllama-server ships and releases run.** A box
   and a mint rather than fat-mode plumbing (`modules/dasLLVM/fat_mode_plan.md`, Later). The
   shipped `arm-i8mm` profile is one mint for M2 through M5, and on the M4 Pro its picks lose
   ~5% to the `arm-neon` baseline on the CPU (562 vs 593 tok/s pp512 E2B q8, 3 reps); M4 and M5
   carry SME and M2/M3 do not, so an `arm-sme` class is the boundary - one `sme` line in
   `das_cpu_supports` (darwin sysctl `hw.optional.arm.FEAT_SME`), one `JIT_CPU_CLASSES` row, one
   mint. It lands as a profile file the fat exe picks up with no plumbing change.

119. **The bundle's second exe carries its own runtime.** The watchdog ships as a standalone
   exe (18-31 MB per platform) because `bin/watchdog` links the runtime statically, while the
   server beside it is baked against the shared `libDaScriptDyn` dylibs; a watchdog baked the
   same way would be a few MB. Same nature: `dasModuleVulkan` (11-17 MB) ships in every bundle,
   the macOS one included, where it only backs the tier probe. Neither is a priority - the
   bundles are peanuts beside a gguf - but both are where the archive shrinks if it ever has to.
120. **The image mint holds two whole models.** Loading a 48 GB Qwen3-Coder-Next Q4_K_M
   through `load_model_cached` on a 256 GB box died "out of heap memory, requested 91 GB, used
   232 GB": the mint path keeps the converted planar model (48 GB served, the 46 GB source
   prefetch, the pinned mirrors of 37 streamed layers' experts) while it writes the `.dlim` and
   then loads AGAIN to map it; when the save aborted ("plane 'k4q' failed writing 32 GB - disk
   full") it fell into a second full conversion beside the first. The aborted-save half is fixed:
   a declined save now serves the streamed build from memory. The other half stands: on a good
   save release the planar model before the map (or map the just-written planes without a second
   read). The disk was full because the comparison bench mints an image per model and per flavor
   by default - 37 debug-jit images, 293 GB, in one day's walk; the bench under
   `--for-debug-purposes` should run `DASLLAMA_IMAGE=0` itself, since its flavor serves no rig.

121. **`tests/CLAUDE.md` splits into a rule file and an architecture doc.** The file is 915
   lines: about fifteen binding rules (the runner rule, the iteration loop, the poison rules, the
   image-rail ban, the tier and family filters, log discipline) and then some 550 lines of
   present-tense per-file census under "The per-PR suites - model-free and stocked". The census
   is architecture content under a CLAUDE.md name, outside LINT027's reach. Done = the census
   moves to `tests/ARCHITECTURE.md` in sections (anchors where a cell cites one), `CLAUDE.md`
   keeps the discipline and routes to it, and `tests/REVIEW.md`'s cites of the CLAUDE.md
   headings follow the move. Ruled 2026-09-08: the next follow-up arc, not the KHR tile PR.

122. **New MoE architectures for the files that fully fit a 16 GB card.** Found 2026-09-08 by the
   MoE fit survey (every MoE GGUF at or under 14.0 GB, from the Hugging Face file listings): the
   loader takes five MoE families with a fully fitting file - gpt-oss, qwen2moe, qwen3moe with
   qwen3vlmoe, qwen35moe, gemma4 - and about sixteen more families fit for one new arch each. By
   downloads: `deepseek2` first (DeepSeek-Coder-V2-Lite Q5_K_M 11.85 GB, Moonlight-16B-A3B,
   Kimi-VL-A3B; MLA attention, two shared experts), `cohere2moe` second (North Mini Code 1.0
   Q3_K_S 13.57 GB; 128 experts top-8, sigmoid router), then `bailingmoe2` / `bailingmoe3`
   (Ling-mini-2.0, Ling-3.0-tiny), `ernie4_5-moe`, `lfm2moe`, `afmoe` (Trinity-Mini), `olmoe`,
   `granitemoe` / `granitehybrid`, `smallthinker`, `kimi-linear`, `laguna`; `phimoe` and Mixtral
   fit only at 2-bit. The loader also takes no Q4_1, IQ1_S, IQ1_M, TQ1_0 or TQ2_0 plane, so every
   `UD-IQ1_*` and `UD-TQ1_0` file is out whatever its arch. Ruled 2026-09-08: after the 0.6.4
   release, and after the Vulkan tier covers every carrier the module already serves
   (`followup_vulkan.md` item 43) - no new family before either. Done = one arc per arch,
   `deepseek2` first, each with its board rows.
123. **LINT candidate (approved 2026-09-08): a `reinterpret` whose target is wider than its
    source.** `reinterpret<T>(e)` is a same-size bit cast by its documentation, but inference
    checks no sizes, and the interpreter relabels memory at the target's width: a `function`,
    `lambda` or pointer local is 4 bytes on a 32-bit host, so `reinterpret<uint64>(f)` on a
    parameter or local reads four uninitialized bytes past it (the auto-inliner turns a parameter
    into exactly such a local - issue #3979, tests/language/functions.das). The same shape on an
    `int` local reads garbage on every host. Neither the compiler nor a 64-bit lint host sees the
    pointer case as a size mismatch (pointer and `uint64` are both 8 bytes there), so the rule is
    type-based, not size-based: fire on `reinterpret<int64|uint64>(e)` where `e` is a pointer,
    function, lambda or smart_ptr, and on `reinterpret<T>(e)` where both sides are scalars of
    known unequal width; the fix text names `intptr(e)` for the handle case (it switches on
    `sizeof`, and takes function and lambda values). Note `doc/source/reference/language/expressions.rst`
    itself shows `reinterpret<void?>(13)`, an `int` widened to a pointer - a const node's whole
    vec4f is zero so it happens to work; that example wants a same-size spelling once the rule
    lands.
124. **Pocket TTS below Q4_K - what the small-format ladder left open.** The K-quant lane
    is built (`TtsLinear` kq/ks planes, `linear_rows_kq` over `matmul_kq_batch`, the decode
    step on `matmul_kq`; `convert_pocket.py --kq` writes the recipe as real tensors, `--fake`
    scores any format through the existing lanes with no kernel behind it). The ladder that
    settled the recipe, on the rig (alba, 200 sentences, the q8 file's WER 3.91 / UTMOS 4.328):
    backbone Q6_K 4.09 / 4.327, Q4_K 3.91 / 4.295, Q4_0 3.73 / 4.284, IQ4_XS 4.36 / 4.326 with
    seven percent more audio, Q3_K 4.50 / 4.205 (the cliff); on the Q4_K backbone the head at
    Q8_0 4.09 / 4.281 and at Q4_K 3.91 / 4.259; the codec transformers at Q4_K 3.68 / 4.309;
    the embedding table at Q4_K 4.00 / 4.262; the strided codec convolutions at Q8_0 3.86 /
    4.257 and at Q4_0 3.73 / 4.127 - the one rung the waveform side refuses. The recipe:
    backbone Q4_K, flow head Q8_0, codec transformers Q4_K, strided codec convolutions Q8_0,
    embedding Q4_K (the real file 3.86 / 4.295 on the native lane; a listen test of three
    sentences in two voices against the q8 file heard no difference). The English file went
    from 152 MB to 75 with the encoder and 19 voices, 65 with one voice and no encoder. Left
    open, for a build that must be smaller still (the game embedding): the backbone at Q4_0 or
    IQ4_XS costs 0.2 WER for the same bytes as Q4_K, so it only pays with a kernel that is
    faster on the target; the head at Q4_K sits at the edge of the bar and wants the ear, not
    the rig; the served 32-wide codec convolutions carry no K-quant block (width 32) and stay
    Q8_0; the f16 projections and norms are untested at 8 bits. The rig row per rung and the
    listen test are the gate, as before.
125. **A voice-clip upload route on dasllama-server (ruled 2026-09-09 as a ledger row).** The
    Pocket arc clones by NAMED voices only: the GGUF roster plus the clips of `tts_voices_dir`,
    read once at boot (`register_voice_clips` in `utils/dasllama-server/openai_server.das`). A
    `POST /v1/audio/voices` taking a clip and a name would let the control page's studio clone
    without a restart: the worker's job kinds gain a `register` arm (the clip decoded at the
    model's rate on the worker, `tts_register_voice`, the ready event re-emitted so the `tts`
    block's roster moves), and the page's tts card gains a file picker beside the voice select.
    The cap on the clip's decoded length is the ASR upload's (`max_audio_frames`); the name is
    the file's stem or the field's; a name the roster carries replaces it, as the boot path does.
126. **A Pocket chunker of our own, as a quality rung.** The port follows the released
    driver's chunker (pocket-tts 3.1.0: a token budget of 50 per chunk, sentence marks first,
    then commas, then whitespace; "." appended only after a letter or digit) so the frame
    counts match the oracle's. The reference's short-chunk early EOS (it002 stops at frame 2,
    pt003 at frame 1 - the package's own behaviour on short accented sentences) is a chunker
    artefact: a chunker that keeps a short trailing sentence with its predecessor, or pads it
    the way the driver pads a four-word input, would read those sentences whole. A rig row per
    language decides it; the oracle-parity cells keep the 3.1.0 rule as their reference.
127. **A per-language WER arm for the rig.** `harness/tts_rig.py` scores English through
    parakeet; the five other Pocket languages have an RTF row and a waveform check against the
    reference but no WER. The engine's own multilingual Whisper (`load_asr_model` on
    whisper-large-v3-turbo, the language forced) is the scorer with no new tooling - a
    `--asr whisper` arm on the rig and one native sentence set per language
    (`tests/_tts_fixtures/pocket_sentences.json` has three each; the rig wants 50-200).
128. **Ogg Opus in `load_audio_mono`.** The clip loader (`dasllama/dasllama_audio_io.das`)
    decodes through miniaudio, whose Ogg arm is Vorbis (stb_vorbis); an Ogg Opus file - what a
    phone or a browser records as `.ogg` today - decodes to nothing, and the server's
    `--tts-voices-dir` help and README say "ogg" without the distinction. Either an Opus decoder
    behind the same call (libopus + the Ogg framing, a build dependency the module does not
    carry yet) or the help text naming Vorbis; a clip that decodes to nothing is logged and
    skipped either way.
129. **The K-quant lane's first-synthesis step.** On `pocket-tts-en-kq.gguf` the process grows
    0.33 GB at its first synthesis and holds it; on `pocket-tts-en-q8.gguf` it grows nothing
    (`PERF_LEDGER.md`, the small-form section: 2.70 GB against 2.54 over the run, the load itself
    lighter by 0.16). A game embedding pays that step for a 75 MB file. Where to read: the
    jobque forks' persistent heaps under the rows kernels (`linear_rows_kq` over
    `matmul_kq_batch`, the parallel arm of `requant_rows_q8k_bs`), the `@scratch` rows of
    `dasllama/dasllama_tts_blocks.das` sized by the first chunk, and what the load leaves behind
    on the K-quant path (the f32 dequant `read_linear` hands `linear_take_kq`, released per tensor
    but sized by the largest). The instrument is the resident set sampled per half second with the
    `--limit` one and two forms, and the das leak profiler on the run.
132. **The format recipe's remaining ladders.** `harness/gen_tune_probe.das` packs its synthetic
    disk blocks through `pack_kq_disk_block`, a twelve-arm `fmt ==` chain beside the stamped
    walks `tests/_kq_dot.das` already runs per `KqFmt`, and `synth_block`
    (`tests/_kq_fixtures.das`) picks a format's synthetic block through a twelve-deep ternary
    whose `else` means k6. The Metal gates still pick per format
    by chain: in `tests/test_metal_gemv_kernels.das` `kq_gemv_gate` maps its variant to a format
    id through a twelve-deep ternary whose `else` means k5, and `kq_gemv_stamp` /
    `kq_mvb2_stamp` / `kq_mvb4_stamp` / `kq_mvb8_stamp` are `if` chains whose fallthrough is k6;
    in `tests/test_metal_gemm_kernels.das` `kq_mm_stamp`, `kq_mm_th128_kernel` and
    `kq_mm_tensor_kernel` are the same chains, `kq_dbuf_gate`'s `thdb128` twin and
    `moe_mulmm_kq_gate`'s k4/k5/k6 trio are ternaries and `kq_dq_split` is a format list. A
    format missing from a chain tests another format's kernel under its own tag. Unquirked: the
    disk-block pack and the synthetic block a stamp over the format, and each Metal kernel pick a per-format record
    indexed by format that reds on a format with no row.
134. **The tune sidecar's identity lacks the generator hash.** A sidecar minted while a family's
    generator stubs declined records `"<fmt>q8_tile_gen" : "reference"`; staleness keys on the
    binary's mtime and the emitter is `.das`, so landing the emitter arm invalidates nothing and
    the next run serves the reference body under the same `tune-stamped` line. The JIT DLL cache
    has the same hole from the other side: the registered generators' bodies do not fold into
    the cached DLL's hash, so after an emitter edit a cache hit executes the old stamps with no
    signal. Unquirked: the generator hash folds into the sidecar identity and the DLL cache key.
135. **The MSL emitter's `static_if` has no `elif`.** A format arm beside `SIXBIT` in
    `MetalKqMulMmK45T` re-nests the k4/k5 arm one level deeper, so the diff is mostly
    indentation. Unquirked: `elif` on `static_if` in the MSL emitter.
136. **The SPIR-V emitter lowers a dynamically indexed `fixed_array` local to Function storage.**
    A 16-entry codebook held as a `let fixed_array<int>` local inside a kernel class and indexed
    per nibble spills to private memory (the IQ4_XS Vulkan GEMV decoded at 105.7 t/s against
    k3's 372.8 on fewer bytes a weight); the form that runs packs the codebook into four `uint4`
    words and selects with a dynamic vector index plus a byte shift. Unquirked: the emitter
    lowers a `let` fixed_array of literals to a constant-storage array, or a lint flags a
    dynamically indexed fixed_array local inside a kernel class.

137. **The toolchain roll carries its own copy of dasImgui's wasm archive list.** Step 4 of
    `utils/internal/dasweb-buildd/roll_toolchain.sh` repeats the `emcmake` build command and the
    archive names that `modules/dasImgui/.das_package` declares (`release_wasm_build`,
    `release_wasm_archive`), minus `liblibDasModuleClipboard.a`, which `daspkg build --wasm`
    stages; a pairing rule in the folder's `REVIEW.md` is what keeps the two copies equal. The
    fix is one source, not a second check: the roll runs the package's own wasm build - a daspkg
    entry point that reads the manifest and bakes what it declares - and the copied list goes.
138. **The records oracle's first read after an image prepare is cold.** In `--oracle --legs
    metal` the first measure of a text cell whose image the batch just mapped or baked reads far
    below its stored mean (gemma-4-12B tg128 -28% / pp512 -43%, gemma-4-26B tg128 -19%,
    Qwen3.8-27B tg128 -41%, and on a second board gemma-4-E4B tg128 -21%, Qwen3.6-27B pp512
    -32%, Qwen3.6-35B-A3B pp512 -33% / tg128 -20%), and the solo re-run after the 180 s settle
    lands within 1% every time. Reproduced on the M5 Max box with the board's own sequence - a
    big model's timed cell, then the victim's prepare, the 12 s settle, the victim's timed cell
    - five of five times, the cells run by hand as the oracle runs them (the released
    `dasllama-bench` exe, `--frozen`, the box's tuned sidecar, no overrides) with
    `powermetrics --samplers gpu_power,thermal` reading the GPU clock and the pressure level:
    the GPU enters Moderate thermal pressure during the big cell and runs the victim at
    990-1420 MHz instead of 1620 (Qwen3.6-35B pp512 2444 +- 628, tg128 103 vs 3401 / 127.5),
    while the page-in counter, the residency rails and the map's reclaim state show nothing; a
    60 s settle reads Nominal and lands within 1%, a 120 s settle the same. The prepare is only
    the sequence's shape: the throttle is the previous cell's heat, and the 12 s `--settle` is a
    reclaim window, not a cooling one, so the oracle idles `--oracle-settle` seconds (60) before
    every timed cell, on every leg - the Vulkan boards report the same first-read drop, not yet
    instrumented. Unquirked: a timed cell waits for the process's thermal state to read nominal
    (`NSProcessInfo.thermalState`, no sudo) with a capped wait, so the box's own reading
    replaces a fixed number that is too long for a cool box and may be too short for a hot one.
139. **The tuner's end-to-end confirm reads a stamp line a warm JIT does not print.** The
    generator confirm (`gen_tune_probe.das`, confirm_e2e_prefill) scores each arm by the
    `llvm_tune: q8q8_tile_gen <- <perm>` line of a verbose child, and a child that runs the
    prefill and prints its `CONFIRM_PP` still scores 0 when the line is absent: under a
    `daspkg release` on this box every arm's child loaded, ran the E4B prefill and
    printed no stamp, so the confirm rejected, the tuner refused to ship, and the bundle kept
    its unrenamed exe; the same child command by hand prints the stamp. Row 134 names the hole
    from the cache side: a generator served from a cached compile is not re-stamped, so its
    stamp line is not printed either. Unquirked: the confirm reads the served permutation from
    the runtime (the sidecar apply's own report), not from a compile-time log line.
140. **The CPU-side board is slower than its August 30 records at master's head.** On the M5
    box, `gen_bench_records --oracle` at master e6eca7218 (the arcanoid-tune merge) reads every
    CPU and Accelerate ASR row past its stored mean - parakeet v2/v3 +11..+17% on the short
    clips and +4..+5% on the nine-minute one, gemma4a +8..+11%, canary +8..+16%, Qwen3-ASR
    +8..+15%, Qwen3-Omni audio +5..+14%, whisper tiny/large-turbo +2..+5% - and the CPU image
    rows' spliced prefill 15..21% slower (Qwen3VL-4B, Qwen2.5-Omni) with the Qwen2.5-Omni CPU
    window-ViT encode +23%; every Metal text, image and ASR row holds within 1%. An A/B of the
    same cells between master and a Metal-only refactor branch on identical winners (both trees
    as -jit scripts on the shipped class defaults) reads within 2% both ways, so the drift sits
    between the August 30 record and master's head, not in a branch. The short-clip bias (a
    larger loss the shorter the clip) points at per-call overhead - a wake, a prep, or a
    kernel winner that lost its small-shape arm - rather than a GEMM's steady-state rate.
    Replicated on the M5 Max box after a reboot with a worktree at the recording commit
    (013a151f4) beside master's head, the parakeet jfk.wav cell interleaved, eight reps a run,
    five runs a tree, each tree's own `-jit` binary on a single-clip script in the bench's
    regime (its jobque, five workers, the box profile, `DASLLAMA_ALLOW_UNTUNED=1
    DAS_TUNE_MANIFEST=0`), the cluster residency read by `powermetrics --samplers cpu_power`:
    best reps equal (146 vs 143 ms), medians 158.5 vs 162.5 (2.5%). An 11% step would show in
    one run of eight; none did. The spread is placement: the box's six Super cores stay
    saturated while the twelve Performance cores take 35% of the run when fast and 55% when
    slow, per rep, on both trees and both affinity modes. The oracle's shortfall is a record
    minted as a best-of-two on a fresh box read against a placement-scattered box; the residual
    2.5% between the two commits sits inside that scatter and no bisect resolves it. Unquirked:
    the oracle's CPU rows carry a placement-aware instrument (the median of many reps, the
    Performance-cluster residency beside it) before any CPU row is re-recorded or gated.
141. **Four tower sites release a pool buffer under a byte count that is not its acquire's.** In
    `dasllama_metal_tower.das` the K panel `bk` is acquired at `bytes_rowk` (the 64-padded key
    rows) and released at `bytes_row` / `bytes_rowp` (the 32-padded rows) at four self-attention
    sites, where `pool_release` files by `pool_bucket(bytes)` and the pool's contract is that the
    two counts match. Harmless today because `nk == npos` there, so the misfiled buffer is the
    larger of the two; a shape where it is the smaller hands the next acquire a short buffer and
    the GPU writes past it with no diagnostic. Unquirked: the four sites release under
    `bytes_rowk`, and the tower context (`tw_ctx_make` / `tw_ctx_release`) carries the K panel
    so the pair is written once.
142. **The verify's chunk count and its partials buffer are sized by two formulas.** The MTP
    verify's chunked attention dispatches `ceil((chain_pos + nrows) / 64)` chunks per row (the
    pre-fold spelling, kept), while `acquire_step` sizes `bpart` for `ceil((pos + 1) / 64)`
    chunks of its own (one-ahead) position - the two differ once `nrows > 2` crosses a 64-row
    boundary, and the deepest verify row's true count is `ceil((chain_pos + nrows + 1) / 64)`.
    Nothing reaches it below `g_attn_single_max` rows of context. Unquirked: one chunk-count
    formula over the deepest row, used both to size `bpart` and to dispatch, with a cell that
    verifies at a context depth crossing a 64-row boundary.
143. **The CPU chain's gemma-4-12B perplexity trails the resident driver's, and more so past one
    prefill window.** Measured 2026-09-12 on the RTX 5060 Ti box, gemma-4-12B Q8_0, ordinary
    prose through the model's tokenizer, teacher-forced after a prefill (`test_gpu_resident_gemma.das`,
    the perplexity cells): 150 prefilled + 150 scored reads CPU 1.516 (137 argmax hits) against
    the resident 1.449 (139) and llama.cpp b10660 1.390 on the same split; 520 prefilled + 80 scored
    reads CPU 2.784 (67 of 80) against the resident 2.006 (72). The CPU chain's own prefill-in-one
    and teacher-forced decode also land 13% (8 positions) to 44% (300) of the max logit apart on
    this file where gemma-3-1b's land 3%. The suspects are the CPU prefill's Q8 activation blocks
    on the 12B's widths (the resident feeds f16 rows) and its blocked attention over the 512-wide
    V-from-K heads; the instrument is the perplexity cell's `forced_nll` against llama.cpp's
    `--save-all-logits` file (a parser sits with the arc's notes). The 26B-A4B reads the same way
    (2026-09-12, RunPod RTX PRO 4500 Blackwell, the UD-IQ3_XXS file, 150 + 150): against llama.cpp's
    per-position log-probs the CPU chain's mean gap is 0.36 nats (worst 16.2) where the resident's
    is 0.18 (worst 6.9) over the 130 positions llama.cpp is confident on, the chunk perplexities
    llama.cpp 3.304 / CPU 3.357 / resident 2.579 (argmax hits 132 / 133 / 129); on this model the
    routed near-ties add to the suspects, and the UD-Q4_K_M file (its Q5_1 down experts on their
    own rail) reads the other way round on the same prose - mean gap CPU 0.21 nats, resident 0.37,
    perplexities CPU 3.378 / resident 3.922 against llama-perplexity's 3.186, each arm with its own
    whole-position misses where the other two agree - so the 26B cells hold a 1.25 perplexity
    ratio. Unquirked: the CPU chain's chunk perplexity within 2% of llama.cpp's on both files.
144. **A 16-bit weight file never serves in its own format.** A bf16 or f16 GGUF (Qwen3-8B-BF16
    on the M5) is requantized to q8 when its image is minted, and the fp32 mode widens it to f32
    on the CPU home alone; the Metal and discrete homes refuse a non-q8 load by name. The only native
    16-bit region is the gemma-4 E-series per-layer-embedding projection, which the bf16 word form
    of `GkRouterGemv` serves at decode on both homes and the `metal_bf16_mulmm` stamps serve in the
    Metal window. The Metal sweep's bf16 row therefore has no like-for-like
    pair: llama.cpp runs the bf16 weights, das the q8 requant (`followup_metal.md` sec.7).
    Unquirked, one day, because a bf16 file is what a model ships as before anyone quantizes it:
    the loader keeps bf16/f16 planes in their format under a 16-bit quant mode, the dense prefill
    takes the bf16 tensor stamps that exist, and a 16-bit decode GEMV joins them on Metal and
    Vulkan, with the sweep's bf16 row as the gate.
145. **The Metal sweep's Qwen and Llama-1B quant-matrix rows carry no board row and no model
    card.** `performance/model_specs.das`'s two sweep blocks (the Qwen quant matrix, the
    Llama-3.2-1B format matrix) are stocked-file rows with `official` unset: the counting
    fixture gates their correctness, but nothing pins provenance and nothing publishes them.
    Done = each row that earns a board seat gets `official = true`, its `url`/`bytes`/`sha256`
    (or a `recipe`) and its card, and the rows that do not are ruled sweep-only in one line
    here.
147. **Checklist grooming - the structural findings the rule-document round did not open a file
    for.** Each is a followability class from `skills/review_md.md` (repo root), named by file
    and rule head; none blocks a verdict today, and each is settled by a rewrite, not a ruling.
    (a) `REVIEW_GPU.md` "A change that can alter what a GPU decode or prefill call on a session
    computes or selects" - the criterion is carried by an enumeration of the things that count
    and a second enumeration of the things that do not; state the property instead. (b)
    `REVIEW_GPU.md` "A diff that changes a tile, grid, threadgroup, or uniform constant shows
    the value at every authoritative site its kind has" - four sentences of where to read each
    constant kind; the how-to belongs in `ARCHITECTURE_GPU.md`. (c) `REVIEW_GPU.md` "Never
    decide a kernel row's validity or owner by scanning the per-bucket base and count arrays"
    and "Never test the validity of a row in the bucket-ordered buffer ... against the pad
    sentinel" - the reviewer checks the same per-row bucket entry twice; merge into the sharper
    one. (d) `REVIEW_GPU_KERNEL_CLASSES.md` "A kernel-family stamp ... that binds a real buffer
    to a binding whose fields its compiled body ... never reads" - one paragraph carrying the
    ban, two ledger addresses and three carve-out mechanisms; split it. (e) `REVIEW_GPU_RACE.md`
    opening - the race / knockout / overhead-arm / A/B-lab definitions are a mechanism
    paragraph ahead of the rules; the terms belong in
    `ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md` with the checklist defining each in a dozen words
    at first use. (f) `REVIEW_GPU_RACE.md` "An arm that survives a port of an A/B lab's winning
    variant" and "A diff deletes an A/B lab's driver and its remaining arm" - one retained-arm
    criterion stated twice. (g) `REVIEW_MEASUREMENT.md` "A rate or wall of any leg of a served
    turn", "A figure below a leg of a served turn" and "A figure whose value is the same on
    every box" - three rules over one provenance criterion that differ only in what the figure
    scales with.
148. **A small model's GPU prefill is bimodal by the process on a many-CCD host.** On the
    Threadripper 3990X (eight CCDs, 128 logical processors) with the RTX 5060 Ti, gemma-3-1b's
    pp512 reads 19.3 to 19.7 thousand tok/s in half the runs and 22.7 to 23.3 in the rest - the
    level fixed for a process, the rep spread inside it small, worker affinity hard or off alike,
    the GPU clock pinned either way - while llama.cpp b10660 holds 21.2 thousand in every run. The
    same process confined to sixteen logical processors (`cmd /c start /affinity FFFF`, either end
    of the part) reads the high level six of six times, and gemma-2-2b 10.7 to 11.1 thousand
    against its unconfined 10.3 +- 1.0. A 512-row window of a small model is 25 to 50 ms of host
    pacing (command building, the per-window submits and waits), and where the OS lands the main
    thread and the driver's threads against the sixteen lanes decides the level. Owed: the bench
    and the engine confine themselves on such a part (one CCD's worth of processors near the
    lanes' own), the rule measured on the 3990X, and the first read is which threads the
    `affinity hard` mode leaves to the OS.

149. Moved: `followup_metal.md` sec.15 (the two Metal review gates).

150. **The streamed image save walks the carrier twice on a declined write.** `load_model`'s
    streamed rail runs `save_model_image_streaming` over the streamed `Model`, and on a decline
    (the writer died mid-plane - a full volume past the preallocation) runs
    `image_from_model_streaming` over the same carrier: the whole plane set is transcoded and the
    dev-W panels dequantized a second time, minutes on a 26B. Each walk reads the source bytes
    afresh - nothing transforms the carrier in place - so the second walk is correct however far
    the writer got before it died - only doubled. Unquirked: one
    walk into the in-memory chunk, then `write_chunk` to persist it (the shape `chunk_rail` already
    takes), with the memory-sink decline dropping to the eager rail. The bar is one transcode per
    load on either outcome.

151. **A parity fixture carries no margin floor.** The gemma-4-12b Q5_K_M counting continuation
    flips at its 21st token on Metal - the CPU chain's top-2 margin there is 6 logits, the Metal
    chain's 0.03 with no tensor crown armed, and the box's crowns move the position by 0.18 - so
    the token gate reports the side of a razor the chain lands on, not a kernel (the k5 tensor
    twin holds the double-precision oracle at the production widths, 0.3% past the simdgroup
    base). Unquirked: before a continuation joins `performance/model_specs.das`, run the CPU chain
    over it and refuse a fixture whose top-2 margin at any step sits under a floor (2 logits),
    a `test_model_specs` cell over the stocked fixtures. The bar is no parity row a rounding
    order can flip. The margins: the CPU chain through `harness/parity.das` (the M5 Max's
    default backend) and the Metal chain through the same harness under `--ngl 99` with
    `DAS_TUNE_MANIFEST` naming the box sidecar minus one crown at a time, top-2 logits read at
    position 117 of the counting fixture; the kernel error from
    `tests/test_metal_gemm_kernels.das`'s production-width cells.

152. **The q40 and iq4nl native dots read the per-256 Q8_K activation image.** `kq_sb` puts the
    two per-32 weight formats on the Q8_K activation form `mm_kq` quantizes, and the Vulkan decode
    GEMV reads the same form (one activation scale per superblock); the sibling per-32 format q51
    reads the per-32 Q8_0 image and llama.cpp dots Q4_0 against Q8_0; the Vulkan cm2 prefill takes
    f16 activations and Metal f32 (decode) and f16 (prefill), never 8-bit. On the gemma-4-26B
    activations (absmax over rms 18.5) the per-256 form carries twice the activation-quantization
    error of the per-32 one, and the Google QAT file's counting fixture flips a top-8 router pick
    at layer 29 on an 8e-5 margin under the native CPU rails (the ggml-org file of the same
    checkpoint holds). The reference dot read
    for the per-32 pairing is `ggml_vec_dot_q4_0_q8_0`; the margins and the error ratio come from
    a forced-feed probe over `harness/parity.das`'s chain on the M5 Max (arm64-gen backend),
    the router logits dumped at the flip position. Ruled left as is: the
    model is coherent, tracking llama.cpp's exact tokens is not the bar. The option, if a carrier
    ever needs it: a Q8_0-form activation path for q40 and iq4nl through the CPU kq cores and the
    Vulkan decode GEMV, the q51 pairing as the template.
153. **The codec stream's small windows starve the lanes.** A 16-frame window hands the codec
    transformer 256 rows and the first conv stages a few hundred, and `maybe_parallel_for` over
    `matmul_chunks` / `lanes_for_work` splits them across every worker: on one thread a window
    beats the whole run by 3-6% (`PERF_LEDGER.md`, the 2026-09-18 entry), on fourteen it trails
    by up to a tenth. Two ways of sizing the same dispatch coexist - the rows kernels' chunking
    and the lane count the queue was set up with. Done looks like: the lanes following the rows
    at the small end, measured on the window sweep with the discipline's cv, and `stream_conv`
    writing a transposed conv's window rows straight into `y` instead of through `sc.ct`.
154. **One program's JIT codegen of the TTS generator runs 15% slower than another's on the
    same source.** A memory probe over `synthesize` read the kitten-nano 7 s say at 400 ms on one
    thread against 345 for the same engine source under a probe differing by one `require` and
    a print - reproducible across processes because the JIT cache served the same compiled
    program each time, and gone with any edit to the probe. The generator's op buckets under
    `set_asr_prof` were equal to the millisecond between the two, so the swing sits in the
    compiled kernels' code layout or cross-module inlining, not in the algorithm. A per-program
    swing of that size makes a before/after measured through two different programs void, and
    means a shipped example's TTS speed is one codegen's luck. Done looks like: the swing
    reproduced with `daslang_jit_dump_ir` on the two programs, the differing inlining or
    alignment named, and either a pin (the generator kernels `[no_inline]`-bounded, or aligned)
    or a `PERF_LEDGER.md` refutation.
155. **The server's batched bench row runs whole inside one tick.** The in-process bench steps
    one pp prefill or one tg token a tick so the supervisor's health probe is answered between
    them, but its `tg128@N` phase calls `bench_tg_batched_rep` once a rep: `N` prefills and 128
    batched steps with no tick between, seconds of unanswered HTTP on a large model. The work:
    the phase holding the scheduler across ticks - admit on one tick, then one `scheduler_step` a
    tick until the timed steps are done - with the rate read over the timed ticks alone.
156. **The decode and prefill halves of a block are two bodies over the GEMV and the GEMM
    families.** `ple_block_decode` / `ple_block_prefill` (`dasllama_ple.das`) and
    `attention_std_decode`'s inline QKV+RoPE prefix against `attn_qkv_rope_prefix`
    (`dasllama_blocks.das`, `dasllama_common.das`, the qwen35 gated twins beside them) are
    statement-for-statement the same walk, but the decode half calls `mm` / `mm_qkv` (the GEMV
    family, one fused dispatch) and the prefill half `mm_b` (the batch family) - so a single body
    over npos with decode at npos = 1 changes the decode kernels, not just the source. The gemma4
    router (`gemma4_router`) folded because its body is plain arithmetic. Done looks like: a
    ruling on whether the GEMV family gets an npos = 1 entry the batch family forwards to, or the
    two halves stay; then the fold, with the decode step's tok/s at parity on the M5 and the zen4.
157. **The KV codec rungs are twins across q8_0 and tq4.** `dasllama_kv_codec.das`'s dot / axpy /
    cvt / quantize templates differ only in the block geometry (34 B with the f16 scale at
    `b16[bi*17]` against 18 B at `b16[bi*9]`) and the quant read (a byte against two nibbles);
    each template's `[tune = 1]` loop and `[tuned]` stub is the per-format sidecar key. Done looks
    like: one template per rung over a (block bytes, scale stride, nibble) triple stamped per
    format through `[from_template]`, the `[tuned]` stubs one per stamp, byte-identical
    `test_kv_codec` and the tuner's per-format winners unchanged.
158. **The pretokenizer splitters are four ladders over one skeleton.** `pretok_split`,
    `_gpt2`, `_gpt4o`, `_tekken` (`dasllama_pretok.das`) differ in five compile-time choices
    (contraction rule, letter-run class, digit grouping, the punctuation tail set, the
    whitespace tail's `\r\n` rule) over one walk; the 19-line whitespace tail and the 16-line
    punctuation arm are copied verbatim three times. Done looks like: one body over a per-family
    rule struct (or a stamp per family), `test_tokenizer`'s corpora byte-identical, and `--tok`
    rows at two sizes per family at parity - the pretokenizer is the BPE encode's hot loop.
159. **`range_flags` is `upper_bound` written by hand, and the stdlib form costs a closure per
    probe.** `dasllama_unicode.das`'s binary search over the 1512-entry range table is
    `daslib/algorithm`'s `upper_bound(...) - 1` with the key unpacked in the comparator; the
    block-taking overload pays an invoke per compare, eleven per codepoint, on the pretokenizer's
    per-codepoint path. Done looks like: a comparator-inlining stdlib form (a generic over a
    key-extractor, or the block inlined by the JIT) measured at parity under `--tok`, then the
    fold; until then the hand loop stays.
160. **The knob accessor rail is ninety hand-written pairs.** Every runtime knob (`dasllama_math.das`
    :165-544, `dasllama_common.das`'s thresholds, A/B bools and clamps, `dasllama_par.das`,
    `dasllama_config.das`) is a global, a setter with its clamp and a getter written by hand,
    and `apply_box_profile_runtime_at` walks the same facts a third time. Done looks like: one
    knob declaration (name, default, clamp, env name, JSON key) generating the pair and the
    profile apply, the `[EnvConfig]` shape `ARCHITECTURE_RUNTIME.md#env-knobs` uses; the unused
    `set/get_embed_par_threshold` pair goes with it.
161. **`kq_fmt_of`'s native-knob gates branch on the format by hand.** Which formats a box's knobs
    admit natively is an if-ladder over the enum where every other lookup walks `kq_desc`. Done
    looks like: a native-knob predicate column on the descriptor row and the one site reading it.
162. **The kq batch gates hold kernels to a kernel.** `tests/test_prefill_cpu_kernels.das`'s
    `kq_batch_gate` and `tests/test_tts_blocks.das`'s kq rows hold `matmul_kq` / `matmul_kq_batch`
    to the per-row `dot_kq` of `tests/_kq_dot.das`, and `dot_kq`'s own plain-code oracle sits in
    `tests/test_kquant.das` - a different file, where `tests/REVIEW_KERNEL_CELLS.md` wants it in
    the cell or its file. Done looks like: an fp64 dequant-and-dot reference beside each gate, at
    the gate's shapes, so a kernel and its router can no longer be bit-equal and both wrong.
163. **Two gates the batched-decode review round named and did not build.** A `REVIEW.das` cell
    over `benchmarks/`, `harness/` and `performance/` that flags a def calling a model serving entry
    (`forward`, `eval`, `eval_batch`, a `forward_*` entry taking a `Session`) with no `[cold_path]`
    among its annotations - `REVIEW_HOT_PATH.md`'s measurement-driver rule made text-checkable; and
    a kernel cell that dumps a stamped instance's SPIR-V (`DASLLAMA_VK_SPV_DUMP`) and asserts its
    main loop's guard and inner bound read no push-constant or kargs field - `REVIEW_GPU_KERNEL_BODY.md`'s
    per-iteration-branch rule's stamped half. Done looks like: both cells green on the tree, the two
    rules' verification sentences retired.
164. **A board row's `sha` is the run-time HEAD, not the exe that timed it.** `lcpp_bench.das`
    stamps `git rev-parse HEAD` when the cell runs, so a released rig exe built at one commit
    stamps every later commit the author makes while the board mints - eleven rows of one M5 mint
    carried three shas for one binary, and `performance/REVIEW.md`'s build-that-timed-it rule
    was met by re-stamping them by hand to the sidecar's `engine_sha`. `gen_bench_records` guards
    only the exe's mtime against its sources. Done looks like: `daspkg release` bakes the build
    commit and a dirty flag into the bundle, the released exe stamps that and never HEAD (the
    `-jit` script keeps HEAD), and `gen_bench_records` refuses a mint whose exe carries a dirty
    stamp or whose HEAD moved since the exe was built.

167. **A sampler arm on `benchmarks/lcpp_bench.das`'s tg row.** The bench's only sampler knob
    is `--mtp-temp`, a temperature alone, so no board row holds a sampled decode rate and the
    candidate-list sampler's `PERF_LEDGER.md` entry reads its rates off `dasllama-cli`'s stats
    line. Done = `--temp/--top-k/--top-p` on the tg row, a `tg128@sampled` cell beside `tg128`,
    and the ledger entry re-minted from it.

172. **The n-gram hash table as a mapped view.** Qwen3.8-Flash-Next's `per_layer_token_embd` is
    28.8 GB of gather-only rows the load copies into `Model.ngram_tab`; every other read of a
    model file leaves the mapping when the load ends. Done = the table stays a borrowed view over
    a mapping the Model owns (the `.dlim` plane borrow is the precedent: `image_map` plus the
    finalizer's release), so a cold start pays no copy and the pages the OS evicts come back
    from the file. The image-mapped table is where the gather's cost shows: on the M5 Max the
    CPU gather of a 512-row window reads 51 ms with the pages warm (the `ple_gather` bucket, 11%
    of a 447 ms Metal pp512 window, the only host bucket) and seconds with them cold - the two
    pp512 runs after the image mint read 518 +/- 121 and 666 +/- 290 tok/s against 1293 +/- 31 warm,
    the 16 random 90-byte rows a token touches each faulting a 16 KB page from disk. The lever
    beyond the view is the gather on the device (the table as a Metal plane, the rows read where
    the key/value GEMMs consume them) or the table pinned resident where the box has the room.

173. **The CPU decode of Qwen3.8-Flash-Next is compute-bound in the IQ3_S expert GEMVs.** On the
    M5 Max at 18 threads the token reads 57 ms (17.5 tok/s in the profile window, 19.0 +/- 0.2 on
    the tg128 row; llama.cpp 19.9 +/- 0.4). The forward buckets per token: the gate/up expert
    GEMVs (`mm_moe`, IQ3_S) 22 ms for 14 MB of planes - 0.6 GB/s, a decode cost, not a
    bandwidth one; the attention block 18 ms (`mm_qkv` 8.8, `mm_wo` 3.4, `attn` 2.9); the
    hyper-connection mixes 5.4 ms; the down expert GEMVs (`mm_moe_dn`, iq4nl32 on the gen family)
    3.9 ms; the head 2.7 ms. The IQ3_S rail gathers each superblock's grid rows into a byte panel
    before its dots (`emit_iq3s_gather`), and that gather is the token's largest cost. The lever
    landed as the `iq3s4` served form (`ARCHITECTURE_ENGINE_FORMATS_TERMS.md#served-form`, the
    `DASLLAMA_IQ3S_SERVE` knob): on the same binary and box, warm passes, grid 134.1 +/- 2.0 pp512 /
    18.98 +/- 0.13 tg128 against lut 140.6 +/- 0.7 / 26.9 +/- 0.5 (llama.cpp 107.8 / 19.9); the decode
    profile 59.5 -> 40.3 ms a token, `mm_moe` 25.1 -> 6.7 ms, every other bucket unchanged (the
    attention block 20 ms, the hc mixes 6, `mm_moe_dn` 3.5-5, the head 2.9); the planar image
    98.1 -> 105.5 GB. Still open: the grid form's emitter path - a dword read of the qs column in
    the row-group form (`ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms` says it did not pay on the panel
    form's box; unmeasured on the M5) buys at most 1.3-1.5x on a bucket the codebook form beats 3.7x,
    so it is a GPU-rail question (Vulkan serves the `iq3s4` arithmetic form under `DASLLAMA_IQ3S_SERVE=auto`, Metal keeps the grid) more than a CPU one; the attention block
    (`mm_qkv` 8.8, `mm_wo` 3.4, `attn` 2.9 ms) is the CPU token's largest bucket now, and the
    Flash-Next CPU tg128 board row is not re-minted yet.

175. **A cold image costs its first tokens, not its map.** The Flash-Next planar image maps in 81 ms
    on a purged page cache and 65 ms warm; the decode profile's 128-token window (`decode_prof -n 128
    -t 18`, the lut image with the head) reads 99.8 ms a token cold against 39.5 warm, and the whole
    gap sits in the routed expert stacks - `mm_moe` 5.75 s against 0.85 s, `mm_moe_dn` 2.91 s
    against 0.45 s - while the attention block, the mixers and the head read the same in both
    windows, since every token touches their planes and the first fault warms them. Ten of 512
    experts a token fault their pages in one by one over the window. The mint pass itself is 57 s
    (planes write 44 s at 2.1 GB/s). `prefetch_map` (madvise WILLNEED / PrefetchVirtualMemory) on
    the image map is SYNCHRONOUS on macOS: behind a purge it reads the 103 GB in 15.0 s at the map
    and the window then runs warm (40.2 ms a token), so the cold process wall stays 41 s either way,
    and a WARM map pays 2.5 s for the page walk in place of 65 ms - so it rides its own knob,
    `DASLLAMA_PREFETCH_IMAGE`, off by default. Open = whether the server arms it (a process that runs
    for hours pays 2.5 s once), and a pool-side sequential touch of the routed experts' stacks alone
    (not the gather-only PLE table, not the planes the first token warms) as the arm that moves the
    total: the window's random 4 KiB faults read a fraction of the image slower than a sequential
    pass reads the stacks.

176. **The `yarn_log_multiplier` YaRN arm.** The loader refuses a file whose
    `rope.scaling.yarn_log_multiplier` is not 0 (the DeepSeek-2 lineage replaces the 0.1 in the
    `1 + 0.1 ln(s)` magnitude with it, and the cancel-and-reapply the reference does around the
    stored `attn_factor` is unwritten). Done = the arm, on a DeepSeek-class carrier that ships the key.

177. **The CPU verify writes every row's n-gram ring slot, and the ring is exactly the conv
    window.** `ple_apply_row` lands row p's conv input at slot `(pos + p) % rows` before its own conv
    reads, in row order, so within one batch no row reads a later row's slot; but slot `pos + p`
    aliases position `pos + p - rows`, the oldest tap of the conv at `pos + p - 1`. At depth 1 the
    rejected row's slot is one no later conv reads; at depth 2 and past, a rejected row `p >= a + 2`
    clobbers a slot the conv at the next real token (`pos + a + 1`) still reads.
    `mtp_state_snapshot` saves the whole ring beside the window and `mtp_state_restore` puts both
    back (`test_mtp_snapshot.das` holds the round trip); the Metal verify takes the prefill's panel
    form and commits the accepted rows alone (`commit_ple_rows`). Done = every reject path of the
    CPU round at depth 2 and past goes through that restore, held by a depth-2 forced-reject leg on
    the Flash-Next counting fixture (`mtp_flashnext_invariance_cell`, `tests/_mtp_cpu_cells.das`;
    the depth-1 leg cannot see it).

178. **A CPU verify of two rows costs two decode steps on Flash-Next.** `ffn_moe_prefill` takes the
    per-position GEMV route under `ATTN_NARROW_NPOS`, which took the verify from 77 to 67 ms, and the
    rest of the 2x is the dense sites' q8q8 tile padding two rows to a four-token tile - the
    speculative round on the CPU rail is slower than plain decode on this model (CPU tg128 with MTP
    is a loss at 75% accept). Done = a two-token tile or a GEMV-pair route for the narrow verify's
    dense sites, measured as the CPU `--mtp-ab` row.
168. **`harness/tune_kernels.das`'s validation re-times CPU benches after the backend pin.**
   `run_validation` re-runs the changed CPU benches after `dot_q8q8_laneq4x4` has pinned one
   matmul backend for the rest of the process, so a re-timed bench runs against the pinned
   backend instead of the one it would have picked - the ordering `harness/REVIEW.md`'s timing
   rule forbids for a new timing. Done = the validation pass orders its re-runs ahead of the
   pinning bench, or re-runs them in a child process, and a cell holds the order.
169. **`generate_spirv` gained a positional `precise : bool` ahead of `var reflection`.** The
   `precise` shader property (`modules/dasSpirv/ARCHITECTURE.md`, the `precise` section) landed
   as a positional parameter before `var reflection : SpirvReflection` in `generate_spirv`'s
   signature, so every external caller of the emitter - a module repo compiling kernels against
   dasSpirv - stops compiling until it passes the flag: the sweep `skills/internal/abi_break_sweep.md`
   describes is owed. A trailing defaulted parameter (after `kernel_self`) would have kept every
   caller compiling. Done = the sweep run over the external module repos, or the parameter moved
   to the defaulted tail before the next release.

170. **The jfk twin cells read a clip nobody can fetch.** `tests/_tower_twin.das` reads `jfk.wav`
   from the models dir, a copy each box stocks by hand, and `test_whisper.das` reads
   `gemma4a_test2.wav` from the ASR corpus folder, the one corpus clip with no traceable
   provenance (`performance/profile_common.das`). `tests/REVIEW_MEDIA_CELLS.md` admits only a clip
   the test builds, the repository tracks, or `performance/setup_asr_rig.das` fetches, so both
   cells stand against it until the rig fetches jfk (it is whisper.cpp's sample) and the gemma4a
   clip is replaced by a traceable one or built by the test. Done = both clips come from the rig
   or the repository and the cells' expectations are re-pinned on them.

182. **`test_scheduler_media_splice`'s span control reads vacuous on the Zen2 box.** The cell's
   "the span moves the stream (the flag is load-bearing here)" assert - eight greedy SmolLM2 tokens
   under the non-causal span `[1, np)` must differ from the causal stream's - fails on Boris's box
   (Windows, the x64-gen JIT backend, `DASLLAMA_GPU` armed or not, single-threaded or not) with the
   two streams equal, on master's code (the arc base 20981ff0b reads the same), while the pod's
   Linux runs pass it; a near-tie the box's kernels round the other way, so the control cannot tell
   a working flag from a dropped one here. Done = a control that reads on both boxes - a logits
   witness of the span rows against the causal rows, or a prompt whose top-1 the span moves on
   every backend.

184. **The fp16 tiles are unwritten.** The fp16 tiles of Granite Rapids (`amx-fp16`, probed,
   gating nothing) are a perm variant of the bf16 emitter with `TDPFP16PS` and an f16 panel - the
   same panel companions with an f16 convert in place of the bf16 one, an f16 activation widen,
   and one more decline rail. Done = the variant raced against the bf16 crown on an AMX box.
185. **The confirm arm reads an empty stamp from its child.** `confirm_winner` in
   `harness/gen_tune_probe.das` logs `arm expected stamp '<seat>' but the child stamped '' -
   scoring 0` for both arms and then scores them anyway (the mint on `i-02a87cabc8fcd2e4c`
   confirmed the q8 bf16 crown on those scores). Done = the child's stamp line reaches the parser,
   or the check is dropped as the dead code it is.
188. **The bf16 panel scatter is written three times.** The
   folds left unapplied: the int8 walk inside `kq_batch_cell_gen` onto `bf16_walk` (the same
   control flow at one group and the tile's four tokens, and since the walk's `tile4` arm the
   same walk `kq_batch_cell_bf16` runs on a range shorter than the tile - it needs its own
   before/after pair);
   `q8q8_bias_sums` onto `b32g_fill_bsums` under a scale argument (the folded prologue emits
   different IR, so it needs a before/after race too);
   `q8q8_panel_gen` and its s16 twin over one row scatter shared with `kq_panel_rows_bf16` (a
   shared reference body is left out of line in the panel stubs' clones - a race too). Done = each fold applied and the
   x64 emission rail and the AMX TEST gate green, or the fold refused in an architecture section.
189. **A superblock family's bf16 crown passes no end-to-end confirm.** `confirm_winner` runs for
   the q8 family alone, so a k/iq family's `amx_bf16` crown is the one-lane race's verdict; on
   Granite Rapids the carriers confirm it by hand (`PERF_LEDGER.md`, the AMX bf16 tile arc), and
   Sapphire Rapids - the same `x86-amx` class - is unmeasured. Done = the confirm races one
   superblock carrier (`DASLLAMA_CONFIRM_MODEL`'s K-quant twin), or a Sapphire Rapids carrier row
   in the ledger.
190. **The bf16 walk's token block is one number for every shape and every lane count.**
   `bf16_token_block` answers 512 in whole tiles, and a kernel race splits on the weight's
   output width and on the lanes a core carries. The race [debug-jit]: Granite Rapids
   `c8i.4xlarge` (8 cores), `DASLLAMA_ALLOW_UNTUNED=1 DAS_JOBQUE_THREADS=<lanes> bin/daslang -jit
   -no-module-cache modules/dasLLAMA/harness/token_block_race.das` (the `x86-amx` class profile,
   `DAS_TUNE_POLICY` unset), k4 on the `x64-gen` backend at tile form 2 and ntok 512, the second
   of two passes a lane count; best ms (cv %) at a block of 128 / 256 / 384 / 512. K 8192 x 2048
   rows: 4.169 (0.3) / 3.648 (0.4) / 3.673 (0.4) / 3.415 (0.4) at 16 lanes, 4.525 (2.6) / 4.028
   (1.8) / 4.016 (1.3) / 3.782 (2.6) at 8. K 2560 x 9728 rows: 4.774 (1.0) / 4.107 (0.9) / 4.513
   (1.5) / 4.269 (2.8) at 16 lanes, 4.498 (1.0) / 3.562 (2.9) / 4.165 (1.0) / 5.148 (2.1) at 8.
   K 2048 x 8192 rows: 3.489 (1.0) / 2.822 (1.6) / 2.871 (1.1) / 3.079 (1.4) at 16 lanes, 3.114
   (2.7) / 2.547 (2.6) / 2.592 (1.9) / 2.830 (2.0) at 8. Done = the block a tuner knob raced per
   lanes-per-core regime, confirmed end to end on the 1B and 4B carriers.
191. **The generated tier branches on format ids as literals.** The emitter reads `te.kq == 33`
   and the runtime ladders `fmt == 4` (`kq_layout_of`), and the bf16 panel code follows them
   (`kq_is_grid`, `panel_scales`, `panel_quads`, `panel_ioff`, the panel stubs' ids, and
   `kq_ref_row_dot`'s
   ladder, which spells the id set of `kq_reads_packed_planes`), with `256l` and `32l`
   for the superblock and block widths; `REVIEW_KQ_FORMATS.md` wants the id resolved through
   `kq_fmt_of_id` and the widths by name. Done = the generated tier's ladders over `KqFmt`
   members, old and new in one pass, the x64 emission rail and the AMX TEST gate green.
193. **The cells the kernel-unit definition reaches through a helper are unaudited.** A cell
   that runs a kernel through a helper in its file or a `_*.das` module (`_kq_dot.das`,
   `_metal_kernel_common.das`) is a kernel-unit cell (`tests/REVIEW_KERNEL_CELLS.md`), and owes
   the CPU-oracle compare, the sentinel fill, the control and the logged largest difference; no
   pass has read those cells against the rules. Done = each such cell read, fixed or recorded.
194. **No gate holds a class profile to the scope's kernel census.** A
   `performance/defaults/<class>.tune-defaults.json` that lacks a kernel the `dasllama` scope
   demands reads incomplete on every box that adopts it, and the box re-runs the tuner at each
   start; `performance/REVIEW.das` checks the provenance and not the kernel set. Done = the gate
   compares each profile's kernel names with the scope's `[tune]` / `[tuned]` census and reds a
   missing or an unknown name.
195. **Sixteen loops that ask to vectorize do not, on arm64, and nothing names them.** A cold
   `-jit` compile of `utils/dasllama-server/cli.das` (repo root) on an Apple M5 Max,
   `DAS_TUNE_POLICY` unset, prints sixteen `loop not vectorized` warnings, each beside a remark
   with its reason - fourteen `instruction return type cannot be vectorized`, two `call
   instruction cannot be vectorized` - and each at `<unknown>`, so the loop and its module are
   unread. Done = each loop named (the emitter attaches a location to a loop it hints), then
   vectorized or its hint dropped.
196. **Test and harness fixtures are written more than once.** The K-quant planes with their
   Q8_K activations: `build_planes` (`harness/token_block_race.das`), `build_pool` and the
   activation block under it (`harness/moe_kq_probe.das`), `build_kq_fixture`
   (`harness/gen_tune_probe.das`), beside `build_kq_region` (`tests/_kq_fixtures.das`). The
   bf16 envelope, 1e-2 of the image's largest magnitude: `BF16_ENVELOPE_REL` with
   `bf16_envelope` (`harness/_gen_probe_fixture.das`), the `BF16_ENVELOPE` bar
   (`tests/test_prefill_cpu_kernels.das`), `held_bf16` (`tests/test_q8q8_family.das`). The
   two-thread race: `walk_thread` with `walk_two_contexts` beside `plane_thread` with
   `xbf16_two_contexts` (`tests/test_prefill_cpu_kernels.das`), one start barrier, round loop and
   assert set under two round bodies. The server rig: `with_mtp_server`
   (`utils/dasllama-server/test_openai_server_mtp.das`, repo root) spells the Metal mode as a
   `bool` where `with_llama_server` takes a `MetalMode`, and the ready poll is written in every
   `with_*_server` rig of that folder. Elapsed seconds off `get_time_usec`:
   `tests/fio/popen.das`, `seconds_since` (`utils/internal/preflight/main.das`),
   `now_seconds` (`utils/watchdog/watchdog.das`), all repo root. Done = one fixture module the
   tests and the harness both require for the planes and the envelope, one two-thread helper
   taking the round's body, the rigs' boot and ready poll in `_server_rig.das`, and an elapsed
   seconds builtin beside `get_time_usec` - each with the suites that read it green, or the fold
   refused by name.
197. **The `tile4` companion's shape is three constants no tuner races.** `tile4_perm`
   (`dasllama/dasllama_gemm_gen.das`) stamps an amx perm's 4-token vector tile at kstep 4,
   nrsplit 4 and a 2048-byte prefetch distance, for every family and every shape, off one race
   on Granite Rapids over q8 planes (`harness/tile4_race.das`; `PERF_LEDGER.md`, the AMX
   short-batch arc); a superblock family's prefetch distance and Sapphire Rapids are unraced.
   Done = the `tile4` a tuner seat raced per family at ntok 4, or the race run over a superblock
   plane and on Sapphire Rapids.
198. **The reference-build tool applies its patch on a shallow clone and fails late.**
   `benchmarks/setup_lcpp_ref.das` lays `mtmd-timing.patch` by three-way merge, which needs the
   blob of the commit the patch was cut at; on a shallow `--src` the apply stops at git's own
   `repository lacks the necessary blob` after the worktree is made, and `BRINGUP.md` carries the
   trap as prose. Done = the tool reads `git rev-parse --is-shallow-repository` before it makes
   the worktree and refuses a shallow `--src` by name with the `fetch --unshallow` line, and the
   `BRINGUP.md` paragraph goes.
199. **The 4-row decode step on the `x86-amx` class is unread past the weight GEMMs.** The
   `tile4` walk covers the FFN and the projections' tiles; the per-row attention, the classifier
   and the per-layer embedding at four rows have no reading on the landed walk. Done =
   `benchmarks/decode_prof.das` at 1 and 4 rows on a q8 carrier, the largest bucket that grows
   faster than the rows fixed or named here.
200. **The q8q8 grid's prefetch row prefetches nothing.** The `[tune_perm]` row `dot =
   "vpdpbusd", width = 512, mr = 16, kstep = 2, gkstep = 2, bias = 128, prefetch = 2048`
   (`dasllama/dasllama_math_gen.das`) spells the distance `prefetch`, and the generators read `pf`
   (`parse_perm`, `dasllama/dasllama_gemm_gen.das`): the row emits the crown beside it, the tuner
   races one kernel twice, and the GEMV's weight stream has no raced prefetch on any class - the
   stream a one-row decode step reads, as the four-row step reads its tile4's. Done = the row
   spelled `pf`, its GEMV prefetch in the x64 emission rail and raced on an avx512 box (the class
   profiles re-exported where a crown moves), or the row deleted.
201. **Checklist defects the AMX short-batch audit round named.** `REVIEW_HOT_PATH.md`'s
   `[cold_path]`-on-rig-functions rule needs a call-graph walk per changed function and is broken
   across the rig folders unnoticed - a `REVIEW.das` gate. Instruments `benchmarks/REVIEW.md`'s
   report-line, `tune_gate` and `ATTRIBUTION SWEEP` rules name and the code never met:
   `tune_kernels`' and `gen_tune_probe`'s report lines print no reference verdict or bound,
   `kq_kernel_bench` and `gemm_1core_probe` call no `tune_gate`, and `gemm_1core_probe`'s focus
   mode carries no `ATTRIBUTION SWEEP` line. Done = the gate lands, and each named instrument meets
   the rule or the rule is refused by name.
202. **The NaN-safe compare rule has no gate.** `tests/REVIEW.md` binds a float compare against
   a bar a diff adds or changes to read a NaN as outside it; nothing mechanical checks it, and the shape - a
   bar test spelled `d > bar`, or a largest difference kept with `max(m, d)` - recurs across the
   folder's files that predate the rule. Done = a `REVIEW.das` gate over `tests/` that fails on the
   NaN-blind shapes in a compare against a bar, with a fixture of both spellings, and each file it
   finds converted, or listed in this row with the reason.
203. **`dot_q8q8_laneq4x4` rejects every variant on the M5 Max.** `harness/tune_kernels.das` races
   its seven variants and all seven fail the tolerance gate, so the kernel is never tuned on that
   box and keeps its default. Done = the failing element and its relative error read from one
   run, and the variant or the gate fixed so at least one variant passes, or the kernel's race
   dropped on arm64 with the reason here.
204. **`daslib/clargs` skips an argument no flag matches.** A `[CommandLineArgs]` tool given a
   mistyped or single-dash flag (`kq_kernel_bench.das -n 256`, where only `--n` exists) runs on
   its defaults and says nothing. The same bench takes `--base-offset -64` and crashes on an
   array index. Done = the generated parser rejects an unknown argument with the tool's usage
   and a non-zero exit code (every in-tree `[CommandLineArgs]` tool re-checked for arguments it
   passes through), and the bench refuses a negative base offset.
206. **Lint skips every module whose name reads as a lint fixture.** `daslib/lint_config.das`'s
   `is_lint_fixture_name` treats an underscore-led file name holding `fixture` as a lint-rule
   fixture, so `tests/_kq_fixtures.das`, `tests/_vk_kq_fixtures.das` and the harness's
   `_*_fixture.das` modules are never linted by the lanes; `--lint-fixtures` reaches them by hand.
   Done = the fixture convention narrowed to the lint rules' own fixture folders, and those
   modules linted clean in the lanes.
207. **The server measures the chunk for a stall limit.** `--chunk` is a token count, so the
   stall a decoding stream waits out while another prompt prefills is the model's and the box's:
   64 tokens is 50 ms on a 0.8B and 460 ms on a 7B (`PERF_LEDGER.md`, the CPU chunk entry). Done =
   a measure action on the server (the control page and a route) that times the loaded model's
   prefill at a few chunk sizes and sets the largest chunk whose stall fits a limit the user gives.
208. **A model load or an activate holds the engine.** The server's engine thread owns every LLM
   slot, so `POST /v1/models/load`, `/unload` and `/v1/models/activate` run in-handler and every
   slot's streams stall for their length; the front answers the status routes and the speech
   thread the speech routes meanwhile. Done = a thread a slot (the engine one instance among
   several, a model loaded by the thread that serves it), so one slot's load holds no other's stream.
209. **An activate while streams are live is refused.** `POST /v1/models/activate` answers 409
   ("retry when idle") and the caller retries. Done = the switch queued and taken at the next idle
   gap (202 and a pending state on the stats surface and the page), with a rule for the requests
   that arrive while it is pending.
210. **An image stream neither reads nor writes the prefix cache.** A second question about the
   same image under the same system line re-encodes the image and prefills its rows again, where
   a server that keeps the image's rows answers it from its cache
   (`harness/served_bench.das --image <file>` prints both walls: the first token, and asked
   again). Done = the image's soft-token rows keyed in the cache (by the image's bytes and the
   encoder), a turn that repeats the image attaching them, and the encode skipped for an image
   already encoded.
211. **A speech or media worker releases its channels after its last event.** The worker pushes
   `stopped` and then drops its references, so the thread that removes the channel can find it
   still held ("channel being deleted while being used"); the front and the speech thread give
   the reference up with the channel's pending count in one step and their owner joins. Several
   workers share one events channel, so the count does not fit them as it stands. Done = a worker
   exit the owner can wait on - a status a worker, or the count sized to the workers.

212. **A request served off the prefix cache can answer differently from its cold run.** A cached run attaches
    every row of the prompt but its last token's and evals that token alone, where the cold run evaled it
    inside the prefill batch. On SmolLM2-135M Q8_0 on the CPU, a 138-token prompt (the model's default system
    line and the robot story of `utils/dasllama-server/test_openai_server.das`) reads "eyes sparkle"
    cold and "eyes light up" off the cache under greedy sampling, the two parting at the fifth generated
    token; a 117-token prompt reads the same both ways, and two cached runs always agree. The classic
    attention mode set in the server's thread did not close it, which a rounding difference alone would
    predict it to. The work: the cached K/V rows against a cold prefill's row by row at that prompt, to name
    the row that differs and whether it is the last token's alone; then either the cold run's last row
    evaled as the cached run evals it, or the difference stated in the server's README.
213. **The module's `.das` lines run past the repo's line-length limits (code 100 columns, a comment
    70), and `modules/dasLLAMA/.lint_config` and `utils/dasllama-server/.lint_config` leave both
    measures unchecked in the module and its server.** The sweep, after
    the 0.6.5 release: wrap every line over the limit by hand - a continuation line starting with `+`
    or `-` is its own statement, so an arithmetic tail goes inside `(...)` and a kernel stamp's MSL or
    SPIR-V text splits at its own grammar - then delete the `[line_length]` table and the file, so the
    repo limits bind the folder; the kernels and model-free suites on both homes hold the wrapped tree.

215. **Checklist grooming - the prefill rotation arc's round.** The rule-document round over the arc's diff (one
    review-md auditor a checklist, two dragon passes a changed document) left the structural findings it could not
    land as wording: in `REVIEW_GPU_VULKAN.md` the two serving-gate rules carry one definition twice (merge them under one
    prefix definition), the `unpack8` rule carries its measured exception in the text (the GEMM document's section holds
    it), the availability-flag rule describes rather than binds (a ban, or a `REVIEW.das` check on writes outside
    `vk_rdec_prepare`), the `vk_moe_init` and slab rules each hold several duties, the K/V codec rule lists today's codecs
    where `RDec.kv_dt`'s storage types are the property, and the `DASLLAMA_VK_SPV_DUMP` rule repeats
    `REVIEW_GPU_KERNEL_CLASSES.md`'s; in `REVIEW_GPU.md` "retained reference" and the two arm ledgers are undefined in the
    opening, the one-backend asymmetry rule and the cache-key rule carry carve-outs; in `REVIEW.md` the
    `REVIEW_OVERRIDES.md` route depends on that checklist's definition and the out-of-folder test ledger sits in
    `tests/CLAUDE.md`; in `REVIEW_GPU_RESIDENT.md` the two resident-override rules merge (the codec mismatch declines by
    name) and the bake-trim rule's "the three" names nothing; in `REVIEW_GPU_KERNEL_CLASSES.md` the PR-body kind
    statement is a duty in disguise; in `REVIEW_GPU_RACE.md` the output-buffer rule's ledger exception, the two warm-up
    rules, and "variable region", "crown" and "ranking-input branch" undefined; in `tests/REVIEW_KERNEL_CELLS.md` the
    bit-identity rule's head against its tail and the definitions wall; in `tests/REVIEW_PINNED_GATES.md` (the parent, not its kernel-gate companion) the kept-in-
    step rule split in three with its census arm (automated in `REVIEW.das`) deleted, the tolerance rule's binding, and
    two `REVIEW.das` checks (every pinned entry resolves, every pinned file sits in a `run.das` suite); in the repo's
    `src/builtin/REVIEW.md` the serializer rules into a routed companion, the bind-flavor rule's exception sentence,
    "warm start" and the wrapper tables named; in `doc/REVIEW.md` the fetch/run/type rule into a `doc/source/`
    checklist; in `utils/REVIEW.md` "pull-request lane", "skip-path assertion" and the `watchdog.json` rule's one
    reading; in `utils/dasllama-server/REVIEW.md` a `REVIEW.das` check that every text field of the wire structs is
    sanitized; in `harness/REVIEW.md` `check_last_bench_row` extended to the pin-order property and the prose rule
    deleted; in `modules/REVIEW_SHADER_EMITTERS.md` the emitted-shape definition against the template-constant carve-out
    and the two global-rooted-array rules merged; and the benchmarks and performance checklists' definition blocks as
    lists. Done = the rule-doc PR this ledger already owes carries them, each a rewrite under `skills/review_md.md`, two
    dragon passes a document, none a ruling.

216. **Checklist grooming - the long-prompt pass's round.** The rule-document round over the pass's diff left these
    for the rule-doc PR, each a rewrite under `skills/review_md.md`, two dragon passes a document, none a ruling: in
    `benchmarks/REVIEW.md` the 330-word glossary as one short line a term with its mechanism prose in
    `ARCHITECTURE_MEASUREMENT.md`, the GPU-race routing clause the folder walk can never fire, and the warmup and
    refusal rules' shared trigger named once; in `tests/REVIEW.md` the exact-compare rule keyed on a fact a reviewer
    can check (a cell's asserted top-two logit gap, or the prompt class it exempts) instead of "a prompt whose
    continuation can tie", the engine-side duty that falsifies a `tests/CLAUDE.md` entry moved to the module checklist,
    the arm census as a `REVIEW.das` gate over every `arm_on` literal, and `tests/REVIEW_KERNEL_CELLS.md`'s grid-formula
    rule routed from the module checklist with "the same count for every input (the dispatcher's count function)" in
    place of "that same expression", its opening block restored and its definitions one line a term; in
    `modules/REVIEW_SHADER_EMITTERS.md` the shape-constant definition by the property (an index stride into a
    fixed-extent array), the routing by kind (a kernel-declaring file, a file it requires, a dispatch or allocation that
    binds such a kernel), the emitted-claim rule firing on any named property of the artifact, the two read-bounds rules
    merged, and `modules/REVIEW.md`'s `bind_*.das` aside cut; in `REVIEW.md` here the race-figure rule's candidate list
    as a property, the weight-format routing settled for a K/V codec literal, `REVIEW_GPU_KERNEL_BODY.md`'s "value" (a
    lane's input or the branch outcome), `REVIEW_MEMORY.md`'s size-formula trigger in both directions, the announce rule
    for a knob with no announce, the command-line-and-commit check made once across `REVIEW_GPU_RACE.md` and
    `REVIEW_MEASUREMENT.md`, "race" settled for a codec comparison, the log-latch reading of `REVIEW_GPU.md`'s
    model-swap rule, `REVIEW_GPU_VULKAN.md`'s "these three files", the two opening blocks off the prescribed form, and
    the tower routing by reachability over file location. Done = the rule-doc PR carries them.

218. **The speculative round loses on the served turn on Metal where `lcpp_bench` wins.** Served at one stream (the
    IQ4_XS-pure 35B, reply 200, 5 reps, the box knob's depth 1, 2026-10-20, M5): decode off 182.9 / 171.7 tok/s at 3k /
    9k, `--mtp` 176.6 / 161.0 (cv 4 %), `--mtp --mtp-accept typical` 174.7 / 163.2 (cv 3.4-3.8 %) - three to six percent
    under off, while `lcpp_bench --mtp-ab` reads greedy depth 1 at 1.14 on the UD-Q4_K_M twin and the 2026-10-13 served
    rows carried the same loss before the seats (157/148 on against 178/168 off). The round is the same code on both
    instruments; the difference is the server's tick around it. Done = a step trace of a served speculative stream against
    the bench's loop (the scheduler's per-round work, the paged session's per-tick cost, the pick and selection landings
    under the server's sampler, the SSE path) naming where the margin goes, and the served decode at or above off on this
    file at depth 1.


220. **The CPU batched decode row (`tg128@4`) has never been profiled on a routed model.** On the release-17 board
    gpt-oss-20b mxfp4 reads 0.72 of llama.cpp's batched decode on Zen4 (AWS m7a, 46.9 against 64.7 tok/s) and 0.94 on
    the M5 Max; Qwen3.6-35B-A3B UD-Q4_K_M reads 0.94 on the M5; the dense carriers sit at 0.98-0.99 on Zen4
    (`PERF_LEDGER.md`, the 2026-10-22 release-17 boards entry). Done = a `forward_profile` split of the batched step
    against the single-stream step on both routed carriers (the expert GEMMs at four rows, the lane split, the router
    and combine per row) naming where the batch loses its sharing, and the routed carriers' batched row at or above
    llama.cpp's on both boxes - `bin/daslang modules/dasLLAMA/performance/gen_bench_records.das -- -w llm --backend cpu
    -o gpt-oss-20b-mxfp4` and `-o Qwen3.6-35B-A3B-MTP-UD-Q4_K_M` on an AWS m7a box and the M5 Max, `--ref-clean`
    naming the clean-cpu `llama-bench` `benchmarks/setup_lcpp_ref.das` builds at `DEFAULT_REF_SHA` (its sibling
    `llama-batched-bench` times the reference's `tg128@4`), no other environment setting.

222. **The Vulkan board measures the LLM workload alone.** `gen_bench_records` runs its Vulkan leg on the LLM and TTS
    passes only (the TTS rows are row 321's): the ASR and image-chat passes carry Metal and CPU legs and no Vulkan one, and
    no GPU reference is paired for them off Apple (the Metal legs pair whisper-cli's and mtmd's Metal builds, NeMo on MPS
    and mlx-audio). The engine serves those workloads on Vulkan - the whisper, parakeet, canary and gemma4a towers and the
    ASR decoder each hold their parity cells - so the release-17 pod board (RTX PRO 4500) carries six LLM pairs and no
    audio or image row. Done = a Vulkan leg on the asr and image passes, each das cell paired with the reference's own GPU
    build (a whisper.cpp and an mtmd Vulkan build at `-ngl 99`, NeMo on CUDA) through `asr_gpu_pair_tool`,
    `gpu_leg_refusal` admitting them, `test_gen_records_args.das` holding the pairing, and the pod board re-measured with
    those rows - `DASLLAMA_GPU=1 bin/daslang modules/dasLLAMA/performance/gen_bench_records.das -- --legs vulkan -w all
    --ref-vulkan <the vulkan flavor's llama-bench>` on a dasVulkan build on the RunPod RTX PRO 4500 pod, `WHISPER_CPP`,
    `MTMD_BIN` and `NEMO_PY` naming those Vulkan and CUDA reference builds.

223. **NeMo's Canary-Qwen `generate` on MPS answers a 3-token stub, and why is unknown.** The Metal reference row of
    Canary-Qwen 2.5B (`benchmarks/asr/canary_qwen_bench.py --device mps`, nemo 3.1.0 / torch 2.12.1, the same HF snapshot
    either way) sometimes returns a stub under the bench's eight-id bar (`rep_is_degenerate`) in place of the jfk
    transcript: run to run on the M5 Max, one process transcribes jfk every call, another answers the stub on its first
    call and the transcript after it, a third answers the stub on every call of the process. The CPU arm never stubs. The bench discards a stub (`rep_is_degenerate`),
    runs an untimed warm-up first and re-runs a stubbed rep up to `--retries` times, so a one-off stub costs nothing - but
    a process stuck on stubs lands no row, and the board keeps the last good one. Done = the cause named (an MPS kernel,
    the SALM prompt path, the audio locator's embedding on the device - a dumped stub's logits against a transcript's say
    which), the bench either fixing it or refusing the arm by name, and the reference row landing on every sweep.

224. **Two llama-mtmd-cli image cells contradict the reference's own numbers, and the board withholds them.** Its
    Qwen image turn's prefill (`img:pp`) reads an order under its own text prefill on the same model - Qwen3-VL-4B Q8_0
    on the M5 CPU: 30 tok/s against llama-bench's pp512 of 222 - and on Metal 441 tok/s against 2108 for gemma-4-E4B's
    image turn on the same GPU; Qwen2.5-Omni-3B the same on every box. Its gemma-4-E4B vision encode (`img:enc`) on
    the ARM CPUs reads 10.8-13.6 s (the M5 Max, Graviton4) where the same model and picture encode in 0.43-0.73 s on
    the x86 boards (`PERF_LEDGER.md`, the 2026-10-22 release-17 boards entry). `records/annotations.json` voids those
    cells (`void_clips`), so neither site prints the cell or a ratio off it. Done = each named - mtmd's M-RoPE image
    chunk evaluated as something other than one prefill batch, and an op of gemma-4's vision tower with no ARM CPU path,
    or our pairing timing the wrong span - and the cells either re-measured on a corrected reference invocation with the
    voids dropped, or kept voided with the cause written in the note. The re-measure is `bin/daslang
    modules/dasLLAMA/performance/gen_bench_records.das -- -w image --backend cpu -o <model>` (and `--backend metal` for
    the Qwen Metal cell) on the M5 Max, a Graviton4 and an x86 board, `--ref-clean` / `--ref-stock` naming the
    `llama-bench` builds whose sibling `llama-mtmd-cli` `benchmarks/setup_lcpp_ref.das` patches and builds at
    `DEFAULT_REF_SHA`, no other environment setting.

225. **The Granite Rapids board's prefill trails llama.cpp's further than every other board's.** On AWS m8i
    (Xeon 6975P-C, 8 cores with SMT, the x86-amx class) the release-17 pp512 ratios read Qwen3.6-35B-A3B UD-Q4_K_M
    0.91x (119.7 tok/s), gpt-oss-20b 1.95x, gemma-4-E4B 1.21x, Qwen3-VL-4B 1.60x, where the Zen4 board (EPYC 9R14,
    16 cores) reads 2.34x (424.8), 2.55x, 1.82x, 2.45x and Graviton4 2.26x, 2.16x, 1.76x, 1.84x; decode sits with
    the other boards (`PERF_LEDGER.md`, the 2026-10-22 release-17 boards entry). Against its own release-16 rows the
    board's prefill moved up 1-12 %, so this is the AMX prefill path's
    standing, not a regression; the routed 35B, far under half the Zen4 rate, says the expert GEMMs lose most -
    an AMX tile load off a 64-byte boundary (an expert slice, a panel's row stride, the bf16 activation plane) is a
    candidate. Done = a `forward_profile` of the 35B and E4B prefill on a c8i/m8i box naming the losing kernels, the
    tile loads' alignment checked on the served planes, and the pp512 ratios at the Zen4 board's standing - `bin/daslang
    modules/dasLLAMA/performance/gen_bench_records.das -- -w llm --backend cpu -o <model>` over the four carriers on an
    AWS m8i box, `--ref-clean` naming the clean-cpu `llama-bench` `benchmarks/setup_lcpp_ref.das` builds at
    `DEFAULT_REF_SHA`, no other environment setting.

228. **Vulkan-only text inside the shared companions.** The sections that moved whole from the Vulkan documents into
    `ARCHITECTURE_GPU_SHARED_GEMM.md`, `ARCHITECTURE_GPU_SHARED_ROWS.md` and `ARCHITECTURE_GPU_SHARED_ATTN.md` keep their
    `vk-` anchor names (every citer names them) and, in the block codecs' case, a NextN paragraph that is the Vulkan
    home's alone. Done = the NextN paragraph back in `ARCHITECTURE_GPU_VULKAN_MTP.md` under its own anchor, cited from
    the Vulkan driver; the anchor names stay unless a rename pays for its citer churn.

229. **The Vulkan home's own copies of shared bodies.** `DecCombineT` is `GkMoeCombine` plus a residual epilogue;
    `Q8ActRqB` is `ActRqT` plus the biased arm `ActF16T` carries; `Q8Batch.run` is `Blk32BatchT`'s pass over the Q8_0
    decode; the `KqBatch*` sdot4 leaves spell every superblock format's block decode a second time beside the shared
    `<Fmt>GemvT.blk_decode` (the same plane word offsets, the same scale terms); `F16GemmCm2` / `F16GemmKhr` and
    `RouterGemm` / `F32GemmT` differ on the matrix primitive and the tile geometry alone. Done = a `RESID` constant on
    `GkMoeCombine`, a `BIASED` constant on `ActRqT`, a q8 tag for `blk32_quad` / `blk32_scale`, per-format
    `[template(fmt)]` decode functions the sdot4 leaves and the GEMV templates both call, each fold measured on the pod
    (`vk_gemm_probe`) before it lands.

230. **The per-32 and nibble-superblock cm2 decode templates fold.** `Q51Cm2T`, `Q4032Cm2T`, `Mx4Cm2T` (and their
    constant-only children) share every nibble line and differ in the scale read and the per-element law; `K4Cm2T` and
    `Q40Cm2T` differ in the sub-block scale source and the linear law; the per-32 cm2 scale reads are spelled inline at
    thirteen sites where `blk32_scale` exists. Done = one `Blk32Cm2T` over the format tag with the law as a
    `[template(fmt)]` overload, a `sub_scale` hook on the nibble superblock template, the inline scale reads through
    `blk32_scale`; the 146 cm2 column leaves (89 Vulkan, 57 CUDA) then stamp from one macro over `KqFmt`, as
    `kq_tile_stamp` already generates their ladders.

232. **Dead constants and fields the stamps all set alike.** `GkQknRopeKv.LANES` / `EPT` (every stamp 256 and 1; the
    `EPT` loops collapse to one pair a thread), `GkPostAddLnArgs.rows` (31 writers, no kernel reads it),
    `KqCm2BatchT.DECVEC` (nothing overrides it since the opt-outs closed; `REVIEW_GPU_VULKAN_TILES.md` still names it as the
    format's lever, so the rule goes with it), `gemv_grid_fmt` omitting iq3s where the CPU chain's grid list carries it.
    Done = each deleted with its branches, the rule text following, the iq3s lane rule measured before it changes.

233. **The kernel cells copy their fixture halves across homes.** `test_cuda_kernels.das`'s codec and feed arms are
    reduced copies of the Vulkan cells' (fixture, oracle, control), the dispatch the only axis; the CUDA and Vulkan
    dispatch lenses share about 210 lines of their scan modulo the error tag (`dasllama_cuda_dispatch.das`,
    `dasllama_vulkan_dispatch.das`). Done = the fixture-and-verify halves in `_kv_codec_oracles` / `_vk_kq_fixtures`
    with the dispatch a block each home's cell fills; one `lens_scan` in `dasllama_kernel_access` returning the buffers,
    the args struct, the binding list and the ordinal, the generated surface staying per lens.

234. **Unmeasured asymmetries between the two discrete homes' stamps.** The grid-codebook s tiles keep the template's
    `BK` 64 on CUDA where the Vulkan twins set 32 (measured on the expert schedule's s pieces alone); the per-32 l tiles
    carry `min_blocks = 2` with no measurement; the two homes pass different arguments to the shared `da_nsplit` - the
    Vulkan driver the row's attention workgroups (the rule's words), the CUDA driver the q-head count, so the CUDA split
    count is the smaller (3 against 9 on the 1B); fed the workgroups, the CUDA Q8_0 peel cell's rows drift far off the
    one-row steps' while the batch cells stay bit for bit, a mechanism not yet found. Done = the s tiles and the l
    tiles raced on the CUDA home (`gemm_cuda_vs_vulkan`), the loser deleted; the split-count argument on CUDA traced to
    the peel's divergence and aligned.

235. **The CUDA-only leaves without a cell.** A CUDA stamp of a shared template is covered by the Vulkan cell over the
    same body (one text, the oracle held on one home, the CUDA emit fixture holding the lowering -
    `tests/REVIEW_KERNEL_CELLS.md`'s sibling-stamp clause); the leaves only the CUDA home dispatches are not: the
    `words_copy` kernel, the `__byte_perm` codebook word map, the clock probe, the N-column `q8_gemv_n2` / `n4` / `n8`
    forms and their gate-up twins, the `rope_kv_*_cuda` stores, the `cls_ar*` / `cls_dn_rq` row classes and
    `tower_clamp_cvt_cls_cuda`. The words copy, the byte permute and the Q8_0 GEMV family hold cells in
    `tests/test_cuda_kernels.das`; the rest run under the model-backed parity files alone. Done = one oracle cell per
    CUDA-only leaf in `test_cuda_kernels.das` with its negative control, under `tests/REVIEW_KERNEL_CELLS.md`.

237. **The small Pocket models are dispatch-bound on the GPU seats and overhead-bound on the CPU chain.** A frame is the
    same forty-odd dispatches whatever the backbone's width (per layer the norm, the fused projection, the rope-store,
    the attention row, the out projection, the norm, the two ffn GEMVs; then the head's dozen), so the 2m's 112-wide
    layers cost a frame what the 18m's 512-wide ones do - the served rows of the Pocket small-model leg's
    `PERF_LEDGER.md` entry read the 18m, 7m and 2m within 20% of one another a request on both homes: below the
    18m the GPU buys nothing more. On the CPU the small decoders cost as much as the 100M's with a
    tenth of its FLOPs: the rows kernels at 128-wide transformers and 24- to 256-channel convs are overhead-bound - the
    browser build runs that chain. Done = the frame loop fused on both homes (one dispatch a layer, or one persistent
    kernel a frame walking the layers with the cache rows in workgroup memory) with the seat cells of
    `tests/test_tts_pocket.das` holding it and the served rows re-read; and the CPU codec chain profiled at the small
    widths (`forward_profile`-style, per kernel) with the per-call setup and the row tile sized to them.

238. **The AWS boxes' `kittentts` reference rows speak a different voice than their das rows.** `records/epyc9r14.json`,
    `records/gnr.json` and `records/graviton4.json` hold kitten-nano and kitten-mini `kittentts` `cpu/stock` rows that
    speak the pack's Kiki voice for `Bella` (159.95 s / 144.7 s of audio against the das rows' 242 s / 206 s - the
    same corpus head in a faster voice, the 2026-10-24 `PERF_LEDGER.md` kitten entry), so their walls are not the das
    rows' work; `records/annotations.json` holds them off the board, and the M5 rows pair. The three boxes' kitten pairs
    are measured in the pack's own voice (the 2026-10-24 `PERF_LEDGER.md` tile entry) and land with the next release's
    re-mint. Done = `gen_bench_records.das -- --workload tts -o kitten` on each of the three boxes in that re-mint, the
    rows committed with the site merge and the six `held` entries deleted in the same change.

239. **The DeltaNet prefill scan is one v-head per lane, and an 8-core box pays for it.** On the Granite Rapids board
    (AWS m8i, 8 cores) Qwen3.6-35B-A3B UD-Q4_K_M pp512 reads 0.91x of llama.cpp where Zen4 (16 cores) reads 2.34x; the
    tune crowns move nothing (tuned 119.7 against the unstamped bodies' 122.1 tok/s; the 2.34x is the 2026-10-22 release-17 boards entry's) and the `--prof` buckets put
    `dn_scan` at 63% of the window and the MoE block at 25% (the 2026-10-24 `PERF_LEDGER.md` Granite Rapids entry).
    `deltanet_prefill_chunked` (`dasllama_arch_qwen35.das`) threads the chunked scan over v-heads alone, so the scan's
    parallelism is the head count and its wall doubles when the lane count halves; the MoE experts see about 16 tokens
    each at pp512, under the 32-token `amx_bf16` tile step, so the AMX class runs them on the vector lattice. Done = the
    scan splits below a head (a chunk's intra-head work over lanes, or heads x state columns) and the amx class gains a
    small-M tile for the expert slices, with the 35B pp512 ratio on an m8i box at the Zen4 board's standing -
    `bin/daslang modules/dasLLAMA/performance/gen_bench_records.das -- -w llm --backend cpu -o Qwen3.6-35B` there,
    `--ref-clean` naming the clean-cpu `llama-bench` `benchmarks/setup_lcpp_ref.das` builds at `DEFAULT_REF_SHA`.

240. **The bf16 towers' conv fronts are F16, and the half-width family has only its AMX leg.** `bf16w_tile_gen`
    (`dasllama_math_gen.das`) multiplies a native bf16 plane as bf16 times bf16 - the activations rounded to bf16, the
    TMUL bf16 tile over a k-pair panel - and `matmul_bf16_batch` reaches it where a sidecar names an `amx_bf16` perm;
    the gemma-E per-layer projection and the bf16 vision patch planes ride it (the 2026-10-25 `PERF_LEDGER.md` Granite
    Rapids entry, `debug-jit`: E4B pp512 359.8 -> 368.8 tok/s over the widen walk against the committed
    `records/gnr.json` E4B CPU pp512 row's 325.7 (the 2026-10-22 release-17 entry), the tile 3921 against the f32
    plane's 782 GFLOP/s at that shape). What is left: the Qwen3-ASR mmproj's conv weights are F16 (`a.conv2d.*.weight`,
    `a.conv_out.weight`), its blocks run the q8 lane, so the conv front's 1123 ms of f32 tile on the Xeon reaches the
    matrix unit only through an f16 operand - AMX-FP16 (Granite Rapids on, Sapphire Rapids off) or an f16-to-bf16 panel
    (three mantissa bits under the reference's f16 x f16); and the family has no vector leg, so Zen4 (`vdpbf16ps`,
    avx512bf16) and Graviton (`bfdot` / `bfmmla`, the arm bf16 extension) run the widen walk. Done = the conv front's
    operand ruled and served through the family, `vdpbf16ps` and `bfdot` perms in `dasllama_gemm_gen.das` over the same
    panel with the probe gating them, and the Qwen3-ASR, gemma-4-E4B and image-chat CPU rows re-minted on every board
    box at the release re-mint (`performance/gen_bench_records.das -- --workload asr -o Qwen3-ASR` and `--workload
    llm,image -o gemma-4-E4B-it-Q8_0` with the release's rig exe; the references `llama-bench` clean-cpu and stock
    builds at `benchmarks/setup_lcpp_ref.das`'s `DEFAULT_REF_SHA` through `LLAMA_BENCH_CLEAN` / `LLAMA_BENCH_STOCK`,
    `llama-mtmd-cli` beside the stock build; `ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references` for the ASR pair).

241. **The bench exe's ASR and TTS cells print a clip's best of their reps alone.** `lcpp_bench --asr` and `--tts`
    keep the minimum over `-r` reps (`r.enc_ms = min(...)`, the sentence sums) and the record row carries that one wall,
    so a ledger entry quoting an uncommitted row - the 2026-10-24 `PERF_LEDGER.md` tile entry's three boards - has no
    per-rep spread to give where `REVIEW_MEASUREMENT.md`'s served-turn rule asks for one. Done = the ASR and TTS cells
    print every rep's wall beside the best (`rep i: <ms>` lines) and the record row's `tests` entry carries `ms_reps`, the
    recorder and `test_bench_records_schema.das` reading it back, so a ledger entry can quote the min and max.

242. **The ASR decoder's attention wall on CPU is its K/V bytes, and the session's codec is f16.** On the Granite Rapids
    board the Qwen3-ASR decode over the ~3000 audio tokens spends `attn_chain` 8.8 s of 11.1 s (451 steps) under the f16
    K/V codec the ASR session defaults to (`set_asr_kv`), and 4.1 s of 6.3 s under q8_0 (443 steps - the transcript
    moves); in `harness/cpu_asr_race.das`'s K pass the box streams 30 GB/s over (kv head, slice) units and 62 GB/s by
    slices over every kv head, and the chain re-ordered to the latter did not move (the 2026-10-25 `PERF_LEDGER.md`
    Granite Rapids entry, every figure `debug-jit`). The reference decodes its f16 K/V at about 32 ms a step (its 21610
    ms gb1 total less its 7304 ms encode over the 451 steps, the 2026-10-24 tile entry's `llama-mtmd-cli` figures)
    against our 24.6 (11115 ms over 451). Done = a ruling on the ASR session's CPU codec - q8_0 by default with the
    parity cells' bars re-cut on its transcripts, or f16 kept and the row closed - written into
    `ARCHITECTURE_MEASUREMENT_AUDIO.md` and the facade's default, and the Qwen3-ASR CPU rows re-minted on every board
    box at the release re-mint (`performance/gen_bench_records.das -- --workload asr -o Qwen3-ASR` with the release's
    rig exe; the references `llama-bench` clean-cpu and stock builds at `benchmarks/setup_lcpp_ref.das`'s
    `DEFAULT_REF_SHA` through `LLAMA_BENCH_CLEAN` / `LLAMA_BENCH_STOCK`, `llama-mtmd-cli` beside the stock build;
    `ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references` for the ASR pair).

243. **Phi-4-mini: a partial rotary under per-pair rope factors - whenever the work is in the area, not sooner.** The
    phi3 family's second head width (128 over 24 heads)
    rotates 96 of the head under the longrope factors, and the loader refuses the pair (`dasllama_load.das`: the arch
    carries no `partial_rope` opt-in, and the `_part` leaves' factor pointer is fail-closed - "partial rotary combined
    with per-pair rope factors is not supported"), so `microsoft_Phi-4-mini-instruct-Q8_0.gguf` (the manifest's row)
    loads nowhere. Done = `partial_rope` on the phi3 arch, the factor tensor read at `rope_dim / 2` pairs, the rope
    table and the `_part` leaves taking the factors over the rotated span, the CUDA token command's rope taking the
    layer's `rot` (it passes the head today, as no partial-rope dense model reached it), and the file served on the
    CPU and both discrete homes through the forced-feed form, within the phi bar.

245. **The int8 MMQ window GEMM serves the 32-wide-scale formats but Q5_K; the rest stay on the f16 tiles.** (The Q5_K
    figure: the 27B NVFP4 window entry of `PERF_LEDGER.md`, the dasCUDA deltanet leg - 24 ms of the 375 ms window on
    the f16 cm2 tiles against llama.cpp's int8 path.) `MmqT`
    stages raw Q8_0 blocks, the superblock nibbles of Q4_K (the min term folded as an f16 product every sixteen blocks),
    IQ4_XS and IQ4_NL (the codebook) and Q4_0 (less eight), and the per-32 blocks of Q5_1 (its m the same way), Q5_0 and
    the off-lattice Q4_0 and IQ4_NL, against Q8-quantized activations on the int8 tensor cores, and `crd_site_mmq` picks
    per plane - the Q5_1 and Q5_0 leaves only under `DASLLAMA_CUDA_MMQ=2`: Q5_1's five-word blocks and its m hold it to
    47 to 50 TFLOP/s on the RTX 5060 Ti and its window read 0.96 of the tiles' on both cards under the feeds' cost (a
    two-uint4 window over the 20-byte block in place of five word loads is the untried lever), and Q5_0 split the cards
    (1.04 on the RTX 5060 Ti, 0.97 on the RTX PRO 4500) - the first format whose MMQ-against-cm2 pick is a card's to
    race rather than a default's, and a tie that close is not worth a race of its own: the pair turns into a
    `[tune_perm]` family raced per box when one card needs more than one format raced;
    every other format - Q6_K and the 16-wide-scale superblock formats (Q2_K, Q3_K, the iq2 strips), Q5_K, the grid
    codebook formats, MXFP4 - runs the window on the f16-fed cm2 tiles, so a Q4_K_M file's Q6_K planes still do, and a
    layer with both kinds of site pays the f16 norm pass beside the requant. Per kernel at the 1B window's shapes on the
    RTX 5060 Ti (`harness/gemm_cuda_vs_vulkan.das`, locked clocks): the Q8 leaf 67 to 74 TFLOP/s, the Q4_0 one 65 to
    72, Q4_K 63 to 66, IQ4_XS 63 to 69, IQ4_NL 60 to 65, Q5_0 51 to 55, Q5_1 47 to 50, against the Q4_K cm2 tiles' 41
    to 55; the Llama 1B windows read 1.27x (Q4_0), 1.23x (IQ4_XS), 1.16x (Q4_K_M), 1.15x (IQ4_NL) and 1.05x (Q5_0) over
    the tiles (every figure of this row: `PERF_LEDGER.md`, the dasCUDA arc's "MMQ leaves against the cm2 tiles" entry).
    A format whose scale changes every sixteen elements (Q6_K,
    Q3_K, Q2_K, the iq2 strips) has no leaf to wait on: the int8 product over sixteen (`mma.sync.m16n8k16.s8`) issues at
    the k32 shape's cost for half its work, and a Q6_K leaf on it read 36.8 to 38.9 TFLOP/s against the Q6_K cm2 tile's
    38 to 51 on the same shapes, the Q4_K_M windows unmoved - MMQ is a per-32-scale property, and those planes stay on
    the f16 tiles (a Q8_0 window twin of them, requantized at load, would ride the Q8 leaf at a memory cost; not taken).
    Done = the Q5_K leaf (the Q4_K arm with its fifth bit; no stocked carrier is pure Q5_K, the Q3_K_L and Q5_K_M mixes
    carry its planes), the format matrix over the 1B requant zoo, and the pp512 rows on the 5060 Ti and the pod against
    the cm2 tiles (`lcpp_bench` under `DASLLAMA_CUDA_MMQ=0`) and the reference build's CUDA bench on the same files (the
    recipe `ARCHITECTURE_MEASUREMENT_REFERENCE_ROWS.md#cuda-reference-rows` names). On Q8_0 the MMQ
    chain wins on both cards measured, by more on the smaller one: pp512 MMQ against cm2 on the RTX 5060 Ti at locked
    clocks reads 27150 against 20310 on Llama 1B, 10050 against 7065 on Llama 3B, 7045 against 4883 on Qwen3-4B and 8019
    against 5653 on Phi-3.5 (1.34x to 1.44x); on the RTX PRO 4500 50751 against 39945 on the 1B and 17174 against 14559
    on the 3B (1.27x, 1.18x); tg128 is the same on both forms everywhere. Neither form is deleted on the strength of the
    cards measured so far: the first card that needs more than one format raced turns the pair into a `[tune_perm]`
    family raced per box, and until then the knob's default is the pick.

246. **NVFP4 (`nv4`) serves on the CPU rail and the GPU homes' decode kernels; the rest of its sites, homes and the FP4
    tensor op are owed.** The member lands as a superblock format - four 64-weight disk blocks a superblock, the e2m1
    nibbles re-paired into the k4 tiling, the sixteen UE4M3 sub-block scales verbatim, the doubled `mx4_lut` under the
    scale at half (`ue4m3_half_f32`), the per-tensor `.scale` as the matmul epilogue
    (`ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale`) - with the CPU dot, grp repack and reference GEMV / tile bodies,
    the shared `Nv4GemvT` and `Nv4Cm2T` templates stamped on Vulkan (the window's sdot4 batch tile `KqBatchNv4` beside them) and CUDA, and
    the kernel cells of both homes, the per-tensor factor riding the device scale plane's word a superblock so the whole-model
    drivers serve it (the nv4 cm2 tiles race at Q4_0's time on both homes, `harness/gemm_cuda_vs_vulkan --only nv4,q40`).
    Not yet served: (1) the pp512 / tg128 rows on the 5060 Ti - the ModelOpt files keep BF16 k/v planes beside an nv4 q,
    which the whole-model drivers decline as mixed feeds, so a dense carrier with every plane nv4 is still to mint (the
    pod's 27B iMatrix file, FFN nv4 under Q5_K attention, serves whole); (2) a `.scale` at a fused gate-up stack,
    the token table, the classifier, the NextN projection and the PLE table - `refuse_site_scale` refuses the load by
    name; (3) on the Metal tier a plane under a per-tensor `.scale` - the tier serves nv4 at every site off the compact
    16-byte UE4M3 row (the iq4 family's stamps under `NV4`), and that row has no pad word for the factor, so
    `kq_load_gpu_unserved` declines such a plane by site and member - the ModelOpt files' carrier; (3b) a plane whose
    rows sit off the 256 lattice - NVFP4's 64-weight disk block fills them, Qwen1.5-MoE's 1408-wide stacks among them -
    falls to the q8 rail on every home (`kq_fmt_row_ok`), a converted copy the load report names; serving its own bytes
    takes a per-64 nv4 member in the per-32 rail's shape; (4) on the CUDA home's FP4 leaf (`CuNv4Mmq`, the window chain's
    GEMM for nv4 planes under the MMQ knob, W4A4 - the activations quantized to e2m1 per token by the `fp4_rows` /
    `fp4_actrows` / `cls_ar_fp4_b` feeds): the tile runs one block an SM (44 KB of shared, 512
    threads, 86 registers; the 2-block form at 64 registers spills and reads 9 to 12% slower on the RTX 5060 Ti at the 1B
    window's shapes), the dense window's pp512 ahead of llama.cpp's native path on both cards and its tg128 4 to 6% under it -
    the decode's room is the nv4 GEMV leaf's UE4M3 decode; the routed expert stacks ride the same rung through the expert
    schedule's ladder (`CuNv4Fp4MmqMoe` on the 128-row m pieces, `CuNv4Fp4MmqMoeS` on the 32-row s pieces), where the
    35B-A3B's pp512 on the RTX PRO 4500 reads 7941 against llama.cpp's 8270 +/- 750 (cv 9%) with the deltanet scan on the
    chunked CUDA class; what is left of that window is the s stamp's half-empty 32-token tile on the 35B's ~16-row buckets
    (389 us a window's gate pieces at 256 experts x 16 rows, bandwidth-latency bound) and the dense leaf's short grids (row
    277) - and the non-native rails - Vulkan, Metal, the CPU - stay on
    the decode kernels by the ruling that NVFP4 is a specialty hardware format. Every figure here is a `PERF_LEDGER.md`
    row of the dasCUDA arc (the FP4 leaf and its feeds, the nv4 decode GEMV, W4A4's perplexity cost) or of the 35B NVFP4
    prefill entry (the ladder, the per-kernel tables, the scan's cuts); (5) the planar grp-tier
    kernels' time against q40's - 1.3x (gemv) to 1.9x (tile) on zen4, 2.5x and 1.5x on the M5 (`PERF_LEDGER.md`, the two
    2026-10-30 nv4-vs-q40 entries; the row-major rail sits at q40's time on zen4 alone, 1.02x, and reads 1.9x gemv / 1.6x
    tile on the M5) - the per-strip UE4M3 decode and the split accumulators the k4 nibble tiling forces; the layout stays the device's, so the gap is accepted and closes only through a
    cheaper decode or a fold that merges the strips without a layout change. Done = each item its own commit; the pp512 /
    tg128 rows of the impact carrier (Qwen3.8-27B NVFP4 on the pod against its Q4_K_M) beside them.

247. **The KHR flash tile has no head-96 stamp.** `FaH96T` (phi-3's heads) is stamped on the cm2 arm of both discrete
    homes; the KHR arm's lane map walks a head in 64-wide halves (`HS / 64u` in `FaT`'s KHR branch: the P x V
    fragments a subgroup owns and the `fpv` store), so a KHR-only device - no `VK_NV_cooperative_matrix2` - sends a
    head of 96 to the chunked pair (`fa_khr_serves` keeps `fa_head_ok`, `fa_stamp_refuse` names the gap). `FaT` is a
    discrete template the CUDA home stamps too, so the stamp is both homes' work. Done = the KHR branch walking the head
    in 32-wide quarters where 96 asks it (six fragments over four subgroups), the `test_vkd_fa_khr` arms at 96 holding
    the oracle, and the stamp joining `FA_STAMPS` beside the cm2 pair.

248. **The GigaAM v3 ASR cell and its CrispASR and ONNX references hold no board row.** The catalog row `GigaAM v3
    e2e-RNNT` (`performance/profile_common.das`) pairs the das cell with two `crispasr` references and the `onnx-asr`
    int8 export (`ARCHITECTURE_MEASUREMENT_AUDIO.md#asr-cpu-references`, `#asr-gpu-pairs`) over three model files:
    `gigaam-v3-e2e-rnnt-f16.gguf` (the das carrier and the first CrispASR reference), `gigaam-v3-e2e-rnnt-q8_0.gguf`
    (`crispasr-quantize` beside it) and the `gigaam-v3-e2e-rnnt-int8` export `onnx_bench.py` loads; the CrispASR
    references run the Metal OFF and ON builds at `CRISPASR_COMMIT`, the onnx one the rig's `.venv-onnx`, and the das
    cell `DAS_TUNE_MANIFEST` at the box's profile with `DAS_TUNE_POLICY` unset. No `performance/records/<box>.json`
    carries any of them. The 2026-10-25 `PERF_LEDGER.md` GigaAM entry holds the M5's figures. Done = the release
    re-mint runs `performance/gen_bench_records.das -- --workload asr -o GigaAM` with the release's rig exe on every
    board box that can mint the cell - the das `cpu/tuned` row everywhere, the `metal` row and the `crispasr` Metal
    reference on the Apple boxes, the `crispasr` CPU and `onnx` references wherever `setup_asr_rig --refs --venvs`
    builds them - and puts each row beside the ledger entry's figure in its own dated entry.
251. **The dense FP4 site's width lattice.** The FP4 tile (`MmqFp4T`) runs its last step's tail over whole k64s on every
    stamp (gpt-oss's 2880 = 22 full k128 steps and a k64 on the routed mx4 pieces); the dense nv4 site still asks a
    reduction width on the 256 lattice (`crd_site_mmq`), so an NVFP4 model whose dim or hidden sits off it falls to the
    cm2 tiles. Done = the dense FP4 leaf admitted where the width is a multiple of 64, its cell at a width off the 128
    lattice, and the admission widened.
252. **A `//!` above a method inside a class body documents the class, not the method.** The kernel class files carry
    the shape at some forty sites (`MmqFp4T`, `Fp4FeedT`, `ActRqBT` among the newest, thirty-odd on master before them),
    so a class's reference entry collects its methods' paragraphs. Done = one tree-wide sweep respelling each as a `//`
    method contract (or the doc generator attaching a method's `//!` to the method), and the hygiene skill naming the
    rule.
253. **The FP4 tile's k step and ring depth.** The 27B NVFP4 window trace (`PERF_LEDGER.md`, the dasCUDA deltanet leg's
    "27B NVFP4 window on the pod" entry) reads the FP4 leaf at k 128 a step on a two-deep cp.async ring against
    llama.cpp's k 512 and stream-k, 1.15x to 1.36x a call, 13 ms of the 375 ms window. The k step is raced: `KSTEP` 256
    reads flat against 128 on the RTX PRO 4500's dense leaf (207 to 227 TFLOP/s) and the m stamp, worse on the 128-thread
    s stamp, and 512 asks more shared memory than the card's 99 KB (`PERF_LEDGER.md`, the 2026-10-31 / 11-01 35B NVFP4
    CUDA prefill entry); the grid is row 277's. Done = the ring at three deep, raced against the shipped stamp on the 27B
    shape, the entry's rows re-read.
256. **The act code rides as a push constant.** `ActArgs.act` is a value fixed per stamp, and the act kernels (`ActRqT`,
    `ActF16T`) read it in their main loop; `REVIEW_GPU_KERNEL_CLASSES.md` wants a per-stamp constant for a value fixed per
    stamp. Done = the act code a template constant of each act stamp, the field dropped.
257. **CUDA driver arms no stocked fixture reaches.** The f32 beta/alpha arm (`dn_ba_f32`: `DnBaGemmT` on the window,
    the f32 router GEMV on the step - every stocked hybrid file carries Q8_0, Q4_K or BF16 beta/alpha planes), the tq4 sink
    decode stamps (gpt-oss, the one sink carrier, carries a Q/K/V bias, which steps a tq4 ask down to q8_0), the class-mix
    requants of k against v and of alpha against beta, the `moe_g4` and geometry declines, and the mixed-class `down_ar`
    term. Done = a fixture a cell can load for each (a minted file, or a kernel cell where the arm is one dispatch), the
    arm's branch red without it.

258. **The translation reference lives in the media rig.** `performance/setup_asr_rig.das` builds the pinned, patched
    `marian-decoder` (`benchmarks/nmt/patches/`) and the `nmt` oracle venv (`benchmarks/asr/requirements-nmt.txt`)
    beside the ASR and TTS references, because Bergamot is the only translation family. Done = when a second
    translation family lands, its references, the marian build and the venv move into a
    `performance/setup_translate_rig.das` of their own, and `setup_asr_rig.das` keeps only speech.
263. **The translation cell holds no board row.** `harness/nmt_probe.das` measured the Bergamot students on the M5 (CPU
    q8 and Metal) and on the RunPod RTX PRO 4500 (x86 CPU q8 and Vulkan) - the dated `PERF_LEDGER.md` translation
    entry - but no catalog row in `performance/profile_common.das` and no `performance/records/<box>.json` row carries
    a translation workload, so the boards show no translation cell. Done = a `translate` workload in
    `performance/gen_bench_records.das` over the probe's corpus (ru-en and en-ru, base-memory and tiny, the das
    `cpu/tuned` row everywhere, the `metal` row on the Apple boxes, the `vulkan` row on a Vulkan box, the patched
    `marian-decoder` as the CPU reference wherever `setup_asr_rig` builds it), minted at the release re-mint beside the
    ledger entry's figures.

264. **The pod's Vulkan pp32 and embeddings rows are unminted.** `/workspace/nmt_pod.tune.json` predates the rebuilt
    binary, so `lcpp_bench` refuses it, and the pp32 rows in `followup_vulkan.md` 163 ran under
    `DASLLAMA_ALLOW_UNTUNED=1` (GPU path unchanged, CPU stamps on fallbacks). The pod's GPU drops to 180 MHz between sparse windows and its clocks cannot be
    locked, so a timed run needs a warm-up first. Done = the pod profile re-minted on the current binary, and the pp32
    rows in `followup_vulkan.md` 163 plus the embeddings rows re-read with a warm-up as `PERF_LEDGER.md` rows. The
    embeddings reference is `/workspace/llama.cpp-ref-9febe63/build-vulkan/bin/llama-server -m
    /workspace/models/Qwen3-Embedding-0.6B-Q8_0.gguf --embedding -ngl 999 -c 8192 -b 2048 -ub 2048 --host 127.0.0.1
    --port 8912`, no environment beyond the shell's, read over `/v1/embeddings` with a 255-text corpus in requests of
    32 and one query a request, beside `utils/dasllama-server/main.das -- --gpu vulkan -m` the same file `--ctx 8192`.

265. **The CPU q8 chain reads an embedding's first rows 1-3% of cosine off the f32 model.** The q8 GEMVs quantize the
    activation row to Q8_0 blocks before the dot, and early-position rows lose the most: on Qwen3-Embedding-0.6B Q8_0
    the EOS-alone row reads 0.9909 against the CPU f32 load of the same file, "Hello" alone 0.9741, an 8-row text's first
    row 0.9785 and its last 0.9996, while the Metal window (f32 activations on its one-row GEMV, half on its tiles)
    reads 1.0000 on every row. Last-token pooling barely sees it; mean and first-row pooling do. Done = the CPU q8
    embedding path within the Metal window's distance of the f32 model on those rows (`test_embeddings`'
    `EMB_FP32_BAR` cell, run on the CPU rail), or a measured reading that the cost of a wider activation row on the
    CPU q8 GEMVs outweighs it.

268. **The assistant drafter over a trunk with routed experts on the host.** Both discrete homes' N-row token command
    declines a routed layer whose experts serve on the host (`vk_rdec_token_n_rows`, `cud_rdec_token_n_rows`), and the
    drafter's round verifies on that command, so a card that holds the 26B only with its experts on the host (a 16 GB
    card at any context) attaches no drafter, and `test_mtp_gemma_drafter.das`'s served arms skip there. Done = the N-row
    command's host cut (the window chain's `crd_window_host_cut` form over a rows callback on the seat, the experts summed
    on the host between the segments), the drafter's verify over it, the served arms running on a 16 GB card and the pod
    alike.
269. **The CUDA home's K-quant expert tiles trail the Vulkan driver's past one wave.** `harness/gemm_cuda_vs_vulkan.das --
    --only moe` at gemma-4-26B-A4B's expert shape (`debug-jit`, the pod's RTX PRO 4500 on boost, us a dispatch, Vulkan / CUDA)
    reads the k4 m tile (`CuK4Cm2M`, the e column's alias) at 214 / 231 over 32 regions of 128 rows - 0.90-0.96x the Vulkan
    stamp at 32, 64 and 128 regions and 1.18x under one wave (16 regions) - and the k4 s tile at 504 / 516 (0.976x) over 128
    regions of 32 rows; the iq3xxs and q51 tiles are at or ahead (q51 m 259 / 227, iq3xxs s 698 / 485, iq3xxs e 256 / 230),
    and one block an SM reads 0.65-0.70x of the two-block tile, so the pair stays (`PERF_LEDGER.md`'s "gemma-4-26B-A4B on the
    pod's plan" entry of 2026-10-28). The Q4_K_M file's pp512 reads 0.95x the Vulkan home's on the pod (CUDA 6278.2 and 6262.4
    against Vulkan 6620.0 and 6629.3 tok/s in that entry's interleaved A/B, `lcpp_bench`, `debug-jit`). Done = the k4 m and s
    stamps at or above the Vulkan stamps on the race's every region count (a persistent grid-stride tile, a B-fragment
    prefetch, or what Nsight Compute names on `CuK4Cm2M` at the race's shape), and the Q4_K_M pp512 at or above the Vulkan
    home's in the interleaved A/B.
270. **Phi-3.5-mini's one-row steps after a short prompt sit at the llama bar on both discrete homes.** After the
    40-token `resident_prompt` the step at position 44 reads 2.48 (CUDA) and 2.42 (Vulkan) of a 41.6 max logit apart
    from the CPU chain - 5.96 and 5.8 percent against the 6 percent bar - and position 41 reads 1.55 and 1.40 of 34.3,
    the argmax the CPU's at every step and the other six steps 0.7 to 1.4 apart, the two homes within 0.2 of each other
    at every step; the two-window prompt's steps hold the bar at 0.5 to 1.5, and the fixture's one-step-off rows sit 4.8
    of 48 apart at three of the steps, so a wider bar lets the control through; the CUDA kernels built without
    `--use_fast_math` read 2.84 at the same step (`PERF_LEDGER.md`, the host-experts section's "Phi-3.5-mini Q4_K_M
    one-window readings on both homes" entry of 2026-10-28). `test_gpu_resident_phi35_mini` in `tests/test_gpu_resident_llama.das` holds the two-window
    arm of the Q4_K_M file meanwhile, its regions cells the same. The site is the shared K-quant one-row decode
    chain against the CPU reference, not a home: on the Q8_0 file both homes read 0.21 to 0.73 of bars of 1.9 to 2.9 at
    every step. Done = the K-quant chain's arms (`followup_vulkan.md` item 75's list: the split add+rms and the Q8_K
    requant a site) each pinned to the CPU reference's form on the phi shapes until the step reads under 4 percent, and
    the one-window arm of the Q4_K_M file in both homes' files at the llama bar.
271. **The tq4 sink decode stamps of both homes have no carrier.** The one sink carrier, gpt-oss, carries a Q/K/V bias,
    which steps a tq4 ask down to q8_0 by the serving rule, so the Vulkan and the CUDA home's tq4 sink stamps of the decode
    attention dispatch for no model. Done = the stamps deleted on both homes with their kernel cells, or a sink carrier
    without the bias minted and a cell over it.
272. **The records rig's `cuda` leg has no board rows.** `gen_bench_records --legs cuda`
    (`ARCHITECTURE_MEASUREMENT_REFERENCE_ROWS.md#cuda-reference-rows`) exists and no `performance/records/<box>.json`
    carries a `cuda` row: every CUDA-home figure in `PERF_LEDGER.md` is `debug-jit` from `lcpp_bench --for-debug-purposes`,
    its exe named by the commit that landed the entry. Done = the leg minted on the author's CUDA board boxes (rtx5060ti,
    rtxpro4500) with `--ref-cuda` against the b10660 CUDA build (a `cuda` flavor of `benchmarks/setup_lcpp_ref.das` at the
    pin, or that build ledgered as a sanctioned case in the section above), the rows beside the dasCUDA entries' figures in
    dated `PERF_LEDGER.md` entries, and the legs whose timed path the arc changed re-read on the released exe - the vulkan
    leg's 35B UD-Q4_K_M and 26B Q4_K_M cells on rtx5060ti (the rare rail's gate, `rare_dev_layer`) and the cuda leg's
    short windows (the `CUD_MMQ_S_ROWS` gate and the wave split).
273. **The CUDA s stamp's short window trails the Vulkan driver's.** On a 20-row window of Llama-3.2-1B the split s column
    serves every format on the pod, and the 4-bit lattice and K-quant stamps read 19-25 percent under the Vulkan home's
    (IQ4_NL 4732 against 6013 tok/s, IQ4_XS 4308 against 5759, Q4_K_M 4906 against 6051, Q5_1 4383 against 5713, NVFP4
    4335 against 5442; the dense Q8_0 files 0.84-0.94x at 20 and 32 rows), while the iq2 and iq3xxs stamps lead; at the
    knee race's smallest grid the whole s tile takes 35 to 43 us a role where the Vulkan pair takes 17 to 21 us together
    (`PERF_LEDGER.md`, the short-windows section of 2026-10-28, `debug-jit`). The split rule is not the gap - the s stamp's
    lowering against the driver's and the window's residual steps are. Done = a kernel pass over the s stamp and the short
    window's residual steps, raced against the Vulkan stamps at the window's shapes, the 20- and 32-row rows re-read at or
    above the Vulkan home's.
274. **Six host-side twins the two discrete homes keep are written twice, one body a home.** Each pair differs on the home's
    primitive or driver record alone: the streamed per-expert chain's walkers (`dasllama_cuda_stream.das`'s `cxf_expert_copy`,
    `cxf_push_copy`, `cxf_assign_land` / `cxf_land_done`, `cxf_bundle_lists`, `cxf_group_prefetch`, `cud_xf_pool_window`,
    `cud_moe_ffn_xf_open` / `_begin` / `_join` against `dasllama_vulkan_prefill.das`'s `xf_*` and `vk_moe_ffn_xf_*`: the copy
    primitive and the ring's retire token), the greedy chain's knob and host control (`cud_rdec_chain_*`, `crd_chain_snap_walk` /
    `_drop` / `_settle` and `CrdChain` against the Vulkan decode's and `RdChain`), the recurrent slot's host logic
    (`cud_rdec_dn_own`, `cud_dn_step_*`, `crd_dn_begin` / `_window_done` / `_end`, `crd_roll_alloc` / `crd_snap_alloc`,
    `crd_window_caps`, `CudDnSlot` against the Vulkan twins and `DnStep`), the hot pool's submit and stats over the shared
    `HotLayerGeom`, the seat accessors each home answers off its own driver record and the `static_if` home wrappers the
    tests grew to read them, and the assistant drafter's skeleton (`cud_attach` / `cud_detach` / `cud_drop_forget` /
    `cud_drafter_init` / `cud_buffers_make` / `cud_gemvs_make` / `cud_gemma_draft_step` against `vk_*`). Done = each pair
    one body in the shared module its role table row names (`dasllama_gpu_stream_cache`, `dasllama_gpu_tier`,
    `dasllama_mtp_gemma`), the home's primitive a block or seam parameter as `knee_rungs` and `discrete_gemma_rounds` take
    theirs, the asks and counters the tests read kept in the tier's state so the wrappers go, and the CUDA pass and the
    Vulkan home's whole run green on the fold alone - one pass, every pair, no pair ledgered on.
275. **A knob the cells cannot ask for in-process.** The hot pool's slot ask reads `g_env_gpu.gpu_heat`, then the want's
    `heat` where it is above 0, else `HOT_SLOTS_AUTO` (`resident_hot_ask`, `dasllama_gpu_resident.das`): a want of 0 means
    auto, so no pin asks for NO pool, and the pool-off control in `tests/test_gpu_resident_qwen_moe.das` is a fourth
    load with no host layer instead of a leg on the same load. Done = `set_gpu_hot_slots_pin(n)` / `gpu_hot_slots_pin()` (-1 unpinned, 0 = `HOT_SLOTS_NONE`, n a count) read by
    `resident_hot_ask` ahead of the environment and the pool-off control a same-load leg; landed with row 272's hot-pool fold, which rewrites that host side.
276. **zen4 has no vulkan board row.** `performance/records/zen4.json` carries the box's CPU rows alone, while its Radeon
    760M serves the stocked files on the Vulkan home (the 35B-A3B Q4_K_M at 324 / 19.2 tok/s on the released exe,
    `PERF_LEDGER.md` 2026-11-01). Done = the release re-mint's `performance/gen_bench_records.das -- --legs vulkan` on zen4
    landing the vulkan rows beside the CPU ones, with a `llama-batched-bench` built beside the 9febe63 vulkan reference
    (`benchmarks/setup_lcpp_ref.das --flavor vulkan` builds it) so the reference's tg128@4 row lands too.
277. **The FP4 tile's short dense grids.** A dense NVFP4 site's 8 to 64 tiles on the RTX PRO 4500's 82 SMs run whole,
    where llama.cpp splits the reduction across blocks (stream-k); `PERF_LEDGER.md`'s 2026-10-31 / 11-01 35B NVFP4 CUDA
    prefill entry measures the k step flat, so the grid is what stays. Done = the FP4 leaf under the cm2 tiles' k split
    (or a stream-k form) where its grid falls short of the card, raced on the 27B's dense shapes, the entry's rows re-read.

278. **The portable kq batch GEMM re-splits every nibble a token, and wasm has no int8 dot.** On the browser build GigaAM's
    kq lane trails the q8 lane on the same utterance: `kq_rows_batch_kernel` (`dasllama_math_default.das`)
    runs one `dot_kq` a token over a hot weight row, so each token pays the nibble split and the weight loads again, and
    `idot4` lowers on wasm to two `extmul`s and two `extadd_pairwise`s a 16 bytes because the build pins relaxed SIMD off
    (`web/CMakeLists.txt` `DAS_WASM_RELAXED_SIMD`: Safari refuses a module carrying any relaxed opcode, and the i7 operand of
    `i32x4.relaxed_dot_i8x16_i7x16_add_s` needs a sign fold that wraps at -128). Done = a row x token micro-tile in the
    portable batch (the nibbles split once a 32-block, four tokens' `idot`s off one load), the two lanes' walls on the
    interpreter's browser build measured before and after it into `PERF_LEDGER.md`, and a relaxed-SIMD build arm raced
    beside it where a browser serves it.

279. **A few TTS leaves off the stored members' lattices still reach the device as widened f32 rows.** Every other
    stored leaf is read as stored, and each family mints its Metal, Vulkan and CUDA image; a conv whose inputs sit off 8
    (32 for a transposed one) or a Q8_0 recurrence whose hidden width sits off 32 is read back into the slab as f32
    rows (`ARCHITECTURE_GPU_TOWER_TTS.md#tts-st2-seats`, `tts_home_stats(dev).widened`): the StyleTTS2 generator's two
    noise convs (22 inputs) and a Pocket clip encode's first conv (one input). Done = those leaves read in a stored
    form, and the cells' widened counts zero.

283. **A split GGUF NextN head does not attach to a safetensors snapshot trunk.** `DASLLAMA_MTP_HEAD` / `set_mtp_head_path`
    ride the GGUF loader path alone: a snapshot load (`ARCHITECTURE_ENGINE_FORMATS_MLX.md`) synthesizes its GGUF meta and
    reads the trunk as headless, so the 27B MLX snapshot - the DFlash2 reference, the same bits as the other engine's -
    has no NextN row (`PERF_LEDGER.md`, the 2026-11-05 entry: its NextN reference is the Q4_K_M file). The attach reads
    the head's tensors by name once the trunk is up, so the snapshot path owes the same step after its meta exists, the
    head's image lane minted beside the snapshot's as beside a GGUF's.

284. **The parity file's pinned-greedy cell for the planar Flash-Next does not fit a 137 GB box.** `test_parity.das` loads
    every carrier planar in one process; the 89 GB UD-IQ4_XS shards plus the converted planes exceed the M5 Max's memory
    and the process is killed (exit 137) even with the file alone in the models directory, so the cell has never run on
    this box - the support matrix's `fam-qwen4exp` row is served-image-only for the same reason. Either the cell skips a
    planar carrier past the box's memory with a loud reason, or Flash-Next's parity rides its served image as the matrix
    row does.

285. **The Metal eight-row verify's findings that translate to the discrete homes (Vulkan and CUDA).** The Metal leg took
    the 27B's eight-row same-slab step from 1.78 plain steps to 1.34 and the DFlash2 round from 71 to ~60 ms
    (`PERF_LEDGER.md`, the rows8 and engineering entries; `ARCHITECTURE_GPU_MTP_DECODE_ROWS.md`). The mechanisms are
    Metal-measured but mostly shape-free; each is a row of work on the discrete homes once measured there:
    - **Fill the matrix-unit operand from registers, never through a staged tile.** The eight-row stamps' stage into
      threadgroup memory alone cost 1.4 one-row passes (a 64-deep chunk touches every weight line four times) while the
      matrix op cost 0.75 and the two never overlapped; the register-filled form reads 1.12-1.15. On Vulkan the KHR
      cooperative matrix takes its A operand from registers through `coopMatLoad` of a per-lane array or the lowered
      per-lane layout; on CUDA an `mma` fragment is filled from registers by construction. Race the staged tile against
      a register fill on one K4 plane first.
    - **Exact integer-code operands, scales in the epilogue.** K4: half 1024 + q sc (q sc <= 945, exact), epilogue
      y += d (dot - 1024 sum_x) - dmin (mn_0 sum_0 + mn_1 sum_1); q8: 1024 + q + 128; K5: q sc <= 1953 exact at depth 64
      with no offset; K6: a code times its int8 sub-scale is not half-exact, so the product is one scale block deep
      (16) with the int8 q - 32 as the operand and d sc in the epilogue - and product depth is free on the matrix unit
      (half at 16 and at 64 run at one rate). On a home with int8 cooperative matrices the q8 and K6 forms take int8 x
      int8 with int32 accumulation (x quantized to a block's int8 with its scale in the epilogue) - a form Metal lacks.
    - **The activations as a device half table in the product's k-slot order with per-block token sums, written by the
      producer.** The norm and activation kernels that already write the f16 twin write the table and sums beside it, so
      a site dispatches no prep; the sums are over the HALF-rounded values the kernels read. Translate to any home whose
      consumer wants a permuted or pre-summed x: the producer owns the layout.
    - **Split K over a divisor of the block count, two blocks a way or more, ~2000+ workgroups.** An even way count ran
      5-8% faster than the power of two (gate/up 10 ways, down 34). A plane whose grid is a few workgroups splits too:
      at one way its workgroups run the whole K serially (a 96-row plane cost 50 us a site over two workgroups).
    - **A consumer sums a site's partial planes only where its grid matches the reduce's.** The swiglu (thousands of
      workgroups) summing the gate and up planes saved the two reduces; the residual (a workgroup a row) and the gate
      kernel summing them cost 3.9 ms more than the reduces they replaced. Count workgroups before folding a reduce.
    - **Routing gates leave sites on slow forms.** A tier flag (`use_gemm`) kept the attention q/k/v sites on a tile GEMM
      at a third of the bandwidth; a per-kernel GPU timeline found it in one read. Audit every 5-8-row site's form on the
      discrete homes by the same timeline (Vulkan timestamp queries sample at dispatch granularity, which Apple's GPUs
      cannot; `DASLLAMA_GPU_PROF` is the hook), and count dispatches a step: on Metal each costs 2.4-2.8 us of gap and a
      step had 1600.
    - **Two narrow planes with one source are one site.** [beta | alpha] sits contiguous in the blob and serves as one
      2 nvh-row site under `dn_ba_rows` on Metal's drivers; the discrete decode drivers project them apart.
    - **The deltanet step folded.** The single row's recurrent layer runs conv, L2 norm, gate and scan as one dispatch
      (`MetalDnStepFused`, one row a group) and the fat chain projects qkv, z and [beta | alpha] off the normed input in
      one dispatch (`enc_kq_fat_norm`); the rows forms run the group stages (`enc_dn_front` / `enc_dn_back`) with the
      conv's half twin written by the front. The discrete scan is still the one-column-a-group shape
      (`ARCHITECTURE_GPU_VULKAN.md`); the Metal step's packed scan (half rows, prepared gates, two simdgroups a
      threadgroup, pointer loads) read 0.97 -> 0.63 ms a 512-token window on the 35B.
    - **The DFlash2 round's seams are host work.** Pass to verify 2.9 ms (logits landed, the selector on the host, the
      verify encoded after the wait), verify to the next pass 2.7 (8 MB of logits landed for the accept, the commit);
      the drafter's own sites ran the slow eight-row form and its loader took Q8_0 planes alone; the NextN head's layer
      was encoded in a round it did not drive. The fixes (the selector on the device, one submission, device-side
      accept, the head skipped) are driver logic the discrete MTP rounds share in shape.
    - **The block stays eight rows, and eight is the fragment.** The marginal acceptance by draft position reads .85 .73
      .68 .56 .48 .42 .34 on the 27B, so nothing past eight pays; on NVIDIA the eight-row site is one fragment - KHR
      cooperative matrix 16 x 8 x 16 (f16) and 16 x 8 x 32 (int8), `mma.sync` m16n8k16 / m16n8k32, cooperative matrix 2
      at an N of 8 - the same 16 rows x 8 tokens the Metal kernels fill; RDNA's KHR shapes are 16 x 16 x 16 only, so
      there the eight tokens pad to sixteen or swap sides with the weight rows.
    - **The kernel's remaining 12-15% is not the matrix unit.** Loads alone read 1.03-1.06 of a pass (an 8-byte-per-lane
      pattern puts eight rows' 32-byte runs in one load instruction), fill and epilogue ALU the rest; a uint8 operand,
      depth changes, block-diagonal tricks, software pipelining and 16-byte loads all tie within 2%. On the discrete homes
      the equivalent question is the load width per lane against the coalescing unit - measure before redesigning.
    - **The one-row GEMV's lever is the whole block a lane, not x reuse across rows.** On the per-32 affine planes
      (the MLX 4-bit member, one row at a time) a lane taking a whole 32-block as one 16-byte load, decoding the codes
      in place by a mask with the power of two divided out of x, and folding the scale pair once a block took the
      27B's gate/up from 507 to 572 GB/s, the deltanet out-projection 464 to 540, the head 551 to 598, and the step from
      30.6 to 27.7 ms on the same bytes the other engine steps in 28.7; the other engine's several-rows-a-simdgroup form
      with x in registers raced SLOWER on this GPU (four rows 513, eight 492 against one row's 540). On the discrete
      homes the decode GEMV lane already owns a block; the question there is the one load a block and the in-place
      decode against the lane's current shift-and-convert - race it on q51 / iq4nl32 / the affine members first.
    Done = each item raced on the RTX PRO 4500 pod and on a CUDA box with the Metal figure beside it, the ones that pay
    landed with their kernel cells, and the eight-row step on the discrete homes read against its one-row step the way
    `harness/batch_rows_probe.das --sameslab` reads it on Metal.

286. **The CUDA f16 tile loads its weight tile synchronously, where a pipelined tile measured 15-25% on the small
    encodes.** The emitted f16 tile on the CUDA home (`F16GemmCm2T`, the f16 lane's `rail_mm16` GEMM) loads its 128 x 64
    weight tile between two barriers a k step and reads the f16 feed straight from global memory; the Q8_0 tiles
    pipeline their weight tile through cp.async and the decode. A hand-written cp.async ring on the f16 weight tile (a
    scratch text outside the tree, `external`) read 2-3% faster on the 1500-row shapes and 15-25% at 138 and 275 rows on
    the m tile on the reference box (RTX 5060 Ti), while its 34 KB of shared memory halved the s tile's blocks an SM
    (`PERF_LEDGER.md`, the f16 lane on the discrete homes). The pipeline is the dasCUDA emitter's (the decoded tile's
    pipeline, dasCUDA's `ARCHITECTURE_EMIT_TILES.md`), so the lever lands there, not as a hand-written stamp. Done = the
    emitter's pipelined f16 A tile in the CUDA stamps, the s column's occupancy kept or its step weight re-raced
    (`f16_cm2_col`), the f16 lane's encode rows re-read on the 5060 Ti against that entry's, and the f16 tile's CUDA
    kernel cells green.

287. **The CUDA audio towers and the gemma4a E4B tail have no spawned board cell, and ten Metal rows time a lane
    their cell no longer runs.** Under `DASLLAMA_CUDA=1` every audio family's tower, the whisper decoder and the
    transducer rounds serve on the CUDA seats, and gemma4a's E4B projector tail serves at its 2560 width; the ASR cells of
    `performance/gen_bench_records.das` spawn on the neon, accel and metal legs alone and `asr_catalog`
    (`performance/profile_common.das`) carries E2B alone, so no board row prices either route - their figures stand in
    `PERF_LEDGER.md` (the audio towers on the CUDA home; the f16 lane on the discrete homes), read by
    `harness/asr_stage_probe.das`. The Metal ASR cell (`lcpp_bench --asr --ngl`, spawned with no `--asr-q8`) pins every
    family's exact tower lane (`set_asr_tower_fp32`), and on Metal that lane serves the f16 halfwords now where the
    board's rows timed the f32 planes. The das `metal` / `tuned` rows are the m5 board's
    `canary-qwen-2.5b-decoder-q8_0.gguf`, the two `ggml-parakeet-tdt-0.6b-v*-f32.bin`, `ggml-tiny.bin`,
    `ggml-large-v3-turbo.bin`, `Qwen3-ASR-0.6B-Q8_0.gguf`, `gemma-4-E2B-it-Q8_0.gguf` (audio-chat) and
    `Qwen3-Omni-30B-A3B-Instruct-Q8_0.gguf` (audio-chat), and the m1 board's `ggml-tiny.bin` and
    `ggml-large-v3-turbo.bin`; each carries a `held` entry in
    `performance/records/annotations.json` naming this row. Done = a cuda-leg ASR cell and an E4B audio cell in
    `gen_bench_records.das` with their rows minted on the reference box, and the ten Metal rows re-minted at a release
    boundary with their `held` entries dropped.

288. **The towers' f16 lane and the CUDA tower bakes mint whole in RAM, on carriers the streaming rail does not
    cover.** On every GPU home the exact-lane pick stages f16 (`tower_staging_f16`, `dasllama/dasllama_tower_image.das`):
    the staged mint (`load_staged_image_src` -> `tower_mint_src`) holds every block GEMM of the tower as halfwords in one
    host plane, beside the f32 source planes it reads them from - the whisper-class tower (`tower_compact_`,
    `dasllama/dasllama_audio.das`), whisper's encoder (`stage_whisper_model`), canary (`stage_canary_encoder`), parakeet
    (`stage_parakeet_model`), gemma4a (`stage_gemma4a_encoder`), and qwen3a's core and its conv-out, mm1 and mm2 trio
    (`stage_qwen3a_tower`, `q3a_cblob_compact`). The CUDA home's tower bakes (`cuda_*_bake`) build each carrier's whole
    device block in RAM before the `.dlim` is written. The streaming rail (`load_gguf_streaming` +
    `save_model_image_streaming`) serves the LLM `Model` alone, and whisper's own streamed mint (`stream_whisper_model`)
    writes no f16 plane. Row 24 streams six over-line carriers' mints one family at a time; this row extends the rail
    to the tower carriers. Done = every tower carrier's mint, on every lane and flavor, writes each plane as it is
    produced off the source - the f16 plane and the device block included - and each family's staged peak is read
    before and after in a `PERF_LEDGER.md` entry.

289. **No dasLLAMA kernel opts into the JIT's typed aliasing; every kernel is untagged because it
    views byte buffers through `reinterpret`.** The JIT tags loads and stores by type class
    (`float`, `double`, one class for wider integers and pointers) and leaves a function untagged
    when its body reinterprets memory under another pointer type or takes such a view from a
    caller (`modules/dasLLVM/ARCHITECTURE.md#pointer-alias-model`); `DAS_LOG_LEVEL=info` prints
    the count per compile - 14884 of the model-free suite's 20197 functions. Every CPU kernel the
    generator templates in `dasllama/dasllama_math_gen.das` and `dasllama_gemm_gen.das` emit, and
    every hand-written `[hot_path]` body (36 files), is among them. `[hint(strict_aliasing)]`
    turns the tags on for one function regardless of what it was handed; it asserts the body
    accesses each location under one class only, which a kernel reading a quantized block as
    `int8` and writing `float` satisfies. Done = (a) the kernel generator templates stamp
    `[hint(strict_aliasing)]` beside the `noalias` hints they already carry, so every emitted
    CPU kernel takes it; (b) the hand-written `[hot_path]` loops are visited one by one and the
    hint placed where the body holds the one-class assertion; (c) each change is measured on the
    CPU rail against the untagged build and kept only where it moves the number - the kernels are
    already tuned and the hints already name the distinct buffers, so the expected gain is small
    or zero, and a row that measures nothing is closed with that figure.

291. **The Russian stress pack carries two four-byte offset columns per form.** `tts_g2p_ru.bin` is 17.3 MB for
    560,825 forms: 10.9 MB of keys and 4.5 MB of offsets in the byte-sorted string table every pack shares
    (`dasllama_g2p_pack.das`), where the keys share long prefixes (every inflection of one lemma). Done = a
    front-coded or trie form of the key blob behind the same `lex_find`, the English packs moved onto it in the
    same change or left as they are by measurement (the pack loads once; the lookup is per word).

292. **kokoro-ru has no oracle dump and no board row.** `harness/kokoro_oracle.py` reads the pinned hexgrad
    snapshot alone, so the parity rail of `_tts_parity.das` holds `kokoro-82m.gguf` and not the Russian
    checkpoints, whose conversion is held only by the bring-up's comparison against the PyTorch reference
    on five sentences and the facade cell's sample count; and
    the rig's Russian arm (`harness/tts_rig.py --lang ru`: the 200-sentence fixture, the three kokoro-ru voices,
    GigaAM's transcript) has no `TtsBoard` row and no pinned figure, so no WER or UTMOS bar guards a
    change to the Russian front end the way `tests/test_tts_g2p.das`'s corpus cell guards the English one, and no
    spawned cell's input reaches the Russian synthesis path (`lcpp_bench --tts` speaks the English corpus head through
    the board's `TtsBoard` rows, and `harness/tts_ref_bench.py` runs the reference's own hexgrad model, not a
    fine-tune) - the measurement checklist's spawned-cell duty for a new serving path is owed here.
    Done = the oracle takes the checkpoint, config and voices as the converter does and dumps a kokoro-ru case
    set beside `tts_oracle/kokoro`;
    a `TtsBoard` row for kokoro-ru in `performance/model_specs.das` with the reference instrument taking the
    fine-tune's checkpoint, its figures in `PERF_LEDGER.md`, and the kokoro-ru rows of `harness/tts_model_card.md`
    carrying the rig's figures.

293. **The Russian normalizer leaves three kinds of number readings wrong.** `dasllama_textnorm_ru.das`
    (1) has no rule for two shapes a rule of form can reach: a comparative or a time limit before a number takes
    the genitive (не раньше 5 reads пять, not пяти; позже 8), and a quoted or bracketed word inside a number's
    noun phrase breaks the phrase (с 2 "горячими" платами reads двух, not двумя); (2) reads by form alone where
    no rule of form reaches: a number whose noun is left out or stands earlier in the sentence (1 ... а 2 ...
    as первый ... второй), a number between a noun and its genitive that can count or number (сын 3 хокаге as
    третьего, Пожар 3 двигателя), digits as wordplay (свою 7 for семью), a bare season pair (сезон 2012/13);
    (3) reads a thousand a verb takes as its object in the nominative (купит ещё 1000 предметов reads тысяча,
    not тысячу). Done = a rule for each of (1) and (3) with its pinned sentences in
    `tests/test_tts_textnorm_ru.das`; (2) is left to a context model or to the writer's own words, and a mark
    in the text is the override.

294. **The stress-context model loads whole into RAM and serves on the CPU alone.** `load_ru_stress`
    reads `tts_ctx_ru.gguf` into memory and serves the file's own Q4_K and Q8_0 planes
    (`ARCHITECTURE_TTS_FRONT_END.md#tts-stress-lanes`); there is no `.dlim` image of it, no mapped
    load, and no GPU seat - a Russian phonemize call on a GPU-served voice runs its context pass on the
    CPU pool beside the synthesis. The pass's walls are in `PERF_LEDGER.md`, the entry "the Russian
    stress-context model: its files and its pass's lanes". Done = the stress model's planes served from the mapped file with no copy, and a
    measured decision, per GPU home, whether its pass moves onto the voice's GPU seat or stays on the
    CPU, the figures in `PERF_LEDGER.md`.

295. **The Russian stress pass decides only the catalog's forms from context; a word outside the
    catalog has no context decision.** The context tier
    (`ARCHITECTURE_TTS_FRONT_END.md#tts-stress-context`) asks the stress-context model about the forms its
    catalog lists - the homographs and the е/ё pairs - and nothing else. Two gaps remain. (a) A form
    the pack lacks (loanwords, names, the dictionary's gaps) reads by the model-less tiers
    (`ARCHITECTURE_TTS_RU_STRESS.md#tts-ru-unknown-word`); the model scores only the classes the
    catalog allows a listed form, so it has no answer for an unlisted word. (b) A homograph outside
    the catalog reads the pack's default, or the rule tier's pick, whatever its sentence says. Done =
    an open-vocabulary stress head (per letter, is this the stressed vowel) read where the model-less
    tiers stand now, with a figure for unknown words on the short-sentence set beside theirs on the
    same set, and an exception list so a known word never regresses; each change scored through
    `harness/ru_stress_eval.das --pack` against the current front end on the same set.
296. **The discrete homes' batched decode past four streams is unaudited for the caps the Metal home carried.**
    A server on a discrete home holds one total from four concurrent requests to 32, each wave of four
    answering one wave time after the last. That shape is the scheduler's stream cap
    (`create_scheduler`'s `max_streams`, the server's `streams`, 4 by default): past it requests queue, so
    the first check is the same load with `streams` at the concurrency. With the cap lifted, the Metal home
    held four more limits of the same kind, each fixed there and each a place to look on Vulkan and CUDA
    (`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`, `ARCHITECTURE_GPU_BATCH.md`; the figures the M5
    Max's, `PERF_LEDGER.md`'s block-drafter entry):
    (a) the batched step's wide form began at five rows, so a step of three or four rows ran the
    small-batch forms - a plain batch of three and four streams ran Qwen3.6-35B-A3B at 261 and 298 tok/s
    where the wide form runs 315 and 370; (b) past eight rows the step left the one-weight-pass form for a
    per-row-group tier - Qwen3.8-27B ran twelve streams at 66 tok/s against 164 at eight, 161 once the
    step took row tiles; (c) a recurrent layer's projections are rows sites of their own tier and stayed
    row by row past eight after the step's other sites moved; (d) a weight site's plane sized to a four-row
    reach is overrun by a form that writes a whole eight-row panel - the gated q projection's was, and a
    recurrent trunk decoded later batches wrong. The instrument is one plain batched decode at 1, 2, 4, 8,
    12, 16 and 32 streams with the queue as deep as the stream count (`harness/dflash_sched_probe.das`'s
    plain leg is the Metal form): a total that falls or flattens between two counts names a cap, a per-kernel
    knockout (`DASLLAMA_METAL_KERNEL_SKIP`'s twin on the home) the site. Done = that sweep on the Vulkan
    home and the CUDA home over a dense trunk, a recurrent hybrid and a MoE, every count's total at or
    above the count below it up to the card's compute bound, each cap found fixed or ledgered with its
    measurement, and the rows in `PERF_LEDGER.md`.
297. **The block drafter's discrete arms wait on their first device run in the suites.** `test_dflash_drafter.das`'s
    `dflash-27b-discrete` arm, `test_gpu_resident_gemma4_e2b.das`'s drafter-form cells, and the discrete homes' top-k and pass-kernel cells
    (`df_topk_case`, `test_vkt_dflash_pass_kernels`) hold the Vulkan and CUDA device arms. Done = both arms and the
    cells green on a CUDA pass and a Vulkan pass, their `REPORT` lines cited.
298. **The discrete homes join a tick's speculative rounds for the assistant drafter alone.** With several streams
    speculating, Metal runs one joint round a tick for every drafter kind: the streams draft, and one verify carries
    every warm stream's rows (`register_dflash_joint`, `register_mtp_block_rounds`, the batch driver's same-slab groups
    for a NextN head). On the M5 Max that beats the plain batched step at two to four streams - Qwen3.8-27B with DFlash2
    94 / 109 / 116 tok/s against 49 / 70 / 82, Qwen3.8-Flash-Next 154 / 162 / 161 against 103 / 136 / 150 (`debug-jit`;
    `PERF_LEDGER.md`, the 2026-11-12 entry on the block drafter under the scheduler; the committed M5 board row of the 27B,
    Metal `tg128@4` in `performance/records/m5.json`, reads 79.5). The CUDA and Vulkan homes register the joint round for the gemma-4
    assistant drafter (`MtpAssistantSeams.rounds`) and for nothing else: under a block drafter or a NextN head
    `mtp_spec_eval_batch` steps each stream through its own round in turn, one verify command a stream, and no
    measurement of that against the plain batched step exists on either home. Done = the CUDA home's block-drafter
    joint round (`MtpBlockRoundSeams`: every stream's pass, then one N-row verify over the streams' rows - the rows
    tensor leaf holds sixteen) and the NextN head's, each stream token for token its plain walk, measured at 2, 3 and 4
    streams against the plain batched step and against `llama-server -np N` with the same drafter, the Vulkan home
    after its drafter arm (row 297), and the rows in `PERF_LEDGER.md`; or the measurement that says the joint round
    loses on a discrete card, ledgered in its place.
299. **A format's GEMV stamp set is spelled out a format at a time on each discrete home.** Every superblock format
    declares its one-row, N-column, four-column and gather stamps by hand on both homes (`KqGemv<Fmt>`, `KqGemv<Fmt>N`,
    `KqGemv<Fmt>N4`, `KqEmb<Fmt>` in `dasllama/dasllama_vulkan_classes.das`; the `CuKqGemv<Fmt>` / `CuKqEmb<Fmt>` twins in
    `dasllama/dasllama_cuda_classes.das`), each differing from its neighbours in the format alone, while `kq_tile_stamp`
    already generates the ladders that pick them. Done = the stamp sets generated from one macro over `KqFmt` on both
    homes, as row 230's cm2 column leaves, the kernel cells unchanged.
300. **The residual round on the CUDA home is slower than its acceptance explains.** `residual` is the acceptance a
    sampled stream keeps its distribution under, and the one whose rate can rise furthest: it accepts a draft with
    min(1, p / q) where `sample` accepts only an equal draw, so it accepts the most drafts of the three modes. Yet its
    round is the longest - the growth sits outside the drafter's pass, in the verify, the landing and the host's accept -
    and the NextN head under it on the 35B-A3B reads under the plain sampled stream. `harness/dflash_probe.das --mode
    greedy|sample|residual` (with `-r <drafter> --depth 7`, and with no drafter at `--depth 3` for the head) prints the
    round's split a mode. The accept reads p / q at the drafted id alone - a verify row's logit there and the row's
    denominator, and the drafter's q at that id - so a round needs two scalars a row; a row's distribution is read at one
    position a round at the most, the first rejected row's residual max(0, p - q), or the last row's p where every draft
    was accepted, and a point-mass draft's residual is p with the drafted id removed. Done = the residual round's added
    time attributed by stage on the 27B and the 35B-A3B (what its verify lands against a greedy one - picks, the
    selection planes, whole rows, the drafter's q a draft - and whether the selection landing serves the stream), the
    round landing the ratio's scalars and one row's draw where it lands rows, and the rows in `PERF_LEDGER.md`: a
    residual round at the greedy round's wall, its rate the highest of the three modes as its acceptance is, or the
    measurement that says why it cannot be; `sample` follows the same landing.
301. **The llama.cpp speculative reference rows keep no per-prompt rate.** The `llama-server` rows the discrete homes'
    block-drafter and speculative rows read against
    (`ARCHITECTURE_MEASUREMENT_REFERENCE_ROWS.md#cuda-reference-rows`) are the four prompts' second turns pooled into
    one rate, so a row carries no spread where `harness/dflash_probe.das` prints each prompt's. Done = the recipe
    keeping each prompt's `predicted_per_second` beside the pooled rate, and the next ledger entry's server rows with
    their min..max.
302. **The CUDA home's routed step falls behind llama.cpp as distinct streams grow.** Sixteen streams on their own
    prompts touch nearly every expert of a layer a step, and the step's rate stops scaling where the reference's holds:
    on the pod's RTX PRO 4500, `lcpp_bench --npl` against `llama-batched-bench` at 4 / 8 / 16 streams, tok/s
    (`debug-jit`, the reference's rows `external`; `PERF_LEDGER.md`, the 2026-11-14 entry on the final tree's token
    rows on both discrete homes): gpt-oss 468.0 / 649.6 / 996.0 against 526.9 / 675.4 / 1356.2, gemma-4-26B 423.4 /
    595.8 / 753.9 against 418.8 / 609.0 / 937.1. The reference force-feeds each stream a random token a step and samples
    nothing; our row generates through the scheduler. Done = the routed step at sixteen distinct streams priced a kernel
    (`harness/batch_streams_sweep.das --streams 16 --walls`), the form that takes the cost named, and the gpt-oss and
    gemma-4-26B rows at eight and sixteen streams against the reference's before and after; or the pricing here with
    the form kept.
303. **A dense carrier's batched step loses more than llama.cpp's as the prompts lengthen.** gemma-4 E2B Q8_0 on the
    CUDA home, sixteen streams, `lcpp_bench --npl 16` at 512-token prompts 2001.7 tok/s against `llama-batched-bench`'s
    2130.2, eight streams 1260.2 against 1308.0 (`debug-jit`, the reference's rows `external`; the same entry). Not
    split yet: the batched attention over the longer key runs, or the scheduler's fixed cost a tick, which shows most
    on the model whose sixteen-stream tick is shortest. Done = the row at 32-token and 512-token prompts through
    `lcpp_bench --npl-plen` and through `harness/batch_streams_sweep.das --plen`, the two instruments' difference and
    the two lengths' difference each named with its cost, and the form fixed with the eight- and sixteen-stream rows
    before and after; or the split here with the forms kept.
304. **A session's host K/V buffers are sized for the model's whole context whoever serves its rows.**
    `make_run_state` sizes the flat slabs for every position the model allows and writes none of them, so a session's
    resident memory follows the rows it stored - a device-served session on the Qwen3.8-27B adds 0.15 GB resident and
    reserves 17.4 GB of address space, one on the gemma-4-26B reserves 59 GB (`PERF_LEDGER.md`, the load-memory entry).
    The reservation is untouched on a home that serves the rows, and it is still made: a box that charges a reservation
    against its commit limit (Windows) pays it a session, and a tool that reads the das heap reads it as held. Done = the
    commit a device-served session costs on Windows measured on the reference box, and - where it is charged - the host
    slabs made when a row first comes to the host (a hydrate, a pass to the CPU rails) and not at the session's start;
    with the host bytes after the load, a session's and the device bytes in the ledger for every model the fleet runs
    beside the five the entry holds.
305. **A fleet run reads green over cells that never ran, and a long-lived pod's caches grow without bound.** The
    runner names the model files a run's cells ask that the models directory lacks (`MISSING`), and the volume lacks
    them: the `-local` mints of the format files, the K-quant twin of the mint file, SmolLM2 - twelve names on a run of
    eight files - so their cells skip on every fleet run. A name under a subfolder (`drafters/...`) is not looked for at
    all (`model_names` keeps bare names). A pod's own tree keeps every JIT object and module record each synced source
    state compiled, never evicting one: 31 GB of a 60 GB disk after two days of syncs, where the stocked suite and the
    CUDA pass from clean add about 5 GB. Done = the volume holding every file the stocked set names, or `pod_fleet.das -- up` running the mint
    recipes that make the local ones; `MISSING` naming a subfolder's file too; and `sync` dropping the compile records
    no source state it copies can reach.
306. **A model served wholly by the device still panics where it could decline, and keeps a few host copies only a
    re-arm reads.** A load on a discrete home keeps no planar plane (`ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load`,
    the trimmed lane), and a call the driver passes to the CPU rails on such a model is a panic by name
    (`blob_only_panic`): a media span, a rewind, a prompt past the mirror, a host-cached paged scheduler that drafts on
    the CPU. A re-arm whose walk declines leaves a model that serves nothing. On the host stay `bf16blob`, the
    per-layer embedding's projection - read by the CPU pre-step where the device takes none, by the re-arm's upload
    alone where it does - and `embq` / `embs`, the packed token rows the CPU embed reads and an untied table's device
    plane is placed from at every arm; a load the live walk declines (an n-gram table that rides the mapping, a plane
    the plan-load does not stream) keeps every plane beside the device's copy; a device-home session's recurrent state
    and prefill scratch are host buffers; and the facade's sessions are flat. Done = every call that would pass to the
    CPU on a model with no planar plane declined by name to its caller, the server failing the request and not the
    process; a declined re-arm restoring the model to a served state or failing the slot's bind; the host copies a
    re-arm alone reads read again from the file at the re-arm; and the live walk taking the models it declines today.
307. **A tower's device seat leaves its host planes, and CPU scratch a GPU call never reads, in place.** On the Vulkan and
    CUDA homes a vision or audio tower's image stays mapped whole after the upload touched every byte of it, read again
    only for a re-upload after a model drop and for the upload key's sample of host words; nothing releases the pages.
    An ASR decoder's sessions are flat at 8192 positions. Some weights sit in two forms at once: gemma3v's and qwen3v's
    exact lanes as f32 and a full f16 twin, qwen25v uploading both, whisper's tied embedding as f32 and q8 on its CPU q8
    image. With the image rail off a tower's image is built in anonymous memory. Done = for each tower family on each
    home, the host bytes after the load, after the first device-served call and a session's, each held to a stated
    need; the scratch sized where a call stays on the CPU; the uploaded pages released or the image read as the live
    load reads its gguf (`ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load`); and the two-form cases either one form or the reason for both in the family's architecture section.
308. **A plane the residency plan charges is taken past the arm on three paths.** The CUDA home takes its window
    chain's planes when the driver arms (`ARCHITECTURE_ENGINE_MEMORY.md#cuda-window-planes-at-arm`); the Vulkan home
    takes its own inside the first prefill (`pf_setup`), and the CUDA home's NextN head warm planes
    (`crd_pf_head_setup`) and its prompt cap word are taken at the first window that needs them, none checked where it
    is made. A card filled between the arm and that window hands back a failed allocation the kernels then run over.
    Done = every plane the plan charges taken at the arm on both homes, or checked where it is made and refused by
    name, each with a cell that holds the refusal through a fault seat as the window-fault form of
    `test_gpu_resident_llama.das`'s 1B Q8_0 block does; the asymmetry entry removed with it.
310. **Three Vulkan-home test files fail under the CUDA ask where their headers say they skip.**
    `test_gpu_resident_gptoss.das`, `test_gpu_resident_gemma4_e2b.das` and `test_gpu_resident_format_census.das`
    hold cells that read the Vulkan driver's witnesses with the CUDA driver armed, or hold a bar measured on the Vulkan home;
    the documented CUDA pass names none of them. Done = each cell
    skipping by name under the ask or reading the armed home's witness and bar, and a run of the three under
    `DASLLAMA_GPU=1 DASLLAMA_CUDA=1` green.
311. **A batched step the whole-model driver declines passes to the CPU rails, which the armed lane cannot run.**
    `rdec_batch_rows_served` passes a batch on a row past the mirror's cap or a recurrent row off its position, where the
    one-row step's passes fail by name (`rdec_pass_fail`); the armed lane holds no weight plane on the host. Done = a
    declined batch failing by name, held by a cell that walks a batch across the cap.
312. **The TTS staged mints hold the whole model in RAM.** `stage_pocket` and `stage_styletts2` read every tensor of
    the GGUF into a staging carrier (`PocketStaging`, `St2Staging`) under one file mapping
    (`stage_pocket_gguf`'s `fmap` holds its pages until the close), and `cache_via_image_staged` writes the image from it,
    so a mint's peak is the source file plus the staged planes: 78 MB of file and 94 MB of image for the 100M Pocket
    K-quant file (`pocket-tts-en-kq.gguf`), 353 MB of file and 101 MB of image for `kokoro-82m.gguf` on its q8 lane
    (`ls -l` on each file and on its prepared image beside it).
    `refuse_staged_source_past_cap` bounds the source at 1 GiB. The writer of a file that stores a lane's weights
    (`write_styletts2_gguf`, `dasllama-convert --gguf`) rides the same staging and holds two things more: every minted
    weight as its disk blocks until the file is written (93.9 MB for `kokoro-82m-q8.gguf`, 15.7 MB for
    `kitten-nano-q8.gguf`: the bytes of the written file's quantized tensors), and one mapping of the source its float
    tensors are copied out of. Done = the TTS mints and that writer writing each plane as its reader
    produces it, through a source opened with `gguf_source_begin`, the staging carrier holding spans and scalars
    alone.
313. **The Pocket codec's real-time factor on halves has no reading beside the f32 kernel's.** The unpinned lane
    serves the codec convs as the file's halves with no f32 copy (`TtsConv1d.wkh`, `test_tts_pocket.das`'s codec cell);
    no x86 or arm64 reading of the codec's real-time factor on that form sits beside the f32 kernel's. Done = the
    codec's real-time factor on an x86 and an arm64 box on both forms, in `PERF_LEDGER.md`.
314. **The server's speech worker runs the CPU chain at a third of the facade's rate, and the recipe lane further
    behind.** On the M5 on the CPU home a served kitten-nano request takes 241.9 ms for
    5.32 s of speech where the facade's line takes 105.6 to 110.3 ms for 7.14 s, and the recipe lane's image serves
    at 1.45 times the q8 lane's wall (1.49 on kokoro-82m) where the rig reads 1.10 to 1.15 (`PERF_LEDGER.md`'s "TTS
    weight formats" entry). Done = the stage that loses the time named from the worker's timings line, and a served
    CPU request within a fifth of the facade's real-time factor on both lanes or the reason it cannot be in
    `ARCHITECTURE_TTS.md`.
315. **The Russian front end holds 177 MB of heap.** A `kokoro-ru` load reads 177.5 MB on the das heap before any
    synthesis where an English StyleTTS2 load reads 40 MB and its q8 image is 93.7 MB mapped
    (`harness/tts_load_probe.das`, `PERF_LEDGER.md`'s "TTS weight formats" entry). Done = the heap's owners named a
    pack (the stress pack, the stress model, the context model), and each one that is read-only after the load
    served from a mapping, the load's heap figure beside the old one.
316. **The Pocket English board cells read re-minted files.** `pocket-tts-en-q8.gguf` and `pocket-tts-en-kq.gguf` carry
    the same weights under new driver keys (the clip trim, the EOS guard, the fade, the character replacements) and a
    new sha256, so the das rows `records/epyc9r14.json`, `records/gnr.json`, `records/graviton4.json` (cpu/tuned) and
    `records/m5.json` (metal/tuned, cpu/tuned, cpu/accel) hold for these two files were measured on the files they
    replace. Done = `gen_bench_records.das -- --workload tts` over the two files on each of the four boxes in the next
    release re-mint, each row's last board figure beside the new one in that re-mint's `PERF_LEDGER.md` entry.
317. **The f32 GEMM family's seat is borrowed on three classes and pinned on two.** `gemm_f32_tile_gen` carries a seat
    raced on the class's own hardware in `arm-i8mm` (the M5 Max), `x86-vnni512` (a Ryzen 7 PRO 8700GE) and
    `wasm-simd128` (that box, the wasm64 tuner under node), and a seat raced as the class on the Ryzen
    (`DAS_JIT_BASELINE=<class>`, `HOW_TO_GET_SIDECAR.md` section 10) in `x86-avx2` and `x86-avx`. `x86-amx` carries the
    `x86-vnni512` entry and `arm-sve` the `arm-neon` entry - a lower class's each, `arm-i8mm` sitting between the
    second pair: no box of either class is at hand. `arm-neon` carries a seat raced as the class on the M5 Max
    (`DAS_JIT_BASELINE=arm-neon`), and `arm-sve` holds that same entry beside it. The family lands the same bits on
    every seat (`ARCHITECTURE_CPU_KERNELS_TILES.md#f32-gemm-tile-family`), so a borrowed or pinned seat costs speed
    alone. Done = the release re-mint races the family on a box of each class and exports each profile whole.
318. **The Pocket text table is gathered on the host under every GPU home.** A chunk's prompt rows are the host's embedding
    gather (`pocket_prompt_embed`) uploaded to the prompt seat, so a GPU image carries the text table in its CPU form
    beside the device block - the one Pocket weight a device image still holds for the host
    (`ARCHITECTURE_GPU_TOWER_TTS.md#tts-pocket-seats`). Done = the table staged as stored in the device block, the rows
    gathered by a device stamp at the token ids the host uploads, the host copy gone from a GPU image, and the prompt
    seat's rows held to the CPU gather's on each home.
319. **Every GPU home's TTS seats are required into every LLM program of its build.**
    `dasllama_transformer.das` requires `dasllama/dasllama_vulkan_tts` under `?vulkan`,
    `dasllama/dasllama_cuda_tts` under `?cuda` and `dasllama/dasllama_metal_tts` under `?das_metal` beside the tower
    and ASR-decoder drivers, so a program that never speaks compiles the TTS seats' classes and the driver's instance -
    a cold-compile cost on every such build. The lever is a registration seam the TTS facade pulls in, so only a
    program that requires `dasllama_tts` carries a TTS driver.
321. **The discrete homes' speech cells carry no board row.** `gen_bench_records.das`'s TTS pass runs a das cell on the
    Vulkan leg (`--legs vulkan` under `DASLLAMA_GPU=1`) and on the CUDA leg (`--legs cuda` under `DASLLAMA_GPU=1
    DASLLAMA_CUDA=1`), each beside the family's package on torch CUDA where that package serves the GPU, and no board box
    holds their rows: the seats' readings are the `tts_synth` walls of the dated `PERF_LEDGER.md` entry on the CUDA
    speech seats' carveout and launch order. Done = the release re-mint runs `DASLLAMA_GPU=1 bin/daslang
    modules/dasLLAMA/performance/gen_bench_records.das -- --legs vulkan -w tts`, and the same with `DASLLAMA_CUDA=1` and
    `--legs cuda`, on the RunPod RTX PRO 4500 pod (a build carrying dasVulkan and dasCUDA, the `tts` venv's torch on
    CUDA), and the pod's records carry each catalog model's `vulkan` and `cuda` TTS rows.
322. **The fat exe's `lcpp_bench` sanity lines wait for the release.** A PR between releases that alters the Metal
    kernel library (`dasllama/dasllama_metal_kernels.das`), `performance/profile_common.das` or a `dasllama/` module
    `benchmarks/lcpp_bench.das` requires directly copies no `sanity:` or `tune gate:` line of an `lcpp_bench` run of the
    fat exe (`daspkg release --fat <class>`), so a fat exe built from a tree that differs from the last release's in
    those files has no first-start kernel sanity check read. Done = the release re-mint builds the fat exe of
    each class it ships, runs `lcpp_bench` on it on a box of that class, and copies each run's `sanity:` lines and
    `tune gate:` line into its PR body, or says the run printed none.
323. **`row_jam` is not yet a tuner axis.** The row-major GEMVs keep their row loop unjammed on x64
    (`dasllama_gemm_gen.das`, `rm_rows_walk`), and `harness/rm_row_jam_race.das` races both forms in one process: on
    zen4 (AMD Ryzen 7 PRO 8700GE, class `x86-vnni512`, `debug-jit`) the jam loses on six rows it changes, but wins mlx4
    `vpdpbusd_width256_mr8_accs1` at the tuner's rail shape, 0.674 against 0.940 ms unjammed at 640 x 32768, while
    losing at 4096 x 32768, 6.712 against 6.471 ms (the dated `PERF_LEDGER.md` entry on the row-major row jam). The
    shipped `x86-vnni512` mlx4 and mlx4b pick, that same accs1 row, unjammed trails its sibling
    `vpdpbusd_width256_mr8` (0.940 against 0.748 ms at 640, 6.471 against 4.375 at 4096, `debug-jit`). The tuner's
    grid never sees the jammed form, so a family whose rows the jam would win cannot pick it. Done = the release
    re-mint races `row_jam = true` beside each x64 row-major perm (a perm argument the generator already reads), at
    the rail shape and a serving width, and the profiles carry the winner.
324. **No board cell runs a Metal step past 8192 keys.** The rig's cells prefill 512 tokens and decode 128, so the tile
    form of a step's attention (`ARCHITECTURE_GPU_BATCH.md#metal-attn-tile`), the prefill's pieced score slab
    (`ARCHITECTURE_GPU_PREFILL.md#prefill-attn-slab`) and a slice past 8 GiB of the arena's start
    (`ARCHITECTURE_GPU_PREFILL_WINDOW.md#kv-mirror-arena`) enter no board row: their readings are the dated
    `PERF_LEDGER.md` entry on the tile attention race and the served bench's behind pass
    (`ARCHITECTURE_MEASUREMENT_SERVED.md#model-bench`). Done = the release re-mint adds a spawned Metal cell behind a
    base of 32768 tokens or deeper to `performance/gen_bench_records.das` and mints its rows on every board box.
325. **The six low-bit members' CPU families are untuned on two classes.** The `arm-sve` and `x86-amx` profiles
    (`performance/defaults/<class>.tune-defaults.json`) name the reference body for every family of the six members -
    `q20q8_rm_gemv_gen`, `q10q8_rm_gemv_gen`, and the `gemv`, `rm_gemv` and `tile` families of `iq1sq8`, `iq1mq8`,
    `tq2q8` and `tq1q8` - so those classes serve the members on the portable body; every other profile that carries
    these families names a timed winner. No box of the author's holds either class, and no box above one is at hand to race it under a pin.
    Done = each of those entries names the winner the tuner timed on a box the `performance/REVIEW.md` profile rule
    admits, the tuner line quoted in the PR body that lands it.
326. **No board cell serves a low-bit member.** The CPU, Metal, Vulkan and CUDA tiers serve `q20`, `q10`, `iq1s`, `iq1m`, `tq2`
    and `tq1`, and `performance/gen_bench_records.das` spawns no cell on a file any of them stores, so no board row times
    their served turns; their readings are the arc's dated `PERF_LEDGER.md` entries. Done = a spawned cell on one of the
    catalogued low-bit files (`performance/model_specs.das`: the Bonsai, Ternary-Bonsai and TriLM files among them) and
    its rows minted on every board box.
327. **Two races the low-bit GEMVs owe on the discrete homes.** (a) `gemv_grid_fmt` admits `iq1s` and `iq1m`, so the
    lanes rule (`gemv_lanes_per_row`) gives them 8 lanes a row from 25 to 48 blocks, and no shape
    `harness/gemv_cuda_vs_vulkan.das` races has n at or under 1536 (its smallest row is 1792): the rule's 8-lane branch
    is timed for no member, though the Qwen1.5-MoE expert down (n 1408, 44 blocks) is served on it. (b) The iq1
    grid-form race (`harness/vk_gemv_probe.das -- iq1`, the dated `PERF_LEDGER.md` entry on the iq1s and iq1m members'
    decode GEMV) prints no noise on either backend while its leader differs by backend: on Vulkan the nibble-expanded
    grid at 8 lanes reads 107.30 us summed on iq1m against the shipped 115.18, and on CUDA 8 lanes trail. Done = (a) the
    lane race carrying shapes with n at or under 1536 - the MoE down's 1408 x 2048 and one at or under 768 - timed on
    both homes, the 8-lane branch kept or changed by the result; (b) the grid-form race run on both homes with each
    backend's noise beside its rows, and the shipped form read against it.
329. **The translate chain is written once a discrete home.** `dasllama_cuda_nmt.das` (`cn_encode`, `cn_step`) and
    `dasllama_vulkan_nmt.das` (`nv_encode`, `nv_step`) dispatch the same kernels in the same order over the same
    buffers; the two files share the kernels, the word constants, the device gate and the step schedule
    (`dasllama_nmt.das`) and not the chain. The Metal gemma4uv encode (`metal_gemma4uv_encode`) likewise walks the
    stages `tower_gemma4uv_chain` walks for the discrete homes. Done = one rail-generic translate chain both discrete
    homes stamp, the Metal gemma4uv encode on the shared chain, and `check_kernel_twin_bodies`' reach widened to a
    driver chain so a second copy reds.
330. **The discrete templates the Vulkan home alone stamps wait on the CUDA home's hyper-connection family.**
    `FaGatherT` (the indexer layer's gather attention), `QsaBiasT` (the QSA indexer's bias), `HcNormFuseT`,
    `HcInjSumT` and `HcScatNormT` (the window mixer's fused read), `MoeFold16T` (the window's routed fold off half-float rows) sit in
    `dasllama_gpu_kernels_discrete.das` under `DISCRETE_ONE_HOME_STAMPS` (`REVIEW.das`). The CUDA home's indexer
    seat (`cud_rdec_set_qsa`, under `DASLLAMA_CUDA_QSA`) stamps the indexer's other templates and the mixer's
    `HcMixF16T`, and gathers on its own wide tile. Done = the CUDA home stamps each template its chain runs - the indexer's planes and
    dispatches behind `install_moe_gpu_resident_qsa`, the fused mixer and the fold in its window - and each name
    leaves the license as its stamp lands.
331. **The hyper-connection test files' loads and compares sit outside the load-once form.**
    `tests/test_gpu_resident_hc_micro.das` loads its 416 MB trunk once a cell through `own_load` (`load_micro`,
    `load_micro_form`: about ten loads a run) where one block with a form a host-layers and a regions ask would
    serve them (`tests/REVIEW_LOAD_ONCE.md`). `tests/test_gpu_resident_hc.das`'s CPU half compares its rows against
    the device half inside the block's body (`hc_cpu_cells`), and its cells pick the split-command compares and the
    pick-log asserts by the form the plan chose (`gpu_resident_host_layers`): the Flash-Next trunk fits one form a
    box - whole on a card that holds the experts, the host form on a 16 GB card. Done = the micro file on one block
    whose forms pin the host layers and the regions, the cross-form compares after the call; the Flash-Next block's
    CPU rows kept and compared after the call; and the form a cell asserts under pinned by the block's form where a
    box can hold it, a box fact otherwise.
332. **A set confidence cut moves the block drafter's selection to the host on the Metal home.** Its
    selector lands no confidence (`DflashDevSeams.select_conf`, the discrete homes' walks' alone), so a round under a cut a
    caller or the environment set runs the host's walk over the landed lists there (`dflash_draft_pass`); a trunk's
    own default stays off on that home. Done = Metal's walk lands its picks' confidences as the discrete stamps
    do, the cut read on the device, and a round under a set cut held to the host's kept count.
333. **Branches of the Flash-Next work no test fails without.** The confidence cut inside a round (the host walk's
    keep, the device's keep, the fall to the host's walk, `dflash_round_cut`'s landing word); the chain cut's 0.5
    default reaching a round (every micro cell pins it); the CPU indexer's own functions (`dasllama_qsa.das`: the
    kernel cells hold in-test copies of them) and its panics; `qsa_one_ratio`'s panics; the indexer seat's declines
    and the window's fallbacks (no masked stamp, no gather tile); the whole form's declines; the joint verify's
    fallback; a forced split-K with no stream count; a recurrent window past 4096 rows; the bench's `--run-id` and
    its refusal of an unknown flag; the alternate-device term of the draft rows' default. Of the
    indexer rows' carry: the row a host-cached batched step reads back (`rdec_read_row_kv`), the region term of
    `vk_rdec_qsa_rows` (its cell runs on one region), a paged host's run that starts off its first page row, the host's
    own pooling of landed rows, the flat hydrate ahead of a drop, the paged arms of the refusal and of the stash, the
    move's chunks past 4096 rows, the pool's keyless word and a context file's. Done = a cell a branch, each with its
    control.
335. **The CPU's batched step attends to every key on an indexer layer and writes no indexer key.**
    `attention_qwen35_batch` runs `attention_batch_decode` (`dasllama_batch.das`), which no indexer code reaches: a
    scheduler's CPU streams of an indexer model attend to every key past the dense rows, where the one-row step and the
    window pick (`ARCHITECTURE_ENGINE.md#qsa`), and a later window past the dense rows is refused by name for want of the
    rows those steps did not write. A paged host cache serves no indexer model on the CPU at all (`qsa_rows_absent_panic`).
    Done = the batched step's indexer layers write their keys and pick as the one-row step does, a paged session's raw
    keys read off its pool's plane, and a CPU scheduler's streams of the micro carrier held to the one-row chain past
    the dense rows.
334. **Sibling bodies of the Flash-Next work that fold.** The QSA selection's two bodies (`QsaSelectT`'s plain and
    register forms); the register norm with its scatter shares, written in `HcNormFuseT` and `HcScatNormT`; the joint
    round's head and tail (`mtp_joint_open` / `mtp_joint_close` / `mtp_joint_rounds`) against the single-stream round's
    (`mtp_spec_round_k`, `mtp_round_gather`); the BLKREG format hooks of the nine cm2 templates; `HcMixF16T` against
    `GkHcMix` (a type and a row stride); the two cut knobs' set / unset / pin trio (`set_dflash_confidence`,
    `set_mtp_chain_min_p`); `KqCm2BatchT.khr_tile`'s prefetch and B-store, twice each; the QSA pool's and query's
    rotation and row position; `rd_verify_stage_groups` against `rd_verify_stage`; the AMD rule bits' tables; and the
    pairs `rd_hc_cap` / `pf_hc_cap`, `dn_scan32_wgs` / `dn_scan_wgs`. Done = one body a set, the stamps and callers
    on it, the kernel files and the micro file green on both discrete homes.
336. **The CUDA home's expert chain has no route for a prompt window over the hot pool's own planes.**
    `cud_moe_ffn_xf_begin` (`dasllama_cuda_stream.das`) opens over a streamed group only, so the CUDA home refuses a
    load of host layers under a hot pool with the prompt stream off, by name (`pool_prompt_refusal`,
    `moe_gpu_pool_prompt_window` false at the CUDA install), where the Vulkan home's batch chain reads the pool's planes
    as resident regions. Done = the CUDA begin serves a pool-only window off the pool's device planes, its install
    passes `pool_window = true`, and the stream-off forms of `test_gpu_resident_moe`, `_moe_q8`, `test_gpu_resident_gptoss`
    and `test_gpu_resident_moe_stream_twin_iq` run on the CUDA home in place of `pool_prompt_refused_cell`.
337. **An ASR decoder a device home serves runs host-KV sessions, and three ASR families' stage scratch is untraced.**
    An ASR decoder's sessions are flat host-KV sessions (`create_session_`, Qwen3-ASR's `create_qwen3a_asr_session`
    among them) whatever home serves the decoder, never `create_device_session_`. Parakeet's, canary's and gemma4a's
    stage scratch, sized lazily inside the CPU stages, is not traced against their device hooks. Done = a device-served
    ASR decoder on a device-home session, and the three families' stage scratch sized only where a stage runs on the CPU.
338. **The host memory the tower scratch cut and the token-table pool room saved has no ledger figure.** The CPU scratch
    a GPU-flavored audio or vision tower image no longer sizes (`make_encoder_state`, the block scratch of gemma3v,
    gemma4v, qwen25v, qwen3v and qwen3a) and the hot pool's room that now leaves the token table out
    (`dasllama_gpu_resident.das`) change what a load holds on the host, with no `PERF_LEDGER.md` entry. Done = at the next
    release re-mint, one `PERF_LEDGER.md` entry with the peak footprint and the resident memory after the load, before
    and after the change, for one vision tower and whisper large-v3 on the CPU, Metal, Vulkan and CUDA homes, with the
    wall-clock pair, measured with no lever set.
339. **A fetch plan counts a resumable partial at its file's full size.** `fetch_models.das --run` sums every planned
    file's whole size against the free room, and the server catalog's room check (`utils/common/disk_room.das` through
    `model_catalog.das`) asks room for the whole artifact, while the downloader resumes a `<path>.partial` and writes
    only the bytes that are left. A rerun after an interrupted download on a nearly full disk is refused though the
    remaining bytes fit. Done = both checks subtract the bytes a valid partial already holds, bounded by the file's
    size, with a cell that plans over a partial and is refused only when the remainder does not fit.
340. **The discrete homes' routed rows on the board were minted under f32 routing.** A routed model's router on the
    Vulkan and the CUDA home reads f16 rows under an input rounded to a half (`ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token`),
    which the records rig's routed cells reach on both legs with no cell of their own. Done = the release re-mint's
    `performance/gen_bench_records.das -- --legs vulkan` and `--legs cuda` rows of every routed model, each row's last
    board figure beside the new one in that re-mint's `PERF_LEDGER.md` entry.
341. **The token step's fused forms are stamped for some weight formats where the unfused path serves every one, on both
    discrete homes.** A model in a format a fused form lacks runs that part as its separate dispatches; NVFP4 routed
    experts are one such model on both homes.
    - **Routed gate and up with the act.** Vulkan: `KqGemvLeafT.gu_shell`, stamped for k4, k5, k6, iq4xs, iq3s4, iq2s,
      nv4 and mx4 (`GEMV_SHELL_SKIP` in `dasllama_vulkan_classes.das` names every other format's `/gu_cls`), and taken
      over a per-32 or q8 down stack, or a superblock one whose format stamps the `xb_cls` shell (`L.egu` in
      `dasllama_vulkan_decode.das`). CUDA: the formats `cud_gemv_gu_fmt` answers for over a down stack
      `cud_gemv_xb_fmt` answers for (`CUD_GU_SKIP_KQ`, `CUD_GU_SKIP_B32` and `CUD_XB_SKIP` in
      `dasllama_cuda_classes.das` name the rest); every other format runs the gate GEMV, the up GEMV and the act
      (`crd_moe_tail`).
    - **The shared expert's gate and up with the act.** q8 alone on both: `Q8GemvGuN1` on Vulkan, `L.gate_up_fused`
      (`cud_gu_n_enc`, `crd_ffn_hidden`) on CUDA.
    - **The product whose epilogue carries the residual add and the next norm.** q8 alone on both: `Q8GemvAr`
      (`enc_q8_gemv_ar_cls`).
    - **The combine with the requant.** Vulkan: `ClsArCombRq` where the next head's feed is q8. CUDA: the combine
      (`enc_cls_ar_comb`) and the requant (`crd_rq_rows`) are two dispatches a layer on every format.
    Done = each form stamped for every format the unfused path serves at its sites on both homes, an NVFP4 routed model's
    token step counting the fused gate and up, and the folder's gate holding each fused predicate's format set to the
    unfused path's with no entry left on its exception list (`REVIEW_KQ_FORMATS.md`: "a diff that adds or widens a fused kernel form stamps it for every weight format the unfused path serves at the same sites").
342. **No norm rides a product on the token step of a hybrid routed model, and no residual add does, on either discrete
    home.** The Metal home's
    fused chain folds a layer's norm into the prologue of the product that reads it and the residual add into the
    epilogue of the product ahead of it (`ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain`), a layer's serial steps
    seven where the discrete homes run about fifteen: here the norm rides the residual step (add, rms and requant in
    one dispatch) and the add rides a product only through `Q8GemvAr`, which a routed model never takes, so a
    Qwen3.6-35B-A3B token is about 620 dispatches. Done = the prologue and epilogue forms on the template every home
    stamps, the discrete homes' token command taking them on every model the chain's shape admits, and a hybrid
    routed model's dispatches a token read against the Metal chain's.
344. **No cell loads a K-quant mixer on any home.** The Vulkan and Metal homes read a hyper-connection mixer's down and up
    planes in superblock formats and the CUDA home in k4 and k5 (`install_moe_gpu_resident_hc_fmts`;
    `ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`), so a model whose draft head stores its mixers as K-quant planes -
    every published Qwen4-35B-A3B quant - loads on each. No model cell loads one: the micro carrier's low rank (96) is no
    whole superblock. Done = a micro carrier with a 256-wide low rank whose K-quant mixers each home's cell drafts over.
345. **The reduced draft is the Vulkan home's alone, and under it the verify still scores the whole vocabulary.**
    `DASLLAMA_VK_DRAFT_ROWS` cuts the classifier rows a speculative draft scores - the NextN head's draft and the block
    drafter's selected pass - to the lowest N token ids; its default is the whole vocabulary, 98304 rows on an AMD device.
    The verify's rows score every vocabulary row whatever the cut, a defect in the verifier, and the CUDA and the Metal
    home have no cut at all. Done = the verify's rows score under the draft's cut, and the cut - the draft's and the
    verify's - serves on the CUDA and the Metal home as on the Vulkan one.
346. **The server's captured `/config` fixtures miss config keys the response carries.**
    `utils/dasllama-server/tests/fixtures/config.json` and `config_tts.json` hold no `ngram_table`, `draft_confidence`,
    `mtp_accept`, `kv_fixed` or `recurrent_state`, each a key `GET /config` answers and `control.html`'s `FIELDS` table
    reads, and no `prefill_decode_steps`, which `GET /config` answers; they record `kv_dtype` `f16` at source `default`
    where the server now answers `auto`. Both were captured on a Mac, and a capture from another home moves every
    box fact in them. Done =
    both fixtures re-captured by the commands of `tests/fixtures/README.md`, and the folder's checklist saying that a
    key a table of the page names counts as a read of that key.
347. **No bench cell spawns an image turn on a hyper-connection model.** `performance/gen_bench_records.das` runs an
    image-chat cell on a model whose spec names an mmproj companion, and no hyper-connection model's spec does: an
    image turn on Qwen4-35B-A3B reaches the embedding prefill's pre-stack step (`embd_pre_stack`,
    `ARCHITECTURE_ENGINE_SERVING.md#scheduler-step`), which no spawned or manual cell's input reaches. Done = the
    Qwen4-35B-A3B spec with its mmproj companion and an image-chat cell on it, its rows owed by the release re-mint.
348. **No benchmark-rig cell reaches the Metal DFlash2 round.** `performance/gen_bench_records.das` spawns no block-drafter
    cell and `PROFILE.md` lists none, so no rig row times the round's Metal forms: the next pass committed behind the
    verify (`ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead`), a single stream's recurrent fold
    (`ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold`), the selector's split walk (`ARCHITECTURE_GPU_MTP_ROUND.md#walk-split`)
    and the drafter's Q4_K planes off a float source (`ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image`). Done = the
    release re-mint adds a spawned cell whose input runs a DFlash2 round on a Metal box, takes its rows, and takes the
    `sanity:` and `tune gate:` lines for the changed Metal kernel library (`dasllama/dasllama_metal_kernels.das`).
349. **The DFlash2 round's pass behind the verify, split walk and Q4_K float mint are the Metal home's alone.** The
    Vulkan and CUDA homes walk a round's accept on the host, so no accepted count lands on the device for a next pass to
    read (`ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead`); they stamp the series walk `GkDflashWalk` and no split form
    (`ARCHITECTURE_GPU_MTP_ROUND.md#walk-split`); and their lanes mint a drafter's float tensors as Q8_0 where the Metal
    lane mints Q4_K (`dflash_float_fmt`). Done = each discrete home carries the three, or a reading on that home that
    rules one out, recorded in `ARCHITECTURE_GPU_ASYMMETRIES.md#gpu-asymmetries`.
352. **The native-MXFP4 routed gate-up fusion is a discrete template the Vulkan home alone stamps.** `Blk32GemvGuT` sits
    in `dasllama_gpu_kernels_discrete.das` under `DISCRETE_ONE_HOME_STAMPS` (`REVIEW.das`); the CUDA home's routed step
    serves mx4 gate and up stacks on the split path, `cud_gemv_gu_fmt` answering no for them (`followup_cuda.md` row 10).
    Done = the CUDA home's routed gate-up family stamps the template behind `cud_gemv_gu_enc` with its kernel cell and the
    name leaves the license.
353. **The Vulkan home's nvfp4 and tq4 indexer stamps are unmeasured against their alternatives.** Its nvfp4 decode
    attention is the float arm over the arithmetic decode (`nv4_pair`), a form that read slower on an RTX 5060 Ti than a
    packed integer dot over q8_0 query blocks (`PERF_LEDGER.md`, the 2026-12-08 zen2 entry on the nvfp4 K/V mirror); and
    a tq4 mirror's indexer window keeps its ungated masked tile at every length, the gather tile's bodies (`FaGatherT`,
    `FaGatherCm2T`) being the gated form alone (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`). Done = the float arm raced
    against an integer-dot arm on an NVIDIA and an AMD device with the faster stamped, and a gather tile with no gate
    measured against the masked tile on a tq4 window and stamped where it wins.
354. **The Vulkan board rows of the hybrid and Qwen4 models predate three default routes of the Vulkan home.** There
    `auto` keeps a hybrid model's recurrent state as halves (`resident_dn_state_f16`, a slot's `nvh x ds x ds` elements
    at 2 bytes where they were 4), serves a Qwen4 model's K/V cache as nvfp4 (`default_kv_dtype_for`), and gathers a
    hyper-connection model's n-gram side input on the device (`vk_rdec_ngram_table`), each on a route the records rig's
    `--legs vulkan` cells reach. Done = the release re-mint's `performance/gen_bench_records.das -- --legs vulkan` rows
    of every hybrid and Qwen4 model the rig carries, each row's last board figure beside the new one in that re-mint's
    `PERF_LEDGER.md` entry, and in that entry the peak footprint and wall-clock of one Qwen3.6-35B-A3B load on a Vulkan
    device with the state as floats (`--recurrent-state f32`) and as halves (`REVIEW_MEMORY.md`'s changed-formula pair).
