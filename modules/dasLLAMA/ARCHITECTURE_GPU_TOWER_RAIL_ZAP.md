# dasLLAMA Architecture - GigaAM's Zapformer on the tower rail

Companion to `ARCHITECTURE_GPU_TOWER_RAIL.md`; a section is cited by its anchor. This document carries GigaAM's Zapformer
encoder (`ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zapformer`) on the GPU homes' rails: the descriptor every home's seat
reads, its GEMM records, the device block a Zapformer carrier's GPU-flavored image carries, the front's padded slabs, the
chain body, the language path and its plane, and the Vulkan, Metal and CUDA seats.

### The Zapformer's descriptor, records and device block {#zap-chain}

`dasllama_tower_chains_zap` holds what the GPU homes read of a Zapformer carrier: the descriptor (`TowerZap`, built
by `tower_zap_of` off a GPU image - the lane, the planes, the encoder's record, the mel's geometry; its `blob`, `dev`,
`devplan`, `kq_lane` and `kq_fmts` fields are the ones the FastConformer's upload and seat readers take, `vt_upload_fc_dev`
and `tower_fc_dev_seats`), its GEMM records (`tower_zap_recs`: one `Q8Region` a GEMM in seat order -
`zap_tensors`' GEMMs, both projections of each stack their own records - the element offset in the lane's GEMM plane, the
input width, the output rows) and the device block's bake (`tower_zap_dev_bake`). The bake writes the records through the
writer every chain's records share (`tower_fc_records_bake`): on the q8 lane the q8 pieces of the records, on the kq lane
the seats off the staging's own Q8_0 planes and its K-quant members' planes, on the f16 lane no GEMM piece - the image's
halfwords upload as stored. The pieces sit under the home's FastConformer prefix (`vk.fc.*`, `cu.fc.*`): a GigaAM image
carries one encoder. Beside them the bake writes the front's slabs (`#zap-front-slab`) and the device mel's twin piece
GigaAM's v3 front bakes too (`tower_ga_twin_bake`).

A Zapformer carrier's load - GigaAM-v4 and GigaAM-Multilingual alike - picks the image of the box's gigaam home, Vulkan, CUDA
or Metal, on the q8 lane unless the exact lane is pinned, a Q8_0 or K-quant carrier on its own planes (`gigaam_serves_q8`). The
Metal bake
(`tw_zap_bake`) writes its GEMM records on Metal's own pieces (`fc.q8`, or on the kq lane `fc.kq` and a bind a record,
`tw_kq_bake`), the front's slabs as the discrete homes lay them (`mt.zap.front16`, `mt.zap.fnorm`, `tower_zap_slabs_bake`)
off the leading rows of a Metal staging's ``devrows``, the mel panel (`ga.mel`), and an f32 CTC head's panel (`ga.ctc`) off
the rows behind the convs. A source load's meta carries the carrier's Zapformer record off its header (`gg_lane_meta` over
`gg_carrier_zap`), and every home's pick asks the chain's clip-free shape gate of it (`tower_zap_flavor_shape`): a carrier
whose front, stacks or language path the stamps do not serve fails the load on the GPU home asked, naming what the chain does not
serve - the CPU home serves it, never a CPU image in a GPU home's place. A
`.dlim`'s meta carries the lane alone - a Zapformer lane's one stack, no widths (`tower_zap_shape_known`) - since its home's
pick minted it off the carrier; it asks the CPU home unless that pick answers yes (`gg_load_dev`). A GPU-flavored mint (`mint_gigaam_model` with a
home) is tagged its lane's flavored tag (`register_tower_dev_tags` over the three `gigaam-zap-` lanes), and the CPU refuses
its encode by name.

### The front convs ride padded slabs {#zap-front-slab}

The front's three 3x3 convs run as im2col and the f16 GEMM on the GPU homes, so their weights serve as halves: a
GPU staging lays the three weights and their biases in its rows plane as stored (``front_on_rows``,
`zap_front_rows`), the f32 plane holds none of them, and the bake writes them as two slabs - every conv's weight rows as
halves [round_up(cout, 128)][round_up(cin x 9, 64)], conv1 then conv2 then conv3 (`<home>.zap.front16`), and the three
biases one after another as f32 with the output norm's ones row of `d_model` behind them (`<home>.zap.fnorm`,
`tower_zap_ones_off`), every pad zero (`tower_zap_convs` lays both). Every home's image carries that ones row as minted:
a home that binds the image's bytes without a copy has no upload to append one at. The carrier stores the
convs as f32 holding f16 values, so the halves are the carrier's own values: the bake refuses by name a weight that no
f16 holds, and converts none with a loss. The lattices are the f16 GEMM's: K a 64 multiple, and the weight rows on the
widest tile's 128-row weight tile, so a tile reads its conv's zero rows past `cout` and never the next conv's or past the
slab. Both f16 tiles store only the live [rows x cout] elements, so a conv's output rows are `cout` wide and the next
conv's im2col reads them at that pixel stride.

