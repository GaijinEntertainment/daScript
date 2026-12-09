# dasLLAMA Architecture - the prepared-image rail, the baked GPU planes

Companion to `ARCHITECTURE_IMAGE.md`; this document carries the planes a mint bakes for a GPU route - the tower twin-W
plane, a GPU-flavored tower image's device block, the Metal whisper image's decode step baked
onto the CPU and the block drafter's image a home - each section cited by its anchor.

### A vision tower's halfword GEMM plane {#image-tower-twin-plane}

A vision tower's exact lane holds each GEMM in one form per home. The CPU image holds the block
and merger GEMMs f32 in `blob` and no `wblob`. A GPU home's exact image (gemma3v, qwen3v,
qwen25v under `with_tower_dev_staging`) of a file whose block and merger GEMMs share one halfword
type holds them as the file's halfwords dense in `wblob`, at offsets the layout's halfword cursor
assigns, and `blob` holds none of them: a non-empty `wblob` is the lane's flag, no meta field
carries it. The mint copies each such tensor's halfwords as stored into its region, the padded FFN
pair's pad rows and columns zero halfwords (`tower_put_halves`) - the halfwords are the file's bits. A file with any other GEMM type, a
GEMM COMPUTED at load (the folded patch-conv pair of the qwen3v and qwen25v stems), and a tapped
bf16 qwen3v tower (the bf16 builder has no y-offset seat) keep the f32 route on the GPU image too.
On Vulkan the gemma3v and qwen3v chains read the exact lane's GEMMs from `blob` alone, so that home registers their exact
lane f32 (`register_tower_exact_f32`): its mint widens a halfword file's GEMMs into `blob` once, the mint's one conversion,
and the image holds no `wblob` (`tower_exact_halves`). The qwen25v chain reads the block GEMMs from `wblob` and its merger,
the shared f32 tile (`tower_merger`), from `blob`: the Vulkan home registers the merger alone (`QWEN25V_MERGER_LANE`), so
its mint keeps the blocks' halfwords and widens the two merger GEMMs into `blob` once (`vulkan_qwen25v_bake`).
The CUDA chains read the same planes, so the CUDA home registers the same three lanes f32 (`cuda_qwen25v_bake`).
The gemma4uv embedder's planes are the file's own on every home (f32 `blob`, a BF16 tensor's halfwords in `wblob`):
its GPU home's image is those planes under the home's tag and `dev_backend`, its bake converting none
(`Gemma4uvFlavor`), and each home's chain refuses the other's image by name.
An audio tower's exact lane on a GPU home is the f16 image, whose halfwords are its only GEMM plane
(`ARCHITECTURE_MEDIA.md#tower-weight-lane`). `blk_bf16` names which halfword family the route
dispatches.

The f16 arm needs the half tensor GEMM (`pf_hmm_ready`): without it the Metal bake of an f16
exact image fails the load (`tw_half_pick`) and an encode declines. It converts X once per encode
into one shared half panel every site reuses; the bf16 arm reads the halfwords natively and takes that panel
only where its half-X stamp compiled; `metal_tower_f16_encodes()` is the engage witness.

The crown set is read when the prefill PSOs compile, not when a GEMM dispatches, so
`pf_hmm_ready` answers for whatever crowns were armed at the last `metal_prefill_init`. A
caller that arms a crown after bring-up runs `metal_prefill_shutdown` to force the recompile;
without it the f16 arm stays unavailable and an f16 exact image's encode declines.

### A GPU-flavored tower image carries its driver's device block {#tower-dev-block}

Each GPU backend loads its own tower image and converts nothing on load: a tower family's Metal, Vulkan and CUDA images hold
the bytes that driver's kernels read, and the CPU never runs any of them. The image carries them as one device block - ``dev``, the
pieces' bytes, and ``devplan``, `TOWER_DEV_PIECE_WORDS` words a piece (the key of its name, its byte offset in ``dev``, its
bytes) - and a ``dev_backend`` meta field (`TowerDev`) naming the driver. The driver's bake writes the block into a
`TowerDevBuild` (`tower_dev_put`, each piece at `TOWER_DEV_ALIGN`, the image page, so a mapped piece wraps as a device buffer
with no copy): the q8 GEMM planes, the K-quant device forms, the padded panels, the f16 halves. A family whose flavor is
of the default `form = "source"` (GigaAM, parakeet, canary, whisper, the chat audio tower, qwen3a, gemma4a, gemma3v, qwen3v,
gemma4v) reads its block GEMMs once off the file into their source form (`TowerSrc`: Q8_0 rows
row-major with the file's halfword scales, or a requantized tensor's scales narrowed once; K-quant superblocks in disk order)
and holds the planes its image serves as stored; the bake writes the block from both - the Metal 34-byte block stream
(`q8_src_region_append`), the discrete homes' row-major quants and halfword scales (`tower_dev_write_q8`) - and the image
holds those planes and the block, no CPU form built: GigaAM streams its walk (`gg_mint_gpu`) or takes a held staging's planes
(`gg_take_held`), a staging that holds its planes
mints through `tower_mint_src` (the halfword scales in the staging's ``qscales16``, which no image carries; a staging quantizing
from floats narrows its scales there once, `tower_stage_scales_src`; a second GEMM set - whisper's decoder, qwen3a's conv-out and
projector - rides `TowerSrc`'s ``xq`` / ``xs16``). A Metal staging puts the f32 rows its bake pads into a piece of their own -
canary's and parakeet's first conv, gemma4a's two subsample convs, the whisper-class stem's first conv off the 32 lattice,
qwen3a's three convs and biases, GigaAM's f32 CTC head and bias (behind the Zapformer's three front convs with their biases,
which its slabs take, `tower_front_rows_piece`) - into the staging's ``devrows`` (`tower_rows_piece_only`,
`TowerSrc`'s ``rows``), which no image carries; the f32 plane skips them and their offsets are -1, so the piece is their one copy.
A discrete staging does the same for the front convs its f16 slab is staged from (`tower_rows_discrete`, `tower_front_rows_piece`):
canary's and parakeet's first conv, gemma4a's two subsample convs, the whisper-class stem's first conv at any mel count,
GigaAM's two front convs (its plan's `rows` plane), the Zapformer's three front convs with their biases (``front_on_rows``; the
biases' f32 slab `<home>.zap.fnorm`, the output norm's ones row behind them, beside its halfword one) and qwen3a's three conv weights (their biases stay in `cblob`); the
slab (`<home>.<family>.front16`) is their one copy, a CPU image is never minted off such a staging, and an audio image whose plane skips the stem conv with no slab is refused at
its open (`audio_conv1_refusal`). No tower family mints a CPU form to bake over. The attach finds each piece by name (`tower_dev_find`) and binds it: zero-copy on
Metal, a byte-for-byte upload on Vulkan and on CUDA (the two discrete homes write the same row-major q8 layout through
`tower_bake_q8`, each under its own piece prefix - `vk.<family>` / `cu.<family>` - and its own image tag). A family whose
staging holds its weights as span arrays - the TTS families, `form = "staging"` - bakes while the staging still owns them
(`tower_bake_block`): the
bake lists in `TowerDevBuild.spent` the arrays its block replaces, and the staging walk drops them, so the image holds each
weight once.

