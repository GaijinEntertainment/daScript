# dasLLAMA Architecture - the hyper-connection chain's prompt window

Companion to `ARCHITECTURE_GPU_VULKAN_HC.md`; a section is cited by its anchor. This document carries the
prompt window's run through the hyper-connection chain - its mixers over the window's rows, the host's routed
sums between its segments, the n-gram side input's panel form - and the streamed prompt window the host and
the device meet in, the window's experts streamed a layer at a time, and the CUDA home's walk of a long prompt's
windows layer by layer.

### The hyper-connection window chain {#hc-window-chain}

**A prompt runs through the window chain in the same seams, over the window's rows at once, with the
host's routed sums between the segments.** The mixer kernels take a `rows` count (the decode form is
rows 1), so one kernel serves both chains: `HcInit` opens the wide rows (`pf_hcres`, [np x hc x dim])
from the embedded rows; a site's mixer (`pf_hc_mix`) norms every stream row (`HcNorm`, `row0` picks the
window's last row alone for the head mixer), runs the inject logits as the router GEMM (`RouterGemm`, the
router GEMV's column reach is eight) into `pf_hcinj` [np x hc], requantizes the normed panel into its own
Q8_0 image (`pf_hcxq`, wider than the shared xq plane), runs the down and up q8 GEMMs through
`pf_gemm_enc` under the site's own meta slots (`pf_hc_meta0`, two a site, then the head's, then the side
input's key and value) and lands the block rows in `pf_xb`; the attention block (`pf_attn_block`) and the
deltanet block (`rd_pf_recurrent`, the `dn_scan_p3_sig_cls` stamp under `dn_zsig`) read them from there
as the plain chain does and land in `pf_xb2`; `HcCombine` over the rows scatters them, each row under its
own inject logits (`lstride`, `row0`: the last layer's slice scatters the rows the classifier reads). The
FFN site's mixer feeds the shared expert (`pf_ffn_block`) and the router (`RouterGemmHalf` over the router plane's f16 rows into `pf_mlog`);
the segment then ends by landing the FFN-mixed rows and the logits (`pf_hx_host`, `pf_hlog_host`), the
host runs `moe_routed_sum_rows` over every row (the grouped CPU expert chain, the same row set on both
arms of a parity tape - the last layer's slice too), and the next segment (`pf_seg`, host layers plus
one a window) copies the sums into `pf_hacc_dev` and scatters them with the shared rows at their gates.
The head mixer's single row feeds the classifier through row 0 of `pf_xb`.

**In the whole form a routed layer's experts run inside the window's command, and the segment does not end
there** (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`). The layer runs the plain MoE's window block
(`pf_moe_block`) and a fold sums every row's k bucket rows under their weights into the routed sum's rows
(`pf_s_hc_fold`; off half-float down rows where the block lands them so, `pf_s_hc_fold16`); a layer the
plan keeps on the host cuts the window as above. Where the half-float feed serves (`pf_hc_f16`) a site's
mixer read is the fused kernels' (`pf_hc_mix_fused`): one norm pass writes the streams as half floats with
the scatter shares, the down and up GEMMs ride the half-float feed at the site's formats, the up GEMM's store is the mixer's sum
where its class serves and every trunk site's up plane is q8 (`pf_hc_upmix`, `pf_hc_trunk_ups_q8`: the tile is the q8
tile's, and the layers' feeds count on it landing every site's half floats or none), and where the register norm serves too (`pf_hc_scatnorm`) each of a
layer's scatters waits for the next mixer read, which folds it into its norm. The head mixer keeps the plain form.

**On the KHR arm the streams mixer's down GEMM splits k in `PF_HC_DOWN_SPLIT` chunks.** Its rows are few
(the low rank) and `hc x dim` deep, so its workgroups - under a hundred a window - leave the device short
of work, and the serial walk of the depth is the time. In chunks, more workgroups walk a shorter depth
each and a reduce sums their planes (`pf_hc_mix_fused`). `pf_setup` sizes the split scratch for it even on
a device that reports no SM count. A GEMM whose workgroups already fill the device only pays for the
planes, so only this down GEMM splits by its own count.

**The chain's window ends its command after every `pf_chunk_cap` layers where the device asks for submits
under the overlap ring's widest - an integrated device, a layer each - and opens a new one**
(`pf_hc_layer_cut`). One command over every layer of a wide window runs past the device's job timeout
(`ARCHITECTURE_GPU_VULKAN.md#vk-prefill-window-chain` states the cap). The closed chunk goes out on the
overlap ring where the window overlaps (`pf_window_overlaps`), else under a wait. A host layer's cut ends
the command by itself.

**A plain MoE with host layers cuts its window the same way, inside `pf_run`.** At a host layer the window
runs the router alone (`pf_moe_router`), lands the window's FFN-normed rows and logits (`pf_hx_host`,
`pf_hlog_host`), ends and waits the command, asks the host's rows through the `experts` callback the prefill seat
takes per call (`rdec_prefill` / `rdec_prefill_ids`, the resident override passing `rdec_host_experts_rows` - the
hyper-connection window chain takes its host callback the same way), then re-opens
the same command on a copy of the sums into `pf_hacc_dev` and the plain combine over them (one slot a row
at the identity map, `pf_ident_dev` / `pf_ones_dev`). The overlap ring is off for such a model - a cut is
a fence mid-window - and the device layers keep the MoE block.

