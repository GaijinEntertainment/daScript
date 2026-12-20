# dasLLAMA Architecture - the QSA indexer on the hyper-connection chain

Companion to `ARCHITECTURE_GPU_VULKAN_HC.md`; a section is cited by its anchor. This document carries the
QSA indexer an indexer layer of the chain runs: its planes, the token command's dispatches and its
attention over a row's pick list, and the prompt window's keys, scores, picks, and its gather and masked
attention on the KHR and cm2 tiles.

### The QSA indexer on the chain {#hc-qsa}

An indexer layer (`RLayer.qsa_slot`, the trunk attention layers and the draft head's layer of a model whose
indexer the driver handed over through `RdecSetQsaFn`; `ARCHITECTURE_ENGINE.md#qsa` states the indexer itself) keeps
two planes a slot, a slot a layer, both half floats: the raw indexer key of every position and the pooled key of every
block, the regions' rows back to back in each (`qsa_raw_bytes`, `qsa_pool_bytes`). A slot's planes are buffers of
their own, so a storage range bounds one layer's keys over every region, and the kernels that read or write them take a
set a slot (`QsaKeySets`, `rd_qsa_key_sets`: the token step's, the head slot's over the head's token block, and the
window's). The projection rows of every slot (the key's, then the query
heads') are the lane's minted halves (`Model.qsa16blob`), one plane the token's projection kernel and the window's f16
tile both read; the gains and the rope's per-pair frequencies are f32 planes uploaded at the arm. `vk_rdec_home_scratch` gives the load's room plan the
indexer's bytes - the keys, the projection rows, the token step's row planes and a window's - and an arm that finds no
room for one of its buffers declines, so the load fails by the indexer's name; a window's planes are made with the window's
other buffers, at the first prompt.

`vk_rdec_set_qsa` runs before the layers' sets are made, since an indexer layer's attention set
binds the pick list plane. The draft head's slot is the seat's last (`vk_rdec_set_head`, `RDec.qsa_head_slot`):
its rows read the head's own token block, so its dispatches ride sets of their own over that block
(`RDec.qsa_head`, `rd_qsa_tok_sets`) and the planes the trunk's sets read and write.

Between a layer's K/V store and its attention the token command runs seven dispatches over its rows, ten where they select in parts
(`rd_encode_qsa`): the projections off the block input (`qsa_proj_cls`), the raw keys into the
region's rows at the rows' positions (`qsa_store_cls`), the block a row's position completes
pooled (`qsa_pool_cls`, a no-op on the other rows), the query heads normed and rotated in place
(`qsa_query_cls`), a score for every block a row sees (`qsa_score_cls`), the picks as a bit a
block (`qsa_select_cls`: the bar is the kept count's largest score, found a bit at a time over the
scores' words, the ties at the bar taken in block order), and each row's picks as a list (`qsa_list_tok_cls`: the entry
count, the kept blocks in ascending order, then the block the row has not finished; `qsa_lw` words a row). The rows' positions come off the token
block, so one recorded command serves every position. A row that sees no more blocks than the
indexer keeps gets every seen block's bit, so the same command serves the dense rows. A pass that
stores K/V rows alone - the head's warm rows of a verify round - runs the first three and stops: the rows
carry their keys and attend to nothing.

**A context past 8,192 score blocks (32,768 positions at four a block) selects in parts** (`QsaSelectPartsT`, the CUDA
home's body, `#cuda-token-step-shapes`; `enc_qsa_select_parts`, `g_rd.qsa_parts`): a 1,024-thread workgroup every 8,192
blocks, four launches for the masks and a fifth for a token step's pick lists, word for word what `qsa_select_cls` and
`qsa_list_tok_cls` write. The one workgroup a row holds a thread's scores in registers up to 32,768 blocks and re-reads
its share of the plane every one of its 32 passes past them, so its time jumps there: on a Radeon 8060S a token row's
selection takes 40 us at 131,072 positions, 282 at 262,144 and 1,578 at 1,048,576, the parts 17, 17 and 21. A prompt
window, whose chunk of rows fills the card at one workgroup a row, takes the parts from four of them
(`PF_QSA_PARTS_MIN`), `VK_QSA_PARTS_ROWS` rows a launch at most - the rows the scratch the step and the window share
holds: 14 us a row at 1,048,576 positions there, where one workgroup a row takes 1,673 and a 4,096-row window at
524,288 positions loses the device. The prefixes count threads by subgroup
(`SG_ORDER`): Vulkan promises no order between a thread's index in the workgroup and its lane. They count whole
subgroups, as every reduction here over a workgroup of whole subgroups does. A device without 1,024-thread workgroups in
subgroups of 32 keeps the one workgroup a row (`qsa_select_parts_fits`), and the load says so.

**Where the f16 GEMM serves on the KHR arm the scores are a cooperative-matrix tile's** (`qsa_tile`: a head
size a multiple of 16, a plane capacity a multiple of 64). The queries land as half floats
(`qsa_query_f16_cls`) and `qsa_score_khr_cls` multiplies 64 rows' query heads by 64 blocks' pooled keys a
workgroup, its lanes rectifying and summing the heads' products. One session's rows in order share their
tiles - the last row sees the most blocks; rows of their own regions (a batched step's) take a tile row
each. A token, a verify row and a batched step's row score the same way, so a round's picks are the plain
walk's. The tile loads whole 16-row and 16-block fragments, so its planes carry slack: the half-float query plane 16
rows past the step's, the pooled-key plane `QSA_POOL_SLACK` rows past the last region's - a fragment over a
region's last blocks reads into the next region's rows, and a block a row does not see scores under every seen one.

The attention is the decode row form's f16 stamp over the row's pick list (`da_attn_f16_qsa_cls`,
its set the f16 stamp's and the list plane): the row walks its listed cells - the cells of the blocks
its picks keep, then the cells of the block it has not finished up to its own position (`cell_key`) -
where another stamp walks every cell, so a row's attention costs its picks, whatever the context
holds. The
indexer's planes share one hazard bit, `VHZ_QSA`, the deltanet smalls' - an attention layer
touches none of those.

**A session's raw indexer keys ride its K/V rows' moves** (`rdec_qsa_rows_move`, called wherever `rdec_cache_rows` moves
rows; the seat's `RdecQsaRowsFn`, `vk_rdec_qsa_rows`). A region's planes hold the keys of whichever session last wrote a
position, so a session that brings its rows up from the host - a region taken back, a pooled prefix imported - brings its
raw keys too, a copy a slot through the pool's staging, and the driver then pools the blocks those rows complete with the
token command's own pool kernel (`rd_qsa_pool_rows`, the head's slot with the trunk's): the pooled keys are the ones the session's own steps wrote, and
only the raw keys are ever stored off the card. Down, the raw keys land in a flat session's own rows, which pools them
on the host, or in a paged host's plane of its pool. A session that would take rows up with no indexer rows of its own
is refused by name before a row moves (`rdec_qsa_up_check`): a flat session whose own rows end short of the position, or
pages a writer that keeps no indexer keys wrote into (`KVPool.qsa_keyless` - a home with no indexer planes, a seat that
moved none), a word a context file records and a restore reads.

A prompt window writes its rows' keys the same way before the layer's attention (`pf_qsa_keys`, the key
rows `pf_qsa_key_rows`: the projections, the store and the pool, the rows' positions off the push), and
the head's prompt warm writes its rows' keys through the same key rows ahead of its K/V store. A window that holds a
row past the dense rows then runs the queries over its rows and the scores and picks a chunk of
rows at a time - the scores of every row at once do not fit a plane - into a mask a row (the scores on the KHR tile where it serves, `pf_qsa_tile`, on the cm2 tile on a device in the cm2 mode, `pf_qsa_tile_cm2`: `qsa_score_cm2_cls` multiplies 64 rows' query heads by 32 blocks' pooled keys a workgroup off the projected rows, a head's product rectified and summed as tiles, a block a row does not see landing -1; the selection in its
register form over a plane of `QSA_SEL_REG_CAP` blocks, `qsa_select_reg_cls`, and in parts from four of them), and its
attention is the gated KHR flash tile's masked stamp (`fa_khr_h256_g_qsa_cls`, f32 and f16 out):
the mask joins the causal test, and a step whose every key is dropped adds nothing. The cm2
tile masks by index alone, so its masked stamp (`fa_cm2_h256_g_qsa_cls`) takes the picks as a
bias plane added to the scores (`qsa_bias_cls`: 0, or a drop under every score), a chunk of whole
query tiles at a time as window segments (`pf_qsa_cm2_attn`), its running max seeded above the
drop so a dropped key weighs exactly 0. A device whose window has neither stamp attends dense
past the dense rows and says so once (`pf_qsa_picked`). The seat serves a 128-wide key over an f16 or a block-codec mirror and declines another key width or an f32 mirror at the arm by
name (`vk_rdec_set_qsa`); both discrete homes' indexer seats read a q8_0, a tq4 and an nvfp4 mirror beside the f16 one (`install_rdec_qsa_block_codecs`: the pick-list row is stamped a mirror codec, `da_attn_qsa_enc` on this home, and the window's tiles read the codec's f16 shadow - a tq4 window on its ungated masked tile, its un-rotation gating the rows, with no gather tile on this home), as the Metal home's read every block codec's (`ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa`, answered by the Metal mode itself, `kv_qsa_block_codec_home`), so an indexer model keeps a block-codec K/V on all three, and on a home that installs none a block-codec cache declines such a model by name; an indexer layer's query group is over two heads, which the layer's set asserts.

The key rows' projections ride the f16 GEMM tile off the lane's halves where it serves (`pf_qsa_gemm`): the KHR tile,
or the cm2 tile on a device in the cm2 mode; elsewhere the plain projection kernel.

**Where a block is four cells a window gathers.** The masks become a pick list a row (`qsa_list_cls`,
`pf_qsa_lw` words), and a layer with no sliding window and no ring attends through the gather tile
(`fa_gather_h256_g_cls`, f32 and f16 out, the body `FaGatherT`): a workgroup a (row, K/V head), its
tile's rows the K/V head's query heads - they share the row's picks - and its keys the cells of the row's
listed blocks, staged a step at a time from the K mirror, then the V mirror, into the workgroup's memory.
A row's cost is its picks', where the masked stamp walks every key of the context. The tile's fragments are the
KHR cooperative matrices, which a device in the cm2 mode has too: its window takes the same tile, and the masked
cm2 stamp serves the windows that cannot gather.
A second gather stands on the cm2 matrices (`fa_gather_cm2_h256_g_cls`, the body `FaGatherCm2T`,
`DASLLAMA_VK_QSA_GATHER_CM2=1`): the keys on the tiles' row side, 64 a step, loaded off the mirrors by a decode callback
that reads the list's entry as the load's block, the K/V head's query heads the tiles' columns, the softmax down the keys.
`ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain` says which windows gather; a window that cannot
says why once - no pick list, a sliding or ring layer, or a device whose shared memory does not hold the
tile's planes - and takes the masked stamp.

### The CUDA home's token step sizes its small kernels to the card {#cuda-token-step-shapes}

**A token step's kernel that memory does not bind is bound by its longest thread, so the CUDA home gives such a kernel
the threads the card holds at once, each a short chain.** The times here are an RTX PRO 6000's (188 SMs) on the
Qwen4-35B's sixteen-row step. A step of nine rows or more runs a routed layer's router and
its indexer projection on `TokRouterCuT`, a launch every sixteen rows (`tok_router_rows_enc`: a tile's token rows and
logits bound at its first row): a workgroup a weight row, a thread one word pair of the row against every token
row, the column sums in registers. The router GEMV every home stamps (`GkRouterGemv`) is a workgroup of 256 a row, a
thread walking four words a column at a time, eight columns a launch: 256 rows keep a tenth of a 188-SM card's warps
busy, and the launch takes as long alone on the card as beside other work. The block is 512 threads a row where the rows
then run in two waves or fewer and 256 past that (`tok_router_lanes`): rows past the card's resident threads run in
waves, and a second wave costs less than a chain twice as long, a third and a fourth more - in the step, where the launch shares the card
with the other stream's q/k/v projection: the indexer's 640 rows read 18.3 us on 512 threads a row and 25.4 on 256
there, and the reverse alone on the card (17.2 against 11.7), so a lab that times the launch alone does not rank its
block size. The indexer's pooled keys are FP8 E4M3, a plain cast
of the normed key (`QsaPoolT` under `F8`; the halves beside them hold the bytes' values, for a prompt window's tile),
and the token step scores them on the f16 product (`QsaScoreMmaCuT`): a warp takes sixteen of a row's blocks against
the row's query heads, a lane's key words a hardware convert a pair of bytes (`cvt_e4m3x2_f16x2`). A prompt window
scores a chunk of its rows on the same product with the keys read once (`QsaScoreRowsCuT`): a warp holds its sixteen
blocks' key words in its registers and takes the chunk's rows a fragment's sixteen columns at a time, a seen block's
score the token step's bit for bit. The rows' query heads reach it in fragment order (`QsaQueryFragCuT`, once a window
segment): a lane's four words of a k step are one load and the warp's thirty-two sit in a row, where heads read as
(row, head) vectors are four loads a lane over sixteen vectors - six tenths of the kernel with the products free, on an RTX PRO 6000
Blackwell (188 SMs), the card of this section's figures. A
workgroup is 128 threads: seven fit an SM where three of 256 do. The matrix tile over the halves (`DASLLAMA_CUDA_ALT`'s bit 33 cleared) reads the
keys again every tile of rows and moves the heads' products through a plane four scores wide. The scalar stamps
(`QsaScoreHeadsCuT`, a query head a lane) spend a convert and a multiply-add an element a head, and that instruction
count, not the keys' bytes, is their time: FP8 keys under a scalar stamp score no faster than halves. A row's score
launch covers the blocks its context reaches, not its score plane's row, and a workgroup past what its row sees writes
nothing: a launched workgroup costs its warps' start even where it exits at once, and the token step's launches are
one graph's, sized when it is recorded. The selection (`QsaSelectWideCuT`) is one workgroup of 1,024 threads a row, a
mask byte's blocks a thread: a row's selection runs on one SM, where what it waits on is subgroups ready to issue, and
the 256-thread stamps hold a row over a quarter of them. Every score takes its place on 2048 bins of its bit pattern
under the row's largest - an even relative step, where even steps of the value crowd a row's low scores into the
bar's bin - the bin where the counts from the top reach the kept count holds the bar, and the bar is that bin's score
by rank where the bin holds sixty-four or fewer; a fuller bin, a row of ties, takes a bit a pass. It writes the row's
pick list too (`QsaListT`'s, word for word: a thread's kept blocks land past the count the threads ahead of it kept), so
no list kernel launches between the selection and the attention - a launch on this path costs its floor, two to three
microseconds, whatever it computes. The 256-thread stamps
(`QsaSelectT`: a bit a pass, two bits a pass under `PAIRS`, the histogram under `HIST`) serve a prompt window's rows,
and every stamp writes their masks bit for bit. The one workgroup a row holds a thread's scores in registers up to
8,192 seen blocks; past them a thread re-reads its share of the plane every pass, on one SM - 1.3 ms a row at the
270,336 blocks a row sees at a 1,048,576 context, seven tenths of that step. A context that reaches past 8,192 blocks
takes the selection in parts (`QsaSelectPartsT`, `cud_qsa_select_parts_enc`; `DASLLAMA_CUDA_ALT`'s bit 32 cleared
keeps the one workgroup): a workgroup every 8,192 blocks, a thread its eight scores in registers, a row's parts on as
many SMs, in launches that meet in a row's scratch words - a part's largest score; the histogram under the row's
largest; the bar's bin, found by every part alike, the part's scores of that bin, its count of the scores over it and
its mask bytes with the blocks over the bin set; the bar by rank among the bin's scores, every part's scores at the bar
and above it and the bin's kept blocks set in the mask, one workgroup a row (a bin past sixty-four, a row of ties,
takes a bit a pass over the whole row there). Those four leave the masks; a token step's rows take a fifth for their
pick lists, the list's places counted over the parts ahead of a part. A launch reads a thread's eight scores as two
words: read a score at a time, a warp's load crosses sixteen lines eight times. The masks and lists are the one
workgroup's bit for bit. A prompt window's rows past 8,192 blocks select through the first four, a chunk of rows at a
time, where the window keeps pick lists: its list kernel reads the masks. A step of several rows runs a superblock format's picked gate, up and activation in the fused launch
(`ARCHITECTURE_GPU_SHARED_GEMM.md#moe-gate-up-fused`): the stamp reads a slot's feed off its region record, so every
row's slots ride it. The indexer attention's key split follows the step's rows (`crd_attn_step_nsplit`): the split raced over one row gives a
sixteen-row step 1,024 workgroups where the stamp's registers leave 376 on a 188-SM card at once, three waves of
them; the step takes the pieces that keep its workgroups resident. A device routed layer's scatter sums its expert slots itself
(`HcCombSlotsCuT`): a thread a row element takes the routed combine's sum once and lands it in every stream, where the
combine's launch then a scatter of a thread a stream element read it four times - forty launches fewer a step, the
streams' bits the same; with no slots it is the plain scatter on the same quarter of the workgroups. Not every launch
between two kernels is a cost: after the re-lay of the recurrent step's rows into the rows leaf's feed the out
projection takes 9.2 us, and straight after the step - its feed written by the step itself - it takes 16.6, more than
the re-lay and the projection together (measured; the cause is not established). A routed layer's router
runs on the f16 product (`TokRouterMmaCuT`): sixteen weight rows a workgroup against the step's sixteen token rows, the
weight words the plane's own f16 pairs, four k steps' words loaded ahead of their products - 5.9 us alone on a 188-SM card
where the scalar stamp takes 9.2, and 7.9 against 9.4 in the step; eight subgroups a workgroup lead four, sixteen and
thirty-two. The indexer's projection stays on the scalar stamp: beside the q/k/v projection it ends no sooner on the
product, and the scalar stamp reads its token rows whole. The token step's indexer store, pool and query prep are one
launch over rows of distinct regions (`QsaPrepCuT`); one stream's verify rows keep the three launches, where a row's
pool reads its neighbours' raw keys only after their store. Over a half recurrent state the fused step's `WIDE` stamp
(`DnStepFusedT`) binds the state eight halves a word: a thread owns eight columns of a row group, one 16-byte load a
row of them, and holds the words it read for the write - eight words a thread, so holding costs it no groups in
flight. `DASLLAMA_CUDA_ALT` bits 17 to 29 put the older shapes back.
