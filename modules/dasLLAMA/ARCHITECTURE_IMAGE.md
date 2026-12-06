# dasLLAMA Architecture - the prepared-image rail

Companion to `ARCHITECTURE.md`; a section is cited by its anchor. The vulkan lane's mint off the gguf is
`ARCHITECTURE_IMAGE_VULKAN.md`; the rail's ledgered cases - the live discrete load and the suite cells that mint an
image by design - are `ARCHITECTURE_IMAGE_LEDGER.md`; the planes a mint bakes for a GPU halfword route - the dev-W f16
panel plane and the tower twin-W plane - are `ARCHITECTURE_IMAGE_GPU_PLANES.md`.

### There is ONE way to load a model {#there-is-one-way-to-load-a}

A weight carrier becomes a live struct through exactly two functions here, and nothing else may
read weights into one:

- **`build_image`** walks a carrier's planes into a sink - a `.dlim` file, or a page-aligned memory
  chunk when there is nowhere to write.
- **`parse_image`** turns `(base, bytes)` back into borrowed-plane fields, and does not know which
  sink produced them.

Cold and warm therefore yield the SAME struct. A cold load reaches it by building the image and
handing off *through the file* - write, drop the model, map - so the model and its image are never
both resident. That handoff costs a close and a re-map of a multi-GB file and is the *slower* cold
start on purpose, under the tiebreak in `ARCHITECTURE_INVARIANTS.md#inherited-invariants`. `cache_via_image` is
that handoff for every weight carrier; the streaming forms transcode planes from the gguf
mapping straight into the image so they never materialize at all.

**An image is judged only where its identity can be recomputed - the LANE rule.** A lane is the
file name's lane segment (`#image-lane-name`; for a hash-named legacy image, the identity's
(quant, tag) pair), and lanes coexist by design: a bake proves dead only its OWN lane's siblings,
plus BROKEN and version-stale images anywhere. Everything else is `FOREIGN` - kept, and
counted in the log. Two contexts produce lanes this process cannot reproduce: a GPU flavor (a blob
bake selects its own backend and winners, so the string differs even where the tag matches:
`portable|q8 mr4` against a planar `arm64-gen|q8 mr8`), and a family tag whose module is not loaded
(the tag registry is filled by each family's `[init]`, so a process that never required whisper has
no way to know a whisper image is current). A process that cannot recompute an identity has no
standing to call it dead - the orchestrator of a sweep least of all, since its cells measure through
an exe carrying its own baked winners. The one owner carve-out is the batch lifecycle: the board
rigs own the model dirs for a whole run, so `dlim_wipe` (verdict-blind, `dasllama_image.das`)
clears them behind the exe gate at batch start and after each model's last cell, with every image
re-baked from its gguf on demand. Judging stays forbidden; owning the directory for the batch is
what licenses deletion without judgment.

### An image is named by its lane {#image-lane-name}

