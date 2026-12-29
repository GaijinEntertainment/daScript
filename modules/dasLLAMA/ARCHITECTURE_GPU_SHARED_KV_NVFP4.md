# dasLLAMA Architecture - the nvfp4 K/V codec

Companion to `ARCHITECTURE_GPU.md`; a section is cited by its anchor. This document carries the nvfp4 K/V cache codec: its
bytes, the one encode the CPU and the device share, the device kernels that read and write it, and where it is served. The
block codecs it sits beside are `ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs`.

### An nvfp4 row is 36-byte groups of e2m1 quants and their scale bytes {#kv-nvfp4-bytes}

**A group is 64 elements in 36 bytes: 32 bytes of two e2m1 quants each, then four E4M3 scale bytes.** Byte `k` holds
element `2k` in its low nibble and `2k + 1` in its high one, and scale byte `s` covers the group's elements `[16s, 16s +
16)` - a sub-block. An e2m1 quant is a sign bit over three bits naming one of {0, 0.5, 1, 1.5, 2, 3, 4, 6}; an E4M3 byte
is a sign, four exponent bits at bias 7 and three mantissa bits, and a scale is never negative.

**The group is the operand of the card's block-scaled e2m1 product: 64 quants on consecutive bytes and one word of four
scale bytes.** A decode stamp hands a key's groups to the product as stored, and a gathering window copies a head's run
into its stage whole; a layout with two scale bytes before every sixteen quant bytes makes each a repack of every chunk.
A group is two of tq4's 18-byte units, so a mirror is sized and addressed as tq4's - `kv_row_units`, `kv_unit_bytes`, a
sliding layer's ring, the plan's slab caps hold with no arm of their own - and a head's run is still one run of bytes at
the offset its elements give (`kv_side_off`). A row and a head are whole groups: nvfp4 needs a kv_dim and a head_size
that are multiples of 64 (`kv_codec_geometry_why`), and steps down by name on any other. On the device every base is
whole groups too (the driver panics on one that is not), so a group's quant words and its scale word sit on words and no
stamp shifts a skewed pair.

**A sub-block's scale is the E4M3 byte nearest its largest magnitude over 6, and a quant is the e2m1 nibble nearest the
element times the stored scale's reciprocal.** The largest magnitude times the f32 value of 1/6 is floored at 2^-9, the
smallest E4M3 value, so an all-zero sub-block keeps a scale to divide by; the byte rounds to nearest, a tie to the even
byte, and saturates at 448 (byte 0x7E). The quant rounds the same way and saturates at 6. An element multiplies by one f32
reciprocal of the stored scale instead of dividing by it: a multiply gives the same bytes under fast math, where a compiler
is free to turn a divide into one, and it is the device's cheaper form. A negative element that rounds to zero keeps its
sign bit in the nibble and reads back as +0. No store writes the E4M3 NaN code (0x7F): a row no store wrote, started as
0xFF bytes (`ARCHITECTURE_ENGINE_SERVING.md#kv-slab-start`), reads NaN at every element. A stored value is 6 x 448 at the
most and seven significant bits wide, so it is exact as a half: the prefill's f16 rows carry nvfp4 with no
rounding and no clamp.

**One source encodes and decodes.** The encoders are core's `f32_to_ue4m3` and `f32_to_e2m1` (`daslib/fp4_cvt`), the
bodies dasCUDA's software converts run; `nvfp4kv_scale_code` (a sub-block's scale byte off its largest magnitude),
`nvfp4kv_scale_inv`, `nvfp4kv_scale_half` and `nvfp4kv_quant2` live in `dasllama_gpu_math.das`. The CPU codec (`quantize_nvfp4kv_row`, `cvt_nvfp4kv_to_f32`,
`dot_nvfp4kv`, `axpy_nvfp4kv` in `dasllama_kv_codec.das`) and the store kernel call the same functions, so a device row is
the CPU cache's row byte for byte by construction, not by two bodies kept in step. The encoders' rounding is the rounding
of the Blackwell `cvt.rn.satfinite` converts to e4m3 and e2m1. The CPU family is plain reference bodies with no tuned
forms: the CPU reads this codec as the device kernels' oracle and as the host reader of a pass.

### The device reads and writes nvfp4 through a store, a shadow arm and its attention stamps {#kv-nvfp4-kernels}

**The store (`KvNv4StoreT`) takes the q8_0 store's arguments and bindings.** A lane is an element and sixteen lanes a
sub-block, whose largest magnitude folds by xor shuffles that stay inside the sixteen. A sub-block's first lane writes
its scale byte past its group's quants; each even lane writes the byte of its own nibble and its odd neighbour's.