**The n-gram side input takes the panel form.** The window's side rows (`pf_hcemb`, [np x ind], the
host's `ngram_gather` per position, or the device's where the table sits there) requantize once - or convert to half floats where the half-float feed serves - the key and value GEMMs run over the rows, `PleGate`
(a workgroup a stream row, `rows > 0`) gates every row and writes its normed gated row into the panel
(`pf_hpanel`) instead of the ring, `PleConv` reads a tap inside the window off the panel and a tap before
it off the ring (`pos0` names the window's first position), and the window's last `min(rows, nrows)` panel
rows copy into the ring's slots (`pos % nrows`, the region the tok meta's `dnslot` names) for the rows after
the window - the decode steps then advance the ring on the device (`Session.ple_ring_device`). A prompt
served this way passes nothing to the CPU (the served-prefill counter `gpu_resident_prefills_` rises by one), and
the deltanet state and the ring stay on the device as any other hybrid's do.

**The side rows gather on the device where the table's home puts the table there (`vk_rdec_ngram_table`).** The table goes
up as shards of whole heads (`VkNgramShard`), each under the 2 GiB a device may cap one allocation at, so a head's row is a
byte offset inside its shard and a row need not start on a word. A dispatch a shard (`NgramGatherVkT`, the home's stamp of the
discrete homes' `NgramGatherT`, a workgroup a row and head) hashes the row's ctx words - the tier keeps them a call
(`rdec_ngram_ctx`) - through the 64-bit builtins
(`umulhi`, `umod64`, on a device created with `shaderInt64`) and decodes the table row by the stamp's form: an FP8 byte,
a half float, or IQ4_NL's 18-byte blocks at any head of whole blocks; a shard whose heads times the call's rows pass the
device's workgroup count (`rd_ngram_wg_count`) gathers in several dispatches of whole heads. The window uploads its ctx words and gathers into
`pf_hcemb` ahead of the first layer; the recorded token, N-row and verify commands copy the step's ctx plane and gather
into `ple_emb_dev` over the rows the host staged, the plane's last word saying whether the call's rows are ctx words - a
call whose ctx did not come keeps the host's rows. The table's home is every GPU home's word (`ngram_table`,
`DASLLAMA_GPU_NGRAM`): `host` keeps the host's gather, `card` and `pinned` put the table on the device, and `auto`
puts it there where the device's budget keeps `NGRAM_CARD_SPARE` free past it. A table the gather does not stamp, a
device with no 64-bit integers, an n-gram outside 2 to `NGRAM_CTX_WORDS` words, a head of 2^32 rows or more or one
reaching past the table or row 2^32 - 1, a head past a shard, a prompt window of more rows than one dispatch takes
workgroups, `auto` with no room, or a shard the device does not allocate keeps the host's gather, said on one line.

