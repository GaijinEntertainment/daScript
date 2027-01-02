# dasLLAMA Architecture - the Metal prefill driver's routed block

Companion to `ARCHITECTURE_GPU_PREFILL.md`; a section is cited by its anchor. This
document carries the routed block of the Metal prefill driver: the atomics-free
bucket rail, the tensor-twin scaffold the gathered expert sites ride, the split-format
expert twins, the K-quant twins' own crowns and the knee that picks them on an uncrowned box, the gemma-4
MoE tail as one step (`#metal-g4-moe-step`),
and the short window's gathered expert route; the routed weights' global scale every row shape applies is
`ARCHITECTURE_GPU_SHARED_ROWS.md#moe-wscale`. The GEMM form ladder those sites pick from (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-ladder`), the dev-W panel knee map
(`ARCHITECTURE_GPU_PREFILL_GEMM.md#devw-panel-knees`) and the dense-KQ tensor mul_mm scaffold the split-format twins derive from (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-kq-tensor-scaffold`)
live in `ARCHITECTURE_GPU_PREFILL_GEMM.md`.

### The prefill MoE bucket rail {#prefill-moe-buckets}

Routing touches no device atomic: a router GEMV and a select pass, then one bucket kernel - a
threadgroup of 256 an expert, and one past them - that counts, places and fills. Every thread
walks a contiguous chunk of the selection once, tallying every expert into a threadgroup
histogram and its own expert in chunk order; the histogram gives the padded prefix of the
experts before this one (`basep[e]`, each expert's bucket PADDED to a whole 32-row tile; the
threadgroup past the experts publishes the padded total) and this expert's count (`cnt[e]`), the
chunk counts' exclusive scan - a simdgroup prefix, the eight simdgroup totals through
threadgroup memory - each thread's first bucket row, and a second walk of the same chunk lands
the rows, which reproduces the serial entry order exactly, so the ordered weighted reduce is
bit-stable against the CPU path that parks each routed expert's rows and reduces them in entry
order. The form before it - a 32-lane count kernel an expert, then a 32-lane bucket kernel
rescanning the counts - was latency-bound at 1024 serial loads a lane: 23 ms of a 4096-token
window on the 35B against this kernel's 4. The selection is read GPU-side by the kernels;
nothing reads back to the CPU, so encode-ahead and speculation stay compatible.

The router's logits are one half tile GEMM (`pf_enc_router_hmm`, the dev-W tile `pf_enc_hmm`): the
layer's router rows as the blob holds them - halves, `Model.router16blob`, bound off the image at the
layer's base - against the routed rows' f16 twin, the panel the FFN norm stores. On a
hyper-connection window the ffn site's mixer stores that twin beside the block input rows
(`MetalHcMixH`, `pf_hc_twin`): from the convert knee's rows (`metal_cvt_min_rows`), where the
shared expert's gate and up would convert the rows anyway, so the twin costs its stores and saves that
convert pass; under the knee the mixer stores no twin. The token step's
router (`MetalMoeRouterHalf`, the fat chain's `MetalMoeRouterHalfN`) reads the same rows under an
input it rounds to a half, so a window and a step score a row on the same 16-bit operands. The
position-blocked half GEMV (`MetalMoeRouterHalfB`) serves where no twin of the routed rows exists (a
hyper-connection window under the knee, the gemma-4 router's own normed input), and a router with a bias, an expert
count off the 64-wide tile, a width off 32 and an unpadded window; it rounds its f32 rows in the
kernel. The f32 exact tile (`pf_enc_router_mm`, the `MetalF32ExactMm` stamp) serves the
per-layer-embedding planes and the deltanet beta and alpha pair, whose rows stay f32, where the pair's
2 dt_rank rows are a whole number of the tile's 64. A pair off the 64 (Flash-Next's 2 x 48) runs as the
two f32 GEMVs at every window size: the image holds the two planes as the file stores them, and the tile
would read them only as one slab padded to whole tiles. The
`DASLLAMA_METAL_HC_ROUTER_TILE` knob (`set_metal_hc_router_tile`) off keeps a hyper-connection window
on the half GEMV and the shared expert's convert. A hyper-connection window whose router
the file quantizes reads no twin at its router site. A file that
quantizes its router (an MLX pack: `mlp.gate` and `shared_expert_gate`) keeps it in that format on the
Metal blob (`Model.router_fmt`, `router_offs`, `router_kq`): the experts' rows are a dense site of the
window (`pf_enc_kq_site_mm`), the gate row one row of the plane over every position, and the token step
reads all of a layer's rows as one site (`enc_router_rows`). At 2048
positions and 256 experts over 2048 the half tile's 32-row stamp costs 0.043 ms against the blocked
half GEMV's 0.855 (M5 Max, `harness/router_race.das`), its logits 4e-6 of a 4.2 logit from the double
dot over the halves (the GEMV's 9e-7); that dot sits 1.4e-3 from the dot over the f32 operands.

Pad rows inside each expert's padded bucket carry a stamped sentinel and the reduce never
references them; rows past the last expert's stamped tail are unstamped stale pool bytes, which
is why validity tests compare the per-row entry against the live count, never the sentinel.

Every superblock and per-32 format's MoE tensor twins - k2 through k6, q40, iq4nl, the iquants,
q5_1, iq4nl32, q4032 and q5032 - are its DENSE split class under the split base's MoE shell (the
split-format paragraph below; the per-32 ones `MetalMoeMulMmB32SplitT` over `MetalKqMulMmB32TensorT`,
their expert planes the verbatim pair `b32_planes_of` binds). mx4 rides a second scaffold,
`MetalMoeMulMmKqTensorBase`: the expert prologue, the staged K walk with its barrier pair, and the
store over `MoeMmArgs`; it owns its weight-view bindings and overrides the staged decode
(`stage_block`), the store (its per-expert bias) and the chunk shape (32-deep, 128-item quota). The q8 twin
is not a copy of either: its whole body is the tuned `tmm2d_q8u_f32` staged helper, a different
staging mechanism, so it stays its own template. That scaffold fixes its own binding numbers -
`xf` at 3, `y` at 4, kargs at 5, `cnt` at 6, `basep` at 7 - and every derived twin inherits them.
Those are NOT the family tail's numbers (`kn_moe_mm_family_tail` binds `cnt` at 7, `basep` at 8,
`bkt` at 9), so a race harness hand-binding a tensor twin follows its class's declaration and its
base arm follows the tail's; binding a twin at the base's numbers hands the kernel the OUTPUT
buffer as X, and the race then crowns whichever arm computed nothing.

Every superblock and per-32 format also has a simdgroup BASE form, `MetalMoeMulMmKqT` - the
walk of `MetalMoeMulMmBase` around `MetalKqTileDecodeT.kq_decode`, the decode the dense
simdgroup mul_mm (`MetalKqMulMmK45T`) runs, so a format's routed and dense tiles decode one source
and a format is one template-constant stamp. The base reads X through the bucket index or over
contiguous rows, so it serves the in-kernel gather, a window that built no gather panel, and a
box whose tensor toolchain probe failed; `pf_moe_kq_row` is the one table of a superblock
format's routed forms - its base, its four twins with their builders, and its twin pick. The gather-X pass
copies the bucket's token rows into a CONTIGUOUS f16 panel with pad rows zeroed, which lets the up
and gate sites ride the contiguous tensor twins instead of the in-kernel gather form at every window
size - the in-kernel gather is the slower form from a 17-token window up; the panel is
minted once per layer and shared by both sites. An X read through the bucket index can never
form a tensor view, which is why every tensor twin of the MoE family serves contiguous rows
only.

The up site's split twin carries the routed activation in its own store (`gu`, the split
scaffold's gated store): the tile lands its f32 rows through the cooperative store as every tile
does, a device-memory rendezvous (`memoryBarrierBuffer`) follows, and the threadgroup walks those
rows once more in coalesced quads - silu of the gate tile's element times its own, as halves into
the hidden panel the down site reads (`hout`, the panel `pf_twin_panel` mints ahead of the
dispatch). The window then runs no activation pass over the padded bucket panel and writes no
f32 hidden plane that nothing reads. An element-wise epilogue off the cooperative tensor is the
wrong form here: its gate reads and half stores land scattered, and on the 35B's 4096-token
window it cost the expert tiles 28 ms where the pass it replaced cost 20; the row walk after the
plain store takes the window from 694 to 643 ms (512 tokens: 131 to 102), the pass no longer an
ordering point between the up and the down tiles. The store serves where the gate panel exists,
the model's activation is SwiGLU, the up and down sites' twins are both live and the panel's row
count clears `CVT_MIN_ROWS` (`gu_ok`, `metal_prefill_window`); the q8 and mx4 scaffolds and the
simdgroup base keep the pass, and `pf_enc_moe_mm` answers whether the store was taken so the pass
runs exactly where it was not. The gate site binds the gated store's planes unread (`gu` 0: the
y plane at the gate slot, the X halves at the hidden slot), as every hand-binding race arm does.