A `.dlim` sits beside its source as `<file>.<lane>.dlim`, and the lane is what a person switches
between on one box: `metal` (the blob flavor), `vulkan` and `cuda` (the discrete homes' lanes, each
minted by its own home's walk - the tag's first word names the home, `#image-vulkan-mint`; one lane
serves every host-layer split of a routed model),
`cpu-<class>` (the planar flavor under the box's tune class - `cpu-arm-i8mm`, `cpu-x86-vnni512`; a build without the tune framework spells the
architecture alone, never the active backend, which is a pin the identity supersedes), a family's
own tag (`whisper-f32`), with `-lut` / `-grid` on the CPU and metal lanes where the IQ3_S serve mode
(`iq3s_serve_mode`: the pin, else `DASLLAMA_IQ3S_SERVE`) names the served form, `-yarn<s>` / `-linear<s>` / `-norope` where the rope scaling override rides (on the
flavors whose identity carries it - a config-free family's does not), `-nohead` where the load takes no
NextN head (`DASLLAMA_NEXTN=0`, `set_nextn_head(false)`, the server's `mtp = 0`: the image holds the trunk
alone and its identity spells ` nohead`, so a headed and a trunk-alone image never share a path), `-<quant>` off q8, and
`-mtp-<head>` when a split head rides the load (the head file's stem with its `mtp-` prefix dropped,
sanitized, so two heads on one trunk take two lanes; a superseding segment - it replaced the bare `-mtp`
lane, whose images are version-stale under the `IMAGE_VERSION` that introduced it, and it lands on the
flavors whose identity folds the head, `#image-identity-head-fold`). `image_lane_name` spells it and `dlim_file_lane` reads it back off
a file name (a hash-named legacy image reads as no lane). The lane names the FILE; the header's
identity still decides whether the file is current: tune winners, backend pins, pack and image
versions stay in the identity and supersede within the lane, so a stale lane re-bakes in place (the
publish writes a temp beside it and renames over) and two lanes never reap each other. A lane is a
per-box coexistence unit, not a portability promise: the class in the CPU lane's name is the box's,
and a box of another class re-bakes. `image_path_for` adopts a hash-named image at the exact legacy
path (identity hash, head fold) by renaming it into the lane once, so the switch costs no re-mint.

### An image answers for the source it was minted from {#image-source-stamp}

The header's last word is a stamp of the source the image stands beside (`image_source_stamp`): the file's size and
sixteen 64 KiB windows of its bytes spread from the first to the last (the whole file where it is no longer than
those), over every shard of a split GGUF and every file of a directory source in name order - but an image standing
inside that directory, which is a drafter folder's and no part of the source. The identity names the box and the build,
never the weights, so without the stamp a file replaced under its own name would go on serving its image. `parse_image` declines an image whose source no longer stamps the same, and the
load mints again as it does on any decline; a peek reads the same answer as the `STALE source` verdict. The explicit
GC removes such an image; a save's GC leaves another lane's alone, because the replaced source may come back under
its name, and a named image that declines for it says so (`refuse_moved_source`). The source is read off the image's own name
(`<source>.<lane>.dlim`, `image_source_beside`), so no load site hands it over. Three images carry no answer and
load unchecked: one with no source beside it (shipped alone, or copied away), one a host holds in memory, and one
minted to a destination whose name spells no source there - its stamp is 0. The stamp samples the file and does not
read it whole: a source rewritten at the same size with every sampled window unchanged keeps its image. A split
head's file is outside this stamp; the header records its own (`#image-identity-head-fold`).

### A planar image never stands in for the blob flavor {#image-flavor-rebake}

A metal-mode load serves the blob flavor or fails. The blob image under the metal tag maps first;
missing, the rail mints it from the gguf - saved beside it, or into memory where the image rail or
its save is off - and a planar image under the plain identity is never mapped in its place: it stays
for CPU loads. A model the Metal home cannot take fails the load naming the gate: the load mode (the
q8 load alone), the drivers' shape gate (`metal_model_unserved`: the decline and the plane, block set,
feature bit or width behind it), or the blob layout (`metal_blob_form_why`: a packing flag, a
repacking kernel backend, or the first weight plane off the bind alignment); a named planar `.dlim`
fails the same way. Metal mode pins the portable backend, so the packing flags are false there and the
form question reduces to shape and layout.

### Page alignment is the no-copy contract {#image-page-alignment}

Every plane section starts on a 16 KiB boundary (`IMAGE_PAGE`, the Apple-Silicon page) and the
image's total length is a page multiple. The alignment is what lets a mapped plane be wrapped for
the GPU with no copy - Metal's `bytesNoCopy` requires it - and what lets a load borrow a plane in
place instead of reading it.

### An image its host holds in memory is borrowed, never copied {#image-borrowed-memory}

A host that owns an image's bytes - an engine's own file system, a resource pack - hands them over
as a base and a length (`load_image_memory`, `load_through_memory`, and each family's
`load_<family>_model(base, bytes)`). The parse is the mapped file's own: the planes point into the
host's bytes, so the load copies nothing and the bytes stay the host's for as long as the model
lives. The backing is recorded as borrowed, counted per model, and a model's finalizer drops its
own borrow and releases nothing - no unmap, no free - so several models may read one image. The
base sits on the image page, as a mapping's does, and a base off it is a panic that names the
boundary: the planes' own alignment, which the kernels and a GPU wrap rely on, is counted from the
first byte. The image's lane and family are read from its baked identity, since no file name
carries them, and a loader handed another family's image refuses it by name. Nothing is minted on
this route: bytes of another identity or version are refused, with no file to rebake them from.
The route serves on the CPU alone, so a lane's GPU flavor is refused by name - its device block
has no driver to hand it to here.

### The meta blob leads with two strings {#dlim-meta-head}

The meta blob sits at the image tail and leads with two strings - the identity the image was baked
for and its config JSON - then the section table and the walk's scalar stream. The strings lead so
a peek, or a load that is about to decline, can print what the image was baked for without parsing
anything else. The peek also reads the header's meta-layout fingerprint, so a family that
registered its carrier's `layout_fingerprint` alongside its tag gets the `STALE layout` verdict
for an image `parse_image` would refuse; without the registration a peek calls such an image
CURRENT and the GC keeps it.

