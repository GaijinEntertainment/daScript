# dasLLAMA Architecture - the CUDA home's decode attention wave

Companion to `ARCHITECTURE_GPU.md`; a section is cited by its anchor. This document carries how the CUDA home counts the
key pieces of a decode attention row - a number raced on the card, not derived from its SM count - and how its Q8_0 MMQ
leaf splits a small grid's reduction. The attention split itself - a
workgroup a (K/V head, slab of its query heads, key piece), the last piece combining - is
`ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split`.

### A row's key pieces fill a raced wave {#cuda-attn-wave}

**The wave is the workgroups one row's key pieces total, and the CUDA home races it per card and per mirror class.** Past
the unsplit form's reach a row's keys are cut into pieces, a workgroup each, so the pieces times the row's own
workgroups - one a K/V head and slab - is how much of the card one row asks for at once. The best total follows the card
and the stamp: an RTX 5060 Ti (36 SMs) reads its f16 row stamp fastest at 32 workgroups, slower at 48, faster again at
72 and slower past it, and its block-codec stamps fastest at 72 (`harness/cuda_attn_kv_lab.das` and its `--wave-race`). No count taken from the SM number holds both, nor does
either transfer to another card, so the count is measured where it serves.

**Two knobs hold it, `cud_attn_wave` for a float mirror (f16, f32) and `cud_attn_wave_blk` for a block codec (q8_0, tq4,
nvfp4).** They are raced knees of the runtime section (`ARCHITECTURE_MEASUREMENT_FAT_START.md#gpu-knees-mint`): the mint
and a box's first start run `cud_attn_wave_race` beside the short window's knee, the picks ride the box's tune file, and
`set_cud_attn_wave` / `set_cud_attn_wave_blk` pin them. The driver reads the armed mirror's knob where it prepares and
takes `attn_wave_nsplit`: the most pieces whose workgroups stay inside the wave, one at least and `DA_NSPLIT_MAX` at
most, so one wave serves every head shape - a row of four workgroups takes eight pieces under a wave of 32, a row of
eight takes four. A knob at 0 is unraced, and the driver keeps `da_nsplit` over the SM count.

**The box's CUDA picks hold for the compiler they were raced under.** The same kernel text builds into different code
under different NVRTC versions, and a stamp's standing against another moves with it: the masked wide tile's product
stamp reads twice the f16 stamp's time under NVRTC 12.8 on an RTX PRO 6000 Blackwell (188 SMs), where the two are 13%
apart under 13.4. So the mint
records the NVRTC beside the picks (`cud_raced_nvrtc`), the CUDA home names the one it compiles with once its device is
up, and under another compiler the knee, both waves, the masked tile's form and the MMQ split's grid read as unraced (`cud_picks_hold`) until
the knees are minted again. A section with no compiler on record holds under any. A model of `dasLLAMA_LLM` that loads
where one of the five picks is not on record, a wave is on record as 0, or none holds (`cud_picks_unraced`), races them all itself (`cud_race_picks`): the
box's file keeps them with the card they hold for (`cud_raced_on`; `ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file`), and a profile
applied after the race leaves them as they are. A profile that names one of the five replaces
them all and the compiler on record, and one that names a compiler alone changes nothing (`apply_cuda_picks`), so two that name all five
only between them leave the race to be run. One that names all five and their card is a race's whole record, a wave of 0 in it a kernel the card lacks.

**The race times the row stamps themselves.** `cud_attn_wave_race` runs the f16 stamp, then the q8_0 stamp for the block
codecs, over zeroed planes at a row of 32 query heads on 8 K/V heads of 64 - eight workgroups unsplit, so the splits it
times reach from 16 workgroups to 128 - attending 4096 keys. A count runs in turn each round, on two output planes
alternated; a count's figure is its best round, and the fewest pieces within two percent of the fastest win, since a
level count that asks for fewer workgroups leaves more of the card to another stream. The race holds no device bytes
past its end.

**The Vulkan home keeps its own rule.** It sizes the split from the row's workgroups and its wave (`vk_attn_wave`, the
SM count, an AMD device's compute units, or the `DASLLAMA_VK_ATTN_WAVE` pin).

### The MMQ leaf splits a small grid's reduction {#cuda-mmq-split}

**A window GEMM on the Q8_0 MMQ leaf walks its whole reduction width in one block a tile, so a site of few tiles leaves
the card idle for the length of that walk.** A mixer's down GEMM is the plain case: 8,192 wide and two tiles a 128 rows,
130 us a launch on an RTX PRO 6000 Blackwell (188 SMs) whatever the window. The leaf's split stamp (`q8_mmq_sk`,
`MmqT`'s `KSPLIT`) gives each piece of the width a tile grid of its own and a partial plane in the split scratch, and
the cm2 tiles' reduce sums the planes into the output: 26 us for that site (both a prompt's timed launches through
`harness/cuda_pf_probe.das` on Qwen4-35B-A3B NVFP4). A site splits where its grid is at most half the box's raced count
(`cud_mmq_split_tgs`, `crd_mmq_split`), into the pieces that keep the grid inside it, whole 256s, the partial planes
inside the scratch. `cud_mmq_split_race` prices the count on the shared rung table over one token tile; a card whose
SMs the whole grid already fills reads 0 and no site splits. The cell is `test_cud_q8_mmq_split`.
