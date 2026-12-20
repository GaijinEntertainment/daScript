# dasLLAMA Architecture - the sliding layers' K/V ring

Companion to `ARCHITECTURE_GPU.md`; a section is cited by its anchor. This document carries how both GPU homes hold a
sliding-window layer's K/V region rows as a ring, and the floor a ringed history continues from. The regions themselves are
`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-plan` (Vulkan) and `ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena` (Metal).

### A sliding layer's region rows are a ring of its window and one command's rows {#kv-sliding-ring}

**A query on a sliding layer reads the `window` positions up to its own, so the region keeps no older row of that layer.** A
sliding layer that owns rows holds `kv_ring_rows` of them: its window plus the most rows one command writes before its
attention reads (the slack), rounded up to the attention tiles' 64-row step; position `p`'s row sits at slot `kv_ring_row(p,
ring)` = `p % ring`. A global layer, the NextN head, a ring that would reach the context, and every layer under
`DASLLAMA_GPU_KV_RING=0` (`set_gpu_kv_ring` in process) keep a row a position, `ring` 0. A shared-KV layer reads its donor's ring. A home whose row movers would copy a layer's rows end to end declares
`install_moe_gpu_resident_kv_ring(false)`, and the plan then seats a row a position on every sliding layer whatever the knob
asks, announcing the flat slabs; every home rings.
The slack is what makes the ring sound: a command writes its rows before it attends, and the earliest query of a command of `n`
rows reads back to `window - 1` rows under its own position, so the ring must hold `window + n - 1` positions at once; the Vulkan
slack is the window chain's 512 rows, past the N-row command's 16 and every verify.

**`kv_ring_row` is the one address of a region row.** Every kernel that stores or reads a region row - the rope-and-store
stamps (`GkRopeKvStore`, `GkQknRopeKv` through their `ring` field), the window's rope store, the block codecs' stores and the
CUDA home's f16 shadow pass, the decode attention, the flash tiles and the chunked tiles - maps a position through it from the layer's `ring`
push field, and every host mover reaches the rows through the Vulkan accessors `rd_mir_row` (a position's row in a region) and
`rd_ring_runs` (a span cut to the runs that sit back to back in the slab: its last `ring` positions, split where the slots
wrap) or, on the CUDA home, through `kv_ring_runs` itself over the layer's region base; the drafter's borrow of the target's
region reads through the same accessor. A flash tile's step loads 64 (or 32, or a
16-row fragment) keys that never straddle the wrap, since both the step start and the ring are multiples of the step; the keys a
tile loads under a query's window or past the last position land on slots holding other positions' finite rows, which the mask
drops. The CUDA home's f16 shadow stays a row a position: the shadow pass reads each attended position's ring slot and
the tiles read the shadow flat; the Vulkan tiles read a block codec's ring in place.

**The plan charges the ring, not the context.** `resident_mirror_slabs` seats a ringed layer's `ring` rows in its slab;
`resident_ring_bytes` is the part of the mirror the context does not scale, which `resident_fit_ctx` holds fixed when a plan
shortens its context, and `resident_binding_ctx` bounds the context by the widest flat layer's row alone. On gemma-4-26B-A4B
(25 of 30 layers sliding at window 1024, two kv heads of 512 on the global layers) the strict 32768 x 4-stream f16 plan's region
falls from the whole context on every layer to the five global layers' and 1536 rows of each sliding one.

**On Metal a stream's slice lays its layers in layer order, a flat layer taking the context's rows and a ringed one its
ring's rows** (`KvRegionLayout`: a layer's base is the context times the flat rows ahead of it plus the ring rows ahead of it),
and `kv_region_lbase` / `kv_region_row_at` / `kv_region_ring` are the accessors every store, attention form and the gemma drafter's
borrow read; the attention stamps take a ring's base past the per-layer stride as `layr` and map a position through
`kv_ring_row`. Metal's slack is the home's prompt window (`kv_region_ring_slack`: the window a program pinned or the knob names,
`pf_window_rows`, else 4096 rows), and a ring that would reach the context is a row a position. A slice is cut under the
layout in force - the context and the window are part of its key - so a session whose model's context or window changed
under it loses its slice at its next step (`kv_region_stranded`). The window stores a row at its ring slot (`kv_ring_row`), and the
region-fed prefill form reads a ringed layer's keys there through `AttnArgs.ring`: the key-split flash reads a step - 16 keys
on the matrix unit, 64 on simdgroup matrices - at `kb % ring`, and a ring of whole 64-row runs puts no step across the wrap. That form serves a window of at most the slack's rows, so the ring holds every key the window's queries read once
its own rows are stored; the engine sends a longer prefill as consecutive windows of the slack
(`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-kv-region`).

### A ringed history continues from its floor {#kv-ring-floor}

**Rows a command wrote past a ring's slack overwrote the window under every earlier position.** A claim's high-water mark
(`RdecRegion.hw`, the most positions its rows ever reached; a Metal slice's `KvRegion.hw`, raised in `kv_region_prepare`)
puts its floor at `hw - slack` (`rdec_ring_floor`): a continuation
from that position or later finds its window whole, one from earlier does not, and no copy of the overwritten rows exists - a
host-cached session's cache took only what the ring held when it hydrated. So the floor travels with the history:
`Session.kv_ring_floor` is set when a prompt claims its region from the start (`rdec_claim`, a one-window prompt past the slack
included) and rises as the driver writes (`rdec_rows_hold`), a call at a position under it panics
(`kv_ring_floor_check`; a call at position zero - a prefill from it or a decode of row zero - rebuilds the history, drops
the claim's high-water mark to the rows it writes and clears the floor), a device-home adopt or a pool export under
it refuses (`gpu_device_kv_adopt_`, `gpu_device_kv_export_`), a pool import under the carrier's refuses, and a prefix-cache page
records its donor's floor (`PrefixEntry.ring_floor`), so an attach is cut to the longest run of pages whose floors it reaches
(`prefix_plan_floor_cut`) and the session it fills carries their floor. A conversation's next turn continues from the turn
before it and keeps its rows; an opening another conversation shares, or a rewind past the slack, prefills again - the trade
llama.cpp makes for its own sliding-window cache.
