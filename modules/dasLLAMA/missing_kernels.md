# Missing kernels

Kernels a driver would use and does not have, by platform. What runs in their place gives the same answers slower. A driver
under `modules/dasLLAMA_LLM` says so at load in a `SLOW PATH` line, but for four: the store in two launches, a round's
deltanets one stream at a time, a picture's padded heads, and a shared expert's gate and up in two launches. Weight formats a platform does not multiply
at all are in `followup_formats_and_models.md`; kernel forms that were tried and lost are in `refuted_ideas.md`.

# Attention over the cache

The cache keeps keys and values as f16, q8_0, tq4 or nvfp4; "all" is the four of them. The table is the `qwen35` family's:
heads of 256 values, with a gate on the output.

| What a fused kernel does | CUDA | Vulkan | Metal |
|---|---|---|---|
| Reads a prompt's keys in place | f16 | all | all |
| Reads one stream's keys once for all rows of its draft round | f16 | f16 | all |
| Walks many keys for one stream's step | f16 | f16 | f16 |
| Norms, rotates and stores a step's keys and values in one launch | f16 | f16 | f16 |

**What runs instead.**

- A prompt on CUDA: `kv_q8_shadow_cls` and its twins unpack a stream's whole cache to halves ahead of every window, and the
  f16 tile reads that.
- A step or a round: each row walks the keys by itself (`da_attn_q8_cls` and its twins, on Metal the `MetalSqAttnDW` ones).
  A q8_0 block is 34 bytes with its scale first, so every four quants are put together from two words.
- The store: two launches. On CUDA and Vulkan the first norms and rotates and the second packs the blocks; on Metal the first
  norms, and the second rotates and packs. tq4 takes one more after the attention, to turn the
  output back.

**What each kernel lacks.**

- CUDA, a prompt: `FaMmaCuT` loads f16 rows (`stage_keys`) and has no loader for q8_0 or tq4. Its nvfp4 stamps (`KFP4`)
  serve indexer layers alone and round the query to FP4, which only a model trained for an nvfp4 cache takes.
- CUDA and Vulkan, a step and a round: `CuFaKhrDecH256` and `FaKhrDecH256` are stamps of `FaT`'s KHR arm, which loads f16
  rows; `FaT` decodes blocks (`KVCODEC`) in its cm2 arm alone.
- Vulkan's own tile over blocks, `FaBlkT`, serves prompts and has no decode form. CUDA cannot stamp it as it is: it takes the
  cache's format from a specialization constant (`FA_KV_CODEC`), which `modules/dasCUDA` does not have, and counts blocks in
  32 bits.
- Metal, a step: `metal_sq_attn_tile_pk`, which takes eight queries at a time, reads f16 rows.

**There, and not called.** Metal's kernel that reads the keys once for a round (`metal_sq_attn_all` and its twins) runs where
one stream drafts. In a round of several streams the rows go eight queries at a time over f16, and one by one over the other
formats. It is a kernel of the matrix unit: on a GPU without one the rows of every round go that way.

# Deltanets in a round of several streams

CUDA and Vulkan have no kernel that takes several rows of several streams through a deltanet in one launch: `scan_round`
launches once a stream. On CUDA outside Windows the launches run side by side, a queue a stream. Metal's takes them together.

# Weights

The names are `KqFmt` members.

