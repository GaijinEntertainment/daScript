# dasLLAMA Architecture - format, load and CPU-tier file charters

Companion to `ARCHITECTURE.md` beside `ARCHITECTURE_ENGINE.md`; a section is cited by its
anchor.

### Formats and data movement {#formats-and-data-movement}

- **`dasllama_plane.das`** - the borrowed-plane vocabulary: a plane is a pointer into a prepared
  image plus its element count; the image owns the bytes, a carrier owns nothing but its backing.
  Requires nothing in dasllama - the image rail binds planes, every carrier holds them.
- **`dasllama_kqformat.das`** - format IDENTITY: the `KqFmt` enum, the per-format descriptor table
  (plane strides, block geometry, stream codes), format predicates, and the shared decode
  tables the grid and codebook formats key off - each as a builder function (`iq3s_grid()`,
  `iq4nl_lut()`) for kernels that may run on a team lane, plus a global twin - a `let shared`
  table the stamped row kernels read (`IQ3S_GRID`, `IQ1_EIGHTHS_GRID`), or a plain `let` for tests and
  oracles; a stamped kernel reads the nibble levels from `rm_levels16` instead
  (`ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-nibble-levels`) - the `KqTag_<fmt>` tag family (one empty struct per
  member, the LAST parameter of every per-format overload family), the `kq_fmt_stamp` call
  macro that binds a member's tag per arm, the `kq_tile_stamp` call macro that stamps a kernel
  home's per-member pick ladders over the enum (with `kq_tile_stem`, the per-32 formats' stamp
  spelling) and its format-free twin `stamp_ladder`, which stamps a ladder over any word list
  keyed by ordinal (the flash and decode attention stamps), the `[grid_words]` annotation that bakes a codebook table into a kernel home's word
  accessor, the `[b32_portable_slots]` annotation that generates each `kq_dense_b32` member's three portable CPU kernels and their `register_b32_portable` calls
  (here, not in `dasllama_math_default.das` where it is used, because a macro and its use site need separate modules), and the `KQ_CM2E_ALIASES_M` roster of the formats whose expert column the m stamp serves - the format-keyed facts every kernel home reads. It requires nothing else in
  dasllama, because it is the taxonomy everything keys off. ONE id space - the enum; integer ids
  exist only at the IR/kernel-param boundary. `kq_sb` is the superblock-lattice predicate: a
  `fmt != q8` test does not imply the lattice, so branch on the predicate.
- **`dasllama_convert.das`** - every tensor format CONVERSION: quantize/dequantize/transcode/encode,
  codec byte readers, numeric widen/narrow - regardless of platform or caller; plus the Q8_0/Q4_0
  format identity itself (block geometry, scale layout, the quantization-quality detector).
  Metadata-coupled drivers (GGUF lookup, threading, guards) stay with their containers and
  dispatch in. ONE carve-out: a conversion that IS a KV-cache format's store/read half lives with
  its codec family (sec. below).
- **`dasllama_repack.das`** - every disk-order -> compute-order kernel-LAYOUT transform (grp
  interleaves, disk-order extractors, panel unpacks, the f32 conv weights' tap orders
  `repack_conv_out_tap_in` / `repack_conv_in_tap_out`, the transducer's gate and joint orders
  `repack_lstm_gates` / `repack_joint_cols`), any format, any platform. A transform here
  takes plain arrays or pointers: the file read before it and the cache the result lands in stay
  with their family. Number sources
  (tune stamps, bake overrides) stay with their owners and pass plain parameters in.
- **`dasllama_kv_codec.das`** - the KV-cache runtime codec, one family per cache format, kept
  WHOLE: store (quantize), read (dequant), the attention score dot, and the V-accumulate axpy all
  share the format's block byte geometry (the block byte counts a kernel home reads as module `let`s,
  `KV_Q8_BLOCK_BYTES` / `KV_TQ4_BLOCK_BYTES` / `KV_NVFP4_BLOCK_BYTES`, sit beside the tag in `dasllama_kv_dtype.das`, which this
  module requires), so a layout change can never span the codec and its dispatch. These are
  per-token and per-tokenxposition `[tuned]` hot kernels, not load-time converters. The tq4 FWHT
  rotation and sign vector live with their family; nvfp4's are plain reference bodies: the device kernels' oracle, a pass's host reader, and what a CPU driver that is asked for nvfp4 serves on. Codec DISPATCH (`KVDtype`) stays at common's
  `kv_store_row`/`kv_load_row`/`kv_dot`/`kv_axpy` seam; the f16 row converts are the generic pair
  in `dasllama_convert` because they are dual-use beyond the cache.
