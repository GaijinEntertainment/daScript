# dasLLAMA Architecture - the CUDA home's rows tensor leaf

Companion to `ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md`; a section is cited by its anchor. This document carries the CUDA home's
dense form at five token rows and up: the leaf, its feed, and its tiles past sixteen rows (`#cuda-rows-leaf`).

### Five token rows and up take the rows tensor leaf {#cuda-rows-leaf}

**A dense site at five to sixteen token rows runs one weight pass on the tensor cores, its time flat in the row count; past sixteen rows it
runs a pass every thirty-two.** The leaf (`RowsMmaT`,
`dasllama_cuda_classes_rows`) gives a block of eight warps sixteen weight rows, the warps splitting the rows' K; a 32-block is the int8
product m16n8k32 twice - sixteen rows by sixteen token rows - its weight fragment filled from the lane's own plane words and its activation
fragment one 16-byte load off the feed. The quant plane binds as 16-byte words, a lane loading its one word at the element's address: an arena
past 2^32 words stays in reach. The feed holds the sixteen rows' quants in the product's lane order with their scales and block sums: the
requant that made the rows writes it in the same launch (`GkQ8BlockStore`'s `OUT_FEED` stamps), and a site whose rows another launch followed
re-lays them (`RowsMmaRelayT`; `crd_feed_stands` tracks which rows the feed holds). `crd_rows_mma_takes` admits a plane of a leaf format -
Q8_0 and the superblock formats of sixteen nibble bytes a 32-block: Q4_K, Q5_K, Q6_K, NVFP4, Q4_0, IQ4_NL, IQ4_XS, IQ3_S4
(`cud_rows_mma_stamped`, `kq_tile_stamp`'s `rows` family) - at the knee's rows and up, whole units wide past the floor (256 for Q8_0, a block a warp - 1024 with `DASLLAMA_CUDA_ALT`'s bit 31 cleared - and 2048
for a superblock format), sixteen regions at the most, inside the feed's width; every other site takes the N-column GEMV
(`ARCHITECTURE_GPU_SHARED_GEMM.md#ncol-load-waves`), which is the faster form to four rows. A format is its hooks alone: the lane's two words
of a block through the word decode its GEMV reads (`nib_word`, `k5_word`, `k6_word`, a codebook's word map), and the block's scales. Q3_K,
Q2_K, the grid formats (a codebook plane the leaf does not bind) and the per-32 formats have no leaf. The walk loads a plane word once: a
turn's four blocks are two pairs of neighbours, and the words a pair shares - a K format's d | dmin, sc and mn, Q6_K's sub-scale word, d and
qh words, NVFP4's scale word, an f16-d format's d word, IQ4_XS's two scale words, the pair's feed scale - load once a pair
(`w_pair_raw`), a second load of one being a second wait on its plane's stream. An offset format keeps its nibbles unsigned and takes the
offset as a min term against the feed's block sums (Q4_0's 8 d). The
Q8_0 member has a second stamp for a plane of wide rows that waits on memory (`enc_q8_rows_mma`: 4096 wide and 16 MB at the least): a turn's
four block scales in one load, a row's lane t taking block t's and shuffles handing them around the row. That form loses on the superblock
formats and on a 2B model's Q8_0 planes, narrow or small, whose turn is not waiting on memory (the RTX PRO 4500).

A step's rows past sixteen ride feed sets of sixteen columns each, set k of the feed planes at k sets' bytes
(`rows_mma_feed_set_bytes`): the re-lay runs a launch a set, bound at the set's rows and the set's bytes, so its kernel is the
sixteen-row one. The leaf then runs in tiles (`cud_rows_mma_tiles_enc`). A tile of thirty-two columns is the `COLS32` stamp of the
format (`kq_rows_<fmt>_mma32`, `q8_rows_mma_n32` and `_w32`): a block's weight words stay in registers and meet a second activation
fragment, loaded off the next feed set inside the product loop, into a second accumulator - one weight pass for both halves, at
sixteen floats a lane of shared memory. A tile of sixteen columns or fewer is the sixteen-column stamp over its own set. A column's
sum takes the same products in the same order on either stamp, so the two tile forms give the same bits. `DASLLAMA_CUDA_ALT`'s bit 30
(`CUD_ALT_ROWS_MMA32`) cleared, or `set_cuda_rows_mma_cols32(0)`, runs every tile at sixteen columns. The producers that write the
feed beside their own rows lay every set of their rows in the one launch (`blk_store`, `sblk_store` under `OUT_FEED`: token
row c in set c / 16), so a site past sixteen rows takes no re-lay where one of them made its rows.
