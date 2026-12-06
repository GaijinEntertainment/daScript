# dasLLAMA Architecture - the prepared-image rail, the vulkan lane's mint

Companion to `ARCHITECTURE_IMAGE.md`; this document carries two sections, `ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint`
and `ARCHITECTURE_IMAGE_VULKAN.md#lane-file-read`, each cited by its anchor.

### The vulkan lane is minted off the gguf by its own walk {#image-vulkan-mint}

A vulkan-armed cold load mints the vulkan lane and no other: the streaming save (`save_model_image_streaming`, its
in-memory twin under `DASLLAMA_IMAGE_SAVE=0`) runs the GPU walk at the first plane's turn, dry, and every entry the walk
places is gathered off the gguf mapping and streamed to the writer as the plan records it (`vulkan_mint_begin`, the
sink's `VK_ENTRY_ALIGN` import windows), so on the file sink the device twin never sits whole in RAM and no planar file
precedes it; the in-memory sink holds the twin inside the chunk it serves from, as it holds every plane. The walk under
the mint collects alone: `vulkan_mint_begin` sets the live tier's `dry` flag for the walk's span (`moe_gpu_mint_dry`),
so every device-side site - the pinned stream stacks, the device buffers, the uploads - skips as the offline bake's walk
does, since the lane the walk mints is mapped and armed right after and a device armed off the build would only be
dropped; the pinned stacks a live walk would build are the model's streamed experts whole, which is what a 64 GB box has
no room for beside the lane. A model's PLE n-gram table (`ngram_tab`, the largest raw plane a model carries) rides the
same rail: the streamed load leaves it on the mapping (`ngram_stream_source`) and its plane's turn writes it straight off
the gguf a group at a time (`gguf_stream_tensor_raw_no_read_ahead`, `stream_ngram_table`), sized into the save's reserve, so the table never has a copy in RAM either.
`utils/dasllama-convert --stream -f vulkan` is this rail under the dry bake arm, not a rail of its own
(`REVIEW_MEMORY.md`). An entry's source is the run of streamed jobs that together hold its elements - one job, or the adjacent jobs a MoE
stack takes when the loader records it one expert at a time (`stream_job_span`) - transcoded into a view of the model's
planes in the file's own order whose offset 0 is the run's first `woff` (`stream_job_view`: the scale halves as the gathers
read them, no repack region applied), and the arena placement's own gather runs over that view at one row a group
(`layout_gather_dispatch`); a Q8_0 entry splits straight off the file's blocks (`vk_mint_split_q8`). The gather keeps the last run's view while the next entry sits in the same run
(`vk_mint_gather_hook`), so the pieces of one entry - a token table's rows - share one transcode; an nv4 entry's site
scales ride into the view under its rebased keys, one a slice, so a stack's experts keep their own. A model whose streaming
plan disarmed has no jobs and its planes whole in RAM, and the walk gathers them as the eager rail would; an entry no run
of recorded jobs holds is a shape the mint does not know: the hook feeds the walk a zero stand-in of the entry's size so
the walk runs to its end without a gather over a plane the stream never filled, records the entry, and the mint declines
after the walk - a panic there would take a server down at boot, where its loads run under no catch. The entries the
walk places depend on the device, so `vulkan_mint_measure` sizes the twin by running the same walk first, its gathers
answering sizes only (`dev_rows_bytes`). The plan
lands in `t.vkplan` for its own turn, which follows `vkblob` in field order. An armed tier that places nothing writes no
twin: the lane carries the planar families alone, as a CPU-mode load's lane does. A CPU-mode load of the same file mints
the CPU lane on its own first load: each lane is its mode's (`#image-lane-name`). The mapped lane arms the device
through the slice walk; the mint's dry walk armed nothing off the streamed struct the map replaces.

**The CUDA home mints the `cuda` lane by the same walk.** The mint, the slice and the stream
sources live in the shared driver (`dasllama_gpu_resident`), so the CUDA home's registration fills the same seats - the bake
tag off the discrete config section with `home` set to `cuda` (`cud_dlim_source`), the dry-bake arm (`cud_dry_bake_arm`: it
refuses a config whose `home` is not `cuda` or whose tag disagrees with this process' wants, arms the device for the walk's
kernels, and hands the walk the config's `vram_mb` as the dry budget - `cud_mint_dry_budget`, read by `cud_dry_budget` under
the dry flag - so the card's live free memory never sizes a bake and a bake beside a loaded model plans the lane an empty
card would), the would-accept
arithmetic (the format and the row lattice) and the mint's dry flag (`cud_mint_dry`: every seat the load walk reaches runs
its accept / refuse arithmetic and allocates nothing, the arenas counting blocks with no device memory behind them,
`g_cud_dry_arenas`; the pool arms nothing and the pre-step's projection stays with the host under the dry walk, as on the
Vulkan home) - and `image_lane_name` folds a `cuda*` tag into the `cuda` lane. The two lanes hold the same device-layout
planes and differ in the plan each home's walk lays; a box with both homes keeps one lane each. The CUDA home's stream mirrors are its own pinned copies, never imports of the mapping, so the unmap notice
has nothing to release there.