### The window's experts streamed a layer at a time {#hc-stream-window}

**Under `DASLLAMA_GPU_PF_STREAM` a routed layer's host step runs the window's picks on the device over
the layer's expert stack, streamed into a device slot.** With the layer's split off (`DASLLAMA_GPU_MOE_SPLIT=0`) the
whole stack streams and the host sums nothing; under the split, the default, the host sums the tail the device does
not reach in the host's time (`ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split`). The host's
sum reads every expert of every layer once per window, so its cost is the window's rows times the
stacks' bytes and a prompt's rate stays flat in its length; the stream carries each layer's stack over
the link once per window instead, so a wider window (`DASLLAMA_GPU_PF_ROWS`) amortizes the same bytes
over more rows: the sweep count is the prompt's rate (Qwen3.8-Flash-Next on the reference card, every
expert resident: pp3000 368 at a 2048 window against 793 at 4096, one sweep instead of two; pp9000 663
against 753, three sweeps instead of five), and the knob unset the driver takes the wide window where
the plan fits with it and the narrow one otherwise (`resident_window_pick`, `PF_ROWS_WIDE` / `PF_ROWS_DEFAULT`),
since the scratch the window sizes is the plan's third term. On a hyper-connection model whose routed layers run inside the window's command (`rdec_hc_whole`), the narrow window wins too where the wide one's scratch sends routed layers' experts to the host and the narrow one keeps every one on the device, no host-layers ask standing: a host stage a routed layer costs more than the window's width buys. At load (`resident_stream_arm`) every host layer's gate, up and down planes gather
into pinned mirrors in device layout - the stream stacks of the expert cache both discrete homes keep
(`gather_upload_group` with `stream` on, `vk_moe_stream_stack` / `cud_moe_upload_stack`), registered from the last routed layer down so the tier's prefetch
of the group below a bound one is the next layer's copy; a mirror the pinned budget refuses stops the
walk, and that layer and the ones below keep the host's sums. At the cut (`rdec_stream_rows`) the rows'
picks bucket by expert as the pool's do, every touched expert is a region at the model's own plane
offset in LPT order, and the tier's combined chain (`matmul_moe_gpu_ffn_combined_xf`) resolves the
stream group from the offsets, binds a slot of the chain's ring (`ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-slot-ring`) - the previous layer's prefetch filled it on the transfer
queue, else the copy runs now - runs the gather, gate, up, act, down and combine in chunks of the
chain's bucket-row cap, lands the combined rows, and prefetches the next layer's stack into the other
slot; the rows copy into the host's routed sum whole. A window under the pool's row floor, or a format
the chain's f16 feed does not admit, falls back to the host's sums with a line said once. The pool's
hits serve first, off their pool slots (`ARCHITECTURE_GPU_VULKAN_POOL.md#pool-window-prefix`); the two slots take the room a pool would (`DASLLAMA_GPU_HEAT=0` frees it on a
card that holds no more).

### On the CUDA home a long prompt walks its windows layer by layer {#cuda-layers-first}

A call `crd_layers_first` admits under `DASLLAMA_GPU_PF_LAYERS` cuts its windows evenly and walks them a slice of layers
at a time (`crd_prefill_layers_first`). Each slice ends behind a streamed layer, and the last one ends the stack. Within
a slice every window runs in turn: its rows fed (on the first slice) or brought back from its parked device block, its
rope rows sent up, the slice's head feeds normed off the residual the way the tail cut norms them, the slice itself,
then its residual parked (behind the last layer, the classifier). So a streamed layer's expert stack crosses the bus
once a call instead of once a window. A call whose parked blocks do not fit the card walks window by window. On the
hyper-connection chain each window keeps its wide rows in a plane of its own, and a step repoints `pf_hcres` at it
(`crd_prefill_hc_layers_first`).
