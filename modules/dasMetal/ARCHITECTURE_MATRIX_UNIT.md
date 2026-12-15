# dasMetal - matrix-unit products: the tmm2d tensor steps and the q8 simdgroup block product

Companion to `ARCHITECTURE.md`; a section is cited by its anchor.

## tmm2d staged-W threadgroup tiles {#tmm2d-staging}

The q8u/q8uh GEMM helpers dequantize the interleaved-q8_0 W tile into threadgroup memory and
stream activations from device memory. The staged tile's threadgroup layout is a contract with
two parties, and `tmm2d_q8u_f32` is neither of them - its das body never touches `wt`, so it
replays the GEMM and says nothing about staging. The first party is `tmm2d_tg_step_deva`, whose
das body carries an `ldb` that must equal the emitted step's B extent. The second is every
caller: the `@workgroup` array handed in as `wt` is sized by the caller against a stride only
this document and the emitter know.

**A 64-deep staged row is padded, not packed.** A 64-deep row of halves is 128 bytes, which is
the threadgroup bank-conflict worst case: every row then starts in the same bank. In `bk = 64`
and `bk = 128` modes, rows pad to 72 halves and the 32-deep tail row pads to 40, so consecutive
rows walk the banks instead; `bk = 32` stages packed 32-half rows, 64 bytes, off that worst case.
The pad is the row stride the `matmul2d` tensor carries, so the emitter passes the stride
explicitly rather than letting it default to the packed width. A reduction width known
only at run time reaches a Metal kernel the same way, as `dynamic_extent` on that tensor
descriptor - this emitter's runtime-extent descriptor.

**`bk` names the resident staging footprint, not the chunk depth.** `bk = 32` stages one
32-deep chunk between barriers. `bk = 64` stages one 64-deep chunk and halves the barriers per
K walk (raced 5-11% per GEMM on M5). `bk = 128` is 64-deep double-buffered: two ping-pong
tiles in an `n*144`-half `wt`, costing ONE barrier per chunk. That single barrier does both
jobs - it orders the previous `op.run` against the overwrite of the tile that run consumed,
and it publishes the tile staged during the previous iteration. Staging chunk `b+1` therefore
overlaps `op.run` on chunk `b`, because the two touch disjoint halves of `wt`. A
`kk % 64 == 32` remainder runs one 32-deep tail chunk in every mode.

**`bk = 128`'s initial preload is guarded on `nb > 0`.** A `kk` under 64 has no 64-deep chunk to
preload, and running the preload anyway reads W blocks past the panel's `ldwb` stride and writes
`wt` bytes the tail chunk then writes again with no barrier between the two.

**The destination cooperative tensor arrives zeroed.** `get_destination_cooperative_tensor` hands
back the accumulator already zero, held in the register layout the tensor unit's fast path uses.
A walk that writes it element by element before the first `run` makes the compiler materialize
every element as an addressable per-thread value outside that layout, and the `matmul2d` then runs
off its fast path for the whole accumulation loop.

## tmm2d device-pair steps {#tmm2d-device-pair}

The `devab` steps hand `matmul2d` two device tensors of half and stage nothing: no threadgroup
tile, no barrier, the reduction width a run-time extent. `devab` reads B in the weight layout, one
row an output column; `devabnt` reads B in its natural layout, one row a reduction step. A float
operand is refused, since the pair exists for the native half x half path.

**`matmul2d` takes `int`-indexed views.** MSL's `tensor` admits a 64-bit index type, but Metal Performance Primitives'
`matmul2d` asserts `int` on both operands (`"Index type must be int"`, `MPPTensorOpsMatMul2dImpl.h`). Every kernel the
emitter gives a view runs it through `matmul2d`, so it lowers every view as `dextents<int32_t, 2>` with `int32_t`
strides: a view's extents, strides and offsets count in 32 bits. A view's start pointer is the caller's, taken in 64
bits, so a kernel walks an operand longer than one view a view at a time.

## tmm2d register-left products {#tmm2d-register-left}

