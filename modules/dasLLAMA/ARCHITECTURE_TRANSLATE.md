# dasLLAMA architecture - the Bergamot translation family

The companion `ARCHITECTURE.md` indexes: the translation charter (`ARCHITECTURE_TRANSLATE.md#nmt-charter`) and the
mechanisms the family implements - its two lanes (`ARCHITECTURE_TRANSLATE.md#nmt-lanes`), the oracle it is held to
(`ARCHITECTURE_TRANSLATE.md#nmt-oracle`), the device homes (`ARCHITECTURE_TRANSLATE.md#nmt-device-homes`) and the decode
step's pool (`ARCHITECTURE_TRANSLATE.md#nmt-step-lanes`).
`ARCHITECTURE_COMMON.md` (repo root) is the contract.

## File charters

### Bergamot {#nmt-charter}

- **`dasllama_nmt.das`** - the Bergamot students (Firefox Translations' Marian models): the reader of a Marian
  `model.<pair>.intgemm.alphas.bin` (the item table, the embedded `special:model.yml` checked for the one shape the family
  serves - a post-norm transformer encoder with ReLU FFNs, a decoder of SSRU, cross-attention and FFN blocks, tied
  embeddings, no SSRU norm), the vocabulary beside it through `dasllama_spm.das`'s model-file reader (`SpmModelFile`: the
  unigram pieces, the normalizer's charsmap, the special ids), the staging and the image rail (`bergamot-f32`,
  `bergamot-q8`, and a GPU home's `bergamot-q8-<home>`), the discrete homes' device writer (`nmt_dev_bake`), the forward (`nmt_encode`, `nmt_decode_step`) over the towers' row kernels and GEMMs, and the greedy
  loop (`nmt_translate_ids`, `nmt_translate`). `is_marian_model` is the bake tool's sniff. A stage tap sees every block's
  output as the oracle names it. One shared vocabulary is served; a split pair (`srcvocab` / `trgvocab`, the CJK models)
  is refused by name.
- **`dasllama_translate.das`** - the facade: `Translator` - a Bergamot student, or an LLM GGUF: one with no chat template
  (MiLMMT-46) completes its card's prompt, an instruct model answers an instruction through its own template with
  thinking off - `load_translator` (the q8 lane unless `exact`), `translator_langs`, `set_translator_langs`,
  `translator_languages`, `translator_language_name` and `translate`; it requires the Metal
  and Vulkan translation drivers so a facade program registers whichever the build carries. `dasllama_core.das` re-exports it.

## Mechanisms

### The source and the two lanes {#nmt-lanes}

The Marian file is a source, never a carrier: every load stages it into the family's own layout and serves the image.
Its block GEMMs are int8 stored `[out][in]` with one f32 `quantMult` a tensor (weight = int8 / quantMult), the embedding
the same untransposed, the static activation scales (`*_QuantMultA`) unread. The exact lane widens every weight to f32
- marian's float graph over the same values. The q8 lane stores an int8 item as the file holds it, a Q8_0 plane of its
quants with the tensor's one scale (1 / quantMult) on every block - lossless, no second rounding - and a float32 item
quantized once; the tied embedding is one Q8_0 table (`cls_off` in `qblob`, the file's int8 the same way, so its rows
are the exact lane's values bit for bit), which the classifier reads - 12 MB rather than the 49 MB f32 table - and
whose rows the embedding dequantizes: the q8 image holds no f32 table, and a GPU home's driver embeds off the classifier
rows of its own block (`register_nmt_q8_embed`; a home that registers none refuses the q8 load). The lexical shortlist
beside the model is not read: every step scores the whole vocabulary.

### The oracle {#nmt-oracle}

The reference is marian itself (`benchmarks/nmt/bergamot_oracle.py` over the patched `marian-decoder` the rig builds),
run greedy on one thread over the int8 weights dequantized to an f32 `.bin`: marian serves an `intgemm8` weight through
its int8 GEMMs whatever the precision flag, so the f32 file is the only way to its float graph. Its stage dumps
(the embedding, every encoder layer, each decoder step's three blocks, the logits) and tokens are the exact lane's
specification, held stage by stage and token for token. The shipped file under Firefox's `int8shiftAlphaAll` is a
quality reference only: it differs from the float graph on a third of the fixture lines, and the q8 lane is held by its
lines' agreement with the float graph, not with it.

### The device homes {#nmt-device-homes}

The Metal, Vulkan and CUDA drivers (`dasllama_metal_nmt.das`, `dasllama_vulkan_nmt.das`, `dasllama_cuda_nmt.das`) serve the
q8 lane alone, each from its home's own image, a whole sentence on the device. A q8 load with a GPU home asked mints that
home's image straight from the staging, staged for the home (`with_tower_dev_staging`: row-major quants, the scales narrowed
once to halfwords): its rows plane beside a device block the home's bake writes - on Metal the file's 34-byte Q8_0 blocks,
a layer's stacked GEMMs back to back with their byte offsets (`metal_nmt_bake`), on Vulkan and CUDA the row-major quants
and halfword scales at their element offsets (`nmt_dev_bake`) - and the driver binds the block as stored. Every home's
embed stamps one template off the classifier's rows there (`GkNmtEmbedQ8`): its one method `q8_at` reads the split rows,
Metal's stamp overrides it for the 34-byte blocks, and `emb_off` is the table's base in the home's own unit - a quant's
element on the split rows, a byte on the blocks, whose regions start on a 16-byte grid off the 34-byte block grid. The CPU
image's q8 planes are the CPU home's alone: a driver handed another home's image, and the CPU chain handed a GPU home's, fail
naming both (`nmt_image_refusal`); the CPU home on a GPU build is the one `with_cpu_home_` asks. Each sentence runs
one command buffer (on CUDA, one stream batch) for the encode and every decoder layer's cross keys and values, then command buffers of greedy steps whose argmax and state words never leave the device (`GkNmtPick`), the first buffer sized by the
sentences' running steps a source token - one schedule every driver reads (`NmtStepSchedule`, `nmt_batch_steps`). A step is a chain of single-row dispatches, so a device sentence is latency-bound:
back to back the GPU runs close to the CPU, and after an idle gap its clocks and wake cost it more than the CPU pays.

Every home shares one shape gate (`nmt_device_shape_ok`: heads of whole float4s, widths of whole 64-wide GEMM tiles, the
narrower home's lattice); the Metal home's bake refuses a geometry off it, so its image never exists. The Vulkan home's
buffers are sized to one source cap (`NMT_DEVICE_SRC_CAP`, 256 tokens); its gate (`vulkan_nmt_load_why`, seated as the
CUDA home's is) fails the load and any sentence of the f32 lane, another home's image, a geometry off the shape gate or no
device, and a source past the cap or a refused allocation fails the sentence by name. The Metal and CUDA homes grow their scratch to the sentence, so they serve a source of any length - the
attention runs in chunks of 256 keys merged by log-sum-exp (`GkWdecAttnPart` / `GkWdecAttnComb`). The Metal home declines
nothing: one gate (`metal_nmt_load_why`, seated as the home's load gate by `register_nmt_gpu_gate`) fails the load - and
again any sentence - of what it cannot serve, naming the reason: the f32 lane (there is no f32 device form; the CPU home
serves it), another home's image, no device; past the gate a buffer the device refuses or a failed command buffer fails
the sentence the same way. The CUDA home's gate (`cuda_nmt_load_why`, seated the same way) fails the load and any
sentence of the f32 lane, another home's image, a geometry off the shape gate or no device; past it an empty source or a
refused allocation fails the sentence. The three gates are one body over the home's device probe (`nmt_device_gate`, the text `nmt_refusal_text`). Its embed reads the classifier's Q8_0 rows, the q8 image's one token table
(`GkNmtEmbedQ8`, `register_nmt_q8_embed`). Each driver is seated under its home (`register_nmt_gpu`); the home asked is the CPU under
`with_cpu_home_`, else the Metal home on its build and the tier's discrete home (`gpu_home`) where a GPU is asked, and a
load or a translation asked on a home no driver is seated under fails naming that home and the homes that have one
(`nmt_seat_refusal`). A home's weights are keyed by the
model's load generation (`NmtModel.gen`), so a model loaded in the place of another re-uploads.

### The decode step's pool {#nmt-step-lanes}

A decode step is a chain of single-row GEMMs of a few hundred thousand multiply-adds each, where a team dispatch's
meeting cost rivals the work. The greedy loop narrows the pool to its widest block GEMM's multiply-adds over a lane's
work (`nmt_step_lanes` over `step_lanes`, the rule the transducer step shares), and puts it back when the sentence ends; the encoder keeps the whole
pool. Waking the parked workers for the classifier alone costs more than the classifier gains.
