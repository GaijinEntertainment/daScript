# dasLLAMA Architecture - host memory under a device home

Companion to `ARCHITECTURE.md` beside `ARCHITECTURE_ENGINE.md`; a section is cited by its anchor.

### The host holds what the host reads {#host-holds-what-it-reads}

On a discrete home - a backend serving on a device whose memory is not the host's: a discrete card under Vulkan or
CUDA - the device holds a model's weights, and the host keeps a weight plane only where host code reads it on a served
call. Metal wraps the mapped image's pages, and Vulkan on a device that shares the host's memory is the same RAM either
way: neither is a discrete home. What a load leaves on the host is then: the config, the tokenizer and the meta fields;
`fblob`, every f32 row - the norms, the biases (the router's among them), the sinks - which the upload reads and the host chains add;
`embq` / `embs`, the token table in the home's device layout, which the CPU embed decodes a row of and a lane's untied
table is placed on the device from (a tied table's pair views the classifier's entry in a mapped lane); `ple16blob`, the per-layer embedding's model projection in the home's f16 form, which the upload reads as stored (a mapped lane's section; a gguf with no lane drops it once the card holds it); `router16blob`, a discrete lane's or a Metal blob's router rows as halves read off a file that stores them as floats (a Metal blob of a file that quantizes its router keeps them in that format's planes, `router_fmt`) - the one router form such an image holds - and `qsa16blob`, a Vulkan lane's indexer projection rows as halves, each of which the upload reads as stored; the
offset and format tables; and the pinned mirrors of the routed layers the plan serves on the host, which the rare rail
reads (`ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-arena`). The planar quant families - `qblob`, the scale planes,
every K-quant and per-32 pair - are not among them (`trim_drop_planes`). Three loads end there: a trimmed lane mapped
(`ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint`), whose device twin is read off the file and never faulted in
(`ARCHITECTURE_IMAGE_VULKAN.md#lane-file-read`); a lane minted cold, which is then mapped; and a gguf with no lane
(`#gguf-live-load`). A call the driver passes to the CPU rails on such a model is a panic by name (`blob_only_panic`).
No weight plane stays on the host of a discrete home: a lane carries none, and a gguf with no lane keeps none. A test's device-against-CPU compare loads each form in turn: the CPU form parses the gguf
(`load_model_`), collects its reference and is freed before the device form loads.

### A gguf with no lane streams onto the device {#gguf-live-load}

A load on a discrete home that writes no lane - the load with no image (`load_model_uncached`), which is also the
cached load's arm with the image rail off; the image save off; a save that lost a write - runs the mint's walk live
(`load_gguf_live`): the plan-load records every plane's jobs and builds none
(`load_gguf_streaming`), the GPU walk gathers each region off the gguf mapping through the mint's hook
(`vk_mint_gather_hook`) with the device not dry and no sink (`vulkan_live_begin`), and each region goes to the card as
the walk places it. The token table is written into `embq` / `embs` in device layout off the gguf, tied or not (no image
holds a classifier entry to view), the scale halves the plan-load read go once the card holds
them, and the model is the trimmed lane's host half with no image behind it. The load takes this arm where the trim's
admission holds (`resident_trim_decline`) and the model streams whole; a model whose n-gram table rides the mapping, or
one the plan-load does not stream, loads with its planes, the reason logged. The plan-load builds one plane itself: the
per-layer embedding's projection is read off the gguf into the home's f16 rows (`ple16blob`), uploaded by the arm and
then dropped (`load_gguf_live`); a re-arm's plan-load reads the rows again and lends them to its walk
(`resident_ple_rows_lend`). The load's log line names what put it on this
arm and the ask that turns it off. A re-arm streams the gguf again over the same model (`gguf_live_rearm`,
`gguf_live_loaded`): the model keeps its source's path (`rearm_source`) and the NextN head ask its load ran under
(`Model.nextn_ask`), the re-parse runs under that ask whatever the process asks now, a re-parse whose head count is not
the model's fails the re-arm by name, and the walk needs no host plane; a re-arm
whose walk declines drops what it placed and answers `cpu`, the model then serving nothing - every call a panic by name.

### A mapped gguf's pages go as the next tensor's read begins {#gguf-source-release}

Every gguf tensor read goes through `with_tensor_view`, and on a mapping its owner armed (`gguf_source_begin`: the load's
own `fmap`; `gguf_release_arm`: each shard of `gguf_map_shards` and of a family's folder) a read of a tensor outside those the mapping's last read
held begins by letting their whole pages leave the process's resident set (`gguf_tensor_enter`; `release_map`:
`madvise(MADV_DONTNEED)` on Linux, `msync(MS_INVALIDATE)` on macOS, where the advice alone leaves the pages, and
`VirtualUnlock` on Windows, which drops a range that is not locked from the working set) and reading its own tensor ahead.
A load, a mint and a convert then hold the tensors in flight and not the file. The unit is the read in flight and not the
call: an expert stack is read an expert at a time, and a release after each of those reads faults the whole stack back for
the next; an affine triplet is read through three views nested one in another, and a view opened inside another's joins
the held instead of releasing the tensor the outer view is about to read. The whole-file readahead would bring every page
in before the first release, so under the release each tensor is read ahead at its own turn. A gguf held in heap memory -
a synthesized one, an image its host holds - never arms: on such memory the same call discards the bytes; arming a base
replaces any row a load left there. `DASLLAMA_SOURCE_RELEASE=0` (`set_source_release` in process) keeps every page until
the mapping closes; `gguf_tensors_released` counts the tensors whose pages went.

A walk that knows the order of its tensors runs a tensor ahead (`gguf_with_read_ahead`; the mint's walk takes the order
from its measuring walk's asks, `vk_mint_tensor_order`): entering a tensor starts a job that reads the next one off the
disk, so that tensor's own read-ahead finds it read, and the held tensors' pages are let go by jobs, each counted as it is
asked. The walk's thread goes on to its transcode meanwhile, and the jobs join where the walk ends. A tensor streamed raw
(`gguf_stream_tensor_raw_no_read_ahead`) is not read ahead whole: its sink reads it ahead as it streams. The engine's queue
holds a new job back to its join (batched dispatch), so each of these jobs is published at once (`map_range_job`,
`flush_jobque_batch`). `DASLLAMA_PREFETCH=0` turns the read-ahead jobs off and leaves the release jobs on. A process
with no job queue, and one in single-thread mode, asks no such job (`map_jobs_on`): the walk reads and releases on its own
thread, and so do the n-gram table's stream and the slice walk. A walk that panics joins its jobs and clears its state
before the panic goes on (`with_put_back`), as the slice walk does with its kept plane pair.

### A streamed token table is a job a piece of rows {#table-piece-jobs}

The plan-load records a token table - the embedding, the classifier, the per-layer embedding table - whose f16 form is past
`TABLE_WHOLE_JOB_BYTES` (48 MiB) as a job every 65536 rows (`TABLE_PIECE_ROWS`), the piece the device walk places a table in
(`resident_place_table`); a smaller table stays one job. A job's
staging and a placed table's view then hold a piece and never the table - the classifier's gather alone reads its rows as
one run of pieces (`moe_gpu_gather_upload`) - and every count along the way is 64-bit: the E-series' per-layer table is
2.35 billion elements. Every other tensor is one job, an expert stack loaded whole among them: a job holds whole repack
regions (`stream_apply_regions` writes a region once from the job's decode temps and refuses one crossing an edge), and a
piece of a stack would cut an expert's rows; a stack requantized to q8 is read whole as f32 on the way, five bytes an
element of host staging for the largest stack.

### A save that loses a write starts the load again {#failed-save-restarts}

The streaming save consumes the plan-loaded model as it writes, so a save that loses a write part way - the disk full -
leaves a model nothing can be built from. The cached load then writes no lane and starts again off the gguf: streamed
onto the device on a discrete home (`#gguf-live-load`), the same streamed mint into memory on the Metal and CPU homes.
A mint the walk declined fails the load on a discrete home, naming the decline.

### The CUDA window chain's planes are taken when the driver arms {#cuda-window-planes-at-arm}

The residency plan charges the window chain's scratch planes when it sizes the K/V mirror, and the CUDA home allocates
them at the arm's last upload (`crd_pf_setup` from `cud_rdec_upload_norms`), so the room the plan counted is held before
anything attached later asks the card for memory: a block drafter attached to a full card then finds no room through its
own check and keeps its pass on the CPU. `cud_dev_zeroed` counts the allocations the card refused
(`cud_dev_failures`); a setup that allocates several planes reads the count before and after - the host-cut pair a
routed model with experts on the host uploads (`pf_ones`, `pf_ident`) checked by its handles, no count seeing an
upload - and a window whose planes are missing refuses by name (`crd_pf_ready`): no kernel launches over a null plane. Where a prompt's window planes ride the cache ring (`cud_ring_window_wanted`), the arm takes none: the planes are carved off the ring's tails, which the first prompt takes (`crd_window_hold`), and what the tails cannot hold takes device room of its own.

### The CUDA indexer's FP8 pool and the n-gram ctx stage {#cuda-indexer-fp8-pool}

**The CUDA home's indexer keeps a second pooled plane, a byte an element** (`qsa_pool8`, `cud_rdec_set_qsa`), half the
bytes of the halves' plane beside it: regions x indexer layers x (seq / ratio + 1) x key width bytes, plus
`QSA_POOL_SLACK` rows - 80 MiB at sixteen regions of 32,768 rows, ten indexer layers, a key width of 128 and a block of
eight rows, 20 MiB at four regions. The home's scratch counts it beside the halves (`cud_rdec_home_scratch`). The n-gram gather's ctx words stage on the card (`side_ctx_stage`,
`cud_rdec_ngram_table`): `NGRAM_CTX_WORDS` words a row of the token command, 32 bytes a row: 2,048 at the CUDA home's sixty-four rows. The
selection in parts keeps a scratch row a selecting row (`qsa_selp`): `QSA_SELP_WORDS` words, 9,764 bytes, for the wider of
the token command's rows and a window chunk's 1,024 - 9.5 MiB. A window's query heads in fragment order (`pf_qsa_qf`)
take `QSA_FRAG_BYTES` a sixteen (row, head) pairs, 1,024 bytes a window row at four heads. The rows tensor leaf's feed
(`mmf_q`, `mmf_s`, `mmf_m`) is a set every sixteen token rows, four on this home, a set 20 bytes a column of the widest
site it serves (`rows_mma_feed_set_bytes`): 2.5 MiB at a site of 32,768.

### The Vulkan indexer's planes {#vulkan-indexer-planes}

**An indexer layer on the Vulkan home holds regions x positions x key width halves of raw keys, and regions x (positions /
ratio + 1) + `QSA_POOL_SLACK` rows of pooled ones** (`qsa_raw_bytes`, `qsa_pool_bytes`): 8 MiB and 2 MiB a layer at one
region of 32,768 positions, a key width of 128 and a block of four rows, 100 MiB over ten layers. The rows' planes past the
keys (`qsa_row_planes_bytes`) grow with the rows a pass takes and the blocks a row scores;
the scratch of the selection in parts (`vk_qsa_selp_bytes`) is 5.0 MB at a context of 32,768 positions and past it, and none under it.
`vk_rdec_home_scratch` counts them all.

### A mapped lane's token table is touched where the host embeds {#token-table-page-touch}

**The arm of a mapped lane whose decode rows the host embeds reads one byte of every page of its token table's two
planes** (`rdec_touch_host_table`: `touch_token_table` over `embq` and `embs`, the span walk and the job count of the n-gram
table's touch, `#ngram-page-touch`). A step whose rows the host embeds reads each token's row off a random page of the
mapped table, and a page no read has reached is a read off the disk: sixteen rows a step cost 400 to 590 us a step in a
server's first minute and 50 by its third, against 12 once the pages stand (the Qwen4-35B's table on an RTX PRO 6000 pod).
The arm decides who embeds, so the touch sits in it, and a load and a re-arm both pass it. The host embeds a decode row
where the card gathers none, and where routed experts sit on the host: the one-row split command reads the host's row
whoever holds the table. A hyper-connection model's card gathers the N-row command's rows alone, so its table is touched.
A lane whose card gathers every decode row touches no page: the card's plane is read off the lane file, and the mapped
table stays out of the working set. The rows such a lane still embeds on the host - a recurrent model's short peel window -
read their pages as they come. A gguf streamed live keeps its table on the heap, where no page of a mapping stands to touch.

### A mapped n-gram table's pages are touched at load {#ngram-page-touch}

**The load reads one byte of every page of a mapped n-gram table, so the table's pages stand in the
process's working set** (`touch_ngram_table`, a step of `NGRAM_TOUCH_STRIDE`; the snapshot's map,
`map_ngram_table`, and the image's load alike). The table is cut into `MAPPED_TOUCH_CHUNK` spans over
`DASLLAMA_NGRAM_TOUCH_JOBS` jobs (eight unset), and a job reads its span ahead (`prefetch_map`) and then touches it, so the touch rides the
read. The read-ahead brings the table
into the file cache and no further. A page the process has not touched still takes a soft fault at its
first read, and a prompt's gather (`ngram_gather`) reads each position's rows off random pages of the
table - a fresh page a row, a row a head. The faults contend on the process's
working-set lock, which is why the touch rides a few jobs and not every lane, and why the
gather's lanes share them poorly, and over an untouched table a new prompt's
gather is all fault time. Touched once at load, the pages stay mapped for the model's life and the gather
is its decode alone. A streamed save hands the table to the image's writer a group at a time
(`stream_ngram_table`, `NGRAM_STREAM_GROUP`): a group's pages are read ahead and touched before its turn, so the
writer's copy takes no fault, and a job reads the next group off the disk while this one is written. The table counts in the working set as the same physical pages the file cache already
holds, with no second copy. Reading the rows off the file instead of the mapping (buffered or direct), and
copying the table into the process's own memory, are both slower than the faults.

### A checkpoint's meta holds a tensor entry an expert projection {#checkpoint-meta-entries}

A checkpoint that keeps its routed experts a module each gives the meta two tensor entries an expert projection - the codes
and their block scales - beside the stack's own entry and its `.scale`, a pair entry a codes tensor (`fp4_block_scales`) and a
run list a stack (`runs`): 61,440 tensor entries, 30,720 pairs and 120 run lists of 256 on a model of 40 routed layers of 256
experts. The draft head's fused float stack adds a run entry an expert for each of its gate and up stacks, and the n-gram
table one a row shard. The meta's own buffer holds what it synthesizes: the 1 + w gains, the stacks' `.scale` vectors, the
deltanet's smalls and the joined head projection in the checkpoint's dtype. All of it lives for the load alone - the meta is
freed when the load, or the mint, returns; a family's folder keeps meta and buffer (`WeightFile.folder`, `.made`) until its
image is mapped in their place. That buffer is its norms, about `8 x layers x dim` bytes: 2.6 MB on Qwen3.8-27B, 0.2 MB on
Qwen3.5-0.8B. Of a model split over several GGUF files, `.made` also holds the planes a kernel reads as one and the cut
parts, for as long as the file is served: a layer's two head norms, `8 x head` bytes, and its two gates, `2 x heads x dim`
weights rounded up to whole tiles of rows - 0.7 MB in Q8_0 on Qwen3.8-27B, for each layer that is cut there, and as much
again in a buffer on Metal.

### A discrete home's device-home session holds a key a layer for its recurrent state {#device-home-session-host-bytes}

A device-home session of a discrete home allocates no host array for its recurrent state
(`ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner`): the two arrays, 19 MiB on Qwen3.5-0.8B Q8_0, stay empty. In their
place it holds `Session.dn_keys`, `4 x n_layers` bytes: 96 at 24 layers, 256 at 64.

### The Metal home's K/V arena and checkpoint rows hold a session's whole state on the device {#metal-kv-arena-bytes}

The Metal home keeps every session's K/V in one device buffer (`arena_open`,
`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`) and the host holds no copy of it. The arena is `sessions x slice`: a
slice is the model's whole context, `context x row` bytes over every layer's K and V planes - a ringed layer's rows counted to
its ring alone, an indexer model's raw and pooled key planes behind them - rounded up to the route step, and a recurrent
model's state behind those (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`). Llama-3.2-1B under f16 K/V is 32,768 bytes a position
(sixteen layers of 512 halves, a K and a V plane each): 128 MiB a session at a context of 4096, 512 MiB for four sessions,
1 GiB for four at 8192. An arena that grows under held slices (`arena_grow`) holds the old and the new buffer until the copy
ran. A recurrent slice's state is `DN_REGIONS` copies of the whole recurrent state and the n-gram ring, then up to
`RDEC_DN_SNAPS` checkpoint rows, each one copy and a ring, as many as the scheduler's fit holds
(`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints`). On Qwen3.6-35B-A3B, thirty recurrent layers of 32 value heads
of 128 under a half state, a copy is about 33 MiB: about 98 MiB of live copies and 131 MiB of rows at four, a slice's fixed
cost beside its K/V whatever the context - 916 MiB for a scheduler of four streams, 523 MiB at one checkpoint row.