A family declares its flavor seat once, `[tower_flavor(family = "<family>", model = "<Model>")]` on its
`<Family>Flavor` record (`dasllama_tower_flavor`): the macro gives the record its `backend`, its `serves`
(the pick over the load's lane - the q8 flag, or the model's meta record under `lane = "model"`) and its
`bake`, the private global `g_<family>_flavor` holding the registered driver's, and
`register_<family>_flavor(backend, serves, bake)`, which a driver's installer calls; the load's pick
(`tower_dev_flavor`) and the mint's check (`tower_flavor_registered`) read the record.

A flavor's image is tagged `{lane}-{dev}` (`tower_dev_tag`), registered as a flavor of its lane (`register_image_flavor_tag`):
a `.dlim` named by path routes on the lane its baked tag serves (`image_tag_lane`) and loads under the home the load asks for
(`tower_dlim_dev`: the registered driver's, the CPU's under `with_cpu_home_`), so a GPU image loads by path where its home is
asked and nowhere else (`#image-own-home`). The load decision is the flavor
pick: every knob that would put a stage of the lane on the CPU - the tower knob, the ASR decoders' (`DASLLAMA_*_WDEC`,
`DASLLAMA_*_RNNT`) - picks the CPU image at load, and the lane then runs whole on the CPU; a GPU image's device chain serves
every input the CPU chain does, since a decline on it refuses (`tower_cpu_refuse`). No stage of a GPU image runs on the CPU.

### An image is opened by its own home alone {#image-own-home}

