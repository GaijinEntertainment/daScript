# dasLLAMA Architecture - the Vulkan tier's GEMM tile family

Companion to `ARCHITECTURE_GPU_VULKAN.md`; a section is cited by its anchor. This document carries how
the Vulkan driver picks a cm2 tile and the served GEMM mode, the short window's split-K under its raced knee
(`ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split`), the class-pipeline build seat both
shader instruments hang on, the alternate stamps a class slot serves (`#vk-alt-stamps`), and the MoE expert chain on the cooperative-matrix tiles. The tile and GEMV bodies both
discrete homes stamp are in `ARCHITECTURE_GPU_SHARED_GEMM.md`: how a cm2 tile decodes its quant bytes
(`ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-decode-16bit-lanes`), the tile body's k step, fast path and loop bounds
(`ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-tile-body`), the KHR arm's hand-staged tile
(`ARCHITECTURE_GPU_SHARED_GEMM.md#khr-mm-kq-tile`), and how a GEMV subgroup splits across short rows
(`ARCHITECTURE_GPU_SHARED_GEMM.md#kq-gemv-lanes`). The f32 rows the KHR tile serves and the K-quant window form a cm2
card without decode-vector takes are in `ARCHITECTURE_GPU_VULKAN_KHR.md`. `ARCHITECTURE_GPU_VULKAN.md` carries
the prefill window chain that dispatches them (`ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain`) and its recurrent block (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block`),
the decode GEMV family's grid codebook buffer
(`ARCHITECTURE_GPU_VULKAN.md#kq-gemv-grid-buffer`), and the tile probe's shared descriptor set layout (`ARCHITECTURE_GPU_VULKAN.md#khrx-shared-set-layout`);
the Q8 requant byte store is `ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store`. What a model has to
fit on the card first is in `ARCHITECTURE_GPU_VULKAN_RESIDENCY.md`; the recurrent
decode mechanisms are in `ARCHITECTURE_GPU_VULKAN_DECODE.md`; the GPU
backend role table these sections build on stays in `ARCHITECTURE_GPU.md#gpu-backends`.

### The cm2 tile pick and the coopmat default ladder {#cm2-tile-pick-and-default}

Every dispatch time in this section is the probe's (`harness/vk_gemm_probe.das`, the arm named where it decides) on the RunPod RTX PRO 4500 under the tree's defaults unless another box is named; a window's time is the prefill profiler's (`DASLLAMA_GPU_PROF=1`, `benchmarks/lcpp_bench.das -- -p 512`) on the same card. **The l/m tile pick and the split-k pick are one wave model** (`cm2_gemm_pick`). For a GEMM of
width `d` over `cnt` rows the l tile (256-row columns) and the m tile (128-row columns) each take
some number of workgroups; a grid runs in whole waves over the device's SM count, and a wave costs
its k steps at the column's step weight - m 10, l 16, s 5 - since the l column does twice m's work
in 1.6 times its step (RTX PRO 4500: an m step 1.4 us, an l step 2.24). The whole GEMM takes the
column of fewer units, a tie to l (E4B's 16384-wide gate l 424 us against m 474, E2B's 6144-wide
gate l 126 against m 112). Four rules sit ahead of the comparison: a region of 64 rows or fewer takes the s tile (32-row columns - a routed
window's expert-bucket shape, ~32 rows to each of 128 experts a 512-token window), a window of 128 rows or fewer takes m (the l column would run half empty), a GEMM whose m columns fill a quarter of the SMs or fewer takes s (gemma-3-1b's k and v, 8 m tiles on 82 SMs: 805 -> 574 us a window), and a device
that reports no SM count takes l and never splits k unless `DASLLAMA_CM2_SPLITK` forces a count, which holds there too. Beyond `(d, cnt, sm_count)` the pick reads only
two values fixed at init - the served mode and `DASLLAMA_CM2_TILE` - so the class the pipeline binds and the tile rule the meta fill
writes can never disagree; `cnt` is the AVERAGE rows per active region of the dispatch, so one tile serves every region of a MoE schedule. The resident MoE
block makes no pick: its device schedule cuts every bucket into s and m pieces by size and
dispatches both classes per plane (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block`) - the s stamp and
the e stamp, the m column at the format's k step, keyed `CM2_TC_E` in the class ladders - which a
real window's skew needs (a 467-row bucket is 15 s tiles or 4 m columns). A region below the s
tile's row count goes to the decode GEMV family. The s and m tiles' fast path loads a partial column
UNCLAMPED (the layout's row dimension rounded up to the column) and clamps only the store, so every
f16 plane the chain feeds them - the gathered activation image and the hidden plane - is sized with
128 rows of slack past its last region (`TILE_READ_SLACK`, `xf_chunk_rows`); the l tile takes
the edge path on a partial column, since only a window's last column is ever partial there; the
dense chain's planes hold the whole window's rows, so a partial m column's load stays inside them. A
partial last WEIGHT tile (a 2112-wide plane's 17th, a 704-wide expert's 6th) loads the plane's last
whole 128 rows instead - in bounds, unclamped, its overlap with the tile before it rewriting the same
values - since a clamped weight load runs every tile at a third the speed (the fast path's own layout
clamped: q8 E2B down 268 -> 612 us) and through the edge path the dispatch waited on the partial workgroups (the 26B's shared expert, k6: 164 us against 71 whole). `STILE` is inert on the KHR classes.

**The narrow rule reads one dispatch's latency, the cost a window pays a GEMM of few workgroups.** On the
scalar decode arm every K-quant format's s stamp takes less time than its m stamp one dispatch at a time
at every width the rule takes (RTX PRO 4500, driver 580.159.04, `DASLLAMA_GPU=1 DASLLAMA_ALLOW_UNTUNED=1
./bin/daslang -jit modules/dasLLAMA/harness/vk_gemm_probe.das -- narrow:<fmt>` at ad39b47963, its second round, K 1536, 512 rows,
us s / m / l at 512 wide: k4 23.1 / 36.8 / 60.0, k5 25.3 / 39.5 / 63.6, k6 25.2 / 39.5 / 64.1, q40 25.3 / 39.5, iq4xs 27.2 /
39.5 / 62.0, k2 37.4 / 51.9 / 76.4, iq3xxs 43.7 / 54.0, iq2s 43.6 / 54.0, iq2xxs 45.7 / 55.9 / 81.6; at 256 and 640 wide the
same order; at a 300-row window the same), and the m stamp wins at 768, the first width the rule leaves to the wave model (k4
37.3 against 43.6). Overlapped sixteen deep the order turns - the l and m stamps read under s there (k4 at 256 wide: 6.0 / 5.1 /
10.0) - and the window follows the
latency: the E2B Q4_K_M's k and v read 496 and 477 us a window on s against 632 and 661 with them off it
(`DASLLAMA_GPU_PROF=1`, the RTX PRO 4500).

**The split-k pick weighs the same units over one to eight 256-aligned chunks of K, at both
columns where the whole pick chose between them.** A split's units add its reduce - 9 us behind
the barrier and 2.5 MB a us over the partial planes and the sum (`SplitKReduce`, 7 to 18 us
measured) - and serves only under eleven twelfths of the whole; K under 2048 never splits, the planes
stay within the scratch (256 KiB an SM), and a count whose last chunk would start past K is skipped.
The split arm's k offset is masked to the chunk alignment so the compiler knows what k = 0 tells it
on a whole GEMM: unmasked, the same loop ran at half the rate (gemma-3-1b's down through one chunk
304 us against 152 whole), so every earlier split lost; the whole GEMM keeps its literal-bound loop (the l
stamp through the split loop's variables ran the E4B, 12B and gemma-3-4b gates a sixth slower). Measured at 512 rows, whole against the pick with its reduce: gemma-3-1b's down (36 m tiles,
K 6912) 152 -> 78 us in four l chunks (the reference exe's GEMM at the same shape: 93), E2B's 12288-deep down 268 -> 162 in
three, E4B's 16384-deep down 398 -> 350 and gemma-2's 214 -> 182 in two; the 12B's 15360-deep down
stays whole. The group is the role's workgroups plus its chain neighbours' - q with k and v, gate with
up - because the hazard-mask rail lets independent roles co-run while every split role serializes
through the one scratch plane (`VHZ_SK`): the whole GEMM's waves count the group, and a split's units
scale by the group's size over the role's own; so k and v beside q run whole, and the split is the lone role's - wo, down, a classifier.

### A window under the s column's rows splits K under a raced knee {#vk-short-split}

The wave model splits no GEMM whose rows fall short of its column (`cnt < tc0`), so a window of 17 to 31 rows - past the
token command's peel, under the s column's 32 - ran every role whole: the deep ones (a 0.6B's wo at K 2048 and down at 3072,
which a 32-row window splits) walked their whole K on 8 to 24 workgroups, and the window read about half again a 32-row one.
Such a window takes the rule the Metal home serves (`dasllama_gpu_knee`: `split_k_on` / `split_k_ways`,
`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-split-k`) on every role, under the box's knee (`vk_split_k_tgs`): the split engages
while the role's grid, its co-running roles' included, is at most half the knee, and the chunk count doubles while the grid
times it stays at or under the knee, up to eight, each chunk whole 256-wide steps and at least one deep, the last chunk short
where K does not divide - `cm2_chunk`'s shares, so a gemma-3-1b down of K 6912 (27 steps) splits as the 32-row window's does
(`short_split_pick` in `dasllama_gpu_knee`, the one rule body both discrete homes call under their own knee, `SplitKnee.exact` false). A full column stays the wave model's, but where the caller pads its short windows to one. The knee is raced by `vk_split_knee_race` (`dasllama_vulkan_classes`, beside the cm2 classes it races): the
shared q8 rung table, 2048 deep, and five widths of models' planes, 4096 deep (`knee_short_race`), at 31 rows and at 32 in turn - a window's own, which take the tile's partial store, and a padded window's -, a step one role and then two issued together - the grid the rule sizes on counts the
co-runner, and roles that run side by side fill the card where one alone leaves it idle, so either shape alone misprices the
other's windows - their weights streamed from a ring of copies past the card's last-level cache, each step waiting for the one
before as a window's roles do, the s column whole
against its split at two, four and eight chunks through the one partial-plane scratch and the reduces, the way a window's
split roles serialize on it, priced by `knee_price` with the card's own workgroup slots as one more knee, and with `KNEE_AS_FULL`
as another: every role cut as the wave model cuts a full 32-row window (`cm2_full_pick`), into any count from two to eight. A rung counts by the part of its whole tile's
time, since in microseconds the widest sites, which no knee splits, hide what the narrow ones gain. 0 runs the window whole. The knob's default, 128, is the RTX PRO 4500's served window A/B.

**The CUDA home serves the same short-window rule over its own stamps and knee.** `cud_cm2_pick` takes `short_split_pick`
for a window under the s column's rows, under `cud_split_k_tgs` (the Vulkan knob's twin in `dasllama_gpu_knee`, a grid alone
since the one stream co-runs no roles), the partial planes within the split scratch. `cud_split_knee_race` prices the knee as
`vk_split_knee_race` does (`knee_short_race`) - the shared rung loop (`knee_rungs`) over the same q8 rung table and row counts and over
the models' widths (`KNEE_MODEL_WIDTHS`), whose grids lie between the table's and which are deeper (`KNEE_MODEL_K`), with one more knee to price, the card's own workgroup
slots, under which a short window splits as a full one of 32 rows does - the weights from the
same ring of copies past the cache, the s column whole against its split at two, four and eight ways, one role a step on the
one stream, host wall over a synced run of launches (`knee_arms_us`) - and the
fat start, the mint (`dasllama_cuda_knee_race`) and a `dasLLAMA_LLM` load run it through `cud_race_picks`, the knob landing in the runtime section as
`cud_split_k_tgs`, which `pick_cud_mul` reads for the `dasLLAMA_LLM` drivers. The cells are `test_cud_q8_cm2s_split`, `test_cud_cm2s_short_split_family` (every per-format tile row's s
column split at 31 rows) and `test_cud_short_window_pick` in `tests/test_cuda_kernels.das`.

**A card at rest is worked before a race times it.** The races of both homes read the host's wall, and a card that stood idle keeps a low
clock for the first of its work: an RTX 5060 Ti at a model's load runs four times slower for 60 to 90 ms. Where no race has timed
an arm in the last half second, the arms take turns untimed for 300 ms (`knee_burn`), and for two rounds otherwise.

**A run of the Vulkan race takes as few steps as fill 3 ms, from four to 24** (`knee_steps_of`), so the widest sites' runs are no longer than
the others'. A card that draws a desktop too hands its queue to another program for 5 to 10 ms at a time, and a short run fits
between two such turns where a long one never does: with a browser drawing on an RTX 5060 Ti, the best of seven rounds of the widest site's whole
tiles is 616 us a step in short runs and 1362 in runs of 24 steps. The ring's planes are the card's own copies of one.

**Each format has a knee of its own.** What a share of the depth costs is the format's unpacking, so one format's knee
misplaces another's: on CUDA an RTX PRO 4500 races Q8_0 to 80 and K4, K5, K6 and IQ4_XS to 512, an RTX 5060 Ti Q8_0 to 72 and those four to 224
and 256. On the first a 9B reads a window of 16 rows in 21.0 ms in IQ4_XS and in 22.8 in UD-Q5_K_XL, where Q8_0's knee takes 27.6 and
29.5 and whole multiplies 36.9 and 38.0. Q8_0's is raced with the card's other picks; `cud_mul` and `vul_mul` race another's over that
format's planes at the first load that multiplies a prompt's window by it (`cud_race_split_of`, `vul_race_split_of`), on CUDA in 1.1 seconds on
the RTX PRO 4500 and 1.3 to 2.7 on the RTX 5060 Ti, and at 32 rows alone, since those drivers pad their windows: up to 32 rows go by the knee. The box's file keeps it
(`ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file`). Planes a model multiplies by steps alone, its output table's, say so (`steps_only`)
and are not raced for. A card with no room for the race goes by Q8_0's and says so, and so does the shared engine for every format. Depth moves a knee too, and one serves every depth: Q8_0's 80 is the best of a 0.8B's windows on the
RTX PRO 4500, 3.8 ms, and a 9B's take 24.4 where a knee of 448 gives 22.2.

**The f16 feed admits q8, every kq superblock format (`kq_sb`) and the per-32 ones (`kq_block32`)** - the set the cm2 decode
callbacks cover (`ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-decode-16bit-lanes`) - and each (format, tile) pair has ONE stamped class, reached through
one dispatcher per stage (`cm2_cls_ensure`, `cm2_cls_seat`, `cm2_cls_enc`), all three keyed on the
same `(fmt, tc)` pair, so the pipeline a role ensures, the set it binds and the kernel it encodes
are one class; the per-format arm of `harness/vk_gemm_probe.das` drives the same ladders, so a
probe row times the class the driver serves. The decode GEMV keeps its quant chains, whatever the feed format.

**The served GEMM mode resolves once, at init, through one ladder.** cm2 where the device has
NV_cooperative_matrix2, else mm where it has KHR_cooperative_matrix, else sdot4; `DASLLAMA_COOPMAT`
overrides the ladder by name, and a cm2 request or force on a device without the extension lands
on mm. The width the ladder reads is the one the tier runs at (`vk_subgroup_width`): the device's
own, or `DASLLAMA_VK_SUBGROUP` (32) where that differs and the device's compute stage may pin it
(Vulkan 1.3 subgroupSizeControl, `compute_subgroup_size_pinnable`) - then every class pipeline is
built pinned (`g_gpu.sg_pin`, `create_compute_pipeline_subgroup`) and every width-keyed route
(`g_gpu.subgroup_size`: this ladder, the KHR kq tile, the h128 twin, the tower tiles) reads the
pinned width, so an RDNA device at wave64 serves as a 32-lane card does. Every coopmat mode
resolves to sdot4 on a device whose width is not 32 lanes: the coopmat tiles split a 128-thread
workgroup into four fragment owners by `gl_SubgroupID`, so a wave64 device the tier cannot pin
holds two subgroups where the tile wants four and leaves half of every output tile unwritten. The
KHR attention tiles (`FaT`, `FaBlkT`, `FaGatherT`, `QsaScoreKhr`, the chunked h128 pair) take a
subgroup as 32 consecutive local invocations - `tid / 32` the subgroup, `tid % 32` the lane their
shuffles pair - which Vulkan does not promise and every device the tier runs at 32 lanes gives. The
same resolver stamps the mode into the `.dlim` flavor configuration, so the recorded mode and the
running mode cannot drift. The four-wide decode callback is not in that
configuration: a cm2 tile names both callbacks (`coopmatLoadTensorDecode`'s tenth argument) - the
format's own `decode_v4` under the template's `DECV4` axis (every kq superblock format, `ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-decode-16bit-lanes`),
else the `DECVEC` axis's synthesized twin, where a new format starts until its `cm2:<fmt>` row
decides - and the device decides which one runs (`DASLLAMA_VK_DECVEC` and the extension at
creation); neither shapes an image byte, so the bake identity ignores it. `decvec_on` is the run's arm, on the `device ready` line.

### Class-pipeline creation is the Vulkan tier's one shader A/B seat {#vk-class-pipeline-build}

`vkd_class_pipe` is the single place a class kernel's SPIR-V becomes a pipeline, so every shader
instrument hangs there and nothing else has to know about them. The four-wide decode fallback
hangs there too: when the device carries no `VK_NV_cooperative_matrix_decode_vector`
(`decvec_on` false) the served words go through `strip_decode_vector` (the capability, the
extension and every load's `DecodeVectorFunc` operand removed, the scalar callback left to
serve), after the override and before the shader module, so a dumped or overridden blob is
always the emitted, unstripped one. The scalar arm makes a MoE prefill window about half again as
long (the 35B-A3B's 512-row window 160 ms with the twin against 237 without on the RTX 5060 Ti), and
the tier warns at device init when the driver reports no such extension. The seat
is also the in-process A/B: `vkd_pipes_rebuild` marks every class slot stale, so the next ensure
rebuilds it under whatever `decvec_on` says, which is how the `cm2:<fmt>` probe runs both arms interleaved in one process. A rebuild destroys the slot's pipeline, and the driver may give a destroyed pipeline's handle to the next pipeline built, which can be another kernel's. The census counts dispatches by handle, so `vkd_pipe_register` first moves a count it finds under the new pipeline's handle to the name of the kernel that held it.

**The dump and the keeping seam run before the override:** `DASLLAMA_VK_SPV_DUMP=<dir>` writes the
EMITTED words as `<dir>/<kernel>.spv`, `g_vkd_spv_keep` keeps the same words in `g_vkd_spv_kept` under
the kernel's name for the kernel cells, and `DASLLAMA_VK_SPV_OVERRIDE=<dir>` then serves that directory's file - a round trip (dump, edit or spirv-opt, serve back) a dump taken after the override would not give.

**A class's `set_<family>` builder serves its sets from a cache.** The set over a binding tuple
(the layout, the buffers, their sizes, their region bits) is allocated and written once and served
from `vkd_cached_set`'s table after, the tuple checked on every hit; a chain recorded on every call -
the TTS seats' submits, the Pocket frame loop's hundred sets a frame - would otherwise allocate and
write every set again on the dispatch path, and grow the descriptor pools until the model drop.
Any buffer's destruction - device or host - and the drop's pool reset empty the cache, since a
cached set may bind the buffer or hold a recycled handle. A clear orphans every cached set until
the model drop's pool reset, so between drops the descriptor pools grow by the sets rebuilt after each clear.

**Full subgroups are a whole-run arm, never a per-pipeline one.** `DASLLAMA_VK_FULLSG` on a device
that reports the feature sets `g_gpu.full_sg_on` once at device init and builds every class pipeline
with `REQUIRE_FULL_SUBGROUPS`, so an A/B compares two whole runs; plain is the default, since pinned measures slower on the mm_a gate shape.

### A class slot serves an alternate stamp where the box's race picks it {#vk-alt-stamps}

A kernel class tuned on one vendor's driver can lose on another's with nothing wrong in it: the q8 decode GEMV
(`Q8GemvT`) issues one pass of loads a subgroup, dots it, and loads the next, which a driver that issues a loop's loads
ahead on its own runs at memory speed and a driver that does not runs at one pass in flight. The class stays as it is. An
ALTERNATE is a second class with the same bindings, push struct and derived access - `[vk_dispatch(..., alt_of =
"<class>", alt_bit = N)]`, which the lens checks against the class it names - that keeps its own dispatch surface and
also joins that class's pipe slot: `vkd_class_pipe` builds the slot from the alternate's words where bit N of the served
set is on. Every site that dispatches the class then runs the alternate with no edit, since the set, the push constants
and the grid are the class's own.

**The served set is a raced box knob with a pin over it.** `vk_alt_stamps` (`dasllama_gpu_knee`, the runtime section's
`vk_alt_stamps`) is the set the box's race picked, 0 by default; `DASLLAMA_VK_ALT_STAMPS` at 0 or above replaces it
(`vk_alt_served`), and -1 leaves the box's. A changed set marks every class slot stale, as `vkd_pipes_rebuild` does, so
the next ensure builds under it; a rebuilt slot drops its old pipeline, which a command recorded before the change
still binds, so the set moves before a load and never under a driver that has recorded its steps.
`vk_alt_stamp_race` (`dasllama_vulkan_classes`, beside the classes it races; the fat
start and the mint run it through `dasllama_vulkan_races`) times each alternate against its class through the two
dispatch surfaces, every slot serving its own stamp while the arms run: the shapes the decode dispatches the class at
(`ALT_Q8_GEMV_N` wide by `ALT_Q8_GEMV_D` rows - a narrow, a model-width and two wide inputs, and a wide output), the
weights streamed from a ring of copies past the card's last-level cache, the outputs alternating, `knee_arms_us`'s rounds.
An alternate serves where its summed time is under 0.97 of the class's. The pin leaves nothing to race. The race loads
no model: a mint or a fat exe's first start on the Vulkan home holds no weights, and the shapes stand in for them. A
`dasLLAMA_LLM` load runs it with the short window's (`vk_race_picks`, from `make_vul_kit`), ahead of the kit that reads the
picks, where no race of this card is on record: the runtime section's `vk_raced_on` names the card one ran on, since the picks' own values
are the defaults on a box that never raced, and the box's file keeps them (`ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file`). A card without room for the races' planes, or with a model on it that has steps bound (`vk_picks_in_use`), says so in a
`SLOW PATH` line and runs the defaults, as it does where the picks on record are another card's. Where a
served model gains from an alternate by more than its isolated dispatch does, the race is the wrong instrument and a
device rule serves the alternate: its bits join the served set as the device comes up (`vk_alt_device_set`: the vendor's
`vk_alt_rule_bits`, and the int8 columns after their check), whatever set the box stores - on an AMD device the load-ahead
GEMV, whose isolated chain gains on the Radeon 760M no more than the race's own spread where a served decode gains more.

**A class may opt out of the tier's subgroup pin.** `subgroup = "own"` on `[vk_dispatch]` builds that class's pipeline
with no required subgroup size and specializes its workgroup width (the kernel's `local_size_x_id = 0`, which the lens
requires) to `vkd_own_wg_x`: the declared width times the device's own subgroup width over the pinned one, so a workgroup
holds as many subgroups as the pinned one held and the grid the class's sites compute stands. Where the tier pins nothing,
or the device runs no workgroup that wide, the class builds at the tier's width like any other. The pin exists for the
coopmat tiles, which own four 32-lane fragments a workgroup; a row kernel that reduces inside one subgroup has no such
tie, and on a 64-lane device the load-ahead GEMV is faster at the device's own width than at the pinned 32.

**The KHR window tile's alternate rotates its K walk** (`KqCm2BatchT.khr_walk` under the template constant `KROT`, one
`<format>_batch_khr_rot_cls` beside every format's `<format>_batch_khr_cls`, bit `VK_ALT_KHR_ROT`). The device planes keep a
weight row's quants K bytes from the next row's, so at a K that is a multiple of 2048 the same column of every row sits a
whole power of two apart; the tiles of a dispatch all walk K from its first column, every one reading that column of its own
128 rows at once, and on a device whose caches such reads collide in the tile runs at a fraction of its rate (the Radeon
8060S: a GEMM at K 4096 costs far more than the same GEMM at K 3840). The alternate starts each tile's walk `KROT` (two)
32-wide steps a weight tile further into K and wraps, so the tiles of a dispatch read different columns and each element's
sum is the class's over the same terms in another order. The start is keyed on the weight tile alone: the token tiles of one
weight-row group stay in step and share its bytes. The tile counts from its plane's first block, the region's base
included, so the regions of an expert schedule - each expert a few tiles of its own - start apart as the tiles of one dense
plane do; counted inside its region every expert's first tile would start at the same column. The alternate's subgroups
also skip the multiply-add rounds and the fragment stores of a 32-token group that holds no row (the barriers stay every
thread's): in mm mode a short expert piece is an edge tile of the 128-token step, three of its four token groups empty, and
a routed window is mostly such pieces. A 64-row tile and a tile staging two blocks a step do not move the
effect; rows stored off a power of two would, at the price of a second plane layout every reader kernel has to know. The
race times the q8 stamp at `ALT_KHR_N` by `ALT_KHR_D` - K 2048 under 2048 and 8192 rows - at `ALT_KHR_ROWS` rows, the
weights a ring of copies past the cache. Both rungs sit on K 2048 because a device may collide there alone (the 760M: the
rotated tile is the faster one at K 2048 and at no other K, where the 8060S gains at
every multiple of 2048), and rungs off it would vote the alternate down by their count. The bit carries every format's
stamp: the walk is the template's, the formats differ in the weight decode alone.

**The window's deltanet scan has its alternate in the same set** (bit `VK_ALT_DN_TOKEN`), a second stamp at one site
and not a slot's: the per-token scan (`dn_scan_cls`) in place of the chunked one (`dn_scan_chunk_cls`), which
`vk_dn_chunk_wanted` reads where the window binds and dispatches its scan. The chunked form trades the per-token
recurrence for sixteen-token products on the cooperative tiles, which pays on a device whose tiles outrun its scalar
lanes and loses on one where they do not (the 8060S and the 760M: a 512-row scan a token at a time takes under half
the chunked scan's time). The race times both stamps at one recurrent site (`ALT_DN_ROWS` rows, `ALT_DN_KEY_HEADS` key heads over
`ALT_DN_VALUE_HEADS` value heads of `ALT_DN_HEAD`), each arm's dispatches advancing the state the one before left, and
the scan's ratio there is the served window's: a scan reads its own rows and state and shares nothing with the tiles
around it.

**The routed block's int8 columns are four bits of the same set under a second device rule** (`VK_ALT_MMQ_GU_M`,
`VK_ALT_MMQ_GU_S`, `VK_ALT_MMQ_DN_M`, `VK_ALT_MMQ_DN_S`): a bit moves one column of the routed block from its f16 tile to
the int8 tile, a second class at the site and not a slot's alternate, since it binds the int8 feed in place of the f16
image. `vk_alt_stamp_race` sets them by `vk_alt_mmq_by_vendor` on a device in mm mode that passes `vk_mmq_device_ok`; the
tiles, the check and the rule's measurements are `ARCHITECTURE_GPU_VULKAN_KHR.md#khr-int8-tiles`.

**The KHR flash stamps' tile-first alternates are bit `VK_ALT_FA_TFIRST`** (`vk_alt_fa_by_vendor`, an AMD device, no race):
`ARCHITECTURE_GPU_SHARED_ATTN.md#flash-attn-tile`.

**The decode's residual GEMV has a rotated alternate** (`Q8GemvArT` under `KROT`, `q8_gemv_ar_rot_cls`, bit
`VK_ALT_Q8_AR_ROT`): a subgroup is a row, and every row of a dispatch walks K from its first pass, so at a K that is a
multiple of 2048 the rows read columns a power of two apart at once - the collision of the KHR window tile, on a decode row.
The alternate starts row r's whole passes r passes into K and wraps; the guarded tail follows as it does in the class, and a
row's sum is the class's over the same terms in another order, so the one-row command and the N-row command agree within
the float bar and not bit for bit where the bit serves. On the 8060S the gemma-4-E2B's down step (1536 rows of K 6144) reads
half the bytes of its gate and up step in the same time, and with the alternate the decode is about a fifth faster;
on the 760M it gains a few percent. An AMD device serves it by the GEMV's device rule, with no race.

**The decode's alternate is the q8 GEMV's load-ahead form** (`Q8GemvAheadT`, `q8_gemv_ahead_cls`, bit
`VK_ALT_Q8_GEMV`): steps of four whole passes, then one of two, whose loads all issue ahead of their dots, then
`Q8GemvT`'s guarded passes for the row's end. Each lane's sum is `Q8GemvT`'s term for term, so at one subgroup width the
two stamps' rows are equal bit for bit; across widths the lanes partition the row differently and the rows agree within
the float bar. A step of clamped loads over one loop measured slower than the ladder at 64 lanes (the passes past a short
row's end are loads the ladder does not issue), and an unrolled loop takes literal bounds, so the two steps are two
loops. The cells are `test_vkd_q8_gemv_ahead` and `test_vkd_q8_gemv_ar_rot` (`tests/test_vulkan_kernels.das`), `test_vk_own_wg_x` and
`test_vk_alt_gemv_by_vendor` (`tests/test_gpu_serving_declines.das`), and
`test_the_vulkan_alt_race_sets_the_served_stamps` and `test_the_dn_token_bit_moves_the_scan`
(`tests/test_fat_start.das`).

### The MoE expert batch arm rides the cm2 tiles through a device-side f16 gather {#cm2-expert-chain}

The streamed expert layers' FFN batch arm takes the window's f32 activation rows themselves - one per
position - plus the combine's slot map, and does the gather on the device: one workgroup per (position, slot) grid entry scatters
its position's row as f16 into the entry's bucket row, the inverse walk of the combine over the
same map. Gate and up then run the cm2 decode-in-load tiles over that f16 image, the act writes
the hidden plane as f16, and down runs the cm2 tiles again - the resident dense chain's
`pf_gemm_enc` feed, over the window's region records. The engine asks the
tier per layer (`moe_gpu_ffn_xf_ok`): the answer is yes only in cm2 mode on a coopmat2 device,
for a gate/up/down triple whose every format the f16 feed admits (`ARCHITECTURE_GPU_VULKAN_GEMM.md#cm2-tile-pick-and-default`), with the window
inside the x plane's cap - and on yes the device's share of the layer costs the CPU the routing alone. The arm is the combined (`npos > 0`) form only: the
combine is what makes the device-side gather pay, since neither the gathered image nor the bucket rows cross PCIe. Streamed groups take the same arm after the slot bind.
