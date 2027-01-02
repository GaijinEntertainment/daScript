# dasLLAMA Architecture - the kernel race and bench instruments

Companion to `ARCHITECTURE_MEASUREMENT.md`; a section is cited by its anchor. This
document carries the instruments that time a kernel away from the
served graph and the conditions their verdict holds under: what makes an isolated race predict
the graph it imitates, how the gemv earns a second tune seat, how the row-major families race
on their one streamed shape, how the 16-bit rows families race at the served shape, which
families a tuner races at all, and the fixture the CPU kernel bench times on. It also carries the
vocabulary of the timing-race checklist. The rig that
produces recorded numbers, the tune gate, the Vulkan GEMM probe's axes and the instrumentation
rails stay in `ARCHITECTURE_MEASUREMENT.md`.

### The timing-race vocabulary {#timing-race-vocabulary}

`REVIEW_GPU_RACE.md` reviews code that times kernels to rank them. A hazard between serving
dispatches - a data race - is not its subject. Its terms:

- **Race** - two candidates for one computation, timed in one process, either of which the run
  could adopt.
- **Knockout** - a timing that skips a stage to measure that stage's cost. A run of the serving
  code under a stage-drop knob - a knob whose runs do not serve correct output - is a knockout:
  the branch that reads the knob and drops the stage is arm code, whoever sets the knob, and the
  stage it drops stays serving code, reviewed as such.
- **Overhead measurement** - one chain timed with and without an interposed stage (a timestamp,
  a barrier, a flush) to measure that stage. It is not a race.
- **Timing arm** (arm) - one timed run of a race, a knockout or an overhead measurement: code
  that dispatches a kernel to measure it rather than to serve a call. A same-build knob A/B -
  two runs of the serving code under an environment override, both serving correct output - is
  not an arm; its knob is serving code, reviewed under `REVIEW_OVERRIDES.md`, a tower's knob under
  `REVIEW_TOWER.md` too.
- **Chain** - the dispatches an arm times.
- **Ranking input** - a value a ranking's selection reads: a shape dimension (a head width, a
  batch width, a row count, a lane split, a tile's own width, the workgroups one row dispatches
  relative to the device's compute-unit count), a layer kind (dense, MoE, per-layer-embedding),
  or a device or driver feature (an extension, a subgroup size, the decode path the driver runs).
- **Decided ranking** - an arm's ranking is decided while a checked-in document or a committed box
  profile records the arm's figure or names the arm as the shipped form, and always where the
  race's winner is a crown, a verdict each box's tune sidecar records. Decided is a state of the
  tree; a diff decides a ranking when it adds that record.
- **A/B lab** - a timing script that picks between spellings of one compute.
- **Live arm** - an arm that is undecided, dispatches the shipped kernel class's generated source,
  is a knockout whose stage-drop constant or knob sits in a shipped class or a lab, is a
  retained-reference arm, or is a kernel variant the shipped code picks between at run time.
- **Retained-reference arm** - an arm ledgered as a retained reference: in
  `ARCHITECTURE_GPU_RACE_SHAPES.md#tensor-gemm-shapes-that-measured-out-m5` for Metal, in the
  Vulkan arm ledger for Vulkan.
- **Vulkan arm ledger** - the GEMM probe's arms in
  `ARCHITECTURE_MEASUREMENT_VK_GEMM_PROBE.md#vk-gemm-probe`, the decode rulers' in
  `ARCHITECTURE_MEASUREMENT.md#one-benchmark-rig`.

### An isolated kernel race is only as good as the graph it imitates {#kernel-race-fidelity}

A kernel A/B race times two spellings of one compute on a synthetic fixture. Its winner is
minted as a crown - the family's name in the box sidecar's `runtime.metal_tensor` set, which
makes every later run on that box serve the twin in place of the base kernel; a family whose twin
lost stands there behind a minus, `-<family>`, so a list older than a race reads as not raced, never as lost
(`metal_tensor_raced`; a family of `modules/dasLLAMA_LLM` runs such a race as it loads and keeps it there)
(`metal_tensor_crowned`, `dasllama/dasllama_common.das`; `DASLLAMA_METAL_TENSOR=0` leaves the set
unapplied, so a run reads as a GPU without the tensor lane would). Three conditions decide whether its
winner is the winner the served graph would pick, and a race missing any of them mints a wrong
crown:

- **Overlap.** The served graph's consecutive GEMVs write DIFFERENT output buffers, so the
  scheduler overlaps them. A race chaining every dispatch through one output buffer serializes
  on the write-after-write hazard; on the iq2xxs f4-slab twin that one difference reads +9% for
  an arm the served graph rejects at -8.6%.
- **A warmed clock.** An Apple GPU's clock governor ramps under load, and `race_pair_ms` runs
  base-then-twin per round, so the first side pays the ramp the second rides. About 150 ms of
  GPU work before the first timed round removes the bias; back-to-back dispatches inside each
  timed encoder hold the clock there. A sparse invocation without the burn reads idle-clock
  times and can flip a verdict outright.
- **A real site shape.** The race sizes its operands at a real model shape. A slab small enough
  to sit in cache ranks the kernels by an effect production never sees, and the race then picks
  the slower kernel.

The row kernels' rows and races in `benchmarks/ew/bench_metal_gk_rows.das` hold one output across
each arm's chain. The residual step's and the gemma-4 MoE tail's races (`ar_race`, `g4_tail_race`)
and the step, combine and seam races (`g4_slot_race`, `comb_slot_race`, `seam_lane_race`) update
the stream rows in place or rewrite one combined row, and every dispatch reads or overwrites its own
last write: the chain production runs, where each layer's residual step reads the stream the step
before it wrote. The select race (`select_ds_race`) and the side rows' projection
(`ple_proj_race`) rewrite one output a dispatch: a decode step's select and projection each feed a
stage that reads their output, so production runs them as a dependent chain too.
A step's races (`race_step_tiles`) give each multiply of a set a place of its own and every set the places of the set before it,
behind the fence a step has between its layers.
A race of a model's whole step (`race_fused`) sends the driver's own passes, each side with the fences it has when it serves.

The operands stand against each box's last-level cache: the M5 Max's SLC is 48 MB (Apple's
figure), the RTX PRO 4500 Blackwell's L2 64 MiB (the CUDA driver's
`CU_DEVICE_ATTRIBUTE_L2_CACHE_SIZE`; `nvidia-smi -q` does not print it). The side rows' projection
at the E2B shape (35 x 256 rows of 1536) streams 55 MB of f32 rows or 27.5 MB of bf16 words - both
inside the pod's L2, the bf16 words inside the SLC - so its f32-against-bf16 rows also run over a
ring of eight weight copies (`PLE_RING`: 440 MB and 220 MB), dispatch i reading copy i mod 8, in
both the bench and `harness/vk_gk_rows_probe.das`. One buffer hides the bf16 words' lead the ring
shows: the pod reads 34.13 against 34.79 us at one column on one buffer, 45.59 against 69.61 over
the ring (the provenance and the rows: `ARCHITECTURE_GPU_SHARED_READINGS.md#gpu-shared-readings`).
The step and combine races' down rows (46 MB at the gemma-4 window, 33.5 MB at the 512-row reduce) are an activation the down GEMM writes just
before the step reads it, so production reads them as warm as the race does, and they take no ring;
every other race streams activations of a few MB.

A race stamp - a dispatched class under `benchmarks/`, `harness/` or `performance/` whose `//!` names the shipped stamp it
times - stamps that stamp's template and moves one constant, the one the race picks; a second difference times a kernel
that never ships. `REVIEW.das`'s `check_bench_stamps` holds each to that (the constants a class chain sets or declares,
the nearest winning), and licenses no names; a probe stamp naming no shipped stamp - another form on purpose - is outside it.

A race arm owns a transient command queue for its timed pairs and releases it before returning -
the one exception to the family's shared device and queue (`ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle`) - so
the tune-time race never queues behind served work.