A routed site rides one of two ladders over an expert's rows. Below a mean of 32 rows an expert
(`set_metal_moe_tall_avg`) the 32-row stamp serves every tile. From that mean up the tall pair
serves: the 128-row stamp takes each expert's whole 128-row tiles and the remainder stamp its last
rows in 32-row tiles past them (one wide op an expert on the split twins, `#prefill-moe-rem-wide`). Both ladders compute a row the same way, so the logits are the
same bit for bit; the pair is the faster one from 1024 tokens up on a 256-expert model. A 64-row
rung between the pair's two stamps serves the same rows in the same time, so the ladder carries none.

A 32-row tile runs its tensor op at the rows its expert leaves it (`ADAPT`, on both scaffolds): an op
of eight rows for one to eight live rows, sixteen for nine to sixteen, else the thirty-two - three
walks of one op each, each in its own scope, because the emitter's cooperative-tensor declarations
are block-scoped and an op's begin, steps and store must share one. The tile's cost is the op's, not
the live rows': over 128 experts of a 1024 x 2048 plane the 32-row stamp reads the same time whether
an expert holds 4, 12 or 32 rows, the staging alone a third of it and the op alone three quarters,
and the adaptive op reads 0.57 / 0.69 / 1.00 of the fixed tile at those counts (lab readings on the M1 Max; the board
row is the metal pp512 cell of `performance/records/m1.json` and `m5.json` on Qwen3.6-35B-A3B-MTP-UD-Q4_K_M), bit-equal on every
live element (`benchmarks/matmul/bench_metal_moe_tile_lab.das`: the shipped form, the fixed 32-row
form it replaced, and the two knockouts). The mx4 twin keeps the 32-row op, since its per-expert
bias store is MT-only.