### The front on the device {#zap-front-chain}

The front body (`tower_zap_front`) is the CPU front's graph on the rail: GigaAM's device mel where the encode hands it the
raw samples (`tower_ga_mel`, the v3 front's), else the CPU mel rows uploaded; each conv the im2col of its geometry as
halves (`tower_im2col_zk1_cls`, `tower_im2col_zk2_cls`, the `ZAP_K1` / `ZAP_K2` pads), the f16 GEMM over its slab rows
and its bias with the carrier's activation (SwishR, or SiLU) off `fnorm`; the ConvNeXt's causal depthwise 3x3 over the
taps as stored (`tower_dw_conv_zk1_cls`), its two pointwise GEMMs on the f32 tile over the norms plane with the inner
activation between them (SwishL, or SiLU) and the residual with its bias (`tower_post_add_ln_cls`, the norm off); each
frame's rows channel-major (`tower_feat_shuffle_cls`) and the output GEMM with its bias on the f32 tile into `rows_out`.
The f16 activations - the mel and every conv's input rounded to halves for the GEMM - are the device front's one
difference from the CPU's f32 front. The im2col and depthwise stamps divide by a conv's output width, which is zero only
off an input no column wide: the front's gate (`tower_zap_front_ok`) admits a clip only where every conv's output is a
frame and a column at least, so no dispatch reaches a stamp with one.

The front's stages are the resident's front scratch at the clip cap's mel frames, with a pad row behind the output rows
(`#zap-fold`).

### The stacks on the device {#zap-stack-chain}

The chain body (`tower_zap_encode`) is the CPU encode's graph (`zap_encode`) on the rail, generic over it: the front, then
each stack's entry, its layers with the bypass gathered behind each (a FiLM ahead of it where the carrier names one,
`#zap-lang-chain`), its exit, and the output norm - the RMSNorm over the `fnorm` slab's ones row (`#zap-front-slab`) at
eps squared, times the carrier's scale. A layer keeps its input in `layer_in`; the first FFN
reads the stream, its in GEMM's bias and activation in place, its out GEMM's bias added at the seam (`tower_post_add_ln_cls`
with the norm off). The attention's [q | k] GEMM reads the layer input's RMSNorm, its rows roped in place over both halves'
heads (`tts_pk_rope_cls`, adjacent pairs) off `tabs`, the cosine rows then the sine rows of the encode's frames; the [v |
g_in | g_out] GEMM reads the stream, v gated into `v` by the gate rows of the same plane (`tower_gate_span_cls`), the heads
restrided onto the flash tile's width (`tower_attn_padded`, v at its own stride) and the core's output gate into `yd`
ahead of the out GEMM. The conv module copies u out of the [u | gate] rows (`tower_hpad_cls`), takes its column mean
(`tts_colpart_sum_cls`, `tts_colreduce_mean_cls`) times the mean weight (`tts_pk_row_scale_cls`), the biased centered
depthwise conv over the taps tap-major (`tower_ga_dw_cls`), and adds the mean row under the gate's sigmoid
(`tower_gate_span_row_cls`). The layer's close takes x - x0 (`tts_axpy_cls`), then x0 plus a quarter of it with the RMSNorm
into the stream (`tower_post_add_plain_cls`, `layer_in` the seam's residual). Every GEMM feeds its input right before it,
binds the kq lane's seat of its record, and lands in a plane sized at the cap rows.

Each stack seats its own site picks - the stream's `d`, the FFN's `ff`, the conv's `d2`, the attention's `qk` and `qkv`,
the exit's `unfold` - at its own widths and rows (`RAIL_SITES` picks a stack, `tower_zap_stack_sites`), so the schedule
walk and the dispatch read the stack's table (`tower_zap_rec`). The stacks share one head width, v as wide as q and a
head no wider than 128: one rope table serves every stack, its positions a prefix of the encode's frames. That gate reads
the carrier alone (`tower_zap_serves`), so the flavor pick asks it before a load maps an image; the encode adds the
clip's frame count (`tower_zap_shape_ok`).

Two inputs of the device encode are the host's: the rope tables (`zap_rope_fill`, filled where the frames outgrow them
and uploaded into `tabs` an encode) and the session language's rows (`#zap-lang-plane`, filled and put where the slot
moves). Neither reads the clip. The chain binds each as it binds the mel rows of a CPU-mel encode, and no device stage
computes them.

