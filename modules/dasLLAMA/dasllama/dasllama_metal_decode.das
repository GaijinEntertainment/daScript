options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_decode shared public

require dasllama/dasllama_lint public
require math
require strings
require dasllama/dasllama_env  // the g_env_* knob globals ([EnvConfig] declarations; ENVIRONMENT.md is generated from them)
require metal/das_metal_boost
require dasllama/dasllama_common
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math   // kv_ring_row: a region position's row
require dasllama/dasllama_ple   // ple_plane: the per-layer-embedding planes
require dasllama/dasllama_metal_common public
require dasllama/dasllama_metal_kernels public
require dasllama/dasllama_metal_lens   // release_handles
require dasllama/dasllama_metal_prefill   // pf_enc_kq_mm8 / pf_enc_q8_mm8: the eight-row tensor stamps the rows sites take
require daslib/typemacro_boost   // [template_struct_instance] — the layer encoder's row-shape stamps

// The dasMetal GPU-resident DECODE path (the emission arc's P2 driver + P3 chase shape) — the
// mirror image of dasllama_metal_prefill: one command buffer per token step runs the whole llama
// layer stack on the GPU. Decode is GEMV-bandwidth-bound (one token streams every weight once)
// AND launch-gap-bound (~4.3us per serial dispatch), so the layer runs 9 fused dispatches:
//   fused QKV / W1|W3 GEMVs   the P1-lab-proven single-simdgroup-per-row Q8 GEMV
//                             (MetalQ8Gemv_metal_q8_gemv_msl, f32 activations) over CONCATENATED weight
//                             regions (upload_region_cat) into one output buffer each —
//                             downstream dispatches bind at byte offsets
//   metal_sq_attn16/32        single-query attention over the KV region, one threadgroup per
//                             (stream, head), simdgroup-cooperative coalesced K scoring; depth
//                             > 128 rows takes the fused single-pass metal_sq_attn_d where it
//                             serves the model, else metal_sq_attn_part16/32 + metal_sq_attn_comb
//                             (chunked split-K: occupancy scales with depth)
//   metal_rope_store16/32     fused rope + KV-row store: q ropes in place, k ropes straight
//                             into the region with cvt_f32_to_f16's exact ±65504 clamp (CPU
//                             fallback steps read byte-identical KV), v copies alongside
//   metal_add_rms             fused residual add + rmsnorm (the trailing one feeds the NEXT
//                             layer's attention norm; layer 0 gets a prologue rms)
// rmsnorm / add / swiglu / the classifier GEMV reuse the prefill module's MSL sources verbatim
// (own PSOs, zero copy drift).
//
// A session's K/V is its region of the device arena, keyed by Session.uid (`kv_region_prepare`,
// `ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena`): the host holds no copy.


[finalize, arch(at="../ARCHITECTURE_GPU_METAL_LIFECYCLE.md#metal-family-lifecycle")]
def private metal_context_shutdown {
    return if (g_dev == null)
    metal_decode_shutdown()
    metal_prefill_shutdown()
}

//! Release every GPU object the driver family holds — regions, weight regions, pools, PSOs,
//! queue, device (the tests' leak-gate rail, same contract as metal_prefill_shutdown). Lazily
//! re-initializes on the next served step; a live session's K/V goes with the arena, so it starts again from position 0.
def public metal_decode_shutdown {
    model_verdicts_forget()
    discard_pre()
    discard_batch_pre()
    finish_pending_step()   // land any in-flight pipelined step before tearing down
    mtp_verify_unpark()
    set_metal_route_probe_(false)   //! a cell that left the probe on gives its buffers back while the pools stand
    g_land_err = false
    metal_sel_release()
    metal_kernels_release()
    metal_common_release()
}


// ... plus the decode-specific gates (uniform f16/f32 KV, attention depth, a real session uid)
[unused_argument(pos)]   // depth retired (M2.4) — pos stays in the gate signature for future clauses
def private decode_decline(t : Model; s : Session; pos : int64) : MetalDecodeDecline {
    // the region stores raw row bytes, so the session codec must equal the region dtype; depth is capacity-bounded by the region arena, not gated here
    if (s.kv_dtype_k != s.kv_dtype_v || !metal_kv_served(s.kv_dtype_k)) {
        return MetalDecodeDecline.kv_dtype
    }
    if (s.uid == 0ul) {
        return MetalDecodeDecline.no_uid
    }
    let shape = decode_shape_decline(t, DECODE_NEEDS_OK, true, true, true, allow_hc = true)
    if (shape != MetalDecodeDecline.none) {
        return shape
    }
    // AFTER the capability gates (the support matrix asserts those) — only a fully-servable planar load declines `planar`
    if (!t.metal_blob) {
        return MetalDecodeDecline.planar
    }
    // forward() built this position's rope row(s) before the hook (dual-rope both classes; partial rope rot/2 wide)
    let rot = t.config.rope_dim > 0l ? t.config.rope_dim : t.config.head_size
    let swa_hs = t.config.head_size_swa > 0l ? t.config.head_size_swa : t.config.head_size
    if (long_length(s.rope_cos) < rot / 2l ||
            (has_dual_rope(t.config) && long_length(s.rope_cos_swa) < swa_hs / 2l)) {
        return MetalDecodeDecline.rope_rows
    }
    return MetalDecodeDecline.none
}


//! the Metal drivers gather the token rows on the device for a blob model whose table the gather serves: the decode step off its
//! poked id, the prefill window off the segments' ids; any call they then decline backfills on the host
[unused_argument(s, npos, pos)]
def private metal_embed_dev_gate(t : Model; s : Session; npos, pos : int64) : bool => emb_dev_gather_ok(t)

//! the speculative chain feeds itself on this model: the device gathers the argmax winner's row (`emb_dev_gather_ok`: the q8
//! linear copy, the fp32 table, or the table's K-quant plane by its tag)
def private spec_cls_capable(t : Model) : bool => emb_dev_gather_ok(t)

// ===== the per-step resource bundle + encode-ahead pipelining =====

// The batch step's weight-site tier, decided once per step: the tensor GEMM (use_mm), the tile
// GEMM (use_gemm), the split-K scratch, and the row count with its 32-padded form.
struct private BatchTier {
    use_mm : bool
    use_gemm : bool
    mp : int64
    nrows : int64
    bpsk : MetalBuffer?
    tiled : bool   //! a same-slab verify: its sites past eight rows take the rows8 form over row tiles
}


// Everything one step's command buffer owns. The encode-ahead rail (g_pre) keeps ONE pre-encoded
// for the predicted next position; forward() pokes the token-dependent bytes (embed row + rope
// row) and COMMITS — encode cost overlaps the PREVIOUS step's GPU run instead of the per-token wall.
struct private StepRes {
    valid : bool
    pos : int64
    chain_pos : int64   // the position the layer chain's row 0 encodes at - the single row's own, the verify's step position (its StepRes sits one ahead), the batch's first row
    uid : uint64
    kdt : KVDtype         // the session/region KV codec (kdt == vdt gated)
    s16 : bool
    gpu_logits : bool
    chunked : bool
    spec : bool           // opened with GPU argmax + embed gather — no CPU poke, runs immediately
    committed : bool      // spec pres commit at encode; poked pres commit at poke time (a cb
                          // parked committed across an idle gap trips the GPU watchdog)
    trace_mode : int64    // serving path for the step trace (0 slow / 1 poked / 2 spec)
    t_commit : int64      // trace-clock stamp at this step's cb commit (armed traces only)
    cb : MetalCommandBuffer?
    btok : MetalBuffer?   // the argmax winners: a spec step's one (read back to verify the prediction), a chained draft step's one a row
    btok_in : MetalBuffer?   //! the single row's token id, poked; the step gathers its row on the device (null = the host's row is poked)
    pick_ask : bool          //! the caller's sampler is a bare argmax: the step takes its own pick (`bpick`) and lands it in the logits' place
    bpick : MetalBuffer?
    bvarg : MetalBuffer?     //! the verify's rows' picks, one uint a row (`enc_argmax_rows`)
    bcap : MetalBuffer?      //! the block drafter's capture image: the trunk's layer outputs it reads, [slot][rows][dim]
    bytes_cap : uint64
    sel_rows : int64         //! the rows whose selection the step's classifier tail landed (0 = none asked)
    sel_slot : int64         //! the landing row a single-row tail wrote: the slots alternate, so the host reads a step's row while the chained step's tail lands the next
    spec_draw : bool         //! the chain opened on the device's draw over the previous step's landing (a sampled session), not on its argmax
    brng : MetalBuffer?      //! the session's LCG state the draw steps, poked at the pre-encode
    draw_args : MetalSelDrawArgs
    koff : uint64         // region arena offsets captured at encode time; arena_epoch pins the
    voff : uint64         // BUFFER those offsets index (a grow-rebuild frees it — stale pre-steps discard)
    arena_epoch : int64
    cap : int64
    bx : MetalBuffer?
    bxb : MetalBuffer?
    bxb2 : MetalBuffer?
    bqkv : MetalBuffer?
    bh12 : MetalBuffer?
    bcos : MetalBuffer?
    bsin : MetalBuffer?
    bcos_swa : MetalBuffer?   // the sliding class's rope row (dual-rope configs — gemma3/4)
    bsin_swa : MetalBuffer?
    bpart : MetalBuffer?
    bxf : MetalBuffer?
    bx_res : MetalBuffer?   //! the trunk's residual rows kept past the draft head's prelude, where the head reads the pre-norm hidden (`mtp_carry_pre`): the carry the commit lands
    u_res_tot : MetalBuffer?   //! nrows x dim, beside `bx_res`
    blog : MetalBuffer?   // pooled staging — only when blog_zero_copy is unavailable
    blog_zero_copy : MetalBuffer?    // zero-copy logits: the session's wrapped storage (registry-owned, never released here)
    draft : bool          // MTP draft-head step (metal_mtp_draft_forward) — bcat/u_dim2 live
    bcat : MetalBuffer?   // draft eh_proj input: [enorm(embed) ; hnorm(mtp_h)] (2*dim)
    u_dim2 : MetalBuffer?
    nrows : int64         // activation-row count (1 normal, 2 = MTP verify); byte sizes pre-scaled
    verify : bool         // B=2 same-slab MTP verify step — the total-element uniforms live
    brt : MetalBuffer?    // the verify's and the batch's KV route table (one row per row per layer)
    bh12b : MetalBuffer?  // the batch's up panel - it keeps gate and up in two panels, bh12 the gate
    bmg4x : MetalBuffer?  // the batch's gemma4-MoE expert input, off the dense branch's panels
    bmgh : MetalBuffer?   // ... and its routed gate panel
    bmghb : MetalBuffer?  // ... and up panel
    bt : BatchTier        // the batch's weight-site tier
    mv_kdim : bool        // the batch's per-site mv form (the site's k aligned)
    mv_wo : bool
    mv_w2 : bool
    wo_sk : int64         // the batch's split-K at wo / w2 (0 = none)
    w2_sk : int64
    cls64 : bool
    fuse13 : bool         // the batch's fused gate+up form serves this step
    attn_d : bool         // the batch's decode-attention form (nsgs partials per row)
    d_nsgs : int64
    d_tile : int64        //! the deepest row's count where the tile form serves the step's full-context layers, else 0
    d_pack : int64        //! ... and where its packed stamp does, the step's rows one stream's
    d_all : int64         //! ... and where the all-queries form does (`attn_all_keys`)
    blive : MetalBuffer?  //! a verify's live rows on the device ([1] uint, a block drafter's kept depth); null = every row
    bqh : MetalBuffer?    //! the all-queries form's Q table, `bytes_qh` of it
    bytes_qh : uint64
    qsa : bool            //! the step writes its rows' indexer keys
    qsa_picked : bool     //! ... and its rows attend over their picks: the deepest row is past the dense rows
    qsa_multi : bool      //! ... the rows of several streams, each stream's rows and planes a `g_qsa_rows` entry
    bqy : MetalBuffer?    //! the indexer's projected rows: a row's key, then its query heads, normed and rotated in place
    bqsc : MetalBuffer?   //! a row's block scores
    bqlst : MetalBuffer?  //! a row's pick list
    bqrt : MetalBuffer?   //! several streams' rows: a row's indexer route (`qsa_routes`), null on one stream's step
    bytes_qrt : uint64
    bytes_qy : uint64
    bytes_qsc : uint64
    bytes_qlst : uint64
    q_cap : int64         //! the positions a slot of the stream's key plane holds
    q_raw : uint64        //! the raw keys' plane in the arena
    q_pool : uint64       //! ... and the pooled keys'
    q_sw : int64          //! a row's stride in the scores
    q_lw : int64          //! ... and in the pick lists
    q_np : int64          //! the pieces the gather attention splits a row's keys into
    nchmax : int64        // the batch's chunk count over the deepest row
    u_total_dim : MetalBuffer?
    u_total_h : MetalBuffer?
    u_total_h2 : MetalBuffer?  // the second FFN width's row-total (the batch on a MatFormer E-series; null = uniform model)
    u_total_qd : MetalBuffer?
    u_dim : MetalBuffer?
    u_qd : MetalBuffer?
    u_kvd : MetalBuffer?
    u_qkvd : MetalBuffer?
    u_hidden : MetalBuffer?
    u_hidden2 : MetalBuffer?   // the second FFN width's uniform (MatFormer E-series; null = uniform model)
    hid0 : int64               // layer 0's FFN width — the per-layer uniform pick keys on it
    u_hs : MetalBuffer?
    u_cnt : MetalBuffer?
    u_scale : MetalBuffer?
    u_eps : MetalBuffer?
    u_vocab : MetalBuffer?
    cls_rows : int64      //! the classifier rows the step scores: the vocabulary, or a draft step's cut (`metal_draft_rows`)
    u_cls : MetalBuffer?  //! ... as a uniform: `u_vocab` itself where the step scores every row
    u_nch : MetalBuffer?
    u_neox : MetalBuffer?  // rope pairing mode (0 = NORM adjacent, 1 = NEOX j/j+half)
    u_hasb : MetalBuffer?  // QKV bias present (the rope-store/qkv_rs epilogue reads the bias plane)
    u_softcap : MetalBuffer?  // attention-logit soft cap (0 = off) — every attention dispatch binds it
    u_zero32 : MetalBuffer?   // 0u — the window/chlo bind for global (non-sliding) layers
    u_winsl : MetalBuffer?    // sliding span (sliding models only; sliding layers bind it as `window`)
    u_chlo : MetalBuffer?     // first live chunk = wstart/64 (sliding models only; the comb skip)
    cls_epi : bool            //! the classifier epilogue runs: a final softcap or suppressed ids (gpu_logits only)
    // the SLIDING-class uniform twins (hetero models — gemma4's 16q/8kv/256 vs 16q/1kv/512;
    // uniform models leave these null and every layer binds the base set)
    hetero : bool
    u_hs_sw : MetalBuffer?
    u_kvd_sw : MetalBuffer?
    u_qd_sw : MetalBuffer?
    u_qkvd_sw : MetalBuffer?
    u_scale_sw : MetalBuffer?
    // scalar twins of the attention uniforms, for the kargs binds. Set beside the buffers with
    // the SAME expressions, so `het ? k_x_sw : k_x` regions `het ? u_x_sw : u_x` value for value.
    k_hs : uint
    k_hs_sw : uint
    k_kstride : uint
    k_kstride_sw : uint
    k_kvm : uint
    k_kvm_sw : uint
    k_scale : float
    k_scale_sw : float
    k_chlo : uint     // first live chunk (sliding) — the comb's skip start
    // ... and of the rope-store uniforms, same discipline
    k_qd : uint
    k_qd_sw : uint
    k_kvd : uint
    k_kvd_sw : uint
    k_npq : uint
    k_npq_sw : uint
    k_npall : uint
    k_npall_sw : uint
    k_nblk : uint
    k_nblk_sw : uint
    k_nh : uint
    k_neox : uint
    k_hasb : uint
    k_hasn : uint
    k_eps : float
    k_rot : uint      // partial rotary width; 0 = full, i.e. the layer's own head_size
    k_qkvd : uint
    k_qkvd_sw : uint
    k_voffe : uint    // v segment element offset (qd + kvd)
    k_voffe_sw : uint
    u_embscale : MetalBuffer?  // sqrt(dim) embed scale on the spec chain's GPU gather (gemma)
    bsupp : MetalBuffer?       // suppressed token ids (u32) - the gemma4 logits pin
    // MoE routing (Wave C) — moe steps only; bh12 sizes to max(2*hidden, 2*k*nfe)
    moe : bool
    bmoe_lg : MetalBuffer?     // [ne] router logits
    bmoe_sel : MetalBuffer?    // [k idx u32][k w f32] — the select kernel's output pair
    bmoe_dn : MetalBuffer?     // [k x dim] per-slot down outputs (combine's input)
    u_moe_ne : MetalBuffer?
    u_moe_ner : MetalBuffer?   //!< the router plane's rows a layer: the experts and the shared expert's gate row
    u_moe_k : MetalBuffer?
    u_moe_nfe : MetalBuffer?
    u_moe_knfe : MetalBuffer?  // k * n_ff_exp — the swiglu span over the slot rows
    u_moe_ss : MetalBuffer?    // sel stride per stream (2k) — the verify's two-stream forms
    u_moe_kdim : MetalBuffer?  // k * dim — per-stream bmoe_dn stride
    u_moe_tot : MetalBuffer?   // nrows * knfe — the two-stream swiglu span
    u_moe_eblk : MetalBuffer?  // q8 blocks per expert plane (ege / 32)
    u_moe_esb : MetalBuffer?   // kq superblocks per expert plane (ege / 256)
    u_moe_xs_dn : MetalBuffer? // the down site's per-slot x stride (nfe)
    bh12s : MetalBuffer?       // the dense-shared/shexp branch's OWN gate|up panel — off bh12 so
                               // the schedule can run the shared chain under the routed chain
    bytes_h12s : uint64
    bxh : MetalBuffer?         //! the f16 twin of bxb's rows, eight rows deep - the k4 half-x forms' x; null = the step writes none
    bfgh : MetalBuffer?        //! the f16 twin of the gate panel after its activation - the w2 site's x
    bytes_xh : uint64
    bytes_fgh : uint64
    xh_ok : bool               //! bxh holds the twin of what bxb holds now: set by the norm that wrote both, cleared where another pass overwrites bxb
    fgh_ok : bool              //! the same for bfgh and the gate panel
    bxt : MetalBuffer?         //! the rows8 x table of bxh (bxh's indexing, k-slot order in each 32-block); null = the step writes none
    bxs : MetalBuffer?         //! ... and its token sums [width/32][8]; both hold the step's live rows alone - the pad rows' columns are discarded
    bfgt : MetalBuffer?        //! the same pair for bfgh
    bfgs : MetalBuffer?
    bytes_xs : uint64
    bytes_fgs : uint64
    xt_ok : bool               //! the norm that set xh_ok wrote bxt / bxs beside the twin
    fgt_ok : bool              //! the activation that set fgh_ok wrote bfgt / bfgs
    xt_att : bool              //! bxt / bxs hold the table of bxb as the attention combine wrote it (no twin): the out projection's x
    xt_x : bool                //! bxt / bxs hold the table of the stream rows bx as the no-norm residual left them: the per-layer gate's x
    fgt_ple : bool             //! bfgt / bfgs hold the table of bh12 as the side act wrote it (no twin): the per-layer projection's x
    bmoe_rt : MetalBuffer?     // gemma4: router-input row, reused as the routed-branch acc
    u_moe_invd : MetalBuffer?  // gemma4: 1/sqrt(dim) router scale
    u_moe_gmode : MetalBuffer? // select gating mode (1 = gpt-oss softmax_weight)
    // scalar twins of the MoE GEMV uniforms (see the k_hs family above — same discipline)
    k_dim : uint
    k_moe_nfe : uint
    k_moe_eblk : uint
    k_moe_esb : uint
    k_moe_ss : uint
    k_moe_knfe : uint
    k_moe_kdim : uint
    k_moe_xs_dn : uint
    k_moe_gmode : uint
    u_moe_nsh : MetalBuffer?   // shexp width (qwen35moe; null = no shared expert)
    u_moe_shtot : MetalBuffer?   //! nrows * shexp width - the shared expert's activation span over the rows
    u_hass : MetalBuffer?      // attention sinks present (binds hass on the attn dispatches)
    // gemma-4 E-series per-layer embeddings — ple steps only: the side rows position-major [rows x layers*ple], built on the
    // device (`ple_dev`) or poked from the CPU pre-step's s.ple_inp
    ple : bool
    bple : MetalBuffer?        // the rows' per-layer side input
    u_ple : MetalBuffer?       // n_embd_per_layer
    bytes_ple : uint64
    ple_dev : bool             //! the step builds the side rows itself (`enc_ple_pre_dev`) off its token ids
    bple_proj : MetalBuffer?   //! [rows x layers*ple] the embedded rows' projection
    u_ple_all : MetalBuffer?   //! layers x ple: the side row's width and its rows' stride
    u_ple_sq : MetalBuffer?    //! sqrt(ple): the q8 table stamp's scale
    // qwen4exp hyper-connections (hc steps only, the single row): the wide residual made on device
    // from the poked embed row, and the mixer's scratch; the two sites' scatter logits keep apart
    hc : bool
    bhc : MetalBuffer?         // [nrows x hc x dim] the wide residual
    bhc_xn : MetalBuffer?      // [nrows x hc x dim] the normed streams
    bhc_lo : MetalBuffer?      // [nrows x low_rank]
    bhc_gate : MetalBuffer?    // [nrows x hc x dim] the up projection
    bhc_inj_a : MetalBuffer?   // [nrows x hc] the attention site's scatter logits
    bhc_inj_f : MetalBuffer?   // [nrows x hc] the ffn site's
    bhc_save : MetalBuffer?    // MTP steps: [nrows x hc x dim] the trunk's wide rows kept past the draft head's prelude (the carry the commit lands)
    bhc_carry : MetalBuffer?   // MTP steps: [nrows x hc x dim] the rows' carry inputs (the poked wide carries, the verify's committed history)
    bhc_cat : MetalBuffer?     // MTP steps: [nrows x hc x 2 dim] the per-stream eh_proj rows
    u_hcd : MetalBuffer?       // hc x dim
    u_hc : MetalBuffer?        // hc
    u_lr : MetalBuffer?        // low_rank
    u_lr_tot : MetalBuffer?    // nrows x low_rank
    u_hcd_tot : MetalBuffer?   // nrows x hc x dim
    bytes_hcd : uint64         // one wide row
    bytes_lr : uint64
    bytes_hc : uint64
    // the n-gram PLE side input (config.ple_layer >= 0): the heads gather on the device or poke in from the CPU's gather; the ring rides the DnSlot
    png : bool
    bple_emb : MetalBuffer?    // the gathered heads: the gather kernel's output, or poked and GPU-read-only
    ple_gather_dev : bool      //! the heads are gathered on the device off `bple_ids`, into `bple_emb`
    bple_ids : MetalBuffer?    //! the device gather's input: the meta words, then a context of ngram_size ids a row
    bytes_ple_ids : uint64
    ple_ids_off : uint64       //! the meta words' bytes: where the contexts begin
    ple_nhost : int64          //! above 0 the rows are one stream whose first ple_nhost ids the gather's ids hold; the ids past them are `bple_tok`'s
    bple_tok : MetalBuffer?    //! ... the step's own token list, a pick on the device among its ids
    bple_key : MetalBuffer?    // [hc x dim] the key projection
    bple_val : MetalBuffer?    // [dim] the value projection
    bple_gated : MetalBuffer?  // [hc x dim] value x gate per stream
    bple_cin : MetalBuffer?    // [nrows x hc x dim] the verify rows' conv-input panel: read by every row's conv before the accepted rows land in the ring
    batch_rows : bool          // the batch driver's step: every row is its own session, so its side input writes its own ring in place
    ple_ring_base : uint64     // the ring's byte offset inside bdn_state (the live region)
    u_ple_in : MetalBuffer?
    bytes_ple_in : uint64
    // deltanet (Wave D) — recurrent-layer scratch + the gated-attention twins; dn steps only
    dn : bool
    bdn_state : MetalBuffer?   //! the DnSlot pool (slot-owned, never released here)
    bdn_qkv : MetalBuffer?     // [cd] fused qkv projection row
    bdn_cv : MetalBuffer?      // [cd] conv output (l2-normed in place)
    bdn_z : MetalBuffer?       // [di] z gate row
    bdn_b : MetalBuffer?       //! [nvh] raw beta projections; [2 nvh] beta then alpha a row under `dn_ba_rows`
    bdn_g : MetalBuffer?       // [nvh] raw alpha projections
    dn_ba_rows : bool          //! the F32 beta/alpha planes ran as one GEMV into `bdn_b`, or the fat chain's [beta | alpha] slot
    fat : bool                 //! the fused fat chain serves the step (`metal_fat_chain_why`): the norms in the GEMV prologues, the adds in the epilogues, no seam dispatch
    moe_rt_fused : bool        //! the routed block's two fused dispatches serve the step's rows (`moe_rt_fused_ok`) where the fat chain does not
    u_nvh2 : MetalBuffer?      //! 2 nvh - the [beta; alpha] GEMV's row count
    bdn_grp : MetalBuffer?     //! the recurrent stages' group table (`dn_grp_push`)
    bytes_dn_grp : uint64
    dn_ng : int64
    dn_npmax : int64
    bdn_o : MetalBuffer?       // [di] delta-rule output (gated in place)
    dn_split : bool
    dn_fold : bool             //! the verify's recurrent rows run the fold stamp: no shadow store, no tape copy
    fold_tp : MetalBuffer?     //! the previous verify's tape, whose kept rows this verify folds; null where none is owed
    fold_pslot : uint64        //! a layer's slot of it, bytes
    bfold_pend : MetalBuffer?  //! the groups' owed table
    dn_rd : int64              //! the single row's slot region its recurrent stages read
    dn_wr : int64              //! the single row's slot region its recurrent stores land in, live once the step lands
    dn_epoch : int64           //! the pool generation the single row's group table was built over
    btape : MetalBuffer?
    tape_slot : uint64
    n_dn_taped : int64               // recurrent layers taped
    u_tcd : MetalBuffer?
    u_tnvh : MetalBuffer?
    bdn_qg : MetalBuffer?      // [2*qd] packed [q|gate] projection (gated-attention layers)
    bdn_gate : MetalBuffer?    // [qd] deinterleaved sigmoid-gate rows
    u_cd : MetalBuffer?
    u_nvh : MetalBuffer?
    u_di : MetalBuffer?
    u_one32 : MetalBuffer?     // constant 1 (dn npos, the shexp gate's 1-row GEMV) — unconditional
    u_dn_qd2 : MetalBuffer?    // 2*qd — the packed [q|gate] GEMV width
    bytes_dn_cd : uint64
    bytes_dn_di : uint64
    bytes_dn_h : uint64        // nvh floats (β / α rows)
    bytes_moe_lg : uint64
    bytes_moe_sel : uint64
    bytes_moe_dn : uint64
    bytes_supp : uint64
    bytes_tab_sw : uint64      // the swa rope pair's row bytes (hetero: hs_sw/2 floats != bytes_tab)
    bytes_x : uint64
    bytes_q : uint64
    bytes_xb : uint64      // max(dim, qd) — bxb holds dim-wide norm outs AND the qd-wide attention out
    bytes_qkv : uint64
    bytes_h2 : uint64
    bytes_tab : uint64
    bytes_part : uint64
    bytes_log : uint64
}

var private g_pre : StepRes                    // the pre-encoded next step, when valid
// the driver-built rope row for the PREDICTED next position (bit-identical to forward()'s)
var private @pool g_rope_cos_next : array<float>
var private @pool g_rope_sin_next : array<float>
var private @pool g_rope_cos_next_swa : array<float>   // the sliding class's twin (dual-rope configs)
var private @pool g_rope_sin_next_swa : array<float>

// geometry + pooled buffers + uniforms for one step at `pos` — no input bytes yet (poke_step).
// Hetero models (gemma4) carry TWO attention classes (global = config fields, sliding = _swa);
// buffers size to the class maxima and each layer binds its class's uniform set.
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#verify-row-pad")]
//! `deepest` = -1 means the step's rows reach no further than `pos`.
//! the single row builds its side row on the device: the pre-step serves the model, its token row gathered there (`btok_in`,
//! or a chained step's argmax) - `metal_ple_pre_unserved` asks the gather
def private metal_ple_decode_dev(t : Model) : bool => metal_ple_dev_said("decode", t)

//! The E-series pre-step on the device over `nrows` decode rows (`enc_ple_pre`): the embedded rows `bx` projected into `bproj` on
//! the GEMV forms - the bf16 rows, else the f32 router GEMV
def enc_ple_pre_dev(enc : MetalComputeEncoder?; t : Model; btok : MetalBuffer?; toff : uint64; bx, bple, bproj, ball, bsq : MetalBuffer?; nrows : int64) {
    enc_ple_pre(enc, t, btok, toff, bple, bproj, ball, bsq, nrows) $ {
        let c = t.config
        let all = c.n_layers * c.n_embd_per_layer
        var ka = moe_router_args(all, c.dim, nrows)
        if (t.ple_model_bf16) {
            let bw = plane_of(g_dev, t, t.bf16blob, t.ple_model_off)
            ka.woff = uint(bw.boff / 2ul)
            enc_ple_proj_bf16_rows(enc, bw.buf, bx, bproj, ka, all, nrows, nrows > 1l)
        } else {
            var bw = upload_region(unsafe(addr < void? >(t.fblob[t.ple_model_off])), uint64(all * c.dim * 4l))
            enc_f32_rows_gemv(enc, bw, bx, bproj, g_one, ka, all, nrows, false)
        }
    }
}

//! a step's side rows (`bytes_ple` of them): on the device (`dev`) the gather and projection buffers, read and written by the
//! step itself; else the poked rows
def private ple_step_dev(t : Model; var r : StepRes; dev : bool) {
    r.ple_dev = dev
    r.u_ple_all = uniform_u32(uint(t.config.n_layers * t.config.n_embd_per_layer))
    if (dev) {
        r.bple = pool_acquire(g_pool, g_dev, r.bytes_ple)
        r.bple_proj = pool_acquire(g_pool, g_dev, r.bytes_ple)
        r.u_ple_sq = uniform_f32(sqrt(float(t.config.n_embd_per_layer)))
    } else {
        r.bple = pool_acquire_untracked(g_upool, g_dev, r.bytes_ple)
    }
}

def private ple_step_release(var r : StepRes) {
    if (r.ple_dev) {
        pool_release(g_pool, r.bple, r.bytes_ple)
        pool_release(g_pool, r.bple_proj, r.bytes_ple)
        pool_release(g_upool, r.u_ple_sq, 4ul)
    } else {
        pool_release(g_upool, r.bple, r.bytes_ple)
    }
    pool_release(g_upool, r.u_ple_all, 4ul)
}

//! The decode seat of the E-series pre-step (`register_ple_gpu_decode_gate`): the Metal driver takes the step and builds the
//! side rows on the device - the single row off its token id, the batched rows off theirs. A step the driver then declines
//! runs the CPU pre-step late (`metal_decode_served`, the engine's batch fallback)
[unused_argument(s, pos)]
def private metal_ple_decode_gate(t : Model; s : Session; npos, pos : int64) : bool {
    return false if (active_decode_override() != "metal")
    return npos == 1l ? metal_ple_decode_dev(t) : metal_ple_dev_said("batch decode", t)
}

//! A stream's rows in a step of several streams: its first row in the step, its rows, the first row's position, its slice's
//! indexer planes
struct private QsaRows {
    row0 : int64
    nrows : int64
    pos0 : int64
    qraw : uint64
    qpool : uint64
    cap : int64
}

var private @scratch g_qsa_rows : array<QsaRows>   //! the step being built over several streams: a stream's rows an entry

//! The indexer's census of one kind of step - a step's rows whose streams' slices hold the indexer's planes: the steps
//! encoded, those that wrote their rows' keys, those whose deepest row is past the dense rows, and of those the ones whose
//! indexer layers attended over their picks
struct MetalQsaCensus {
    steps : int64
    keyed : int64
    past : int64
    picked : int64
}

//! the census's kinds: a single row, one stream's verify rows, several streams' verify rows, a batched step's rows
enum MetalQsaStep {
    single
    verify
    groups
    batch
}

var private g_qsa_census : MetalQsaCensus[4]

//! the indexer's census of steps of kind `kind` (a `MetalQsaStep` in its order) since the process began
def public metal_qsa_census(kind : int) : MetalQsaCensus => g_qsa_census[kind]

//! a step of kind `kind` counted: `planes` its streams' slices hold the indexer's planes, `past` its deepest row's count
//! is past the dense rows
def private qsa_census_add(kind : MetalQsaStep; planes, past : bool; r : StepRes) {
    return if (!planes)
    var e & = g_qsa_census[int(kind)]
    e.steps++
    e.keyed += r.qsa ? 1l : 0l
    e.past += past ? 1l : 0l
    e.picked += r.qsa_picked ? 1l : 0l
}

//! The rows of the verify groups `g_v_groups` as the indexer's streams of a step (`g_qsa_rows`); false, the list empty,
//! where a group's slice holds no indexer planes
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private qsa_rows_of_groups() : bool {
    g_qsa_rows |> clear()
    g_qsa_rows |> reserve(length(g_v_groups))
    for (g in g_v_groups) {
        let mq = kv_region_qsa_planes(g.uid)
        if (!mq.on) {
            g_qsa_rows |> clear()
            return false
        }
        g_qsa_rows |> push(QsaRows(row0 = g.row0, nrows = g.nr, pos0 = g.pos, qraw = mq.qoff, qpool = mq.qpool, cap = mq.cap))
    }
    return true
}

//! The batched step's rows as the indexer's streams (`g_qsa_rows`): a row a stream, or a same-slab group's rows one stream,
//! each at its row's position past `poff`; false, the list empty, where a stream's slice holds no indexer planes
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private qsa_rows_of_batch(ws : BatchWorkspace; sessions : array<Session?>; nrows, poff : int64) : bool {
    g_qsa_rows |> clear()
    g_qsa_rows |> reserve(nrows)
    for (i in range64(nrows)) {
        continue if (g_b_grp_nr[i] == 0l)
        let mq = kv_region_qsa_planes(sessions[i].uid)
        if (!mq.on) {
            g_qsa_rows |> clear()
            return false
        }
        g_qsa_rows |> push(QsaRows(row0 = i, nrows = g_b_grp_nr[i], pos0 = ws.positions[i] + poff, qraw = mq.qoff, qpool = mq.qpool, cap = mq.cap))
    }
    return true
}

//! The step's indexer buffers where its streams' slices hold the indexer's planes: the projected rows, and - a row past the
//! dense rows - the query heads, the scores and the pick lists. The trunk's layers; several streams' rows are `g_qsa_rows`'
//! entries, filled by the step's builder ahead of this call.
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private acquire_qsa(t : Model; s : Session; var r : StepRes; top, nrows, streams : int64; draft : bool) {
    let c = t.config
    let mq = kv_region_qsa_planes(s.uid)
    let multi = streams > 1l
    r.qsa = multi ? long_length(g_qsa_rows) == streams : mq.on
    r.qsa_multi = multi
    if (r.qsa && !multi) {
        r.q_cap = mq.cap
        r.q_raw = mq.qoff
        r.q_pool = mq.qpool
    }
    qsa_step_bufs(t, r, top, nrows)
    if (!draft) {
        let kind = multi ? MetalQsaStep.groups : nrows > 1l ? MetalQsaStep.verify : MetalQsaStep.single
        qsa_census_add(kind, mq.on, top + nrows > qsa_dense_rows(c), r)
    }
}

//! row `i` of a stream's rows `g` as indexer route row `row` of `rt`: the stream's raw and pooled planes, its slice's rows and
//! the row's position + 1
def private qsa_route_put(var rt : uint64?; row : int64; g : QsaRows; i : int64) {
    route_row_put(rt, row, g.qraw, g.qpool, g.cap, g.pos0 + i + 1l)
}

//! The indexer routes of a step over several streams (`g_qsa_rows`), a `qsa_route_put` a row of its `nrows` in a buffer of
//! `bytes`; the rows past the streams' take the first stream's first row's. One table serves every indexer layer: the
//! layer's slot is the dispatch's.
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private qsa_routes(nrows : int64; bytes : uint64) : MetalBuffer? {
    var brt = pool_acquire_untracked(g_upool, g_dev, bytes)
    var rte = unsafe(reinterpret<uint64?>(metal_buffer_contents(brt)))
    var held = 0l
    for (g in g_qsa_rows) {
        for (i in range64(g.nrows)) {
            qsa_route_put(rte, g.row0 + i, g, i)
        }
        held += g.nrows
    }
    for (i in range64(held, nrows)) {
        qsa_route_put(rte, i, g_qsa_rows[0], 0l)
    }
    return brt
}

//! a routed layer pass the route probe recorded: its layer and the rows it routed
struct public RouteProbeRec {
    layer : int64
    rows : int64
    ner : int64             //! a row's router logits: the experts', the shared expert's gate logit past them
    logits : array<float>   //! every row's router logits, `ner` a row
    picks : array<uint>     //! every row's selection: k expert ids, then k weights' bits, `2k` a row
}

let private ROUTE_PROBE_SLOTS = 2048   //! the layer passes one probe window records at the most
var private g_route_probe : MetalBuffer?
var private g_route_probe_slot = 0ul   //! a slot's bytes: the widest router row and the selection's 128 bytes
var private @scratch g_route_probe_at : array<tuple<layer : int64; rows : int64; ner : int64>>
var private @scratch g_route_probe_u : table<uint64; MetalBuffer?>

//! Test probe: from here on every routed layer pass copies every row's router logits and selection into a slot of its own, in
//! encode order (`metal_route_probe_read_`); off frees the record. A diagnostic of the rows and single-row routing forms
[cold_path]
def public set_metal_route_probe_(on : bool) {
    g_route_probe_at |> clear()
    for (u in values(g_route_probe_u)) {
        pool_release(g_upool, u, 4ul)
    }
    g_route_probe_u |> clear()
    if (g_route_probe != null) {
        metal_release(g_route_probe)
        g_route_probe = null
    }
    if (on) {
        g_route_probe_slot = 65536ul   //! up to nine rows of a 512-expert router's logits and selections
        g_route_probe = metal_new_buffer(g_dev, uint64(ROUTE_PROBE_SLOTS) * g_route_probe_slot)
    }
}

//! Test probe: whether the route probe is on (`set_metal_route_probe_`)
def public get_metal_route_probe_ : bool => g_route_probe != null

def private route_probe_count(n : uint64) : MetalBuffer? {
    if (!key_exists(g_route_probe_u, n)) {
        g_route_probe_u |> insert(n, uniform_u32(uint(n)))
    }
    return g_route_probe_u?[n] ?? null
}

//! the probe's copy of a routed pass's rows, where the probe is on and a slot is left
def private route_probe_copy(enc : MetalComputeEncoder?; l, nr, ner : int64; blg, bsel : MetalBuffer?) {
    return if (g_route_probe == null || length(g_route_probe_at) >= ROUTE_PROBE_SLOTS || uint64(nr * ner) * 4ul + uint64(nr) * 128ul > g_route_probe_slot)
    route_probe_record(enc, l, nr, ner, blg, bsel)
}

[cold_path]
def private route_probe_record(enc : MetalComputeEncoder?; l, nr, ner : int64; blg, bsel : MetalBuffer?) {
    let at = uint64(long_length(g_route_probe_at)) * g_route_probe_slot
    let lg = uint64(nr * ner) * 4ul
    let sl = uint64(nr) * 128ul
    enc_copy_bytes(enc, blg, 0ul, g_route_probe, at, route_probe_count(lg), int64(lg))
    enc_copy_bytes(enc, bsel, 0ul, g_route_probe, at + lg, route_probe_count(sl), int64(sl))
    g_route_probe_at |> push((layer = l, rows = nr, ner = ner))
}

//! Test probe: the passes recorded since the probe went on, in encode order, `k` picks a row; the steps in flight landed first
[cold_path]
def public metal_route_probe_read_(k : int64) : array<RouteProbeRec> {
    var out : array<RouteProbeRec>
    return <- out if (g_route_probe == null)
    kv_region_quiesce()
    out |> reserve(length(g_route_probe_at))
    for (rec, i in g_route_probe_at, count()) {
        let at = uint64(i) * g_route_probe_slot
        var r = RouteProbeRec(layer = rec.layer, rows = rec.rows, ner = rec.ner)
        r.logits |> resize(rec.rows * rec.ner)
        r.picks |> resize(rec.rows * 2l * k)
        unsafe {
            let base = reinterpret<uint8?>(metal_buffer_contents(g_route_probe)) + at
            memcpy(addr<void?>(r.logits[0]), reinterpret<void?>(base), rec.rows * rec.ner * 4l)
            let sel = reinterpret<uint?>(base + uint64(rec.rows * rec.ner) * 4ul)
            for (j in range64(rec.rows * 2l * k)) {
                r.picks[j] = sel[j]
            }
        }
        out |> emplace(r)
    }
    return <- out
}

var private g_qsa_step_heads_said = false   //! the step's every-key fallback on a head the gather has no stamp for, said once

//! the pick-list gather has a stamp for the model's heads; else the step attends to every key, said once
def private qsa_step_heads_ok(c : Config) : bool {
    return true if (qsa_gather_heads_ok(c))
    if (!g_qsa_step_heads_said) {
        qsa_step_heads_say(c)
    }
    return false
}

[cold_path]
def private qsa_step_heads_say(c : Config) {
    to_log(LOG_INFO, "dasLLAMA metal decode: a step past {qsa_dense_rows(c)} positions attends to every key - {qsa_gather_heads_why(c)}\n")
    g_qsa_step_heads_said = true
}

//! the indexer buffers of a step whose rows write their keys (`r.qsa`), its deepest row's count `top + nrows`
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private qsa_step_bufs(t : Model; var r : StepRes; top, nrows : int64) {
    return if (!r.qsa)
    let c = t.config
    let hs = c.indexer_head_size
    let nh = c.indexer_n_head
    r.bytes_qy = uint64(nrows * (hs + nh * hs) * 4l)
    r.bqy = pool_acquire(g_pool, g_dev, r.bytes_qy)
    if (r.qsa_multi) {
        r.bytes_qrt = uint64(nrows) * ROUTE_ROW_BYTES
        r.bqrt = qsa_routes(nrows, r.bytes_qrt)
    }
    r.qsa_picked = r.attn_d && top + nrows > qsa_dense_rows(c) && qsa_step_heads_ok(c)
    return if (!r.qsa_picked)
    r.q_sw = qsa_score_cap(c, top + nrows)
    r.q_lw = qsa_list_words(c)
    let entries = attn_d_entries(r.d_nsgs, max(max(r.d_tile, r.d_pack), r.d_all))
    r.q_np = metal_qsa_gather_pieces(qsa_dense_rows(c), entries)   //! a row's walk: its picks' cells and its tail
    let qh_bytes = uint64(attn_gather_q_halves(nrows, c.n_kv_heads, 256l) * 2l)   //! the gather's Q table at its widest head, the all-queries form's own where it holds it
    if (r.bqh == null || r.bytes_qh < qh_bytes) {
        if (r.bqh != null) {
            pool_release(g_pool, r.bqh, r.bytes_qh)
        }
        r.bytes_qh = qh_bytes
        r.bqh = pool_acquire(g_pool, g_dev, r.bytes_qh)
    }
    r.bytes_qsc = uint64(nrows * r.q_sw * 4l)
    r.bqsc = pool_acquire(g_pool, g_dev, r.bytes_qsc)
    r.bytes_qlst = uint64(nrows * r.q_lw * 4l)
    r.bqlst = pool_acquire(g_pool, g_dev, r.bytes_qlst)
}


def private acquire_step(t : Model; s : Session; pos : int64; koff, voff : uint64; cap : int64; draft : bool = false; nrows : int64 = 1l; deepest : int64 = -1l; streams : int64 = 1l) : StepRes {   // nolint:STYLE037,STYLE038 — flat per-shape buffer/uniform acquire list
    let c = t.config
    let dim = c.dim
    let head_size = c.head_size
    let n_heads = c.n_heads
    let qd = n_heads * head_size
    let kv_dim = c.n_kv_heads * head_size
    let hidden = layer_hidden(t, 0l)
    let hid2 = ffn_second_hidden(t)   // decline guarantees 0 (uniform) or the one other width
    let hid_mx = max(hidden, hid2)
    let qkvd = qd + 2l * kv_dim
    let hs_sw = c.head_size_swa > 0l ? c.head_size_swa : head_size
    let kvh_sw = c.n_kv_heads_swa > 0l ? c.n_kv_heads_swa : c.n_kv_heads
    let qd_sw = n_heads * hs_sw
    let kvd_sw = kvh_sw * hs_sw
    let qkvd_sw = qd_sw + 2l * kvd_sw
    let hetero = hs_sw != head_size || kvh_sw != c.n_kv_heads
    let hs_mx = max(head_size, hs_sw)
    let qd_mx = max(qd, qd_sw)
    let qkvd_mx = max(qkvd, qkvd_sw)
    let moe = !t.blocks.ffn_is_dense
    let knfe = moe ? c.n_expert_used * c.n_ff_exp : 0l
    let nsh = moe ? c.n_ff_shexp : 0l
    let h2 = max(2l * hid_mx, max(2l * knfe, 2l * nsh))   // moe: bh12 holds k gate rows | k up rows (+ the shexp pair)
    let rot = c.rope_dim > 0l ? c.rope_dim : head_size   // partial-rope tables are rot/2 wide
    //! the panels' rows: whole fours to eight rows, whole row tiles of eight past them (the tiled rows8 sites read every tile's eight)
    let mp = nrows <= 1l ? 1l : nrows > 8l ? ((nrows + 7l) / 8l) * 8l : rows8_rows(nrows) ? 8l : ((nrows + 3l) / 4l) * 4l
    var r = StepRes(valid = true, pos = pos, chain_pos = pos, uid = s.uid, nrows = nrows,
        kdt = s.kv_dtype_k, s16 = t.wscale_f16, hetero = hetero, moe = moe,
        dn = c.recr_mask != 0ul,
        koff = koff, voff = voff, cap = cap, arena_epoch = g_arena_epoch,
        bytes_x = uint64(mp * dim * 4l), bytes_q = uint64(mp * qd_mx * 4l), bytes_xb = uint64(mp * max(dim, qd_mx) * 4l),
        bytes_qkv = uint64(mp * qkvd_mx * 4l),
        bytes_h2 = uint64(mp * h2 * 4l), bytes_tab = uint64(nrows * (rot / 2l) * 4l),
        bytes_tab_sw = uint64(nrows * (hs_sw / 2l) * 4l),
        bytes_log = uint64(mp * c.vocab_size * 4l))
    r.bx = pool_acquire(g_pool, g_dev, r.bytes_x)
    r.bxb = pool_acquire(g_pool, g_dev, r.bytes_xb)   // rms out (dim) AND attention out (qd)
    r.bxb2 = pool_acquire(g_pool, g_dev, r.bytes_x)
    r.bqkv = pool_acquire(g_pool, g_dev, r.bytes_qkv)   // q | roped-in-place q, k, raw v
    r.bh12 = pool_acquire(g_pool, g_dev, r.bytes_h2)    // w1 gate | swiglu in place, w3 up
    if (mtp_block_attached(t)) {   //! the layer outputs the block drafter reads land here, a slot a layer
        r.bytes_cap = uint64(mtp_block_ncap() * mp * dim * 4l)
        r.bcap = pool_acquire(g_pool, g_dev, r.bytes_cap)
    }
    if (step_twins(t, nrows, true)) {
        r.bytes_xh = uint64(max(mp, KQ_HALF_TWIN_ROWS) * max(dim, qd_mx) * 2l)
        r.bytes_fgh = uint64(max(mp, KQ_HALF_TWIN_ROWS) * hid_mx * 2l)
        r.bxh = pool_acquire(g_pool, g_dev, r.bytes_xh)
        r.bfgh = pool_acquire(g_pool, g_dev, r.bytes_fgh)
        if (rows8_table_rows(t, nrows, true)) {
            let tiles = max(mp, 8l) / 8l   //! a row tile's sums follow the tile before it
            r.bytes_xs = uint64(max(dim, qd_mx) / 32l * 8l * 4l * tiles)
            r.bytes_fgs = uint64(hid_mx / 32l * 8l * 4l * tiles)
            r.bxt = pool_acquire(g_pool, g_dev, r.bytes_xh)
            r.bxs = pool_acquire(g_pool, g_dev, r.bytes_xs)
            r.bfgt = pool_acquire(g_pool, g_dev, r.bytes_fgh)
            r.bfgs = pool_acquire(g_pool, g_dev, r.bytes_fgs)
        }
    }
    r.bcos = pool_acquire_untracked(g_upool, g_dev, r.bytes_tab)
    r.bsin = pool_acquire_untracked(g_upool, g_dev, r.bytes_tab)
    if (has_dual_rope(c)) {
        r.bcos_swa = pool_acquire_untracked(g_upool, g_dev, r.bytes_tab_sw)
        r.bsin_swa = pool_acquire_untracked(g_upool, g_dev, r.bytes_tab_sw)
    }
    r.u_dim = uniform_u32(uint(dim))
    r.k_dim = uint(dim)
    r.u_qd = uniform_u32(uint(qd))
    r.k_qd = uint(qd)
    r.u_kvd = uniform_u32(uint(kv_dim))
    r.k_kvd = uint(kv_dim)
    r.u_qkvd = uniform_u32(uint(qkvd))
    r.k_qkvd = uint(qkvd)
    r.u_hidden = uniform_u32(uint(hidden))
    r.hid0 = hidden
    if (hid2 > 0l) {
        r.u_hidden2 = uniform_u32(uint(hid2))
    }
    r.u_hs = uniform_u32(uint(head_size))
    r.k_nh = uint(n_heads)
    r.u_cnt = uniform_u32(uint(pos + 1l))
    r.k_npq = uint(qd / 2l)
    r.k_npall = uint((qd + kv_dim) / 2l)
    // attn_scale overrides the 1/sqrt(hs) score scale (gemma4: 1.0 — QK-norm replaces it)
    r.u_scale = uniform_f32(c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size)))
    let blockc0 = kv_block_codec(r.kdt)
    r.k_hs = uint(head_size)
    r.k_kstride = uint(blockc0 ? kv_dim / 32l : kv_dim)
    r.k_kvm = uint(n_heads / c.n_kv_heads)
    r.k_scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    r.u_eps = uniform_f32(c.norm_eps)
    r.k_eps = c.norm_eps
    if (c.v_norm || c.v_from_k_mask != 0ul) {
        r.k_voffe = uint(qd + kv_dim)
        if (hetero) {
            r.k_voffe_sw = uint(qd_sw + kvd_sw)
        }
    }
    if (hetero) {
        r.u_hs_sw = uniform_u32(uint(hs_sw))
        r.u_kvd_sw = uniform_u32(uint(kvd_sw))
        r.k_kvd_sw = uint(kvd_sw)
        r.u_qd_sw = uniform_u32(uint(qd_sw))
        r.k_qd_sw = uint(qd_sw)
        r.u_qkvd_sw = uniform_u32(uint(qkvd_sw))
        r.k_qkvd_sw = uint(qkvd_sw)
        r.u_scale_sw = uniform_f32(c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(hs_sw)))
        r.k_hs_sw = uint(hs_sw)
        r.k_kstride_sw = uint(blockc0 ? kvd_sw / 32l : kvd_sw)
        r.k_kvm_sw = uint(n_heads / kvh_sw)
        r.k_scale_sw = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(hs_sw))
        r.k_npq_sw = uint(qd_sw / 2l)
        r.k_npall_sw = uint((qd_sw + kvd_sw) / 2l)
    }
    r.u_neox = uniform_u32(c.rope_neox ? 1u : 0u)
    r.k_neox = c.rope_neox ? 1u : 0u
    r.u_hasb = uniform_u32(c.attn_qkv_bias ? 1u : 0u)
    r.k_hasb = c.attn_qkv_bias ? 1u : 0u
    r.k_hasn = c.qk_norm ? 1u : 0u
    r.u_softcap = uniform_f32(c.attn_logit_softcap)
    r.u_zero32 = uniform_u32(0u)
    r.u_one32 = uniform_u32(1u)
    if (c.sliding_window > 0l) {
        let chlo = uint((pos + 1l > c.sliding_window ? pos + 1l - c.sliding_window : 0l) / ATTN_CHUNK_ROWS)
        r.u_winsl = uniform_u32(uint(c.sliding_window))
        r.u_chlo = uniform_u32(chlo)
        r.k_chlo = chlo
    }
    if (kv_block_codec(r.kdt)) {
        r.k_nblk = uint(kv_dim / 32l)
        if (hetero) {
            r.k_nblk_sw = uint(kvd_sw / 32l)
        }
    }
    if (moe) {
        let ege = uint(dim * c.n_ff_exp)
        r.bytes_moe_lg = uint64(mp * (c.n_expert + 1l) * 4l)   //! a row's logits and the shared expert's gate logit past them
        r.bytes_moe_sel = uint64(mp) * 128ul
        r.bytes_moe_dn = uint64(mp * c.n_expert_used * dim * 4l)
        r.bmoe_lg = pool_acquire(g_pool, g_dev, r.bytes_moe_lg)
        r.bmoe_sel = pool_acquire(g_pool, g_dev, r.bytes_moe_sel)   // k <= 16: [k idx][k w] per stream
        r.bmoe_dn = pool_acquire(g_pool, g_dev, r.bytes_moe_dn)
        r.u_moe_ne = uniform_u32(uint(c.n_expert))
        r.u_moe_ner = uniform_u32(uint(router_plane_rows(c)))
        r.u_moe_k = uniform_u32(uint(c.n_expert_used))
        r.u_moe_nfe = uniform_u32(uint(c.n_ff_exp))
        r.k_moe_nfe = uint(c.n_ff_exp)
        r.u_moe_knfe = uniform_u32(uint(knfe))
        r.k_moe_knfe = uint(knfe)
        r.u_moe_ss = uniform_u32(uint(2l * c.n_expert_used))
        r.k_moe_ss = uint(2l * c.n_expert_used)
        r.u_moe_kdim = uniform_u32(uint(c.n_expert_used * dim))
        r.k_moe_kdim = uint(c.n_expert_used * dim)
        r.u_moe_tot = uniform_u32(uint(nrows * knfe))
        r.u_moe_eblk = uniform_u32(ege / 32u)
        r.k_moe_eblk = ege / 32u
        r.u_moe_esb = uniform_u32(ege / 256u)
        r.k_moe_esb = ege / 256u
        r.u_moe_xs_dn = uniform_u32(uint(c.n_ff_exp))
        r.k_moe_xs_dn = uint(c.n_ff_exp)
        if (c.moe_dense_shexp) {   // gemma4: router-input scratch + the 1/sqrt(dim) scale
            r.bmoe_rt = pool_acquire(g_pool, g_dev, r.bytes_x)
            r.u_moe_invd = uniform_f32(1.0 / sqrt(float(dim)))
        }
        if (nsh > 0l) {
            r.u_moe_nsh = uniform_u32(uint(nsh))
            r.u_moe_shtot = uniform_u32(uint(nrows * nsh))
        }
        if (c.moe_dense_shexp || nsh > 0l) {
            r.bytes_h12s = uint64(nrows * max(2l * hid_mx, 2l * nsh) * 4l)
            r.bh12s = pool_acquire(g_pool, g_dev, r.bytes_h12s)
        }
        r.u_moe_gmode = uniform_u32(c.moe_gate == MoeGate.softmax_weight ? 1u : (c.norm_topk_prob ? 0u : 2u))
        r.k_moe_gmode = c.moe_gate == MoeGate.softmax_weight ? 1u : (c.norm_topk_prob ? 0u : 2u)
    }
    if (c.attn_sinks) {
        r.u_hass = uniform_u32(1u)
    }
    if (r.dn) {
        let cd = dn_conv_dim(c)
        let di = c.ssm_d_inner
        r.bytes_dn_cd = uint64(mp * cd * 4l)   // bdn_qkv/bdn_cv
        r.bytes_dn_di = uint64(mp * di * 4l)   // bdn_z/bdn_o
        r.bytes_dn_h = uint64(mp * c.ssm_dt_rank * 4l)   // bdn_b/bdn_g
        r.bdn_qkv = pool_acquire(g_pool, g_dev, r.bytes_dn_cd)
        r.bdn_cv = pool_acquire(g_pool, g_dev, r.bytes_dn_cd)
        r.bdn_z = pool_acquire(g_pool, g_dev, r.bytes_dn_di)
        r.bdn_o = pool_acquire(g_pool, g_dev, r.bytes_dn_di)
        r.bdn_b = pool_acquire(g_pool, g_dev, 2ul * r.bytes_dn_h)
        r.bdn_g = pool_acquire(g_pool, g_dev, r.bytes_dn_h)
        r.u_cd = uniform_u32(uint(cd))
        r.u_nvh = uniform_u32(uint(c.ssm_dt_rank))
        r.u_di = uniform_u32(uint(di))
        r.dn_ba_rows = t.dn_ba_f32 || dn_ba_contiguous(t)
        r.u_nvh2 = uniform_u32(uint(2l * c.ssm_dt_rank))
    }
    r.fat = (!draft && fat_chain_admit(t, empty(g_skip) && metal_kq_fat_mode() >= 2)
        && (nrows == 1l || (nrows == 2l && metal_kq_fat_mode() >= 3 && g_fat_said_rows)))
    r.moe_rt_fused = !draft && empty(g_skip) && metal_kq_fat_mode() >= 1 && moe_rt_fused_ok(t)   //! under the fat chain: the layers it leaves (the draft head's)
    if (r.fat && r.dn) {
        r.dn_ba_rows = true   //! the fat chain's deltanet dispatch lands [beta | alpha] as one slot
    }
    if (c.q_gated) {
        r.bdn_qg = pool_acquire(g_pool, g_dev, 2ul * r.bytes_q)
        r.bdn_gate = pool_acquire(g_pool, g_dev, r.bytes_q)
        r.u_dn_qd2 = uniform_u32(uint(2l * qd))
    }
    if (has_ple(c)) {   // E-series: the side-input row, built on the device off the step's token id or poked from the CPU pre-step
        r.ple = true
        r.bytes_ple = uint64(c.n_layers * c.n_embd_per_layer * 4l)
        r.u_ple = uniform_u32(uint(c.n_embd_per_layer))
        ple_step_dev(t, r, !draft && nrows == 1l && metal_ple_decode_dev(t))
    }
    if (c.hyper_conn) {   // qwen4exp: the wide residual + the mixer scratch, nrows rows (the single step, the MTP draft and verify rows)
        r.hc = true
        let hcd = hc_dim(c)
        r.bytes_hcd = uint64(hcd * 4l)
        r.bytes_lr = uint64(c.hc_low_rank * 4l)
        r.bytes_hc = uint64(c.hc_count * 4l)
        let rows = uint64(mp)
        r.bhc = pool_acquire(g_pool, g_dev, rows * r.bytes_hcd)
        r.bhc_xn = pool_acquire(g_pool, g_dev, rows * r.bytes_hcd)
        r.bhc_gate = pool_acquire(g_pool, g_dev, rows * r.bytes_hcd)
        r.bhc_lo = pool_acquire(g_pool, g_dev, rows * r.bytes_lr)
        r.bhc_inj_a = pool_acquire(g_pool, g_dev, rows * r.bytes_hc)
        r.bhc_inj_f = pool_acquire(g_pool, g_dev, rows * r.bytes_hc)
        r.u_hcd = uniform_u32(uint(hcd))
        r.u_hc = uniform_u32(uint(c.hc_count))
        r.u_lr = uniform_u32(uint(c.hc_low_rank))
        r.u_lr_tot = uniform_u32(uint(nrows * c.hc_low_rank))
        r.u_hcd_tot = uniform_u32(uint(nrows * hcd))
        if (draft || nrows > 1l) {   // the draft head's wide carry rows, the trunk rows the commit lands, the per-stream cat rows
            r.bhc_save = pool_acquire(g_pool, g_dev, rows * r.bytes_hcd)
            r.bhc_carry = pool_acquire(g_pool, g_dev, rows * r.bytes_hcd)
            r.bhc_cat = pool_acquire(g_pool, g_dev, rows * 2ul * r.bytes_hcd)
        }
    }
    if (has_ple_ngram(c)) {   // qwen4exp: the gathered heads + the two projections' rows (nrows of each)
        r.png = true
        r.bytes_ple_in = uint64(ple_in_dim(c) * 4l)
        r.ple_gather_dev = ngram_dev_ok(t)
        if (r.ple_gather_dev) {
            var ng = ngram_gather_acquire(t, mp, r.bytes_ple_in)
            r.bple_emb = ng.emb
            r.bple_ids = ng.ids
            r.bytes_ple_ids = ng.bytes_ids
            r.ple_ids_off = ng.ids_off
        } else {
            r.bple_emb = pool_acquire_untracked(g_upool, g_dev, uint64(mp) * r.bytes_ple_in)
        }
        r.bple_key = pool_acquire(g_pool, g_dev, uint64(mp) * r.bytes_hcd)
        r.bple_gated = pool_acquire(g_pool, g_dev, uint64(mp) * r.bytes_hcd)
        if (nrows > 1l) {
            r.bple_cin = pool_acquire(g_pool, g_dev, uint64(mp) * r.bytes_hcd)
        }
        r.bple_val = pool_acquire(g_pool, g_dev, r.bytes_x)
        r.u_ple_in = uniform_u32(uint(ple_in_dim(c)))
    }
    if (rot != head_size) {
        r.k_rot = uint(rot)
    }
    //! the blob drivers land GPU logits (no CPU planes); MTP serves - finish_step stashes mtp_h from bxf
    r.gpu_logits = t.metal_blob && t.wcls_off >= 0l
    if (r.gpu_logits) {
        r.cls_epi = c.final_logit_softcap > 0.0 || !empty(t.suppress)   //! cap*tanh, then the pins, after the classifier GEMV
        if (!empty(t.suppress)) {   // gemma4: pin the suppressed ids to -1e30 after the cap
            r.bytes_supp = uint64(long_length(t.suppress) * 4l)
            r.bsupp = pool_acquire_untracked(g_upool, g_dev, r.bytes_supp)
            unsafe {
                var sp = reinterpret<uint?>(metal_buffer_contents(r.bsupp))
                for (i in range(length(t.suppress))) {
                    sp[i] = uint(t.suppress[i])
                }
            }
        }
        if (c.embed_scale != 1.0) {   // the spec gather's escale bind (gemma; identity rides g_one)
            r.u_embscale = uniform_f32(c.embed_scale)
        }
        r.bxf = pool_acquire(g_pool, g_dev, r.bytes_x)
        if (c.n_layer_nextn > 0l && mtp_carry_pre(c) && nrows > 1l) {
            r.bx_res = pool_acquire(g_pool, g_dev, r.bytes_x)
            r.u_res_tot = uniform_u32(uint(nrows * dim))
        }
        // zero-copy logits write straight into s.logits; the pooled staging is fallback (spec-capable models keep staging too — the speculative chain must only ever touch pooled memory). Multi-row steps (verify) always stage.
        r.blog_zero_copy = nrows == 1l ? nc_logits_for(g_dev, s) : null
        if (r.blog_zero_copy == null || spec_cls_capable(t)) {
            r.blog = pool_acquire(g_pool, g_dev, r.bytes_log)
        }
        r.u_vocab = uniform_u32(uint(c.vocab_size))
        r.cls_rows = draft ? metal_draft_rows(c.vocab_size) : c.vocab_size
        r.u_cls = r.cls_rows < c.vocab_size ? uniform_u32(uint(r.cls_rows)) : r.u_vocab
    }
    // chunked split-K attention above the single-tg depth: the form and the partials follow the DEEPEST row the step reaches, never row 0's depth
    let top = deepest >= 0l ? deepest : pos
    r.chunked = top + nrows > g_attn_single_max
    let nchunks = (top + nrows + ATTN_CHUNK_ROWS - 1l) / ATTN_CHUNK_ROWS
    r.bytes_part = uint64(nrows * n_heads * nchunks * (hs_mx + 2l) * 4l)
    r.attn_d = r.chunked && attn_d_serves(head_size, hs_sw) && (nrows == 1l || (c.sliding_window == 0l && !c.attn_sinks))
    if (r.attn_d) {
        r.d_nsgs = attn_d_groups(top + nrows)
        r.d_tile = attn_tile_keys(t, r.kdt, top + nrows, nrows)
        r.d_pack = attn_tile_keys(t, r.kdt, top + nrows, nrows, true, streams)
        r.d_all = attn_all_keys(t, r.kdt, top + nrows, nrows, streams)
        r.bytes_part = uint64(attn_d_part_floats(nrows, n_heads, hs_mx, attn_d_entries(r.d_nsgs, max(max(r.d_tile, r.d_pack), r.d_all))) * 4l)
        r.bpart = pool_acquire(g_pool, g_dev, r.bytes_part)
        if (r.d_all > 0l) {
            r.bytes_qh = uint64(attn_all_q_halves(nrows, c.n_kv_heads, n_heads / c.n_kv_heads) * 2l)
            r.bqh = pool_acquire(g_pool, g_dev, r.bytes_qh)
        }
    }
    if (r.attn_d && nrows == 1l) {
        r.brt = pool_acquire_untracked(g_upool, g_dev, ROUTE_ROW_BYTES)
        route_row_put(unsafe(reinterpret<uint64?>(metal_buffer_contents(r.brt))), 0l, koff, voff, cap, pos + 1l)
    } elif (r.chunked && !r.attn_d) {
        r.bpart = pool_acquire(g_pool, g_dev, r.bytes_part)
        r.u_nch = uniform_u32(uint(nchunks))
    }
    acquire_qsa(t, s, r, top, nrows, streams, draft)
    if (!draft && nrows == 1l && emb_dev_gather_ok(t)) {
        r.btok_in = pool_acquire_untracked(g_upool, g_dev, 4ul)
    }
    if (draft || nrows > 1l) {   // the verify's warm sub-pass shares the draft's cat/eh_proj plumbing
        r.draft = draft
        r.bcat = pool_acquire(g_pool, g_dev, 2ul * r.bytes_x)
        r.u_dim2 = uniform_u32(uint(2l * dim))
    }
    if (nrows > 1l) {
        r.verify = true
        r.u_total_dim = uniform_u32(uint(nrows * dim))
        r.u_total_h = uniform_u32(uint(nrows * hidden))
        r.u_total_qd = uniform_u32(uint(nrows * qd))
    }
    return r
}

// the token-dependent input bytes — the ONLY step state not known at encode time
def private poke_step(s : Session; r : StepRes; token : int64) {
    unsafe {
        if (r.btok_in != null) {
            *reinterpret<uint?>(metal_buffer_contents(r.btok_in)) = uint(token)
        } else {
            memcpy(metal_buffer_contents(r.bx), addr < void? >(s.x[0]), r.bytes_x)
        }
        memcpy(metal_buffer_contents(r.bcos), addr < void? >(s.rope_cos[0]), r.bytes_tab)
        memcpy(metal_buffer_contents(r.bsin), addr < void? >(s.rope_sin[0]), r.bytes_tab)
        if (r.bcos_swa != null) {
            memcpy(metal_buffer_contents(r.bcos_swa), addr < void? >(s.rope_cos_swa[0]), r.bytes_tab_sw)
            memcpy(metal_buffer_contents(r.bsin_swa), addr < void? >(s.rope_sin_swa[0]), r.bytes_tab_sw)
        }
        if (r.ple && !r.ple_dev) {   // forward()'s ple_pre_decode filled s.ple_inp before the hook
            memcpy(metal_buffer_contents(r.bple), addr < void? >(s.ple_inp[0]), r.bytes_ple)
        }
        if (r.ple_gather_dev) {   //! the arch's pre-stack step left this token's context before the hook
            ngram_ctx_poke(r.bple_ids, r.ple_ids_off, 0l, s.ple_ids)
        } elif (r.png) {   // the arch's pre-stack step gathered this token's heads before the hook
            memcpy(metal_buffer_contents(r.bple_emb), addr < void? >(s.ple_emb[0]), r.bytes_ple_in)
        }
    }
}

// The layer encoder: a layer is the same chain at every row shape (QKV, norms, rope+store,
// attention, wo, FFN, the residual adds); the shapes differ in how a weight site dispatches and
// which kernel family serves a phase. LayerEncT carries the chain once, a stamp binds its family.

// which weight site a dispatch serves - the batch tier keys its mv/split-K choice on it
enum private SiteKind {
    qkv
    wo
    w13
    w2
    cls
    other       // deltanet projections, PLE, the shared expert - the plain row form
}

//! a layer's norm row off the model blob, the region cache's buffer
def private norm_row(t : Model; off : int64) : MetalBuffer? => upload_region(unsafe(addr<void?>(t.fblob[off])), uint64(t.config.dim * 4l))

//! every recurrent layer's alpha plane sits right past its beta plane in beta's format, so [beta | alpha] is one 2 nvh-row plane
//! one site serves into `bdn_b` (`dn_ba_rows`); false on the f32 planes and on a model with no recurrent layer
def private dn_ba_contiguous(t : Model) : bool {
    let c = t.config
    return false if (t.dn_ba_f32)
    var any = false
    for (l in range64(c.n_layers)) {
        if (layer_is_recurrent(c, l)) {
            return false if (t.dnbeta_offs[l] < 0l || t.dnalpha_offs[l] != t.dnbeta_offs[l] + c.ssm_dt_rank * c.dim
                || fmt_at(t.dnalpha_fmt, l) != fmt_at(t.dnbeta_fmt, l))
            any = true
        }
    }
    return any
}

//! a normed fat site's planes over a reduction of `n`: each in a format the family serves there (`enc_fat_norm_site` gives every
//! format its own dispatch)
def private fat_group_ok(n : int64; f0, f1, f2 : KqFmt) : bool => kq_fat_serves(f0, n) && kq_fat_serves(f1, n) && kq_fat_serves(f2, n)

//! a gate and an up plane of one act dispatch: one format the family serves over `n`
def private fat_pair_ok(n : int64; f0, f1 : KqFmt) : bool => f0 == f1 && kq_fat_serves(f0, n)

//! three planes over x normed under `bnw`, slot i's rows into `by<i>`: one fat dispatch a format - the planes of one format share
//! theirs, in slot order (a file that keeps one plane of a site in another format pays one dispatch more there)
def private enc_fat_norm_site(enc : MetalComputeEncoder?; var segs : KqFatSeg[3]; bx : MetalBuffer?; n : int64; bnw : MetalBuffer?; eps : float;   // nolint:LINT014 — a segment's buffer pointers copy out of a mutable array alone
                              by0, by1, by2 : MetalBuffer?; nr : int64 = 1l) {
    var done : bool[3]
    for (i in range(3)) {
        continue if (done[i])
        var sub : KqFatSeg[3]
        var at : int[3]
        var cnt = 0
        for (j in range(i, 3)) {
            if (!done[j] && segs[j].fmt == segs[i].fmt) {
                sub[cnt] = segs[j]
                at[cnt] = j
                cnt++
                done[j] = true
            }
        }
        if (nr > 1l) {
            enc_kq_rowgrid_norm(enc, sub, cnt, bx, n, bnw, eps, at[0] == 0 ? by0 : (at[0] == 1 ? by1 : by2),
                cnt > 1 ? (at[1] == 1 ? by1 : by2) : null, cnt > 2 ? by2 : null, nr)
        } else {
            enc_kq_fat_norm(enc, sub, cnt, bx, n, bnw, eps, at[0] == 0 ? by0 : (at[0] == 1 ? by1 : by2),
                cnt > 1 ? (at[1] == 1 ? by1 : by2) : null, cnt > 2 ? by2 : null)
        }
    }
}

//! a fat chain's out projection (K `n`) of `bx` onto the residual stream: the one row's add epilogue, two rows' row-grid form
//! adding in place
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def private enc_fat_out(r : StepRes; t : Model; enc : MetalComputeEncoder?; fmt : KqFmt; woff, n : int64; bx : MetalBuffer?) {
    let dim = t.config.dim
    if (r.nrows == 1l) {
        enc_kq_fat_add(enc, kq_fat_seg(t, fmt, woff, dim, 0l), bx, n, r.bx, r.bx)
    } else {
        enc_kq_rowgrid_add(enc, kq_fat_seg(t, fmt, woff, dim, 0l, dim), bx, n, r.bx, r.nrows)
    }
}

//! the fat chain's gate and up act over the residual stream normed under `bnw`: a row's act at its row of `by` (`rows` apart),
//! the normed rows into bxb
def private enc_fat_act(r : StepRes; t : Model; enc : MetalComputeEncoder?; f1, f3 : KqFmt; off1, off3, rows : int64; bnw, by : MetalBuffer?) {
    let c = t.config
    var sg = kq_fat_seg(t, f1, off1, rows, 0l, rows)
    var su = kq_fat_seg(t, f3, off3, rows, 0l, rows)
    if (r.nrows > 1l) {
        enc_kq_rowgrid_act(enc, sg, su, r.bx, c.dim, bnw, c.norm_eps, r.bxb, by, r.nrows)
    } else {
        enc_kq_fat_act(enc, sg, su, r.bx, c.dim, bnw, c.norm_eps, r.bxb, by)
    }
}

//! why the fat chain stands down on a two-row step of a model it serves a row of, "" where it serves: every dense site a
//! plane the row-grid family serves over its reduction
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def metal_fat_rows_why(t : Model) : string {
    let c = t.config
    let dim = c.dim
    for (l in range64(c.n_layers)) {
        if (layer_is_recurrent(c, l)) {
            return "layer {l}: a deltanet projection is off the row-grid stamps over {dim}" if (!kq_rowgrid_serves(fmt_at(t.dnqkv_fmt, l), dim)
                || !kq_rowgrid_serves(fmt_at(t.dngate_fmt, l), dim) || !kq_rowgrid_serves(fmt_at(t.dnbeta_fmt, l), dim))
            return "layer {l}: the deltanet out plane ({fmt_at(t.dnout_fmt, l)}) is off the row-grid stamps" if (
                !kq_rowgrid_serves(fmt_at(t.dnout_fmt, l), c.ssm_d_inner))
        } else {
            return "layer {l}: q, k or v is off the row-grid stamps over {dim}" if (!kq_rowgrid_serves(fmt_at(t.wq_fmt, l), dim)
                || !kq_rowgrid_serves(fmt_at(t.wk_fmt, l), dim) || !kq_rowgrid_serves(fmt_at(t.wv_fmt, l), dim))
            return "layer {l}: the attention out plane ({fmt_at(t.wo_fmt, l)}) is off the row-grid stamps" if (
                !kq_rowgrid_serves(fmt_at(t.wo_fmt, l), c.n_heads * layer_head_size(c, l)))
        }
        if (t.blocks.ffn_is_dense) {
            return "layer {l}: the FFN's gate and up are off the row-grid stamps over {dim}" if (!kq_rowgrid_serves(fmt_at(t.w1_fmt, l), dim))
            return "layer {l}: the FFN's down plane ({fmt_at(t.w2_fmt, l)}) is off the row-grid stamps" if (
                !kq_rowgrid_serves(fmt_at(t.w2_fmt, l), layer_hidden(t, l)))
        } elif (!kq_rowgrid_serves(shexp_plane(t, l, 1).f, dim)) {
            return "layer {l}: the shared expert's gate and up are off the row-grid stamps over {dim}"
        }
    }
    return ""
}

//! why the fused fat chain stands down on a model, "" where it serves: a plain pre-norm layer, the routed block with a gated
//! shared expert, and every trunk layer's dense sites planes the fat family stages - an act dispatch's gate and up in one format,
//! a dense FFN's down alone free to keep its plain GEMV (a hidden past the stash)
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def metal_fat_chain_why(t : Model) : string {
    let c = t.config
    let dim = c.dim
    let moe = !t.blocks.ffn_is_dense
    return "a layer shape the chain's seams do not carry" if (c.pre_post_norm || c.hyper_conn || has_ple(c) || c.moe_dense_shexp
        || c.attn_out_bias || c.layer_out_scale || c.ffn_act != FfnAct.silu || (moe && c.n_ff_shexp <= 0l))
    for (l in range64(c.n_layers)) {
        if (layer_is_recurrent(c, l)) {
            return "layer {l}: beta and alpha are f32 rows, or not adjacent planes of one format" if (t.dn_ba_f32 || t.dnbeta_offs[l] < 0l
                || t.dnalpha_offs[l] != t.dnbeta_offs[l] + c.ssm_dt_rank * dim || fmt_at(t.dnalpha_fmt, l) != fmt_at(t.dnbeta_fmt, l))
            return "layer {l}: a deltanet projection ({fmt_at(t.dnqkv_fmt, l)}, {fmt_at(t.dngate_fmt, l)}, {fmt_at(t.dnbeta_fmt, l)}) is not served over {dim}" if (
                !fat_group_ok(dim, fmt_at(t.dnqkv_fmt, l), fmt_at(t.dngate_fmt, l), fmt_at(t.dnbeta_fmt, l)))
            return "layer {l}: the deltanet out plane ({fmt_at(t.dnout_fmt, l)}) is not served over {c.ssm_d_inner}" if (
                !kq_fat_serves(fmt_at(t.dnout_fmt, l), c.ssm_d_inner))
        } else {
            return "layer {l}: a shared K/V layer" if (kv_shared_layer(t, l) || t.wv_offs[l] < 0l)
            let qd = c.n_heads * layer_head_size(c, l)
            return "layer {l}: q, k or v ({fmt_at(t.wq_fmt, l)}, {fmt_at(t.wk_fmt, l)}, {fmt_at(t.wv_fmt, l)}) is not served over {dim}" if (
                !fat_group_ok(dim, fmt_at(t.wq_fmt, l), fmt_at(t.wk_fmt, l), fmt_at(t.wv_fmt, l)))
            return "layer {l}: the attention out plane ({fmt_at(t.wo_fmt, l)}) is not served over {qd}" if (!kq_fat_serves(fmt_at(t.wo_fmt, l), qd))
        }
        if (moe) {
            let f1 = shexp_plane(t, l, 1).f
            return "layer {l}: the shared expert's gate and up ({f1}, {shexp_plane(t, l, 3).f}) are not one served format over {dim}" if (
                !fat_pair_ok(dim, f1, shexp_plane(t, l, 3).f))
            return "layer {l}: the shared expert's down ({shexp_plane(t, l, 2).f}) is not served over {c.n_ff_shexp}" if (
                !kq_fat_serves(shexp_plane(t, l, 2).f, c.n_ff_shexp))
            return "layer {l}: the routed stacks are off the fused pair's formats" if (!moe_rt_layer_fused(t, l))
        } else {
            let f1 = fmt_at(t.w1_fmt, l)
            return "layer {l}: the FFN's gate and up ({f1}, {fmt_at(t.w3_fmt, l)}) are not one served format over {dim}" if (
                !fat_pair_ok(dim, f1, fmt_at(t.w3_fmt, l)))
        }
    }
    return ""
}

//! a verdict about a model, worked out and said once a model and a value of the knob it turns on: a step build asks every
//! step, and the reasons are text
struct private ModelVerdict {
    who : void?      //! the model it was worked out for
    key : int = -1   //! ... under this value of its knob
    ok : bool
}

def private verdict_stale(v : ModelVerdict; t : Model; key : int) : bool => v.who != unsafe(addr<void?>(t)) || v.key != key

def private verdict_keep(var v : ModelVerdict; t : Model; key : int; ok : bool) {
    v.who = unsafe(addr<void?>(t))
    v.key = key
    v.ok = ok
}

var private g_fat_verdict = ModelVerdict()     //!< the single row's fused chain, by the knob's mode
var private g_fat_said_rows = false          //!< ... and whether its two-row steps take the chain (`metal_fat_rows_why`)
var private g_ngram_verdict = ModelVerdict()   //!< the n-gram heads' gather on the device

//! the next model may load at the address a verdict was worked out for: a shutdown and a weights reload both forget them
[cold_path]
def private model_verdicts_forget {
    g_fat_verdict.who = null
    g_ngram_verdict.who = null
}

//! the fused chain's verdict for a model's one-row steps
def private fat_chain_admit(t : Model; on : bool) : bool {
    if (verdict_stale(g_fat_verdict, t, metal_kq_fat_mode())) {
        fat_chain_say(t)
    }
    return on && g_fat_verdict.ok
}

[cold_path]
def private fat_chain_say(t : Model) {
    let why = metal_fat_chain_why(t)
    let mode = metal_kq_fat_mode()
    verdict_keep(g_fat_verdict, t, mode, empty(why))
    let verdict = !g_fat_verdict.ok ? "stands down - " + why : (mode >= 2 ? "serves" : "is off")
    to_log(LOG_INFO, "dasLLAMA metal decode: the single row's fused chain {verdict}\n")
    let rows_why = g_fat_verdict.ok ? metal_fat_rows_why(t) : why
    g_fat_said_rows = g_fat_verdict.ok && empty(rows_why)
    if (g_fat_verdict.ok) {
        let rows_verdict = !g_fat_said_rows ? "stands down - " + rows_why : (mode >= 3 ? "serves" : "is off")
        to_log(LOG_INFO, "dasLLAMA metal decode: the fused chain over a two-row verify {rows_verdict}\n")
    }
}

//! the routed block's fused pair serves a model's rows outside the fat chain: expert stacks and a gated shared expert in the
//! formats the pair's stamps carry (`moe_rt_layer_fused`) or the fused gate and up with the row tiles carry
//! (`moe_rt_layer_tiled`), the activated shared row in the stash, on the plain routed block (no gemma-4 dense branch)
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def private moe_rt_fused_ok(t : Model) : bool {
    let c = t.config
    return false if (t.blocks.ffn_is_dense || c.moe_dense_shexp || c.n_ff_shexp <= 0l || c.n_ff_shexp > KQ_FAT_MAX_N
        || c.ffn_act != FfnAct.silu || t.experts_mx4)
    for (l in range64(c.n_layers)) {
        return true if (moe_rt_layer_fused(t, l) || moe_rt_layer_tiled(t, l, 2l))
    }
    return false
}

//! layer `l`'s routed block takes the pair: its expert stacks and shared down in the formats the stamps carry (a file mixes
//! formats across layers; the other layers keep the chain)
def private moe_rt_layer_fused(t : Model; l : int64) : bool
    => moe_rt_gu_serves(t, l) && moe_down_fused_serves(fmt_at(t.we2_fmt, l), shexp_plane(t, l, 2).f, t.config.n_ff_shexp)

//! layer `l`'s routed gate and up stacks are in a format the fused gate and up carry
def private moe_rt_gu_serves(t : Model; l : int64) : bool => moe_gu_fused_serves(fmt_at(t.we1_fmt, l), fmt_at(t.we3_fmt, l))

//! layer `l`'s routed block over `nrows` rows takes the fused gate and up with the row-tile down, whatever member its shared
//! expert's planes are in: under the tiles the shared expert is dispatches of its own (`enc_shexp`), where the pair's fused
//! down reads the shared down plane in the routed stack's member
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#moe-row-tiles")]
def private moe_rt_layer_tiled(t : Model; l, nrows : int64) : bool => moe_rt_gu_serves(t, l) && moe_row_tiles_serve(t, l, nrows)

//! the single row's site: one GEMV, y contiguous at column ycol
[unused_argument(e, kind, ys, bys)]
def private site_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; kind : SiteKind; fmt : KqFmt;
                        woff, rows, n, ys : int64; bx, by, bn, bd, bys : MetalBuffer?; ycol : int64) {
    enc_site_gemv(enc, t, fmt, woff, rows, n, bx, by, bn, bd, uint64(ycol * 4l))
}

// the FFN panels a family keeps: the expert input, the routed gate / up destinations and the
// dense gate / up destinations - a column is in elements of the panel's row
struct private FfnPanels {
    moe_in : MetalBuffer?
    mg : MetalBuffer?
    mu : MetalBuffer?
    mu_col : int64
    fg : MetalBuffer?
    fu : MetalBuffer?
    fu_col : int64
}

//! the single row's panels: gate and up share one panel at the row's width, the gemma4 dense
//! branch its own, the expert input the pre-norm's scratch row
[unused_argument(moe_with_dense)]
def private panels_single(var e : SingleLayerEnc; moe_with_dense : bool; hid_l, knfe : int64) : FfnPanels {
    var r & = unsafe(*e.r)
    return FfnPanels(moe_in = r.bxb2, mg = r.bh12, mu = r.bh12, mu_col = knfe,
        fg = moe_with_dense ? r.bh12s : r.bh12, fu = moe_with_dense ? r.bh12s : r.bh12, fu_col = hid_l)
}

//! the single row's totals are the per-row uniforms
[unused_argument(e)]
def private total_single(var e : SingleLayerEnc; u : MetalBuffer?; n : int64) : tuple<b : MetalBuffer?; n : int64> => (b = u, n = n)

//! the single row's residual step at seam `sm` (`enc_residual`); the fuse knob off splits a sandwich seam
def private residual_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; bx, ba, by : MetalBuffer?; sm : ResidualSeam) {
    var r & = unsafe(*e.r)
    enc_residual(enc, t, bx, ba, by, null, sm, 1l, ResidualForm.one_row, sm.pre_off >= 0l && !decode_fuse_pre(), ResidualUniforms(bdim = r.u_dim, beps = r.u_eps, btot = r.u_dim))
}

//! whether layer l's gemma-4 MoE tail runs as the one step (`MetalMoeCombG4`): a pre/post-norm layer with a next layer to norm for,
//! no per-layer-embedding or hyper-connection seam between, a row the step's stash holds, no knockout active
[arch(at="../ARCHITECTURE_GPU_PREFILL_MOE.md#metal-g4-moe-step")]
def private moe_g4_step_serves(t : Model; l : int64; seam : bool) : bool {
    let c = t.config
    return (!g_moe_g4_unfused && c.pre_post_norm && !seam && l + 1l < c.n_layers && c.dim <= ADD_RMS_MAX_DIM && g_skip == "")
}

//! `nrows` rows' gemma-4 step: x updated in place, its next norm into bxb, its f16 twin into bxh where `twin`
def private moe_g4_step_enc(var r : StepRes; t : Model; enc : MetalComputeEncoder?; l, nrows : int64; twin : bool) {
    var ka = moe_g4_layer_args(t, l, false)
    if (twin) {
        enc_moe_comb_g4_hx(enc, r.bx, r.bmoe_sel, r.bmoe_dn, r.bxb, moe_g4_norms(t, l, true), r.bxb, r.bxh, ka, nrows)
    } else {
        enc_moe_comb_g4(enc, r.bx, r.bmoe_sel, r.bmoe_dn, r.bxb, moe_g4_norms(t, l, true), r.bxb, ka, nrows)
    }
}

//! the single row's gemma-4 step, no f16 twin
def private moe_g4_step_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64) {
    moe_g4_step_enc(*e.r, t, enc, l, 1l, false)
}

def private rms_single(var e : SingleLayerEnc; enc : MetalComputeEncoder?; bs : MetalBuffer?; soff : uint64; bw, bd : MetalBuffer?) {
    enc_rms(enc, bs, soff, bw, bd, e.r.u_dim, e.r.u_eps)
}

def private add_single(var e : SingleLayerEnc; enc : MetalComputeEncoder?; bg : MetalBuffer?; goff : uint64; bu : MetalBuffer?; uoff : uint64; dim : int64; bosc : MetalBuffer?) {
    enc_add(enc, bg, goff, bu, uoff, e.r.u_dim, dim, bosc)
}

//! the single row's expert args: one shared activation row, no stream strides; the selection row's stride stays, since the fused
//! down reads its slot count off it
[unused_argument(down)]
def private moe_args_single(e : SingleLayerEnc; ndim, ddim, eplane, xs, hasb : uint; down : bool) : MoeGemvArgs
    => MoeGemvArgs(ndim = ndim, ddim = ddim, eplane = eplane, xs = xs, ss = e.r.k_moe_ss, bxs = 0u, bys = 0u, hasb = hasb)

//! whether a layer's q/k norm, rope and K/V store run as the one fused pass (`GkQknRopeKv`): a q/k-norm model on a scalar region
def private qkn_fused(c : Config; kdt : KVDtype) : bool => c.qk_norm && (kdt == KVDtype.f16 || kdt == KVDtype.f32)

//! whether a gated layer's q stays in its [q | gate] rows (`bdn_qg`, a head 2 hs apart): the rope and the attention read it there
//! and the attention's store (tq4: the un-rotation) gates; a codec past the fused and the block-codec ropes keeps the deinterleave
def private qg_direct(c : Config; kdt : KVDtype) : bool => c.q_gated && (kv_block_codec(kdt) || qkn_fused(c, kdt))

//! the fused pass's args for layer l: its rows `qkvd` apart in the [q | k | v] buffer, the cos and sin rows `cosrow` apart, `lay`
//! the per-layer stride the route table's layer index steps; the V row the k row's under v-norm with no v plane, else its own
def private qkn_args(t : Model; l, qd, kv_dim, head_size, rot : int64; neox, hasb : bool; eps : float; qkvd, cosrow, lay : int64) : GkQknRopeArgs {
    let c = t.config
    let nowv = t.wv_offs[l] < 0l
    return GkQknRopeArgs(qd = uint(qd), kvd = uint(kv_dim), hs = uint(head_size), half = uint(rot / 2l), neox = neox ? 1u : 0u,
        nh = uint(qd / head_size), layerbase = uint(lay), kwoff = uint(head_size), eps = eps, hasb = hasb ? 1u : 0u,
        vfk = c.v_norm && nowv ? 1u : 0u, vnorm = c.v_norm && !nowv ? 1u : 0u, kvrow = uint(qkvd), qrow = uint(qkvd), cosrow = uint(cosrow))
}

//! layer l's [q norm | k norm] weight rows
def private qkn_weights(t : Model; l, head_size : int64) : MetalBuffer? {
    unsafe {
        return upload_region_cat(addr < void? >(t.fblob[t.rms_q_offs[l]]), uint64(head_size * 4l),
            addr < void? >(t.fblob[t.rms_k_offs[l]]), uint64(head_size * 4l))
    }
}

//! the single row's rope + KV store: the codec's form over the region's byte offsets
[unused_argument(rowb)]
def private rope_store_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; het, kvsh : bool;
                              bbias, bcos_l, bsin_l : MetalBuffer?; lkoff, lvoff : uint64; rowb, qd, kv_dim, head_size, n_heads : int64) {
    let c = t.config
    var r & = unsafe(*e.r)
    let f16v = r.kdt == KVDtype.f16
    let k_hs_l = het ? r.k_hs_sw : r.k_hs
    let k_qd_l = het ? r.k_qd_sw : r.k_qd
    let k_kvm_l = het ? r.k_kvm_sw : r.k_kvm
    let k_npq_l = het ? r.k_npq_sw : r.k_npq
    let k_npall_l = het ? r.k_npall_sw : r.k_npall
    let k_nblk_l = het ? r.k_nblk_sw : r.k_nblk
    let pos = r.pos
    // shared-KV layers dispatch the Q rows only — no K rope, no region row store
    let rs_rot = r.k_rot != 0u ? r.k_rot : k_hs_l   // 0 = full rope, i.e. this layer's head size
    let gd = qg_direct(c, r.kdt)
    let bq = gd ? r.bdn_qg : null
    let qhs = gd ? 2u * k_hs_l : 0u
    unsafe {
        if (r.kdt == KVDtype.q8_0 || r.kdt == KVDtype.nvfp4) {
            var qka = RopeStoreQ8Args(qd = k_qd_l, head_size = k_hs_l, npairs_q = k_npq_l,
                nblk = k_nblk_l, neox = r.k_neox, has_bias = r.k_hasb, rot = rs_rot, qhs = qhs)
            enc_rope_store_lanes(enc, r.kdt, r.bqkv, uint64((qd + kv_dim) * 4l), g_arena, g_arena,
                lkoff + uint64(kv_region_row_at(t, r.kdt, l, pos)), lvoff + uint64(kv_region_row_at(t, r.kdt, l, pos)),
                bcos_l, bsin_l, bbias, qka,
                kvsh ? qd / 2l : q8_store_threads(qd, kv_dim), bq)
        } elif (r.kdt == KVDtype.tq4) {
            var tka = RopeStoreTq4Args(qd = k_qd_l, head_size = k_hs_l, nheads = r.k_nh,
                kv_mul = k_kvm_l, neox = r.k_neox, has_bias = r.k_hasb, rot = rs_rot, qhs = qhs)
            enc_rope_store_tq4(enc, r.bqkv, uint64((qd + kv_dim) * 4l), g_arena, g_arena,
                lkoff + uint64(kv_region_row_at(t, r.kdt, l, pos)), lvoff + uint64(kv_region_row_at(t, r.kdt, l, pos)),
                bcos_l, bsin_l, bbias, tka,
                kvsh ? n_heads : n_heads + 2l * (kv_dim / head_size), head_size, bq)
        } elif (qkn_fused(c, r.kdt)) {
            var qka = qkn_args(t, l, qd, kv_dim, head_size, int64(rs_rot), r.k_neox != 0u, r.k_hasb != 0u, r.k_eps, 0l, 0l, 0l)
            qka.qstride = qhs
            enc_qkn_rope(enc, f16v, r.bqkv, g_arena, g_arena, lkoff + uint64(kv_region_row_at(t, r.kdt, l, pos)), lvoff + uint64(kv_region_row_at(t, r.kdt, l, pos)),
                bcos_l, bsin_l, 0ul, qkn_weights(t, l, head_size), bbias, qka, kvsh ? n_heads : n_heads + kv_dim / head_size, bq)
        } else {
            var rka = gk_rope_kv_args(int64(k_qd_l), kv_dim, int64(k_hs_l), int64(k_npq_l), int64(k_npall_l), r.k_neox != 0u, r.k_hasb != 0u, int64(rs_rot))
            enc_rope_store(enc, f16v, r.bqkv, uint64((qd + kv_dim) * 4l), g_arena, g_arena,
                lkoff + uint64(kv_region_row_at(t, r.kdt, l, pos)), lvoff + uint64(kv_region_row_at(t, r.kdt, l, pos)),
                bcos_l, bsin_l, 0ul, bbias, rka,
                kvsh ? qd / 2l : (qd + kv_dim) / 2l)
        }
    }
}

//! the indexer kernels' arguments over a stream's rows `g` of the step, their projected rows from row `g.row0`
def private qsa_rows_args(c : Config; r : StepRes; slot : int64; g : QsaRows) : GkQsaArgs {
    var pa = metal_qsa_args(c, slot, g.cap, g.pos0, g.nrows, r.q_sw, r.q_lw)
    pa.row0 = uint(g.row0)
    return pa
}

//! An indexer layer's dispatches over the step's rows, positions `pos` on, between its K/V store and its attention: the
//! projections off the block input, the raw keys and the blocks they complete, and - a row past the dense rows - the query
//! heads, every seen block's score and the picks as a list a row
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private encode_qsa(t : Model; var r : StepRes; enc : MetalComputeEncoder?; l, pos : int64) {
    let c = t.config
    let hs = c.indexer_head_size
    let nh = c.indexer_n_head
    let nout = hs + nh * hs
    let slot = qsa_layer_slot(c, l)
    var deep = pos + r.nrows
    if (r.qsa_multi) {
        for (g in g_qsa_rows) {
            deep = max(deep, g.pos0 + g.nrows)
        }
    }
    let tab = metal_qsa_rope_tab(t, deep)
    let w = plane_of(g_dev, t, t.qsa16blob, slot * nout * c.dim)
    var ka = moe_router_args(nout, c.dim, r.nrows)
    ka.woff = uint(w.boff / 2ul)
    enc_qsa_rows_gemv(enc, w.buf, r.bxb, r.bqy, ka, nout, r.nrows)
    let gk = plane_of(g_dev, t, t.fblob, t.idx_kn_offs[l])
    if (!r.qsa_multi) {
        encode_qsa_rows(t, r, enc, l, slot, QsaRows(row0 = 0l, nrows = r.nrows, pos0 = pos, qraw = r.q_raw, qpool = r.q_pool, cap = r.q_cap),
            gk.buf, gk.boff, tab.bcos, tab.bsin)
        return
    }
    for (g in g_qsa_rows) {
        encode_qsa_rows(t, r, enc, l, slot, g, gk.buf, gk.boff, tab.bcos, tab.bsin)
    }
    return if (!r.qsa_picked)
    var rpa = metal_qsa_routed_args(c, slot, r.nrows, r.q_sw, r.q_lw)
    let gq = plane_of(g_dev, t, t.fblob, t.idx_qn_offs[l])
    enc_qsa_query_routed(enc, r.bqy, gq.buf, gq.boff, tab.bcos, 0ul, tab.bsin, 0ul, r.bqrt, rpa, nh * r.nrows)
    if (!metal_qsa_enc_score_routed(enc, rpa, r.bqy, r.bqrt, r.bqsc)) {
        for (g in g_qsa_rows) {
            metal_qsa_enc_score(enc, qsa_rows_args(c, r, slot, g), r.bqy, g.qpool, r.bqsc, g.row0)
        }
    }
    enc_qsa_select_routed(enc, r.bqsc, r.bqrt, r.bqlst, rpa, r.nrows)
}

//! A stream's rows `g` of an indexer layer's dispatches, their projected rows from row `g.row0`: the raw keys into its planes
//! and the blocks they complete, and - past the dense rows - its rows' queries, scores and pick lists at its rows; on a step
//! over several streams the keys alone, `encode_qsa`'s routed dispatches writing the rest
[arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private encode_qsa_rows(t : Model; r : StepRes; enc : MetalComputeEncoder?; l, slot : int64; g : QsaRows; bgain : MetalBuffer?; goff : uint64;
                            bcos, bsin : MetalBuffer?) {
    var pa = qsa_rows_args(t.config, r, slot, g)
    enc_qsa_key(enc, r.bqy, g_arena, g.qraw, g_arena, g.qpool, bgain, goff, bcos, 0ul, bsin, 0ul, pa, g.nrows)
    return if (!r.qsa_picked || r.qsa_multi)
    metal_qsa_enc_picks(t, enc, l, pa, r.bqy, g.qpool, r.bqsc, r.bqlst, bcos, bsin, g.row0)
}

//! Whether the fused single-pass attention serves a model's rows: a lane owns one quad of the head (a head of 64, 96 or 128),
//! a simdgroup 128 dims of a wide one (a head of 256 or 512), on every region codec. A model's two head classes each
//! need their stamp: `hs_sw` is the sliding class's head, the base head where there is one class.
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-batch-row-shapes")]
def private attn_d_serves(head_size, hs_sw : int64) : bool
    => attn_d_head_ok(head_size) && attn_d_head_ok(hs_sw) && g_env_attn_d

//! The deepest row's count where the tile form serves a step's full-context layers, else 0: its pipeline built, the model's
//! attention one it has (`attn_tile_model_ok`), the step one it takes under the far count (`attn_tile_step_ok`,
//! `set_metal_attn_tile_far`). Under `pack` the packed stamp's
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-attn-tile")]
def private attn_tile_keys(t : Model; kdt : KVDtype; keys, nrows : int64; pack : bool = false; streams : int64 = 1l) : int64 {
    let c = t.config
    let built = (pack ? g_pso_attn_tilepk16 : g_pso_attn_tile16) != null
    let model = attn_tile_model_ok(kdt == KVDtype.f16, c.attn_sinks, c.attn_logit_softcap != 0.0, c.q_gated, qg_direct(c, kdt), pack)
    return built && model && attn_tile_step_ok(nrows, streams, c.n_heads / c.n_kv_heads, keys, g_attn_tile_far, pack) ? keys : 0l
}

//! The deepest row's count where the all-queries form serves a step's full-context layers, else 0: its pipelines built and
//! its probe passed, the model's attention one the packed tile stamp has, the step past the tile form's far count with the
//! rows of one stream, `DASLLAMA_METAL_ATTN_ALL` of them or more
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-attn-all")]
def private attn_all_keys(t : Model; kdt : KVDtype; keys, nrows, streams : int64) : int64 {
    let c = t.config
    let rows_min = g_attn_all_rows >= 0l ? g_attn_all_rows : int64(g_env_metal.attn_all)
    let model = attn_tile_model_ok(attn_all_codec_ok(kdt), c.attn_sinks, c.attn_logit_softcap != 0.0, c.q_gated, qg_direct(c, kdt), true)
    return (g_attn_all_ok && model && rows_min > 0l && nrows >= rows_min && streams == 1l
        && g_attn_tile_far >= 0l && keys >= g_attn_tile_far) ? keys : 0l
}

//! a tile-form dispatch's pieces under the box's raced threadgroup count: the grid's other dimensions are `factor`
def private attn_d_tile_pieces(r : StepRes; all, pack : bool; tkeys, kvh, kv_mul, n_heads : int64) : int64 {
    let factor = (all ? kvh * attn_all_rgroups(r.nrows, kv_mul)
        : pack ? kvh * attn_tile_pack_chunks(r.nrows, kv_mul) : (n_heads / 8l) * r.nrows)
    let tgs = all ? metal_attn_all_tgs() : pack ? metal_attn_tilepk_tgs() : metal_attn_tile_tgs()
    return attn_step_pieces(tkeys, tgs, factor)
}

//! Layer `l`'s fused single-pass attention over the rows of `r.brt` at `rtoff`, merged into `r.bxb`. Under `route_per_layer` each
//! route base is already the layer's; else the kernel steps a stream's slab to the layer. `window` is a sliding layer's span in
//! keys (0 = the whole context), `bsnk` the layer's sink logits (null = none).
def private encode_attn_d(t : Model; r : StepRes; enc : MetalComputeEncoder?; l, head_size, n_heads : int64;
                          window : uint; bsnk : MetalBuffer?; rtoff : uint64 = 0ul; route_per_layer : bool = false;
                          bct : MetalBuffer? = null; bcs : MetalBuffer? = null) {
    let blockc = kv_block_codec(r.kdt)
    let c = t.config
    let kvd = uint(layer_kv_dim(c, l))
    let lays = route_per_layer ? RouteLay() : kv_region_route_lay(t, r.kdt, l)
    //! the layer's own head class: `head_size` and the K/V row are its, so its heads a K/V head and its score scale follow
    let gd = qg_direct(c, r.kdt)
    var dka = SqAttnDArgs(lay = lays.lay, layr = lays.layr, ring = uint(kv_region_ring(t, l)), kstride = blockc ? kvd / 32u : kvd, nheads = uint(n_heads),
        kv_mul = uint(n_heads * head_size) / kvd, hs = uint(head_size),
        scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size)),
        qstride = gd ? uint(2l * n_heads * head_size) : uint(n_heads * head_size) + 2u * kvd, nsgs = uint(r.d_nsgs),
        window = window, softcap = c.attn_logit_softcap, qhs = gd ? uint(2l * head_size) : 0u,
        gated = gd && r.kdt != KVDtype.tq4 ? 1u : 0u)
    let all = r.d_all > 0l && attn_all_layer_ok(head_size, int64(dka.kv_mul), window, dka.ring)
    let tile = !all && r.d_tile > 0l && attn_tile_layer_ok(head_size, int64(dka.kv_mul), window, dka.ring)
    let pack = !all && !tile && r.d_pack > 0l && attn_tile_layer_ok(head_size, int64(dka.kv_mul), window, dka.ring, true)
    let tkeys = max(max(r.d_tile, r.d_pack), r.d_all)
    let kvh = n_heads / int64(dka.kv_mul)
    let gather = r.qsa_picked && layer_is_qsa(c, l)   //! an indexer layer past the dense rows: the rows' picks alone
    let entries = gather ? r.q_np : all || tile || pack ? attn_d_tile_pieces(r, all, pack, tkeys, kvh, int64(dka.kv_mul), n_heads) : r.d_nsgs
    if (gather) {
        var ga = SqAttnTileArgs(lay = lays.lay, layr = lays.layr, kstride = dka.kstride, nheads = uint(n_heads), kv_mul = dka.kv_mul, hs = uint(head_size),
            scale = dka.scale, qstride = dka.qstride, qhs = dka.qhs, gated = dka.gated, np = uint(r.q_np), lw = uint(r.q_lw),
            ratio = uint(c.indexer_ratio))
        metal_qsa_enc_gather(enc, r.kdt, gd ? r.bdn_qg : r.bqkv, 0ul, r.bqh, r.bpart, r.brt, rtoff, ga, r.bqlst, r.q_np, n_heads, kvh, r.nrows)
    } elif (all || tile || pack) {
        var tka = SqAttnTileArgs(lay = lays.lay, layr = lays.layr, kstride = dka.kstride, nheads = uint(n_heads), kv_mul = dka.kv_mul, hs = uint(head_size),
            scale = dka.scale, qstride = dka.qstride, keys = uint(tkeys), rows = uint(r.nrows), qhs = dka.qhs, gated = dka.gated,
            np = uint(entries))
        if (all) {
            let bq = gd ? r.bdn_qg : r.bqkv
            let rgroups = attn_all_rgroups(r.nrows, int64(dka.kv_mul))
            enc_attn_all_q_c(enc, bq, 0ul, r.bqh, tka, n_heads, rgroups * attn_all_rows_tg(int64(dka.kv_mul)))
            enc_attn_all(enc, r.kdt, bq, r.bpart, r.brt, rtoff, tka, r.bqh, entries, kvh, rgroups)
        } elif (pack) {
            enc_attn_tilepk16_c(enc, g_arena, g_arena, gd ? r.bdn_qg : r.bqkv, r.bpart, r.brt, rtoff, tka, entries,
                kvh * attn_tile_pack_chunks(r.nrows, int64(dka.kv_mul)))
        } else {
            enc_attn_tile16_c(enc, g_arena, g_arena, r.bqkv, r.bpart, r.brt, rtoff, tka, entries, n_heads / 8l, r.nrows)
        }
    } else {
        enc_attn_d(enc, r.kdt, gd ? r.bdn_qg : r.bqkv, r.bpart, r.brt, dka, r.d_nsgs, r.nrows, n_heads, rtoff)
    }
    let halves = attn_d_halves(head_size)   // the wide head's partials are two or four heads of 128 to the combine
    var cka = SqAttnCombDArgs(nchmax = uint(entries), nheads = uint(n_heads * halves), hs = uint(head_size / halves),
        hass = bsnk != null ? 1u : 0u, hdiv = uint(halves))
    if (bct != null) {
        enc_attncombd_xt_c(enc, r.bpart, r.bxb, 0ul, r.brt, rtoff, cka, bct, bcs, bsnk, n_heads * halves, r.nrows)
    } else {
        enc_attncombd_c(enc, r.bpart, r.bxb, 0ul, r.brt, rtoff, cka, bsnk, n_heads * halves, r.nrows)
    }
}

//! the attention combine writes the out projection's rows8 table: the step carries the tables, the combine's lanes are whole
//! 32-blocks of a head, and no pass stands between the combine and the projection (the rotated region's un-rotate, the gate)
def private attn_d_tables(t : Model; r : StepRes; head_size : int64) : bool {
    let c = t.config
    return (r.bxt != null && (head_size / attn_d_halves(head_size)) % 32l == 0l
        && r.kdt != KVDtype.tq4 && !(c.q_gated && !qg_direct(c, r.kdt)))
}

//! the single row's attention: past the single-form ceiling the fused single-pass form where it serves the model and the chunked pair elsewhere, else one dispatch
[unused_argument(l)]
def private attention_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; lsl, het : bool;
                             bsnk : MetalBuffer?; lkoff, lvoff : uint64; nchunks, head_size, n_heads : int64) {
    let c = t.config
    var r & = unsafe(*e.r)
    let cnt = uint(r.pos + 1l)
    // one kargs per shape; `kstride` is elements (f16/f32) or 32-blocks (q8_0/tq4)
    let kstride_l = het ? r.k_kstride_sw : r.k_kstride
    let kvm_u = het ? r.k_kvm_sw : r.k_kvm
    let scale_u = het ? r.k_scale_sw : r.k_scale
    let hs_u = het ? r.k_hs_sw : r.k_hs
    let hass_u = c.attn_sinks ? 1u : 0u
    let gd = qg_direct(c, r.kdt)
    let bq = gd ? r.bdn_qg : r.bqkv
    let qhs_u = gd ? 2u * hs_u : 0u
    let gated_u = gd && r.kdt != KVDtype.tq4 ? 1u : 0u   //! tq4 gates after its un-rotation
    if (r.attn_d) {
        encode_attn_d(t, r, enc, l, head_size, n_heads, lsl ? uint(c.sliding_window) : 0u, bsnk)
    } elif (r.chunked) {
        var pka = SqAttnPartArgs(cnt = cnt, kstride = kstride_l, nheads = uint(n_heads),
            kv_mul = kvm_u, hs = hs_u, scale = scale_u, nchunks = uint(nchunks),
            softcap = c.attn_logit_softcap, window = lsl ? uint(c.sliding_window) : 0u, qhs = qhs_u, gated = gated_u, ring = uint(kv_region_ring(t, l)))
        enc_attn_part(enc, r.kdt, g_arena, g_arena, lkoff, lvoff, bq, r.bpart, pka, n_heads * nchunks, head_size)
        var cka = SqAttnCombArgs(nch = uint(nchunks), nheads = uint(n_heads), hs = hs_u,
            chlo = lsl ? r.k_chlo : 0u, hass = hass_u)
        enc_attn_comb(enc, r.bpart, r.bxb, cka, n_heads, head_size, bsnk)
    } else {
        var ska = SqAttnArgs(cnt = cnt, kstride = kstride_l, nheads = uint(n_heads),
            kv_mul = kvm_u, hs = hs_u, scale = scale_u,
            softcap = c.attn_logit_softcap, hass = hass_u, qhs = qhs_u, gated = gated_u)
        enc_attn(enc, r.kdt, g_arena, g_arena, lkoff, lvoff, bq, r.bxb, ska, n_heads, head_size, bsnk)
    }
}

//! the single row's fused gate+up dot + silu/gelu epilogue — gemma geglu rides the act uniform; a per-32 pair takes the wide
//! form's fused stamp where it serves (`enc_b32_glu`)
def private w13_fused_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; hid_l : int64; u_hid_l : MetalBuffer?; geglu : bool; fg : MetalBuffer?) : bool {
    let f1 = fmt_at(t.w1_fmt, l)
    if (f1 != KqFmt.q8) {
        return enc_b32_glu(enc, t, f1, t.w1_offs[l], t.w3_offs[l], hid_l, t.config.dim, e.r.bxb, fg, e.r.u_dim, u_hid_l, geglu ? 1u : 0u)
    }
    let bw1 = blob_of(g_dev, t, t.w1_offs[l])
    enc_gemv_w13sw(enc, bw1.buf, bw1.boff, uint64((t.w3_offs[l] / 32l) * 34l),
        e.r.bxb, fg, e.r.u_dim, u_hid_l, t.config.dim, hid_l, geglu ? e.r.u_one32 : e.r.u_zero32)
    return true
}

//! the step's recurrent planes over its groups (`r.bdn_grp`): the single row's one, the batch's row a session, the verify's
//! group a stream
def private dn_stages_of(var r : StepRes; split : bool) : DnStages {
    return DnStages(qkv = r.bdn_qkv, cv = r.bdn_cv, b = r.bdn_b, g = r.dn_ba_rows ? r.bdn_b : r.bdn_g, o = r.bdn_o, z = r.bdn_z,
        grp = r.bdn_grp, ng = r.dn_ng, npmax = r.dn_npmax, rows = r.nrows, split = split, ba_rows = r.dn_ba_rows)
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#dn-group-stages")]
def private enc_dn_ba_f32(enc : MetalComputeEncoder?; t : Model; l : int64; bx, by : MetalBuffer?; nrows : int64) {
    let dim = t.config.dim
    let nvh = t.config.ssm_dt_rank
    let pb = uint64(dim * nvh * 4l)
    unsafe {
        var bw = upload_region_cat(addr < void? >(t.fblob[t.dn_betaf_off + l * dim * nvh]), pb,
            addr < void? >(t.fblob[t.dn_alphaf_off + l * dim * nvh]), pb)
        var ka = moe_router_args(2l * nvh, dim, nrows)
        enc_moe_router(enc, bw, bx, by, g_one, ka, 2l * nvh, nrows)
    }
}

//! the step's group table from the words in `w`, released with the step
def private dn_grp_take(var r : StepRes; ng, npmax : int64) {
    var tb = dn_grp_upload()
    r.bdn_grp = tb.buf
    r.bytes_dn_grp = tb.bytes
    r.dn_ng = ng
    r.dn_npmax = npmax
}

//! the single row's deltanet layer: projections -> conv+SiLU -> q/k L2 -> delta rule -> gated
//! out-norm -> out-proj; the state and history in place, or a chained step's into the region its group names to write
def private recurrent_single(var e : SingleLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; var dnli : int64&) {
    var r & = unsafe(*e.r)
    recurrent_layer(r, t, enc, l, dnli, true, r.dn_split)
}

//! the step's deltanet layer over its rows: the projections (the single row's GEMVs where `single`, else the rows sites), conv + SiLU,
//! q/k L2, the delta rule and the gated out-norm, the out projection; the state and history in place, or where a split step's group
//! names its region
def private recurrent_layer(var r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64; var dnli : int64&; single, split : bool) {
    if (g_skip != "gemv") {
        enc_dn_proj_rows(r, t, enc, l, single)
    }
    if (g_skip != "attn") {
        let d = dn_stages_of(r, split)
        if (metal_kq_fat_mode() >= 1 && d.npmax == 1l && !d.mid && t.config.ssm_d_state <= 128l) {   //! one row a group (the single row, the batch's rows): conv, scan and gate one dispatch
            enc_dn_step_one(enc, t, l, dnli, d)
        } else {
            enc_dn_front(enc, t, l, dnli, d)
            enc_dn_back(enc, t, l, dnli, d)
        }
    }
    if (g_skip != "gemv") {
        enc_dn_out_rows(r, t, enc, l, single)
    }
    dnli++
}

// ===== the hyper-connection seams of the single row (qwen4exp) =====

//! One mixer over the wide residual: normed streams -> down -> silu(lo / hc) -> up -> the sigmoid-gated
//! stream mean into `by`; the scatter logits of the site into `binj` (a null binj = the head mixer)
def private hc_mix_step(r : StepRes; t : Model; enc : MetalComputeEncoder?; norm_off, down_off, up_off, inject_off, site : int64; by, binj : MetalBuffer?) {
    hc_mix_rows(r, t, enc, r.bhc, norm_off, down_off, up_off, inject_off, site, by, binj)
}

//! a site's `n` x `d` plane over `nr` rows of `bx` into `by`: the single row's GEMV where `single`, else the rows GEMM site, its
//! rows8 table pair `bxt` / `bxs` where `bx`'s producer wrote one
def private site_rows(enc : MetalComputeEncoder?; t : Model; single : bool; fmt : KqFmt; off, n, d : int64; bx, by, u_d, u_n : MetalBuffer?; nr : int64;
                      bxt : MetalBuffer? = null; bxs : MetalBuffer? = null; bxh : MetalBuffer? = null; pair : bool = false) {
    if (single) {
        enc_site_gemv(enc, t, fmt, off, n, d, bx, by, u_d, u_n)
    } else {
        enc_batch_site(enc, t, rows_tier(nr), fmt, off, n, d, n, bx, by, u_d, u_n, u_n, 0l, false, bxh = bxh, bxt = bxt, bxs = bxs, pair = pair)
    }
}

//! the rms norm of `nr` rows of `bx` under the weight row `bw` into `by`: the one-row form where `single`
def private norm_rows(enc : MetalComputeEncoder?; single : bool; bx, bw, by, u_dim, u_eps : MetalBuffer?; nr : int64) {
    if (single) {
        enc_rms(enc, bx, 0ul, bw, by, u_dim, u_eps)
    } else {
        enc_rms_b(enc, bx, 0ul, bw, by, u_dim, u_eps, nr)
    }
}

//! Layer `l`'s router logits over the step's rows of `bx` into `r.bmoe_lg`, `ner` a row: the blob's f16 rows under an x rounded
//! to a half and the bias row `brb`, or - where the file quantizes the router (`router_kq`) - the rows in their own format
//! through its site, the experts' rows and the gate row one plane
def private enc_router_rows(r : StepRes; enc : MetalComputeEncoder?; t : Model; l : int64; bx, brb : MetalBuffer?; ner : int64) {
    let c = t.config
    if (router_kq(t)) {
        site_rows(enc, t, r.nrows == 1l, fmt_at(t.router_fmt, l), t.router_offs[l], ner, c.dim, bx, r.bmoe_lg, r.u_dim, r.u_moe_ner, r.nrows)
        return
    }
    let bw_rt = router_rows_of(g_dev, t, l)
    var rka = moe_router_args(ner, c.dim, r.nrows, 0l, c.moe_router_bias)
    rka.woff = bw_rt.woff
    enc_moe_router_half(enc, bw_rt.buf, bx, r.bmoe_lg, brb, rka, ner, r.nrows)
}

//! The mixer `site` over `bres`'s nrows wide rows, its planes in the site's tags: the fused pair at one row and its down at two (`hc_mixer_fused_fmt`),
//! the four eight-row dispatches at three to eight (`metal_hc_mix8_fmt`), else the staged chain over the tags' own forms
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-metal-forms"), arch(at="../ARCHITECTURE_GPU_MTP_DECODE_HC.md#metal-hc-fused-rows")]
def private hc_mix_rows(r : StepRes; t : Model; enc : MetalComputeEncoder?; bres : MetalBuffer?; norm_off, down_off, up_off, inject_off, site : int64;
                        by, binj : MetalBuffer?) {
    let c = t.config
    let hcd = hc_dim(c)
    let lr = c.hc_low_rank
    let nr = r.nrows
    let f = hc_site_fmts(t, site)
    let q8 = f.down == KqFmt.q8 && f.up == KqFmt.q8
    let fused = (nr <= max(1l, int64(g_env_metal.hc_fused_rows)) && hc_mixer_fused_fmt(f.down) && hc_mixer_fused_fmt(f.up) && hc_mixer_fused_serves(c)
        && (q8 || g_env_metal.hc_fused_aff))   //! the norm in the down's prologue, silu(lo / hc) in the up's x read, the gated mean in its landing
    unsafe {
        var bw_n = upload_region(addr < void? >(t.fblob[norm_off]), uint64(hcd * 4l))
        if (!fused && metal_hc_mix8_fmt(f.down, c.dim, lr) && metal_hc_mix8_fmt(f.up, c.dim, lr) && metal_hc_mix8_serves(c.dim, c.hc_count, lr, nr, binj != null)) {
            if (g_skip != "gemv") {
                var bw_i8 = upload_region(addr < void? >(t.fblob[inject_off]), uint64(c.hc_count * hcd * 4l))
                pf_enc_hc_mix8(enc, t, bres, bw_n, bw_i8, down_off, up_off, by, binj, nr, f.down, f.up)
            }
            return
        }
        if (g_skip != "ew" && !fused) {
            enc_hc_norm(enc, bres, r.bhc_xn, bw_n, hc_norm_args(c), nr * c.hc_count)
        }
        if (g_skip != "gemv") {
            var bw_i : MetalBuffer?
            if (binj != null) {
                bw_i = upload_region(addr < void? >(t.fblob[inject_off]), uint64(c.hc_count * hcd * 4l))
            }
            if (fused && binj != null) {   //! the inject rows ride the down's dispatch
                enc_q8_gemv_hc_norm(enc, t, down_off, lr, bres, bw_n, r.bhc_xn, r.bhc_lo, r.u_hcd, r.u_lr, bw_i, binj, true, f.down, nr)
            } elif (fused) {
                enc_q8_gemv_hc_norm(enc, t, down_off, lr, bres, bw_n, r.bhc_xn, r.bhc_lo, r.u_hcd, r.u_lr, g_one, g_one, false, f.down, nr)
            } else {
                if (binj != null) {
                    var ika = moe_router_args(c.hc_count, hcd, nr)
                    enc_moe_router(enc, bw_i, r.bhc_xn, binj, g_one, ika, c.hc_count, nr)
                }
                site_rows(enc, t, nr == 1l, f.down, down_off, lr, hcd, r.bhc_xn, r.bhc_lo, r.u_hcd, r.u_lr, nr)
            }
        }
        let fused_up = fused && nr <= max(1l, int64(g_env_metal.hc_fused_up_rows))   //! past it the rows' own up form reads the planes once for the rows
        if (g_skip != "ew" && !fused_up) {
            enc_hc_lo(enc, r.bhc_lo, 0ul, r.u_lr_tot, r.u_hc, nr * lr)
        }
        if (g_skip != "gemv") {
            if (fused_up) {
                enc_q8_gemv_lo(enc, t, up_off, hcd, c.dim, r.bhc_lo, r.bhc_xn, by, r.u_lr, r.u_hcd, r.u_hc, f.up, nr)
            } else {
                site_rows(enc, t, nr == 1l, f.up, up_off, hcd, lr, r.bhc_lo, r.bhc_gate, r.u_lr, r.u_hcd, nr)
            }
        }
        if (g_skip != "ew" && !fused_up) {
            enc_hc_mix(enc, r.bhc_xn, r.bhc_gate, by, hc_mix_args(c, nr), nr * c.dim)
        }
    }
}

//! Layer l's mixer at its attention (ffn = false) or ffn site - the CPU path's mix_decode
def private hc_mix_site(r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64; ffn : bool; by, binj : MetalBuffer?) {
    let site = l * 2l + (ffn ? 1l : 0l)
    let hcd = hc_dim(t.config)
    hc_mix_step(r, t, enc, t.hc_norm_off + site * hcd, t.hc_down_offs[site], t.hc_up_offs[site],
        t.hc_inject_off + site * hcd * t.config.hc_count, site, by, binj)
}

//! A block's output scattered into the streams under the site's logits
def private hc_combine_step(r : StepRes; t : Model; enc : MetalComputeEncoder?; bout, binj : MetalBuffer?) {
    if (g_skip != "ew") {
        enc_hc_combine(enc, r.bhc, bout, binj, hc_comb_args(t.config, r.nrows), r.nrows * hc_dim(t.config))
    }
}

//! The draft head's prelude over nrows wide carries in `bhc_carry`: per stream, [enorm(embed) ; hnorm_ch(h_ch)]
//! projects to the draft's wide residual stream - hc rows of one eh_proj GEMM per position land in bhc.
//! `embed` holds the rows' raw embed rows; the normed embed rows pass through bh12
def private hc_draft_prelude(t : Model; var r : StepRes; enc : MetalComputeEncoder?; embed : MetalBuffer?; nr : int64) {
    let c = t.config
    let dim = c.dim
    let nh = c.hc_count
    let rowb = uint64(dim * 4l)
    unsafe {
        var bw_en = upload_region(addr < void? >(t.fblob[t.mtp_enorm_off]), rowb)
        enc_rms_b(enc, embed, 0ul, bw_en, r.bh12, r.u_dim, r.u_eps, nr)
        var bw_hn = upload_region(addr < void? >(t.fblob[t.mtp_hnorm_off]), r.bytes_hcd)
        enc_hc_norm(enc, r.bhc_carry, r.bhc_xn, bw_hn, hc_norm_args(c), nr * nh)
        enc_cat2(enc, r.bhc_cat, r.bh12, r.bhc_xn, cat2_args(dim, nr * nh, nh), nr * nh * dim)
        enc_batch_site(enc, t, rows_tier(nr * nh), t.mtp_ehproj_fmt, t.mtp_ehproj_off, dim, 2l * dim, dim,
            r.bhc_cat, r.bhc, r.u_dim2, r.u_dim, r.u_dim, 0l, false)
    }
}

//! The device gather binds the n-gram table whole, so the image - the table among its planes - then stands on the device entire:
//! it serves where an image of `image_bytes` leaves a quarter of the device's working set of `working_set` bytes for what a
//! serving model binds past its image - the K/V region, a prefill window's scratch, a drafter
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#ngram-device-gather")]
def metal_ngram_dev_fits(image_bytes, working_set : uint64) : bool => image_bytes <= working_set / 4ul * 3ul

//! the n-gram heads gather on the device: the table a plane of the mapped image - wrapped in place, where a table the model owns
//! would be copied - in a form the kernel decodes, a head's row whole 32-groups, the image inside the device's working set;
//! "" where they do, else why the host gathers. Non-private: test_qwen4exp.das pins the host word's answer
def metal_ngram_dev_why(t : Model) : string {
    return "DASLLAMA_METAL_NGRAM_DEV=0" if (!g_env_metal.ngram_dev)
    return "the n-gram table's home is the host (ngram_table, DASLLAMA_GPU_NGRAM=0)" if (ngram_table_home() == NGRAM_TABLE_HOST)
    return "the gather kernel did not compile" if (g_pso_ngram_gather == null)
    return "the table is in no form the kernel decodes (IQ4_NL blocks, the sharded affine table)" if (
        t.ngram_type != GGML_TYPE_IQ4_NL && t.ngram_type != GGML_TYPE_NGRAM_A4G32)
    return "a head's row of {t.config.ple_head_dim} is not whole 32-groups" if (t.config.ple_head_dim % 32l != 0l)
    return "the table is no plane of a mapped image" if (t.image_map == null || empty(t.ngram_tab))
    return "the table's plane starts off a page" if ((intptr(unsafe(addr(t.ngram_tab[0]))) & 16383ul) != 0ul)
    return metal_ngram_dev_ws_why(t.image_bytes, metal_device_recommended_max_working_set_size(g_dev))
}

//! "" where an image of `image_bytes` fits the device gather on a working set of `working_set` bytes
//! (`metal_ngram_dev_fits`), else why it does not
def metal_ngram_dev_ws_why(image_bytes, working_set : uint64) : string {
    return "" if (metal_ngram_dev_fits(image_bytes, working_set))
    return "the image's {int64(image_bytes >> 20ul)} MB with the table bound pass three quarters of the device's working set of {int64(working_set >> 20ul)} MB, and DASLLAMA_METAL_NGRAM_DEV does not force it past"
}

def private ngram_dev_ok(t : Model) : bool {
    if (verdict_stale(g_ngram_verdict, t, 0)) {
        ngram_dev_say(t)
    }
    return g_ngram_verdict.ok
}

[cold_path]
def private ngram_dev_say(t : Model) {
    let why = metal_ngram_dev_why(t)
    verdict_keep(g_ngram_verdict, t, 0, empty(why))
    to_log(LOG_INFO, "dasLLAMA metal decode: the n-gram heads are gathered {g_ngram_verdict.ok ? "on the device" : "on the host - " + why}\n")
}

//! a step's device-gather buffers for `rows` rows: the heads the kernel writes - a tracked buffer - and beside them its input,
//! the meta words poked
def private ngram_gather_acquire(t : Model; rows : int64; bytes_in : uint64) : tuple<emb : MetalBuffer?; ids : MetalBuffer?; bytes_ids : uint64; ids_off : uint64> {
    let c = t.config
    let bytes_ids = ngram_ids_bytes(c, rows)
    var ids = pool_acquire_untracked(g_upool, g_dev, bytes_ids)
    ngram_meta_poke(t, ids)
    return (emb = pool_acquire(g_pool, g_dev, uint64(rows) * bytes_in), ids = ids, bytes_ids = bytes_ids, ids_off = uint64(ngram_meta_words(c) * 8l))
}

//! the device gather's meta words: the multipliers, then the heads' row counts, then their first rows
def private ngram_meta_words(c : Config) : int64 => c.ple_ngram_size + 2l * ple_n_heads(c)

//! the bytes of a step's gather input: the meta words, then `rows` contexts of ngram_size ids
def private ngram_ids_bytes(c : Config; rows : int64) : uint64 => uint64(ngram_meta_words(c) * 8l + rows * c.ple_ngram_size * 4l)

def private ngram_meta_poke(t : Model; buf : MetalBuffer?) {
    let c = t.config
    let heads = ple_n_heads(c)
    unsafe {
        var mp = reinterpret<uint64?>(metal_buffer_contents(buf))
        for (i in range64(c.ple_ngram_size)) {
            mp[i] = t.ple_mult[i]
        }
        for (h in range64(heads)) {
            mp[c.ple_ngram_size + h] = uint64(t.ple_head_vocab[h])
            mp[c.ple_ngram_size + heads + h] = uint64(t.ple_head_off[h])
        }
    }
}

//! row `row`'s context `ctx` - its ids oldest first, a negative one a slot with no token - into a gather input whose ids begin
//! `ioff` bytes in
def private ngram_ctx_poke(buf : MetalBuffer?; ioff : uint64; row : int64; ctx : array<int64>) {
    let n = long_length(ctx)
    unsafe {
        var ip = reinterpret<uint?>(reinterpret<uint8?>(metal_buffer_contents(buf)) + ioff)
        for (k in range64(n)) {
            ip[row * n + k] = ctx[k] < 0l ? NGRAM_ID_NONE : uint(ctx[k])
        }
    }
}

//! the contexts of `nrows` consecutive tokens of one stream, from row `row0`: row p's is the stream's ids p to p + |window|, the
//! stream `window` then `tokens`
def private ngram_rows_poke(buf : MetalBuffer?; ioff : uint64; row0 : int64; window, tokens : array<int64>; nrows : int64) {
    let nw = long_length(window)
    let n = nw + 1l
    unsafe {
        var ip = reinterpret<uint?>(reinterpret<uint8?>(metal_buffer_contents(buf)) + ioff)
        for (p in range64(nrows)) {
            for (k in range64(n)) {
                let j = p + k
                let id = j < nw ? window[j] : tokens[j - nw]
                ip[(row0 + p) * n + k] = id < 0l ? NGRAM_ID_NONE : uint(id)
            }
        }
    }
}

//! The n-gram side input before layer ple_layer's attention mixer: the heads' gather where the device does it, their key/value
//! projections, then the gate, ring write, dilated conv and residual add - the prefill window's (`enc_ple_side_rows`); the projections
//! stay the step's GEMVs where the window has its GEMM, a shape split. A single row writes its own ring, a verify's rows each stream's
def private ple_side_step(r : StepRes; t : Model; enc : MetalComputeEncoder?) {
    let c = t.config
    let hcd = hc_dim(c)
    let ind = ple_in_dim(c)
    let nr = r.nrows
    let pf = ple_kv_fmts(t)
    if (r.ple_gather_dev) {
        var pa = NgramGatherArgs(nsize = uint(c.ple_ngram_size), nhost = uint(r.ple_nhost), per = uint(c.ple_heads_per_ngram),
            heads = uint(ple_n_heads(c)), hd = uint(c.ple_head_dim), eos = uint(c.ple_eos_token),
            form = t.ngram_type == GGML_TYPE_NGRAM_A4G32 ? NGRAM_FORM_A4G32 : NGRAM_FORM_IQ4NL, shard_rows = uint(t.ngram_shard_rows))
        var btab = plane_buffer(g_dev, unsafe(addr<void?>(t.ngram_tab[0])), uint64(long_length(t.ngram_tab)), true)
        enc_ngram_gather_c(enc, r.bple_ids, r.ple_ids_off, r.bple_ids, 0ul, btab, r.bple_emb, 0ul, pa, r.ple_nhost > 0l ? r.bple_tok : r.bple_ids, 0ul,
            (c.ple_head_dim + 63l) / 64l, nr * ple_n_heads(c))   //! a head's last threadgroup may be part live
    }
    if (g_skip != "gemv") {
        if (nr == 1l) {
            enc_site_gemv(enc, t, pf.key, t.ple_key_off, hcd, ind, r.bple_emb, r.bple_key, r.u_ple_in, r.u_hcd)
            enc_site_gemv(enc, t, pf.val, t.ple_val_off, c.dim, ind, r.bple_emb, r.bple_val, r.u_ple_in, r.u_dim)
        } else {
            enc_batch_site(enc, t, rows_tier(nr), pf.key, t.ple_key_off, hcd, ind, hcd, r.bple_emb, r.bple_key, r.u_ple_in, r.u_hcd, r.u_hcd, 0l, false)
            enc_batch_site(enc, t, rows_tier(nr), pf.val, t.ple_val_off, c.dim, ind, c.dim, r.bple_emb, r.bple_val, r.u_ple_in, r.u_dim, r.u_dim, 0l, false)
        }
    }
    if (g_skip != "ew") {
        if (nr == 1l) {
            enc_ple_side_rows(enc, t, r.bhc, 0ul, r.bple_key, 0ul, r.bple_val, 0ul, r.bple_gated, 0ul, r.bdn_state, r.ple_ring_base,
                r.bdn_state, r.ple_ring_base, r.chain_pos, 1l, false)
        } elif (r.batch_rows) {   // one row a session: each writes its own region's ring in place, as the single row does
            for (i in range64(nr)) {
                let rb = uint64(i) * r.bytes_hcd
                let pos_i = route_row_cnt(g_b_rte, i) - 1l   // the route table's cnt is the row's position + 1
                enc_ple_side_rows(enc, t, r.bhc, rb, r.bple_key, rb, r.bple_val, uint64(i) * uint64(c.dim * 4l), r.bple_gated, rb,
                    dn_pool_buffer(), g_b_ple_bases[i], dn_pool_buffer(), g_b_ple_bases[i], pos_i, 1l, false)
            }
        } else {
            for (g in g_v_groups) {   // the panel form: slot p aliases row p-1's oldest tap, so no row lands in the ring before every conv read (commit_ple_rows)
                let rb = uint64(g.row0) * r.bytes_hcd
                enc_ple_side_rows(enc, t, r.bhc, rb, r.bple_key, rb, r.bple_val, uint64(g.row0) * uint64(c.dim * 4l), r.bple_gated, rb,
                    r.bple_cin, rb, dn_pool_buffer(), g.ple_base, g.pos, g.nr, true)
            }
        }
    }
}

def private mtp_ple_rows_gather(t : Model; var s : Session; nr, pos : int64) {
    mtp_ple_window_snapshot(s)
    forward_prefill_alloc(t, s, nr, pos)
    invoke(t.blocks.pre_stack_prefill, t, s, s.mtp_vbatch, nr, pos)
    mtp_ple_window_restore(s)
}

//! The round committed `n` rows of `mtp_vbatch` at `pos`: the window advances over them the way the
//! CPU prefill's pre-stack hook advances it (the gather it repeats is a handful of table rows)
def private mtp_ple_window_commit(t : Model; var s : Session; n, pos : int64) {
    forward_prefill_alloc(t, s, n, pos)
    invoke(t.blocks.pre_stack_prefill, t, s, s.mtp_vbatch, n, pos)
}

//! group `gi`'s first `n` rows' conv inputs into its ring on `enc`, row p at slot (pos + p) % rows
def private enc_commit_ple_rows(t : Model; r : StepRes; enc : MetalComputeEncoder?; gi, n : int64) {
    let c = t.config
    let hcd = hc_dim(c)
    let rows = ple_hist_rows(c)
    let g = g_v_groups[gi]
    for (p in range64(n)) {
        enc_copy_row(enc, r.bple_cin, uint64(g.row0 + p) * r.bytes_hcd, dn_pool_buffer(), g.ple_base + uint64(((g.pos + p) % rows) * hcd * 4l), r.u_hcd, hcd)
    }
}

//! group `gi`'s n-gram conv ring saved before the verify's rows land in it (`save`), or put back from the save, on `enc`: a
//! group a ring's width of the save
def private enc_ple_ring_copy(enc : MetalComputeEncoder?; save : bool; gi : int64 = 0l) {
    let g = g_v_groups[gi]
    let n = g.ple_hist
    let so = uint64(gi * n * 4l)
    if (save) {
        enc_copy_row(enc, dn_pool_buffer(), g.ple_base, g_v_ring_save, so, g_v_ring_u, n)
    } else {
        enc_copy_row(enc, g_v_ring_save, so, dn_pool_buffer(), g.ple_base, g_v_ring_u, n)
    }
}

//! A group's accepted rows' conv inputs land in its ring after the walk - row p at slot (pos + p) % rows -
//! so a rejected row never clobbers a slot a later conv reads
def private commit_ple_rows(t : Model; var r : StepRes; gi, n : int64) {
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    enc_commit_ple_rows(t, r, enc, gi, n)
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    metal_release(cb)
}

[ |> template_struct_instance]
struct template LayerEncT {
    r : StepRes?                          // the step's state - the stamp's driver owns it
    @template_constant SINGLE : bool = false   // the single row alone serves the fused QKV form
    @template_call site = @@site_single
    @template_call ple = @@ple_single
    @template_call total = @@total_single
    @template_call residual = @@residual_single
    @template_call rms = @@rms_single
    @template_call add = @@add_single
    @template_call moe_args = @@moe_args_single
    @template_call rope_store = @@rope_store_single
    @template_call attention = @@attention_single
    @template_call recurrent = @@recurrent_single
    @template_call w13_fused = @@w13_fused_single
    @template_call panels = @@panels_single
    @template_call moe_g4_step = @@moe_g4_step_single

    //! one layer's dispatch chain; the phases are hz-barrier coupled
    def encode(t : Model; enc : MetalComputeEncoder?; l : int64; var dnli : int64&) {   // nolint:STYLE037,STYLE038 — one layer's dispatch chain
        let c = t.config
        let dim = c.dim
        let n_heads = c.n_heads
        let hid_l = layer_hidden(t, l)   // per-layer (MatFormer E-series)
        let u_hid_l = (r.u_hidden2 == null || hid_l == r.hid0) ? r.u_hidden : r.u_hidden2
        let pos = r.chain_pos
        let cap = r.cap
        let f16v = r.kdt == KVDtype.f16
        let scalar_kv = r.kdt == KVDtype.f16 || r.kdt == KVDtype.f32   // block codecs take their own kernels
        let geglu = c.ffn_act != FfnAct.silu     // gemma: gelu gate — the swiglu-fused forms stand down
        let nchunks = (pos + r.nrows + ATTN_CHUNK_ROWS - 1l) / ATTN_CHUNK_ROWS
        unsafe {
            let recr = layer_is_recurrent(c, l)
            if (r.hc) {   // the hyper-connection chain: the side input (at its layer) and the attention site's mixer open the layer into bxb
                if (r.png && l == c.ple_layer) {
                    ple_side_step(*r, t, enc)
                }
                hc_mix_site(*r, t, enc, l, false, r.bxb, r.bhc_inj_a)
            }
            // attention: fused QKV GEMV -> single-query attention -> out-proj -> fused add+norm; K-quant sites (mixed PER TENSOR formats) split into per-tensor plane GEMVs
            let fq = fmt_at(t.wq_fmt, l)
            let fk = fmt_at(t.wk_fmt, l)
            let fv = fmt_at(t.wv_fmt, l)
            let qkv_q8 = fq == KqFmt.q8 && fk == KqFmt.q8 && fv == KqFmt.q8
            // sliding layers: the swa rope row + the window/chlo binds below; hetero models (gemma4) also swap the whole class geometry
            let lsl = layer_is_sliding(c, l)
            let het = r.hetero && lsl
            var bcos_l = lsl && r.bcos_swa != null ? r.bcos_swa : r.bcos
            var bsin_l = lsl && r.bsin_swa != null ? r.bsin_swa : r.bsin
            let head_size = layer_head_size(c, l)
            let kv_dim = layer_kv_dim(c, l)
            let qd = n_heads * head_size
            let qkvd = qd + 2l * kv_dim
            let rowb = kv_row_bytes(r.kdt, kv_dim)
            let lkoff = r.koff + uint64(kv_region_lbase(t, r.kdt, cap, l))
            let lvoff = r.voff + uint64(kv_region_lbase(t, r.kdt, cap, l))
            var u_hs_l = het ? r.u_hs_sw : r.u_hs
            var u_kvd_l = het ? r.u_kvd_sw : r.u_kvd
            var u_qd_l = het ? r.u_qd_sw : r.u_qd
            var u_qkvd_l = het ? r.u_qkvd_sw : r.u_qkvd
            // the same per-layer selection on the kargs scalars, chosen ONCE beside the buffer twins
            let k_hs_l = het ? r.k_hs_sw : r.k_hs
            let k_qd_l = het ? r.k_qd_sw : r.k_qd
            let k_qkvd_l = het ? r.k_qkvd_sw : r.k_qkvd
            let k_voffe_l = het ? r.k_voffe_sw : r.k_voffe
            // E-series shared-KV layer: Q-only — lkoff/lvoff alias the source slab via kv_row_prefix
            let kvsh = kv_shared_layer(t, l)
            // qk_norm needs the head-wide prepass between GEMV and rope — the fused form stands down (hetero too: its row map bakes one class geometry); q_gated packs [q|gate] (deint first)
            let fused_qkv = SINGLE && scalar_kv && qkv_q8 && !c.qk_norm && !r.hetero && !c.q_gated && !kvsh && !r.fat   //! the fat chain's q, k and v ride its normed dispatch: the rope and store stay their own stage
            if (recr) {
                recurrent(self, t, enc, l, dnli)
            }
            // the [bq | bk | bv] bias plane matches the fused QKV index space, added pre-rope; no bias -> the qkv buffer dummy-binds the slot
            var bbias = r.bqkv
            if (c.attn_qkv_bias) {
                bbias = upload_region_cat(
                    addr < void? >(t.bq[l * qd]), uint64(qd * 4l),
                    addr < void? >(t.bk[l * kv_dim]), uint64(kv_dim * 4l),
                    addr < void? >(t.bv[l * kv_dim]), uint64(kv_dim * 4l))
            }
            if (!recr && r.fat) {   //! the fat chain: q, k and v one dispatch over bx normed in its prologue
                var segs : KqFatSeg[3]
                segs[0] = kq_fat_seg(t, fq, t.wq_offs[l], c.q_gated ? 2l * qd : qd, 0l, c.q_gated ? 2l * qd : qkvd)
                segs[1] = kq_fat_seg(t, fk, t.wk_offs[l], kv_dim, qd, qkvd)
                segs[2] = kq_fat_seg(t, fv, t.wv_offs[l], kv_dim, qd + kv_dim, qkvd)
                enc_fat_norm_site(enc, segs, r.bx, dim, norm_row(t, t.rms_att_off + l * dim), c.norm_eps,
                    c.q_gated ? r.bdn_qg : r.bqkv, r.bqkv, r.bqkv, r.nrows)
                if (c.q_gated && !qg_direct(c, r.kdt)) {
                    enc_dn_deint(enc, r.bdn_qg, r.bqkv, r.bdn_gate, DnDeintArgs(hs = k_hs_l, qd = k_qd_l, qs = uint(qkvd)), qd, r.nrows)
                }
            } elif (!recr && g_skip != "gemv" && g_skip != "qkv") {   // qkv knockout: the attention input GEMVs only
                if (fused_qkv && t.wv_offs[l] >= 0l) {
                    // one dispatch over all three segments — the kernel binds each tensor's blob slice separately (kind-major layout keeps q/k/v apart)
                    let bwq_ = blob_of(g_dev, t, t.wq_offs[l])
                    var fka = Q8QkvRsArgs(ndim = r.k_dim, qd = r.k_qd, kvd = r.k_kvd,
                        hs = r.k_hs, neox = r.k_neox, has_bias = r.k_hasb)
                    enc_gemv_qkv_rs(enc, f16v, bwq_.buf, bwq_.boff,
                        uint64((t.wk_offs[l] / 32l) * 34l), uint64((t.wv_offs[l] / 32l) * 34l),
                        r.bxb, r.bqkv, g_arena, g_arena,
                        lkoff + uint64(kv_region_row_at(t, r.kdt, l, pos)), lvoff + uint64(kv_region_row_at(t, r.kdt, l, pos)),
                        bcos_l, bsin_l, bbias, fka, qkvd)
                } else {
                    if (c.q_gated) {
                        // 2x-wide packed [q|gate] projection; deinterleaved into the qkv q segment + gate rows only off the direct rail
                        site(self, t, enc, SiteKind.qkv, fq, t.wq_offs[l], 2l * qd, dim, 2l * qd, r.bxb, r.bdn_qg, r.u_dim, r.u_dn_qd2, r.u_dn_qd2, 0l)
                        if (!qg_direct(c, r.kdt)) {
                            enc_dn_deint(enc, r.bdn_qg, r.bqkv, r.bdn_gate,
                                DnDeintArgs(hs = k_hs_l, qd = k_qd_l, qs = uint(qkvd)), qd, r.nrows)
                        }
                    } else {
                        site(self, t, enc, SiteKind.qkv, fq, t.wq_offs[l], qd, dim, qkvd, r.bxb, r.bqkv, r.u_dim, u_qd_l, u_qkvd_l, 0l)
                    }
                    if (!kvsh) {
                        site(self, t, enc, SiteKind.qkv, fk, t.wk_offs[l], kv_dim, dim, qkvd, r.bxb, r.bqkv, r.u_dim, u_kvd_l, u_qkvd_l, qd)
                        if (t.wv_offs[l] >= 0l) {
                            site(self, t, enc, SiteKind.qkv, fv, t.wv_offs[l], kv_dim, dim, qkvd, r.bxb, r.bqkv, r.u_dim, u_kvd_l, u_qkvd_l, qd + kv_dim)
                        }
                    }
                }
            }
            if (!recr && !kvsh && g_skip != "ew" && (t.wv_offs[l] < 0l || c.v_norm)) {
                // gemma4 V: no-wv layers fill the v segment from the PRE-norm/PRE-rope K projection (the CPU mm_qkv order, BEFORE qk_norm touches k); with v_norm the copy FUSES into the ones-RMS
                if (t.wv_offs[l] < 0l && !c.v_norm) {
                    for (i in range64(r.nrows)) {
                        enc_copy_row(enc, r.bqkv, uint64((i * qkvd + qd) * 4l), r.bqkv, uint64((i * qkvd + qd + kv_dim) * 4l), u_kvd_l, kv_dim)
                    }
                }
                if (c.v_norm && !qkn_fused(c, r.kdt) && !c.qk_norm) {   //! with q/k norm the V arms ride the q/k norm's dispatch below
                    // MAX-width upload: the region cache is address-keyed and both classes read this one plane — a narrower first upload starved the hs-512 class (Metal OOB reads are ZEROS)
                    var bones = upload_region(addr < void? >(t.fblob[t.rms_ones_off]), uint64(max_head_size(c) * 4l))
                    var vka = qk_norm_args(0u, uint(kv_dim / head_size), k_hs_l, k_qkvd_l, t.wv_offs[l] < 0l ? k_qd_l : k_voffe_l, k_voffe_l, 0u, r.k_eps)
                    enc_qk_norm(enc, r.bqkv, r.bqkv, bones, vka, kv_dim / head_size, r.nrows)
                }
            }
            if (!recr && c.qk_norm && g_skip != "ew" && !qkn_fused(c, r.kdt)) {
                var bqkw = upload_region_cat(
                    addr < void? >(t.fblob[t.rms_q_offs[l]]), uint64(head_size * 4l),
                    addr < void? >(t.fblob[t.rms_k_offs[l]]), uint64(head_size * 4l))
                let nkn = kvsh ? 0l : kv_dim / head_size
                var qka = qk_norm_args(r.k_nh, uint(nkn), k_hs_l, k_qkvd_l, k_qd_l, k_qd_l, k_hs_l, r.k_eps)
                var bqn = r.bqkv
                if (qg_direct(c, r.kdt)) {   //! the q heads norm in their [q | gate] rows
                    bqn = r.bdn_qg
                    qka.qstride = uint(2l * qd)
                    qka.qbase = 0u
                    qka.qhs = 2u * k_hs_l
                }
                var nvn = 0l
                if (c.v_norm && !kvsh) {   //! V off the pre-norm K (no v plane) or normed in place, weightless: the same dispatch
                    let nowv = t.wv_offs[l] < 0l
                    qka.vfk = nowv ? 1u : 0u
                    qka.vnorm = nowv ? 0u : 1u
                    qka.vbase = k_voffe_l
                    nvn = nowv ? 0l : nkn
                }
                enc_qk_norm(enc, bqn, r.bqkv, bqkw, qka, n_heads + nkn + nvn, r.nrows)
            }
            if (!recr && g_skip != "ew" && !fused_qkv) {
                rope_store(self, t, enc, l, het, kvsh, bbias, bcos_l, bsin_l, lkoff, lvoff, rowb, qd, kv_dim, head_size, n_heads)
            }
            if (r.qsa && layer_is_qsa(c, l)) {
                encode_qsa(t, *r, enc, l, pos)
            }
            if (!recr && g_skip != "attn") {
                // sliding only surfaces chunked (the gate pins window >= 128 >= the single-form ceiling)
                var bsnk : MetalBuffer?   // null = the enc defaults bind the identity
                if (c.attn_sinks) {
                    bsnk = upload_region(addr < void? >(t.fblob[t.sinks_off + l * n_heads]), uint64(n_heads * 4l))
                }
                r.xh_ok = false   //! the attention output lands in bxb with no twin
                attention(self, t, enc, l, lsl, het, bsnk, lkoff, lvoff, nchunks, head_size, n_heads)
                if (r.kdt == KVDtype.tq4) {
                    // the attention out is rotated-basis per head — un-rotate before the wo projection, a gated head's gate after it
                    let gd = qg_direct(c, r.kdt)
                    enc_fwht_unsign(enc, r.bxb, u_hs_l, u_qd_l, n_heads, r.nrows, head_size, gd ? r.bdn_qg : null, gd ? r.u_dn_qd2 : null)
                }
            }
            if (!recr && c.q_gated && !qg_direct(c, r.kdt) && g_skip != "ew") {
                // gated-attention epilogue: out ⊙ σ(gate) between the attention output and wo (the CPU order)
                let tq = total(self, u_qd_l, qd)
                enc_sigmul(enc, r.bxb, 0ul, r.bdn_gate, 0ul, tq.b, tq.n)
            }
            var scattered = recr && SINGLE && hc_dn_out_scatters(*r, t, l)   //! the block output already in the streams (the out projection's epilogue)
            if (!recr && r.fat) {   //! the fat chain: wo adds onto the residual stream in its epilogue
                enc_fat_out(*r, t, enc, fmt_at(t.wo_fmt, l), t.wo_offs[l], qd, r.bxb)
            } elif (!recr && SINGLE && r.hc && !c.attn_out_bias && hc_gemv_scatter_serves(fmt_at(t.wo_fmt, l), qd)) {
                if (g_skip != "gemv" && g_skip != "wo") {
                    enc_q8_gemv_scatter(enc, t, t.wo_offs[l], dim, r.bxb, r.bhc, r.bhc_inj_a, u_qd_l, r.u_dim)
                }
                scattered = true
            } elif (!recr && g_skip != "gemv" && g_skip != "wo") {   // recurrent layers have no wo — ssm_out (already in bxb2) is their out projection
                site(self, t, enc, SiteKind.wo, fmt_at(t.wo_fmt, l), t.wo_offs[l], dim, qd, dim, r.bxb, r.bxb2, u_qd_l, r.u_dim, r.u_dim, 0l)
                if (c.attn_out_bias) {
                    var bwo_b = upload_region(addr < void? >(t.bo[l * dim]), uint64(dim * 4l))
                    //! the one bias row onto every row of the step: the element-wise add reads its partner a float a float
                    tw_bias(enc, r.bxb2, bwo_b, GkBiasActArgs(d = uint(dim), nelem = uint(r.nrows * dim), boff = 0u, act = BIAS_ACT_NONE))
                }
            }
            r.xt_att = false   //! the combine's table was the out projection's alone: bxb holds other rows from here
            // ffn: [post-attn norm ->] fused add+norm -> W1|W3 -> swiglu/geglu -> W2 [-> post-ffn norm] -> fused add + next attn norm (pre_post_norm norms IN PLACE — the CPU order)
            if (r.hc) {   // the attention output scatters into the streams; the ffn site's mixer makes the next block input
                if (!scattered) {
                    hc_combine_step(*r, t, enc, r.bxb2, r.bhc_inj_a)
                }
                hc_mix_site(*r, t, enc, l, true, r.bxb, r.bhc_inj_f)
            } elif (g_skip != "ew" && !r.fat) {   //! the attention branch under its post norm (the sandwich), the add, the FFN norm: one step; the fat chain added in wo's epilogue and norms in the FFN's prologue
                residual(self, t, enc, r.bx, r.bxb2, r.bxb, seam(c.pre_post_norm ? t.rms_post_att_off + l * dim : -1l, t.rms_ffn_off + l * dim))
            }
            let moe_with_dense = r.moe && c.moe_dense_shexp
            let g4_step = moe_with_dense && moe_g4_step_serves(t, l, r.ple || r.hc)
            let knfe = r.moe ? c.n_expert_used * c.n_ff_exp : 0l
            var pan = panels(self, moe_with_dense, hid_l, knfe)
            if (r.moe) {
                encode_moe(t, enc, l, pan, moe_with_dense, g4_step, knfe)
            }
            if (!r.moe || moe_with_dense) {
                dense_ffn(t, enc, l, pan, moe_with_dense, geglu, hid_l, u_hid_l)
            }
            if (g4_step) {   //! the routed sum, both branches' norms, the residual and the next norm: one step
                moe_g4_step(self, t, enc, l)
                capture_block_rows(t, enc, l)
                return
            }
            if (moe_with_dense && g_skip != "ew") {
                                var bw_post_dense = upload_region(addr < void? >(t.fblob[t.rms_post_ffn1_off + l * dim]), uint64(dim * 4l))
                rms(self, enc, r.bxb, 0ul, bw_post_dense, r.bxb)
                add(self, enc, r.bxb, 0ul, r.bmoe_rt, 0ul, dim, null)
            }
            let post_ffn = c.pre_post_norm ? t.rms_post_ffn_off + l * dim : -1l   //! the FFN branch's post norm (the sandwich)
            if (r.hc) {
                if (post_ffn >= 0l && g_skip != "ew") {
                    rms(self, enc, r.bxb, 0ul, upload_region(addr < void? >(t.fblob[post_ffn]), uint64(dim * 4l)), r.bxb)
                }
                if (!(r.moe && (hc_moe_scatters(t, l) || hc_moe_lands(t, l)))) {
                    hc_combine_step(*r, t, enc, r.bxb, r.bhc_inj_f)
                }
                if (r.bcap != null) {   //! the layer's output rows for the block drafter: the streams' mean, at the layer's slot
                    let slot = mtp_block_layer_slot(l)
                    if (slot >= 0l) {
                        enc_hc_stream_mean(enc, r.bhc, r.bcap, uint64(slot * r.nrows * dim * 4l), hc_mix_args(c, r.nrows), r.nrows * dim)
                    }
                }
                return
            }
            //! the layer's last seam: the branch under its post norm, the add under the layer's output scale (gemma-4), the next
            //! layer's attention norm - the per-layer embedding stands between the FFN's add and that seam, its own branch's post norm
            //! in the seam's place
            let next_norm = l + 1l < c.n_layers ? t.rms_att_off + (l + 1l) * dim : -1l
            let osc = c.layer_out_scale ? t.out_scale_off + l : -1l
            if (r.ple) {
                if (g_skip != "ew") {
                    residual(self, t, enc, r.bx, r.bxb, null, seam(post_ffn, -1l))
                }
                ple(self, t, enc, l)
                if (g_skip != "ew") {
                    residual(self, t, enc, r.bx, r.bxb, r.bxb, seam(t.ple_post_off + l * dim, next_norm, osc))
                }
            } elif (g_skip != "ew" && !r.fat) {   //! the fat chain's FFN landed on the residual stream; the next layer norms it in its prologue
                residual(self, t, enc, r.bx, r.bxb, r.bxb, seam(post_ffn, next_norm, osc))
            }
            capture_block_rows(t, enc, l)
        }
    }

    //! layer `l`'s output rows for the block drafter, at the layer's slot of the step's capture
    def capture_block_rows(t : Model; enc : MetalComputeEncoder?; l : int64) {
        return if (r.bcap == null)
        let slot = mtp_block_layer_slot(l)
        if (slot >= 0l) {
            let dim = t.config.dim
            let tn = total(self, r.u_dim, dim)
            enc_copy_row(enc, r.bx, 0ul, r.bcap, uint64(slot * r.nrows * dim * 4l), tn.b, tn.n)
        }
    }

    //! the dense FFN: W1|W3 into the family's gate / up panels (fused where the family has the
    //! form) -> swiglu/geglu -> W2 into bxb; gemma4's shared branch runs it beside the experts. The gate and up sites leave their
    //! partial planes to the table-mode swiglu
    def dense_ffn(t : Model; enc : MetalComputeEncoder?; l : int64; var pan : FfnPanels; moe_with_dense, geglu : bool; hid_l : int64; u_hid_l : MetalBuffer?) {
        let c = t.config
        let dim = c.dim
        let f1 = fmt_at(t.w1_fmt, l)
        let f3 = fmt_at(t.w3_fmt, l)
        let w13_q8 = f1 == KqFmt.q8 && f3 == KqFmt.q8
        let w13_b32 = f1 == f3 && kq_dense_b32(f1)
        let th = total(self, u_hid_l, hid_l)
        let sites_on = g_skip != "gemv" && !(moe_with_dense && g_skip == "moe_sh")
        if (r.fat) {   //! the fat chain: gate and up with the act one dispatch over bx normed under the FFN norm, w2 adding onto the residual stream
            enc_fat_act(*r, t, enc, f1, f3, t.w1_offs[l], t.w3_offs[l], hid_l, norm_row(t, t.rms_ffn_off + l * dim), pan.fg)
            let f2 = fmt_at(t.w2_fmt, l)
            if (r.nrows == 2l || kq_fat_serves(f2, hid_l)) {
                enc_fat_out(*r, t, enc, f2, t.w2_offs[l], hid_l, pan.fg)
            } else {   //! a down plane past the stash or off the fat members: its plain GEMV over the acted row, then the add
                enc_site_gemv(enc, t, f2, t.w2_offs[l], dim, hid_l, pan.fg, r.bxb, u_hid_l, r.u_dim)
                enc_add(enc, r.bx, 0ul, r.bxb, 0ul, r.u_dim, dim)
            }
            r.fgh_ok = false
            r.xh_ok = false
            return
        }
        let fused13 = (w13_q8 || w13_b32) && sites_on && w13_fused(self, t, enc, l, hid_l, u_hid_l, geglu, pan.fg)
        let twin = r.bfgh != null && pan.fg == r.bh12   //! the activation dual-stores the gate panel's f16 twin for the w2 site
        let tab = twin && r.bfgt != null                //! ... and its rows8 table pair beside it
        let act_on = g_skip != "ew" && !fused13
        if (sites_on && !fused13) {
            site(self, t, enc, SiteKind.w13, f1, t.w1_offs[l], hid_l, dim, hid_l, r.bxb, pan.fg, r.u_dim, u_hid_l, u_hid_l, 0l)
            site(self, t, enc, SiteKind.w13, f3, t.w3_offs[l], hid_l, dim, hid_l, r.bxb, pan.fu, r.u_dim, u_hid_l, u_hid_l, pan.fu_col)
        }
        if (act_on) {
            if (geglu) {
                if (tab) {
                    enc_geglu_hxt(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, r.bfgh, u_hid_l, r.bfgt, r.bfgs, th.n)
                } elif (twin) {
                    enc_geglu_hx(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, r.bfgh, th.n)
                } else {
                    enc_geglu(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, th.n)
                }
            } elif (tab) {
                enc_swiglu_hxt(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, r.bfgh, u_hid_l, r.bfgt, r.bfgs, th.n)
            } elif (twin) {
                enc_swiglu_hx(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, r.bfgh, th.n)
            } else {
                enc_swiglu(enc, pan.fg, 0ul, pan.fu, uint64(pan.fu_col * 4l), th.b, th.n)
            }
            r.fgh_ok = twin
            r.fgt_ok = tab
        }
        if (sites_on) {
            site(self, t, enc, SiteKind.w2, fmt_at(t.w2_fmt, l), t.w2_offs[l], dim, hid_l, dim, pan.fg, r.bxb, u_hid_l, r.u_dim, r.u_dim, 0l)
        }
        r.fgh_ok = false   //! the gate panel is spent; w2 wrote bxb with no twin
        r.xh_ok = false
    }

    //! the routed FFN: router -> select -> experts -> combine; moe_with_dense = gemma4's parallel-dense form
    def encode_moe(t : Model; enc : MetalComputeEncoder?; l : int64; var pan : FfnPanels; moe_with_dense, g4_step : bool; knfe : int64) {
        let c = t.config
        let dim = c.dim
        let nr = r.nrows
        let tk = total(self, r.u_moe_knfe, knfe)
        let mx4_hasb = c.moe_exps_bias ? 1u : 0u
        let shg = r.u_moe_nsh != null   //! the shared expert's gate logit rides the router as its row ne
        let ner = c.n_expert + (shg ? 1l : 0l)
        if (r.fat) {
            encode_moe_fat(t, enc, l, pan)
            return
        }
        unsafe {
            var bmx = r.bxb   // expert input: plain = the rms_ffn norm-out; moe_with_dense = pre_ffn2
            if (moe_with_dense && g_skip != "ew") {
                var bw_p2 = upload_region(addr < void? >(t.fblob[t.rms_pre_ffn2_off + l * dim]), uint64(dim * 4l))
                rms(self, enc, r.bx, 0ul, bw_p2, pan.moe_in)
                bmx = pan.moe_in
            }
            if (g_skip != "gemv") {
                var brb : MetalBuffer? = g_one
                if (c.moe_router_bias) {
                    brb = upload_region(addr < void? >(t.fblob[t.router_b_off + l * c.n_expert]), uint64(c.n_expert * 4l))
                }
                if (moe_with_dense) {
                    var bw_rs = upload_region(addr < void? >(t.fblob[t.moe_router_scale_off + l * dim]), uint64(dim * 4l))
                    enc_g4_router_norm(enc, r.bx, bw_rs, r.bmoe_rt, r.u_dim, r.u_eps, r.u_moe_invd, nr)
                    enc_router_rows(*r, enc, t, l, r.bmoe_rt, brb, ner)
                } else {
                    enc_router_rows(*r, enc, t, l, r.bxb, brb, ner)
                }
                var bw_ds : MetalBuffer?
                if (moe_with_dense) {
                    bw_ds = upload_region(addr < void? >(t.fblob[t.moe_down_scale_off + l * c.n_expert]), uint64(c.n_expert * 4l))
                }
                enc_moe_select_rows(enc, c, r.bmoe_lg, r.bmoe_sel, nr, ner, bw_ds)
                route_probe_copy(enc, l, nr, ner, r.bmoe_lg, r.bmoe_sel)
            }
            let tiles = r.u_moe_nsh != null && moe_row_tiles_serve(t, l, nr)
            if (r.moe_rt_fused && (moe_rt_layer_fused(t, l) || (tiles && moe_rt_gu_serves(t, l)))) {
                routed_experts_fused(t, enc, l, pan, bmx, mx4_hasb, tiles)
            } else {
                routed_experts(t, enc, l, pan, bmx, mx4_hasb, shg, ner, moe_with_dense, g4_step, tk)
            }
            if (!moe_with_dense) {
                r.xh_ok = false   //! the routed sum (and the shared expert's rows in bh12) landed with no twin
                r.fgh_ok = false
            }
            if (moe_with_dense && !g4_step && g_skip != "ew") {
                                var bw_post_routed = upload_region(addr < void? >(t.fblob[t.rms_post_ffn2_off + l * dim]), uint64(dim * 4l))
                rms(self, enc, r.bmoe_rt, 0ul, bw_post_routed, r.bmoe_rt)
            }
        }
    }

    //! the single hyper-connection row's routed block scatters its combine into the streams itself (`MetalMoeCombineShHc`): a
    //! gated shared expert, no post norm, the plain chain
    def hc_moe_scatters(t : Model; l : int64) : bool {
        return (metal_kq_fat_mode() >= 1 && r.hc && r.nrows == 1l && r.u_moe_nsh != null && !t.config.pre_post_norm
            && !t.config.moe_dense_shexp && !(r.moe_rt_fused && moe_rt_layer_fused(t, l)) && !r.fat)
    }

    //! the routed experts' plain chain: gate and up, the act, the down, the shared expert, the combine (the knockouts honored)
    def routed_experts(t : Model; enc : MetalComputeEncoder?; l : int64; var pan : FfnPanels; bmx : MetalBuffer?; mx4_hasb : uint; shg : bool; ner : int64;
                       moe_with_dense, g4_step : bool; tk : tuple<b : MetalBuffer?; n : int64>) {
        let c = t.config
        let dim = c.dim
        let nr = r.nrows
        if (g_skip != "gemv" && g_skip != "moe_rt") {   // moe_rt knockout: the routed expert GEMVs only (router/select stay live)
            enc_moe_gate_up(enc, t, l, nr, bmx, pan.mg, pan.mu, r.bmoe_sel, uint64(pan.mu_col * 4l),
                moe_args(self, r.k_dim, r.k_moe_nfe, 0u, 0u, mx4_hasb, false))
        }
        if (g_skip != "ew") {
            enc_moe_act(enc, c, pan.mg, pan.mu, uint64(pan.mu_col * 4l), tk.b, tk.n)
        }
        return if (g_skip == "gemv")
        if (g_skip != "moe_rt") {
            enc_moe_down(enc, t, l, nr, pan.mg, r.bmoe_dn, r.bmoe_sel, moe_args(self, r.k_moe_nfe, r.k_dim, 0u, r.k_moe_xs_dn, mx4_hasb, true))
        }
        if (r.u_moe_nsh != null && g_skip != "moe_sh") {
            // shexp reads bxb BEFORE combine overwrites it; own bh12s panel = schedulable under the routed chain
            enc_shexp(*r, t, enc, l, SINGLE)   //! the single-row driver's form owns bh12s; a rows driver at one row keeps its rows form
        }
        if (shg && g_skip != "ew" && hc_moe_scatters(t, l)) {   //! ... scattered into the hyper-connection streams, the layer's last seam
            enc_moe_combine_sh_hc(enc, r.bhc, r.bmoe_sel, r.bmoe_dn, r.bxb2, r.bmoe_lg, r.bhc_inj_f, r.u_hc,
                moe_comb_args(dim, c.n_expert_used, ner, c.n_expert), dim, nr)
        } elif (shg && g_skip != "ew") {   //! the routed sum and the shared expert's rows under their gate's sigmoid, one pass
            enc_moe_combine_sh(enc, r.bxb, r.bmoe_sel, r.bmoe_dn, r.bxb2, r.bmoe_lg, moe_comb_args(dim, c.n_expert_used, ner, c.n_expert), dim, nr)
        } elif (!g4_step) {   //! the gemma-4 step sums the routed rows itself
            enc_moe_combine(enc, moe_with_dense ? r.bmoe_rt : r.bxb, r.bmoe_sel, r.bmoe_dn, moe_comb_args(dim, c.n_expert_used), dim, nr)
        }
    }

    //! the routed experts' fused pair over the rows: gate, up and act one dispatch; the shared expert's gate, up and act; the
    //! routed down, the shared down and the combine one dispatch into the FFN-out panel the seam adds - under `tiles` the
    //! routed down as row tiles (`moe_row_tiles_serve`), the shared expert a row site of its own
    [arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
    def routed_experts_fused(t : Model; enc : MetalComputeEncoder?; l : int64; var pan : FfnPanels; bmx : MetalBuffer?; mx4_hasb : uint; tiles : bool) {
        let nr = r.nrows
        if (!hc_moe_lands(t, l) && moe_union_serves(t, l, nr)) {   //! the rows' expert union: each distinct expert read once over its rows
            let gu_args = moe_args(self, r.k_dim, r.k_moe_nfe, 0u, 0u, mx4_hasb, false)
            let dn_args = moe_args(self, r.k_moe_nfe, r.k_dim, 0u, r.k_moe_xs_dn, mx4_hasb, true)
            enc_moe_union_gate_up(enc, t, l, nr, bmx, pan.mg, r.bmoe_sel, gu_args)
            enc_shexp(*r, t, enc, l, SINGLE, false, r.bh12s)
            enc_moe_union_down(enc, t, l, nr, pan.mg, r.bh12s, r.bmoe_lg, r.bmoe_sel, r.bxb, dn_args)
            return
        }
        let dn_args = moe_args(self, r.k_moe_nfe, r.k_dim, 0u, r.k_moe_xs_dn, mx4_hasb, true)
        //! under the row tiles a verify's rows past its kept depth take no gate, up or down: their panel rows stay stale, unread
        enc_moe_gate_up_act(enc, t, l, nr, bmx, pan.mg, r.bmoe_sel, moe_args(self, r.k_dim, r.k_moe_nfe, 0u, 0u, mx4_hasb, false), tiles ? r.blive : null)
        if (tiles) {
            //! the routed down as row tiles: the shared expert with its own down into bxb2, each (row, slot)'s down row, then
            //! the combine under the slots' weights and the shared gate's sigmoid into the FFN-out panel
            let c = t.config
            enc_shexp(*r, t, enc, l, SINGLE, true, r.bh12s)
            let bpart = enc_moe_row_tiles_down(enc, t, l, nr, pan.mg, r.bmoe_sel, dn_args, r.blive)
            enc_moe_combine_sh(enc, r.bxb, r.bmoe_sel, bpart, r.bxb2, r.bmoe_lg, moe_comb_args(c.dim, c.n_expert_used, c.n_expert + 1l, c.n_expert), c.dim, nr)
            return
        }
        enc_shexp(*r, t, enc, l, SINGLE, false, r.bh12s)   //! the shared rows in their own panel: pan.mg (bh12) holds the routed activations until the down
        if (hc_moe_lands(t, l)) {   //! the hyper-connection row: the down scatters into the streams itself, the layer's last seam
            enc_moe_down_stream(enc, t, l, nr, pan.mg, r.bh12s, r.bmoe_lg, r.bmoe_sel, r.bhc, dn_args, false, r.bhc_inj_f, r.u_hc, t.config.hc_count)
        } else {
            enc_moe_down_stream(enc, t, l, nr, pan.mg, r.bh12s, r.bmoe_lg, r.bmoe_sel, r.bxb, dn_args, false)
        }
    }

    //! the single hyper-connection row's fused routed down scatters into the streams itself (the iq4nl32 and affine stamps' `HC`
    //! landing): a gated shared expert, no post norm, the pair serving
    def hc_moe_lands(t : Model; l : int64) : bool {
        let f2 = fmt_at(t.we2_fmt, l)
        return (r.moe_rt_fused && moe_rt_layer_fused(t, l) && r.hc && r.nrows == 1l && r.u_moe_nsh != null
            && !t.config.pre_post_norm && (f2 == KqFmt.iq4nl32 || moe_gu_aff_fmt(f2)))
    }

    //! the fat chain's routed FFN over the residual stream: the shared expert's gate/up act (its prologue norms the stream and
    //! stores the normed row the routed gather reads), the router under its own norm beside it, the select, gate + up + act one
    //! dispatch, the routed down with the shared down and the combine onto the stream one dispatch
    [arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
    def encode_moe_fat(t : Model; enc : MetalComputeEncoder?; l : int64; var pan : FfnPanels) {
        let c = t.config
        let dim = c.dim
        let nr = r.nrows
        let ner = c.n_expert + 1l   //! the shared expert's gate logit rides the router as its row ne
        let hasb = c.moe_exps_bias ? 1u : 0u
        enc_shexp_fat(*r, t, enc, l)
        var brb : MetalBuffer? = g_one
        if (c.moe_router_bias) {
            brb = upload_region(unsafe(addr < void? >(t.fblob[t.router_b_off + l * c.n_expert])), uint64(c.n_expert * 4l))
        }
        if (router_kq(t)) {   //! a router in the file's format reads the normed row the shared expert's prologue stored
            enc_router_rows(*r, enc, t, l, r.bxb, brb, ner)
        } else {
            let bw_rt = router_rows_of(g_dev, t, l)
            var rka = moe_router_args(ner, dim, nr, 0l, c.moe_router_bias)
            rka.woff = bw_rt.woff
            rka.norm_on = 1u
            rka.eps = c.norm_eps
            enc_moe_router_half_n(enc, bw_rt.buf, r.bx, r.bmoe_lg, norm_row(t, t.rms_ffn_off + l * dim), brb, rka, ner, nr)
        }
        enc_moe_select_rows(enc, c, r.bmoe_lg, r.bmoe_sel, nr, ner, null)
        route_probe_copy(enc, l, nr, ner, r.bmoe_lg, r.bmoe_sel)
        enc_moe_gate_up_act(enc, t, l, nr, r.bxb, pan.mg, r.bmoe_sel, moe_args(self, r.k_dim, r.k_moe_nfe, 0u, 0u, hasb, false))
        enc_moe_down_stream(enc, t, l, nr, pan.mg, r.bh12s, r.bmoe_lg, r.bmoe_sel, r.bx,
            moe_args(self, r.k_moe_nfe, r.k_dim, 0u, r.k_moe_xs_dn, hasb, true), true)
        r.xh_ok = false   //! the routed sum landed on the stream, the shared expert's rows in the shared panel, no twin
        r.fgh_ok = false
    }
}

//! `nrows` rows through a per-layer gate (dim -> ple) or projection (ple -> dim) plane off the file's f32 rows: the router GEMV
//! (`GkRouterGemv`, `enc_f32_rows_gemv`'s word), a column a row
def private enc_ple_f32(enc : MetalComputeEncoder?; t : Model; pp : PlePlane; bx, by : MetalBuffer?; nrows : int64) {
    var bw = upload_region(unsafe(addr < void? >(t.fblob[pp.off])), uint64(pp.n * pp.d * 4l))
    var ka = moe_router_args(pp.d, pp.n, nrows)
    enc_f32_rows_gemv(enc, bw, bx, by, g_one, ka, pp.d, nrows, false)
}

//! layer l's PLE branch over `nrows` rows between the FFN residual and the layer's last seam: proj·(gelu(gate·x) ⊙ side[l]) into
//! bxb, a plane in its own format through the stamp's weight site (`site`: the plane, x, y and their two widths' uniforms), the
//! file's f32 rows on the router GEMV; the side multiply over the layer's block of the layer-major side plane
def private ple_branch(r : StepRes; t : Model; enc : MetalComputeEncoder?; l, nrows : int64; tab : bool;
                       site : block<(pp : PlePlane; bx, by, bn, bd : MetalBuffer?) : void>) {
    let ple = t.config.n_embd_per_layer
    let pg = ple_plane(t, l, false)
    let pp = ple_plane(t, l, true)
    if (g_skip != "gemv") {
        if (pg.f32) {
            enc_ple_f32(enc, t, pg, r.bx, r.bh12, nrows)
        } else {
            invoke(site, pg, r.bx, r.bh12, r.u_dim, r.u_ple)
        }
    }
    if (g_skip != "ew") {
        var ka = GkPleActArgs(nelem = uint(nrows * ple), sbase = uint(l * ple), sstride = uint(t.config.n_layers * ple), slen = uint(ple))
        if (tab) {   //! the acted rows' rows8 table beside, the projection site's x
            enc_geglu_side_xt(enc, r.bh12, r.bple, r.bfgt, r.bfgs, ka, nrows * ple)
        } else {
            enc_geglu_side(enc, r.bh12, r.bple, ka, nrows * ple)
        }
    }
    if (g_skip != "gemv") {
        if (pp.f32) {
            enc_ple_f32(enc, t, pp, r.bh12, r.bxb, nrows)
        } else {
            invoke(site, pp, r.bh12, r.bxb, r.u_ple, r.u_dim)
        }
    }
}

//! the single row's PLE branch: the planes on the one-row GEMV
def private ple_single(var e : auto(ET); t : Model; enc : MetalComputeEncoder?; l : int64) {
    ple_branch(*e.r, t, enc, l, 1l, false) $(pp; bx, by, bn, bd) {
        enc_site_gemv(enc, t, pp.f, pp.off, pp.d, pp.n, bx, by, bn, bd)
    }
}

//! the rows' PLE branch: the planes as row sites
def private ple_rows(var e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64) {
    var r & = unsafe(*e.r)
    let ple = t.config.n_embd_per_layer
    //! the side act writes the projection's table where the step carries the tables and the side rows are whole 32-blocks
    r.fgt_ple = r.bfgt != null && r.nrows <= 8l && ple % 32l == 0l && g_skip != "ew"
    ple_branch(r, t, enc, l, r.nrows, r.fgt_ple) $(pp; bx, by, bn, bd) {
        site_batch(e, t, enc, SiteKind.other, pp.f, pp.off, pp.d, pp.n, pp.d, bx, by, bn, bd, bd, 0l)
    }
    r.fgt_ple = false
    r.xt_x = false
}

//! the single-row step's layer encoder
struct private SingleLayerEnc : LayerEncT {
    override SINGLE = true
}

// one trunk-shaped fused layer (attention/deltanet + ffn/moe) — the decode step's loop body,
// shared with the MTP draft arm (which runs it at l == n_layers); advances the recurrent cursor
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-layer-enc")]
def private encode_layer(t : Model; var r : StepRes; enc : MetalComputeEncoder?; l : int64; var dnli : int64&) {
    var e = SingleLayerEnc(r = unsafe(addr(r)))
    e->encode(t, enc, l, dnli)
}

def private encode_cls_tail(t : Model; var r : StepRes; enc : MetalComputeEncoder?; norm_off : int64;
                            hc_norm_off : int64 = -1l; hc_down_off : int64 = -1l; hc_up_off : int64 = -1l) {
    let c = t.config
    var bcls = r.blog_zero_copy != null ? r.blog_zero_copy : r.blog
    enc_cls_tail_rows(t, r, enc, norm_off, bcls, 1l, hc_norm_off, hc_down_off, hc_up_off, true)
    enc_sel_tail(t, r, enc, bcls, 1l)
    if (r.blog_zero_copy != null && r.blog != null) {
        // spec-capable step: region zero-copy logits into pooled staging — the next step's speculative argmax reads that, never session memory
        enc_copy_row(enc, r.blog_zero_copy, 0ul, r.blog, 0ul, r.u_vocab, c.vocab_size)
    }
}

//! the caller pokes bx = the raw embed row, bxb2 = mtp_h, bcos/bsin = the row's rope; `with_cls` off (the seam row) skips the head norm and classifier
def private encode_draft_body(t : Model; var r : StepRes; enc : MetalComputeEncoder?; with_cls : bool) {
    let c = t.config
    enc_draft_head_rows(t, r, enc, r.bx, 1l, true)   //! a hyper-connection carry sits poked in bhc_carry, the prelude landing the wide residual in bhc
    var dn0 = 0l
    encode_layer(t, r, enc, c.n_layers, dn0)
    if (with_cls) {
        // the head's own h_nextn is its wide residual BEFORE the head mixer: kept in bhc_save for the landing
        if (r.hc) {
            enc_copy_row(enc, r.bhc, 0ul, r.bhc_save, 0ul, r.u_hcd, hc_dim(c))
        }
        encode_cls_tail(t, r, enc, t.mtp_headnorm_off >= 0l ? t.mtp_headnorm_off : t.rms_final_off,
            t.mtp_hc_head_norm_off, t.mtp_hc_head_down_off, t.mtp_hc_head_up_off)
    }
}

def private encode_draft_step(t : Model; var r : StepRes; with_cls : bool = true; pick : bool = false) {
    var cb = metal_new_command_buffer_unretained(g_queue)
    let conc = !pick && decode_concurrent() && empty(g_skip)   //! the pick's argmax rides the serial encoder
    var enc = conc ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    gr_arm(conc)
    let hz_d0 = conc ? metal_dispatch_calls() : 0l
    let hz_g0 = g_hz_gated
    encode_draft_body(t, r, enc, with_cls)
    if (pick) {
        enc_argmax_two_pass(enc, r.blog, r.btok, r.u_cls)
    }
    if (conc) {
        graph_flush_sched(enc)
        hz_coverage_check(metal_dispatch_calls() - hz_d0, g_hz_gated - hz_g0)
    }
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    r.committed = true
    r.cb = cb
}

let private DRAFT_UNSCORED = -1.0e30   //! a landed draft row's logit past the draft's cut

// land the draft step: logits + mtp_h handoff
// (the seam variant lands the KV row ONLY). NO watermark/dn-cursor touch — the draft rewrites
// a row BELOW the watermark in its OWN slab and never runs the recurrent branch
def private finish_draft_step(t : Model; var s : Session; r : StepRes; seam : bool = false) : bool {
    metal_wait_until_completed(r.cb)
    let ok = !metal_command_buffer_failed(r.cb)
    g_msel_landed = ok ? r.sel_rows : 0l
    g_msel_landed_slot = r.sel_slot
    if (ok) {
        unsafe {
            land_draft_row(t, s, seam ? null : metal_buffer_contents(r.hc ? r.bhc_save : r.bxf),
                (seam || r.blog_zero_copy != null) ? null : metal_buffer_contents(r.blog))
        }
        if (!seam && r.cls_rows < t.config.vocab_size) {   //! the rows past the draft's cut hold an earlier step's logits: no draft scored them
            for (i in range64(r.cls_rows, t.config.vocab_size)) {
                s.logits[i] = DRAFT_UNSCORED
            }
        }
    } else {
        to_log(LOG_ERROR, "dasLLAMA metal MTP draft: dispatch failed ({cb_error_text(r.cb)})\n")   // nolint:PERF028,PERF026 — error path on a failed draft dispatch
        decline(MetalDecodeDecline.gpu_error)
    }
    return ok
}

//! the draft step at head row `pos - 1` opened and poked, the region held through `wm_pos` (the trunk position where none is
//! given); a step whose `gpu_logits` is off declined, the caller releasing it either way
def private metal_draft_step_open(t : Model; var s : Session; token, pos, wm_pos : int64) : StepRes {
    let c = t.config
    var none : StepRes
    return none if (g_dev == null || !t.metal_blob || c.n_layer_nextn <= 0l || pos < 1l)
    let ts_prep = prof_ticks()
    finish_pending_step()
    discard_batch_pre()   // the round advances the rows a pre-encoded batch step was built for
    let dpos = pos - 1l
    let need_wm = wm_pos >= 0l ? wm_pos : pos
    return none if (!key_exists(g_kv_regions, s.uid) || g_kv_regions[s.uid].watermark < need_wm)
    let mr = g_kv_regions[s.uid]
    return none if (mr.cap_rows < pos || mr.kdt != s.kv_dtype_k || mr.vdt != s.kv_dtype_v)
    var r = acquire_step(t, s, dpos, mr.koff, mr.voff, mr.cap_rows, [draft = true])
    return r if (!r.gpu_logits)
    mtp_draft_prep(t, s, token, dpos)
    unsafe {
        memcpy(metal_buffer_contents(r.bx), addr < void? >(s.x[0]), r.bytes_x)
        if (r.hc) {   // the carry is the wide residual row
            memcpy(metal_buffer_contents(r.bhc_carry), addr < void? >(s.mtp_h[0]), r.bytes_hcd)
        } else {
            memcpy(metal_buffer_contents(r.bxb2), addr < void? >(s.mtp_h[0]), r.bytes_x)
        }
        memcpy(metal_buffer_contents(r.bcos), addr < void? >(s.rope_cos[0]), r.bytes_tab)
        memcpy(metal_buffer_contents(r.bsin), addr < void? >(s.rope_sin[0]), r.bytes_tab)
    }
    prof_add("mtp.draft.prep", ts_prep)
    return r
}

//! forward_mtp's GPU twin: the draft head against a resident blob model. `pos` is the trunk position (n_past); the draft row
//! lands at pos-1 (rotary is delta-invariant). Prepares the session's region to rows [0, pos) itself (adopted, built or
//! uploaded from the cache); needs GPU logits. false = declined.
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain"), arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def metal_mtp_draft_forward(t : Model; var s : Session; token, pos : int64; seam : bool = false; wm_pos : int64 = -1l) : bool {
    var r = metal_draft_step_open(t, s, token, pos, wm_pos)
    if (!r.gpu_logits) {
        release_step(r)
        return false
    }
    let ts_enc = prof_ticks()
    encode_draft_step(t, r, !seam)
    prof_add("mtp.draft.enc", ts_enc)
    let ts_fin = prof_ticks()
    let ok = finish_draft_step(t, s, r, seam)
    prof_add("mtp.draft.wait", ts_fin)
    release_step(r)
    return ok
}

//! forward_mtp(..., false)'s GPU twin — the continuation-window SEAM: write the draft head's
//! KV row pos-1 from (embed(token), the pre-window mtp_h) without touching logits or mtp_h.
[hot_path]
def metal_mtp_seam_row(t : Model; var s : Session; token, pos : int64) : bool => metal_mtp_draft_forward(t, s, token, pos, true)

// ===== MTP B=2 same-slab verify (the spec step's trunk forward) =====

var private @scratch @exact_size g_vrt : array<uint64>   //! the verify's route rows, a table a layer: each row's planes at the layer's slab

//! the verify seat's rows: the session's uid (a session pointer is not identity, and a parked group
//! outlives the call that held its session), its k+1 rows at `row0`, its slab and its recurrent slot
//! (slot-owned), and its tape slots
struct private MtpVerifyGroup {
    uid : uint64
    ple_hist : int64   // the session's n-gram conv ring width, as the verify saved it
    tok : int64
    pos : int64
    trunk : int64   // the stream's trunk position through the draft rows steps (a draft row sits at trunk + i - 1)
    nr : int64
    row0 : int64
    koff : uint64
    voff : uint64
    cap : int64
    dn_sbase : uint64
    dn_cbase : uint64
    dn_salt : uint64
    dn_calt : uint64
    ple_base : uint64   // the n-gram conv ring inside the region (qwen4exp)
    tape_base : uint64
}
var private @pool g_v_groups : array<MtpVerifyGroup>   //! the verify being encoded: the layer encoders read the rows' groups here
var private g_chain_rounds = 0l   //! rounds whose draft and verify ran as one command buffer since load: the depth-1 NextN round's and the assistant drafter's

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain")]
def public metal_mtp_chained_rounds() : int64 => g_chain_rounds

//! the single-stream verify seat takes `t`'s shape and `s`'s codec (`metal_mtp_verify_ok`): the block drafter's round asks
//! before it seats a verify
def metal_mtp_seat_shape_ok(t : Model; s : Session) : bool => metal_mtp_verify_ok(t, s)

//! the verify's shape gate: one K/V codec on both sides (every region codec the decode serves), a silu FFN (dense or routed MoE with
//! or without the shared expert), no epilogue exotics; a missing attn_v and the moe_with_dense / mx4 MoE forms have no verify arm
def private metal_mtp_verify_ok(t : Model; s : Session) : bool {
    let c = t.config
    if (s.kv_dtype_k != s.kv_dtype_v || !metal_kv_served(s.kv_dtype_k) ||
            has_dual_rope(c) || c.attn_sinks || c.v_norm || c.pre_post_norm || c.layer_out_scale ||
            c.final_logit_softcap > 0.0 || !empty(t.suppress) ||
            (!t.blocks.ffn_is_dense && (c.moe_dense_shexp || t.experts_mx4)) ||
            c.ffn_act != FfnAct.silu ||
            t.wcls_off < 0l) {
        return false
    }
    for (l in range64(c.n_layers)) {
        return false if (layer_is_sliding(c, l))
        continue if (layer_is_recurrent(c, l))
        return false if (t.wv_offs[l] < 0l)
    }
    return true
}


def private rms_rows(var e : auto(ET); enc : MetalComputeEncoder?; bs : MetalBuffer?; soff : uint64; bw, bd : MetalBuffer?) {
    enc_rms_b(enc, bs, soff, bw, bd, e.r.u_dim, e.r.u_eps, e.r.nrows)
}

def private add_rows(var e : auto(ET); enc : MetalComputeEncoder?; bg : MetalBuffer?; goff : uint64; bu : MetalBuffer?; uoff : uint64; dim : int64; bosc : MetalBuffer?) {
    enc_add(enc, bg, goff, bu, uoff, e.r.u_total_dim, e.r.nrows * dim, bosc)
}

def private moe_args_rows(var e : auto(ET); ndim, ddim, eplane, xs, hasb : uint; down : bool) : MoeGemvArgs {
    let r & = unsafe(*e.r)
    return MoeGemvArgs(ndim = ndim, ddim = ddim, eplane = eplane, xs = xs, ss = r.k_moe_ss,
        bxs = down ? r.k_moe_knfe : r.k_dim, bys = down ? r.k_moe_kdim : r.k_moe_knfe, hasb = hasb)
}

//! the rows' residual step at seam `sm` (`enc_residual`): the norm into bxb dual-stores its f16 twin where the step carries one
//! (the k4 half-x forms' x); the unfused pin, and the fuse knob off on a sandwich seam, split it
def private residual_rows(var e : auto(ET); t : Model; enc : MetalComputeEncoder?; bx, ba, by : MetalBuffer?; sm : ResidualSeam) {
    var r & = unsafe(*e.r)
    let stores = by == r.bxb && sm.norm_off >= 0l
    let twin = r.bxh != null && stores
    let tab = twin && r.bxt != null
    let split = g_b_addrms_unfused || (sm.pre_off >= 0l && !decode_fuse_pre())
    //! the per-layer-embedding residual stores no norm: its one dispatch writes the stream rows' table for the gate site
    let stream = (r.ple && by == null && sm.norm_off < 0l && sm.pre_off >= 0l && r.bxt != null && !split
        && !residual_wide(ResidualForm.rows, t.config.dim))
    enc_residual(enc, t, bx, ba, by, twin ? r.bxh : null, sm, r.nrows, ResidualForm.rows, split, ResidualUniforms(bdim = r.u_dim, beps = r.u_eps, btot = r.u_total_dim),
        tab || stream ? r.bxt : null, tab || stream ? r.bxs : null)
    r.xt_att = false
    r.xt_x = stream && bx == r.bx
    if (stores) {
        r.xh_ok = twin
        r.xt_ok = tab
    }
}

//! the rows' gemma-4 step: every row's x updated in place, its next norm into bxb with the f16 twin where the step carries one
//! (no rows8 table: the sites over that norm prep their own)
def private moe_g4_step_rows(var e : auto(ET); t : Model; enc : MetalComputeEncoder?; l : int64) {
    var r & = unsafe(*e.r)
    let twin = r.bxh != null
    moe_g4_step_enc(r, t, enc, l, r.nrows, twin)
    r.xh_ok = twin
    r.xt_ok = false
}

def private total_rows(e : auto(ET); u : MetalBuffer?; n : int64) : tuple<b : MetalBuffer?; n : int64> {
    let r & = unsafe(*e.r)
    if (u != r.u_dim && u != r.u_hidden && u != r.u_qd && u != r.u_moe_knfe && !(u != null && u == r.u_hidden2)) {
        panic("row chain: a row-total is asked for a uniform with no nrows-scaled twin")
    }
    let bt = u == r.u_dim ? r.u_total_dim : (u == r.u_hidden ? r.u_total_h : (u == r.u_qd ? r.u_total_qd : (u == r.u_hidden2 ? r.u_total_h2 : r.u_moe_tot)))
    if (bt == null) {
        let slot = u == r.u_dim ? "u_dim" : (u == r.u_hidden ? "u_hidden" : (u == r.u_qd ? "u_qd" : (u == r.u_hidden2 ? "u_hidden2" : "u_moe_knfe")))
        panic("row chain: the row-total twin of {slot} was not built for this step (the step gate declines the models that would ask)")
    }
    return (b = bt, n = n * r.nrows)
}

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-layer-enc")]
def private rows_tier(nrows : int64) : BatchTier => BatchTier(use_mm = false, use_gemm = false, mp = nrows, nrows = nrows, bpsk = null)

let private KQ_HALF_TWIN_ROWS = 8l   //! a half-x form reads every one of its columns, so a twin holds eight rows whatever the step's count

//! the rows step writes the f16 twins: the row count is the half-x forms', and a plane of a format whose
//! half crown is on sits at a site the rows forms serve (q, k, v, the FFN's three; wo's x has no producer twin)
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private kq_half_rows(t : Model; nrows : int64) : bool {
    return false if (!metal_kq_half_any() || nrows < 2l || nrows > KQ_HALF_TWIN_ROWS)
    for (l in range64(t.config.n_layers)) {
        if (metal_kq_half_on(fmt_at(t.wq_fmt, l)) || metal_kq_half_on(fmt_at(t.wk_fmt, l)) || metal_kq_half_on(fmt_at(t.wv_fmt, l))
                || metal_kq_half_on(fmt_at(t.w1_fmt, l)) || metal_kq_half_on(fmt_at(t.w3_fmt, l)) || metal_kq_half_on(fmt_at(t.w2_fmt, l))) {
            return true
        }
    }
    return false
}

//! the step's producers write the rows8 x tables beside the f16 twins: the rows8 form serves the step's row count, the panels'
//! widths are whole 32-blocks, and a site the producers feed has an arm that reads the table; on a pair-layout box that is the
//! q8 arm alone, from `METAL_ROWS8_PAIR_MIN` rows, and only where the simdgroup-matrix form (it reads the f32 rows) does not serve
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#rows8-matrix-unit")]
def private rows8_table_rows(t : Model; nrows : int64; tiled : bool = false) : bool {
    let blocks = t.config.dim % 32l == 0l && layer_hidden(t, 0l) % 32l == 0l && ffn_second_hidden(t) % 32l == 0l
    //! a verify step's producers write every row tile's table (`tiled`): its sites past eight rows read them
    return false if (!(metal_rows8_on() || (nrows >= METAL_ROWS8_PAIR_MIN && metal_rows8_q8_on() && !metal_rows8_mma_on())) || !rows8_rows(nrows, tiled ? METAL_VERIFY_TILED_ROWS : 8l) || !blocks)
    let quad = metal_rows8_on()
    let iq4 = metal_rows8_iq4xs_on()
    for (l in range64(t.config.n_layers)) {
        for (f in [fmt_at(t.wq_fmt, l), fmt_at(t.wk_fmt, l), fmt_at(t.wv_fmt, l), fmt_at(t.w1_fmt, l), fmt_at(t.w3_fmt, l), fmt_at(t.w2_fmt, l),
                   fmt_at(t.dnqkv_fmt, l), fmt_at(t.dngate_fmt, l), fmt_at(t.wsh1_fmt, l), fmt_at(t.wsh3_fmt, l)]) {
            return true if (f == KqFmt.q8 || (quad && (metal_rows8_aff_on(f) || f == KqFmt.k4 || (iq4 && f == KqFmt.iq4xs))))
        }
    }
    return false
}

//! the step's producers store the f16 twins: the half-x forms read them, or the rows8 tables ride beside them
def private step_twins(t : Model; nrows : int64; tiled : bool = false) : bool => kq_half_rows(t, nrows) || rows8_table_rows(t, nrows, tiled)

//! the twin a site's x carries, and the rows8 table pair beside it: bxb's where the norm that wrote bxb stored them, the gate
//! panel's where the activation did
def private site_x_twin(e : auto(ET); bx : MetalBuffer?; blk : block<(bxh, bxt, bxs : MetalBuffer?) : void>) {
    let r & = unsafe(*e.r)
    if (bx == r.bxb && r.xh_ok) {
        invoke(blk, r.bxh, r.xt_ok ? r.bxt : null, r.xt_ok ? r.bxs : null)
    } elif (bx == r.bh12 && r.fgh_ok) {
        invoke(blk, r.bfgh, r.fgt_ok ? r.bfgt : null, r.fgt_ok ? r.bfgs : null)
    } elif ((bx == r.bxb && r.xt_att) || (bx == r.bx && r.xt_x)) {
        invoke(blk, null, r.bxt, r.bxs)
    } elif (bx == r.bh12 && r.fgt_ple) {
        invoke(blk, null, r.bfgt, r.bfgs)
    } else {
        invoke(blk, null, null, null)
    }
}

//! the verify rows' site on the rows tier
[unused_argument(kind)]
def private site_verify(e : VerifyLayerEnc; t : Model; enc : MetalComputeEncoder?; kind : SiteKind; fmt : KqFmt;
                        woff, rows, n, ys : int64; bx, by, bn, bd, bys : MetalBuffer?; ycol : int64) {
    site_x_twin(e, bx) $(bxh, bxt, bxs) {
        enc_batch_site(enc, t, rows_tier(e.r.nrows), fmt, woff, rows, n, ys, bx, by, bn, bd, bys, ycol, false, bxh = bxh, bxt = bxt, bxs = bxs)
    }
}

//! the verify rows' panels: the single row's, at nrows rows and with no gemma4 branch
[unused_argument(moe_with_dense)]
def private panels_verify(var e : VerifyLayerEnc; moe_with_dense : bool; hid_l, knfe : int64) : FfnPanels {
    var r & = unsafe(*e.r)
    return FfnPanels(moe_in = r.bxb2, mg = r.bh12, mu = r.bh12, mu_col = r.nrows * knfe,
        fg = r.bh12, fu = r.bh12, fu_col = r.nrows * hid_l)
}


//! the verify rows' fused gate+up dot and the act over the rows form (w2 follows as a rows site)
[unused_argument(u_hid_l)]
def private w13_fused_verify(var e : VerifyLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; hid_l : int64; u_hid_l : MetalBuffer?; geglu : bool; fg : MetalBuffer?) : bool {
    return false if (fmt_at(t.w1_fmt, l) != KqFmt.q8)
    let r & = unsafe(*e.r)
    let bw1 = blob_of(g_dev, t, t.w1_offs[l])
    let bw3 = blob_of(g_dev, t, t.w3_offs[l])
    enc_gemv_w13sw_rows(enc, r.nrows, bw1.buf, bw1.boff, bw3.boff, r.bxb, fg, r.u_dim, r.u_hidden, geglu ? r.u_one32 : r.u_zero32, t.config.dim, hid_l)
    return true
}

//! the verify rows' rope + KV store: the codec's batch form over the route table (rtoff picks the layer's rows, whose bases are
//! the layer's own, so `lay` is 0), the base geometry
[unused_argument(het, kvsh, lkoff, lvoff, rowb)]
def private rope_store_verify(var e : VerifyLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; het, kvsh : bool;
                              bbias, bcos_l, bsin_l : MetalBuffer?; lkoff, lvoff : uint64; rowb, qd, kv_dim, head_size, n_heads : int64) {
    let r & = unsafe(*e.r)
    let qkvd = uint(qd + 2l * kv_dim)
    let rtoff = uint64(l * r.nrows) * ROUTE_ROW_BYTES
    let vrot = int64(r.k_rot != 0u ? r.k_rot : r.k_hs)
    let gd = qg_direct(t.config, r.kdt)
    let bq = gd ? r.bdn_qg : null
    let qhs = gd ? uint(2l * head_size) : 0u
    let qrow = gd ? uint(2l * qd) : 0u
    if (r.kdt == KVDtype.tq4) {
        var tka = RopeStoreBTq4Args(lay = 0u, qd = uint(qd), head_size = uint(head_size), nheads = uint(n_heads), kv_mul = r.k_kvm,
            qstride = qkvd, neox = r.k_neox, has_bias = r.k_hasb, rot = uint(vrot), qhs = qhs, qrow = qrow, ring = uint(kv_region_ring(t, l)))
        enc_rope_store_b_tq4(enc, r.bqkv, bcos_l, bsin_l, r.brt, bbias, tka, n_heads + 2l * (kv_dim / head_size), r.nrows, head_size, rtoff, bq)
    } elif (kv_block_codec(r.kdt)) {
        var qka = RopeStoreBQ8Args(lay = 0u, nblk = uint(kv_dim / 32l), qd = uint(qd), head_size = uint(head_size), npairs_q = uint(qd / 2l),
            qstride = qkvd, neox = r.k_neox, has_bias = r.k_hasb, rot = uint(vrot), qhs = qhs, qrow = qrow, ring = uint(kv_region_ring(t, l)))
        enc_rope_store_b_lanes(enc, r.kdt, r.bqkv, bcos_l, bsin_l, r.brt, bbias, qka, q8_store_threads(qd, kv_dim), r.nrows, rtoff, bq)
    } elif (qkn_fused(t.config, r.kdt)) {
        var nka = qkn_args(t, l, qd, kv_dim, head_size, vrot, r.k_neox != 0u, r.k_hasb != 0u, r.k_eps, int64(qkvd), vrot / 2l, 0l)
        nka.ring = uint(kv_region_ring(t, l))
        if (gd) {
            nka.qstride = qhs
            nka.qrow = qrow
        }
        enc_qkn_rope_b(enc, r.kdt == KVDtype.f16, r.bqkv, bcos_l, bsin_l, r.brt, qkn_weights(t, l, head_size), bbias, nka,
            n_heads + 2l * (kv_dim / head_size), r.nrows, rtoff, bq)
    } else {
        var vrka = gk_rope_kv_args(int64(r.k_qd), int64(r.k_kvd), int64(r.k_hs), int64(r.k_npq), int64(r.k_npall), r.k_neox != 0u, r.k_hasb != 0u, vrot,
            0l, 0l, r.nrows, int64(qkvd), int64(qkvd), vrot / 2l, 0l, kv_region_ring(t, l))
        enc_rope_store_b(enc, r.kdt == KVDtype.f16, r.bqkv, bcos_l, bsin_l, r.brt, bbias, vrka, (qd + kv_dim) / 2l, r.nrows, rtoff)
    }
}

//! the verify rows' attention: the codec's batch forms over each layer's slab through the route table (the base, non-sliding
//! geometry; `kstride` counts a block codec's rows in 32-blocks)
[unused_argument(lsl, het, bsnk, lkoff, lvoff)]
def private attention_verify(var e : VerifyLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; lsl, het : bool;
                             bsnk : MetalBuffer?; lkoff, lvoff : uint64; nchunks, head_size, n_heads : int64) {
    let c = t.config
    let r & = unsafe(*e.r)
    let kv_dim = uint(c.n_kv_heads * head_size)
    let kstride = kv_block_codec(r.kdt) ? kv_dim / 32u : kv_dim
    let qkvd = uint(n_heads * head_size) + 2u * kv_dim
    let rtoff = uint64(l * r.nrows) * ROUTE_ROW_BYTES
    let vscale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size))
    let gd = qg_direct(c, r.kdt)
    let bq = gd ? r.bdn_qg : r.bqkv
    let qstride = gd ? uint(2l * n_heads * head_size) : qkvd
    let qhs = gd ? uint(2l * head_size) : 0u
    let gated = gd && r.kdt != KVDtype.tq4 ? 1u : 0u
    if (r.attn_d) {
        let tab = attn_d_tables(t, r, head_size)
        encode_attn_d(t, r, enc, l, head_size, n_heads, 0u, null, rtoff, true, tab ? r.bxt : null, tab ? r.bxs : null)
        (*e.r).xt_att = tab
    } elif (r.chunked) {
        var pka = SqAttnPartBArgs(lay = 0u, kstride = kstride, nheads = uint(n_heads),
            kv_mul = uint(n_heads / c.n_kv_heads), hs = uint(head_size), scale = vscale,
            qstride = qstride, nchmax = uint(nchunks), softcap = c.attn_logit_softcap, window = 0u, qhs = qhs, gated = gated, ring = uint(kv_region_ring(t, l)))
        enc_attn_part_b(enc, r.kdt, bq, r.bpart, r.brt, pka, r.nrows, nchunks, n_heads, head_size, [rtoff = rtoff])
        var cka = SqAttnCombArgs(nch = uint(nchunks), nheads = uint(n_heads),
            hs = uint(head_size), window = 0u, hass = 0u)
        enc_attn_comb_b(enc, r.bpart, r.bxb, cka, r.brt, rtoff, null, n_heads * r.nrows, head_size)
    } else {
        var bka = SqAttnBArgs(lay = 0u, kstride = kstride, nheads = uint(n_heads),
            kv_mul = uint(n_heads / c.n_kv_heads), hs = uint(head_size), scale = vscale,
            qstride = qstride, softcap = c.attn_logit_softcap, hass = 0u, qhs = qhs, gated = gated)
        enc_attn_b(enc, r.kdt, bq, r.bxb, r.brt, bka, r.nrows, n_heads, head_size, [rtoff = rtoff])
    }
}

//! the rows forms' deltanet input projections over `r.nrows` rows: qkv, z and beta/alpha, each plane through its
//! tag's rows site (f32-on-disk beta/alpha through the router-slab f32 GEMV, one stream a row)
def private enc_dn_proj_rows(r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64; single : bool = false) {
    let c = t.config
    let dim = c.dim
    let cd = dn_conv_dim(c)
    let di = c.ssm_d_inner
    let nvh = c.ssm_dt_rank
    let nr = r.nrows
    if (r.fat && (single || nr == 2l)) {   //! the fat chain: qkv, z and [beta | alpha] one dispatch over bx normed in its prologue
        var segs : KqFatSeg[3]
        segs[0] = kq_fat_seg(t, fmt_at(t.dnqkv_fmt, l), t.dnqkv_offs[l], cd, 0l, cd)
        segs[1] = kq_fat_seg(t, fmt_at(t.dngate_fmt, l), t.dngate_offs[l], di, 0l, di)
        segs[2] = kq_fat_seg(t, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], 2l * nvh, 0l, 2l * nvh)
        enc_fat_norm_site(enc, segs, r.bx, dim, norm_row(t, t.rms_att_off + l * dim), c.norm_eps, r.bdn_qkv, r.bdn_z, r.bdn_b, nr)
        return
    }
    let f = fmt_at(t.dnqkv_fmt, l)
    if (!single && nr <= int64(g_env_metal.rowgrid_rows) && !t.dn_ba_f32 && fmt_at(t.dngate_fmt, l) == f && fmt_at(t.dnbeta_fmt, l) == f
            && kq_rowgrid_serves(f, dim, true)) {   //! a few rows outside the chain: qkv, z and beta one dispatch, each x row read once for the three
        let brows = r.dn_ba_rows ? 2l * nvh : nvh
        var segs : KqFatSeg[3]
        segs[0] = kq_fat_seg(t, f, t.dnqkv_offs[l], cd, 0l, cd)
        segs[1] = kq_fat_seg(t, f, t.dngate_offs[l], di, 0l, di)
        segs[2] = kq_fat_seg(t, f, t.dnbeta_offs[l], brows, 0l, brows)
        enc_kq_rowgrid_norm(enc, segs, 3, r.bxb, dim, null, 0.0, r.bdn_qkv, r.bdn_z, r.bdn_b, nr)
        if (!r.dn_ba_rows) {
            site_rows(enc, t, single, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l], nvh, dim, r.bxb, r.bdn_g, r.u_dim, r.u_nvh, nr)
        }
        return
    }
    let tab = r.xh_ok && r.xt_ok   //! the norm that wrote bxb wrote its rows8 table beside the twin
    let xh = r.xh_ok ? r.bxh : null   //! ... and its f16 twin, the natural halves a k6 or iq4xs site reads
    site_rows(enc, t, single, f, t.dnqkv_offs[l], cd, dim, r.bxb, r.bdn_qkv, r.u_dim, r.u_cd, nr, tab ? r.bxt : null, tab ? r.bxs : null, xh)
    site_rows(enc, t, single, fmt_at(t.dngate_fmt, l), t.dngate_offs[l], di, dim, r.bxb, r.bdn_z, r.u_dim, r.u_di, nr, tab ? r.bxt : null, tab ? r.bxs : null, xh)
    if (t.dn_ba_f32) {
        enc_dn_ba_f32(enc, t, l, r.bxb, r.bdn_b, nr)
    } elif (r.dn_ba_rows) {   //! [beta | alpha] one plane (`dn_ba_contiguous`): one site of 2 nvh rows into bdn_b
        site_rows(enc, t, single, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], 2l * nvh, dim, r.bxb, r.bdn_b, r.u_dim, r.u_nvh2, nr, tab ? r.bxt : null, tab ? r.bxs : null, xh)
    } else {
        site_rows(enc, t, single, fmt_at(t.dnbeta_fmt, l), t.dnbeta_offs[l], nvh, dim, r.bxb, r.bdn_b, r.u_dim, r.u_nvh, nr)
        site_rows(enc, t, single, fmt_at(t.dnalpha_fmt, l), t.dnalpha_offs[l], nvh, dim, r.bxb, r.bdn_g, r.u_dim, r.u_nvh, nr)
    }
}

//! the fat chain's shared expert: gate and up one dispatch over bx normed under the FFN norm, the act into bh12s, the normed row
//! into bxb for the routed gather; its down rides the routed down's dispatch (`enc_moe_down_stream`)
def private enc_shexp_fat(r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64) {
    let c = t.config
    let p1 = shexp_plane(t, l, 1)
    let p3 = shexp_plane(t, l, 3)
    enc_fat_act(r, t, enc, p1.f, p3.f, p1.off, p3.off, c.n_ff_shexp, norm_row(t, t.rms_ffn_off + l * c.dim), r.bh12s)
}

//! the shared expert over bxb into bxb2, each plane through its tag's site (two q8 gate/up planes keep the fused form); the
//! panel is bh12s on the single row, bh12 on the rows forms (free after the routed W2) unless `panel` names one - the fused pair's
//! rows pass bh12s, their routed activations still in bh12; up at column nrows * nsh; `with_down` off leaves the activated rows
def private enc_shexp(r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64; single : bool; with_down : bool = true;
                      panel : MetalBuffer? = null) {
    let dim = t.config.dim
    let nsh = t.config.n_ff_shexp
    let nr = r.nrows
    let p1 = shexp_plane(t, l, 1)
    let p3 = shexp_plane(t, l, 3)
    let p2 = shexp_plane(t, l, 2)
    let bp = panel != null ? panel : (single ? r.bh12s : r.bh12)
    if (p1.f == KqFmt.q8 && p3.f == KqFmt.q8) {
        let bwsh1 = blob_of(g_dev, t, p1.off)
        let w3off = uint64((p3.off / 32l) * 34l)
        if (single) {
            enc_gemv_w13sw(enc, bwsh1.buf, bwsh1.boff, w3off, r.bxb, bp, r.u_dim, r.u_moe_nsh, dim, nsh, r.u_zero32)
        } else {
            enc_gemv_w13sw_rows(enc, nr, bwsh1.buf, bwsh1.boff, w3off, r.bxb, bp, r.u_dim, r.u_moe_nsh, r.u_zero32, dim, nsh)
        }
    } else {
        enc_shexp_site(r, t, enc, single, p1.f, p1.off, nsh, dim, r.bxb, bp, r.u_dim, r.u_moe_nsh, 0l)
        enc_shexp_site(r, t, enc, single, p3.f, p3.off, nsh, dim, r.bxb, bp, r.u_dim, r.u_moe_nsh, nr * nsh)
        if (g_skip != "ew") {
            enc_swiglu(enc, bp, 0ul, bp, uint64(nr * nsh * 4l), single ? r.u_moe_nsh : r.u_moe_shtot, nr * nsh)
        }
    }
    if (with_down) {
        enc_shexp_site(r, t, enc, single, p2.f, p2.off, dim, nsh, bp, r.bxb2, r.u_moe_nsh, r.u_dim, 0l)
    }
}

//! one shared-expert site of `rows` outputs over K `n`: the single row's GEMV, or the rows form over `r.nrows` rows at row stride `rows`
def private enc_shexp_site(r : StepRes; t : Model; enc : MetalComputeEncoder?; single : bool; fmt : KqFmt; woff, rows, n : int64;
                           bx, by, bn, bd : MetalBuffer?; ycol : int64) {
    if (single) {
        enc_site_gemv(enc, t, fmt, woff, rows, n, bx, by, bn, bd, uint64(ycol * 4l))
    } else {
        let twin = bx == r.bxb && r.xh_ok   //! the norm's f16 twin and rows8 table: the gate and up sites read them, no prep
        enc_batch_site(enc, t, rows_tier(r.nrows), fmt, woff, rows, n, rows, bx, by, bn, bd, bd, ycol, false, 0l, false,
            twin ? r.bxh : null, twin && r.xt_ok ? r.bxt : null, twin && r.xt_ok ? r.bxs : null)
    }
}

//! the rows forms' deltanet out projection over `r.nrows` rows, through the out plane's tag
def private enc_dn_out_rows(r : StepRes; t : Model; enc : MetalComputeEncoder?; l : int64; single : bool = false) {
    let dim = t.config.dim
    let di = t.config.ssm_d_inner
    if (r.fat && (single || r.nrows == 2l)) {   //! the fat chain: the out projection adds onto the residual stream
        enc_fat_out(r, t, enc, fmt_at(t.dnout_fmt, l), t.dnout_offs[l], di, r.bdn_o)
        return
    }
    if (single && hc_dn_out_scatters(r, t, l)) {   //! the hyper-connection row: the out projection scatters into the streams in its epilogue
        enc_q8_gemv_scatter(enc, t, t.dnout_offs[l], dim, r.bdn_o, r.bhc, r.bhc_inj_a, r.u_di, r.u_dim)
        return
    }
    site_rows(enc, t, single, fmt_at(t.dnout_fmt, l), t.dnout_offs[l], dim, di, r.bdn_o, r.bxb2, r.u_di, r.u_dim, r.nrows)
}

//! the single hyper-connection row's deltanet out projection scatters into the streams itself (`enc_q8_gemv_scatter`)
def private hc_dn_out_scatters(r : StepRes; t : Model; l : int64) : bool
    => r.hc && hc_gemv_scatter_serves(fmt_at(t.dnout_fmt, l), t.config.ssm_d_inner)

//! the verify rows' deltanet layer: the rows forms, the post-row0 state and history landing in
//! the shadow region (reject flips to it), the split tape recording the pre-scan operands
def private recurrent_verify(var e : VerifyLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; var dnli : int64&) {
    let c = t.config
    var r & = unsafe(*e.r)
    let cd = dn_conv_dim(c)
    let nvh = c.ssm_dt_rank
    var d = dn_stages_of(r, r.dn_split)
    d.mid = !r.dn_split
    enc_dn_proj_rows(r, t, enc, l)
    let fused = g_env_metal.dn_rows_fused && dn_rows_fused_serves(c, d)   //! the conv, the delta rule and the gate one dispatch; the tape reads the conv rows it stores
    if (r.dn_fold) {
        enc_dn_rows_fold(enc, t, l, dnli, d, DnFoldBind(tp = r.fold_tp != null ? r.fold_tp : r.bdn_qkv, tn = r.btape, pend = r.bfold_pend,
            tprev = uint(r.fold_pslot * uint64(dnli) / 4ul), tnew = uint(r.tape_slot * uint64(dnli) / 4ul)))
    } elif (fused) {
        enc_dn_rows_fused(enc, t, l, dnli, d)
    } else {
        enc_dn_front(enc, t, l, dnli, d)
    }
    if (r.dn_split && !r.dn_fold) {
        //! every group's operands in one dispatch: the groups hold the same rows, group g's from row g n, its slot g slots on
        let ng = long_length(g_v_groups)
        let n = g_v_groups[0].nr
        var ka = DnTapeArgs(cd = uint(cd), nvh = uint(nvh), n = uint(n), ng = uint(ng),
            ba_rows = r.dn_ba_rows ? 1u : 0u)
        enc_dn_tape(enc, r.bdn_cv, r.bdn_qkv, r.bdn_b, r.dn_ba_rows ? r.bdn_b : r.bdn_g, r.btape, r.tape_slot * uint64(dnli), ka,
            ng * n * max(cd, nvh))
    }
    if (!fused && !r.dn_fold) {
        enc_dn_back(enc, t, l, dnli, d)
    }
    enc_dn_out_rows(r, t, enc, l)
    dnli++
}

//! a group's `nr` beta and alpha rows from row `row0` against its tape slot at `tb`, as two copies of `nr * nvh` floats: the
//! [beta; alpha] rows' span in halves under `dn_ba_rows`, else a plane each; `back` copies the tape into the planes' first rows
def private enc_dn_tape_ba(var r : StepRes; enc : MetalComputeEncoder?; nvh, row0, nr : int64; tb : uint64; back : bool) {
    let n = nr * nvh
    let nvb = uint64(n * 4l)
    let rows_b = r.dn_ba_rows ? 2l : 1l
    let o0 = back ? 0ul : uint64(row0 * rows_b * nvh * 4l)
    let o1 = r.dn_ba_rows ? o0 + nvb : o0
    var b1 = r.dn_ba_rows ? r.bdn_b : r.bdn_g
    if (back) {
        enc_copy_row(enc, r.btape, tb, r.bdn_b, o0, r.u_tnvh, n)
        enc_copy_row(enc, r.btape, tb + nvb, b1, o1, r.u_tnvh, n)
    } else {
        enc_copy_row(enc, r.bdn_b, o0, r.btape, tb, r.u_tnvh, n)
        enc_copy_row(enc, b1, o1, r.btape, tb + nvb, r.u_tnvh, n)
    }
}

//! the MTP verify's layer encoder: k+1 rows over the same slab through the route table
struct private VerifyLayerEnc : LayerEncT {
    override site = @@site_verify
    override total = @@total_rows
    override residual = @@residual_rows
    override rms = @@rms_rows
    override add = @@add_rows
    override moe_args = @@moe_args_rows
    override rope_store = @@rope_store_verify
    override attention = @@attention_verify
    override recurrent = @@recurrent_verify
    override w13_fused = @@w13_fused_verify
    override panels = @@panels_verify
    override moe_g4_step = @@moe_g4_step_rows
}

// one verify-shaped B=2 layer (batch-form sites, same-slab brt row at l*32) — the trunk
// loop body, shared with the draft-slab warm (which runs it at l == n_layers)
[unused_argument(pos)]
def private encode_verify_layer(t : Model; var r : StepRes; enc : MetalComputeEncoder?; var brt : MetalBuffer?; l, pos : int64; var dnli : int64&) {
    r.brt = brt
    r.chain_pos = pos
    var e = VerifyLayerEnc(r = unsafe(addr(r)))
    e->encode(t, enc, l, dnli)
}

//! One speculative round's drafts beside the verify's truths, for the trace arms.
[cold_path]
def mtp_round_trace(tag : string; s : Session; pos, k, nr, a, vocab : int64) {
    let line : string = build_string() $(var w) {
        w |> write("{tag} round pos={pos} k={k} drafts=[")
        for (i in range64(k)) {
            w |> write("{s.mtp_vbatch[i + 1l]} ")
        }
        w |> write("] truths=[")
        for (i in range64(nr)) {
            w |> write("{argmax_row(s.mtp_logits_b, i, vocab)} ")
        }
        w |> write("] a={a}")
    }
    to_log(LOG_INFO, "{line}\n")
}

//! the block drafter's stages after the verify's picks: its device accept, and the count for the pass committed behind the verify
def private enc_verify_drafter_tail(enc : MetalComputeEncoder?; r : StepRes; dev_rows : MetalBuffer?; dev_accept, next : bool) {
    if (dev_accept) {
        invoke(g_v_accept.encode, enc, r.blog, r.bvarg, dev_rows, r.nrows)
    }
    if (next) {
        invoke(g_v_next.tail, enc, r.bvarg, dev_rows, r.bcap, r.nrows)
    }
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-verify-draft-warm"), arch(at="../ARCHITECTURE_GPU_MTP.md#verify-serial-encoder"), arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain")]
def private encode_verify_step(t : Model; var r : StepRes; dev_rows : MetalBuffer?; head, dev_accept : bool; commit : bool = true; ple_tail : bool = false;
                               next : bool = false) {
    let c = t.config
    let dim = c.dim
    let nr = r.nrows   //! every group's rows together
    let tiled_was = g_rows_tiled
    g_rows_tiled = true
    var brt = group_routes(t, r, nr)
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    kprof_begin()   //! the per-kernel profile times the step's nodes alone, a stage after a stage
    if (dev_rows != null) {   //! the ids a pass committed ahead on the queue wrote: queue order and the tracked buffer order the read
        enc_embed_dev(enc, t, dev_rows, 0ul, r.bx, 0ul, nr, r.u_dim, r.u_embscale)
    }
    if (g_v_chain_on) {
        if (!g_v_chain_held) {
            encode_draft_body(t, g_v_chain, enc, true)
            enc_argmax_two_pass(enc, g_v_chain.blog, g_v_chain.btok, g_v_chain.u_cls)
        }
        let xoff = uint64(dim * 4l)
        enc_embed_dev(enc, t, g_v_chain.btok, 0ul, r.bx, xoff, 1l, r.u_dim, r.u_embscale)
        enc_embed_dev(enc, t, g_v_chain.btok, 0ul, r.bcat, xoff, 1l, r.u_dim, r.u_embscale)
    }
    kprof_stage(enc, "draft: ")
    if (r.hc) {   // the rows' embeds open the wide residual rows; the mixers stand at the seams
        enc_hc_init(enc, r.bx, r.bhc, hc_init_args(c, nr), nr * hc_dim(c))
    } elif (!r.fat) {   //! the fat chain's first layer norms bx in its own prologue
        var bw_att0 = upload_region(unsafe(addr < void? >(t.fblob[t.rms_att_off])), uint64(dim * 4l))
        if (r.bxt != null) {
            enc_rms_bhxt(enc, r.bx, 0ul, bw_att0, r.bxb, r.u_dim, r.u_eps, r.bxh, r.bxt, r.bxs, nr)
            r.xh_ok = true
            r.xt_ok = true
        } elif (r.bxh != null) {
            enc_rms_bhx(enc, r.bx, 0ul, bw_att0, r.bxb, r.u_dim, r.u_eps, r.bxh, nr)
            r.xh_ok = true
            r.xt_ok = false
        } else {
            enc_rms_b(enc, r.bx, 0ul, bw_att0, r.bxb, r.u_dim, r.u_eps, nr)
        }
    }
    var dnli = 0l
    var pdeep = g_v_groups[0].pos   //! the chain's chunk count follows the DEEPEST group: a shallower count leaves the deep rows' partials unwritten
    for (g in g_v_groups) {
        pdeep = max(pdeep, g.pos)
    }
    for (l in range64(c.n_layers)) {
        encode_verify_layer(t, r, enc, brt.buf, l, pdeep, dnli)
    }
    enc_cls_tail_rows(t, r, enc, t.rms_final_off, r.blog, nr)
    if (r.bvarg != null) {
        enc_argmax_two_pass(enc, r.blog, r.bvarg, r.u_vocab, nr)
        enc_verify_drafter_tail(enc, r, dev_rows, dev_accept, next)
    }
    enc_sel_tail(t, r, enc, r.blog, nr)
    if (r.hc) {
        enc_copy_row(enc, r.bhc, 0ul, r.bhc_save, 0ul, r.u_hcd_tot, nr * hc_dim(c))
    } elif (r.bx_res != null) {
        enc_copy_row(enc, r.bx, 0ul, r.bx_res, 0ul, r.u_res_tot, nr * c.dim)
    }
    kprof_stage(enc, "verify: ")
    if (head) {
        enc_verify_head(t, r, enc, brt.buf, pdeep)
    }
    if (ple_tail) {
        enc_ple_ring_copy(enc, true)
        enc_commit_ple_rows(t, r, enc, 0l, nr)
    }
    kprof_end(enc, "head warm: ")
    metal_end_encoding(enc)
    metal_release(enc)
    if (commit) {
        metal_commit(cb)
    }
    r.committed = commit
    r.cb = cb
    pool_release(g_upool, brt.buf, brt.bytes)
    g_rows_tiled = tiled_was
}

//! the NextN head over the verify's rows after the trunk's: its carry hiddens, its prelude and its layer, whose K/V rows warm the
//! head's slab for its next draft
def private enc_verify_head(t : Model; var r : StepRes; enc : MetalComputeEncoder?; var brt : MetalBuffer?; pdeep : int64) {
    let c = t.config
    let dim = c.dim
    let nr = r.nrows
    // the head's carry hiddens from committed history: a group's row 0 takes its saved pre-draft hidden (cat row nr + its index), row i the verify's post-norm row i-1 (its residual row where the head reads the pre-norm hidden)
    let rowb = uint64(dim * 4l)
    if (r.hc) {
        for (g in g_v_groups) {
            for (i in range64(1l, g.nr)) {
                enc_copy_row(enc, r.bhc_save, uint64(g.row0 + i - 1l) * r.bytes_hcd, r.bhc_carry, uint64(g.row0 + i) * r.bytes_hcd, r.u_hcd, hc_dim(c))
            }
        }
    } else {
        for (gi in range64(long_length(g_v_groups))) {
            let g = g_v_groups[gi]
            enc_copy_row(enc, r.bcat, uint64(nr + gi) * rowb, r.bxb2, uint64(g.row0) * rowb, r.u_dim, dim)
            for (i in range64(1l, g.nr)) {
                enc_copy_row(enc, mtp_carry_pre(c) ? r.bx : r.bxf, uint64(g.row0 + i - 1l) * rowb, r.bxb2, uint64(g.row0 + i) * rowb, r.u_dim, dim)
            }
        }
    }
    enc_draft_head_rows(t, r, enc, r.bcat, nr)
    var dnw = 0l
    let fat_was = r.fat   //! the head's block reads the prelude's normed rows on the seamed chain: its planes are the head file's own
    r.fat = false
    encode_verify_layer(t, r, enc, brt, c.n_layers, pdeep, dnw)
    r.fat = fat_was
}

//! the draft head's rows prelude: [enorm(embed) ; hnorm(carry)] -> eh_proj -> the trunk-shaped block's
//! attention norm. `embed` holds the rows' raw embeds, bxb2 their carry hiddens; bx and bxb leave with the
//! projected rows and their norm
def private enc_draft_head_rows(t : Model; var r : StepRes; enc : MetalComputeEncoder?; embed : MetalBuffer?; nr : int64; single : bool = false) {
    let c = t.config
    let dim = c.dim
    if (r.hc) {   // the carries sit in bhc_carry as wide rows; the prelude lands the draft's wide rows in bhc
        hc_draft_prelude(t, r, enc, embed, nr)
        return
    }
    unsafe {
        var bw_en = upload_region(addr < void? >(t.fblob[t.mtp_enorm_off]), uint64(dim * 4l))
        norm_rows(enc, single, embed, bw_en, r.bh12, r.u_dim, r.u_eps, nr)
        var bw_hn = upload_region(addr < void? >(t.fblob[t.mtp_hnorm_off]), uint64(dim * 4l))
        norm_rows(enc, single, r.bxb2, bw_hn, r.bxb, r.u_dim, r.u_eps, nr)
        enc_cat2(enc, r.bcat, r.bh12, r.bxb, cat2_args(dim, nr), nr * dim)
        site_rows(enc, t, single, t.mtp_ehproj_fmt, t.mtp_ehproj_off, dim, 2l * dim, r.bcat, r.bx, r.u_dim2, r.u_dim, nr)
        var bw_att = upload_region(addr < void? >(t.fblob[t.rms_att_off + c.n_layers * dim]), uint64(dim * 4l))
        norm_rows(enc, single, r.bx, bw_att, r.bxb, r.u_dim, r.u_eps, nr)
    }
    r.xh_ok = false   //! the head's norm wrote bxb with no twin: the MTP layer's sites read the f32 rows
}

//! the rows classifier tail: the final norm at `norm_off` over bx, the classifier GEMM into `bcls`, then
//! per row the final-logit soft cap and the suppressed ids in the CPU order
def private enc_cls_tail_rows(t : Model; var r : StepRes; enc : MetalComputeEncoder?; norm_off : int64; bcls : MetalBuffer?; nr : int64;
                              hc_norm_off : int64 = -1l; hc_down_off : int64 = -1l; hc_up_off : int64 = -1l; single : bool = false) {
    let c = t.config
    let dim = c.dim
    let twin = !single && !r.hc && r.bxh != null && rows8_rows(nr) && metal_rows8_twin_fed(cls_fmt_of(t))   //! the rows8 site reads the norm's f16 twin, no prep
    if (r.hc) {   // the head mixer over every wide row stands where the final norm would (the trunk's, or the draft head's own)
        hc_mix_rows(r, t, enc, r.bhc, hc_norm_off >= 0l ? hc_norm_off : t.hc_head_norm_off,
            hc_down_off >= 0l ? hc_down_off : t.hc_head_down_off, hc_up_off >= 0l ? hc_up_off : t.hc_head_up_off, -1l,
            hc_head_site(c) + (hc_down_off >= 0l ? 1l : 0l), r.bxf, null)   //! a passed head mixer is the draft head's, the site past the trunk's
    } else {
        var bwfin = upload_region(unsafe(addr < void? >(t.fblob[norm_off])), uint64(dim * 4l))
        if (twin) {
            enc_rms_bhx(enc, r.bx, 0ul, bwfin, r.bxf, r.u_dim, r.u_eps, r.bxh, nr)
            r.xh_ok = false   //! the twin buffer holds the classifier norm's rows now, not bxb's
        } else {
            norm_rows(enc, single, r.bx, bwfin, r.bxf, r.u_dim, r.u_eps, nr)
        }
    }
    let cut = r.cls_rows > 0l && r.cls_rows < c.vocab_size   //! a draft step's rows under its cut: the lowest ids, the rows past them unscored
    site_rows(enc, t, single, cls_fmt_of(t), t.wcls_off, cut ? r.cls_rows : c.vocab_size, dim, r.bxf, bcls, r.u_dim, cut ? r.u_cls : r.u_vocab, nr, bxh = twin ? r.bxh : null)
    if (r.cls_epi) {
        enc_cls_epi_rows(enc, bcls, r.bsupp, c.vocab_size, nr, c.final_logit_softcap, int64(r.bytes_supp / 4ul))
    }
}

//! waits `cb`; under the wait-spin knob the calling thread spins on its GPU end time first, since a blocking wake returns late
def private wait_cb_spun(cb : MetalCommandBuffer?) {
    if (g_wait_spin) {
        let ts = ref_time_ticks()
        while (metal_command_buffer_gpu_end_time(cb) == 0.0lf && get_time_usec(ts) < WAIT_SPIN_CAP_US) {   // clock: control — the spin's 200 ms bound, not a reported time
        }
    }
    metal_wait_until_completed(cb)
}

//! waits the verify `r`; false = it failed, logged and declined. Each group's rows then land through
//! `verify_group_land`, by the caller that holds the group's session
def private finish_verify_step(r : StepRes) : bool {
    let ts_wait = prof_ticks()
    wait_cb_spun(r.cb)
    prof_add("mtp.verify.wait", ts_wait)
    let ok = !metal_command_buffer_failed(r.cb)
    g_msel_landed = ok ? r.sel_rows : 0l
    g_msel_landed_slot = r.sel_slot
    if (!ok) {
        to_log(LOG_ERROR, "dasLLAMA metal MTP verify: dispatch failed ({cb_error_text(r.cb)})\n")   // nolint:PERF028,PERF026 — error path, and the CPU fallback dwarfs the log
        decline(MetalDecodeDecline.gpu_error)
    }
    return ok
}

//! lands group `g`'s rows' logits into its stream `s`'s verify rows; accept/reject bookkeeping is the caller's
def private verify_group_land(t : Model; var s : Session; r : StepRes; g : MtpVerifyGroup; land_logits : bool) {
    let c = t.config
    unsafe {
        var lg = reinterpret<uint8?>(metal_buffer_contents(r.blog))
        let vb = c.vocab_size * 4l
        s.mtp_logits_b |> ensure_length(g.nr * c.vocab_size)
        if (land_logits) {
            memcpy(addr < void? >(s.mtp_logits_b[0]), reinterpret<void?>(lg + g.row0 * vb), uint64(g.nr * vb))
            memcpy(addr < void? >(s.mtp_logits[0]), reinterpret<void?>(lg + g.row0 * vb), uint64(vb))
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay"), arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#mtp-replay-form")]
def private encode_dn_replay(t : Model; var r : StepRes; gi : int64; nrun : int64; unwaited : bool; ple_tail : bool = false) {
    let c = t.config
    let cd = dn_conv_dim(c)
    let nvh = c.ssm_dt_rank
    let g = g_v_groups[gi]
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    kprof_begin()
    //! the group's taped rows come back at row 0 of the planes: one group replays at a time
    dn_grp_clear()
    dn_grp_push(0l, nrun, g.dn_sbase, g.dn_salt, g.dn_cbase, g.dn_calt)
    var tab = dn_grp_upload()
    var d = dn_stages_of(r, true)
    d.z = null
    d.grp = tab.buf
    d.ng = 1l
    d.npmax = nrun
    d.rows = nrun
    var dnli = 0l
    let cvb = uint64(g.nr * cd * 4l)
    let nvb = uint64(g.nr * nvh * 4l)
    let in_place = g_v_replay_tape && d.cvh == null   //! the stages read the tape slot where it lies: no copy back into the planes
    if (in_place) {
        g_v_replays_tape++
        d.qkv = r.btape
        d.cv = r.btape
        d.b = r.btape
        d.g = r.btape
    }
    for (l in range64(c.n_layers)) {
        if (!layer_is_recurrent(c, l)) {
            continue
        }
        let tb = g.tape_base + r.tape_slot * uint64(dnli)
        if (in_place) {
            d.cv_off = tb
            d.qkv_off = tb + cvb
            d.b_off = tb + 2ul * cvb
            d.g_off = r.dn_ba_rows ? d.b_off : d.b_off + nvb
        } else {
            enc_copy_row(enc, r.btape, tb, r.bdn_cv, 0ul, r.u_tcd, g.nr * cd)
            enc_copy_row(enc, r.btape, tb + cvb, r.bdn_qkv, 0ul, r.u_tcd, g.nr * cd)
            enc_dn_tape_ba(r, enc, nvh, 0l, g.nr, tb + 2ul * cvb, true)
        }
        enc_dn_hist(enc, c, dnli, d)
        enc_dn_back(enc, t, l, dnli, d)
        dnli++
    }
    if (ple_tail) {   //! the n-gram ring put back as it stood before the verify, then the committed rows into it
        enc_ple_ring_copy(enc, false)
        enc_commit_ple_rows(t, r, enc, gi, nrun)
    }
    kprof_end(enc, "replay: ")
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    g_v_replays++
    if (unwaited) {
        g_v_replays_unwaited++
        g_v_replay_cb = cb
        g_v_replay_tab = tab
        return
    }
    metal_wait_until_completed(cb)
    metal_release(cb)
    pool_release(g_upool, tab.buf, tab.bytes)
}

//! The round's commit at `pos` after `a` of `k` drafts: the host half (`mtp_round_commit_host`) and the region's watermark
def mtp_round_commit(var s : Session; pos, k, a : int64) {
    g_kv_regions[s.uid].watermark = pos + a + 1l
    mtp_round_commit_host(s, pos, k, a)
}

//! a stream's accept off the same-slab batch verify whose rows for it start at `r0`: the walk over its `kd` drafts, the take
//! and the commit at `pos` (traced under `trace`, the drafter's tag); returns the accepted count
def mtp_round_accept(c : Config; var s : Session; pos, kd, r0 : int64; trace : string = "") : int64 {
    let a = mtp_accept_walk(s, kd, c.vocab_size) $(vr) => sameslab_argmax(r0 + vr)
    if (!empty(trace)) {
        mtp_round_trace(trace, s, pos, kd, kd + 1l, a, c.vocab_size)
    }
    mtp_round_take(s, a, kd, c.dim)
    mtp_round_commit(s, pos, kd, a)
    return a
}

//! `s` has no region, or one short of `pos` or of a round's `k` drafts past it
def mtp_region_short(s : Session; pos, k : int64) : bool {
    return true if (!key_exists(g_kv_regions, s.uid))
    let mr = g_kv_regions[s.uid]
    return mr.watermark < pos || mr.cap_rows < pos + k + 1l
}

//! every group's rows' route entries (k base, v base, cap, cnt) per layer - the row at g.pos + i lands as row cnt - 1 of its
//! stream's slab, the bases route entries of the layer's slab - the rows past the groups filled with row 0's; returns the
//! pooled buffer and its byte size for the release
def private group_routes(t : Model; r : StepRes; nr : int64) : tuple<buf : MetalBuffer?; bytes : uint64> {
    let c = t.config
    g_vrt |> grow_resize((c.n_layers + c.n_layer_nextn) * ROUTE_ROW_WORDS * nr)
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        for (g in g_v_groups) {
            //! each group's layer bases follow ITS region's cap - a deeper stream's slice is taller than group 0's
            let lb = uint64(kv_region_lbase(t, r.kdt, g.cap, l))
            for (i in range64(g.nr)) {
                route_row_put(unsafe(addr(g_vrt[0])), l * nr + g.row0 + i, g.koff + lb, g.voff + lb, g.cap, g.pos + 1l + i)
            }
        }
    }
    var covered = 0l
    for (g in g_v_groups) {
        covered += g.nr
    }
    for (l in range64(c.n_layers + c.n_layer_nextn)) {
        for (i in range64(covered, nr)) {
            let e = (l * nr + i) * ROUTE_ROW_WORDS
            let e0 = (l * nr) * ROUTE_ROW_WORDS
            for (k in range64(ROUTE_ROW_WORDS)) {
                g_vrt[e + k] = g_vrt[e0 + k]
            }
        }
    }
    let bytes_rt = uint64((c.n_layers + c.n_layer_nextn) * nr) * ROUTE_ROW_BYTES
    var brt = pool_acquire_untracked(g_upool, g_dev, bytes_rt)
    unsafe {
        memcpy(metal_buffer_contents(brt), addr < void? >(g_vrt[0]), bytes_rt)
    }
    return (buf = brt, bytes = bytes_rt)
}

//! lands a draft row: when `hx` is given the head's own h_nextn as the stream's carry hidden (NOT a trunk hidden: the
//! warm's seam row must not consume it) and, when `lg` is given, the row's logits
def private land_draft_row(t : Model; var s : Session; hx, lg : void?) {
    let c = t.config
    unsafe {
        if (hx != null) {
            memcpy(addr < void? >(s.mtp_h[0]), hx, mtp_h_dim(c) * 4l)
            s.mtp_h_pos1 = 0l
        }
        if (lg != null) {
            memcpy(addr < void? >(s.logits[0]), lg, c.vocab_size * 4l)
        }
    }
}

var private g_msel_words : MetalBuffer?   //! the rows' ask words (SEL_WORDS a row, MTP_MAX_ROWS rows), host-poked a step
var private g_msel_hdr : MetalBuffer?     //! the landing's four planes, a row a slot up to MTP_MAX_ROWS: pointers into them are the landing
var private g_msel_ids : MetalBuffer?
var private g_msel_vals : MetalBuffer?
var private g_msel_rec : MetalBuffer?
var private g_msel_ask = false            //! the next classifier tail of `g_msel_ask_rows` rows lands its selection
var private g_msel_ask_rows = 0l
var private g_msel_landed = 0l            //! the rows the last landed step's selection covered (0 = its rows alone)
var private g_msel_landed_slot = 0l       //! the landing row the last landed step's rows start at
var private g_msel_slot_next = 0l         //! the slot the next single-row tail lands in (0 / 1 alternating)
var private g_msel_installed = false


def private msel_alloc() {
    return if (g_msel_words != null)
    let nb = MTP_MAX_ROWS
    g_msel_words = metal_new_buffer(g_dev, uint64(SEL_WORDS * 4l * nb))
    g_msel_hdr = metal_new_buffer(g_dev, uint64(SEL_HDR * 4l * nb))
    g_msel_ids = metal_new_buffer(g_dev, uint64(SEL_CAP * 4l * nb))
    g_msel_vals = metal_new_buffer(g_dev, uint64(SEL_CAP * 4l * nb))
    g_msel_rec = metal_new_buffer(g_dev, uint64(SEL_RECENT * 4l * nb))
}

//! the landing's buffers released with the driver's kernels
def metal_sel_release() {
    release_handles(g_msel_words, g_msel_hdr, g_msel_ids, g_msel_vals, g_msel_rec)
    g_msel_words = null
    g_msel_hdr = null
    g_msel_ids = null
    g_msel_vals = null
    g_msel_rec = null
    g_msel_ask = false
    g_msel_landed = 0l
}

//! RdecSelAskFn: the next command of `nrows` rows lands the selection; false where the device has no selection pipeline
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#metal-selection-landing")]
def private metal_sel_ask(nrows : int64; words : array<uint>) : bool {
    return false if (g_dev == null || g_pso_cls_select == null)
    verify(nrows >= 1l && nrows <= MTP_MAX_ROWS && long_length(words) >= SEL_WORDS * nrows, "metal_sel_ask: rows past the landing's planes, or words short of them")
    msel_alloc()
    unsafe {
        memcpy(metal_buffer_contents(g_msel_words), addr < void? >(words[0]), SEL_WORDS * 4l * nrows)
    }
    g_msel_ask = true
    g_msel_ask_rows = nrows
    return true
}

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#metal-selection-landing")]
def private metal_sel_landing() : SelLanding {
    var l : SelLanding
    g_msel_ask = false   //! an ask no command took dies here, never on a later command
    return l if (g_msel_landed == 0l || g_msel_hdr == null)
    unsafe {
        l.rows = g_msel_landed
        l.cap = SEL_CAP
        l.recent_cap = SEL_RECENT
        let slot = int(g_msel_landed_slot)
        l.hdr = reinterpret<uint const?>(metal_buffer_contents(g_msel_hdr)) + slot * int(SEL_HDR)
        l.ids = reinterpret<uint const?>(metal_buffer_contents(g_msel_ids)) + slot * int(SEL_CAP)
        l.vals = reinterpret<float const?>(metal_buffer_contents(g_msel_vals)) + slot * int(SEL_CAP)
        l.rec = reinterpret<float const?>(metal_buffer_contents(g_msel_rec)) + slot * int(SEL_RECENT)
    }
    return l
}

[unused_argument(row0, nrows, dst), arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#metal-selection-landing")]
def private metal_sel_land_rows(row0, nrows : int64; var dst : array<float>) {}

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#metal-selection-landing")]
def private msel_install() {
    return if (g_msel_installed)
    install_rdec_select(@@metal_sel_ask, @@metal_sel_landing, @@metal_sel_land_rows)
    g_msel_installed = true
}

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#metal-selection-landing")]
def private enc_sel_tail(t : Model; var r : StepRes; enc : MetalComputeEncoder?; bcls : MetalBuffer?; nrows : int64) {
    r.sel_rows = 0l
    return if (!g_msel_ask || g_msel_ask_rows != nrows)
    g_msel_ask = false
    var ka = GkClsSelArgs(vocab = uint(r.cls_rows > 0l ? r.cls_rows : t.config.vocab_size))   //! a draft step's selection reads the rows under its cut
    if (nrows == 1l) {   //! the single row alternates its slot: the chained step's tail lands while the host still reads this step's row
        ka.row0 = uint(g_msel_slot_next)
        r.sel_slot = g_msel_slot_next
        g_msel_slot_next = 1l - g_msel_slot_next
    }
    enc_cls_select(enc, bcls, g_msel_words, g_msel_hdr, g_msel_ids, g_msel_vals, g_msel_rec, ka, nrows)
    r.sel_rows = nrows
}

var private g_v_rd : StepRes           //! the verify step the seat parked for the round's reject: the recurrent replay reads its tape, the ring's restore its rows
var private g_v_parked = false
var private g_v_park_uid = 0ul
var private g_v_park_pos = 0l
var private g_v_park_n = 0l
var private g_v_ring_save : MetalBuffer?   //! an n-gram model's conv ring as it stood before the parked verify committed its rows
var private g_v_ring_u : MetalBuffer?
var private g_v_ring_bytes = 0ul
var private g_v_replay_cb : MetalCommandBuffer?   //! the parked step's recurrent replay, committed unwaited: it reads the step's tape
var private g_v_replay_tab : tuple<buf : MetalBuffer?; bytes : uint64>   //! ... and its group table
var private g_v_replay_unwaited = g_env_metal.replay_unwaited
var private g_v_replays = 0l
var private g_v_replays_unwaited = 0l
var private g_v_replay_tape = g_env_metal.replay_tape
var private g_v_replays_tape = 0l
var private g_v_commit_one = g_env_metal.commit_one   //! an n-gram model's ring save and rows ride the verify's buffer, its restore the replay's
var private g_v_commit_one_rounds = 0l

var private g_copy_sizes : table<uint64; MetalBuffer?>   //! a copy command's uniforms, one a distinct run length: a pool page's rows repeat one
let private DEVICE_COPY_RUN = 0x40000000ul   //! the bytes one copy dispatch moves at the most
var private g_copy_run = DEVICE_COPY_RUN     //! ... as a cell probes it: a copy of test size in several dispatches

//! Test probe: the bytes one copy dispatch moves (0 = `DEVICE_COPY_RUN`), a multiple of 4
def public set_metal_device_copy_run_probe_(bytes : uint64) {
    g_copy_run = bytes == 0ul ? DEVICE_COPY_RUN : bytes
}

def public get_metal_device_copy_run_probe_() : uint64 => g_copy_run

//! `spans` copied on the device as one command, run to its end (`register_device_copy`): K/V rows between a region and a
//! pool page, a recurrent checkpoint row
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-region-arena")]
def private device_copy_run(spans : array<DeviceCopy>) {
    return if (empty(spans))
    if (!metal_decode_init()) {
        panic("dasLLAMA metal: a device copy found no decode kernels")
    }
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    g_copy_sizes |> clear()
    for (sp in spans) {
        var at = 0ul
        while (at < sp.bytes) {
            let n = min(sp.bytes - at, g_copy_run)
            if (!key_exists(g_copy_sizes, n)) {
                g_copy_sizes[n] = uniform_u32(uint(n))
            }
            var un = g_copy_sizes[n]
            enc_copy_bytes(enc, sp.src, sp.soff + at, sp.dst, sp.doff + at, un, int64(n))
            at += n
        }
    }
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    if (metal_command_buffer_failed(cb)) {
        panic("dasLLAMA metal: a device copy failed: {cb_error_text(cb)}")
    }
    metal_release(cb)
    for (un in values(g_copy_sizes)) {
        pool_release(g_upool, un, 4ul)
    }
    g_copy_sizes |> clear()
}

//! `runs` of raw indexer keys moved between pool pages and the planes at `qoff` and `qpool` as one command, run to its end
//! (`register_qsa_pool_keys`): down out of the raw plane, or `up` into it and then every indexer layer's blocks of
//! positions [0, pooled) pooled off it; false, nothing moved, where the stamps did not build
[cold_path, arch(at="../ARCHITECTURE_GPU_METAL_QSA.md#metal-qsa")]
def private qsa_pool_keys_run(t : Model; runs : array<QsaPageRun>; qoff, qpool : uint64; cap, pooled : int64; up : bool) : bool {
    return false if (!metal_decode_init() || g_pso_qsa_rows_move == null || g_pso_qsa_key_pool == null)
    return true if (empty(runs))
    let c = t.config
    let slots = qsa_slot_count(c)
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    for (run in runs) {
        var ma = QsaMoveArgs(hs = uint(c.indexer_head_size), slots = uint(slots), seq = uint(cap), pos0 = uint(run.pos0),
            rows = uint(run.rows), up = up ? 1u : 0u)
        enc_qsa_rows_move(enc, g_arena, qoff, run.buf, run.boff, ma, run.rows * slots * c.indexer_head_size)
    }
    if (up && pooled > 0l) {
        let tab = metal_qsa_rope_tab(t, pooled)
        for (l in range64(c.n_layers + c.n_layer_nextn)) {
            continue if (!layer_is_qsa(c, l))
            let gk = plane_of(g_dev, t, t.fblob, t.idx_kn_offs[l])
            var pa = metal_qsa_args(c, qsa_layer_slot(c, l), cap, 0l, pooled, 0l, 0l)
            enc_qsa_key_pool(enc, g_arena, qoff, g_arena, qpool, gk.buf, gk.boff, tab.bcos, 0ul, tab.bsin, 0ul, pa, pooled)
        }
    }
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    if (metal_command_buffer_failed(cb)) {
        panic("dasLLAMA metal: an indexer key move failed: {cb_error_text(cb)}")
    }
    metal_release(cb)
    return true
}

[init]
def private device_copy_register {
    register_device_copy(@@device_copy_run)
    register_decode_init(@@metal_decode_init)
    register_qsa_pool_keys(@@qsa_pool_keys_run)
}

//! The fold a landed verify owes its session's recurrent slot: the verify's tape and the rows of it the walk kept. The
//! slot's stored state stands at `pos`, its position at `pos + pend`.
struct DnOwed {
    tape : MetalBuffer?
    bytes : uint64     //! the tape's pool size
    slot : uint64      //! a layer's slot of it, bytes
    rows : int64       //! the rows a slot is laid out for
    pend : int64
    uid : uint64
    pos : int64
    layers : int64
    ka : DnArgs        //! the trunk's recurrent geometry
    cb : MetalCommandBuffer?   //! the fold running alone, committed and not yet waited; null = not begun
    bgrp : MetalBuffer?        //! ... its group table
    bpend : MetalBuffer?       //! ... and its owed table
}

var private g_v_owed : DnOwed
var private g_v_dn_fold = g_env_metal.dn_fold

//! a single stream's recurrent verify stores no shadow state and its kept rows fold (default), or it stores the shadow region
//! and a reject replays (the A/B rail); a fold already owed is settled first
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold")]
def public set_metal_dn_fold(on : bool) {
    dn_fold_settle()
    g_v_dn_fold = on
}

//! the knob `set_metal_dn_fold` last wrote
def public get_metal_dn_fold : bool => g_v_dn_fold
var private g_v_folds = 0l
var private g_v_fold_alone = 0l

//! the verifies that folded the previous round's kept rows at their head, and the folds that ran alone, since the process began
def public metal_verify_folds : tuple<adopted : int64; alone : int64> => (adopted = g_v_folds, alone = g_v_fold_alone)

def private dn_owed_release(var o : DnOwed&) {
    return if (o.tape == null)
    pool_release(g_pool, o.tape, o.bytes)
    o.tape = null
}

//! a verify of `n` rows over the trunk `c` runs the fold stamp
def private dn_fold_serves(c : Config; n : int64) : bool
    => (g_v_dn_fold && g_env_metal.dn_rows_fused && g_pso_dn_rows_fold != null && c.recr_mask != 0ul && !has_ple_ngram(c)
        && c.ssm_d_state <= 128l && c.ssm_d_state % 32l == 0l && n <= DN_ROWS_FUSED_MAX)

//! the verify step `r` runs the fold stamp: the fold serves the trunk (`serves`, `dn_fold_serves`) and the step's stages are the fused rows'
def private dn_fold_step(c : Config; var r : StepRes; serves : bool) : bool => serves && dn_rows_fused_serves(c, dn_stages_of(r, true))

//! the owed fold leaves for the verify of `uid` at `pos` that folds it at its head (`fold`: the verify runs the fold stamp);
//! none where it is not that verify's to take
def private dn_fold_take(fold : bool; uid : uint64; pos : int64) : DnOwed {
    return DnOwed() if (!fold || !dn_fold_adoptable(uid, pos))
    var carry = g_v_owed
    g_v_owed = DnOwed()
    dn_slot_owes(false)
    return carry
}

//! the finished verify's head folded the rows of `carry` into the slot's second region: it is `uid`'s state at `pos`
def private dn_fold_taken(var carry : DnOwed&; uid : uint64; pos : int64) {
    return if (carry.tape == null)
    dn_slot_flip(uid, pos)
    dn_owed_release(carry)
    g_v_folds++
}

//! the owed fold is `uid`'s, up to `pos`, not begun alone, over a slot resident there: a verify of `uid` at `pos` folds it at its head
def private dn_fold_adoptable(uid : uint64; pos : int64) : bool
    => g_v_owed.tape != null && g_v_owed.cb == null && g_v_owed.uid == uid && g_v_owed.pos + g_v_owed.pend == pos && dn_slot_resident_at(uid, pos)

//! the landed verify `r`'s tape leaves the step: its `n` rows are owed to `uid`'s slot, whose stored state stands at `pos`
def private dn_fold_owe(c : Config; var r : StepRes; uid : uint64; pos, n : int64) {
    g_v_owed = DnOwed(tape = r.btape, bytes = r.tape_slot * uint64(r.n_dn_taped), slot = r.tape_slot, rows = n, pend = n, uid = uid,
        pos = pos, layers = r.n_dn_taped, ka = dn_args(c, 0l, false))
    r.btape = null
    dn_slot_owes(true)
}

//! The fold `o` begun alone: its kept rows into the region's live region in place, one buffer committed with no wait. A region
//! no longer resident at the owed position takes nothing.
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold")]
def private dn_fold_alone_commit(var o : DnOwed&) {
    return if (o.cb != null || o.pend <= 0l || !dn_slot_resident_at(o.uid, o.pos + o.pend))
    let offs = dn_slot_region_offs(o.uid, dn_slot_cur(o.uid))
    o.bgrp = scalar_buffer(pool_acquire_untracked(g_upool, g_dev, DN_GRP_BYTES), dn_grp_words(0l, 0l, offs.state_off, offs.state_off, offs.conv_off, offs.conv_off))
    o.bpend = scalar_buffer(pool_acquire_untracked(g_upool, g_dev, 16ul), uint4(uint(o.pend), 0u, uint(o.rows), 0u))
    o.cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(o.cb)
    for (dnli in range64(o.layers)) {
        var ka = o.ka
        ka.sslice = uint(dnli) * ka.nvh * ka.ds * ka.ds
        ka.cslice = uint(dnli) * (ka.dconv - 1u) * ka.cd
        ka.tprev = uint(o.slot * uint64(dnli) / 4ul)
        enc_dn_fold_alone(enc, ka, o.bgrp, DnFoldBind(tp = o.tape, tn = o.tape, pend = o.bpend))
    }
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(o.cb)
    g_v_fold_alone++
}

//! the fold begun alone waited and its tables handed back; a failed one drops the session's recurrent slot
def private dn_fold_alone_retire(var o : DnOwed&) {
    return if (o.cb == null)
    dn_cb_retire(o.cb, o.uid, "MTP: the recurrent fold")
    pool_release(g_upool, o.bgrp, DN_GRP_BYTES)
    pool_release(g_upool, o.bpend, 16ul)
}

//! The owed fold settled - run alone where it was not begun, waited - and its tape handed back: what any reader of the region
//! takes but the session's next verify, which folds a fold not yet begun at its own head.
[hot_path, arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#mtp-dn-fold")]
def private dn_fold_settle {
    return if (g_v_owed.tape == null)
    var o = g_v_owed
    g_v_owed = DnOwed()
    dn_slot_owes(false)
    dn_fold_alone_commit(o)
    dn_fold_alone_retire(o)
    dn_owed_release(o)
}

//! a verify seat that took the owed fold as `carry` declines: the fold goes back and runs alone
def private dn_fold_decline(var carry : DnOwed&) {
    if (carry.tape != null) {
        g_v_owed = carry
        carry.tape = null
        dn_slot_owes(true)
    }
    dn_fold_settle()
}

//! an n-gram model's commit stage folded into the buffers it follows (on), or its ring copies in buffers of their own, each
//! waited (default off: the A/B rail)
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#commit-one")]
def public set_metal_commit_one(on : bool) {
    if (on != g_v_commit_one) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: set_metal_commit_one({on}) - an n-gram model's speculative commit {on ? "rides the verify's and the replay's buffers" : "runs five waited buffers"}\n")
    }
    g_v_commit_one = on
}

//! the verify lands and rollbacks whose n-gram ring copies rode the verify's or the replay's buffer, since the process began
def public metal_commit_one_rounds : int64 => g_v_commit_one_rounds

//! a rejected round's recurrent replay reads the verify's tape slot in place (default), or copies it back into the stage
//! planes first (the A/B rail)
def public set_metal_replay_tape(on : bool) {
    if (on != g_v_replay_tape) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: set_metal_replay_tape({on}) - a rejected round's recurrent replay {on ? "reads the tape slot in place" : "copies the tape slot back into the stage planes first"}\n")
    }
    g_v_replay_tape = on
}

//! the knob `set_metal_replay_tape` last wrote
def public get_metal_replay_tape : bool => g_v_replay_tape

//! the recurrent replays whose stages read the tape in place, since the process began
def public metal_verify_replays_in_place : int64 => g_v_replays_tape

//! a rejected round's recurrent replay committed unwaited, retired with the parked step it reads (default), or waited in the
//! rollback seat (the A/B rail)
def public set_metal_replay_unwaited(on : bool) {
    if (on != g_v_replay_unwaited) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: set_metal_replay_unwaited({on}) - a rejected round's recurrent replay is {on ? "committed unwaited" : "waited in the rollback seat"}\n")
    }
    g_v_replay_unwaited = on
}

//! the knob `set_metal_replay_unwaited` last wrote
def public get_metal_replay_unwaited : bool => g_v_replay_unwaited

//! the recurrent replays the rollback seat encoded, and of them those committed unwaited, since the process began
def public metal_verify_replays : tuple<total : int64; unwaited : int64> => (total = g_v_replays, unwaited = g_v_replays_unwaited)

//! the failed recurrent buffer `cb` logged as `what` and `uid`'s recurrent slot dropped
[cold_path]
def private dn_cb_failed_drop(cb : MetalCommandBuffer?; uid : uint64; what : string) {
    to_log(LOG_ERROR, "dasLLAMA metal {what} failed ({cb_error_text(cb)}) - the session's recurrent slot drops\n")
    dn_slot_drop(uid)
}

//! the recurrent buffer `cb` waited and released; a failed one logged as `what` and `uid`'s recurrent slot dropped
def private dn_cb_retire(var cb : MetalCommandBuffer?&; uid : uint64; what : string) {
    metal_wait_until_completed(cb)
    if (metal_command_buffer_failed(cb)) {
        dn_cb_failed_drop(cb, uid, what)
    }
    metal_release(cb)
    cb = null
}

//! the unwaited replay waited and its table handed back; a failed one drops the session's recurrent slot, which is then
//! neither live nor re-derivable
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#mtp-replay-form")]
def private replay_retire {
    return if (g_v_replay_cb == null)
    dn_cb_retire(g_v_replay_cb, g_v_park_uid, "MTP rollback: the recurrent replay")
    pool_release(g_upool, g_v_replay_tab.buf, g_v_replay_tab.bytes)
    g_v_replay_tab = (buf = null, bytes = 0ul)
}

//! `settle` false leaves the owed fold standing: the seat that parks nothing more - a verify about to fold it, the rollback
//! that sized it
def private mtp_verify_unpark(settle : bool = true) {
    if (settle) {
        dn_fold_settle()
    }
    return if (!g_v_parked)
    replay_retire()
    release_step(g_v_rd)
    ple_ring_release()
    g_v_parked = false
    g_v_park_multi = false
    g_v_park_uid = 0ul
    g_v_groups |> clear()
}

//! A released session's parked groups leave: no rollback names its uid again. The park goes with its
//! last live group
[cold_path]   // a session's release
def private mtp_verify_released(uid : uint64) {
    if (g_v_owed.uid == uid) {   //! no reader comes for the session's state: a fold not begun is dropped, not run
        dn_fold_alone_retire(g_v_owed)
        dn_owed_release(g_v_owed)
        g_v_owed = DnOwed()
        dn_slot_owes(false)
    }
    return if (!g_v_parked)
    var live = 0
    for (g in g_v_groups) {
        g.uid = g.uid == uid ? 0ul : g.uid
        live += g.uid != 0ul ? 1 : 0
    }
    mtp_verify_unpark() if (live == 0)
}

[init]
def private mtp_verify_release_register {
    register_session_release_listener(@@mtp_verify_released)
}

//! the cold reason that stands for a stream's whole life, said once a process at warning level
let private COLD_SHAPE = "the verify declines the model's shape or the session's codec"
var private g_cold_said : table<string>

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def private metal_mtp_cold_why(t : Model; s : Session; pos, k : int64) : string {
    let c = t.config
    var why = ""
    if (g_dev == null) {
        why = "no device"
    } elif (!metal_mtp_verify_ok(t, s)) {
        why = COLD_SHAPE
    } elif (c.recr_mask != 0ul && !dn_slot_at(s.uid, pos)) {
        why = "the recurrent slot does not stand at the round's position"   //! the verify scans the decode slot's live region
    } elif (!key_exists(g_kv_regions, s.uid)) {
        why = "the session has no K/V region"
    } else {
        let kmr = g_kv_regions[s.uid]
        if (kmr.watermark < pos) {
            why = "the region's watermark sits below the round"
        } elif (kmr.cap_rows < pos + k + 1l) {
            why = "the slab holds fewer rows than the round's"
        }
    }
    if (why == COLD_SHAPE && !key_exists(g_cold_said, why)) {
        g_cold_said |> insert(why)
        to_log(LOG_WARNING, "dasLLAMA metal: a stream's speculative rounds run as plain steps - {why} (said once)\n")
    }
    if (!empty(why) && g_env_mtp_debug == "cold") {
        let dnp = c.recr_mask != 0ul && key_exists(g_dn_slots, s.uid) ? g_dn_slots[s.uid].pos : -1l
        let wm = key_exists(g_kv_regions, s.uid) ? g_kv_regions[s.uid].watermark : -1l
        to_log(LOG_INFO, "mtp cold: {why} (pos={pos} k={k} h_pos1={s.mtp_h_pos1} dn_pos={dnp} watermark={wm})\n")
    }
    return why
}

var private g_v_chain : StepRes   //! the depth-1 round's parked draft step: encoded ahead of the verify on its encoder, its winner in `btok`
var private g_v_chain_on = false
var private g_v_chain_held = false   //! ... committed at the draft seat as a command buffer of its own: the verify is encoded while it runs
var private g_chain_hold = g_env_metal.mtp_hold_draft   //! a depth-1 round on an n-gram model holds its draft (`set_metal_mtp_hold_draft`)
var private g_chain_held_rounds = 0l

//! the depth-1 rounds whose verify was encoded while their draft ran, since load
def public metal_mtp_held_rounds() : int64 => g_chain_held_rounds

//! false: a depth-1 round on an n-gram model waits its draft and reads its logits before the verify is encoded (the A/B rail)
def public set_metal_mtp_hold_draft(on : bool) {
    g_chain_hold = on
}

def public get_metal_mtp_hold_draft : bool => g_chain_hold
var private g_v_chain_tok = 0l   //! ... and the draft's inputs, for the slow draft where the verify cannot take the parked step
var private g_v_chain_row = 0l
var private g_v_dev_rows : MetalBuffer?   //! the next verify's row ids on the device ([n] uint, the anchor at 0); null = the host's
var private g_v_dev_rows_t0 = 0l          //! ... armed at
var private g_v_dev_accept = false        //! ... and its greedy accept lands on the device
var private g_v_dev_live : MetalBuffer?   //! ... and its live rows' word (a block drafter's kept depth); null = every row

//! A block drafter's device accept: `encode` puts it on the verify's encoder after the rows' picks (`bvarg`) over their logits
//! (`blog`) and the device row ids (`ids`), landing [the count, the next anchor, every row's pick] in `words` and the committed
//! row's logits in `row`
struct MetalVerifyAccept {
    encode : function<(enc : MetalComputeEncoder?; blog, bvarg, ids : MetalBuffer?; nr : int64) : void>
    words : MetalBuffer?
    row : MetalBuffer?
}
var private g_v_accept : MetalVerifyAccept
var private g_v_accept_set = false

//! the attached block drafter's device accept, its landing buffers the drafter's own until `metal_verify_accept_unregister`
def metal_verify_accept_register(var acc : MetalVerifyAccept) {
    g_v_accept <- acc
    g_v_accept_set = true
}

//! A block drafter's pass ahead of the verify's wait: `prepare` builds the next round's pass before the verify of `n` rows at
//! `pos` is encoded (false = not this round), `tail` encodes the round's count and the captures' hand-over after the rows' picks
//! (`ids` the rows' device ids, `bcap` the capture image of `nr` rows), `committed` follows the verify's commit
struct MetalVerifyNext {
    prepare : function<(t : Model; var s : Session; pos, n : int64) : bool>
    tail : function<(enc : MetalComputeEncoder?; picks, ids, bcap : MetalBuffer?; nr : int64) : void>
    committed : function<() : void>
}
var private g_v_next : MetalVerifyNext
var private g_v_next_set = false
var private g_v_next_ran = false   //! the last verify seat committed a pass behind its verify: the device idles for no host step after it

//! the attached block drafter's pass ahead, until `metal_verify_next_unregister`
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#pass-ahead")]
def metal_verify_next_register(var nxt : MetalVerifyNext) {
    g_v_next <- nxt
    g_v_next_set = true
}

//! a greedy single-stream round off device rows (`dev`), its verify committed as it is encoded (neither `late` nor behind a
//! `held` draft), hands its count to the pass committed behind the verify `r` of `n` rows at `pos`: the drafter built that pass, true
def private verify_next_prepare(t : Model; var s : Session; r : StepRes; dev, late, held : bool; pos, n : int64) : bool
    => (g_v_next_set && dev && !late && !held && r.bvarg != null && r.bcap != null && !r.png && !r.hc && mtp_seat_accept_walk_asked()
        && invoke(g_v_next.prepare, t, s, pos, n))

//! the verify is committed, with a pass to follow it where `next`
def private verify_next_committed(next : bool) {
    g_v_next_ran = next
    if (next) {
        invoke(g_v_next.committed)
    }
}

def metal_verify_next_unregister() {
    g_v_next_set = false
    g_v_next = MetalVerifyNext()
}

def metal_verify_accept_unregister() {
    g_v_accept_set = false
    g_v_accept = MetalVerifyAccept()
    g_v_dev_accept = false
}

//! The last verify's host split: from the device rows' arming to the seat, the seat's prep up to the encode, the encode and
//! commit, the commit to the wait's return, the landing; and its command buffer's driver and GPU windows (seconds, one clock)
struct MetalVerifySplit {
    rows : int64   //! the verify's rows: the anchor and the round's drafts
    to_seat_us : int64
    retire_us : int64   //! ... of the prep: the parked step and its replay retired, the pending step finished
    dn_us : int64       //! ... the recurrent slot's prepare
    prep_us : int64
    enc_us : int64
    wait_us : int64
    land_us : int64
    kernel_start : double
    kernel_end : double
    gpu_start : double
    gpu_end : double
}
var private g_v_split : MetalVerifySplit

//! the last verify's host split and GPU window
def metal_verify_split : MetalVerifySplit => g_v_split

//! the next verify embeds its rows off the ids in `ids`, which a command buffer committed ahead of it on the queue writes (a block
//! drafter's pass with its selector), and with `accept` lands the registered device accept where the round asks a greedy one;
//! null = the host's token list again
def metal_verify_rows_on_device(var ids : MetalBuffer?; accept : bool = false; late : bool = false; var live : MetalBuffer? = null) {
    g_v_dev_live = ids != null ? live : null
    g_v_dev_rows = ids
    g_v_dev_rows_t0 = ref_time_ticks()
    g_v_dev_accept = accept && ids != null
    g_v_dev_late = late && ids != null && g_v_early_land_set
}

//! the verify embeds its rows off device ids for `t`: the table gathers on the device, and no n-gram side input or hyper-connection
//! carry reads the host's rows before the join
def metal_verify_takes_device_rows(t : Model) : bool => emb_dev_gather_ok(t) && !has_ple_ngram(t.config) && !t.config.hyper_conn

//! ... or, for a model whose n-gram side input or hyper-connection trunk reads the host's rows, with the verify's command buffer
//! encoded ahead and committed once the ids land on the host and the side rows are poked (`metal_verify_rows_on_device` with `late`)
def metal_verify_takes_device_rows_late(t : Model) : bool => emb_dev_gather_ok(t) && g_v_early_land_set

var private g_v_dev_late = false   //! the next verify on device ids commits after `g_v_early_land` lands them on the host
var private g_v_early_land : function<(var drafts : array<int64>; nd : int64) : bool>
var private g_v_early_land_set = false

//! the block drafter's early land: waits the held pass and lands its `nd` picks into drafts[1 ..] (false = the pass failed), the
//! late verify's hook until `metal_verify_early_land_unregister`
def metal_verify_early_land_register(fn : function<(var drafts : array<int64>; nd : int64) : bool>) {
    g_v_early_land = fn
    g_v_early_land_set = true
}

def metal_verify_early_land_unregister() {
    g_v_early_land_set = false
    g_v_dev_late = false
}

var private g_v_late_rounds = 0l

//! the verifies encoded ahead of their held pass and committed after its picks landed on the host, since the process began
def public metal_verify_late_rounds : int64 => g_v_late_rounds

def private chain_draft_drop() {
    return if (!g_v_chain_on)
    if (g_v_chain_held) {   //! a draft in flight still reads the buffers the release hands back
        metal_wait_until_completed(g_v_chain.cb)
    }
    release_step(g_v_chain)
    g_v_chain_on = false
    g_v_chain_held = false
}

//! whether a round's draft can run ahead of its verify with no logits read back: the round asks the pick alone (greedy, no chain
//! cut) at depth 1 and the table gathers the winner on the device
def private chain_draft_round(t : Model; s : Session; pick_only : bool) : bool
    => pick_only && mtp_depth_for(s, get_mtp_depth()) == 1l && emb_dev_gather_ok(t)

//! whether such a draft can ride the verify's command buffer: no n-gram side input reads the host's tokens before the join
def private can_park_chain_draft(t : Model; s : Session; pick_only : bool) : bool
    => chain_draft_round(t, s, pick_only) && !has_ple_ngram(t.config)

//! ... or, on an n-gram side-input model, as a command buffer of its own that the verify is encoded behind: the same round, the
//! draft committed at its seat
def private can_hold_chain_draft(t : Model; s : Session; pick_only : bool) : bool
    => g_chain_hold && chain_draft_round(t, s, pick_only) && has_ple_ngram(t.config)

[hot_path, arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain")]   //! per draft row
def private metal_mtp_draft_seat(t : Model; var s : Session; token, row : int64; pick_only : bool) : int64 {
    mtp_verify_unpark()
    chain_draft_drop()
    msel_install()
    let hold = can_hold_chain_draft(t, s, pick_only)
    if (hold || can_park_chain_draft(t, s, pick_only)) {
        var rd = metal_draft_step_open(t, s, token, row + 1l, s.n_past)
        if (!rd.gpu_logits) {
            release_step(rd)
            return -1l
        }
        rd.btok = pool_acquire(g_pool, g_dev, 64ul)
        if (hold) {
            encode_draft_step(t, rd, true, true)
        }
        g_v_chain = rd
        g_v_chain_on = true
        g_v_chain_held = hold
        g_v_chain_tok = token
        g_v_chain_row = row
        return token
    }
    return -1l if (!metal_mtp_draft_forward(t, s, token, row + 1l, false, s.n_past))
    return parallel_argmax(s.logits, t.config.vocab_size)
}

def private chain_draft_slow(t : Model; var s : Session) {
    if (g_v_chain_on && g_v_chain_held) {   //! the draft ran: its winner and its row land as the slow draft's do
        metal_wait_until_completed(g_v_chain.cb)
        if (!metal_command_buffer_failed(g_v_chain.cb)) {
            chain_draft_winner(s)
            chain_draft_drop()
            return
        }
    }
    chain_draft_drop()
    if (metal_mtp_draft_forward(t, s, g_v_chain_tok, g_v_chain_row + 1l, false, s.n_past)) {
        s.mtp_vbatch[1] = parallel_argmax(s.logits, t.config.vocab_size)
    }
}

//! the parked draft's winner into `s.mtp_vbatch[1]`
def private chain_draft_winner(var s : Session) {
    unsafe {
        let tokp = reinterpret<uint?>(metal_buffer_contents(g_v_chain.btok))
        s.mtp_vbatch[1] = int64(tokp[0])
    }
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-nextn-chain")]
def private chain_draft_land(var s : Session) {
    return if (!g_v_chain_on)
    chain_draft_winner(s)
    if (g_v_chain_held) {
        g_chain_held_rounds++
    } else {
        g_chain_rounds++
    }
    chain_draft_drop()
}

//! a verify encoded behind its held draft: the draft waited, its winner landed into `s.mtp_vbatch[1]`, the side rows gathered
//! against it and poked, then the buffer committed
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#nextn-held-draft")]
def private chain_draft_late_commit(t : Model; var s : Session; var r : StepRes; n, pos : int64) {
    wait_cb_spun(g_v_chain.cb)
    unsafe {
        var tokp = reinterpret<uint?>(metal_buffer_contents(g_v_chain.btok))
        if (metal_command_buffer_failed(g_v_chain.cb)) {
            to_log(LOG_ERROR, "dasLLAMA metal MTP draft: dispatch failed ({cb_error_text(g_v_chain.cb)})\n")   // nolint:PERF028,PERF026 — error path on a failed draft dispatch
            decline(MetalDecodeDecline.gpu_error)
            tokp[0] = uint(s.mtp_vbatch[0])   //! no winner landed: the round drafts its own token, an id the verify's gather reads and its rows judge
        }
        s.mtp_vbatch[1] = int64(tokp[0])
    }
    if (r.png) {
        verify_ple_rows_poke(t, s, r, n, pos)
    }
    metal_commit(r.cb)
    r.committed = true
}

//! the drafts a block drafter's round verifies on the row forms, where no matrix unit shares the weight pass over its rows: on
//! an M1 Max gemma-4 E2B's rounds pay at three and lose at seven, and Qwen3.6-35B's read faster at three than at five
let METAL_ROWS_DRAFTS = 3l

//! the verify rows a round takes on this home: the round's widest, and off the matrix-unit form (`rows8`) a block drafter's
//! round with no depth set METAL_ROWS_DRAFTS drafts and their seed
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-tick-rounds")]
def metal_verify_rows_for(drafter, rows8, pinned : bool) : int64 => drafter && !rows8 && !pinned ? METAL_ROWS_DRAFTS + 1l : MTP_MAX_ROWS

def private metal_mtp_verify_rows_cap(t : Model) : int64 => metal_verify_rows_for(mtp_block_attached(t), metal_rows8_on(), mtp_depth_pin().pinned)

//! the verify's side input ahead of its encode, and whether its gather reads the held draft's pick on the device - a verify that
//! waits on nothing the host lands: then the ids hold the stream up to the round's own token and the pick follows in the draft's
//! `btok`; a late or held verify whose heads the host gathers pokes after its ids land
def private verify_ple_seat_poke(t : Model; var s : Session; var r : StepRes; toks : array<int64>; n, pos : int64; late, held : bool) : bool {
    if (held && r.ple_gather_dev) {
        mtp_ple_window_snapshot(s)
        ngram_rows_poke(r.bple_ids, r.ple_ids_off, 0l, s.ple_prev, toks, 1l)
        r.ple_nhost = long_length(s.ple_prev) + 1l
        r.bple_tok = g_v_chain.btok
        return true
    }
    if (r.png && !late && !held) {
        verify_ple_rows_poke(t, s, r, n, pos)
    }
    return false
}

//! the verify's rows [tok, drafts] gathered against the n-gram window into its side-input rows; the window advances at the
//! commit, not here
def private verify_ple_rows_poke(t : Model; var s : Session; r : StepRes; n, pos : int64) {
    if (r.ple_gather_dev) {
        mtp_ple_window_snapshot(s)   //! a rejected round restores the window from here, as it does behind the host's gather
        ngram_rows_poke(r.bple_ids, r.ple_ids_off, 0l, s.ple_prev, s.mtp_vbatch, n)
        return
    }
    mtp_ple_rows_gather(t, s, n, pos)
    unsafe {
        memcpy(metal_buffer_contents(r.bple_emb), addr < void? >(s.ple_emb_b[0]), uint64(n) * r.bytes_ple_in)
    }
}

//! a verify encoded ahead of its held pass: the pass waited and its picks landed into `s.mtp_vbatch` (a failed pass's as id 0,
//! which its land then rejects), the side rows poked, then the buffer committed
[arch(at="../ARCHITECTURE_GPU_MTP_ROUND.md#verify-ahead")]
def private verify_late_commit(t : Model; var s : Session; var r : StepRes; n, pos : int64) {
    if (!invoke(g_v_early_land, s.mtp_vbatch, n - 1l)) {
        for (i in range64(1l, n)) {
            s.mtp_vbatch[i] = 0l
        }
    }
    if (r.png) {
        verify_ple_rows_poke(t, s, r, n, pos)
    }
    metal_commit(r.cb)
    r.committed = true
    g_v_late_rounds++
}

//! room in `s`'s slice for the verify's `n` rows from `pos`, the round's chain draft settled: a draft whose arena was made anew
//! under the verify's acquire (stale offsets), or whose verify is not two rows, runs the slow draft
def private verify_room_chain(t : Model; var s : Session; n, pos : int64) : bool {
    return false if (g_kv_regions[s.uid].cap_rows < pos + n)
    if (g_v_chain_on && (n != 2l || g_v_chain.arena_epoch != g_arena_epoch)) {
        chain_draft_slow(t, s)
    }
    return true
}

[hot_path, arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join"), arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-verify-draft-warm")]   //! per round
def private metal_mtp_verify_seat(t : Model; var s : Session; toks : array<int64>; n, pos : int64; pick_only : bool) : bool {   // nolint:STYLE038 — the verify's prep, tape, poke, encode and join share the step's locals
    let c = t.config
    let ts_seat = ref_time_ticks()
    var dev_rows = g_v_dev_rows
    g_v_dev_rows = null
    var dev_live = g_v_dev_live
    g_v_dev_live = null
    let dev_accept = g_v_dev_accept && dev_rows != null && g_v_accept_set && mtp_seat_accept_asked()
    g_v_dev_accept = false
    let late = g_v_dev_late && dev_rows != null
    g_v_dev_late = false
    g_v_split = MetalVerifySplit(rows = n, to_seat_us = dev_rows != null ? get_time_nsec(g_v_dev_rows_t0) / 1000l : 0l)
    let head = !mtp_block_attached(t)   //! the NextN head's rows serve the head's next draft alone: a block drafter's round runs none
    let fold_serves = dn_fold_serves(c, n)
    mtp_verify_unpark(!(dn_fold_adoptable(s.uid, pos) && fold_serves))   //! a fold this verify takes at its head stays owed
    msel_install()
    finish_pending_step()
    discard_batch_pre()   // the round advances the rows a pre-encoded batch step was built for
    g_v_split.retire_us = get_time_nsec(ts_seat) / 1000l
    if (n < 2l || n > MTP_MAX_ROWS || !key_exists(g_kv_regions, s.uid)) {
        chain_draft_drop()
        dn_fold_settle()
        return false
    }
    if (!verify_room_chain(t, s, n, pos)) {
        chain_draft_drop()
        dn_fold_settle()
        return false
    }
    let held = g_v_chain_on && g_v_chain_held
    let ts_prep = prof_ticks()
    kv_ensure(s, pos + n)
    if (dev_rows != null) {
        mtp_verify_rope_n(t, s, n, pos)
    } else {
        mtp_verify_prep_n(t, s, toks, n, pos)
    }
    let mr = g_kv_regions[s.uid]
    g_v_groups |> clear()
    g_v_groups |> push(MtpVerifyGroup(uid = s.uid, ple_hist = long_length(s.ple_conv_hist), tok = toks[0], pos = pos, trunk = pos, nr = n, row0 = 0l,
        koff = mr.koff, voff = mr.voff, cap = mr.cap_rows))
    var r = acquire_step(t, s, pos + 1l, mr.koff, mr.voff, mr.cap_rows, [nrows = n, deepest = pos + 1l])
    var refused = !r.gpu_logits   //! the verify has no CPU classifier fallback: blog and bxf live under gpu_logits
    if (!refused) {
        r.bvarg = pool_acquire(g_pool, g_dev, uint64(max(n, 16l) * 4l))
    }
    var carry : DnOwed   //! the fold this verify takes at its head
    if (!refused && r.dn) {
        let fold = dn_fold_step(c, r, fold_serves)
        carry = dn_fold_take(fold, s.uid, pos)
        let group_tape = verify_dn_tape(c, r, n, 1l, fold)
        let ts_dn = ref_time_ticks()
        let dm = dn_slot_prepare(t, s, pos)
        g_v_split.dn_us = get_time_nsec(ts_dn) / 1000l
        refused = !dm.ok
        if (!refused) {
            verify_dn_group(0l, n, dm, group_tape)
            dn_grp_take(r, 1l, n)
            if (fold) {
                r.fold_tp = carry.tape
                r.fold_pslot = carry.slot
                r.bfold_pend = scalar_buffer(pool_acquire_untracked(g_upool, g_dev, 16ul), uint4(uint(carry.pend), 0u, uint(carry.rows), 0u))
            }
        }
    }
    if (refused) {
        dn_fold_decline(carry)
        release_step(r)
        chain_draft_drop()
        g_v_groups |> clear()
        return false
    }
    let held_dev = verify_ple_seat_poke(t, s, r, toks, n, pos, late, held)
    unsafe {
        let rowb = uint64(c.dim * 4l)
        if (dev_rows == null) {
            memcpy(metal_buffer_contents(r.bx), addr < void? >(s.mtp_cat[0]), uint64(n) * rowb)
        }
        memcpy(metal_buffer_contents(r.bcos), addr < void? >(s.rope_cos[0]), r.bytes_tab)
        memcpy(metal_buffer_contents(r.bsin), addr < void? >(s.rope_sin[0]), r.bytes_tab)
        if (r.hc) {
            memcpy(metal_buffer_contents(r.bhc_carry), addr < void? >(s.mtp_xb_save[0]), r.bytes_hcd)
        }
        if (head) {
            memcpy(metal_buffer_contents(r.bcat), addr < void? >(s.mtp_cat[0]), uint64(n) * rowb)
            if (!r.hc) {
                memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.bcat)) + uint64(n) * rowb), addr < void? >(s.mtp_xb_save[0]), rowb)
            }
        }
    }
    prof_add("mtp.verify.poke", ts_prep)
    g_v_split.prep_us = get_time_nsec(ts_seat) / 1000l
    let ts_enc = prof_ticks()
    let ts_enc_us = ref_time_ticks()
    let ple_tail = ple_tail_armed(s, r)
    r.blive = dev_rows != null ? dev_live : null   //! the experts read the round's kept depth: the rows past it take none
    let next = verify_next_prepare(t, s, r, dev_rows != null, late, held, pos, n)
    encode_verify_step(t, r, dev_rows, head, dev_accept, !late && (!held || held_dev), ple_tail, next)
    verify_next_committed(next)
    if (late) {
        verify_late_commit(t, s, r, n, pos)
    } elif (held && !held_dev) {
        chain_draft_late_commit(t, s, r, n, pos)
    }
    prof_add("mtp.verify.enc", ts_enc)
    g_v_split.enc_us = get_time_nsec(ts_enc_us) / 1000l
    let ts_wait_us = ref_time_ticks()
    let finished = finish_verify_step(r)
    if (finished) {
        let ts_land = prof_ticks()
        verify_group_land(t, s, r, g_v_groups[0], !pick_only && !dev_accept)
        prof_add("mtp.verify.land", ts_land)
    }
    g_v_split.wait_us = get_time_nsec(ts_wait_us) / 1000l
    g_v_split.kernel_start = metal_command_buffer_kernel_start_time(r.cb)
    g_v_split.kernel_end = metal_command_buffer_kernel_end_time(r.cb)
    g_v_split.gpu_start = metal_command_buffer_gpu_start_time(r.cb)
    g_v_split.gpu_end = metal_command_buffer_gpu_end_time(r.cb)
    if (!finished) {
        dn_owed_release(carry)
        release_step(r)
        ple_ring_release()
        chain_draft_drop()
        if (c.recr_mask != 0ul) {
            dn_slot_drop(s.uid)
        }
        g_v_groups |> clear()
        return false
    }
    dn_fold_taken(carry, s.uid, pos)
    let ts_land_us = ref_time_ticks()
    chain_draft_land(s)
    metal_verify_land(t, s, r, n, pos, pick_only, dev_accept, ple_tail)
    g_v_split.land_us = get_time_nsec(ts_land_us) / 1000l
    return true
}

//! a group's landing off the joint verify `r`: its picks, its post-norm rows, the drafter's captures, its last row's logits, its
//! shadow recurrent region flipped live at `g.pos + g.nr`, its slot's watermark
def private verify_land_group(t : Model; var s : Session; r : StepRes; g : MtpVerifyGroup) {
    unsafe {
        verify_land_picks(s, reinterpret<uint?>(metal_buffer_contents(r.bvarg)) + int(g.row0), g.nr)
    }
    verify_land_rows(t, s, r, g.row0, g.nr, g.pos, true)
    g_kv_regions[s.uid].watermark = g.pos + g.nr
}

//! the recurrent tape of a verify `r` over `ng` groups of `n` rows - a layer's slot one share a group, the copies a group at a
//! time - and the group list emptied; returns a group's share of a layer's slot
def private verify_dn_tape(c : Config; var r : StepRes; n, ng : int64; fold : bool = false) : uint64 {
    let cd = dn_conv_dim(c)
    let nvh = c.ssm_dt_rank
    r.n_dn_taped = recurrent_layer_count(c)
    //! the fold's tape holds what the next fold reads - a row's input row, key row, delta row and decay - the replay's the scan's operands
    let group_tape = uint64(fold ? n * (cd + dn_key_dim(c) + c.ssm_d_inner + nvh) * 4l : 2l * n * cd * 4l + 2l * n * nvh * 4l)
    r.dn_split = true
    r.dn_fold = fold
    r.tape_slot = group_tape * uint64(ng)
    r.btape = pool_acquire(g_pool, g_dev, r.tape_slot * uint64(r.n_dn_taped))
    if (!fold) {
        r.u_tcd = uniform_u32(uint(n * cd))
        r.u_tnvh = uniform_u32(uint(n * nvh))
    }
    dn_grp_clear()
    return group_tape
}

//! verify group `i`'s shadow recurrent region `dm` and tape share bound, its `n` rows pushed on the group list
def private verify_dn_group(i, n : int64; dm; group_tape : uint64) {
    var g & = unsafe(g_v_groups[i])
    g.dn_sbase = dm.state_off
    g.dn_cbase = dm.conv_off
    g.dn_salt = dm.state_alt
    g.dn_calt = dm.conv_alt
    g.ple_base = dm.ple_off
    g.tape_base = group_tape * uint64(i)
    dn_grp_push(g.row0, n, g.dn_sbase, g.dn_salt, g.dn_cbase, g.dn_calt)
}

//! a verify's `n` device picks at `ap` into `s`
def private verify_land_picks(var s : Session; ap : uint?; n : int64) {
    s.mtp_picks |> resize(n)
    for (i in range64(n)) {
        s.mtp_picks[i] = int64(unsafe(ap[i]))
    }
}

//! the `n` rows from row `row0` of the verify `r` into `s`, the stream at `pos`: the post-norm rows and the last one beside,
//! the drafter's captures, the last row's logits under `logits`, the shadow recurrent region flipped live at `pos + n`
def private verify_land_rows(t : Model; var s : Session; r : StepRes; row0, n, pos : int64; logits : bool) {
    let c = t.config
    let hd = mtp_h_dim(c)
    s.mtp_hrows |> overwrite_resize(n * hd)
    unsafe {
        memcpy(addr<void?>(s.mtp_hrows[0]), reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.hc ? r.bhc_save : (r.bx_res != null ? r.bx_res : r.bxf))) + uint64(row0 * hd * 4l)),
            uint64(n * hd * 4l))
    }
    land_block_capture_rows(s, r.bcap, r.nrows, row0, n, pos, c.dim)
    copy_floats(s.mtp_hrows, (n - 1l) * hd, s.mtp_h, 0l, hd)
    s.mtp_h_pos1 = pos + n
    if (logits) {
        copy_floats(s.mtp_logits_b, (n - 1l) * c.vocab_size, s.logits, 0l, c.vocab_size)
    }
    if (r.dn_fold) {
        dn_slot_set_pos(s.uid, pos + n)   //! the rows stored no state: the slot's position runs ahead of it by the fold it is owed
    } elif (r.dn) {
        dn_slot_flip(s.uid, pos + n)
    }
}

var private g_v_park_multi = false   //! the parked step carries several streams' groups: each rolls back by its own group
var private g_v_group_rounds = 0l

//! the joint verifies the seat ran over several streams' groups, since the process began
def public metal_mtp_group_verifies : int64 => g_v_group_rounds

//! The verify seat over several streams: every session's `n` rows (`mtp_vbatch[0 .. n)`) from pos[i] a group of one step, each
//! over its own slot slab and - on a hybrid - its own shadow recurrent region and tape slot, so a stream's reject replays
//! its group alone; an n-gram trunk's group saves its own conv ring. False = declined, nothing changed: a stream a round
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay")]
def public metal_mtp_verify_groups(t : Model; var sessions : array<Session?>; pos : array<int64>; n : int64) : bool {   // nolint:STYLE038 — the seat's prep, tape, poke, encode and land over the groups share the step's locals
    let c = t.config
    let ng = long_length(sessions)
    return false if (g_dev == null || ng < 1l || n < 2l || n > MTP_MAX_ROWS || ng * n > max(MTP_MAX_ROWS, metal_verify_pass_rows()))
    for (i in range64(ng)) {
        return false if (!key_exists(g_kv_regions, sessions[i].uid) || g_kv_regions[sessions[i].uid].cap_rows < pos[i] + n || !metal_mtp_verify_ok(t, *sessions[i])
            || sessions[i].kv_dtype_k != sessions[0].kv_dtype_k || c.recr_mask != 0ul && !dn_slot_at(sessions[i].uid, pos[i]))
    }
    g_v_dev_rows = null
    g_v_dev_accept = false
    g_v_dev_late = false
    mtp_verify_unpark()
    msel_install()
    finish_pending_step()
    discard_batch_pre()
    chain_draft_drop()
    g_v_groups |> clear()
    var deepest = 0l
    g_v_groups |> reserve(ng)
    for (i in range64(ng)) {
        var s & = unsafe(*sessions[i])
        kv_ensure(s, pos[i] + n)
        let mr = g_kv_regions[s.uid]
        g_v_groups |> push(MtpVerifyGroup(uid = s.uid, ple_hist = long_length(s.ple_conv_hist), tok = s.mtp_vbatch[0], pos = pos[i], trunk = pos[i], nr = n, row0 = i * n,
            koff = mr.koff, voff = mr.voff, cap = mr.cap_rows))
        deepest = max(deepest, pos[i])
    }
    let mr0 = g_kv_regions[sessions[0].uid]
    let total = ng * n
    qsa_rows_of_groups()
    var r = acquire_step(t, *sessions[0], pos[0] + 1l, mr0.koff, mr0.voff, mr0.cap_rows, [nrows = total, deepest = deepest + 1l, streams = ng])
    var refused = !r.gpu_logits
    if (!refused) {
        r.bvarg = pool_acquire(g_pool, g_dev, uint64(max(total, 16l) * 4l))
    }
    if (!refused && r.dn) {
        let group_tape = verify_dn_tape(c, r, n, ng)
        kv_region_joint_sessions(sessions, ng)
        for (i in range64(ng)) {
            let dm = dn_slot_prepare(t, *sessions[i], pos[i], true)
            refused = refused || !dm.ok
            verify_dn_group(i, n, dm, group_tape)
        }
        if (!refused) {
            dn_grp_take(r, ng, n)
        }
    }
    if (refused) {
        release_step(r)
        g_v_groups |> clear()
        return false
    }
    let rowb = uint64(c.dim * 4l)
    let tabb = r.bytes_tab / uint64(total)   //! a row's rope table bytes
    for (i in range64(ng)) {
        var s & = unsafe(*sessions[i])
        s.mtp_cat |> ensure_length(n * c.dim)
        mtp_verify_prep_n(t, s, s.mtp_vbatch, n, pos[i])
        if (r.ple_gather_dev) {   //! the group's rows' contexts off its own window
            mtp_ple_window_snapshot(s)
            ngram_rows_poke(r.bple_ids, r.ple_ids_off, i * n, s.ple_prev, s.mtp_vbatch, n)
        } elif (r.png) {   //! the group's n-gram input rows, gathered off its own window
            mtp_ple_rows_gather(t, s, n, pos[i])
            unsafe {
                memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.bple_emb)) + uint64(i * n) * r.bytes_ple_in),
                    addr<void?>(s.ple_emb_b[0]), uint64(n) * r.bytes_ple_in)
            }
        }
        unsafe {
            let row0 = uint64(i * n)
            memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.bx)) + row0 * rowb), addr<void?>(s.mtp_cat[0]), uint64(n) * rowb)
            memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.bcos)) + row0 * tabb), addr<void?>(s.rope_cos[0]), uint64(n) * tabb)
            memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(r.bsin)) + row0 * tabb), addr<void?>(s.rope_sin[0]), uint64(n) * tabb)
        }
    }
    encode_verify_step(t, r, null, false, false)
    if (!finish_verify_step(r)) {
        release_step(r)
        if (c.recr_mask != 0ul) {
            for (g in g_v_groups) {
                dn_slot_drop(g.uid)
            }
        }
        g_v_groups |> clear()
        return false
    }
    let ts_land = prof_ticks()
    for (i in range64(ng)) {
        verify_group_land(t, *sessions[i], r, g_v_groups[i], true)
    }
    prof_add("mtp.verify.land", ts_land)
    if (r.png) {
        ple_ring_acquire(*sessions[0], ng)
    }
    for (i in range64(ng)) {
        verify_land_group(t, *sessions[i], r, g_v_groups[i])
        if (r.png) {   //! the group's ring saved as it stood, then its rows into it and its window over them
            ple_ring_copy(true, i)
            commit_ple_rows(t, r, i, n)
            mtp_ple_window_commit(t, *sessions[i], n, pos[i])
        }
    }
    g_v_rd = r
    g_v_parked = true
    g_v_park_multi = true
    g_v_park_uid = 0ul
    g_v_park_pos = -1l
    g_v_park_n = n
    g_v_group_rounds++
    return true
}

//! A joint verify's reject for `s` after `a` accepted drafts at `pos`: its group's recurrent replay over rows 0 .. a and its
//! region's watermark; the parked step stays for the tick's other groups. False = no joint verify parked this stream at `pos`
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay")]
def public metal_mtp_rollback_group(t : Model; var s : Session; pos, a : int64) : bool {
    return false if (!g_v_parked || !g_v_park_multi)
    for (gi in range64(long_length(g_v_groups))) {
        let g = g_v_groups[gi]
        continue if (g.uid != s.uid || g.pos != pos)
        if (g_v_rd.dn) {
            encode_dn_replay(t, g_v_rd, gi, a + 1l, false)
            dn_slot_set_pos(s.uid, pos + a + 1l)
        }
        if (g_v_rd.png) {   //! the group's ring back as it stood, the accepted rows into it, the window over them
            ple_ring_copy(false, gi)
            commit_ple_rows(t, g_v_rd, gi, a + 1l)
            mtp_ple_window_restore(s)
            mtp_ple_window_commit(t, s, a + 1l, pos)
        }
        g_kv_regions[s.uid].watermark = pos + a + 1l
        return true
    }
    return false
}

//! the block drafter's token rows off the device's table: `toks` gathered into dst ([n][dim]) in one command buffer
def private metal_block_embed_rows(t : Model; toks : array<int64>; var dst : array<float>) : bool {
    return false if (!emb_dev_gather_ok(t))
    finish_pending_step()
    let c = t.config
    let n = long_length(toks)
    let dim = c.dim
    var ids : array<uint>
    ids |> reserve_resize(max(n, 1l))
    for (i in range64(n)) {
        ids[i] = uint(toks[i])
    }
    var btok = metal_buffer_from(g_dev, uint64(max(n, 1l) * 4l), unsafe(addr<void?>(ids[0])))
    var bx = pool_acquire(g_pool, g_dev, uint64(n * dim * 4l))
    var u_dim = uniform_u32(uint(dim))
    var u_esc = c.embed_scale != 1.0 ? uniform_f32(c.embed_scale) : g_one
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    enc_embed_dev(enc, t, btok, 0ul, bx, 0ul, n, u_dim, u_esc)
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    let ok = !metal_command_buffer_failed(cb)
    metal_release(cb)
    if (ok) {
        dst |> reserve_resize(n * dim)
        unsafe {
            memcpy(addr<void?>(dst[0]), metal_buffer_contents(bx), n * dim * 4l)
        }
    }
    pool_release(g_pool, bx, uint64(n * dim * 4l))
    pool_release(g_upool, u_dim, 4ul)
    if (u_esc != g_one) {
        pool_release(g_upool, u_esc, 4ul)
    }
    metal_release(btok)
    delete ids
    return ok
}

//! the trunk's classifier over `n` normed rows (`bx`, [n][dim]) into `blog` ([n][vocab]) on an open encoder: the block drafter's
//! draft rows, on the device pass or landed from the CPU one. Under `rows` (0 = the vocabulary) the plane's lowest `rows` ids
//! alone are scored, `u_vocab` holding that count and `blog` rows of it - a pass's draft cut (`metal_draft_rows`)
def enc_block_cls_rows(enc : MetalComputeEncoder?; t : Model; bx, blog, u_dim, u_vocab : MetalBuffer?; n : int64; rows : int64 = 0l) {
    site_rows(enc, t, n == 1l, cls_fmt_of(t), t.wcls_off, rows > 0l ? rows : t.config.vocab_size, t.config.dim, bx, blog, u_dim, u_vocab, n, pair = true)
}

//! the block drafter's classifier: the trunk's output plane over `n` normed rows (`rows`, [n][dim]) into logits ([n][vocab])
def private metal_block_cls_rows(t : Model; rows : array<float>; n : int64; var logits : array<float>) : bool {
    finish_pending_step()
    let c = t.config
    let dim = c.dim
    let vocab = c.vocab_size
    let pad = n > 1l ? (n + 7l) / 8l * 8l : 1l   //! the eight-row forms read and write whole panels of eight
    var bxf = metal_new_buffer(g_dev, uint64(pad * dim * 4l))
    unsafe {
        memcpy(metal_buffer_contents(bxf), addr<void?>(rows[0]), n * dim * 4l)
    }
    let bytes_log = uint64(pad * vocab * 4l)
    var blog = pool_acquire(g_pool, g_dev, bytes_log)
    var u_dim = uniform_u32(uint(dim))
    var u_vocab = uniform_u32(uint(vocab))
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    enc_block_cls_rows(enc, t, bxf, blog, u_dim, u_vocab, n)
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    let ok = !metal_command_buffer_failed(cb)
    metal_release(cb)
    if (ok) {
        logits |> reserve_resize(n * vocab)
        unsafe {
            memcpy(addr<void?>(logits[0]), metal_buffer_contents(blog), n * vocab * 4l)
        }
    }
    pool_release(g_pool, blog, bytes_log)
    pool_release(g_upool, u_dim, 4ul)
    pool_release(g_upool, u_vocab, 4ul)
    metal_release(bxf)
    return ok
}

[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def private metal_verify_land(t : Model; var s : Session; var r : StepRes; n, pos : int64; pick_only, dev_accept, ple_tail : bool) {
    let c = t.config
    let ts_land = prof_ticks()
    unsafe {
        let wp = reinterpret<uint?>(metal_buffer_contents(dev_accept ? g_v_accept.words : r.bvarg))
        verify_land_picks(s, dev_accept ? wp + 2 : wp, n)
        if (dev_accept) {
            if (!pick_only) {
                memcpy(addr < void? >(s.logits[0]), metal_buffer_contents(g_v_accept.row), c.vocab_size * 4l)
            }
            mtp_seat_accept_landed(int64(wp[0]))
        }
    }
    verify_land_rows(t, s, r, 0l, n, pos, !pick_only && !dev_accept)
    if (r.png) {
        if (!ple_tail) {
            ple_ring_acquire(s)
            ple_ring_copy(true)
            commit_ple_rows(t, r, 0l, n)
        }
        mtp_ple_window_commit(t, s, n, pos)
    }
    g_kv_regions[s.uid].watermark = pos + n
    if (r.dn_fold) {
        dn_fold_owe(c, r, s.uid, pos, n)
    }
    g_v_rd = r
    g_v_parked = true
    g_v_park_multi = false
    g_v_park_uid = s.uid
    g_v_park_pos = pos
    g_v_park_n = n
    prof_add("mtp.verify.land", ts_land)
}

//! the save of `s`'s n-gram conv ring and its width uniform, released at the unpark
def private ple_ring_acquire(s : Session; ng : int64 = 1l) {
    let rb = uint64(long_length(s.ple_conv_hist) * ng) * 4ul
    g_v_ring_bytes = rb
    g_v_ring_save = pool_acquire(g_pool, g_dev, rb)
    g_v_ring_u = uniform_u32(uint(long_length(s.ple_conv_hist)))
}

//! an n-gram verify's ring save and rows ride its own buffer's tail: the save acquired, true; false = the land copies them
def private ple_tail_armed(s : Session; r : StepRes) : bool {
    return false if (!r.png || !g_v_commit_one || long_length(g_v_groups) != 1)
    ple_ring_acquire(s)
    g_v_commit_one_rounds++
    return true
}

def private ple_ring_release() {
    return if (g_v_ring_save == null)
    pool_release(g_pool, g_v_ring_save, g_v_ring_bytes)
    pool_release(g_pool, g_v_ring_u, 4ul)
    g_v_ring_save = null
    g_v_ring_u = null
}

def private ple_ring_copy(save : bool; gi : int64 = 0l) {
    var cb = metal_new_command_buffer_unretained(g_queue)
    var enc = metal_new_compute_encoder(cb)
    enc_ple_ring_copy(enc, save, gi)
    metal_end_encoding(enc)
    metal_release(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    metal_release(cb)
}

[hot_path, arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-dn-shadow-replay")]   //! per rejected round
def private metal_mtp_rollback_seat(t : Model; var s : Session; pos, a : int64) : bool {
    return false if (!g_v_parked || g_v_park_uid != s.uid || g_v_park_pos != pos)
    let ple_tail = g_v_rd.png && g_v_rd.dn && g_v_commit_one && long_length(g_v_groups) == 1   //! the ring's restore and rows ride the replay's buffer
    let fold = g_v_rd.dn_fold
    let unwaited = g_v_rd.dn && !fold && (!g_v_rd.png || ple_tail) && g_v_replay_unwaited   //! the replay reads the parked step's tape: the park outlives it
    if (fold) {
        //! a fold run whole ahead of the reject holds every row: nothing puts the state back, and the seat declines
        return false if (g_v_owed.tape == null || g_v_owed.uid != s.uid || g_v_owed.pos != pos || a + 1l > g_v_owed.pend)
        g_v_owed.pend = a + 1l
        dn_slot_set_pos(s.uid, pos + a + 1l)
        //! the fold runs while the host walks and encodes the next pass, so the verify behind it stores no state; with that pass
        //! already behind the verify the device has no such window, and the next verify's head folds it
        if (g_v_replay_unwaited && !g_v_next_ran) {
            dn_fold_alone_commit(g_v_owed)
        }
    } elif (g_v_rd.dn) {
        encode_dn_replay(t, g_v_rd, 0l, a + 1l, unwaited, ple_tail)
        dn_slot_set_pos(s.uid, pos + a + 1l)
    }
    if (g_v_rd.png) {
        if (ple_tail) {
            g_v_commit_one_rounds++
        } else {
            ple_ring_copy(false)
            commit_ple_rows(t, g_v_rd, 0l, a + 1l)
        }
        mtp_ple_window_restore(s)
        mtp_ple_window_commit(t, s, a + 1l, pos)
    }
    g_kv_regions[s.uid].watermark = pos + a + 1l
    if (unwaited) {
        g_v_park_pos = -1l   //! spent: the next seat, step or quiesce unparks it, waiting the replay first
    } else {
        mtp_verify_unpark(!fold)
    }
    return true
}

// DASLLAMA_METAL_DECODE_CONCURRENT (default ON): concurrent encoder for the single-stream step,
// barriers only at tracker-detected hazards (hz_gate in every decode-path enc_* helper); g_skip
// knockouts force serial — skipped dispatches break the declared graph
var private g_dconc = -1

def private decode_concurrent : bool => pin_over_env(g_dconc, g_env_metal.decode_concurrent)

//! Concurrent-encoder rail for the single-stream decode: 1 forces on, 0 forces serial,
//! negative restores the env default (`DASLLAMA_METAL_DECODE_CONCURRENT`).
def public set_metal_decode_concurrent(v : int) {
    g_dconc = v < 0 ? -1 : (v != 0 ? 1 : 0)
}

//! The rail `set_metal_decode_concurrent` set: 1 on, 0 serial, -1
//! the env default - what a caller that sets it puts back
def public get_metal_decode_concurrent : int => g_dconc

// DASLLAMA_METAL_FUSE (default ON): every sandwich seam as one residual step (`MetalPreAddRms` / `MetalPreAdd`) - off
// restores the split chain (the branch's post norm, the add, the next norm) for A/B
var private g_dfuse = -1

def private decode_fuse_pre : bool => pin_over_env(g_dfuse, g_env_metal.fuse)

var private g_dfuse_said = -1   //! the fuse state the announce last saw: -1 none, 0 off, 1 on (on prints nothing)

//! the fuse knob's off announce, once per state: the split chain reaches the one-row step and every batched row step
def private decode_fuse_say {
    let on = decode_fuse_pre()
    let said = g_dfuse_said
    g_dfuse_said = on ? 1 : 0
    return if (on || said == 0)
    to_log(LOG_WARNING, "dasLLAMA metal decode: every decode sandwich seam runs the split chain (the branch's post norm, the add, the next norm) on the one-row step and every batched row step, as asked (set_metal_decode_fuse, DASLLAMA_METAL_FUSE=0)\n")
}

//! Epilogue-fusion rail for the one-row step and the batched rows: 1 forces on, 0 forces the separate
//! per-op dispatches, negative restores the env default (`DASLLAMA_METAL_FUSE`).
def public set_metal_decode_fuse(v : int) {
    g_dfuse = v < 0 ? -1 : (v != 0 ? 1 : 0)
    decode_fuse_say()
}

//! The rail `set_metal_decode_fuse` set: 1 on, 0 off, -1 the env default - what a caller that sets it puts back
def public get_metal_decode_fuse : int => g_dfuse

// encode the whole step (prologue rms, n_layers fused blocks, optional GPU classifier) into a
// fresh command buffer; commit_now submits it, otherwise the caller commits after poking the
// inputs (the encode-ahead rail). A spec step OPENS with argmax + embed gather — no CPU poke.
def private encode_step(t : Model; var r : StepRes; commit_now : bool; var prev_blog : MetalBuffer? = null) {
    let c = t.config
    let dim = c.dim
    // UNRETAINED: skips per-dispatch retain/release of ~2000 resource refs — everything referenced outlives the cb here
    var cb = metal_new_command_buffer_unretained(g_queue)
    let conc = decode_concurrent() && empty(g_skip)
    var enc = conc ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    gr_arm(conc)   // capture the step as a graph; graph_flush replays it in schedule order
    let hz_d0 = conc ? metal_dispatch_calls() : 0l
    let hz_g0 = g_hz_gated
    if (r.spec) {
        if (r.spec_draw) {
            enc_sel_draw(enc, g_msel_hdr, g_msel_ids, g_msel_vals, r.brng, r.btok, r.draw_args)
        } else {
            enc_argmax_two_pass(enc, prev_blog, r.btok, r.u_vocab)
        }
        enc_embed_dev(enc, t, r.btok, 0ul, r.bx, 0ul, 1l, r.u_dim, r.u_embscale)
        if (r.ple_dev) {
            enc_ple_pre_dev(enc, t, r.btok, 0ul, r.bx, r.bple, r.bple_proj, r.u_ple_all, r.u_ple_sq, 1l)
        }
    } elif (r.btok_in != null) {
        enc_embed_dev(enc, t, r.btok_in, 0ul, r.bx, 0ul, 1l, r.u_dim, r.u_embscale)   //! the poked token's row, gathered on the device
        if (r.ple_dev) {
            enc_ple_pre_dev(enc, t, r.btok_in, 0ul, r.bx, r.bple, r.bple_proj, r.u_ple_all, r.u_ple_sq, 1l)
        }
    }
    // layer-0 attention norm — the per-layer trailing add+rms is fused and feeds the NEXT layer; a hyper-connection model makes the wide residual instead (each layer opens with its own mixer)
    if (g_skip != "ew") {
        if (r.hc) {
            for (ch in range64(c.hc_count)) {
                enc_copy_row(enc, r.bx, 0ul, r.bhc, uint64(ch * dim * 4l), r.u_dim, dim)
            }
        } elif (!r.fat) {   //! the fat chain's first layer norms bx in its own prologue
            var bw_att0 = upload_region(unsafe(addr < void? >(t.fblob[t.rms_att_off])), uint64(dim * 4l))
            enc_rms(enc, r.bx, 0ul, bw_att0, r.bxb, r.u_dim, r.u_eps)
        }
    }
    var dnli = 0l   // recurrent-layer index — addresses the dn state/conv slot slices in order
    for (l in range64(c.n_layers)) {
        encode_layer(t, r, enc, l, dnli)
    }
    if (r.gpu_logits) {
        encode_cls_tail(t, r, enc, t.rms_final_off)
        if (r.pick_ask) {
            enc_argmax_two_pass(enc, r.blog_zero_copy != null ? r.blog_zero_copy : r.blog, r.bpick, r.u_vocab)
        }
    }
    if (conc) {
        graph_flush_sched(enc)
        hz_coverage_check(metal_dispatch_calls() - hz_d0, g_hz_gated - hz_g0)
    }
    metal_end_encoding(enc)
    metal_release(enc)
    if (commit_now) {
        metal_commit(cb)
        r.committed = true
        if (g_step_trace_cap > 0l) {   // an unarmed trace leaves g_step_trace_t0 at 0 — the stamp would read the epoch
            r.t_commit = get_time_nsec(g_step_trace_t0) / 1000l
        }
    }
    r.cb = cb
}

// wait for the step's cb, then hand results back: s.x, s.logits when the GPU classifier ran, watermark advance
def private finish_step(t : Model; var s : Session; r : StepRes) : bool {
    let ts_wait = ref_time_ticks()
    wait_cb_spun(r.cb)
    let ok = !metal_command_buffer_failed(r.cb)
    g_msel_landed = ok ? r.sel_rows : 0l
    g_msel_landed_slot = r.sel_slot
    g_gpu_ms += (metal_command_buffer_gpu_end_time(r.cb) - metal_command_buffer_gpu_start_time(r.cb)) * 1000.0lf
    let wait_us = get_time_nsec(ts_wait) / 1000l
    g_us_wait += wait_us
    if (ok) {
        let ts_rb = ref_time_ticks()
        let c = t.config
        let pos = r.pos
        land_block_capture_rows(s, r.bcap, r.nrows, 0l, 1l, pos, c.dim)
        unsafe {
            memcpy(addr < void? >(s.x[0]), metal_buffer_contents(r.bx), r.bytes_x)
            if (r.hc) {   // the wide residual is the session's state the CPU path would continue from
                memcpy(addr < void? >(s.hc_res[0]), metal_buffer_contents(r.bhc), r.bytes_hcd)
            }
            let pick = r.pick_ask && s.pick_asked
            if (r.gpu_logits && r.blog_zero_copy == null && !pick) {   // zero-copy steps: the GPU already wrote s.logits
                memcpy(addr < void? >(s.logits[0]), metal_buffer_contents(r.blog), r.bytes_log)
            }
            if (pick) {
                land_pick(s, int64(reinterpret<uint?>(metal_buffer_contents(r.bpick))[0]))
                g_picks_landed++
            }
        }
        if (r.gpu_logits && (c.n_layer_nextn > 0l || g_mtp_carry_hidden)) {
            if (r.hc) {   // the draft head's carry is the wide residual before the head mixer
                stash_mtp_carry(s, metal_buffer_contents(r.bhc), r.bytes_hcd, r.pos + 1l)
            } else {
                let pre = c.n_layer_nextn > 0l ? mtp_carry_pre(c) : g_mtp_carry_pre
                stash_mtp_carry(s, metal_buffer_contents(pre ? r.bx : r.bxf), r.bytes_x, r.pos + 1l)
            }
        }
        if (r.gpu_logits) {
            decode_override_logits_done()
        }
        g_kv_regions[s.uid].watermark = r.pos + 1l
        if (r.dn) {   //! the region the step wrote holds pos's update: it is live, the region at pos + 1
            dn_slot_land(s.uid, r.dn_wr, r.pos + 1l)
        }
        g_us_readback += get_time_nsec(ts_rb) / 1000l
        g_decodes++
        if (long_length(g_step_trace) < g_step_trace_cap) {
            g_step_trace |> push(MetalDecodeStepTrace(pos = r.pos, mode = r.trace_mode,
                commit_us = r.t_commit, finish_us = get_time_nsec(g_step_trace_t0) / 1000l,
                wait_us = wait_us,
                ks = metal_command_buffer_kernel_start_time(r.cb),
                ke = metal_command_buffer_kernel_end_time(r.cb),
                gs = metal_command_buffer_gpu_start_time(r.cb),
                ge = metal_command_buffer_gpu_end_time(r.cb)))
        }
    } else {
        to_log(LOG_ERROR, "dasLLAMA metal decode: dispatch failed ({cb_error_text(r.cb)}) - falling back to the CPU layer loop\n")   // nolint:PERF028,PERF026 — error path, and the CPU fallback dwarfs the log
        decline(MetalDecodeDecline.gpu_error)
    }
    return ok
}

def private release_step(var r : StepRes) {   // nolint:STYLE037,STYLE038 — flat one-release-per-buffer list
    if (r.cb != null) {
        metal_release(r.cb)
        r.cb = null
    }
    if (r.btape != null) {
        pool_release(g_pool, r.btape, r.tape_slot * uint64(r.n_dn_taped))
        r.btape = null
    }
    if (r.u_tcd != null) {
        pool_release(g_pool, r.u_tcd, 4ul)
        pool_release(g_pool, r.u_tnvh, 4ul)
        r.u_tcd = null
    }
    if (r.bfold_pend != null) {
        pool_release(g_upool, r.bfold_pend, 16ul)
        r.bfold_pend = null
    }
    if (r.spec || (r.draft && r.btok != null)) {
        pool_release(g_pool, r.btok, 64ul)
    }
    if (r.bpick != null) {
        pool_release(g_pool, r.bpick, 64ul)
    }
    if (r.brng != null) {
        pool_release(g_pool, r.brng, 64ul)
    }
    if (r.bvarg != null) {
        pool_release(g_pool, r.bvarg, uint64(max(r.nrows, 16l) * 4l))
    }
    if (r.btok_in != null) {
        pool_release(g_upool, r.btok_in, 4ul)
    }
    pool_release(g_pool, r.bx, r.bytes_x)
    pool_release(g_pool, r.bxb, r.bytes_xb)
    pool_release(g_pool, r.bxb2, r.bytes_x)
    pool_release(g_pool, r.bqkv, r.bytes_qkv)
    pool_release(g_pool, r.bh12, r.bytes_h2)
    if (r.bh12s != null) {
        pool_release(g_pool, r.bh12s, r.bytes_h12s)
    }
    if (r.bcap != null) {
        pool_release(g_pool, r.bcap, r.bytes_cap)
    }
    if (r.bxh != null) {
        pool_release(g_pool, r.bxh, r.bytes_xh)
        pool_release(g_pool, r.bfgh, r.bytes_fgh)
    }
    if (r.bxt != null) {
        pool_release(g_pool, r.bxt, r.bytes_xh)
        pool_release(g_pool, r.bxs, r.bytes_xs)
        pool_release(g_pool, r.bfgt, r.bytes_fgh)
        pool_release(g_pool, r.bfgs, r.bytes_fgs)
    }
    pool_release(g_upool, r.bcos, r.bytes_tab)
    pool_release(g_upool, r.bsin, r.bytes_tab)
    if (r.bcos_swa != null) {
        pool_release(g_upool, r.bcos_swa, r.bytes_tab_sw)
        pool_release(g_upool, r.bsin_swa, r.bytes_tab_sw)
    }
    if (r.gpu_logits) {
        pool_release(g_pool, r.bxf, r.bytes_x)
        if (r.bx_res != null) {
            pool_release(g_pool, r.bx_res, r.bytes_x)
            pool_release(g_upool, r.u_res_tot, 4ul)
        }
        if (r.blog != null) {   // blog_zero_copy steps have no staging; blog_zero_copy itself is registry-owned
            pool_release(g_pool, r.blog, r.bytes_log)
        }
        if (r.u_cls != r.u_vocab) {
            pool_release(g_upool, r.u_cls, 4ul)
        }
        pool_release(g_upool, r.u_vocab, 4ul)
    }
    if (r.qsa) {
        pool_release(g_pool, r.bqy, r.bytes_qy)
    }
    if (r.bqrt != null) {
        pool_release(g_upool, r.bqrt, r.bytes_qrt)
    }
    if (r.qsa_picked) {
        pool_release(g_pool, r.bqsc, r.bytes_qsc)
        pool_release(g_pool, r.bqlst, r.bytes_qlst)
    }
    if (r.attn_d) {
        pool_release(g_pool, r.bpart, r.bytes_part)
        if (r.bqh != null) {
            pool_release(g_pool, r.bqh, r.bytes_qh)
        }
        if (!r.verify) {   //! the verify's route table is its group's, released with it
            pool_release(g_upool, r.brt, ROUTE_ROW_BYTES)
        }
    } elif (r.chunked) {
        pool_release(g_pool, r.bpart, r.bytes_part)
        pool_release(g_upool, r.u_nch, 4ul)
    }
    if (r.bcat != null) {
        pool_release(g_pool, r.bcat, 2ul * r.bytes_x)
        pool_release(g_upool, r.u_dim2, 4ul)
    }
    if (r.verify) {
        pool_release(g_upool, r.u_total_dim, 4ul)
        pool_release(g_upool, r.u_total_h, 4ul)
        pool_release(g_upool, r.u_total_qd, 4ul)
    }
    pool_release(g_upool, r.u_dim, 4ul)
    pool_release(g_upool, r.u_qd, 4ul)
    pool_release(g_upool, r.u_kvd, 4ul)
    pool_release(g_upool, r.u_qkvd, 4ul)
    pool_release(g_upool, r.u_hidden, 4ul)
    if (r.u_hidden2 != null) {
        pool_release(g_upool, r.u_hidden2, 4ul)
    }
    pool_release(g_upool, r.u_hs, 4ul)
    pool_release(g_upool, r.u_cnt, 4ul)
    pool_release(g_upool, r.u_neox, 4ul)
    pool_release(g_upool, r.u_hasb, 4ul)
    pool_release(g_upool, r.u_scale, 4ul)
    pool_release(g_upool, r.u_eps, 4ul)
    pool_release(g_upool, r.u_softcap, 4ul)
    pool_release(g_upool, r.u_zero32, 4ul)
    pool_release(g_upool, r.u_one32, 4ul)
    if (r.u_winsl != null) {
        pool_release(g_upool, r.u_winsl, 4ul)
    }
    if (r.u_chlo != null) {
        pool_release(g_upool, r.u_chlo, 4ul)
    }
    if (r.hetero) {
        pool_release(g_upool, r.u_hs_sw, 4ul)
        pool_release(g_upool, r.u_kvd_sw, 4ul)
        pool_release(g_upool, r.u_qd_sw, 4ul)
        pool_release(g_upool, r.u_qkvd_sw, 4ul)
        pool_release(g_upool, r.u_scale_sw, 4ul)
    }
    if (r.u_embscale != null) {
        pool_release(g_upool, r.u_embscale, 4ul)
    }
    if (r.bsupp != null) {
        pool_release(g_upool, r.bsupp, r.bytes_supp)
    }
    if (r.moe) {
        pool_release(g_pool, r.bmoe_lg, r.bytes_moe_lg)
        pool_release(g_pool, r.bmoe_sel, r.bytes_moe_sel)
        pool_release(g_pool, r.bmoe_dn, r.bytes_moe_dn)
        pool_release(g_upool, r.u_moe_ne, 4ul)
        pool_release(g_upool, r.u_moe_ner, 4ul)
        pool_release(g_upool, r.u_moe_k, 4ul)
        pool_release(g_upool, r.u_moe_nfe, 4ul)
        pool_release(g_upool, r.u_moe_knfe, 4ul)
        pool_release(g_upool, r.u_moe_ss, 4ul)
        pool_release(g_upool, r.u_moe_kdim, 4ul)
        pool_release(g_upool, r.u_moe_tot, 4ul)
        pool_release(g_upool, r.u_moe_eblk, 4ul)
        pool_release(g_upool, r.u_moe_esb, 4ul)
        pool_release(g_upool, r.u_moe_xs_dn, 4ul)
        if (r.bmoe_rt != null) {
            pool_release(g_pool, r.bmoe_rt, r.bytes_x)
            pool_release(g_upool, r.u_moe_invd, 4ul)
        }
        if (r.u_moe_nsh != null) {
            pool_release(g_upool, r.u_moe_nsh, 4ul)
            pool_release(g_upool, r.u_moe_shtot, 4ul)
        }
        pool_release(g_upool, r.u_moe_gmode, 4ul)
    }
    if (r.u_hass != null) {
        pool_release(g_upool, r.u_hass, 4ul)
    }
    if (r.dn) {
        pool_release(g_pool, r.bdn_qkv, r.bytes_dn_cd)
        pool_release(g_pool, r.bdn_cv, r.bytes_dn_cd)
        pool_release(g_pool, r.bdn_z, r.bytes_dn_di)
        pool_release(g_pool, r.bdn_o, r.bytes_dn_di)
        pool_release(g_pool, r.bdn_b, 2ul * r.bytes_dn_h)
        pool_release(g_pool, r.bdn_g, r.bytes_dn_h)
        pool_release(g_upool, r.u_cd, 4ul)
        pool_release(g_upool, r.u_nvh, 4ul)
        pool_release(g_upool, r.u_nvh2, 4ul)
        pool_release(g_upool, r.u_di, 4ul)
        if (r.bdn_grp != null) {
            pool_release(g_upool, r.bdn_grp, r.bytes_dn_grp)
            r.bdn_grp = null
        }
        r.bdn_state = null   // slot-owned
    }
    if (r.bdn_qg != null) {
        pool_release(g_pool, r.bdn_qg, 2ul * r.bytes_q)
        pool_release(g_pool, r.bdn_gate, r.bytes_q)
        pool_release(g_upool, r.u_dn_qd2, 4ul)
    }
    if (r.ple) {
        ple_step_release(r)
        pool_release(g_upool, r.u_ple, 4ul)
    }
    if (r.hc) {
        let rows = uint64(r.nrows <= 1l ? 1l : ((r.nrows + 3l) / 4l) * 4l)
        pool_release(g_pool, r.bhc, rows * r.bytes_hcd)
        pool_release(g_pool, r.bhc_xn, rows * r.bytes_hcd)
        pool_release(g_pool, r.bhc_gate, rows * r.bytes_hcd)
        pool_release(g_pool, r.bhc_lo, rows * r.bytes_lr)
        pool_release(g_pool, r.bhc_inj_a, rows * r.bytes_hc)
        pool_release(g_pool, r.bhc_inj_f, rows * r.bytes_hc)
        if (r.bhc_save != null) {
            pool_release(g_pool, r.bhc_save, rows * r.bytes_hcd)
            pool_release(g_pool, r.bhc_carry, rows * r.bytes_hcd)
            pool_release(g_pool, r.bhc_cat, rows * 2ul * r.bytes_hcd)
        }
        pool_release(g_upool, r.u_hcd, 4ul)
        pool_release(g_upool, r.u_hc, 4ul)
        pool_release(g_upool, r.u_lr, 4ul)
        pool_release(g_upool, r.u_lr_tot, 4ul)
        pool_release(g_upool, r.u_hcd_tot, 4ul)
    }
    if (r.png) {
        let rows = uint64(r.nrows <= 1l ? 1l : ((r.nrows + 3l) / 4l) * 4l)
        if (r.ple_gather_dev) {
            pool_release(g_pool, r.bple_emb, rows * r.bytes_ple_in)
            pool_release(g_upool, r.bple_ids, r.bytes_ple_ids)
        } else {
            pool_release(g_upool, r.bple_emb, rows * r.bytes_ple_in)
        }
        pool_release(g_pool, r.bple_key, rows * r.bytes_hcd)
        pool_release(g_pool, r.bple_gated, rows * r.bytes_hcd)
        if (r.bple_cin != null) {
            pool_release(g_pool, r.bple_cin, rows * r.bytes_hcd)
        }
        pool_release(g_pool, r.bple_val, r.bytes_x)
        pool_release(g_upool, r.u_ple_in, 4ul)
    }
    r.valid = false
}

//! the wait's spin bound: a step past it is a stall, and the blocking wait behind the spin reports it
let private WAIT_SPIN_CAP_US = 200000
var private g_wait_spin = true         //!< the step wait spins on the GPU end time before the blocking wait (DASLLAMA_METAL_WAIT_SPIN)

// Retire the pre-encoded step. A poked-mode pre was never committed — releasing it drops the work.
// A spec pre is already running: wait it out and SURFACE any execution error — an eaten fault here
// would poison every later submission ("prior/excessive GPU errors") with no trace of the true site.
def private discard_pre {
    if (!g_pre.valid) {
        return
    }
    var r = g_pre
    g_pre.valid = false
    if (r.committed) {
        metal_wait_until_completed(r.cb)
        if (metal_command_buffer_failed(r.cb)) {
            to_log(LOG_ERROR, "dasLLAMA metal decode: discarded pre-step failed ({cb_error_text(r.cb)})\n")   // nolint:PERF028,PERF026 — error path on a discarded pre-step
        }
    }
    release_step(r)
}

//! Both drivers' pre-encoded steps retired: the single-row chain's and the batch driver's.
[cold_path]   // a region move or upload, reached through the prefill's quiesce hook
def private discard_pre_encoded_steps {
    discard_pre()
    discard_batch_pre()
    mtp_verify_unpark()
    chain_draft_drop()
}

//! whether a sampled session's next step can chain on the device's draw: the step in flight lands its selection at `prev_sel`,
//! the sampler is the landing's candidate path (a temperature, a top-k within the landing's survivors, no penalty, no constraint)
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#sampled-chain")]
def private sampled_chain_ok(t : Model; s : Session; prev_sel : int64) : bool {
    return false if (g_pso_sel_draw == null || prev_sel < 0l || s.spec_params == null || s.constrain != null || s.pick_asked || !get_select_landing())
    let p = deref(s.spec_params)
    return p.temp > 0.0 && penalties_off(p) && p.top_k > 0l && p.top_k <= SEL_K && p.top_k < t.config.vocab_size
}

// Pre-encode the PREDICTED next step (same session, pos + 1) while the current step runs on the
// GPU. When speculation gates pass, the cb commits AND chains itself (argmax + embed gather, no
// CPU poke); otherwise it stays uncommitted. Quietly declines when gates fail — slow path serves those.
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain")]
def private pre_encode_next(t : Model; s : Session; npos : int64; var prev_blog : MetalBuffer?; prev_dn_wr, prev_sel : int64) {
    if (decode_decline(t, s, npos) != MetalDecodeDecline.none || !key_exists(g_kv_regions, s.uid)) {
        return
    }
    //! a recurrent step reads the region the step in flight writes and writes the next one, so a miss leaves the state it read
    //! whole; an n-gram model's step is encoded ahead and held (`r.png` keeps the chain off below), so its one ring slot is
    //! written on the confirmed token alone
    let dn = t.config.recr_mask != 0ul
    if (dn && (prev_dn_wr < 0l || dn_slot_cur_at(s.uid, npos - 1l) < 0l)) {
        return
    }
    let mr = g_kv_regions[s.uid]   // cheap copy, capacity check ONLY — row npos-1 is in flight on the GPU
    if (mr.cap_rows < npos + 1l || mr.kdt != s.kv_dtype_k || mr.vdt != s.kv_dtype_v) {
        return
    }
    let ts_enc = ref_time_ticks()
    var r = acquire_step(t, s, npos, mr.koff, mr.voff, mr.cap_rows)
    if (dn) {
        let rd = dn_slot_region_offs(s.uid, prev_dn_wr)
        let wr = dn_slot_region_offs(s.uid, dn_region_next(prev_dn_wr))
        r.bdn_state = dn_pool_buffer()
        r.ple_ring_base = dn_slot_ple_off(s.uid)   //! the held step's side input reads and writes the session's ring, as the slow path's does
        r.dn_split = true
        r.dn_rd = prev_dn_wr
        r.dn_wr = dn_region_next(prev_dn_wr)
        r.dn_epoch = g_dn_pool_epoch
        dn_grp_clear()
        dn_grp_push(0l, 1l, rd.state_off, wr.state_off, rd.conv_off, wr.conv_off)
        dn_grp_take(r, 1l, 1l)
    }
    if (r.gpu_logits && prev_blog != null && spec_cls_capable(t) &&
            (!r.ple || r.ple_dev) && (!r.png || r.ple_gather_dev) && (!s.sampled || sampled_chain_ok(t, s, prev_sel)) && spec_armed()) {   //! a host gather of the n-gram heads is poked with the token
        // speculative chain: the cb runs the moment the previous one drains — CPU tail/sampling/next forward() all overlap GPU execution
        r.spec = true
        if (s.sampled) {   //! the sampled chain: the device draws over the step in flight's landing with the session's LCG state as it stands before the host's own draw
            let p = deref(s.spec_params)
            r.spec_draw = true
            r.draw_args = MetalSelDrawArgs(row = uint(prev_sel), top_k = uint(p.top_k), temp = p.temp, top_p = p.top_p, min_p = p.min_p)
            r.brng = pool_acquire(g_pool, g_dev, 64ul)
            unsafe {
                var rp = reinterpret<int4?>(metal_buffer_contents(r.brng))
                rp[0] = s.rng
            }
        }
        // a spec step is IN FLIGHT after forward() returns — must not touch session memory (staging only; acceptance lands it via finish_step)
        r.blog_zero_copy = null
        r.btok = pool_acquire(g_pool, g_dev, 64ul)
        if (r.png) {   //! the gather reads the pick off `btok`; the window behind it is the session's, the step in flight's token its newest id
            r.ple_nhost = long_length(s.ple_prev)
            r.bple_tok = r.btok
            ngram_ctx_poke(r.bple_ids, r.ple_ids_off, 0l, s.ple_prev)
        }
        build_decode_rope_row(t, npos + s.rope_pos_delta, g_rope_cos_next, g_rope_sin_next)   // the delta keeps this bit-identical to forward()'s row for post-image mrope sessions
        unsafe {
            memcpy(metal_buffer_contents(r.bcos), addr < void? >(g_rope_cos_next[0]), r.bytes_tab)
            memcpy(metal_buffer_contents(r.bsin), addr < void? >(g_rope_sin_next[0]), r.bytes_tab)
        }
        if (r.bcos_swa != null) {
            build_decode_rope_row_swa(t, npos + s.rope_pos_delta, g_rope_cos_next_swa, g_rope_sin_next_swa)
            unsafe {
                memcpy(metal_buffer_contents(r.bcos_swa), addr < void? >(g_rope_cos_next_swa[0]), r.bytes_tab_sw)
                memcpy(metal_buffer_contents(r.bsin_swa), addr < void? >(g_rope_sin_next_swa[0]), r.bytes_tab_sw)
            }
        }
        pick_arm(s, r)
        encode_step(t, r, true, prev_blog)
    } else {
        pick_arm(s, r)
        encode_step(t, r, false)
    }
    g_pre = r
    g_us_encode += get_time_nsec(ts_enc) / 1000l
}

var private g_picks_landed = 0l

//! How many single-row steps landed their pick in the logits' place under the caller's pick ask since load (a cell's witness)
def public metal_picks_landed() : int64 => g_picks_landed

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_PICK.md#greedy-chain")]
def private pick_arm(s : Session; var r : StepRes) {
    return if (!s.pick_asked || !r.gpu_logits)
    r.pick_ask = true
    r.bpick = pool_acquire(g_pool, g_dev, 64ul)
}

// the non-pipelined step: encode-now + wait; the NEXT step's pre-encode still
// overlaps this step's GPU run. Serves window starts, prediction misses, and speculation reruns.
def private metal_decode_slow(t : Model; var s : Session; token, pos : int64) : bool {
    let ts_all = ref_time_ticks()
    let mir = kv_region_prepare_row(t, s, pos)
    if (!mir.ok) {
        decline(MetalDecodeDecline.region)
        return false
    }
    var r = acquire_step(t, s, pos, mir.koff, mir.voff, mir.cap)
    if (r.dn) {
        var dm = dn_slot_prepare(t, s, pos)
        if (!dm.ok) {   // state not resident and no CPU prefix to sync from — decline this step
            release_step(r)
            decline(MetalDecodeDecline.dn_state)
            return false
        }
        r.bdn_state = dm.buf
        r.ple_ring_base = dm.ple_off
        r.dn_wr = dn_slot_cur_at(s.uid, pos)
        r.dn_rd = r.dn_wr
        r.dn_epoch = g_dn_pool_epoch
        dn_grp_clear()
        dn_grp_push(0l, 1l, dm.state_off, dm.state_off, dm.conv_off, dm.conv_off)
        dn_grp_take(r, 1l, 1l)
    }
    poke_step(s, r, token)
    pick_arm(s, r)
    g_us_setup += get_time_nsec(ts_all) / 1000l
    let ts_enc = ref_time_ticks()
    encode_step(t, r, true)
    g_us_encode += get_time_nsec(ts_enc) / 1000l
    pre_encode_next(t, s, pos + 1l, r.blog, r.dn ? r.dn_wr : -1l, r.sel_rows == 1l ? r.sel_slot : -1l)
    let ok = finish_step(t, s, r)
    release_step(r)
    return ok
}

//! The DecodeOverrideFn: runs one token step's whole llama layer stack GPU-resident against the
//! session's KV region. true = done (KV row stored CPU-side too, s.x = final residual, s.logits
//! when the GPU classifier gates pass); false = declined, the caller runs the CPU layer loop.
def metal_decode_forward(t : Model; var s : Session; token, pos : int64) : bool {
    // mixed batch/single schedules: a pipelined batch step may still own this session's KV row
    // and logits — land it before reading anything session-side (no-op when nothing pends)
    finish_pending_step()
    mtp_verify_unpark()
    chain_draft_drop()
    msel_install()
    g_land_err = false
    discard_batch_pre()
    var why = decode_decline(t, s, pos)
    if (why == MetalDecodeDecline.none && !metal_decode_init()) {
        why = MetalDecodeDecline.device
    }
    if (why != MetalDecodeDecline.none) {
        discard_pre()   // the sequence diverged from the prediction
        if (why == MetalDecodeDecline.feature) {
            decline(why, metal_missing_needs(t, DECODE_NEEDS_OK))
        } else {
            decline(why, metal_fmt_decline_say("decode", why, t))
        }
        return false
    }
    residency_flush()   // pin/commit before the step's submission (the post-CPU-window slack)
    if (!(g_pre.valid && g_pre.uid == s.uid && g_pre.pos == pos &&
            g_pre.kdt == s.kv_dtype_k && g_pre.s16 == t.wscale_f16 &&
            g_pre.arena_epoch == g_arena_epoch &&
            (!g_pre.dn || (g_pre.dn_epoch == g_dn_pool_epoch && dn_slot_cur_at(s.uid, pos) == g_pre.dn_rd)))) {
        discard_pre()
        return metal_decode_slow(t, s, token, pos)
    }
    // FAST path: this step's cb was encoded during the previous step's GPU run. A spec cb has
    // been running since the previous step drained (GPU-chained argmax + embed); a poked-mode
    // one needs the embed + rope bytes poked, then commits.
    let ts_all = ref_time_ticks()
    var r = g_pre
    g_pre.valid = false
    r.trace_mode = r.spec ? 2l : 1l
    if (!r.spec) {
        poke_step(s, r, token)
        metal_commit(r.cb)
        r.committed = true
        g_pre_poked++
        if (g_step_trace_cap > 0l) {   // same unarmed-trace guard as encode_step's commit
            r.t_commit = get_time_nsec(g_step_trace_t0) / 1000l
        }
    }
    g_us_setup += get_time_nsec(ts_all) / 1000l
    pre_encode_next(t, s, pos + 1l, r.blog, r.dn ? r.dn_wr : -1l, r.sel_rows == 1l ? r.sel_slot : -1l)
    let ok = finish_step(t, s, r)
    if (ok && r.spec) {
        // verify the GPU's greedy pick against the caller's actual token — a miss means this whole
        // step ran on the wrong embedding: drop the chained pre-step and rerun (the rerun writes the
        // row at `pos` again).
        let tokp = unsafe(reinterpret<uint?>(metal_buffer_contents(r.btok)))
        let picked = int64(unsafe(tokp[0]))
        if (picked != token) {
            g_spec_misses++
            g_spec_cooldown = g_spec_backoff
            g_spec_backoff = min(g_spec_backoff * 2, 256)
            if (r.dn) {   //! the region the step read still holds the state at pos: it is live again
                dn_slot_land(s.uid, r.dn_rd, pos)
            }
            discard_pre()
            release_step(r)
            g_decodes--   // finish_step counted the mispredicted step; the rerun recounts
            s.pick_ready = false
            return metal_decode_slow(t, s, token, pos)
        }
        g_spec_hits++
        g_spec_backoff = 1
    }
    release_step(r)
    return ok
}

// ===== the batched-decode driver (P4) =====

// GEMV-vs-GEMM site policy: the fixed-B batched GEMV forms win to B = 4, the M-pad-32 GEMM from
// B ~ 5 on every decode site (P1a lab — all sites are big shapes: the QKV concat, wo, w1/w3, w2).
// DASLLAMA_METAL_BATCH_GEMM_MIN overrides for A/B.
var private g_bgemm_min = -1l
// the step splits into DASLLAMA_METAL_BATCH_NCB command buffers: the
// ~3.2ms/step scheduling span pipelines behind cb k's execution instead of idling as one big cb;
// queue order serializes the pieces, every encode is token-independent. 1 = the single-cb A/B rail.
var private g_bncb = -1l
// per-site split-K / 64-wide policy: at mp=32 the batch GEMM is OCCUPANCY-bound (d/32 threadgroups
// starve small sites) — grid.y k-slices fix it (kv sk8 +135%, wo sk4 +21%, qkv sk2 +9%, w2 sk8 +33%).
// DASLLAMA_METAL_BATCH_SK=0 pins every site back to the planar 32-wide v2 (the A/B rail).
var private g_bsk = true
// DASLLAMA_METAL_BATCH_CONCURRENT: encode on a CONCURRENT compute encoder, barrier only at a real
// hazard (RAW/WAR/WAW) — the only exploitable overlap in our FUSED chain is W1 || W3. Default ON:
// measured +1-2% at every B (pipelines launch overhead even on the RAW chain). =0 = serial (A/B).
let private MV_K_ALIGN = 256l
var private g_mtp_carry_hidden = false
var private g_mtp_carry_pre = false

//! The assistant drafter (dasllama_metal_mtp_gemma) attaches by asking the decode to carry the
//! final hidden of every step in s.mtp_h - the same stash the NextN carriers get for free. `pre`
//! picks the residual before output_norm over the normed hidden.
def set_metal_mtp_carry_hidden(on : bool; pre : bool = false) {
    g_mtp_carry_hidden = on
    g_mtp_carry_pre = pre
    discard_batch_pre()   // a step encoded under the other carry would stash the wrong hidden
}

def metal_mtp_carry_pre() : bool => g_mtp_carry_pre

var private g_b_same_toks : MetalBuffer?
var private g_b_emb_gathered = 0l
var private g_b_gather = true

//! The batched steps' rows whose embed row the device gathered off the row's id, in this process (a cell's served witness)
def metal_batch_rows_gathered() : int64 => g_b_emb_gathered

//! the batched step gathers its rows off their ids (on, the default), or takes the rows the host embeds and pokes up (the A/B control)
def set_metal_batch_gather(on : bool) {
    g_b_gather = on
    if (!on) {
        to_log(LOG_WARNING, "dasLLAMA metal batch decode: the batched rows take the rows the host embeds, not the device gather off their ids, as asked (set_metal_batch_gather)\n")
    }
    discard_batch_pre()   // a step encoded under the other form would read the other rows
}

def metal_batch_gather() : bool => g_b_gather

[hot_path, unused_argument(s, npos, pos)]
def private metal_batch_embed_gate(t : Model; s : Session; npos, pos : int64) : bool => g_b_gather && emb_dev_gather_ok(t)

//! encodes the drafts that write the same-slab rows' ids onto the verify's own command buffer
typedef BatchSameSlabChain = function<(t : Model; enc : MetalComputeEncoder?) : void>

var private g_b_same_chain : BatchSameSlabChain
var private g_b_same_chain_on = false

//! The same-slab verify's rows come as a GPU token buffer (the draft chain's argmax outputs, never
//! read back): the driver dequantizes their embeddings on the encoder instead of taking the
//! workspace's CPU-embedded rows, and lands every row's argmax for the accept walk. null = CPU rows.
def set_batch_same_slab_tokens(var b : MetalBuffer?) {
    g_b_same_toks = b
    g_b_same_chain_on = false
}

//! The same-slab rows' ids in `b` are written by drafts the verify itself encodes: `chain` runs at the head of the verify's
//! first command buffer, so the draft and the verify are one commit and one join (`metal_mtp_chained_rounds` counts the steps)
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def set_batch_same_slab_chain(var b : MetalBuffer?; chain : BatchSameSlabChain) {
    g_b_same_toks = b
    g_b_same_chain = chain
    g_b_same_chain_on = true
}

var private g_bconcurrent = true
// DASLLAMA_METAL_BATCH_FUSE: fold w1 + w3 + swiglu into one fused dispatch on the fixed-B path
// (B <= 4) — cuts 2 dispatches + their barriers per layer where inter-dispatch bubbles hurt most.
// Default ON; =0 pins the unfused triple (the A/B rail).
var private g_bfuse = true

// the mul_mv-shape GEMV (MetalQ8MvB2/B4 — the Part-3 winner, in-graph == the upstream
// reference) at every fixed-B site instead of the x-staged forms (which measured -10.5% in-graph:
// the walkthrough lab win was SLC-inflated). DASLLAMA_METAL_BATCH_MV=0 = the x-staged A/B rail.
var private g_bmv = true

// B = 5..8 rides two 4-column mv tiles (weights stream twice) instead of the GEMM + split-K
// policy — the reference's own shape below B = 9. Measured +12.7% at B=8 (239.4 vs 212.5 t/s).
// DASLLAMA_METAL_BATCH_MV8=0 = the GEMM-policy A/B rail.
var private g_bmv8 = true

// pin the batched residual step's split chain (the rms, ew2-add, rms_b) - the tests' parity rail for the split form
var private g_b_addrms_unfused = false

def public set_metal_batch_addrms_unfused(v : bool) {
    g_b_addrms_unfused = v
    discard_batch_pre()   // a step encoded under the other form would serve it one step late
}

//! The split-chain pin `set_metal_batch_addrms_unfused` set - what a
//! caller that sets it puts back
def public get_metal_batch_addrms_unfused : bool => g_b_addrms_unfused

//! pin the gemma-4 MoE tail to its unfused chain (the routed combine, the three post norms, the add and the next add-norm), the
//! tests' control for the one-step form (`MetalMoeCombG4`); returns the pin it replaced
def public set_metal_moe_g4_unfused(v : bool) : bool {
    let prior = g_moe_g4_unfused
    g_moe_g4_unfused = v
    if (v) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: the gemma-4 MoE tail runs its unfused chain, not the one-step form, as asked (set_metal_moe_g4_unfused)\n")
    }
    discard_batch_pre()
    return prior
}

// one-deep encode-ahead for the batch driver: a step commits BEFORE the previous is waited on, so
// sessions hold the PREVIOUS step's logits until the next call. WRONG for logit-gated sampling
// (eval_batch's contract) — OPT-IN for benches only: DASLLAMA_METAL_BATCH_PIPE=1, gpu-logits only.
var private g_b_pipe = false
// per-step scratch reused across calls (row table image + per-row region slices)
var private @scratch g_b_rte : array<uint64>
var private @scratch g_b_koffs : array<uint64>
var private @scratch g_b_voffs : array<uint64>
var private @scratch g_b_caps : array<int64>
//! the step being built: each recurrent group's live state base, and the group count (a row a session, or the same-slab rows as one)
var private @scratch g_b_dn_soffs : array<uint64>
var private g_b_dn_ng = 0l
var private @scratch g_b_ple_bases : array<uint64>   //! each row's n-gram conv ring inside its session's region (qwen4exp)

// the model half is decode_shape_decline; per batch: uniform f16/f32 KV, every row within the
// attention depth cap with a real uid, per-row rope rows built, and dim within the add+rms row
// slabs (GEMM path caps at 3072, fixed-B GEMV at ADD_RMS_MAX_DIM — B >= 5 on a wider model declines)
def private batch_decode_decline(t : Model; ws : BatchWorkspace; sessions : array<Session?>; nrows : int64) : MetalDecodeDecline {
    //! the deltanet hybrids ride the recurrent rows form where the single row does (decode_shape_decline's graph clause); a MoE's shared expert rides the rows form
    let shape = decode_shape_decline(t, BATCH_NEEDS_OK, true, true, true, allow_hc = !batch_same_slab())   //! MoE, the E-series' shared-KV layers (Q-only rows), its two FFN widths and the hyper-connection rows (one session a row) all have batch forms
    if (shape != MetalDecodeDecline.none) {
        return shape
    }
    // AFTER the capability gates — see decode_decline's planar clause
    if (!t.metal_blob) {
        return MetalDecodeDecline.planar
    }
    let c = t.config
    let kdt = ws.scr.kv_dtype_k
    if (ws.scr.kv_dtype_v != kdt || !metal_kv_served(kdt)) {
        return MetalDecodeDecline.kv_dtype
    }
    for (i in range64(nrows)) {
        if (sessions[i].uid == 0ul) {
            return MetalDecodeDecline.no_uid
        }
    }
    // rows are built at the ROTATED width (partial rope: rope_dim/2), dual-rope rows per class at ITS width
    let rot = c.rope_dim > 0l ? c.rope_dim : c.head_size
    let swa_hs = c.head_size_swa > 0l ? c.head_size_swa : c.head_size
    if (long_length(ws.scr.rope_cos) < nrows * (rot / 2l) ||
            (has_dual_rope(c) && long_length(ws.scr.rope_cos_swa) < nrows * (swa_hs / 2l))) {
        return MetalDecodeDecline.rope_rows
    }
    return MetalDecodeDecline.none
}

//! One batch-shaped weight site: a K-quant plane its per-stream GEMV, a q8 site the tier's form (tensor GEMM, mv where k aligns,
//! split-K, the 64-wide or plain tile GEMM, the row GEMVs), y at column ycol of a ys-wide row off the panel's twin `bxh` and rows8
//! table `bxt` / `bxs`
def private enc_batch_site(enc : MetalComputeEncoder?; t : Model; bt : BatchTier; fmt : KqFmt;
                           woff, rows, n, ys : int64; bx, by, bn, bd, bys : MetalBuffer?;
                           ycol : int64; mv_ok : bool; sk : int64 = 0l; gemm64 : bool = false; bxh : MetalBuffer? = null;
                           bxt : MetalBuffer? = null; bxs : MetalBuffer? = null; pair : bool = false) {
    let yoff = uint64(ycol * 4l)
    //! a step past eight rows: the rows8 form over whole row tiles, the plane streamed once
    let tiles = (g_rows_tiled || bt.tiled) && bt.nrows > 8l && !bt.use_mm ? (bt.nrows + 7l) / 8l : 1l
    let one = tiles == 1l
    let rows8 = !one || rows8_rows(bt.nrows)   //! the matrix-unit form first, then the eight-row stamps; the panel holds eight rows at three and up (`acquire_step`'s pad, the batch tier's)
    if (fmt != KqFmt.q8) {
        if (rows8) {
            return if (pf_enc_rows8_kq(enc, t, fmt, woff, rows, n, ys, bx, by, yoff, bn, bys, bxt, bxs, bxh, tiles)
                || (one && g_env_metal.rows_mm8 && pf_enc_kq_mm8(enc, t, fmt, woff, rows, n, ys, bx, by, yoff, bn, bd, bys)))
        }
        enc_kq_site_b(enc, t, fmt, woff, rows, n, bx, n, by, ys, ycol, bn, bd, bys, bt.nrows, bt.mp, bxh)
        return
    }
    let bw = blob_of(g_dev, t, woff)
    if (!bt.use_mm && rows8) {
        return if (pf_enc_rows8_q8(enc, bw.buf, bw.boff, bx, by, yoff, bn, bys, n, rows, ys, bxt, bxs, tiles)
            || (one && g_env_metal.rows_mm8 && rows >= ROWS_MM8_Q8_MIN_ROWS && pf_enc_q8_mm8(enc, bw.buf, bw.boff, bx, by, yoff, bn, bd, bys, n, rows, ys))
            || (one && pf_enc_rows8_mma_q8(enc, bw.buf, bw.boff, bx, by, yoff, n, rows, ys, bt.nrows))   // no tensor stamp served: the 8x8 simdgroup matrix, the plane read once off the f32 rows
            || ((pair || bt.nrows >= METAL_ROWS8_PAIR_MIN) && pf_enc_rows8_q8p(enc, bw.buf, bw.boff, bx, by, yoff, bn, bys, n, rows, ys, tiles, bxt, bxs)))   // a pair-layout box: past four rows one read of the plane where the row tiles read it once a tile of four (`pair`: at any row count)
    }
    if (bt.use_mm) {
        enc_gemm_mm_b(enc, bw.buf, bw.boff, bx, by, uint64(ycol * 4l), bn, bys, bt.mp, rows)
    } elif (mv_ok) {
        enc_mv_site(enc, bw.buf, bw.boff, bx, by, n, n / 4l, rows, bt.nrows, ys, uint64(ycol * 4l))
    } elif (sk > 0l) {
        enc_gemm_sk_b(enc, bw.buf, bw.boff, bx, bt.bpsk, gemm_sk_ka(n, rows, sk), rows, sk)
        enc_sk_reduce_b(enc, bt.bpsk, by, 32l * rows, sk)
    } elif (gemm64) {
        enc_gemm64_b(enc, bw.buf, bw.boff, bx, by, gemm_ka(n, rows, 0l), bt.mp, rows)
    } elif (bt.use_gemm) {
        enc_gemm_b(enc, bw.buf, bw.boff, bx, by, gemm_ka(n, rows, ys), bt.mp, rows, uint64(ycol * 4l))
    } else {
        enc_gemv_rows(enc, bt.nrows, bw.buf, bw.boff, bx, by, bn, bd, bys, n, rows, ys, yoff)
    }
}

var private g_rows_tiled = false   //! the step being encoded takes the tiled rows8 sites past eight rows: a verify's, a draft pass's classifier rows

//! the verify seat carries this many rows on one weight pass: the row tiles the rows8 form holds where the box runs it, else the
//! eight-row forms' eight
def public metal_verify_pass_rows : int64 => metal_rows8_on() ? METAL_VERIFY_TILED_ROWS : 8l

let METAL_BATCH_TILED_ROWS = 8l * int64(ROWS8_TILES_MAX)   //! every row tile a rows8 site carries: the widest batched step on the tiled form
let METAL_VERIFY_TILED_ROWS = 16l   //! two row tiles: the widest joint verify the round asks for

//! the classifier's rows of a draft pass past eight ride the tiled sites while `blk` encodes them
def public metal_rows_tiled_scope(blk : block) {
    let was = g_rows_tiled
    g_rows_tiled = true
    invoke(blk)
    g_rows_tiled = was
}

let private ROWS_MM8_Q8_MIN_ROWS = 256l   //! a narrower q8 plane rides the row forms: its tile stamp and split-K reduce outweigh its bytes


//! the batch rows' site: the step's tier, the site kind picking its mv form and split
def private site_batch(e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; kind : SiteKind; fmt : KqFmt;
                       woff, rows, n, ys : int64; bx, by, bn, bd, bys : MetalBuffer?; ycol : int64) {
    let r & = unsafe(*e.r)
    let mv_ok = kind == SiteKind.wo ? r.mv_wo : (kind == SiteKind.w2 ? r.mv_w2 : (kind == SiteKind.other ? false : r.mv_kdim))
    let sk = kind == SiteKind.wo ? r.wo_sk : (kind == SiteKind.w2 ? r.w2_sk : 0l)
    site_x_twin(e, bx) $(bxh, bxt, bxs) {
        enc_batch_site(enc, t, r.bt, fmt, woff, rows, n, ys, bx, by, bn, bd, bys, ycol, mv_ok, sk, kind == SiteKind.cls && r.cls64, bxh, bxt, bxs)
    }
}

//! the batch rows' panels: gate and up in two panels; gemma4's experts take their own pair so the
//! dense branch's tiers run beside the expert chain, a plain MoE's ride the row panels
[unused_argument(hid_l, knfe)]
def private panels_batch(var e : BatchLayerEnc; moe_with_dense : bool; hid_l, knfe : int64) : FfnPanels {
    var r & = unsafe(*e.r)
    return FfnPanels(moe_in = r.bmg4x, mg = moe_with_dense ? r.bmgh : r.bh12, mu = moe_with_dense ? r.bmghb : r.bh12b, mu_col = 0l,
        fg = r.bh12, fu = r.bh12b, fu_col = 0l)
}


//! the batch rows' fused gate+up dot + its act (swiglu or geglu) straight into the gate panel (w2's input), where
//! the step's tier chose it (fuse13: the row GEMV tier, no knockout)
def private w13_fused_batch(var e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; hid_l : int64; u_hid_l : MetalBuffer?; geglu : bool; fg : MetalBuffer?) : bool {
    let r & = unsafe(*e.r)
    if (!r.fuse13 || fmt_at(t.w1_fmt, l) != KqFmt.q8) {
        return false
    }
    let bw1 = blob_of(g_dev, t, t.w1_offs[l])
    let bw3 = blob_of(g_dev, t, t.w3_offs[l])
    enc_gemv_w13sw_b(enc, r.nrows > 2l, bw1.buf, bw1.boff, bw3.boff, r.bxb, fg, r.u_dim, u_hid_l, geglu ? r.u_one32 : r.u_zero32, hid_l)
    return true
}

//! the batch rows' rope + KV store: the codec's batch form over the route table, `lay` the
//! layer's KV-row prefix (elements; row bytes for a block codec)
[unused_argument(kvsh, lkoff, lvoff, rowb), arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-rope-store-rot")]
def private rope_store_batch(var e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; het, kvsh : bool;
                             bbias, bcos_l, bsin_l : MetalBuffer?; lkoff, lvoff : uint64; rowb, qd, kv_dim, head_size, n_heads : int64) {
    var r & = unsafe(*e.r)
    let blockc = kv_block_codec(r.kdt)
    let lays = kv_region_route_lay(t, r.kdt, l)
    let lay_l = lays.lay
    let ring_l = uint(kv_region_ring(t, l))
    let qkvd = uint(qd + 2l * kv_dim)
    let kvm_l = het ? r.k_kvm_sw : r.k_kvm
    // 0 = full rope; a partial carrier (qwen35: rope 64 of head 256) rotates rot/2 pairs, the rest identity
    let rot_l = r.k_rot != 0u ? r.k_rot : uint(head_size)
    // a shared-KV layer (E-series) dispatches its Q rows only: no K rope, no row store into the source slab it reads
    let gd = qg_direct(t.config, r.kdt)
    let bq = gd ? r.bdn_qg : null
    let qhs = gd ? uint(2l * head_size) : 0u
    let qrow = gd ? uint(2l * qd) : 0u
    if (r.kdt == KVDtype.tq4) {
        var tka = RopeStoreBTq4Args(lay = lay_l, qd = uint(qd), head_size = uint(head_size),
            nheads = uint(n_heads), kv_mul = kvm_l, qstride = qkvd,
            neox = r.k_neox, has_bias = r.k_hasb, rot = rot_l, qhs = qhs, qrow = qrow, layr = lays.layr, ring = ring_l)
        enc_rope_store_b_tq4(enc, r.bqkv, bcos_l, bsin_l, r.brt, bbias, tka,
            kvsh ? n_heads : n_heads + 2l * (kv_dim / head_size), r.nrows, head_size, 0ul, bq)
    } elif (blockc) {
        var qka = RopeStoreBQ8Args(lay = lay_l, nblk = uint(kv_dim / 32l), qd = uint(qd),
            head_size = uint(head_size), npairs_q = uint(qd / 2l), qstride = qkvd,
            neox = r.k_neox, has_bias = r.k_hasb, rot = rot_l, qhs = qhs, qrow = qrow, layr = lays.layr, ring = ring_l)
        enc_rope_store_b_lanes(enc, r.kdt, r.bqkv, bcos_l, bsin_l, r.brt, bbias, qka,
            kvsh ? qd / 2l : q8_store_threads(qd, kv_dim), r.nrows, 0ul, bq)
    } elif (qkn_fused(t.config, r.kdt)) {
        var nka = qkn_args(t, l, qd, kv_dim, head_size, int64(rot_l), r.k_neox != 0u, r.k_hasb != 0u, r.k_eps, int64(qkvd), int64(rot_l) / 2l, int64(lay_l))
        nka.layr = lays.layr
        nka.ring = ring_l
        if (gd) {
            nka.qstride = qhs
            nka.qrow = qrow
        }
        enc_qkn_rope_b(enc, r.kdt == KVDtype.f16, r.bqkv, bcos_l, bsin_l, r.brt, qkn_weights(t, l, head_size), bbias, nka,
            kvsh ? n_heads : n_heads + 2l * (kv_dim / head_size), r.nrows, 0ul, bq)
    } else {
        let npairs = kvsh ? qd / 2l : (qd + kv_dim) / 2l
        var rka = gk_rope_kv_args(qd, kv_dim, head_size, qd / 2l, npairs, r.k_neox != 0u, r.k_hasb != 0u, int64(rot_l),
            0l, 0l, r.nrows, int64(qkvd), int64(qkvd), int64(rot_l) / 2l, int64(lay_l), int64(ring_l), lays.layr)
        enc_rope_store_b(enc, r.kdt == KVDtype.f16, r.bqkv, bcos_l, bsin_l, r.brt, bbias, rka,
            npairs, r.nrows)
    }
}

//! the batch rows' attention: the decode form's per-row partials where the step armed it, the
//! chunked pair over the deepest row's chunks (sliding layers carry the span), else one dispatch
[unused_argument(lkoff, lvoff, nchunks)]
def private attention_batch(var e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; lsl, het : bool;
                            bsnk : MetalBuffer?; lkoff, lvoff : uint64; nchunks, head_size, n_heads : int64) {
    let c = t.config
    var r & = unsafe(*e.r)
    let blockc = kv_block_codec(r.kdt)
    let kvd = uint(layer_kv_dim(c, l))
    let qkvd = uint(n_heads * head_size) + 2u * kvd
    let lays = kv_region_route_lay(t, r.kdt, l)
    let lay_l = lays.lay
    let kstride_l = blockc ? kvd / 32u : kvd
    let kvm_l = het ? r.k_kvm_sw : r.k_kvm
    let scale_l = het ? r.k_scale_sw : r.k_scale
    let window_l = lsl && c.sliding_window > 0l ? uint(c.sliding_window) : 0u
    let hass_u = c.attn_sinks ? 1u : 0u
    let gd = qg_direct(c, r.kdt)
    let bq = gd ? r.bdn_qg : r.bqkv
    let qstride = gd ? uint(2l * n_heads * head_size) : qkvd
    let qhs = gd ? uint(2l * head_size) : 0u
    let gated = gd && r.kdt != KVDtype.tq4 ? 1u : 0u
    if (r.attn_d) {
        let tab = attn_d_tables(t, r, head_size)
        encode_attn_d(t, r, enc, l, head_size, n_heads, window_l, bsnk, 0ul, false, tab ? r.bxt : null, tab ? r.bxs : null)
        r.xt_att = tab
    } elif (r.chunked) {
        // each row derives wstart from its own cnt; the comb skips that row's below-window chunks
        var pka = SqAttnPartBArgs(lay = lay_l, kstride = kstride_l, nheads = uint(n_heads),
            kv_mul = kvm_l, hs = uint(head_size), scale = scale_l, qstride = qstride,
            nchmax = uint(r.nchmax), softcap = c.attn_logit_softcap, window = window_l, qhs = qhs, gated = gated, layr = lays.layr,
            ring = uint(kv_region_ring(t, l)))
        enc_attn_part_b(enc, r.kdt, bq, r.bpart, r.brt, pka, r.nrows, r.nchmax, n_heads, head_size)
        var cka = SqAttnCombArgs(nch = uint(r.nchmax), nheads = uint(n_heads),
            hs = uint(head_size), window = window_l, hass = hass_u)
        enc_attn_comb_b(enc, r.bpart, r.bxb, cka, r.brt, 0ul, bsnk, n_heads * r.nrows, head_size)
    } else {
        var bka = SqAttnBArgs(lay = lay_l, kstride = kstride_l, nheads = uint(n_heads),
            kv_mul = kvm_l, hs = uint(head_size), scale = scale_l, qstride = qstride,
            softcap = c.attn_logit_softcap, hass = hass_u, qhs = qhs, gated = gated, layr = lays.layr)
        enc_attn_b(enc, r.kdt, bq, r.bxb, r.brt, bka, r.nrows, n_heads, head_size, bsnk)
    }
}

//! the batch rows' recurrent layer: the projections as rows GEMVs (one weight pass), then each stage
//! once over every group - a row a session against that session's own state, or the same-slab
//! rows as one group walking its session's state row after row
def private recurrent_batch(var e : BatchLayerEnc; t : Model; enc : MetalComputeEncoder?; l : int64; var dnli : int64&) {
    var r & = unsafe(*e.r)
    recurrent_layer(r, t, enc, l, dnli, false, false)
}

//! the batch step's layer encoder: B rows through the route table on the batch kernel family
struct private BatchLayerEnc : LayerEncT {
    override site = @@site_batch
    override total = @@total_rows
    override residual = @@residual_rows
    override rms = @@rms_rows
    override add = @@add_rows
    override moe_args = @@moe_args_rows
    override rope_store = @@rope_store_batch
    override attention = @@attention_batch
    override recurrent = @@recurrent_batch
    override w13_fused = @@w13_fused_batch
    override panels = @@panels_batch
    override ple = @@ple_rows
    override moe_g4_step = @@moe_g4_step_rows
}

//! The BatchDecodeOverrideFn (P4): one eval_batch step's whole layer stack GPU-resident — B rows
//! through ONE weight pass. STACK-ONLY: on true every row's KV is stored (in its region) and
//! ws.scr.x_b holds the final residuals; false = declined, CPU loop recomputes from clean state.
[arch(at="../ARCHITECTURE_GPU_MTP.md#batch-same-slab"), arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-dispatch-requires")]
def metal_batch_decode_forward(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool {
    var why = batch_decode_decline(t, ws, sessions, nrows)
    if (why == MetalDecodeDecline.none && !metal_decode_init()) {
        why = MetalDecodeDecline.device
    }
    if (why != MetalDecodeDecline.none) {
        finish_pending_step()   // the CPU fallback needs the in-flight step's KV/logits landed first
        g_land_err = false
        discard_batch_pre()   // the CPU step advances the rows past the pre-encoded positions
        if (why == MetalDecodeDecline.feature) {
            batch_decline(why, metal_missing_needs(t, BATCH_NEEDS_OK))
        } else {
            batch_decline(why, metal_fmt_decline_say("batch decode", why, t))
        }
        return false
    }
    residency_flush()   // pin/commit before the step's submission (the post-CPU-window slack)
    // a parked single-stream pre-step may reference a batch row's region slice — retire it first
    discard_pre()
    if (batch_pre_matches(t, ws, sessions, nrows)) {
        return batch_take_pre(t, ws, sessions, nrows)
    }
    discard_batch_pre()
    // encode-ahead readiness: with a step in flight every row's slice must stand at its position - any
    // miss completes the pending step first and takes this one synchronously
    if (pending_active() && !rows_region_ready(ws, sessions, nrows, 0l)) {
        finish_pending_step()
    }
    // the recurrent rows' state: each session's DnSlot at its own position - a cold slot syncs
    // from the CPU prefix under the previous step's completion, a session with neither declines the step;
    // the same-slab rows are one session's consecutive positions, one group over its one slot
    if (t.config.recr_mask != 0ul) {
        finish_pending_step()
        if (!batch_dn_rows(t, ws, sessions, nrows, 0l)) {
            g_land_err = false
            batch_decline(MetalDecodeDecline.dn_state)
            return false
        }
    }
    let ts_all = ref_time_ticks()
    let rp = g_b_decline_probe ? (ok = false, maxcnt = 0l) : batch_rows_prepare(t, ws, sessions, nrows, 0l)
    if (!rp.ok) {
        finish_pending_step()   // fall back synchronously: the rows step one at a time over completed K/V
        g_land_err = false
        batch_decline(MetalDecodeDecline.region)
        return false
    }
    var L & = g_land[1 - g_lp_i]
    batch_step_build(t, ws, sessions, nrows, rp.maxcnt, 0l, false, ts_all, L)
    if (!L.gpu_logits) {
        L.xb = L.bx   // the CPU-classifier tail reads x_b — sync-only writeback
        L.xb_dst = unsafe(addr < void? >(ws.scr.x_b[0]))
        L.xb_bytes = nrows * L.dim * 4l
    }
    return batch_step_land(t, ws, sessions, nrows, L)
}

//! The recurrent rows' group table words at `positions + poff`: a row a session against its own slot, or the same-slab
//! rows as one group over their one session's (`ARCHITECTURE_GPU_MTP.md#dn-group-stages`), the regions' state halves under `half`;
//! false = a row with no state
def private batch_dn_rows(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows, poff : int64) : bool {
    let ng = batch_row_groups(nrows)
    dn_grp_clear()
    g_b_ple_bases |> clear()
    g_b_dn_soffs |> clear()
    kv_region_joint_sessions(sessions, nrows)
    g_b_ple_bases |> reserve(ng)
    g_b_dn_soffs |> reserve(ng)
    for (i in range64(nrows)) {
        continue if (g_b_grp_nr[i] == 0l)
        var sp = sessions[i]
        var dm = dn_slot_prepare(t, *sp, ws.positions[i] + poff, true)
        return false if (!dm.ok)
        dn_grp_push(i, g_b_grp_nr[i], dm.state_off, dm.state_off, dm.conv_off, dm.conv_off)
        g_b_ple_bases |> push(dm.ple_off)
        g_b_dn_soffs |> push(dm.state_off)
    }
    g_b_dn_ng = ng
    return true
}

var private @scratch g_b_grp_nr : array<int64>   //! a row's group size where the row opens its group, 0 past the group's first row

//! The step's row groups: under the same-slab step one session's consecutive rows a group (`batch_same_group_rows`), else a row a
//! group; fills `g_b_grp_nr` and returns the group count
[arch(at="../ARCHITECTURE_GPU_MTP.md#batch-same-slab")]
def private batch_row_groups(nrows : int64) : int64 {
    g_b_grp_nr |> resize(nrows)
    let same = batch_same_slab()
    var row = 0l
    var g = 0l
    while (row < nrows) {
        let n = same ? (g < batch_same_group_count() ? clamp(batch_same_group_rows(g), 1l, nrows - row) : nrows - row) : 1l
        for (i in range64(n)) {
            g_b_grp_nr[row + i] = i == 0l ? n : 0l
        }
        row += n
        g++
    }
    return g
}

//! the deepest group's rows: the recurrent stages' longest walk
def private batch_group_rows_max(nrows : int64) : int64 {
    var m = 0l
    for (i in range64(nrows)) {
        m = max(m, g_b_grp_nr[i])
    }
    return m
}

def private batch_step_land(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64; var L : BatchLanding&) : bool {
    // the overlap: the PREVIOUS step completes only now, with this one already committed behind it
    finish_pending_step()
    g_land_err = false   // a lost pipelined step was logged + counted; this step retries fresh
    g_lp_i = 1 - g_lp_i
    L.active = true
    let gpu_logits = L.gpu_logits
    batch_pre_encode_next(t, ws, sessions, nrows, L)
    if (!(g_b_pipe && gpu_logits && empty(g_skip))) {
        finish_pending_step()   // synchronous path: complete + read back immediately
        if (g_land_err) {
            g_land_err = false
            discard_batch_pre()   // the CPU rerun advances the rows past the step just pre-encoded
            return false   // the dispatch failed — the caller reruns this step on the CPU loop
        }
    }
    if (gpu_logits) {
        batch_decode_override_logits_done()
    }
    return true
}

//! `maxcnt` is the deepest row's count; `ok = false` is a row past its session's context - the caller chooses between declining and standing down.
[arch(at="../ARCHITECTURE_GPU_MTP.md#mtp-round-one-join")]
def batch_rows_prepare(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows, poff : int64) : tuple<ok : bool; maxcnt : int64> {
    batch_row_groups(nrows)
    kv_region_joint_sessions(sessions, nrows)
    g_b_rte |> resize(nrows * ROUTE_ROW_WORDS)
    g_b_koffs |> resize(nrows)
    g_b_voffs |> resize(nrows)
    g_b_caps |> resize(nrows)
    var maxcnt = 0l
    var reg_same = (ok = false, koff = 0ul, voff = 0ul, cap = 0l)
    for (i in range64(nrows)) {
        if (g_b_grp_nr[i] > 0l) {
            reg_same = kv_region_prepare(t, *sessions[i], ws.positions[i] + poff, ws.positions[i + g_b_grp_nr[i] - 1l] + poff + 1l, true)   //! room through the group's last row
        }
        let reg = reg_same
        return (ok = false, maxcnt = 0l) if (!reg.ok)
        g_b_koffs[i] = reg.koff
        g_b_voffs[i] = reg.voff
        g_b_caps[i] = reg.cap
    }
    for (i in range64(nrows)) {
        let cnt = ws.positions[i] + poff + 1l
        maxcnt = max(maxcnt, cnt)
        route_row_put(unsafe(addr(g_b_rte[0])), i, g_b_koffs[i], g_b_voffs[i], g_b_caps[i], cnt)
    }
    return (ok = true, maxcnt = maxcnt)
}

def private batch_step_poke(L : BatchLanding; ws : BatchWorkspace) {
    unsafe {
        if (L.poke_x) {
            memcpy(metal_buffer_contents(L.bx), addr < void? >(ws.scr.x_b[0]), L.nrows * L.dim * 4l)
        }
        memcpy(metal_buffer_contents(L.bcos), addr < void? >(ws.scr.rope_cos[0]), L.bytes_tab)
        memcpy(metal_buffer_contents(L.bsin), addr < void? >(ws.scr.rope_sin[0]), L.bytes_tab)
        if (L.bcos_swa != null) {
            memcpy(metal_buffer_contents(L.bcos_swa), addr < void? >(ws.scr.rope_cos_swa[0]), L.bytes_tab_sw)
            memcpy(metal_buffer_contents(L.bsin_swa), addr < void? >(ws.scr.rope_sin_swa[0]), L.bytes_tab_sw)
        }
        if (L.bple != null) {   // the CPU pre-step's rows, position-major as the step reads them
            memcpy(metal_buffer_contents(L.bple), addr < void? >(ws.scr.ple_inp[0]), L.nrows * L.layers * L.ple_n * 4l)
        }
        if (L.row_tok != null) {   // the rows' token ids the device gathers their rows and side rows by
            var tp = reinterpret<uint?>(metal_buffer_contents(L.row_tok))
            for (i in range64(L.nrows)) {
                tp[i] = uint(ws.row_tokens[i])
            }
        }
    }
}

//! Every row's slice stands at `positions + poff`: the slice holds the position, the codec is the session's, and the
//! watermark sits EXACTLY there - a session with no slice yet cuts one, and a call under the watermark steps the history
//! back under an in-flight step's writes.
def private rows_region_ready(ws : BatchWorkspace; sessions : array<Session?>; nrows, poff : int64) : bool {
    for (i in range64(nrows)) {
        let sp = sessions[i]
        let pos = ws.positions[i] + poff
        return false if (!key_exists(g_kv_regions, sp.uid))
        let mr = g_kv_regions[sp.uid]   // cheap copy — fields tested off it
        return false if (mr.cap_rows < pos + 1l || mr.kdt != sp.kv_dtype_k || mr.vdt != sp.kv_dtype_v || mr.watermark != pos)
    }
    return true
}

var private g_b_pre = false   //!< DASLLAMA_METAL_BATCH_PRE: the next batched step pre-encodes under this one's GPU run

var private g_b_decline_probe = false   //! PROBE SEAM (`set_metal_batch_decline_`): the batched driver declines every tick

//! PROBE SEAM: the batched driver declines every tick it is handed, so the tick's rows step one at a time on the device
def public set_metal_batch_decline_(on : bool) {
    g_b_decline_probe = on
}

//! the probe as set
def public get_metal_batch_decline_ : bool => g_b_decline_probe

//! Test and A/B lever over `DASLLAMA_METAL_BATCH_PRE`.
def public set_metal_batch_pre(on : bool) {
    if (g_bgemm_min < 0l) {
        load_batch_knobs()   // the lazy env load would overwrite the lever on the first step
    }
    g_b_pre = on
    if (!on) {
        discard_batch_pre()
    }
}

//! Test lever over `DASLLAMA_METAL_BATCH_PIPE`: off lands the step in flight.
def public set_metal_batch_pipe(on : bool) {
    if (g_bgemm_min < 0l) {
        load_batch_knobs()   // the lazy env load would overwrite the lever on the first step
    }
    g_b_pipe = on
    if (!on) {
        finish_pending_step()
    }
}

def public metal_batch_pipe_enabled() : bool {
    if (g_bgemm_min < 0l) {
        load_batch_knobs()
    }
    return g_b_pipe
}

def public metal_batch_pre_enabled() : bool {
    if (g_bgemm_min < 0l) {
        load_batch_knobs()   // the shipped default is the env's, not the initializer's
    }
    return g_b_pre
}

[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#batch-pre-encode")]
def private batch_pre_encode_next(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64; L : BatchLanding) {
    return if (!g_b_pre || !L.gpu_logits || L.sameslab || t.config.hyper_conn || !empty(g_skip))
    for (i in range64(nrows)) {
        return if (ws.positions[i] + 2l > t.config.seq_len)
    }
    return if (!rows_region_ready(ws, sessions, nrows, 1l))
    //! a recurrent row's slot stands at its next position from the commit-time mark: the prepare touches no state
    for (i in range64(nrows)) {
        return if (t.config.recr_mask != 0ul && dn_slot_live_off(sessions[i].uid, ws.positions[i] + 1l) == ~0ul)
    }
    return if (t.config.recr_mask != 0ul && !batch_dn_rows(t, ws, sessions, nrows, 1l))
    let ts_all = ref_time_ticks()
    let rp = batch_rows_prepare(t, ws, sessions, nrows, 1l)
    return if (!rp.ok)
    var P & = g_land[1 - g_lp_i]
    batch_step_build(t, ws, sessions, nrows, rp.maxcnt, 1l, true, ts_all, P)
    P.pre_valid = true
}

//! The pre-encoded step is this call's: the same rows (by uid - a session pointer is not identity)
//! at the same positions, the same model shape and KV codec, the arena epoch, every slice where
//! the row table names it, and every row's zero-copy logits wrap where the scatter was encoded.
def private batch_pre_matches(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool {
    let P & = g_land[1 - g_lp_i]
    let c = t.config
    return false if (!P.pre_valid || batch_same_slab() || P.nrows != nrows || P.kdt != ws.scr.kv_dtype_k || P.epoch != g_arena_epoch || !empty(g_skip) ||
        P.dim != c.dim || P.layers != c.n_layers || P.seq != c.seq_len || P.vocab != c.vocab_size)
    for (i in range64(nrows)) {
        return false if (P.uids[i] != sessions[i].uid || P.positions[i] != ws.positions[i])
    }
    if (c.recr_mask != 0ul) {   //! the pool has not moved and every row's state still sits where the step was encoded
        return false if (P.dn_epoch != g_dn_pool_epoch)
        for (i in range64(nrows)) {
            return false if (dn_slot_live_off(sessions[i].uid, ws.positions[i]) != P.dn_soffs[i])
        }
    }
    return false if (!rows_region_ready(ws, sessions, nrows, 0l))   // a prepare off the fast path would touch the arena under the pending step
    for (i in range64(nrows)) {
        let mir = kv_region_prepare_row(t, *sessions[i], ws.positions[i])
        return false if (!mir.ok || mir.koff != P.koffs[i] || mir.voff != P.voffs[i] || mir.cap != P.caps[i])
    }
    if (P.nc_all) {
        for (i in range64(nrows)) {
            return false if (nc_logits_for(g_dev, *sessions[i]) != P.ncbufs[i])
        }
    }
    return true
}

def private batch_take_pre(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool {
    let ts_all = ref_time_ticks()
    var P & = g_land[1 - g_lp_i]
    batch_step_poke(P, ws)
    for (c_i in P.cbs) {
        metal_commit(c_i)
    }
    P.pre_valid = false
    for (i in range64(nrows)) {   //! the rows matched by uid: the landing writes through the addresses the caller's sessions hold now
        P.sessions[i] = sessions[i]
    }
    mark_rows_committed(P)
    g_batch_pre_taken++
    g_us_bsetup += get_time_nsec(ts_all) / 1000l
    return batch_step_land(t, ws, sessions, nrows, P)
}

//! `pre` leaves every command buffer ended, uncommitted and unpoked; `poff` is the rows' position offset from `ws.positions`.
def batch_step_build(t : Model; ws : BatchWorkspace; var sessions : array<Session?>; nrows, maxcnt, poff : int64; pre : bool; ts_all : int64; var L : BatchLanding&) {   // nolint:STYLE037,STYLE038 — the batch step encoder; acquisition, layer chain, classifier tail and stash share the whole step's state
    let c = t.config
    let dim = c.dim
    let head_size = c.head_size
    let n_heads = c.n_heads
    let qd = n_heads * head_size
    let kv_dim = c.n_kv_heads * head_size
    let hidden = layer_hidden(t, 0l)
    let hid2 = ffn_second_hidden(t)   //! the MatFormer E-series' second FFN width (0 = uniform); the step gate declines a third
    let hid_mx = max(hidden, hid2)
    let qkvd = qd + 2l * kv_dim
    // the two-class attention geometry (gemma4): config fields = the GLOBAL class, _sw twins =
    // the SLIDING class; buffers size to class maxima, each layer binds its class's uniform set
    let hs_sw = c.head_size_swa > 0l ? c.head_size_swa : head_size
    let kvh_sw = c.n_kv_heads_swa > 0l ? c.n_kv_heads_swa : c.n_kv_heads
    let qd_sw = n_heads * hs_sw
    let kvd_sw = kvh_sw * hs_sw
    let qkvd_sw = qd_sw + 2l * kvd_sw
    let hetero = hs_sw != head_size || kvh_sw != c.n_kv_heads
    let qd_mx = max(qd, qd_sw)
    let qkvd_mx = max(qkvd, qkvd_sw)
    let hs_mx = max(head_size, hs_sw)
    let half_sw = hs_sw / 2l
    let s16 = t.wscale_f16
    let kdt = ws.scr.kv_dtype_k
    let _tq4 = kdt == KVDtype.tq4
    let blockc = kv_block_codec(kdt)  // block codec: byte-offset row table + codec kernel twins
    let dn = c.recr_mask != 0ul
    let same = batch_same_slab()
    if (g_bgemm_min < 0l) {
        load_batch_knobs()
    }
    // the fixed-B GEMV forms cover 4 rows — past that the GEMM is mandatory (the knob can only
    // pull the crossover DOWN) unless the MV8 probe column-tiles (its tiling is probe-tuned to
    // dim <= 3072; wider models ride the GEMM's fixed K-tiles at any dim)
    let mv8 = g_bmv8 && g_bmv && nrows > 4l && nrows <= 8l && dim <= 3072l
    let use_gemm = (nrows >= g_bgemm_min || nrows > 4l) && !mv8
    // the mul_mm rail (opt-in, DASLLAMA_METAL_BATCH_MM=1): MEASURED NEGATIVE at M-pad-32 (3B d512
    // -n 32: B=8 145.2 vs GemmB 153.3) — mm's 32x64 tile grids only d/64 threadgroups vs GemmB's
    // 32x32 = 2x occupancy. Kept as the A/B rail for bigger-M futures (B > 16 pads to 64).
    let use_mm = (use_gemm && g_env_batch_mm &&
        (dim % 64l) == 0l && (qd % 64l) == 0l && (kv_dim % 64l) == 0l && (hidden % 64l) == 0l && (hid2 % 64l) == 0l &&
        (qd_sw % 64l) == 0l && (kvd_sw % 64l) == 0l)
    let mp = use_gemm ? ((nrows + 31l) / 32l) * 32l : (rows8_rows(nrows) ? 8l : nrows <= 2l ? 2l : nrows <= 4l ? 4l : 8l)
    // per-site GEMM policy (see g_bsk): each split-K site gates on its OWN K's nkb % S == 0 (the
    // partial planes assume mp == 32); ineligible sites stay on the planar v2. Hetero serves via
    // per-class twins; the wo gate must hold for BOTH classes' qd.
    let sk_ok = use_gemm && !use_mm && g_bsk && mp == 32l
    let qkv_sk = (sk_ok && (dim / 32l) % 2l == 0l) ? 2l : 0l
    let wo_sk = (sk_ok && (qd / 32l) % 4l == 0l && (!hetero || (qd_sw / 32l) % 4l == 0l)) ? 4l : 0l
    let w2_sk = (sk_ok && (hidden / 32l) % 8l == 0l && (hid2 / 32l) % 8l == 0l) ? 8l : 0l
    let cls64 = use_gemm && !use_mm && g_bsk && (c.vocab_size % 64l) == 0l
    // the mul_mv rail owns the whole fixed-B path (w13 = two mv dispatches + the ew2 swiglu, so
    // the x-staged w13sw fusion stands down with it). Hetero rides it too: the QKV arm carries
    // the no-wv cat3 stream, and the wo site's x stride (the one per-class xs4) picks its twin
    let mv = g_bmv && !use_gemm && !use_mm
    let mv_kdim = mv && (dim % MV_K_ALIGN) == 0l
    let mv_wo = mv && (qd % MV_K_ALIGN) == 0l && (!hetero || (qd_sw % MV_K_ALIGN) == 0l)
    let mv_w2 = mv && (hidden % MV_K_ALIGN) == 0l && (hid2 % MV_K_ALIGN) == 0l
    // fold w1+w3+the act into one fused GEMV on the fixed-B path; a knockout run (g_skip) keeps the
    // stages separable so its per-stage attribution stays valid
    let fuse13 = g_bfuse && !mv && !use_gemm && !use_mm && empty(g_skip) && !t.kquant_native
    let chunked = maxcnt > g_attn_single_max
    let nchmax = (maxcnt + ATTN_CHUNK_ROWS - 1l) / ATTN_CHUNK_ROWS
    let use_attn_d = attn_d_serves(head_size, hs_sw)
    let d_nsgs = attn_d_groups(maxcnt)
    let d_tile = use_attn_d ? attn_tile_keys(t, kdt, maxcnt, nrows) : 0l
    // logits-on-GPU (default ON): the batched final rms + classifier ride the same cb and the
    // CPU tail's classifier (one full weight-plane stream per step — ~6ms of the small-B wall)
    // is skipped via batch_decode_override_logits_done. Gates mirror the single-stream driver's.
    let cls_fmt = cls_fmt_of(t)
    let gpu_logits = (t.metal_blob && t.wcls_off >= 0l &&
        (cls_fmt != KqFmt.q8 || !use_gemm || (c.vocab_size % (use_mm ? 64l : 32l)) == 0l))
    // MoE (Wave C): plain moe rides bhb/bhb2 for the (row, slot) gate/up rows; g4moe keeps
    // the dense branch there and gives the experts their OWN panels (the concurrent encoder
    // has no write-after-read tracking, so reuse would race)
    let moe = !t.blocks.ffn_is_dense
    let g4moe = moe && c.moe_dense_shexp
    let knfe = moe ? c.n_expert_used * c.n_ff_exp : 0l
    // pooled per-step buffers (mp rows: the fixed-B forms read their full B, the GEMM its M pad —
    // stale pad rows only ever land in pad outputs, which nothing reads back)
    let mr = ((nrows + 3l) / 4l) * 4l
    let bytes_x = uint64(mp * dim * 4l)
    let bytes_xb = uint64(mp * max(dim, qd_mx) * 4l)   // dim-wide norm outs AND the qd-wide attention out
    let bytes_qkv = uint64(mp * qkvd_mx * 4l)
    let nsh = moe ? c.n_ff_shexp : 0l
    let bytes_h = uint64(max(max(mp * hid_mx, mr * knfe), max(mr, mp) * 2l * nsh) * 4l)   //! the wider FFN width, the PLE gate rows (ple <= hidden) and the shared expert's gate|up pair all fit
    let bytes_tab = uint64(nrows * ((c.rope_dim > 0l ? c.rope_dim : head_size) / 2l) * 4l)   //! the rows are built at the ROTATED width (a partial carrier: rope_dim/2) - the copy below reads exactly them
    let bytes_tab_sw = uint64(nrows * half_sw * 4l)   // the swa pair's rows are ITS class's hs/2
    let bytes_rt = uint64(nrows) * ROUTE_ROW_BYTES
    let bytes_part = uint64(use_attn_d ? attn_d_part_floats(nrows, n_heads, hs_mx, attn_d_entries(d_nsgs, d_tile)) * 4l :
        nrows * n_heads * nchmax * (hs_mx + 2l) * 4l)
    var bx = pool_acquire(g_pool, g_dev, bytes_x)
    var bxb = pool_acquire(g_pool, g_dev, bytes_xb)
    let bytes_cap = same && mtp_block_attached(t) ? uint64(mtp_block_ncap() * nrows * dim * 4l) : 0ul   //! the same-slab rows' layer outputs the block drafter reads
    var bcap = bytes_cap > 0ul ? pool_acquire(g_pool, g_dev, bytes_cap) : null
    let tiles = same || (metal_rows8_on() && nrows > 8l && nrows <= METAL_BATCH_TILED_ROWS)   //! past eight rows the step's sites take row tiles of one weight pass: a same-slab verify's, and a plain batch's
    let twins = step_twins(t, nrows, tiles)
    let bytes_xh = twins ? uint64(max(mp, KQ_HALF_TWIN_ROWS) * max(dim, qd_mx) * 2l) : 0ul
    let bytes_fgh = twins ? uint64(max(mp, KQ_HALF_TWIN_ROWS) * hid_mx * 2l) : 0ul
    var bxh = twins ? pool_acquire(g_pool, g_dev, bytes_xh) : null
    var bfgh = twins ? pool_acquire(g_pool, g_dev, bytes_fgh) : null
    let tabs = twins && rows8_table_rows(t, nrows, tiles)
    let tab_tiles = (max(nrows, 8l) + 7l) / 8l   //! a row tile's sums follow the tile before it
    let bytes_xs = tabs ? uint64(max(dim, qd_mx) / 32l * 8l * 4l * tab_tiles) : 0ul
    let bytes_fgs = tabs ? uint64(hid_mx / 32l * 8l * 4l * tab_tiles) : 0ul
    var bxt = tabs ? pool_acquire(g_pool, g_dev, bytes_xh) : null
    var bxs = tabs ? pool_acquire(g_pool, g_dev, bytes_xs) : null
    var bfgt = tabs ? pool_acquire(g_pool, g_dev, bytes_fgh) : null
    var bfgs = tabs ? pool_acquire(g_pool, g_dev, bytes_fgs) : null
    var bxb2 = pool_acquire(g_pool, g_dev, bytes_x)
    var bqkv = pool_acquire(g_pool, g_dev, bytes_qkv)
    var bhb = pool_acquire(g_pool, g_dev, bytes_h)
    var bhb2 = pool_acquire(g_pool, g_dev, bytes_h)
    var bhs = nsh > 0l ? pool_acquire(g_pool, g_dev, bytes_h) : null   //! the shared expert's own panel: the fused pair keeps the routed activations in bhb across it
    var bpart = (use_attn_d || chunked) ? pool_acquire(g_pool, g_dev, bytes_part) : null
    // one pooled partial-plane buffer serves every split-K site (sized to the largest enabled —
    // w2's S8 x 32 x dim is 3MB at 3B); sites run serially, so reuse is free
    var bytes_sk = 0ul
    if (qkv_sk > 0l) {
        bytes_sk = uint64(qkv_sk * 32l * qkvd_mx * 4l)   // hetero: sized for the wider class
    }
    if (wo_sk > 0l) {
        bytes_sk = max(bytes_sk, uint64(wo_sk * 32l * dim * 4l))
    }
    if (w2_sk > 0l) {
        bytes_sk = max(bytes_sk, uint64(w2_sk * 32l * dim * 4l))
    }
    var bpsk = bytes_sk > 0ul ? pool_acquire(g_pool, g_dev, bytes_sk) : null
    var bt = BatchTier(use_mm = use_mm, use_gemm = use_gemm, mp = mp, nrows = nrows, bpsk = bpsk, tiled = tiles)
    let bytes_mlg = uint64(mr * (c.n_expert + 1l) * 4l)
    let bytes_msel = uint64(mr * 2l * c.n_expert_used * 4l)
    let bytes_mdn = uint64(mr * c.n_expert_used * dim * 4l)
    var bmlg = moe ? pool_acquire(g_pool, g_dev, bytes_mlg) : null
    var bmsel = moe ? pool_acquire(g_pool, g_dev, bytes_msel) : null
    var bmdn = moe ? pool_acquire(g_pool, g_dev, bytes_mdn) : null
    let bytes_mg4x = uint64(mr * dim * 4l)
    let bytes_mgh = uint64(mr * knfe * 4l)
    var bmg4x = g4moe ? pool_acquire(g_pool, g_dev, bytes_mg4x) : null
    var bmg4rt = g4moe ? pool_acquire(g_pool, g_dev, bytes_mg4x) : null
    var bmgh = g4moe ? pool_acquire(g_pool, g_dev, bytes_mgh) : null
    var bmgh2 = g4moe ? pool_acquire(g_pool, g_dev, bytes_mgh) : null
    // the recurrent rows' planes (nrows deep) and the gated-attention pair; the slots are the sessions'
    let cd = dn ? dn_conv_dim(c) : 0l
    let di = dn ? c.ssm_d_inner : 0l
    let nvh = dn ? c.ssm_dt_rank : 0l
    let mdn = max(mr, mp)   //! the recurrent projections are weight sites: the GEMM tier writes its whole M pad into them
    let bytes_dn_cd = uint64(mdn * cd * 4l)
    let bytes_dn_di = uint64(mdn * di * 4l)
    let bytes_dn_h = uint64(mdn * nvh * 4l)
    var bdn_qkv = dn ? pool_acquire(g_pool, g_dev, bytes_dn_cd) : null
    var bdn_cv = dn ? pool_acquire(g_pool, g_dev, bytes_dn_cd) : null
    var bdn_z = dn ? pool_acquire(g_pool, g_dev, bytes_dn_di) : null
    var bdn_o = dn ? pool_acquire(g_pool, g_dev, bytes_dn_di) : null
    var bdn_b = dn ? pool_acquire(g_pool, g_dev, 2ul * bytes_dn_h) : null
    var bdn_g = dn ? pool_acquire(g_pool, g_dev, bytes_dn_h) : null
    var u_cd = dn ? uniform_u32(uint(cd)) : null
    var u_nvh = dn ? uniform_u32(uint(nvh)) : null
    var u_nvh2 = dn ? uniform_u32(uint(2l * nvh)) : null
    var u_di = dn ? uniform_u32(uint(di)) : null
    var dn_tab : tuple<buf : MetalBuffer?; bytes : uint64>
    if (dn) {
        dn_tab = dn_grp_upload()
    }
    let bytes_qg = uint64(mdn * qd * 4l)   //! the gated q projection is a weight site too: an eight-row form writes its whole panel
    var bdn_qg = c.q_gated ? pool_acquire(g_pool, g_dev, 2ul * bytes_qg) : null
    var bdn_gate = c.q_gated ? pool_acquire(g_pool, g_dev, bytes_qg) : null
    var u_dn_qd2 = c.q_gated ? uniform_u32(uint(2l * qd)) : null
    var u_total_qd = c.q_gated ? uniform_u32(uint(nrows * qd)) : null
    // the hyper-connection rows (qwen4exp): the wide residual and the mixer scratch at mp rows, the n-gram side input's rows
    let hc = c.hyper_conn
    let png = has_ple_ngram(c)
    let hcd = hc ? hc_dim(c) : 0l
    let bytes_hcd = uint64(hcd * 4l)
    let bytes_lr = uint64(c.hc_low_rank * 4l)
    let bytes_hc = uint64(c.hc_count * 4l)
    let rows_hc = uint64(mp)
    var bhc = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hcd) : null
    var bhc_xn = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hcd) : null
    var bhc_gate = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hcd) : null
    var bhc_lo = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_lr) : null
    var bhc_inj_a = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hc) : null
    var bhc_inj_f = hc ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hc) : null
    var u_hcd = hc ? uniform_u32(uint(hcd)) : null
    var u_hc = hc ? uniform_u32(uint(c.hc_count)) : null
    var u_lr = hc ? uniform_u32(uint(c.hc_low_rank)) : null
    var u_lr_tot = hc ? uniform_u32(uint(nrows * c.hc_low_rank)) : null
    var u_hcd_tot = hc ? uniform_u32(uint(nrows * hcd)) : null
    let ind = png ? ple_in_dim(c) : 0l
    let bytes_ple_in = uint64(ind * 4l)
    let ple_gather_dev = png && ngram_dev_ok(t)
    var ng : tuple<emb : MetalBuffer?; ids : MetalBuffer?; bytes_ids : uint64; ids_off : uint64>
    if (ple_gather_dev) {
        ng = ngram_gather_acquire(t, nrows, bytes_ple_in)
    }
    var bple_emb = ple_gather_dev ? ng.emb : (png ? pool_acquire_untracked(g_upool, g_dev, uint64(nrows) * bytes_ple_in) : null)
    let bytes_ple_ids = ng.bytes_ids
    let ple_ids_off = ng.ids_off
    var bple_ids = ng.ids
    var bple_key = png ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hcd) : null
    var bple_gated = png ? pool_acquire(g_pool, g_dev, rows_hc * bytes_hcd) : null
    var bple_val = png ? pool_acquire(g_pool, g_dev, bytes_x) : null
    var u_ple_in = png ? uniform_u32(uint(ind)) : null
    let bytes_log = uint64(mp * c.vocab_size * 4l)
    var bxf = gpu_logits ? pool_acquire(g_pool, g_dev, bytes_x) : null
    var blog = gpu_logits ? pool_acquire(g_pool, g_dev, bytes_log) : null
    var bcos = pool_acquire_untracked(g_upool, g_dev, bytes_tab)
    var bsin = pool_acquire_untracked(g_upool, g_dev, bytes_tab)
    let dual_rope = has_dual_rope(c)
    var bcos_swa = dual_rope ? pool_acquire_untracked(g_upool, g_dev, bytes_tab_sw) : null
    var bsin_swa = dual_rope ? pool_acquire_untracked(g_upool, g_dev, bytes_tab_sw) : null
    var brt = pool_acquire_untracked(g_upool, g_dev, bytes_rt)
    var u_dim = uniform_u32(uint(dim))
    let k_dim = uint(dim)
    var u_qd = uniform_u32(uint(qd))
    var u_kvd = uniform_u32(uint(kv_dim))
    var u_qkvd = uniform_u32(uint(qkvd))
    var u_hidden = uniform_u32(uint(hidden))
    var u_hidden2 = hid2 > 0l ? uniform_u32(uint(hid2)) : null
    var u_hs = uniform_u32(uint(head_size))
    var u_eps = uniform_f32(c.norm_eps)
    var u_softcap = uniform_f32(c.attn_logit_softcap)
    var u_zero32 = uniform_u32(0u)
    var u_one32 = uniform_u32(1u)   //! the shared expert's gate dot is a 1-row router GEMV
    // the SLIDING-class uniform twins (hetero models — uniform models leave these null and
    // every layer binds the base set)
    var u_qd_sw = hetero ? uniform_u32(uint(qd_sw)) : null
    var u_kvd_sw = hetero ? uniform_u32(uint(kvd_sw)) : null
    var u_qkvd_sw = hetero ? uniform_u32(uint(qkvd_sw)) : null
    var u_hs_sw = hetero ? uniform_u32(uint(hs_sw)) : null
    // the V-from-K / v_norm sites: v segment element offset within a fused-QKV row, per class
    // per-row depths differ, so the batch kernels derive wstart from `window` + their row's cnt
    var u_winsl = c.sliding_window > 0l ? uniform_u32(uint(c.sliding_window)) : null
    // suppressed token ids pin to -1e30 after the cap (gemma4), the CPU order
    let nsupp = long_length(t.suppress)
    var bsupp : MetalBuffer?
    if (gpu_logits && nsupp > 0l) {
        bsupp = pool_acquire_untracked(g_upool, g_dev, uint64(nsupp * 4l))
        unsafe {
            var sp = reinterpret<uint?>(metal_buffer_contents(bsupp))
            for (i in range64(nsupp)) {
                sp[i] = uint(t.suppress[i])
            }
        }
    }
    var u_s16 = uniform_u32(s16 ? 1u : 0u)
    var u_total_dim = uniform_u32(uint(nrows * dim))
    var u_total_h = uniform_u32(uint(nrows * hidden))
    var u_total_h2 = hid2 > 0l ? uniform_u32(uint(nrows * hid2)) : null
    // the E-series' per-layer side rows, position-major: built on the device off the rows' token ids, or the CPU pre-step's poked
    let plef = has_ple(c)
    let ple_n = plef ? c.n_embd_per_layer : 0l
    let bytes_ple = uint64(c.n_layers * nrows * ple_n * 4l)
    var ple_r = StepRes(bytes_ple = bytes_ple)   //! the side rows' buffers, `ple_step_dev`'s
    if (plef) {
        ple_step_dev(t, ple_r, metal_ple_dev_said("decode", t))
    }
    var u_ple = plef ? uniform_u32(uint(ple_n)) : null
    let same_toks = same && g_b_same_toks != null   //! the same-slab rows' ids ride the device already
    let gpu_toks = (g_b_gather || same_toks) && emb_dev_gather_ok(t)   //! every row's embed off its id: the same-slab rows' ids on the device, else the rows' ids poked up
    var row_tok = ((gpu_toks || ple_r.ple_dev) && !same_toks) ? pool_acquire_untracked(g_upool, g_dev, uint64(nrows * 4l)) : null
    var btoks = row_tok != null ? row_tok : g_b_same_toks
    // MoE per-step uniforms (the expert twins' stride set; see enc_moe_gemv)
    var u_moe_ne = moe ? uniform_u32(uint(c.n_expert)) : null
    var u_moe_ner = moe ? uniform_u32(uint(router_plane_rows(c))) : null
    var u_moe_nsh = nsh > 0l ? uniform_u32(uint(nsh)) : null
    var u_moe_shtot = nsh > 0l ? uniform_u32(uint(nrows * nsh)) : null
    var u_moe_k = moe ? uniform_u32(uint(c.n_expert_used)) : null
    var u_moe_nfe = moe ? uniform_u32(uint(c.n_ff_exp)) : null
    let k_moe_nfe = uint(c.n_ff_exp)
    var u_moe_eblk = moe ? uniform_u32(uint(dim * c.n_ff_exp / 32l)) : null
    let k_moe_eblk = uint(dim * c.n_ff_exp / 32l)
    var u_moe_esb = moe ? uniform_u32(uint(dim * c.n_ff_exp / 256l)) : null
    let k_moe_esb = uint(dim * c.n_ff_exp / 256l)
    var u_moe_ss = moe ? uniform_u32(uint(2l * c.n_expert_used)) : null
    let k_moe_ss = uint(2l * c.n_expert_used)
    var u_moe_xs_dn = moe ? uniform_u32(uint(c.n_ff_exp)) : null
    let k_moe_xs_dn = uint(c.n_ff_exp)
    var u_moe_knfe = moe ? uniform_u32(uint(knfe)) : null
    let k_moe_knfe = uint(knfe)
    var u_moe_kdim = moe ? uniform_u32(uint(c.n_expert_used * dim)) : null
    let k_moe_kdim = uint(c.n_expert_used * dim)
    var u_moe_tot = moe ? uniform_u32(uint(nrows * knfe)) : null
    var u_moe_invd = g4moe ? uniform_f32(1.0 / sqrt(float(dim))) : null
    var u_moe_gmode = moe ? uniform_u32(c.moe_gate == MoeGate.softmax_weight ? 1u : (c.norm_topk_prob ? 0u : 2u)) : null
    let k_moe_gmode = c.moe_gate == MoeGate.softmax_weight ? 1u : (c.norm_topk_prob ? 0u : 2u)
    var u_hass = c.attn_sinks ? uniform_u32(1u) : null
    var u_nch = (!use_attn_d && chunked) ? uniform_u32(uint(nchmax)) : null
    var u_nsgs = use_attn_d ? uniform_u32(uint(d_nsgs)) : null
    var u_vocab = gpu_logits ? uniform_u32(uint(c.vocab_size)) : null
    L.bx = bx
    L.poke_x = !gpu_toks
    L.bcos = bcos
    L.bsin = bsin
    L.bcos_swa = bcos_swa
    L.bsin_swa = bsin_swa
    L.bytes_tab = bytes_tab
    L.bytes_tab_sw = bytes_tab_sw
    L.bple = ple_r.ple_dev ? default<MetalBuffer?> : ple_r.bple
    L.row_tok = row_tok
    L.ple_n = ple_n
    L.dim = dim
    L.nrows = nrows
    L.layers = c.n_layers
    unsafe {
        memcpy(metal_buffer_contents(brt), addr < void? >(g_b_rte[0]), bytes_rt)
    }
    if (!pre) {
        if (png) {   // each row's n-gram heads: the arch's pre-stack hook gathers them against that session's window and advances it
            for (i in range64(nrows)) {
                var sp = sessions[i]
                invoke(t.blocks.pre_stack_decode, t, *sp, ws.row_tokens[i], ws.positions[i])
                if (ple_gather_dev) {
                    ngram_ctx_poke(bple_ids, ple_ids_off, i, sp.ple_ids)
                } else {
                    unsafe {
                        memcpy(reinterpret<void?>(reinterpret<uint8?>(metal_buffer_contents(bple_emb)) + uint64(i) * bytes_ple_in), addr < void? >(sp.ple_emb[0]), bytes_ple_in)
                    }
                }
            }
        }
        batch_step_poke(L, ws)
    }
    g_us_bsetup += get_time_nsec(ts_all) / 1000l
    let ts_enc = ref_time_ticks()
    let ncb = min(g_bncb, c.n_layers)
    let lay_per_cb = (c.n_layers + ncb - 1l) / ncb
    var cbs : array<MetalCommandBuffer?>   // two steps' cb lists are alive at once (this one + the pending L.cbs), so a reused global cannot serve
    cbs |> reserve(ncb)   // nolint:PERF026 — see the declaration above; bounded by ncb
    // concurrent-encode rail: a concurrent encoder + explicit barriers ONLY at real buffer hazards
    // (the serial encoder implicit-barriers every dispatch). Gated to a full pipeline — a knockout
    // (g_skip) run stays on the serial encoder so a skipped stage can't leave a dependent unbarriered.
    let conc = g_bconcurrent && empty(g_skip)
    var cb = metal_new_command_buffer_unretained(g_queue)
    if (same_toks && g_b_same_chain_on) {   //! the drafts writing the rows' ids run first, on a serial pass of their own; tracked buffers order the passes
        var cenc = metal_new_compute_encoder(cb)
        invoke(g_b_same_chain, t, cenc)
        metal_end_encoding(cenc)
        metal_release(cenc)
        g_chain_rounds++
    }
    hz_arm(conc)   // the range oracle: the *_b encoders self-declare, hz_gate barriers at real hazards
    var enc = conc ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    if (gpu_toks) {
        var u_esc = c.embed_scale != 1.0 ? uniform_f32(c.embed_scale) : g_one
        enc_embed_dev(enc, t, btoks, 0ul, bx, 0ul, nrows, u_dim, u_esc)
        g_b_emb_gathered += nrows
        if (u_esc != g_one) {
            L.upooled |> push((buf = u_esc, size = 4ul))
        }
    }
    if (ple_r.ple_dev) {   //! the rows' side input off their own token ids, after their embed rows landed in bx
        enc_ple_pre_dev(enc, t, btoks, 0ul, bx, ple_r.bple, ple_r.bple_proj, ple_r.u_ple_all, ple_r.u_ple_sq, nrows)
    }
    // layer-0 attention norm (the per-layer trailing add+rms feeds the NEXT layer's); a hyper-connection model opens the rows' wide residual instead
    var xh0 = false
    var xt0 = false
    if (g_skip != "ew") {
        if (hc) {
            enc_hc_init(enc, bx, bhc, hc_init_args(c, nrows), nrows * hcd)
        } else {
            var bw_att0 = upload_region(unsafe(addr < void? >(t.fblob[t.rms_att_off])), uint64(dim * 4l))
            if (bxt != null) {
                enc_rms_bhxt(enc, bx, 0ul, bw_att0, bxb, u_dim, u_eps, bxh, bxt, bxs, nrows)
                xh0 = true
                xt0 = true
            } elif (bxh != null) {
                enc_rms_bhx(enc, bx, 0ul, bw_att0, bxb, u_dim, u_eps, bxh, nrows)
                xh0 = true
            } else {
                enc_rms_b(enc, bx, 0ul, bw_att0, bxb, u_dim, u_eps, nrows)
            }
        }
    }
    var r = StepRes(valid = true, pos = maxcnt - 1l, chain_pos = maxcnt - nrows, nrows = nrows, kdt = kdt, hetero = hetero, moe = moe,
        chunked = chunked, attn_d = use_attn_d, d_nsgs = d_nsgs, d_tile = d_tile, nchmax = nchmax, hid0 = hidden,
        u_hidden2 = u_hidden2, u_total_h2 = u_total_h2, bcap = bcap, bytes_cap = bytes_cap,
        ple = plef, bple = ple_r.bple, u_ple = u_ple, bytes_ple = bytes_ple, ple_dev = ple_r.ple_dev,
        bple_proj = ple_r.bple_proj, u_ple_all = ple_r.u_ple_all, u_ple_sq = ple_r.u_ple_sq,
        hc = hc, png = png, batch_rows = true, bytes_hcd = bytes_hcd, bytes_lr = bytes_lr, bytes_hc = bytes_hc, bytes_ple_in = bytes_ple_in,
        bhc = bhc, bhc_xn = bhc_xn, bhc_gate = bhc_gate, bhc_lo = bhc_lo, bhc_inj_a = bhc_inj_a, bhc_inj_f = bhc_inj_f,
        u_hcd = u_hcd, u_hc = u_hc, u_lr = u_lr, u_lr_tot = u_lr_tot, u_hcd_tot = u_hcd_tot,
        bple_emb = bple_emb, bple_key = bple_key, bple_gated = bple_gated, bple_val = bple_val, u_ple_in = u_ple_in,
        ple_gather_dev = ple_gather_dev, bple_ids = bple_ids, bytes_ple_ids = bytes_ple_ids, ple_ids_off = ple_ids_off,
        dn = dn, bdn_qkv = bdn_qkv, bdn_cv = bdn_cv, bdn_z = bdn_z, bdn_o = bdn_o, bdn_b = bdn_b, bdn_g = bdn_g,
        u_cd = u_cd, u_nvh = u_nvh, u_nvh2 = u_nvh2, u_di = u_di, dn_ba_rows = dn && (t.dn_ba_f32 || dn_ba_contiguous(t)),
        moe_rt_fused = empty(g_skip) && metal_kq_fat_mode() >= 1 && moe_rt_fused_ok(t),
        bdn_grp = dn_tab.buf, dn_ng = g_b_dn_ng, dn_npmax = batch_group_rows_max(nrows),
        bdn_qg = bdn_qg, bdn_gate = bdn_gate, u_dn_qd2 = u_dn_qd2, u_total_qd = u_total_qd,
        bx = bx, bxb = bxb, bxb2 = bxb2, bqkv = bqkv, bh12 = bhb, bh12b = bhb2, bh12s = bhs, bpart = bpart,
        bxh = bxh, bfgh = bfgh, bytes_xh = bytes_xh, bytes_fgh = bytes_fgh, xh_ok = xh0,
        bxt = bxt, bxs = bxs, bfgt = bfgt, bfgs = bfgs, bytes_xs = bytes_xs, bytes_fgs = bytes_fgs, xt_ok = xt0,
        bcos = bcos, bsin = bsin, bcos_swa = bcos_swa, bsin_swa = bsin_swa, brt = brt,
        bmoe_lg = bmlg, bmoe_sel = bmsel, bmoe_dn = bmdn, bmoe_rt = bmg4rt, bmg4x = bmg4x, bmgh = bmgh, bmghb = bmgh2,
        bt = bt, mv_kdim = mv_kdim, mv_wo = mv_wo, mv_w2 = mv_w2, wo_sk = wo_sk, w2_sk = w2_sk, cls64 = cls64, fuse13 = fuse13,
        u_dim = u_dim, u_qd = u_qd, u_kvd = u_kvd, u_qkvd = u_qkvd, u_hidden = u_hidden, u_hs = u_hs, u_eps = u_eps,
        u_zero32 = u_zero32, u_one32 = u_one32, u_total_dim = u_total_dim, u_total_h = u_total_h,
        u_hs_sw = u_hs_sw, u_kvd_sw = u_kvd_sw, u_qd_sw = u_qd_sw, u_qkvd_sw = u_qkvd_sw,
        u_moe_ne = u_moe_ne, u_moe_ner = u_moe_ner, u_moe_k = u_moe_k, u_moe_nfe = u_moe_nfe, u_moe_knfe = u_moe_knfe, u_moe_ss = u_moe_ss, u_moe_nsh = u_moe_nsh, u_moe_shtot = u_moe_shtot,
        u_moe_kdim = u_moe_kdim, u_moe_tot = u_moe_tot, u_moe_eblk = u_moe_eblk, u_moe_esb = u_moe_esb,
        u_moe_xs_dn = u_moe_xs_dn, u_moe_invd = u_moe_invd, u_moe_gmode = u_moe_gmode,
        k_dim = k_dim, k_qd = uint(qd), k_kvd = uint(kv_dim), k_qkvd = uint(qkvd), k_hs = uint(head_size), k_nh = uint(n_heads),
        k_npq = uint(qd / 2l), k_npall = uint((qd + kv_dim) / 2l), k_nblk = uint(kv_dim / 32l), k_voffe = uint(qd + kv_dim),
        k_kstride = uint(blockc ? kv_dim / 32l : kv_dim), k_kvm = uint(n_heads / c.n_kv_heads),
        k_scale = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(head_size)),
        k_qd_sw = uint(qd_sw), k_kvd_sw = uint(kvd_sw), k_qkvd_sw = uint(qkvd_sw), k_hs_sw = uint(hs_sw),
        k_npq_sw = uint(qd_sw / 2l), k_npall_sw = uint((qd_sw + kvd_sw) / 2l), k_nblk_sw = uint(kvd_sw / 32l), k_voffe_sw = uint(qd_sw + kvd_sw),
        k_kstride_sw = uint(blockc ? kvd_sw / 32l : kvd_sw), k_kvm_sw = uint(n_heads / kvh_sw),
        k_scale_sw = c.attn_scale > 0.0 ? c.attn_scale : 1.0 / sqrt(float(hs_sw)),
        k_eps = c.norm_eps, k_neox = c.rope_neox ? 1u : 0u, k_hasb = c.attn_qkv_bias ? 1u : 0u, k_hasn = c.qk_norm ? 1u : 0u,
        k_rot = uint(max(c.rope_dim, 0l)),
        k_moe_nfe = k_moe_nfe, k_moe_eblk = k_moe_eblk, k_moe_esb = k_moe_esb, k_moe_ss = k_moe_ss, k_moe_xs_dn = k_moe_xs_dn,
        k_moe_knfe = k_moe_knfe, k_moe_kdim = k_moe_kdim, k_moe_gmode = k_moe_gmode)
    r.qsa = qsa_rows_of_batch(ws, sessions, nrows, poff)
    r.qsa_multi = true
    qsa_step_bufs(t, r, maxcnt - nrows, nrows)
    qsa_census_add(MetalQsaStep.batch, kv_region_qsa_planes(sessions[0].uid).on, maxcnt > qsa_dense_rows(c), r)
    var le = BatchLayerEnc(r = unsafe(addr(r)))
    var dnli = 0l
    let tiled_was = g_rows_tiled
    g_rows_tiled = tiles   //! the recurrent layers' projections are rows sites of their own tier: they take the step's row tiles too
    for (l in range64(c.n_layers)) {
        le->encode(t, enc, l, dnli)
        // group boundary: commit this slice so the driver schedules it under the earlier
        // slices' GPU execution; queue order serializes the pieces
        if ((l + 1l) % lay_per_cb == 0l && l + 1l < c.n_layers) {
            metal_end_encoding(enc)
            metal_release(enc)
            if (!pre) {
                metal_commit(cb)
            }
            cbs |> push(cb)   // nolint:PERF026 — see the cbs declaration
            cb = metal_new_command_buffer_unretained(g_queue)
            enc = conc ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
            // fresh encoder + in-order queue serialize cross-cb hazards — start the tracker clean
            hz_arm(conc)   // fresh encoder — start the tracker clean (queue order covers cross-cb)
        }
    }
    g_rows_tiled = tiled_was
    var nc_all = false
    if (gpu_logits) {
        // batched final rmsnorm + classifier — the caller's CPU classifier step is skipped; the hyper-connection head mixer stands where the norm would
        let cls_twin = !hc && r.bxh != null && rows8_rows(nrows) && metal_rows8_twin_fed(cls_fmt)   //! the rows8 site reads the norm's f16 twin, no prep
        if (hc) {
            hc_mix_rows(r, t, enc, r.bhc, t.hc_head_norm_off, t.hc_head_down_off, t.hc_head_up_off, -1l, hc_head_site(t.config), bxf, null)
        } else {
            var bwfin = upload_region(unsafe(addr < void? >(t.fblob[t.rms_final_off])), uint64(dim * 4l))
            if (cls_twin) {
                enc_rms_bhx(enc, bx, 0ul, bwfin, bxf, u_dim, u_eps, r.bxh, nrows)
            } else {
                enc_rms_b(enc, bx, 0ul, bwfin, bxf, u_dim, u_eps, nrows)
            }
        }
        if (g_skip != "cls") {
            enc_batch_site(enc, t, bt, cls_fmt, t.wcls_off, c.vocab_size, dim, c.vocab_size, bxf, blog, u_dim, u_vocab, u_vocab, 0l, mv_kdim, 0l, cls64,
                cls_twin ? r.bxh : null)
        }
        if (g_skip != "cls_epi" && (c.final_logit_softcap > 0.0 || bsupp != null)) {   //! the final softcap, then the suppressed ids, over the live rows
            enc_cls_epi_rows(enc, blog, bsupp, c.vocab_size, nrows, c.final_logit_softcap, nsupp)
        }
        // zero-copy logits: scatter each staging row into its session's wrapped storage ON the cb.
        // All-or-nothing per step: one unwrappable session keeps the whole
        // step on the landing scatter. Pipe mode writes s.logits ASYNCHRONOUSLY — fixed-token-only.
        if (same) {
            let bytes_arg = uint64(max(nrows, 16l) * 4l)
            var bvarg = pool_acquire(g_pool, g_dev, bytes_arg)
            enc_argmax_two_pass(enc, blog, bvarg, u_vocab, nrows)
            L.bvarg = bvarg
            L.pooled |> push((buf = bvarg, size = bytes_arg))
        }
        nc_all = !same
        for (i in range64(nrows)) {
            nc_all &&= nc_logits_for(g_dev, *sessions[i]) != null
        }
        if (nc_all) {
            for (i in range64(nrows)) {
                enc_copy_row(enc, blog, uint64(i * c.vocab_size * 4l), nc_logits_for(g_dev, *sessions[i]), 0ul, u_vocab, c.vocab_size)
            }
        }
    }
    metal_end_encoding(enc)
    metal_release(enc)
    if (!pre) {
        metal_commit(cb)
    }
    cbs |> push(cb)   // nolint:PERF026 — see the cbs declaration
    hz_arm(false)   // disarm the oracle with the encoder — a leaked arm would eat the next CAPTURE's stage
    g_us_bencode += get_time_nsec(ts_enc) / 1000l
    // the landing stash (the slot was emptied by its last finish or discard)
    L.cbs <- cbs   // emptied by release_landing's clear(); capacity deliberately retained
    // every run below APPENDS: the same-slab argmax and the embed-scale uniform were pushed during the encode
    L.pooled |> push((buf = bx, size = bytes_x))
    if (bcap != null) {
        L.pooled |> push((buf = bcap, size = bytes_cap))
    }
    L.pooled |> push((buf = bxb, size = bytes_xb))   // nolint:STYLE012 — appends, as above
    L.pooled |> push((buf = bxb2, size = bytes_x))
    L.pooled |> push((buf = bqkv, size = bytes_qkv))
    L.pooled |> push((buf = bhb, size = bytes_h))
    L.pooled |> push((buf = bhb2, size = bytes_h))
    if (twins) {
        L.pooled |> push((buf = bxh, size = bytes_xh))   // nolint:STYLE012
        L.pooled |> push((buf = bfgh, size = bytes_fgh))
    }
    if (tabs) {
        L.pooled |> push((buf = bxt, size = bytes_xh))   // nolint:STYLE012
        L.pooled |> push((buf = bxs, size = bytes_xs))
        L.pooled |> push((buf = bfgt, size = bytes_fgh))
        L.pooled |> push((buf = bfgs, size = bytes_fgs))
    }
    if (use_attn_d || chunked) {
        L.pooled |> push((buf = bpart, size = bytes_part))
    }
    if (r.qsa) {
        L.pooled |> push((buf = r.bqy, size = r.bytes_qy))
        L.upooled |> push((buf = r.bqrt, size = r.bytes_qrt))
    }
    if (r.qsa_picked) {
        L.pooled |> push((buf = r.bqsc, size = r.bytes_qsc))   // nolint:STYLE012
        L.pooled |> push((buf = r.bqlst, size = r.bytes_qlst))
        L.pooled |> push((buf = r.bqh, size = r.bytes_qh))
    }
    if (bytes_sk > 0ul) {
        L.pooled |> push((buf = bpsk, size = bytes_sk))
    }
    if (moe) {
        L.pooled |> push((buf = bmlg, size = bytes_mlg))   // nolint:STYLE012
        L.pooled |> push((buf = bmsel, size = bytes_msel))
        L.pooled |> push((buf = bmdn, size = bytes_mdn))
        if (bhs != null) {
            L.pooled |> push((buf = bhs, size = bytes_h))
        }
        L.upooled |> push((buf = u_moe_ne, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_moe_ner, size = 4ul))
        L.upooled |> push((buf = u_moe_k, size = 4ul))
        L.upooled |> push((buf = u_moe_nfe, size = 4ul))
        L.upooled |> push((buf = u_moe_eblk, size = 4ul))
        L.upooled |> push((buf = u_moe_esb, size = 4ul))
        L.upooled |> push((buf = u_moe_ss, size = 4ul))
        L.upooled |> push((buf = u_moe_xs_dn, size = 4ul))
        L.upooled |> push((buf = u_moe_knfe, size = 4ul))
        L.upooled |> push((buf = u_moe_kdim, size = 4ul))
        L.upooled |> push((buf = u_moe_tot, size = 4ul))
        if (g4moe) {
            L.pooled |> push((buf = bmg4x, size = bytes_mg4x))   // nolint:STYLE012
            L.pooled |> push((buf = bmg4rt, size = bytes_mg4x))
            L.pooled |> push((buf = bmgh, size = bytes_mgh))
            L.pooled |> push((buf = bmgh2, size = bytes_mgh))
            L.upooled |> push((buf = u_moe_invd, size = 4ul))
        }
        L.upooled |> push((buf = u_moe_gmode, size = 4ul))
    }
    if (u_hass != null) {
        L.upooled |> push((buf = u_hass, size = 4ul))
    }
    if (use_attn_d) {
        L.upooled |> push((buf = u_nsgs, size = 4ul))
    } elif (chunked) {
        L.upooled |> push((buf = u_nch, size = 4ul))
    }
    if (gpu_logits) {
        L.pooled |> push((buf = bxf, size = bytes_x))   // nolint:STYLE012
        L.pooled |> push((buf = blog, size = bytes_log))
        L.upooled |> push((buf = u_vocab, size = 4ul))
    }
    if (bsupp != null) {
        L.upooled |> push((buf = bsupp, size = uint64(nsupp * 4l)))
    }
    if (u_winsl != null) {
        L.upooled |> push((buf = u_winsl, size = 4ul))
    }
    if (hetero) {
        L.upooled |> push((buf = u_qd_sw, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_kvd_sw, size = 4ul))
        L.upooled |> push((buf = u_qkvd_sw, size = 4ul))
        L.upooled |> push((buf = u_hs_sw, size = 4ul))
    }
    L.upooled |> push((buf = u_softcap, size = 4ul))   // nolint:STYLE012
    L.upooled |> push((buf = u_zero32, size = 4ul))
    L.upooled |> push((buf = bcos, size = bytes_tab))
    L.upooled |> push((buf = bsin, size = bytes_tab))
    if (dual_rope) {
        L.upooled |> push((buf = bcos_swa, size = bytes_tab_sw))   // nolint:STYLE012
        L.upooled |> push((buf = bsin_swa, size = bytes_tab_sw))
    }
    L.upooled |> push((buf = brt, size = bytes_rt))   // nolint:STYLE012
    L.upooled |> push((buf = u_dim, size = 4ul))
    L.upooled |> push((buf = u_qd, size = 4ul))
    L.upooled |> push((buf = u_kvd, size = 4ul))
    L.upooled |> push((buf = u_qkvd, size = 4ul))
    L.upooled |> push((buf = u_hidden, size = 4ul))
    L.upooled |> push((buf = u_hs, size = 4ul))
    L.upooled |> push((buf = u_eps, size = 4ul))
    L.upooled |> push((buf = u_s16, size = 4ul))
    L.upooled |> push((buf = u_total_dim, size = 4ul))
    L.upooled |> push((buf = u_total_h, size = 4ul))
    L.upooled |> push((buf = u_one32, size = 4ul))
    if (u_moe_nsh != null) {
        L.upooled |> push((buf = u_moe_nsh, size = 4ul))   // nolint:STYLE012 - appends to the step's existing list
        L.upooled |> push((buf = u_moe_shtot, size = 4ul))
    }
    if (u_hidden2 != null) {
        L.upooled |> push((buf = u_hidden2, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_total_h2, size = 4ul))
    }
    if (plef) {
        if (ple_r.ple_dev) {
            L.pooled |> push((buf = ple_r.bple, size = bytes_ple))   // nolint:STYLE012
            L.pooled |> push((buf = ple_r.bple_proj, size = bytes_ple))
            L.upooled |> push((buf = ple_r.u_ple_sq, size = 4ul))
        } else {
            L.upooled |> push((buf = ple_r.bple, size = bytes_ple))
        }
        L.upooled |> push((buf = ple_r.u_ple_all, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_ple, size = 4ul))
    }
    if (row_tok != null) {
        L.upooled |> push((buf = row_tok, size = uint64(nrows * 4l)))
    }
    if (dn) {
        L.pooled |> push((buf = bdn_qkv, size = bytes_dn_cd))   // nolint:STYLE012
        L.pooled |> push((buf = bdn_cv, size = bytes_dn_cd))
        L.pooled |> push((buf = bdn_z, size = bytes_dn_di))
        L.pooled |> push((buf = bdn_o, size = bytes_dn_di))
        L.pooled |> push((buf = bdn_b, size = 2ul * bytes_dn_h))
        L.pooled |> push((buf = bdn_g, size = bytes_dn_h))
        L.upooled |> push((buf = u_cd, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_nvh, size = 4ul))
        L.upooled |> push((buf = u_nvh2, size = 4ul))
        L.upooled |> push((buf = u_di, size = 4ul))
        L.upooled |> push((buf = dn_tab.buf, size = dn_tab.bytes))
        L.dn_uids |> reserve(nrows)
        L.dn_pos |> reserve(nrows)
        for (i in range64(nrows)) {
            L.dn_uids |> push(sessions[i].uid)
            L.dn_pos |> push(ws.positions[i] + poff)
        }
        L.dn_soffs |> clear()
        L.dn_soffs |> push_from(g_b_dn_soffs)
        L.dn_epoch = g_dn_pool_epoch
    }
    if (hc) {
        L.pooled |> push((buf = bhc, size = rows_hc * bytes_hcd))   // nolint:STYLE012
        L.pooled |> push((buf = bhc_xn, size = rows_hc * bytes_hcd))
        L.pooled |> push((buf = bhc_gate, size = rows_hc * bytes_hcd))
        L.pooled |> push((buf = bhc_lo, size = rows_hc * bytes_lr))
        L.pooled |> push((buf = bhc_inj_a, size = rows_hc * bytes_hc))
        L.pooled |> push((buf = bhc_inj_f, size = rows_hc * bytes_hc))
        L.upooled |> push((buf = u_hcd, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_hc, size = 4ul))
        L.upooled |> push((buf = u_lr, size = 4ul))
        L.upooled |> push((buf = u_lr_tot, size = 4ul))
        L.upooled |> push((buf = u_hcd_tot, size = 4ul))
    }
    if (png) {
        if (ple_gather_dev) {
            L.pooled |> push((buf = bple_emb, size = uint64(nrows) * bytes_ple_in))
            L.upooled |> push((buf = bple_ids, size = bytes_ple_ids))
        } else {
            L.upooled |> push((buf = bple_emb, size = uint64(nrows) * bytes_ple_in))
        }
        L.pooled |> push((buf = bple_key, size = rows_hc * bytes_hcd))   // nolint:STYLE012
        L.pooled |> push((buf = bple_gated, size = rows_hc * bytes_hcd))
        L.pooled |> push((buf = bple_val, size = bytes_x))
        L.upooled |> push((buf = u_ple_in, size = 4ul))
    }
    if (c.q_gated) {
        L.pooled |> push((buf = bdn_qg, size = 2ul * bytes_qg))   // nolint:STYLE012
        L.pooled |> push((buf = bdn_gate, size = bytes_qg))
        L.upooled |> push((buf = u_dn_qd2, size = 4ul))   // nolint:STYLE012
        L.upooled |> push((buf = u_total_qd, size = 4ul))
    }
    L.blog = gpu_logits && !nc_all ? blog : null   // nc steps: the GPU scatter already fed s.logits
    L.sameslab = same
    L.bcap = bcap
    L.grp_nr |> clear()
    if (same) {
        for (n in g_b_grp_nr) {
            if (n > 0l) {
                L.grp_nr |> push(n)
            }
        }
    }
    //! a plain step on a NextN-headed (or carry-armed) model lands each row's post-norm hidden into its session's `mtp_h`, so the stream's next speculative round starts warm - the same-slab verify lands the rows into `mtp_hrows` instead
    let carry = same || c.n_layer_nextn > 0l || g_mtp_carry_hidden
    let carry_pre = c.n_layer_nextn > 0l ? mtp_carry_pre(c) : g_mtp_carry_pre
    L.bxf = carry && gpu_logits ? (hc ? bhc : (carry_pre ? bx : bxf)) : null   //! a hyper-connection model's carry is the wide residual row before the head mixer
    L.bxf_bytes = L.bxf != null ? nrows * (hc ? hcd : dim) * 4l : 0l
    L.xb = null   // the CPU-classifier tail's x_b writeback is the forward's to arm (sync-only; the pre rail needs GPU logits)
    L.sessions |> clear()
    L.sessions |> reserve(nrows)
    L.uids |> clear()
    L.uids |> reserve(nrows)
    L.ncbufs |> clear()
    L.nc_all = nc_all
    L.positions |> resize(nrows)
    L.koffs |> resize(nrows)
    L.voffs |> resize(nrows)
    L.caps |> resize(nrows)
    for (i in range64(nrows)) {
        L.sessions |> push(sessions[i])
        L.uids |> push(sessions[i].uid)
        if (nc_all) {
            L.ncbufs |> push(nc_logits_for(g_dev, *sessions[i]))
        }
        L.positions[i] = ws.positions[i] + poff
        L.koffs[i] = g_b_koffs[i]
        L.voffs[i] = g_b_voffs[i]
        L.caps[i] = g_b_caps[i]
    }
    L.seq = c.seq_len
    L.vocab = c.vocab_size
    L.kdt = kdt
    L.epoch = g_arena_epoch
    L.gpu_logits = gpu_logits
    if (!pre) {
        mark_rows_committed(L)
    }
}


// Knobs resolved once at [init]. They were read per decode step, and get_env_variable allocates
// its result in the context heap on every call — see PERF027.
var private g_env_batch_mm = false
var private g_env_attn_d = true
var private g_env_mtp_debug = ""

//! Test lever over the DASLLAMA_MTP_DEBUG bisect modes ("cold" logs the failing engagement gate;
//! "" restores; the reject seam is the common round's `set_mtp_force_reject_every`).
def public set_metal_mtp_debug(mode : string) {
    g_env_mtp_debug = mode
}

//! Test and race lever over `DASLLAMA_METAL_ATTN_D`: the single row's and the batched step's split single-pass
//! attention against the chunked per-(row, head) pair, flipped inside one process.
def public set_metal_attn_d(on : bool) {
    g_env_attn_d = on
    discard_pre()         // a step encoded under the other form would serve it one step late
    discard_batch_pre()
}

def public get_metal_attn_d() : bool => g_env_attn_d

let ATTN_TILE_FAR = 8192l   //! the keys from which a full-context layer's attention takes the tile form
var private g_attn_tile_far = ATTN_TILE_FAR   //! ... as set (`set_metal_attn_tile_far`); under 0, never

//! Test and race lever: the deepest row's count from which the single row, the verify's rows and the batch step take the tile
//! form on a full-context layer (0 = at every depth, under 0 = never)
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-attn-tile")]
def public set_metal_attn_tile_far(keys : int64) {
    g_attn_tile_far = keys
    discard_pre()         // a step encoded under the other form would serve it one step late
    discard_batch_pre()
    return if (keys == ATTN_TILE_FAR)
    let what = keys < 0l ? "never takes the tile form" : "takes the tile form from {keys} keys, not from {ATTN_TILE_FAR}"
    to_log(LOG_WARNING, "dasLLAMA metal decode: a full-context layer's attention {what}, as asked (set_metal_attn_tile_far; a negative count turns the form off, {ATTN_TILE_FAR} restores the default)\n")
}

def public get_metal_attn_tile_far() : int64 => g_attn_tile_far

var private g_attn_all_rows = -1l   //! the all-queries form's row floor as set (`set_metal_attn_all_rows`); under 0, the knob's

//! Test and race lever: the rows from which a one-stream step past the tile form's far count attends on the all-queries form
//! (0 = never, under 0 = `DASLLAMA_METAL_ATTN_ALL`'s floor)
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-attn-all")]
def public set_metal_attn_all_rows(rows : int64) {
    g_attn_all_rows = rows
    discard_pre()         // a step encoded under the other form would serve it one step late
    discard_batch_pre()
    return if (rows < 0l)
    let what = rows == 0l ? "never takes the all-queries form" : "takes the all-queries form from {rows} rows"
    to_log(LOG_WARNING, "dasLLAMA metal decode: a one-stream step's attention {what}, as asked (set_metal_attn_all_rows; a negative count restores DASLLAMA_METAL_ATTN_ALL's floor)\n")
}

def public get_metal_attn_all_rows() : int64 => g_attn_all_rows

[cold_path]   // one-time env resolution for the batched decode knobs; the caller tests one global
def private load_batch_knobs() {
    g_bgemm_min = int64(max(g_env_metal.batch_gemm_min, 2))
    g_bsk = g_env_metal.batch_sk
    g_bncb = int64(clamp(g_env_metal.batch_ncb, 1, 16))
    g_bconcurrent = g_env_metal.batch_concurrent
    g_bfuse = g_env_metal.batch_fuse
    g_bmv = g_env_metal.batch_mv
    g_bmv8 = g_env_metal.batch_mv8
    g_b_pipe = g_env_metal.batch_pipe
    g_b_pre = g_env_metal.batch_pre
}

[hot_path]   // per speculative round, reached through the engine's registered seat owner
def private metal_mtp_owns(t : Model) : bool => t.metal_blob

//! the registered overrides: the drivers, and the pool's spin window follows a step they served
[hot_path]
def private metal_decode_served(t : Model; var s : Session; token, pos : int64) : bool {
    let ok = metal_served(metal_decode_forward(t, s, token, pos))
    if (s.ple_gpu_pending) {   //! the gate took the pre-step: the step built it, or the CPU pre-step runs late for the CPU layers
        if (!ok) {
            ple_pre_decode(t, s, token)
        }
        s.ple_gpu_pending = false
    }
    return ok
}

[hot_path]
def private metal_batch_decode_served(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool
    => metal_served(metal_batch_decode_forward(t, ws, sessions, nrows))

[init]
def dasllama_metal_decode_register() {
    // registered but dormant: only select_decode_override("metal") (env rail DASLLAMA_PIN_DECODE
    // in the harnesses) activates it — the batch twin rides the same name — and unsupported
    // shapes decline per call
    register_decode_override("metal", @@metal_decode_served)
    register_mtp_block_device("metal", MtpBlockDeviceSeams(embed_rows = @@metal_block_embed_rows, cls_rows = @@metal_block_cls_rows))
    register_batch_decode_override("metal", @@metal_batch_decode_served)
    register_ple_gpu_decode_gate(@@metal_ple_decode_gate)
    register_reload_prep(@@model_verdicts_forget)
    register_reload_prep(@@discard_pre_encoded_steps)   // a reload orphans the pre-encoded steps — retire them before the regions drop
    register_kv_region_quiesce(@@discard_pre_encoded_steps)
    register_dn_owed_settle(@@dn_fold_settle)
    register_mtp_draft_override("metal", @@metal_mtp_draft_seat)
    register_mtp_verify_override("metal", @@metal_mtp_verify_seat)
    register_mtp_verify_rows_override("metal", @@metal_mtp_verify_rows_cap)
    register_mtp_rollback_override("metal", @@metal_mtp_rollback_seat)
    register_mtp_cold_override("metal", @@metal_mtp_cold_why)
    register_mtp_seam_override("metal", @@metal_mtp_seam_row)
    register_mtp_seat_owner("metal", @@metal_mtp_owns)
    register_embed_dev_gates("metal", @@metal_embed_dev_gate, @@metal_embed_dev_gate)
    register_embed_batch_gate("metal", @@metal_batch_embed_gate)
    g_env_batch_mm = g_env_metal.batch_mm
    g_env_attn_d = g_env_metal.attn_d
    decode_fuse_say()
    if (!g_env_attn_d) {
        to_log(LOG_WARNING, "dasLLAMA metal decode: DASLLAMA_METAL_ATTN_D=0 - the single row, the verify's rows and the batch step take the chunked attention pair past the single-dispatch ceiling (the fused form's control)\n")
    }
    g_env_mtp_debug = g_env_metal.mtp_debug
    g_wait_spin = g_env_metal.wait_spin   // the single-row finish_step reads it too, so it resolves here, not in the batch driver's knob loader
    kskip_arm()
    if (!empty(g_env_metal.kernel_skip)) {
        to_log(LOG_WARNING, "dasLLAMA metal: DASLLAMA_METAL_KERNEL_SKIP={g_env_metal.kernel_skip} - timing-attribution mode, the named kernels dispatch nothing and output is GARBAGE\n")
    }
    if (!empty(g_env_metal.decode_skip)) {
        set_metal_decode_skip(g_env_metal.decode_skip)   // routes through the unknown-token guard
        to_log(LOG_WARNING, "dasLLAMA metal decode: SKIP={g_skip} - timing-attribution mode, output is GARBAGE\n")
    }
    if (is_some(g_env_metal.spec)) {   // the spec chain's A/B rail: 0 off, 1 forced, -1 adaptive
        set_metal_decode_speculate(unwrap(g_env_metal.spec))
    }
}