The superblock formats' expert twins do not derive from that scaffold: they
derive from the format's DENSE split class (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-kq-tensor-scaffold`) with the base's `MOE` axis set and run its
`stage16` under the dense base's `moe_kernel` entry, whose expert plane rides `nBase` -
`(e*ndim + n)*nsb + sb` is the plane's superblock, so the decode is one source for both the dense
and the routed site, and a table format's threadgroup prologue is one override serving both.
Their bindings are the dense layout's (`xf` 3, `y` 4, the kdim/ndim uniforms at 5 and 6) plus the
axis-gated `cnt` at 7 and `basep` at 8; `pf_moe_kq_row` is the one place a format maps
to its psos and builders per form;
the dispatcher passes the site's dim uniforms, the padded panel's row count for the y span,
and the tile count as its own parameter - the K-quant twins' `npos/32` (an expert holds at most
npos rows), never the padded row count, which would launch one tile per padded row and exit all
but one. Every superblock format's twins compile behind the toolchain probe alone
(`g_pf_tensor_ok`) and serve under the format's crown or the knee (`#prefill-moe-kq-twin-pick`).
A box whose probe failed serves every format on its base form. q40 and iq4nl own no split class of their own:
their four stamps each derive from the iq4xs MoE template with `IQ4NL` set (and `Q40` for q40),
the pair the dense twins carry, and because their scale plane is compact - the eight per-32-block
f16 d verbatim, no strip tail - both of their scale bindings take `soff`, as k4's and k5's do,
where every other format binds the d plane at `doff` (the row's `d_soff`).

The select kernel is one template at two per-lane depths: 8 logits per lane covers 256 experts,
the 16-deep stamp 512 (Qwen3-Coder-Next), and the serve gate admits 512.

The CPU sizes the bucket panel and the padded-row passes at `pf_moe_padded_rows`: the routed rows
plus 31 pad rows for every expert that can hold a row, and at most `min(ne, mtot)` experts can, so a
2-token window on 256 experts is sized at 512 rows where the all-experts worst case is 7968 - the
gather and the activation over the panel scale with the tokens, not the expert count, until every
expert holds a row. The bucket kernel runs one threadgroup past the experts: threadgroup `ne` publishes the padded
total at `basep[ne]`. The routed block's activation guards on that total (`MetalEw2T`'s TOTB
stamps read `totb[0] * tmul` off the basep buffer at its bind offset) rather than the CPU's
padded bound, and writes the down site's f16 X twin alongside its f32 rows (the dense HX form), so
a panel that is mostly padding - ten rows per expert at 512 experts - costs neither a convert pass
nor an activation pass over its tail.