- **`dasllama_kv_dtype.das`** - the codec tag (`KVDtype`), the block codecs' byte counts the kernel
  homes stamp (`KV_Q8_BLOCK_BYTES`, `KV_TQ4_BLOCK_BYTES`, `KV_NVFP4_BLOCK_BYTES`, and nvfp4's whole group `KV_NVFP4_GROUP_BYTES`), the tq4 and nvfp4 pointer newtypes (`TQ4B`, `NVFP4B`) and
  the `kv_codec_side` stamp: a call macro that clones its block once per codec with the byte
  pointer read as that codec's element type behind a runtime ladder. Every attention wrapper
  that hands a worker a typed cache pointer (`attn_head_decode_d`, the three prefill `_d`
  wrappers, the slice pair, the flash-decode witness) nests one stamp per side, so the K x V
  matrix is written nowhere and a new codec is one arm in the macro. A leaf module - only
  daslib requires - so its macro context stays cheap.
- **`dasllama_rope.das`** - RoPE angle and TABLE GENERATION: the theta schedule, `rope_freqs`,
  fscale/mscale, every materialized layout - pure functions over plain parameters. Model-facing
  wrappers stay in common. APPLICATION kernels stay with their backends: the CPU `rope_scaled_*`
  leaves and the GPU fused rope-store kernels are shape-specialized deliberately, and
  single-sourcing them is generator-rail work, never a hand-merge. Float multiply order in the
  builders is contractual (parity-pinned).
- **`dasllama_gguf.das`** - the GGUF container: KV/tensor descriptors, the byte-level reader, the parts of a split model, the mapping, the record writers and rewritten head a file written from another takes, and the load's
  NextN head ask. Codecs live in `dasllama_convert`; this file finds bytes, it does not decode them.
- **`dasllama_safetensors.das`** - the safetensors snapshot source: a checkpoint folder's header parse, and the GGUF meta it synthesizes for each family it maps - llama, qwen35, qwen35moe and qwen4exp in the MLX and the transformers layouts, the DFlash2 drafter's folder - with their tokenizer KVs (`ARCHITECTURE_ENGINE_FORMATS_MLX.md`).
- **`dasllama_layout.das`** - disk-format -> compute-layout transforms at LOAD scope: the blob
  transform, the CPU repack walkers, the GPU tier gathers, the per-region Q8_0 quants and
  halfword scales -> Metal-34B block writer (`q8_region_to_metal_blob`), the GGUF Q8_0 blocks'
  split into the quant and f16 scale planes (`q8_repack`, the Vulkan assistant drafter's upload form), the VAD's
  device weight slab (`vad_build_slab` and its offsets record `VadSlabOffs`), a K-quant leaf's Metal bind offsets (`kq_bind_offs`), and the refusal
  half (`can this model take the blob form`) split out so the image writer can commit without
  loading.
- **`dasllama_tokenizer.das`** - the tokenizer facade: backend selection off the GGUF metadata and
  the one encode/decode/piece surface models and the chat layer call. Re-exports both backends, so
  a consumer requires this file and never picks a backend by hand. `REVIEW.das`'s
  `check_unicode_tables_stamp` hashes `dasllama_unicode.das`'s RANGES and WS literals against
  `UNICODE_TABLES_HASH` and licenses no names: the tables change only through a retranscode of the
  reference checkout's unicode data, and the re-stamp is the regeneration's receipt.
- **`dasllama_unicode.das`** - the codepoint tables (RANGES, WS) and the UTF-8 codepoint helpers over
  a `string` the tokenizers and the TTS front end share: classification, `cpt_count`, the
  decode/encode of one codepoint; and the two byte-span helpers every reader of a byte array shares,
  a span as a string (`bytes_str`) and two spans compared as unsigned bytes (`bytes_compare`).
- **`dasllama_spm.das`** - the SentencePiece backend: score-greedy merges over vocab pieces (Llama-2, Phi-3, Gemma), the unigram Viterbi arm
  over the same pieces (`unigram_encode`, GGUF `"t5"`, `ARCHITECTURE_POCKET.md#pocket-tts`'s tokenizer), `<0xXX>` byte fallback, and the
  model-file reader with its charsmap normalizer (`load_spm_model_file`, `ARCHITECTURE_TRANSLATE.md#nmt-charter`). A byte piece is found by
  its NAME (`byte_piece_id`, one of the derived tables), never by arithmetic on the byte: Llama-2 and Phi-3 keep the byte pieces at 3 + the
  byte, Mistral v0.3 after its 768 control tokens, and a vocabulary with no piece for a byte it must spell panics, as the reference throws.
- **`dasllama_bpe.das`** - the byte-level BPE backend (Llama-3 / tiktoken family): vocab load, the
  GPT-2 byte alphabet, ranked merges, encode/decode. Split from SPM because the two algorithms
  share no state (their twin merge heaps are `ARCHITECTURE_ENGINE_FORMATS.md#bpe-merge-heap`'s); a third merge algorithm gets a fourth file. Two sanctioned family-name tests
  live here rather than in `dasllama_pretok`: the `pre`-name selector inside `bpe_encode`, and the
  gemma-4 newline-run split in `bpe_encode_spm_space`; `load_bpe_tokenizer_gguf`'s per-family
  metadata defaults are the third and last. A GGUF without `tokenizer.ggml.add_bos_token` takes
  upstream's per-pre default (`bpe_pre_adds_bos`): the pres on its list - the llama3 family,
  tekken, chameleon, a few smaller ones - prepend BOS, every other pre - qwen2, qwen35, gpt-2,
  gpt-4o among them - prepends none. The
  default matters: a Qwen hybrid fed a leading `<|endoftext|>` degenerates for the whole
  generation, and the unsloth Qwen3.8 conversions omit the key. `tokenizer.ggml.add_eos_token` has
  no per-family default and both backends read it: absent, no EOS is appended; present and set,
  `encode` ends every text with the EOS - the row an embedding model's last-token pooling reads (Qwen3-Embedding ships the key on,
  with `{arch}.pooling_type` = last, which `Config.pooling` carries for `embed`).
- **`dasllama_pretok.das`** - the pre-tokenizer: one hand-compiled split function per family
  (llama3/qwen2/qwen35, gpt-2, gpt-4o, tekken), selected by the BPE `pre` name. Regex-port growth
  lands here, never in the merge engine - the two change for different reasons (new model family
  vs. algorithm work). Every arm with an on-disk upstream corpus vocab is gated by its case in
  `test_tokenizer.das` (llama3, qwen2, qwen35, gpt-2); tekken has no corpus case, and gpt-4o is
  pinned by frozen ids in `test_parity.das` only. It also holds the BERT pre-tokenizer
  (`pretok_split_bert`) the WordPiece backend calls: words over the classes its tables give - a
  space ends a word, a punctuation mark or a CJK ideograph is a word alone
  (`ARCHITECTURE_TTS_FRONT_END.md#wordpiece-tables`).

### The two tokenizer backends carry twin merge heaps {#bpe-merge-heap}

`bigram_merge_heap` (`dasllama_bpe.das`) and `spm_merge_heap` (`dasllama_spm.das`) each merge a whole symbol run through a max-heap over candidate pairs, O(n log n) where the sequential rescan is O(n^2): BPE's priority is the negated merge rank (lowest rank first), SPM's the piece score; an entry whose endpoint merged since it was pushed fails the adjacency+id guard and is skipped, so the ids are the rescan's exactly, `-2` dead slots compact out and SPM's `-1` survives. The two bodies stay twins on a measurement: served from `dasllama_bpe.das`'s JIT partition - as one function, and as a generic stamped per backend with its helpers left in that module - SPM encode read 5% to 19% slower than its own copy; each heap lives in the partition of the encode that runs it.

### The RoPE table builders are one fill over a position source {#rope-one-fill}

Every materialized cos/sin table is the same fill; the position source is what differs. A source answers two questions - which axis half-dim j reads (`rope_axis`, once per j) and what position row pi sits at on that axis (`rope_pos`) - and the vision grid adds a third, its restarted frequency ladder (`rope_freq_of`). `freq[j]` and the axis hoist out of the row loop and `mscale` folds in at the fill, for NORM and NEOX alike.

### The per-format plane table is the Model's only fixed-size array {#model-plane-table-dim}

`Model.kq : KqPlanes[KQ_FMT_COUNT]` is the one `dim` field a `Model` carries, so every `apply` walk over it - the finalizer, the image build, the image parse, the layout describe - spells its plane-table arm as the `typeinfo is_dim(field)` branch and reaches each element's arrays from there. The table's interleaves serialize in enum order, so an appended `KqFmt` member lands last and no earlier slot moves.

### The per-32 rail is one kernel body over a format tag {#per-32-rail}

The per-32 formats (`q51`, `iq4nl32`, `q4032`, `q5032`, `q20`, `q10`) sit off the superblock lattice: 32-weight blocks, Q8_0-form
activations, dedicated `Model` plane pairs (`ARCHITECTURE_IMAGE.md#image-kq-table-sb-only`), and in `dasllama_math_default.das`
one body per kernel shape (`b32_batch_kernel`, `b32_groupn_kernel`, `b32_batch_groupn_kernel`) generic over the `KqTag_<fmt>` it
takes last - the tag picks the strides, the row expand, the grp scale gather and the expanded-row dot; the two 5-bit members share
q51's leaves under a level and fold arm (`b5_level`, `b5_fold`). Every per-format seat around them is a table indexed by
`int(KqFmt)` - the backend's `B32Slots` (`KernelBackend.b32`), the layout and stream hooks - read by one fmt-taking call
(`matmul_b32q8_*`, `mm_b32_pre`, `b32_planes_of`), the planes reached through `kq_plane_pair`. `iq4nl32` is the IQ4_NL disk block
served per-32 and `q4032` the Q4_0 one: `kq_fmt_row_ok` chooses each for a plane whose rows are off the 256 lattice and on the 32
lattice (the superblock members `iq4nl` and `q40` serve a `% 256` row), `q51` and `q5032` keep their tags on any 32-multiple row -
Q5_0 has no superblock member - `q20` on any 64-multiple row and `q10` on any 128-multiple one. Every site takes that one rule - dense, expert and table planes
alike (`#per-32-tables`). The codebook levels are int8, so a q8 requant of an IQ4_NL, Q4_0 or Q5_0 block would be value-exact: the
per-32 form's gain is bytes - 18 or 22 a block against 34 - not precision. A `KqDesc.ssb`-byte scale unit serves `KqDesc.sgroup`
32-blocks (1 on every member but `q20` and `q10`, whose f16 d serves the two of a 64-weight group and the four of a 128-weight one), and `KqDesc.disk_bytes` is one unit's
blocks' bytes on disk, the transcode's unit: `kq_soff` is a block's scale offset and `kq_sbytes` whole blocks' (on a tag
`b32_soff` / `b32_sbytes`, on a device row `dev_scale_off` / `dev_scale_bytes`); `kq_ssb` panics where `sgroup` > 1.

### The table planes serve per-32 like the dense ones {#per-32-tables}

`kq_tag` is one rule for every site: the disk type's member, kept where `kq_fmt_row_ok` admits the
row, else q8 with the demotion logged. So the token table, the classifier, the NextN eh_proj, the
deltanet five and the shared expert's triple carry a per-32 tag on the same terms as a dense
plane, and each home reads it in that form: the CPU through `embed_b32_row` and the per-32 arms of
`mm_f` / `mm_b_f` (`mm_cls` included); Vulkan through the `Blk32GemvRunT` leaves - the token gather
is its `EMB` axis, the classifier and the driver's sites `resident_plane_ok`; Metal through the
`MetalBlk32GemvT` stamps and the `MetalEmbedB32T` gather. A tied per-32 table is the classifier's
plane at `wcls_off`; an untied one sits past it at `emb_kq_off`.

`q4032` is the member a Q4_0 row off the 256 lattice serves as, `q5032` the member every Q5_0 row
serves as, `q20` and `q10` the members every Q2_0 and Q1_0 row serves as:

| | q4032 | q5032 | q20 | q10 |
|---|---|---|---|---|
| disk type | GGML Q4_0, 18 bytes a 32-block (f16 d, 16 nibble bytes) | GGML Q5_0, 22 bytes a 32-block (f16 d, qh u32, 16 nibble bytes) | GGML Q2_0, 18 bytes a 64-weight block (f16 d, 16 code bytes) | GGML Q1_0, 18 bytes a 128-weight block (f16 d, 16 sign bytes) |
| planes | `q4032q` 16 nibble bytes a block (`Q4032_QB`), `q4032s` the f16 d (`Q4032_SB`) - iq4nl32's split | `q5032q` the 16 nibble bytes then the qh word (`Q5032_QB`, q51's quant form), `q5032s` the f16 d (`Q5032_SB`) | `q20q` 8 code bytes a block in the disk order (`Q20_QB`), `q20s` the group's f16 d (`Q20_SB`), one a 2-block unit (`Q20_SGROUP`) | `q10q` 4 sign bytes a block in the disk order (`Q10_QB`), `q10s` the group's f16 d (`Q10_SB`), one a 4-block unit (`Q10_SGROUP`) |
| code | `q - 8` (`q40_lut`, -8..7), the linear twin of iq4nl32's codebook | `q - 16`, q = nibble \| qh bit << 4 (-16..15), signed: no activation sum enters the fold | `q - 1` (-1..2), element j's 2-bit code at bits (j % 4) x 2 of byte j / 4 (`q20_level`) | +1 where element j's bit (bit j % 8 of byte j / 8) is set, -1 where it is clear (`q10_level`); the plane dequant and the scalar dot are q20's bodies over the tag (`lowbit_level`) |
| CPU | the `q4032q8_tile_gen` `[tune]` family (iq4nl32's permutations and fallback, its own layout and GEMV companions, `b32g_tile_template` bound to the format), the portable per-32 bodies the hand tiers' slots and the controls | the `q5032q8_tile_gen` family (q51's grid and fallback, `b32g_tile_template` bound to the format: q51's nibble+qh unpack re-centred, the signed lattice, iq4nl32's fold), the portable bodies (`expand_q5032_row`, `dot_iq4nl32e`) | the row-major `q20q8_rm_gemv_gen` family (`b32_rm_gemv_template` bound to the format, its width deciding the form, `ARCHITECTURE_CPU_KERNELS.md#q20-code-spreads`) and its reference `dot_q20q8_scalar`, serving every CPU site through the gen tier's `B32Slots` row over the disk-order planes (interleave 1, no repack, `ARCHITECTURE_CPU_KERNELS.md#q20-device-layout-walk`); the portable bodies (`expand_q20_row`, and `dot_iq4nl32e` over the row's units spread a block each in the worker's scratch, `b32_block_scales`) every other backend's slots | the row-major `q10q8_rm_gemv_gen` family (`b32_rm_gemv_template` bound to the format, its width deciding the form, `ARCHITECTURE_CPU_KERNELS.md#q10-sign-tests`) and its reference `dot_q10q8_scalar`, on q20's walk and `B32Slots` row over the tag; the portable bodies (`expand_q10_row`, `dot_iq4nl32e` over the spread units) every other backend's slots |
| Vulkan | the Blk32 leaves (`q40_signed_word`), the cm2 S/E stamps and the KHR tile (`Q4032Cm2T`), the `EMB` gather | the Blk32 leaves, the cm2 S/E stamps and the KHR tile (`Q5032Cm2T`), the `EMB` gather | the Blk32 leaves over the half's one code word (`blk32_q20_quad`: each byte's four codes spread to byte lanes, `q20_byte_lanes`, then signed, `q20_signed_word`), the group's d a half-word by the group's parity, the cm2 l/m/s stamps and the KHR tile (`Q20Cm2T`, over `LowbitCm2BaseT`), the int8 tiles (`Q20MmqT`, over `LowbitMmqBaseT`) - both bases reading the group's d through `blk32_sword` / `blk32_scale`, the `EMB` gather; CUDA stamps the same Blk32 and cm2 templates, no MMQ or rows leaf | the Blk32 leaves over the block's one sign word (`blk32_q10_quad`: each nibble's four bits spread to 0/1 byte lanes, `q10_bit_lanes`, then signed +-1, `q10_signed_word` over q20's recentring), the four-block group's d a half-word by the group's parity, the cm2 l/m/s stamps and the KHR tile (`Q10Cm2T`, over `LowbitCm2BaseT`), the int8 tiles (`Q10MmqT` over `LowbitMmqBaseT`, +-1 lanes; `BITS01` the 0/1 staging under the min term), the `EMB` gather; CUDA stamps the same Blk32 and cm2 templates, no MMQ or rows leaf |
| Metal | iq4nl32's stamps under `Q40L`: the GEMV and its K-split, the small-batch forms, `mul_mm`, the routed GEMV and tiles, the gather | iq4nl32's stamps under `Q50`: the GEMV, its K-split, the routed GEMV and the small-batch forms over a 32-entry `q - 16` table; the gather and `mul_mm` decode `q - 16` directly; the routed tensor twins on q51's staging under `Q50` | the affine per-32 stamps under `LB = 2`: the raw 2-bit codes through the (scale, bias) arm, the pair `lowbit_unit` times the group's d (`lowbit_group`, one d a two-block unit; `b32_lowbit_q4` a lane's four codes) - the GEMV with its K-split, wide and fused forms, the small-batch forms, `mul_mm` and its tensor twins, the routed GEMV and tiles, the gather; a plane binds on a whole scale group whose bytes sit on the 16-byte grid (a 512-element offset) | q20's stamps under `LB = 1`: one sign word a block, `2 d q - d`, one d a four-block unit; a plane binds on a 1024-element offset, a row and a routed expert whole 128-weight groups |
| ids | enum 18, stream tag `Q4032_STREAM_TAG`, no gemm schema | enum 19, stream tag `Q5032_STREAM_TAG`, no gemm schema | enum 26, stream tag `Q20_STREAM_TAG`, no gemm schema | enum 27, stream tag `Q10_STREAM_TAG`, no gemm schema |

### The load and image rail {#the-load-and-image-rail}

**`dasllama_load.das`** is the GGUF load walk: metadata to `Config`, the plane layout, disk-format
detection, the eager and streamed conversion ladders, the load entry points, and the page touch of a mapped table (`touch_ngram_table`, `touch_token_table`). It owns nothing the
forward path touches at run time - a loaded `Model` is the whole handoff - and it requires
`dasllama_common` back for `Model`/`Session`, so the transformer umbrella requires it `public` and
breaks the cycle. That re-export is what keeps every consumer on the facade. A file carrying a tensor
type the reader has no arm for (Q4_1) is declined before any plane is read,
the panic naming the tensor and its type (`gguf_decline_unread_types`). Every big-weight
conversion is accounted as it runs (`conv_account`, on both the eager and the streamed ladder),
and a load that converts ends with the report: the file's bytes, then each (disk type ->
conversion kind) as bytes on disk against bytes served with the delta, biggest overhead first,
and the count of demotions to the q8 rail, each reported by reason
(`ARCHITECTURE_ENGINE_FORMATS_TERMS.md#mint-demotions`). The delta column is where a served form costs more than the file - a
decoded scale row, an f32 copy of a quantized token table - and it is read as a number, not
inferred from image sizes. A hybrid's deltanet planes - qkv, z, out, beta and alpha - carry the
file's format on every load, whatever backend is armed: one plane a tag, no q8 transcode beside
it, the CPU chain and the Metal drivers each reading it in that format. The one exception is a
grouped (qwen3next) file's out plane, whose input columns the load permutes across superblocks,
so the q8 transcode is its only form. A dense or routed plane whose disk type no `KqFmt` member carries - F16, BF16,
F32, a family folder's F8_E4M3, and MXFP4 outside a routed stack - is the q8 transcode on every home, the CPU and both devices; the routed stacks
MXFP4 on disk, the gate and up stacks apart or as gemma-4's fused gate_up stack, load as the native-MXFP4 planes
(`experts_mx4`). No stocked gemma file carries such a dense or routed plane. An encoder tower's GEMM planes take the
tower's lanes (`ARCHITECTURE_MEDIA.md#tower-weight-lane`), each form ledgered here: the q8 lane, the default on every
GPU home - Vulkan, CUDA and Metal - with the chat towers included, is a Q8_0 requant of
the file's F32, F16 or BF16 GEMMs at default levers - a
converted copy the tower's image carries; the f16 lane's halfword plane, rounded from F32 or BF16 and saturated to the
f16 range, is a converted copy only a pin reaches (`set_*_q8(false)`, `set_asr_fp32`, `set_asr_tower_fp32`); GigaAM's
halfwords are its carrier's own F16, a served form; on Parakeet's kq lane the K-quant and Q8_0 tensors are the file's own planes and its float GEMMs - the F16 pointwise convs, the front's channel mixes - a Q8_0 requant the image carries (`ARCHITECTURE_MEDIA_ASR.md#parakeet-kq-seats`); a chat tower on a box with no GPU tower reads the file's f32 rows. A routed layer's router rows and its shared-gate row, F32 or BF16 on disk, are f16 halves on a discrete home and in the Metal blob at default levers - a converted copy the lane or the blob carries, with no f32 row beside it (`Model.router16blob`, `ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token`); the CPU home reads the file's f32 rows, and a router the file quantizes keeps its format on every home (`Model.router_fmt`), but not in the image of a `modules/dasLLAMA_LLM` family (`exact_plane`): there it is floats, half ones on Metal and whole ones on the CPU, whatever the file has. An indexer model's indexer q and k projection rows, F32 or BF16 on disk, are f16 halves on the Vulkan home and in the Metal blob - a converted copy the image carries (`Model.qsa16blob`; the Metal blob holds no f32 copy of them, `Model.idx_q_offs` -1); the CPU home reads f32 rows. A draft head file's float linears are minted into the trunk router's affine member, the 35B-A3B pack's 8-bit one, and its 4-bit per-expert modules into Q5_1 stacks - converted copies its image carries (`ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-head-file`). A DFlash drafter's float tensors (F32, F16, BF16) are minted into a converted copy its lane's image carries - Q4_K on the Metal lane where a matrix's rows are whole 256-element superblocks, Q8_0 on every other lane and row (`dflash_float_fmt`, `ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image`); no knob serves the floats as stored.
The Russian stress-context model's f32 layer GEMMs follow the TTS lane (`tts_serves_q8`): on the q8 lane they are a Q8_0
requant minted at load and held in RAM, with no image; its K-quant layers serve the file's own planes on either lane
(`ARCHITECTURE_TTS_FRONT_END.md#tts-stress-lanes`).
A StyleTTS2 carrier's quantized lanes are minted from its f32 file at the image bake, a converted copy each lane's image
carries: Q8_0 at default levers, the recipe's Q4_K and Q6_K groups beside Q8_0 where a load asks the recipe lane
(`ARCHITECTURE_TTS_FORMATS.md#tts-recipe`) - or they are the tensors of a file that stores the lane's weights, served
forms a load mints nothing from (`ARCHITECTURE_TTS_FORMATS.md#tts-stored-file`); a Pocket file's own Q4_K, Q8_0 and F16-table tensors are served forms
(`ARCHITECTURE_POCKET.md#pocket-q8-file`), and the TTS GPU seats read every one of them as stored, a kernel member widening it (`ARCHITECTURE_GPU_TOWER_TTS.md#tts-st2-seats`).
Every `load_big` call names the form it
fills - the plane's tag, or the `KqFmt` member a conversion serves - so the conversion reads at the call;
`REVIEW.das`'s `check_load_big_format` reds a call with no format, and licenses no names.

- **`dasllama_image.das`** - the prepared-model `.dlim` rail, and it is ONE rail
  (`ARCHITECTURE_IMAGE.md#there-is-one-way-to-load-a`). Nothing
  outside this file may read weights into a live carrier; image backings are released only
  through the single release path in `dasllama_common` that the carrier finalizers call - never
  an ad-hoc unmap.

A split NextN/MTP head (the published split-head layout: an `mtp-<model>.gguf` beside a trunk
converted without its head) rides the load as the LAST shard of the trunk's shard walk: `gguf_shard_paths` appends the
`mtp-<trunk basename>` sibling, or the `DASLLAMA_MTP_HEAD` file, and `parse_gguf_meta_shards`
promotes the head shard's `nextn_predict_layers` onto the meta when the trunk's KVs lack it. The
head's `blk.<n_layers>.*` tensors are the draft block; its copies of the trunk's embedding,
classifier and final norm are dead by construction (tensor lookup is first-match and the head
is last). The prepared image folds the head's name and size into its path hash, so the
trunk-only and trunk+head images never collide and one image file serves both trunk and head.

### The token table and the shared expert carry their own planes {#kq-token-table}

The token table is one plane in the file's format wherever its tag is a `KqFmt` member
(`emb_kq`): tied, the classifier's plane at `wcls_off`; untied, its own plane at `emb_kq_off`,
repacked with its format's plane like every region of it. No fp32 table rides beside it, and the
CPU's `embed_row` and the devices' row gathers read that plane, tied or untied: the Vulkan
window and token commands gather an untied table's rows on the device off its plane as the Metal
drivers do. A q8 load holds a Q8_0 table as its q8 rows (`emb_q8`, at `emb_q8_off`), and so a tied table whose disk
type no member carries (F16, BF16, F32), minted once as q8 on every home: one table, the classifier's plane at `wcls_off`
(`cls_q8`, `emb_q8_off` = `wcls_off`, the CPU embed's row read through its grp<mr> interleave, `embed_q8_row`). A file declaring an embedding model (`{arch}.pooling_type`) loads no output layer (`no_output_layer`,
`wcls_off` -1, logits fail by name): its table is held once, as the q8 rows of a Q8_0 file or the exact fp32 rows of a
float one. An untied float table of a model with an output layer mints as q8 rows of its own on a q8 load (`emb_q8_off`), the plane a device's row gather reads; a float table keeps its exact fp32 rows on an fp32 load, whose
classifier no device plane carries (`resident_cls_decline` names it). A float per-layer-embedding table (F16, BF16,
F32) tags q8 and reads its q8 transcode at every home - a converted copy, the gap no stocked file
reaches. The E-series per-layer `inp_gate` and `proj` planes carry one tag a layer from their disk type
(`ple_gate_fmt` / `ple_proj_fmt`, `ple_plane`), carved from that format's planes; a kind that ships F32
keeps the file's f32 rows in fblob (`ple_gate_f32` / `ple_proj_f32`), read by the CPU's fblob GEMVs,
Metal's router GEMV and f32 tile, and Vulkan's router GEMV, f32 act and f32 tile, and a kind mixing F32
with another type declines the load. The shared expert's gate, up and down planes
(the NextN head's triple included) keep the file's format on every load (`wsh*_fmt` /
`wshk*_offs`; `shexp_plane` picks the plane by its tag), and every home reads that plane: the CPU
chain's shared-expert sites (`dasllama_moe.das`, `dasllama_blocks.das`) take `shexp_tagged` to the
format's arm. The q8 transcode holds the planes a tag left on q8 alone: the layout allots it only
where some routed layer's plane reads it (`shexp_reads_transcode`), and the load fills and the
repack walks that plane's region alone (`shexp_plane_q8`).

### CPU kernel tiers {#cpu-kernel-tiers}

- **`dasllama_math.das`** - the numeric ABSTRACTION: typedefs, active backend pointers, public
  wrappers, dispatch shaping, and the array-sizing helpers every tier and the engine share
  (`reserve_resize`, `grow_resize`, `ensure_length`, `overwrite_resize`), the row-major
  transpose `transpose_ct` ([C][T] to [T][C]), the `[tuned]` fp32
  loop-hint families (`dot`, `axpy`, the elementwise set, `f32_batch_tile`) and the fp32 batch walk
  (`matmul_batch_core`, `batch_tile_block`, generic over the f32 and bf16 weight lattices - `bf16_batch_tile`
  widens each halfword by the exact shift) and the f32 tile family's test bar (`gemm_f32_sum_bar`); every other kernel lives in a tier file.
- **`dasllama_math_default.das`** - the portable backend, always registered, always correct,
  out-ranked by any platform tier - the per-32 rail's portable kernels and scalar leaves, which
  seat every backend's unset per-32 slot (`#per-32-rail`) - and the ONE body of every Q8*Q8 and
  mx4 kernel shape: each shape is a `def template` over a dot and a chunk-split placeholder, and `[from_template]` stamps
  it per (dot, split) and per weight-scale plane (the f32 plane and the wscale_f16 halfword plane,
  bit-identical over the widened plane). The idot4 stamps the arm64 tier registers live here too:
  the `idot4` builtin is plain das that every target lowers for itself. Its q8 batch slots and
  disk-order kq GEMM try the stamped tier first, through the hooks it holds (`set_q8_batch_gen`,
  `set_kq_gemm_gen`): the portable module sits below that tier and cannot name it.
- **`dasllama_math_aarch64_neon.das`** - the arm64 lane-indexed SDOT tier: the `sdot4_laneq` /
  `tbl16` composers only, plus the registration of the idot4 stamps as "arm64-sdot". Its `[init]`
  never fires off-arch (`ARCHITECTURE_INVARIANTS.md#inherited-invariants`, three-layer safety model), so an
  intrinsic here needs a correct scalar fallback body, not a guard at the call site.
- **`dasllama_math_accelerate.das`** - the Accelerate/BNNS float tier (AMX on M1-M3, SME on M4+),
  for genuinely-float planes only. BLAS-for-quant is ruled out structurally
  (`ARCHITECTURE_INVARIANTS.md#inherited-invariants`).
- **`dasllama_math_gen.das`** / **`dasllama_gemm_schema.das`** - the stamped GEMM tier: the runtime
  registration and the registries over every family, and the layout descriptor the stamped kernels and the
  load-time repack share. The `[tune]` families with their stubs sit one kernel family a file, so each is a JIT
  partition of its own: `dasllama_math_gen_q8.das` (q8 and mx4); the superblock tiles and GEMVs in `_kq_k` (k2 to k6),
  `_kq_nibble` (the sixteen-level formats, tq1 and tq2) and `_kq_grid` (the codebook formats); the row-major kernels in
  `_rows_kq` (the superblock formats) and `_rows` (every other format); `_b32` (the per-32 tiles and GEMVs) and `_x16`
  (16-bit weights or activations). `_base` holds what they share and the f16 batch the towers call, `_kq_ref` the
  superblock formats' scalar reference bodies, `_kq_walk` the runtime dispatch and the batch walk. The bodies a perm stamps are `def template`s
  in the `dasllama_gemm_<shape>.das` files (`ARCHITECTURE_CPU_KERNELS_TEMPLATES.md`, their charters), never in a
  `dasllama_math_gen*.das`. A template body is ordinary source, so an edit to it moves the stamped function's hash
  and re-keys the cached JIT output.
  The bf16 tile's operand builders instantiate in, or sit beside, the walk that runs them once per batch call, in
  its JIT partition (`ARCHITECTURE_CPU_KERNELS.md#jit-partition-inlining`): the activation widen (`xbf16_build`) and its
  narrow (`bf16_bits`) are generics of `_base`; the f32 plane's `xbf16_build_f32`, the native bf16 plane's k-pair panel
  (`bf16w_panel_build`) and the 16-bit rows kernels' activation image (`x16_image`) sit in `_x16`. The row-dequant
  reference panel (`kq_panel_rows_bf16`) is a stub's body, in `_kq_ref`.
- **`dasllama_tune.das`** - the per-box loop-hint tuner (`[tuned]` / `[dasllama_grid]`) and the
  perm-less clone `[from_template]` (a template body into an empty stub, placeholder calls
  renamed to the annotation's targets - the kernel shapes' stamp). Tuning
  POLICY lives here; tuned VALUES live in the box's sidecar, never in source. Two answers a host
  asks of a build live here too: `box_profile_in_library` (a built library reads no sidecar) and
  `kernel_report_` (the kernels the build runs, in one line).
- **`dasllama_tune_scope.das`** - the one `[tune_scope]` declaration (tuner, covered modules,
  version pin, shipped defaults), in a module every kernel module requires: a kernel reads its
  class entry in the defaults profile at its own compile, so the scope must be on the AST first.
  `check_tune_scope_covers` (`REVIEW.das`) holds its covered modules to the ones that stamp a tuned
  kernel; it licenses no exception.