A `.dlim` load that matched no lane peeks the file before it panics. An image whose version
differs from `IMAGE_VERSION` declines in its own message, naming both numbers and the re-mint
command - the one decline a reader can act on without reading the load log. Every other
mismatch declines on the identity strings this build would accept.

### Array payloads reach the archive in bulk {#image-bulk-serialize}

Array payloads reach the archive in bulk - one stream call per array (`serialize_pod_array`),
string arrays as a length vector plus one byte blob (`serialize_strings`). `daslib/archive`'s
per-element generic dispatch costs on the order of 340 us per element, which puts a 128k-entry
vocabulary near 238 seconds; the bulk forms make the same work milliseconds.

### An interpreted gguf load pays; an image load does not {#image-interp-load}

A gguf load's O(model) transform loops run about ten times slower interpreted - a tinyllama load
takes 53 s against 5.5 s jitted, and a 69 GB hybrid extrapolates to an hour (the repack itself is
native tune kernels and costs the same either way). A prepared image costs nothing interpreted,
because mapping and borrowing planes runs no such loop. That asymmetry is why the guard fires on
the gguf path and never on the image path. The guard passes on every compiled tier - the JIT, a
standalone exe, and a host that linked the engine's AOT stubs (`aot_kernels_linked`, the probe
`guard_interp_inference` shares) - because the transform loops are native on each.

### Publishing an image {#image-publish}

An image is published by writing a temp file beside its destination and renaming over it. POSIX
makes that replace atomic. Windows has no rename-over, so the publish removes the destination
first and a concurrent reader can see a brief absence - which costs that reader a regenerate,
never a corrupt map. A temp file does not outlive its save: a failed write or a short file ends
the save and removes it - in the vulkan mint too, where the load then serves the streamed build
from memory - and the next save of an image removes one a killed process left an hour ago.

### A mint can be pointed at one destination {#image-destination}

A converter minting for another box - the deploy's model set, baked under that build's
`DlimConfiguration` - names the file the image lands in (`-o`), and `with_image_destination` makes
that path the mint's one sink for every carrier that loads through `load_through_image`: the
family's own mint runs unchanged and writes there, whatever the image and save switches say, with
no warm map of the lane beside the source and no GC there - a save elsewhere proves nothing about
that lane's siblings, and the lane the host would key is not the one being minted. A decoder's
streamed mint and the StyleTTS2 bake take their destination as an argument instead, because their
save is not a load.

### The image's size is known before the first byte {#image-sizing-exactness}

The image's final size is known before a byte goes out: the meta blob is serialized first, so its
length is in hand, and every plane contributes its own bytes (`image_total_bytes`). The sink
preallocates from that number, so the file lands as one contiguous run and the memory chunk is
exact. The walk advances the writer by exactly the bytes it accepted, so the section table can
never drift from the file. An append past the chunk is therefore a disagreement between the sizing
pass and the walk - a bug, not a disk condition - and the chunk rail panics rather than limping on.
The one decline it survives is failing to get the chunk at all: that happens before the walk
starts, so the carrier is still whole and its caller keeps serving it. A section a plane hook
streams sizes as empty in the carrier, so its mint hands the sizing pass the section's bytes up to
a whole page (`section_bytes`), counted by the same per-tensor decision its writer takes
(`wjob_emits` for whisper, `gg_plane_total` for GigaAM, `vulkan_mint_measure` for a GPU lane's
twin). A plane sizes at the form it is written in: a blob build's K-quant scale planes are sized at
their device form (`metal_kq_scale_form_bytes`) and each job lands its rows in that form.
The walk ends on an assert that the reserve exceeds what it wrote by no more than the
section table's slack: a bound in place of a count is a bug the same as an undercount, because
the memory chunk is allocated at the reserve.

### Identity names the backend, so the backend is selected first {#image-identity-backend-order}

