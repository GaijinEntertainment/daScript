# Memory planning - follow-up work

How the homes plan device memory and residency: what a plan cannot see, and the copies a session keeps.

Rules: `REVIEW_FOLLOWUP.md`.

# Discrete homes

## The Vulkan would-accept probe ignores device caps

**Code:** `vk_moe_would_accept` (`dasllama/dasllama_vulkan_common.das`), `vk_rdec_prepare`
(`dasllama/dasllama_vulkan_decode.das`).
**Problem:** The probe answers from a stack's format and shape alone, and the device-cap declines - shared memory,
storage range, a kernel class - happen only inside a live `vk_rdec_prepare`, so a scheduler cannot predict them offline.
**Done when:** A would-accept probe consults the device caps, and a plan names such a decline with no live round trip.

## The resident plan's desktop reserve is a fixed guess

**Code:** `RDEC_OS_RESERVE`, `RDEC_OS_RESERVE_COUNTED` (`dasllama/dasllama_gpu_resident.das`).
**Problem:** The plan leaves a fixed reserve for the OS, and on a card that drives a live desktop the driver pages and
decode collapses well inside that margin.
**Done when:** The reserve is measured on a box with a live desktop over several slacks, and the constant or a rule is
set from the reading.

## An n-gram table past the device's room gathers on the host on Vulkan

**Code:** `vk_rdec_ngram_table` (`dasllama/dasllama_vulkan_decode.das`), the n-gram table's `pinned` home.
**Problem:** The Vulkan device gather holds the table as a copy in device memory, so a model whose image and table do
not fit together keeps the host's gather, and `pinned` serves as `card` there, where CUDA reads such a table in
page-locked host memory.
**Done when:** The table's shards bind from host-visible or imported host memory (`VK_EXT_external_memory_host`) where
the device copy has no room, that form is measured against the host's gather on an integrated and a discrete device,
and `pinned` takes it.

# Metal

## A window's K/V rows pass through one f32 panel pair

**Code:** `pf_kv_panels_acquire`, `pf_enc_kv_store` (`dasllama/dasllama_metal_prefill.das`), `MetalPfKvStoreT`.
**Problem:** A layer's K and V projections write the window's rows into an f32 panel pair the fused store reads back, so the
rows cross device memory once more than their codec needs: the projection tile (32 rows by 64 columns), the split-K forms'
partial planes and the matrix unit's stores hold no finished head, while the norm and the rope read the whole head.
**Done when:** The K and V projections write a window's rows into the region slab in its codec, and no window holds an f32
K/V panel.

## A shared prompt prefix crosses the host page pool between streams

**Code:** `metal_kv_pool_up`, `metal_kv_adopt` (`dasllama/dasllama_metal_common.das`), the scheduler's prefix cache.
**Problem:** A stream can adopt only its own parked rows; a new stream on a prefix another stream holds takes it up from the
host page pool, which keeps one more copy of the prefix, and the pool's pages count against the device's memory.
**Done when:** A mode with no host pool knows which device slice holds which token ids, and a new stream copies its prefix
from another stream's slice on the device - the recurrent state at the prefix's end from a device checkpoint, a ringed layer's
match cut at the ring's floor - and 8 streams on a 1M base fit with no pool.