**The CUDA home's shadow pass (`KvShadowT` under `NV4`) decodes a half of a group to its 32 halves**, word `wi` of the half's quants
under its sub-block `wi / 2`'s scale.

**The decode attention scores a trained model's K rows through the card's e2m1 product.** For a model trained under the
cache (`rdec_nv4_fp4_query`), at a head of whole 64-element chunks on the four-head slab, the driver takes the product
stamps (`crd_nv4_product`: `DaAttnT` under `KVNV4M`, the row walk and its pick-list twin). They quantize the slab's
query rows in the workgroup by the cache's own codec - a scale byte a sixteen elements over e2m1 quants - and a subgroup
scores two tiles of sixteen keys of a 256-key chunk through the block-scaled product (`mma_block_scaled`): a key is a
row of the product, a lane holding rows g and g + 8, and the slab's heads are its first columns. A lane's fragment words
are the K row's quant words as stored (`nv4_k_quants`) and its scale word the chunk's group's last word
(`nv4_k_scales`), so a score decodes no quant. The product scores a key in a fraction of the float sum's instructions,
and a Qwen4 model reads the same perplexity under either query.

**Every other row keeps the query float: a model not trained under the cache, a head off the 64 lattice, the two-head
slab, the sink row, a home with no such product.** A quantized query adds the codec's noise to every score a second
time: a Qwen4 model reads no change, and Llama-3.2-1B, served under nvfp4 by an explicit ask, miscounts. In the float
stamps (`DaAttnT` under `KVNV4` alone) a byte's two nibbles become two floats (`nv4_pair`), which the CUDA leaves
override with the card's e2m1-to-half convert (`cvt_e2m1x2_f16x2`), one convert a byte; a K score is the float sum
of query times quant, kept a sub-block, since each has a scale of its own, and both scales multiply in once a unit. On
an RTX 5060 Ti (`harness/cuda_attn_kv_lab.das`),
with the convert that sum is faster than the packed integer dot the q8_0 and tq4 arms score with, and decoded in
arithmetic it is slower. The two forms are stamps of their own: on that card one stamp carrying both scores its float
path slower at a head of 256.

**The Vulkan home stamps the store and the float arm alone** (`KvNv4Store`, `DaAttnNv4` with its two-head, sink and
pick-list twins): SPIR-V has no e2m1 convert, so a quant decodes through the template's own `nv4_pair`, and every window
tile, an indexer layer's among them, decodes the groups into halves as it reads them
(`ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-block-codecs`): a quant's bits sit on a half's exponent and top mantissa bit, so one
multiply by the scale decodes a pair (`fa_nv4_pair`).

**The Metal home keeps the query float on every row and reads the group as stored.** An Apple device has no e2m1
product. Its stores are the q8_0 store's shell over one nvfp4 lane (`MetalRopeStoreNv4Base`: the one-row and batched rope
stores; the prefill window's fused store `MetalPfKvStoreNv4` calls the same lane), and their bytes are `quantize_nvfp4kv_row`'s. The stream-decode
stamps (`MetalSqAttnNv4`, its split-K and batched twins) score a key as the float sum of query times doubled quant a
sub-block, times half the scale byte's value (`nvfp4kv_quant2`, `nvfp4kv_scale_half`). The pair is spelled for a per-key
loop - the doubled magnitudes a nibble each of one constant, the scale's float built from the byte's own bits with no
branch - because the decode is the instruction count of a block-codec stamp. The fused single-pass trio
(`MetalSqAttnDNv4`, heads to 128, of 256 and of 512) reads the mirror as halfwords: a lane's four elements are one
halfword's nibbles and a block's two scale bytes one halfword, and that view type names the codec to the stages the three
block codecs share.

**The V accumulate multiplies the probability, the scale and the decoded pair in both forms.** A V row's scales run a key
and sixteen elements, and a block-scaled product's scale strips run along its reduction - the keys - so no such product
sums V rows. The rows stay in the model's basis: the gated stamp and the folded requant serve as they do under q8_0, and
no un-rotation dispatch follows. The float stamps are the row walk, its two-head slab, the sink row and the pick-list row.

