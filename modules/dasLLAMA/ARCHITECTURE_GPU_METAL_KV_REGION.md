# dasLLAMA Architecture - the Metal region arena

Companion to `ARCHITECTURE_GPU_PREFILL_WINDOW.md`; a section is cited by its anchor. This document carries the Metal
region arena: the session's device-only K/V slice, the arena's growth, the pinned and parked slices, the page pool behind
the regions and the route entries.

### The region arena and its route entries {#kv-region-arena}

**A Metal-image model's session holds no host K/V: its region - a slice of one device buffer, the arena - is its only copy.**
`create_session` allocates no cache for it (the paged constructor takes no page), every step and window writes its rows in
the region, and nothing reads them back. The slice is cut at the session's first step, copy or recurrent state
(`kv_region_bind`) for the model's whole context - a flat layer's rows at `seq_len`, a sliding layer's ring past them
(`ARCHITECTURE_GPU_KV_RING.md#kv-sliding-ring`), an indexer model's key planes behind the V plane, and a recurrent model's
state behind the K/V part (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`, the checkpoint rows the session's scheduler picked) - and
held until the
session's release gives it back (`kv_region_session_released`) or another session takes it. A session's history is the rows the
device wrote, `[0, watermark)`: a call under the watermark steps the history back, which moves nothing since a row sits at its
position; a call past it panics (`kv_region_gap_panic`), because no copy exists to bring the rows between from - and a session
that holds no slice panics there before it takes one, so a call that cannot be served costs no other session its rows.

**The arena is cut for the sessions asked, and under a held slice it grows by a device copy.** It is one buffer, so the device's largest
buffer bounds every asked session's slice together, and its whole length weighs on the process once a pass binds it,
whatever rows were written - an arena of 48 slices with one in use weighs 48 - so it is cut for the asked sessions and no
more, at the slice of the session that opens it. The count is the regions a program asked (`set_gpu_resident_regions`,
one by default) or the streams the live schedulers stated (`gpu_kv_fixed_room`; `create_scheduler` states a Metal-image
model's streams, and its delete withdraws them, `KvFixedRoom`), whichever is more (`metal_kv_sessions_asked`). The arena is
made anew at a first slice while no slice is held (`arena_open`); a session that finds no room while fewer slices are held than
sessions asked - a scheduler stated its streams since - grows it (`arena_grow`: a new buffer, each held slice copied across at its own offset). A session that finds every asked slice held takes the least recently prepared session's (`kv_region_bind`), as a discrete home's
session takes the least recently used region: the loser's rows are gone with its slice, so it starts again from position 0
or its next step panics naming the ask, and a session kept alive but never stepped again costs no region. One command's
sessions - a batched step's rows, a window's segments - never take a slice from each other (`kv_region_joint_begin`), and a
command over more sessions than slices panics. A Metal-image session whose whole
context's slice passes the device's own bound is refused at its creation naming the rows the device holds
(`kv_region_session_admit`), and an arena for the asked count past it panics at its opening.

**A device-home session on Metal is pinned to its slice, and a finished one parks its rows under a claim.**
`create_device_session` on a Metal-image model makes the host-less session with `Session.kv_pinned` set and not the whole-model
driver's `device_kv`, whose riders (streams made on the card, no window captures) are that driver's: no other session takes a
pinned slice, so an outsider that finds every slice pinned panics and the holder steps on. The device-home verbs reach the
Metal home through the facade by what they are handed (`DeviceHomeSeat`: a pinned session, or a negative claim - the driver's
are positive): `gpu_device_kv_park` moves the slice from the session's uid to its claim (`g_parked`), where it outlives the
session until a session takes it, least recently prepared first with the unpinned live ones, or a weights drop gives it back (`parked_drop_all`); `gpu_device_kv_adopt` hands a
fresh session the claim's first `npos` rows by re-keying the slice - no row moves - and refuses more rows than the claim holds,
another codec's, a position under the claim's ring floor, and a claim already adopted or taken. The scheduler's device mode
(`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan`) rides that on Metal with the home's own prompt window and the
scheduler's codec: a conversation's next turn adopts the rows the turn before parked and prefills its new suffix alone. A
Metal-image model's scheduler starts in that mode (`create_scheduler`): its streams' K/V lives in their regions alone, so
the mode is what keeps a conversation's rows between turns. A
recurrent model's state is parked with the rows and adopted where it stands (`ARCHITECTURE_GPU_MTP.md#dn-slot-pool`); its
prefill window ends at each checkpoint stop, where the window's end keeps the state. A prompt's media rows park with the
rest: a span's positions are ids of its rows' content, so a claim matches a later prompt across the same media and stops at
other media's first row; a hit that ends inside a span is no hit, and the session starts at its region's first row.

**A page pool stands behind the regions** (`ARCHITECTURE_ENGINE_SERVING.md#device-home-pool`, `Scheduler.pooled`). A scheduler
asked for pages over a Metal-image model keeps its `KVPool` and prefix cache while its streams take no page, and in device mode
the scheduler's pool path runs as on the discrete homes: a parked claim's rows go down into the pool's pages before another
session takes its region (`DeviceHomeSeat.victims`, `pool_down`), and a returning conversation's opening comes up into a
fresh region (`pool_up`). The pool's blobs are wrapped in place as device buffers for a move (`pool_blob_buffer`), so the rows move as
device copies (`MetalCopyBytes` through `register_device_copy`, a run a span of pages back to back, cut at a ring's wrap) and stand once. A recurrent
state enters the prefix cache as a host snapshot off its slot or its checkpoint row (`dn_slot_snapshot`) and returns
through the session's host arrays, which its next step syncs into the slot. A context file saves and restores that pool. A
draft head's rows are a layer among the rest and move with them. An indexer slice's raw keys ride the moves as the pool's key
plane holds them, a position's slots together (`MetalQsaRowsMove` through `register_qsa_pool_keys`), and its pooled keys are
built off them once they are up (`MetalQsaKeyPool`); rows that go down with no keys mark the pool keyless, and an indexer slice
takes no rows up from a keyless pool (`KVPool.qsa_keyless`).

**A route row is four 64-bit words.** A route table - the batch step's, the verify's and the single row's fused
attention - names each row's K and V slice, or under a per-layer table the layer's slab inside it, as a 64-bit count of
32-byte steps from the arena's start (`route_entry`, `ROUTE_STEP_BYTES`), then the slice's rows and the row's key count
(`route_row_put`; `rt_k`, `rt_v`, `rt_cap`, `rt_cnt` in a kernel): a slice is addressed wherever it lies in a buffer of
any length. The last word's high half is the key a sliding window ends at where that is not the key count - a prompt
window's media-span row sees the span whole while its window ends at its own position (`rt_reach`) - and zero elsewhere. A kernel moves its arena planes to the row's entry once a thread (the shader DSL's `arena_step`), and takes
every offset inside the slice in 64 bits too: a layer's base (`sq_route_base`, the layer's row prefix times the slice's
rows plus the rings ahead of it, `RouteLay.layr`, a 64-bit offset on every home's argument struct), a row's inside its layer, an indexer key's inside its plane (the layer's slot times the keys a slot times a key's
width: on this home `GkQsaArgs.rbase` and `pbase` are the slot, `rstride` and `pstride` its keys, `metal_qsa_args`).
Kernel code writes that product in one place, `kv_at(row, width, e)`, and a store's row in `rt_store_at`; the folder
gate holds kernel code to them. What stays 32-bit is a count the design bounds - a slice's rows and a row's keys, both
positions - and a lane's offset inside one row. A dispatch's grid counts in 32 bits, so work that could outgrow it goes
in runs: a device copy a GiB a dispatch (`device_copy_run`); the window's row store is a threadgroup a head and row, its
grid well inside 32 bits; an indexer's score dispatch is one chunk's rows, which the prefill cuts to a 16 MiB
score plane, and `metal_qsa_enc_score` refuses a grid past 32 bits by name. Every slice starts on a step (`arena_alloc`) and every layer's slab lies on one: a K/V row
is a multiple of 32 elements and a ring a multiple of 32 rows. The window's half-row conversion binds each plane's
destination at its own byte offset, so neither plane's rows count from the other's.

### A shared opening copied slice to slice {#kv-prefix-copy}

**A new stream copies an opening another stream's slice holds, on the device, and the holder keeps its own.** At admission
the scheduler matches the prompt against every live stream's prompt rows (`live_best`) beside the parked claims
(`parked_best`), each counted only where its slice's ring still holds the match (`gpu_device_kv_floor`): a live stream is copied (`gpu_device_kv_copy`, `metal_kv_copy`). A parked claim is adopted, or copied where the match
stops short of the claim's rows and a slice stands free (`parked_copy_claim`, `gpu_device_kv_unheld`): the claim keeps the
rows past the match for its own next turn, and no other claim's slice is taken for it. So an opening a running stream holds
costs no prefill and no host pool. The slices share one layout and context, so a layer's rows lie at
the same offsets in both: a flat layer's opening is one run a plane, a ringed layer's the slots its ring holds under the
source's high water (`kv_region_copy_spans`) - an opening under the source's ring floor or a source of other indexer planes than the new slice's is refused, as an adoption is -, an
indexer slice's raw keys and the pooled keys of its whole blocks a slot at a time. A recurrent opening stands only where the
source's state does: its own position or a checkpoint row's (`dn_state_source`), the state and the n-gram ring copied into
the new slot's live region (`dn_slot_copy_in`). The source's slice and slot are kept off the take while the copy binds the
new ones (`g_copy_source_claim`). With no host pool (`DASLLAMA_DEVICE_POOL=off`, or `auto` where the pool's pages would pass the
device's working set beside the weights, the regions and the states, `metal_kv_fit`) the regions are the whole cache: an
opening lives while a slice holds it. A scheduler whose weights, regions and states alone pass the working set is refused at
its creation, the bytes named (`device_fit_checked`): the regions are every slice the arena opens for - its streams beside
the other schedulers' and the regions a program asked -, the states each slot's with its checkpoint rows and n-gram ring.

**A parked claim whose rows stand in another slice is the first slice a session takes.** At admission the scheduler marks
every parked claim of a dense model whose tokens open, whole, a longer parked claim, a later parked claim of the same
tokens, or a live stream's laid-down prompt rows, where that holder's ring still holds them (`mark_held_elsewhere`). The home puts each marked claim's slice and state
ahead of every other in the take, and keeps their least recently used order among them; a claim no longer marked returns to its own (`gpu_device_kv_evict_first`,
`metal_kv_evict_first`, `EVICT_FIRST_TICKS`). The slice that goes holds an opening that lives on in another slice, so with no host pool
the opening survives the eviction. Of two parked claims that match a prompt equally, the one whose rows stand elsewhere is
adopted (`parked_best`), and the only copy of the other stays in place; a scheduler whose list of parked claims is full
forgets such a claim first (`parked_drop_at`).
