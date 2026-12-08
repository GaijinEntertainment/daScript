# dasLLAMA Architecture - the CUDA home's cache ring

Companion to `ARCHITECTURE_GPU_VULKAN_STREAM.md`; a section is cited by its anchor. This document carries what the
CUDA home's expert cache ring (`ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-cache-ring`) does beyond holding a layer's
experts: how it sizes the batches it lands ahead of a window (`#ring-landing-ahead`), and the claim kernel that lets
the host take a queued bundle back (`#cuda-bundle-claim`).

### The CUDA home's cache ring sizes each batch it lands ahead by whether the batch was through {#ring-landing-ahead}

**A batch landed ahead of its layer's window holds at most its window width's cap (log2 rows a class), and each batch is
judged when the reads behind it come due.** The card carries its copies to and from the host one at a time in the order
they were queued, whatever stream queued them (`ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-sweep`), so a window's read of
its sums waits behind a batch still on the link. At the window's join (at the next window's opening under
`DASLLAMA_GPU_PF_AHEAD_JUDGE=1`) a batch that is through grows its width's cap by one expert, and one still on the link
cuts it by a quarter (`cring_ahead_judge`). The second batch (`DASLLAMA_GPU_PF_AHEAD_MORE`) is judged once the window's
reads have landed, by the measured time between the compute stream's mark where the window's rows and logits were ready
to cross and the copy stream's mark behind the batch (`cud_ring_ahead_cut_judge`): where it ended after the reads were
ready they waited that long behind it, and its cap falls by the experts that time carries (`CXF_LAND_MS` an expert);
where it ended before, the cap grows by half the slack.

### On the CUDA home a bundle the host takes back runs nothing on the device {#cuda-bundle-claim}

**Under `DASLLAMA_GPU_PF_STEAL` each bundle's GEMMs are queued behind a claim kernel of one block** (`CuXfClaim`,
`cud_xf_claim`). Its thread 0 reads the host's ask in the bundle's word pair of the mapped claim block and stores the
answer beside it (`XF_CLAIM_HOST` / `XF_CLAIM_DEVICE`). Under an ask the block blanks the bundle's three schedule maps
(`SCHED_NONE`), so every tile workgroup of the queued GEMMs returns, and zeroes the bundle's rows' weights, so the
combine adds nothing of it.