**A trained model's gathering window reads the mirror alone: K scored through the product, V decoded in the tile.** An
indexer layer's window rows attend the cells of their pick lists on the gather tile (`FaMmaCuT` under `GATHER`); its
product pair (`KFP4`, picked by `crd_window_nv4_product`) binds the K and V mirrors in the shadows' place. A key's head
of 256 is four groups, 144 bytes on a 16-byte word, so the stage takes each side's run as stored in `cp.async` copies - a
quarter of the f16 row's bytes. The tile's query rows quantize in the tile as the decode stamps', and a lane sets its K
fragment words and reads the scale words off the stage (`stg_word`). A key's two threads decode its V run into the f16
row the P x V product loads: a byte's two quants through the card's convert (`cvt_e2m1x2_f16x2`), times the sub-block's
scale as a pair of halves (`f16x2_mul`) - exact in a half, so no value passes through a float. The rows equal the f16
stamp's over the shadows under the same quantized query bit for bit. The stage holds the two raw runs of a step's 32
keys and the V rows of sixteen keys at a time - the step's second sixteen decode once the first are read - and no K row
of halves: 24 KB a block with its scores and P, four blocks an SM. Sized as the f16 pair's stage it held 39 KB, two
blocks of 64 threads an SM where the registers allow eight, and a launch waited on its keys' loads with two blocks to
hide them behind: 3.66 ms a window layer against 2.38 on an RTX PRO 6000 Blackwell (188 SMs).

**A gathering window on the product pair runs no shadow pass (`crd_window_kv_codec`).** The shadow holds one layer's rows at a time, so on a
flat layer the pass decodes the layer's whole context at every window - a cost that grows with the prompt, and one the
mirror's own reader does not pay.

**The masked wide tile under the gather's knee scores K through the product on a card where that form wins, and keeps
V on the shadow.** Its product pair (`KFP4` without `GATHER`) binds the K mirror and the V shadow. A key's K run stages
as stored through two of the block's first 64 threads, so two full subgroups issue the copies, and the tile's 96 query
rows quantize in the tile, a thread a row's chunk. The tile's keys are one stream that the blocks of every head over a
K/V head read together: the shadow pass decodes a V row once for all of them, where a decode in the tile runs once a
block and costs more than the f16 rows' read.

**The card picks that tile's form (`cud_fa_masked_fp4`).** The product stages a quarter of the f16 row's bytes, and its
score costs as much as the f16 score on one card and more on another: the product stamp is ahead on an RTX 5060 Ti and
behind on an RTX PRO 6000 under one compiler. So the form is a raced knee of the runtime section
(`ARCHITECTURE_MEASUREMENT_FAT_START.md#gpu-knees-mint`): `cud_fa_masked_race` times the gated f16 stamp over the shadows
against the product stamp over the K mirror on zeroed planes - one row tile a head of a Qwen4 indexer layer's shape
behind 4,096 keys, a form in turn a round - and the faster takes the knob. An unraced box keeps the f16 stamp.

**Both pairs serve the gated head of 256 with no cap on a flat layer whose rows are whole 16-byte words** (a kv_dim that
is a multiple of 256, a base of whole eight units; `crd_window_nv4_product`). Every other window tile - the flash
stamps, the chunked tiles, an untrained model's masked and gathering windows - multiplies f16 fragments off the shadow.

### An nvfp4 cache is served where a home installs it {#kv-nvfp4-serving}

**`kv_codec_serving_why` declines nvfp4 unless a home whose kernels read it is armed.** The CUDA home
installs its seat (`install_rdec_nvfp4_kv`) when it arms on a card of compute capability 120 or more (`FP4_RUNG_SM`, the first with the FP4 instructions),
the Vulkan home installs it on every device, and the Metal home answers where it serves - its mode required, or its decode the one selected (`metal_home_serves`): a
home switch resets the discrete homes' seats (`set_gpu_home`), and the Metal home's answer sits in none of them.
Everywhere else - the CUDA home on an older card, a process with no GPU home - an nvfp4 ask steps down by name as any codec
a model cannot serve does: to q8_0 where that serves, else f16. A plain CPU session steps down with them. A CPU driver of a
model family (`dasllama_cpu_attn`) takes nvfp4 where it is asked for and serves on the reference bodies, with a slow path line at its load.

**Where nothing names a codec, a Qwen4 model takes nvfp4 on a home that serves it (`default_kv_dtype_for`).** A Qwen4
model's K/V rows were trained under this cache; the loader marks one by its arch and a name that starts with `Qwen4` -
the file's `general.name`, or its first base model's, which is where a converted file keeps it
(`Config.kv_trained_nvfp4`) -, which leaves the arch's other models - Qwen3.8-Flash-Next - on the box's default. A
session, a pool and the mirror resolve `auto` through the one function, so they agree. A Qwen4 model is an indexer
model, so the codec serves it only on a home whose indexer seats read a block codec's mirror
(`install_rdec_qsa_block_codecs` on the discrete homes, the mode on the Metal home, `kv_qsa_block_codec_home`), and on all
three `auto` is nvfp4 for it.
