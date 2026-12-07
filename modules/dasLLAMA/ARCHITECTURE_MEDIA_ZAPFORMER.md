# dasLLAMA Architecture - GigaAM's Zapformer encoder

Companion to `ARCHITECTURE_MEDIA_ASR.md`; a section is cited by its anchor. This document carries the encoder of GigaAM-v4
and GigaAM-Multilingual-v2: how a Zapformer carrier serves under the gigaam family and what its forward runs, the fold that
runs a downsampled stack on folded rows, the rotary tables the encoder fills itself, and the Multilingual model's language
conditioning. The mel, the heads and the decode are the Conformer's (`ARCHITECTURE_MEDIA_ASR.md#gigaam-log-mel`,
`ARCHITECTURE_MEDIA_ASR.md#gigaam-planes`).

### A Zapformer carrier serves under the gigaam family, its encoder in its own file {#gigaam-zapformer}

A GigaAM GGUF whose `gigaam.encoder_type` is `zapformer` holds the Zapformer encoder; one without the key holds v3's
Conformer. Both are one family: one `AsrKind`, one served struct (`GigaamModel`, whose `zap` record is the Zapformer's,
`n_stack` 0 on a v3 model), one mel, one CTC head, one transducer decode. `dasllama_gigaam_zap.das` owns the encoder - its
hparams off the `gigaam.zap.*` keys, its tensor list and layout, its forward - and requires no family file;
`dasllama_gigaam.das` owns the served model, the staging, the image, the lanes and the heads, and routes the encode to the
Zapformer by the model's record. A load picks the encoder by the key (`gigaam_path_is_zap`), a `.dlim` by its lane tag:
a Zapformer image's tags start with `gigaam-zap-` (`-f16` the exact lane, `-q8`, `-kq`), so no Zapformer image maps as a
v3 one. Each staging refuses the other encoder's carrier by name (`stage_gigaam_model`, `stage_gigaam_zap_model`).

The planes are v3's: the encoder's norms, biases, scalars and front in `blob`, the depthwise taps there tap-major; its
GEMMs - every stack's two projections and every layer's - in the lane's plane in seat order: the carrier's halfwords on the
exact lane, Q8_0 on the q8 lane, the file's own quantized planes on the kq lane, where a GEMM is named by its seat
number (the `ZapMm` view carries no `gemm_stride`, so `tower_gemm_seat` reads the seat it is handed). Every GEMM reads its
own activation image (`tower_mm_rq`): no two Zapformer GEMMs share an input, so a stack mixing formats needs no class rule -
a Q4_K carrier whose 384-wide attention outputs are Q8_0, or a carrier mixing Q4_K and Q6_K with no Q8_0 GEMM, seats as a
Q8_0 one does.

The forward of a stack: the frames folded by its downsampling (`#gigaam-zap-fold`), the input projection scaled by the
stack's `proj_scale`, the bypass opened at `residual_scales[0]` and the stream at `input_scale`, each layer's output added to
the bypass at its own scale (`zap_stack_bypass`, the hook point a language-conditioned carrier adds its FiLM at), and the
bypass's transposed projection, scaled the same, added onto the stack's input. A layer runs FFN 1 off its input with no
pre-norm and no half; q and k off the RMS-normed layer input, rotated after the projection on interleaved pairs; v and its
two gates off the stream after FFN 1; the attention, its output gate and projection; the conv module (u and its gate, the
weighted mean of u over the rows, the biased depthwise conv plus the mean under the gate, the activation, the projection)
and FFN 2 in a stack whose `conv_kernel` is not 0; then the RMSNorm of x0 + (x - x0) / 4. The output norm scales each row by
scale / sqrt(mean(x^2) + eps^2). The front is three 3x3 convs (the first causal: two zero rows on top of the time axis;
the stride-2 pair unpadded on the mel axis), a causal ConvNeXt, and the output GEMM over each frame taken channel-major.
The activation is the carrier's (`gigaam.zap.activation`: SiLU, or SwishR with SwishL inside the ConvNeXt), the conv
module is a stack's own, and every size comes from the keys. A GigaAM-Multilingual carrier adds the language conditioning
(`#gigaam-zap-language`) to the same forward.