An image's identity names the active matmul backend, so the backend is selected before any
identity is computed or compared. `image_identity` is a pure formatter over `DlimConfiguration`;
the backend select happens inside the config's CPU source, so a caller needs no ordering ritual of
its own. The config's Vulkan source reads the device's caps off the tier's own device once that is
up, and before then off one probe instance per process whose answer it keeps: a probe instance
reloads the driver's ICD, and the loader's static TLS pool runs out after about a hundred reloads,
after which every instance the process asks for answers `ERROR_INCOMPATIBLE_DRIVER`. A load pins
the box profile first because that pin can change the backend, and the parse
runs the same load select the gguf loader runs, before any kernel touches planes packed for that
backend. A family whose plane bytes no box property shapes (the TTS f32 carrier: layouts minted
from the model's own geometry; every vision and audio tower's exact lane: the file's planes widened
to f32 or, on a GPU home, its own halfwords, `ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane`) registers its tag config-free, and `image_config_for` keys its
identity by the default configuration instead: one identity on every box, not one per tune
state - two processes
on one box with different tune manifests would otherwise bake different identities in the same
lane and reap each other's image on every switch.

### A split head is part of the image's identity {#image-identity-head-fold}

**An image path folds in the split NextN head that rides the load.** `image_path_for` resolves `mtp_head_sidecar` for
the gguf - never an assistant drafter (`gguf_is_assistant`), whose weights stay out of the trunk's image - and the
lane carries `-mtp-<head>` (the head file's stem), so a trunk alone, with its head, and with another head never share
a `.dlim` path: the head's tensors are baked INSIDE the image, and two identities on one path would re-save over each
other forever. A head's arrival or swap changes the path, so it needs no `IMAGE_VERSION` bump. The baked identity
string does not carry the fold (`followup_general.md` #99).

**The header records the head an image was minted with** - its stamp and its path, a bare name where it stands beside
the source - in page 0 after the fixed words. A load re-stamps the head its lane folds, as `mtp_head_sidecar` resolves
it now; a lane's image that records another stamp, or none, mints again. A peek has no load's pin, and a load may ride
no head: both re-read the recorded file (a mismatch declines, `STALE source` to a peek), unchecked where it is gone.

### The layout stamp is one hash over the code that places bytes {#image-layout-stamp}

`REVIEW.das`'s `check_image_layout_stamp` hashes the LAYOUT CLOSURE - the top-level definitions
under `dasllama/` that decide what an image holds and where each byte lands - and compares the
result against the two constants the gate carries, `IMAGE_LAYOUT_STAMP_HASH` and
`IMAGE_LAYOUT_STAMP_VERSION`.

The closure, per file in sorted name order: every `Archive` serializer body (a top-level
`def serialize*` taking an `Archive`), `build_image`, `parse_image`, every `*_prepare` mint of
`dasllama_tts_blocks.das` (the TTS blocks' plane packers; a driver's `*_prepare` places no image byte), the
layout helpers `pad_to_page`, `w_page`, `plane_end`, `image_total_bytes`, `w_append`, `w_zeros`,
`w_header`, `store_at`, the head record's `store_head_record` and `image_lane_head`, `kq_plane_name`, the TTS blob's `blob_push`,
`weight_slot`, `table_slot` and `conv1d_weight_row`, a TTS quant matrix's shape and mint (`conv1d_quant_rows`,
`conv1d_quant_k`, `conv1d_quant_row`, `q8_matrix_mint`), the streaming Vulkan mint's `vk_mint_plane`, `vk_mint_walk` and
`vk_mint_sink_append`, GigaAM's streamed weight-plane writer `gg_stream_plane` and its plan's spans `gg_job_span` and
`gg_plane_total`, every `*_bake` / `*_bake_into` a GPU flavor's device block (`ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block`)
comes from - a CPU repack bake among them - with the block's piece writers `tower_dev_put` and `tower_bake_q8`, the source-form
writers `tower_dev_write_q8`, `q8_src_region_append`, `tower_quantize_q8_s16`, `tower_stage_scales_src`, `tower_mint_src`, `tower_ga_dev_bake`,
`tower_pk_dev_bake`, `tower_cn_dev_bake` over GigaAM's source read `gg_hold_source`, and the device
gathers the bakes call (`kq_gather_rows_dev` with its scale-row packer `pack_iq_dev_row`, `wd_gather`,
`tower_fc_gather_kq_member`, `q8_gather_rows` and `q8_gather_slice`, `rnnt_dev_slab` and its
slab layout `rnnt_dev_layout`), the region and record lists they gather (`fc_q8_regions` over `fc_gemm_records` and
`fc_front_records`, the kq lane's `tower_fc_kq_plan`, `tower_aud_regions` over `ln_block_regions` and `tower_ct_regions`,
`tower_q3a_regions`, `gemma4a_all_regions` over `gemma4a_block_regions`) and the fronts' halfword stagers
(`tower_aud_stem16` and its pitch `tower_aud_stem_kdp`, `tower_g4a_front16`, `tower_q3a_front16` and its stages
`tower_q3a_stages` / `tower_conv_stage`, the conv panel `tower_stage_conv0_panel`, the padded row copy
`tower_stage_f32_pad_row_stride`), and the declaration lines
of the layout constants `IMAGE_PAGE`, `IMAGE_HEADER_BYTES`, the header's `IMAGE_*_AT` offsets, `SECTION_TABLE_SLACK`, `DWRITE_STAGING_BAND`,
`BLOB_ALIGN_FLOATS` and `TOWER_DEV_ALIGN`. Comments are stripped first, so re-wording one moves nothing, and CRLF
line ends fold to LF before anything is hashed, so a checkout under `autocrlf` stamps as the
LF tree does. A body runs from its `def` line to the column-0 `}` that closes it, or, for a
`def ... => expr` one-liner, to the end of that one line. Each piece folds into one FNV-1a hash
keyed by its file name, so moving a serializer between files changes the stamp.

The closure is wider than the byte-moving set on purpose. The two staging bands only decide how
many bytes a writer stages per pass, and `store_at` writes header scalars rather than plane
bytes; over-inclusion costs a re-stamp, and under-inclusion serves the wrong bytes. What it does
not reach is what a plane HOLDS - the loaders, repackers and quantizers upstream of the mint,
which the identity string and `layout_fingerprint()` cover instead.

A red says the closure moved, and the two repairs are not the same thing. A **re-stamp** answers
a change that provably leaves every byte where it was - a renamed local, a tripwire line, a
helper split, a field added to or dropped from a meta-serialized struct (which
`layout_fingerprint()` already refuses), or a content change that also moved the image PATH,
since an image at a path nothing reads cannot be reinterpreted: `IMAGE_LAYOUT_STAMP_HASH` takes
the value the finding prints and both version numbers stand. A **bump** answers a change that moves bytes, or that
changes what an image at an UNCHANGED path contains: `IMAGE_VERSION` (`dasllama_image.das`) goes
up, `IMAGE_LAYOUT_STAMP_VERSION` follows it, and the hash is re-stamped alongside. Without the
bump a stale image stays structurally valid and silently serves a different model.

### A hand-listed meta serializer pins its own field count {#image-meta-tripwire}

An `Archive` serializer over a struct writes that struct's fields by hand, one call per field, so
a field added to the struct and forgotten in the list reads back zero on every load - no error,
no short read, just a zero. `verify(count_meta_fields(x) == K)` at the top of the serializer is
what makes that loud: the count is pinned, and growing the struct fails the verify until the
field list grows with it.

`REVIEW.das`'s `check_meta_tripwires` walks every `dasllama/` file and reds a serializer that
writes two or more fields without that line. It counts a field write in three spellings: the pipe
form `arch |> serialize` (which also covers `serialize_raw`), the plain call
`serialize(arch, ...)`, and any other `serialize*(arch, ...)` helper - the bulk forms
`serialize_pod_array` and `serialize_strings`, and a nested `serialize_image_meta`.

The set the check licenses is the bulk payload forms themselves, recognized by their shape rather
than their names: a serializer whose header declares an `array` parameter carries a payload, not
a struct field list, so it has no count to pin. Everything else taking an `Archive` is checked.

### The interleave identity lists every lattice format {#dlim-kq-mr-identity}

`DlimCpuConfig`'s interleave tag prints one slot per lattice format in `KqFmt` order (`4/4/4/...`), never only the formats a given model uses, so two configurations with different interleaves can never key to the same identity - and a format added without its interleave shows as its own slot rather than shifting the others.

### The per-format plane table holds the 256-lattice formats only {#image-kq-table-sb-only}

The `Model`'s per-format plane table (`kq`, one `KqPlanes` slot per `KqFmt`) carries planes for the
256-element lattice formats alone - the formats `kq_sb` is true for. A 32-block format keeps its
planes as top-level `Model` fields of the same name (`q51q`/`q51s`, `iq4nl32q`/`iq4nl32s`, `q4032q`/`q4032s`, `q5032q`/`q5032s`, `q20q`/`q20s`, `q10q`/`q10s`, the affine members' `<fmt>q`/`<fmt>s`). The two walks that name
sections - the image writer and the map-back - skip a slot whose format is not `kq_sb`, because
`kq_plane_name` gives that slot the same section name as the top-level field, and a `.dlim`
carrying two sections of one name fails its map-back.
