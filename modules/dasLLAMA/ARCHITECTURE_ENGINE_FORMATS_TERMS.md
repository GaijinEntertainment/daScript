# dasLLAMA Architecture - the weight-format terms

Companion to `ARCHITECTURE_ENGINE_FORMATS.md`; a section is cited by its anchor. This document
defines the terms the weight-format rules use: a site, a lever and a converted copy
(`#kq-format-terms`), the served form, a second member over the same disk type, with its case
`iq3s4` (`#served-form`), the width of a set of members (`#kq-member-set`), and the tensors the
mint serves as q8 rather than as stored (`#mint-demotions`).

### The weight-format terms {#kq-format-terms}

**A site** is a weight plane that a backend's serving call reads. The term covers the CPU and
every GPU backend: one plane is one site, and each backend whose serving call reaches it reads it
in some form.

**A lever** is an env knob or a setter that changes which form a site reads. A lever at its
default leaves the site on its default form; `DASLLAMA_IQ3S_SERVE`, which picks an IQ3_S
weight's served form, is one.

**A converted copy** is another form of a site's weights whose bytes outlive the kernel call or
the window that made them, or reach the `.dlim` image. Two cases are not converted copies:

- **Working memory.** A form made from the site's own bytes inside one kernel call or one window,
  and dropped or overwritten by the next one, is the kernel's working memory - the Metal prefill's
  per-window scratch panel is one. A STORED panel, baked into an image or kept across windows, is a
  converted copy.
- **A served form.** A value-exact re-encoding of the disk values with no wider element type is a
  served form, not a converted copy: a second `KqFmt` member over the same disk type
  (`ARCHITECTURE_ENGINE_FORMATS_TERMS.md#served-form`), or a carrier's float planes served as
  their own disk type (GigaAM's F16 halfwords).

So a lasting form that widens the element type or changes the values is a converted copy even
when its values come close: the q8 table of a tied F16 token table, a Q8_0
requantization, an f32 widening.

### A served form is a second member over the same disk type {#served-form}

`iq3s4` is IQ3_S served as a 16-entry codebook plane: every IQ3_S weight is a signed odd
magnitude 1..15 times its block scale, so the grid entry, the `qh` ninth bit and the sign fold
at transcode into one nibble index (`iq3s4_lut`, `-15, -13, .., 15`) laid in the k4 tiling, and
the scale row is iq3s's own. The dequant is value-exact against the grid form; the planes cost
19% more bytes (148 against 124 a superblock, the scale row included) and decode through the iq4xs codebook kernels -
one table lookup a nibble in place of the grid gather, which is where the IQ3_S CPU decode spent
its time. The member's descriptor row names the source type (`GGML_TYPE_IQ3_S`, 110 disk bytes)
with its own schema and stream ids, so the image and the stream rail carry it like any lattice
member. The choice is `kq_fmt_of`'s at the load (`iq3s_serve_lut`, the `DASLLAMA_IQ3S_SERVE`
knob or a process pin, `set_iq3s_serve_pin`: `grid`, `lut`, `auto` = the grid on every home - 124
served bytes a superblock against iq3s4's 148 (110 on disk), and on Metal the faster decode: 36.4
against 30.6 tokens/s on the dense
Qwen3.8-27B i1-IQ3_S, the prefill at par), and it is an image identity bit
(`DlimCpuConfig.iq3s_lut`), because it changes plane bytes. Both GPU tiers decode it on every
ladder, the codebook arithmetic (`2q - 15`, no table bound) and the stamps the iq4xs kernels with
the odd codebook switched in: on Vulkan the device row is iq4xs's quant plane under iq3s's scale
word; on Metal the blob's split scale plane carries the eight `1 + 2s` strip bytes and the f16 d
exactly as iq4xs's carries its signed sub-scales (`ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane`),
so every iq4 family stamp under `IQODD` reads it - the GEMV, the small-batch forms, the base and
tensor tiles, the routed GEMV and tiles, the token gather. Under `lut` a host that sums routed
experts beside a device reads the codebook planes and the device the same bytes; `auto` keeps the
grid, which streams 16% fewer bytes a superblock.

### A set of members is one 32-bit word {#kq-member-set}

A set of `KqFmt` members is a `uint` with bit `int(member)` set for a member in it: a tower's `kq_fmts` word, in
its image header and in the drivers that walk it. The Vulkan decode block keys a layer's mirror by
`woq * DAT_KEY_FMTS + int(member)` with a radix of 32 (`dasllama_vulkan_common.das`). The enum holds 32
members, so the word and the radix are full; a 33rd member widens both in the change that adds it.
`check_kq_member_count` (`REVIEW.das`) counts the members of `enum KqFmt` against that width; it licenses none.

### A demotion is a quantized tensor the mint serves as q8 {#mint-demotions}

A demotion is a tensor quantized on disk in a type other than Q8_0 that a q8 load serves through
the q8 transcode - a converted copy the native tier takes where no member serves the stored
bytes. F16, BF16 and F32 tensors on the q8 rail are mint requantization, not demotions. The
sites, each a condition in `dasllama_load.das`:

- A fused-projection model (Phi-3) whose `dim` is off the 256 lattice: no tensor is tagged, so
  every K-quant and per-32 tensor of the model serves as q8.
- A routed expert stack that is not native MXFP4 and carries a bias, or whose
  `dim x n_ff_exp` is off the 256 lattice: its gate, up and down stacks.
- A row off its format's block (`kq_fmt_row_ok`): Q5_1 or Q5_0 off 32, a grouped per-32
  member off its group, IQ4_NL or Q4_0 off 32, Q5_K or NVFP4 off 256.
- A grouped (qwen3next) deltanet file's `ssm_out`, whose input columns the load permutes.
- The PLE token table where `n_layers x n_embd_per_layer` is off the 256 lattice.
- A type no member carries: MXFP4 outside a native routed stack.

A type the reader has no arm for (Q4_1, Q8_1, Q8_K) is declined at load, not demoted. A site
names its reason (`mint_demotion_note`); the q8 ladder's entries (`note_q8_rail`) record each
demoted tensor once, on the eager and the streamed load alike, and the load ends with one
`LOG_WARNING` line a reason - the count, the disk types, the first tensor - and one `LOG_INFO`
line a tensor. `load_mint_demotions` hands the records to a caller.

The nv4 member - its planes' bytes and the per-tensor scale beside them - is `ARCHITECTURE_ENGINE_FORMATS_NV4.md`; the ternary members tq2 and tq1 are `ARCHITECTURE_ENGINE_FORMATS_TQ2.md`; the snapshot source and its affine members are `ARCHITECTURE_ENGINE_FORMATS_MLX.md`.
