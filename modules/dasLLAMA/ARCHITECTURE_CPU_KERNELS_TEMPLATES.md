# dasLLAMA architecture - the CPU kernel templates

Companion of `ARCHITECTURE_CPU_KERNELS.md` (contract: `../../ARCHITECTURE_COMMON.md`); each section is cited by
the code that embodies it. This document carries the files that hold the bodies a CPU `[tune]` family stamps,
how a stamp turns a template into a kernel, the per-format ladder that fails an unnamed format's stamp, and the
nibble levels a stamped kernel reads.

## File charters {#template-file-charters}

Each file holds `def template` bodies and the generic helpers they call. None holds a `[tune]` row: the families,
their reference stubs and their dispatch live in the `dasllama_math_gen*.das` files
(`ARCHITECTURE_ENGINE_FORMATS.md`, their charter; the f32 GEMM family in `dasllama_math.das`).

- `dasllama_gemm_tile_f32.das` - the f32 GEMM tile (`f32_tile`), the f32 family's tile, row, rows and columns
  templates, and the half-convert answer (`half_converts_template`).
- `dasllama_gemm_rows_x16.das` - the 16-bit rows kernels over a widened activation image: the Q4_K, Q5_K, Q6_K and
  q8 rows templates.
- `dasllama_gemm_rows_rm.das` - the row-major body of q8, the per-32, MXFP4 and affine planes (`rm_rows`), the
  low-bit plane GEMV (`rm_plane_rows`), their templates and the witness every row-major and 16-bit rows family stamps.
- `dasllama_gemm_rows_sb.das` - the row-major body of the superblock formats (`sb_rows`) and the superblock
  decode helpers the tiles share: grid entries, signs, sub-scales, trits, the tables (`sb_tables`).
- `dasllama_gemm_tile_grp.das` - the grouped-plane walk of q8, MXFP4 and the per-32 grouped formats
  (`grp_tile`, `grp_gemv`), their tile, GEMV, bias, k-group and layout templates; the layout template is also
  the f32 tile's rows.
- `dasllama_gemm_tile_sb.das` - the superblock tile and GEMV over grouped planes (`tsb_tile`, `tsb_gemv`), the
  grid formats' GEMV forms and symbol lattice, the 1-bit panel decode, and their templates.
- `dasllama_gemm_panel_bf16.das` - the bf16 panel the matrix-unit tile reads: the superblock and q8 decodes
  (`amx_kq_panel`, `amx_q8_panel`) and their templates.
- `dasllama_gemm_tile_amx.das` - the matrix-unit bf16 tile (`amx_bf16_tile`) and its float fallback
  (`bf16_plain_tile`), the bf16-weight tile template, and the config, witness and token-step templates.

## Mechanisms

### A `[tune]` family stamps a `def template` {#template-stamp}

A family's `tune(src = "<template>")` row and each `tune_companion(fn = "<stub>", src = "<template>")` name a
`def template`. The stamp replaces the stub's body with the template's: the parameters the stub shares keep their
names, and each parameter past them takes the perm's value of the same name, or the value `bind = "fmt=<fmt>"`
gives it, or its default. A perm argument no template parameter names is part of the perm's suffix alone. One
template body serves every format of a shape: the family binds `fmt`, a constant every branch of the body
tests, so each stamp keeps its own format's arms. A stamp happens under the LLVM JIT and under dasAsm's, which stamps for the features it has encodings for (`daslib/ARCHITECTURE_CPU_CLASSES.md`, repo root); on every other tier, and for a perm whose `requires=` the target
fails, the stub keeps its reference body, and its witness companion answers false (`kq_witness_of`). A
template body is ordinary source: an edit to it moves the stamped function's hash like any other edit.

### A kernel body is an always-inline generic without checks {#template-kernel-body}

The helpers a template calls are generics, so each stamped function instantiates its own copy in its own
module, with its perm's numbers folded in - the split-module JIT inlines within one partition only
(`ARCHITECTURE_CPU_KERNELS.md#jit-partition-inlining`). Each carries `hint(alwaysinline)`: the JIT fails the
compile of a stamped kernel that still makes a call, so a helper that did not inline is an error, not a slow
kernel. In a fat build each class clone's always-inline helpers compile again for that clone's class. Every
helper carries `[unsafe_deref]` and `hint(unsafe_range_check)` as well. One that reads memory has its pointers
and offsets from planes the loader sized, and a null or bounds check would sit inside the dot's loop; one that
reads none carries them because the compiler's own inliner splices a helper only into a caller with the same
two marks: a splice across a difference would add checks to the body or drop them. dasAsm has no other inliner.