The `rx` flavor hands `matmul2d` a LEFT operand the lanes fill from registers - a cooperative input tensor of half, `tmm2d_rx_left(acc, i, v)` an element a call - and a right operand that is a device half table of `n` rows, read
`kk` deep a run (`tmm2d_rx_run(acc, koff)`, a slice at k offset `koff`), each run overwriting the product (`mode::multiply`), which the lanes read back by owned element (`tmm2d_rx_dest`, `tmm2d_rx_dest_valid`, the counts
`tmm2d_rx_left_count` / `tmm2d_rx_dest_count`). Nothing is staged and no barrier runs: a weight that decodes to a few exact halves per lane goes straight from its bytes into the matrix unit, the form a small-M GEMM (the eight-row
verify) takes, where a staged tile pays the threadgroup memory round trip for every weight. The `rxp` begins (`tmm2d_rxp_begin`, `_nt` for a right operand in its natural layout - `kk` rows, each `n` wide -, `_tg` and `_tg_nt` for
one in threadgroup memory) open the same product with no table bound: each `tmm2d_rxp_run(acc, b, ldb)` names its right operand by pointer and row stride, so a walk steps a plane's rows a run and one left operand serves every
step.

`tmm2d_rx_begin_i8` opens the same product over a LEFT operand of int8 elements, filled four signed bytes a word (`tmm2d_rx_left4(acc, i0, u)`, elements `i0` .. `i0 + 3`, lowest byte first): a code that is an exact small integer
but whose product with its scale is not an exact half enters as the code, and the kernel applies the scale to the product. The two fills are each other's refusal - a half fill on an int8 product, or the reverse, is a shader error,
since the packed word would land converted into elements of the other type.

`tmm2d_dt_begin` opens a product with no register operand: each `tmm2d_dt_run(acc, a, lda, b, ldb)` names a LEFT device half table of `m` rows and a right tile in threadgroup memory in the weight layout, and overwrites the product
- a tile the threadgroup staged once, scored against rows that never leave device memory. `tmm2d_rr_begin` opens one whose operands are BOTH registers: the left filled by `tmm2d_rx_left`, the right in its natural
layout four halves a word off threadgroup memory (`tmm2d_rr_right4`), the destination loaded by element (`tmm2d_rr_dest_put`) and accumulated onto by `tmm2d_rr_run`. Both descriptors are relaxed, as every descriptor of the emitter is; over half operands and a float destination the products read the same bits relaxed or not on the M5 Max. The matrix unit takes two register operands
only with a 32 among `m`, `n` and `kk`, which the begin checks. `tg_copy_half8` is the staging copy both lean on: eight device halves into a float16 threadgroup array as one 16-byte word.

Which (row, k) a lane's left element `i` is, and which (row, column) its destination element, is the DEVICE's layout, not the API's: the index is `get_multidimensional_index`'s answer on that GPU, and another Apple generation
answers differently. A kernel on this flavor assumes a layout, and the engine that dispatches it probes the layout on the box first and keeps the kernel off where the probe disagrees. The destination pads `n` to 16 columns; a
lane's element in a pad column reads `tmm2d_rx_dest_valid` false. The CPU twins are inert - a kernel on this flavor is GPU-only, its oracle a plain CPU product.

## The q8 simdgroup block product {#sgmma-q8-blk2}

`sgmma_q8_blk2(wq, q0, q1, x, x0, x1, lane)` is a few-row GEMM's inner product on the 8x8 simdgroup matrix: one q8_0
32-block of two weight rows (the int8 codes at `wq[q0 ..]`, `wq[q1 ..]`) against two token rows (the floats at
`x[x0 ..]`, `x[x1 ..]`), returned as `float4(q0 . x0, q0 . x1, q1 . x0, q1 . x1)` for the caller to scale. Every lane
of a simdgroup calls it in step with the rows whose elements it owns in the `thread_elements()` layout - weight rows
`((lane / 4) & 4) + ((lane / 2) % 4)` of their 8-row tile, token rows `((lane / 4) & 2) * 2 + (lane % 2) * 2` and the
next - and the preamble helper `__das_sgmma_q8_blk2` moves its 8 code bytes a weight row and 4 values a token row from
registers into those slots, four steps a block of a product a weight row. A code enters the matrix unit as an exact half: its byte, offset by 128, fills the mantissa of 1024, and subtracting 1152 leaves the code. The sums are
integer-by-float in f32, so the CPU body's plain dots are the oracle up to rounding order. The helper reads through `const device` views, so both arguments are `@ssbo` members: a `@workgroup` or `@uniform` member, or an argument that is no member, is
refused by name. It reads the codes as signed bytes and the rows as floats, so a weight member that is not int8, or a row member that is not float, is refused too.