Every image a load opens goes live through one parse (`parse_image`), and that parse names the image's home off its baked tag
before it reads the meta or a plane: `refuse_other_home_image` compares the home of the baked identity's tag with the home of
the tag the load asked for (`image_tag_home`: `metal` and a lane's `-metal` flavor feed Metal, a `vulkan|` / `cuda|` model lane
and a lane's `-vulkan` / `-cuda` flavor the discrete homes, every other tag the CPU) and panics naming both where they differ.
A load therefore asks exactly one home: the model's named `.dlim` asks Metal in metal mode, else the armed discrete lane, else
the CPU (`asked_image_tag`, also the tag `load_model_image` maps with when its caller names none); a tower's asks its family's registered driver (`tower_dlim_dev`). No load tries a second home's image after a first
declines, and no attach receives another home's planes: an image minted in memory and handed to another home's seat fails
there the same way (`tower_own_image` on every discrete seat).

### The block drafter is served from its home's image {#dflash-drafter-image}

**A DFlash drafter (`dasllama_dflash.das`) is a weight carrier of its own: `DflashDrafter` goes live only through
`load_dflash_drafter`, which maps the image of the lane the attach's home reads or mints it from the drafter's source
(`load_through_image` over `cache_via_image`: written beside the source and mapped, or built in memory with the
rail off).** The source is a `dflash` GGUF, or the folder a drafter's checkpoint ships as - `config.json` beside
`model.safetensors`, read through the GGUF meta `hf_snapshot_meta` synthesizes
(`ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-snapshot-source`), so one loader walks both. A model's own checkpoint folder
carries its drafter as the `dflash2` folder inside it (`pack_block_drafter`), and that drafter's image stands beside
that folder, inside the model's. The lanes are family tags, config-free - nothing but the file and the lane shapes their bytes:
`dflash-cpu`, `dflash-metal`, `dflash-vulkan`, `dflash-cuda`; a home's arm names its lane in its seams, and the CPU
lane serves the CPU home alone.

Each lane's planes are written once at mint, from the source's tensors. A tensor the source stores as floats (F32, F16,
BF16 - a checkpoint folder's every plane) is quantized by the mint, in the format its lane names (`dflash_float_fmt`,
recorded in the image as `float_fmt`; a mapped image of another answer is minted again). The Metal lane names Q4_K,
whose K4 planes the Metal drafter's kernels read. A matrix whose rows are whole 256-element superblocks is encoded into
the lane's Q4_K planes, codebooks included (`dflash_kq_quantize` over `quantize_kq_plane`). Every other lane names
Q8_0, and so does the Metal lane for a row off a superblock: the 34-byte blocks a Q8_0 file holds
(`dflash_q8_blocks`: a block's scale its largest magnitude over 127, stored as a half).


- `dflash-cpu`: the Q8_0 GEMV planes' 34-byte blocks verbatim in `blob`, the superblock ones transcoded into `kq` in
  disk order - the forms the CPU pass's GEMVs read.
- `dflash-metal`: the CPU lane's layout - Q8_0 blocks in `blob`, superblock planes in `kq` - with a float source's
  whole-superblock matrices in Q4_K where the CPU lane holds Q8_0, and each `kq` scale plane in the Metal form
  (`metal_kq_scale_form`). The Metal arm wraps the mapped planes as buffers with no copy.
- `dflash-vulkan` / `dflash-cuda`: the device form, one writer for both (`dflash_dev_w`) - a Q8_0 tensor split off its
  blocks into `dq` (32 quant bytes a block) and `ds` (an f16 scale a block), a superblock tensor transcoded alone and
  gathered row-major in disk order into its format's `kq` planes; a site's `off` is its first device block. No `blob`
  and no disk-order `kq` plane is written there.

The selector's two codebooks are read by the walk alone, never by a GEMV: every lane keeps them in `book_q` / `book_s`
in the walk's form (Q8_0 blocks; a superblock codebook's quants and its engine-form scale rows, at a superblock index
both planes reach), so no scale form of a lane reaches them and no lane holds them twice. The ring's reading of the
file's layers - which attend their whole context under the attach's knobs - lives in `ring`, outside the image.

An attach to a GPU home serves the home's arm over the home's image or fails naming why: a home with no drafter arm in
the build, an arm whose `ready` declines (the trunk's flavor, the planes' lane, a shape, the device's room).


### The assistant drafter is served from its home's image {#assistant-drafter-image}

**The gemma-4 assistant drafter (`dasllama_mtp_gemma.das`) is a weight carrier of its own: `GemmaDrafter` goes live only
through `load_gemma_drafter`, which maps the image of the lane the attach's home reads or mints it from the Q8_0 sidecar
(`load_through_image` over `cache_via_image`).** The lanes are family tags, config-free: `gemma-assistant-cpu`,
`gemma-assistant-metal`, `gemma-assistant-vulkan`, `gemma-assistant-cuda`.

- The CPU and Metal lanes hold the sidecar's 34-byte Q8_0 blocks verbatim in `blob` - the rows the CPU oracle dots and
  the Metal encoder binds.
- The Vulkan and CUDA lanes hold the device form, one writer for both (`gemma_dev_w`): each Q8_0 tensor split off its
  blocks into `dq` (32 quant bytes a block) and `ds` (an f16 scale a block), `dev_base` a GEMV site's first block in
  `q8_tensors`' order. No `blob` is written there. A discrete attach copies `dq`, `ds` and `fblob` onto the device and
  keeps `gemma_drafter_shape` of the drafter - its geometry, no plane - so the image is released once the device holds it.

The capture layers the attach binds (`kv`) are the attach's, outside the image.