### A per-format ladder's last arm fails an unnamed format's stamp {#template-format-ladder}

A helper that returns a per-format number - a plane stride, a level table, a block's bytes - tests the bound `fmt`
once a member it serves, and its last arm calls `kq_ladder_unnamed` (`dasllama_kqformat.das`). The stamp binds
`fmt` to one `KqFmt`, so every test folds: a named member's arm leaves its value and the call is dead. A member
no arm names keeps the call, and the JIT fails the compile of a stamped kernel that still makes a call
(`#template-kernel-body`), so the stamp fails instead of reading another member's number. Called at run time,
`kq_ladder_unnamed` panics with the member's name. The strides the arms return are the format home's named
constants (`K4_QSB`, `IQ3S_SSB`, ...), never literals.

### A stamped kernel reads a nibble format's levels from one helper {#template-nibble-levels}

`rm_levels16` (`dasllama_gemm_rows_rm.das`) is the sixteen levels a stamped kernel shuffles a nibble format's codes
through, as one `byte16` constant a stamp folds: Q4_0's q - 8 (q4032's too), the IQ4_NL codebook (IQ4_XS's and
iq4nl32's), MXFP4's and NVFP4's doubled e2m1 values, and iq3s4's odd values; its last arm is the ladder's
(`#template-format-ladder`). `rm_weights`, `tsb_table` and `sb_weights` read it. The `int8[16]` tables of
`dasllama_kqformat.das` - `q40_lut`, `iq4nl_lut`, `mx4_lut`, `iq3s4_lut` and their `let` twins - hold the same
values for the code no stamp runs: the portable and reference dots (`dasllama_math_default.das`, the stubs'
reference bodies in the `dasllama_math_gen_*.das` files), the dequant paths (`dasllama_convert.das`), the K/V codec and the test
oracles. Neither form is derived from the other.

### A kernel reads its tables as shared globals, once a call {#template-shared-tables}

A grid, sign or lane-pick table a kernel reads is a `let shared` global of its format module (`IQ3S_GRID`,
`KSIGNS_IQ2XS`, `IQ1_EIGHTHS_GRID`, `TSB_PLANES_<fmt>`, `SB_LANE_WORD_PICKS`): one copy every context reads, a
forked worker's among them, where a plain `let` reads zero on a worker. A shared global's address costs a lookup,
so a kernel takes its tables once a call (`sb_tables`) and hands the pointers down.

### A perm's vector width bounds every value its body holds {#template-perm-width}

A 256-bit perm runs on classes with no 512-bit registers (`avxvnni` with no AVX-512), so its body holds no
512-bit value: NVFP4's sixteen scales a superblock decode in two halves at the perm's width
(`sb_ue4m3_halves`), where the 512-bit perm decodes them in one vector.

### The grouped walk takes its shape as one argument {#template-walk-shape}

A function takes at most thirty-two argument slots (`DAS_MAX_FUNCTION_ARGUMENTS`), and a 512-bit vector type
takes four of them. So the grouped walk passes its rows, K step, token split, bias, prefetch distance and
multiply-add form as one struct (`GrpWalk`) to `grp_tile` and `grp_gemv`.

### A superblock row takes its sub-scales where they cost least {#sb-sub-scale-forms}

`sb_fold` (`dasllama_gemm_rows_sb.das`) folds Q4_0 and IQ4_NL a block at a time under the block's scale, and
NVFP4 a block at a time with each sixteen under its own scale times the superblock's. IQ1_S keeps one sub-scale
a block. On the 256-bit vector it takes that sub-scale as a scalar, with its table indices in general
registers. On the other widths it takes it as a lane, with lane indices. A
format whose sub-scales are lanes of a vector also multiplies its dots by the lane on the 128-bit kernel: a
scale taken from a general register crosses to the vector side at every use. On that kernel, a block under one
sub-scale sums its two sixteens' dots before the one multiply.

### The superblock tile unrolls its block loop only where the registers hold it {#tsb-block-unroll}

Against several tokens, `tsb_block` (`dasllama_gemm_tile_sb.das`) walks a superblock's eight blocks as a loop
wherever a block's place in the planes is a multiple of its number. Unrolled, the superblock becomes one run of
code whose loads the compiler orders at will, and it spills. The loop is unrolled in three cases. One token off
the byte-pair form is unrolled, because it has registers to spare. Q2_K and TQ2_0 are unrolled, because their
code shifts and columns are constants only when unrolled. At 128 bits, a format with one scale a block is
unrolled, because each pair sum is a lane of a vector, and a constant block number picks it without a load.
TQ1_0 against several tokens walks one quant column at a time instead (`tsb_tq1_dots`).