### The fold and the odd frame count {#zap-fold}

A stack of downsampling 2 reads the front's rows in `rows_out` as [ceil(T / 2)][2 d_model], the same bytes: at its entry
the half row behind an odd frame count is zeroed, which the output rows' pad row holds. Its exit adds the transposed
projection over the folded rows, the pad half row among them, and the next stack reads T rows; the rows past T are never
read and never copied out. A stage stop after a folded stack lands its rows unfolded, the pad half row among them
(`tower_zap_stop_land`).

### The language path on the device {#zap-lang-chain}

A language-conditioned carrier's chain adds the FiLM and the late fusion at the CPU encode's places
(`ARCHITECTURE_MEDIA_ZAPFORMER.md#gigaam-zap-language`), each on stamps the chain already dispatches. After a layer's
closing mix and ahead of the bypass, the FiLM that follows the layer (`zap_film_of`) multiplies the stream by its 1 + gamma
row (`tts_pk_row_scale_cls`) and adds its beta row (`tower_bias_act_cls`, no activation), both off the `lang` plane
(`#zap-lang-plane`), so the conditioned rows feed the bypass and the next layer. After the output norm the late fusion
lays each row beside the embedding into `feat` (`tts_concat_cls`, the embedding row broadcast to every row), runs
fusion.in's GEMM on the f32 tile over the blob as stored into `hg` with its bias and the ReLU in place
(`tower_bias_act_cls`), fusion.out's GEMM into `yo`, and adds it with its bias onto the output rows at the seam
(`tower_post_add_ln_cls`, the norm off). The fusion's GEMMs read the carrier's f32 weights as stored on every lane. The
clip-free shape gate holds the fusion GEMMs' input widths on the f32 tile's 32 lattice. A test's stage stop ends the chain
after a FiLM it names, after the fusion's input rows or after its hidden rows, and the seat lands those rows off their
own plane (`tower_zap_stop_land`).

### The session language's plane {#zap-lang-plane}

The rows a session's language decides - the slot's embedding and each FiLM's 1 + gamma and beta - are filled on the host
once a language change, as the CPU encode fills them (`zap_lang_ready`), and the seat puts them into its `lang` plane as
the state holds them: the embedding at 0, the FiLM rows behind it `zap_film_stride` apart (`tower_zap_lang_floats`) - an
upload into the resident's plane on a discrete home, a copy into the seat's resident buffer on Metal, whose memory the host
shares. The plane carries the key of the rows it holds - the image's planes key and the slot - so a second encode on the
same language puts nothing, a switch puts them once, and another image puts its own; each is counted
(`tower_zap_lang_uploads`). Only the host writes the plane, between command buffers, so it sits on the rail unbit as a
weight plane does - no dispatch of the chain writes it, so no hazard orders it. A carrier with no language conditioning
seats none.

### The Vulkan seat {#zap-encode-seat}

`vt_zap_encode` (on the `gigaam-zap` resident) runs the encode in one command buffer: the device mel off the raw samples
(the CPU mel rows uploaded where the encode hands none), the front, the stacks, the output norm and a language-conditioned
carrier's late fusion, a block cut after the front and ahead of every layer (`rail_block_cut`: one submit a layer on an
integrated GPU), then the rows copied out and left on the device as the FastConformer handoff's rows
(`rows_handoff_land`), which the CTC head and the transducer read device to device under the encode's generation
(`enc_gen`). Its planes upload as the FastConformer's do (`vt_fc_planes`, as stored), the
slabs beside them, the language rows where their slot moved (`#zap-lang-plane`); the stacks' scratch sits at the cap rows
of the frames at the widest stack's widths (`tower_zap_widths`, the fusion's rows among them) beside the front's, built
and released apart from it. One seat table covers the front's and the stacks' planes, each on one hazard bit of its own:
the front's stages, the output rows, the layer input, the bypass and the column statistics take the block set's bits of
planes the Zapformer never seats, and the language rows none. The encode serves the q8, kq and f16 lanes on the cm2 feed;
a test's stage stop (`set_gigaam_zap_dev_stop`) ends the chain after the stage it names and copies that stage's rows off
their plane into a host buffer of their own, the device rows left unhanded.