### The tall pair's wide remainder {#prefill-moe-rem-wide}

The tall pair's remainder rows - an expert's rows past its whole 128-row tiles, 0 to 127 of them - ride one
threadgroup an expert on the wide stamp (`thw`, a stamp every split-format twin carries): it decodes the expert's weights once a K chunk for ONE tensor op at the
remainder's padded height (`moe_wide_rows`: 8 or 16 for that few rows, else the bucket's whole 32-row tiles - 32, 64, 96
or 128), where the THR stamp runs up to four 32-row tiles, each decoding the same weights again. The padded height
never passes the bucket, which pads every expert to whole 32-row tiles, and the rows past the live ones are pad rows the
reduce never reads. An op of 64 or 96 rows computes each row as two or three 32-row ops do, so the wide stamp's rows
are THR's bit for bit, the gated store's halves included (`store_tail`, the gate pass over the op's rows). Its work loop
strides the stamps' threadgroup of 128 as a constant. The mx4 and q8 scaffolds keep THR; so does a box where a wide stamp did not build (its own compile flag: the format falls back alone), and the
`DASLLAMA_METAL_MOE_REM_WIDE` knob off (`set_metal_moe_rem_wide`); `metal_moe_rem_wide_served` counts its dispatches.
On Flash-Next UD-Q2_K_XL (M5 Max, real text) the window's GPU time reads 852.8 against THR's 893.1 ms at 1818 tokens,
1740.2 against 1799.3 at 4096 and 3812.6 against 3895.3 at 9000; per kernel at 1818 the IQ4_NL down remainder reads 42.9
against 51.8 ms and the IQ2_XS gate/up 86.1 against 89.3 (`p0_ko_probe --kprof`).

### The superblock twins' pick {#prefill-moe-kq-twin-pick}

Every superblock expert format's twins compile behind the toolchain probe, and every one carries
its own MoE-shaped race - `moe_mulmm_<fmt>` for k4, k5, k6, k3, k2, iq4xs, iq3s4, iq4nl, q40,
iq3s, iq3xxs, iq2s, iq2xs, iq2xxs and the per-32 q51, iq4nl32, q4032 and q5032
(`race_moe_mulmm_kq`, one body over the format) over the kq race planes of 128 experts of
a 1024 x 2048 plane, past the last-level cache where a served model's planes stream, timed on one
whole-tile region (32 rows an expert) and one of twelve rows an expert (the house window's mean)
in one encoder, the outputs compared on the whole-tile region, where both arms write every row;
the base arm binds at the family tail's numbers and the twin at the dense split layout's. The
dense `kq_mulmm_*` crowns measure a 512-row GEMM, where the twin's merit on the routed site is the
adaptive op at few rows an expert, and the two disagree on an M1-class GPU; the dense crown
STANDS IN for a format's verdict all the same (`g_pf_moe_kq_crown` holds, by slot, the MoE crown
or the dense one), because the sidecar's runtime section keeps winners alone, so a box minted
before the MoE races and a box whose MoE twin lost read the same, and the stand-in keeps the
former on the twin it ran. A crowned format takes the twin at every shape. An uncrowned one takes
it per dispatch where the window's mean rows an expert sit at or under
`set_metal_moe_kq_twin_avg` (16, the adaptive op's region: `npos * nk <= avg * ne`), and the base
form past it (`metal_moe_kq_twin_pick`) - one rule for every format, so a box without a tensor
lane reads two formats' base tiles against each other, never one format's base tile against the
other's twin. That pick is made once a site (`pf_moe_twin_live`) and read by the gather panel,
the activation's half store and the dispatch arm alike, so no pass runs for a twin the arm then
declines. The lab's base arm sets the knee: on the M1 Max the k4 twin reads 0.59 / 0.76 / 1.16 of
the base form at 4 / 8-16 / 32 rows an expert (the same lab and board row) (1.42 /
1.80 / 2.76 ms against a flat 2.38), on the M5 Max 0.31 / 0.32 / 0.38 (0.40 / 0.42 / 0.49
against 1.31), bit-equal on every live element. The house's 375-token window on a 256-expert
model is 11.7 rows an expert; a 1024-token one is 32.

A family of `modules/dasLLAMA_LLM` takes the verdicts as they stand (`expert_race`, `dasllama_metal_mul.das`): the races a
tune file does not name run as the model loads (`settle_expert_races`), and a format whose own race was lost takes the twin
by the rows rule alone, whatever its dense crown says. The dense crown stands in only where nothing may be raced.

### The short window's gathered route {#prefill-moe-gemv-route}

A window of `pf_moe_gemv_knee` tokens or fewer - the sidecar's `metal_moe_gemv_max` where it names
one, 0 for never, else 16 - whose expert planes all have a gathered decode kernel
(`moe_fmt_metal_served`, or the mx4 planes) serves its routed block through the decode step's
kernels instead of the bucket rail's tiles: the gate and up sites as the gathered GEMV over one
dispatch slice per (token, slot) pair off the selection the route wrote, the activation over the
live `npos x k x n_ff_exp` rows alone, the down site the same way over the hidden rows, and the
decode's combine summing the k slot rows under their weights. No gather panel, no padded rows, no
f16 convert; the selection buffer, the gate, up and down panels and the output rows are the ones
the tile path binds. The block runs at the reduce's seat, after the shared expert's GEMMs read the
residual rows it overwrites.

Why a tile loses there: the tile path dispatches one 32-row tile per expert on a z-grid of every
expert, each tile walking K serially under barriers, so a 2-token window on 256 experts runs 128
working threadgroups - one per core, the GPU idle between barriers - at 16 times the time its
expert bytes take to stream; at 64 tokens it is still 4.5 times. The gathered GEMV reads an expert's
weights once per routed token, so its cost grows with the tokens - with the layers, the slots and the
expert bytes a token reads: 2.2 to 4.5 ms a token on the M1 Max, a third of that on the M5 Max -
while the tiles' cost grows with the M-tile count and the experts a window populates. The two cross
between 16 and 128 tokens by model and by box: near 128 for the 256-expert Qwen3.6 hybrid on the M1
Max's base-form tiles, under 32 for the 48-layer Qwen3-30B and for gpt-oss on either box, near 56 for
the hybrid on the M5 Max's tensor twins. The default knee is the window every swept carrier won at,
16; a deployment that serves one model sets the sidecar's knob at that model's crossing
(`benchmarks/prefill_window_probe.das` reads it), and above it the window takes the bucketed tiles. llama.cpp's Metal backend takes the same route below 32 tokens, MLX below 128; neither
has a form that reads an expert's weights once for its few rows, which is the form that would beat both
on the band between; the Metal home has none.

**The staging form that wins inside the gathered mul_mm kernels is per format, not universal.**
The gathered q8 form carries its scale and quant pointers across k-blocks; the stateless index
form measures slower (`benchmarks/matmul/bench_metal_moe_lab.das`, gmm8 section). The gathered
Q6_K is the opposite: a superblock-scalar cache measures slower per mm than reloading per
k-block (same lab, gmm6 section), so its stage is stateless.

### The gemma-4 MoE tail as one step {#metal-g4-moe-step}

**A gemma-4 MoE layer's tail on Metal is one dispatch: `GkMoeCombG4`, the Vulkan combine's template.** The routed sum
(the selection rows' k slots, on the window through the bucket inverse, or the rows the gathered route summed), the routed
and dense post norms, their sum's post-FFN norm and the residual under the layer's output scale run in one threadgroup a
row of 1024 lanes over a row stash of `ADD_RMS_MAX_DIM`; the decode stamps then store the next layer's attention norm
(`MetalMoeCombG4Hx`: with its f16 twin where the rows step carries one), the window's stamp (`MetalMoeCombG4Pf`) stores
none, the next layer opening on its own. It replaces six dispatches a decode layer (the routed combine, three norms, the
add, the add-norm) and six a window layer (the reduce, three norms, two adds). The unfused chain stays where a seam sits
between the FFN and the residual (a per-layer embedding, a hyper-connection, the window's deepstack slices), past the
stash, on the last decode layer (no next norm to store), under a knockout, and under the tests' pin
(`set_metal_moe_g4_unfused`). On the M5 the 26B's row reads 12.3 against 17.5 us, a 512-row window 122.5 against 182 us.
