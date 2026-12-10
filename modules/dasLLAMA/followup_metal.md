# Metal / mac-session follow-up - the M5 catch-up ledger

**Status: OPEN (2026-08-31, unquirk pass).** The ledger for the parallel mac session that
forks after the unquirk pass's PR-1. Metal-tier perf items land here; the CPU items below are
mac-session work too -
the M-series CPU tiers are minted and raced from that box.

## 1. The smmla (i8mm) leg - RACED on M5, NEON keeps the crown

The five `dot = "smmla"` seats of `q8q8_tile_gen` (mr4/mr8 x kstep/nrsplit/gkstep,
`requires = "i8mm"`) raced for the first time in the 2026-09-01 M5 box mint, post the
PR-1 detection fix (`g_target_arm64_i8mm` consults `cpu_supports`, `+i8mm` appended to the
target machine). The `harness/smmla_probe.das` gate passed first: correctness OK, 2.02x
register-resident MAC throughput over sdot4 - the nominal ceiling. In the tile race that
ceiling does not survive the memory traffic plus the kg8 re-layout (the tile race:
`DAS_TUNE_MODE=tune harness/dasllama_tuner.das`'s q8q8_tile_gen family bench, m5): best smmla seat
`mr8_kstep2_nrsplit2` at 25893 us vs NEON `mr8_budget` at 21349 us (~21% behind; full table
in the m5 sidecar's race section and `~/.tune-history/m5/`). The `arm-i8mm` defaults profile
SHIPS regardless (`performance/defaults/arm-i8mm.tune-defaults.json`, exported from the full
m5 mint): its winners are the NEON ones, and its `i8mm` features fingerprint marks the smmla
seats raced-and-covered, so no M2+ box re-races them at adoption.

Consequences: an smmla kq tile emitter arm is NOT mac-leverage (the q8q8 verdict transfers -
the kq tiles are more memory-bound, not less); it remains a Graviton3+/c8g candidate raced on
that silicon, not built speculatively. SME/SME2 stays the researched-first tier: no seats, no
emitter, new kernel design (streaming mode + ZA tiles).

## 2. The fixtures - which GGUF per format, and where to get it

Every vehicle is a Llama-3.2-1B-Instruct requant unless named otherwise. zen2 holds them at
`D:\Work\llama.cpp\models\`; the M1 worktree box holds the same set at
`~/Work/llama.cpp/models/` together with the baked `.dlim` images beside each; the M5 starts
empty - `scp m1:~/Work/llama.cpp/models/<file> ~/Work/llama.cpp/models/` (or from zen2) per row.
The `-local` files are our own `llama-quantize --allow-requantize` products (the IQ ones with
`--imatrix`), the rest are bartowski / mradermacher downloads.

| format | vehicle GGUF | notes |
|---|---|---|
| IQ4_XS | `Llama-3.2-1B-Instruct-IQ4_XS.gguf` | the pilot (bartowski) |
| Q3_K | `Llama-3.2-1B-Instruct-Q3_K_L.gguf` | a third of the bytes are k5/k6 |
| IQ3_S | `Qwen2.5-1.5B-Instruct-IQ3_XS.gguf` (kernels) + `Llama-3.2-1B-Instruct-IQ3_M.gguf` (e2e/bench) | the Qwen file proves kernels, the local IQ3_M carries iq3_s on the bench rows |
| IQ3_XXS | `Llama-3.2-1B-Instruct-IQ3_XXS-local.gguf` | `Llama-3.2-1B-Instruct.i1-IQ3_XXS.gguf` (mradermacher) mixes in IQ2_S attn - the IQ2_S vehicle below |
| IQ4_NL | `Llama-3.2-1B-Instruct-IQ4_NL-local.gguf` | no imatrix needed |
| Q2_K | `Llama-3.2-1B-Instruct-Q2_K-local.gguf` | |
| IQ2_S | `Llama-3.2-1B-Instruct.i1-IQ3_XXS.gguf` | IQ2_S attn x32 + IQ3_XXS/IQ3_S/Q4_K/Q5_K - a MIXED vehicle by construction |
| IQ2_XS | `Llama-3.2-1B-Instruct-IQ2_XS-local.gguf` | carries q2_K on blk.0/1 ffn_down - the mixed-vehicle e2e of QUIRK 26 |
| IQ2_XXS | `Llama-3.2-1B-Instruct-IQ2_XXS-local.gguf` | prompt ids `128000,12805,5304,264,892`; the step-3 0.0267 top-2 tie |

The reference build for the ratios is llama.cpp b10660 (`~/Work/llama.cpp/build/bin/llama-bench`
/ `llama-simple` on the M1; the same tree serves the `simple_ids` oracle). Parity prompt for
every format: `harness/parity.das -- -m <gguf> -n 40 --ids 128000,12805,5304,264,892`.

## 3. Metal tier perf items

The per-format Metal items: the IQ4_XS lane-map gap is `followup_general.md` item 58, the
dispatch-loop probe method is `HOW_TO_ADD_A_FORMAT.md`'s Metal step, and the M1 tg tails of the
formats' bring-ups predate the ARM row-group decode - re-stamp a vehicle before quoting one.

## 4. The elementwise / activation-precision lane (the last M5 pp residual)

Attribution (M5, 1B iq2xxs, pp512 = 31 ms encode; `benchmarks/lcpp_bench.das
--for-debug-purposes --ngl 99 -p 512`, the prefill stage log line + per-kernel lab rates from
`benchmarks/matmul/bench_metal_kq_race.das`; the llama.cpp slice from its `llama-bench -p 512`
wall minus the same mm/attention accounting at test-backend-ops rates): mm 27.7 ms at measured
tensor-twin rates, attention 0.16 ms - the ~3 ms remainder is every non-matmul pass over the
activation planes (norms, residual adds, rope, swiglu, activation converts, glue). llama.cpp's
slice: ~1.7 ms.

**What already exists** - the producer-fused f16 twin family (`_hx`): `pf_enc_rms_hx`,
`pf_enc_add_rms_bhx_c` / `enc_preaddrms_bhx_c` (add+norm+half-emit in one, the sandwich seam too), `enc_swiglu_hx`/`enc_geglu_hx`,
`enc_qk_rope_hx`. On the dense path these cover the norm and activation producers; the
standalone `tw_half` fires only through `pf_cvt_panel` fallbacks and at the sites below.
Measured ceiling of ALL remaining converts (`DASLLAMA_METAL_PREFILL_SKIP=act_cvt` knockout on
`benchmarks/lcpp_bench.das --for-debug-purposes --ngl 99 -p 512 -n 16 -r 3`, m5):
**+0.65% pp512** (15334 vs 15235 tok/s) - the fusion rung is mostly banked already.

- **4a. The attention-out `_hx`** (the one live dense-path cvt): the AV kernels
  (`MetalAttnAV`, `MetalAttnAVMm`, the tensor `MetalAttnAVMmTensorT`) write only f32 `xb`;
  wo's X half twin comes from `pf_cvt_panel` at the `bxh_av` site. An HX store beside the
  simdgroup/tensor stores kills that pass. Caveat: `q_gated` models rewrite `bxb` through
  `enc_sigmul` AFTER attention - there the twin must come from sigmul (give it an `_hx`),
  or the site keeps the cvt. Prize: ~0.3% pp on M5, larger on M1/M4-class (same bytes,
  a third of the bandwidth). Three kernel variants + the gated ordering = half a day.
- **4b. Per-model cvt arms** still on `pf_cvt_panel`: the deltanet out (`bdno`), the MoE
  hidden (`bxh_mg`) and shexp, PLE gather/project (gemma4e), the embedder/cat legs. Same
  `_hx` pattern where the producer is ours; size per model class before building.
- **4c. THE BIG RUNG - f16 activation planes end-to-end for prefill.** The remaining ~1 ms/
  prefill vs llama.cpp is the f32 elementwise traffic itself (their graph moves half the
  bytes through every norm/add/act pass and needs no cvt at all). Touches plane formats,
  every elementwise kernel, attention, the CPU-fallback paths, logits/readback - and
  re-opens the numerics bars across the Metal parity and prefill cells of the llm area's
  blocks. ITS OWN ARC, planned; the acceptance bar is those parity cells plus a pp/tg board
  A/B per class.

## 6. The Metal kernel twins - the census for the Mac session (Boris, 2026-09-07)

Every `[metal_dispatch]` class has been read and the suspected twins compared line by line;
this entry is the map so the research is not done twice.
Boris: the Mac kernels are a follow-up done on the Mac, together with the Metal side of the Qwen
zoo. Facts that decide the order:

- 296 dispatch classes in `dasllama_metal_kernels.das` (175) + `dasllama_metal_prefill.das`
  (121): 173 are template stamps, 14 ride a `def abstract` base, ~44 are hand-written twins
  (~3000 lines addressable), ~65 singletons. The near-miss pairs that stay apart are the ones
  a document rules: the float/quant attention pairs (two binding layouts,
  `REVIEW_GPU_KERNEL_CLASSES.md`); the f4-slab GEMV crowns `MetalKqGemvIq3sF4` / `Iq3xxsF4` /
  `Iq2xxsF4` and `MetalKqGemvK5C` beside `K5T` (per-box crowns with their numbers,
  `ARCHITECTURE_GPU_QUANT_PLANES.md#metal-iquant-gemv-grid`); the `*Db` double-buffered shells beside the
  single-tile shells (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-ladder` carries the measurement); the
  compact-kargs and unread-bind asymmetries (`ARCHITECTURE_GPU.md#gpu-backends`); the four dense
  mul_mm shells (`MetalF32MulMm` xf/y at 1/2, `MetalQ8MulMm` and `MetalBf16MulMm` at 2/3,
  `MetalKqMulMmK45T` at 3/4, the MoE base's kargs at 5); the codebook grid
  tables twinned in the Vulkan home (`ARCHITECTURE_GPU.md#gpu-backends` role table); and the scalar attention trio beside
  the tensor QK/AV pair (`ARCHITECTURE_GPU_PREFILL.md#prefill-attn-slab`).
- Two thirds of the debt is one family: the per-format GEMV, MvB2/B4 and MvB8 copies - 36
  classes over 12 formats (`MetalKqGemv*` 7985-9319, `MetalKqMv*T` 8368-10970, `MetalKqMvB8*`
  8477-11102) where iq4xs and iq4nl differ in ONE line and iq2s and iq2xs in eight; the shells
  are byte-identical. One format-abstract shell per family with one `def abstract` decode per
  format (`stage_w16` / `dot_block`) closes ~1930 lines; `MetalKqGemvIq2xxsFam` and
  `MetalKqMulMmSplitTensorBase.stage16` already prove the shape in-tree. Keep the per-box crowns
  (`K5C`, `Iq3sF4`, `Iq3xxsF4`) as separate stamps; the F4 forks bundled a second change
  (`first_row * 2u` -> `* 4u`, `sumf[2]` -> `[4]`, `ib += 4u` -> `2u`) = two constants, F4 + ROWS;
  the `TILED` arm duplicates the b-loop for a measured +2% (k4) - prove the generated MSL
  byte-identical per stamp before and after.
- Then: the decode-side `MetalKqMulMmK45T` 12-bool `static_if` ladder (its prefill twins now
  derive the split tensor base's decode; the coupled-bool trap where `MetalKqMulMmIq4nl` must
  set `IQ4XS` and `IQ4NL` lives on in the kernels file). Two classes fold only when
  their (binding number -> field type, `@off`) maps agree: the
  SqAttn single/batched pairs (the layer slab through `@off`, the kargs at 4 vs 5 under `rt`),
  the rope-store single/batched pairs (the single form's raw-V buffer at 1 shifts every later
  binding) and the RmsNorm/AddRms pair (the residual at 1 shifts five) stay apart on that rule;
  `MetalSqAttnCombT` folds because both its stamps share one kargs struct at one binding. The
  Q8MvB2/B4 pair stays apart on the emitter: an NR-wide stamp needs a local fixed array of
  pointers, which has no MSL form.
- Rules for every conversion: a stamp's `tgmem=` string is `<LeafClass>_<method>_msl_tgmem`, so a
  hand class becoming a stamp keeps its names by keeping its named `[metal_kernel(name=..)]`
  def on the leaf and moving only the shared body to the template; a leaf that inherits a
  `[metal_kernel]` method AND declares its own emits BOTH kernels (a second
  `<Leaf>_<method>_msl` global), so a chain splits the shared decode from the kernel-carrying
  levels; an instance may add fields (the `MetalKqDequant<Fmt>` stamps bind their own `@ssbo`);
  a `@template_gate`d field may be named only inside a `static_if` arm on its own axis (a ternary
  infers both arms), and on a class template it declares no `@role = "read"`/`"write"` - the
  census cross-checks declared roles against the unreified body and reads the gated field as
  unused, while an undeclared role derives the same value; a per-stamp `@off`
  asymmetry on a shared binding rides a `@template_gate`d field pair at that binding plus one
  `static_if` accessor arm; a ROWS-style axis that stages per-row values in fixed arrays is not
  AIR-neutral (Metal's -O2 does not scalar-replace them once a stamp has two rows - the k4 tile,
  `followup_general.md` item 96); the kernel-unit gates (`tests/test_metal_gemv_kernels.das`,
  `test_metal_gemm_kernels.das`) are the parity lock per format - green before and after, on the
  M1 first, the M5 pass after.
- Detect-dupe (`utils/detect-dupe`) over the two files finds the exact-clone shells and the
  copied helpers; it does not see a twin whose bodies differ by a guard or an accumulator
  count, which is why the census reads the bodies.

## 5. The dense-KQ tensor twins' missing stamps

The nine iquant/split-scale tensor mul_mm twins stamp `T` and `TH` only. k4/k5/k6 additionally
carry the tall (`TH128`) and double-buffered (`THDb`, `THDb128`) stamps, and that is where the
tall in-kernel-dequant win lives (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-ladder` form 1). Race a tall
stamp for the iquant scaffold before assuming the k6 result transfers; the arc-end matrix's
soft spot is the deep-K w2 column (k6 0.91x / iq3s 0.88x / iq3xxs 0.92x vs llama.cpp on m5),
which is exactly the column a tall stamp serves.

## 7. The Qwen Metal sweep - the M5's Qwen text files, one at a time

The Metal Qwen pass: smallest file first, one file per run, each file gating on two things before the next
starts - the counting fixture matches (the parity pregate, 8/8 opening tokens) and both pp512
and tg128 read at or above 0.9 of llama.cpp. A file under either bar stops the sweep until it
is fixed; the fix lands as its own row above or its own PR, and the file re-runs. A Vulkan fix
for the same model or format is the first place to look.

Provenance, every row: the M5 Max, `performance/gen_bench_records.das -- -w llm --legs metal
--catalog all --jit --das-settle 10 --store <scratch>` with `DASLLAMA_ALLOW_UNTUNED=1` - the
das cell is the bench script under `-jit` with `--for-debug-purposes` (debug-jit: the Metal
kernels are the emitted stamps with the box profile's crowns, the CPU tune kernels run the
arm-i8mm class profile), 5 reps, `-p 512 -n 128`, `--ngl 99`; the reference is the stock
llama-bench at the ref pin (b10659), `-ngl 99`, the same shapes and reps, from a 10 s cool
slot. Rates are tok/s, mean over the reps with the rig's own stddev; the ratio is das over
llama.cpp. The scratch store is not in the tree; the rows here are the record.

| file | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| Qwen2.5-0.5B-Instruct-Q8_0 | 31069 +- 169 | 40459 +- 362 | 1.30 | 358 +- 47 | 490 +- 18 | 1.37 | 8/8 |
| Qwen3.5-0.8B-Q4_K_M [dn q8] | 16590 +- 35 | 23025 +- 60 | 1.39 | 337 +- 21 | 443 +- 3 | 1.31 | 8/8 |
| Qwen3.5-0.8B-Q4_K_M-q8out [dn q8] | 16653 +- 29 | 23049 +- 66 | 1.38 | 273.7 +- 8.2 | 443.5 +- 3.4 | 1.62 | 40/40 |
| Qwen3-0.6B-Q8_0 | 24669 +- 87 | 32194 +- 692 | 1.31 | 317.2 +- 41.0 | 441.2 +- 17.3 | 1.39 | 40/40 |
| Qwen2.5-1.5B-Instruct-IQ3_XS | 11559 | 15820 | 1.37 | 280.8 | 354.5 | 1.26 | 40/40 |
| Qwen3.5-0.8B-Q8_0 | 16921 +- 27 | 23060 +- 57 | 1.36 | 259.7 +- 13.9 | 396.6 +- 1.5 | 1.53 | 40/40 |
| Qwen2.5-1.5B-Instruct-Q8_0 | 11844 +- 28 | 14958 +- 24 | 1.26 | 209.0 +- 3.9 | 249.8 +- 10.2 | 1.20 | 40/40 |
| Qwen3-4B-Instruct-2507-Q4_K_M | 5067 +- 2 | 6643 +- 30 | 1.31 | 159.6 +- 2.4 | 164.0 +- 6.9 | 1.03 | 40/40 |
| Qwen3.5-4B-Q4_K_M [dn q8] | 4157 +- 2 | 5504 +- 8 | 1.32 | 127.9 +- 0.4 | 138.2 +- 0.3 | 1.08 | 40/40 |
| Qwen3-4B-Instruct-2507-Q5_K_M | 4899 +- 5 | 6636 +- 32 | 1.35 | 143.0 +- 0.5 | 138.8 +- 5.8 | 0.97 | 40/40 |
| Qwen3.5-4B-Q5_K_M [dn q8] | 4005 +- 5 | 5505 +- 7 | 1.37 | 117.5 +- 0.7 | 126.1 +- 0.2 | 1.07 | 40/40 |
| Qwen3-4B-Instruct-2507-Q6_K | 5091 +- 8 | 6648 +- 27 | 1.31 | 130.3 +- 0.4 | 133.2 +- 5.7 | 1.02 | 40/40 |
| Qwen3.5-4B-Q6_K [dn q8] | 4114 +- 8 | 5493 +- 35 | 1.34 | 108.4 +- 0.4 | 122.3 +- 0.2 | 1.13 | 40/40 |
| Qwen3-4B-Instruct-2507-Q8_0 | 5192 +- 10 | 6262 +- 27 | 1.21 | 108.5 +- 0.4 | 111.4 +- 4.6 | 1.03 | 40/40 |
| Qwen3.5-4B-Q8_0 | 4338 +- 7 | 5175 +- 41 | 1.19 | 93.0 +- 0.1 | 107.3 +- 0.1 | 1.15 | 40/40 |
| Qwen3.5-9B-IQ4_XS [dn q8] | 2496 +- 1 | 2490 +- 6 | 1.00 | 86.1 +- 0.1 | 85.4 +- 0.1 | 0.99 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat-Q4_K_M-local [shexp q8] | 5486 +- 21 | 6328 +- 51 | 1.15 | 200.7 +- 1.3 | 207.6 +- 0.3 | 1.03 | 40/40 |
| Qwen3.5-9B-Q8_0 | 2565 +- 4 | 3087 +- 18 | 1.20 | 57.0 +- 0.4 | 62.3 +- 0.1 | 1.09 | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-UD-IQ2_XXS | 3695 | 3934 | 1.06 | 139.0 | 168.9 | 1.22 | 40/40 |
| Qwen3.5-35B-A3B-UD-IQ2_XXS [dn+shexp q8] | 3307 | 3692 | 1.12 | 110.9 | 144.4 | 1.30 | 40/40 |
| Qwen3.6-35B-A3B-UD-IQ2_XXS [dn+shexp q8] | 3299 | 3681 | 1.12 | 109.2 | 141.3 | 1.29 | 40/40 |
| Qwen3.8-27B.i1-IQ3_S [dn q8] | 699 +- 14 | 882 +- 6 | 1.26 | 28.2 +- 3.3 | 28.9 +- 0.8 | 1.02 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat.Q6_K [shexp q8] | 5069 +- 40 | 5936 +- 355 | 1.17 | 164.0 +- 2.3 | 163.5 +- 4.1 | 1.00 | 40/40 |
| Qwen3.8-27B-UD-Q3_K_XL [dn q8] | 756 | 782 | 1.03 | 23.6 +- 1.3 | 28.8 +- 0.9 | 1.22 | 40/40 |
| Qwen3.5-35B-A3B-UD-IQ3_S [dn+shexp q8] | 3270 | 3269 | 1.00 | 105.0 | 131.0 | 1.25 | 40/40 |
| Qwen3.6-35B-A3B-UD-IQ3_S [dn+shexp q8] | 3262 | 3285 | 1.01 | 104.7 | 129.8 | 1.24 | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-UD-Q3_K_XL | 3187 | 3602 | 1.13 | 139.0 | 166.1 | 1.19 | 40/40 |
| Qwen3-30B-A3B-Thinking-2507-UD-Q3_K_XL | 3227 | 4027 | 1.25 | 137.7 | 165.8 | 1.20 | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-UD-Q3_K_XL | 3205 | 4009 | 1.25 | 138.1 | 166.0 | 1.20 | 40/40 |
| Qwen3.8-27B-UD-IQ4_XS [dn q8] | 493 +- 19 | 754 +- 7 | 1.53 | 22.1 +- 0.7 | 27.8 +- 1.0 | 1.26 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat.Q8_0 | 5348 +- 44 | 6004 +- 34 | 1.12 | 157.7 +- 2.0 | 179.7 +- 0.2 | 1.14 | 40/40 |
| Qwen3-8B-BF16 (llama.cpp bf16, das q8-requant: no ratio) | 2734 +- 10 | 3496 +- 10 | - | 34.9 +- 0.1 | 65.9 +- 0.1 | - | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-Q4_K_M (board row: `performance/records/m5.json`) | 3414 +- 13 | 3761 +- 13 | 1.10 | 136.3 +- 1.2 | 164.6 +- 0.2 | 1.21 | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-Q4_K_M | 3387 | 3669 | 1.08 | 137.1 | 165.3 | 1.21 | 40/40 |
| Qwen3.8-27B-Q4_K_M (board row: `performance/records/m5.json`, das sha 9c5f93d3e) [dn q8] | 752 | 906 +- 6 | 1.20 | 25.3 +- 0.4 | 28.0 | 1.11 | 40/40 |
| Qwen3.6-35B-A3B-UD-Q4_K_M [dn+shexp q8] | 3173 +- 15 | 3426 +- 9 | 1.08 | 95.7 +- 0.8 | 127.5 +- 0.2 | 1.33 | 40/40 |
| Qwen3-30B-A3B-Q8_0 | 3392 +- 23 | 3515 +- 21 | 1.04 | 104.8 +- 0.5 | 122.1 | 1.16 | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-Q8_0 | 3334 | 3381 | 1.01 | 103.5 | 122.3 | 1.18 | 40/40 |
| Qwen3.6-35B-A3B-Q8_0 | 3081 +- 15 | 3225 +- 12 | 1.05 | 89.1 +- 0.3 | 121.1 +- 0.3 | 1.36 | 40/40 |
| Qwen3-Coder-Next-Q4_K_M [dn+shexp q8] | 2091 | 2160 | 1.03 | 82.6 | 112.5 | 1.36 | 40/40 |

The format in a row's file name is the file's, not every plane's: on the tree these rows were read, the Metal load
served some planes from a q8 copy whatever the file carried. `[dn q8]` marks a deltanet hybrid whose recurrent
planes - qkv, gate, out, beta and alpha - read the q8 copy; `[shexp q8]` a routed file whose shared expert's
gate, up and down read it; `[dn+shexp q8]` both. So the 0.8B Q4_K_M and its q8out mint decode alike (443 and
443.5): their recurrent planes, where the two files differ, read the same q8 bytes. These rows re-mint once every
site reads its own format.

The fixture column past the first two rows is the coherence gate: 40 greedy tokens of the
counting fixture on Metal, token-for-token against llama.cpp's own greedy on the same file
(`harness/parity.sh` with `NGL=99` and the box manifest, so the crowned route serves). The
nine routed rows - the six iquant / q3_K expert files and Coder-Next - first declined
(no expert kernel for their formats; the 256-expert select cap); their rows are the re-times
after the split-format expert twins and the 16-deep select landed. The IQ2_XXS and Q3_K_XL
files first re-timed 0.59-0.95 with the twins' grid taking the padded panel's rows as tiles.
The 27B i1-IQ3_S row is the re-time after its tall stamp landed: before it the file read 644
against 743 (0.87), the sweep's first stop. The 27B UD-IQ4_XS first read 349 / 16.6 behind a
run of hot 30B cells (the rig kept a throttled warm re-run, 0.47x of its cold first run); the row
is its cool re-time, and the rig now keeps the cold run when the warm one reads slower.

The Llama-3.2-1B format matrix, the same rig and gate on the one small dense model (the
`-local` files are requants of the bartowski Q8_0; the i1-IQ3_XXS file mixes IQ2_S attention
with IQ3_XXS, IQ3_S, Q4_K and Q5_K planes, so its row exercises four passes at once):

| file | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| Llama-3.2-1B-Instruct-IQ2_XXS-local | 17683 | 21723 | 1.23 | 479.4 | 520.8 | 1.09 | 40/40 |
| Llama-3.2-1B-Instruct-IQ2_XS-local | 17636 | 21708 | 1.23 | 380.2 | 514.3 | 1.35 | 40/40 |
| Llama-3.2-1B-Instruct.i1-IQ3_XXS | 17518 | 21704 | 1.24 | 373.0 | 493.3 | 1.32 | 40/40 |
| Llama-3.2-1B-Instruct-IQ3_XXS-local | 17714 | 21737 | 1.23 | 405.9 | 498.3 | 1.23 | 40/40 |
| Llama-3.2-1B-Instruct-Q2_K-local | 17832 | 21644 | 1.21 | 395.7 | 484.4 | 1.22 | 40/40 |
| Llama-3.2-1B-Instruct-IQ3_M | 16644 | 21626 | 1.30 | 252.2 | 461.8 | 1.83 | 40/40 |
| Llama-3.2-1B-Instruct-Q3_K_L | 16545 | 19693 | 1.19 | 350.1 | 369.0 | 1.05 | 40/40 |
| Llama-3.2-1B-Instruct-IQ4_XS | 17299 | 20939 | 1.21 | 407.0 | 398.6 | 0.98 | 40/40 |
| Llama-3.2-1B-Instruct-Q4_0-local | 18352 | 21623 | 1.18 | 370.0 | 449.0 | 1.21 | 40/40 |
| Llama-3.2-1B-Instruct-IQ4_NL-local | 17466 | 20949 | 1.20 | 398.4 | 362.6 | 0.91 | 40/40 |
| Llama-3.2-1B-Instruct-Q4_K_M | 17000 | 21194 | 1.25 | 418.1 | 399.4 | 0.96 | 40/40 |
| Llama-3.2-1B-Instruct-Q5_K_M | 16570 | 21640 | 1.31 | 339.2 | 384.6 | 1.13 | 40/40 |
| Llama-3.2-1B-Instruct-Q8_0 | 17729 | 21723 | 1.23 | 299.6 | 319.4 | 1.07 | 40/40 |

The three iquant rows are re-times: the sweep first read them 0.91, 0.93 and 0.85 (the
IQ3_XXS stop), every split-scale site on the staged mul_mm stamp that re-dequantizes W per
32-row tile. The IQ2_XS file skips "19" on llama.cpp too; its
fixture is frozen off that file. The 40-token tg128 reads on a 1B move +-10% between cool
slots (the IQ2_XXS 1.09 / 1.26 / 1.30 across three re-times); the pp512 reads hold to 1%.

Gaps the sweep found, in order of what they block:
- Q4_0 had no Metal kernel at all, so a Q4_0 file served nothing on Metal: closed in this arc
  as the `Q40` flag on iq4nl's five stamps (the linear nibble map in the codebook slot), its
  dev-W pass and bake riding the class; the row above is the file's first Metal reading. The
  first read was 0.36 on prefill: the `-jit` rig child reads the bench sidecar beside the
  script, and the new crown was in the performance manifest only - both carry it now.
- The 1B decode sits at parity on the 4-bit dense formats (IQ4_NL 0.91, Q4_K_M 0.96, IQ4_XS
  0.98) while the 2- and 3-bit files decode 1.2-1.8 ahead and the Qwen 0.5B/0.6B decode 1.3-1.4:
  the 4-bit GEMVs against the 1B's widths (2048 / 8192, 32 heads of 64, 8 KV), the GEMV lab.
- The Metal routed block had no expert kernel for the iquant formats or q3_K (eight files
  declined): closed in this arc as the split-format expert twins on the dense split classes
  and the decode GEMVs on the site template; every stocked MoE file serves at 1.00-1.25 on
  prefill and 1.19-1.30 on decode. The 35B UD-IQ3_S pair sits on the line (1.00 / 1.01): the
  iq3s stage16 is the slowest of the set in the isolated expert-stamp race (1.03 of k4's).
- The iquant and q3_K tensor twins other than iq3s and iq3xxs still carry no tall stamp: q3_K
  prefill reads 1.03 on the 27B, IQ4_XS 1.00 on the 9B. The same one-stamp fold as the iq3s
  one, per format, raced on the file that reads lowest. The 1.5B IQ3_XS first read 0.90 on
  the staged stamps; its row is the re-time on the baked dev-W panels.
- The dense 4B decode sits at parity across Q4_K, Q5_K, Q6_K and Q8_0 (0.97-1.03): a GEMV
  shape gap on the 4B's widths, not a format's - the GEMV lab against the 4B's shapes.
- Qwen3-Coder-Next (qwen3next: 512 experts, top-10, expert width 512) declined on the select
  kernel's 256-expert cap: closed with the 16-deep select stamp. Its first read was 0.98 on
  prefill: at ten rows per expert the padded bucket panel is three quarters padding, and the
  routed block's activation and the down site's convert ran over the CPU's padded bound. The
  activation now writes the f16 twin itself (the dense HX form; no convert pass) and guards on
  the bucket rail's own padded total (basep[ne]); the row is the re-time, 1.03.
- Both Qwen3-Coder-30B files declined on a dense FFN width no layer dispatches (the file's
  `feed_forward_length` 5472, off the 64 lattice, on a fully routed model): fixed in this arc
  (`has_dense_ffn` / `mm_tile_widths_64_ok`), the rows above are their re-time.
- The q8 MoE expert prefill sits at parity on every q8 MoE file (30B 1.04, Coder 1.01, 35B
  1.05) while the same files decode 1.16-1.36 ahead and their q4_K twins prefill 1.08-1.10:
  the q8 expert mul_mm stamps (`MetalMoeMulMmQ8TensorT`), the family whose double-buffer
  race measured a loss - the GEMM lab against the expert shapes. On the M4 Pro, where the
  `moe_mulmm_q8` crown lost and the simdgroup base serves, Qwen1.5-MoE-A2.7B Q8 reads 0.96
  (1222 against 1273 t/s; decode 1.09) while its Q6_K sibling reads 1.00 and the k4 routed
  files 1.02-1.05 - the same q8 expert family, the base form this time.

### 7.1 The M4 Pro pass - the older-hardware check

The same driver on the M4 Pro (14-core, 64 GB, macOS 26.5; the same llama.cpp ref pin, its own
mint `performance/m4.tune.json`, the parity oracle built beside `build-stock`; the rig, flags and
debug-jit provenance are sec.7's). The mint raced
every mul_mm tensor twin and all thirteen kq formats, q8, the MoE and attention pairs LOST to
the simdgroup base by 4-10% (the M4 GPU has no neural accelerators; llama.cpp disables its own
tensor API below M5): only the kq_rows, kq_mvb2_k4_r2 and mulmm_bf16 crowns stand. Bar for the
box: 0.99 on both axes. The Llama-3.2-1B matrix first read pp 0.93 on every iquant file and
0.94-0.98 on the rest, tg 0.92-0.97 on every format but Q2_K / Q3_K_L / IQ3_M; the Qwen files
0.73 (0.5B Q8) and 0.80 (0.6B Q8) on decode. Two mechanisms, both landed:

- **Decode: the q8 GEMV starves at short reductions.** The reduction-split MetalQ8Gemv (2 rows
  per threadgroup, the n-walk across 4 simdgroups) at n=896 gives each thread one block and pays
  two barriers per row pair: 34-74 GB/s on the qkv / wo / w13 sites, 147 on the classifier,
  against the part's 267 GB/s. The row-per-simdgroup form (`MetalQ8GemvSg`, `MetalQ8GemvW13SwSg`)
  streams 267 on the classifier and 1.5-1.7x the split on the narrow sites; the split form is back
  ahead from n=2048 at classifier width on both boxes, so `GEMV_SG_MAX_N = 1536` picks per site.
  0.5B Q8 decode 4.2 -> 3.2 ms per token in the step trace; the rig rows below.
- **Prefill: dev-W compiled only behind the tensor crown.** The dequant-once panel path's win is
  the one-time dequant, not the tensor lane, yet its passes compiled only where the format's
  tensor stamp had won the dense race - never on this box. They now compile behind a toolchain
  probe (`g_pf_tensor_ok`), as do the split-format MoE twins, which are the only Metal path for
  the iquant / q3_K expert files (0.95 / 1.09 here against a CPU decline before).

| file (M4 Pro, every mechanism below landed) | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| Llama-3.2-1B-Instruct-IQ2_XXS-local | 3264 | 3451 | 1.06 | 252.8 | 256.2 | 1.01 | 40/40 |
| Llama-3.2-1B-Instruct-IQ2_XS-local | 3260 | 3452 | 1.06 | 245.1 | 255.8 | 1.04 | 40/40 |
| Llama-3.2-1B-Instruct.i1-IQ3_XXS | 3251 | 3453 | 1.06 | 238.6 | 245.4 | 1.03 | 40/40 |
| Llama-3.2-1B-Instruct-IQ3_XXS-local | 3256 | 3451 | 1.06 | 239.8 | 246.1 | 1.03 | 40/40 |
| Llama-3.2-1B-Instruct-Q2_K-local | 3132 | 3452 | 1.10 | 227.0 | 255.6 | 1.13 | 40/40 |
| Llama-3.2-1B-Instruct-IQ3_M | 3214 | 3450 | 1.07 | 232.5 | 252.2 | 1.08 | 40/40 |
| Llama-3.2-1B-Instruct-Q3_K_L | 2978 | 3452 | 1.16 | 176.2 | 194.4 | 1.10 | 40/40 |
| Llama-3.2-1B-Instruct-IQ4_XS | 3265 | 3451 | 1.06 | 246.2 | 249.6 | 1.01 | 40/40 |
| Llama-3.2-1B-Instruct-Q4_0-local | 3363 | 3452 | 1.03 | 243.8 | 253.9 | 1.04 | 40/40 |
| Llama-3.2-1B-Instruct-IQ4_NL-local | 3296 | 3452 | 1.05 | 243.2 | 247.8 | 1.02 | 40/40 |
| Llama-3.2-1B-Instruct-Q4_K_M | 3195 | 3451 | 1.08 | 243.4 | 242.5 | 1.00 | 40/40 |
| Llama-3.2-1B-Instruct-Q5_K_M | 2954 | 3452 | 1.17 | 192.8 | 190.8 | 0.99 | 40/40 |
| Llama-3.2-1B-Instruct-Q8_0 | 3326 | 3500 | 1.05 | 167.3 | 166.7 | 1.00 | 40/40 |

Before the mechanisms the same thirteen read pp 0.93-1.02 and tg 0.92-1.05 (IQ2_XXS 0.93 /
0.94, Q4_K_M 0.97 / 0.93, Q8 0.98 / 0.95). The Qwen text files the box held, the same rig and
gate, every mechanism landed; two rows sit under the 0.98 bar and are ledgered (sec.10 and
sec.8), the sweep continued past them:

| file (M4 Pro; board row = `performance/records/m4.json`) | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| Qwen2.5-0.5B-Instruct-Q8_0 | 7798 | 7923 | 1.02 | 296.6 | 301.0 | 1.02 | 40/40 |
| Qwen3.5-0.8B-Q4_K_M | 4313 | 5066 | 1.17 | 201.9 | 270.5 | 1.34 | 40/40 |
| Qwen3.5-0.8B-Q4_K_M-q8out | 4326 | 5067 | 1.17 | 201.1 | 270.5 | 1.35 | 40/40 |
| Qwen3-0.6B-Q8_0 | 6029 | 6638 | 1.10 | 246.1 | 267.0 | 1.08 | 40/40 |
| Qwen2.5-1.5B-Instruct-IQ3_XS | 2315 | 2490 | 1.08 | 163.8 | 184.2 | 1.12 | 40/40 |
| Qwen3.5-0.8B-Q8_0 | 4463 | 5030 | 1.13 | 170.9 | 227.2 | 1.33 | 40/40 |
| Qwen2.5-1.5B-Instruct-Q8_0 | 2381 | 2457 | 1.03 | 125.7 | 129.3 | 1.03 | 40/40 |
| Qwen3-4B-Instruct-2507-Q4_K_M | 815 | 939 | 1.15 | 81.8 | 84.7 | 1.04 | 40/40 |
| Qwen3.5-4B-Q4_K_M | 756 | 851 | 1.13 | 61.1 | 69.3 | 1.13 | 40/40 |
| Qwen3-4B-Instruct-2507-Q5_K_M (sec.10) | 776 | 938 | 1.21 | 59.2 | 57.1 | 0.96 | 40/40 |
| Qwen3.5-4B-Q5_K_M | 727 | 872 | 1.20 | 51.4 | 55.0 | 1.07 | 40/40 |
| Qwen3-4B-Instruct-2507-Q6_K | 827 | 939 | 1.14 | 65.6 | 67.5 | 1.03 | 40/40 |
| Qwen3.5-4B-Q6_K | 745 | 866 | 1.16 | 52.3 | 60.5 | 1.16 | 40/40 |
| Qwen3-4B-Instruct-2507-Q8_0 | 880 | 883 | 1.00 | 53.5 | 54.2 | 1.01 | 40/40 |
| Qwen3.5-4B-Q8_0 | 808 | 812 | 1.01 | 43.7 | 52.1 | 1.19 | 40/40 |
| Qwen3.5-9B-IQ4_XS | 428 | 442 | 1.03 | 38.7 | 41.4 | 1.07 | 40/40 |
| Qwen3.5-9B-Q8_0 | 447 | 442 | 0.99 | 26.4 | 29.0 | 1.10 | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-UD-IQ2_XXS (sec.8) | 792 | 767 | 0.97 | 76.3 | 90.1 | 1.18 | 40/40 |
| Qwen3.5-35B-A3B-UD-IQ2_XXS | 735 | 743 | 1.01 | 55.3 | 76.4 | 1.38 | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-Q4_K_M (board row: `performance/records/m4.json`) | 780 | 799 | 1.02 | 76.3 | 93.9 | 1.23 | 40/40 |
| Qwen3.8-27B-Q4_K_M (board row: `performance/records/m4.json`) | 125 | 125 | 1.00 | 11.5 | 13.1 | 1.13 | 40/40 |
| Qwen3.6-35B-A3B-UD-Q4_K_M | 747 | 788 | 1.05 | 48.5 | 66.4 | 1.37 | 40/40 |

The eighteen files the box could not hold beside these ran staged - fetched, timed on the same
rig and gate, the staged copy deleted (three of the day's own fetches went the same way to make
Coder-Next's room); the two under the bar are the q8 expert prefill and the k4 expert GEMV at
Qwen1.5-MoE's 1408-wide experts (the q8 bullet above, sec.11), and the BF16 row has no
like-for-like pair (`followup_general.md` row 144):

| file (M4 Pro, staged) | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| Qwen3.6-35B-A3B-UD-IQ2_XXS | 733 | 747 | 1.02 | 55.1 | 75.0 | 1.36 | 40/40 |
| Qwen3.8-27B.i1-IQ3_S | 124 | 126 | 1.02 | 12.4 | 13.9 | 1.12 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat.Q6_K | 1209 | 1205 | 1.00 | 95.4 | 100.1 | 1.05 | 40/40 |
| Qwen3.8-27B-UD-Q3_K_XL | 126 | 128 | 1.01 | 12.9 | 13.5 | 1.05 | 40/40 |
| Qwen3.5-35B-A3B-UD-IQ3_S | 745 | 730 | 0.98 | 52.5 | 69.1 | 1.31 | 40/40 |
| Qwen3.6-35B-A3B-UD-IQ3_S | 741 | 739 | 1.00 | 52.6 | 68.8 | 1.31 | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-UD-Q3_K_XL | 738 | 773 | 1.05 | 68.4 | 81.2 | 1.19 | 40/40 |
| Qwen3-30B-A3B-Instruct-2507-UD-Q3_K_XL | 747 | 790 | 1.06 | 68.2 | 81.3 | 1.19 | 40/40 |
| Qwen3-30B-A3B-Thinking-2507-UD-Q3_K_XL | 749 | 794 | 1.06 | 68.2 | 81.3 | 1.19 | 40/40 |
| Qwen3.8-27B-UD-IQ4_XS | 125 | 127 | 1.01 | 12.9 | 13.1 | 1.02 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat.Q8_0 (q8 expert bullet) | 1273 | 1222 | 0.96 | 83.2 | 91.0 | 1.09 | 40/40 |
| Qwen1.5-MoE-A2.7B-Chat-Q4_K_M-local (sec.11) | 1227 | 1211 | 0.99 | 113.4 | 109.6 | 0.97 | 40/40 |
| Qwen3-8B-BF16 (llama.cpp bf16, das q8-requant: no ratio) | 493 | 471 | - | 16.8 | 30.8 | - | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-Q4_K_M | 770 | 791 | 1.03 | 77.3 | 94.2 | 1.22 | 40/40 |
| Qwen3-30B-A3B-Q8_0 | 809 | 815 | 1.01 | 55.9 | 65.6 | 1.17 | 40/40 |
| Qwen3-Coder-30B-A3B-Instruct-Q8_0 | 799 | 792 | 0.99 | 55.9 | 65.6 | 1.17 | 40/40 |
| Qwen3.6-35B-A3B-Q8_0 | 770 | 789 | 1.03 | 44.4 | 64.1 | 1.44 | 40/40 |
| Qwen3-Coder-Next-Q4_K_M | 491 | 502 | 1.02 | 42.6 | 62.5 | 1.47 | 40/40 |

The whole M4 pass: 53 files, 53 coherent, 47 at or above 0.98 on both axes, four under it and
ledgered (the k5 GEMV at the 4B widths, the routed IQ2_XXS 30B's tensor twins, the two
Qwen1.5-MoE expert kernels), one on the bar, one without a pair.

The third mechanism, found after the table's first fill: **the step wait wakes late.** On
Llama-1B Q8 the per-step trace put the GPU at 5.73 ms per token, under llama.cpp's 6.0, and
the wall at 6.4-6.7 - the GPU idled 3.3-3.6 ms before every third step with the next command
buffer already queued, the blocking `waitUntilCompleted` returning about a step late, a mode
that locks per process and that the M5 never enters; the bench process pays it on every
unchained step too (IQ2_XXS 235.7 against 256.5 t/s). A spin on the command buffer's GPU end
time removes it (5.66 ms per token, three runs alike; the M5 unchanged), shipped on by default
as `DASLLAMA_METAL_WAIT_SPIN` (`ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain`): decode 0.94 -> 1.03 (0.5B),
0.96 -> 1.03 (1.5B), 0.95 -> 1.00 (Llama Q8), 0.93 -> 1.00 (Llama Q4_K_M).

The fourth: **the 128-row tall stamps lose on this GPU** (Llama-1B 5%, the 30B 1%, the 9B
even) and open only behind the `hmm_tall` crown the mint races (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-ladder`,
the occupancy-floor paragraph); the M5's sidecars carry the crown by hand until its next mint.
The table above is the family under all four.

Open on this box, to the 0.99 bar:
- The fused QKV GEMV (`MetalQ8GemvQkvRsT`) keeps the split reduce at every dim (~1% on the
  0.5B), and the n=2048 narrow-d band where the M4 still wants the row form and the M5 the
  split: sec.8 and sec.9.
- Dense q8 prefill 0.95-0.98 below dim 1536 (the mulmm base at these widths), the MoE
  split twins' prefill 0.95, and the remaining 20 Qwen files never timed here.

### 7.2 The gemma pass - both boxes

The same driver over every gemma file the two boxes stock (gemma-2, gemma-3, the gemma-4 dense
and E-series, the 26B-A4B MoE in five formats), sec.7's rig and bar (0.98 on both axes, the
40-token instructed counting fixture token-for-token against llama.cpp's own greedy). Four
mechanisms landed on the way:

- **The E-series decode built its PLE side input from nothing.** The hub's decode path consulted
  the prefill's device pre-step gate at one position; the Metal gate answered yes, the CPU pre-step
  was skipped, and the Metal decode copied the unfilled host rows - every E-series q8 file served
  garbage from the second token on both boxes. The gate is now two seats, one per direction
  (`register_ple_gpu_decode_gate`).
- **The k4/k5/q40 PLE token tables gather on device.** The prefill's GPU pre-step took q8 tables
  only; every other table fell to the serial CPU gather, and the E2B Q4_0 and Q4_K_M files
  prefilled at 0.49 and 0.51 of llama.cpp on the M5. The token-table gather family (`MetalEmbed*`)
  reads them off their native planes; the rows below read 1.11 and 1.18.
- **The dev-W bake left the expert stacks in.** gemma-4 splits its fused expert stacks per expert
  at load, every slice passed the bake's format-and-size predicate, and a 26B image carried 32 GB of
  panels the routed block never reads (47 GB, an eight-minute bake). The bake refuses expert
  slices (IMAGE_VERSION 38): the same image is 18 GB, its dev-W plane 3.1 GB over 205 dense sites,
  baked in under a second. Both readings are the metal-flavor mint of
  `gemma-4-26B-A4B-it-UD-IQ3_XXS.gguf` as the rig's cell logs it (`performance/gen_bench_records.das
  --legs metal --catalog all --jit`, the `dasLLAMA image:` lines): the 47 GB / 493 s mint on the
  M5 Max before the change, the 18 GB / 0.8 s mint on the M4 Pro after it.
- **The routed block serves q40 expert planes.** A Q4_0 26B declined `graph` on both boxes and ran
  the whole model on the CPU rails, though the dense q40 kernels had shipped: the routed ladders
  carried no q40 arm. q40 joins the split-format expert twins off the iq4xs template
  (`MetalMoeMulMmQ40T/TH/TH128/THR`) with its own expert GEMV (`MetalMoeGemvQ40`); the M5 row below
  reads 1.05 and 1.11.

| file (M5 Max; a board row is a file `performance/records/m5.json` covers, its cell an older commit's) | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| gemma-3-1b-it-Q8_0 | 17866 | 24256 | 1.36 | 288.4 | 327.3 | 1.13 | 40/40 |
| gemma-2-2b-it-Q4_K_M | 8578 | 11378 | 1.33 | 211.7 | 228.4 | 1.08 | 40/40 |
| gemma-2-2b-it-Q8_0 | 8757 | 11383 | 1.30 | 154.7 | 165.9 | 1.07 | 40/40 |
| gemma-4-E2B-it-Q4_0 | 7629 | 8452 | 1.11 | 177.4 | 215.0 | 1.21 | 40/40 |
| gemma-4-E2B-it-Q4_K_M | 7209 | 8516 | 1.18 | 175.7 | 219.1 | 1.25 | 40/40 |
| gemma-3-4b-it-Q8_0 | 5923 | 7103 | 1.20 | 107.9 | 114.5 | 1.06 | 40/40 |
| gemma-4-E2B-it-Q8_0 (board row) | 7545 | 9100 | 1.21 | 137.5 | 160.5 | 1.17 | 40/40 |
| gemma-4-E4B-it-Q8_0 (board row) | 4411 | 5330 | 1.21 | 81.7 | 90.4 | 1.11 | 40/40 |
| gemma-3-12b-it-Q4_K_M | 1762 | 2163 | 1.23 | 62.2 | 65.2 | 1.05 | 40/40 |
| gemma-4-12B-it-Q4_K_M (board row) | 1664 | 2086 | 1.25 | 59.4 | 64.0 | 1.08 | 40/40 |
| gemma-4-12b-it-Q5_K_M | 1635 | 2117 | 1.30 | 53.1 | 51.0 | 0.96 | 31/40 (a) |
| gemma-4-12b-it-Q6_K | 1690 | 2072 | 1.23 | 48.2 | 50.3 | 1.04 | 40/40 |
| gemma-4-12B-it-Q8_0 | 1763 | 2136 | 1.21 | 39.9 | 41.0 | 1.03 | 40/40 |
| gemma-4-26B-A4B-it-UD-IQ3_XXS | 3461 | 4009 | 1.16 | 108.7 | 129.4 | 1.19 | 40/40 |
| gemma-4-26B-A4B-it-UD-IQ4_XS | 3429 | 3856 | 1.12 | 99.4 | 110.8 | 1.12 | 40/40 |
| gemma-4-26B-A4B-it-Q4_K_M (board row) | 3467 | 3943 | 1.14 | 99.5 | 118.8 | 1.19 | 40/40 |
| gemma-4-26B-A4B-it-Q8_0 | 3344 | 3767 | 1.13 | 91.5 | 106.4 | 1.16 | 40/40 |
| gemma-4-26B-A4B-it-Q4_0 | 3796 | 3979 | 1.05 | 120.1 | 132.7 | 1.11 | 40/40 (b) |
| gemma-4-26B_q4_0-it (QAT) | - | - | - | - | - | - | CPU pregate red (c) |

| file (M4 Pro; board row = `performance/records/m4.json`) | pp512 llama.cpp | pp512 das | ratio | tg128 llama.cpp | tg128 das | ratio | fixture |
|---|---|---|---|---|---|---|---|
| gemma-3-1b-it-Q8_0 | 4248 | 4425 | 1.04 | 171.5 | 182.0 | 1.06 | 40/40 |
| gemma-2-2b-it-Q4_K_M | 1521 | 1691 | 1.11 | 114.9 | 118.8 | 1.03 | 40/40 |
| gemma-2-2b-it-Q8_0 | 1585 | 1688 | 1.06 | 80.4 | 81.6 | 1.01 | 40/40 |
| gemma-4-E2B-it-Q4_0 | 1572 | 1584 | 1.01 | 108.4 | 121.6 | 1.12 | 40/40 |
| gemma-4-E2B-it-Q4_K_M | 1494 | 1593 | 1.07 | 106.5 | 129.6 | 1.22 | 40/40 |
| gemma-3-4b-it-Q8_0 | 982 | 983 | 1.00 | 54.7 | 55.5 | 1.01 | 40/40 |
| gemma-4-E2B-it-Q8_0 (board row) | 1558 | 1541 | 0.99 | 78.6 | 86.3 | 1.10 | 40/40 |
| gemma-4-E4B-it-Q8_0 (board row) | 786 | 772 | 0.98 | 42.3 | 45.7 | 1.08 | 40/40 |
| gemma-4-12B-it-Q4_K_M (board row) | 276 | 290 | 1.05 | 29.4 | 30.7 | 1.04 | 40/40 |
| gemma-4-12b-it-Q5_K_M | 263 | 297 | 1.13 | 21.2 | 21.6 | 1.02 | 40/40 |
| gemma-4-12b-it-Q6_K | 279 | 297 | 1.07 | 22.4 | 23.8 | 1.06 | 40/40 |
| gemma-4-12B-it-Q8_0 | 298 | 297 | 1.00 | 18.8 | 19.2 | 1.02 | 40/40 |
| gemma-4-26B-A4B-it-UD-IQ3_XXS | 729 | 797 | 1.09 | 59.5 | 66.8 | 1.12 | 40/40 |
| gemma-4-26B-A4B-it-UD-IQ4_XS | 741 | 778 | 1.05 | 53.8 | 54.8 | 1.02 | 40/40 |
| gemma-4-26B-A4B-it-Q4_K_M (board row) | 731 | 818 | 1.12 | 53.9 | 60.4 | 1.12 | 40/40 |
| gemma-4-26B-A4B-it-Q4_0 | 758 | 790 | 1.04 | 68.9 | 70.3 | 1.02 | 40/40 (b) |
| gemma-4-26B_q4_0-it (QAT) | - | - | - | - | - | - | CPU pregate red (c) |

(a) The M5's decode sits at 0.96 on the k5 file - sec.10's gap at a third width (n=3840). Its
fixture flips at token 21 on a 0.03-logit near-tie the Metal chain lands on with no crown armed
(the k5 tensor twin holds the double-precision oracle at the production width - the kernel cells
now run kdim 3840); the token gate is no instrument for that row (`followup_general.md` row 151,
the fixture margin floor). (b) The routed block serves thirteen expert-plane formats, q40 among
them: the ggml-org Q4_0 26B carries q40 fused gate_up stacks beside 704-wide Q4_0 down stacks, which
serve in their per-32 form (q4032), and runs the routed block on both boxes through the q40 split twins, the q40
expert GEMV and the q4032 routed stamps. (c) The Google QAT file is the ggml-org checkpoint's twin (its scale tensors are
byte-identical; only the token table's format and the Q4_0 rounding differ) and diverges on the
CPU kq-native rails at one token: a top-8 router pick at layer 29 on an 8e-5 margin, which the
arm64-sdot backend lands the other way - the CPU pregate refuses the file, so its rows stay
unmeasured (`followup_general.md` row 152 has the activation form behind the margin); on Metal,
whose GEMVs read the f32 activation, the same fixture holds 40/40 through the q40 expert twins.

## 8. The M4 Pro's routed iquant files prefill at 0.97 of llama.cpp

Qwen3-30B-A3B IQ2_XXS reads pp 0.97 (767 against 792 t/s) with decode 1.18, the M5 1.06 on the
same file (the sec.7.1 and sec.7 rows). The iquant and q3_K expert planes have no gathered
simdgroup kernel: their prefill is the split-format tensor twins alone
(`ARCHITECTURE_GPU_PREFILL_MOE.md`), and on this GPU every tensor stamp runs a few percent under
its simdgroup form (the dense race's verdict on all thirteen formats), so the routed file
inherits that few percent with nothing to fall back on. Unquirked: a simdgroup twin of the
split-format expert mul_mm for the routed sites, raced per box like the dense ones; the fused QKV
decode GEMV (`MetalQ8GemvQkvRsT`) keeping the reduction-split form at every dim is the remaining
decode item, worth ~1% on the 0.5B. The dense q8 prefill this row first carried closed with the
uncrowned q8 dev-W arm and the tall crown (0.5B 1.02, 1.5B 1.03, Llama Q8 1.05).

## 9. The n=2048 narrow-width GEMV band splits by box

At n=2048 and d=4096 the row form reads +28% on the M4 Pro and -9% on the M5 Max; at classifier
width the split form is ahead on both, so `GEMV_SG_MAX_N` stops at 1536 and Llama-1B's qkv / wo
sites (dim 2048) keep the split form on the M4. Unquirked: a `q8_gemv_sg_2k` decode crown raced
at kdim 2048 in `metal_tensor_race_decode`, extending the row form to 2048 where it wins.

## 10. The k5 decode GEMV sits 3-4% under llama.cpp at the Qwen3-4B widths on both boxes

Qwen3-4B-Instruct-2507-Q5_K_M reads tg 0.96 on the M4 Pro (57.1 against 59.2 t/s, the sec.7.1
row) and 0.97 on the M5 Max while its prefill reads 1.21 / 1.35; the Llama-1B Q5_K_M (dim 2048)
reads 0.99 and 1.05. The GEMV lab at the 4B shapes (dim 2560, qd 4096, hidden 9728, the vocab
plane) puts every k5 form - the production compact walk, the split-d walk, the two-row form and
the llama.cpp port - at 160-177 GB/s of the M4's 267, the compact form within 4% of the best on
every shape, so the k5 dot is at its ALU wall (`benchmarks/matmul/bench_metal_gemv_kernels.das`,
M4 Pro), and the kq_rows_k5 twin lost its race (0.86 against 0.99 ms). Unquirked: a new k5
spelling in the lab against llama.cpp's `mul_mv_q5_K` at these shapes (the unpack: the low
nibbles and the high-bit plane per 32-block), promoted through the kq_rows race; the sweep
continues past the file under this row. The gemma-4-12b Q5_K_M (dim 3840, hidden 15360) reads
0.96 on the M5 Max and 1.02 on the M4 Pro (sec.7.2): at that width the gap is the M5's alone.

## 11. The k4 expert GEMV reads 0.97 of llama.cpp on the M4 Pro at Qwen1.5-MoE's expert width

Qwen1.5-MoE-A2.7B-Chat Q4_K_M (60 experts, 4 routed, 1408-wide experts over dim 2048) decodes at
109.6 against 113.4 t/s on the M4 (the sec.7.1 staged row) while the M5 reads 1.03, and its
prefill reads 0.99; the 30B and 35B k4 routed files (ff 768 per expert, 8 of 128 routed) read
1.23-1.37 on decode there. The expert-indexed k4 GEMV (`MetalMoeGemvK4`,
`DASLLAMA_METAL_GEMV_TG` rows per threadgroup) at a 1408-wide expert is the shape the kq race lab
never carried. Unquirked: the MoE k4 GEMV in the lab at Qwen1.5-MoE's expert shape on the M4
against the dense k4 form and llama.cpp's `mul_mv_id`, the rows-per-threadgroup knob raced there.

## 12. The q8 GEMV form pick is one-dimensional and the crossover is not

`enc_q8_site_gemv` picks the row-per-simdgroup form on the reduction width alone
(`GEMV_SG_MAX_N`, 1536), while the measured crossover moves on two axes - the reduction width n
and the output width d. At n=896 the row form wins every projection shape on both boxes and loses
the M5 Max classifier (d=151936) by 6%, so that site takes the slower form there; the M4 Pro
wants the row form at n=2048 and d=4096 where the M5 wants the split (sec.9). Unquirked: a
two-axis pick over n and d, raced per box in `metal_tensor_race_decode` at both the projection
and the classifier widths. The bar is no loss on either box.

## 14. The MoE expert mul_mm f32-X (`t`) form has no model-less cell in any format

`moe_split_twin` in `tests/test_metal_gemm_kernels.das` stamps `th`, `th128` and `thr` only, so
`moe_mulmm_split_gate` never dispatches the `t` stamp of any split format. That stamp is the arm
`pf_enc_moe_mm` takes when the prefill minted no half panel, which no stocked routed model on
either box reaches - leaving `MetalMoeMulMm<Fmt>T` covered by nothing. Unquirked: a
`MoeSplitForm.t` arm in `moe_split_twin` over every split format, dispatched by
`moe_mulmm_split_gate` off the f32 X panel against the same per-expert oracle its half-X sibling
uses. The bar is the eight `*T` entries of `CENSUS_NEVER_DISPATCHED` in
`tests/_kernel_census.das` naming that arm as their coverage, the no-coverage note gone.

## 15. Metal review gates found the shape of

(a) A `REVIEW.das` check that reads every per-format dispatch ladder in
`dasllama/dasllama_metal_kernels.das` and `dasllama/dasllama_metal_prefill.das` (nine today -
`enc_kq_gemv`, `enc_kq_mvb`, `enc_kq_gemm_mm_b`, `enc_moe_gemv`, `pf_kq_dq_pso`,
`pf_moe_kq_row`, `pf_moe_th_pso`, `pf_enc_kq_dq`, `pf_kq_dense_stamps`) against the served-format predicates
(`kq_fmt_gpu_supported`, `moe_fmt_metal_served`, `moe_site_ok` in
`dasllama/dasllama_metal_shapes.das`; `pf_kq_split_fmt` and the rows `pf_moe_kq_row` returns in the prefill) and
reports an arm whose format no predicate serves - today the ladders' `panic` default arms are the
only catch, at serve time; the gate retires `REVIEW_GPU.md`'s two dispatch-ladder rules to
"weakening it is a defect". (b) A `tests/REVIEW.das` check over the hand-bound kernel-cell sites
(38 today) that pass a `*_tgmem` global to `metal_set_threadgroup_memory_length` with no
non-zero test: a stamp that gates its `@workgroup` state off makes the global read 0 and the
call throw, which the gate in `test_metal_gemv_kernels.das`'s `w13sw_gate` now guards by hand.
(d) A `REVIEW.das` check that two fields sharing one `@binding` in a class template are
`@template_gate`d on one axis with opposite polarity (`GATHERED ka` beside `"!GATHERED" ndim`):
a pair gated on two axes stamps a class with two fields, or none, on one buffer index, and
today only the AIR compare finds it. (e) A `REVIEW.das` check that `compile_pso` is called
only from the lens's `compile_stamp` / `race_pso_pair_stamp` expansions: the two raw callers
left are the race shells whose sources arrive as parameters, and a hand-spelled triple can pair
one kernel's source with another's entry and compile clean.

## 18. A kargs-bearing builder cannot be taken by address, so `enc_kq_mvb` stays a ladder

`enc_kq_mvb` (`dasllama/dasllama_metal_kernels.das`) walks thirteen formats by three arms each to
pick a builder triple; the per-format doff/soff choice it repeats is a table already
(`KQ_ROWS_RACE_FORMATS`). A `(fmt -> builder triple)` table needs `@@enc_kq_mvb8_<fmt>_c`, and the
lens forbids it: `mk_builder_param` sets `flags.ref` on the class field's own `TypeDecl` for a
kargs uniform instead of a clone, so materializing the builder's function type reports
`error[30107] can't pass a boxed type by a reference` at the class's kargs line. Every builder of
a class that binds a kargs uniform is un-addressable; the split pickers table only because their
classes pass scalars through `params=`. The fix is a cloned parameter type in the lens; the table
follows, and the sec.15(a) gate then reads one table.

## 20. The mv shells' per-format decode cannot cross a free-function boundary

The B2/B4 and B8 mv shells (`MetalKqMvShellT`, `MetalKqMvB8ShellT`) each carry a per-format
weight decode; for the five iquant formats the two copies are verbatim. One decode per format
needs either a common class ancestor that declares the format's planes - single inheritance
puts every format class under exactly one shell - or a free function taking the thread-local
`float4[8]` stage, and `msl_emit`'s `ufn_param` lowers every fixed-array parameter to
`threadgroup T*` (the fixed-array contract: only a `@workgroup` member). Two closes: the emitter
lowers a fixed-array parameter to `thread T*` when every argument at every call site is
thread-local (the cheaper path, and a lens diagnostic at the call site for the mixed case), or
the two shells merge into one template on a `B8` axis with the panel gated, so a format class
becomes the ancestor of both its stamps. ~200 lines behind either.

## 22. The batched recurrent step scans its rows one dispatch at a time

`recurrent_batch` (`dasllama/dasllama_metal_decode.das`) runs the deltanet projections as rows
GEMVs - one weight pass - and then the conv, the history update, the l2 norm, the scan and the
gate once PER ROW, five dispatches a row a recurrent layer, because each session's state lives in
its own `DnMirror` buffer and one dispatch binds one. At four rows on a 24-layer hybrid that is
~360 small dispatches a step beside the weight pass; the 0.8B reads it as dispatch latency, the
35B hybrids amortize it. The work: a shared state arena so every session's state slice sits in
one buffer, a per-row table like the KV route table (`brt`) naming each row's slice, and the
five kernels taking the row from that table - one dispatch a stage over every row. The CPU
batched stack still has no hybrid form (`eval_batch_` steps them per row when no device driver
is armed); the same rows shape applies there.

## 23. The E4B batched row reads 0.93 of llama-batched-bench where the E2B reads 0.95

The M5 board (`performance/records/m5.json`, the `tg128@4` cells of the Metal leg; the release 16
mint at engine sha 027907cc8 reads gemma-4-E4B Q8 268.5 against the reference's 290.2 tok/s - the
release 15 rows, the E4B at cc969d961 and the E2B at 60b736faa, read 259.6 against 290.1, while the E2B - the same
E-series batch arm, PLE rows form, shared-KV layers Q-only - reads 454.2 against 479.7 (0.95). The
flat rows hold on both files (E4B tg128 90.0 vs 81.2). Whatever the E4B pays per step it pays
only at four rows. The stage split (`harness/batch_rows_probe.das --bs 4 --knockouts --sameslab
--steps 32`, M5 Max, `-jit`, the archived m5 sidecar; direction-grade) puts the four-row GPU step
at 13.45 ms against the single row's 11.09: the GEMV stage 9.65 ms (the weight stream, at its
roof), elementwise 1.73, attention 1.04, other 0.5, and the batch driver costs 12.39 ms at ONE row
against the single-row driver's 11.09; `lcpp_bench --prof`'s stage line adds ~1 ms of host work per
step outside the GPU (encode 0.73, handoff 0.15, sched 0.11). The E2B shows the same shape (8.05
against 6.25; elementwise 1.11, attention 0.89), so the E4B's deficit is the E-series' shared
per-step cost meeting less flat headroom (its flat lead is 1.11, the E2B's 1.17). The host encode
is NOT on the critical path: the step's command buffers commit progressively (`DASLLAMA_METAL_BATCH_NCB`),
so the GPU runs under the encode already, and the pre-encoded step (`DASLLAMA_METAL_BATCH_PRE`,
`ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode`) moves the four-row step 13.26 -> 13.18 ms in the
same probe (`--bs 4`, no knockouts: setup 0.05 encode 0.68 wait 12.04 gpu 11.87 readback 0.07 ms a
step, 33 of 34 steps pre-encoded; debug-jit) and leaves the bench row at 259.0 (`lcpp_bench -jit
--for-debug-purposes`, debug-jit, against the board cell's 259.6). What the row pays is the
GPU's idle between steps, ~1.0 ms of a 14.3 ms bench step (`lcpp_bench --prof`, `JOBQUE_PROFILING=1`,
one rep, debug-jit): the CPU PLE pre-step 0.37 (row 13 - the model_proj GEMM for four rows on the host), the
sampler's argmax over four 262144-wide rows 0.19, the driver's setup + sched + handoff + readback +
wake 0.4. The pipelined submission (`DASLLAMA_METAL_BATCH_PIPE=1`, a bench-only rail: it serves the
PREVIOUS step's logits) hides all of it - 12.01 against 13.34 ms in the probe - which bounds the
lever: the next step committed BEFORE the current one lands, on the GPU's own argmax (the rows twin
of the single-row greedy chain, `ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain`: argmax rows -> per-row embed gather -> the PLE gather +
model_proj chain of row 13 on device -> the layer stack), verified against the caller's tokens at
the landing, a miss re-running the step; only rows whose sampler is a bare argmax may chain. The
elementwise chain's dispatch count (~40 us a layer at four rows) is the second, smaller lever. The
pass rule for a batched arm is 0.95 of `llama-batched-bench` (`ARCHITECTURE_MEASUREMENT.md`); the
E2B sits on the bar and the E4B under it, ~0.6 ms a step away.

## 24. The dense 24B batched row loses at four rows what its flat row wins

The same board: Mistral-Small-3.1-24B Q4_K_M flat tg128 38.3 against llama.cpp's 36.6 (1.05),
batched tg128@4 72.4 against 77.2 (0.94). A dense K-quant file at 24B is weight-bound at one row
and every step is one weight pass at four, so a batched deficit beside a flat lead is per-row
work that does not amortize. The stage split (`harness/batch_rows_probe.das --bs 4 --knockouts
--sameslab --steps 32`, M5 Max, `-jit`, the archived m5 sidecar; direction-grade): the four-row
GPU step is 44.65 ms against the single row's 26.08 (1.70x) and the GEMV stage alone is 41.98 ms -
1.6x the single step's - because a K-quant model at B <= 8 rides per-stream plane GEMVs, so the
weights stream once per row with only the cache sharing them. `llama-batched-bench` scales worse
(its four-row step is 1.9x its flat one), so the 0.94 is the flat lead being eaten. The lever is a
batched K-quant GEMM form for B <= 8 - the kq mul_mm twins serve B >= 9 today; at M-pad 32 the
q8 rail measured negative, but against a 1.6x weight stream the K-quant arithmetic is different.
Every other dense K-quant board file (12B 1.00, the two 27Bs 1.07 and 1.09) clears the bar on its
flat lead alone.

## 31. The hyper-connection model has no board row and no stocked parity cell

Qwen3.8-Flash-Next (qwen4exp) serves on the Metal prefill and single-row decode drivers, and the
counting fixture holds token for token through a probe; no cell in `tests/` pins it, because the
file is the large tier (94 GB, a 116 GB planar image) and a cell holding the planar model beside its
blob twin does not fit the 128 GB box. The work: a parity cell of the `harness/parity.das --ngl 99`
form on the blob-only load (one model, the spec's pinned ids as the oracle - `test_parity_pregate`'s
shape) under `DASLLAMA_PARITY_FULL=1`, and the sweep's rows (sec.7): pp512 and tg128 against
llama.cpp on the M5 Max at or above 0.9, the box crowns applied.

## 32. Flash-Next's verify row 0 reads 0.89 logits off the plain step at one prose position

`mtp-ff-3.8fn` prose-a: over 48 forced-feed steps the verify's row 0 and the plain GPU step agree to
7e-4 everywhere but one step, which reads 0.89 with the argmax unmoved (prose-b 7e-4 throughout,
counting token-exact at depth 1, 2 and 4). The fixture holds the plain-MoE bar (2.0) on the reading
that the rows and single GEMV forms round the router's logits apart and a near-tie flips an expert -
the same reading the q30 batch-rail fixture rests on - but nothing has shown the flipped expert. The
work: dump the router logits and the selected experts at that step in both forms (`harness/mtp_ruler.das`
is the rig's shape), name the layer and the margin; a difference that is not a routing flip is a
rows-form defect and the bar goes back to 0.5.

## 26. The 9B's speculative round returns half the 4B's gain at the same accept rate

`lcpp_bench --mtp-ab` (single stream, Metal, tg-real128 `-p 0 -n 128`, greedy, depth 1, M5 Max,
`-jit --for-debug-purposes`, debug-jit, `DASLLAMA_ALLOW_UNTUNED=1` with the box sidecar older than
the binary - the CPU kernels ran the `arm-i8mm` class profile's winners, which moves prefill and
not this decode row - direction-grade, both arms in one process): Qwen3.5-0.8B-MTP Q8 364.5 ->
438.6 tok/s (1.20x, 87.9% accepted; 3 reps, sd 0.1 / 0.7), 4B 103.7 -> 125.8 (1.21x, 85.5%; 3 reps,
sd 1.2 / 2.8), 9B 57.3 -> 63.2 (1.10x, 84.5%; 5 reps, sd 0.6 / 1.6 - a 3-rep read at sd 4.0 / 2.5
was void). An accept rate of 85% at depth 1 buys 1.85 tokens a round at most, and the 0.8B and 4B
take two thirds of that; the 9B takes a third with the same rate, so its round carries a cost
that scales with the model and not with the drafts - the verify's two rows against a 9.7 GB
weight pass at its bandwidth roof should be nearly free. The work: the round's stage split on
the 9B (`harness/mtp_ruler.das`, the verify against the plain step) to name the term.

## 29. The Metal tower's K-panel pool release has no cell

The Metal tower's block encodes (`dasllama/dasllama_metal_tower.das`) acquire the K panel from
`g_tw_pool` at `bytes_rowk` - `nk64` key rows, past the `mp` rows of the other planes - and
release it at the same size. `MetalBufferPool` re-files a released buffer into the bucket of the
size it is given, so a release at any other size leaves the K panel's bucket empty and the next
encode allocates a fresh buffer: a pool that grows on every encode while every parity cell stays
green. No cell reads the pool's state. The work, on the M5: an accessor that reports a pool's
bucket counts (beside `MetalBufferPool`'s pool functions, reachable from
`dasllama/dasllama_metal_common.das`), and a cell on the image suite's `mtower` arm
(`tests/test_model_image.das`) that encodes one tower chain twice and asserts the bucket counts read the same after the second encode as after the
first.

## 34. The single-row NextN verify under a window or sinks still asks the chunked pair

The fused single-pass attention (`MetalSqAttnD*`, `ARCHITECTURE_GPU_BATCH.md#metal-batch-row-shapes`) costs about a quarter of the chunked pair a cached key, and one row shape still asks
the pair: the single-row driver's NextN verify rows on a model with a sliding window or attention
sinks (the batch driver's verify, which the assistant drafter rides, takes the fused form there) -
a shape no served NextN carrier has. The work: the NextN verify asks the fused form's window and
sinks as the batch step does. The chunked pair itself stays: it is the `DASLLAMA_METAL_ATTN_D=0`
control the fused form's cells red against, and a control is kept, not retired.

## 35. No pass has deleted a Metal kernel the serving paths stopped reaching

The kernel census (`tests/_kernel_coverage_cells.das`'s zoo, `tests/_kernel_census.das`'s verdict)
counts every compiled stamp's dispatches over the zoo and warns on a zero; it deletes nothing, because a zero says only that no stocked carrier reached the stamp.
Stamps a later form replaced stay compiled, tested and maintained. The work: for each stamp the
census reads at zero on a full large-tier run, the reachability audit of its dispatch predicate -
the gate, the knob and the model shapes that select it - and either a carrier that reaches it or
its deletion with its kernel cell, its `[metal_dispatch]` builder and its census entry.

## 36. The mirror-fed prefill window serves only an f16 KV session on a box crowned `attn_dev`

`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-mirror`: every other window keeps the f32 K/V
panels; the panel forms feed the mirror at every codec (f16 halves, the q8_0, tq4 and nvfp4
store stamps, an f32 copy). A block-codec window takes its cached rows off the mirror on the device; an f16 or f32
panel-fed window, a ringed layer and a window with no mirror gather them on the host each continuation (about 3.7 us
a cached row on Llama-3.2-3B, M5 Max - `PERF_LEDGER.md`, "a prefill window's K/V rows live in the KV mirror";
`metal_prefill_host_gathered_rows` counts them). Five shapes stay there:

- **A box without the `attn_dev` crown.** The crown races the device pair against the staged trio
  at one shape, the pair paying its whole-panel twin pass; the mirror-fed form has no such pass, so
  the race does not price it. The work: a race arm for the mirror-fed form (a continuation of a
  few dozen rows over a deep context), and the form's gate reading its own verdict.
- **A block-codec KV session.** The mirror holds codec blocks, the device pair reads halves, so the window decodes
  every key a row reads - cached and its own - off the mirror into f32 panels each window (`pf_enc_kv_load`). The
  work: the pair's K and V operands dequantized from the mirror's blocks, no panel.
- **A ringed layer's cached rows** under a panel form are the host's gather: a ring's slot is not its position. The
  work: the device load over the ring's runs (`mirror_ring_pieces`).
- **An f32 KV session's cached rows** are the host's gather. The work: a row copy off the mirror, its element count a
  uniform a layer class.
- **A mirror that grows past its row capacity** re-uploads every row (`mirror_prepare_rows`
  releases the slice and takes a larger one). The work: the old slice's rows copied device-side
  into the new one.

## 38. Two ASR models transcribing at once slow each other

Two ASR models asked for the same clip at the same instant each take several times their idle
wall, under every `team_dispatch` mode, while one model beside a decoding chat turn takes its
idle wall. The rows are `harness/served_bench.das --scene --scene-asr <id> --scene-asr <id>`
(each lane's median alone beside its median in the scene). The work: a kernel profile of the
scene that says where the two transcriptions meet, and the dispatch the speech workers take set
from it.

## 39. Audio stages a Metal chain leaves on the CPU

A Metal chain serves every stage of its family on the device (`REVIEW_TOWER.md`); these do not.
Each is a stage and the models it holds for, read off the drivers' own gates:

- **The whisper mel** runs on the CPU on every whisper size.
- **The parakeet mel** runs on the CPU; its TDT predictor, joint and pick ride the Metal decode seat
  (`metal_rnnt_greedy`).
- **The canary front's preemphasis and windowing** run on the CPU ahead of the device front. A clip
  whose first conv output passes 1 GB (about five minutes, `PK_FRONT_MAX_BYTES`) refuses its encode by name.
- **The Qwen3-ASR mel's windowing and clamp** run on the CPU around the device spectrum; its projector
  rides the device (`metal_q3a_proj`).
- **The whisper-class chat towers' mel** (`log_mel_chunks`; Qwen2-Audio, Qwen2.5-Omni, Ultravox,
  Voxtral) takes its spectrum from the device mel seat; the reflect pad, the windowing, the global
  clamp and the chunk split run on the CPU around it. A mel count off the seat's 64 lattice keeps
  the CPU spectrum.
- **The whisper-class projector tail** has no device form off the tiles' lattice (`tw_tail_shape_ok`): a Metal
  image's encode there refuses by name (`tw_cpu_refuse`).
- **Qwen3-Omni** has had no stage-by-stage check.

The work: each stage on the device, and a counter per stage a gate can read, so a served model's
row names the stages it ran and where.

## 40. The served-media arc's sibling sets stand unfolded

Each pair below differs on the one axis named, and the fold is behavior-neutral unless it says otherwise.

- **Tail scratch.** `tw_tail_make` / `_land`, `g4a_tail_make` / `_land`, `g4v_ends_make` / `_land`, `g3v_tail_make` /
  `_land` and `metal_canary_front`'s `g_tw_cn_bufs` each carry their own `bytes_*` fields and release list for
  pool buffers that `MetalBufSet` / `buf_set_take` / `buf_set_release` hold (`dasllama/dasllama_metal_common.das`). The
  fold: a `scratch : MetalBufSet` a tail struct, one `buf_set_release` in its land. Proof: the audio and vision areas.
- **The prefix probe.** `prefix_match_len_` repeats `prefix_attach_`'s whole-page walk and partial-page pick with
  no side effect (`dasllama/dasllama_prefix.das`). The fold: one read-only walk that attach applies its effects
  over, so the probe equals the attach by construction. Proof: `test_kv_prefix.das`, `test_scheduler.das`.
- **The pool kernels.** `MetalTwPool2` (a row pair) and `MetalTwPool2d` (a k x k block) differ on the window
  (`dasllama/dasllama_metal_prefill.das`); one kernel takes a window of its own width and height.
  Proof: the parakeet and canary `mtower` arms of `test_model_image.das`.
- **The spectrum's tile.** `metal_canary_front` runs its DFT GEMM on the half-staged f32 tile and `metal_q3a_mel`
  on the exact f32 tile, where a quiet bin sits 80 dB under the loud ones. Folding the two picks one tile: the
  exact one, with canary's rel-l2 read again.
- **The inline media turn.** `render_prompt_media` (with `text_before`) and `render_user_spans` render the same
  turn as a head and tail pair and as one position stream (`dasllama/dasllama_chat.das`); the first becomes the
  second with one mark, split at the id run. The single-chat media turn then takes the text renderer's arms
  (displaced tool results, the open-turn close): the render cells of `tests/_vision_chat_cells.das`, run from each
  vision family's decoder block (`test_gemma3v.das`, `test_gemma4v.das`, `test_qwen25v.das`, ...), are the check.
- **The per-layer input's gate.** `ple_pre_prefill_pad_gated` and `ple_pre_prefill_gated` differ on the id source
  (`dasllama/dasllama_common.das`); one gate reads an empty token range as the padding token and keeps the CPU's
  one-gather pad arm.
- **Smaller pairs.** `conv2_mm` beside `wt_mm` (where the q8 region's offset lives); `kv_blob_grow` beside
  `reserve_resize` (no fill against zero fill); the three audio probes' file open beside `gguf_file_arch`'s;
  `uncovered_media` and `media_spans`' scan for a ref's id run, and `collect_media_refs` beside `message_parts`
  (`utils/dasllama-server/openai_server.das`); the device tail's landing in `dasllama_gemma3v.das` and
  `dasllama_gemma4v.das`; the bench's `unseen_clip` temp path beside `create_temp_file`; the test helpers
  `with_tower_audio_server` / `with_audio_server`, `tail_gpu_cell` / `test_gemma3v_tail_gpu`'s body, and the
  two heap-flat legs.

## 41. The projector tails run on the f32 tiles beside a resident halfword copy

The whisper-class, gemma-3 and gemma-4 vision tails (`tw_tail_body`, `g3v_tail_body`, `g4v_tail_body`) take their
projection GEMMs through `enc_f32_mm` in the command buffer where the halfword copy of the same weight blob
serves the block GEMMs. Neither form has been raced on a tail. The work: one in-process race a tail on the half
tile against the f32 tile (an encode's wall, the rows' distance from the CPU tail), and the tail on whichever
holds its bar and reads faster.

## 47. A gathered expert form that reads a plane once for an expert's few rows

The gathered route (`ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-gemv-route`) reads an expert's weights once per
routed token, and the bucketed tile reads them once per 32-row tile but walks K serially one threadgroup per tile;
between 8 and 128 tokens on a 256-expert model every expert holds a few rows and both forms waste the plane read -
the route by re-reading it per token, the tile by idling the GPU. Neither llama.cpp nor MLX ships the form in between:
the dense multi-column GEMV both carry (`mul_mv_ext` reading a dequantized chunk once for up to five columns, MLX's
`qmv_wide`) applied per expert over the bucket's rows, with the row count a template constant over the existing
per-format `MetalGemvSiteT` bodies. The work: that stamp on the gathered site for every served format, raced against
the route and the tiles at 8, 32, 64 and 128 tokens on the M1 Max and the M5 Max, and the two knees it moves
(`metal_moe_gemv_max`, `set_metal_moe_tall_avg`) re-raced into the sidecars.

## 49. The gathered route's knee is one token count where the crossing is per model

`pf_moe_gemv_knee` reads one token count, and the window where the gathered route and the bucketed tiles cross runs
from under 32 tokens (the 48-layer Qwen3-30B, gpt-oss) to 128 (the Qwen3.6 hybrid on the M1 Max), by the layers, the
slots and the expert bytes a token reads against the experts a window populates (`PERF_LEDGER.md`, the 2026-10-09
tables). The default sits at the window every carrier wins, 16, and leaves the hybrids half their route band. The work:
the crossing as a cost model with two box constants the mint races - the route's cost a slot-layer and the tiles'
cost a populated expert-tile - solved per model at load, the sidecar's knob standing above it; or the form of 47,
which serves the whole band and retires the knee.

## 50. The K-quant two-to-eight-row forms are bound by the x vector, not the weights

Every K-quant small-batch form - the ext twin, the k4 register tile, the four- and eight-column forms - costs 0.65 to
0.8 of a single-row pass per column on the M1 Max: two columns 1.6 to 1.7 passes, four 2.9, eight 5.1 to 5.5
(`benchmarks/matmul/bench_metal_kq_race.das`, tiers `mvb`, `mvb4`, `mvb8`, the `passes` arm the incumbent). The
weight stream is not what they wait on: a two-column probe that reads column 0's x twice runs at 1.07 passes, and the
single-row GEMV's lane map over two columns (`MetalKqMvWK4T`) lands where the production forms land. On the M1 class
the bound is the x traffic through L1 - every weight decoded is dotted against a float4 of x fetched per column, 2 bytes
of x a weight against 0.56 of weight - and on the M5 Max, where the single-row GEMV streams at 890 GB/s and the wide
form already beats the production forms (0.76 of their time at four and eight columns), the bound is the nibble
decode's ALU. Register-resident x walked over four or eight weight rows (the mlx `qmv_wide` shape) loses on both boxes:
sixty-four floats of x spill. Reading x as halves (`MetalKqMvW*K4H`, the f16 twin the prefill tiles already stage)
halves the x bytes and lands the wide forms at 1.26, 1.8 and 2.8 passes for two, four and eight columns on the M1 and
0.61 of the production time at eight columns on the M5 (`PERF_LEDGER.md`, the 2026-10-09 race tables). Every format's
half-x route serves under its own `kq_rows_half_<fmt>` crown off the rows norm's and the activation's dual-store twins -
k4 through the wide forms, the rest through the half stamps of their small-batch forms, one x mixin for all
(`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown`). The work left: a twin for wo's x - the attention output has no
dual-store stamp, so wo keeps the f32 forms - and for the MTP head's projection rows; the prefill's wo and QKV peel
sites under `CVT_MIN_ROWS`, whose twin only a dual-store writes; and a cheaper nibble decode for the ALU-bound boxes.

## 46. The Metal vision chains decline a tower off their stamps' lattice whole

The chain guards decide the whole encode (`metal_gemma3v_blocks`, `metal_gemma4v_blocks`, `metal_qwen3v_blocks`,
`metal_qwen25v_blocks`): a width or FFN off the 64 lattice, a head off the stamp (64 for gemma4v, 80 for qwen25v,
past 128 elsewhere), a patch dimension off the 32 or 64 lattice, a token count off the 4 lattice (qwen3v, qwen25v)
or a window past 64 rows (qwen25v) is a `shape` decline, and a Metal image's encode then refuses by name (`tower_cpu_refuse`).
No stocked tower trips a guard; a family added at another geometry would fail its encode on the Metal home. The work:
the ragged stamps - a row tail on the tile GEMMs and the attention restride, a head-width parameter on the window
attention - so the guards narrow to what the kernels cannot read.

## 52. The decode step's time sits outside the expert GEMVs

On the M1 Max a Qwen3.6-35B-A3B decode step is 10.6 ms of GPU time, and the routed expert GEMVs are 1.9 ms of it
for 0.8 GB of expert bytes - the memory wall; the other 8.7 ms move 0.7 GB through the dense attention-side
projections, the recurrent layers, the 248k-row classifier and some 600 dispatches with their gaps
(`PERF_LEDGER.md`, the 2026-10-09 stage-split entry). A row-a-simdgroup IQ4_XS form with four or eight superblocks
in flight and a four-rows-share-x form each tie or lose to the two-row template, so the 4-bit expert kernel is not
latency-bound and is not the lever. The work: the dense-side classes by skip-control - the kq GEMV sites, the
classifier, the deltanet recurrence - and the dispatch count a token, each against its bytes.

## 53. A segment costs the window a layer's worth of dispatches, so a decoding stream's row cannot ride it

`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-segments`: a segment adds its own attention, recurrent and K/V
dispatches to every layer - about ten a layer, a decode step's worth of dispatch floor over a MoE's layers - which is
what a second segment of a few rows costs over a window of one. A decoding stream's next token riding a window as a
one-row segment therefore saves its decode step and pays it back, and the token comes off the window's kernels, which
round apart from the decode step's at a near-tie; the scheduler keeps the step. The
work: one dispatch a layer over every segment - a segment table the attention tiles and the scan read their row range,
key extent and slices from, the batched decode's route-table shape lifted to tiles - so a segment costs its rows alone;
then the rider is a one-row segment of a window that is no stall.

## 54. The block-codec decode attention costs 1.5x the f16 stamp's time a key

`MetalSqAttnDQuantT`'s per-key loop is instruction-bound beside the f16 twin (`harness/attn_d_codec_race.das`, the 30B
shape; the figures in `PERF_LEDGER.md`'s 2026-10-19 long-prompt entry), and neither a 16-bit word view of the quants nor a
lane-eight mapping with shuffle reductions beat it - both read slower, the hardware reduction being the cheap part. Done =
a block-codec stamp within 1.15x of f16 a key on the race at 2048 and 8192, or the lever named that keeps it where it is.
The nvfp4 stamp sits furthest from f16: an element costs a nibble's table read and its sub-block's E4M3 scale where tq4's
costs a subtraction and a stored half, and the race's nvfp4 arm reads about 1.5x tq4's time a key.

## 57. A CPU cell on the M5 Max reads the scheduler's core-tier placement, not only the kernels

The M5 Max's two tiers ("Super" 6, "Performance" 12) are both compute tiers to macOS QoS, and macOS has no core pin, so
the hard affinity mode (`USER_INTERACTIVE`) cannot keep the lanes on the Super tier; a static team split waits for its
slowest lane. A lighter decode chunk (c4a2939e26's GEMV tail, faster per kernel) lets macOS park some of the six Whisper
tiny lanes on the Performance tier, and every parallel phase after the first decode runs slower there, so a code change
can move an M5 CPU row with no kernel change: the board's Whisper tiny CPU gb1 + hp0 reads 1688.0 ms on release 17
against 1631.4 on release 16 (`PERF_LEDGER.md`, the 2026-10-22 release-17 boards entry). Done = team splits that absorb
mixed-speed lanes (more chunks than lanes, claimed dynamically, or the slow lanes weighted down), a cell holding a
split's wall against its fastest lane's chunk time with one lane slowed artificially (the static split the control),
and Whisper tiny CPU on the M5 back at its release-16 board figure with the GEMV tail kept.

## 59. The 27B's short window reads its weights at 320 GB/s, where a decode step reads them at 432

On the M5 Max (`PERF_LEDGER.md`'s split-K entry carries the readings and their commands), Qwen3.6-27B Q4_K_M's 9-row
prompt window takes 65.5 ms, and its K-quant GEMMs take 53.5 ms of that: a
knockout of those GEMMs leaves 11.9 ms. The window reads the 17.1 GB of weights once at about 320 GB/s, where a decode
step reads them at 432 GB/s (39.6 ms), so the 16-row split stamps (`#prefill-split-k` in
`ARCHITECTURE_GPU_PREFILL_GEMM.md`) do not read the weights twice. The tile's own pipeline holds the gap: a barrier and
a tensor op for every 64-wide K chunk. These measured flat: a vectorized k4/k5 decode; a single-buffer stamp at twice the
occupancy (1-3%, inside the run's spread); 4-way against 8-way splits. The reduce costs at most 5%. Separately, the
dev-W floor race (`#devw-panel-knees`) scores the 27B gate site at 64 rows a win, and the served window loses about 4%
there. Done = a wider K chunk per barrier (or another pipeline shape) raced against the 16-row split stamp, the 27B
9-31-row windows at decode-step bandwidth, and the floor race's gate site matching the served window, or the
measurement that bounds each.

## 60. The n-gram model's single-row step is held, never chained

Flash-Next's step is encoded ahead and committed on the poked token (`ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain`):
its heads come from the host's hash gather over the 26 GB table, and the chain's picked token is on the device. The chain
buys the commit turnaround and the host tail's overlap, about 2% of a 14 ms step, plus the sampled chain's draw. A device
gather needs the hash in the kernel - a 64-bit multiply, XOR and modulo per head, and a 64-bit row address into the table
plane - and the MSL rail (`daslib/shader_emit_common`) carries no 64-bit integer; the table rows (IQ4_NL, Q8_0, F16, BF16,
F32) decode as the per-32 token gather does. Done = the rail's `ulong` (or a 32-bit decomposition of the hash and a
16-byte-element view of the plane), one gather class with its kernel cell bit for bit against `ngram_gather`, `r.png`
dropped from the chain gate, and `mtp-count-3.8fn`'s chained-round control re-ruled.

## 61. Flash-Next's decode step is body-bound: the kernels, not the chain

On the M5 Max the UD-IQ4_XS step runs 13.7 ms of GPU with the kernels summed alone at 16.4 ms, so folding the
hyper-connection seams away (1408 -> 1022 dispatches a step) moved nothing, where the 35B's chain gained 3% a link.
Per step (`prefill_window_probe --dec-kprof`): the dn qkv 1.96 ms and z 1.19 at 475 GB/s, the out projection 1.61 at
340, the routed iq3s_f4 gate and up 1.95 at 250 GB/s (the grid dequant's ALU), the iq4nl32 down 0.96 at 340, the
classifier 0.89 at peak, the mixers 3.2 (the fused down 19 us a dispatch for 3.3 MB, the up 11, the tail 3.4; a
32-simdgroup split of the down's K measured slower, so the cost is not the walk), the router 0.63 and select 0.37
(11 us for 512 logits), the dn step 0.5. The step reads 5.7 GB a token (418 GB/s over the 13.7 ms wall); Kapitsa's
4-bit pack reads 4.1 GB (its dense sites are 4- and 6-bit where the UD files keep Q8_0 and an F32 router) in 11.6 ms
(356 GB/s), so the 2 ms gap is the file's bytes, not the kernels. The knockout ladder (`DASLLAMA_METAL_DECODE_SKIP`,
the served probe) attributes the wall: every GEMV skipped leaves 2.0 ms of the 13.85, the routed experts alone hold
2.3, so the dense q8 GEMVs hold ~9.5 ms over 4.5 GB a token - 475 GB/s, within 15% of the peak; the per-kernel profile
(each node alone, caches cold between nodes) overstates latency-bound tails and is not the wall's instrument. The routed
pair over the file's expert formats (the iq3s grid gate and up, the iq4nl down with the shared down and the
hyper-connection scatter) left the UD file where it was: 5.7 GB a token at 412 GB/s end to end is its floor. The same
model minted with 4-bit dense sites (IQ4_XS-pure, 4.1 GB a token) serves at 82 sampled / 84 greedy against Kapitsa's
85.9 / 86.4 (`harness/fat_mode_ab_probe.das` holds its two walks equal and its fused chain within 1.2e-3 of the plain
one). Done = the pure file's own per-kernel ledger and knockout ladder, and whatever they put above the bytes.

## 62. The MoE verify pays a step's experts per row, where the rows' experts overlap

On the M5 Max the NextN round on the 35B pure costs, in plain steps, 2.1 at depth 1 and about one more per depth (3.3,
3.9, 4.8, 7.2 at depths 2, 3, 4, 7; `lcpp_bench --mtp-ab --mtp-depth k`, the round's cost read as (1 + accepted a
round) over its rate), so every depth loses to the plain step (0.83x at depth 1, 75% accepted) where the dense 27B's
2-row verify costs 1.15 steps and its round wins 1.35x. The routed experts are 70% of the 35B step's bytes, each verify
row routes its own eight, and the rows path (`routed_experts_fused`, the per-row GEMV forms before it) streams every
(row, slot) plane apart - adjacent positions pick many of the same experts, and the union is what the bytes should
be. The form is row 47's: the per-format GEMV body over a bucket's rows with the plane read once, here over the k+1
rows' selections (a bucket table off `bmoe_sel`, the down's partial rows into the combine's panel so the combine's order
stands); the prefill's short-window route is the same per-(row, slot) read and no help. The overlap is measured
(`PERF_LEDGER.md`, the 35B eight-row entry): eight consecutive rows route 34.3 distinct experts of 64 slots, and the
traced step already serves the repeats from the cache - the routed block reads 4.2 one-row passes at eight rows, not 8 -
so the union was worth at most ~1 ms of the eight-row step, which stands at 11.5 ms (2.04 one-row steps; 2.42 before
the IQ4_XS rows8 arm took the dense sites, row 69) and the DFlash2 greedy round at 260 tok/s against 203 plain. The
union verify is built and refuted (`PERF_LEDGER.md`, the 35B entry; `DASLLAMA_METAL_MOE_UNION`, shipped at 0,
`ARCHITECTURE_GPU_MTP_DECODE.md#moe-union`): the exact per-entry form reads 14.4 ms at eight rows and the masked rows8
form 13.8 against the pair's 11.5, because the pair's repeated picks already hit in the cache (its routed block streams
the union's bytes at ~434 GB/s) and the union's per-expert planes (512 rows of K 2048, 2048 of K 512) are latency-bound
shapes. The pair's own dispatch shape was then raced (`PERF_LEDGER.md`, the same entry: four rows a simdgroup, the
dedupe shapes, the grid order, the slot loop's forms) and reads 536 GB/s on the distinct bytes against the box's 565-581,
the repeated picks ~7% over them, and nothing beat it in the step. The routed block of a multi-row verify is at the
floor its bytes set on this engine; the row closes as measured, and the eight-row verify's remaining levers are the
dense side's (row 69) and the round's host seam (row 70).

## 64. The block drafter's round on an M4-class box: the depth and the four-row verify

The eight-row verify's figures are the M5's: the matrix-unit form (`rows8`) serves five to eight rows at 1.12-1.3 one-row
passes. A box with no Metal 4 tensor ops (the M4 family; on the M5 the manifest with every tensor crown removed stands in
for it - the M4 record `records/m4.tune.2b2e79baf8ab.json` predates the half-x rows forms and would send the K4 sites to
per-row GEMVs) has no eight-row stamps either, so its eight-row sites fall to the half-x rows forms (ALU-bound, 3-3.5 passes
at eight columns) and the fixed-B4 q8 ladder. The other engine keeps its eight-row block at depth 7 on that family and
serves the sites on 8 x 8 x 8 `simdgroup_matrix` products - the weights the A operand as exact integer codes, the eight tokens
B from a device table in the fragments' lane order with the groups' sums, read into registers - at about 79 ms a 27B cycle
on an M4 Pro (65-69 tok/s against ~15 plain). The form to build is that one for the K4, q8 and K6 sites (the rows8
kernels' derivation on the legacy matrix ops: a register tile on them read 1.38 one-row passes on the M5), with the
producers' table already written for the matrix-unit form. Done = that form raced in the harness and landed, the eight-row
step under the tensor-free manifest read against the one-row step the way the M5's is. The depth series is ledgered
(`PERF_LEDGER.md`, the engineering entry): on the M5 depth 7 wins at every count (the verify costs the same from four to
eight rows); on the tensor-free forms depth 3 on a four-row verify beats depth 7 by 14% and five or six rows are the
worst case, so until the simdgroup-matrix form lands an M4-class box runs the round at depth 3 - the per-box depth
belongs in the box profile beside the crowns, not in a knob a user sets.

## 63. The block drafter's round: the verify's remaining forms, the pass, the acceptance

On the 27B the DFlash2 round is 53-54 ms on the GPU and 60 ms wall (74 tok/s on the other engine's prompt, 512
generated tokens, the plain step 34.6 ms): the pass 5.6 and the verify 46.7 back to back on the queue, the selector on
the device; the other engine's cycle on the same prompt is 36 ms GPU with a 3.4 ms pass (130 tok/s). Under rejection
sampling with the drafts drawn at the stream's temperature the same round reads 80 tok/s at 4.97 tokens a round
(`PERF_LEDGER.md`): the honest sampled round is the faster one, and its selector runs on the host above the drafter's
temperature 0 - the soft pick on the device (a draw from the softmax over the 16 candidates' scores a position) is the
lever there. The acceptance is the same on both (48% pooled over five prompts, `PERF_LEDGER.md`): its 54% on
that prompt is its MLX pack's text, its selector is ours pick for pick, and its tokens a cycle past ours are the tree
verify (5.16 against the chain's 4.78) and a reduced draft head - the levers on the round's count, after its time. The verify is the five-to-eight-row step on the rows8 matrix-unit form
(`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`): its K4 and q8 sites hold at 1.12-1.2 one-row passes (37.6 of
the 46.7) - the load pattern and the fill and epilogue ALU, not the matrix unit, by the race's split arms (a uint8
operand, depth 32 or 128, block-diagonal products, subnormal halves and a pipelined fill all tie within 2%) - the K6
sites run a scale block deep at 1.13, the split-K reduces stand at every site but the FFN gate and up (a consumer sums
the planes only where its grid matches the reduce's), ~1200 dispatch gaps cost 2.4 ms, and the turnaround lands 8 MB of
logits for the host's accept and runs the commit from the host (2.7 ms). The pass reads the drafter's K-quant planes on
the rows8 form (its floor the classifier over seven rows, ~1 GB of K6, 2.4 ms) where the other engine's 3.4 ms reads
4-bit projections and a head of 98k ids - a reduced head is the lever left there; device-side acceptance (the verify's
argmax against the drafted ids on the device, the accepted count and the needed logits alone landed, the commit's row
count read from a device word) is the turnaround's. The pass's
arithmetic is the reference implementation's step for step (the conv projection off the normed input and its two sides
around each sublayer, q/k norm then rope, the non-causal attention over the ring and the block, the final norm feeding
the head and the selector's gate alike, the greedy walk per position over unary + successor . (predecessor * gate)), so
the acceptance is the drafter's ranking (the right token in the top-16 but not at the top in 65 of 90 first misses), a
lever of the drafter's weights or of a tree verify, not of the selector. Done = the round's verify at the batch step's
cost (through the batch rail's same-slab step, as the assistant round rides it, or the decode driver's verify brought to
it), the pass under 5 ms; the 35B round stands at 260 greedy / 222 lossless against 203 plain and the Flash-Next round at
135 / 114 against 82 (`PERF_LEDGER.md`), the Flash-Next eight-row verify row 70's; the tree verify is row 65's own
exercise.

## 65. The tree verify: the block's rows as a lattice of candidates

The chain verifies one path of seven drafts; where the selector's walk is uncertain at a position (near-tie scores among
its top candidates) a second candidate in the same verify recovers part of what the chain loses there, since the
per-position acceptance falls .85 .73 .68 .56 .48 .42 .34 along the block. The other engine's tree fills the same batched
step with branching paths - an 8-row tree reads 4.9-5.3 tokens a cycle against the chain's 4.78 on an M4 Pro, a 16-row
tree 6.1-6.8 at 44.5 ms against 4.78 at 36 on an M5 Max, about a tenth more tokens a millisecond - so its value rises with
a verify whose cost per row falls with rows. Ours needs the verify to take a tree: per-row ancestor masks over the slab in
place of consecutive positions, the K/V rows laid out per path, the accept walking the tree for the longest agreed path,
and the lattice built from the selector's scores by the expected accepted length. A separate exercise after the rounds'
time (row 63) and the honest accept modes. Done = the tree against the chain on the pooled prompts, tokens a round and
tokens a second, at 8 and at 16 rows.

## 66. The grammar as a drafter: forced tokens free, choice points the tree's nodes

A stream under a token constraint (`TokenConstraint`: the tool-call EBNF, the JSON schema) knows at every position which
tokens the grammar admits. The block drafter's walk scores sixteen named candidates a position, so admitting only the
constraint's survivors costs nothing and spends no verify row on a token the sampler would refuse; a position with one
admitted token needs no model at all - the drafter writes it and the constrained trunk picks it by construction, so
structured regions fill the block with guaranteed tokens and the round pays the batched step alone (a long forced run
is a prefill chunk, not rounds); a position with a few admitted tokens is a tree node (row 65) whose width the grammar
fixes, the drafter ranking inside it. The research part is a grammar for the code the stream writes - token-granular
lexing (terminals split across tokens, lexer modes, indentation) - and a constraint state the walk can fork and unwind
per candidate per position (about a hundred probes a round; the constraint today admits and commits, nothing forks).
The prerequisite stands before any of it: a constrained stream speculates not at all today - the scheduler keeps it
out of the rounds, `TokenConstraint` has no mark and rewind, and the row judge applies the constraint at row 0 alone -
so a speculative round under a grammar is the engine change that admits and commits the drafts, judges every verify
row under the constraint and rewinds the constraint on a rejection (a sampled rejection draft under a constraint would
otherwise draw at random and record a point mass). The measurement is in hand: twenty tool calls on the 27B with no
grammar (`PERF_LEDGER.md`, the NextN entry's tool-call table) read 98-100% acceptance for the NextN head and 81-84% for
the block drafter at 6.7-6.9 tokens a round, so the forced run's gain on this workload is the rounds the grammar's
guaranteed tokens remove from the block drafter's five, not acceptance.
Done = the constrained round admitted (the rewind, every row judged), the masked walk and the forced-run accept
measured on constrained streams (tool calls, JSON) against the unconstrained round, then the code grammar's
feasibility read on one language.

## 67. The drafter itself: a reduced head by frequency, and a drafter tuned on real data

The pass spends 2.4 of its 5.6 ms scoring 248,320 ids a mask row through the trunk's head when the walk keeps sixteen;
the other engine's draft head is a 98,304-id subset in frequency order and drafts, by its note, as the full head does -
a subset touches acceptance alone (a rare token it lacks cannot be drafted; the verify's full head still decides every
row), so the pass falls toward 4 ms at a measured, pooled acceptance cost. The same corpus that orders the ids is the one
that tunes the drafter: a drafter imitates its target on some distribution, and the shipped weights were trained on
the vendor's mix, so self-distillation on in-domain prompts (the trunk writes the labels: its greedy or sampled
continuation; the pass's five-layer captures are the inputs) moves the per-position acceptance curve that limits the
round (.85 .73 .68 .56 .48 .42 .34 today), with the frequency table a by-product of the same walk. Both wait for deployment
data; the instruments exist (the capture dump through the pass, `dflash_probe` on pooled prompts). Done = the head
subset built from a corpus and its acceptance cost measured pooled; the tuning rail (captures and targets dumped, a
training script outside the engine, the tuned drafter loaded through the same loader) run once on a held-out set and
its per-position curve read against the shipped drafter's.

## 68. The one-row step on the affine per-32 members: the fusions the other engine's GEMVs carry

On the M5 Max the Qwen3.8-27B mlx-community 4-bit snapshot steps in 27.7 ms on the mlx4b member with the per-32 wide
form against the other engine's 28.7 on the same weights (`PERF_LEDGER.md`, the same-weights entry: 30.6 before the
form; our UD-IQ4_XS 28.2, Q4_K_M 34.4), its 512-token prefill reads 744 tok/s against 682, and its DFlash2 round 40.5 ms
greedy (121 tok/s on the affine rows8 arm with the K split inside the threadgroup,
`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-affine`; the default round with drawn drafts 42.8 ms, 105 tok/s) against the
other engine's 36.6 (130 greedy): the eight-row step at 1.15 one-row steps where theirs reads 1.13, the rest the pass
~5 ms against its 3.4 and the pass's own seam (the same-weights entry's ranked table). Before the wide form the
FFN GEMVs, 61% of the step, tied; the rest of the gap is the kernels the other engine folds into its GEMVs (the RMS norm into the projection
that consumes the row, the residual add into the epilogue of the projection that produces it, the swiglu into the
gate/up epilogue, the matrices over one input as segments of one dispatch: 1.1 ms of 129 norm and residual dispatches,
the four-kernel deltanet mixer, a 64 us argmax) and the bandwidth of the narrower projections (the deltanet in and out
projections 498 and 409 GB/s against 540 and 486, the attention q/k/v 490 against 525, the head 541 against 583), whose
one-row form is one row a 128-thread threadgroup with four simdgroups splitting K and x re-read a row where theirs
holds x in registers across four rows a simdgroup with 8-byte lane loads. Done = a several-rows-a-simdgroup one-row
form as an arm of the per-32 templates (every per-32 member, not the affine ones alone) raced on the 27B's shapes, the
norm fold and the residual epilogue so the step runs no `metal_add_rms`, one dispatch for the matrices over one input
with silu(gate)*up in the epilogue, the out-projection and the head on the new form, each behind its knob with a census
counter, and the per-site table re-read against the other engine's.

## 69. The rows8 matrix-unit arm as one template over every format

The five-to-eight-row register-left form (`ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit`) is one template,
`MetalRows8T`, with K4, q8, K6, IQ4_XS and the four affine g64 members as its arms and the K split inside the
threadgroup (the `REVIEW.das` gate `check_rows8_kernel_strides` holds the per-format stride literals to the template);
every other format's five-to-eight-row site still runs the eight-row tensor stamps at 1.9 one-row passes (the 35B's
routed IQ4_XS experts, K5, the per-32 q51 / q4032 / q5032 / iq4nl32 planes, the K3, K2, IQ3 and IQ2 families). An arm
is four hooks and nothing else: the left fill (the exact half of the code with its offset, or the int8 code: IQ4_XS
and IQ4_NL their kvalues through a 256-entry byte table, the dense 35B planes at 1.16-1.21 one-row passes and the
small ones latency-bound at 1.3-1.9, `PERF_LEDGER.md`'s 35B entry), the product depth (one scale block: 32 on the g32
per-32 members and IQ4_XS), the epilogue (the format's scale law over the producers' per-block sums), and the slot law
(the member's nibble order into the x table). K5 does not take the exact half: its code times its scale reaches 1953,
past the half's mantissa, so its arm is int8 codes at depth 32 with the token sums carrying the mins. Done = K5 and the
per-32 members as arms each raced on its carrier, the routed IQ4_XS expert stacks on the arm through row 62's union
verify, each arm's gate and census row.

## 70. The Flash-Next eight-row verify reads 2.35 plain steps, the routed pair 11 ms of its 17 over one

On the M5 Max the DFlash2 round on the pure IQ4_XS Flash-Next runs 135 tok/s greedy against 82 plain (`PERF_LEDGER.md`,
the Flash-Next entry's trace): a 37.8 ms round = the pass 2.5, the verify 29.1, the commit 0.6 and 5.6 ms of host
between the buffers; the verify is 2.35 plain steps of 12.4 against the 35B's 2.04 and the 27B's 1.15. Its dense
IQ4_XS planes all ride the rows8 arm at 0.9-1.4 of one row; the excess is the routed experts - the fused pair reads
each (row, slot) plane apart at 4.8 one-row passes, 11.1 ms of the 15.2 ms of extra kernel time (gate and up 169 us a
dispatch against 35, the down 122 against 25) - then the hyper-connection mixers at 2.0 ms (five kernels a site over
eight rows, 196 `MetalRows8Q8` dispatches with their x-table prep, where the one-row site fuses norm, low-rank down
and mix into two q8 GEMVs) and the router pair 0.8. The same-slab step probe cannot read this model (the batch rail
declines the hyper-connection graph), so the trace is the instrument. The pair's shape is at the fabric's rate for its
distinct bytes (row 62), so the 11 ms is the bytes eight rows route on a 512-expert file. The host between the round's
buffers (the same entry's seam table) is 3.1 ms with no GPU work - 2.8 of it between the pass's end and the verify's
commit, where the verify's ~1600 dispatches are encoded after the drafts land - and 1.1 ms of wait-and-resubmit around
the commit stage's five serial buffers, against the plain step's 0.3 ms seam. The mixer site is fused (four
dispatches a site, `DASLLAMA_METAL_HC_MIX8`; the round 35.0 -> 33.4 ms, 135 -> 153 tok/s greedy with the walk's text
moved along - the same entry), so the verify stands near 2.2 plain steps and the round at ~33 ms = pass 2.5 + verify
~27 + the seams. Done = the verify's buffer encoded while the pass runs (the ids and the side input's rows poked on the
drafts' landing), the commit stage as one buffer, and the verify re-read against the 35B's ratio.

## 71. An audio tower's exact lane runs whole on the CPU on a Metal box whose toolchain carries no tensor ops

Every audio family's Metal chain - the whisper-class towers (whisper's encoder, the four chat towers), qwen3a, canary,
parakeet, gemma4a and GigaAM - serves its q8 lane off the q8 slab and its exact lane on the half tensor GEMM over the f16
image's halfword plane, the image's only GEMM plane (`metal_tower_lane_ok`, `tw_half_pick`,
`dasllama/dasllama_metal_tower.das`). The half GEMMs compile only where the Metal toolchain carries the tensor ops
(the prefill driver's compile probe, `pf_hmm_ready`), so on a box without them an exact-lane load maps the CPU image - whisper's decoder with its encoder - and the load names the refusal, while the
q8 lane serves on the device (`ARCHITECTURE_GPU_ASYMMETRIES.md`, the exact-lane entry). GigaAM's un-pinned lane on Metal
is the exact one only where the half GEMM compiled (row 72, `register_gigaam_gpu_exact`): on such a box it is q8. Done = an f16 GEMM on `simdgroup`
halves (the plain `simdgroup_half8x8` path, no tensor ops) serving the tower's exact-lane sites on such a box, a
twin leg there holding its device rows to the exact CPU chain, and the asymmetry entry removed.

## 72. The audio towers' q8 lane on Metal: GigaAM's trails its f16 lane, the other families' are untimed

GigaAM's Metal chain runs its q8 lane 9 to 13% behind its f16 lane on the M5 Max (ru_short 9.80 against 8.64 ms,
ru_mid 15.22 against 13.91, ru_long 64.72 against 59.28: `PERF_LEDGER.md`, the entry on GigaAM's exact lane on the
carrier's f16 halfwords), so GigaAM is the one audio family whose un-pinned lane on Metal is the exact one, on a box whose toolchain compiled
the half GEMM (`register_gigaam_gpu(@@metal_tower_serves, true)`, `register_gigaam_gpu_exact`, `ARCHITECTURE_MEDIA_ASR.md#gigaam-planes`); every other audio family
defaults to q8 on every GPU home. The q8 lanes of whisper, qwen3a, the chat towers, canary, parakeet and gemma4a on Metal
have no timing against their f16 lanes. Done = the Metal q8 GEMM path of the tower chain brought level with or ahead of
the half tensor GEMM on GigaAM's shapes and GigaAM's un-pinned lane moved to q8, with the q8 and f16 lanes of every other
audio family timed on a Metal box and the rows in `PERF_LEDGER.md`.

## 75. A block drafter whose planes carry a per-tensor scale does not attach on Metal

A DFlash2 drafter plane may carry a per-tensor factor past its rows (`DflashW.scale`, an NVFP4 tensor's `.scale`). The
discrete homes' drafter arms serve such a drafter on the device: the repack hands each scaled site's factor to the gather
(`site_scale`, `dasllama/dasllama_cuda_dflash.das`, `dasllama/dasllama_vulkan_dflash.das`), which writes it into the
plane's device scale rows. Metal's arm refuses it whole (`df_refusal`'s `dflash_scaled`,
`dasllama/dasllama_metal_dflash.das`), so the attach fails naming the scale (`ARCHITECTURE_GPU_ASYMMETRIES.md`, the
block drafter's entry). Done = Metal's drafter sites applying each plane's factor, as the discrete homes' `site_scale` does, a
cell holding a scaled drafter's device pass to the CPU arm, `dflash_scaled` dropped from `df_refusal`, and the asymmetry
entry's scale clause removed.

## 76. The speech seats' remaining cost and precision

The seats are the TTS driver's on this home's rail (`ARCHITECTURE_GPU_TOWER_TTS.md#tts-st2-seats`,
`ARCHITECTURE_GPU_TOWER.md#tower-tts-chain`). What the Pocket chain still leaves on the table here, each an
A/B over one line through the seats' stages: the frame loop's Q4_K row dot a row a call, where a dot over a
pair of rows shares one load of x between them; the codec's stream window, the discrete homes' 32 latent
frames, where this home's per-dispatch cost favors a wider window a rail could name; the prompt's Q4_K rows on
the stored GEMM tile, where the prefill ladder's split-K tile with its half twin is the faster form; and a
Q5_K or Q6_K leaf of the frame loop, which stays in the shared layout under the shared dot for want of this
home's row dot. The StyleTTS2 decoder and generator ride the f16-staged tiles (kitten-nano's small decoder
amplifies the staging more than kokoro's), the exact twins the A/B. The served-lane synthesis cell
(`tests/_tts_parity.das`, `tts_gpu_synthesis_lane`) gates counters and sample counts and logs its sample-wise
waveform figure without a bar; a phase-insensitive instrument - a per-window spectral compare tolerant of one
frame of shift - would gate the served lane end to end.

## 80. The fused decode chain is short of the plain chain's formats and shapes

`metal_fat_chain_why` (`dasllama/dasllama_metal_decode.das`) admits a model whose every dense site is a plane the fat
family stamps (`kq_fat_serves`: iq4xs, iq3s4, iq4nl, q40, nv4, k2 to k6, mlx4, mlx8, mlx4b, mlx8b, q8), and the model
runs the plain chain whole where one site is not. What the plain chain serves and the fused one does not:

- **Formats with no fat stamps:** mlx6b; the per-32 members q51, iq4nl32, q4032, q5032, q20, q10; the grid codebooks
  (iq3s, iq3xxs, iq2s, iq2xs, iq2xxs and their f4 forms); iq1s, iq1m, tq1, tq2.
- **A reduction wider than the stash** (`KQ_FAT_MAX_N`, 6144 floats): a dense FFN's down plane over a hidden past it
  (the Qwen3.8-27B, the llamas) keeps its plain GEMV and an add dispatch, the rest of the layer fused; any other site
  past the stash stands the whole chain down.
- **A gate and an up plane in two formats** stand the chain down; a normed site's planes in two formats take a dispatch
  a format (`enc_fat_norm_site`).
- **The lone-site fat shape** (`enc_site_gemv` under `DASLLAMA_METAL_KQ_FAT` at 1) is iq4xs's alone: the other members'
  plain GEMVs were never raced against their fat stamp at a lone site.
- **Rounding against the plain chain:** a fat q8 row is the row-per-simdgroup stamp's, a fat k5 row `enc_kq_k5_c`'s, bit
  for bit; the plain site picks the reduction-split q8 stamp past 1536 wide and k5's select form under 3072 wide or 1024
  rows, so the two chains round apart there.
- **A routed trunk's expert pick against the rows form:** on the Qwen3.6-35B MLX four-block cut with its draft head, a
  plain step on the fused chain and the three-row verify's first row differ by 0.40 at depth 2 on one prose opener,
  with no argmax flip, where rows a step apart sit 0.25 from each other; off the chain the two differ by 0.005. The
  chain rounds the router's input apart from the rows form and a near-tie expert flips - read from the form knobs,
  the picks themselves not compared. The depth cells of that row pin the plain step to the chain's level 1
  (`MtpParityRow.ffk_fat`, `tests/_metal_mtp_cells.das`). Open: the chain's router input held to the rows form's
  bits, or the flip shown on the picks.

Done = each bullet closed or measured, and the folder's gate holding the fused predicates' format sets to the plain
chain's (`REVIEW_KQ_FORMATS.md`: "a diff that adds or widens a fused kernel form stamps it for every weight format the unfused path serves at the same sites").

## 81. The single row's deltanet step: the conv as a pass of its own, the state read as contiguous float4

`enc_dn_step_one` (`dasllama/dasllama_metal_kernels.das`) serves a recurrent layer's decode row as two dispatches:
`MetalDnStepFused` (the conv, the delta rule, the gated out-norm) and `MetalDnConvHist` (the history advance). The
advance is a dispatch of its own because the fused step's threadgroup is a value head and two value heads share a key
head's history, so no threadgroup can roll it in place. The rule's lane holds a state column's 32 rows and reads them a
float at a time, a row stride apart.

`benchmarks/deltanet/bench_metal_dn_step_race.das` races that pair against two changes, alone and together, at
Qwen3.6-35B-A3B's shape (32 value heads over 16 key heads of 128), 30 layers a command buffer over a 61 MB state pool
(M5 Max, microseconds a layer):

| Arm | us a layer |
|---|---|
| the fused step and the history advance (served) | 13.4 - 13.7 |
| the fused step alone | 11.6 |
| the conv with the history rolled in place, a threadgroup a channel chunk, then the rule and gate | 13.25 |
| the fused step on a lane map of 4 rows by 4 adjacent columns, read as float4, 1024 threads a head | 13.3 |
| both | 12.4 |

The GPU's limiter counters over the served pair and over the last arm read alike: the last-level cache and address
translation limit the step, arithmetic sits under 3% used, and the float4 map lowers the buffer L1 miss rate from 21 to
9 without moving either limiter.

Open:

- **The two changes as served stamps:** one template each, carrying what the lab stamps leave out - a head other than
  128 states, more than one group, and the split state plane and capture records proven by a cell (the lab runs one
  group with neither).
- **Rounding:** `dn_step_fused_gate` (`tests/test_metal_prefill_kernels.das`) holds the fused step to the conv, scan and
  gate chain bit for bit. Every lab arm passes the reference in double and none keeps the served pair's bits - the
  kernels compile under fast-math, and a second shape of the same sums rounds apart.
- **The float4 map's lane sums** fold a column at a time, the emitters taking scalar lane shuffles alone (issue 4894).
- **The other engine's two kernels** are untimed in this race: its per-kernel profile and ours are two instruments.

Done = the two changes served and held by cells with controls, or the race rerun with the reason they do not serve.

## 82. The Metal f16 router: what its windows and its evidence still lack

The Metal blob holds a routed layer's router rows as halves and every Metal reader binds them off the image
(`ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-buckets`, `ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain`). Open:

- **Two windows ride the blocked half GEMV, not the tile.** The gemma-4 router's own normed input and a hyper-connection
  window's mixed rows under the convert knee (`pf_hc_twin`) have no f16 twin, so `pf_enc_router_hmm` declines them and `MetalMoeRouterHalfB` rounds the rows in
  the kernel: 0.855 ms a layer at 2048 positions and 256 experts over 2048, where the tile reads 0.043
  (`harness/router_race.das`, M5 Max). Done = a twin of each input and both windows on the tile, or the reading that
  bounds what they lose.
- **No cell tells the fat chain's rounding point from the other one.** `MetalMoeRouterHalfN` rounds an element under the
  weight row and the rms (`XHALF_RMS`), as the normed row's twin is; `router_half_norm_gate` holds it at 1e-4, a bar the
  rounding ahead of the rms also clears. Done = a cell that counts columns inside a bar the other rounding point misses.

- **The CPU home reads a quantized router through f32 rows.** A pack that quantizes its router (an MLX pack's 8-bit or
  4-bit `mlp.gate`) keeps it in that format on the Metal blob; the CPU home's planar load still decodes it to f32 rows
  of `fblob` (`router_off`), a converted copy on a default run. Done = the CPU chain's router and gate dot reading the
  file's format through the affine kernels its dense sites already use, `router_kq` set on the planar load too.

- **A hyper-connection model's beta and alpha pair runs as two f32 GEMVs in a window.** The pair of 2 x 48 rows
  (Flash-Next) is off the exact f32 tile's 64 rows; it rides that tile only when the image holds the pair padded to whole
  tiles, a measured saving of about 25 ms on a 4K window (M5 Max). Done = the mint writing the padded pair as the plane a
  hyper-connection model's Metal image serves, and the window's site reading it in place.

Rows 31, 32, 61, 70 and 83 are a hyper-connection model's other open items here.

## 83. Where an indexer model attends to every key on the Metal home, with no line

The Metal home serves the QSA indexer over an f16 mirror and each block codec's (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`).
An f32 session, a model whose indexer key is not whole 32-lanes, or a box whose select or gather pipeline did not build
holds no indexer planes (`metal_qsa_on`), and its indexer layers attend to every key past the dense rows
(`qsa_dense_rows`), where the CPU chain and the Vulkan tier pick (`ARCHITECTURE_ENGINE.md#qsa`). The window's line
(`pf_qsa_dense_say`) speaks only for a slice that holds the planes, and the decode step says nothing. The step's gather
also takes no head check of its own: its stamps take a head of 128 or 256 and sixteen q heads a K/V head at most, which
the window checks (`pf_qsa_dense_why`) and `qsa_step_bufs` does not. Done = one line at the first session the home
declines, as the discrete homes' rail says (`resident_upload_qsa`), and the step falling to every key on a head its
gather has no stamp for, as the window does.

## 85. The Metal home refuses the small indexer model, so its indexer cells need a large file

`micro-qwen4exp-realqsa` (`tests/test_gpu_resident_hc_micro.das`) is the one small model with the QSA indexer, and the
Vulkan and CUDA homes hold their indexer and hyper-connection cells on it. The Metal load refuses it by `graph` on two
shapes: its recurrent state is 64 wide where `dn_metal_ok` takes 128 alone, and `moe_metal_ok` refuses its routed block.
The Metal indexer's cells are therefore kernel cells and the `flash-next` category's two large files. Done = the
recurrent step's stamps at a state of 64, the routed block's refused clause named and served, and the micro model's
Metal cells on the file's block.

## 86. On Flash-Next the first step after a window splits the indexer's walks in two, with no cause named

On Qwen3.8-Flash-Next's served image with its split head pinned, behind a 3691-token window, the first decode step lands
in one of two places 0.37 to 0.47 of the row's largest logit apart: the f16 session that attends every key
(`set_metal_qsa(false)`) and the q8_0 and tq4 sessions whose windows take the masked flash in one, the f16 session on its
picks and the tq4 session whose window takes the gather (`set_metal_qsa_mask(false)`) in the other. Every other row of
every walk sits within 0.2 of the reference, every walk picks the same token on every row (`qsa_codec_metal`, which
admits one such row a walk), and a session moves between the two with a change of its window's rounding.
Qwen4-35B-A3B's walks hold the cell's bar on every row, their widest row 0.28 at a later step. Done = the row's cause
named - a routed pick at a near-tie, or the picks of a window's first step - and, if it is the second, fixed.

## 87. The host gather fills panels no row of the window reads

`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-mirror`: the device load brings a segment's cached rows into a layer's
panel only where a row reads the panel's keys. The host gather (`pf_gather_cached_host`: an f16 or f32 panel form, a
ringed layer, a window with no mirror) runs ahead of the layer loop and fills every layer's panel - the draft head's
layer, which attends in no window, and an indexer layer whose rows all attend over their picks among them. Only an
f16 panel form needs them all, feeding the mirror its whole panel. Done = the host gather left out for a layer and
segment no row reads and no mirror feed takes, the indexer codec cell's counts (`qsa_cached_rows`) the witness.

## 88. The Metal home keeps the recurrent state as floats

The CUDA home keeps a hybrid model's recurrent state as half floats by default
(`ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries`; `resident_dn_state_f16` decides a load). Metal's recurrent
stamps read and write a float state, so `auto` keeps floats on this home and a load that asks `f16` by name fails.
Done = the Metal recurrent step and scan on a half state, the sessions' state and checkpoint rows as halves, `auto`
serving halves where no head's decay grows, perplexity held against the float state, and the asymmetry entry
deleted once the Vulkan home serves halves too.