Even a race meeting all three can be structurally blind. `kq_gemv_iq2xxs_f4` is the standing
case: every isolated regime crowns the twin and the served decode graph loses 8.6% with it,
because the effect is mixed-stream occupancy - it exists only when the GEMV runs beside the
rest of the token step. That crown is therefore NOT auto-raced. It is minted on the real shapes
by `harness/tune_kernels.das`'s serving confirm (its `benches` list keeps `dot_q8q8_laneq4x4`
last, since that bench pins one matmul backend for the rest of the process - `harness/REVIEW.das`'s
`check_last_bench_row` holds the order, licensing no names): two temporary manifests differing only in
`runtime.metal_tensor` membership, each served to
`benchmarks/lcpp_bench.das --ngl 99 -p 32 -n 128 -r 3` under
`DAS_TUNE_MANIFEST`, the tg128 line the verdict. Both arms carry an EMPTY `kernels` section, so
they stamp identical fallbacks and the tg delta isolates the crown under test. The margin is
`CONFIRM_TG_MARGIN` = 1.005 over the mean of the run's three timed reps - the `tg128:` line the
bench prints: the crown's serving win where it wins is +0.6% (m5) and its serving loss where it
loses is -8.6% (m4), so the margin only has to clear run noise, and a spuriously minted crown
costs a re-mint rather than a board row. No IQ2_XXS vehicle on the box
means no crown - the base kernel is the safe side - and the run says so with a provisioning
hint.

The per-format isolated rig is `benchmarks/matmul/bench_metal_kq_race.das`: synthetic planes,
no model, no tuner, every arm gated against a CPU plane-dequant oracle before it is timed, and
`--burn-ms` (default 150) spent on GPU work before each cell's first timed round. Its cells
chain every dispatch through ONE shared output buffer on purpose - the serialized regime is
the instrument's probe shape, imitating the reference tool it is compared against - and its
numbers reach the engine only through a human porting decision, never a minted crown.

Four races share an output across their dispatches because the served graph does. The device
attention pair's race (`race_attn_dev`, `dasllama_metal_prefill`) runs the pair's QK, its
softmax and its AV over ONE score slab: the slab is the chain's own operand, and a layer's
three dispatches serialize on it in the served window too; the pair's arm of
`harness/flash_split_race.das` and `harness/tiny_window_race.das` times the same chain over one
slab, as their baseline, and `harness/flash_sg_race.das` the staged trio's over one slab and its stats. `harness/dn_scan_race.das` walks one
state plane and one output plane through every timed dispatch, as the served scan does - a
recurrent layer's walk reads the state the layer before it in the window left in the same
buffer.

### The gemv takes its own tune seat {#gemv-seat}

A kq family's manifest entry is its tile-best row, and the gemv gets a SECOND entry when a
different row serves the streamed decode better. Only same-mr rows can differ, because the
layout companion pins the plane's interleave; of those the two best by tile time race, the
winner takes the gemv only by the margin over the tile winner's own gemv, and the incumbent
keeps a tie. Every family's perm grid therefore carries a 256-wide `mr = 16` alternate beside
its 512-wide tile crown. The seat is decided at the engine's decode shape - a DRAM-bound plane
streamed by every lane through the engine's own splitter - because the engine's row length moves
the answer (k3 on Granite Rapids: the 256 seat wins at n=2048 and loses at 14336 -
`benchmarks/matmul/kq_kernel_bench.das`, tune mode, seats pinned, d=32768). The seat fixture is
a 512-row build at the ffn width tiled 320 times, past the largest L3 a socket lends a slice of,
and the seat takes the MEDIAN of seven rounds, which discards a round that finds the plane in
L3. In normal mode `daslib/tune` stamps a companion from its own manifest entry when one exists
and is a perm this box can run, else from the tile's.

### The row-major families race on the streamed shape alone {#rm-family-race}