The Vulkan, Metal and CUDA homes serve a GigaAM-v4 and a GigaAM-Multilingual carrier's encode
(`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-encode-seat`, `ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-metal-seat`,
`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-cuda-seat`), the language
conditioning among it (`ARCHITECTURE_GPU_TOWER_RAIL_ZAP.md#zap-lang-chain`): the home's flavor pick takes its image where the
chain serves the carrier's shape and the load fails by name where it does not, the encode runs on the Zapformer's encode
hook (`register_gigaam_zap_gpu_encode`), and the CTC head and the transducer decode on their device seats off the encode's
device rows; the CPU refuses a GPU image's encode by name (`tower_cpu_refuse`). The hook is handed a CPU image too: a discrete
GPU home that is on refuses it as another home's image (`tower_own_image`), and where the hook declines - the CPU home asked,
no device, the Metal seat's flavor decline - the CPU encodes it, its CTC head and its transducer net (`host_only`) decoding on
the CPU past the device seats.

### A downsampled stack runs on folded rows; the others on the clip's frames {#gigaam-zap-fold}

Upstream pads the front's T frames with zero frames to a multiple of the largest downsampling and masks the padding. A
padded frame is an attention key never read, a conv input zeroed, a mean term never counted, so a stack of downsampling 1
gives its T real rows exactly as it gives them over T rows alone; the encoder runs it on T rows. A stack of downsampling 2
folds frame pairs into rows of twice the width - the same bytes, row-major - zero filling the half past the last frame
where T is odd, and every folded row is valid upstream (the mask reads `valid[:, ::2]`), so it runs on ceil(T / 2) rows
with the zero half as data; its output unfolds in place and the pad row is dropped. The fold serves downsampling 1 and 2
alone (`zap_check`): past 2 a folded row could be padding alone, a row upstream masks.

### The rotary tables are filled, not read from the carrier {#gigaam-zap-rope}

The carrier stores a RoPE table of 10000 positions as f16, which upstream's forward reads. The image does not carry it: the
encoder fills the positions a clip needs (`zap_rope_fill`), each entry the cosine or sine of the f32 angle pos *
base^(-2i/qd) as torch computes it, rounded through f16 - the stored table's own rounding, which the fill reproduces to
within a few halfwords. The power, cosine and sine are taken in double and narrowed: a libm's f32 `sin` lands a halfword off
the reference's on an entry near an f16 tie, and which entry differs by CPU and tier, so a double fill is the same halves on
every CPU, the device homes' uploaded tables among them. Each entry is narrowed twice - double to f32, then f32 to f16 -
and the fill carries `[never_fast_math]`: under a program's fast math LLVM would merge the two into one double-to-half
rounding, which lands other halves at the ties and on x86 calls a compiler-rt routine the JIT link does not carry. The tables are the state's, refilled where a stack's head width or
row count passes what they hold.

### A Multilingual carrier conditions the encode on a language {#gigaam-zap-language}

A GigaAM-Multilingual carrier names its languages (`gigaam.lang.codes`, code i at slot i + 1; slot 0 is `auto`), its
default (`gigaam.lang.default`), an embedding table of a row a slot (`lang.embedding.weight`), a FiLM after some layers
(`lang.film.<layer>`, the layer counted over every stack) and a late fusion (`lang.fusion.in` / `.out`). A carrier with
none of them is v4, which transcribes Russian and English and conditions on nothing: a session names `ru`, `en` or
`auto`, its default, and the transcribe reports the code named. The encoder reads every size off the tensors and refuses by name a language
tensor that is not f32 or not the shape its use reads, codes the table has no slot for, a FiLM weight past the layers, a
default that is no slot, and a language-conditioned carrier with no late fusion. The table may hold more slots than the
carrier names codes for - Multilingual-v2 names 21 codes over 32 slots - and no session asks an unnamed one. Every language tensor serves as the carrier's f32 rows in `blob` on
every lane; the lane's planes hold the stacks' GEMMs alone.

The language is the session's: the facade's `create_session` takes a carrier code or `auto` as every multilingual family
takes its language, `""` naming the carrier's default, an unknown code refused naming the carrier's codes; the caps list
the codes and the default. The state records the slot, and the rows a slot decides - its embedding and each FiLM's
1 + gamma and beta (the FiLM's projection of the embedding, gamma first) - are filled once a language change
(`zap_lang_ready`), never once an encode. Upstream weighs a mixed tag's slots into one embedding; a session takes one
language. `auto` is slot 0's own row, a mode upstream serves: no language is detected, so a transcribe under it reports
none.

In the forward the FiLM runs after its layer and before the bypass reads the layer's output, so the conditioned rows
feed both the bypass and the next layer: x * (1 + gamma) + beta, each a column vector over the stack's rows. The late
fusion runs after the output norm: each frame's row beside the embedding through `fusion.in`, a ReLU and `fusion.out`,
the delta added onto the row - the input the heads read. The heads are the family's, their classes (4027 on
Multilingual-v2) and `gigaam.max_symbols` read off the carrier, the SentencePiece pieces of every script detokenized by
the shared rule.