### The Metal seat {#zap-metal-seat}

`tw_zap_encode` runs the chain body on the Metal rail (`MtRail`) over the Metal image's pieces in one command buffer: the f32
plane, the front's slabs, the mel panel, the f16 lane's halfwords and the GEMM slabs bound without a copy. It records GigaAM's
own Metal mel off the raw samples into the `mel` plane in the same command buffer (`tw_ga_mel_enc`; the CPU mel rows uploaded
where the encode hands none) and calls the body with its device mel off, so the rail's mel stamps the body's `tower_ga_mel`
dispatches - like the bf16 weight arm of `rail_mm32` and the requant feed of `rail_site_feed` - are arms the Metal rail fails by
name where one is reached.

No schedule rides the Metal rail: the q8 and kq tiles read a GEMM by its record (`rail_mm_kq`), so the seat binds each of the
image's records in seat order onto the rail (`tw_zap_recs_bind`) - on the q8 lane the slab byte its region names in
`fc.q8.offs`, on the kq lane its bind in `fc.kq.binds`, a Q8_0 seat in `fc.q8` and a K-quant seat in `fc.kq` - kept while the
image and its slabs' buffers stay. Every plane is taken from the tower's pool per encode: the front's at the clip's frames, the
stacks' at the cap rows of the frames and the widest stack's widths as the Vulkan seat's scratch, the K and V panels as f32
(`rail_fa_kv32`), and the attention's score and row-statistics planes at the widest head count. The output rows are taken
apart from the rest at the cap rows with the fold's pad row: a whole encode reads them back into ``st.x`` and holds them on the
device as the tower's encoder rows (`tw_rows_keep`), which the CTC head and the transducer read device to device under the
encode's generation (`enc_gen`), each CTC head counted by the rows it read (`metal_tower_ga_ctc_stats`). A test's stage stop
lands that stage's rows off their plane and holds none. A language-conditioned carrier's FiLMs and late fusion run in the
shared body off the seat's `lang` plane (`#zap-lang-plane`), seated on the rail where the carrier names a language.

### The CUDA seat {#zap-cuda-seat}

`dasllama_cuda_tower_zap` holds GigaAM's install on the CUDA home: its encode hook and its flavor route a Zapformer image to the
Zapformer seat and a v3 image to the FastConformer seat (`dasllama_cuda_tower_fc`). `cuz_encode` runs the encode on the home's
stream as one chain (`cut_chain`, replayed from a captured graph): the device mel off the raw samples (the CPU mel rows uploaded
where the encode hands none), the front, the stacks, the output norm and a language-conditioned carrier's late fusion;
`rail_block_cut` cuts nothing on this rail. Its resident is the FastConformer's `CufResident` - the image's planes uploaded as
stored under the same key (`cuf_planes`; the Zapformer's taps ride the f32 plane), the front's slabs, the mel's twin piece and
filterbank, the kq lane's member pairs and seats - with the Zapformer's own planes by role beside it (`CUZ_ROLES`: the layer
input, the bypass, the column statistics and the `lang` plane). The front's stages grow to the clip's mel frames
(`tower_zap_front_bytes`), the stacks' scratch to the cap rows of the frames at the widest stack's widths, the padded attention
panels' K and V as halves (`rail_fa_kv32` false: the flash tile reads f16 panels). On the q8 and kq lanes each stack picks its
sites whole in k (`cut_pick`, `RAIL_SITES` picks a stack), every q8 tile built and on the kq lane each member's tile at the
pick's column, and the schedule walks every record over its stack's picks (`tower_zap_rec`); the f16 lane picks no site and
walks no schedule. A whole encode reads its rows back into ``st.x`` and leaves them on the device as the FastConformer
handoff's rows (`cuda_tower_fc_rows_land`), which the CTC head and the transducer read device to device under the encode's
generation; a test's stage stop reads that stage's rows off their plane and leaves none. The flavor pick asks the shape gate of
a meta that carries the carrier's encoder, then the lane (`cuda_gigaam_lane_serves`) and every class the chain dispatches on
both activations at the carrier's head width - both widths for a `.dlim`'s meta (`cuz_chain_classes`) - each missing failing
the load by name.