The twenty-six `<fmt>q8_rm_gemv_gen` families (the one-copy rare rail's GEMVs over the device
planes, `ARCHITECTURE_GPU_VULKAN_STREAM.md`) have one serving regime: an expert's rows read once
from DRAM by every lane. So `gen_tune_probe` races each on one streamed fixture - the rail's
width, a stack past the cache - best-of `ROUNDS`, no screen, no hot shape and no seat of its
own; the four-token tile follows the crown as a companion. The fixture is the family's own
planes in the layout the rail reads: the generator fixture's disk-order planes on a Model shell,
gathered by the engine's own gather (`layout_gather_dispatch` under `disk`, as the host twin's
cells gather theirs) - a superblock format's decoded scale rows, the per-32 (the affine
members' among them) and mx4 planes as they lie on disk, the q8 scales narrowed to binary16. Before any number the family's reference
row - the device-plane scalar decode, the registry's first row - is held to the generator
fixture's own scalar oracle over the token row (a wrong gather or a wrong reference decode fails
here, not in every perm at once; the q8 oracle sums over the narrowed scales the rows read),
and every perm to the reference row, at the kq race's bar
(`kq_tol`, `close_tol` of the row's largest magnitude), the per-32 and mx4 rows at the per-32
tile race's (`b32_tol`, `close_to_b32_ref`'s), since they fold the block scale in float; a miss
rejects the family and the scope completes on the reference body, and every report row carries
its row's largest miss and the bound. The crown is the
fastest stamped perm whose witness companion (`<fmt>q8_rm_witness_gen`, stamped from
`rm_witness_template`) says it stamped - a declined perm's clone runs the reference row and
would otherwise win or lose on noise. The reference row takes the crown only by the win margin:
the streamed rows tie at the DRAM ceiling, and a stamped perm brings the four-token tile
companion the reference row lacks. The sticky margin keeps the incumbent only while it stamped
too, and the transcript says so when it did not. The TEST gate walks the same families on two
shapes a format and names every perm without a witness row as a desync;
`tests/test_kernel_backend.das` holds the same lockstep without a model over the formats
`kq_family_fmts` reports with rm rows - every one but q8 (its rows ride their own registry) -
each carrying one witness row per perm, keyed alike, the reference row first.

### The 16-bit rows families race at the served shape {#x16-served-race}

The 16-bit rows families (`k4x16_rows_gen` with its Q5_K and Q6_K twins, and `q8x16_rows_gen`)
race through their batch entries (`kqx16_batch_with`, `q8x16_batch_with`) on the team, at a
conformer tower's shapes and a ten-second clip's 128 tokens: each K-quant family on the block's
two FFN GEMMs (4096 wide by 1024 rows, 1024 by 4096), q8 on its pointwise and output GEMMs (1024
by 2048, 1024 by 1024). A seat's sample is
that pair of calls, repeated to fill a 40 ms window; the seats take turns for `ROUNDS` rounds and
the best round decides. The batch entry is in the race because it is in the cost: the image it
widens, the row scratch of a dispatch slot and the lanes' share of the cache all move with the
seat, so the bare kernel's order of seats on one thread is not the batch call's.

The fallback keeps the seat inside the win margin, the incumbent after that
(`x16_crown`). Every stamped seat is held to its fixture's oracle before any is timed: a K-quant
family within the kq families' bar, q8 within the same bar over the fixture's magnitude, because its lanes
group a block their own way. On a target where no seat stamps - every native one - the families
race nothing and write nothing.

### A family with no seat races nothing {#seated-families}

The tuner races a family only where its registry holds a row beside the reference (`seated`,
`harness/gen_tune_probe.das`). A grid built for the running box always does. A build for a class -
a cross triple's, or `DAS_JIT_BASELINE`'s - stamps only the rows the class can run, so under `wasm-simd128`
every family gated on NEON or AVX is a one-row registry: the walk leaves it out of the plan, the
TEST gate and the sidecar. The q8 confirm pass, which spawns child compiles, goes with the q8
family, so a mint inside a cross artifact starts no process.

### The CPU kernel bench's fixture conditions {#cpu-kernel-bench-fixture}

`benchmarks/matmul/kq_kernel_bench.das` times raw kernels on synthetic planes, and three
fixture properties decide whether its numbers mean anything. Every plane of one format lives in
ONE arena at fixed offsets, staggered so no two starts share their low 12 address bits: the heap
places separate arrays at run-dependent relative addresses, and planes that alias in the L1/L2
set logic make a run's time depend on where the heap put them. Scale planes are filled with a
byte that is a normal number in every scale form, never random bytes, because denormal math runs
orders of magnitude slower. Each row is warmed before it is timed - three unmeasured rounds
solo, six dispatches per row on the team arm - because a core ramps over several rounds and one
warm call is not enough. The q8 row exists in two flavors: f32 group scales (the engine's own
quantization) and `q8s16` over binary16 scales - the wscale_f16 rail a GGUF q8_0 tensor runs,
and the like-for-like row against the reference's q8_0.
Provenance for every figure in this section: `benchmarks/matmul/kq_kernel_bench.das` under
`DAS_TUNE_MODE=tune`, one thread, its default `--fmt` / `-n` / `-d` shape.