| Kernel | Has none | What runs instead |
|---|---|---|
| CUDA, a step of five rows and more on the tensor cores (`CudHas.cores`) | `q51` `k3` `iq3s` `iq3xxs` `k2` `iq2s` `iq2xs` `iq2xxs` `iq4nl32` `q4032` `q5032` `q20` `q10` `iq1s` `iq1m` `tq2` `tq1` | every eight rows read all the weights again; nothing is drafted past four streams, or past two behind a block drafter |
| CUDA, a prompt's window on the int8 tensor cores (`CudHas.bytes`) | `k5` `k6` `k3` `iq3s` `iq3s4` `iq3xxs` `k2` `iq2s` `iq2xs` `iq2xxs` `q20` `q10` `iq1s` `iq1m` `tq2` `tq1` | the weights are unpacked to halves |
| Metal, a step of three rows and up on the matrix unit (`KernelRole.matrix8`) | every format but `q8` `k4` `k6` `iq4xs` and the MLX ones | walks of the weights, eight-row tiles, or a tile of a prompt's where the box's race has it so |
| Metal with no matrix unit, a step of three rows and up for well under as many steps (`KernelRole.plain8`) | every format but `q8` | walks that read the weights once, or a pass a row or a tile of a prompt's where the box's race has it so. Each row costs near a step, one stream alone drafts, and three tokens at most - but where the race crowned the walk over halves (`kq_rows_half_<fmt>`), as it did for K4 on an M1 Max, whose eight rows cost 2.8 steps, or the tile for eight rows (`kq_window8_<fmt>`) |
| Metal below macOS 26 with no matrix unit, any multiply by half floats (`BoxPicks.half_tiles`) | all: a picture tower's half floats, and any weights behind a block drafter's join | nothing: a tower and a block drafter are refused at load. A prompt's weights are decoded as they are read, not unpacked first |
| Metal, the fused kernels of one stream's step (`metal_fuses`) | `q51` `iq3s` `iq3xxs` `iq2s` `iq2xs` `iq2xxs` `iq4nl32` `q4032` `q5032` `mlx6b` `q20` `q10` `iq1s` `iq1m` `tq2` `tq1` | norm, multiply and sum are a launch each |
| Metal, the same for two rows of a step or a round (`metal_fused_rows`) | every format but the MLX ones of 4 and 8 bits | norm, multiply and sum are a launch each |
| Metal, one row's gate and up in one launch with no norm in it (`KernelRole.row_gate`) | every format but `q8` | a launch for each, and one for what joins them |

**There, and not called.** `MetalRows8Q8P`, `MetalRows8K4P` and `MetalRows8K6P` multiply eight rows on a matrix unit that holds pairs of
values where the M5's holds fours. The engine of `modules/dasLLAMA` finds such a unit by a probe; the drivers under
`modules/dasLLAMA_LLM` do not ask. `DASLLAMA_METAL_TENSOR=0` on an M5 does not show them: the probe turns them down there.

# Routed experts on Metal

| What a kernel does | Has none | What runs instead |
|---|---|---|
| Multiplies by experts that have a factor each, as an NVFP4 file's do | every format | nothing: the file is refused |
| Takes rows through their experts at all | `mlx6b` | nothing: the file is refused |
| Takes a step's rows through their experts' gate and up in one launch (`KernelRole.expert_gate`) | every format but `iq4xs` `iq3s` `mlx4b` `mlx8b` | a launch for each, and one for what joins them |
| Sums what a step's rows get of their experts' down with the shared expert's (`KernelRole.expert_down`) | every format but `iq4xs` `iq4nl32` `mlx4b` `mlx8b` | a launch for each, and one for the sum |
| Reads an expert's down weights once for two rows of a step (`KernelRole.expert_pairs`) | every format but `mlx4b` | each row reads its own |
| Leaves out the experts of a round's last rows, by a count the GPU finds (`KernelRole.expert_gate_kept`) | every format but `mlx4b` | every draft's experts are read, however unsure the drafter is of it |
| Takes the rows past an expert's whole 128s in one tile (`KernelRole.expert_rest`) | `q8` | tiles of 32 rows |

# Pictures

No GPU home has an attention kernel for a picture encoder's heads of 72 values. They are padded and run through a wider
one: 96 values on Metal, 128 on CUDA and Vulkan.

# CPU

An nvfp4 cache has plain loops alone. f16, q8_0 and tq4 have fast kernels, and tq4 is as small as nvfp4.

Routed experts in Q8_0: the multiply of many rows by one expert is there (`g_mm_q8q8_batch`), but not the loop that hands a list of
experts, each with its rows, to the job threads in one round; every other format has it (`batch_groupn`). A prompt's rows go through
the list kernel that takes one row an expert, each by itself, so an expert's weights are read once a row.
