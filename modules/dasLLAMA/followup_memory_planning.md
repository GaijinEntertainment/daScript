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

## An f16 window still copies its history where the region-fed form declines

**Code:** `region_fed` in `metal_prefill_window`, `pf_gather_cached_host`, `pf_enc_kv_feed` (`dasllama/dasllama_metal_prefill.das`).
**Problem:** An f16 window the region-fed form declines - `DASLLAMA_METAL_PF_REGION=0`, a ringed window past the ring's
slack, key rows that do not pad to 64 inside `seq_len`, an output-only window - reads its keys off f32 panels the host
fills from the region, and short ones through the score slab.
**Done when:** Every f16 window reads its keys in place in the region, and no f16 row is copied into a panel.