**A lane is the trimmed lane, and a load it cannot serve fails.** `planes_trimmed` is answered by `resident_trim_decline`
before the walk (the meta serializes first): the gate chain `resident_upload` declines by (`resident_decline_reason`: the
seams, a prefill pinned or overridden away from the driver, the features, every layer's shape and plane forms), the NextN
head where there is one, the per-layer embedding table, and the plan's fit in the driver's arena, asked quietly so the
pinned-context line prints once per walk. A decline fails the load naming it (`load_discrete_lane`), and so does a walk
the mint cannot honour - the whole-model driver did not arm, a walk that baked no plan, a token table no run of jobs
holds or in a format with no device row (`vk_mint_walk` abandons the save; nothing is written). The converter asks the
same answer over its dry walk's plan, so a model mints on both rails or on neither. The planar families are refused at
their turns (`trim_plane_dropped`); an untied token table is written into `embq` / `embs` in device layout straight off
the gguf by the walk's own gather (`vk_mint_emb_decline` through `vk_mint_gather_hook`: a Q8_0 table split off the file,
any other off the file-order view) and sized as that layout (`trim_emb_plane_bytes`); a tied table is stored once, as the
classifier's baked entry, and the map points `embq` / `embs` at that entry in the mapped `vkblob` (`trim_emb_alias_cls`
in `parse_image`; an image whose plan lacks it is declined). The CPU embed decodes a device row (`kq_dev_row_f32`), and
the device places the untied table by copying its slices. The image serves the device and the CPU embed alone: a call
the driver passes to the CPU rails panics by name, and a mapped lane the driver does not arm for is refused at its load
(`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#vk-shared-device`). The mint's state - the walk's pointers into the save and the
driver-side mint arm - is reset by every bake entry point, so a panic mid-walk leaves nothing armed for the next load.

The identity does not fold the context pin, the mirror codec, the sliding layers' ring pin or the host-layers ask
(`DASLLAMA_GPU_CTX_MAX`, `DASLLAMA_GPU_KV` / `set_gpu_kv_dtype`, `DASLLAMA_VK_KV32`, `DASLLAMA_GPU_KV_RING` /
`set_gpu_kv_ring`, `DASLLAMA_GPU_HOST_LAYERS` / `set_gpu_host_layers`): each moves what the plan charges the card, since
the K/V mirror is the device's and never the lane's. On a MoE one lane serves every host-layer split. A routed layer's expert stacks
are gathered the same way whether the plan keeps the layer on the device or moves it to the host - one gather a stack,
row-major, an expert's rows contiguous - so the split changes no byte of the lane, only the order the minting walk laid
the stacks in: a device layer's after that layer's own planes, a host layer's behind the classifier. The slice walk
finds a lane entry by what it gathers and not by its place (`vk_bake_find`: the entry at the cursor where the walk runs
in the lane's own order, else the one the plan's index names), so a run under another split maps the same lane and
reads the same stacks in another order; the lane's name and plan carry no split. A decline of a mapped lane under this
run's knobs fails the load naming the decline and the knobs the identity leaves out (`load_model_image`, `trim_lane_run_knobs`). Every expert stack
the device holds or streams has its twin in `vkblob`, and the host
reads a streamed stack off its pinned mirror (`ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena`); a host layer
whose expert format no row-major kernel reads fails the load by name (`resident_host_fmt_unread`). A lane with
per-layer embeddings keeps the model projection as the discrete homes' f16 rows (`ple16blob`, uploaded as stored) and holds its table on
the device alone: a call that brings no token id is refused by name at the host's gather (`ple_gather_row`). A lane of routed experts holds its router rows as halves alone (`router16blob` under `router_f16`, in the device plane's layout: a routed layer's rows, then its shared-gate row; `fblob` holds no router row, and the CUDA home's lane holds the same), and a lane with an indexer holds the indexer's projection rows as halves alone (`qsa16blob`, the one projection plane on the device; `fblob` holds none, so an indexer layer on the CPU rails of that model fails by name); the load reads both off the file's rows and the arm uploads them as stored. A walk
region neither the lane's twin nor the mint's source holds - the plan diverged from the lane's - panics by name
(`moe_gpu_gather`): no region is ever gathered off the CPU's planes.

An armed load with no lane of its own mints one off the gguf whatever other lane sits beside the file: the CPU lane is
that home's, and the armed load never reads it. With the image save off, or a save that lost a write, the gguf streams
onto the card with no lane written (`load_gguf_live`), or the load fails naming why.

### The slice walk reads the device twin off the lane file {#lane-file-read}

The slice walk reads each baked plane off the lane file into the upload's staging (`vk_slice_from_file`), not out of the
mapping, so the twin's mapped pages are never faulted: after a load the process holds the sections the host reads - the
f32 rows, the untied token table, the plan, the offset tables - and nothing of the twin but a tied table's classifier entry,
which the CPU embed reads in place. The twin lies in the file in the walk's order, and three things keep the walk from
waiting on the read. Jobs read the mapped twin ahead of the plane being read (`slice_read_ahead`: `prefetch_map` over
`SLICE_AHEAD_CHUNK` spans, `SLICE_AHEAD_BYTES` past the plane), which brings those bytes into the file cache and none
of them into the working set; the jobs join where the walk ends. A plane's read is cut over up to `DASLLAMA_LANE_READERS`
readers, a file handle each (`vk_slice_read_span`). And the walk keeps one plane pair from a placed plane to the next
(`overwrite_resize`, which keeps its capacity): a fresh pair a plane takes a first-touch fault for every page of the twin. The mapping stays for the host's
sections and as the walk's other arm: a chunk-built image, a lane no file names and `DASLLAMA_LANE_READ=0`
(`set_lane_read`) copy the planes out of it, and the walk's closing line counts the planes it copied and says why. A
lane's file is named by its image's base (`vk_image_source_set`) and named again at every upload
(`vk_image_source_recall` in `moe_gpu_upload_lane`), since the upload's first step drops the installed model and the
walk's file name with it; a re-arm (`gpu_slot_rearm`) reads the file the load read. The name lives in the re-arm sources
(`rearm_source`), one row a loaded model by `model_planes_key` - a lane's file and its twin's place in it, or the gguf a
live load streamed - which a model drop leaves in place, the re-arm following one: a row goes when a parse or a live
load lands at its key, and until then holds a path and two numbers for a model that is gone.
