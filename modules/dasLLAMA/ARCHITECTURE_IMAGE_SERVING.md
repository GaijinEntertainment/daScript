# dasLLAMA serving images

What a serving image is, which code builds one, and what a load, an attach and a switch-in do with
it. The image file format and its identity are `ARCHITECTURE_IMAGE.md`; carriers served without an
image are `ARCHITECTURE_IMAGE_LEDGER.md`.

### The mint converts; nothing else does {#serving-image-mint-only}

A serving image is one home's memory image of one source file: the CPU, Vulkan, CUDA and Metal
homes each have their own, laid in the layout that home's kernels read. The mint reads the source
file (GGUF, safetensors snapshot, llama2.c checkpoint) once and writes each weight straight into
that layout; the result is a `.dlim` on disk, or the same bytes in memory where the image is not
saved. The mint is the only code that converts weight bytes - from the source's block order into a
home's interleave, blob, scale form or device rows.

The mint entry points, per home and carrier kind:

| Carrier | Home | Entry | The writers it reaches |
|---|---|---|---|
| LLM | CPU | `load_gguf_streaming` -> `save_model_image_streaming` (saved), `mint_memory` / `load_cpu_unsaved` (in memory) | `fill_stream_plane` -> `stream_job_transcode`, the region repack `stream_repack_one` -> `active_repack_*` |
| LLM | Metal | the same streamed plan with the blob flavor | `fill_stream_plane` -> `blob_pack_job` |
| LLM | Vulkan, CUDA | `load_discrete_lane` -> `vk_mint_walk` (saved lane), `discrete_live` -> `gguf_live_walk` (not saved) | `vk_mint_gather_hook` -> `vk_mint_split_q8` / `layout_gather_dispatch` -> the `moe_gpu_gather_stack*` hooks |
| Drafter | Vulkan, CUDA | the drafter's attach walk: `plan_w` (DFlash), `copy_planned` (Gemma assistant) | `dflash_dev_w`, `gemma_dev_w` |
| Drafter | Metal | the DFlash plan's kq planes | `append_kq` -> `metal_kq_scale_land` |
| Drafter | every home | a DFlash tensor its source stores as floats | `dflash_q8_blocks` |
| Tower, TTS, translate | CPU | each family's staging (`stage_<family>`, run by `load_staged_image_src` / `load_through_image` only where no image maps), `stream_whisper_model`, GigaAM's `gg_mint` | the family repacks `cn_repack_all`, `pk_repack_all`, `g4a_repack_all`, `tw_repack` (`tower_compact_`, `q3a_cblob_compact`), `wm_repack`, `nmt_repack_q8`; the seat writers `tower_kq_seat_fill`, `kq_planes_seat`; `tower_read_gemm_q8_laid` (the vision block GEMMs, GigaAM's q8 GEMMs), `tower_quantize_q8_laid` (the padded FFN pairs) and `q8_matrix_seat` read into decode temps and lay the region once (`repack_q8q8_weight_from`) |
| Tower, TTS, translate | discrete | each family's `*_bake` | `tower_bake_q8` -> `tower_dev_write_q8`, `tower_fc_bake`, `tts_part_bake` -> `ts_gather_member` -> `kq_gather_rows_dev` / `q8_gather_rows` |
| Tower, TTS | Metal | each family's Metal stager | `ts_gather_member_metal`, `capture_q8`, `tw_kq_stage_member` |

A load that takes no NextN head (`nextn_head_`: `DASLLAMA_NEXTN=0`, `set_nextn_head(false)`, the
server's `mtp = 0`) reads the source's config with the head count at 0 and attaches no split head, so no
home's mint reads, maps, uploads or keeps a head plane - an MLX snapshot's draft-head projection included; the
model records the ask (`Model.nextn_ask`), so its re-arm re-parses under it and a speculative ask of it fails by
name whatever the process asks later, and a head a home cannot serve never fails such a load. With the head taken, a head
the asked home cannot serve fails the load by name, the refusal naming that head-off load.

A q8 `load_gguf` / `load_model_` is the streamed mint of the home asked: the discrete home's when its
tier is armed and the Metal mode is off, else the Metal home's under the Metal mode, else the CPU
home's. Inside `with_cpu_home_` the Metal mode reads off (`get_metal_mode`), so the one CPU-home ask
covers the LLM too. The fp32 load mode reads the source into planar planes at load and is not an image.

The CPU interleave is laid by the region list the layout module registers
(`register_stream_layout`: `collect_q8_regions`, `collect_kq_regions`, `collect_b32_regions`) and
applied per streamed job. The device gathers read the source's own block order - the mint's job
view - at one row a group with no bias; no writer reads the CPU interleave or the Metal blob.

Every converter carries `[mint_only(description = "this converts <what> into <what>")]`
(`dasllama/dasllama_mint_only.das`), and every mint entry and writer that calls one carries it too;
a function that is a mint - it writes one home's image or lane off the source file - carries
`[mint_only(root = true, description = ...)]`. The compiler enforces the reach in every program that
compiles the engine, the interpreter's and the JIT's alike, at no run-time cost: the annotation's
call check refuses a call of a non-root `[mint_only]` function from a function without the
annotation, and its lint pass refuses `@@` of one - a hook registration - the same way. A root is
callable from anywhere: the roots are where a load, a bake or a stage enters the mint. The caller
is the function whose declaration holds the call, so a lambda or a block inside a `[mint_only]`
function is inside the mint. A caller whose own file sits in a test area - `modules/dasLLAMA/tests/`,
`harness/`, `benchmarks/`, a dasllama tool's `test_*.das` files and `tests/` folders (`TEST_AREAS`) - is
not checked: that code runs on no load path, and its fixtures call converters to check their bytes. A
bare `[mint_only]`, or an empty description, does not compile. The call check runs on every compile;
the address-take check runs in the lint pass, so a file that sets `options lint = false` is not
checked for `@@` of a converter, and no dasLLAMA engine file sets it.

The conversion bottoms out in the kernel backends' repack slots (`g_repack_q8q8`, `g_repack_kq`,
`g_repack_mx4`, the per-32 table) - function pointers a backend registers at start-up and a
converter invokes - and in helpers serving calls as well: `quantize_q8_0_into`, and
`repack_q8q8_weight`, through which the MoE prefill's MXFP4 expansion interleaves its scratch.
Neither is annotated: an invoke through a slot is not a call the check sees, and a helper serving
calls is not a converter. Annotating a converter is its author's duty and a review matter: the
compiler holds every annotated converter to the mint, and does not find a converter nobody
annotated.

### A load, an attach and a switch-in copy {#serving-image-copy-only}

Going live is `parse_image` pointing a carrier's planes into the mapped `.dlim`. A discrete home's
arm copies the lane's entries into the device arena, the expert pool, or the pinned host buffer the
host half reads through the row-major CPU kernels; a slot switch-in re-arms from the same lane or
from `gguf_live_rearm`'s live walk. A drafter attach and a tower load copy their minted planes onto
the device the same way. None of these reads one layout and writes another: the bytes they move
are the bytes the mint wrote.

### Carriers served without an image {#serving-image-carriers}

A carrier that lays its weights at load with no image - the live discrete load, the small CPU
carriers, the suite cells that mint by design - is ledgered in `ARCHITECTURE_IMAGE_LEDGER.md`,
each with the reason it has no image. A carrier absent from the ledger is served from its image.
