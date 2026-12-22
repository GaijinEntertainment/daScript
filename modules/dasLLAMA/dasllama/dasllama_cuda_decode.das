options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_cuda_decode shared public
options _function_length = 0   // the token chain's encode is one walk over the layers, as the Vulkan driver's is

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_classes public
require dasllama/dasllama_cuda_classes_rows   // the rows tensor leaf's family
require dasllama/dasllama_cuda_stream public   // the streamed prompt: the pool planes seat, the model drop's stream state
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_env
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_kv_codec
require dasllama/dasllama_convert   // cvt_f32_to_f16, cvt_f16_to_f32: a half-float recurrent state's host transfers
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_knee   // the short window's split rule both homes serve, the CUDA knee, the race's pricing
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_common   // get_mtp_spec: a carry live for a round's draft head keeps the greedy chain off
require dasllama/dasllama_math   // grow_resize, copy_floats: the chain's staged rope row
require math

// The CUDA whole-model driver: the resident seats over the CUDA home's kernels - the token step as one captured graph
// replayed a token, the prefill as the window chain, a recurrent layer's head and a routed layer's block on the discrete
// templates. The CUDA row of `ARCHITECTURE_GPU.md#gpu-backends` carries the shape; what the driver declines is listed there.


struct CudArena {
    cap_blocks : int64
    blocks : int64
    bb : DevBlockBytes   //! the format's device block bytes (`dev_block_bytes`)
    wq : uint64
    ws : uint64
}

var private g_cud_arenas : table<int; CudArena>
var private g_cud_dry_arenas : table<int; CudArena>   //! the mint's walk: the arenas as block arithmetic alone, no device memory behind them

var private g_cud_mint_dry_was = false   //! the home's dry flag as the mint's span found it
var private g_cud_mint_dry_span = false   //! inside a mint's span: a home made ready during it is taken dry (`cud_mint_dry_adopt`)
var private g_cud_mint_dry_held = false   //! the span holds the home dry and owes `g_cud_mint_dry_was` back at its end
var private g_cud_dry_budget = 0l   //! the dry walk's weight budget: the lane identity's cap, not the free memory left beside whatever this process holds

//! MoeGpuMintDryFn's budget: the bytes the dry walk plans against (0 = the live free memory, the served load's)
def cud_mint_dry_budget(bytes : int64) {
    g_cud_dry_budget = bytes
}

def cud_dry_budget : int64 => g_cud.ready && g_cud.dry ? g_cud_dry_budget : 0l

//! MoeGpuMintDryFn: the home's walk dry for the mint's span - every seat runs its accept / refuse arithmetic and allocates and
//! uploads nothing, the arenas counting blocks with no memory behind them; the flag goes back as it was and the dry arenas go
[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def cud_mint_dry(on : bool) {
    g_cud_mint_dry_span = on
    if (on) {
        cud_mint_dry_adopt()
        return
    }
    if (g_cud_mint_dry_held) {
        g_cud.dry = g_cud_mint_dry_was
        g_cud_mint_dry_held = false
    }
    g_cud_dry_budget = 0l
    g_cud_dry_arenas |> clear()
}

//! a home ready (or made ready) inside a mint's span records its own dry flag once and walks dry until the span ends
def cud_mint_dry_adopt {
    return if (!g_cud_mint_dry_span || !g_cud.ready || g_cud_mint_dry_held)
    g_cud_mint_dry_was = g_cud.dry
    g_cud.dry = true
    g_cud_mint_dry_held = true
}

def private cud_arena_reserve(fmt : int; cap_blocks : int64) : bool {
    if (g_cud.dry) {
        g_cud_dry_arenas[fmt] = CudArena(cap_blocks = cap_blocks, bb = dev_block_bytes(kq_fmt_of_slot(fmt)))
        return true
    }
    if (key_exists(g_cud_arenas, fmt)) {   // a reload places over the old planes
        g_cud_arenas[fmt].blocks = 0l
        return g_cud_arenas[fmt].cap_blocks >= cap_blocks
    }
    let b = dev_block_bytes(kq_fmt_of_slot(fmt))
    let wq = cuda_mem_alloc(uint64(cap_blocks * b.qsb))
    let ws = cuda_mem_alloc(uint64(max(dev_scale_bytes(b, cap_blocks), 64l)))
    if (wq == 0ul || ws == 0ul) {
        to_log(LOG_WARNING, "dasLLAMA cuda arena: no room for {cap_blocks} blocks of format {fmt}: {cuda_last_error()}\n")
        cuda_mem_free(wq)
        cuda_mem_free(ws)
        return false
    }
    g_cud_arenas[fmt] = CudArena(cap_blocks = cap_blocks, bb = b, wq = wq, ws = ws)
    return true
}

//! the plane's block index in its format's arena, -1 where the arena refuses it
def private cud_arena_place(wq : array<uint8>; ws : array<uint8>; n, rows : int64; fmt : int) : int64 {
    if (!key_exists(g_cud.dry ? g_cud_dry_arenas : g_cud_arenas, fmt)) {
        to_log(LOG_WARNING, "dasLLAMA cuda arena: a plane in format {fmt} with no arena reserved\n")
        return -1l
    }
    let need = kq_blocks_for(n, rows, fmt)
    if (g_cud.dry) {   // the mint's walk: the block cursor alone, the refusal the live arena's
        var d & = unsafe(g_cud_dry_arenas[fmt])
        return -1l if (d.blocks + need > d.cap_blocks)
        let dblk = d.blocks
        d.blocks += need
        return dblk
    }
    var a & = unsafe(g_cud_arenas[fmt])
    if (a.blocks + need > a.cap_blocks) {
        to_log(LOG_WARNING, "dasLLAMA cuda arena: format {fmt} holds {a.blocks} of {a.cap_blocks} blocks, the plane needs {need} ({rows} x {n})\n")
        return -1l
    }
    if (long_length(wq) < need * a.bb.qsb || long_length(ws) < dev_scale_bytes(a.bb, need)) {
        to_log(LOG_WARNING, "dasLLAMA cuda arena: format {fmt} plane bytes {long_length(wq)} / {long_length(ws)} short of {need} blocks ({a.bb.qsb} a block, {a.bb.ssb} a {a.bb.sgroup}-block scale unit)\n")
        return -1l
    }
    let blk = a.blocks
    unsafe {
        if (!cuda_memcpy_htod(a.wq + uint64(blk * a.bb.qsb), addr<void?>(wq[0]), uint64(need * a.bb.qsb), g_cud.stream) ||
            !cuda_memcpy_htod(a.ws + uint64(dev_scale_off(a.bb, blk)), addr<void?>(ws[0]), uint64(dev_scale_bytes(a.bb, need)), g_cud.stream)) {
            to_log(LOG_WARNING, "dasLLAMA cuda arena: the upload of {need} blocks at block {blk} failed: {cuda_last_error()}\n")
            return -1l
        }
    }
    a.blocks += need
    return blk
}

def private cud_arena_free {
    for (a in values(g_cud_arenas)) {
        cuda_mem_free(a.wq)
        cuda_mem_free(a.ws)
    }
    g_cud_arenas |> clear()
}

//! every arena's quant and scale bytes on the device (the dry walk's as it would place them)
def cud_arena_bytes : int64 {
    var total = 0l
    for (a in values(g_cud.dry ? g_cud_dry_arenas : g_cud_arenas)) {
        total += a.blocks * a.bb.qsb + dev_scale_bytes(a.bb, a.blocks)
    }
    return total
}

//! one window GEMM's region schedule on the device: the record [wblk0, 0, rows, 0] at word 0 and a zero map (every workgroup
//! region 0) from word 4; the record is rewritten only when the plane or the row count moves
struct CudSched {
    buf : uint64
    wblk : int64
    rows : int64
}

let SCH_Q = 0
let SCH_K = 1
let SCH_V = 2
let SCH_O = 3
let SCH_G = 4
let SCH_U = 5
let SCH_D = 6
let SCH_DNQKV = 7
let SCH_DNZ = 8
let SCH_DNOUT = 9
let SCH_DNBETA = 10
let SCH_DNALPHA = 11
let SCH_PG = 12       //! the per-layer-embedding gate [dim -> ple]
let SCH_PP = 13       //! ... and its projection [ple -> dim]
let SCH_COUNT = 14

//! one recurrent layer's device state slot (a slot a mirror region): the state and the conv ring pair in the layer's two
//! buffers, the session it holds and the ring image the row reads in `own`
struct CudDnSlot {
    state_dev, smalls_dev : uint64
    slot_state_bytes, ring_image_bytes, smalls_bytes, state_byte_off : int64
    hist_float_off : int64   //! the parity image `ring_image_bytes` past it
    own : DnSlotOwner
}

struct CudLayer {
    hs, qd, kvd, hid, rot, kv_mul : int64
    window, ring, mir_base, mir_slab, cbase : int64
    boff : int64          //! the layer's row base in the [q | k | v] bias plane (`has_bias`)
    pre_post, gelu, vfk, vnorm, kv_shared : bool   //! `vfk`: no v plane, V is the raw k row at its own rms (gemma-4's global layers); `vnorm`: V at its own rms, no weight
    out_scale, attn_cap : float
    bq, bk, bv, bo, b1, b3, b2 : int64
    fq, fk, fv, fo, f1, f3, f2 : int
    qkv_merged : bool
    nreg_qkv : int64
    regs_qkv : uint64   //! the merged q+k+v GEMV's region records, else the q plane's one record
    regs_k : uint64
    regs_v : uint64
    regs_o, regs_gate, regs_up, regs_down : uint64   //! the unfused sites' one-record region buffers (a fused Q8_0 site carries its block in its args)
    regs_gu : uint64      //! the gate and up records as one two-region buffer: the token step's one GEMV over both planes (`gu_merged`)
    gu_merged : bool      //! gate and up share a format, so one dispatch of two regions serves both at one row - the pair of calls past it
    wo_ar, gate_up_fused, down_ar : bool   //! the Q8_0 fused sites the layer takes: wo and down with the residual epilogue, gate and up with the act
    sch : CudSched[SCH_COUNT]   //! the window chain's GEMM schedules, one a role
    recurrent : bool      //! a deltanet layer: the dn planes and slots below serve its head, the attention fields stay unused
    bqkv, bz, bout, bbeta, balpha : int64
    fqkv, fz, fout, fbeta, falpha : int
    ba_off : int64        //! the f32 arm: this layer's [beta ; alpha] row base in the dn_ba rows (elements)
    regs_dnqkv, regs_dnz, regs_dnout, regs_dnbeta, regs_dnalpha : uint64
    dnqkvz_merged : bool    //! the qkv and z planes share a format and `cd` is whole `di` pieces: the token step's one GEMV over both lands [qkv | z]
    nreg_dnqkvz : int64
    regs_dnqkvz : uint64    //! ... its region records: the qkv plane in di-row pieces, then the z plane
    dn : array<CudDnSlot>   //! a state slot a mirror region
    moe : bool              //! a routed layer: its FFN tail is the routed block over the expert stacks below and the driver's routing planes; the dense triple is its shared expert (b1 < 0: none)
    router_slot : int64     //! the layer's row in the router, router-bias, expert-bias and down-scale planes
    be1, be3, be2 : int64   //! the expert stacks' arena blocks (expert 0's; `nfe x dim / unit` blocks an expert)
    fe1, fe3, fe2 : int
    xe_own : bool           //! the experts read a feed of their own activation class, requantized off the stored normed row (the shared expert's feed is the other class)
    moe_mmq : bool          //! the window's expert pieces on the FP4 expert chain (every stack mx4 or every stack nv4, the MMQ knob on, a card at the rung): the gathered rows as the stacks' FP4 feed over the schedule's s and m columns
    egu : bool              //! the one-row step's gate + up dots, act and requant in one dispatch (`crd_egu_fits`): gate and up stacks of one format with a fused gate-up stamp
    experts_host : bool     //! a routed layer whose experts serve on the host: the router alone runs here, the command cuts after it and resumes on the host's sum
    moe_g4 : bool           //! the gemma-4 routed form: the layer's own FFN triple as the dense branch, the routed feed x under its own pre norm,
                            //! the router over a weightless rms of x under its scale row, the picks' weights under the per-expert down scales, the
                            //! combine under the four norms (`ARCHITECTURE_GPU_VULKAN_MOE.md#vk-gemma4-moe-block`)
    n_router, n_pre2, n_post_ffn1, n_post_ffn2 : int64   //! ... its norm rows in the norms plane (floats): the router scale, the routed pre norm, the dense and the routed post norms
    n_ffn, n_post_att, n_post_ffn, n_obias, n_next : int64   //! the layer's norm rows in the norms plane (floats): the FFN norm, the sandwich norms, the output bias row, the next layer's attention norm (the final norm's on the last layer, the head norm's on the draft head)
    fnext : int             //! the feed format the next layer's head (or the classifier) reads: the residual step after the FFN quantizes into it
    storex_next : bool      //! that residual step keeps the normed row as floats in `xb` beside the quants: the next head reads it, or the carry lands it
    roll_off, snap_off : int64   //! a recurrent layer's byte offset inside a rollback row and a checkpoint row
    ple : bool              //! the layer carries the per-layer-embedding branch (gemma-4 E-series): gelu(gate . x) x the row's side slice -> proj, added under the ple post norm
    bpg, bpp : int64        //! its gate [dim x ple] and projection [ple x dim] arena blocks; -1 = the file's f32 rows (`CudRdec.ple_gf32` / `ple_pf32`)
    fpg, fpp : int
    regs_pg, regs_pp : uint64   //! the two GEMVs' one-record region buffers
    n_ple_post : int64      //! the branch's post norm row in the norms plane (floats)
    ple_fused : bool        //! the branch's act, its requant and the proj GEMV in one dispatch (`Q8GemvPleActT`): both planes Q8_0, the width at most 256
}

//! a routed layer's hot expert pool on the device (`cud_rdec_hot_layer`): `slots` experts' gate, up and down planes in their formats
//! over the hit chain's region geometry (`HotLayerGeom`)
struct CudHot : HotLayerGeom {
    wq1, ws1, wq3, ws3, wq2, ws2 : uint64
    ring : bool     //! the layer's decode experts live in the cache ring (`cud_ring_pool_form`): no planes of its own, hits named by expert
    fixed : bool    //! the token step's hit chain keeps the layer's k regions whatever the hit count, the picks the ring does not hold marked `GEMV_REGION_SKIP`: one captured chain a layer
}

//! the greedy chain's state (ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain): `ask` the engine's ask for the next step with
//! its rope row `cos_next`; `pend` a chained step in flight at `pos` of `region`, landing in `slot` with its logits where `logits`,
//! fed the running step's pick `pred` (-1 until it landed); `landed` where the last step's results sit (0 = the out block, else
//! landing slot `landed - 1`);
//! `backoff` the adaptive mode's unchained steps left and `backoff_len` its last run
struct CrdChain {
    ask, pend, logits : bool
    @exact_size cos_next : array<float>
    region, pos, pred : int64
    slot, next_slot, landed : int
    backoff, backoff_len : int
}
//! one mixer site of the hyper-connection chain: its down [lr x hc dim] and up [hc dim x lr] arena blocks, each plane's format slot,
//! and the region records
struct CudHcSite {
    bdown, bup : int64
    fdown, fup : int
    regs_down, regs_up : uint64
}

struct CudRdec {
    ready : bool
    n_layers, dim, qd, kv_dim, n_heads, hidden, vocab : int64
    neox : bool
    qk_norm : bool       //! the per-head q/k norm rides the rope pass (`CuQknRopeKv`), its weight rows in the norms plane past the final norm
    q_gated : bool       //! the q GEMV lands [q | gate] a head in a plane of its own (`q`), the rope and the attention read it head-strided
    head_size : int64    //! the widest head class: the q/k norm rows' stride in the norms plane
    hybrid : bool        //! some layer is recurrent: the deltanet geometry, planes and parity words below serve
    dn_cd, dn_kd, dn_di, dn_nvh, dn_nkh, dn_ds, dn_dconv : int64
    dn_ba_f32, dn_zsig : bool
    dn_w : int64                         //! the rows the recurrent layers' smalls planes lay their beta and g rows out for: the prompt window, DN_WINDOW at least
    dn_decay_grows : bool                //! some recurrent head's `a` is positive: its decay passes 1, its state grows past the chunked scan's f16 pairs
    dn_state_f16 : bool                  //! the slots' state and a checkpoint row's state part are half floats (`RdecDnGeom.state_f16` at the prepare)
    @exact_size dn_half_stage : array<uint16>   //! one slot's state as halves, between the device and a session's f32 host rows
    q : uint64                           //! the gated query plane: [q | gate] rows, 2 qd a row
    dn_proj, dn_oq, dn_os, dn_of : uint64   //! the recurrent head's projection row ([qkv | z]), the step's Q8_0 o row (or its f32 row under a superblock out plane)
    dn_ba : uint64                       //! the f32 arm: every recurrent layer's [beta ; alpha] rows, the file's f32
    dn_parity : array<int>               //! a region's current ring image
    pf_dn_cur : array<int>               //! ... inside a window chain, the image the region's parts read
    pf_dnqkv, pf_dnconv, pf_dnz, pf_dnbg, pf_dnws, pf_dnof, pf_dnoq, pf_dnos, pf_dnosum : uint64   //! the window's recurrent planes: the projected rows, the conv rows, the z rows, the plane arm's beta/alpha rows, the scan's o rows, the o feed (f16, or Q8_0 with its sums)
    pf_dnpre : uint64   //! ... and the chunked scan's records a (chunk, head) of a window part (`CuDnChunkIntra`), `DNC_REC_Q` quads each
    eps, scale : float
    kv_dt : KVDtype
    nv4_fp4_query : bool
    unit_bytes : int64   //! a mirror unit's bytes: the element's under a scalar codec
    mir_units : int64    //! a region's units a slab, the slack included
    regions : int64
    region : int64       //! the selected region (`cud_rdec_select_region`): the one-row command's row and the window chain's rows land in it
    nb : int64           //! the rows the N-row command steps at once, the per-row planes' height (CRD_NB)
    n_decline_said : bool   //! the N-row command's decline, said once an armed model
    cos_elems : int64
    @exact_size layers : array<CudLayer>
    k_slabs, v_slabs : array<uint64>
    x, xq, xs, proj, attn, attn_part, ar_cnt, aq, as_, hq, hs_, xb2, norms, cos, logits, pick_part_max, pick_part_id, tok, dummy, supp, cls_regs : uint64
    xb : uint64                 //! the rows' normed residual ahead of a K-quant feed's requant (the N-row command's split step)
    gate, up, ffnout : uint64   //! the unfused sites' rows: the gate and up GEMVs' outputs ahead of the act, the down GEMV's ahead of the residual step
    kst, vst : uint64           //! a block-codec mirror's staged K and V row: the rope stamp writes floats here, the codec's store quantizes them into the mirror
    stage_tok : uint64          //! the staged row's token block, all zeros: position 0 in region 0, so the rope stamp lands the row at the staged plane's row 0
    ksh, vsh : uint64           //! a block-codec mirror's f16 shadow, one layer's rows at the region's context: the window chain's attention tiles read it
    tq4_signs : uint64          //! tq4's sign row (`tq4_fill_signs`, KV_TQ4_SIGNS floats): the rotation's and the un-rotation's
    attn_nsplit, attn_cnt_off : int64
    norms_bytes, ar_scal_off : int64
    in_host, out_host : void?   //! the step's mapped pinned blocks: the inputs (the TokMeta words, the token id, the rope row, the x row) the head copies read, the pick and the logits the tail's kernels write
    in_dev : uint64             //! ... as the device addresses the inputs; the out block's address is `pick`
    pick : uint64               //! the out block's first word: the argmax's own store lands the pick on the host
    sel_words_host, sel_hdr_host, sel_ids_host, sel_vals_host, sel_rec_host : void?   //! the selection landing's mapped blocks: the rows' ask words the host pokes, the four planes the select kernel writes
    sel_words_dev, sel_hdr_dev, sel_ids_dev, sel_vals_dev, sel_rec_dev : uint64
    sel_ask : bool              //! the next command of `sel_ask_rows` rows lands its selection in place of its logits rows
    sel_ask_rows : int64
    sel_landed : int64          //! the rows the last command's selection covered (0 = its rows or picks alone)
    weight_bytes : int64        //! the plan's weight bytes on the device (`cud_rdec_note_weight_bytes`): the first token's paging bar
    emb_blk : int64             //! the token table's arena block the one-row command gathers off; -1 = the host's row rides the in block
    ple : int64                 //! the per-layer-embedding width (0 = no such branch); `ple_all` = layers x ple, a row's side slices back to back
    ple_all : int64
    ple_in_host : void?         //! the commands' side rows, mapped: the host's finished rows a row (`ple_in_dev` the device's address), copied into `ple_dev` with the command
    ple_in_dev, ple_dev : uint64
    pleg, pleact : uint64       //! the gate GEMV's rows [nb x ple] and the f32 projection's act rows
    ple_gf32, ple_pf32 : uint64   //! the file's f32 gate and projection rows, where it ships them so (`ple_gf32_bytes` / `ple_pf32_bytes`)
    ple_gf32_bytes, ple_pf32_bytes : int64
    pf_ple, pf_pleg : uint64    //! the window's side rows [np x ple_all] and gate rows [np x ple]
    ple_wp : uint64             //! the pre-step's projection: the image's f16 rows as they sit (`cud_rdec_set_ple_proj`), read by the GEMV and the tile alike
    ple_pnorm : uint64          //! the projection's norm row [ple]
    ple_tile : bool             //! the window projects on the cm2 f16 tile over `ple_wp`; false = the router GEMV (the row width is off the tile's k step)
    tok_plep, pf_plep : uint64  //! the projected rows: the commands' [nb x ple_all], the window's [np x ple_all]
    ple_gpu : bool              //! the pre-step's projection and finish ride the commands and the window (`crd_ple_pre`)
    ple_tbl_blk : int64         //! the per-layer table's arena block the commands and the ids prefill gather the side rows off (`cud_rdec_set_ple_table`); -1 = the host gathers
    ple_tbl_fmt : int
    side_gathered : int64       //! the commands' rows whose side row the device gathered off the row's token id (a cell's witness)
    pf_side_gathered : int64    //! the windows' host rows whose side row the device gathered off the span's ids (a cell's witness)
    tok_gathered : int64        //! the one-row steps whose row the device gathered off the step's token id (a cell's witness)
    nrow_emb_gathered, nrow_side_gathered : int64   //! the N-row commands' rows whose token row / side row the device gathered off the row's id (a cell's witness)
    head_emb_gathered : int64   //! the NextN head rows - a draft's, a verify re-warm's - whose embed half the device gathered off the row's id (a cell's witness)
    emb_fmt : int               //! the table's format: its arena and its gather leaf
    emb_scale : float
    cls_blk : int64
    cls_fmt : int
    cls_cap : float
    nsupp : int64
    graphs : table<int64; void?>  //! the captured graphs by command, row count, region and mode (`crd_graph_key`)
    ch : CrdChain               //! the greedy chain (`crd_chain_submit`): the chained step's graph launched behind the running one
    ch_stage_host : array<void?>   //! two staging slots, mapped: the chained step's TokMeta block and rope row, the prologue copies them into the in block
    ch_stage_dev : array<uint64>
    ch_land_host : array<void?>    //! two landing slots, mapped, in the out block's layout: the running step's pick and logits copied aside ahead of the chained step
    ch_land_dev : array<uint64>
    ch_landed, ch_done : array<void?>   //! a slot's events: the running step's results aside, the chained step done
    ch_pro : table<int; void?>     //! the prologue as one graph a (region, slot, logits) key: the copies aside and into the in block, the snapshot
    ch_snap_dev : uint64           //! the region's recurrent states as the chained step found them (a miss puts them back)
    unsplit_on : bool           //! the attention's unsplit form is a form of its own: the device split the keys at all
    unsplit_steps : int64       //! the steps the unsplit form served
    attn_far : CrdFar           //! the command being run is one row past the far key count: its flat layers take the decode tile form at the tier's pieces
    far_steps : int64           //! the steps that ran so
    tokens_served : int64   //! the positions the driver served, the window chain's and the token step's
    token_steps : int64     //! the token steps alone: the first runs the chain plainly, the second captures the graph
    windows : int64         //! the window chains run
    seg_windows : int64     //! the windows that held several sessions' chunks as segments
    tail_cut_rows : int64   //! the window rows that stopped ahead of a shared-K/V tail
    //! window buffers (crd_pf_setup): np rows; f16 feeds + read slack
    pf_np : int64
    pf_wlen : int64         //! the rows of the window being run (the plan's rows between calls): the MMQ admission reads it
    pf_x, pf_xf, pf_q, pf_kv, pf_v, pf_attn, pf_af, pf_xb2, pf_gate, pf_up, pf_hf, pf_ffnout, pf_cos, pf_xq, pf_xs : uint64
    pf_aq, pf_as, pf_hq, pf_hs : uint64   //! the MMQ chain's Q8_0 feeds of the wo and down GEMMs (the x feed is pf_xq / pf_xs)
    pf_xsum, pf_asum, pf_hsum : uint64    //! the feeds' blocks' scale x quant sum beside each scale plane: the min-term leaves' feed, allocated under pf_mmq_min
    pf_fp4 : bool                         //! an nv4 site takes the FP4 tensor rung: its feeds below are allocated
    pf_knob : int64 = CUDA_MMQ_UNPINNED   //! the DASLLAMA_CUDA_MMQ answer the feeds were sized under: every later pick reads it, not the live knob
    pf_x4q, pf_x4s, pf_xrs : uint64       //! the FP4 feed of the x sites: nibble words, code words, row scales
    pf_a4q, pf_a4s, pf_ars : uint64       //! ... of the wo site
    pf_h4q, pf_h4s, pf_hrs : uint64       //! ... of the down site
    pf_dno4q, pf_dno4s, pf_dnors : uint64   //! ... of a recurrent layer's out site, over the scan's o rows
    pf_kst, pf_vst : uint64   //! a block-codec mirror's staged K and V rows of the window, the codec's window store's source
    pf_mmq_min : bool        //! some window site takes an MMQ leaf with a min term (Q4_K, Q5_1): the requant kernels write the block sums beside the scales
    pf_splitk : uint64       //! the split-k partial planes (the Vulkan home's scratch bound: 256 KB an SM)
    pf_splitk_bytes : int64
    pf_sched_words : int64   //! a schedule buffer's words: the record and the widest role's map at the deepest split
    //! the routed block (`cud_rdec_prepare_moe`): the geometry, the routing planes, the token step's slot buffers and the window's
    moe : bool
    ne, k, nfe, nsh, n_moe, ner : int64   //! experts, picks a row, expert width, the shared expert's width, routed layers, router rows a layer (the gated shared expert's gate row last)
    sh_gated, norm_topk, is_gelu, act_oai, router_bias, exps_bias : bool
    wscale : float
    router, moe_rb, moe_gb, moe_ub, moe_db, moe_ds : uint64   //! [n_moe x ner x dim] router rows as f16; the router bias [n_moe x ne]; the expert gate / up [n_moe x ne x nfe] and down [n_moe x ne x dim] bias rows (a biasless model binds a zero down row); the gemma-4 down scales
    moe_ident : uint64       //! the ramp 0 .. CUD_ROUTED_SLOTS: the token step's slot map (slot s's down row is row s)
    moe_meta1, moe_meta3, moe_meta2 : uint64   //! the picks' GEMV region records a slot: (wblock, xblock) pairs the expert GEMVs read
    share_host : void?         //! the last wide step's expert sharing as the device counted it (`MoeShareT`): [0] the distinct experts of the probe layer's picks, [1] their slots
    share_dev : uint64
    wide_fp4, wide_tile : bool   //! the form the command being recorded or replayed gives its routed sites: an FP4 layer's / a tile layer's expert chain in place of a GEMV a pick
    qsa_dense : bool             //! ... and its indexer layers: every row sits within the dense rows, so a layer stores its keys and attends on the mirror's plain stamp
    moe_w, moe_eidx, moe_dlog : uint64         //! the routing weights and experts a slot; the logits rows [nb x ner]
    moe_xq, moe_xs : uint64                    //! the experts' own feed where their class differs from the shared expert's
    egate, eup, ehq, ehs, edown : uint64        //! the k slot rows: the gate and up GEMVs' outputs, the act's requant, the down GEMV's rows
    pf_xb : uint64           //! the window's f32 normed rows: the router GEMM's and the gather's input, the combine's normed output
    pf_nk : int64            //! the window's slot rows (np x k)
    pf_mlog, pf_midx, pf_mw, pf_minv, pf_bex : uint64   //! the window's logits [np x ner]; a slot row's expert, weight and bucket row; a bucket row's expert
    pf_msch1, pf_msch3, pf_msch2 : uint64      //! the expert tiles' schedules: records then maps (BATCH_META_BYTES each)
    pf_mxg, pf_mhf, pf_my1, pf_my2, pf_mdn : uint64   //! the gathered rows (f16, bucket order), the hidden rows (f16), the gate and up tiles' outputs, the down tiles' rows
    pf_mmq_rows : int64      //! the FP4 expert chain's bucket rows (the window's slot rows); 0 = its planes not made
    pf_mxf : uint64                                    //! ... the gathered rows as floats
    pf_mx4q, pf_mx4s, pf_mxrs : uint64                 //! ... their FP4 feed (the stacks' format, mx4 or nv4): nibble words, code words, row scales
    pf_mh4q, pf_mh4s, pf_mhrs : uint64                 //! ... the hidden rows' FP4 feed
    pf_mmy1, pf_mmy2, pf_mmdn : uint64                 //! ... the gate, up and down MMQ tiles' rows
    bias : uint64            //! the [q | k | v] projection bias rows, a layer's at its `boff` (`cud_rdec_upload_bias`); the rope passes add them
    has_bias, has_obias : bool   //! the q/k/v biases ride the rope passes; the attention output bias rides the norms plane's `RDEC_NORM_OBIAS` row, added at the wo residual step
    sinks : uint64           //! the per-head attention sink logits [n_layers x n_heads] (`cud_rdec_upload_sinks`); the sink attention stamps read a layer's row
    has_sinks : bool
    //! the NextN draft head (`cud_rdec_set_head`): one more attention layer at index n_layers, its eh_proj plane, the cat rows' planes, its own token
    //! blocks and rope rows, the carry's landing and the same-slab verify's rollback copies (`ARCHITECTURE_GPU_VULKAN_MTP.md`'s shape)
    head : CudLayer
    head_on : bool           //! the head's planes are in the arena and its draft command runs
    head_planned : bool      //! the driver was prepared with the head: its norms block, its K/V slot and the cat planes
    carry : bool             //! the driver was prepared with the carry: the last layer's residual step keeps the post-norm rows, which land in the out block
    verify_rows : int64      //! the rows a same-slab verify steps at once (0 = none)
    head_norm_base : int64   //! the head's norm block in the norms plane (floats): `RDEC_HEAD_*` rows past it
    head_eh_blk : int64
    head_eh_fmt : int
    head_eh_regs : uint64
    head_tok : uint64        //! the head rows' token blocks (a position below the trunk rows')
    hemb : uint64            //! the head rows' unscaled embed rows [nb x dim]
    hsrc : uint64            //! the head rows' carry rows [nb x dim]: the uploaded carry, then the trunk's post-norm rows
    hn_a, hn_b : uint64      //! the two halves normed: enorm(hemb), hnorm(hsrc)
    head_cat : uint64        //! the cat rows [nb x 2 dim]: eh_proj's input
    out_hid_word : int64     //! the out block's post-norm rows (`dim` floats a row) past the logits
    roll_dev : uint64        //! the verify's projected q / k / v rows, [recurrent layer][verify rows][cd]: a layer's at its `roll_off` - what the commit's ring tail reads
    roll_conv : uint64       //! ... and the same rows convolved, what the commit's scan reads
    dnv_z, dnv_o : uint64    //! the verify's z rows and o rows of the layer in flight, [CRD_NB][di] each
    roll_rows, roll_region, roll_vrows : int64
    dn_pend : int64          //! the last verify's leading rows whose records the region's slots have yet to take (`crd_dn_commit`); 0 = none
    snap_dev : uint64        //! the checkpoint rows, `RDEC_DN_SNAPS` a region, each a whole recurrent state
    snap_row_bytes : int64
    snap_ring_off : int64    //! on a model with the n-gram side input, a row's copy of the region's conv ring past the recurrent state
    snap_par : array<int>    //! a checkpoint row's ring parity
    drafts, verifies : int64
    verify_landed_logits : bool
    v_said : bool            //! the verify's decline said once a residency
    //! the window chain's head warm (`crd_window_head_warm`): the window's embed rows kept, the shifted carry rows, the cat rows and their feed, the head's own rope rows and schedules
    pf_head_ask, pf_head_declined : bool
    pf_failed : bool   //! the window chain's planes found no room on the device: a window panics by name, no kernel launches over them
    pf_head_rows : int64
    pf_hemb, pf_hsrc, pf_hna, pf_hnb, pf_hcat, pf_hcos : uint64
    pf_hcatf, pf_hcatq, pf_hcats, pf_hcatsum, pf_hcat4q, pf_hcat4s, pf_hcatrs : uint64
    pf_hsch : CudSched[3]    //! the head's eh_proj, k and v schedules
    pf_cap_dev : uint64      //! the window's checkpoint capture records (`PF_CAP_WORDS`)
    //! the block drafter's capture rows (`cud_rdec_block_caps_arm`): a captured trunk layer's output rows copied to a pinned host block as the layer closes
    mmf_q, mmf_s, mmf_m : uint64 //! the rows tensor leaf's feed, a set every sixteen token rows: a set's quants in lane order, their scales (a superblock's, or a 32-block's on a Q8_0 feed), their block sums
    mmf_n : int64                //! the widest row the feed holds
    cap_slots : array<int64>     //! a trunk layer's slot among the layers captured, -1 = not captured; empty = no capture
    cap_n : int64                //! the layers captured
    cap_host : void?             //! the token and verify commands' rows, [slot][CRD_NB][dim]
    cap_win_host : void?         //! the window chain's rows, [slot][cap_win_rows][dim], regrown by a prefill of more rows
    cap_win_rows : int64
    //! the host-experts form (`cud_rdec_set_host_experts`): the command splits into `nseg` segments at the layers whose experts the host
    //! sums - a segment ends by landing the FFN-mixed rows and the router logits in the mapped blocks, the next opens on the host's sums
    //! (`ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`, the plain cut) - and the hot expert pool beside it (`ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool`)
    experts_host : bool
    nseg : int64
    seg_layer : array<int64>     //! the host layers in layer order, then -1 for the last segment
    hx_host, hlog_host, hacc_host : void?   //! the rows the host reads and writes: [nb x dim] mixed rows, [nb x ner] logits, [nb x dim] sums
    hx_dev, hlog_dev, hacc_dev : uint64   //! the mapped rows' device addresses; `hacc_dev` a device buffer the sums are copied into (`hacc_map` the mapped block's address)
    hacc_map : uint64
    win_base : uint64[8]         //! the cache ring's window spans a prompt's window planes are carved from (`crd_pf_dev`): address, bytes, bytes taken
    win_len : int64[8]
    win_at : int64[8]
    win_spans : int
    win_on : bool                //! the window's planes ride the ring on this model
    win_held : bool              //! ... and hold its tails now: a prompt is running
    win_over : int64             //! the bytes of window planes the tails had no room for (device allocations of their own)
    win_mid : int64[8]           //! a span's bytes under its lower ring's end: a laid window's block lies across that boundary
    win_lim : int64[8]           //! the bytes of a span a layout may take, and where its planes start in it
    win_org : int64[8]
    pf_np_full : int64           //! the rows the window chain's device allocations were made for: the first carve's
    pf_np_ask : int64            //! the rows a lay carves the ring-borne planes for (0 = the full window)
    pf_relay : bool              //! a pass that lays the ring-borne planes again: it makes no device allocation
    pf_fit : bool                //! the planes are laid for each prompt call's rows (DASLLAMA_GPU_PF_FIT)
    pf_head_set : bool           //! the head warm's planes are part of the layout
    cut_mark_host : void?        //! a mapped word a cut segment's last kernel sets: the host waits on it in place (`crd_cut_wait`)
    cut_mark_dev : uint64
    cut_mark_val : uint = 1u     //! the value a cut's mark is recorded with: 1 in a segment's own graph, the step's turn in the token's one graph
    tg_flag_host : void?         //! the token graph's host word, mapped: segment `s`'s hit records are in at 2 s + 1, its routed sum at 2 s + 2
    tg_flag_dev : uint64
    cmd_serial : int64           //! the commands launched, counted at their start
    tg_serial : int64            //! the command a token graph is in flight for: a hit chain submitted inside it posts its records, launches nothing
    tg_seg : int64               //! ... the segment whose host step runs
    tg_posted : bool             //! ... and whether that step posted its records
    tg_ask : bool                //! the next command may run as the token's one graph: its host steps are the one-token ones
    tg_said : bool
    ones : uint64               //! `CUD_ROUTED_SLOTS` floats of one: the host's sum as the one routed row of weight one
    hot_slots : int64
    hot : array<CudHot>          //! a layer's pool, or off
    hot_meta1_host, hot_meta3_host, hot_meta2_host, hot_w_host : void?   //! the hit chain's region records and weights, the host writes them a step: one mapped block, `hot_meta1_host` its base
    hot_meta1_dev, hot_meta3_dev, hot_meta2_dev, hot_w_dev : uint64      //! ... and the device block the kernels read them from, in the same layout (`hot_meta1_dev` its base): a kernel's read of mapped memory crosses the bus a thread at a time
    hot_in_map : uint64          //! the mapped block's device address: the source of the step's copies into the device block
    hot_ident1 : uint64          //! the ramp 1 .. CUD_ROUTED_SLOTS: the combine's slot window over the hit rows
    qsa : bool                   //! the QSA indexer rides the device (`cud_rdec_set_qsa`): its geometry, a layer's slot, its planes
    qsa_slots, qsa_nh, qsa_hs, qsa_ratio, qsa_keep, qsa_half, qsa_seq, qsa_cap, qsa_lw : int64
    qsa_eps, qsa_mscale : float
    qsa_slot_of : array<int64>
    qsa_w, qsa_gain, qsa_freq, qsa_proj, qsa_raw, qsa_pool, qsa_score, qsa_mask, qsa_list : uint64
    qsa_selp : uint64            //! the selection's scratch words a row (`QsaSelectPartsT`)
    qsa_pool8 : uint64           //! the pooled keys as FP8 bytes, an element a byte at `qsa_pool`'s element offsets; 0 = the keys are halves alone
    qsa_score_mma : bool         //! the token step scores the FP8 keys on the f16 product
    pf_qsa_proj : uint64         //! the prompt window's projected indexer rows, [np][hs + nh * hs]
    pf_qsa_score, pf_qsa_mask : uint64   //! ... a chunk of its rows' scores, and its rows' masks, `pf_qsa_mw` words a row
    pf_qsa_xf : uint64           //! the window's mixed rows as halves, the projection tile's feed
    pf_qsa_gemm : bool           //! the window's projections run on the f16 matrix tile
    pf_qsa_fa : bool             //! the window's masked flash stamps loaded
    pf_qsa_tile : bool           //! the window's scores run on the f16 matrix tile (`pf_qsa_q16`, `pf_qsa_dots`)
    pf_qsa_rows8 : bool          //! ... or on `QsaScoreRowsCuT` over the FP8 pooled keys, the keys read once a chunk of rows (`pf_qsa_q16`)
    pf_qsa_qf : uint64           //! ... its query heads in fragment order (`QsaQueryFragCuT`), a window segment's scored rows
    pf_qsa_ga : bool             //! the window's list and gather stamps loaded (`pf_qsa_list`)
    pf_qsa_gather : bool         //! the layer in flight gathers: its rows attend through their lists (`crd_window_qsa_keys`)
    pf_qsa_list : uint64         //! the window rows' pick lists, `qsa_lw` words a row
    pf_qsa_q16 : uint64          //! ... the window rows' roped query heads as halves [np x nh x hs]
    pf_qsa_dots : uint64         //! ... and a chunk's heads' products with the pooled keys [rows x nh x cap]
    pf_qsa_pick : bool           //! the layer in flight attends under its rows' masks (`crd_window_qsa_keys`)
    pf_qsa_mw : int64            //! a row's mask words in the window in flight
    rtbl_host : void?            //! the ring table the device's own lookup reads, [layers x ne x 3] mapped: the host settles a layer's row ahead of the layer's cut (`cud_rdec_ring_table`)
    rtbl_map, rtbl_dev : uint64  //! ... its device address, and the device block a layer's row is copied into ahead of the select
    dpick_host : void?           //! the device's picks of a token step, [k x 3] mapped: an expert, its weight's bits, whether the ring held it
    dpick_map, dpick_dev : uint64
    tg_dev : bool                //! the launched token graph picks on the device
    tg_rec_dev : bool            //! ... a recording of that form runs
    tg_rec_l : int64             //! ... the host layer of the segment it records
    hot_hits, hot_submits : int64
    pf_hx_host, pf_hlog_host, pf_hacc_host : void?   //! the window's cut: [np x dim] mixed rows, [np x ner] logits, [np x dim] sums
    pf_hx_dev, pf_hlog_dev : uint64
    pf_hacc_dev : uint64   //! the sums on the device, a copy up a host layer: `pf_mdn`'s head, which no host layer's window writes - a kernel reading the pinned block in place reads it across the bus
    pf_ones : uint64             //! np floats of one
    pf_ident : uint64            //! the ramp 0 .. np: the window's one slot a position under the host form
    //! the hyper-connection chain (`cud_rdec_set_hc`, `ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command`): the wide residual, the mixer's planes a site
    hc : bool
    hc_n, hc_lr, hc_final_site : int64
    hcres, hcxn, hcxnq, hcxns, hclo, hcloq, hclos, hcgate, hcinj : uint64   //! [nb x hc x dim] streams, their normed rows and Q8_0, the low-rank rows and Q8_0, the up rows, the scatter logits [nb x hc]
    hcn, hcinjw : uint64         //! the sites' and the head mixer's norm rows [hc x dim] a site; the inject rows [hc x hc dim] a site
    hc_sites : array<CudHcSite>
    hcmo_q, hcmo_f, hcmo_cnt : uint64   //! the one-launch mixer's feeds, its scales and sums, its counters (`HcMixOneT`)
    hcmo_grid : int64                   //! ... its grid; 0 = the chain of launches serves every site
    hc_nextn : bool              //! the NextN head rides the chain (`#hc-draft-head`): its head mixer's site and the carry's norm row past the trunk's
    hc_mtp_site, hc_hnorm_row : int64
    hid_w : int64                //! the landed carry's floats a row: dim, or the wide residual's hc x dim on the chain
    hcatq, hcats : uint64        //! the head's cat rows' feed, hc rows a head row [nb x hc x 2 dim]
    ring_tok : uint64            //! the verify's first TokMeta: the n-gram ring commit's position and region (`crd_ring_commit`)
    //! the n-gram side input (`cud_rdec_set_ngram`): the side row the host gathers, its q8, the key and value rows, the gated rows, the conv ring a region
    ngram : bool
    ngram_layer, ngram_ind, ngram_nrows, ngram_kern, ngram_dil, ngram_bkey, ngram_bval : int64
    ngram_fkey, ngram_fval : int   //! the key and value planes' format slots
    ngram_dev : bool             //! the home gathers the side input (`cud_rdec_ngram_table`): the table on the card or in a mapped host block
    ngram_form : int             //! ... the table's form, an `NGRAM_FORM_*`, each on its own stamp of the gather (`crd_ngram_gather`)
    ngram_tab_dev, ngram_hm, pf_hcctx : uint64   //! ... the table's device address, the hash constants' plane, the window's ctx words
    ngram_tab_host : void?       //! ... the mapped host block where the table sits in page-locked host memory, else null
    side_ctx_host : void?        //! ... a step's ctx words, mapped [nb x `NGRAM_CTX_WORDS`] (`side_ctx_dev` the device's address)
    side_ctx_dev, side_gat : uint64   //! ... and the rows gathered off them, [nb x ind]
    side_ctx_stage : uint64      //! ... the ctx words on the card: the gather's lanes each read them, and a mapped word is a trip across the bus
    side_ctx_rows : int64        //! ... the rows of the step in flight whose side input is gathered on the card (0 = the host's rows in `side_host`)
    ngram_n, ngram_per, ngram_heads, ngram_hd : int64   //! ... the n-gram size, the heads an order, the heads, a head's elements
    ngram_scale : float
    ngram_regs_key, ngram_regs_val : uint64
    side_host : void?            //! the step's side rows, mapped [nb x ind] (`side_dev` the device's address)
    side_dev, pleq, ples, plekey, pleval, plegated, plepanel, plehist, plew : uint64
    //! the window chain's hyper-connection planes (`crd_pf_hc_setup`, `#hc-window-chain`): np rows; f16 feeds with the tiles' read slack
    pf_hc_ready : bool
    pf_hcres, pf_hcxn, pf_hcxf, pf_hcxq, pf_hcxs, pf_hclo, pf_hclof, pf_hcloq, pf_hclos, pf_hcup, pf_hcinj, pf_hctok : uint64
    pf_hcemb, pf_hcembf, pf_hcembq, pf_hcembs, pf_plekey, pf_pleval, pf_plegated, pf_hpanel : uint64
    pf_hcsch : array<CudSched>   //! the down and up GEMMs' schedules two a site, then the side input's key and value
}


var g_crd : CudRdec?
var private g_crd_served_total = 0l   //! positions the driver served in this process, across model drops (a cell's witness after its model is gone)

//! the positions a seat served: the driver's count, and the process's, which a model drop leaves standing
def private crd_served(var r : CudRdec; n : int64) {
    r.tokens_served += n
    g_crd_served_total += n
}

//! positions the CUDA driver served in this process, every model counted: a compare reads it before and after its device rows
def cud_rdec_served_total : int64 => g_crd_served_total

//! a device buffer freed, unless it is a window plane carved off the cache ring's tails
def private crd_free_dev(r : CudRdec; b : uint64) {
    if (!crd_win_owns(r, b)) {
        cuda_mem_free(b)
    }
}

def private crd_free_buffers(var r : CudRdec) {   // nolint:STYLE037 - a flat release list of the home's device and host buffers, one guard a buffer
    for (b in [r.qsa_w, r.qsa_gain, r.qsa_freq, r.qsa_proj, r.qsa_raw, r.qsa_pool, r.qsa_pool8, r.qsa_score, r.qsa_mask, r.qsa_list, r.qsa_selp]) {
        crd_free_dev(r, b)
    }
    for (b in [r.mmf_q, r.mmf_s, r.mmf_m]) {
        crd_free_dev(r, b)
    }
    for (b in [r.x, r.xq, r.xs, r.proj, r.attn, r.attn_part, r.ar_cnt, r.aq, r.as_, r.hq, r.hs_, r.xb2, r.norms, r.cos, r.logits, r.pick_part_max, r.pick_part_id, r.tok, r.dummy, r.supp, r.cls_regs,
                r.gate, r.up, r.ffnout, r.xb, r.kst, r.vst, r.stage_tok, r.ksh, r.vsh, r.tq4_signs]) {
        crd_free_dev(r, b)
    }
    for (b in [r.pf_x, r.pf_xf, r.pf_q, r.pf_kv, r.pf_v, r.pf_attn, r.pf_af, r.pf_xb2, r.pf_gate, r.pf_up, r.pf_hf, r.pf_ffnout, r.pf_cos, r.pf_xq, r.pf_xs, r.pf_splitk,
                r.pf_aq, r.pf_as, r.pf_hq, r.pf_hs, r.pf_xsum, r.pf_asum, r.pf_hsum, r.pf_kst, r.pf_vst,
                r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_a4q, r.pf_a4s, r.pf_ars, r.pf_h4q, r.pf_h4s, r.pf_hrs, r.pf_dno4q, r.pf_dno4s, r.pf_dnors,
                r.q, r.dn_proj, r.dn_oq, r.dn_os, r.dn_of, r.dn_ba,
                r.pf_dnqkv, r.pf_dnconv, r.pf_dnz, r.pf_dnbg, r.pf_dnws, r.pf_dnof, r.pf_dnoq, r.pf_dnos, r.pf_dnosum, r.pf_dnpre,
                r.router, r.moe_rb, r.moe_gb, r.moe_ub, r.moe_db, r.moe_ds, r.moe_ident, r.moe_meta1, r.moe_meta3, r.moe_meta2, r.moe_w, r.moe_eidx, r.moe_dlog,
                r.moe_xq, r.moe_xs, r.egate, r.eup, r.ehq, r.ehs, r.edown, r.hacc_dev, r.hot_meta1_dev, r.rtbl_dev, r.dpick_dev,
                r.pf_xb, r.pf_mlog, r.pf_midx, r.pf_mw, r.pf_minv, r.pf_bex, r.pf_msch1, r.pf_msch3, r.pf_msch2, r.pf_mxg, r.pf_mhf, r.pf_my1, r.pf_my2, r.pf_mdn, r.bias, r.sinks,
                r.pf_mxf, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs, r.pf_mmy1, r.pf_mmy2, r.pf_mmdn,
                r.head_eh_regs, r.head_tok, r.hemb, r.hsrc, r.hn_a, r.hn_b, r.head_cat, r.roll_dev, r.roll_conv, r.dnv_z, r.dnv_o, r.snap_dev,
                r.pf_hemb, r.pf_hsrc, r.pf_hna, r.pf_hnb, r.pf_hcat, r.pf_hcos, r.pf_hcatf, r.pf_hcatq, r.pf_hcats, r.pf_hcatsum,
                r.pf_hcat4q, r.pf_hcat4s, r.pf_hcatrs, r.pf_cap_dev, r.ones, r.hot_ident1, r.pf_ones, r.pf_ident,
                r.ple_dev, r.pleg, r.pleact, r.ple_gf32, r.ple_pf32, r.pf_ple, r.pf_pleg, r.ple_wp, r.ple_pnorm, r.tok_plep, r.pf_plep]) {
        crd_free_dev(r, b)
    }
    for (H in r.hot) {
        for (b in [H.wq1, H.ws1, H.wq3, H.ws3, H.wq2, H.ws2]) {
            crd_free_dev(r, b)
        }
    }
    for (b in [r.hcres, r.hcxn, r.hcxnq, r.hcxns, r.hclo, r.hcloq, r.hclos, r.hcgate, r.hcinj, r.hcn, r.hcinjw, r.hcmo_q, r.hcmo_f, r.hcmo_cnt,
                r.pleq, r.ples, r.plekey, r.pleval, r.plegated, r.plepanel, r.plehist, r.plew, r.ngram_regs_key, r.ngram_regs_val,
                r.pf_hcres, r.pf_hcxn, r.pf_hcxf, r.pf_hcxq, r.pf_hcxs, r.pf_hclo, r.pf_hclof, r.pf_hcloq, r.pf_hclos, r.pf_hcup, r.pf_hcinj, r.pf_hctok, r.pf_hcctx,
                r.pf_hcemb, r.pf_hcembf, r.pf_hcembq, r.pf_hcembs, r.pf_plekey, r.pf_pleval, r.pf_plegated, r.pf_hpanel, r.hcatq, r.hcats, r.ring_tok]) {
        crd_free_dev(r, b)
    }
    for (S in r.hc_sites) {
        cuda_mem_free(S.regs_down)
        cuda_mem_free(S.regs_up)
    }
    for (sc in r.pf_hcsch) {
        cuda_mem_free(sc.buf)
    }
    if (r.side_host != null) {
        cuda_mem_free_host(r.side_host)
    }
    if (r.ngram_tab_host != null) {
        cuda_mem_free_host(r.ngram_tab_host)
    } elif (r.ngram_tab_dev != 0ul) {
        cuda_mem_free(r.ngram_tab_dev)
    }
    if (r.ngram_hm != 0ul) {
        cuda_mem_free(r.ngram_hm)
    }
    if (r.side_ctx_host != null) {
        cuda_mem_free_host(r.side_ctx_host)
    }
    if (r.side_ctx_stage != 0ul) {
        cuda_mem_free(r.side_ctx_stage)
    }
    if (r.side_gat != 0ul) {
        cuda_mem_free(r.side_gat)
    }
    for (hb in [r.hx_host, r.hlog_host, r.hacc_host, r.cut_mark_host, r.tg_flag_host, r.hot_meta1_host, r.rtbl_host, r.dpick_host, r.pf_hx_host, r.pf_hlog_host, r.pf_hacc_host,
                r.sel_words_host, r.sel_hdr_host, r.sel_ids_host, r.sel_vals_host, r.sel_rec_host, r.ple_in_host]) {
        cuda_mem_free_host(hb)
    }
    for (sc in r.pf_hsch) {
        cuda_mem_free(sc.buf)
    }
    crd_layer_free(r.head)
    for (b in r.k_slabs) {
        crd_free_dev(r, b)
    }
    for (b in r.v_slabs) {
        crd_free_dev(r, b)
    }
    for (L in r.layers) {
        crd_layer_free(L)
    }
    cuda_mem_free_host(r.in_host)
    cuda_mem_free_host(r.out_host)
    if (r.share_host != null) {
        cuda_mem_free_host(r.share_host)
    }
    crd_caps_free(r)
    for (hb in r.ch_stage_host) {
        cuda_mem_free_host(hb)
    }
    for (hb in r.ch_land_host) {
        cuda_mem_free_host(hb)
    }
    for (e in r.ch_landed) {
        cuda_event_destroy(e)
    }
    for (e in r.ch_done) {
        cuda_event_destroy(e)
    }
    cuda_mem_free(r.ch_snap_dev)
    crd_graphs_drop(r)
}

def private crd_layer_free(L : CudLayer) {
    for (b in [L.regs_qkv, L.regs_k, L.regs_v, L.regs_o, L.regs_gate, L.regs_up, L.regs_gu, L.regs_down,
               L.regs_dnqkv, L.regs_dnz, L.regs_dnqkvz, L.regs_dnout, L.regs_dnbeta, L.regs_dnalpha, L.regs_pg, L.regs_pp]) {
        cuda_mem_free(b)
    }
    for (sc in L.sch) {
        cuda_mem_free(sc.buf)
    }
    if (!empty(L.dn)) {
        cuda_mem_free(L.dn[0].state_dev)
        cuda_mem_free(L.dn[0].smalls_dev)
    }
}

//! a step replayed as a graph in any mode
def private crd_graph_captured(r : CudRdec) : bool => !empty(r.graphs)

def private crd_caps_free(var r : CudRdec) {
    if (r.cap_host != null) {
        cuda_mem_free_host(r.cap_host)
        r.cap_host = null
    }
    if (r.cap_win_host != null) {
        cuda_mem_free_host(r.cap_win_host)
        r.cap_win_host = null
    }
    r.cap_win_rows = 0l
    r.cap_n = 0l
    r.cap_slots |> clear()
}

//! layer `l`'s output rows - `nrows` rows of `x` - into the capture block `host` ([slot][stride][dim]) from its row `row0`,
//! where the block drafter captures the layer
def private crd_cap(r : CudRdec; var s : void?; l : int64; x : uint64; host : void?; stride, row0, nrows : int64) {
    return if (!rdec_caps_layer(r.cap_slots, l))
    unsafe {
        let dst = reinterpret<void?>(reinterpret<uint8?>(host) + (r.cap_slots[l] * stride + row0) * r.dim * 4l)
        cuda_memcpy_dtoh(dst, x, uint64(nrows * r.dim * 4l), s)
    }
}

//! the window chain's rows of layer `l` into the window capture block; an embedding's call (`hidden`) captures none, its
//! block not grown (`crd_cap_win_room`)
def private crd_cap_win(r : CudRdec; var s : void?; l, w0, wlen : int64; hidden : bool) {
    return if (hidden)
    crd_cap(r, s, l, r.pf_x, r.cap_win_host, r.cap_win_rows, w0, wlen)
}

def private crd_graphs_drop(var r : CudRdec) {
    for (g in values(r.graphs)) {
        cuda_graph_destroy(g)
    }
    r.graphs |> clear()
    for (g in values(r.ch_pro)) {
        cuda_graph_destroy(g)
    }
    r.ch_pro |> clear()
}

let private CRD_NB = CUD_NROW_MAX                       //! the rows the N-row command steps at once: the per-row planes' height
let private CRD_MMF_MIN_N = 32768l                      //! the rows tensor leaf's feed holds a row this wide at the least: the recurrent sites' widths ride no plane of the driver's `wide`
let private CRD_TOK_WORDS = int(TOK_META_BYTES / 4l)   //! a TokMeta block in words
let private CRD_IN_ID_WORD = CRD_TOK_WORDS * int(CRD_NB)   //! the in block: CRD_NB TokMeta blocks, the rows' token ids from this word, the head rows' token blocks, the rope rows from the header's end, then the x rows
let private CRD_IN_HTOK_WORD = CRD_IN_ID_WORD + int(CRD_NB)   //! the head rows' TokMeta blocks (a position below the trunk rows')
let private CRD_IN_HDR_WORDS = CRD_IN_HTOK_WORD + CRD_TOK_WORDS * int(CRD_NB)
let private CRD_OUT_STALL_WORD = int(CRD_NB)            //! the out block: a pick a row, the one-launch mixer's stall mark at this word (`crd_land_stall`), the rows' logits, then the post-norm rows (`CudRdec.out_hid_word`)
let private CRD_OUT_LOGITS_WORDS = CRD_OUT_STALL_WORD + 1   //! the words ahead of the rows' logits
let private PF_CAP_WORDS = 64l                          //! a window's checkpoint capture records: two words a capture
//! the in block's head section past the token rows: the head rope rows [nb x cos], then the carry rows [nb x hid_w], then the embed rows [nb x dim]
def private crd_in_hcos_word(r : CudRdec) : int64 => int64(CRD_IN_HDR_WORDS) + (r.cos_elems + r.dim) * r.nb
def private crd_in_hrow_word(r : CudRdec) : int64 => crd_in_hcos_word(r) + r.cos_elems * r.nb
def private crd_in_hemb_word(r : CudRdec) : int64 => crd_in_hrow_word(r) + r.hid_w * r.nb
def private crd_in_words(r : CudRdec) : int64 => crd_in_hemb_word(r) + r.dim * r.nb

//! the step's mapped in and out blocks at a carry row of `hid_w` floats, made again where the width moved (the chain widens it at
//! `cud_rdec_set_hc`, ahead of any command); false where either did not allocate
def private crd_step_blocks(var r : CudRdec; hid_w : int64) : bool {
    return true if (r.hid_w == hid_w && r.in_host != null)
    for (hb in [r.in_host, r.out_host]) {
        if (hb != null) {
            cuda_mem_free_host(hb)
        }
    }
    r.hid_w = hid_w
    let inb = cuda_mem_alloc_host_mapped(uint64(crd_in_words(r) * 4l))
    let outb = cuda_mem_alloc_host_mapped(uint64((r.out_hid_word + hid_w * r.nb) * 4l))
    r.in_host = inb.host
    r.in_dev = inb.dev
    r.out_host = outb.host
    r.pick = outb.dev
    return false if (r.in_host == null || r.out_host == null)
    unsafe {
        reinterpret<uint?>(r.out_host)[CRD_OUT_STALL_WORD] = 0u   // a window's logits are read ahead of the first command that lands the mark
    }
    return true
}

//! the driver's state dropped: its buffers, the mirror slabs, the graph; the arenas stay (the reserve seat precedes prepare)
def private crd_drop {
    return if (g_crd == null)
    crd_state_settle()
    cud_sync()
    g_crd_relay.serial = -1l   //! the feed's record names the dropped driver's buffers
    g_crd_dev_ids = 0ul
    g_crd_dev_ids_n = 0l
    crd_free_buffers(*g_crd)
    unsafe {
        delete g_crd
    }
    g_crd = null
}

var private g_cud_drop_hooks : array<function<() : void>>   //! the home's dependants' drop hooks (the gemma drafter): run at the model drop ahead of the driver's state

def register_cud_drop_hook(fn : function<() : void>) {
    g_cud_drop_hooks |> push(fn)
}

//! the model's device state dropped: the dependants' hooks, the stream chain's, the driver's state and the arenas; the device stays up for the next model
def cud_drop_model {
    cud_bind()
    for (fn in g_cud_drop_hooks) {
        invoke(fn)
    }
    cud_stream_drop()
    crd_drop()
    cud_arena_free()
}

[init]
def dasllama_cuda_decode_register {
    cud_on_shutdown(@@cud_drop_model)   //! the installed model's device state goes ahead of the device
}

//! the carry armed past prepare (the assistant drafter's attach): the last layer's residual step keeps its post-norm row - on the
//! chain the wide residual, `hid_w` floats a row - and the commands land it in the out block, which holds the rows from prepare
//! (`cud_rdec_set_hc` on the chain); the captured graphs go, the next step re-captures with the landing
def cud_rdec_carry_arm(on : bool) : bool {
    crd_chain_settle()
    return false if (g_crd == null || !g_crd.ready)
    var r & = unsafe(*g_crd)
    return true if (r.carry == on)
    r.carry = on
    var L & = unsafe(r.layers[r.n_layers - 1l])
    L.storex_next = on
    L.down_ar = !L.moe && L.f2 == int(KqFmt.q8) && !kq_sb(L.fnext) && !on
    crd_graphs_drop(r)
    return true
}

//! The commands gather their token rows on the device (a placed table, or the f32 table): the drafter's seed rows gather there too
def cud_rdec_emb_on : bool => g_crd != null && crd_emb_on(*g_crd)

//! `npos` rows gathered off the table the driver holds at the ids in `ids` into `y` (the drafter's seed rows), on stream `s`
def cud_rdec_emb_gather(var s : void?; ids, y : uint64; npos : int64; escale : float) {
    crd_chain_settle()
    assert(g_crd != null, "cud_rdec_emb_gather before prepare")
    crd_emb_gather(*g_crd, s, ids, y, y, npos, escale)
}

//! CxfPoolPlanesFn: layer `l`'s pool planes in plane order (gate, up, down), off where the layer has no pool
def crd_xf_pool_planes(l : int64) : CxfPool {
    return CxfPool() if (g_crd == null || l >= long_length(g_crd.hot) || !g_crd.hot[l].on)
    let H & = unsafe(g_crd.hot[l])
    return CxfPool() if (H.ring)   // the ring holds the layer's experts: a window has no pool regions
    return CxfPool(on = true, wq = fixed_array(H.wq1, H.wq3, H.wq2), ws = fixed_array(H.ws1, H.ws3, H.ws2), blk = fixed_array(H.blk1, H.blk3, H.blk2), slots = g_crd.hot_slots)
}

//! a pool layer's planes as its kernels bind them, [wq1, ws1, wq3, ws3, wq2, ws2]: its own, or the cache ring's
def private crd_hot_planes(H : CudHot) : uint64[6] {
    if (H.ring) {
        let p = cud_ring_pool_planes(fixed_array(H.f1, H.f3, H.f2))
        return fixed_array(p.wq[0], p.ws[0], p.wq[1], p.ws[1], p.wq[2], p.ws[2])
    }
    return fixed_array(H.wq1, H.ws1, H.wq3, H.ws3, H.wq2, H.ws2)
}

//! a ring layer's hit weights zeroed ahead of the host's step: a step that submits no hits adds no stale row at the combine
def private crd_hot_zero(r : CudRdec; l : int64) {
    return if (l >= long_length(r.hot) || !r.hot[l].ring)
    unsafe {
        var wp = reinterpret<float?>(r.hot_w_host)
        for (i in range64(CUD_ROUTED_SLOTS)) {
            wp[i] = 0.0
        }
    }
}

//! CxfBiasPlanesFn: the routed experts' gate and up bias planes (`cud_rdec_prepare_moe` uploads them), 0 on a model with none
def crd_xf_bias_planes : tuple<gb : uint64; ub : uint64> =>
    g_crd != null && g_crd.exps_bias ? (gb = g_crd.moe_gb, ub = g_crd.moe_ub) : (gb = 0ul, ub = 0ul)

var private g_crd_hot_batch = false   //! a placement run is open: its uploads land under one wait at the close

//! RdecHotBatchFn: the pool's placement run lands under one wait (a pageable source is staged by the call itself, so the
//! caller's gather planes are free as soon as each upload returns)
def cud_rdec_hot_batch(open : bool) {
    cud_bind()
    if (!open && g_crd_hot_batch) {
        verify(cud_sync(), "cud decode: a pool placement run did not land")
    }
    g_crd_hot_batch = open
}

def cud_resident_bytes : int64 => cud_arena_bytes() + (g_crd != null && g_crd.ready ? 2l * long_length(g_crd.k_slabs) * g_crd.regions * g_crd.mir_units * g_crd.unit_bytes : 0l)

def private cud_decline(why : string) : bool {
    to_log(LOG_WARNING, "dasLLAMA cuda resident: {why} - the driver declines\n")
    return false
}

//! the formats the driver's arenas and kernels serve (`expert_chain_slot_ok`): Q8_0, the superblock K-quants and NVFP4, the dense per-32 ones and MXFP4 expert stacks
def cud_serves_fmt(fmt : int) : bool => expert_chain_slot_ok(fmt)

def cud_rdec_reserve(fmt : int; cap_blocks : int64) : bool {
    return false if (!cud_init())
    if (!cud_serves_fmt(fmt)) {
        return cud_decline("a plane in format {kq_fmt_of_slot(fmt)}: the driver serves Q8_0, the superblock K-quant and NVFP4 planes, the dense per-32 ones and MXFP4 expert stacks")
    }
    return cud_arena_reserve(fmt, cap_blocks)
}

def cud_rdec_place(wq : array<uint8>; ws : array<uint8>; n, rows : int64; fmt : int) : int64 {
    return -1l if (!cud_init() || empty(wq) || !cud_serves_fmt(fmt) || !kq_rows_ok(n, fmt))
    return cud_arena_place(wq, ws, n, rows, fmt)
}

//! a line for each CUDA home knob the environment moved off its default, said once an arm
[cold_path]
def private crd_env_knobs_say {
    let e & = g_env_vulkan
    if (e.cuda_alt != -1l) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_ALT={e.cuda_alt} - each cleared bit puts back the kernel shape its default replaced (unset, or -1, keeps every default)\n")
    }
    if (e.cuda_token_graph == 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_TOKEN_GRAPH=0 - the token command runs a graph a segment, each launched by the host, and a graph a hit chain\n")
    }
    if (e.cuda_dev_picks == 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_DEV_PICKS=0 - the host picks a routed layer's experts off the logits and posts the hit records\n")
    }
    if (e.cuda_ring_fixed == 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_RING_FIXED=0 - a cache ring layer's hit chain is captured a hit count, the hits packed to its front\n")
    }
    if (e.cuda_qsa_knee > 0l) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_QSA_KNEE={e.cuda_qsa_knee} - an indexer layer's attention gathers once a prompt window holds that many keys, in place of the home's own {CRD_QSA_GATHER_KEYS}\n")
    }
    if (e.cuda_qsa != 0l) {
        let plain = e.cuda_qsa == 2l ? ", a prompt window's projections on the plain kernel in place of the f16 matrix tile" : ""
        to_log(LOG_INFO, "dasLLAMA cuda resident: DASLLAMA_CUDA_QSA={e.cuda_qsa} - a model's QSA indexer rides the device{plain}\n")
    }
}

[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave")]
def private crd_attn_nsplit(n_heads, kv_dim, head_size : int64; dt : KVDtype) : int64 {
    let wave = kv_block_codec(dt) ? cud_attn_wave_blk() : cud_attn_wave()
    let row_wgs = da_attn_row_wgs(n_heads, n_heads / (kv_dim / head_size), 1l)
    let nsplit = wave > 0l ? attn_wave_nsplit(wave, row_wgs, DA_NSPLIT_MAX) : da_nsplit(n_heads, int64(g_cud.sm_count))
    let wave_note = wave > 0l ? "the raced wave of {wave} workgroups" : "no raced wave: the SM rule"
    to_log(LOG_INFO, "dasLLAMA cuda resident: a row's keys split into {nsplit} pieces past {RD_UNSPLIT_POS} positions ({row_wgs} workgroups a row unsplit, {wave_note})\n")
    return nsplit
}

//! the recurrent state's element type for the driver being prepared - halves where the load keeps them (`half`,
//! `RdecDnGeom.state_f16`) - with the staging row a half state's host transfers pass through; the geometry is set
def private crd_dn_state_type(var r : CudRdec; half : bool) {
    r.dn_state_f16 = half
    return if (!r.dn_state_f16)
    let elems = r.dn_nvh * r.dn_ds * r.dn_ds
    r.dn_half_stage |> reserve_resize(elems)
    to_log(LOG_INFO, "dasLLAMA cuda resident: the recurrent state is half floats on the device (set_recurrent_state, the server's recurrent_state; `f32` keeps floats) - {(elems * 2l) >> 10l} KB a layer a region\n")
}

[unused_argument(rot), arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#dn-discrete-kernels")]   //! the seat's signature; the layers carry their own rotation width
def cud_rdec_prepare(n_layers, n_attn, dim, qd, kv_dim, head_size, n_heads, hidden, vocab, seq_cap : int64;
                     neox : bool; eps, scale : float; qk_norm : bool; kv_dtype : int; q_gated : bool; rot : int64; dn : RdecDnGeom;
                     mir_units, n_slabs, cos_elems, regions : int64; carry, head : bool; verify_rows : int64) : bool {
    return false if (!cud_init())
    let dt = kv_dtype_of(kv_dtype)
    let hybrid = dn.cd > 0l
    if (hybrid && !dn_geom_fits(dn.ds, dn.nvh, dn.nkh, dn.kd, dn.di, dn.cd, dn.dconv)) {
        return cud_decline("a deltanet geometry past the kernels' capacities (ds {dn.ds}, {dn.nvh} value heads, conv dim {dn.cd}, di {dn.di}, {dn.dconv} taps)")
    }
    if (!hybrid && n_attn != n_layers) return cud_decline("{n_layers - n_attn} layers without attention on a model with no recurrent layer")
    if (regions < 1l) return cud_decline("{regions} mirror regions")
    if (dim > RDEC_AR_MAX_DIM || head_size > 512l || kv_dim > RDEC_AR_MAX_DIM) return cud_decline("dim {dim}, kv_dim {kv_dim} or head_size {head_size} past the row stashes")
    if (verify_rows > CRD_NB) return cud_decline("{verify_rows} verify rows: the per-row planes hold {CRD_NB}")
    return true if (g_cud.dry)   // the mint's walk: the shape admitted, no driver state made
    let refused <- cud_ensure_all()   // every kernel of the home loads before the first chain: a launch precedes no ensure, and a capture loads nothing
    if (!empty(refused)) return cud_decline("{length(refused)} kernels did not compile ({refused[0]} first)")
    if (cud_kq_grid() == 0ul) return cud_decline("the codebook grid did not upload: {cuda_last_error()}")   // a capture allocates nothing: the kq leaves' seventh plane lands before the first chain
    crd_drop()
    g_crd = new CudRdec(n_layers = n_layers, dim = dim, qd = qd, kv_dim = kv_dim, n_heads = n_heads, hidden = hidden, vocab = vocab,
        neox = neox, qk_norm = qk_norm, q_gated = q_gated, head_size = head_size, eps = eps, scale = scale, kv_dt = dt, nv4_fp4_query = rdec_nv4_fp4_query(), regions = regions, cos_elems = cos_elems,
        head_planned = head, carry = carry, verify_rows = verify_rows, roll_region = -1l)
    var r & = unsafe(*g_crd)
    r.unit_bytes = kv_unit_bytes(dt)
    r.mir_units = mir_units + kv_row_units(dt, RDEC_MIR_SLACK)
    if (dt == KVDtype.nvfp4 && (r.mir_units & 1l) != 0l) {
        panic("cud decode: an nvfp4 mirror's region is whole 64-element groups, whose words its stamps read - {r.mir_units} units is half a group off")
    }
    r.nb = CRD_NB
    let nb = r.nb
    let wide = max(max(max(qd, hidden), dim), head ? 2l * dim : 0l)   // the head's eh_proj reads the [enorm ; hnorm] pair through the feed planes
    if (head) {
        crd_head_planes(r)
    }
    r.x = cud_dev_zeroed(dim * 4l * nb)
    r.xq = cud_dev_zeroed(wide * nb)
    r.xs = cud_dev_zeroed((wide / Q8_BLOCK_ELEMS) * 4l * nb)
    r.mmf_n = max(wide, CRD_MMF_MIN_N)   // the rows tensor leaf's feed at the widest site it serves
    let feed_sets = rows_mma_feed_sets(nb)   // a set sixteen rows: the step's rows past sixteen ride the sets after the first
    let feed_set = rows_mma_feed_set_bytes(r.mmf_n)
    r.mmf_q = cud_dev_zeroed(feed_set.q * feed_sets)
    r.mmf_s = cud_dev_zeroed(feed_set.s * feed_sets)
    r.mmf_m = cud_dev_zeroed(feed_set.m * feed_sets)
    r.proj = cud_dev_zeroed((qd + 2l * kv_dim) * 4l * nb)
    if (q_gated) {
        r.q = cud_dev_zeroed(2l * qd * 4l * nb)
    }
    r.hybrid = hybrid
    if (hybrid) {
        r.dn_cd = dn.cd; r.dn_kd = dn.kd; r.dn_di = dn.di; r.dn_nvh = dn.nvh; r.dn_nkh = dn.nkh; r.dn_ds = dn.ds; r.dn_dconv = dn.dconv
        r.dn_w = max(DN_WINDOW, pf_window_rows())
        r.dn_ba_f32 = dn.ba_f32
        r.dn_zsig = dn.zsig
        crd_dn_state_type(r, dn.state_f16)
        r.dn_proj = cud_dev_zeroed((dn.cd + dn.di) * 4l * nb)
        r.dn_oq = cud_dev_zeroed(DND_OQ_BYTES * nb)
        r.dn_os = cud_dev_zeroed(DND_OS_BYTES * nb)
        r.dn_of = cud_dev_zeroed(DND_OQ_BYTES * 4l * nb)
        r.dn_parity |> resize(regions)
        r.pf_dn_cur |> resize(regions)
    }
    r.attn = cud_dev_zeroed(qd * 4l * nb)
    r.attn_nsplit = crd_attn_nsplit(n_heads, kv_dim, head_size, dt)
    r.unsplit_on = r.attn_nsplit > 1l
    r.attn_cnt_off = n_heads * max(r.attn_nsplit, CRD_TILE_SPLIT_MAX) * (head_size + 2l) * nb   // the pieces of every row; a counter a (row, kv head, slab) group past them
    r.attn_part = cud_dev_zeroed((r.attn_cnt_off + n_heads * nb) * 4l)
    r.ar_cnt = cud_dev_zeroed(16l)
    r.aq = cud_dev_zeroed(qd * nb)
    r.as_ = cud_dev_zeroed((qd / Q8_BLOCK_ELEMS) * 4l * nb)
    r.hq = cud_dev_zeroed(hidden * nb)
    r.hs_ = cud_dev_zeroed((hidden / Q8_BLOCK_ELEMS) * 4l * nb)
    r.gate = cud_dev_zeroed(hidden * 4l * max(nb, 2l))   // the merged gate-up GEMV lands both rows here at one row
    r.up = cud_dev_zeroed(hidden * 4l * nb)
    r.ffnout = cud_dev_zeroed(dim * 4l * nb)
    r.xb2 = cud_dev_zeroed(dim * 4l * nb)
    r.xb = cud_dev_zeroed(dim * 4l * nb)
    crd_codec_planes(r, seq_cap)
    r.cos = cud_dev_zeroed(cos_elems * 4l * nb)
    r.logits = cud_dev_zeroed(vocab * 4l * nb)
    r.pick_part_max = cud_dev_zeroed(4l * int64(CLS_ARGMAX_CHUNKS) * nb)
    r.pick_part_id = cud_dev_zeroed(4l * int64(CLS_ARGMAX_CHUNKS) * nb)
    r.tok = cud_dev_zeroed(int64(CRD_IN_HDR_WORDS) * 4l)   // the in block's header as the kernels read it: the rows' TokMeta blocks, then the ids the gather reads
    r.dummy = cud_dev_zeroed(256l)
    r.ar_scal_off = rdec_norms_len(n_layers, dim, qk_norm ? head_size : 0l, head)
    r.norms_bytes = (r.ar_scal_off + 2l) * 4l
    r.norms = cud_dev_zeroed(r.norms_bytes)
    let slab_bytes = regions * r.mir_units * r.unit_bytes
    r.k_slabs |> reserve(max(n_slabs, 1l))
    r.v_slabs |> reserve(max(n_slabs, 1l))
    for (_si in range64(max(n_slabs, 1l))) {
        let k = cud_dev_zeroed(slab_bytes)
        let v = cud_dev_zeroed(slab_bytes)
        r.k_slabs |> push(k)
        r.v_slabs |> push(v)
        if (k == 0ul || v == 0ul) {
            return cud_decline("the K/V mirror ({(2l * slab_bytes * max(n_slabs, 1l)) >> 20l} MB in {max(n_slabs, 1l)} slab pairs at ctx {seq_cap}) found no room on the device")
        }
    }
    r.out_hid_word = int64(CRD_OUT_LOGITS_WORDS) + vocab * nb
    // the post-norm rows' slots sit past the logits whether or not the carry is on: an attach arms it later (`cud_rdec_carry_arm`)
    if (!crd_step_blocks(r, dim)) return cud_decline("the step's mapped host blocks did not allocate ({cuda_last_error()})")
    let selw = cuda_mem_alloc_host_mapped(uint64(SEL_WORDS * 4l * nb))
    let selh = cuda_mem_alloc_host_mapped(uint64(SEL_HDR * 4l * nb))
    let seli = cuda_mem_alloc_host_mapped(uint64(SEL_CAP * 4l * nb))
    let selv = cuda_mem_alloc_host_mapped(uint64(SEL_CAP * 4l * nb))
    let selr = cuda_mem_alloc_host_mapped(uint64(SEL_RECENT * 4l * nb))
    r.sel_words_host = selw.host
    r.sel_words_dev = selw.dev
    r.sel_hdr_host = selh.host
    r.sel_hdr_dev = selh.dev
    r.sel_ids_host = seli.host
    r.sel_ids_dev = seli.dev
    r.sel_vals_host = selv.host
    r.sel_vals_dev = selv.dev
    r.sel_rec_host = selr.host
    r.sel_rec_dev = selr.dev
    if (r.sel_words_host == null || r.sel_hdr_host == null || r.sel_ids_host == null || r.sel_vals_host == null || r.sel_rec_host == null) {
        return cud_decline("the selection landing's mapped blocks did not allocate ({cuda_last_error()})")
    }
    r.emb_blk = -1l
    r.ple_tbl_blk = -1l
    r.layers |> reserve(n_layers)
    r.layers |> resize(n_layers)
    return true
}

//! the norms plane and the eps / scale pair past its rows, re-sized here: the prepare cannot know whether the output-bias rows come
def cud_rdec_upload_norms(norms : array<float>; obias : bool) {
    return if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_upload_norms before prepare")
    g_crd.has_obias = obias
    if (long_length(norms) != g_crd.ar_scal_off) {
        cuda_mem_free(g_crd.norms)
        g_crd.ar_scal_off = long_length(norms)
        g_crd.norms_bytes = (g_crd.ar_scal_off + 2l) * 4l
        g_crd.norms = cud_dev_zeroed(g_crd.norms_bytes)
    }
    unsafe {
        cuda_memcpy_htod(g_crd.norms, addr<void?>(norms[0]), uint64(long_length(norms) * 4l), g_cud.stream)
        var pair : float[2]
        pair[0] = g_crd.eps
        pair[1] = 1.0
        cuda_memcpy_htod(g_crd.norms + uint64(g_crd.ar_scal_off * 4l), addr<void?>(pair[0]), 8ul, g_cud.stream)
    }
    crd_pf_setup(*g_crd)   //! the last upload of the arm: the plan charged the window chain's planes, so they are taken now, before a later attach can take their room
}

//! the [q | k | v] projection bias rows, a layer's at its `boff` (`install_moe_gpu_resident_bias`'s seat), which the rope passes add
def cud_rdec_upload_bias(rows : array<float>) {
    return if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_upload_bias before prepare")
    cuda_mem_free(g_crd.bias)
    g_crd.bias = buf_upload(rows, g_cud.stream)
    g_crd.has_bias = true
}

//! the per-head sink logits, a layer's row of `n_heads` (`install_moe_gpu_resident_sinks`'s seat); declines off head size 64, the one flash sink shape
def cud_rdec_upload_sinks(rows : array<float>) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_upload_sinks before prepare")
    var r & = unsafe(*g_crd)
    if (r.head_size != 64l) {
        return cud_decline("attention sinks at head size {r.head_size}: the sink stamps serve 64")
    }
    var da_ok = false
    if (r.kv_dt == KVDtype.f16) {
        da_ok = ensure_da_attn_f16_sink_cls()
    } elif (r.kv_dt == KVDtype.q8_0) {
        da_ok = ensure_da_attn_q8_sink_cls()
    } elif (r.kv_dt == KVDtype.tq4) {
        da_ok = ensure_da_attn_tq4_sink_cls()
    } elif (r.kv_dt == KVDtype.nvfp4) {
        da_ok = ensure_da_attn_nv4_sink_cls()
    } else {
        da_ok = ensure_da_attn_sink_cls()
    }
    if (!(da_ok && ensure_fa_cm2_h64_sink_cls() && ensure_fa_cm2_h64_sink_f16_cls())) {
        return cud_decline("an attention-sink kernel class for the {r.kv_dt} K/V cache declined on this device")
    }
    cuda_mem_free(r.sinks)
    r.sinks = buf_upload(rows, g_cud.stream)
    r.has_sinks = true
    return true
}

//! a region-record buffer of `pairs` (rel_wblock, xblock) words
def private cud_regions(pairs : array<uint>) : uint64 => buf_upload(pairs, g_cud.stream)

[unused_argument(mir_idx)]
def cud_rdec_set_layer(l, mir_idx : int64; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) {
    return if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_layer before prepare")
    var r & = unsafe(*g_crd)
    crd_layer_set(r, r.layers[l], bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)
}

//! layer `l` of the chain, or the draft head at index n_layers: the K/V row seats and a routed head's experts name the head so
def private crd_layer_at(var r : CudRdec; l : int64) : CudLayer& {
    unsafe {
        if (l == r.n_layers) {
            verify(r.head_planned, "cud decode: the draft head's layer index named on a driver prepared without the head")
            return r.head
        }
        return r.layers[l]
    }
}

//! an attention layer's planes, regions and fuses: the trunk's layers and the draft head take one setter
def private crd_layer_set(var r : CudRdec; var L : CudLayer; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) {
    L.hs = g.hs; L.qd = g.qd; L.kvd = g.kvd; L.hid = g.hid; L.rot = g.rot
    L.kv_mul = g.kvd > 0l ? r.n_heads / (g.kvd / g.hs) : 1l
    L.pre_post = g.pre_post; L.gelu = g.gelu; L.vfk = g.vfk; L.vnorm = g.vnorm; L.kv_shared = g.kv_shared
    L.out_scale = g.out_scale; L.attn_cap = g.attn_cap
    L.window = g.window; L.ring = g.ring; L.mir_base = g.mir_base; L.mir_slab = g.mir_slab; L.cbase = g.cbase; L.boff = g.boff
    if (r.kv_dt == KVDtype.nvfp4 && ((L.mir_base & 1l) != 0l || L.kvd % 64l != 0l || L.hs % 64l != 0l)) {
        panic("cud decode: an nvfp4 layer's base, rows and heads are whole 64-element groups, whose words its stamps read - base {L.mir_base} units, kv_dim {L.kvd}, head {L.hs}")
    }
    L.bq = bq; L.bk = bk; L.bv = bv; L.bo = bo; L.b1 = b1; L.b3 = b3; L.b2 = b2
    L.fq = fq; L.fk = fk; L.fv = fv; L.fo = fo; L.f1 = f1; L.f3 = f3; L.f2 = f2
    verify(cud_serves_fmt(fq) && cud_serves_fmt(fk) && (L.vfk || cud_serves_fmt(fv)) && cud_serves_fmt(fo) && cud_serves_fmt(f1) && cud_serves_fmt(f3) && cud_serves_fmt(f2),
        "cud decode: a plane in a format the driver does not serve reached set_layer - the place seat admits the arena formats alone")
    L.wo_ar = fo == int(KqFmt.q8) && !kq_sb(f1) && kq_sb(f1) == kq_sb(f3)   // the fused epilogue requants into the gate's feed alone and keeps no normed row
    L.qkv_merged = !r.q_gated && !L.vfk && !L.kv_shared && L.qd % L.kvd == 0l && fq == fk && fk == fv   // one GEMV over the three planes needs them in one arena
    L.regs_o = cud_regions([uint(bo), 0u])
    crd_ffn_regs(L)
    if (L.qkv_merged) {
        // kvd-row regions (q's qd / kvd, then k, then v) fill the projection row in one dispatch; a record counts the format's blocks
        let piece_blocks = uint(kq_blocks_for(r.dim, L.kvd, fq))
        let npieces = L.qd / L.kvd
        var pairs : array<uint>
        pairs |> reserve(2l * npieces + 4l)
        for (p in range64(npieces)) {
            pairs |> push(uint(bq) + uint(p) * piece_blocks)
            pairs |> push(0u)
        }
        pairs |> push(uint(bk))
        pairs |> push(0u)
        pairs |> push(uint(bv))
        pairs |> push(0u)
        L.nreg_qkv = long_length(pairs) / 2l
        L.regs_qkv = cud_regions(pairs)
    } else {
        L.regs_qkv = cud_regions([uint(bq), 0u])
        L.regs_k = L.kv_shared ? 0ul : cud_regions([uint(bk), 0u])   // a shared-KV layer projects q alone: its donor's rows sit in the mirror
        L.regs_v = (L.vfk || L.kv_shared) ? 0ul : cud_regions([uint(bv), 0u])
        L.nreg_qkv = 1l
    }
    crd_graphs_drop(r)   // the chain references the replaced layer
}

//! the NextN draft head's arm (`RdecSetHeadFn`): the head as one more attention layer with the trunk's shape, its eh_proj plane
//! `beh` in format `feh`, its norm rows the head block's, its K/V slot the geometry's; a hybrid's rollback rows sized with it
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def cud_rdec_set_head(beh : int64; feh : int; bq, bk, bv, bo, b1, b3, b2 : int64; fq, fk, fv, fo, f1, f3, f2 : int; g : RdecLayerGeom) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null && g_crd.head_planned, "cud_rdec_set_head on a driver prepared without the head")
    var r & = unsafe(*g_crd)
    if (!cud_serves_fmt(feh)) {
        panic("dasLLAMA cuda resident: the NextN head's eh_proj format {kq_fmt_of_slot(feh)} is outside the CUDA home's arena formats - the draft head cannot serve on the asked home")
    }
    crd_layer_set(r, r.head, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)
    r.head_eh_blk = beh
    r.head_eh_fmt = feh
    cuda_mem_free(r.head_eh_regs)
    r.head_eh_regs = cud_regions([uint(beh), 0u])
    let hb = r.head_norm_base
    let dim = r.dim
    var L & = unsafe(r.head)
    L.n_ffn = hb + RDEC_HEAD_FFN * dim
    L.n_post_att = 0l
    L.n_post_ffn = 0l
    L.n_obias = 0l
    L.n_next = hb + RDEC_HEAD_OUT * dim
    L.fnext = r.cls_fmt
    L.storex_next = true   // the head norm's row is the draft's hidden: it lands as the carry
    L.down_ar = false
    L.wo_ar = L.wo_ar && !r.has_obias
    r.head_on = true
    if (r.hybrid) {
        crd_roll_alloc(r)
    }
    crd_graphs_drop(r)
    return true
}

//! a block-codec mirror's planes at the prepare: the staged K and V rows and their token blocks, the f16 shadow, tq4's sign row
def private crd_codec_planes(var r : CudRdec; seq_cap : int64) {
    let nb = r.nb
    let kv_dim = r.kv_dim
    if (kv_block_codec(r.kv_dt)) {
        r.kst = cud_dev_zeroed(kv_dim * 4l * nb)
        r.vst = cud_dev_zeroed(kv_dim * 4l * nb)
        var stage : array<TokMeta>   // row i of the staged planes: position i in region 0 (its key count the rows to it), so the rope stamp lands each row at its own staged row
        stage |> resize(nb)
        for (i in range64(nb)) {
            stage[i] = TokMeta(pos = uint(i), cnt = uint(i + 1l))
        }
        r.stage_tok = buf_upload(stage, g_cud.stream)
        r.ksh = cud_dev_zeroed((seq_cap * kv_dim + RDEC_MIR_SLACK) * 2l)
        r.vsh = cud_dev_zeroed((seq_cap * kv_dim + RDEC_MIR_SLACK) * 2l)
    }
    if (r.kv_dt == KVDtype.tq4) {
        var signs : array<float>
        tq4_fill_signs(signs, KV_TQ4_SIGNS)
        r.tq4_signs = buf_upload(signs, g_cud.stream)
    }
}

//! the head's planes at the prepare: its norm block's base, its token blocks, the embed and carry rows, the two normed halves, the cat rows
def private crd_head_planes(var r : CudRdec) {
    let dim = r.dim
    let nb = r.nb
    r.head_norm_base = rdec_head_norm_base(r.n_layers, dim, r.qk_norm ? r.head_size : 0l)
    r.head_tok = cud_dev_zeroed(int64(CRD_TOK_WORDS) * 4l * nb)
    r.hemb = cud_dev_zeroed(dim * 4l * nb)
    r.hsrc = cud_dev_zeroed(dim * 4l * nb)
    r.hn_a = cud_dev_zeroed(dim * 4l * nb)
    r.hn_b = cud_dev_zeroed(dim * 4l * nb)
    r.head_cat = cud_dev_zeroed(2l * dim * 4l * nb)
}

//! the head's planes widened to the chain at `cud_rdec_set_hc`: the carry rows [nb x hc x dim], the cat rows hc a head row and
//! their feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private crd_hc_head_planes(var r : CudRdec) {
    let hcd = r.hc_n * r.dim
    let cat = 2l * hcd * r.nb
    for (b in [r.hsrc, r.head_cat, r.hcatq, r.hcats]) {
        cuda_mem_free(b)
    }
    r.hsrc = cud_dev_zeroed(hcd * 4l * r.nb)
    r.head_cat = cud_dev_zeroed(cat * 4l)
    r.hcatq = cud_dev_zeroed(cat)
    r.hcats = cud_dev_zeroed((cat / Q8_BLOCK_ELEMS) * 4l)
}

//! the verify's recurrent planes: every recurrent layer's projected rows and their convolved rows for `verify_rows` rows, at the
//! layer's `roll_off`. A verify leaves the slots as it found them, and the rows a round keeps are what `crd_dn_commit` scans again
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def private crd_roll_alloc(var r : CudRdec) {
    r.roll_rows = r.verify_rows > 1l ? r.verify_rows : 0l
    var off = 0l
    for (L in r.layers) {
        continue if (!L.recurrent)
        L.roll_off = off
        off += r.roll_rows * r.dn_cd * 4l
    }
    r.roll_region = -1l
    r.dn_pend = 0l
    for (b in [r.roll_dev, r.roll_conv, r.dnv_z, r.dnv_o]) {
        cuda_mem_free(b)
    }
    r.roll_dev = 0ul
    r.roll_conv = 0ul
    r.dnv_z = 0ul
    r.dnv_o = 0ul
    if (off > 0l) {
        r.roll_dev = cud_dev_zeroed(off)
        r.roll_conv = cud_dev_zeroed(off)
        r.dnv_z = cud_dev_zeroed(CRD_NB * r.dn_di * 4l)
        r.dnv_o = cud_dev_zeroed(CRD_NB * r.dn_di * 4l)
    }
}

//! the checkpoint rows, `RDEC_DN_SNAPS` a region: every recurrent layer's state slot and ring pair at the layer's `snap_off`
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def private crd_snap_alloc(var r : CudRdec) {
    return if (r.snap_dev != 0ul)
    var off = 0l
    for (L in r.layers) {
        continue if (!L.recurrent)
        L.snap_off = off
        off += L.dn[0].slot_state_bytes + 2l * L.dn[0].ring_image_bytes
    }
    if (r.ngram) {
        r.snap_ring_off = off
        off += crd_ngram_ring_bytes(r)
    }
    r.snap_row_bytes = off
    let rows = r.regions * int64(rdec_dn_snaps())
    r.snap_par |> resize(rows)
    if (off > 0l) {
        r.snap_dev = cud_dev_zeroed(off * rows)
    }
}

//! some routed layers' experts serve on the host (`RdecSetHostExpertsFn`): set after the prepare, before the MoE prepare (which
//! then makes the cut's landings) and the layers' registration (a host layer: `be1 < 0`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def cud_rdec_set_host_experts(on : bool) {
    if (g_crd != null) {
        g_crd.experts_host = on
    }
}

//! the routed block's admission: an expert stack in any arena format (the cm2 tiles and the GEMV leaves serve them all)
def cud_rdec_moe_ok(f1, f3, f2 : int) : bool => cud_serves_fmt(f1) && cud_serves_fmt(f3) && cud_serves_fmt(f2)

def private cud_ramp(n : int64) : uint64 {
    var words <- [for (i in range64(n)); uint(i)]
    return buf_upload(words, g_cud.stream)
}

def private cud_rows_or_zero(rows : array<float>; zero_elems : int64) : uint64 => empty(rows) ? cud_dev_zeroed(zero_elems * 4l) : buf_upload(rows, g_cud.stream)

//! the first `count` of the minted halves `rows` on the device as they sit; 0 where the device gave no memory
def private crd_upload_halves(rows : array<uint16>; count : int64) : uint64 {
    let bytes = uint64(count * 2l)
    let dptr = cuda_mem_alloc(bytes)
    if (dptr != 0ul && !cuda_memcpy_htod(dptr, unsafe(addr<void?>(rows[0])), bytes, g_cud.stream)) {
        cuda_mem_free(dptr)
        return 0ul
    }
    return dptr
}

let private CRD_QSA_POOL_ROWS = 16384l //! the rows a pool dispatch of a move takes

//! the rows the N-row command steps at once where a row routes `k` experts: `nb`, or the rows whose picks the routed
//! slots hold
def crd_nrow_fit(nb, k : int64) : int64 => k * nb > CUD_ROUTED_SLOTS ? max(1l, CUD_ROUTED_SLOTS / k) : nb

//! the narrowest site the rows tensor leaf takes: a block a warp at the least on the Q8_0 member - 256 wide, or 1024
//! with the narrow form off - and eight superblocks on a superblock format
def crd_rows_mma_floor(q8, narrow : bool) : int64 => q8 ? (narrow ? 256l : 1024l) : 2048l

//! whether one region's raw-key rows of `slots` indexer layers at `seq` rows of `hs` halves fit the indexer kernels' 32-bit
//! argument fields: a region's stride and a layer's base are whole fields, the region itself a 64-bit offset
def crd_qsa_region_fits(slots, seq, hs : int64) : bool => slots * seq * hs < 4294967296l

//! `RdecSetQsaFn`, before the layers are set; false declines by name (a key other than 128 wide, no stamps, no room)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa"), arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#cuda-indexer-fp8-pool")]
def cud_rdec_set_qsa(layers : array<int64>; nh, hs, ratio, top_k, half, seq : int64; proj16 : array<uint16>; gains, freq : array<float>; eps, mscale : float) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_qsa: after prepare")
    var r & = unsafe(*g_crd)
    let slots = long_length(layers)
    let prow = hs + nh * hs
    let nb = r.nb
    let cap = qsa_score_cap(seq, ratio)
    let raw_bytes = qsa_raw_bytes(r.regions * slots, seq, hs)
    let pool_bytes = qsa_pool_bytes(r.regions * slots, seq, ratio, hs)
    if (hs != 128l || !crd_qsa_region_fits(slots, seq, hs)) {
        to_log(LOG_WARNING, "dasLLAMA cuda resident: the QSA indexer serves a 128-wide key with one region's raw-key rows under 2^32 halves (key {hs}, {slots} layers of {seq} rows) - the indexer does not ride this driver\n")
        return false
    }
    if (!(ensure_qsa_proj_cls() && ensure_qsa_store_cls() && ensure_qsa_pool_cls() && ensure_qsa_query_cls() && ensure_qsa_score_cls()
            && ensure_qsa_select_cls() && ensure_qsa_select_pairs_cls() && ensure_qsa_select_hist_cls() && ensure_qsa_list_tok_cls() && crd_qsa_attn_ensure(r.kv_dt))) {
        to_log(LOG_WARNING, "dasLLAMA cuda resident: the QSA indexer's kernel classes declined on this device\n")
        return false
    }
    let failures = cud_dev_failures()
    r.qsa_slots = slots
    r.qsa_nh = nh
    r.qsa_hs = hs
    r.qsa_ratio = ratio
    r.qsa_keep = top_k / ratio
    r.qsa_half = half
    r.qsa_seq = seq
    r.qsa_cap = cap
    r.qsa_eps = eps
    r.qsa_mscale = mscale
    r.qsa_lw = qsa_list_words(r.qsa_keep)
    r.qsa_w = crd_upload_halves(proj16, long_length(proj16))
    r.qsa_gain = buf_upload(gains, g_cud.stream)
    r.qsa_freq = buf_upload(freq, g_cud.stream)
    r.qsa_proj = cud_dev_zeroed(prow * 4l * nb)
    r.qsa_raw = cud_dev_zeroed(raw_bytes)
    r.qsa_pool = cud_dev_zeroed(pool_bytes)
    var pool8_bytes = 0l
    if (cud_alt(CUD_ALT_QSA_POOL_F8) && qsa_score_heads_fits(hs, prow) && ensure_qsa_pool_f8_cls() && ensure_qsa_score_heads_f8_cls()) {
        pool8_bytes = pool_bytes / 2l
        r.qsa_pool8 = cud_dev_zeroed(pool8_bytes)
        r.qsa_score_mma = cud_alt(CUD_ALT_QSA_SCORE_MMA) && nh <= 8l && ensure_qsa_score_mma_cls()
        to_log(LOG_INFO, "dasLLAMA cuda resident: the indexer's pooled keys are FP8 E4M3 - bytes for the token step's scores, halves of the same values for a window's\n")
    }
    r.qsa_score = cud_dev_zeroed(cap * 4l * nb)
    r.qsa_mask = cud_dev_zeroed(cap / 8l * nb)
    r.qsa_list = cud_dev_zeroed(r.qsa_lw * 4l * nb)
    r.qsa_selp = cud_dev_zeroed(int64(QSA_SELP_WORDS) * 4l * max(nb, CRD_PF_QSA_SCORE_BYTES / (8l * QSA_CAP_STEP)))   // a window's widest chunk of rows in parts: two parts of scores a row
    if (cud_dev_failures() != failures || r.qsa_w == 0ul || r.qsa_gain == 0ul || r.qsa_freq == 0ul) {
        to_log(LOG_WARNING, "dasLLAMA cuda resident: the QSA indexer's planes ({(raw_bytes + pool_bytes + pool8_bytes) >> 20l} MB of keys) found no room on the device\n")
        return false
    }
    r.qsa_slot_of |> clear()
    r.qsa_slot_of |> resize(r.n_layers + 1l)   // the draft head's layer after the trunk's
    for (v in r.qsa_slot_of) {
        v = -1l
    }
    for (l, slot in layers, count()) {
        r.qsa_slot_of[l] = int64(slot)
    }
    r.qsa = true
    crd_graphs_drop(r)
    to_log(LOG_INFO, "dasLLAMA cuda resident: the QSA indexer rides the device (set_qsa_indexer, the server's qsa_indexer, or DASLLAMA_CUDA_QSA; seat {qsa_indexer_seat()}) - {slots} layers, a region's keys {(raw_bytes + pool_bytes + pool8_bytes) / r.regions >> 20l} MB, {cap} score blocks a row\n")
    return true
}

//! the pick-list row stamp of the mirror's codec, loaded
def private crd_qsa_attn_ensure(dt : KVDtype) : bool {
    return ensure_da_attn_f16_qsa_cls() if (dt == KVDtype.f16)
    return ensure_da_attn_tq4_qsa_cls() if (dt == KVDtype.tq4)
    return ensure_da_attn_nv4_qsa_cls() if (dt == KVDtype.nvfp4)
    return ensure_da_attn_q8_qsa_cls() if (dt == KVDtype.q8_0)
    return ensure_da_attn_qsa_cls()
}

//! the two words of `region`'s offset in a mirror slab, in units (`TokMeta.mirbase`, `TokMeta.mirhi`): every token block a
//! command of this home binds to a mirror kernel carries its row's region in them
def crd_mir_lo(r : CudRdec; region : int64) : uint => tok_mir_lo(uint64(region * r.mir_units))

def crd_mir_hi(r : CudRdec; region : int64) : uint => tok_mir_hi(uint64(region * r.mir_units))

//! layer `l`'s indexer slot, the draft head's at the layer count; -1 where it has none (a recurrent layer, a model without an indexer)
def private crd_qsa_slot(r : CudRdec; l : int64) : int64 => (r.qsa && l < long_length(r.qsa_slot_of)) ? r.qsa_slot_of[l] : -1l

//! the indexer's key planes from one region's first element
struct private CrdQsaKeys {
    raw : uint64
    pool : uint64
    pool8 : uint64   //! 0 where the pooled keys are halves alone
}

//! `region`'s key planes: what a window's dispatch binds, its push (`crd_qsa_args`, no `treg`) carrying the layer's base inside the region
def private crd_qsa_region_keys(r : CudRdec; region : int64) : CrdQsaKeys {
    let pool_elems = region * r.qsa_slots * (r.qsa_seq / r.qsa_ratio + 1l) * r.qsa_hs
    return CrdQsaKeys(raw = r.qsa_raw + uint64(region * r.qsa_slots * r.qsa_seq * r.qsa_hs * 2l), pool = r.qsa_pool + uint64(pool_elems * 2l),
        pool8 = r.qsa_pool8 != 0ul ? r.qsa_pool8 + uint64(pool_elems) : 0ul)
}

//! the indexer kernels' push for `nrows` rows of slot `slot`: under `treg` a row's position and region come off its token
//! block (every command of this home writes a row's region into its block), else the rows are a window's from `pos0` and the
//! dispatch binds its region's key planes (`crd_qsa_region_keys`)
def private crd_qsa_args(r : CudRdec; slot, nrows : int64; treg : bool; pos0 : int64 = 0l) : GkQsaArgs {
    let hs = r.qsa_hs
    let prow = hs + r.qsa_nh * hs   // nolint:LINT021 - the push offsets multiply 64-bit before the arg-field narrow
    let blocks = r.qsa_seq / r.qsa_ratio + 1l   // nolint:LINT021 - the push offsets multiply 64-bit before the arg-field narrow
    return GkQsaArgs(treg = treg ? 1u : 0u, mir_units = uint(max(r.mir_units, 1l)), rstride = uint(r.qsa_slots * r.qsa_seq * hs),
        pstride = uint(r.qsa_slots * blocks * hs), dim = uint(r.dim), hs = uint(hs), nh = uint(r.qsa_nh), ratio = uint(r.qsa_ratio),
        keep = uint(r.qsa_keep), rows = uint(nrows), wbase = uint(slot * prow * r.dim), nbase = uint(slot * 2l * hs),
        rbase = uint(slot * r.qsa_seq * hs), pbase = uint(slot * blocks * hs), prow = uint(prow), cap = uint(r.qsa_cap), wtok = treg ? 1u : 0u,
        pos0 = uint(pos0), half = uint(r.qsa_half), eps = r.qsa_eps, wscale = 1.0 / sqrt(float(hs)), mscale = r.qsa_mscale, lw = uint(r.qsa_lw))
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#cuda-token-step-shapes")]
def private crd_qsa_score_wgs(r : CudRdec; nrows, per : int64) : int64 => nrows * min((r.qsa_seq / r.qsa_ratio + per - 1l) / per, r.qsa_cap / per)

//! the rows' completed blocks pooled into the key planes: the halves, and under FP8 keys the bytes beside them
def private crd_qsa_pool_enc(r : CudRdec; var s : void?; tok : uint64; keys : CrdQsaKeys; var pa : GkQsaArgs; nrows : int64) {
    if (keys.pool8 != 0ul) {
        enc_qsa_pool_f8_cls(s, fixed_array(keys.raw, tok, r.qsa_gain, r.qsa_freq, keys.pool, keys.pool8), pa, nrows)
    } else {
        enc_qsa_pool_cls(s, fixed_array(keys.raw, tok, r.qsa_gain, r.qsa_freq, keys.pool), pa, nrows)
    }
}

//! the token rows' indexer projection, the first `ne` outputs of a row into `qsa_proj` rows `ne` apart: every output's weights
//! read once for all the rows on `TokRouterCuT` where it takes the step, else an output of a row a workgroup (`QsaProjT`)
def private crd_qsa_proj_rows(r : CudRdec; var s : void?; var pa : GkQsaArgs; nrows, ne : int64) {
    var pcr = GkRouterArgs(ne = uint(ne), dim = uint(r.dim), woff = pa.wbase, obase = 0u, ncols = uint(nrows))
    if (tok_router_takes(pcr)) {
        tok_router_rows_enc(false, s, fixed_array(r.qsa_w, r.xb, r.qsa_proj), pcr, ne)
        return
    }
    enc_qsa_proj_cls(s, fixed_array(r.xb, r.qsa_w, r.qsa_proj), pa, nrows * ne)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def private crd_qsa_token(r : CudRdec; var s : void?; slot, nrows : int64; tok : uint64; keys_only : bool = false; one_stream : bool = false) {
    let hs = r.qsa_hs
    let nh = r.qsa_nh
    let prow = hs + nh * hs
    var pa = crd_qsa_args(r, slot, nrows, true)
    if (keys_only) {   // a row's key leads its projected row: the key's outputs alone, the rows packed a key apart
        var pk = pa
        pk.prow = uint(hs)
        crd_qsa_proj_rows(r, s, pk, nrows, hs)
        enc_qsa_store_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_raw), pk, (nrows * hs + 255l) / 256l)
        crd_qsa_pool_enc(r, s, tok, crd_qsa_region_keys(r, 0l), pa, nrows)
        return
    }
    crd_qsa_proj_rows(r, s, pa, nrows, prow)
    if (!one_stream && r.qsa_pool8 != 0ul && hs == 128l && cud_alt(CUD_ALT_QSA_PREP) && ensure_qsa_prep_cls()) {   // rows of distinct regions: the store, the pool and the heads' prep as one launch
        enc_qsa_prep_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_raw, r.qsa_gain, r.qsa_freq, r.qsa_pool, r.qsa_pool8), pa, nrows * (nh + 1l))
    } else {
        enc_qsa_store_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_raw), pa, (nrows * hs + 255l) / 256l)
        crd_qsa_pool_enc(r, s, tok, crd_qsa_region_keys(r, 0l), pa, nrows)
        enc_qsa_query_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_gain, r.qsa_freq), pa, nrows * nh)
    }
    if (r.qsa_score_mma) {
        enc_qsa_score_mma_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_pool8, r.qsa_score), pa, crd_qsa_score_wgs(r, nrows, int64(QSA_SCORE_MMA_KEYS)))
    } elif (r.qsa_pool8 != 0ul) {
        enc_qsa_score_heads_f8_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_pool8, r.qsa_score), pa, crd_qsa_score_wgs(r, nrows, 256l / int64(QSA_SCORE_HEAD_LANES)))
    } elif (cud_alt(CUD_ALT_QSA_SCORE_WIDE) && cud_alt(CUD_ALT_QSA_SCORE_HEADS) && qsa_score_heads_fits(hs, prow)) {
        enc_qsa_score_heads_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_pool, r.qsa_score), pa, crd_qsa_score_wgs(r, nrows, 256l / int64(QSA_SCORE_HEAD_LANES)))
    } elif (cud_alt(CUD_ALT_QSA_SCORE_WIDE) && qsa_score_wide_fits(hs, prow)) {
        enc_qsa_score_wide_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_pool, r.qsa_score), pa, (nrows * r.qsa_cap + 255l) / 256l)
    } else {
        enc_qsa_score_cls(s, fixed_array(r.qsa_proj, tok, r.qsa_pool, r.qsa_score), pa, (nrows * r.qsa_cap + 255l) / 256l)
    }
    let parts = qsa_select_parts_of(r.qsa_seq / r.qsa_ratio, r.qsa_cap)
    if (qsa_select_parts_fits(r.qsa_cap, parts)) {
        cud_qsa_select_parts_enc(s, fixed_array(r.qsa_score, tok, r.qsa_mask, r.qsa_list, r.qsa_selp), pa, nrows, parts)
    } elif (!cud_qsa_select_list_enc(s, fixed_array(r.qsa_score, tok, r.qsa_mask, r.qsa_list), pa, nrows)) {
        cud_qsa_select_enc(s, fixed_array(r.qsa_score, tok, r.qsa_mask), pa, nrows)
        enc_qsa_list_tok_cls(s, fixed_array(r.qsa_mask, r.qsa_list, tok), pa, nrows)
    }
}

let private CRD_QSA_GATHER_KEYS = 16384l   //! the keys a window holds at which its indexer layers gather (DASLLAMA_CUDA_QSA_KNEE names a count): under it the masked wide tile's shared key reads cost less than a list walk a row

def private crd_qsa_gather_keys : int64 => g_env_vulkan.cuda_qsa_knee > 0l ? g_env_vulkan.cuda_qsa_knee : CRD_QSA_GATHER_KEYS

let private CRD_PF_QSA_SCORE_BYTES = 67_108_864l   //! the window's score plane: a chunk of its rows' scores, the scores of every row at once do not fit a plane

var private g_crd_qsa_dense_said = false   //! the window's dense attention past the dense rows was said this process

//! a prompt window's keys of indexer slot `slot` off the mixed rows in pf_xb; true where the window then attends under its rows'
//! masks (a part past the dense rows, the masked stamps loaded); `keys_only` (the head warm's rows) writes the keys alone
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]
def private crd_window_qsa_keys(var r : CudRdec; var s : void?; slot, wlen : int64; wsegs : array<RdecPfSeg>; keys_only : bool = false) : bool {
    let hs = r.qsa_hs
    let nh = r.qsa_nh
    let prow = hs + nh * hs
    if (r.pf_qsa_gemm) {
        var pcc = gk_f16_rows_args(uint(wlen * r.dim))
        enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_xb, r.pf_qsa_xf), pcc, rq_wgs(false, wlen * r.dim))
        var pg = F16GemmArgs(n = uint(r.dim), d = uint(prow), rows = uint(wlen), ystride = uint(prow))
        enc_f16_gemm_cm2_cls(s, fixed_array(r.qsa_w + uint64(slot * prow * r.dim * 2l), r.pf_qsa_xf, r.pf_qsa_proj), pg, f16_gemm_cm2_wgs(wlen, prow))
    } else {
        var pw = crd_qsa_args(r, slot, wlen, false)
        enc_qsa_proj_cls(s, fixed_array(r.pf_xb, r.qsa_w, r.pf_qsa_proj), pw, wlen * prow)
    }
    let dense_rows = r.qsa_keep * r.qsa_ratio + r.qsa_ratio - 1l
    var last = 0l
    for (ws in wsegs) {
        var pa = crd_qsa_args(r, slot, ws.npos, false, ws.pos0)
        let keys = crd_qsa_region_keys(r, ws.region)
        let rows = r.pf_qsa_proj + uint64(ws.row0 * prow * 4l)
        enc_qsa_store_cls(s, fixed_array(rows, r.tok, keys.raw), pa, (ws.npos * hs + 255l) / 256l)
        crd_qsa_pool_enc(r, s, r.tok, keys, pa, ws.npos)
        last = max(last, ws.pos0 + ws.npos)
    }
    r.pf_qsa_gather = false
    return false if (keys_only || last <= dense_rows)
    if (!r.pf_qsa_fa) {
        if (!g_crd_qsa_dense_said) {
            g_crd_qsa_dense_said = true
            to_log(LOG_WARNING, "dasLLAMA cuda resident: this prompt window has no indexer stamp - its rows past {dense_rows} positions attend to every key, which is not the model's attention\n")
        }
        return false
    }
    let cap = min(r.qsa_cap, qsa_score_cap(last, r.qsa_ratio))   // the blocks the window's last row sees bound a row's scores and mask
    r.pf_qsa_mw = cap / 32l
    let parts = qsa_select_parts_of((last + 1l) / r.qsa_ratio, cap)
    let in_parts = qsa_select_parts_fits(cap, parts)   // a row past 8,192 blocks selects over a workgroup a part
    let fits = max(CRD_PF_QSA_SCORE_BYTES / (cap * 4l * (r.pf_qsa_tile ? nh : 1l)), 1l)
    let frag_rows = 16l / nh   // the rows a fragment of the score product holds: its chunks are whole fragments
    let chunk = r.pf_qsa_rows8 ? fits / frag_rows * frag_rows : fits
    for (ws in wsegs) {
        var pq = crd_qsa_args(r, slot, ws.npos, false, ws.pos0)
        let keys = crd_qsa_region_keys(r, ws.region)
        let rows = r.pf_qsa_proj + uint64(ws.row0 * prow * 4l)
        let q16 = r.pf_qsa_q16 + uint64(ws.row0 * nh * hs * 2l)
        if (r.pf_qsa_tile || r.pf_qsa_rows8) {
            enc_qsa_query_f16_cls(s, fixed_array(rows, r.tok, r.qsa_gain, r.qsa_freq, q16), pq, ws.npos * nh)
        } else {
            enc_qsa_query_cls(s, fixed_array(rows, r.tok, r.qsa_gain, r.qsa_freq), pq, ws.npos * nh)
        }
        var r0 = clamp((r.qsa_keep + 1l) * r.qsa_ratio - 1l - ws.pos0, 0l, ws.npos)   // the rows that keep every block they see: masks alone, no scores
        if (r0 > 0l) {
            var pd = crd_qsa_args(r, slot, r0, false, ws.pos0)
            pd.row0 = uint(ws.row0)
            pd.cap = uint(cap)
            cud_qsa_select_enc(s, fixed_array(r.pf_qsa_score, r.tok, r.pf_qsa_mask), pd, r0)
        }
        let scored0 = r0
        if (r.pf_qsa_rows8 && r0 < ws.npos) {
            var pf = crd_qsa_args(r, slot, ws.npos - r0, false, ws.pos0 + r0)
            enc_qsa_query_frag_cls(s, fixed_array(q16 + uint64(r0 * nh * hs * 2l), r.pf_qsa_qf), pf, (ws.npos - r0 + frag_rows - 1l) / frag_rows)
        }
        while (r0 < ws.npos) {
            let n = min(chunk, ws.npos - r0)
            var pc = crd_qsa_args(r, slot, n, false, ws.pos0 + r0)
            pc.row0 = uint(ws.row0 + r0)
            pc.cap = uint(cap)
            if (r.pf_qsa_rows8) {
                enc_qsa_score_rows_cls(s, fixed_array(r.pf_qsa_qf + uint64((r0 - scored0) / frag_rows * QSA_FRAG_BYTES), keys.pool8, r.pf_qsa_score), pc, qsa_score_rows_wgs(cap, n, nh))
            } elif (r.pf_qsa_tile) {
                let seen = min(cap, (ws.pos0 + r0 + n) / r.qsa_ratio)
                var pg = F16GemmArgs(n = uint(hs), d = uint(seen), rows = uint(n * nh), ystride = uint(cap))
                enc_f16_gemm_cm2_cls(s, fixed_array(keys.pool + uint64(pc.pbase) * 2ul, q16 + uint64(r0 * nh * hs * 2l), r.pf_qsa_dots), pg, f16_gemm_cm2_wgs(n * nh, seen))
                enc_qsa_score_dots_cls(s, fixed_array(r.pf_qsa_dots, r.tok, r.pf_qsa_score), pc, (n * cap + 255l) / 256l)
            } else {
                enc_qsa_score_cls(s, fixed_array(r.pf_qsa_proj, r.tok, keys.pool, r.pf_qsa_score), pc, (n * cap + 255l) / 256l)
            }
            if (in_parts) {
                cud_qsa_select_parts_enc(s, fixed_array(r.pf_qsa_score, r.tok, r.pf_qsa_mask, r.pf_qsa_list, r.qsa_selp), pc, n, parts, false)   // the masks alone: a gathering window's list kernel reads them
            } else {
                cud_qsa_select_enc(s, fixed_array(r.pf_qsa_score, r.tok, r.pf_qsa_mask), pc, n)
            }
            r0 += n
        }
    }
    r.pf_qsa_gather = r.pf_qsa_ga && last >= crd_qsa_gather_keys()
    if (r.pf_qsa_gather) {
        for (ws in wsegs) {
            var pl = crd_qsa_args(r, slot, ws.npos, false, ws.pos0)
            pl.row0 = uint(ws.row0)
            pl.cap = uint(cap)
            enc_qsa_list_cls(s, fixed_array(r.pf_qsa_mask, r.pf_qsa_list), pl, ws.npos)
        }
    }
    return true
}

//! `RdecQsaRowsFn`: the selected region's raw indexer keys of positions [row0, row0 + nrows) into `keys` (`up` false) or out of it
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa")]   //! once per K/V move, reached through the tier's registered seat
def cud_rdec_qsa_rows(row0, nrows : int64; var keys : uint16?; up : bool) : bool {
    crd_chain_settle()
    return false if (g_crd == null || !g_crd.ready || !g_crd.qsa)
    return true if (nrows <= 0l)
    let r & = unsafe(*g_crd)
    assert(row0 >= 0l && row0 + nrows <= r.qsa_seq, "cud_rdec_qsa_rows: rows past the indexer planes")
    let hs = r.qsa_hs
    let slots = r.qsa_slots
    let run = uint64(nrows * hs * 2l)
    for (slot in range64(slots)) {
        let at = r.qsa_raw + uint64(((r.region * slots + slot) * r.qsa_seq + row0) * hs * 2l)
        unsafe {
            let host = reinterpret<void?>(keys + slot * nrows * hs)
            if (up) {
                cuda_memcpy_htod(at, host, run, g_cud.stream)
            } else {
                cuda_memcpy_dtoh(host, at, run, g_cud.stream)
            }
        }
    }
    verify(cud_sync(), "cud decode: the indexer rows' move did not land - the caller reads or frees the host rows as soon as this returns")
    return true if (!up)
    for (l in range64(long_length(r.qsa_slot_of))) {
        let slot = crd_qsa_slot(r, l)
        continue if (slot < 0l)
        var p0 = 0l
        while (p0 < nrows) {
            let n = min(CRD_QSA_POOL_ROWS, nrows - p0)
            var pa = crd_qsa_args(r, slot, n, false, row0 + p0)
            crd_qsa_pool_enc(r, g_cud.stream, r.tok, crd_qsa_region_keys(r, r.region), pa, n)
            p0 += n
        }
    }
    verify(cud_sync(), "cud decode: the moved rows' pooled keys did not land")
    return true
}

//! the routed block's planes and token-step slot buffers, once a residency (the window's land in `crd_pf_setup`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def cud_rdec_prepare_moe(ne, k, nfe, nsh, n_moe : int64; sh_gated, norm_topk, is_gelu, act_oai : bool; wscale : float; router16 : array<uint16>; dscale : array<float>;
                         rbias : array<float>; gbias : array<float>; ubias : array<float>; dbias : array<float>) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_prepare_moe before prepare")
    var r & = unsafe(*g_crd)
    let dim = r.dim
    let ner = ne + (nsh > 0l && sh_gated ? 1l : 0l)
    if (ne > TOPK_EXPERTS_MAX || k > CUD_ROUTED_SLOTS || nfe % 32l != 0l || dim % 64l != 0l) {
        return cud_decline("the MoE geometry ({ne} experts, {k} routed, expert width {nfe}, dim {dim}) is outside the routing kernels' reach")
    }
    let fit = crd_nrow_fit(r.nb, k)
    if (fit != r.nb) {
        r.nb = fit
        to_log(LOG_INFO, "dasLLAMA cuda resident: the N-row command steps {r.nb} rows at once - {k} picks a row over {CUD_ROUTED_SLOTS} routed slots\n")
    }
    let nb = r.nb
    assert(empty(dscale) || long_length(dscale) == n_moe * ne, "cud_rdec_prepare_moe: the down-scale plane is not [n_moe x ne]")
    let halves = n_moe * ner * dim
    if (long_length(router16) < halves) {
        return cud_decline("the model holds {long_length(router16)} router halves of the {halves} the routed layers read ({n_moe} x {ner} x {dim}), the one form this home's router reads")
    }
    r.moe = true
    r.ne = ne; r.k = k; r.nfe = nfe; r.nsh = nsh; r.n_moe = n_moe; r.ner = ner
    r.sh_gated = sh_gated; r.norm_topk = norm_topk; r.is_gelu = is_gelu; r.act_oai = act_oai
    r.wscale = wscale
    r.router_bias = !empty(rbias)
    r.exps_bias = !empty(gbias)
    r.router = crd_upload_halves(router16, halves)
    if (r.router == 0ul) {
        return cud_decline("the device gave no memory for the router plane ({halves * 2l} bytes: {n_moe} x {ner} x {dim} halves)")
    }
    r.moe_rb = cud_rows_or_zero(rbias, ne)
    r.moe_gb = cud_rows_or_zero(gbias, nfe)
    r.moe_ub = cud_rows_or_zero(ubias, nfe)
    r.moe_db = cud_rows_or_zero(dbias, dim)
    r.moe_ds = empty(dscale) ? cud_dev_zeroed(256l) : buf_upload(dscale, g_cud.stream)   // the gemma-4 per-expert down scales, [n_moe x ne]; else a zero row the top-k binds and never reads
    r.moe_ident = cud_ramp(CUD_ROUTED_SLOTS)
    r.moe_meta1 = cud_dev_zeroed(CUD_ROUTED_SLOTS * 8l)
    r.moe_meta3 = cud_dev_zeroed(CUD_ROUTED_SLOTS * 8l)
    r.moe_meta2 = cud_dev_zeroed(CUD_ROUTED_SLOTS * 8l)
    let sh = cuda_mem_alloc_host_mapped(16ul)
    if (sh.host != null) {
        r.share_host = sh.host
        r.share_dev = sh.dev
        unsafe {
            var w = reinterpret<uint?>(sh.host)
            for (i in range(4)) {
                w[i] = 0u
            }
        }
    }
    r.moe_w = cud_dev_zeroed(CUD_ROUTED_SLOTS * 4l)
    r.moe_eidx = cud_dev_zeroed(CUD_ROUTED_SLOTS * 4l)
    r.moe_dlog = cud_dev_zeroed(ner * 4l * nb)
    r.moe_xq = cud_dev_zeroed(dim * nb)
    r.moe_xs = cud_dev_zeroed((dim / Q8_BLOCK_ELEMS) * 4l * nb)
    r.egate = cud_dev_zeroed(nb * k * nfe * 4l)
    r.eup = cud_dev_zeroed(nb * k * nfe * 4l)
    r.ehq = cud_dev_zeroed(nb * k * nfe)
    r.ehs = cud_dev_zeroed((nb * k * nfe / Q8_BLOCK_ELEMS) * 4l)
    r.edown = cud_dev_zeroed(nb * k * dim * 4l)
    if (r.experts_host) {
        let hx = cuda_mem_alloc_host_mapped(uint64(dim * 4l * nb))
        let hl = cuda_mem_alloc_host_mapped(uint64(ner * 4l * nb))
        let ha = cuda_mem_alloc_host_mapped(uint64(dim * 4l * nb))
        r.hx_host = hx.host; r.hx_dev = hx.dev
        r.hlog_host = hl.host; r.hlog_dev = hl.dev
        r.hacc_host = ha.host; r.hacc_map = ha.dev
        r.hacc_dev = cud_dev_zeroed(dim * 4l * nb)
        let cm = cuda_mem_alloc_host_mapped(64ul)
        r.cut_mark_host = cm.host; r.cut_mark_dev = cm.dev
        let tf = cuda_mem_alloc_host_mapped(64ul)
        r.tg_flag_host = tf.host; r.tg_flag_dev = tf.dev
        if (r.hx_host == null || r.hlog_host == null || r.hacc_host == null || r.cut_mark_host == null || r.tg_flag_host == null) return cud_decline("the host cut's mapped blocks did not allocate ({cuda_last_error()})")
        var ones <- [for (_i in range64(CUD_ROUTED_SLOTS)); 1.0]
        r.ones = buf_upload(ones, g_cud.stream)
    } else {   // the device routed layers' sum rows, where a host layer's sum would land
        r.hacc_dev = cud_dev_zeroed(dim * 4l * nb)
    }
    return true
}

//! layer `l`'s expert stacks on a built layer (`install_moe_gpu_resident_moe`'s experts seat): expert 0's arena block a stack, the formats, the router slot
def cud_rdec_set_moe_experts(l, router_slot, be1, be3, be2 : int64; fe1, fe3, fe2 : int) {
    return if (g_cud.dry)
    assert(g_crd != null && g_crd.moe, "cud_rdec_set_moe_experts before prepare_moe")
    var r & = unsafe(*g_crd)
    var L & = crd_layer_at(r, l)
    L.moe = true
    L.router_slot = router_slot
    L.wo_ar = false   // the wo epilogue's fused requant keeps no normed row, which the router reads
    if (be1 < 0l) {
        verify(r.experts_host, "cud decode: a routed layer's experts off the device on a driver with no host-experts form")
        L.experts_host = true
        L.fe1 = fe1; L.fe3 = fe3; L.fe2 = fe2
        crd_graphs_drop(r)
        return
    }
    verify(be3 >= 0l && be2 >= 0l, "cud decode: a routed layer's expert stacks placed in part")
    verify(cud_serves_fmt(fe1) && cud_serves_fmt(fe3) && cud_serves_fmt(fe2), "cud decode: an expert stack in a format the driver does not serve reached set_moe_experts - the moe_ok seat admits the arena formats alone")
    L.be1 = be1; L.be3 = be3; L.be2 = be2
    L.fe1 = fe1; L.fe3 = fe3; L.fe2 = fe2
    L.xe_own = L.b1 >= 0l && kq_sb(fe1) != kq_sb(L.f1)
    L.egu = crd_egu_fits(r, fe1, fe3, fe2) && cud_gemv_gu_ensure(fe1) && (!kq_sb(fe2) || cud_gemv_xb_ensure(fe2))
    let knob = r.pf_knob != CUDA_MMQ_UNPINNED ? r.pf_knob : crd_mmq_knob()
    L.moe_mmq = knob != CUDA_MMQ_OFF && g_cud.sm >= FP4_RUNG_SM && fe1 == fe3 && fe3 == fe2 && crd_moe_mmq_fits(fe1, r.dim, r.nfe, r.exps_bias)
    if (L.moe_mmq && r.pf_mmq_rows == 0l && r.pf_nk > 0l) {   // a window already sized: the chain's planes now; else at the window's setup
        crd_pf_moe_mmq_setup(r)
    }
    crd_graphs_drop(r)
}

//! whether a routed layer's gate and up stacks take the fused gate-up stamp at one row: one format with a stamp, the hidden rows
//! whole Q8_0 blocks, a superblock down stack with a stamp that reads them (`cud_gemv_xb_fmt`), and - on a superblock gate and up,
//! whose shell carries no bias rows and no clamped act - neither
[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#moe-gate-up-fused")]
def crd_egu_fits(r : CudRdec; fe1, fe3, fe2 : int) : bool {
    return false if (fe1 != fe3 || !cud_gemv_gu_fmt(fe1) || r.nfe % Q8_BLOCK_ELEMS != 0l || (kq_sb(fe2) && !cud_gemv_xb_fmt(fe2)))
    return !kq_sb(fe1) || (r.dim % KQ_SB_ELEMS == 0l && !r.exps_bias && !r.act_oai)
}

[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
def crd_moe_mmq_fits(fmt : int; dim, nfe : int64; exps_bias : bool) : bool {
    return dim % 64l == 0l && nfe % 64l == 0l if (fmt == int(KqFmt.mx4))
    return dim % 256l == 0l && nfe % 256l == 0l && !exps_bias if (fmt == int(KqFmt.nv4))
    return false
}

//! an attention MoE layer (`install_moe_gpu_resident_moe`'s layer seat); the dense triple is the shared expert's, `b1` < 0 where the layer has none
def cud_rdec_set_moe_layer(l, mir_idx, router_slot, bq, bk, bv, bo, b1, b3, b2, be1, be3, be2 : int64; fq, fk, fv, fo, f1, f3, f2, fe1, fe3, fe2 : int; g : RdecLayerGeom) {
    return if (g_cud.dry)
    assert(g_crd != null && g_crd.moe, "cud_rdec_set_moe_layer before prepare_moe")
    cud_rdec_set_layer(l, mir_idx, bq, bk, bv, bo, b1, b3, b2, fq, fk, fv, fo, f1, f3, f2, g)
    cud_rdec_set_moe_experts(l, router_slot, be1, be3, be2, fe1, fe3, fe2)
    var L & = unsafe(g_crd.layers[l])
    L.moe_g4 = g.moe_g4
    if (g.moe_g4) {   // the routed feed is x under the routed pre norm, never the dense branch's normed row
        verify(b1 >= 0l, "cud decode: a gemma-4 routed layer with no dense triple")
        L.xe_own = true
    }
}

//! the FFN triple's region records and its gate/up fused forms; the down epilogue's fuse waits on its consumer (`crd_layer_fuses`)
def private crd_ffn_regs(var L : CudLayer) {
    let q8 = int(KqFmt.q8)
    L.gate_up_fused = L.f1 == q8 && L.f3 == q8 && !kq_sb(L.f2)
    L.regs_gate = cud_regions([uint(L.b1), 0u])
    L.regs_up = cud_regions([uint(L.b3), 0u])
    L.gu_merged = L.f1 == L.f3 && !L.gate_up_fused
    L.regs_gu = cud_regions([uint(L.b1), 0u, uint(L.b3), 0u])
    L.regs_down = cud_regions([uint(L.b2), 0u])
}

def private crd_head_feed_fmt(L : CudLayer) : int => L.recurrent ? L.fqkv : L.fq

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private crd_storex_head(L : CudLayer) : bool => L.recurrent || crd_head_mixed(L)

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private crd_head_mixed(L : CudLayer) : bool => L.recurrent ? kq_sb(L.fz) != kq_sb(L.fqkv) : (kq_sb(L.fk) != kq_sb(L.fq) || (!L.vfk && kq_sb(L.fv) != kq_sb(L.fq)))

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private crd_gu_mixed(L : CudLayer) : bool => kq_sb(L.f1) != kq_sb(L.f3)

//! the down epilogue requants into the next layer's feed, so it fuses only where that consumer reads Q8_0 and stores no normed row
//! every layer's norm rows, its next feed and the fuses that read them: the last layer's step feeds the classifier and, under the carry,
//! keeps its post-norm rows as floats for the landing
def private crd_layer_fuses(var r : CudRdec) {
    let dim = r.dim
    for (l in range64(r.n_layers)) {
        var L & = unsafe(r.layers[l])
        let last = l + 1l == r.n_layers
        L.n_ffn = norm_off(l, RDEC_NORM_FFN)
        L.n_post_att = norm_off(l, RDEC_NORM_POST_ATT)
        L.n_post_ffn = norm_off(l, RDEC_NORM_POST_FFN)
        L.n_obias = norm_off(l, RDEC_NORM_OBIAS)
        L.n_router = norm_off(l, RDEC_NORM_ROUTER)
        L.n_pre2 = norm_off(l, RDEC_NORM_PRE_FFN2)
        L.n_post_ffn1 = norm_off(l, RDEC_NORM_POST_FFN1)
        L.n_post_ffn2 = norm_off(l, RDEC_NORM_POST_FFN2)
        L.n_next = last ? rdec_norms_final_base(r.n_layers, dim) : norm_off(l + 1l, RDEC_NORM_ATT)
        L.fnext = last ? r.cls_fmt : crd_head_feed_fmt(r.layers[l + 1l])
        L.storex_next = last ? r.carry : crd_storex_head(r.layers[l + 1l])
        L.down_ar = !L.moe && L.f2 == int(KqFmt.q8) && !kq_sb(L.fnext) && !L.storex_next   // a routed layer's residual step is the combine
    }
}

//! the attention and routed-chain knobs said once every layer is set (`cuda_attn_knobs_say`, `cuda_moe_fp4_rows_say`): the
//! layers the decode tile's stamps serve, the flat ones among them, the flat layers at a head of 512 or 256, the FP4 chain's
def private crd_knobs_say(r : CudRdec) {
    var tile = 0l
    var far = 0l
    var wide = 0l
    var fp4 = 0l
    var gu = 0l
    for (L in r.layers) {
        fp4 += L.moe_mmq ? 1l : 0l
        gu += L.egu ? 1l : 0l
        continue if (L.recurrent)
        let flat = L.window == 0l
        let big = L.hs == 512l || L.hs == 256l
        wide += big && flat ? 1l : 0l
        continue if (r.kv_dt != KVDtype.f16 || L.attn_cap != 0.0)
        let served = big || (flat && (L.hs == 128l || L.hs == 64l))
        tile += served ? 1l : 0l
        far += served && flat ? 1l : 0l
    }
    cuda_attn_knobs_say(g_env_vulkan, tile, far, wide, CRD_TILE_SPLIT_MAX)
    cuda_moe_fp4_rows_say(g_env_vulkan, fp4)
    cuda_moe_gu_say(g_env_vulkan, gu)
    crd_env_knobs_say()
}

def cud_rdec_set_cls(cls_block : int64; cls_fmt : int; cap : float; supp : array<int64>) {
    return if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_cls before prepare")
    var r & = unsafe(*g_crd)
    verify(cls_block < 0l || cud_serves_fmt(cls_fmt), "cud decode: a classifier in a format the driver does not serve reached set_cls")   //! -1: an embedding model, no classifier
    r.cls_blk = cls_block
    r.cls_fmt = cls_fmt
    crd_layer_fuses(r)   // every layer's down fuse reads its consumer's feed format, the classifier's known only now
    r.cls_cap = cap
    r.nsupp = long_length(supp)
    if (r.nsupp > 0l) {
        var words <- [for (s in supp); uint(s)]
        r.supp = buf_upload(words, g_cud.stream)
    }
    r.cls_regs = cud_regions([uint(cls_block), 0u])
    if (r.hybrid && r.verify_rows > 1l && r.roll_dev == 0ul) {   // a trunk with no head set: the verify's recurrent planes over the layers now known
        crd_roll_alloc(r)
    }
    crd_graphs_drop(r)
    r.ready = true
    crd_knobs_say(r)
}

//! the one-row command and the ids prefill gather off the table at `emb_block` through `fmt`'s gather leaf (`cud_emb_enc`)
def cud_rdec_set_emb(emb_block : int64; fmt : int; escale : float) : bool {
    return cud_serves_fmt(fmt) if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_emb before prepare")
    return false if (!cud_serves_fmt(fmt))
    var r & = unsafe(*g_crd)
    r.emb_blk = emb_block
    r.emb_fmt = fmt
    r.emb_scale = escale
    crd_graphs_drop(r)
    return true
}

//! whether the commands gather their token rows on the device: a placed table
def private crd_emb_on(r : CudRdec) : bool => r.emb_blk >= 0l

//! RdecSetPleFn: the per-layer-embedding branch's planes at the model's width (after prepare, before the layers): the commands'
//! side rows (a mapped block the host fills, the device's copy), the gate rows, and the file's f32 gate / projection rows where it
//! ships them so; a width that is not a 32-multiple (the gate's feed and the act's requant take 32-blocks) fails the load by name
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def cud_rdec_set_ple(ple : int64; gate_f32 : array<float>; proj_f32 : array<float>) : bool {
    if (ple <= 0l || ple % 32l != 0l) {
        panic("dasLLAMA cuda resident: the per-layer-embedding width {ple} is not a 32-multiple - the CUDA home has no gate feed for it, so the model does not load there")
    }
    return true if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_ple before prepare")
    var r & = unsafe(*g_crd)
    let all = r.n_layers * ple
    let nb = r.nb
    let inb = cuda_mem_alloc_host_mapped(uint64(all * 4l * nb))
    if (inb.host == null) {
        panic("dasLLAMA cuda resident: the per-layer-embedding side rows ({all * 4l * nb} bytes of mapped host memory) were refused - the model does not load on the CUDA home")
    }
    r.ple = ple
    r.ple_all = all
    r.ple_in_host = inb.host
    r.ple_in_dev = inb.dev
    r.ple_dev = cud_dev_zeroed(all * 4l * nb)
    r.pleg = cud_dev_zeroed(ple * 4l * nb)
    r.pleact = cud_dev_zeroed(ple * 4l * nb)
    if (!empty(gate_f32)) {
        r.ple_gf32_bytes = long_length(gate_f32) * 4l
        r.ple_gf32 = cud_dev_zeroed(r.ple_gf32_bytes)
        cuda_memcpy_htod(r.ple_gf32, unsafe(addr<void?>(gate_f32[0])), uint64(r.ple_gf32_bytes), g_cud.stream)
    }
    if (!empty(proj_f32)) {
        r.ple_pf32_bytes = long_length(proj_f32) * 4l
        r.ple_pf32 = cud_dev_zeroed(r.ple_pf32_bytes)
        cuda_memcpy_htod(r.ple_pf32, unsafe(addr<void?>(proj_f32[0])), uint64(r.ple_pf32_bytes), g_cud.stream)
    }
    verify(cud_sync(), "cud decode: the per-layer-embedding f32 rows did not land")
    crd_graphs_drop(r)
    return true
}

//! RdecSetPleLayerFn: layer `l`'s gate [dim x ple] and projection [ple x dim] planes (a block of -1 is the kind's f32 rows)
def cud_rdec_set_ple_layer(l, bgate, bproj : int64; fgate, fproj : int) {
    return if (g_cud.dry)
    assert(g_crd != null && g_crd.ple > 0l, "cud_rdec_set_ple_layer before set_ple")
    var r & = unsafe(*g_crd)
    var L & = unsafe(r.layers[l])
    verify((bgate < 0l || cud_serves_fmt(fgate)) && (bproj < 0l || cud_serves_fmt(fproj)), "cud decode: a per-layer-embedding plane in a format the driver does not serve reached set_ple_layer")
    L.ple = true
    L.bpg = bgate
    L.bpp = bproj
    L.fpg = fgate
    L.fpp = fproj
    cuda_mem_free(L.regs_pg)
    cuda_mem_free(L.regs_pp)
    L.regs_pg = bgate < 0l ? 0ul : cud_regions([uint(bgate), 0u])
    L.regs_pp = bproj < 0l ? 0ul : cud_regions([uint(bproj), 0u])
    L.n_ple_post = norm_off(l, RDEC_NORM_PLE_POST)
    L.ple_fused = (bgate >= 0l && bproj >= 0l && fgate == int(KqFmt.q8) && fproj == int(KqFmt.q8) && r.ple <= 256l && r.ple % Q8_BLOCK_ELEMS == 0l
        && ensure_q8_gemv_pleact_cls())
    crd_graphs_drop(r)
}

//! RdecSetPleProjFn: the pre-step's projection on device - the image's f16 rows `w16` uploaded as they sit - and its norm row:
//! the router GEMV under 1/sqrt(dim) over the commands' rows, the cm2 f16 tile over the same rows at the window where the row
//! width walks the tile's k steps, then the finish (`crd_ple_pre`); true under the mint's dry walk (the live walk seats it)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def cud_rdec_set_ple_proj(w16 : array<uint16>; pnorm : array<float>; all : int64) : bool {
    return true if (g_cud.dry)   //! the mint's walk places nothing for the pre-step: the mapped lane's live walk seats it
    assert(g_crd != null && g_crd.ple > 0l, "cud_rdec_set_ple_proj before set_ple")
    var r & = unsafe(*g_crd)
    let n = long_length(w16)
    if (n != all * r.dim || long_length(pnorm) != r.ple) {
        panic("dasLLAMA cuda resident: the per-layer-embedding projection holds {n} f16 weights and a {long_length(pnorm)}-wide norm, not [{all} x {r.dim}] and [{r.ple}] - the pre-step cannot serve on the CUDA home")
    }
    let hw = ple_proj_hw(r.dim)
    if (!(ensure_ple_finish_cls() && (hw ? ensure_router_gemv_f16_hw_cls() : ensure_router_gemv_f16_cls()))) {
        panic("dasLLAMA cuda resident: the device declined the per-layer-embedding pre-step's classes (the line above) - the pre-step cannot serve on the CUDA home")
    }
    cuda_mem_free(r.ple_wp)
    cuda_mem_free(r.ple_pnorm)
    cuda_mem_free(r.tok_plep)
    r.ple_wp = buf_upload(w16, g_cud.stream)
    r.ple_pnorm = buf_upload(pnorm, g_cud.stream)
    r.tok_plep = cud_dev_zeroed(r.ple_all * 4l * r.nb)
    if (r.pf_np > 0l) {
        cuda_mem_free(r.pf_plep)
        r.pf_plep = cud_dev_zeroed(r.pf_np * r.ple_all * 4l)
    }
    r.ple_tile = r.dim % int64(F16G_BK) == 0l && ensure_f16_gemm_cm2_cls() && ensure_tower_clamp_cvt_cls()
    verify(cud_sync(), "cud decode: the per-layer-embedding projection rows did not land")
    r.ple_gpu = true
    crd_graphs_drop(r)
    to_log(LOG_INFO, "dasLLAMA cuda resident: the per-layer-embedding pre-step's projection runs on the router GEMV over its f16 {hw ? "halfwords" : "pairs"} at the token commands, the window's on {r.ple_tile ? "the cm2 f16 tile over the same rows" : "the router GEMV (the row width is off the tile's k step)"}\n")
    return true
}

//! RdecSetPleTableFn: the per-layer table in the arena: the commands and the ids prefill gather the side rows off it (the table
//! format's gather leaf at the row width layers x ple, scaled by sqrt(ple)) once the projection rides the device too
def cud_rdec_set_ple_table(blk : int64; fmt : int) : bool {
    return cud_serves_fmt(fmt) if (g_cud.dry)
    assert(g_crd != null && g_crd.ple > 0l, "cud_rdec_set_ple_table before set_ple")
    var r & = unsafe(*g_crd)
    return false if (!cud_serves_fmt(fmt))
    r.ple_tbl_blk = blk
    r.ple_tbl_fmt = fmt
    crd_graphs_drop(r)
    return true
}

//! the commands gather the E-series side rows off the rows' ids: the per-layer table, the projection and the token table ride the device
def private crd_side_gather_on(r : CudRdec) : bool => r.ple_tbl_blk >= 0l && r.ple_gpu && crd_emb_on(r)

//! The commands gather the E-series side rows off the rows' ids (a cell's served witness)
def cud_rdec_side_gather_on : bool => g_crd != null && crd_side_gather_on(*g_crd)

//! The commands' rows whose side row the device gathered off the row's token id, in this process (a cell's served witness)
def cud_rdec_side_gathered : int64 => g_crd != null ? g_crd.side_gathered : 0l

//! The windows' host rows whose side row the device gathered off the span's ids, in this process (a cell's served witness)
def cud_rdec_pf_side_gathered : int64 => g_crd != null ? g_crd.pf_side_gathered : 0l

//! The one-row steps whose row the device gathered off the step's token id, in this process (a cell's served witness)
def cud_rdec_token_gathered : int64 => g_crd != null ? g_crd.tok_gathered : 0l

//! The N-row commands' rows whose token row the device gathered off the row's token id, in this process (a cell's served witness)
def cud_rdec_nrow_embed_gathered : int64 => g_crd != null ? g_crd.nrow_emb_gathered : 0l

//! The N-row commands' rows whose side row the device gathered off the row's token id, in this process (a cell's served witness)
def cud_rdec_nrow_side_gathered : int64 => g_crd != null ? g_crd.nrow_side_gathered : 0l

//! The NextN head rows - a draft's, a verify re-warm's - whose embed half the device gathered off the row's token id (a cell's served witness)
def cud_rdec_head_embed_gathered : int64 => g_crd != null ? g_crd.head_emb_gathered : 0l

//! the draft and the verify gather their token rows off the rows' ids: the driver holds the table in its arena
def cud_rdec_token_gather_on : bool => g_crd != null && g_crd.emb_blk >= 0l && !g_crd.hc

//! whether the N-row command over `rows` splits every layer's keys as the one-row command at `pos` does: on this home the split
//! count is the driver's own (`attn_nsplit`) and the unsplit form keys on the position alone, so the two sum the keys in one order
[unused_argument(rows, pos)]
def cud_rdec_rows_split_alike(rows, pos : int64) : bool => true

//! the one-row command's side row as its last step left it - gathered and finished on the device under the projection - read
//! back (a cell's witness of the device pre-step against the CPU's)
[cold_path]
def cud_rdec_ple_side_row : array<float> {
    assert(g_crd != null && g_crd.ple > 0l, "cud_rdec_ple_side_row before set_ple")
    verify(cud_sync(), "cud decode: the side row's read-back waits on a failed stream")
    return <- buf_download(g_crd.ple_dev, int(g_crd.ple_all), type<float>)
}

//! window row `row`'s side row as the last window chain left it - gathered and finished on the device under the projection's
//! window form - read back (a cell's witness of the window's pre-step against the CPU's)
[cold_path]
def cud_rdec_pf_side_row(row : int64) : array<float> {
    assert(g_crd != null && g_crd.ple > 0l && g_crd.pf_np > row, "cud_rdec_pf_side_row before set_ple or a window, or past the window")
    verify(cud_sync(), "cud decode: the window side row's read-back waits on a failed stream")
    return <- buf_download(g_crd.pf_ple + uint64(row * g_crd.ple_all * 4l), int(g_crd.ple_all), type<float>)
}

//! `nrows` rows' side rows off the per-layer table at their ids in `ids` into `side` (an `EMB_ID_HOST` row takes the host's
//! staged row in `xh`), scaled by sqrt(ple)
def private crd_side_gather(r : CudRdec; var s : void?; ids, xh, side : uint64; nrows : int64) {
    let at = g_cud_arenas[r.ple_tbl_fmt]
    cud_emb_enc(r.ple_tbl_fmt, s, at.wq, at.ws, ids, xh, side, nrows, r.ple_all, r.ple_tbl_blk, sqrt(float(r.ple)))
}

//! the pre-step's device half over `nrows` rows: the projection of the embedded rows `x` (a row's stride `dim`) into `plep`
//! under 1/sqrt(dim) - the f16 pairs, or the f16 halfwords of an odd dim - then the finish a (row, layer) slice
//! a workgroup in place on the gathered side rows `side` (`GkPleFinish`: side = (side + pnorm . rms(proj)) / sqrt(2))
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private crd_ple_pre(r : CudRdec; var s : void?; x, plep, side : uint64; nrows : int64) {
    let all = r.ple_all
    let hw = ple_proj_hw(r.dim)
    var pcr = GkRouterArgs(ne = uint(all), dim = uint(r.dim), eps = r.eps, ncols = uint(nrows), yscale = 1.0 / sqrt(float(r.dim)))
    cud_router_enc_cols(true, s, fixed_array(r.ple_wp, x, plep, r.norms), pcr, all, hw)
    var pcf = GkPleFinArgs(ple = uint(r.ple), eps = r.eps)
    enc_ple_finish_cls(s, fixed_array(plep, r.ple_pnorm, side), pcf, r.n_layers * nrows)
}

//! the pre-step's device half over the window's `wlen` rows: the embedded rows as f16 under 1/sqrt(dim) into the cm2 f16 tile
//! against the projection's f16 rows (the Vulkan window's form), the finish after it; the router GEMV off the tile's k step
def private crd_ple_pre_window(r : CudRdec; var s : void?; wlen : int64) {
    if (!r.ple_tile) {
        crd_ple_pre(r, s, r.pf_x, r.pf_plep, r.pf_ple, wlen)
        return
    }
    let dim = r.dim
    let all = r.ple_all
    var pcc = gk_f16_rows_args(uint(wlen * dim), 1.0 / sqrt(float(dim)))
    enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_x, r.pf_xf), pcc, rq_wgs(false, wlen * dim))
    var pcg = F16GemmArgs(n = uint(dim), d = uint(all), rows = uint(wlen), ystride = uint(all))
    enc_f16_gemm_cm2_cls(s, fixed_array(r.ple_wp, r.pf_xf, r.pf_plep), pcg, f16_gemm_cm2_wgs(wlen, all))
    var pcf = GkPleFinArgs(ple = uint(r.ple), eps = r.eps)
    enc_ple_finish_cls(s, fixed_array(r.pf_plep, r.ple_pnorm, r.pf_ple), pcf, r.n_layers * wlen)
}

//! the host's side rows of `nrows` rows (`ple_all` floats a row: the finished rows, or the gathered rows the device finishes)
//! into the commands' mapped block; a command whose rows the device gathers brings none, counted
def private crd_ple_stage(var r : CudRdec; rows : array<float>; nrows : int64; gathered : bool) {
    return if (r.ple <= 0l)
    if (gathered && crd_side_gather_on(r)) {
        r.side_gathered += nrows
        return
    }
    verify(long_length(rows) >= r.ple_all * nrows, "cud decode: the per-layer-embedding side rows are short of the rows")
    let src = unsafe(addr<void?>(rows[0]))
    unsafe(memcpy(r.ple_in_host, src, r.ple_all * 4l * nrows))
}

//! the per-layer-embedding branch after layer `l`'s FFN residual step, over `nrows` rows: the gate GEMV over the residual rows as
//! they are, gelu(gate) x the rows' side slices into the projection's feed, the projection, and the residual step under the branch's
//! post norm into the next head's feed (the FFN step's own next feed is recomputed here)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private crd_ple_block(r : CudRdec; var s : void?; l : int64; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let ple = r.ple
    let nr = uint(nrows)
    if (L.bpg < 0l) {   // the file's f32 gate rows read the residual rows as they are
        var pcg = gk_ple_gate_args(ple, dim, l, nr)
        cud_router_enc_cols(false, s, fixed_array(r.ple_gf32, r.x, r.pleg, r.norms), pcg, ple)
    } else {
        crd_rq_rows(s, L.fpg, r.x, r.xq, r.xs, dim * nrows)
        crd_gemv(s, L.fpg, L.regs_pg, r.xq, r.xs, r.pleg, dim, ple, 0u, 1l, nr, uint(ple))
    }
    if (L.bpp < 0l) {   // the act as floats, the f32 projection rows over them
        var pcf = gk_ple_act_f32_args(ple, l, r.ple_all, nr)
        enc_ple_act_f32_cls(s, fixed_array(r.pleg, r.ple_dev, r.pleact), pcf, (ple * nrows + 255l) / 256l)
        var pcp = gk_ple_proj_args(ple, dim, l, nr)
        cud_router_enc_cols(false, s, fixed_array(r.ple_pf32, r.pleact, r.ffnout, r.norms), pcp, dim)
    } elif (L.ple_fused) {   // the act, its requant and the proj GEMV in one dispatch, the columns in tiles of eight
        let a = g_cud_arenas[L.fpp]
        var pcf = gk_ple_fused_args(ple, dim, L.bpp, l, r.ple_all, nr)
        each_col_tile(pcf, nr, GEMV_COL_TILE) $ {
            enc_q8_gemv_pleact_cls(s, fixed_array(a.wq, a.ws, r.pleg, r.ple_dev, r.ffnout), pcf, (dim + 7l) / 8l)
        }
    } else {
        let kqp = kq_sb(L.fpp)
        var pca = gk_ple_act_args(ple, l, r.ple_all, nr)
        pca.nblk = uint(ple * nrows / kq_unit(kqp))
        cud_actrq_enc(s, fixed_array(r.pleg, r.ple_dev, r.hq, r.hs_), kqp, pca, ple * nrows)
        crd_gemv(s, L.fpp, L.regs_pp, r.hq, r.hs_, r.ffnout, ple, dim, 0u, 1l, nr, uint(dim))
    }
    var pcn = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(L.n_next), eps = r.eps, ascale = L.out_scale, pre_on = 1u, pwoff = uint(L.n_ple_post))
    crd_ar_rq(r, s, L.fnext, r.ffnout, pcn, nrows, L.storex_next)
}

//! the window's per-layer-embedding branch over `wlen` rows after layer `l`'s FFN residual step: the residual rows as the gate's f16
//! feed, the gate GEMM, the act with the rows' side slices into the projection's f16 feed, the projection into the FFN out rows
def private crd_window_ple(r : CudRdec; var s : void?; l : int64; var L : CudLayer; wlen : int64) {
    let dim = r.dim
    let ple = r.ple
    var pcc = gk_f16_rows_args(uint(wlen * dim))
    enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_x, r.pf_xf), pcc, rq_wgs(false, wlen * dim))
    let woff = uint(l * ple * dim)
    if (L.bpg < 0l) {
        var pcg = DnBaArgs(npos = uint(wlen), dim = uint(dim), nvh = uint(ple / 2l), woff = woff, xstride = uint(dim), obase_b = 0u, obase_g = uint(ple / 2l), ostride = uint(ple))
        enc_dn_ba_cls(s, fixed_array(r.ple_gf32, r.pf_xf, r.pf_pleg), pcg, dn_ba_wgs(wlen, ple / 2l))
    } else {
        crd_gemm(L.sch[SCH_PG], L.fpg, L.bpg, g_cud_arenas[L.fpg], r.pf_xf, r.pf_pleg, dim, ple, wlen)
    }
    var pca = ActArgs(nelem = uint(wlen * ple), act = ACT_GELU, nblk = uint(wlen * ple / kq_unit(false)), elem0 = 0u,
        ubase = uint(l * ple), ustride = uint(r.ple_all), ulen = uint(ple))
    enc_actf16_cls(s, fixed_array(r.pf_pleg, r.pf_ple, r.pf_hf), pca, rq_wgs(false, wlen * ple))
    if (L.bpp < 0l) {
        var pcp = DnBaArgs(npos = uint(wlen), dim = uint(ple), nvh = uint(dim / 2l), woff = woff, xstride = uint(ple), obase_b = 0u, obase_g = uint(dim / 2l), ostride = uint(dim))
        enc_dn_ba_cls(s, fixed_array(r.ple_pf32, r.pf_hf, r.pf_ffnout), pcp, dn_ba_wgs(wlen, dim / 2l))
    } else {
        crd_gemm(L.sch[SCH_PP], L.fpp, L.bpp, g_cud_arenas[L.fpp], r.pf_hf, r.pf_ffnout, ple, dim, wlen)
    }
}

//! `npos` rows gathered off the table the driver holds (`ids` their ids, `xh` the host's staged rows an `EMB_ID_HOST` row takes) into `y`
def private crd_emb_gather(r : CudRdec; var s : void?; ids, xh, y : uint64; npos : int64; escale : float) {
    let ae = g_cud_arenas[r.emb_fmt]
    cud_emb_enc(r.emb_fmt, s, ae.wq, ae.ws, ids, xh, y, npos, r.dim, r.emb_blk, escale)
}

def private crd_dn_smalls_put(smalls : uint64; float_off : int64; src : float const?; n : int64) {
    cuda_memcpy_htod(smalls + uint64(float_off * 4l), unsafe(reinterpret<void?>(src)), uint64(n * 4l), g_cud.stream)
}

//! slot `st`'s first state element in its layer's buffer, the unit the scans' `region_state_base` counts in
def private crd_dn_state_base(r : CudRdec; st : CudDnSlot) : uint => uint(st.state_byte_off / rdec_dn_state_elem_bytes(r.dn_state_f16))

//! `bytes` of device state at `dev` - a slot's, or a checkpoint row's copy of one - into the host floats at `dst`; halves
//! land in the staging row and widen once the copy lands, so the read is synchronous under them
def private crd_dn_state_down(var r : CudRdec; var dst : void?; dev : uint64; bytes : int64) {
    if (!r.dn_state_f16) {
        cuda_memcpy_dtoh(dst, dev, uint64(bytes), g_cud.stream)
        return
    }
    cuda_memcpy_dtoh(unsafe(addr<void?>(r.dn_half_stage[0])), dev, uint64(bytes), g_cud.stream)
    verify(cud_sync(), "cud decode: a half-float state read did not land - its halves widen into the host rows as soon as it returns")
    unsafe {
        cvt_f16_to_f32(reinterpret<float?>(dst), addr(r.dn_half_stage[0]), bytes / 2l)
    }
}

//! the host floats at `src` into `bytes` of a slot's device state at `dev`; halves narrow through the staging row, which the
//! next upload reuses, so the write is synchronous under them
def private crd_dn_state_up(var r : CudRdec; dev : uint64; src : float const?; bytes : int64) {
    if (!r.dn_state_f16) {
        cuda_memcpy_htod(dev, unsafe(reinterpret<void?>(src)), uint64(bytes), g_cud.stream)
        return
    }
    cvt_f32_to_f16(unsafe(addr(r.dn_half_stage[0])), src, bytes / 2l)
    cuda_memcpy_htod(dev, unsafe(addr<void?>(r.dn_half_stage[0])), uint64(bytes), g_cud.stream)
    verify(cud_sync(), "cud decode: a half-float state upload did not land - the staging row it reads is the next upload's")
}

//! a recurrent (deltanet) layer: the beta/alpha planes, or under the f32 arm its rows at `ba_off` of `cud_rdec_upload_dn_ba`'s; a session's state arrives through `cud_rdec_dn_own`
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def cud_rdec_set_dn_layer(l, bqkv, bz, bout, bbeta, balpha, b1, b3, b2, ba_off : int64; fqkv, fz, fout, fbeta, falpha, f1, f3, f2 : int;
                          convw : float const?; wnormp : float const?; ap : float const?; dtp : float const?) {
    return if (g_cud.dry)
    assert(g_crd != null && g_crd.hybrid, "cud_rdec_set_dn_layer before a hybrid prepare")
    var r & = unsafe(*g_crd)
    var L & = unsafe(r.layers[l])
    L.recurrent = true
    L.hid = r.hidden   // a recurrent layer's dense triple takes the model's width
    L.out_scale = 1.0
    L.bqkv = bqkv; L.bz = bz; L.bout = bout; L.bbeta = bbeta; L.balpha = balpha
    L.fqkv = fqkv; L.fz = fz; L.fout = fout; L.fbeta = fbeta; L.falpha = falpha
    L.b1 = b1; L.b3 = b3; L.b2 = b2
    L.f1 = f1; L.f3 = f3; L.f2 = f2
    L.ba_off = ba_off
    verify(b1 >= 0l, "cud decode: a recurrent layer with no dense triple - a recurrent routed layer with no shared expert brings no dense triple to set_dn_layer")
    verify(cud_serves_fmt(fqkv) && cud_serves_fmt(fz) && cud_serves_fmt(fout) && cud_serves_fmt(f1) && cud_serves_fmt(f3) && cud_serves_fmt(f2)
        && (r.dn_ba_f32 || (cud_serves_fmt(fbeta) && cud_serves_fmt(falpha))),
        "cud decode: a plane in a format the driver does not serve reached set_dn_layer - the place seat admits the arena formats alone")
    L.regs_dnqkv = cud_regions([uint(bqkv), 0u])
    L.regs_dnz = cud_regions([uint(bz), 0u])
    L.dnqkvz_merged = fqkv == fz && r.dn_cd % r.dn_di == 0l   // one GEMV over the qkv plane in di-row pieces and the z plane lands [qkv | z] whole
    if (L.dnqkvz_merged) {
        let piece_blocks = uint(kq_blocks_for(r.dim, r.dn_di, fqkv))
        let npieces = r.dn_cd / r.dn_di
        var pairs : array<uint>
        pairs |> reserve(2l * npieces + 2l)
        for (p in range64(npieces)) {
            pairs |> push(uint(bqkv) + uint(p) * piece_blocks)
            pairs |> push(0u)
        }
        pairs |> push(uint(bz))
        pairs |> push(0u)
        L.nreg_dnqkvz = long_length(pairs) / 2l
        L.regs_dnqkvz = cud_regions(pairs)
    }
    L.regs_dnout = cud_regions([uint(bout), 0u])
    if (!r.dn_ba_f32) {
        L.regs_dnbeta = cud_regions([uint(bbeta), 0u])
        L.regs_dnalpha = cud_regions([uint(balpha), 0u])
    }
    crd_ffn_regs(L)
    for (h in range64(r.dn_nvh)) {
        r.dn_decay_grows ||= unsafe(ap[h]) > 0.0
    }
    if (r.dn_state_f16 && r.dn_decay_grows) {
        panic("cud decode: a recurrent state of half floats under a head whose decay passes 1 (layer {l}, a positive `a`) - its state outgrows a half float's range, and a load keeps such a model at f32 or refuses it by name ahead of this seat")
    }
    let nslot = r.regions
    let state_bytes = r.dn_nvh * r.dn_ds * r.dn_ds * rdec_dn_state_elem_bytes(r.dn_state_f16)
    let ring_elems = r.dn_cd * (r.dn_dconv - 1l)
    let smalls_bytes = (dn_sm_hist(r.dn_w) + nslot * 2l * ring_elems + DN_SM_SLACK) * 4l
    let state_dev = cud_dev_zeroed(state_bytes * nslot)
    let smalls_dev = cud_dev_zeroed(smalls_bytes)
    if (state_dev == 0ul || smalls_dev == 0ul) {
        panic("cud decode: a recurrent layer's state slots found no room on the device ({cuda_last_error()})")
    }
    L.dn |> reserve(nslot)
    L.dn |> resize(nslot)
    for (s in range64(nslot)) {
        L.dn[s] = CudDnSlot(state_dev = state_dev, smalls_dev = smalls_dev, slot_state_bytes = state_bytes, ring_image_bytes = ring_elems * 4l,
                            smalls_bytes = smalls_bytes, state_byte_off = s * state_bytes, hist_float_off = dn_sm_hist(r.dn_w) + s * 2l * ring_elems)
    }
    crd_dn_smalls_put(smalls_dev, dn_sm_taps(r.dn_w), convw, r.dn_cd * r.dn_dconv)
    crd_dn_smalls_put(smalls_dev, dn_sm_wnorm(r.dn_w), wnormp, r.dn_ds)
    crd_dn_smalls_put(smalls_dev, dn_sm_a(r.dn_w), ap, r.dn_nvh)
    crd_dn_smalls_put(smalls_dev, dn_sm_dt(r.dn_w), dtp, r.dn_nvh)
    crd_graphs_drop(r)
}

//! every recurrent layer's f32 rows in layer order, a layer's `[beta (nvh x dim) ; alpha (nvh x dim)]` at its `ba_off`
def cud_rdec_upload_dn_ba(rows : array<float>) {
    return if (g_cud.dry)
    assert(g_crd != null && g_crd.hybrid, "cud_rdec_upload_dn_ba before a hybrid prepare")
    cuda_mem_free(g_crd.dn_ba)
    g_crd.dn_ba = buf_upload(rows, g_cud.stream)
}

def private crd_dn_flush_down(st : CudDnSlot) {
    unsafe {
        crd_dn_state_down(*g_crd, reinterpret<void?>(st.own.state_addr), st.state_dev + uint64(st.state_byte_off), st.slot_state_bytes)
        cuda_memcpy_dtoh(reinterpret<void?>(st.own.hist_addr), st.smalls_dev + uint64(st.hist_float_off * 4l + int64(st.own.parity) * st.ring_image_bytes),
            uint64(st.ring_image_bytes), g_cud.stream)
    }
    verify(cud_sync(), "cud decode: a deltanet state flush did not land - the caller reads the host state as soon as this returns")
}

def private crd_dn_drop_slot(var st : CudDnSlot) {
    dn_slot_drop(st.own)
}

def private crd_dn_send_home(var st : CudDnSlot) {
    if (dn_slot_writes_back(st.own)) {
        crd_dn_flush_down(st)
    }
    crd_dn_drop_slot(st)
}

def private crd_dn_zero_slot(st : CudDnSlot; par : int) {
    cuda_memset_d8(st.state_dev + uint64(st.state_byte_off), 0u8, uint64(st.slot_state_bytes), g_cud.stream)
    cuda_memset_d8(st.smalls_dev + uint64(st.hist_float_off * 4l + int64(par) * st.ring_image_bytes), 0u8, uint64(st.ring_image_bytes), g_cud.stream)
}

def private crd_dn_state_upload(var st : CudDnSlot; stp : float const?; histp : float const?; cur_par : int) {
    crd_dn_state_up(*g_crd, st.state_dev + uint64(st.state_byte_off), stp, st.slot_state_bytes)
    cuda_memcpy_htod(st.smalls_dev + uint64(st.hist_float_off * 4l + int64(cur_par) * st.ring_image_bytes), unsafe(reinterpret<void?>(histp)),
        uint64(st.ring_image_bytes), g_cud.stream)
    dn_slot_bind(st.own, stp, histp, cur_par, false)
}

//! bind layer `l`'s slot in the selected region to the calling session's state (`stp`) and conv history (`histp`) before a token
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def cud_rdec_dn_own(l : int64; stp : float?; histp : float?) {
    cud_bind()
    var L & = unsafe(g_crd.layers[l])
    let slot = g_crd.region
    var st & = unsafe(L.dn[slot])
    return if (dn_slot_holds(st.own, stp))
    dn_require_host_copy(l, histp)
    crd_state_settle()   // another session's state takes the slot: a chained step on the old owner's is discarded first
    if (dn_slot_writes_back(st.own)) {
        crd_dn_flush_down(st)
    }
    crd_dn_state_upload(st, stp, histp, g_crd.dn_parity[slot])
}

//! layer `l`'s slot in the selected region zeroed where it stands and bound to the session `stp` / `histp` name
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def cud_rdec_dn_own_zero(l : int64; stp : float?; histp : float?) {
    cud_bind()
    let slot = g_crd.region
    var st & = unsafe(g_crd.layers[l].dn[slot])
    crd_state_settle()
    crd_dn_send_home(st)
    let par = g_crd.dn_parity[slot]
    crd_dn_zero_slot(st, par)
    dn_slot_bind(st.own, stp, histp, par, false)
}

//! After a resident prefill, hand recurrent layer `l`'s device slot to the session `stp` / `histp` name (valid, dirty, bound)
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def cud_rdec_prefill_dn_own(l : int64; stp : float?; histp : float?) {
    crd_state_settle()
    var L & = unsafe(g_crd.layers[l])
    var st & = unsafe(L.dn[g_crd.region])
    dn_slot_bind(st.own, stp, histp, g_crd.dn_parity[g_crd.region], true)
}

//! Sync layer `l`'s device state back into the calling session's buffers where the device holds the newer copy
[unused_argument(histp)]
def cud_dn_step_flush(l : int64; var stp : float?; var histp : float?) {
    cud_bind()
    return if (g_crd == null || !g_crd.hybrid || l >= long_length(g_crd.layers) || !g_crd.layers[l].recurrent)
    crd_dn_commit(*g_crd)
    var L & = unsafe(g_crd.layers[l])
    for (st in L.dn) {
        if (dn_slot_holds(st.own, stp)) {
            crd_dn_send_home(st)
        }
    }
}

//! the slots `drop` names dropped, unwritten
def private crd_dn_drop_slots(drop : block<(st : CudDnSlot) : bool>) {
    return if (g_crd == null || !g_crd.hybrid)
    for (L in g_crd.layers) {
        continue if (!L.recurrent)
        for (st in L.dn) {
            if (invoke(drop, st)) {
                crd_dn_drop_slot(st)
            }
        }
    }
}

//! every device copy dropped: the engine rebuilt or zeroed its host copies
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def cud_dn_step_invalidate {
    cud_bind()
    if (g_crd != null) {   // the slots drop: the last verify's records have no state to reach
        g_crd.dn_pend = 0l
    }
    crd_dn_drop_slots() $(_st : CudDnSlot) : bool {
        return true
    }
}

//! the copies one session's state owns dropped, unwritten: the session reset that state, or it is dying
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner")]
def cud_dn_step_release(state_lo : uint64; state_hi : uint64) {
    if (g_crd != null && (g_crd.dn_pend > 0l || g_crd_commit_busy)) {   // the records land before a slot of theirs can go: a dropped slot's state is the host's
        cud_bind()
        crd_dn_commit(*g_crd)
    }
    crd_dn_drop_slots() $(st : CudDnSlot) : bool {
        return dn_slot_in(st.own, state_lo, state_hi)
    }
}

def private crd_dn_advance(var r : CudRdec; region : int64) {
    r.dn_parity[region] = 1 - r.dn_parity[region]
    for (L in r.layers) {
        if (L.recurrent) {
            dn_slot_advance(L.dn[region].own, r.dn_parity[region])
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def private crd_dn_begin(var r : CudRdec; segs : array<RdecPfSeg>) {
    for (sg in segs) {
        if (sg.pos0 == 0l) {
            for (L in r.layers) {
                continue if (!L.recurrent || !L.dn[sg.region].own.valid)
                crd_dn_send_home(L.dn[sg.region])
            }
            r.dn_parity[sg.region] = 0
        }
        r.pf_dn_cur[sg.region] = r.dn_parity[sg.region]
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def private crd_dn_zero_fresh(r : CudRdec; wsegs : array<RdecPfSeg>) {
    for (ws in wsegs) {
        continue if (ws.pos0 != 0l)
        for (L in r.layers) {
            continue if (!L.recurrent)
            crd_dn_zero_slot(L.dn[ws.region], 0)
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def private crd_dn_window_done(var r : CudRdec; wsegs : array<RdecPfSeg>) {
    for (ws in wsegs) {
        r.pf_dn_cur[ws.region] = 1 - r.pf_dn_cur[ws.region]
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def private crd_dn_end(var r : CudRdec; segs : array<RdecPfSeg>) {
    for (sg in segs) {
        r.dn_parity[sg.region] = r.pf_dn_cur[sg.region]
    }
}

def private norm_off(l, kind : int64) : int64 => rdec_norm_off(l, kind, g_crd.dim)

def private ar_wgs(rows : int64) : int64 => ar_epilogue_wgs(rows, g_cud.rows_per_wg)

//! the mapped out block's host side at word `word`
def private crd_out_host(r : CudRdec; word : int64) : void? {
    unsafe {
        return reinterpret<void?>(reinterpret<uint8?>(r.out_host) + word * 4l)
    }
}

//! `words` words of device `src` landed at word `word` of the mapped out block over the copy engine (a kernel writing the mapped
//! block lands a vocabulary row in 90 us, the engine in a fifth of it)
def private crd_land(var s : void?; r : CudRdec; src : uint64; word, words : int64) {
    cuda_memcpy_dtoh(crd_out_host(r, word), src, uint64(words * 4l), s)
}

//! the one-launch mixer's stall mark landed at `dst`, the stall word of the out block or of a landing slot, where the driver
//! armed the mixer: the kernel sets the mark and never clears it, so the word carries every stall since the arm
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-hc-mix-one")]
def private crd_land_stall(s : void?; r : CudRdec; var dst : void?) {
    if (r.hcmo_grid > 0l) {
        cuda_memcpy_dtoh(dst, r.hcmo_cnt + uint64(HC_MIX_ONE_STALL * 4), 4ul, s)
    }
}

let private CRD_ROWS_MMA_MIN = 5l   //! the token rows from which a leaf format's site takes the rows tensor leaf: a leaf's time holds from one row to sixteen, and the N-column GEMV is ahead to four

var private g_crd_rows_mma_min : table<int; int64>   //! a format's pinned knee (`set_cuda_rows_mma_min`); a format with none takes `CRD_ROWS_MMA_MIN`

def private crd_rows_mma_min(fmt : int) : int64 => g_crd_rows_mma_min?[fmt] ?? CRD_ROWS_MMA_MIN

//! the knee `set_cuda_rows_mma_min` holds for format `fmt`: the token rows its sites take the rows tensor leaf from
def cuda_rows_mma_min(fmt : int) : int64 => crd_rows_mma_min(fmt)

//! The token rows from which a site of the token, batched and verify commands takes the rows tensor leaf (0 = never, the
//! N-column GEMV at every count) - every format's sites, or under `fmt` that format's alone; the captured graphs go, so the
//! next step re-records
def set_cuda_rows_mma_min(rows : int64; fmt : int = -1) {
    for (f in range(KQ_FMT_COUNT)) {
        if (fmt < 0 || fmt == f) {
            g_crd_rows_mma_min |> insert(f, rows)
        }
    }
    if (g_crd != null && g_crd.ready) {
        crd_chain_settle()
        crd_graphs_drop(*g_crd)
    }
}

var private g_crd_rows_cols32 = -1l   //! the leaf's thirty-two-column tiles pinned on (1) or off (0); -1 = `DASLLAMA_CUDA_ALT`'s bit 30

//! the pin `set_cuda_rows_mma_cols32` holds: 1, 0, or -1 for the `cuda_alt` bit's answer
def cuda_rows_mma_cols32 : int64 => g_crd_rows_cols32

//! Pins a site of more than sixteen token rows onto the rows tensor leaf's thirty-two-column tiles (1) or onto a pass every
//! sixteen columns (0); -1 hands the choice back to `DASLLAMA_CUDA_ALT`'s bit 30. The captured graphs go, so the next step
//! re-records
def set_cuda_rows_mma_cols32(pin : int64) {
    g_crd_rows_cols32 = pin
    if (g_crd != null && g_crd.ready) {
        crd_chain_settle()
        crd_graphs_drop(*g_crd)
    }
}

def private crd_rows_cols32 : bool => g_crd_rows_cols32 < 0l ? cud_alt(CUD_ALT_ROWS_MMA32) : g_crd_rows_cols32 != 0l

//! The pricing rail: a launch of a kernel whose census name holds one of the comma-separated `frags` is dropped, so a run
//! with and without a kernel class prices it; the output is garbage, and empty restores every launch. The decode driver's
//! captured graphs go, so its next step re-records; a drafter's or a tower's captured command keeps the list it has
def set_cuda_kernel_skip(frags : string) {
    cud_kernel_skip_set(frags)
    if (g_crd != null && g_crd.ready) {
        crd_chain_settle()
        crd_graphs_drop(*g_crd)
    }
}

let private CRD_ROWS_MMA_REGIONS = 16l   //! the regions a leaf site holds: a merged q/k/v plane's (ten on gpt-oss); every region reads the dispatch's one feed

[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA_ROWS.md#cuda-rows-leaf")]
def private crd_rows_mma_takes(fmt : int; n, nreg : int64; ncols : uint) : bool {
    let knee = crd_rows_mma_min(fmt)
    return false if (!cud_rows_mma_stamped(fmt) || knee <= 0l || int64(ncols) < knee || int64(ncols) > CRD_NB || nreg > CRD_ROWS_MMA_REGIONS)
    let q8 = cud_rows_mma_q8_feed(fmt)
    let unit = q8 ? Q8_BLOCK_ELEMS : KQ_SB_ELEMS   // a Q8_0 row is whole 32-blocks, a superblock format's whole superblocks
    let floor = crd_rows_mma_floor(q8, cud_alt(CUD_ALT_ROWS_MMA_NARROW))
    return false if (n % unit != 0l || n < floor || g_crd == null || g_crd.mmf_q == 0ul || n > g_crd.mmf_n)
    return cud_rows_mma_ensure(fmt)
}

var private g_crd_relay : tuple<xq : uint64; xs : uint64; n : int64; ncols : uint; q8 : bool; serial : int64>   //! the rows the leaf's feed holds, and the launch serial right after the launch that last wrote or read it

//! the launch just taken wrote the leaf's feed of the rows (xq, xs): it stands for the leaf sites that follow with no launch between
def private crd_feed_stands(xq, xs : uint64; n : int64; ncols : uint; q8 : bool) {
    g_crd_relay = (xq = xq, xs = xs, n = n, ncols = ncols, q8 = q8, serial = cud_launch_serial())
}

//! a decode GEMV over the plane at the region records `regs` in format `fmt`: `nreg` regions of `d` rows against the
//! `n`-wide feed (xq, xs) into y from `ybase`; `ncols` activation rows past one through the N-column leaf, their y rows
//! `ystride` apart
def private crd_gemv(var s : void?; fmt : int; regs, xq, xs, y : uint64; n, d : int64; ybase : uint; nreg : int64 = 1l; ncols : uint = 1u; ystride : uint = 0u) {
    let a = g_cud_arenas[fmt]
    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = ybase, ncols = ncols, ystride = ystride)
    cud_rows_gemv(s, fmt, a.wq, a.ws, regs, xq, xs, y, pc)
}

//! a decode GEMV of format `fmt` over the planes (wq, ws) at the region records `regs`: the rows tensor leaf where the site
//! takes it (`crd_rows_mma_takes`) - the feed re-laid in the product's lane order, one weight pass - else the format's GEMV,
//! its N-column leaf past one row. The token chain's sites and the block drafter's pass both encode through here
def cud_rows_gemv(var s : void?; fmt : int; wq, ws, regs, xq, xs, y : uint64; var pc : GemvArgs) {
    let n = int64(pc.n)
    let ncols = pc.ncols
    let rows = int64(pc.nreg) * int64(pc.d)
    if (crd_rows_mma_takes(fmt, n, int64(pc.nreg), ncols)) {
        let r & = unsafe(*g_crd)
        let q8 = cud_rows_mma_q8_feed(fmt)
        // the leaf's feed stands where the last launch was a leaf over these same rows: sites that share a feed (a head's
        // planes, gate and up) re-lay it once - any other kernel between two sites may have rewritten the rows
        let stands = (g_crd_relay.serial == cud_launch_serial() && g_crd_relay.xq == xq && g_crd_relay.xs == xs && g_crd_relay.n == n
            && g_crd_relay.ncols == ncols && g_crd_relay.q8 == q8)
        let cols32 = ncols > 16u && crd_rows_cols32() && cud_rows_mma_ensure32(fmt)
        cud_rows_mma_tiles_enc(fmt, s, wq, ws, regs, xq, xs, y, fixed_array(r.mmf_q, r.mmf_s, r.mmf_m), pc, !stands, cols32)
        crd_feed_stands(xq, xs, n, ncols, q8)
        return
    }
    cud_gemv_enc(fmt, s, fixed_array(wq, ws, regs, xq, xs, y), pc, rows)
}

//! the residual step x += add under the next norm into the feed of a plane in format `fmt`, a row a workgroup over `rows`
//! rows: Q8_0 blocks in one dispatch, Q8_K superblocks for a K-quant consumer - fused at one row, the step's normed rows
//! then their requant past it (the fused Q8_K form quantizes one row)
def private crd_ar_rq(r : CudRdec; var s : void?; fmt : int; add : uint64; var pc : GkAddRmsArgs; rows : int64; storex : bool = false) {
    var bufs = fixed_array(r.x, add, r.norms, r.xq, r.xs)
    if (storex && rows == 1l) {   // the normed row stored as floats beside the quants: a recurrent head's beta/alpha rows read it, the carry lands it
        if (kq_sb(fmt)) {
            enc_cls_ar_rqkx(s, fixed_array(r.x, add, r.norms, r.xq, r.xs, r.xb), pc, rows)
        } else {
            enc_cls_ar_rqx(s, fixed_array(r.x, add, r.norms, r.xq, r.xs, r.xb), pc, rows)
        }
    } elif (storex || (kq_sb(fmt) && rows > 1l)) {   // the rows' normed floats, then their requant: the fused forms quantize one row
        enc_cls_ar(s, fixed_array(r.x, add, r.norms, r.xb), pc, rows)
        crd_rq_rows(s, fmt, r.xb, r.xq, r.xs, r.dim * rows, rows)
    } elif (!kq_sb(fmt)) {
        if (rows > 1l && crd_rows_mma_takes(fmt, r.dim, 1l, uint(rows)) && ensure_cls_ar_rq_feed_b()) {   // the fused step writes the next site's feed beside its Q8_0 rows
            enc_cls_ar_rq_feed_b(s, fixed_array(r.x, add, r.norms, r.xq, r.mmf_q, r.mmf_s, r.mmf_m, r.xs), pc, rows)
            crd_feed_stands(r.xq, r.xs, r.dim, uint(rows), true)
        } else {
            enc_cls_ar_rq_b(s, bufs, pc, rows)
        }
    } else {
        enc_cls_ar_rqk(s, bufs, pc, rows)
    }
}

def private crd_attn_rqk(L : CudLayer) : uint => da_rqk_pick(g_crd.kv_dt == KVDtype.tq4, L.fo, L.hs)

//! the attention stamps' gate flag: off over a tq4 mirror, where the un-rotation gates (the Vulkan home's `rd_attn_gated`)
[arch(at = "../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-kv-tq4-basis")]
def private crd_attn_gated(r : CudRdec) : bool => r.q_gated && r.kv_dt != KVDtype.tq4

//! the bias plane the rope passes bind: the rows under `has_bias`, else the placeholder the kernels never read (`hasb` 0)
def private crd_bias_plane(r : CudRdec) : uint64 => r.has_bias ? r.bias : r.dummy

def private crd_hasb(r : CudRdec) : uint => r.has_bias ? 1u : 0u

def private crd_wo_ar_args(r : CudRdec; L : CudLayer) : GkAddRmsArgs =>
    GkAddRmsArgs(dim = uint(r.dim), add_on = 1u, woff = uint(L.n_ffn), eps = r.eps, ascale = 1.0,
        pre_on = L.pre_post ? 1u : 0u, pwoff = uint(L.n_post_att),
        abias_on = r.has_obias ? 1u : 0u, aboff = uint(L.n_obias))

def private crd_topk_args(r : CudRdec; L : CudLayer) : GkTopKArgs {
    let dim = uint(r.dim)
    let nfe = uint(r.nfe)
    var pct = gk_topk_routing(r.ne, r.k, r.norm_topk, r.wscale, r.ner, r.router_bias, uint(L.router_slot * r.ne),
        L.moe_g4 ? uint(L.router_slot * r.ne) : GK_NO_DSCALE)
    pct.base1 = uint(L.be1); pct.stride1 = nfe * dim / uint(kq_unit(L.fe1))
    pct.base3 = uint(L.be3); pct.stride3 = nfe * dim / uint(kq_unit(L.fe3))
    pct.base2 = uint(L.be2); pct.stride2 = nfe * dim / uint(kq_unit(L.fe2))
    pct.xnb2 = nfe / uint(kq_unit(L.fe2)); pct.xnb1 = dim / uint(kq_unit(L.fe1))
    return pct
}

def private crd_moe_act(r : CudRdec; var s : void?; L : CudLayer; gate, up, outq, outs : uint64; slot_elems : int64) {
    let dkq = kq_sb(L.fe2) && !crd_egu_on(L)   // a layer whose one-row step fuses gate and up feeds its down stack Q8_0 blocks at every row count
    var pca = ActArgs(nelem = uint(slot_elems), act = act_code(r.act_oai, r.is_gelu), nblk = uint(slot_elems / kq_unit(dkq)),
        bias_on = r.exps_bias ? 1u : 0u, gboff = uint(L.router_slot * r.ne * r.nfe), brow = uint(r.nfe))
    if (r.exps_bias) {   // the picks' gate and up bias rows join before the activation (`ActRqBT`), the slots' experts the top-k wrote
        if (dkq) {
            enc_q8k_actrq_b_cls(s, fixed_array(gate, up, outq, outs, r.moe_gb, r.moe_ub, r.moe_eidx), pca, rq_wgs(true, slot_elems))
        } else {
            enc_q8_actrq_b_cls(s, fixed_array(gate, up, outq, outs, r.moe_gb, r.moe_ub, r.moe_eidx), pca, rq_wgs(false, slot_elems))
        }
    } else {
        cud_actrq_enc(s, fixed_array(gate, up, outq, outs), dkq, pca, slot_elems)
    }
}

def private crd_comb_args(r : CudRdec; L : CudLayer) : GkAddRmsArgs =>
    GkAddRmsArgs(dim = uint(r.dim), add_on = L.b1 >= 0l ? 1u : 0u, woff = uint(L.n_next), eps = r.eps, ascale = L.out_scale,
        slots = uint(r.k), lstride = uint(r.ner), gated = r.sh_gated && L.b1 >= 0l ? 1u : 0u,
        pre_on = L.pre_post ? 1u : 0u, pwoff = uint(L.n_post_ffn),
        dbias_on = r.exps_bias ? 1u : 0u, dboff = uint(L.router_slot * r.ne * r.dim))

//! an rms of x under the norm row at `woff`, no add, no scale: the gemma-4 routed feed's norm (the routed pre norm; the experts' own
//! requant or the window's gather reads it) and the window router's input (the router scale row, a weightless rms)
def private crd_rms_args(r : CudRdec; woff : int64) : GkAddRmsArgs =>
    GkAddRmsArgs(dim = uint(r.dim), add_on = 0u, woff = uint(woff), eps = r.eps, ascale = 1.0)

//! the gemma-4 combine's push block (`GkMoeCombG4`): the routed sum and the dense row each under its post norm, their sum under the
//! post-FFN norm, the next norm out; a host layer's sum is the one routed row of weight one
def private crd_g4_comb_args(r : CudRdec; L : CudLayer) : GkMoeCombArgs =>
    GkMoeCombArgs(n = uint(r.dim), k = L.experts_host ? 1u : uint(r.k), eps = r.eps, ascale = L.out_scale, presummed = 0u,
        rpost_off = uint(L.n_post_ffn2), dpost_off = uint(L.n_post_ffn1), spost_off = uint(L.n_post_ffn), nwoff = uint(L.n_next))

//! the router GEMV over the rows' logits: the stored normed rows, or (the gemma-4 form) x under its own rms and the router scale row
def private crd_router_rows(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let nr = uint(nrows)
    var pcr = GkRouterArgs(ne = uint(r.ner), dim = uint(r.dim), woff = uint(L.router_slot * r.ner * r.dim), obase = 0u, ncols = nr,
        norm_on = L.moe_g4 ? 1u : 0u, nwoff = uint(L.n_router), eps = r.eps)
    cud_router_half_enc_cols(s, fixed_array(r.router, L.moe_g4 ? r.x : r.xb, r.moe_dlog, r.norms), pcr, r.ner)
}

//! the gemma-4 routed feed into `xb`: x under the routed pre norm, the rows the experts' requant, the gather or the host reads
def private crd_g4_feed(r : CudRdec; var s : void?; L : CudLayer; x, ffnout, xb : uint64; nrows : int64) {
    var pcn = crd_rms_args(r, L.n_pre2)
    enc_cls_ar(s, fixed_array(x, ffnout, r.norms, xb), pcn, nrows)
}

let private CRD_FORK_SIDE = 0   //! the side stream every fork of a command branches onto: the home's first

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-shared-side")]
def private crd_fork_mark(var s : void?) {
    cud_fork_mark(s)
}

//! the side stream branched off the fork last marked on the command's stream
def private crd_fork_side : void? {
    cud_fork_branch(CRD_FORK_SIDE)
    return g_cud.side.streams[CRD_FORK_SIDE]
}

def private crd_fork_join(var s : void?) {
    cud_fork_join(s, CRD_FORK_SIDE)
}

def private crd_shared_tail(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    return if (L.b1 < 0l)
    crd_ffn_hidden(r, s, L, nrows)
    crd_gemv(s, L.f2, L.regs_down, r.hq, r.hs_, r.ffnout, L.hid, r.dim, 0u, 1l, uint(nrows), uint(r.dim))
}

//! a host layer's cut; a gemma-4 layer's routed feed into xb reads the shared tail's row, so there the tail runs ahead of the router
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private crd_host_cut(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    if (L.moe_g4) {
        crd_shared_tail(r, s, L, nrows)
        crd_g4_feed(r, s, L, r.x, r.ffnout, r.xb, nrows)
    }
    let dev = r.tg_rec_dev && nrows == 1l
    if (dev) {   // the layer's ring row, settled a step ahead: the offers landing meanwhile leave its experts in place
        cud_words(s, r.rtbl_map + uint64(r.tg_rec_l * r.ne * 12l), r.rtbl_dev, r.ne * 3l)
    }
    crd_router_rows(r, s, L, nrows)
    if (dev) {
        let H & = unsafe(r.hot[r.tg_rec_l])
        var pct = crd_topk_args(r, L)
        pct.xnb1 = uint(H.xnb1)
        pct.xnb2 = uint(H.xnb2)
        enc_topk_ring_cls(s, fixed_array(r.moe_dlog, r.hot_meta1_dev, r.hot_meta3_dev, r.hot_meta2_dev, r.hot_w_dev, r.moe_ds, r.moe_rb, r.moe_eidx, r.rtbl_dev, r.dpick_dev), pct, nrows)
        cud_words_mark(s, r.xb, r.hx_dev, dim * nrows, r.dpick_dev, r.dpick_map, r.k * 3l, r.cut_mark_dev, 0, r.cut_mark_val)
    } else {
        cud_words(s, r.xb, r.hx_dev, dim * nrows)
        cud_words(s, r.moe_dlog, r.hlog_dev, r.ner * nrows)
        cud_mark(s, r.cut_mark_dev, 0, r.cut_mark_val)
    }
    if (!L.moe_g4) {
        crd_shared_tail(r, s, L, nrows)
    }
}

//! the hit chain's mapped block in words: the three stacks' region records (a pair a routed slot), then the slots' weights
let private CRD_HOT_IN_M3 = CUD_ROUTED_SLOTS * 2l
let private CRD_HOT_IN_M2 = CUD_ROUTED_SLOTS * 4l
let private CRD_HOT_IN_W = CUD_ROUTED_SLOTS * 6l
let private CRD_HOT_IN_WORDS = CUD_ROUTED_SLOTS * 7l

//! the host's routed sums of layer `l` copied off the mapped block into `hacc_dev`, the pool's hit rows added under their
//! weights (copied off the mapped block as well) where the layer has one
def private crd_host_sums_up(r : CudRdec; var s : void?; l, nrows : int64) {
    if (r.tg_rec_dev) {
        cud_wait_words(s, r.tg_flag_dev, r.cut_mark_dev, 0, r.cut_mark_val - 1u, 1, r.hacc_map, r.hacc_dev, r.dim * nrows)
    } else {
        cud_words(s, r.hacc_map, r.hacc_dev, r.dim * nrows)
    }
    if (l < long_length(r.hot) && r.hot[l].on) {
        if (!r.tg_rec_dev) {   // the device's own select wrote the weights
            cud_words(s, r.hot_in_map + uint64(CRD_HOT_IN_W * 4l), r.hot_w_dev, nrows * r.k)
        }
        var pcc = GkMoeCombArgs(n = uint(r.dim), k = uint(r.k), r0 = 1u, r1 = uint(nrows * r.k) + 1u)
        enc_combine_cls(s, fixed_array(r.hacc_dev, r.hot_ident1, r.hot_w_dev, r.edown), pcc, nrows)
    }
}

//! the next segment's opening on the host's sums: the sums up, the pool's hit rows added under their weights where the layer has one,
//! then the layer's residual step over the sum as its one routed row of weight one beside the shared expert's row at its gate, and the
//! next head's feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private crd_host_resume(r : CudRdec; var s : void?; L : CudLayer; l, nrows : int64) {
    let dim = r.dim
    crd_host_sums_up(r, s, l, nrows)
    if (L.moe_g4) {
        var pcg = crd_g4_comb_args(r, L)
        enc_cls_ar_comb_g4(s, fixed_array(r.x, r.moe_ident, r.ones, r.hacc_dev, r.ffnout, r.norms, r.xb), pcg, nrows)
    } else {
        var pc14 = crd_comb_args(r, L)
        pc14.slots = 1u
        pc14.dbias_on = 0u   // the host summed the bias rows
        enc_cls_ar_comb(s, fixed_array(r.x, r.ffnout, r.norms, r.xb, r.moe_ident, r.ones, r.hacc_dev, r.moe_dlog, r.moe_db, r.moe_eidx), pc14, nrows)
    }
    crd_rq_rows(s, L.fnext, r.xb, r.xq, r.xs, dim * nrows)
}

//! -1: the environment's word (DASLLAMA_CUDA_MOE_GU)
var private g_crd_moe_gu = -1l

//! The one-row routed step's fused gate-up stamp on (1) or off (0) over the environment's word, -1 the environment's again;
//! the captured commands go, the next step records the asked form
def set_cuda_moe_gu(on : int64) {
    return if (g_crd_moe_gu == on)
    crd_chain_settle()
    g_crd_moe_gu = on
    if (g_crd != null) {
        crd_graphs_drop(*g_crd)
    }
}

//! the routed gate and up form asked: the pin, else the environment's word
def private crd_moe_gu_mode() : int64 => g_crd_moe_gu >= 0l ? g_crd_moe_gu : g_env_vulkan.cuda_moe_gu

//! whether layer `L`'s routed step runs on the fused gate-up stamp: its stacks take the stamp (`crd_egu_fits`) and the knob asks it
def private crd_egu_on(L : CudLayer) : bool => L.egu && crd_moe_gu_mode() == CUDA_MOE_GU_FUSED

//! -1: the environment's word (DASLLAMA_CUDA_MOE_FP4_ROWS), itself -1 for the driver's rule (`crd_moe_form`), which reads the experts the last step of the width touched
var private g_crd_moe_fp4_rows = -1l

//! The rows from which the N-row step's routed sites take the window's FP4 expert chain on a layer whose stacks ride it
//! (0 = never, -1 = the driver's rule); the captured commands go, the next step records the asked form
def set_cuda_moe_fp4_rows(rows : int64) {
    return if (g_crd_moe_fp4_rows == rows)
    crd_chain_settle()
    g_crd_moe_fp4_rows = rows
    if (g_crd != null) {
        crd_graphs_drop(*g_crd)
    }
}

var private g_crd_moe_tile_rows = -1l

//! The rows from which the N-row step's routed sites take the window's f16-fed expert tiles on a layer whose stacks ride
//! no FP4 chain (0 = never, -1 = the driver's rule); the captured commands go, the next step records the asked form
def set_cuda_moe_tile_rows(rows : int64) {
    return if (g_crd_moe_tile_rows == rows)
    crd_chain_settle()
    g_crd_moe_tile_rows = rows
    if (g_crd != null) {
        crd_graphs_drop(*g_crd)
    }
}

//! A chain's break-even against a GEMV a pick, in the step's slots: the chain wins where slots >= a + b x d, `d` the distinct
//! experts the picks touch, `b` a bucket's work in a pick's GEMVs, `a` the chain's fixed work a layer (the schedule, the gather,
//! the feed) in the same unit - which grows as the stacks shrink (a pick's GEMV is cheaper, the fixed launches are not): `a`
//! at a stack of `w` elements, scaled by (w / stack) ^ g under it. Measured on an RTX PRO 4500 (tok/s, chain against picks):
//! the FP4 chain on gpt-oss-20b (2880 x 2880) - 4 experts over 16 slots 583 / 521 and over 8 slots 300 / 405, 14 over 32
//! 521 / 533, 20 over 48 731 / 602 - and on the 35B NVFP4 (512 x 2048) - 8 over 64 790 / 873, 8 over 96 1082 / 1003, 69 over
//! 128 824 / 978; the f16 tiles on gemma-4-26B (704 x 2816) - 8 over 64 660 / 725, 8 over 96 954 / 859, 27 over 128 740 / 881
//! - and on the 35B Q4_K_M (512 x 2048) - 8 over 96 920 / 1000, 8 over 128 1142 / 1151
struct private CrdWideCost {
    a : float
    b : float
    w : float
    g : float
}

let private CRD_WIDE_FP4 = CrdWideCost(a = 4.0, b = 2.0, w = 8294400.0, g = 1.34)
let private CRD_WIDE_TILE = CrdWideCost(a = 20.0, b = 6.0, w = 1982464.0, g = 2.2)

//! a knob's answer for `nrows` rows of a chain whose break-even is `cost`: its row count where a caller named one, else the
//! rule over the experts `d` the last step of this width touched (every slot its own expert where none was counted)
def private crd_wide_ask(knee, nrows, slots, d, stack : int64; cost : CrdWideCost) : bool {
    return knee > 0l && nrows >= knee if (knee >= 0l)
    let a = cost.a * pow(max(1.0, cost.w / float(max(stack, 1l))), cost.g)
    return nrows > 1l && float(slots) >= a + cost.b * float(d)
}

//! the routed sites' form for the command of `nrows` rows about to run: the count the last wide step landed speaks for a
//! step of the same slots, and with none every slot counts as its own expert (capped at the experts there are)
def private crd_moe_form(var r : CudRdec; nrows : int64) {
    r.wide_fp4 = false
    r.wide_tile = false
    return if (r.ne <= 0l || nrows <= 1l || r.share_host == null)
    let slots = nrows * r.k
    var d = min(slots, r.ne)
    unsafe {
        let w = reinterpret<uint?>(r.share_host)
        if (int64(w[1]) == slots) {
            d = int64(w[0])
        }
    }
    r.wide_fp4 = crd_wide_ask(g_crd_moe_fp4_rows >= 0l ? g_crd_moe_fp4_rows : g_env_vulkan.cuda_moe_fp4_rows, nrows, slots, d, r.nfe * r.dim, CRD_WIDE_FP4)
    r.wide_tile = crd_wide_ask(g_crd_moe_tile_rows, nrows, slots, d, r.nfe * r.dim, CRD_WIDE_TILE)
}

//! a routed layer's `nrows` rows take the window's expert chain - the FP4 one where its stacks ride it, else the f16-fed
//! tiles - where the command's form asks it (`crd_moe_form`) and the window's planes hold its slots
def private crd_moe_wide(r : CudRdec; L : CudLayer; nrows : int64) : bool
    => nrows > 1l && (L.moe_mmq ? r.wide_fp4 : r.wide_tile) && (L.moe_mmq ? r.pf_mmq_rows : r.pf_nk) >= nrows * r.k

//! the last counted step's expert sharing and the routed geometry it reads against: the distinct experts of the probe layer's
//! picks, their slots, the form the last command took, and the experts, picks a row, expert width and row width
def cud_rdec_moe_share : tuple<distinct : int64; slots : int64; wide : bool; ne : int64; k : int64; nfe : int64; dim : int64> {
    return (distinct = 0l, slots = 0l, wide = false, ne = 0l, k = 0l, nfe = 0l, dim = 0l) if (g_crd == null || g_crd.share_host == null)
    let r & = unsafe(*g_crd)
    unsafe {
        let w = reinterpret<uint?>(r.share_host)
        return (distinct = int64(w[0]), slots = int64(w[1]), wide = r.wide_fp4 || r.wide_tile, ne = r.ne, k = r.k, nfe = r.nfe, dim = r.dim)
    }
}

//! the routed tail's expert sites on the window's expert chain (`crd_window_moe`'s pieces over the step's own rows): the
//! picks scheduled into expert buckets, the normed rows gathered a bucket row - re-fed as the stacks' FP4 rows, or as the
//! f16 tiles' halves - the gate and up tiles, the activation, the down tiles, then the step's combine reading a slot's
//! bucket row through the schedule's inverse map - an expert's rows leave memory once for every row that picked it, on the
//! tensor cores
def private crd_moe_tail_sched(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let nfe = r.nfe
    let k = r.k
    let nk = nrows * k
    let bounds = crd_moe_bounds(r, nk)
    let map_m_gu = MOE_SCHED_MAP_OFF + bounds.gu
    let map_m_dn = MOE_SCHED_MAP_OFF + bounds.dn
    var pcs = gk_sched_args(nk, r.ne, nfe, dim, 128u, false, bounds, L.be1, L.be3, L.be2, L.fe1, L.fe3, L.fe2)
    cud_moe_sched_enc(r.ne, s, fixed_array(r.moe_eidx, r.pf_minv, r.pf_msch1, r.pf_msch3, r.pf_msch2, r.pf_bex), pcs)
    var mdn = r.pf_mmdn
    if (L.moe_mmq) {
        var pcgp = GatherArgs(n = uint(dim), k = uint(k), r0 = 0u, r1 = uint(nk))
        enc_moe_gather_f32_cls(s, fixed_array(r.xb, r.pf_minv, r.pf_mxf), pcgp, nk)
        let nv4 = L.fe1 == int(KqFmt.nv4)
        var pcx = Fp4RowsArgs(k = uint(dim), inbase = 0u)
        var xin = fixed_array(r.pf_mxf, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs)
        if (nv4) {
            enc_fp4_rows(s, xin, pcx, nk + TILE_READ_SLACK)
        } else {
            enc_mx4_rows(s, xin, pcx, nk + TILE_READ_SLACK)
        }
        crd_moe_mmq(s, L.fe1, r.pf_msch1, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs, r.pf_mmy1, dim, nfe)
        crd_moe_mmq(s, L.fe3, r.pf_msch3, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs, r.pf_mmy2, dim, nfe)
        var pch = Fp4RowsArgs(k = uint(nfe), inbase = 0u, act = act_code(r.act_oai, r.is_gelu), gboff = uint(L.router_slot * r.ne * nfe))
        var hin = fixed_array(r.pf_mmy1, r.pf_mmy2, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs)
        if (nv4) {
            enc_fp4_actrows(s, hin, pch, nk)
        } elif (r.exps_bias) {
            enc_mx4_actrows_b(s, fixed_array(r.pf_mmy1, r.pf_mmy2, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs, r.moe_gb, r.moe_ub, r.pf_bex), pch, nk)
        } else {
            enc_mx4_actrows(s, hin, pch, nk)
        }
        crd_moe_mmq(s, L.fe2, r.pf_msch2, MOE_SCHED_MAP_OFF, map_m_dn, bounds.dn, bounds.mdn, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs, r.pf_mmdn, nfe, dim)
    } else {   // the f16-fed tiles: the bucket rows as halves, each stack's m and s pieces, the activation into the down feed
        var pcgt = GatherArgs(n = uint(dim), k = uint(k), r0 = 0u, r1 = uint(nk))
        enc_moe_gather_f16_cls(s, fixed_array(r.xb, r.pf_minv, r.pf_mxg), pcgt, nk)
        crd_moe_tiles(s, L.fe1, r.pf_msch1, r.pf_mxg, r.pf_my1, dim, nfe, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu)
        crd_moe_tiles(s, L.fe3, r.pf_msch3, r.pf_mxg, r.pf_my2, dim, nfe, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu)
        var pca = ActArgs(nelem = uint(nk * nfe), act = act_code(r.act_oai, r.is_gelu), nblk = uint(nk * nfe / kq_unit(false)), elem0 = 0u,
            bias_on = r.exps_bias ? 1u : 0u, gboff = uint(L.router_slot * r.ne * nfe), brow = uint(nfe))
        if (r.exps_bias) {
            enc_actf16_b_cls(s, fixed_array(r.pf_my1, r.pf_my2, r.pf_mhf, r.moe_gb, r.moe_ub, r.pf_bex), pca, rq_wgs(false, nk * nfe))
        } else {
            enc_actf16_cls(s, fixed_array(r.pf_my1, r.pf_my2, r.pf_mhf), pca, rq_wgs(false, nk * nfe))
        }
        crd_moe_tiles(s, L.fe2, r.pf_msch2, r.pf_mhf, r.pf_mdn, nfe, dim, MOE_SCHED_MAP_OFF, map_m_dn, bounds.dn, bounds.mdn)
        mdn = r.pf_mdn
    }
    if (L.moe_g4) {
        var pcg = crd_g4_comb_args(r, L)
        enc_cls_ar_comb_g4(s, fixed_array(r.x, r.pf_minv, r.moe_w, mdn, r.ffnout, r.norms, r.xb), pcg, nrows)
    } else {
        var pc14 = crd_comb_args(r, L)
        enc_cls_ar_comb(s, fixed_array(r.x, r.ffnout, r.norms, r.xb, r.pf_minv, r.moe_w, mdn, r.moe_dlog, r.moe_db, r.moe_eidx), pc14, nrows)
    }
    crd_rq_rows(s, L.fnext, r.xb, r.xq, r.xs, dim * nrows)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#resident-moe-token")]
def private crd_moe_tail(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let nr = uint(nrows)
    if (L.b1 >= 0l) {
        crd_ffn_hidden(r, s, L, nrows)
        crd_gemv(s, L.f2, L.regs_down, r.hq, r.hs_, r.ffnout, L.hid, dim, 0u, 1l, nr, uint(dim))
    }
    if (L.moe_g4) {
        crd_g4_feed(r, s, L, r.x, r.ffnout, r.xb, nrows)
    }
    let feed = crd_moe_picks(r, s, L, nrows)
    if (crd_moe_wide(r, L, nrows)) {
        crd_moe_tail_sched(r, s, L, nrows)
        return
    }
    crd_moe_slot_rows(r, s, L, nrows, feed.xq, feed.xs)
    if (L.moe_g4) {
        var pcg = crd_g4_comb_args(r, L)
        enc_cls_ar_comb_g4(s, fixed_array(r.x, r.moe_ident, r.moe_w, r.edown, r.ffnout, r.norms, r.xb), pcg, nrows)
    } else {
        var pc14 = crd_comb_args(r, L)
        enc_cls_ar_comb(s, fixed_array(r.x, r.ffnout, r.norms, r.xb, r.moe_ident, r.moe_w, r.edown, r.moe_dlog, r.moe_db, r.moe_eidx), pc14, nrows)
    }
    crd_rq_rows(s, L.fnext, r.xb, r.xq, r.xs, dim * nrows)
}

//! a routed layer's picks over `nrows` rows on the device; returns the feed the picked experts read (their own where their
//! activation class is not the stored normed row's)
def private crd_moe_picks(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) : tuple<xq : uint64; xs : uint64> {
    let k = r.k
    var xq = r.xq
    var xs = r.xs
    if (L.xe_own) {
        crd_rq_rows(s, L.fe1, r.xb, r.moe_xq, r.moe_xs, r.dim * nrows)
        xq = r.moe_xq
        xs = r.moe_xs
    }
    crd_router_rows(r, s, L, nrows)
    var pct = crd_topk_args(r, L)
    cud_topk_n_enc(r.ne, s, fixed_array(r.moe_dlog, r.moe_meta1, r.moe_meta3, r.moe_meta2, r.moe_w, r.moe_ds, r.moe_rb, r.moe_eidx), pct, nrows)
    if (nrows > 1l && L.router_slot == r.n_moe / 2l && r.share_dev != 0ul && k * nrows <= int64(MOE_SHARE_SLOTS) && ensure_moe_share_cls()) {
        var pcsh = MoeShareArgs(nslots = uint(k * nrows))   // the middle routed layer speaks for the step: how far its rows share experts
        enc_moe_share_cls(s, fixed_array(r.moe_eidx, r.share_dev), pcsh, 1l)
    }
    return (xq = xq, xs = xs)
}

//! the picked experts' rows of `nrows` rows off the feed (xq, xs): each slot's gate and up dots, the activation, the down rows
//! into `edown`, a row a slot
def private crd_moe_slot_rows(r : CudRdec; var s : void?; L : CudLayer; nrows : int64; xq, xs : uint64) {
    let dim = r.dim
    let nfe = r.nfe
    let k = r.k
    let fused_rows = kq_sb(L.fe1) && cud_alt(CUD_ALT_EGU_ROWS)   // a superblock stamp reads a slot's feed off its region record and carries no bias rows: every row's slots ride one launch
    if (crd_egu_on(L) && (nrows == 1l || fused_rows)) {   // the gate and up dots, the act and its requant in one dispatch, a workgroup an activated Q8_0 block
        let a = g_cud_arenas[L.fe1]
        var pcg = GemvArgs(n = uint(dim), d = uint(nfe), nreg = uint(k * nrows), ybase = 0u, lanes_per_row = gemv_lanes_per_row(L.fe1, dim),
            act = act_code(r.act_oai, r.is_gelu), bias_on = r.exps_bias ? 1u : 0u, gboff = uint(L.router_slot * r.ne * nfe))
        cud_gemv_gu_enc(L.fe1, s, fixed_array(a.wq, a.ws, r.moe_meta1, xq, xs, r.egate, r.moe_meta3, r.moe_gb, r.moe_ub, r.moe_eidx, r.ehq, r.ehs), pcg, k * nrows * nfe / Q8_BLOCK_ELEMS)
    } else {
        crd_gemv(s, L.fe1, r.moe_meta1, xq, xs, r.egate, dim, nfe, 0u, k * nrows)
        crd_gemv(s, L.fe3, r.moe_meta3, xq, xs, r.eup, dim, nfe, 0u, k * nrows)
        crd_moe_act(r, s, L, r.egate, r.eup, r.ehq, r.ehs, k * nfe * nrows)
    }
    if (crd_egu_on(L) && kq_sb(L.fe2)) {   // the layer's hidden rows are Q8_0 blocks, the fused step's and the N-row act's alike: a superblock down stack reads them through its own stamp, a scale a block, so a row reads the same at any row count
        let ad = g_cud_arenas[L.fe2]
        var pcd = GemvArgs(n = uint(nfe), d = uint(dim), nreg = uint(k * nrows), ybase = 0u)
        cud_gemv_xb_enc(L.fe2, s, fixed_array(ad.wq, ad.ws, r.moe_meta2, r.ehq, r.ehs, r.edown), pcd, k * nrows * dim)
    } else {
        crd_gemv(s, L.fe2, r.moe_meta2, r.ehq, r.ehs, r.edown, nfe, dim, 0u, k * nrows)
    }
}

//! a device routed layer's block on the hyper-connection chain (the Vulkan home's `rd_encode_hc_routed`), over the FFN-mixed
//! rows: the picks and the picked experts' rows on the device, every row's k slot rows under their weights into the routed sum's
//! rows - the rows a host layer's sum lands in, which the FFN seam's scatter reads - or left to that scatter where it sums the
//! slots itself (`scatter_sums_slots`, `crd_hc_scatter_slots`) - then the shared expert's dense tail into ffnout
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-shared-side")]
def private crd_hc_routed(r : CudRdec; var s : void?; L : CudLayer; nrows : int64; scatter_sums_slots : bool = false) {
    verify(!L.moe_g4 && nrows * r.k <= CUD_ROUTED_SLOTS, "cud decode: the hyper-connection chain's device routed block serves a plain routed layer's rows within the routed slots")
    if (L.b1 < 0l) {   // no shared expert fed the stored normed row: the experts' feed is the first
        crd_rq_rows(s, L.fe1, r.xb, r.xq, r.xs, r.dim * nrows)
    }
    let beside = L.b1 >= 0l && !crd_gu_mixed(L) && cud_alt(CUD_ALT_SHARED_SIDE)
    if (beside) {
        crd_fork_mark(s)
        var side = crd_fork_side()
        crd_shared_tail(r, side, L, nrows)
    }
    let feed = crd_moe_picks(r, s, L, nrows)
    crd_moe_slot_rows(r, s, L, nrows, feed.xq, feed.xs)
    if (!scatter_sums_slots) {
        var pcc = GkMoeCombArgs(n = uint(r.dim), k = uint(r.k), r0 = 0u, r1 = uint(nrows * r.k))
        if (cud_alt(CUD_ALT_COMBINE_WIDE)) {
            enc_combine_wide_cls(s, fixed_array(r.hacc_dev, r.moe_ident, r.moe_w, r.edown), pcc, nrows)
        } else {
            enc_combine_cls(s, fixed_array(r.hacc_dev, r.moe_ident, r.moe_w, r.edown), pcc, nrows)
        }
    }
    if (beside) {
        crd_fork_join(s)
    } else {
        crd_shared_tail(r, s, L, nrows)
    }
}

//! a layer's dense gate, up and act over `nrows` rows into the hidden feed (hq, hs): the FFN's front, and the shared expert's
def private crd_ffn_hidden(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let act = L.gelu ? ACT_GELU : ACT_SILU
    let nr = uint(nrows)
    if (L.gate_up_fused && !crd_rows_mma_takes(L.f1, dim, 1l, nr)) {   // the fused pair below the leaf's rows: at them the gate and the up each take the leaf over one feed
        let a1 = g_cud_arenas[L.f1]
        var pcgu = GuNArgs(n = uint(dim), d = uint(L.hid), gblk = uint(L.b1), ublk = uint(L.b3), act = act, ncols = nr)
        cud_gu_n_enc(s, fixed_array(a1.wq, a1.ws, a1.wq, a1.ws, r.xq, r.xs, r.hq, r.hs_), pcgu, L.hid / 32l)
    } else {
        let merged = L.gu_merged && nrows == 1l
        var up = r.up
        if (merged) {
            crd_gemv(s, L.f1, L.regs_gu, r.xq, r.xs, r.gate, dim, L.hid, 0u, 2l)
            up = r.gate
        } else {
            crd_gemv(s, L.f1, L.regs_gate, r.xq, r.xs, r.gate, dim, L.hid, 0u, 1l, nr, uint(L.hid))
            if (crd_gu_mixed(L)) {
                crd_rq_rows(s, L.f3, r.xb, r.xq, r.xs, dim * nrows)
            }
            crd_gemv(s, L.f3, L.regs_up, r.xq, r.xs, r.up, dim, L.hid, 0u, 1l, nr, uint(L.hid))
        }
        let kq2 = kq_sb(L.f2)
        var pca2 = ActArgs(nelem = uint(L.hid * nrows), act = act, nblk = uint(L.hid * nrows / kq_unit(kq2)), elem0 = 0u, ubase = merged ? uint(L.hid) : 0u)
        if (!merged && crd_rows_mma_takes(L.f2, L.hid, 1l, nr) && (kq2 ? ensure_q8k_actrq_feed_cls() : ensure_q8_actrq_feed_cls())) {   // the act's launch writes the down site's feed
            pca2.feed_units = uint(L.hid / kq_unit(kq2))
            if (kq2) {
                enc_q8k_actrq_feed_cls(s, fixed_array(r.gate, up, r.hq, r.hs_, r.mmf_q, r.mmf_s, r.mmf_m), pca2, rq_wgs(true, L.hid * nrows))
            } else {
                enc_q8_actrq_feed_cls(s, fixed_array(r.gate, up, r.hq, r.hs_, r.mmf_q, r.mmf_s, r.mmf_m), pca2, rq_wgs(false, L.hid * nrows))
            }
            crd_feed_stands(r.hq, r.hs_, L.hid, nr, !kq2)
        } else {
            cud_actrq_enc(s, fixed_array(r.gate, up, r.hq, r.hs_), kq2, pca2, L.hid * nrows)
        }
    }
}

def private crd_ffn_feed_fmt(L : CudLayer) : int => L.moe && L.b1 < 0l ? L.fe1 : L.f1

[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private crd_ffn_storex(L : CudLayer) : bool => L.moe || crd_gu_mixed(L)

//! the down epilogue fuses at one row alone: a last-workgroup epilogue would serialize the rows
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def private crd_ffn(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let nr = uint(nrows)
    crd_ffn_hidden(r, s, L, nrows)
    if (L.down_ar && nrows == 1l) {
        let a2 = g_cud_arenas[L.f2]
        var pcda = GemvArArgs(n = uint(L.hid), d = uint(dim), wblk = uint(L.b2), xblk = 0u, add_on = 1u,
            woff = uint(L.n_next), pwoff = uint(L.n_post_ffn), pre_on = L.pre_post ? 1u : 0u,
            no_norm = 0u, eps = r.eps, ascale = L.ple ? 1.0 : L.out_scale)   // a PLE layer's out scale rides the branch's step after it
        enc_q8_gemv_ar_cls(s, fixed_array(a2.wq, a2.ws, r.hq, r.hs_, r.xb2, r.x, r.norms, r.xq, r.xs, r.ar_cnt), pcda, ar_wgs(dim))
    } else {
        crd_gemv(s, L.f2, L.regs_down, r.hq, r.hs_, r.ffnout, L.hid, dim, 0u, 1l, nr, uint(dim))
        var pc14 = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(L.n_next), eps = r.eps, ascale = L.ple ? 1.0 : L.out_scale,
            pre_on = L.pre_post ? 1u : 0u, pwoff = uint(L.n_post_ffn))
        crd_ar_rq(r, s, L.fnext, r.ffnout, pc14, nrows, L.storex_next)
    }
}

def private crd_q_plane(r : CudRdec) : uint64 => r.q_gated ? r.q : r.proj

//! ungated, q sits at the front of the [q | k | v] projection row
def private crd_tok_q_row_stride(r : CudRdec; L : CudLayer) : int64 => r.q_gated ? 2l * L.qd : L.qd + 2l * L.kvd

//! `pf_q` is a plane of its own on either model
def private crd_pf_q_row_stride(r : CudRdec; L : CudLayer) : int64 => r.q_gated ? 2l * L.qd : L.qd

def private crd_q_head_stride(r : CudRdec; L : CudLayer) : int64 => r.q_gated ? 2l * L.hs : L.hs

def private crd_qkn_rope_args(r : CudRdec; l : int64; L : CudLayer; layerbase, nkh, kvrow, qrow, ring : int64) : GkQknRopeArgs {
    let qkbase = rdec_norms_qk_base(r.n_layers, r.dim)   // nolint:LINT021 — the norm row offsets multiply 64-bit before the arg-field narrow
    return GkQknRopeArgs(qd = uint(L.qd), kvd = uint(L.kvd), hs = uint(L.hs), half = uint(L.rot / 2l), neox = r.neox ? 1u : 0u,
        nh = uint(r.n_heads), layerbase = uint(layerbase),
        qwoff = uint(qkbase + l * 2l * r.head_size), kwoff = uint(qkbase + (l * 2l + 1l) * r.head_size),
        eps = r.eps, qstride = uint(crd_q_head_stride(r, L)), boff = uint(L.boff), hasb = crd_hasb(r), cbase = uint(L.cbase), vfk = L.vfk ? 1u : 0u, vnorm = L.vnorm ? 1u : 0u,
        rowwg = uint(r.n_heads + nkh), kvrow = uint(kvrow), qrow = uint(qrow), cosrow = uint(r.cos_elems), ring = uint(ring))
}

//! the rows' rope on q and k, and k and v into the mirror at each row's position and region (the row's token block); under a
//! block codec the rope stages the floats (row i of the staged planes, addressed through the staged token blocks) and the
//! codec's store quantizes them into the mirror; a q/k-normed model's rows take the fused pass instead
//! `tok` the rows' token blocks (the trunk's, or the head's a position below); `kv_only` ropes and stores the k heads alone - the
//! head re-warm's store-only pass, whose q rows nothing reads
def private crd_token_kv(r : CudRdec; var s : void?; l : int64; L : CudLayer; kmir, vmir : uint64; kvrow, nrows : int64; tok : uint64; kv_only : bool = false) {
    let qd = L.qd
    let kvd = L.kvd
    let hs = L.hs
    let kvq = kv_block_codec(r.kv_dt)
    let qplane = crd_q_plane(r)
    let qrow = crd_tok_q_row_stride(r, L)
    let nqh = kv_only ? 0l : r.n_heads
    if (r.qk_norm) {
        let nkh = L.kv_shared ? 0l : kvd / hs
        var pcf = crd_qkn_rope_args(r, l, L, kvq ? 0l : L.mir_base, nkh, kvrow, qrow, kvq ? 0l : L.ring)
        pcf.nh = uint(nqh)
        pcf.rowwg = uint(nqh + nkh)
        var qbufs = fixed_array(qplane, r.proj, kvq ? r.kst : kmir, kvq ? r.vst : vmir, r.cos, r.norms, kvq ? r.stage_tok : tok, crd_bias_plane(r), r.proj)
        if (r.kv_dt == KVDtype.f16) {
            enc_qkn_rope_f16_cls(s, qbufs, pcf, (nqh + nkh) * nrows)
        } else {
            enc_qkn_rope_cls(s, qbufs, pcf, (nqh + nkh) * nrows)
        }
    } else {
        let qpairs = kv_only ? 0l : qd / 2l
        let npairs = qpairs + kvd / 2l
        var pcr = gk_rope_kv_args(qd, kvd, hs, qpairs, npairs, r.neox, r.has_bias, hs, L.boff, L.cbase, nrows, kvrow, kvrow, r.cos_elems, kvq ? 0l : L.mir_base, L.ring)
        let rwgs = (npairs * nrows + int64(CUD_WG_X) - 1l) / int64(CUD_WG_X)
        var rbufs = fixed_array(r.proj, r.proj, r.proj, kvq ? r.kst : kmir, kvq ? r.vst : vmir, crd_bias_plane(r), r.cos, r.cos, kvq ? r.stage_tok : tok)
        if (r.kv_dt == KVDtype.f16) {
            enc_rope_kv_f16_cls(s, rbufs, pcr, rwgs)
        } else {
            enc_rope_kv_cls(s, rbufs, pcr, rwgs)
        }
    }
    if (r.kv_dt == KVDtype.tq4) {   // a shared-KV layer rotates its query and stores nothing: its donor's rows stand in the mirror
        let nkh = L.kv_shared ? 0l : kvd / hs
        var pct = KvTqStoreArgs(kvd = uint(kvd), hs = uint(hs), layerbase = uint(L.mir_base), pos0 = 0u, nqh = uint(nqh), nkh = uint(nkh),
            qrow = uint(qrow), qstride = uint(crd_q_head_stride(r, L)), inv_sqrt_hs = 1.0 / sqrt(float(hs)), ring = uint(L.ring))
        enc_kv_tq4_store_cls(s, fixed_array(qplane, r.kst, r.vst, kmir, vmir, r.tq4_signs, tok), pct, nrows * (nqh + 2l * nkh))
    } elif (kvq && !L.kv_shared) {
        var pcs = KvQStoreArgs(kvd = uint(kvd), rows = uint(nrows), layerbase = uint(L.mir_base), pos0 = 0u, ring = uint(L.ring))
        if (r.kv_dt == KVDtype.nvfp4) {
            enc_kv_nv4_store_cls(s, fixed_array(r.kst, r.vst, kmir, vmir, tok), pcs, kv_store_wgs(kvd * nrows))
        } else {
            enc_kv_q8_store_cls(s, fixed_array(r.kst, r.vst, kmir, vmir, tok), pcs, kv_store_wgs(kvd * nrows))
        }
    }
}

let private CRD_TILE_SPLIT_MAX = 128l     //! the tile form's key pieces a (K/V head, q tile), at most: the partials plane sizes to it
let private CRD_TILE_ROWS_SPLIT = 64l     //! ... and the most a same-slab verify's rows take
let private CRD_TILE_FLAT_ROWS = 4l       //! the fewest rows the tile form takes on a flat layer: under them the row form's own pieces are as fast
let private CRD_TILE_WINDOW_ROWS = 6l     //! ... and on a windowed layer, whose few keys the row form walks in one launch where the tile form adds its combine

//! whether a layer's `nrows` rows of one session attend on the flash tile's decode form: the knob's word (DASLLAMA_CUDA_ATTN_TILE), an
//! f16 mirror, a head of 512 or 256, no softcap, and the rows the form pays from; a sink model's far row combines on its sink stamp
def private crd_attn_tile_ok(r : CudRdec; L : CudLayer; nrows : int64) : bool
    => crd_tile_stamps(r, L, r.attn_far != CrdFar.row && L.window == 0l, nrows)

//! `crd_attn_tile_ok` with the far row named: one row over many keys, where the row form's reads a group of query heads cost more than the tile's combine
def private crd_tile_stamps(r : CudRdec; L : CudLayer; far : bool; nrows : int64) : bool {
    let short_rows = !far && nrows < (L.window != 0l ? CRD_TILE_WINDOW_ROWS : CRD_TILE_FLAT_ROWS)
    if (g_env_vulkan.cuda_attn_tile == 0l || r.kv_dt != KVDtype.f16 || L.attn_cap != 0.0 || short_rows) return false
    if (L.hs == 512l) return ensure_fa_khr_dec_h512_cls()
    if (L.hs == 256l) return ensure_fa_khr_dec_h256_cls()
    if (L.hs == 128l) return far && ensure_fa_khr_dec_h128_cls()   // the heads under 256 take the tile for the far row alone
    return L.hs == 64l && far && ensure_fa_khr_dec_h64_cls()
}

//! the decode tile's dispatch at head `hs`, one of `crd_attn_tile_ok`'s
def private crd_tile_enc(var s : void?; hs : int64; bufs : uint64[5]; var pc : FaArgs; wgs : int64) {
    if (hs == 512l) {
        enc_fa_khr_dec_h512_cls(s, bufs, pc, wgs)
    } elif (hs == 256l) {
        enc_fa_khr_dec_h256_cls(s, bufs, pc, wgs)
    } elif (hs == 128l) {
        enc_fa_khr_dec_h128_cls(s, bufs, pc, wgs)
    } else {
        enc_fa_khr_dec_h64_cls(s, bufs, pc, wgs)
    }
}

//! the tile form's key pieces a (K/V head, q tile) over `groups` of them a piece: a verify's rows two blocks an SM, the far row
//! its tier's - a block every second SM, a block an SM, two - unless DASLLAMA_CUDA_ATTN_TILE_PIECES names the count; never past
//! the 64-key steps of a sliding layer's `window`
[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#decode-far-row")]
def private crd_tile_pieces(far : CrdFar; sms, groups, window : int64) : int64 {
    return fa_dec_pieces(2l * sms, groups, CRD_TILE_ROWS_SPLIT, window) if (far == CrdFar.row)
    let knob = g_env_vulkan.cuda_attn_tile_pieces
    return fa_dec_window_pieces(min(knob, CRD_TILE_SPLIT_MAX), window) if (knob > 0l)
    return fa_dec_pieces(2l * sms, groups, CRD_TILE_SPLIT_MAX, window) if (far == CrdFar.deep)
    return fa_dec_pieces(sms, groups, CRD_TILE_SPLIT_MAX, window) if (far == CrdFar.full)
    return fa_dec_pieces(sms / 2l, groups, CRD_TILE_SPLIT_MAX, window)
}

[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def private crd_nv4_product(r : CudRdec; L : CudLayer) : bool
    => r.nv4_fp4_query && L.hs % 64l == 0l && !da_slab_is_g2(L.kv_mul) && !r.has_sinks

//! the key pieces a group takes in a step of `nrows` rows on a stamp of `cap` resident workgroups; a `cap` of 0 (a stamp the rule has not timed) keeps the driver's split
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#cuda-token-step-shapes")]
def private crd_attn_step_nsplit(r : CudRdec; L : CudLayer; nrows, cap : int64) : int64 {
    return r.attn_nsplit if (cap <= 0l || nrows <= 1l || !cud_alt(CUD_ALT_ATTN_STEP_SPLIT))
    return clamp(cap / (da_attn_row_wgs(r.n_heads, L.kv_mul, 1l) * nrows), 1l, r.attn_nsplit)
}

//! a layer's attention over the mirror into the wo feed, `nrows` rows a row a workgroup: each row's quants, or its floats where the
//! fold cannot block them (the fold it took, `DA_RQ_*`, returned); the keys in one piece a group under `unsplit` (the Vulkan
//! home's unsplit twin), else in the device's split, the last-arriving piece combining
def private crd_token_attn(r : CudRdec; var s : void?; l : int64; L : CudLayer; kmir, vmir : uint64; nrows : int64; unsplit : bool; tok : uint64;   // nolint:STYLE037 - one push feeds every attention stamp: the ladder picks the form (tile, indexer, sink, plain) and the mirror codec
                           tile_rows : bool = false) : uint {
    let hs = uint(L.hs)
    let mir_base = uint(L.mir_base)   // the layer's base: each row's token block adds its region
    let walks_picks = crd_qsa_slot(r, l) >= 0l && !r.qsa_dense   // the tile walks every key
    let nv4_picks = walks_picks && r.kv_dt == KVDtype.nvfp4   // the stamps the step split is timed on
    let step_cap = nv4_picks ? cud_kernel_grid_cap(crd_nv4_product(r, L) ? "da_attn_nv4m_qsa_cls_cuda" : "da_attn_nv4_qsa_cls_cuda") : 0l
    let nsplit = unsplit ? 1l : crd_attn_step_nsplit(r, L, nrows, step_cap)
    let rowwgs = da_attn_row_wgs(r.n_heads, L.kv_mul, nsplit)
    let rqk = crd_attn_rqk(L)
    let qrow = crd_tok_q_row_stride(r, L)
    var pca = DaAttnArgs(kvd = uint(L.kvd), hs = hs, kv_mul = uint(L.kv_mul), kbase = mir_base, vbase = mir_base,
        scale = r.scale, qstride = uint(crd_q_head_stride(r, L)), gated = crd_attn_gated(r) ? 1u : 0u, window = uint(L.window), cap = L.attn_cap, nsplit = uint(nsplit),
        rqk = rqk, sinkoff = uint(l * r.n_heads), rowwg = uint(rowwgs), qrow = uint(qrow), cntoff = uint(r.attn_cnt_off), ring = uint(L.ring))
    var abufs = fixed_array(crd_q_plane(r), kmir, vmir, r.attn, tok, r.attn_part, r.aq, r.as_)
    let g2 = da_slab_is_g2(L.kv_mul)
    let awgs = rowwgs * nrows
    if (!walks_picks && tile_rows && crd_attn_tile_ok(r, L, nrows)) {   // the rows of one session: the tile's pieces, then the combine
        let groups = fa_dec_groups(L.kvd / L.hs, nrows, L.kv_mul)
        let pieces = crd_tile_pieces(r.attn_far, int64(g_cud.sm_count), groups, L.window)
        var pct = FaArgs(rows = uint(nrows), qd = uint(L.qd), kvd = uint(L.kvd), kv_mul = uint(L.kv_mul), kvbase = mir_base, scale = r.scale,
            qstride = uint(qrow), qhs = uint(crd_q_head_stride(r, L)), window = uint(L.window), ring = uint(L.ring), vbase = mir_base,
            nsplit = uint(pieces))
        crd_tile_enc(s, L.hs, fixed_array(crd_q_plane(r), kmir, vmir, r.attn_part, tok), pct, groups * pieces)
        let rowgroups = da_attn_comb_wgs(r.n_heads)
        pca.nsplit = da_attn_comb_pieces(pieces)
        pca.rowwg = uint(rowgroups)
        pca.comb = 1u
        if (r.has_sinks) {   // the tile's pieces carry no sink: the sink stamp's combine folds the head's logit in once
            enc_da_attn_f16_sink_cls(s, fixed_array(abufs[0], abufs[1], abufs[2], abufs[3], abufs[4], abufs[5], abufs[6], abufs[7], r.sinks), pca, rowgroups * nrows)
        } elif (g2) {
            enc_da_attn_f16_g2_cls(s, abufs, pca, rowgroups * nrows)
        } else {
            enc_da_attn_f16_cls(s, abufs, pca, rowgroups * nrows)
        }
        return rqk
    }
    if (walks_picks) {
        pca.qsa_ratio = uint(r.qsa_ratio)
        pca.qsa_lw = uint(r.qsa_lw)
        let qbufs = fixed_array(abufs[0], abufs[1], abufs[2], abufs[3], abufs[4], abufs[5], abufs[6], abufs[7], r.qsa_list)
        if (r.kv_dt == KVDtype.f16) {   // a stamp a mirror codec, as the rows that walk every cell
            enc_da_attn_f16_qsa_cls(s, qbufs, pca, awgs)
        } elif (r.kv_dt == KVDtype.tq4) {
            enc_da_attn_tq4_qsa_cls(s, qbufs, pca, awgs)
            crd_tq4_unrot(r, s, r.attn, crd_q_plane(r), L.hs, nrows, L.qd, qrow, crd_q_head_stride(r, L))
        } elif (r.kv_dt == KVDtype.nvfp4) {
            if (crd_nv4_product(r, L)) {
                enc_da_attn_nv4m_qsa_cls(s, qbufs, pca, awgs)
            } else {
                enc_da_attn_nv4_qsa_cls(s, qbufs, pca, awgs)
            }
        } elif (r.kv_dt == KVDtype.q8_0) {
            enc_da_attn_q8_qsa_cls(s, qbufs, pca, awgs)
        } else {
            enc_da_attn_qsa_cls(s, qbufs, pca, awgs)
        }
        return rqk
    }
    if (r.has_sinks) {   // the sink stamps (gpt-oss): the head's sink logit in the softmax, one stamp a mirror codec
        var sbufs = fixed_array(abufs[0], abufs[1], abufs[2], abufs[3], abufs[4], abufs[5], abufs[6], abufs[7], r.sinks)
        if (r.kv_dt == KVDtype.f16) {
            enc_da_attn_f16_sink_cls(s, sbufs, pca, awgs)
        } elif (r.kv_dt == KVDtype.tq4) {
            enc_da_attn_tq4_sink_cls(s, sbufs, pca, awgs)
            crd_tq4_unrot(r, s, r.attn, crd_q_plane(r), L.hs, nrows, L.qd, qrow, crd_q_head_stride(r, L))
        } elif (r.kv_dt == KVDtype.nvfp4) {
            enc_da_attn_nv4_sink_cls(s, sbufs, pca, awgs)
        } elif (r.kv_dt == KVDtype.q8_0) {
            enc_da_attn_q8_sink_cls(s, sbufs, pca, awgs)
        } else {
            enc_da_attn_sink_cls(s, sbufs, pca, awgs)
        }
        return rqk
    }
    if (r.kv_dt == KVDtype.f16) {
        if (g2) {
            enc_da_attn_f16_g2_cls(s, abufs, pca, awgs)
        } else {
            enc_da_attn_f16_cls(s, abufs, pca, awgs)
        }
    } elif (r.kv_dt == KVDtype.tq4) {
        if (g2) {
            enc_da_attn_tq4_g2_cls(s, abufs, pca, awgs)
        } else {
            enc_da_attn_tq4_cls(s, abufs, pca, awgs)
        }
        crd_tq4_unrot(r, s, r.attn, crd_q_plane(r), L.hs, nrows, L.qd, qrow, crd_q_head_stride(r, L))
    } elif (r.kv_dt == KVDtype.nvfp4) {
        if (g2) {
            enc_da_attn_nv4_g2_cls(s, abufs, pca, awgs)
        } elif (crd_nv4_product(r, L)) {
            enc_da_attn_nv4m_cls(s, abufs, pca, awgs)
        } else {
            enc_da_attn_nv4_cls(s, abufs, pca, awgs)
        }
    } elif (r.kv_dt == KVDtype.q8_0) {
        if (g2) {
            enc_da_attn_q8_g2_cls(s, abufs, pca, awgs)
        } else {
            enc_da_attn_q8_cls(s, abufs, pca, awgs)
        }
    } elif (g2) {
        enc_da_attn_g2_cls(s, abufs, pca, awgs)
    } else {
        enc_da_attn_cls(s, abufs, pca, awgs)
    }
    return rqk
}

//! tq4's un-rotation of `rows` rows of `orow` elements in `y`; a `qstride` past `hs` also gates each head by its gate half in `q` (`qrow` a row)
def private crd_tq4_unrot(r : CudRdec; var s : void?; y, q : uint64; hs, rows, orow, qrow, qstride : int64) {
    var pcu = KvTqUnrotArgs(hs = uint(hs), nh = uint(r.n_heads), orow = uint(orow), qrow = uint(qrow), qstride = uint(qstride), inv_sqrt_hs = 1.0 / sqrt(float(hs)))
    enc_kv_tq4_unrot_cls(s, fixed_array(y, q, r.tq4_signs), pcu, r.n_heads * rows)
}

//! a recurrent layer's beta and alpha rows over `nrows` rows into the layer's smalls: the f32 planes' router over the stored
//! normed rows, or the plane GEMVs, a site of the other feed class requanting the stored rows first (`feed_fmt` the class in the feed)
def private crd_dn_ba(r : CudRdec; var s : void?; L : CudLayer; nrows : int64; feed_fmt : int) {
    let dim = r.dim
    let nvh = r.dn_nvh
    let nr = uint(nrows)
    let st0 & = unsafe(L.dn[0])
    if (r.dn_ba_f32) {
        var pcb = GkRouterArgs(ne = uint(2l * nvh), dim = uint(dim), woff = uint(L.ba_off), obase = uint(DN_SM_BETA),
            ne_split = uint(nvh), obase_split = uint(dn_sm_g(r.dn_w)), ncols = nr)
        cud_router_enc_cols(false, s, fixed_array(r.dn_ba, r.xb, st0.smalls_dev, r.norms), pcb, 2l * nvh)
        return
    }
    if (kq_sb(L.fbeta) != kq_sb(feed_fmt)) {
        crd_rq_rows(s, L.fbeta, r.xb, r.xq, r.xs, dim * nrows)
    }
    crd_gemv(s, L.fbeta, L.regs_dnbeta, r.xq, r.xs, st0.smalls_dev, dim, nvh, uint(DN_SM_BETA), 1l, nr, uint(nvh))
    if (kq_sb(L.falpha) != kq_sb(L.fbeta)) {
        crd_rq_rows(s, L.falpha, r.xb, r.xq, r.xs, dim * nrows)
    }
    crd_gemv(s, L.falpha, L.regs_dnalpha, r.xq, r.xs, st0.smalls_dev, dim, nvh, uint(dn_sm_g(r.dn_w)), 1l, nr, uint(nvh))
}

//! whether a head of `ds` by `ds` state splits into the wide stamps' groups: one to eight rows a thread, 256 threads a head
def private dn_step_wide_fits(ds : uint) : bool => ds % 8u == 0u && (ds * ds) % 2048u == 0u && ds * ds <= 16384u

//! the fused step on the stamp of the out-gate, the hold form, the state's element type and its load width
def private crd_enc_dn_step(r : CudRdec; var s : void?; bufs : uint64 const[7]; var pcd : DnStepArgs; wgs : int64) {
    let half = r.dn_state_f16
    if (r.dn_zsig && half && cud_alt(CUD_ALT_DN_STEP_WIDE) && dn_step_wide_fits(pcd.ds)) {
        enc_dn_step_sig_wide_st16_cls(s, bufs, pcd, wgs)
    } elif (r.dn_zsig && cud_alt(CUD_ALT_DN_STEP_HOLD)) {
        if (half) {
            enc_dn_step_sig_hold_st16_cls(s, bufs, pcd, wgs)
        } else {
            enc_dn_step_sig_hold_cls(s, bufs, pcd, wgs)
        }
    } elif (r.dn_zsig) {
        if (half) {
            enc_dn_step_sig_st16_cls(s, bufs, pcd, wgs)
        } else {
            enc_dn_step_sig_cls(s, bufs, pcd, wgs)
        }
    } elif (half) {
        enc_dn_step_st16_cls(s, bufs, pcd, wgs)
    } else {
        enc_dn_step_cls(s, bufs, pcd, wgs)
    }
}

enum private CrdDnScan {
    token       //! a token at a time
    chunk       //! the chunked form
    chunk_pre   //! the chunks' state-free work ahead of the scan, every chunk of the part at once, then the chunked form that reads its records
}

//! `form`'s launches over the scan's planes - conv, state, smalls, o rows, capture records, checkpoint rows, and under
//! `chunk_pre` the chunk records, `pre_wgs` their launch's grid - on the stamps of the state's element type
def private crd_enc_dn_scan(r : CudRdec; var s : void?; bufs : uint64 const[7]; var pcs : DnScanArgs; form : CrdDnScan; pre_wgs : int64 = 0l) {
    let half = r.dn_state_f16
    let six = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5])
    let chunk_wgs = dn_scan_chunk_wgs(r.dn_nvh, r.dn_ds, DNC_V)
    if (form == CrdDnScan.token) {
        if (half) {
            enc_dn_scan_st16_cls(s, six, pcs, dn_scan_wgs(r.dn_nvh, r.dn_ds))
        } else {
            enc_dn_scan_cls(s, six, pcs, dn_scan_wgs(r.dn_nvh, r.dn_ds))
        }
    } elif (form == CrdDnScan.chunk) {
        if (half) {
            enc_dn_scan_chunk_st16_cls(s, six, pcs, chunk_wgs)
        } else {
            enc_dn_scan_chunk_cls(s, six, pcs, chunk_wgs)
        }
    } else {
        enc_dn_chunk_intra_cls(s, bufs, pcs, pre_wgs)
        if (half) {
            enc_dn_scan_chunk_pre_st16_cls(s, bufs, pcs, chunk_wgs)
        } else {
            enc_dn_scan_chunk_pre_cls(s, bufs, pcs, chunk_wgs)
        }
    }
}

//! a recurrent layer's head over `nrows` rows, a row a slot: the qkv and z GEMVs into one projection row a row, the beta and
//! alpha rows, the fused step a row a workgroup set, the out GEMV
[arch(at="../ARCHITECTURE_GPU_VULKAN_DECODE.md#hybrid-token-command")]
def private crd_dn_head(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let cd = r.dn_cd
    let di = r.dn_di
    let nvh = r.dn_nvh
    let nr = uint(nrows)
    let st0 & = unsafe(L.dn[0])
    var feed_fmt = L.fqkv   // a site of the other class requants the stored row first
    let beside = (cud_alt(CUD_ALT_HEAD_SIDE) && L.dnqkvz_merged && !r.dn_ba_f32 && kq_sb(L.fbeta) == kq_sb(L.fqkv)
        && kq_sb(L.falpha) == kq_sb(L.fbeta))   // beta and alpha read the feed the merged projection reads and requant nothing
    if (beside) {
        crd_fork_mark(s)
    }
    if (L.dnqkvz_merged) {
        crd_gemv(s, L.fqkv, L.regs_dnqkvz, r.xq, r.xs, r.dn_proj, dim, di, 0u, L.nreg_dnqkvz, nr, uint(cd + di))
    } else {
        crd_gemv(s, L.fqkv, L.regs_dnqkv, r.xq, r.xs, r.dn_proj, dim, cd, 0u, 1l, nr, uint(cd + di))
        if (kq_sb(L.fz) != kq_sb(feed_fmt)) {
            crd_rq_rows(s, L.fz, r.xb, r.xq, r.xs, dim * nrows)
            feed_fmt = L.fz
        }
        crd_gemv(s, L.fz, L.regs_dnz, r.xq, r.xs, r.dn_proj, dim, di, uint(cd), 1l, nr, uint(cd + di))
    }
    if (beside) {
        var side = crd_fork_side()
        crd_dn_ba(r, side, L, nrows, feed_fmt)
        crd_fork_join(s)
    } else {
        crd_dn_ba(r, s, L, nrows, feed_fmt)
    }
    var pcd = DnStepArgs(cd = uint(cd), kd = uint(r.dn_kd), nkh = uint(r.dn_nkh), ds = uint(r.dn_ds), dconv = uint(r.dn_dconv),
        beta_off = uint(DN_SM_BETA), g_off = uint(dn_sm_g(r.dn_w)), taps_off = uint(dn_sm_taps(r.dn_w)), wnorm_off = uint(dn_sm_wnorm(r.dn_w)),
        a_off = uint(dn_sm_a(r.dn_w)), dt_off = uint(dn_sm_dt(r.dn_w)), hist_off = uint(dn_sm_hist(r.dn_w)), eps = r.eps, qscale = 1.0 / sqrt(float(r.dn_ds)),
        out_f32 = kq_sb(L.fout) ? 1u : 0u, beta_row_stride = uint(nvh), row0 = 0u)
    crd_enc_dn_step(r, s, fixed_array(r.dn_proj, st0.state_dev, st0.smalls_dev, r.dn_os, r.dn_oq, r.tok, r.dn_of), pcd, nvh * nrows)
    if (kq_sb(L.fout)) {
        crd_rq_rows(s, L.fout, r.dn_of, r.dn_oq, r.dn_os, di * nrows, nrows)   // the rows' requant writes the out site's feed where it takes the leaf
    }
    crd_gemv(s, L.fout, L.regs_dnout, r.dn_oq, r.dn_os, r.xb2, di, dim, 0u, 1l, nr, uint(dim))
}

//! the scan over `nrows` conv rows at `conv` against the region's slot `st` of layer `L`, the raw o rows into `dnv_o`: the
//! chunked form where it serves; under `no_state` the slot's state stays as found
def private crd_dn_scan_rows(r : CudRdec; var s : void?; L : CudLayer; st : CudDnSlot; conv : uint64; nrows : int64; no_state : bool) {
    var pcs = DnScanArgs(npos = uint(nrows), cd = uint(r.dn_cd), kd = uint(r.dn_kd), nvh = uint(r.dn_nvh), nkh = uint(r.dn_nkh), ds = uint(r.dn_ds),
        beta_off = uint(DN_SM_BETA), g_off = uint(dn_sm_g(r.dn_w)), a_off = uint(dn_sm_a(r.dn_w)), dt_off = uint(dn_sm_dt(r.dn_w)),
        o_off = uint(DN_O_OFF), di = uint(r.dn_di), region_state_base = crd_dn_state_base(r, st), row0 = 0u, no_state = no_state ? 1u : 0u)
    crd_enc_dn_scan(r, s, fixed_array(conv, st.state_dev, L.dn[0].smalls_dev, r.dnv_o, r.dummy, r.dummy, r.dummy), pcs,
        crd_dn_chunk_on(r) ? CrdDnScan.chunk : CrdDnScan.token)
}

//! a recurrent layer's head over `nrows` rows of ONE slot (the same-slab verify), on the window's recurrent kernels: the qkv
//! rows and the z rows projected, the beta and alpha rows, then the conv off the slot's ring image, the scan with the slot's
//! state left as found, the gated out-norm, and the out GEMV over the o rows' feed. The layer's projected and convolved rows
//! stay in its rows of the verify's planes: the rows the round keeps are scanned again into the slot (`crd_dn_commit`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private crd_dn_head_rows(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    let dim = r.dim
    let cd = r.dn_cd
    let di = r.dn_di
    let nr = uint(nrows)
    let st & = unsafe(L.dn[r.region])
    let smalls = L.dn[0].smalls_dev
    let raw = r.roll_dev + uint64(L.roll_off)
    let conv = r.roll_conv + uint64(L.roll_off)
    var feed_fmt = L.fqkv
    crd_gemv(s, L.fqkv, L.regs_dnqkv, r.xq, r.xs, raw, dim, cd, 0u, 1l, nr, uint(cd))
    if (kq_sb(L.fz) != kq_sb(feed_fmt)) {
        crd_rq_rows(s, L.fz, r.xb, r.xq, r.xs, dim * nrows)
        feed_fmt = L.fz
    }
    crd_gemv(s, L.fz, L.regs_dnz, r.xq, r.xs, r.dnv_z, dim, di, 0u, 1l, nr, uint(di))
    crd_dn_ba(r, s, L, nrows, feed_fmt)
    let img = uint(st.ring_image_bytes / 4l)
    var pcc = GkDnConvArgs(npos = nr, cd = uint(cd), kd = uint(r.dn_kd), ds = uint(r.dn_ds), dconv = uint(r.dn_dconv),
        hist_mode = 1u, taps_off = uint(dn_sm_taps(r.dn_w)), hist_off = uint(st.hist_float_off) + uint(r.dn_parity[r.region]) * img,
        eps = r.eps, qscale = 1.0 / sqrt(float(r.dn_ds)), row0 = 0u)
    enc_dn_conv_cls(s, fixed_array(raw, conv, smalls), pcc, dn_conv_wgs(cd, nrows))
    crd_dn_scan_rows(r, s, L, st, conv, nrows, true)
    var pc3 = GkDnGateArgs(nvh = uint(r.dn_nvh), di = uint(di), ds = uint(r.dn_ds), o_off = uint(DN_O_OFF), wnorm_off = uint(dn_sm_wnorm(r.dn_w)), eps = r.eps)
    if (r.dn_zsig) {
        enc_dn_scan_p3_sig_cls(s, fixed_array(r.dnv_z, r.dnv_o, smalls), pc3, nrows)
    } else {
        enc_dn_scan_p3_cls(s, fixed_array(r.dnv_z, r.dnv_o, smalls), pc3, nrows)
    }
    crd_rq_rows(s, L.fout, r.dnv_o, r.dn_oq, r.dn_os, di * nrows, nrows)
    crd_gemv(s, L.fout, L.regs_dnout, r.dn_oq, r.dn_os, r.xb2, di, dim, 0u, 1l, nr, uint(dim))
}

//! `elems` floats of `src` requantized for a site of `consumer_fmt`; where the caller names the token rows (`rows`) and that
//! site takes the rows tensor leaf, the same launch writes the leaf's feed and it stands for the sites that follow
def private crd_rq_rows(var s : void?; consumer_fmt : int; src, outq, outs : uint64; elems : int64; rows : int64 = 0l) {
    let kq = kq_sb(consumer_fmt)
    var pcq = RqArgs(inbase = 0u, nblk = uint(elems / kq_unit(kq)), lo = 0.0, hi = 0.0)
    let n = rows > 0l ? elems / rows : 0l
    if (rows > 0l && crd_rows_mma_takes(consumer_fmt, n, 1l, uint(rows)) && (kq ? ensure_cls_q8k_rq_feed() : ensure_cls_dn_rq_feed())) {
        let r & = unsafe(*g_crd)
        pcq.feed_units = uint(n / kq_unit(kq))
        if (kq) {
            enc_cls_q8k_rq_feed(s, fixed_array(src, outq, outs, r.mmf_q, r.mmf_s, r.mmf_m), pcq, rq_wgs(true, elems))
        } else {
            enc_cls_dn_rq_feed(s, fixed_array(src, outq, outs, r.mmf_q, r.mmf_s, r.mmf_m), pcq, rq_wgs(false, elems))
        }
        crd_feed_stands(outq, outs, n, uint(rows), !kq)
        return
    }
    if (kq) {
        enc_cls_q8k_rq(s, fixed_array(src, outq, outs), pcq, rq_wgs(true, elems))
    } else {
        enc_cls_dn_rq(s, fixed_array(src, outq, outs), pcq, rq_wgs(false, elems))
    }
}

//! the token step's launches over `nrows` rows on the device stream: the rows' inputs off the mapped in block (the
//! token blocks and the ids, the rope rows, the x rows - or their gather off the ids), the layers with every GEMV an N-column
//! dispatch past one row and every row kernel a row a workgroup, each row at its own position, count and region (its token
//! block), the classifier, the picks stored into the mapped out block, the rows' logits copied there when asked - captured
//! once a row count and mode into the graph the steps replay (the Vulkan home's one recorder over both commands); `unsplit`
//! the attention's one-piece form, the rows' keys under the unsplit position
//! one attention layer over `nrows` rows whose token blocks sit in `tok` (the trunk's rows, or the draft head's a position below): the
//! projections, the rope and K/V store, the attention, wo and its residual step into the FFN norm, then the FFN tail; `kv_only`
//! stops after the k and v heads' store - the head re-warm's pass, which attends nothing; `hc_out` stops at the wo rows in `xb2`, which
//! the hyper-connection chain's scatter reads
def private crd_attn_layer(r : CudRdec; var s : void?; l : int64; L : CudLayer; nrows : int64; unsplit : bool; tok : uint64; kv_only : bool = false;
                           tile_rows : bool = false; hc_out : bool = false; one_stream : bool = false) {
    let dim = r.dim
    let nr = uint(nrows)
    let qd = L.qd
    let kvd = L.kvd
    let kvrow = qd + 2l * kvd
    let qslot = crd_qsa_slot(r, l)
    let qsa_beside = qslot >= 0l && !kv_only && cud_alt(CUD_ALT_QSA_SIDE)   // the key chain reads the mixed rows alone
    if (qsa_beside) {
        crd_fork_mark(s)
    }
    if (L.qkv_merged) {
        crd_gemv(s, L.fq, L.regs_qkv, r.xq, r.xs, r.proj, dim, kvd, 0u, L.nreg_qkv, nr, uint(kvrow))
    } else {
        if (!kv_only) {
            crd_gemv(s, L.fq, L.regs_qkv, r.xq, r.xs, crd_q_plane(r), dim, r.q_gated ? 2l * qd : qd, 0u, 1l, nr, uint(crd_tok_q_row_stride(r, L)))
        }
        if (kq_sb(L.fk) != kq_sb(L.fq)) {
            crd_rq_rows(s, L.fk, r.xb, r.xq, r.xs, dim * nrows)
        }
        if (!L.kv_shared) {   // a shared-KV layer projects q alone: its donor's rows sit in the mirror
            crd_gemv(s, L.fk, L.regs_k, r.xq, r.xs, r.proj, dim, kvd, uint(qd), 1l, nr, uint(kvrow))
            if (!L.vfk) {   // a V-from-K layer projects no v: the rope store takes V off the raw k row
                if (kq_sb(L.fv) != kq_sb(L.fk)) {
                    crd_rq_rows(s, L.fv, r.xb, r.xq, r.xs, dim * nrows)
                }
                crd_gemv(s, L.fv, L.regs_v, r.xq, r.xs, r.proj, dim, kvd, uint(qd + kvd), 1l, nr, uint(kvrow))
            }
        }
    }
    let kmir = r.k_slabs[L.mir_slab]
    let vmir = r.v_slabs[L.mir_slab]
    crd_token_kv(r, s, l, L, kmir, vmir, kvrow, nrows, tok, kv_only)
    if (qslot >= 0l) {
        verify(r.hc && (hc_out || kv_only), "cud decode: the QSA indexer's keys read the hyper-connection chain's mixed rows - an indexer layer off that chain has no form here")
        if (qsa_beside) {
            var side = crd_fork_side()
            crd_qsa_token(r, side, qslot, nrows, tok, r.qsa_dense, one_stream)
            crd_fork_join(s)
        } else {
            crd_qsa_token(r, s, qslot, nrows, tok, kv_only || r.qsa_dense, one_stream)
        }
    }
    return if (kv_only)
    let rqk = crd_token_attn(r, s, l, L, kmir, vmir, nrows, unsplit, tok, tile_rows)
    if (rqk == DA_RQ_NONE) {   // no fold (a head off the superblock, or tq4): the separate requant in the wo plane's class
        crd_rq_rows(s, L.fo, r.attn, r.aq, r.as_, qd * nrows)
    }
    let ao = g_cud_arenas[L.fo]
    if (L.wo_ar && nrows == 1l && !hc_out) {
        var pcwa = GemvArArgs(n = uint(qd), d = uint(dim), wblk = uint(L.bo), xblk = 0u, add_on = 1u,
            woff = uint(L.n_ffn), pwoff = uint(L.n_post_att), pre_on = L.pre_post ? 1u : 0u,
            no_norm = 0u, eps = r.eps, ascale = 1.0, abias_on = r.has_obias ? 1u : 0u, aboff = uint(L.n_obias))
        enc_q8_gemv_ar_cls(s, fixed_array(ao.wq, ao.ws, r.aq, r.as_, r.xb2, r.x, r.norms, r.xq, r.xs, r.ar_cnt), pcwa, ar_wgs(dim))
    } else {
        crd_gemv(s, L.fo, L.regs_o, r.aq, r.as_, r.xb2, qd, dim, 0u, 1l, nr, uint(dim))
        return if (hc_out)
        var pc8 = crd_wo_ar_args(r, L)
        crd_ar_rq(r, s, crd_ffn_feed_fmt(L), r.xb2, pc8, nrows, crd_ffn_storex(L))
    }
    crd_layer_tail(r, s, L, nrows)
}

//! a layer's FFN tail: the routed block, a host layer's cut (the segment ends after it), or the dense FFN
def private crd_layer_tail(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    if (L.experts_host) {
        crd_host_cut(r, s, L, nrows)
    } elif (L.moe) {
        crd_moe_tail(r, s, L, nrows)
    } else {
        crd_ffn(r, s, L, nrows)
    }
}

//! the classifier over the rows' feed, its epilogue, the picks into the out block, the logits after them where asked, the
//! one-launch mixer's stall mark beside them
def private crd_cls_tail(r : CudRdec; var s : void?; nrows : int64; logits_on : bool) {
    let nr = uint(nrows)
    crd_gemv(s, r.cls_fmt, r.cls_regs, r.xq, r.xs, r.logits, r.dim, r.vocab, 0u, 1l, nr, uint(r.vocab))
    if (r.cls_cap > 0.0 || r.nsupp > 0l) {
        var pce = GkClsEpiArgs(vocab = uint(r.vocab), cap = r.cls_cap, nsupp = uint(r.nsupp), rows = nr)
        enc_cls_epi(s, fixed_array(r.logits, r.nsupp > 0l ? r.supp : r.dummy), pce, cls_epi_wgs(r.vocab, nrows))
    }
    var pcp = ArgmaxArgs(vocab = uint(r.vocab))
    enc_cls_argmax_part(s, fixed_array(r.logits, r.pick_part_max, r.pick_part_id), pcp, nrows * int64(CLS_ARGMAX_CHUNKS))
    enc_cls_argmax_fin(s, fixed_array(r.pick_part_max, r.pick_part_id, r.pick), pcp, nrows)
    if (logits_on) {
        crd_land(s, r, r.logits, int64(CRD_OUT_LOGITS_WORDS), r.vocab * nrows)
    }
    crd_land_stall(s, r, crd_out_host(r, int64(CRD_OUT_STALL_WORD)))
}

//! the head rows' embed halves: gathered unscaled off the ids in the in block's head slots (`EMB_ID_HOST` rows take the staged
//! row), or the host's rows off the in block
def private crd_head_embeds(r : CudRdec; var s : void?; nrows : int64; gathered : bool) {
    if (gathered) {
        crd_emb_gather(r, s, r.tok + uint64(CRD_IN_ID_WORD * 4), r.hemb, r.hemb, nrows, 1.0)
    } else {
        cud_words(s, r.in_dev + uint64(crd_in_hemb_word(r) * 4l), r.hemb, r.dim * nrows)
    }
}

//! the head's prologue over `nrows` head rows, the draft's and the verify re-warm's one shape: the embed and carry halves normed,
//! cat into the [enorm ; hnorm] rows, their requant, eh_proj with the rows as columns into x, the head's attention norm into its feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private crd_head_prelude(r : CudRdec; var s : void?; nrows : int64) {
    let dim = r.dim
    let hb = uint(r.head_norm_base)
    let L & = unsafe(r.head)
    var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ENORM * dim), eps = r.eps, ascale = 1.0)
    enc_cls_ar(s, fixed_array(r.hemb, r.hemb, r.norms, r.hn_a), pce, nrows)
    var pch = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_HNORM * dim), eps = r.eps, ascale = 1.0)
    enc_cls_ar(s, fixed_array(r.hsrc, r.hsrc, r.norms, r.hn_b), pch, nrows)
    var pcc = GkCat2Args(d = uint(dim), rows = uint(nrows))
    enc_cat2_cls(s, fixed_array(r.head_cat, r.hn_a, r.hn_b), pcc, (nrows * dim + 255l) / 256l)
    crd_rq_rows(s, r.head_eh_fmt, r.head_cat, r.xq, r.xs, 2l * dim * nrows)
    crd_gemv(s, r.head_eh_fmt, r.head_eh_regs, r.xq, r.xs, r.x, 2l * dim, dim, 0u, 1l, uint(nrows), uint(dim))
    var pca = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ATT * dim), eps = r.eps, ascale = 1.0)
    crd_ar_rq(r, s, L.fq, r.x, pca, nrows, crd_storex_head(L))
}

//! the head's token blocks and rope rows off the in block's head slots
def private crd_head_inputs(r : CudRdec; var s : void?; nrows : int64) {
    cud_words(s, r.in_dev + uint64(CRD_IN_HTOK_WORD * 4), r.head_tok, int64(CRD_TOK_WORDS) * nrows)
    cud_words(s, r.in_dev + uint64(crd_in_hcos_word(r) * 4l), r.cos, r.cos_elems * nrows)
}

//! the post-norm rows of the last residual step (`xb`) into the out block - on the chain the wide rows ahead of the head mixer,
//! which reads them and writes none: the carry's landing
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private crd_land_hid(r : CudRdec; var s : void?; nrows : int64) {
    if (r.carry) {
        crd_land(s, r, r.hc ? r.hcres : r.xb, r.out_hid_word, r.hid_w * nrows)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private crd_hc_mix(r : CudRdec; var s : void?; site, nrows : int64; head : bool) {
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let lr = r.hc_lr
    let nr = uint(nrows)
    let S & = unsafe(r.hc_sites[site])
    if (r.hcmo_grid > 0l && hc_mix_one_stamped(S.fdown, S.fup)) {
        let ad = g_cud_arenas[S.fdown]
        let au = g_cud_arenas[S.fup]
        var pco = HcMixOneArgs(dim = uint(dim), hc = uint(hc), lr = uint(lr), rows = nr, nctas = uint(r.hcmo_grid), woff = uint(site * hcd),
            ioff = head ? 0u : uint(site * hc * hcd), inj_on = head ? 0u : 1u, dblk = uint(S.bdown), ublk = uint(S.bup), eps = r.eps)
        hc_mix_one_rows_enc(S.fup, s, fixed_array(r.hcres, r.hcn, r.hcinjw, ad.wq, ad.ws, au.wq, au.ws, r.hcmo_q, r.hcmo_f, r.hcmo_cnt, r.hcinj, r.xb), pco, r.hcmo_grid)
        return
    }
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), row0 = 0u, eps = r.eps)
    let fused = !head && cud_alt(CUD_ALT_HC_NORM_INJ) && hc_norm_inj_fits(dim, hc, site * hcd, site * hc * hcd)
    if (fused) {
        var pcf = HcNormInjArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), ioff = uint(site * hc * hcd), row0 = 0u, eps = r.eps)
        enc_hc_norm_inj_cls(s, fixed_array(r.hcres, r.hcxn, r.hcn, r.hcinjw, r.hcinj), pcf, nrows)
    } else {
        enc_hc_norm_cls(s, fixed_array(r.hcres, r.hcxn, r.hcn), pcn, hc * nrows)
    }
    if (!head && !fused) {
        var pci = GkRouterArgs(ne = uint(hc), dim = uint(hcd), woff = uint(site * hc * hcd), obase = 0u, norm_on = 0u, nwoff = 0u, eps = r.eps, ncols = nr)
        if (cud_alt(CUD_ALT_HC_INJ_V4) && hcd % 4l == 0l) {
            cud_router_v4_enc_cols(s, fixed_array(r.hcinjw, r.hcxn, r.hcinj, r.norms), pci, hc)
        } else {
            cud_router_enc_cols(false, s, fixed_array(r.hcinjw, r.hcxn, r.hcinj, r.norms), pci, hc)
        }
    }
    crd_rq_rows(s, S.fdown, r.hcxn, r.hcxnq, r.hcxns, hcd * nrows)
    crd_gemv(s, S.fdown, S.regs_down, r.hcxnq, r.hcxns, r.hclo, hcd, lr, 0u, 1l, nr, uint(lr))
    let up_sb = kq_sb(S.fup)
    var pcl = HcLoArgs(nblk = uint(lr * nrows / kq_unit(up_sb)), inv_hc = 1.0 / float(hc))
    if (up_sb) {
        enc_hc_lo_rq_k_cls(s, fixed_array(r.hclo, r.hcloq, r.hclos), pcl, rq_wgs(true, lr * nrows))
    } else {
        enc_hc_lo_rq_cls(s, fixed_array(r.hclo, r.hcloq, r.hclos), pcl, rq_wgs(false, lr * nrows))
    }
    crd_gemv(s, S.fup, S.regs_up, r.hcloq, r.hclos, r.hcgate, lr, hcd, 0u, 1l, nr, uint(hcd))
    var pcm = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = nr)
    enc_hc_mix_cls(s, fixed_array(r.hcxn, r.hcgate, r.xb), pcm, (dim * nrows + 255l) / 256l)
}

//! whether a device routed layer's FFN seam folds the routed combine into its scatter
def private crd_hc_comb_slots_on : bool => cud_alt(CUD_ALT_HC_COMB_SLOTS) && cud_alt(CUD_ALT_COMBINE_WIDE) && ensure_hc_comb_slots_cls()

//! the block output scattered into the streams: the wo rows after a head, after the FFN the shared expert's rows - on a routed
//! layer the host's routed sums in `hacc_dev` plus the shared rows at their gate
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private crd_hc_scatter(r : CudRdec; var s : void?; L : CudLayer; ffn : bool; nrows : int64) {
    let hcd = r.hc_n * r.dim
    let moe = ffn && L.moe
    if (!moe && crd_hc_comb_slots_on()) {
        var pcs = HcCombSlotsArgs(dim = uint(r.dim), hc = uint(r.hc_n), k = 0u, rows = uint(nrows))
        enc_hc_comb_slots_cls(s, fixed_array(r.hcres, ffn ? r.ffnout : r.xb2, r.hcinj, r.dummy, r.dummy, r.dummy), pcs, (r.dim * nrows + 255l) / 256l)
        return
    }
    var pcc = GkHcCombArgs(dim = uint(r.dim), hc = uint(r.hc_n), moe_on = moe ? 1u : 0u, sh_on = (moe && L.b1 >= 0l) ? 1u : 0u,
        gated = (moe && r.sh_gated) ? 1u : 0u, rows = uint(nrows), row0 = 0u, lstride = uint(r.ner))
    let bufs = (ffn ? fixed_array(r.hcres, r.ffnout, r.hcinj, moe ? r.hacc_dev : r.dummy, moe ? r.moe_dlog : r.dummy)
        : fixed_array(r.hcres, r.xb2, r.hcinj, r.dummy, r.dummy))
    enc_hc_comb_cls(s, bufs, pcc, (hcd * nrows + 255l) / 256l)
}

//! a device routed layer's block output scattered into the streams off the slots' down rows: the routed combine and the
//! scatter as one launch
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private crd_hc_scatter_slots(r : CudRdec; var s : void?; L : CudLayer; nrows : int64) {
    var pcs = HcCombSlotsArgs(dim = uint(r.dim), hc = uint(r.hc_n), k = uint(r.k), rows = uint(nrows), sh_on = L.b1 >= 0l ? 1u : 0u,
        gated = r.sh_gated ? 1u : 0u, lstride = uint(r.ner))
    enc_hc_comb_slots_cls(s, fixed_array(r.hcres, r.ffnout, r.hcinj, r.moe_w, r.edown, r.moe_dlog), pcs, (r.dim * nrows + 255l) / 256l)
}

//! the side rows of `nrows` rows' ctx words gathered on the card, on the table's stamp
def private crd_ngram_gather(r : CudRdec; var s : void?; ctx, side : uint64; nrows : int64) {
    var pcn = NgramDevArgs(n = uint(r.ngram_n), per = uint(r.ngram_per), hd = uint(r.ngram_hd), scale = r.ngram_scale)
    if (r.ngram_form == NGRAM_FORM_NL4) {
        enc_ngram_gather_nl4_cls(s, fixed_array(ctx, r.ngram_tab_dev, r.ngram_hm, side), pcn, nrows * r.ngram_heads)
    } elif (r.ngram_form == NGRAM_FORM_F16) {
        enc_ngram_gather_f16_cls(s, fixed_array(ctx, r.ngram_tab_dev, r.ngram_hm, side), pcn, nrows * r.ngram_heads)
    } else {
        enc_ngram_gather_f8_cls(s, fixed_array(ctx, r.ngram_tab_dev, r.ngram_hm, side), pcn, nrows * r.ngram_heads)
    }
}

//! the n-gram side input over the command's rows, ahead of its layer's attention mixer: the side rows' q8, the key and value GEMVs,
//! the gate landing one row's conv input in the ring's slot of its position, or - over the verify's rows - every row's in the
//! panel, which the conv reads inside the rows and the round's commit lands in the ring (`crd_ring_commit`); the conv's silu and the
//! gated value in the streams
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private crd_hc_side(r : CudRdec; var s : void?; nrows : int64; each : bool = false) {
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let ind = r.ngram_ind
    let nr = uint(nrows)
    let win = nrows > 1l
    var side = r.side_dev
    if (r.side_ctx_rows >= nrows) {
        cud_words(s, r.side_ctx_dev, r.side_ctx_stage, nrows * NGRAM_CTX_WORDS)
        crd_ngram_gather(r, s, r.side_ctx_stage, r.side_gat, nrows)
        side = r.side_gat
    }
    crd_rq_rows(s, r.ngram_fkey, side, r.pleq, r.ples, ind * nrows, nrows)
    crd_gemv(s, r.ngram_fkey, r.ngram_regs_key, r.pleq, r.ples, r.plekey, ind, hcd, 0u, 1l, nr, uint(hcd))
    crd_gemv(s, r.ngram_fval, r.ngram_regs_val, r.pleq, r.ples, r.pleval, ind, dim, 0u, 1l, nr, uint(dim))
    var pcg = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(r.ngram_nrows), rows = win ? nr : 0u, pos0 = win ? PLE_POS_TOK : 0u,
        eps = r.eps, inv_sq = 1.0 / sqrt(float(dim)))
    enc_ple_gate_cls(s, fixed_array(r.plekey, r.hcres, r.pleval, r.plegated, r.plehist, r.plew, r.tok, r.plepanel), pcg, hc * nrows)
    var pcc = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(r.ngram_kern), dil = uint(r.ngram_dil), rows = win ? nr : 0u, pos0 = win ? PLE_POS_TOK : 0u,
        each = each ? 1u : 0u)
    enc_ple_conv_cls(s, fixed_array(r.hcres, r.plegated, r.plehist, r.plew, r.tok, r.plepanel), pcc, (hcd * nrows + 255l) / 256l)
    if (each) {
        var pcm = PleCommitArgs(dim = uint(dim), hc = uint(hc), nrows = uint(r.ngram_nrows), rows = nr, each = 1u)
        enc_ple_commit_cls(s, fixed_array(r.plepanel, r.plehist, r.tok), pcm, (hcd * nrows + 255l) / 256l)
    }
}

//! the kept verify rows' panel rows into the region's n-gram ring at their positions' slots (off `ring_tok`, the verify's first
//! row): the CUDA home's form of the Vulkan home's ring roll copy - the verify writes no slot, the round's commit lands the rows it keeps
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows"), arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def private crd_ring_commit(r : CudRdec; var s : void?; rows : int64) {
    let hcd = r.hc_n * r.dim
    var pcm = PleCommitArgs(dim = uint(r.dim), hc = uint(r.hc_n), nrows = uint(r.ngram_nrows), rows = uint(rows))
    enc_ple_commit_cls(s, fixed_array(r.plepanel, r.plehist, r.ring_tok), pcm, (hcd * rows + 255l) / 256l)
}

//! the head rows' cat on the chain into the head's wide rows: the embed rows (`hemb`) normed under `mtp_enorm`, each carry row's
//! streams (`hsrc`) grouped-normed under the carry's gammas, the pairs [enorm ; hnorm_c] as hc cat rows a head row, their feed, eh_proj
//! with the hc x `nrows` cat rows as columns into `hcres`, then the head's attention mixer into `xb` and the head's q feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private crd_hc_head_prelude(r : CudRdec; var s : void?; nrows : int64) {
    let dim = r.dim
    let hc = r.hc_n
    let L & = unsafe(r.head)
    var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = uint(r.head_norm_base + RDEC_HEAD_ENORM * dim), eps = r.eps, ascale = 1.0)
    enc_cls_ar(s, fixed_array(r.hemb, r.hemb, r.norms, r.hn_a), pce, nrows)
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(r.hc_hnorm_row * hc * dim), row0 = 0u, eps = r.eps)
    enc_hc_norm_cls(s, fixed_array(r.hsrc, r.hcxn, r.hcn), pcn, hc * nrows)
    var pcc = GkCat2Args(d = uint(dim), rows = uint(hc * nrows), rep = uint(hc))
    enc_cat2_cls(s, fixed_array(r.head_cat, r.hn_a, r.hcxn), pcc, (hc * nrows * dim + 255l) / 256l)
    crd_rq_rows(s, r.head_eh_fmt, r.head_cat, r.hcatq, r.hcats, 2l * dim * hc * nrows)
    crd_gemv(s, r.head_eh_fmt, r.head_eh_regs, r.hcatq, r.hcats, r.hcres, 2l * dim, dim, 0u, 1l, uint(hc * nrows), uint(dim))
    crd_hc_mix(r, s, 2l * r.n_layers, nrows, false)
    crd_rq_rows(s, crd_head_feed_fmt(L), r.xb, r.xq, r.xs, dim * nrows)
}

//! the verify's head warm on the chain, after the rows' classifier and the carry's landing: head row i pairs its embed row with the
//! carry of the row before it - the parked carry for row 0, the rows' wide rows for the rest - and the head's attention stores the
//! rows' K/V at its slot (the wide panel is dead past the head mixer)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private crd_hc_verify_warm(var r : CudRdec; var s : void?; nrows : int64; unsplit : bool) {
    let wrowb = r.hid_w * 4l
    crd_head_embeds(r, s, nrows, false)
    cud_words(s, r.in_dev + uint64(crd_in_hrow_word(r) * 4l), r.hsrc, r.hid_w)
    cuda_memcpy_dtod(r.hsrc + uint64(wrowb), r.hcres, uint64((nrows - 1l) * wrowb), s)
    crd_head_inputs(r, s, nrows)
    crd_hc_head_prelude(r, s, nrows)
    crd_attn_layer(r, s, r.n_layers, r.head, nrows, unsplit, r.head_tok, true)
}

//! the draft on the chain, two segments around the host's sum of the head's picks: the first opens on the embed row and the
//! uploaded wide carry, runs the head's block as a trunk layer's to its router and lands the FFN-mixed row and the logits; the
//! second scatters the host's sum, lands the head's wide rows as the carry, runs the head's own head mixer, the classifier and the pick
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private crd_hc_draft_chain(var r : CudRdec; seg : int64; logits_on, gathered, unsplit : bool) {
    var s = g_cud.stream
    let dim = r.dim
    let l = r.n_layers
    let L & = unsafe(r.head)
    verify(L.moe, "cud decode: the hyper-connection chain's NextN head is a routed layer")
    if (seg == 0l) {
        cud_words(s, r.in_dev, r.tok, int64(CRD_IN_HDR_WORDS))
        crd_head_inputs(r, s, 1l)
        crd_head_embeds(r, s, 1l, gathered)
        cud_words(s, r.in_dev + uint64(crd_in_hrow_word(r) * 4l), r.hsrc, r.hid_w)
        crd_hc_head_prelude(r, s, 1l)
        crd_attn_layer(r, s, l, L, 1l, unsplit, r.head_tok, false, false, true)
        crd_hc_scatter(r, s, L, false, 1l)
        crd_hc_mix(r, s, 2l * l + 1l, 1l, false)
        if (L.b1 >= 0l) {
            crd_rq_rows(s, L.f1, r.xb, r.xq, r.xs, dim)
        }
        if (L.experts_host) {
            crd_host_cut(r, s, L, 1l)
            return
        }
        crd_hc_routed(r, s, L, 1l)   // the head's experts on the device: the draft is one segment
    } else {
        crd_host_sums_up(r, s, l, 1l)
    }
    crd_hc_scatter(r, s, L, true, 1l)
    crd_land(s, r, r.hcres, r.out_hid_word, r.hid_w)
    crd_hc_mix(r, s, r.hc_mtp_site, 1l, true)
    crd_rq_rows(s, r.cls_fmt, r.xb, r.xq, r.xs, dim)
    crd_cls_tail(r, s, 1l, logits_on)
}

//! the hyper-connection chain's segment `seg` over `nrows` rows: the first opens the wide rows off the in block's rows, a later one
//! scatters the host's sums of the layer its predecessor cut at; each layer's head and FFN run between their mixer seams, a routed
//! layer's cut ends the segment, and the last segment runs the head mixer into the classifier; under `vrows` the rows are one
//! stream's verify rows - a recurrent layer's rows on the verify's planes, the side input's in the panel - and the head warms after them
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def private crd_hc_chain(var r : CudRdec; seg, nrows : int64; logits_on, gathered, unsplit, vrows : bool) {
    var s = g_cud.stream
    let dim = r.dim
    let l0 = seg == 0l ? 0l : r.seg_layer[seg - 1l] + 1l
    let seg_host_layer = r.seg_layer[seg]
    if (seg == 0l) {
        cud_words(s, r.in_dev, r.tok, int64(CRD_IN_HDR_WORDS))
        if (vrows && r.ngram) {
            cud_words(s, r.tok, r.ring_tok, int64(CRD_TOK_WORDS))
        }
        cud_words(s, r.in_dev + uint64(CRD_IN_HDR_WORDS * 4), r.cos, r.cos_elems * nrows)
        if (gathered) {
            crd_emb_gather(r, s, r.tok + uint64(CRD_IN_ID_WORD * 4), r.x, r.x, nrows, r.emb_scale)
        } else {
            cud_words(s, r.in_dev + uint64((int64(CRD_IN_HDR_WORDS) + r.cos_elems * nrows) * 4l), r.x, dim * nrows)
        }
        var pci = GkHcInitArgs(dim = uint(dim), hc = uint(r.hc_n), rows = uint(nrows))
        enc_hc_init_cls(s, fixed_array(r.x, r.hcres), pci, (nrows * r.hc_n * dim + 255l) / 256l)
    } else {
        let lc = l0 - 1l
        crd_host_sums_up(r, s, lc, nrows)
        crd_hc_scatter(r, s, r.layers[lc], true, nrows)
    }
    for (l in range64(l0, seg_host_layer < 0l ? r.n_layers : seg_host_layer + 1l)) {
        let L & = unsafe(r.layers[l])
        if (r.ngram && l == r.ngram_layer) {
            crd_hc_side(r, s, nrows, !vrows && nrows > 1l)
        }
        crd_hc_mix(r, s, 2l * l, nrows, false)
        crd_rq_rows(s, crd_head_feed_fmt(L), r.xb, r.xq, r.xs, dim * nrows, nrows)
        if (L.recurrent && vrows) {
            crd_dn_head_rows(r, s, L, nrows)
        } elif (L.recurrent) {
            crd_dn_head(r, s, L, nrows)
        } else {
            crd_attn_layer(r, s, l, L, nrows, unsplit, r.tok, false, (vrows && !unsplit) || r.attn_far != CrdFar.row, true, vrows)
        }
        crd_hc_scatter(r, s, L, false, nrows)
        crd_hc_mix(r, s, 2l * l + 1l, nrows, false)
        if (L.b1 >= 0l) {
            crd_rq_rows(s, L.f1, r.xb, r.xq, r.xs, dim * nrows, nrows)
        }
        if (L.moe && L.experts_host) {
            crd_host_cut(r, s, L, nrows)
        } elif (L.moe) {
            let scatter_sums_slots = crd_hc_comb_slots_on()
            crd_hc_routed(r, s, L, nrows, scatter_sums_slots)
            if (scatter_sums_slots) {
                crd_hc_scatter_slots(r, s, L, nrows)
            } else {
                crd_hc_scatter(r, s, L, true, nrows)
            }
        } else {
            crd_ffn_hidden(r, s, L, nrows)
            crd_gemv(s, L.f2, L.regs_down, r.hq, r.hs_, r.ffnout, L.hid, dim, 0u, 1l, uint(nrows), uint(dim))
            crd_hc_scatter(r, s, L, true, nrows)
        }
    }
    return if (seg_host_layer >= 0l)
    crd_hc_mix(r, s, r.hc_final_site, nrows, true)
    crd_rq_rows(s, r.cls_fmt, r.xb, r.xq, r.xs, dim * nrows, nrows)
    crd_cls_tail(r, s, nrows, logits_on)
    crd_land_hid(r, s, nrows)
    if (vrows) {
        crd_hc_verify_warm(r, s, nrows, unsplit)
    }
}

//! segment `seg`'s launches over `nrows` rows, captured once a row count and mode into the graph the steps replay; `unsplit` the
//! attention's one-piece form; under `verify` the rows are one stream's same-slab rows - a recurrent layer steps them one at a
//! time with the rollback copies between, the head re-warms its rows after the picks, the post-norm rows land beside the logits
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command"), arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#vk-decode-attn-split"), arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private crd_chain(var r : CudRdec; seg, nrows : int64; logits_on, gathered, unsplit, verify, vhead : bool) {
    var s = g_cud.stream
    let dim = r.dim
    let l0 = seg == 0l ? 0l : r.seg_layer[seg - 1l] + 1l
    let seg_host_layer = r.seg_layer[seg]
    if (seg == 0l) {
        cud_words(s, r.in_dev, r.tok, int64(CRD_IN_HDR_WORDS))
        cud_words(s, r.in_dev + uint64(CRD_IN_HDR_WORDS * 4), r.cos, r.cos_elems * nrows)
        if (gathered) {
            crd_emb_gather(r, s, r.tok + uint64(CRD_IN_ID_WORD * 4), r.x, r.x, nrows, r.emb_scale)
        } else {
            cud_words(s, r.in_dev + uint64((int64(CRD_IN_HDR_WORDS) + r.cos_elems * nrows) * 4l), r.x, dim * nrows)
        }
        if (vhead) {
            crd_head_embeds(r, s, nrows, gathered)   // the head's halves before layer 0 overwrites nothing of theirs: hemb is the head's own plane
            cud_words(s, r.in_dev + uint64(crd_in_hrow_word(r) * 4l), r.hsrc, dim)   // row 0: the pre-draft carry the host uploads
        }
        if (r.ple > 0l) {
            if (gathered && crd_side_gather_on(r)) {   // each row's side row off the per-layer table at its token id (a verify's rows too: its ids sit in the same words)
                crd_side_gather(r, s, r.tok + uint64(CRD_IN_ID_WORD * 4), r.ple_in_dev, r.ple_dev, nrows)
            } else {
                cud_words(s, r.ple_in_dev, r.ple_dev, r.ple_all * nrows)
            }
            if (r.ple_gpu) {   // the pre-step's finish: the projection of the embedded rows, normed a slice at a time and averaged into the gathered rows
                crd_ple_pre(r, s, r.x, r.tok_plep, r.ple_dev, nrows)
            }
        }
        var pc_pro = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = 0u, eps = r.eps, ascale = 1.0)
        crd_ar_rq(r, s, r.n_layers > 0l ? crd_head_feed_fmt(r.layers[0]) : r.cls_fmt, r.x, pc_pro, nrows, r.n_layers > 0l && crd_storex_head(r.layers[0]))
    } else {
        crd_host_resume(r, s, r.layers[l0 - 1l], l0 - 1l, nrows)
        crd_cap(r, s, l0 - 1l, r.x, r.cap_host, CRD_NB, 0l, nrows)   // a host layer's rows close at its resume
    }
    for (l in range64(l0, seg_host_layer < 0l ? r.n_layers : seg_host_layer + 1l)) {
        let L & = unsafe(r.layers[l])
        if (L.recurrent) {
            if (verify) {
                crd_dn_head_rows(r, s, L, nrows)
            } else {
                crd_dn_head(r, s, L, nrows)
            }
            var pcr = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(L.n_ffn), eps = r.eps, ascale = 1.0)
            crd_ar_rq(r, s, crd_ffn_feed_fmt(L), r.xb2, pcr, nrows, crd_ffn_storex(L))
            crd_layer_tail(r, s, L, nrows)
            crd_cap(r, s, l, r.x, r.cap_host, CRD_NB, 0l, nrows)
            continue
        }
        crd_attn_layer(r, s, l, L, nrows, unsplit, r.tok, false, (verify && !unsplit) || r.attn_far != CrdFar.row)
        if (L.ple) {
            crd_ple_block(r, s, l, L, nrows)
        }
        if (l != seg_host_layer) {
            crd_cap(r, s, l, r.x, r.cap_host, CRD_NB, 0l, nrows)
        }
    }
    return if (seg_host_layer >= 0l)
    crd_cls_tail(r, s, nrows, logits_on)
    crd_land_hid(r, s, nrows)
    if (vhead) {
        if (nrows > 1l) {   // head row i's carry half is the trunk's post-norm row i - 1
            cuda_memcpy_dtod(r.hsrc + uint64(dim * 4l), r.xb, uint64((nrows - 1l) * dim * 4l), s)
        }
        crd_head_inputs(r, s, nrows)
        crd_head_prelude(r, s, nrows)
        crd_attn_layer(r, s, r.n_layers, r.head, nrows, unsplit, r.head_tok, true)
    }
}

//! the draft command: one head row at the selected region - the embed half (gathered off the id in the in block's head id slot,
//! or the host's row) and the uploaded carry normed into the cat row, eh_proj, the head layer through the token command's
//! attention and FFN, the head norm's row kept as the hidden, the classifier and the pick; the hidden and the logits into the out block
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head")]
def private crd_draft_chain(var r : CudRdec; logits_on, gathered, unsplit : bool) {
    var s = g_cud.stream
    cud_words(s, r.in_dev, r.tok, int64(CRD_IN_HDR_WORDS))
    crd_head_inputs(r, s, 1l)
    crd_head_embeds(r, s, 1l, gathered)
    cud_words(s, r.in_dev + uint64(crd_in_hrow_word(r) * 4l), r.hsrc, r.dim)
    crd_head_prelude(r, s, 1l)
    crd_attn_layer(r, s, r.n_layers, r.head, 1l, unsplit, r.head_tok)
    crd_cls_tail(r, s, 1l, logits_on)
    crd_land_hid(r, s, 1l)
}

//! the commands the driver captures: the token step over the in block's rows, the same-slab verify, the draft
enum private CrdCmd {
    token
    verify
    draft
    hot      //! the hot expert pool's hit chain, a graph a (layer, region count, rows)
    verify_plain   //! the same-slab verify with no head rows: a block drafter's round
}

let private CRD_KEY_WIDE_FP4 = 1 << 29
let private CRD_KEY_WIDE_TILE = 1 << 30
let private CRD_KEY_FAR_SHIFT = 32l   //! the far row's tier: the one row's flat layers on the decode tile form, the tier's pieces its text

//! the far row's attention in a command: the row form, or the decode tile form at a tier of pieces (`crd_tile_pieces`)
enum private CrdFar {
    row
    half
    full
    deep
}

//! a captured graph's key: the command, its segment, its row count, the region (a hybrid's verify bakes the region's slot into its
//! rollback copies) and the mode (bit 0 the logits down, bit 1 the rows gathered off their ids, bit 2 the attention unsplit), the
//! far row's tier past the low word
def private crd_graph_key(cmd : CrdCmd; seg, nrows, region : int64; logits_on, gathered, unsplit : bool; far : CrdFar) : int64 {
    panic("dasLLAMA cuda resident: a graph key field past its bits (segment {seg} of 256, region {region} of 64, rows {nrows} of 256)") if (seg >= 256l || region >= 64l || nrows >= 256l)
    return (int64((int(cmd) << 26) | (int(seg) << 18) | (int(region) << 12) | (int(nrows) << 4) | (logits_on ? 1 : 0) | (gathered ? 2 : 0) | (unsplit ? 4 : 0))
        | (int64(far) << CRD_KEY_FAR_SHIFT))
}

let CUDA_ATTN_TILE_FAR_UNPINNED = -1l   //! `set_cuda_attn_tile_far_pin` with it: the environment's value
let private CRD_FAR_KEYS = 2048l        //! the far count the driver picks: the row's keys from which the tile form leads on an RTX 5060 Ti (36 SMs)
let private CRD_FAR_KEYS_WIDE = 128l    //! ... and on a device of `CRD_FAR_WIDE_SMS` SMs or more (an RTX PRO 6000 Blackwell, 188)
let private CRD_FAR_WIDE_SMS = 64
let private CRD_FAR_FULL_KEYS = 32l     //! the keys an SM (a K/V head's rows counted each) from which the far row's pieces fill every SM
let private CRD_FAR_DEEP_KEYS = 384l    //! ... and from which a second piece an SM pays under a head of 256 or wider
let private CRD_FAR_DEEP_KEYS_NARROW = 64l   //! ... and under a narrower head, whose blocks an SM runs two of from the first

var private g_cuda_attn_tile_far_pin = CUDA_ATTN_TILE_FAR_UNPINNED   //! a test's pin over DASLLAMA_CUDA_ATTN_TILE_FAR

//! pins the key count the one-row token step takes the decode tile form from (0 = never); `CUDA_ATTN_TILE_FAR_UNPINNED` puts the environment's value back
def public set_cuda_attn_tile_far_pin(keys : int64) {
    g_cuda_attn_tile_far_pin = keys
}

//! what `set_cuda_attn_tile_far_pin` last wrote
def public cuda_attn_tile_far_pin() : int64 => g_cuda_attn_tile_far_pin

//! a one-row token step over `cnt` keys or more than the far count: its flat layers attend on the decode tile form, at the tier
//! of the keys an SM serves
[arch(at="../ARCHITECTURE_GPU_VULKAN_ATTN.md#decode-far-row")]
def private crd_far_row(r : CudRdec; cmd : CrdCmd; nrows, cnt : int64) : CrdFar {
    let knob = g_cuda_attn_tile_far_pin != CUDA_ATTN_TILE_FAR_UNPINNED ? g_cuda_attn_tile_far_pin : g_env_vulkan.cuda_attn_tile_far
    let far_keys = knob >= 0l ? knob : (g_cud.sm_count >= CRD_FAR_WIDE_SMS ? CRD_FAR_KEYS_WIDE : CRD_FAR_KEYS)
    return CrdFar.row if (cmd != CrdCmd.token || nrows != 1l || far_keys <= 0l || cnt < far_keys)
    let l = crd_far_layer(r)
    return CrdFar.row if (l < 0l)
    let L & = unsafe(r.layers[l])
    let sm_keys = cnt * (L.kvd / L.hs) / max(int64(g_cud.sm_count), 1l)
    return CrdFar.deep if (sm_keys >= (L.hs >= 256l ? CRD_FAR_DEEP_KEYS : CRD_FAR_DEEP_KEYS_NARROW))
    return sm_keys >= CRD_FAR_FULL_KEYS ? CrdFar.full : CrdFar.half
}

//! the model's first flat layer the decode tile's stamps serve for one row; -1 with none, where the far row's graph would be the
//! row form's again
def private crd_far_layer(r : CudRdec) : int64 {
    for (l in range64(long_length(r.layers))) {
        return l if (r.layers[l].window == 0l && crd_tile_stamps(r, r.layers[l], true, 1l))
    }
    return -1l
}

def private crd_run_cmd(var r : CudRdec; cmd : CrdCmd; seg, nrows : int64; logits_on, gathered, unsplit : bool) {
    g_crd_relay.serial = -1l   // a command records its own feeds: no feed stands across two commands
    if (cmd == CrdCmd.draft && r.hc) {
        crd_hc_draft_chain(r, seg, logits_on, gathered, unsplit)
    } elif (cmd == CrdCmd.draft) {
        crd_draft_chain(r, logits_on, gathered, unsplit)
    } elif (r.hc) {
        verify(cmd == CrdCmd.token || (cmd == CrdCmd.verify && !gathered),
            "cud decode: the hyper-connection chain runs the token command and its verify, and gathers the token command's rows alone")
        crd_hc_chain(r, seg, nrows, logits_on, gathered, unsplit, cmd == CrdCmd.verify)
    } else {
        crd_chain(r, seg, nrows, logits_on, gathered, unsplit, cmd == CrdCmd.verify || cmd == CrdCmd.verify_plain, cmd == CrdCmd.verify)
    }
}

//! the command's segment as a graph, captured on its key's first replay
def private crd_ensure_graph(var r : CudRdec; cmd : CrdCmd; seg, nrows : int64; logits_on, gathered, unsplit : bool) : int64 {
    let slab = (cmd == CrdCmd.verify || cmd == CrdCmd.verify_plain) && r.hybrid   //! a hybrid's verify bakes its region's slot and the ring image its conv reads
    let key = (crd_graph_key(cmd, seg, nrows, slab ? r.region : 0l, logits_on, gathered, unsplit, r.attn_far)
        | int64((slab ? r.dn_parity[r.region] << 3 : 0) | (r.wide_fp4 ? CRD_KEY_WIDE_FP4 : 0) | (r.wide_tile ? CRD_KEY_WIDE_TILE : 0))
        | (r.qsa_dense ? CRD_KEY_QSA_DENSE : 0l))   // the routed sites' and the indexer layers' forms are the command's text
    return key if (key_exists(r.graphs, key))
    let g = cuda_graph_capture(g_cud.stream) {
        crd_run_cmd(r, cmd, seg, nrows, logits_on, gathered, unsplit)
    }
    if (g == null) {
        panic("dasLLAMA cuda resident: the {cmd} command's graph did not capture (segment {seg}, {nrows} rows): {cuda_last_error()}")
    }
    r.graphs[key] = g
    return key
}

//! the segments a command splits into: a host layer's cut each, then the last one to the classifier
def private crd_segments_setup(var r : CudRdec) {
    r.seg_layer |> clear()
    for (l in range64(r.n_layers)) {
        if (r.layers[l].experts_host) {
            r.seg_layer |> push(l)
        }
    }
    r.seg_layer |> push(-1l)
    r.nseg = long_length(r.seg_layer)
}

//! one segment launched as its graph (or run plainly on the driver's first run, so every kernel loads before a capture) and waited -
//! or, under the greedy chain (`wait` off), left running for the chained step to queue behind
def private crd_launch_seg(var r : CudRdec; cmd : CrdCmd; seg, nrows : int64; logits_on, gathered, unsplit : bool; wait : bool = true; cut : bool = false) {
    if (cut) {
        *unsafe(reinterpret<uint?>(r.cut_mark_host)) = 0u
    }
    if (r.token_steps == 0l || cud_launch_timing_on()) {
        crd_run_cmd(r, cmd, seg, nrows, logits_on, gathered, unsplit)
    } else {
        let key = crd_ensure_graph(r, cmd, seg, nrows, logits_on, gathered, unsplit)
        if (!cuda_graph_launch(r.graphs[key], g_cud.stream)) {
            panic("dasLLAMA cuda resident: the {cmd} command did not launch: {cuda_last_error()}")
        }
    }
    dec_lap(DecClock.seg_launch)
    rdec_after_launch()
    dec_lap(DecClock.offer)
    return if (!wait)
    if (cut && crd_cut_wait(r)) {
        dec_lap(DecClock.seg_wait)
        return
    }
    if (!cud_sync()) {
        panic("dasLLAMA cuda resident: the {cmd} command failed on the device (segment {seg}): {cuda_last_error()}")
    }
    if (cut) {
        panic("dasLLAMA cuda resident: the {cmd} command's segment {seg} ended with its cut's mark unset")
    }
    dec_lap(DecClock.seg_wait)
}

let private CRD_CUT_WAIT_LIMIT_US = 60_000_000   //! a cut's mark this late is the device's fault to say: the stream's own wait names it

//! the wait for a cut segment's end with no driver call: the segment's last kernel sets the mapped mark word, which the host
//! reads in place until it changes; false past the limit
def private crd_cut_wait(r : CudRdec) : bool => unsafe(spin_wait_word(r.cut_mark_host, 0u, CRD_CUT_WAIT_LIMIT_US))

let private CRD_TG_SEG = 255l   //! the graph key's segment field for the token's one graph

//! whether host layer `l`'s hits ride the token graph: a pool whose chain keeps a fixed region count
def private crd_tg_hits(r : CudRdec; l : int64) : bool => l >= 0l && l < long_length(r.hot) && r.hot[l].on && r.hot[l].fixed

//! whether the token command runs as one graph: the knob, and every host layer's pool - where it has one - a fixed chain
def private crd_tg_on(r : CudRdec) : bool {
    return false if (g_env_vulkan.cuda_token_graph == 0l || r.tg_flag_host == null || r.cut_mark_host == null || r.nseg < 2l)
    for (seg in range64(r.nseg - 1l)) {
        let l = r.seg_layer[seg]
        return false if (l < long_length(r.hot) && r.hot[l].on && !r.hot[l].fixed)
    }
    return true
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-token-graph")]
def private crd_tg_record(var r : CudRdec; nrows : int64; logits_on, gathered, unsplit : bool) {
    var s = g_cud.stream
    r.tg_rec_dev = r.tg_dev
    for (seg in range64(r.nseg)) {
        r.cut_mark_val = uint(seg * 2l + 1l)
        r.tg_rec_l = r.seg_layer[seg]
        crd_run_cmd(r, CrdCmd.token, seg, nrows, logits_on, gathered, unsplit)
        if (seg + 1l < r.nseg) {
            let l = r.seg_layer[seg]
            if (crd_tg_hits(r, l)) {
                if (!r.tg_rec_dev) {   // the device's own select wrote the records: nothing of the host's to wait
                    cud_wait(s, r.tg_flag_dev, r.cut_mark_dev, 0, uint(seg * 2l + 1l), 1)
                }
                crd_hot_chain(r, s, r.hot[l], r.k, nrows, true, !r.tg_rec_dev)
                cud_mark(s, r.cut_mark_dev, 0, uint(seg * 2l + 2l))
            }
            if (!r.tg_rec_dev) {   // the next segment opens on the wait and the sum's copy as one kernel (`crd_host_sums_up`)
                cud_wait(s, r.tg_flag_dev, r.cut_mark_dev, 0, uint(seg * 2l + 2l), 1)
            }
        }
    }
    r.tg_rec_dev = false
    r.cut_mark_val = 1u
}

let private CRD_KEY_QSA_DENSE = 1l << 41l   //! the command's indexer layers on the plain stamp, their keys stored alone
let private CRD_KEY_DEV_PICKS = 1l << 40l   //! the token graph's form with the picks on the device

//! whether the token's one graph makes a routed layer's picks on the device: every host layer's cache is the ring on a fixed
//! chain, and the ring select's stamp serves the model's experts
def private crd_tg_dev(r : CudRdec) : bool {
    return false if (g_env_vulkan.cuda_dev_picks == 0l || r.rtbl_host == null || r.dpick_host == null || r.rtbl_dev == 0ul || r.dpick_dev == 0ul)
    for (seg in range64(r.nseg - 1l)) {
        let l = r.seg_layer[seg]
        return false if (!crd_tg_hits(r, l) || !r.hot[l].ring)
    }
    return cud_topk_ring_ensure(r.ne) && ensure_wait_words() && ensure_words_mark()
}

//! the token's one graph, captured on its key's first replay
def private crd_tg_ensure_graph(var r : CudRdec; nrows : int64; logits_on, gathered, unsplit : bool) : int64 {
    let key = (crd_graph_key(CrdCmd.token, CRD_TG_SEG, nrows, 0l, logits_on, gathered, unsplit, r.attn_far)
        | int64((r.wide_fp4 ? CRD_KEY_WIDE_FP4 : 0) | (r.wide_tile ? CRD_KEY_WIDE_TILE : 0)) | (r.tg_dev ? CRD_KEY_DEV_PICKS : 0l)
        | (r.qsa_dense ? CRD_KEY_QSA_DENSE : 0l))
    return key if (key_exists(r.graphs, key))
    for (seg in range64(r.nseg - 1l)) {   // the hit chains' classes load ahead of the capture: a module load inside a capture invalidates it
        let l = r.seg_layer[seg]
        if (crd_tg_hits(r, l)) {
            let H & = unsafe(r.hot[l])
            verify(ensure_cls_q8k_rq() && ensure_cls_dn_rq() && ensure_q8k_actrq_cls() && ensure_q8_actrq_cls()
                && cud_gemv_rskip_ensure(H.f1) && cud_gemv_rskip_ensure(H.f3) && cud_gemv_rskip_ensure(H.f2), "cud decode: the hit chain's classes must load on a live device")
        }
    }
    verify(ensure_wait_word() && ensure_mark_word(), "cud decode: the token graph's wait and mark must load on a live device")
    let g = cuda_graph_capture(g_cud.stream) {
        crd_tg_record(r, nrows, logits_on, gathered, unsplit)
    }
    if (g == null) {
        panic("dasLLAMA cuda resident: the token's one graph did not capture ({nrows} rows): {cuda_last_error()}")
    }
    r.graphs[key] = g
    return key
}

//! the host's word set to `v`: the device's wait at `v` goes on
def private crd_tg_post(r : CudRdec; v : int64) {
    *unsafe(reinterpret<uint?>(r.tg_flag_host)) = uint(v)
}

//! the wait for the device's word to reach `want` (the word only grows), read in place; false past the limit
def private crd_tg_wait(r : CudRdec; want : uint) : bool {
    unsafe {
        var word = reinterpret<uint?>(r.cut_mark_host)
        var cur = *word
        while (cur < want) {
            return false if (!spin_wait_word(r.cut_mark_host, cur, CRD_CUT_WAIT_LIMIT_US))
            cur = *word
        }
    }
    return true
}

[cold_path]
def private crd_tg_fail(r : CudRdec; seg : int64; what : string) {
    crd_tg_post(r, 4294967295l)   // every wait of the graph passes: the device runs the token out, and the stream's own wait returns
    let ended = cud_sync()
    panic("dasLLAMA cuda resident: the token graph's device side did not reach {what} of segment {seg} (the stream's own wait: {ended ? "ended" : cuda_last_error()})")
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-token-graph")]
def private crd_launch_token(var r : CudRdec; nrows : int64; logits_on, gathered, unsplit : bool; host : block<(l : int64) : void>) {
    unsafe {
        var cw = reinterpret<uint?>(r.cut_mark_host)
        cw[0] = 0u
        cw[1] = 0u
    }
    r.tg_dev = nrows == 1l && crd_tg_dev(r)
    if (r.tg_dev) {   // the first two host layers' ring rows; a later one settles two steps ahead, behind a step's offers
        rdec_dev_table(r.seg_layer[0])
        if (r.nseg > 2l) {
            rdec_dev_table(r.seg_layer[1])
        }
    }
    crd_tg_post(r, 0l)
    let key = crd_tg_ensure_graph(r, nrows, logits_on, gathered, unsplit)
    if (!cuda_graph_launch(r.graphs[key], g_cud.stream)) {
        panic("dasLLAMA cuda resident: the token's one graph did not launch: {cuda_last_error()}")
    }
    dec_lap(DecClock.seg_launch)
    for (seg in range64(r.nseg - 1l)) {
        let l = r.seg_layer[seg]
        if (!crd_tg_wait(r, uint(seg * 2l + 1l))) {
            crd_tg_fail(r, seg, "the cut")
        }
        dec_lap(DecClock.seg_wait)
        dec_count(DecCount.segments, 1l)
        r.tg_seg = seg
        r.tg_posted = false
        invoke(host, l)
        let hits = crd_tg_hits(r, l)
        if (hits && !r.tg_posted && !r.tg_dev) {   // a host step that submitted no hit chain: every region marked empty
            crd_hot_stage(r, r.hot[l], l, 0l, r.k, null, null, true)
            crd_tg_post(r, seg * 2l + 1l)
        }
        crd_tg_post(r, seg * 2l + 2l)
        dec_lap(DecClock.tail)
        if (hits && !crd_tg_wait(r, uint(seg * 2l + 2l))) {
            crd_tg_fail(r, seg, "the hits' end")
        }
        dec_lap(DecClock.hit_wait)
        cud_ring_host_guards(hits)
        cud_ring_freeze(r.tg_dev && seg + 2l < r.nseg ? r.seg_layer[seg + 1l] : -1l)   // the device is on its way to the next host layer's row
        rdec_after_launch()
        cud_ring_freeze(-1l)
        cud_ring_host_guards(false)
        if (r.tg_dev && seg + 3l < r.nseg) {
            rdec_dev_table(r.seg_layer[seg + 2l])
        }
        dec_lap(DecClock.offer)
    }
    if (!cud_sync()) {
        panic("dasLLAMA cuda resident: the token's one graph failed on the device: {cuda_last_error()}")
    }
    dec_lap(DecClock.seg_wait)
    dec_count(DecCount.segments, 1l)
    var gave_up, host_word : uint
    unsafe {
        gave_up = reinterpret<uint?>(r.cut_mark_host)[1]
        host_word = *reinterpret<uint?>(r.tg_flag_host)
    }
    if (gave_up != 0u) {
        panic("dasLLAMA cuda resident: the token graph's device side gave up its wait for the host's word to reach {gave_up} (segment {(gave_up - 1u) / 2u}'s {(gave_up & 1u) != 0u ? "hit records" : "routed sum"}); the host's word ended at {host_word}")
    }
}

//! the command over the in block's rows, a segment at a time with the host's routed sums between (`host(l)` after the segment that
//! cut at layer `l`); the stream synced after each, so the out block holds the rows at the end; `maxcnt` the rows' widest key
//! count, which picks the attention's unsplit form under the unsplit position
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def private crd_launch(var r : CudRdec; cmd : CrdCmd; nrows : int64; logits_on, gathered : bool; maxcnt : int64; wait : bool; host : block<(l : int64) : void>) {
    r.cmd_serial++
    crd_window_release(r)
    let one_graph = r.tg_ask
    r.tg_ask = false
    let unsplit = r.unsplit_on && maxcnt < RD_UNSPLIT_POS
    r.attn_far = crd_far_row(r, cmd, nrows, maxcnt)
    if (r.attn_far != CrdFar.row) {
        r.far_steps++
    }
    if (r.nseg == 0l) {
        crd_segments_setup(r)
    }
    let nseg = cmd == CrdCmd.draft ? ((r.hc && r.head.experts_host) ? 2l : 1l) : r.nseg   // the chain's draft cuts once, at the head's routed layer, where the host sums its experts
    crd_moe_form(r, cmd == CrdCmd.draft ? 1l : nrows)
    r.qsa_dense = r.qsa && cmd == CrdCmd.token && maxcnt <= r.qsa_keep * r.qsa_ratio + r.qsa_ratio - 1l && cud_alt(CUD_ALT_QSA_DENSE_ROWS)
    let selected = r.sel_ask && r.sel_ask_rows == nrows   // the selection stands in for the rows' logits: the command lands the picks alone
    r.ch.landed = 0
    dec_clock_open(g_env_gpu.gpu_dec_clock)
    if (one_graph && cmd == CrdCmd.token && wait && r.token_steps > 0l && !cud_launch_timing_on() && crd_tg_on(r)) {   // the first step runs a segment at a time, plainly: a kernel's first load may wait the stream, which a device waiting the host never clears
        if (!r.tg_said) {
            r.tg_said = true
            to_log(LOG_INFO, "dasLLAMA cuda resident: the token command runs as one graph - {r.nseg} segments, the device waiting the host's hit records and routed sums on a mapped word (DASLLAMA_CUDA_TOKEN_GRAPH=0 runs a segment a launch)\n")
        }
        r.tg_serial = r.cmd_serial
        crd_launch_token(r, nrows, logits_on && !selected, gathered, unsplit, host)
        r.tg_serial = 0l
    } else {
        for (seg in range64(nseg)) {
            crd_launch_seg(r, cmd, seg, nrows, logits_on && !selected, gathered, unsplit, wait || seg + 1l < nseg || selected, seg + 1l < nseg)
            dec_count(DecCount.segments, 1l)
            if (seg + 1l < nseg) {
                invoke(host, cmd == CrdCmd.draft ? r.n_layers : r.seg_layer[seg])
                dec_lap(DecClock.tail)
            }
        }
    }
    r.token_steps++
    if (unsplit) {
        r.unsplit_steps++
    }
    r.sel_landed = 0l
    if (selected) {
        r.sel_ask = false
        var pcs = GkClsSelArgs(vocab = uint(r.vocab))
        enc_cls_select(g_cud.stream, fixed_array(r.logits, r.sel_words_dev, r.sel_hdr_dev, r.sel_ids_dev, r.sel_vals_dev, r.sel_rec_dev), pcs, nrows)
        verify(cud_sync(), "cud decode: the selection did not land")
        r.sel_landed = nrows
    }
    dec_clock_close()
}

//! RdecSelAskFn: the next command of `nrows` rows lands its selection (`words` SEL_WORDS a row) in place of its logits rows
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def cud_rdec_sel_ask(nrows : int64; words : array<uint>) : bool {
    return false if (g_crd == null || !g_crd.ready)
    var r & = unsafe(*g_crd)
    verify(nrows >= 1l && nrows <= r.nb && long_length(words) >= SEL_WORDS * nrows, "cud_rdec_sel_ask: rows past the per-row planes, or words short of them")
    let wp = unsafe(addr<void?>(words[0]))
    unsafe(memcpy(r.sel_words_host, wp, SEL_WORDS * 4l * nrows))
    r.sel_ask = true
    r.sel_ask_rows = nrows
    return true
}

//! RdecSelLandingFn: the last command's selection, pointers into the mapped landing; rows = 0 where the command landed its rows or picks
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def cud_rdec_sel_landing() : SelLanding {
    var l : SelLanding
    return l if (g_crd == null)
    var r & = unsafe(*g_crd)
    r.sel_ask = false   // an ask no command took dies here, never on a later command
    return l if (r.sel_landed == 0l)
    unsafe {
        l.rows = r.sel_landed
        l.cap = SEL_CAP
        l.recent_cap = SEL_RECENT
        l.hdr = reinterpret<uint const?>(r.sel_hdr_host)
        l.ids = reinterpret<uint const?>(r.sel_ids_host)
        l.vals = reinterpret<float const?>(r.sel_vals_host)
        l.rec = reinterpret<float const?>(r.sel_rec_host)
    }
    return l
}

//! RdecSelLandRowsFn: the rows the selection stood in for, off the device's logits plane (intact until the next command)
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing")]
def cud_rdec_sel_land_rows(row0, nrows : int64; var dst : array<float>) {
    verify(g_crd != null && g_crd.sel_landed > 0l && row0 + nrows <= g_crd.sel_landed && long_length(dst) >= g_crd.vocab * nrows, "cud_rdec_sel_land_rows: no selection landed these rows, or the destination is short")
    let r & = unsafe(*g_crd)
    let dp = unsafe(addr<void?>(dst[0]))
    cuda_memcpy_dtoh(dp, r.logits + uint64(row0 * r.vocab * 4l), uint64(nrows * r.vocab * 4l), g_cud.stream)
    verify(cud_sync(), "cud decode: the late logits landing did not land")
}

//! RdecTokenSeqFn: the short window's peel on a recurrent model - `nrows` consecutive rows of the selected region from `pos` through
//! the one-row step, each row's ring image the one the row before it wrote, the last row's logits landed
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-peel")]
def cud_rdec_token_seq(x : array<float>; cossin : array<float>; pos, nrows : int64; var logits : array<float>) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready, "cud_rdec_token_seq before prepare/set_cls")
    var r & = unsafe(*g_crd)
    verify(nrows >= 2l && nrows <= r.nb && long_length(x) >= r.dim * nrows && long_length(cossin) >= r.cos_elems * nrows && long_length(logits) >= r.vocab,
        "cud_rdec_token_seq: the row count is outside the per-row planes, the rows short of it, or the logits row short")
    for (i in range64(nrows)) {
        crd_step(r, x, i * r.dim, cossin, i * r.cos_elems, pos + i, pos + i + 1l, -1l, i == nrows - 1l)
    }
    crd_logits_out(r, logits)
    r.pf_head_rows = 0l   // the in-order rows warm no head row
}

//! RdecKvXferFn: every span's rows between the host cache and the selected region's mirror as one run of copies on the stream, one wait at the end
[arch(at="../ARCHITECTURE_ENGINE_SERVING.md#device-home-pool")]
def cud_rdec_kv_xfer(var spans : array<RdecKvSpan>; up : bool) : bool {
    crd_chain_settle()
    return false if (g_crd == null || !g_crd.ready)
    for (sp in spans) {
        if (up) {
            cud_rdec_kv_sync(sp.l, sp.row0, sp.nrows, sp.kp, sp.vp)
        } else {
            crd_kv_read_queue(sp.l, sp.row0, sp.nrows, sp.kp, sp.vp)
        }
    }
    verify(cud_sync(), "cud decode: the pool's K/V move did not land")
    return true
}

//! the plan's device weight bytes (`rdec_note_weight_bytes`'s seat): the first token's wall is read against them
def cud_rdec_note_weight_bytes(bytes : int64) {
    if (g_crd != null) {
        g_crd.weight_bytes = bytes
    }
}

def private crd_no_host(l : int64) {
    panic("dasLLAMA cuda resident: a host layer's cut at layer {l} on a command with no host callback (the token seat serves a model with no host layers)")
}

//! one position's step: the token block (its region the selected one), the id, the rope row and (with no id) the x row written
//! into the mapped in block, the chain, the pick and the asked logits read off the mapped out block
def private crd_step(var r : CudRdec; x : array<float>; xoff : int64; cossin : array<float>; coff : int64; pos, cnt, token : int64; logits_on : bool) {
    let gathered = token >= 0l
    unsafe {
        var w = reinterpret<uint?>(r.in_host)
        var tm = reinterpret<TokMeta?>(r.in_host)
        *tm = TokMeta(pos = uint(pos), cnt = uint(cnt), mirbase = crd_mir_lo(r, r.region), mirhi = crd_mir_hi(r, r.region), parity = crd_tok_parity(r, r.region), dnslot = uint(r.region))
        w[CRD_IN_ID_WORD] = gathered ? uint(token) : 0u
        memcpy(addr<void?>(w[CRD_IN_HDR_WORDS]), addr<void?>(cossin[coff]), r.cos_elems * 4l)
        if (!gathered) {
            memcpy(addr<void?>(w[int64(CRD_IN_HDR_WORDS) + r.cos_elems]), addr<void?>(x[xoff]), r.dim * 4l)
        }
    }
    let chain = r.ch.ask
    r.ch.ask = false
    let chained = chain && crd_chain_ready(r, pos + 1l, cnt, logits_on, gathered)
    crd_launch(r, CrdCmd.token, 1l, logits_on, gathered, cnt, !chained) $(l : int64) {
        crd_no_host(l)
    }
    if (r.hybrid) {
        crd_dn_advance(r, r.region)
    }
    crd_served(r, 1l)
    if (gathered) {
        r.tok_gathered++
    }
    if (chained) {   // the next step queues behind this one on the stream before this one's landing is waited
        crd_chain_submit(r, pos + 1l, logits_on)
        verify(cuda_event_synchronize(r.ch_landed[r.ch.slot]), "cud decode: the running step's landing did not sync")
        r.ch.pred = crd_landed_pick(r)
    }
}

//! the out block's post-norm row `row` of the last command into `dst` (`RdecLandCarryFn`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-transfer-queue")]   //! per token, reached through the tier's registered seat
def cud_rdec_land_carry(row : int64; var dst : array<float>) {
    crd_chain_settle()
    assert(g_crd != null && g_crd.carry, "cud_rdec_land_carry on a driver prepared without the carry")
    let r & = unsafe(*g_crd)
    assert(row >= 0l && row < r.nb && long_length(dst) >= r.hid_w, "cud_rdec_land_carry: the row is past the landed rows, or the destination is short of a row")
    unsafe {
        var w = reinterpret<float?>(r.out_host)
        memcpy(addr<void?>(dst[0]), addr<void?>(w[r.out_hid_word + row * r.hid_w]), r.hid_w * 4l)
    }
}

//! The trunk classifier over `nrows` rows of a feed in its plane's requant (`cud_rdec_rq_rows` under `cud_rdec_cls_fmt`) into `y`,
//! [nrows][vocab], on the caller's stream: a dependant's launch - the block drafter's draft rows
def cud_rdec_cls_rows(var s : void?; xq, xs, y : uint64; nrows : int64) {
    let r & = unsafe(*g_crd)
    crd_gemv(s, r.cls_fmt, r.cls_regs, xq, xs, y, r.dim, r.vocab, 0u, 1l, uint(nrows), uint(r.vocab))
}

//! the trunk classifier plane's format
def cud_rdec_cls_fmt : int => g_crd.cls_fmt

//! `elems` floats of `src` requantized into the feed a plane of format `fmt` reads, on the caller's stream
def cud_rdec_rq_rows(var s : void?; fmt : int; src, outq, outs : uint64; elems : int64; rows : int64 = 0l) {
    crd_rq_rows(s, fmt, src, outq, outs, elems, rows)
}

//! The block drafter's capture rows for trunk layers `layers` (empty = off), copied to a pinned host block as each layer closes (a
//! host-experts layer at its resume, a per-layer-embedding layer past its branch); the captured graphs go. False where the driver
//! cannot capture a layer: a hyper-connection chain closes its residual elsewhere (`RdecBlockCapsArmFn`)
[cold_path]
def cud_rdec_block_caps_arm(layers : array<int64>) : bool {
    crd_chain_settle()
    return false if (g_crd == null || !g_crd.ready)
    var r & = unsafe(*g_crd)
    crd_caps_free(r)
    crd_graphs_drop(r)
    return true if (empty(layers))
    let why = (r.hc ? "the hyper-connection chain closes a layer's residual in its wide rows, which this home's commands do not capture"
        : (rdec_caps_slots(layers, r.n_layers, r.cap_slots) ? "" : "a capture layer is off the trunk"))
    if (!empty(why)) {
        rdec_caps_decline_say("cuda", long_length(layers), why)
        return false
    }
    let cb = cuda_mem_alloc_host_mapped(uint64(long_length(layers) * CRD_NB * r.dim * 4l))
    if (cb.host == null) {
        r.cap_slots |> clear()
        rdec_caps_decline_say("cuda", long_length(layers), "the pinned host block for the rows did not allocate ({cuda_last_error()})")
        return false
    }
    r.cap_host = cb.host
    r.cap_n = long_length(layers)
    return true
}

//! The capture rows `row0 .. row0 + n - 1` of the last token or verify command (`window` false: its rows) or prefill call
//! (`window` true: the call's rows, the segments back to back) into `img`, [row][slot][dim] (`RdecBlockCapsRowsFn`)
def cud_rdec_block_caps_rows(window : bool; row0, n : int64; var img : array<float>) {
    crd_chain_settle()
    assert(g_crd != null && g_crd.cap_n > 0l, "cud_rdec_block_caps_rows on a driver with no capture armed")
    let r & = unsafe(*g_crd)
    let stride = window ? r.cap_win_rows : CRD_NB
    let host = window ? r.cap_win_host : r.cap_host
    assert(row0 >= 0l && row0 + n <= stride && long_length(img) >= n * r.cap_n * r.dim, "cud_rdec_block_caps_rows: the rows are past the captured rows, or the image is short of them")
    rdec_caps_unpack(host, stride, r.cap_n, r.dim, row0, n, img)
}

//! the head rows' token blocks and rope rows into the in block's head slots: head row i at position `pos0 + i` of the selected region
def private crd_stage_head_rows(r : CudRdec; hcos : array<float>; pos0, nrows : int64) {
    unsafe {
        var w = reinterpret<uint?>(r.in_host)
        var hm = reinterpret<TokMeta?>(addr<void?>(w[CRD_IN_HTOK_WORD]))
        for (i in range64(nrows)) {
            hm[i] = TokMeta(pos = uint(pos0 + i), cnt = uint(pos0 + i + 1l), parity = 0u, mirbase = crd_mir_lo(r, r.region), mirhi = crd_mir_hi(r, r.region), dnslot = uint(r.region))
        }
        memcpy(addr<void?>(w[crd_in_hcos_word(r)]), addr<void?>(hcos[0]), r.cos_elems * 4l * nrows)
    }
}

//! the draft's and the verify's witnesses: `rows` trunk rows (`trunk`) and head rows (`head`) whose token row the device
//! gathered off its id
def private crd_count_gathers(var r : CudRdec; gathered : bool; rows : int64; trunk, head : bool) {
    return if (!gathered)
    r.nrow_emb_gathered += trunk ? rows : 0l
    r.head_emb_gathered += head ? rows : 0l
}

//! one NextN draft at head row `row` of the selected region (`RdecDraftFn`): the token's id
//! (or its row) and the carry go into the in block's head slots, the draft command runs, the pick and the asked logits come off the
//! out block; the hidden lands as the carry's row 0. On the chain the carry is the wide residual and `experts` sums the head's picks
//! between the draft's two segments
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-draft-head"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]   //! per draft, reached through the tier's registered seat
def cud_rdec_draft(x : array<float>; token : int64; h : array<float>; cossin : array<float>; row : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 {
    crd_chain_settle()
    return -1l if (g_crd == null || !g_crd.ready || !g_crd.head_on || !g_crd.carry)
    var r & = unsafe(*g_crd)
    assert(row >= 0l, "cud_rdec_draft: a negative head row")
    let gathered = token >= 0l && r.emb_blk >= 0l
    verify((gathered || long_length(x) >= r.dim) && long_length(h) >= r.hid_w, "cud_rdec_draft: neither a token id the device gathers nor a row, or the carry short of a row")
    unsafe {
        var w = reinterpret<uint?>(r.in_host)
        w[CRD_IN_ID_WORD] = gathered ? uint(token) : 0u
        if (!gathered) {
            memcpy(addr<void?>(w[crd_in_hemb_word(r)]), addr<void?>(x[0]), r.dim * 4l)
        }
        memcpy(addr<void?>(w[crd_in_hrow_word(r)]), addr<void?>(h[0]), r.hid_w * 4l)
    }
    crd_stage_head_rows(r, cossin, row, 1l)
    crd_launch(r, CrdCmd.draft, 1l, !pick_only, gathered, row + 1l, true) $(l : int64) {
        unsafe {
            crd_hot_zero(r, l); invoke(experts, l, reinterpret<float const?>(r.hx_host), reinterpret<float const?>(r.hlog_host), reinterpret<float?>(r.hacc_host))
        }
    }
    r.drafts++
    crd_count_gathers(r, gathered, 1l, false, true)
    if (pick_only) {
        return crd_landed_pick(r)
    }
    crd_logits_out(r, logits)
    return crd_landed_pick(r)
}

//! the drafts the driver served in this process
def cud_rdec_drafts : int64 => g_crd != null ? g_crd.drafts : 0l

//! the same-slab verifies the driver served in this process
def cud_rdec_verifies : int64 => g_crd != null ? g_crd.verifies : 0l

//! the rows a same-slab verify steps at once (`install_rdec_verify`'s `rows` seat): the depth plus one the driver was prepared for,
//! 0 where the head is off the device
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def cud_rdec_verify_rows : int64 {
    return 0l if (g_crd == null || !g_crd.ready || g_crd.verify_rows < 2l)
    var r & = unsafe(*g_crd)
    //! a per-layer-embedding trunk's verify gathers its rows' side rows on the device: the seat hands it none
    return 0l if (r.ple > 0l && !(crd_emb_on(r) && r.ple_gpu && crd_side_gather_on(r)))
    return r.verify_rows if (!r.head_planned)   // a trunk with no head: the rows a block drafter's round steps with no head row
    let why = (!r.head_on || !r.carry ? "the NextN head is off the device (the load log names why)"
        : (r.hc && r.ngram && r.roll_dev == 0ul ? "the n-gram ring's verify rows commit with the recurrent rows' records, and this chain has no recurrent layer to keep them" : ""))
    if (!empty(why)) {
        if (!r.v_said) {
            r.v_said = true
            rdec_v_decline(why)
        }
        return 0l
    }
    return r.verify_rows
}

//! Whether the last served verify landed the rows' logits (the tier's `landed_logits` seat)
def cud_rdec_verify_landed_logits : bool => g_crd != null && g_crd.verify_landed_logits

var private g_crd_dev_ids = 0ul   //! the next verify's draft rows' ids on the device (rows 1 ..), 0 = the host's
var private g_crd_dev_ids_n = 0l

//! whether the N-row verify takes its draft rows' ids off the device: it gathers the rows itself
def cud_rdec_verify_takes_dev_ids : bool => g_crd != null && g_crd.ready && g_crd.emb_blk >= 0l && cud_rdec_verify_rows() >= 2l

//! the next verify gathers rows 1 .. `n` off the `n` id words at device `ids`, which a launch queued ahead of it writes: the
//! stream orders the copy into the in block behind that launch and ahead of the command's own read of it
def cud_rdec_verify_dev_ids(ids : uint64; n : int64) {
    g_crd_dev_ids = ids
    g_crd_dev_ids_n = n
}

//! the same-slab verify of `n` rows at `pos` in the selected region (`RdecVerifyFn`): the rows' token blocks at their positions, the
//! head rows' a position below, both rope sets, the rows (or their ids) and the pre-draft carry into the in block, the verify command,
//! then every row's pick, hidden and - unless `pick_only` - logits off the out block; a hybrid's region moves on `n` rows
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]   //! per speculative round, reached through the tier's registered seat
def cud_rdec_verify(x, cossin, hemb, hcos, h0, side : array<float>; ids : array<int64>; pos, n : int64; pick_only : bool; var logits : array<float>; var picks : array<int64>; var hid : array<float>; experts : RdecHostExpertsRowsFn) : bool {
    let vt0 = ref_time_ticks()   // clock: control - the verify's wall for the stats seat, never a decision
    crd_state_settle()
    g_crd_verify_settle_us += get_time_nsec(vt0) / 1000l
    return false if (n < 2l || n > cud_rdec_verify_rows())
    var r & = unsafe(*g_crd)
    let dim = r.dim
    let plain = empty(hcos)   // no head rope rows: a block drafter's round steps the trunk rows alone
    return false if (!plain && (!r.head_on || !r.carry))
    verify((plain || pos >= 1l) && long_length(logits) >= n * r.vocab && long_length(picks) >= n && long_length(hid) >= n * r.hid_w,
        "cud_rdec_verify: a verify below row 1 (the head's first row is pos - 1), or a landing short of its rows")
    verify(!r.hc || (!plain && (!r.ngram || long_length(side) >= n * r.ngram_ind)),
        "cud_rdec_verify: the hyper-connection chain steps no verify without its head rows, nor without every row's side row")
    let gathered = r.emb_blk >= 0l && long_length(ids) >= n && !r.hc   //! the chain gathers no row on the device
    verify(gathered || (long_length(x) >= dim * n && (plain || long_length(hemb) >= dim * n)), "cud_rdec_verify: the rows are short, and the device gathers no row")
    let reg = r.region
    let par = r.hybrid ? r.dn_parity[reg] : 0
    unsafe {
        var w = reinterpret<uint?>(r.in_host)
        var tm = reinterpret<TokMeta?>(r.in_host)
        for (i in range64(n)) {
            tm[i] = TokMeta(pos = uint(pos + i), cnt = uint(pos + i + 1l), mirbase = crd_mir_lo(r, reg), mirhi = crd_mir_hi(r, reg),
                parity = uint(par), dnslot = uint(reg))   //! one ring image the verify: the recurrent step's `SEQ` stamp reads the first row's
            w[int64(CRD_IN_ID_WORD) + i] = gathered ? uint(ids[i]) : 0u
        }
        memcpy(addr<void?>(w[CRD_IN_HDR_WORDS]), addr<void?>(cossin[0]), r.cos_elems * 4l * n)
        if (!gathered) {
            memcpy(addr<void?>(w[int64(CRD_IN_HDR_WORDS) + r.cos_elems * n]), addr<void?>(x[0]), dim * 4l * n)
            if (!plain) {
                memcpy(addr<void?>(w[crd_in_hemb_word(r)]), addr<void?>(hemb[0]), dim * 4l * n)
            }
        }
        if (!plain) {
            memcpy(addr<void?>(w[crd_in_hrow_word(r)]), addr<void?>(h0[0]), r.hid_w * 4l)
        }
        if (r.ngram && !crd_side_ctx_take(r, n)) {
            memcpy(r.side_host, addr<void?>(side[0]), r.ngram_ind * 4l * n)
        }
    }
    if (!plain) {
        crd_stage_head_rows(r, hcos, pos - 1l, n)
    }
    r.verify_landed_logits = !pick_only
    if (g_crd_dev_ids != 0ul) {
        if (gathered) {
            cuda_memcpy_dtod(r.in_dev + uint64((int64(CRD_IN_ID_WORD) + 1l) * 4l), g_crd_dev_ids, uint64(min(n - 1l, g_crd_dev_ids_n) * 4l), g_cud.stream)
        }
        g_crd_dev_ids = 0ul
    }
    let lt0 = ref_time_ticks()   // clock: control - the command's wall for the stats seat
    crd_launch(r, plain ? CrdCmd.verify_plain : CrdCmd.verify, n, !pick_only, gathered, pos + n, true) $(l : int64) {
        unsafe {
            crd_hot_zero(r, l); invoke(experts, l, reinterpret<float const?>(r.hx_host), reinterpret<float const?>(r.hlog_host), reinterpret<float?>(r.hacc_host), 0l, n)
        }
    }
    g_crd_verify_cmd_us += get_time_nsec(lt0) / 1000l
    crd_count_gathers(r, gathered, n, true, !plain)
    crd_stall_check(r)
    unsafe {
        let pk = reinterpret<uint?>(r.out_host)
        let lw = reinterpret<float?>(r.out_host)
        for (i in range64(n)) {
            if (int64(pk[i]) >= r.vocab) {
                panic("dasLLAMA cuda resident: the device landed no pick for verify row {i} ({pk[i]} of a {r.vocab} vocab)")
            }
            picks[i] = int64(pk[i])
        }
        if (!pick_only) {
            memcpy(addr<void?>(logits[0]), addr<void?>(lw[CRD_OUT_LOGITS_WORDS]), r.vocab * 4l * n)
        }
        memcpy(addr<void?>(hid[0]), addr<void?>(lw[r.out_hid_word]), r.hid_w * 4l * n)
    }
    if (r.hybrid) {
        if (r.roll_dev != 0ul) {   //! the slots stand as the verify found them: its rows are records until the next seat's commit
            r.roll_region = reg
            r.dn_pend = n
        } else {
            crd_dn_advance(r, reg)   //! one flip a verify: its rows' ring advances all land in the image the first row did not read
            r.roll_region = -1l
        }
        r.roll_vrows = n
    }
    crd_served(r, n)
    r.verifies++
    g_crd_verify_us += get_time_nsec(vt0) / 1000l
    g_crd_verify_logits += pick_only ? 0l : 1l
    return true
}

//! RdecLogitsRowsFn: rows of the last command's logits off the device plane, where a command that landed picks alone left them
def cud_rdec_logits_rows(row0, nrows : int64; var dst : array<float>) {
    cud_bind()
    verify(g_crd != null && g_crd.ready && row0 >= 0l && row0 + nrows <= CRD_NB && long_length(dst) >= g_crd.vocab * nrows,
        "cud_rdec_logits_rows: no driver, rows past the command's, or a destination short of them")
    let r & = unsafe(*g_crd)
    cuda_memcpy_dtoh(unsafe(addr<void?>(dst[0])), r.logits + uint64(row0 * r.vocab * 4l), uint64(nrows * r.vocab * 4l), g_cud.stream)
    verify(cud_sync(), "cud decode: the late logits rows did not land")
}

var private g_crd_verify_us = 0l
var private g_crd_verify_settle_us = 0l
var private g_crd_verify_cmd_us = 0l

//! the verifies' wall split: the settle ahead of the command (the last verify's recurrent commit), and the command itself
def cud_rdec_verify_split : tuple<settle_us : int64; cmd_us : int64> => (settle_us = g_crd_verify_settle_us, cmd_us = g_crd_verify_cmd_us)
var private g_crd_verify_logits = 0l

//! the same-slab verifies that landed their rows' logits (the rest landed the rows' picks alone)
def cud_rdec_verify_logits : int64 => g_crd_verify_logits

//! the wall time the same-slab verifies took since the process began, their waits and landings included
def cud_rdec_verify_us : int64 => g_crd_verify_us

//! the same-slab verify's reject (`RdecRollbackFn`): the selected region keeps the verify's rows 0 .. `a` alone - the commit the
//! next seat runs applies that many records, no copy and no wait here
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]   //! per rejected round, reached through the tier's registered seat
def cud_rdec_rollback(a : int64) : bool {
    cud_bind()
    return false if (g_crd == null || !g_crd.ready || !g_crd.hybrid || g_crd.roll_dev == 0ul)
    var r & = unsafe(*g_crd)
    return false if (r.region != r.roll_region || r.dn_pend <= 0l || a < 0l || a + 1l >= r.roll_vrows)
    r.dn_pend = a + 1l
    cud_rdec_commit_kick()
    return true
}

var private g_crd_commit_busy = false     //! an early commit's launches may still run on the device's commit stream

//! the early commit caught up: every seat that reads or steps the recurrent slots waits here first
def private crd_commit_join {
    if (g_crd_commit_busy) {
        g_crd_commit_busy = false
        if (!cuda_stream_synchronize(g_cud.commit)) {
            panic("dasLLAMA cuda resident: the early recurrent commit did not land: {cuda_last_error()}")
        }
    }
}

//! the last verify's kept rows applied to its region's slots: every recurrent layer's scan again over that many of its convolved
//! rows, this time writing the slot's state, and the ring's tail off its projected rows into the image the verify did not read;
//! the region's parity flips once. Unwaited - the stream orders the next command behind it; `early` launches it on the side
//! stream instead, where it runs beside whatever the main stream takes next (`cud_rdec_commit_kick`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-verify-rollback")]
def private crd_dn_commit(var r : CudRdec; early : bool = false) {
    crd_commit_join()
    return if (r.dn_pend <= 0l)
    let reg = r.roll_region
    let rows = r.dn_pend
    r.dn_pend = 0l
    r.roll_region = -1l
    return if (reg < 0l || !r.ready)
    var s = early ? g_cud.commit : g_cud.stream
    g_crd_commit_busy = early
    let cd = r.dn_cd
    let taps = r.dn_dconv - 1l
    let cur = uint(r.dn_parity[reg])
    for (L in r.layers) {
        continue if (!L.recurrent)
        let st & = unsafe(L.dn[reg])
        let img = uint(st.ring_image_bytes / 4l)
        crd_dn_scan_rows(r, s, L, st, r.roll_conv + uint64(L.roll_off), rows, false)
        var pct = DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(max(rows - taps, 0l)), hist_off = uint(st.hist_float_off) + (1u - cur) * img,
            old_rows = uint(max(taps - rows, 0l)), old_off = uint(st.hist_float_off) + cur * img)
        enc_dn_tail_cls(s, fixed_array(r.roll_dev + uint64(L.roll_off), L.dn[0].smalls_dev), pct, (cd * taps + 255l) / 256l)
    }
    if (r.hc && r.ngram) {
        crd_ring_commit(r, s, rows)
    }
    crd_dn_advance(r, reg)
}

//! The last verify's kept rows applied now, on a side stream: a round's next launches that touch no recurrent slot - the block
//! drafter's pass - run beside the commit's ninety-odd small launches, where the next verify would have queued behind them.
//! The verify it follows was waited, so its rows stand; any seat that reads or steps the slots joins the side stream first
def cud_rdec_commit_kick {
    return if (g_crd == null || !g_crd.ready || !g_crd.hybrid || g_crd.dn_pend <= 0l || g_crd.roll_region < 0l || cud_launch_timing_on())
    crd_chain_settle()
    crd_dn_commit(*g_crd, true)
}

//! the selected region's recurrent state - every slot and ring pair - into its checkpoint row `slot`, the region's parity beside it
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]   //! once per checkpoint stop, reached through the tier's registered seat
def cud_rdec_dn_snap_save(slot : int64) : bool {
    crd_state_settle()
    return false if (g_crd == null || !g_crd.ready || !g_crd.hybrid || slot < 0l || slot >= int64(rdec_dn_snaps()))
    var r & = unsafe(*g_crd)
    crd_snap_alloc(r)
    return false if (r.snap_dev == 0ul)
    let reg = r.region
    let row = reg * int64(rdec_dn_snaps()) + slot
    let dst = r.snap_dev + uint64(row * r.snap_row_bytes)
    for (L in r.layers) {
        continue if (!L.recurrent)
        let st & = unsafe(L.dn[reg])
        cuda_memcpy_dtod(dst + uint64(L.snap_off), st.state_dev + uint64(st.state_byte_off), uint64(st.slot_state_bytes), g_cud.stream)
        cuda_memcpy_dtod(dst + uint64(L.snap_off + st.slot_state_bytes), st.smalls_dev + uint64(st.hist_float_off * 4l), uint64(2l * st.ring_image_bytes), g_cud.stream)
    }
    if (r.ngram) {
        let rb = crd_ngram_ring_bytes(r)
        cuda_memcpy_dtod(dst + uint64(r.snap_ring_off), r.plehist + uint64(reg * rb), uint64(rb), g_cud.stream)
    }
    r.snap_par[row] = r.dn_parity[reg]
    return true
}

//! checkpoint row `slot` back into the selected region's slots and ring pairs, the region's parity the row's
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]   //! once per adoption, reached through the tier's registered seat
def cud_rdec_dn_snap_load(slot : int64) : bool {
    crd_state_settle()
    return false if (g_crd == null || !g_crd.ready || !g_crd.hybrid || g_crd.snap_dev == 0ul || slot < 0l || slot >= int64(rdec_dn_snaps()))
    var r & = unsafe(*g_crd)
    let reg = r.region
    let row = reg * int64(rdec_dn_snaps()) + slot
    let src = r.snap_dev + uint64(row * r.snap_row_bytes)
    for (L in r.layers) {
        continue if (!L.recurrent)
        let st & = unsafe(L.dn[reg])
        cuda_memcpy_dtod(st.state_dev + uint64(st.state_byte_off), src + uint64(L.snap_off), uint64(st.slot_state_bytes), g_cud.stream)
        cuda_memcpy_dtod(st.smalls_dev + uint64(st.hist_float_off * 4l), src + uint64(L.snap_off + st.slot_state_bytes), uint64(2l * st.ring_image_bytes), g_cud.stream)
    }
    if (r.ngram) {
        let rb = crd_ngram_ring_bytes(r)
        cuda_memcpy_dtod(r.plehist + uint64(reg * rb), src + uint64(r.snap_ring_off), uint64(rb), g_cud.stream)
    }
    if (r.dn_parity[reg] != r.snap_par[row]) {
        crd_dn_advance(r, reg)
    }
    return true
}

//! a copy of every listed recurrent layer's state and ring in the selected region into the host rows `dsts` name - the live slots
//! (`slot` -1), the slots as a parked claim left them with their owner gone (-2), or checkpoint row `slot` (`RdecDnPeekFn`); the
//! region left as it stands - the host pool's copy of a device-home stream's state
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def cud_rdec_dn_peek(slot : int64; dsts : array<RdecDnDst>) : bool {
    crd_state_settle()
    return false if (g_crd == null || !g_crd.ready || !g_crd.hybrid || empty(dsts) || slot >= int64(rdec_dn_snaps()) || (slot >= 0l && g_crd.snap_dev == 0ul))
    var r & = unsafe(*g_crd)
    let reg = r.region
    let row = reg * int64(rdec_dn_snaps()) + slot
    for (d in dsts) {
        return false if (d.l < 0l || d.l >= long_length(r.layers) || !r.layers[d.l].recurrent || (slot == -1l && !r.layers[d.l].dn[reg].own.valid))
    }
    for (d in dsts) {
        let L & = unsafe(r.layers[d.l])
        let st & = unsafe(L.dn[reg])
        unsafe {
            if (slot < 0l) {
                crd_dn_state_down(r, reinterpret<void?>(d.stp), st.state_dev + uint64(st.state_byte_off), st.slot_state_bytes)
                cuda_memcpy_dtoh(reinterpret<void?>(d.histp), st.smalls_dev + uint64(st.hist_float_off * 4l + int64(st.own.parity) * st.ring_image_bytes), uint64(st.ring_image_bytes), g_cud.stream)
            } else {
                let src = r.snap_dev + uint64(row * r.snap_row_bytes + L.snap_off)
                crd_dn_state_down(r, reinterpret<void?>(d.stp), src, st.slot_state_bytes)
                cuda_memcpy_dtoh(reinterpret<void?>(d.histp), src + uint64(st.slot_state_bytes + int64(r.snap_par[row]) * st.ring_image_bytes), uint64(st.ring_image_bytes), g_cud.stream)
            }
        }
    }
    verify(cud_sync(), "cud decode: the state peek did not land - the caller reads the host rows as soon as this returns")
    return true
}

def private crd_tok_parity(r : CudRdec; region : int64) : uint => r.hybrid ? uint(r.dn_parity[region]) : 0u

var private g_cud_chain_pin = RDEC_CHAIN_ENV   //! unset: the mode is the environment's (`rdec_chain_mode`)
var private g_crd_chain_hits = 0l
var private g_crd_chain_misses = 0l

//! pins the greedy chain's mode (`DASLLAMA_CUDA_CHAIN`): 0 off, 1 every greedy step, -1 adaptive
def cud_rdec_chain_mode_set(mode : int) {
    g_cud_chain_pin = mode
    set_rdec_chain_charged(cud_rdec_chain_mode() != 0)
    cud_rdec_chain_announce()
}

//! the chain's mode: the pin, else the environment's; `cud_rdec_chain_mode_set(cud_rdec_chain_pin())` puts a pin back as found
def cud_rdec_chain_mode : int => rdec_chain_mode(g_cud_chain_pin, g_env_vulkan.cuda_chain)

def cud_rdec_chain_pin : int => g_cud_chain_pin

//! the greedy chain's announce, where its mode moved off the default off: the knob by the spelling that set it, the form, and the
//! steps the value never reaches (`cud_rdec_chain_wanted`, `crd_chain_ready`)
def cud_rdec_chain_announce {
    let mode = cud_rdec_chain_mode()
    return if (mode == 0)
    let pinned = g_cud_chain_pin != RDEC_CHAIN_ENV
    let knob = pinned ? "cud_rdec_chain_mode_set({mode})" : "DASLLAMA_CUDA_CHAIN={mode}"
    let form = mode < 0 ? "adaptively, backing off after a miss" : "on every greedy step"
    to_log(LOG_INFO, "dasLLAMA cuda tier: {knob} - the greedy chain runs {form}; it stands down whatever the value on a host-experts model, a multi-segment command, a round's draft-head carry and a per-layer-embedding model without the side gather\n")
}

//! the chained steps taken (hits) and those a wrong prediction at their own step discarded (misses) in this process; a chain
//! dropped at a switch or a settle counts as neither
def cud_rdec_chain_stats : tuple<hits : int64; misses : int64> => (hits = g_crd_chain_hits, misses = g_crd_chain_misses)

//! RdecChainWantedFn: the one-row command gathers its row and side row off the token id, no carry is live for a round's draft head
//! and no routed layer's experts serve on the host (the split command's segments stand between the steps)
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def cud_rdec_chain_wanted : bool {
    return false if (g_crd == null || !g_crd.ready || cud_rdec_chain_mode() == 0)
    let r & = unsafe(*g_crd)
    return crd_emb_on(r) && (r.ple == 0l || (r.ple_gpu && crd_side_gather_on(r))) && !(r.carry && get_mtp_spec()) && !r.experts_host
}

//! RdecChainAskFn: the next step is a greedy one at the next position, its rope row staged for the chain
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def cud_rdec_chain_ask(cos_next : array<float>) {
    return if (g_crd == null)
    var r & = unsafe(*g_crd)
    r.ch.ask = true
    r.ch.cos_next |> grow_resize(r.cos_elems)
    copy_floats(cos_next, 0l, r.ch.cos_next, 0l, r.cos_elems)
}

//! the chain's two staging and landing slots, their events and the recurrent states' snapshot, once a driver (the caller holds it to
//! the first chained step)
[cold_path]
def private crd_chain_alloc(var r : CudRdec) {
    let stage_bytes = (int64(CRD_TOK_WORDS) + r.cos_elems) * 4l
    let land_bytes = (int64(CRD_OUT_LOGITS_WORDS) + r.vocab) * 4l
    r.ch_stage_host |> reserve(2)
    r.ch_stage_dev |> reserve(2)
    r.ch_land_host |> reserve(2)
    r.ch_land_dev |> reserve(2)
    r.ch_landed |> reserve(2)
    r.ch_done |> reserve(2)
    for (_s in range(2)) {
        let sb = cuda_mem_alloc_host_mapped(uint64(stage_bytes))
        let lb = cuda_mem_alloc_host_mapped(uint64(land_bytes))
        if (sb.host == null || lb.host == null) {
            panic("dasLLAMA cuda resident: the greedy chain's mapped slots did not allocate ({cuda_last_error()})")
        }
        r.ch_stage_host |> push(sb.host)
        r.ch_stage_dev |> push(sb.dev)
        r.ch_land_host |> push(lb.host)
        r.ch_land_dev |> push(lb.dev)
        r.ch_landed |> push(cuda_event_create_untimed())
        r.ch_done |> push(cuda_event_create_untimed())
    }
    var snap = 0l
    for (L in r.layers) {
        snap += L.recurrent ? L.dn[0].slot_state_bytes : 0l
    }
    if (snap > 0l) {
        r.ch_snap_dev = cud_dev_zeroed(snap)
        if (r.ch_snap_dev == 0ul) {
            panic("dasLLAMA cuda resident: the greedy chain's state snapshot did not allocate ({cuda_last_error()})")
        }
    }
}

//! the chain's conditions at this step: the row gathered, the mode on and not backing off, a step past the first (its graph captured),
//! one segment, no selection asked, and both this step's and the next step's graphs captured - the chained step launches a graph alone
def private crd_chain_ready(var r : CudRdec; pos_next, cnt : int64; logits_on, gathered : bool) : bool {
    return false if (!gathered || r.token_steps < 1l || r.sel_ask || r.experts_host)
    let mode = cud_rdec_chain_mode()
    return false if (mode == 0)
    if (mode < 0 && r.ch.backoff > 0) {
        r.ch.backoff--
        return false
    }
    if (r.nseg == 0l) {
        crd_segments_setup(r)
    }
    return false if (r.nseg != 1l)
    let now_unsplit = r.unsplit_on && cnt < RD_UNSPLIT_POS
    let next_unsplit = r.unsplit_on && pos_next + 1l < RD_UNSPLIT_POS
    return (key_exists(r.graphs, crd_graph_key(CrdCmd.token, 0l, 1l, 0l, logits_on, true, now_unsplit, crd_far_row(r, CrdCmd.token, 1l, cnt)))
        && key_exists(r.graphs, crd_graph_key(CrdCmd.token, 0l, 1l, 0l, logits_on, true, next_unsplit, crd_far_row(r, CrdCmd.token, 1l, pos_next + 1l))))
}

//! the region's recurrent state slots in layer order with each one's offset in the chain's snapshot
def private crd_chain_snap_walk(r : CudRdec; region : int64; blk : block<(st : CudDnSlot; off : int64) : void>) {
    var off = 0l
    for (L in r.layers) {
        continue if (!L.recurrent)
        invoke(blk, L.dn[region], off)
        off += L.dn[region].slot_state_bytes
    }
}

//! the next one-row step queued behind the running one on the stream: the prologue (`crd_chain_pro_enc`; the host reads the
//! running step's results in landing slot `slot` once `ch_landed` fires), then the step's own graph at `pos_next`, `ch_done`
//! after it; the host rewrites nothing the chained step reads
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private crd_chain_submit(var r : CudRdec; pos_next : int64; logits_on : bool) {
    if (empty(r.ch_stage_host)) {
        crd_chain_alloc(r)
    }
    let slot = r.ch.next_slot
    r.ch.next_slot = 1 - slot
    let s = g_cud.stream
    let reg = r.region
    unsafe {
        var tm = reinterpret<TokMeta?>(r.ch_stage_host[slot])
        tm[0] = TokMeta(pos = uint(pos_next), cnt = uint(pos_next + 1l), mirbase = crd_mir_lo(r, reg), mirhi = crd_mir_hi(r, reg), parity = crd_tok_parity(r, reg), dnslot = uint(reg))
        memcpy(crd_slot_host(r.ch_stage_host[slot], int64(CRD_TOK_WORDS)), addr<void?>(r.ch.cos_next[0]), r.cos_elems * 4l)
    }
    let pkey = (int(reg) << 3) | (slot << 1) | (logits_on ? 1 : 0)
    if (!key_exists(r.ch_pro, pkey)) {   // the prologue's copies as one graph: one launch where a recurrent model's states would be a copy a layer
        let g = cuda_graph_capture(s) {
            crd_chain_pro_enc(r, slot, logits_on, s)
        }
        if (g == null) {
            panic("dasLLAMA cuda resident: the greedy chain's prologue did not capture: {cuda_last_error()}")
        }
        r.ch_pro[pkey] = g
    }
    if (!cuda_graph_launch(r.ch_pro[pkey], s)) {
        panic("dasLLAMA cuda resident: the greedy chain's prologue did not launch: {cuda_last_error()}")
    }
    verify(cuda_event_record(r.ch_landed[slot], s), "cud decode: the chain's landing event did not record")
    r.ch.landed = slot + 1
    let unsplit = r.unsplit_on && pos_next + 1l < RD_UNSPLIT_POS
    let far = crd_far_row(r, CrdCmd.token, 1l, pos_next + 1l)
    let key = crd_graph_key(CrdCmd.token, 0l, 1l, 0l, logits_on, true, unsplit, far)
    if (!cuda_graph_launch(r.graphs[key], s)) {
        panic("dasLLAMA cuda resident: the chained token command did not launch: {cuda_last_error()}")
    }
    verify(cuda_event_record(r.ch_done[slot], s), "cud decode: the chain's done event did not record")
    r.token_steps++
    if (unsplit) {
        r.unsplit_steps++
    }
    if (far != CrdFar.row) {
        r.far_steps++
    }
    r.sel_landed = 0l
    r.ch.pend = true
    r.ch.region = reg
    r.ch.pos = pos_next
    r.ch.slot = slot
    r.ch.logits = logits_on
    r.ch.pred = -1l
}

//! the prologue's copies on `s`: the running step's pick off the out block, the mixer's stall mark and, where it landed logits,
//! its logits plane into landing slot `slot`; the pick into the in block's token id word, the staged TokMeta block and rope row into
//! the in block; the region's recurrent states into the snapshot. Captured once a (region, slot, logits) key: every address is the driver's own
def private crd_chain_pro_enc(r : CudRdec; slot : int; logits_on : bool; s : void?) {
    cuda_memcpy_dtod(r.ch_land_dev[slot], r.pick, 4ul, s)
    crd_land_stall(s, r, crd_slot_host(r.ch_land_host[slot], int64(CRD_OUT_STALL_WORD)))
    if (logits_on) {
        cuda_memcpy_dtoh(crd_slot_host(r.ch_land_host[slot], int64(CRD_OUT_LOGITS_WORDS)), r.logits, uint64(r.vocab * 4l), s)
    }
    cuda_memcpy_dtod(r.in_dev + uint64(CRD_IN_ID_WORD * 4), r.pick, 4ul, s)
    cuda_memcpy_dtod(r.in_dev, r.ch_stage_dev[slot], uint64(CRD_TOK_WORDS * 4), s)
    cuda_memcpy_dtod(r.in_dev + uint64(CRD_IN_HDR_WORDS * 4), r.ch_stage_dev[slot] + uint64(CRD_TOK_WORDS * 4), uint64(r.cos_elems * 4l), s)
    if (r.ch_snap_dev != 0ul) {
        crd_chain_snap_walk(r, r.region) $(st, off) {
            cuda_memcpy_dtod(r.ch_snap_dev + uint64(off), st.state_dev + uint64(st.state_byte_off), uint64(st.slot_state_bytes), s)
        }
    }
}

//! word `word` of a mapped slot
def private crd_slot_host(base : void?; word : int64) : void? {
    unsafe {
        return reinterpret<void?>(reinterpret<uint8?>(base) + word * 4l)
    }
}

//! the pending chained step dropped (the caller holds it to one in flight). `miss`: the chained step predicted another token at its
//! own region and position; a chain dropped at a switch or a settle backs off nothing. The step is waited out and the region's
//! recurrent states put back from the snapshot: the ring images alternate by parity, so the rerun reads and writes the images the
//! chained step did, and stores the same K/V row again
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private crd_chain_drop(var r : CudRdec; miss : bool) {
    r.ch.pend = false
    verify(cuda_event_synchronize(r.ch_done[r.ch.slot]), "cud decode: the chained step did not sync")
    if (r.ch_snap_dev != 0ul) {
        let reg = r.ch.region
        crd_chain_snap_walk(r, reg) $(st, off) {
            cuda_memcpy_dtod(st.state_dev + uint64(st.state_byte_off), r.ch_snap_dev + uint64(off), uint64(st.slot_state_bytes), g_cud.stream)
        }
        verify(cud_sync(), "cud decode: the chain's snapshot did not restore")
    }
    r.ch.landed = 0
    return if (!miss)
    g_crd_chain_misses++
    if (cud_rdec_chain_mode() < 0) {
        rdec_chain_backoff(r.ch.backoff_len, r.ch.backoff)
    }
}

//! every other driver entry settles a chained step first: the ask dropped, the step waited out and the states put back
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private crd_chain_settle {
    cud_bind()   // every seat but the chained token step and the hidden rows' read opens here: the calling thread bound first
    return if (g_crd == null)
    var r & = unsafe(*g_crd)
    r.ch.ask = false
    if (r.ch.pend) {
        crd_chain_drop(r, false)
    }
}

//! a seat that reads or steps the recurrent slots opens here: the chain settled, then the last verify's kept rows applied. A seat
//! that only lands rows (the captures, the carry, the K/V rows) settles the chain alone, since a round's reject follows its landings
def private crd_state_settle {
    crd_chain_settle()
    crd_commit_join()
    if (g_crd != null) {
        crd_dn_commit(*g_crd)
    }
}

//! the chained step taken as this step: the next chain queued behind it before its landing is waited where asked, its pick and
//! logits read off the landing slot (the out block where no further chain copied them aside)
[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def private crd_chain_take(var r : CudRdec; pos : int64; pick_only : bool; var logits : array<float>) : int64 {
    let slot = r.ch.slot
    r.ch.pend = false
    g_crd_chain_hits++
    r.ch.backoff_len = 0
    if (r.hybrid) {
        crd_dn_advance(r, r.region)
    }
    crd_served(r, 1l)
    r.tok_gathered++
    if (r.ple > 0l && crd_side_gather_on(r)) {
        r.side_gathered++
    }
    let chain = r.ch.ask
    r.ch.ask = false
    if (chain && crd_chain_ready(r, pos + 1l, pos + 1l, !pick_only, true)) {
        crd_chain_submit(r, pos + 1l, !pick_only)
        verify(cuda_event_synchronize(r.ch_landed[r.ch.slot]), "cud decode: the chained step's landing did not sync")
        let pick = crd_landed_pick(r)
        r.ch.pred = pick
        if (!pick_only) {
            crd_logits_out(r, logits)
        }
        return pick_only ? pick : -1l
    }
    verify(cuda_event_synchronize(r.ch_done[slot]), "cud decode: the chained step did not sync")
    r.ch.landed = 0
    let pick = crd_landed_pick(r)
    if (!pick_only) {
        crd_logits_out(r, logits)
    }
    return pick_only ? pick : -1l
}


//! word `word` of the last step's results: the out block, or the landing slot the chain copied them aside into
def private crd_landed_host(r : CudRdec; word : int64) : void? {
    let base = r.ch.landed == 0 ? r.out_host : r.ch_land_host[r.ch.landed - 1]
    unsafe {
        return reinterpret<void?>(reinterpret<uint8?>(base) + word * 4l)
    }
}

//! the last step's landed stall mark held at zero: a meet of the one-launch mixer that gave up left the rows of that step, or
//! of one before it, wrong
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-hc-mix-one")]
def private crd_stall_check(r : CudRdec) {
    return if (r.hcmo_grid <= 0l)
    let mark = *unsafe(reinterpret<uint?>(crd_landed_host(r, int64(CRD_OUT_STALL_WORD))))
    if (mark != 0u) {
        panic("dasLLAMA cuda resident: the one-launch mixer's meet stalled - a block of its grid did not arrive within the meet's pass limit, and the step's rows are wrong; DASLLAMA_CUDA_ALT with bit 12 cleared serves the chain of launches")
    }
}

def private crd_landed_pick(r : CudRdec) : int64 {
    crd_stall_check(r)
    let pk = *unsafe(reinterpret<uint?>(crd_landed_host(r, 0l)))
    if (int64(pk) >= r.vocab) {
        panic("dasLLAMA cuda resident: the device landed no pick ({pk} of a {r.vocab} vocab)")
    }
    return int64(pk)
}

//! the out block's logits at `slot` into `logits` from `at`
def private crd_logits_out(r : CudRdec; var logits : array<float>; slot : int64 = 0l; at : int64 = 0l) {
    crd_stall_check(r)
    unsafe {
        var w = reinterpret<uint?>(crd_landed_host(r, 0l))
        memcpy(addr<void?>(logits[at]), addr<void?>(w[int64(CRD_OUT_LOGITS_WORDS) + slot * r.vocab]), r.vocab * 4l)
    }
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_LANDING.md#vk-greedy-chain")]
def cud_rdec_token(x : array<float>; cossin : array<float>; ple_row : array<float>; token, pos, cnt : int64; pick_only : bool; var logits : array<float>) : int64 {
    assert(g_crd != null && g_crd.ready, "cud_rdec_token before prepare/set_cls")
    cud_bind()
    var r & = unsafe(*g_crd)
    if (r.ch.pend) {
        let same_step = r.ch.region == r.region && r.ch.pos == pos && cnt == pos + 1l
        if (same_step && token >= 0l && token == r.ch.pred && (pick_only || r.ch.logits) && !r.sel_ask) {
            return crd_chain_take(r, pos, pick_only, logits)
        }
        crd_chain_drop(r, same_step)
    }
    crd_dn_commit(r)
    crd_ple_stage(r, ple_row, 1l, token >= 0l)
    verify(token >= 0l || long_length(x) >= r.dim, "cud decode: neither a token id nor a row")
    verify(token < 0l || crd_emb_on(r), "cud decode: a token id with no table on the device - the engine asks the gather only past set_emb")
    let first = r.token_steps == 0l
    let t0 = ref_time_ticks()   // clock: control - the first token's wall against the paging bound decides a warning, never a reported figure
    crd_step(r, x, 0l, cossin, 0l, pos, cnt, token, !pick_only)
    if (first) {
        rdec_paging_check(r.weight_bytes, get_time_nsec(t0) / 1000l)
    }
    if (pick_only) {
        return crd_landed_pick(r)
    }
    crd_logits_out(r, logits)
    return -1l
}

//! the split token (`RdecTokenSplitFn`): the one-row step of a model with host layers - the command's segments with the host's routed
//! sum between them; `side` is the n-gram side input's gathered row, empty on a model without one
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def cud_rdec_token_split(x : array<float>; cossin : array<float>; side : array<float>; pos, cnt : int64; pick_only : bool; var logits : array<float>; experts : RdecHostExpertsFn) : int64 {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready && (g_crd.experts_host || g_crd.hc), "cud_rdec_token_split on a model with no host layers and no hyper-connection chain")
    var r & = unsafe(*g_crd)
    verify(long_length(x) >= r.dim, "cud decode: the split step brings no row")
    unsafe {   // the engine embeds the split step's row on the host: the row rides the in block, as the one-row command's does without the table
        var w = reinterpret<uint?>(r.in_host)
        var tm = reinterpret<TokMeta?>(r.in_host)
        *tm = TokMeta(pos = uint(pos), cnt = uint(cnt), mirbase = crd_mir_lo(r, r.region), mirhi = crd_mir_hi(r, r.region), parity = crd_tok_parity(r, r.region), dnslot = uint(r.region))
        w[CRD_IN_ID_WORD] = 0u
        memcpy(addr<void?>(w[CRD_IN_HDR_WORDS]), addr<void?>(cossin[0]), r.cos_elems * 4l)
        memcpy(addr<void?>(w[int64(CRD_IN_HDR_WORDS) + r.cos_elems]), addr<void?>(x[0]), r.dim * 4l)
        if (r.ngram && !crd_side_ctx_take(r, 1l)) {
            verify(long_length(side) >= r.ngram_ind, "cud decode: the side input's row is short")
            memcpy(r.side_host, addr<void?>(side[0]), r.ngram_ind * 4l)
        }
    }
    r.tg_ask = true
    crd_launch(r, CrdCmd.token, 1l, !pick_only, false, cnt, true) $(l : int64) {
        unsafe {
            crd_hot_zero(r, l); invoke(experts, l, reinterpret<float const?>(r.hx_host), reinterpret<float const?>(r.hlog_host), reinterpret<float?>(r.hacc_host))
        }
    }
    if (r.hybrid) {
        crd_dn_advance(r, r.region)
    }
    crd_served(r, 1l)
    if (pick_only) {
        return crd_landed_pick(r)
    }
    crd_logits_out(r, logits)
    return -1l
}

//! routed layer `l`'s hot expert pool (`RdecHotLayerFn`): `slots` slots of the gate, up and down planes in their formats as device
//! stacks of their own (a slot an expert's blocks), the hit chain's records and weights shared by every layer; `base` under 0 =
//! no pool on this layer; the offset answered is nominal - this home has no window chain over the pool, so nothing reads it
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def cud_rdec_hot_layer(l, slots : int64; f1, f3, f2 : int) : tuple<base : int64; stride : int64> {
    let none = (base = -1l, stride = 0l)
    return none if (g_cud.dry)   // the mint's walk arms no pool: the mapped lane's live walk fills it
    assert(g_crd != null && g_crd.experts_host && g_crd.moe, "cud_rdec_hot_layer: after the MoE prepare of a model with host layers")
    var r & = unsafe(*g_crd)
    assert(r.hot_slots == 0l || r.hot_slots == slots, "cud_rdec_hot_layer: one slot count serves every layer")
    let dim = r.dim
    let nfe = r.nfe
    if (r.exps_bias || kq_sb(f1) != kq_sb(f3) || !kq_rows_ok(dim, f1) || !kq_rows_ok(dim, f3) || !kq_rows_ok(nfe, f2)
            || !cud_serves_fmt(f1) || !cud_serves_fmt(f3) || !cud_serves_fmt(f2)) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: the hot expert pool skips layer {l} (formats {f1}/{f3}/{f2}: a biased stack, a mixed gate and up feed, a row off its block lattice, or a format outside the arena set)\n")
        return none
    }
    var H = CudHot(on = true, f1 = f1, f3 = f3, f2 = f2, blk1 = kq_blocks_for(dim, nfe, f1), blk3 = kq_blocks_for(dim, nfe, f3),
        blk2 = kq_blocks_for(nfe, dim, f2), xnb2 = nfe / kq_unit(f2), xnb1 = dim / kq_unit(f1))
    let b1 = dev_block_bytes(kq_fmt_of_slot(f1))
    let b3 = dev_block_bytes(kq_fmt_of_slot(f3))
    let b2 = dev_block_bytes(kq_fmt_of_slot(f2))
    H.ring = cud_ring_pool_form()
    H.fixed = H.ring && g_env_vulkan.cuda_ring_fixed != 0l && cud_gemv_rskip_fmt(f1) && cud_gemv_rskip_fmt(f3) && cud_gemv_rskip_fmt(f2)
    if (H.ring && !H.fixed) {
        to_log(LOG_INFO, "dasLLAMA cuda resident: layer {l}'s hit chain is captured a hit count (formats {f1}/{f3}/{f2}: one of them has no region-skipping GEMV stamp)\n")
    }
    if (H.ring) {
        cud_ring_pool_arm(l, slots * (H.blk1 * b1.qsb + H.blk3 * b3.qsb + H.blk2 * b2.qsb
            + dev_scale_bytes(b1, H.blk1) + dev_scale_bytes(b3, H.blk3) + dev_scale_bytes(b2, H.blk2)))
    } else {
        H.wq1 = cud_dev_zeroed(slots * H.blk1 * b1.qsb)
        H.ws1 = cud_dev_zeroed(max(dev_scale_bytes(b1, slots * H.blk1), 64l))
        H.wq3 = cud_dev_zeroed(slots * H.blk3 * b3.qsb)
        H.ws3 = cud_dev_zeroed(max(dev_scale_bytes(b3, slots * H.blk3), 64l))
        H.wq2 = cud_dev_zeroed(slots * H.blk2 * b2.qsb)
        H.ws2 = cud_dev_zeroed(max(dev_scale_bytes(b2, slots * H.blk2), 64l))
    }
    if ((!H.ring && (H.wq1 == 0ul || H.wq3 == 0ul || H.wq2 == 0ul)) || g_crd_hot_fault) {
        let err = cuda_last_error()
        for (b in [H.wq1, H.ws1, H.wq3, H.ws3, H.wq2, H.ws2]) {
            cuda_mem_free(b)
        }
        panic("dasLLAMA cuda resident: layer {l}'s hot expert pool of {slots} slots, which the residency plan charged, found no room on the device ({err}) - the card was full before the plan's pool was taken; free the card, lower the context (DASLLAMA_GPU_CTX_MAX) or ask fewer slots (DASLLAMA_GPU_HEAT)")
    }
    if (r.hot_slots == 0l) {
        r.hot_slots = slots
        let hin = cuda_mem_alloc_host_mapped(uint64(CRD_HOT_IN_WORDS * 4l))
        verify(hin.host != null, "cud decode: the pool's mapped block did not allocate")
        if (H.ring && g_env_vulkan.cuda_dev_picks != 0l) {   // the device's own picks: the ring table, a layer's row of it on the device, the picks for the host
            let tb = cuda_mem_alloc_host_mapped(uint64(long_length(r.layers) * r.ne * 12l))
            let pk = cuda_mem_alloc_host_mapped(uint64(CUD_ROUTED_SLOTS * 12l))
            r.rtbl_host = tb.host
            r.rtbl_map = tb.dev
            r.dpick_host = pk.host
            r.dpick_map = pk.dev
            r.rtbl_dev = cud_dev_zeroed(r.ne * 12l)
            r.dpick_dev = cud_dev_zeroed(CUD_ROUTED_SLOTS * 12l)
        }
        r.hot_in_map = hin.dev
        r.hot_meta1_dev = cud_dev_zeroed(CRD_HOT_IN_WORDS * 4l)
        r.hot_meta3_dev = r.hot_meta1_dev + uint64(CRD_HOT_IN_M3 * 4l)
        r.hot_meta2_dev = r.hot_meta1_dev + uint64(CRD_HOT_IN_M2 * 4l)
        r.hot_w_dev = r.hot_meta1_dev + uint64(CRD_HOT_IN_W * 4l)
        unsafe {
            r.hot_meta1_host = hin.host
            r.hot_meta3_host = reinterpret<void?>(reinterpret<uint?>(hin.host) + int(CRD_HOT_IN_M3))
            r.hot_meta2_host = reinterpret<void?>(reinterpret<uint?>(hin.host) + int(CRD_HOT_IN_M2))
            r.hot_w_host = reinterpret<void?>(reinterpret<uint?>(hin.host) + int(CRD_HOT_IN_W))
        }
        unsafe {
            var wp = reinterpret<float?>(r.hot_w_host)
            for (i in range64(CUD_ROUTED_SLOTS)) {
                wp[i] = 0.0
            }
        }
        var ramp <- [for (i in range64(CUD_ROUTED_SLOTS)); uint(i + 1l)]
        r.hot_ident1 = buf_upload(ramp, g_cud.stream)
    }
    while (long_length(r.hot) <= l) {
        r.hot |> push(CudHot())
    }
    r.hot[l] = H
    crd_graphs_drop(r)
    return (base = l * 3l, stride = 1l)
}

//! one expert's planes into slot `slot` of layer `l`'s pool (`RdecHotUploadFn`), in the gather's device layout
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def cud_rdec_hot_upload(l, slot : int64; wq1 : array<uint8>; ws1 : array<uint8>; wq3 : array<uint8>; ws3 : array<uint8>; wq2 : array<uint8>; ws2 : array<uint8>) {
    cud_bind()
    return if (g_cud.dry)
    let r & = unsafe(*g_crd)
    let H & = unsafe(r.hot[l])
    assert(H.on && slot >= 0l && slot < r.hot_slots, "cud_rdec_hot_upload: a slot outside the layer's pool")
    if (H.ring) {
        panic("cud_rdec_hot_upload: layer {l}'s experts live in the cache ring - it has no slot to upload into")
    }
    let b1 = dev_block_bytes(kq_fmt_of_slot(H.f1))
    let b3 = dev_block_bytes(kq_fmt_of_slot(H.f3))
    let b2 = dev_block_bytes(kq_fmt_of_slot(H.f2))
    if (long_length(wq1) != H.blk1 * b1.qsb || long_length(wq3) != H.blk3 * b3.qsb || long_length(wq2) != H.blk2 * b2.qsb
            || long_length(ws1) < dev_scale_bytes(b1, H.blk1) || long_length(ws3) < dev_scale_bytes(b3, H.blk3)
            || long_length(ws2) < dev_scale_bytes(b2, H.blk2)) {
        panic("cud_rdec_hot_upload: layer {l}'s gathered planes ({long_length(wq1)}/{long_length(wq3)}/{long_length(wq2)} quant bytes) are not one expert's in formats {H.f1}/{H.f3}/{H.f2}")
    }
    unsafe {
        cuda_memcpy_htod(H.wq1 + uint64(slot * H.blk1 * b1.qsb), addr<void?>(wq1[0]), uint64(H.blk1 * b1.qsb), g_cud.stream)
        cuda_memcpy_htod(H.wq3 + uint64(slot * H.blk3 * b3.qsb), addr<void?>(wq3[0]), uint64(H.blk3 * b3.qsb), g_cud.stream)
        cuda_memcpy_htod(H.wq2 + uint64(slot * H.blk2 * b2.qsb), addr<void?>(wq2[0]), uint64(H.blk2 * b2.qsb), g_cud.stream)
        cuda_memcpy_htod(H.ws1 + uint64(dev_scale_off(b1, slot * H.blk1)), addr<void?>(ws1[0]), uint64(dev_scale_bytes(b1, H.blk1)), g_cud.stream)
        cuda_memcpy_htod(H.ws3 + uint64(dev_scale_off(b3, slot * H.blk3)), addr<void?>(ws3[0]), uint64(dev_scale_bytes(b3, H.blk3)), g_cud.stream)
        cuda_memcpy_htod(H.ws2 + uint64(dev_scale_off(b2, slot * H.blk2)), addr<void?>(ws2[0]), uint64(dev_scale_bytes(b2, H.blk2)), g_cud.stream)
    }
    verify(g_crd_hot_batch || cud_sync(), "cud decode: a pool upload did not land - the caller reuses its gather planes as soon as this returns")
}

//! the hit chain over `nreg` regions of `nrows` rows: the rows' feed requant in the gate plane's form, the gate and up GEMVs over
//! the regions, the act with the down feed's requant, the down GEMV into the routed rows; captured once a (layer, region count, rows).
//! `skip`: the GEMVs leave a region marked `GEMV_REGION_SKIP` alone, so one chain of the layer's k regions serves every hit count
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def private crd_hot_chain(r : CudRdec; var s : void?; H : CudHot; nreg, nrows : int64; skip : bool; staged : bool = true) {
    let dim = r.dim
    let nfe = r.nfe
    let P = crd_hot_planes(H)
    if (staged) {
        cud_words(s, r.hot_in_map, r.hot_meta1_dev, CRD_HOT_IN_W)
    }
    crd_rq_rows(s, H.f1, r.xb, r.moe_xq, r.moe_xs, dim * nrows)
    var pcg = GemvArgs(n = uint(dim), d = uint(nfe), nreg = uint(nreg), ybase = 0u)
    crd_hot_gemv(H.f1, s, fixed_array(P[0], P[1], r.hot_meta1_dev, r.moe_xq, r.moe_xs, r.egate), pcg, nreg * nfe, skip)
    crd_hot_gemv(H.f3, s, fixed_array(P[2], P[3], r.hot_meta3_dev, r.moe_xq, r.moe_xs, r.eup), pcg, nreg * nfe, skip)
    let dkq = kq_sb(H.f2)
    var pca = ActArgs(nelem = uint(nreg * nfe), act = act_code(r.act_oai, r.is_gelu), nblk = uint(nreg * nfe / kq_unit(dkq)))
    cud_actrq_enc(s, fixed_array(r.egate, r.eup, r.ehq, r.ehs), dkq, pca, nreg * nfe)
    var pcd = GemvArgs(n = uint(nfe), d = uint(dim), nreg = uint(nreg), ybase = 0u)
    crd_hot_gemv(H.f2, s, fixed_array(P[4], P[5], r.hot_meta2_dev, r.ehq, r.ehs, r.edown), pcd, nreg * dim, skip)
}

def private crd_hot_gemv(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; rows : int64; skip : bool) {
    if (skip) {
        cud_gemv_rskip_enc(fmt, s, bufs, pc, rows)
    } else {
        cud_gemv_enc(fmt, s, bufs, pc, rows)
    }
}

//! the chain's records and weights staged in the driver's mapped blocks (`hot_stage`); `fixed` marks the records past the
//! hits `GEMV_REGION_SKIP`, the fixed chain's `wlen` regions
def private crd_hot_stage(r : CudRdec; H : CudHot; l, nreg, wlen : int64; slots : int64 const?; w : float const?; fixed : bool = false) {
    if (H.ring) {   // `slots` names experts: a hit's blocks are its run's in the ring
        unsafe {
            var m1 = reinterpret<uint?>(r.hot_meta1_host)
            var m3 = reinterpret<uint?>(r.hot_meta3_host)
            var m2 = reinterpret<uint?>(r.hot_meta2_host)
            var wp = reinterpret<float?>(r.hot_w_host)
            for (j in range64(wlen)) {
                wp[j] = j < nreg ? w[j] : 0.0
            }
            for (j in range64(nreg)) {
                let xrow = uint((j / r.k) * H.xnb1)
                let held = slots[j] >= 0l   // a rows step names -1 at a slot the host keeps: its regions are skipped
                m1[j * 2l] = held ? uint(cud_ring_pool_blk(l, slots[j], 0)) : GEMV_REGION_SKIP
                m1[j * 2l + 1l] = xrow
                m3[j * 2l] = held ? uint(cud_ring_pool_blk(l, slots[j], 1)) : GEMV_REGION_SKIP
                m3[j * 2l + 1l] = xrow
                m2[j * 2l] = held ? uint(cud_ring_pool_blk(l, slots[j], 2)) : GEMV_REGION_SKIP
                m2[j * 2l + 1l] = uint(j * H.xnb2)
            }
            if (fixed) {
                for (j in range64(nreg, wlen)) {
                    m1[j * 2l] = GEMV_REGION_SKIP
                    m3[j * 2l] = GEMV_REGION_SKIP
                    m2[j * 2l] = GEMV_REGION_SKIP
                }
            }
        }
        return
    }
    unsafe {
        hot_stage(H, reinterpret<uint?>(r.hot_meta1_host), reinterpret<uint?>(r.hot_meta3_host), reinterpret<uint?>(r.hot_meta2_host),
            reinterpret<float?>(r.hot_w_host), r.k, nreg, wlen, slots, w)
    }
}

//! the hit chain launched unwaited on the device stream, so it runs while the host sums the misses; the next segment orders behind it
def private crd_hot_go(var r : CudRdec; l, nreg, nrows : int64; skip : bool = false) {
    let H & = unsafe(r.hot[l])
    if (cud_launch_timing_on()) {   // a timed launch waits the stream, which no capture admits: the chain runs plainly, as a segment does
        crd_hot_chain(r, g_cud.stream, H, nreg, nrows, skip)
        r.hot_submits++
        return
    }
    let key = int64((int(CrdCmd.hot) << 26) | (skip ? 1 << 25 : 0) | (int(l) << 12) | (int(nreg) << 4) | int(nrows))
    if (!key_exists(r.graphs, key)) {
        // the chain's classes load ahead of the capture: a module load inside a capture invalidates it, and a K-quant stack's Q8_K feed may have no launch before the pool's first chain
        verify(ensure_cls_q8k_rq() && ensure_cls_dn_rq() && ensure_q8k_actrq_cls() && ensure_q8_actrq_cls()
            && (skip ? cud_gemv_rskip_ensure(H.f1) && cud_gemv_rskip_ensure(H.f3) && cud_gemv_rskip_ensure(H.f2)
                : cud_gemv_ensure(H.f1) && cud_gemv_ensure(H.f3) && cud_gemv_ensure(H.f2)), "cud decode: the hit chain's classes must load on a live device")
        let g = cuda_graph_capture(g_cud.stream) {
            crd_hot_chain(r, g_cud.stream, H, nreg, nrows, skip)
        }
        if (g == null) {
            panic("dasLLAMA cuda resident: the hit chain's graph did not capture (layer {l}, {nreg} regions): {cuda_last_error()}")
        }
        r.graphs[key] = g
    }
    dec_lap(DecClock.cache)
    if (!cuda_graph_launch(r.graphs[key], g_cud.stream)) {
        panic("dasLLAMA cuda resident: the hit chain did not launch: {cuda_last_error()}")
    }
    dec_lap(DecClock.hit_launch)
    dec_count(DecCount.hit_chains, 1l)
    r.hot_submits++
}

//! `RdecRingTableFn`: layer `l`'s row of the ring table the device's lookup reads, settled as the ring stands
def cud_rdec_ring_table(l, woff1 : int64; f1 : int) {
    return if (g_crd == null || g_crd.rtbl_host == null)
    let r & = unsafe(*g_crd)
    unsafe {
        cud_ring_tbl_fill(l, woff1, f1, r.ne, reinterpret<uint?>(r.rtbl_host) + int(l * r.ne * 3l))
    }
}

//! `RdecDevPicksFn`: the picks the running token graph's device made for layer `l`, null where the host picks; a read
//! counts the step's hit chain
def cud_rdec_dev_picks(l : int64) : uint const? {
    return null if (g_crd == null)
    var r & = unsafe(*g_crd)
    return null if (!r.tg_dev || r.tg_serial == 0l || r.tg_serial != r.cmd_serial || l != r.seg_layer[r.tg_seg])
    unsafe {
        var picks = reinterpret<uint const?>(r.dpick_host)
        for (j in range64(r.k)) {
            r.hot_hits += picks[j * 3l + 2l] != 0u ? 1l : 0l
        }
        r.hot_submits++
        dec_count(DecCount.hit_chains, 1l)
        return picks
    }
}

//! the hits of layer `l`'s routed step (`RdecHotSubmitFn`): their records and weights staged, the hit chain launched
[arch(at="../ARCHITECTURE_GPU_VULKAN_POOL.md#hc-hot-pool")]
def cud_rdec_hot_submit(l, nhit : int64; slots : int64 const?; w : float const?) {
    cud_bind()
    var r & = unsafe(*g_crd)
    let H & = unsafe(r.hot[l])
    assert(H.on && nhit <= r.k, "cud_rdec_hot_submit: a layer with no pool, or more hits than routed slots")
    crd_hot_stage(r, H, l, nhit, r.k, slots, w, H.fixed)
    if (r.tg_serial != 0l && r.tg_serial == r.cmd_serial) {   // the token graph holds the layer's chain: the records are its go
        assert(H.fixed && l == r.seg_layer[r.tg_seg], "cud_rdec_hot_submit: a token graph's hits are its running segment's, on a fixed chain")
        crd_tg_post(r, r.tg_seg * 2l + 1l)
        r.tg_posted = true
        r.hot_hits += nhit
        r.hot_submits++
        dec_lap(DecClock.hit_launch)
        dec_count(DecCount.hit_chains, 1l)
        return
    }
    return if (nhit == 0l)
    crd_hot_go(r, l, H.fixed ? r.k : nhit, 1l, H.fixed)
    r.hot_hits += nhit
}

let private CRD_ROUTED_SLOTS = int(CUD_ROUTED_SLOTS)

//! the verify rows' hits of layer `l` (`RdecHotSubmitRowsFn`): k slot and weight entries a row, a row's hits first, its misses at weight 0
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-verify-rows")]
def cud_rdec_hot_submit_rows(l, nrows : int64; slots : int64 const?; w : float const?) {
    cud_bind()
    var r & = unsafe(*g_crd)
    let H & = unsafe(r.hot[l])
    let nreg = nrows * r.k
    if (!H.on) {
        panic("cud_rdec_hot_submit_rows: layer {l} has no pool")
    }
    if (nreg > CUD_ROUTED_SLOTS || nrows > r.nb) {
        panic("cud_rdec_hot_submit_rows: {nrows} rows x {r.k} = {nreg} regions against {CUD_ROUTED_SLOTS}, the planes hold {r.nb} rows")
    }
    if (H.ring && !H.fixed) {   // no region-skipping GEMV for the layer's formats: a slot the host keeps runs a held expert's regions at weight zero
        var filled : int64[CRD_ROUTED_SLOTS]
        var any = -1l
        for (j in range64(nreg)) {
            any = any < 0l ? unsafe(slots[j]) : any
        }
        return if (any < 0l)
        for (j in range64(nreg)) {
            filled[j] = unsafe(slots[j]) >= 0l ? unsafe(slots[j]) : any
        }
        crd_hot_stage(r, H, l, nreg, CUD_ROUTED_SLOTS, unsafe(addr<int64 const?>(filled[0])), w)
        crd_hot_go(r, l, nreg, nrows)
    } else {
        crd_hot_stage(r, H, l, nreg, CUD_ROUTED_SLOTS, slots, w)
        crd_hot_go(r, l, nreg, nrows, H.ring)
    }
    var hits = 0l
    for (j in range64(nreg)) {
        hits += unsafe(w[j]) != 0.0 ? 1l : 0l
    }
    r.hot_hits += hits
}

//! the hit chains launched and the picks they served since the driver armed
def cud_rdec_hot_stats : tuple<submits : int64; hits : int64>
    => g_crd != null ? (submits = g_crd.hot_submits, hits = g_crd.hot_hits) : (submits = 0l, hits = 0l)

var private g_cud_hc_fdown : array<int>   //! the mixer sites' down formats `cud_rdec_set_hc_fmts` took, for the `cud_rdec_set_hc` that follows
var private g_cud_hc_fup : array<int>     //! ... and their up formats

//! Whether the mixer seats serve a plane of format `fmt` beside q8 (`RdecHcFmtOkFn`): k4 and k5, on the per-format GEMV and window tiles
[unused_argument(kdim, rows)]
def cud_rdec_hc_fmt_ok(fmt : int; kdim : int64; rows : int64) : bool => fmt == int(KqFmt.k4) || fmt == int(KqFmt.k5)

//! The mixer planes' formats (`RdecSetHcFmtsFn`), kept for the seat's sets
def cud_rdec_set_hc_fmts(down_fmts : array<int>; up_fmts : array<int>) {
    g_cud_hc_fdown := down_fmts
    g_cud_hc_fup := up_fmts
}

//! the one-launch mixer's scratch and its grid, where the knob asks it, the chain's shape fits and its stamps built: the
//! widest pass's tiles under the blocks the card holds at once
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-hc-mix-one")]
def private crd_hc_mix_one_planes(var r : CudRdec; hc, lr : int64) {
    r.hcmo_grid = 0l
    let cap = cud_alt(CUD_ALT_HC_MIX_ONE) && hc_mix_one_fits(r.dim, hc, lr) ? hc_mix_one_grid_cap() : 0l
    return if (cap <= 0l)
    r.hcmo_q = cud_dev_zeroed(hc_mix_one_words(r.dim, hc, lr) * 4l)
    r.hcmo_f = cud_dev_zeroed(hc_mix_one_floats(r.dim, hc, lr) * 4l)
    r.hcmo_cnt = cud_dev_zeroed(HC_MIX_ONE_COUNTERS * 4l)
    r.hcmo_grid = min(cap, hc_mix_one_tiles(r.dim, hc, lr))
}

//! the load's line on the one-launch mixer: the sites whose planes its stamps take
def private crd_hc_mix_one_say(r : CudRdec) {
    return if (r.hcmo_grid <= 0l)
    var sites = 0l
    for (S in r.hc_sites) {
        sites += hc_mix_one_stamped(S.fdown, S.fup) ? 1l : 0l
    }
    to_log(LOG_INFO, "dasLLAMA cuda resident: {sites} of {long_length(r.hc_sites)} mixer sites are one launch a token step, on a grid of {r.hcmo_grid} blocks; the rest keep their chain of launches (DASLLAMA_CUDA_ALT with bit 12 cleared keeps every chain)\n")
}

//! The hyper-connection mixers' planes (`RdecSetHcFn`): the wide residual and every site's device state
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def cud_rdec_set_hc(hc, lr, n_sites : int64; norm_rows : array<float>; inject_rows : array<float>; down_blks, up_blks : array<int64>; head_norm : array<float>; head_down, head_up : int64;
                    mtp_head_norm : array<float>; mtp_head_down, mtp_head_up : int64; hnorm_rows : array<float>) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null, "cud_rdec_set_hc before prepare")
    var r & = unsafe(*g_crd)
    let dim = r.dim
    let hcd = hc * dim
    let nb = r.nb
    r.hc_nextn = r.head_planned
    if (r.hc_nextn && (mtp_head_down < 0l || mtp_head_up < 0l || long_length(mtp_head_norm) != hcd || long_length(hnorm_rows) != hcd)) {
        panic("dasLLAMA cuda resident: the NextN head on the hyper-connection chain carries no head mixer of its own or no carry norm rows [hc x dim] - the model with its head does not load on the CUDA home")
    }
    if (hcd % Q8_BLOCK_ELEMS != 0l || lr % Q8_BLOCK_ELEMS != 0l) {
        panic("dasLLAMA cuda resident: the hyper-connection geometry (hc {hc} x dim {dim}, low rank {lr}) is off the q8 GEMV's 32-block lattice - the model does not load on the CUDA home")
    }
    verify(long_length(norm_rows) == n_sites * hcd && long_length(head_norm) == hcd && long_length(inject_rows) == n_sites * hc * hcd
        && long_length(down_blks) == n_sites && long_length(up_blks) == n_sites,
        "cud_rdec_set_hc: the norm rows are [sites x hc x dim], the head's [hc x dim], the inject rows [sites x hc x hc_dim], a block pair a site")
    let failures = cud_dev_failures()
    r.hc = true
    r.hc_n = hc
    r.hc_lr = lr
    r.hcres = cud_dev_zeroed(hcd * 4l * nb)
    r.hcxn = cud_dev_zeroed(hcd * 4l * nb)
    r.hcxnq = cud_dev_zeroed(hcd * nb)
    r.hcxns = cud_dev_zeroed((hcd / Q8_BLOCK_ELEMS) * 4l * nb)
    r.hclo = cud_dev_zeroed(lr * 4l * nb)
    r.hcloq = cud_dev_zeroed(lr * nb)
    r.hclos = cud_dev_zeroed((lr / Q8_BLOCK_ELEMS) * 4l * nb)
    r.hcgate = cud_dev_zeroed(hcd * 4l * nb)
    r.hcinj = cud_dev_zeroed(hc * 4l * nb)
    crd_hc_mix_one_planes(r, hc, lr)
    var inscope norms <- [for (v in norm_rows); v]
    norms |> push_from(head_norm)
    r.hc_final_site = n_sites
    if (r.hc_nextn) {   //! the NextN head's own head mixer's norm rows at its site, then the carry's per-stream gammas
        r.hc_mtp_site = n_sites + 1l
        r.hc_hnorm_row = n_sites + 2l
        norms |> push_from(mtp_head_norm, hnorm_rows)
        crd_hc_head_planes(r)
    }
    r.hcn = buf_upload(norms, g_cud.stream)
    r.hcinjw = buf_upload(inject_rows, g_cud.stream)
    r.hc_sites |> resize(n_sites + (r.hc_nextn ? 2l : 1l))
    for (si in range64(long_length(r.hc_sites))) {
        var S & = unsafe(r.hc_sites[si])
        S.bdown = si < n_sites ? down_blks[si] : (si == n_sites ? head_down : mtp_head_down)
        S.bup = si < n_sites ? up_blks[si] : (si == n_sites ? head_up : mtp_head_up)
        S.fdown = si < long_length(g_cud_hc_fdown) ? g_cud_hc_fdown[si] : int(KqFmt.q8)
        S.fup = si < long_length(g_cud_hc_fup) ? g_cud_hc_fup[si] : int(KqFmt.q8)
        if ((kq_sb(S.fdown) && hcd % KQ_SB_ELEMS != 0l) || (kq_sb(S.fup) && (lr % KQ_SB_ELEMS != 0l || !ensure_hc_lo_rq_k_cls()))) {
            panic("dasLLAMA cuda resident: mixer site {si}'s planes ({kq_fmt_of_slot(S.fdown)} down, {kq_fmt_of_slot(S.fup)} up) are off the superblock lattice at hc dim {hcd}, low rank {lr}, or the low-rank feed's kernel did not build ({cuda_last_error()}) - the model does not load on the CUDA home")
        }
        S.regs_down = cud_regions([uint(S.bdown), 0u])
        S.regs_up = cud_regions([uint(S.bup), 0u])
    }
    crd_hc_mix_one_say(r)
    if (!crd_step_blocks(r, hcd)) {
        panic("dasLLAMA cuda resident: the step's mapped host blocks at the wide carry's rows did not allocate ({cuda_last_error()}) - the model does not load on the CUDA home")
    }
    if (cud_dev_failures() != failures || r.hcn == 0ul || r.hcinjw == 0ul) {
        panic("dasLLAMA cuda resident: the hyper-connection chain's planes found no room on the device ({cuda_last_error()}) - the model does not load on the CUDA home")
    }
    crd_graphs_drop(r)
    return true
}

let private NGRAM_UP_CHUNK = 268435456l   //! the table goes up to the card 256 MB a copy

//! a step's side rows: where the tier's kept ctx words (`rdec_ngram_ctx`) cover `rows`, they land in the mapped block for the
//! step's gather (`crd_hc_side`) and true comes back; else the host's rows are the step's
def private crd_side_ctx_take(var r : CudRdec; rows : int64) : bool {
    r.side_ctx_rows = 0l
    let took = rdec_ngram_ctx_take(r.ngram_dev, rows)
    verify(!took || rows <= r.nb, "cud decode: a step's ctx words pass the step's rows")
    return false if (!took)
    unsafe(memcpy(r.side_ctx_host, rdec_ngram_ctx_at(0l, r.ngram_n), rows * r.ngram_n * 4l))
    r.side_ctx_rows = rows
    return true
}

let private NGRAM_GATHER_REACH = 1l << 36l   //! the table's bytes the gather reaches: 2^32 words of 16 bytes (`NgramGatherT.row_word`)

//! the gather's stamp of table form `form`, compiled on this card
def private crd_ngram_cls_ensure(form : int) : bool {
    return ensure_ngram_gather_nl4_cls() if (form == NGRAM_FORM_NL4)
    return ensure_ngram_gather_f16_cls() if (form == NGRAM_FORM_F16)
    return form == NGRAM_FORM_F8 && ensure_ngram_gather_f8_cls()
}

//! the host keeps the n-gram gather for `why` under the table's home `mode`, said on one line, the tier told
def private crd_ngram_declined(why : string; mode : int64; words : string) : bool {
    note_rdec_ngram_decline(why)
    to_log(LOG_WARNING, "dasLLAMA cuda resident: the n-gram table's home {ngram_table_word(mode)} (DASLLAMA_GPU_NGRAM, or the server's ngram_table) asks the card to gather the side input, and {words} - the host gathers\n")
    return false
}

//! RdecNgramTableFn under `gpu_ngram`: the table's bytes as stored onto the card (1), into a page-locked host block the card's
//! kernel reads (2), or the one of the two that fits (3); the hash constants as words (`ngram_hash_words`). A table the gather
//! does not stamp (`ngram_table_admits`), a table past the gather's 64 GiB of 16-byte words (`NgramGatherPins.reach` pins a
//! nearer reach), or no room keeps the host's gather, the reason said on one line and to the tier (`rdec_ngram_decline`)
def cud_rdec_ngram_table(tab : uint8 const?; rows, row_bytes : int64; ggml_type : int; scale : float; mult : array<uint64>; head_vocab, head_off : array<int64>; n, per, hd : int64) : bool {
    return false if (g_cud.dry || g_crd == null || !g_crd.ngram)
    var r & = unsafe(*g_crd)
    r.ngram_dev = false
    let mode = ngram_table_home()
    if (mode == NGRAM_TABLE_HOST) {
        note_rdec_ngram_decline(NGRAM_DECLINE_HOST)
        return false
    }
    let pins = ngram_gather_pins_()
    let heads = (n - 1l) * per
    let form = pins.no_form ? NGRAM_FORM_NONE : ngram_table_admits(rows, row_bytes, ggml_type, mult, head_vocab, head_off, n, per, hd, r.ngram_ind)
    if (form == NGRAM_FORM_NONE || !crd_ngram_cls_ensure(form)) {
        return crd_ngram_declined(NGRAM_DECLINE_FORM, mode, "this table (GGML type {ggml_type}, {rows} rows of {row_bytes} bytes, {heads} heads of {hd}) is not an FP8, a half-float or an IQ4_NL table at a head of whole blocks the gather stamps")
    }
    let bytes = rows * row_bytes
    let reach = pins.reach > 0l ? pins.reach : NGRAM_GATHER_REACH
    if (bytes >= reach) {
        return crd_ngram_declined(NGRAM_DECLINE_REACH, mode, "the table's {bytes >> 20l} MB pass the gather's reach of {reach >> 20l} MB")
    }
    let alloc = (bytes + 15l) & ~15l   // the gather reads whole 16-byte words: the last row's last word may pass the table's bytes
    let t_up = ref_time_ticks()
    if (pins.no_room) {
        return crd_ngram_declined(NGRAM_DECLINE_ROOM, mode, "the table's {bytes >> 20l} MB found no room (pinned)")
    }
    let on_card = mode == NGRAM_TABLE_CARD || (mode == NGRAM_TABLE_AUTO && int64(cuda_device_free_memory()) >= alloc + NGRAM_CARD_SPARE)
    if (on_card) {
        let dev = cuda_mem_alloc(uint64(alloc))
        if (dev == 0ul) {
            return crd_ngram_declined(NGRAM_DECLINE_ROOM, mode, "the table's {bytes >> 20l} MB found no room on the card ({cuda_last_error()})")
        }
        var at = 0l
        while (at < bytes) {
            let nb = min(NGRAM_UP_CHUNK, bytes - at)
            unsafe {
                cuda_memcpy_htod(dev + uint64(at), reinterpret<void?>(tab + at), uint64(nb), g_cud.stream)
            }
            at += nb
        }
        cud_sync()
        r.ngram_tab_dev = dev
    } else {
        let hb = cuda_mem_alloc_host_mapped(uint64(alloc))
        if (hb.host == null) {
            return crd_ngram_declined(NGRAM_DECLINE_ROOM, mode, "the table's {bytes >> 20l} MB found no page-locked host block ({cuda_last_error()})")
        }
        unsafe(memcpy(hb.host, tab, bytes))
        r.ngram_tab_host = hb.host
        r.ngram_tab_dev = hb.dev
    }
    var inscope hm <- ngram_hash_words(mult, head_vocab, head_off, n, heads)
    r.ngram_hm = buf_upload(hm, g_cud.stream)
    let sc = cuda_mem_alloc_host_mapped(uint64(r.nb * NGRAM_CTX_WORDS * 4l))
    r.side_ctx_host = sc.host
    r.side_ctx_dev = sc.dev
    r.side_gat = cud_dev_zeroed(r.ngram_ind * 4l * r.nb)
    r.side_ctx_stage = cud_dev_zeroed(r.nb * NGRAM_CTX_WORDS * 4l)
    if (sc.host == null || r.side_gat == 0ul || r.side_ctx_stage == 0ul || r.ngram_hm == 0ul) {
        return crd_ngram_declined(NGRAM_DECLINE_ROOM, mode, "the gather's step planes found no room ({cuda_last_error()})")
    }
    r.ngram_n = n
    r.ngram_per = per
    r.ngram_heads = heads
    r.ngram_hd = hd
    r.ngram_scale = scale
    r.ngram_form = form
    r.ngram_dev = true
    to_log(LOG_INFO, "dasLLAMA cuda resident: the n-gram table ({bytes >> 20l} MB, {rows} rows) is {on_card ? "on the card" : "in page-locked host memory the card reads"} after {get_time_usec(t_up) / 1000} ms (home {ngram_table_word(mode)}: DASLLAMA_GPU_NGRAM, or the server's ngram_table): a device-home prompt window hashes and gathers its side rows on the card\n")
    return true
}

//! The n-gram side input's planes (`RdecSetNgramFn`): the key and value q8 arena blocks, the conv ring a region, the norm rows and
//! the taps in one f32 plane; the side row itself arrives per token (`cud_rdec_token_split`'s `side`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
def cud_rdec_set_ngram(l, ind, nrows, kern, dil, bkey, bval : int64; norm_rows : array<float>; conv_taps : array<float>; fkey, fval : int) : bool {
    return true if (g_cud.dry)
    assert(g_crd != null && g_crd.hc, "cud_rdec_set_ngram after the hyper-connection planes")
    var r & = unsafe(*g_crd)
    let dim = r.dim
    let hcd = r.hc_n * dim
    let nb = r.nb
    if (ind % Q8_BLOCK_ELEMS != 0l || kern > 32l) {
        panic("dasLLAMA cuda resident: the n-gram side input's width {ind} is off the q8 GEMV's 32-block lattice, or its {kern} taps pass the kernel's reach - the model does not load on the CUDA home")
    }
    verify(long_length(norm_rows) == 3l * hcd && long_length(conv_taps) == hcd * kern, "cud_rdec_set_ngram: the norm rows are [3 x hc x dim], the taps [hc_dim x kern]")
    let failures = cud_dev_failures()
    r.ngram = true
    r.ngram_layer = l
    r.ngram_ind = ind
    r.ngram_nrows = nrows
    r.ngram_kern = kern
    r.ngram_dil = dil
    r.ngram_bkey = bkey
    r.ngram_fkey = fkey
    r.ngram_fval = fval
    if (kq_sb(fkey) != kq_sb(fval) || (kq_sb(fkey) && ind % KQ_SB_ELEMS != 0l)) {   // one feed serves both planes' GEMVs
        panic("dasLLAMA cuda resident: the n-gram key ({kq_fmt_of_slot(fkey)}) and value ({kq_fmt_of_slot(fval)}) planes take two feeds, or one off the superblock lattice at width {ind} - the model does not load on the CUDA home")
    }
    r.ngram_bval = bval
    r.ngram_regs_key = cud_regions([uint(bkey), 0u])
    r.ngram_regs_val = cud_regions([uint(bval), 0u])
    let sd = cuda_mem_alloc_host_mapped(uint64(ind * 4l * nb))
    r.side_host = sd.host
    r.side_dev = sd.dev
    r.pleq = cud_dev_zeroed(ind * nb)
    r.ples = cud_dev_zeroed((ind / Q8_BLOCK_ELEMS) * 4l * nb)
    r.plekey = cud_dev_zeroed(hcd * 4l * nb)
    r.pleval = cud_dev_zeroed(dim * 4l * nb)
    r.plegated = cud_dev_zeroed(hcd * 4l * nb)
    r.plepanel = cud_dev_zeroed(hcd * 4l * nb)
    r.plehist = cud_dev_zeroed(r.regions * nrows * hcd * 4l)
    var inscope w <- [for (v in norm_rows); v]
    w |> push_from(conv_taps)
    r.plew = buf_upload(w, g_cud.stream)
    r.ring_tok = cud_dev_zeroed(TOK_META_BYTES)
    if (cud_dev_failures() != failures || r.side_host == null || r.plew == 0ul) {
        panic("dasLLAMA cuda resident: the n-gram side input's planes found no room on the device ({cuda_last_error()}) - the model does not load on the CUDA home")
    }
    crd_graphs_drop(r)
    return true
}

//! The selected region's conv ring against the session's host ring (`RdecNgramRingFn`): the host's rows up after a CPU prefill or
//! pass, or the device's down before the CPU reads the session again
[cold_path]
def cud_rdec_ngram_ring(var host : float?; up : bool) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ngram, "cud_rdec_ngram_ring before the n-gram planes")
    let r & = unsafe(*g_crd)
    let bytes = crd_ngram_ring_bytes(r)
    let at = r.plehist + uint64(r.region * bytes)
    if (up) {
        cuda_memcpy_htod(at, unsafe(reinterpret<void?>(host)), uint64(bytes), g_cud.stream)
    } else {
        cuda_memcpy_dtoh(unsafe(reinterpret<void?>(host)), at, uint64(bytes), g_cud.stream)
    }
    verify(cud_sync(), "cud decode: the n-gram ring did not move")
}

//! the n-gram conv ring's bytes a region: `ngram_nrows` rows of hc x dim floats
def private crd_ngram_ring_bytes(r : CudRdec) : int64 => r.ngram_nrows * r.hc_n * r.dim * 4l

//! checkpoint row `slot`'s n-gram conv ring (the live region's where `slot` < 0) read back into `host` (`RdecDnSnapRingFn`)
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def cud_rdec_dn_snap_ring(slot : int64; var host : float?) : bool {
    crd_state_settle()
    return false if (g_crd == null || !g_crd.ready || !g_crd.ngram || slot >= int64(rdec_dn_snaps()) || (slot >= 0l && g_crd.snap_dev == 0ul))
    if (slot < 0l) {
        cud_rdec_ngram_ring(host, false)
        return true
    }
    let r & = unsafe(*g_crd)
    let rb = crd_ngram_ring_bytes(r)
    let src = r.snap_dev + uint64((r.region * int64(rdec_dn_snaps()) + slot) * r.snap_row_bytes + r.snap_ring_off)
    cuda_memcpy_dtoh(unsafe(reinterpret<void?>(host)), src, uint64(rb), g_cud.stream)
    verify(cud_sync(), "cud decode: the checkpoint row's n-gram ring did not land")
    return true
}

//! the N-row token command: `nrows` rows (2 to the per-row planes' height) through one step, each at its position, count and
//! region, its token row gathered off its id where every row brings one (else the x rows ride the in block), each row's logits
//! landed at its own pointer, or - where the pointer is null - its argmax alone into `picks` (`RdecTokenNFn`); a host layer cuts
//! the command into segments, and `experts` sums every row's routed experts on the host between them
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def cud_rdec_token_n(x : array<float>; cossin : array<float>; ple : array<float>; ple_raw : bool; ids : array<int64>; poss : array<int64>; cnts : array<int64>; regs : array<int64>; nrows : int64; lrows : array<float?>; var picks : array<int64>; experts : RdecHostExpertsRowsFn) {
    let ts_stage = prof_ticks()
    crd_state_settle()
    assert(g_crd != null && g_crd.ready, "cud_rdec_token_n before prepare/set_cls")
    var r & = unsafe(*g_crd)
    verify(nrows >= 2l && nrows <= r.nb, "cud_rdec_token_n: the row count is outside the per-row planes (a one-row step is the one-row command's)")
    verify(long_length(picks) >= nrows && long_length(lrows) >= nrows, "cud_rdec_token_n: fewer pick slots or logits rows than rows")
    verify(long_length(poss) >= nrows && long_length(cnts) >= nrows && long_length(regs) >= nrows, "cud_rdec_token_n: fewer positions, counts or regions than rows")
    var gathered = r.emb_blk >= 0l && long_length(ids) >= nrows   // a hyper-connection model's driver names ids where its rows gather on the card
    var all_pick = true
    var maxcnt = 0l
    for (i in range64(nrows)) {
        gathered = gathered && ids[i] >= 0l
        all_pick = all_pick && lrows[i] == null
        maxcnt = max(maxcnt, cnts[i])
        if (regs[i] < 0l || regs[i] >= r.regions) {
            panic("cud_rdec_token_n: row {i}'s region {regs[i]} is not one of the {r.regions}")
        }
    }
    verify(gathered || long_length(x) >= r.dim * nrows, "cud_rdec_token_n: the rows are short, and not every row brings a token id to gather")
    verify(r.ple <= 0l || ple_raw == r.ple_gpu, "cud_rdec_token_n: raw per-layer-embedding rows without the projection on device, or finished rows with it")
    crd_ple_stage(r, ple, nrows, gathered)
    if (r.hc && r.ngram && !crd_side_ctx_take(r, nrows)) {
        verify(long_length(ple) >= r.ngram_ind * nrows, "cud_rdec_token_n: the n-gram side rows are short of a row a token")
        unsafe {
            memcpy(r.side_host, addr<void?>(ple[0]), r.ngram_ind * 4l * nrows)
        }
    }
    unsafe {
        var w = reinterpret<uint?>(r.in_host)
        var tm = reinterpret<TokMeta?>(r.in_host)
        for (i in range64(nrows)) {
            tm[i] = TokMeta(pos = uint(poss[i]), cnt = uint(cnts[i]), mirbase = crd_mir_lo(r, regs[i]), mirhi = crd_mir_hi(r, regs[i]), parity = crd_tok_parity(r, regs[i]), dnslot = uint(regs[i]))
            w[int64(CRD_IN_ID_WORD) + i] = gathered ? uint(ids[i]) : 0u
        }
        memcpy(addr<void?>(w[CRD_IN_HDR_WORDS]), addr<void?>(cossin[0]), r.cos_elems * 4l * nrows)
        if (!gathered) {
            memcpy(addr<void?>(w[int64(CRD_IN_HDR_WORDS) + r.cos_elems * nrows]), addr<void?>(x[0]), r.dim * 4l * nrows)
        }
    }
    prof_add("cud_n_stage", ts_stage)
    let ts_cmd = prof_ticks()
    crd_launch(r, CrdCmd.token, nrows, !all_pick, gathered, maxcnt, true) $(l : int64) {
        unsafe {
            crd_hot_zero(r, l); invoke(experts, l, reinterpret<float const?>(r.hx_host), reinterpret<float const?>(r.hlog_host), reinterpret<float?>(r.hacc_host), 0l, nrows)
        }
    }
    prof_add("cud_n_cmd", ts_cmd)
    let ts_out = prof_ticks()
    if (r.hybrid) {   // every region the rows stepped moves on once: the engine puts one row a region in a command
        for (i in range64(nrows)) {
            crd_dn_advance(r, regs[i])
        }
    }
    crd_stall_check(r)
    unsafe {
        let pk = reinterpret<uint?>(r.out_host)
        let lw = reinterpret<float?>(r.out_host) + int64(CRD_OUT_LOGITS_WORDS)
        for (i in range64(nrows)) {   // pick -1 beside landed logits, as the Vulkan home lands them
            if (lrows[i] != null) {
                memcpy(reinterpret<void?>(lrows[i]), reinterpret<void?>(lw + i * r.vocab), r.vocab * 4l)
                picks[i] = -1l
                continue
            }
            if (int64(pk[i]) >= r.vocab) {
                panic("dasLLAMA cuda resident: the device landed no pick for row {i} ({pk[i]} of a {r.vocab} vocab)")
            }
            picks[i] = int64(pk[i])
        }
    }
    crd_served(r, nrows)
    if (gathered) {
        r.nrow_emb_gathered += nrows
        if (r.ple > 0l && crd_side_gather_on(r)) {
            r.nrow_side_gathered += nrows
        }
    }
    prof_add("cud_n_out", ts_out)
}

//! the rows the N-row command steps at once on the armed model; 0 where a layer has no N-row form
def cud_rdec_token_n_rows : int64 {
    if (g_crd == null || !g_crd.ready) return 0l
    if (g_env_gpu.gpu_dec_rows_hc == 0l) {
        for (L in g_crd.layers) {
            if (L.moe && L.experts_host && g_crd.hc) return rdec_n_decline(g_crd.n_decline_said, "a routed layer whose experts serve on the host under the hyper-connection chain (its split command steps a row at a time)")
        }
    }
    return g_crd.nb
}

//! every mirror address of the one-row command and the window chain, and the host's row copies, resolve against region `region`
def cud_rdec_select_region(region : int64) {
    assert(g_crd != null && region >= 0l && region < g_crd.regions, "cud_rdec_select_region: no such mirror region")
    if (region != g_crd.region) {
        crd_chain_settle()
    }
    g_crd.region = region
}

//! layer `L`'s mirror base in the selected region: the window chain's rows and the host's row copies land there
def private crd_region_base(r : CudRdec; L : CudLayer; region : int64) : int64 => rdec_mir_region_base(L.mir_base, region, r.mir_units)
def private crd_mir_base(r : CudRdec; L : CudLayer) : int64 => crd_region_base(r, L, r.region)

//! where a one-region dispatch binds a mirror slab's planes: `off` bytes in - whole 16-byte words of whole units, so every
//! view of the plane keeps its alignment - with `units` of the region's offset left for the dispatch's bases to carry
struct private CrdRegionBind {
    off : uint64
    units : int64
}

def private crd_region_bind(r : CudRdec; region : int64) : CrdRegionBind {
    let u = region * r.mir_units
    return CrdRegionBind(off = uint64((u & ~7l) * r.unit_bytes), units = u & 7l)
}

//! layer `L`'s base in a slab's planes bound at `region` (`crd_region_bind`)
def private crd_bound_base(r : CudRdec; L : CudLayer; region : int64) : int64 => L.mir_base + crd_region_bind(r, region).units

//! a window segment's mirror base in layer `L`, in planes bound at its region: the layer's, past the rows the segments packed before it hold
def private crd_seg_mir_base(r : CudRdec; L : CudLayer; sg : RdecPfSeg) : int64 {
    assert(sg.koff == 0l || L.ring == 0l, "cud prefill: a packed segment on a sliding layer's ring")
    return crd_bound_base(r, L, sg.region) + sg.koff * kv_row_units(r.kv_dt, L.kvd)
}

//! The logits slots a segmented window lands: the out block's (`RdecSegSlotsFn`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-segments")]
def cud_rdec_seg_slots : int64 => CRD_NB

//! The armed driver seats several segments in one region: no sliding layer's ring, no block-codec store (`RdecSegsPackedFn`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-scratch")]
def cud_rdec_segs_packed : bool {
    return false if (g_crd == null || !g_crd.ready || kv_block_codec(g_crd.kv_dt) || g_crd.qsa)   // an indexer's raw keys are a region's by position: no offset seats a second session's
    for (L in g_crd.layers) {
        return false if (L.ring != 0l)
    }
    return true
}

//! the s tile where the m tiles would idle three quarters of the SMs, else cm2_wave_col at two blocks an SM
def private cud_cm2_tc(d, rows : int64) : int64 => cm2_wave_col(d, rows, int64(g_cud.sm_count), 2l * int64(g_cud.sm_count))

//! the k chunks a grid of `tiles` workgroups splits into to fill the card's block slots, two an SM: 1 where it holds half of them
def cud_split_want(tiles : int64) : int64 {
    let slots = 2l * int64(g_cud.sm_count)
    return tiles * 2l <= slots ? slots / tiles : 1l
}

//! one window GEMM's column and split-k, picked together: (tc, chunks, 256-aligned chunk), chunks 1 and chunk 0 = whole; its
//! split planes bounded by the window's scratch
def cud_cm2_pick(d, rows, n : int64) : tuple<tc : int64; nsplit : int64; ksplit : int64> {
    let scratch = g_crd != null ? g_crd.pf_splitk_bytes : 9_223_372_036_854_775_807l
    return cud_cm2_pick(d, rows, n, cud_cm2_tc(d, rows), scratch)
}

//! the same pick at a caller's column `tc0` (a tower's own column model), its split planes bounded by the caller's `scratch` bytes
def cud_cm2_pick(d, rows, n, tc0, scratch : int64) : tuple<tc : int64; nsplit : int64; ksplit : int64> {
    var tc = tc0
    let cores = int64(g_cud.sm_count)
    let forced = g_env_vulkan.cm2_splitk
    if (forced <= 0l && rows < 32l && tc == 32l) {   // the short window: the knee's split, or whole at knee 0 - never the wave model's split, which the race never timed
        return cud_split_k_tgs() > 0l ? short_split_pick(d, rows, n, 0l, scratch, cud_split_k_tgs()) : (tc = 32l, nsplit = 1l, ksplit = 0l)
    }
    var want = 1l
    if (forced > 0l) {
        want = forced
    } elif (cores > 0l) {   // a grid under half the card's block slots splits its K, a 32-row window's included - the Vulkan wave model's rule
        if (tc == 32l) {
            want = cud_split_want(cm2_tiles_at(d, rows, 32l))
        } else {
            let want_l = cud_split_want(cm2_tiles_at(d, rows, 256l))
            let want_m = cud_split_want(cm2_tiles_at(d, rows, 128l))
            if (want_l > 1l) {
                tc = 256l
                want = want_l
            } elif (want_m > 1l) {
                tc = 128l
                want = want_m
            }
        }
    }
    let sk = cm2_split_fit(n, want, rows * d * 4l, scratch)
    return sk > 1l ? (tc = tc, nsplit = sk, ksplit = cm2_chunk(n, sk)) : (tc = tc, nsplit = 1l, ksplit = 0l)
}

def private cud_sched_make(words : int64) : CudSched => CudSched(buf = cud_dev_zeroed(words * 4l), wblk = -1l, rows = -1l)

//! the DASLLAMA_CUDA_MMQ values: the cm2 tiles everywhere, the leaves that won on every measured card (the default), every leaf
let CUDA_MMQ_OFF = 0l
let CUDA_MMQ_WINNERS = 1l
let CUDA_MMQ_ALL = 2l
let CUDA_MMQ_UNPINNED = -1l   //! `set_cuda_mmq_pin` with it: the environment's value

var private g_cuda_mmq_pin = CUDA_MMQ_UNPINNED   //! a test's pin over DASLLAMA_CUDA_MMQ for the loads after it

//! pins the DASLLAMA_CUDA_MMQ value (`CUDA_MMQ_OFF`, `CUDA_MMQ_WINNERS` or `CUDA_MMQ_ALL`) the loads after it read; `CUDA_MMQ_UNPINNED` puts the environment's value back
def public set_cuda_mmq_pin(v : int64) {
    g_cuda_mmq_pin = v
}

//! the pin `set_cuda_mmq_pin` stored, `CUDA_MMQ_UNPINNED` when none
def public cuda_mmq_pin() : int64 => g_cuda_mmq_pin

def private crd_mmq_knob() : int64 => g_cuda_mmq_pin != CUDA_MMQ_UNPINNED ? g_cuda_mmq_pin : g_env_vulkan.cuda_mmq

var private g_dn_chunk_announced = false

//! the chunked scan serves the window's recurrent layers: the knob on, every head's decay at most 1 (its f16 pairs hold a bounded
//! state) and the class compiled; the form announced once, with why not
def private crd_dn_chunk_on(r : CudRdec) : bool {
    let on = g_env_vulkan.dn_chunk != 0l && !r.dn_decay_grows && (r.dn_state_f16 ? ensure_dn_scan_chunk_st16_cls() : ensure_dn_scan_chunk_cls())
    announce_dn_chunk(r, on) if (!g_dn_chunk_announced)
    return on
}

//! the chunked scan's record-reading stamp of the state's element type compiled (`CuDnScanChunkPre`, or its half-state twin)
def private crd_dn_chunk_pre_compiled(r : CudRdec) : bool => r.dn_state_f16 ? ensure_dn_scan_chunk_pre_st16_cls() : ensure_dn_scan_chunk_pre_cls()

[cold_path]
def private announce_dn_chunk(r : CudRdec; on : bool) {
    g_dn_chunk_announced = true
    let why = (g_env_vulkan.dn_chunk == 0l ? "DASLLAMA_DN_CHUNK=0"
        : (r.dn_decay_grows ? "a head's decay passes 1 (a positive `a`): its state outgrows the chunked form's f16 pairs" : "the chunked class did not compile"))
    let form = on ? "the chunked form" : "a token at a time ({why})"
    to_log(LOG_INFO, "dasLLAMA cuda tier: the window's deltanet scan: {form}\n")
}

//! the FP4 expert chain serves a window's routed pieces on this box: the MMQ knob (unpinned) on and the card at the rung - the census's witness
def cuda_fp4_chain_served() : bool => crd_mmq_knob() != CUDA_MMQ_OFF && g_cud.sm >= FP4_RUNG_SM

let CUD_MMQ_S_ROWS = 32l   //! the window rows at or under which the split s column serves in the leaf's place

//! whether a window GEMM site can take its MMQ leaf at all - the knob, the plan's rows, the plane's shape and format: what the
//! window's feeds are sized for, whichever form each window takes; a Q8_0 plane starts on a block of 8 (eight scales a quad), a
//! min-term leaf's reduction is a multiple of 512 (it folds sixteen blocks at a time)
def private crd_site_mmq_able(r : CudRdec; fmt : int; n, d, wblk : int64) : bool {
    let knob = r.pf_knob != CUDA_MMQ_UNPINNED ? r.pf_knob : crd_mmq_knob()
    let f = kq_fmt_of_slot(fmt)
    return false if (knob == CUDA_MMQ_OFF || r.pf_np % 128l != 0l || d % 128l != 0l || n % 256l != 0l || !kq_mmq_leaf(f)
        || (knob == CUDA_MMQ_WINNERS && kq_mmq_raced(f))
        || (f == KqFmt.nv4 && g_cud.sm < FP4_RUNG_SM))
    return wblk % 8l == 0l if (f == KqFmt.q8)
    return !kq_mmq_min(f) || n % 512l == 0l
}

//! whether this window's GEMM site takes its MMQ leaf: a site that can, on a window past the s column's rows, outside an embedding's ask
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
def private crd_site_mmq(r : CudRdec; fmt : int; n, d, wblk : int64) : bool =>
    r.pf_wlen > CUD_MMQ_S_ROWS && !g_crd_hidden_ask && crd_site_mmq_able(r, fmt, n, d, wblk)

//! the form a window GEMM site's feed takes: the f16 rows of the cm2 tiles, the FP4 strips of the FP4 leaf, or the Q8_0 rows of the
//! int8 leaves - with their block sums where the plan carries a min-term leaf
enum private CrdFeed {
    f16
    fp4
    q8
    q8sum
}

//! the feed of a site in format slot `fmt` that takes (`mmq`) or does not take its leaf (`crd_site_mmq` on a window, `crd_site_mmq_able` for the planes)
def private crd_feed_of(mmq : bool; fmt : int; min : bool) : CrdFeed {
    return CrdFeed.f16 if (!mmq)
    return CrdFeed.fp4 if (kq_fmt_of_slot(fmt) == KqFmt.nv4)
    return min ? CrdFeed.q8sum : CrdFeed.q8
}

def private crd_kv_merged(dim : int64; L : CudLayer) : bool =>
    !L.vfk && L.fk == L.fv && L.bv == L.bk + kq_blocks_for(dim, L.kvd, L.fk)

//! the MMQ leaves the window sites take: whether one has a min term or is the FP4 leaf (the window's feeds follow), their names for the load log
def private crd_mmq_leaves(r : CudRdec) : tuple<min : bool; fp4 : bool; planes : string> {
    var inscope on : array<bool>
    on |> resize(length(KQ_MMQ_LEAF_FMTS))
    for (L in r.layers) {
        let kd = crd_kv_merged(r.dim, L) ? 2l * L.kvd : L.kvd
        var inscope sites <- L.recurrent ? [(fmt = L.fqkv, n = r.dim, d = r.dn_cd, b = L.bqkv), (fmt = L.fz, n = r.dim, d = r.dn_di, b = L.bz), (fmt = L.fout, n = r.dn_di, d = r.dim, b = L.bout), (fmt = L.f1, n = r.dim, d = L.hid, b = L.b1), (fmt = L.f3, n = r.dim, d = L.hid, b = L.b3), (fmt = L.f2, n = L.hid, d = r.dim, b = L.b2)] : [(fmt = L.fq, n = r.dim, d = crd_pf_q_row_stride(r, L), b = L.bq), (fmt = L.fk, n = r.dim, d = kd, b = L.bk), (fmt = L.fv, n = r.dim, d = L.kvd, b = L.bv), (fmt = L.fo, n = L.qd, d = r.dim, b = L.bo), (fmt = L.f1, n = r.dim, d = L.hid, b = L.b1), (fmt = L.f3, n = r.dim, d = L.hid, b = L.b3), (fmt = L.f2, n = L.hid, d = r.dim, b = L.b2)]
        for (site in sites) {
            continue if (!crd_site_mmq_able(r, site.fmt, site.n, site.d, site.b))
            on[kq_mmq_leaf_index(kq_fmt_of_slot(site.fmt))] = true
        }
    }
    var mn = false
    var fp4 = false
    var planes = ""
    for (i, f, name in count(), KQ_MMQ_LEAF_FMTS, KQ_MMQ_LEAF_NAMES) {
        continue if (!on[i])
        mn = mn || kq_mmq_min(f)
        fp4 = fp4 || f == KqFmt.nv4
        planes = empty(planes) ? name : "{planes}, {name}"
    }
    return (min = mn, fp4 = fp4, planes = planes)
}

//! the x feeds a layer's head sites read; a recurrent layer under the f32 arm also reads the f16 rows, its beta/alpha tile GEMM's
def private crd_head_feeds(r : CudRdec; L : CudLayer) : tuple<mmq : bool; fp4 : bool; f16 : bool> {
    var mmq = false
    var fp4 = false
    var f16 = false
    let kv_merged = crd_kv_merged(r.dim, L)
    var inscope sites <- !L.recurrent ? [(fmt = L.fq, d = crd_pf_q_row_stride(r, L), b = L.bq), (fmt = L.fk, d = kv_merged ? 2l * L.kvd : L.kvd, b = L.bk), (fmt = L.fv, d = L.kvd, b = L.bv)] : (r.dn_ba_f32 ? [(fmt = L.fqkv, d = r.dn_cd, b = L.bqkv), (fmt = L.fz, d = r.dn_di, b = L.bz)] : [(fmt = L.fqkv, d = r.dn_cd, b = L.bqkv), (fmt = L.fz, d = r.dn_di, b = L.bz), (fmt = L.fbeta, d = r.dn_nvh, b = L.bbeta), (fmt = L.falpha, d = r.dn_nvh, b = L.balpha)])
    for (site in sites) {
        continue if (site.b < 0l)   // a V-from-K layer's v site: no plane
        let m = crd_site_mmq(r, site.fmt, r.dim, site.d, site.b)
        mmq = mmq || (m && site.fmt != int(KqFmt.nv4))
        fp4 = fp4 || (m && site.fmt == int(KqFmt.nv4))
        f16 = f16 || !m
    }
    f16 = f16 || (L.recurrent && r.dn_ba_f32)
    return (mmq = mmq, fp4 = fp4, f16 = f16)
}

//! the x feeds a layer's gate/up sites read: Q8_0 for an int8 MMQ leaf, FP4 for the FP4 leaf, f16 for the cm2 tiles
def private crd_gu_feeds(r : CudRdec; L : CudLayer) : tuple<mmq : bool; fp4 : bool; f16 : bool> {
    var mmq = false
    var fp4 = false
    var f16 = false
    for (site in [(fmt = L.f1, b = L.b1), (fmt = L.f3, b = L.b3)]) {
        let m = crd_site_mmq(r, site.fmt, r.dim, L.hid, site.b)
        mmq = mmq || (m && site.fmt != int(KqFmt.nv4))
        fp4 = fp4 || (m && site.fmt == int(KqFmt.nv4))
        f16 = f16 || !m
    }
    return (mmq = mmq, fp4 = fp4, f16 = f16)
}

//! the residual step's normed rows into each feed the next sites read; the first pass adds the partner, every later one norms the updated stream
def private crd_x_norm(r : CudRdec; var s : void?; aa : uint64; pc : GkAddRmsArgs; wlen : int64; feeds : tuple<mmq : bool; fp4 : bool; f16 : bool>) {
    var pcx = pc
    var partner = aa
    if (feeds.fp4) {
        enc_cls_ar_fp4_b(s, fixed_array(r.pf_x, partner, r.norms, r.pf_x4q, r.pf_x4s, r.pf_xrs), pcx, wlen)
        pcx.add_on = 0u
        pcx.pre_on = 0u
        partner = r.pf_x
    }
    if (feeds.mmq) {
        if (r.pf_mmq_min) {
            enc_cls_ar_rq_sum_b(s, fixed_array(r.pf_x, partner, r.norms, r.pf_xq, r.pf_xs, r.pf_xsum), pcx, wlen)
        } else {
            enc_cls_ar_rq_b(s, fixed_array(r.pf_x, partner, r.norms, r.pf_xq, r.pf_xs), pcx, wlen)
        }
        pcx.add_on = 0u
        pcx.pre_on = 0u
        partner = r.pf_x
    }
    if (feeds.f16) {
        enc_cls_ar_f16_b(s, fixed_array(r.pf_x, partner, r.norms, r.pf_xf), pcx, wlen)
    }
}

let private CRD_MMQ_PIECE_K = 256l   //! a split piece's reduction is whole 256-wide steps of the leaf

[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-mmq-split")]
def private crd_mmq_split(tiles, n, d, rows : int64) : int64 {
    var pieces = split_k_count(tiles, n, SplitKnee(tgs = cud_mmq_split_tgs(), min_k = CRD_MMQ_PIECE_K, align = CRD_MMQ_PIECE_K, exact = false))
    while (pieces > 1l && (n % (pieces * CRD_MMQ_PIECE_K) != 0l || pieces * rows * d * 4l > g_crd.pf_splitk_bytes)) {
        pieces /= 2l
    }
    return pieces
}

//! one window GEMM on an MMQ leaf (`wblk` in its format's block unit); the rows pad to the tile, the pad rows reading stale feed rows into y past the window, where nothing reads
def private crd_mmq(fmt : int; wblk : int64; a : CudArena; xq, xs, xsum, y : uint64; n, d, rows : int64) {
    let rp = (rows + 127l) / 128l * 128l
    var pc = MmqArgs(n = uint(n), d = uint(d), rows = uint(rp), wblk = uint(wblk))
    let wgs = mmq_wgs(d, rp)
    let split = fmt == int(KqFmt.q8) && cud_mmq_split_tgs() > 0l ? crd_mmq_split(wgs, n, d, rp) : 1l
    if (split > 1l) {
        pc.ksplit = uint(n / split)
        enc_q8_mmq_sk(g_cud.stream, fixed_array(a.wq, a.ws, xq, xs, g_crd.pf_splitk), pc, wgs * split)
        var pr = SkRedArgs(nelem = uint(rp * d), k = uint(split), ybase = 0u)
        enc_splitk_reduce_cls(g_cud.stream, fixed_array(g_crd.pf_splitk, y), pr, splitk_reduce_wgs(rp * d))
        return
    }
    var bufs = fixed_array(a.wq, a.ws, xq, xs, y, xsum)
    cud_mmq_enc(fmt, g_cud.stream, bufs, pc, wgs)
}

//! one window GEMM on the FP4 leaf over the FP4 feed; the rows pad to the tile as the int8 leaves' do
def private crd_mmq_fp4(wblk : int64; a : CudArena; x4q, x4s, xrs, y : uint64; n, d, rows : int64) {
    let rp = (rows + 127l) / 128l * 128l
    var pc = MmqFp4Args(n = uint(n), d = uint(d), rows = uint(rp), wblk = uint(wblk))
    enc_nv4_mmq(g_cud.stream, fixed_array(a.wq, a.ws, x4q, x4s, xrs, y), pc, mmq_wgs(d, rp))
}

//! a window GEMM site on its plane's feed: FP4 on the FP4 leaf, Q8_0 on an int8 MMQ leaf, else f16 on the format's cm2 tiles
def private crd_site(r : CudRdec; var sc : CudSched; fmt : int; wblk : int64; xf, xq, xs, xsum, x4q, x4s, xrs, y : uint64; n, d, rows : int64) {
    let a = g_cud_arenas[fmt]
    if (!crd_site_mmq(r, fmt, n, d, wblk)) {
        crd_gemm(sc, fmt, wblk, a, xf, y, n, d, rows)
    } elif (fmt == int(KqFmt.nv4)) {
        crd_mmq_fp4(wblk, a, x4q, x4s, xrs, y, n, d, rows)
    } else {
        crd_mmq(fmt, wblk, a, xq, xs, xsum, y, n, d, rows)
    }
}

//! the schedule's record at (wblk, rows), rewritten where either moved
def private cud_sched_set(var sc : CudSched; wblk, rows : int64) {
    return if (sc.wblk == wblk && sc.rows == rows)
    var rec : uint[4]
    var cur = 4l
    batch_sched_map(unsafe(addr(rec[0])), cur, 0l, wblk, rows, 0l)
    cud_up(sc.buf, unsafe(addr<void?>(rec[0])), 16l)
    sc.wblk = wblk
    sc.rows = rows
}

//! one window GEMM: `rows` f16 activation rows of `n` against the `d` x `n` plane at `wblk` in format `fmt` into y[rows x d], on
//! the tile and the k split the shape picks - a split lands its partial planes in the scratch and the reduce sums them into y
def private crd_gemm(var sc : CudSched; fmt : int; wblk : int64; a : CudArena; xf, y : uint64; n, d, rows : int64) {
    cud_sched_set(sc, wblk, rows)
    let pk = cud_cm2_pick(d, rows, n)
    let split = pk.nsplit > 1l
    let wgs = cm2_tiles_at(d, rows, pk.tc) * pk.nsplit
    if (4l + wgs > g_crd.pf_sched_words) {
        panic("cud prefill: a window GEMM's map ({wgs} workgroups) passes the schedule buffer ({g_crd.pf_sched_words} words)")
    }
    var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = split ? uint(pk.ksplit) : 0u)
    var bufs = fixed_array(a.wq, a.ws, sc.buf, xf, split ? g_crd.pf_splitk : y)
    cud_cm2_enc(fmt, pk.tc == 256l ? CUD_CM2_TC_L : (pk.tc == 128l ? CUD_CM2_TC_M : CUD_CM2_TC_S), g_cud.stream, bufs, pc, wgs)
    if (split) {
        var pr = SkRedArgs(nelem = uint(rows * d), k = uint(pk.nsplit), ybase = 0u)
        enc_splitk_reduce_cls(g_cud.stream, fixed_array(g_crd.pf_splitk, y), pr, splitk_reduce_wgs(rows * d))
    }
}

var private g_crd_pf_fault = false   //! the test seat's pin: the next arm's window planes read as having found no room

var private g_crd_head_warm_fault = false   //! the test seat's pin: the head warm's planes read as having found no room

var private g_crd_mmq_fault = false   //! the test seat's pin: the FP4 expert chain's planes read as having found no room

var private g_crd_hot_fault = false   //! the test seat's pin: a routed layer's hot pool planes read as having found no room

//! Test seat: every routed layer's hot pool planes read as having found no room at the arm until pinned back; answers the pin it replaced.
def set_cuda_hot_fault_(on : bool) : bool {
    let was = g_crd_hot_fault
    g_crd_hot_fault = on
    return was
}

//! Test seat: the FP4 expert chain's planes read as having found no room at their setup until pinned back; answers the pin it replaced.
def set_cuda_mmq_fault_(on : bool) : bool {
    let was = g_crd_mmq_fault
    g_crd_mmq_fault = on
    return was
}

//! Test seat: the NextN head's prompt-warm planes read as having found no room at their setup until pinned back; answers the pin it replaced.
def set_cuda_head_warm_fault_(on : bool) : bool {
    let was = g_crd_head_warm_fault
    g_crd_head_warm_fault = on
    return was
}

//! whether the armed driver declined the NextN head's prompt warm: its planes found no room, or a window held more than one part
def cuda_head_warm_declined : bool => g_crd != null && g_crd.pf_head_declined

//! Test seat: the window chain's planes read as having found no room at every arm until pinned back; answers the pin it replaced.
def set_cuda_window_fault_(on : bool) : bool {
    let was = g_crd_pf_fault
    g_crd_pf_fault = on
    return was
}

//! whether the armed driver holds its window chain's planes: they are taken at the arm, before any prompt
def cuda_window_planes_held : bool => g_crd != null && g_crd.pf_np > 0l && !g_crd.pf_failed

//! a window plane of `bytes`: carved off the cache ring's tails where the window rides the ring (the first tail with room),
//! a device allocation of its own elsewhere
def private crd_pf_dev(var r : CudRdec; bytes : int64) : uint64 {
    if (r.win_on) {
        let need = (max(bytes, 1l) + 255l) / 256l * 256l
        for (k in range(r.win_spans)) {
            if (r.win_at[k] + need <= r.win_lim[k]) {
                let at = r.win_base[k] + uint64(r.win_org[k] + r.win_at[k])
                r.win_at[k] += need
                return at
            }
        }
        if (r.pf_relay) {
            panic("dasLLAMA cuda resident: the window's planes laid for {r.pf_np} rows pass the cache ring's window spans")
        }
        return 0ul if (r.pf_fit)   // a first setup past the laid block: the lay that follows it places the plane
        r.win_over += need
    }
    return cud_dev_zeroed(bytes)
}

//! whether device address `b` is a window plane carved off the ring: not a device allocation to free
def private crd_win_owns(r : CudRdec; b : uint64) : bool {
    for (k in range(r.win_spans)) {
        return true if (r.win_len[k] > 0l && b >= r.win_base[k] && b < r.win_base[k] + uint64(r.win_len[k]))
    }
    return false
}

//! A prompt's window is about to run: where its planes ride the cache ring, the ring gives up its tails and the experts
//! there leave. The planes start with whatever the tails held: a window plane is written before it is read
def private crd_window_hold(var r : CudRdec) {
    return if (r.win_held || !cud_ring_window_ready())
    if (!r.win_on) {
        r.win_spans = cud_ring_window_spans()
        verify(r.win_spans <= 8, "cud decode: the cache ring lends the window more spans than the driver holds")
        for (k in range(r.win_spans)) {
            let span = cud_ring_window_span(k)
            r.win_base[k] = span.base
            r.win_len[k] = span.len
            r.win_mid[k] = span.mid
            r.win_lim[k] = span.len
            r.win_org[k] = 0l
        }
        r.win_on = true
    }
    return if (g_env_gpu.gpu_pf_fit != 0l)   // the ring gives up what the layout takes, once it is laid (`crd_window_take`)
    cud_ring_window_hold()
    r.win_held = true
}

//! under DASLLAMA_GPU_PF_FIT the ring gives up the blocks the laid planes take; the ends whole where the planes are not laid by the call
def private crd_window_take(var r : CudRdec) {
    return if (g_env_gpu.gpu_pf_fit == 0l || !r.win_on)
    if (!r.pf_fit) {
        if (!r.win_held) {
            cud_ring_window_hold()
            r.win_held = true
        }
        return
    }
    var at : uint64[8]
    var bytes : int64[8]
    for (k in range(r.win_spans)) {
        at[k] = r.win_base[k] + uint64(r.win_org[k])
        bytes[k] = r.win_at[k]
    }
    cud_ring_window_take(at, bytes)
    r.win_held = true
}

//! the window's rows for a call of `npos` rows: the full window, or under DASLLAMA_GPU_PF_FIT the least of 128, 256, 512 ...
//! rows that holds the call
def private crd_pf_class(r : CudRdec; npos : int64) : int64 {
    return r.pf_np if (!r.pf_fit)
    var c = 128l
    while (c < npos && c < r.pf_np_full) {
        c *= 2l
    }
    return min(c, r.pf_np_full)
}

//! the ring-borne window planes laid again for `np` rows. Three passes of the setups' carves: the bytes in all, then each
//! span held to its own share of them (the last takes what the others' whole planes left), then the planes placed with a
//! span's block about the boundary of the two rings that meet in it - so every ring gives up its share and no more
def private crd_pf_lay(var r : CudRdec; np : int64) {
    r.pf_relay = true
    r.pf_np_ask = np
    for (lap in range(3)) {
        for (k in range(r.win_spans)) {
            if (lap == 0) {
                r.win_lim[k] = r.win_len[k]
                r.win_org[k] = 0l
            }
            r.win_at[k] = 0l
        }
        crd_pf_planes(r)
        if (r.pf_hc_ready) {
            crd_pf_hc_setup(r)
        }
        if (r.pf_head_set) {
            crd_pf_head_setup(r)
        }
        if (lap == 0) {
            var total = 0l
            var room = 0l
            for (k in range(r.win_spans)) {
                total += r.win_at[k]
                room += r.win_len[k]
            }
            for (k in range(r.win_spans)) {
                let share = (int64(double(total) * double(r.win_len[k]) / double(max(room, 1l))) + 255l) / 256l * 256l
                r.win_lim[k] = k + 1 == r.win_spans ? r.win_len[k] : min(r.win_len[k], share)
            }
        } elif (lap == 1) {
            for (k in range(r.win_spans)) {
                let used = r.win_at[k]
                let below = int64(double(used) * double(r.win_mid[k]) / double(max(r.win_len[k], 1l)))
                r.win_org[k] = clamp(r.win_mid[k] - below, 0l, r.win_len[k] - used) / 256l * 256l
            }
        }
    }
    r.pf_relay = false
    if (g_env_gpu.gpu_prof) {
        var used = 0l
        for (k in range(r.win_spans)) {
            used += r.win_at[k]
        }
        to_log(LOG_INFO, "dasLLAMA cuda resident: the window's planes laid for {np} rows - {used >> 20l} MB of the ring's window spans\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
}

//! decode runs no window plane: the ring takes its tails back
def private crd_window_release(var r : CudRdec) {
    return if (!r.win_held)
    cud_ring_window_release()
    r.win_held = false
}

//! the window chain's planes, once a residency: np rows a plane at the model's widest layer, the f16 feeds carrying the tiles'
//! read slack, a schedule buffer a role a layer
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#cuda-window-planes-at-arm")]
def private crd_pf_setup(var r : CudRdec; at_prompt : bool = false) {
    return if (r.pf_np > 0l || cud_ring_window_wanted() && !r.win_on && !at_prompt)
    let failures = cud_dev_failures()
    crd_pf_planes(r)
    let host_cut_null = r.experts_host && (r.pf_ones == 0ul || r.pf_ident == 0ul)   //! the two planes `buf_upload` takes, which no failure count sees
    r.pf_failed = r.pf_failed || g_crd_pf_fault || cud_dev_failures() != failures || host_cut_null
    if (r.pf_failed) {
        to_log(LOG_ERROR, "dasLLAMA cuda resident: the window chain's planes ({r.pf_np} rows) found no room on the device ({cuda_last_error()}) - a prompt window will refuse by name\n")
    }
}

//! the window chain's planes for a window about to run: set up where the arm did not, and a refusal by name where the card
//! had no room for them
def private crd_pf_ready(var r : CudRdec; npos : int64 = 0l) {
    crd_window_hold(r)
    let first = r.pf_np == 0l
    crd_pf_setup(r, true)
    if (first && r.pf_np > 0l) {
        r.pf_np_full = r.pf_np
        r.pf_fit = g_env_gpu.gpu_pf_fit != 0l && r.win_on && r.win_over == 0l && !r.pf_failed && r.pf_np % 128l == 0l
        if (r.pf_fit) {
            to_log(LOG_INFO, "dasLLAMA cuda resident: the window's planes are laid for each prompt call's rows, 128 rows to {r.pf_np_full} (DASLLAMA_GPU_PF_FIT), and the cache ring gives up what a layout takes\n")
        }
    }
    if (r.pf_fit && npos > 0l) {
        var want = crd_pf_class(r, npos)
        if (r.win_held) {
            want = max(want, r.pf_np)   // a prompt's later call never shrinks the planes under it
        }
        if (want != r.pf_np) {
            crd_pf_lay(r, want)
        }
    }
    crd_window_take(r)
    if (r.win_over > 0l && !r.pf_failed) {
        to_log(LOG_WARNING, "dasLLAMA cuda resident: {r.win_over >> 20l} MB of the window's planes found no room in the cache ring's window spans and took device room of their own\n")
        r.win_over = 0l
    }
    if (r.pf_failed) {
        panic("dasLLAMA cuda resident: the window chain's planes found no room on the device when the driver armed - the card was full before the residency plan's scratch was taken; lower the context (DASLLAMA_GPU_CTX_MAX) or free the card")
    }
}

//! `crd_pf_setup`'s allocations
def private crd_pf_planes(var r : CudRdec) {   // nolint:STYLE037 - one window's plane list: each guard a family's planes, all sized off the same window rows
    let np_full = r.hybrid && !crd_dn_chunk_on(r) ? min(pf_window_rows(), DN_WINDOW) : pf_window_rows()   // the token-at-a-time scan stages a window's decays in DN_WINDOW floats of workgroup memory; the chunked scan walks any window
    let np = r.pf_np_ask > 0l ? r.pf_np_ask : np_full
    r.pf_wlen = np
    let dim = r.dim
    var qd = r.qd
    var kvd = r.kv_dim
    var hid = r.hidden
    for (L in r.layers) {
        qd = max(qd, L.qd)
        kvd = max(kvd, L.kvd)
        hid = max(hid, L.hid)
    }
    let slack = np + TILE_READ_SLACK
    r.pf_np = np
    r.pf_x = crd_pf_dev(r, np * dim * 4l)
    r.pf_xf = crd_pf_dev(r, slack * dim * 2l)
    r.pf_q = crd_pf_dev(r, np * (r.q_gated ? 2l * qd : qd) * 4l)
    if (r.hybrid) {
        let cd = r.dn_cd
        let di = r.dn_di
        r.pf_dnqkv = crd_pf_dev(r, np * cd * 4l)
        r.pf_dnconv = crd_pf_dev(r, np * cd * 4l)
        r.pf_dnpre = crd_pf_dev(r, ((np + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) + PF_CAP_WORDS / 2l) * r.dn_nvh * int64(DNC_REC_Q) * 16l)
        r.pf_dnz = crd_pf_dev(r, np * di * 4l)
        r.pf_dnbg = crd_pf_dev(r, np * r.dn_nvh * 4l)
        r.pf_dnws = crd_pf_dev(r, np * di * 4l)
        r.pf_dnof = crd_pf_dev(r, slack * di * 2l)
        r.pf_dnoq = crd_pf_dev(r, np * di)
        r.pf_dnos = crd_pf_dev(r, np * (di / Q8_BLOCK_ELEMS) * 4l)
        r.pf_cap_dev = crd_pf_dev(r, PF_CAP_WORDS * 4l)
    }
    r.pf_kv = crd_pf_dev(r, np * 2l * kvd * 4l)
    r.pf_v = crd_pf_dev(r, np * kvd * 4l)
    if (kv_block_codec(r.kv_dt)) {
        r.pf_kst = crd_pf_dev(r, np * kvd * 4l)
        r.pf_vst = crd_pf_dev(r, np * kvd * 4l)
    }
    r.pf_attn = crd_pf_dev(r, np * qd * 4l)
    r.pf_af = crd_pf_dev(r, slack * qd * 2l)
    r.pf_xb2 = crd_pf_dev(r, np * dim * 4l)
    r.pf_gate = crd_pf_dev(r, np * hid * 4l)
    r.pf_up = crd_pf_dev(r, np * hid * 4l)
    r.pf_hf = crd_pf_dev(r, slack * hid * 2l)
    r.pf_ffnout = crd_pf_dev(r, np * dim * 4l)
    if (r.ple > 0l) {
        r.pf_ple = crd_pf_dev(r, np * r.ple_all * 4l)
        r.pf_pleg = crd_pf_dev(r, np * r.ple * 4l)
        if (r.ple_gpu && !r.pf_relay) {
            r.pf_plep = cud_dev_zeroed(np * r.ple_all * 4l)
        }
    }
    r.pf_cos = crd_pf_dev(r, np * r.cos_elems * 4l)
    r.pf_xq = crd_pf_dev(r, np * dim)
    r.pf_xs = crd_pf_dev(r, np * (dim / Q8_BLOCK_ELEMS) * 4l)
    r.pf_knob = crd_mmq_knob()
    let leaves = crd_mmq_leaves(r)
    r.pf_mmq_min = leaves.min
    r.pf_fp4 = leaves.fp4
    if (r.pf_fp4) {
        r.pf_x4q = crd_pf_dev(r, np * dim / FP4_NIBBLES_PER_BYTE)
        r.pf_x4s = crd_pf_dev(r, np * dim / NV4_FEED_STRIP)
        r.pf_xrs = crd_pf_dev(r, np * 4l)
        r.pf_a4q = crd_pf_dev(r, np * qd / FP4_NIBBLES_PER_BYTE)
        r.pf_a4s = crd_pf_dev(r, np * qd / NV4_FEED_STRIP)
        r.pf_ars = crd_pf_dev(r, np * 4l)
        r.pf_h4q = crd_pf_dev(r, np * hid / FP4_NIBBLES_PER_BYTE)
        r.pf_h4s = crd_pf_dev(r, np * hid / NV4_FEED_STRIP)
        r.pf_hrs = crd_pf_dev(r, np * 4l)
        if (r.hybrid) {
            r.pf_dno4q = crd_pf_dev(r, np * r.dn_di / FP4_NIBBLES_PER_BYTE)
            r.pf_dno4s = crd_pf_dev(r, np * r.dn_di / NV4_FEED_STRIP)
            r.pf_dnors = crd_pf_dev(r, np * 4l)
        }
    }
    r.pf_aq = crd_pf_dev(r, np * qd)
    r.pf_as = crd_pf_dev(r, np * (qd / Q8_BLOCK_ELEMS) * 4l)
    r.pf_hq = crd_pf_dev(r, np * hid)
    r.pf_hs = crd_pf_dev(r, np * (hid / Q8_BLOCK_ELEMS) * 4l)
    if (r.pf_mmq_min) {
        r.pf_xsum = crd_pf_dev(r, np * (dim / Q8_BLOCK_ELEMS) * 4l)
        r.pf_asum = crd_pf_dev(r, np * (qd / Q8_BLOCK_ELEMS) * 4l)
        r.pf_hsum = crd_pf_dev(r, np * (hid / Q8_BLOCK_ELEMS) * 4l)
        if (r.hybrid) {
            r.pf_dnosum = crd_pf_dev(r, np * (r.dn_di / Q8_BLOCK_ELEMS) * 4l)
        }
    }
    if (!r.pf_relay) {
        let pick = empty(leaves.planes) ? "the f16-fed cm2 tiles" : "the MMQ kernels (int8 over Q8_0 feeds; NVFP4 on the FP4 tensor cores) for the {leaves.planes} planes, the f16-fed cm2 tiles for the rest"
        let knob_name = g_cuda_mmq_pin != CUDA_MMQ_UNPINNED ? "set_cuda_mmq_pin" : "DASLLAMA_CUDA_MMQ"
        to_log(LOG_INFO, "dasLLAMA cuda tier: the window chain's GEMMs on {pick} ({knob_name}={r.pf_knob}; a window of {CUD_MMQ_S_ROWS} rows or fewer and an embedding's windows keep the s column whatever the value)\n")
    }
    r.pf_splitk_bytes = 262_144l * int64(g_cud.sm_count)
    r.pf_splitk = crd_pf_dev(r, r.pf_splitk_bytes)
    let dmax = max(max(max(r.q_gated ? 2l * qd : qd, 2l * kvd), max(dim, hid)), max(r.hybrid ? r.dn_cd : 0l, r.hc ? r.hc_n * dim : 0l))
    if (!r.pf_relay) {
        r.pf_sched_words = 4l + max(cm2_tiles_at(dmax, np, 32l), 8l * cm2_tiles_at(dmax, np, 128l))
    }
    if (r.moe) {
        crd_pf_moe_setup(r, np)
    }
    return if (r.pf_relay)   // the schedules are device allocations, made once at the full window
    for (l in range64(r.n_layers)) {
        var L & = unsafe(r.layers[l])
        for (i in range(SCH_COUNT)) {
            L.sch[i] = cud_sched_make(r.pf_sched_words)
        }
    }
}

[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def private crd_window_nv4_product(r : CudRdec; L : CudLayer; base : int64) : bool
    => (r.kv_dt == KVDtype.nvfp4 && r.nv4_fp4_query && r.pf_qsa_pick && crd_attn_gated(r) && L.ring == 0l && L.window == 0l
        && L.hs == 256l && L.attn_cap == 0.0 && L.kvd % 256l == 0l && (base & 7l) == 0l)

//! a gathering window reads the nvfp4 mirror alone: every segment's mirror base takes the product stamps, so no f16 shadow is written for it
[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def private crd_window_nv4_gathers(r : CudRdec; L : CudLayer; wsegs : array<RdecPfSeg>) : bool {
    return false if (!r.pf_qsa_gather)
    for (sg in wsegs) {
        return false if (!crd_window_nv4_product(r, L, crd_seg_mir_base(r, L, sg)))
    }
    return true
}

//! under `rot` the rows land rotated, and the un-rotation runs before the convert or the requant
def private crd_window_attn(r : CudRdec; l : int64; L : CudLayer; kmir, vmir : uint64; wsegs : array<RdecPfSeg>; wlen : int64; shadow, rot : bool) {   // nolint:STYLE037 - one window's attention: the stamp ladder (flash, indexer mask or gather, chunked) shares each part's push and planes
    var s = g_cud.stream
    let qd = L.qd
    let kvd = uint(L.kvd)
    let hs = L.hs
    let ring = shadow ? 0u : uint(L.ring)
    let kv16 = shadow || r.kv_dt == KVDtype.f16
    let o_mmq = crd_site_mmq(r, L.fo, qd, r.dim, L.bo)
    let f16out = !o_mmq && !rot   // the flash tile's f16 twin lands the cm2 feed itself
    let fa_head = hs == 64l || hs == 96l || hs == 128l || hs == 256l || hs == 512l
    // the gate arm and the softcap arm are the h256 stamps' alone, and a gated softcap pairs no stamp: those shapes take the chunked tiles
    let fa = kv16 && fa_head && (!crd_attn_gated(r) || hs == 256l) && cud_fa_cap_ok(hs, L.attn_cap) && !(crd_attn_gated(r) && L.attn_cap != 0.0)
    let convert = !o_mmq && !(fa && f16out)
    let qrow = crd_pf_q_row_stride(r, L)
    let qstride = crd_q_head_stride(r, L)
    let gather_product = shadow && crd_window_nv4_gathers(r, L, wsegs)
    for (sg in wsegs) {
        let mir_base = shadow ? 0u : uint(crd_seg_mir_base(r, L, sg))
        let bound = crd_region_bind(r, sg.region).off   // the mirror's planes at the segment's region; a shadow is one region's rows already
        let kseg = shadow ? kmir : kmir + bound
        let vseg = shadow ? vmir : vmir + bound
        if (fa) {
            var pcf = FaArgs(rows = uint(sg.npos), w0 = uint(sg.pos0), qd = uint(qd), kvd = kvd, kv_mul = uint(L.kv_mul),
                kvbase = mir_base, scale = r.scale, qstride = uint(qrow), qhs = uint(qstride), window = uint(L.window), cap = L.attn_cap,
                sinkoff = uint(l * r.n_heads), row0 = uint(sg.row0), ring = ring)
            var fbufs = fixed_array(r.pf_q, kseg, vseg, f16out ? r.pf_af : r.pf_attn)
            if (r.pf_qsa_pick) {   // an indexer layer's window past the dense rows: the wide tile under the rows' masks
                verify(hs == 256l && L.attn_cap == 0.0 && !r.has_sinks && cud_fa_wide(pcf),
                    "cud prefill: an indexer layer's masked window is the head-256 wide tile's - this layer's shape has no masked stamp")
                pcf.qsa_ratio = uint(r.qsa_ratio)
                if (r.pf_qsa_gather) {
                    pcf.qsa_mw = uint(r.qsa_lw)
                    let gbufs = fixed_array(fbufs[0], fbufs[1], fbufs[2], fbufs[3], r.pf_qsa_list)
                    let gwgs = sg.npos * (int64(kvd) / hs)
                    if (gather_product) {
                        pcf.kvbase = uint(crd_seg_mir_base(r, L, sg)) * KV_NVFP4_BLOCK_BYTES
                        let pbufs = fixed_array(fbufs[0], r.k_slabs[L.mir_slab] + bound, r.v_slabs[L.mir_slab] + bound, fbufs[3], r.pf_qsa_list)
                        if (f16out) {
                            enc_fa_gather_h256_g_f16_fp4_cls(s, pbufs, pcf, gwgs)
                        } else {
                            enc_fa_gather_h256_g_fp4_cls(s, pbufs, pcf, gwgs)
                        }
                    } elif (crd_attn_gated(r)) {
                        if (f16out) {
                            enc_fa_gather_h256_g_f16_cls(s, gbufs, pcf, gwgs)
                        } else {
                            enc_fa_gather_h256_g_cls(s, gbufs, pcf, gwgs)
                        }
                    } elif (f16out) {
                        enc_fa_gather_h256_f16_cls(s, gbufs, pcf, gwgs)
                    } else {
                        enc_fa_gather_h256_cls(s, gbufs, pcf, gwgs)
                    }
                    continue
                }
                pcf.qsa_mw = uint(r.pf_qsa_mw)
                let mbufs = fixed_array(fbufs[0], fbufs[1], fbufs[2], fbufs[3], r.pf_qsa_mask)
                let mbase = crd_seg_mir_base(r, L, sg)
                if (shadow && cud_fa_masked_fp4() == CUD_FA_MASKED_PRODUCT && crd_window_nv4_product(r, L, mbase)) {
                    pcf.kvbase = uint(mbase) * KV_NVFP4_BLOCK_BYTES
                    let pbufs = fixed_array(fbufs[0], r.k_slabs[L.mir_slab] + bound, fbufs[2], fbufs[3], r.pf_qsa_mask)
                    if (f16out) {
                        enc_fa_mma_h256_g_f16_qsa_fp4_cls(s, pbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                    } else {
                        enc_fa_mma_h256_g_qsa_fp4_cls(s, pbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                    }
                } elif (crd_attn_gated(r)) {
                    if (f16out) {
                        enc_fa_mma_h256_g_f16_qsa_cls(s, mbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                    } else {
                        enc_fa_mma_h256_g_qsa_cls(s, mbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                    }
                } elif (f16out) {
                    enc_fa_mma_h256_f16_qsa_cls(s, mbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                } else {
                    enc_fa_mma_h256_qsa_cls(s, mbufs, pcf, cud_fa_wide_wgs(pcf, 256l))
                }
                continue
            }
            cud_fa_enc(s, hs, crd_attn_gated(r), f16out, r.has_sinks, fbufs, r.sinks, pcf, fa_stamp_wgs(cud_fa_khr(hs), r.n_heads, sg.npos))
        } else {
            var pca = DaAttnBArgs(npos = uint(sg.npos), nh = uint(r.n_heads), kvd = kvd, hs = uint(hs), kv_mul = uint(L.kv_mul),
                kbase = mir_base, vbase = mir_base, w0 = uint(sg.pos0), scale = r.scale, qhs = uint(qstride), gated = crd_attn_gated(r) ? 1u : 0u,
                window = uint(L.window), cap = L.attn_cap, row0 = uint(sg.row0), ring = ring)
            var abufs = fixed_array(r.pf_q, kseg, vseg, r.pf_attn)
            if (hs > 256l) {   // the wide-head twin: a 4-row q tile (gemma-4's global layers at 512)
                let wwgs = at_attn_tile_wgs(r.n_heads, sg.npos, 4l)
                if (kv16) {
                    enc_da_attn_bw_f16_cls(s, abufs, pca, wwgs)
                } else {
                    enc_da_attn_bw_cls(s, abufs, pca, wwgs)
                }
            } else {
                let awgs = at_attn_tile_wgs(r.n_heads, sg.npos)
                if (kv16) {
                    enc_da_attn_b_f16_cls(s, abufs, pca, awgs)
                } else {
                    enc_da_attn_b_cls(s, abufs, pca, awgs)
                }
            }
        }
    }
    if (rot) {
        crd_tq4_unrot(r, s, r.pf_attn, r.pf_q, hs, wlen, qd, qrow, qstride)
    }
    if (convert) {
        var pcc = gk_f16_rows_args(uint(wlen * qd))
        enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_attn, r.pf_af), pcc, rq_wgs(false, wlen * qd))
    }
    if (o_mmq && L.fo == int(KqFmt.nv4)) {
        var pcf = Fp4RowsArgs(k = uint(qd), inbase = 0u)
        enc_fp4_rows(s, fixed_array(r.pf_attn, r.pf_a4q, r.pf_a4s, r.pf_ars), pcf, wlen)
    } elif (o_mmq) {
        var pcq = RqArgs(inbase = 0u, nblk = uint(wlen * qd / kq_unit(false)), lo = 0.0, hi = 0.0)
        if (r.pf_mmq_min) {
            enc_cls_dn_rq_sum(s, fixed_array(r.pf_attn, r.pf_aq, r.pf_as, r.pf_asum), pcq, rq_wgs(false, wlen * qd))
        } else {
            enc_cls_dn_rq(s, fixed_array(r.pf_attn, r.pf_aq, r.pf_as), pcq, rq_wgs(false, wlen * qd))
        }
    }
}

//! a block codec holds one segment: stage from row 0, the store quantizes, the shadow pass dequantizes what the tiles read
def private crd_window_kv(r : CudRdec; l : int64; L : CudLayer; kmir, vmir : uint64; wsegs : array<RdecPfSeg>; wlen, voff, kstride : int64; kv_only : bool = false) {
    var s = g_cud.stream
    let qd = L.qd
    let kvd = L.kvd
    let hs = uint(L.hs)
    let kvq = kv_block_codec(r.kv_dt)
    let cos = kv_only ? r.pf_hcos : r.pf_cos
    let nqh = kv_only ? 0l : r.n_heads
    verify(!kvq || long_length(wsegs) == 1l, "cud prefill: a block codec's window holds one segment")
    if (r.qk_norm) {
        crd_window_qkn_rope(r, l, L, kmir, vmir, wsegs, voff, kstride, cos, nqh)
        return if (!kvq)
        crd_window_kv_codec(r, L, kmir, vmir, wsegs, wlen)
        return
    }
    let qpairs = kv_only ? 0l : qd / 2l   // the warm's store-only pass ropes the k pairs alone: nothing reads its q rows
    let pairs = qpairs + kvd / 2l
    var rbufs = fixed_array(r.pf_q, r.pf_kv, r.pf_kv, r.pf_kst, r.pf_vst, crd_bias_plane(r), cos, cos)
    for (sg in wsegs) {
        if (!kvq) {
            let bound = crd_region_bind(r, sg.region).off
            rbufs[3] = kmir + bound
            rbufs[4] = vmir + bound
        }
        var pcr = GkRopeKvArgs(qd = uint(qd), kvd = uint(kvd), hs = hs, rot = uint(L.rot), neox = r.neox ? 1u : 0u,
            npairs_q = uint(qpairs), npairs = uint(pairs), mirbase = kvq ? 0u : uint(crd_seg_mir_base(r, L, sg)), rows = uint(sg.npos),
            pos0 = uint(kvq ? sg.row0 : sg.pos0), voff = uint(voff), kvrow = uint(kstride), qhs = hs, qrow = uint(qd), boff = uint(L.boff),
            has_bias = crd_hasb(r), cstride = uint(r.cos_elems), ccos = uint(L.cbase), row0 = uint(sg.row0), ring = kvq ? 0u : uint(L.ring))
        let rwgs = (sg.npos * pairs + 255l) / 256l
        if (r.kv_dt == KVDtype.f16) {
            enc_rope_kv_b_f16_cls(s, rbufs, pcr, rwgs)
        } else {
            enc_rope_kv_b_cls(s, rbufs, pcr, rwgs)
        }
    }
    return if (!kvq)
    crd_window_kv_codec(r, L, kmir, vmir, wsegs, wlen)
}

//! the q/k-normed model's window rows through the fused norm, rope and K/V store, `nqh` q heads a row (0 on the head warm's store-only pass)
def private crd_window_qkn_rope(r : CudRdec; l : int64; L : CudLayer; kmir, vmir : uint64; wsegs : array<RdecPfSeg>; voff, kstride : int64; cos : uint64; nqh : int64) {
    var s = g_cud.stream
    let kvq = kv_block_codec(r.kv_dt)
    let nkh = L.kv_shared ? 0l : L.kvd / L.hs
    var qbufs = fixed_array(r.pf_q, r.pf_kv, r.pf_kst, r.pf_vst, cos, r.norms, r.tok, crd_bias_plane(r), r.pf_kv)
    for (sg in wsegs) {
        if (!kvq) {
            let bound = crd_region_bind(r, sg.region).off
            qbufs[2] = kmir + bound
            qbufs[3] = vmir + bound
        }
        var pcf = crd_qkn_rope_args(r, l, L, kvq ? 0l : crd_seg_mir_base(r, L, sg), nkh, kstride, crd_pf_q_row_stride(r, L), kvq ? 0l : L.ring)
        pcf.win = 1u
        pcf.pos0 = uint(kvq ? sg.row0 : sg.pos0)
        pcf.row0 = uint(sg.row0)
        pcf.kbase = 0u
        pcf.vbase = uint(voff)
        pcf.nh = uint(nqh)
        pcf.rowwg = uint(nqh + nkh)
        if (r.kv_dt == KVDtype.f16) {
            enc_qkn_rope_f16_cls(s, qbufs, pcf, (nqh + nkh) * sg.npos)
        } else {
            enc_qkn_rope_cls(s, qbufs, pcf, (nqh + nkh) * sg.npos)
        }
    }
}

//! the shadow starts on a 64-key step under the window from `pos0`; 0 on a flat layer or a window not yet past its span
def private kv_shadow_pos0(window, pos0 : int64) : int64 => window != 0l && pos0 > window ? ((pos0 - window) / 64l) * 64l : 0l

//! a block codec's window after the rope staged the floats: the store quantizes them into the mirror, the shadow pass dequantizes what the tiles read off the shadow
[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def private crd_window_kv_codec(r : CudRdec; L : CudLayer; kmir, vmir : uint64; wsegs : array<RdecPfSeg>; wlen : int64) {
    var s = g_cud.stream
    let kvd = L.kvd
    let hs = uint(L.hs)
    let pos0w = wsegs[0].pos0
    let mir_base = uint(crd_bound_base(r, L, wsegs[0].region))
    let bound = crd_region_bind(r, wsegs[0].region).off
    let kreg = kmir + bound
    let vreg = vmir + bound
    let tq4 = r.kv_dt == KVDtype.tq4
    if (tq4) {   // a shared-KV layer rotates its query and stores nothing: its donor's rows stand in the mirror
        let nkh = L.kv_shared ? 0l : kvd / L.hs
        var pct = KvTqStoreArgs(kvd = uint(kvd), hs = hs, layerbase = mir_base, pos0 = uint(pos0w), nqh = uint(r.n_heads), nkh = uint(nkh),
            qrow = uint(crd_pf_q_row_stride(r, L)), qstride = uint(crd_q_head_stride(r, L)), inv_sqrt_hs = 1.0 / sqrt(float(hs)), ring = uint(L.ring))
        enc_kv_tq4_store_b_cls(s, fixed_array(r.pf_q, r.pf_kst, r.pf_vst, kreg, vreg, r.tq4_signs), pct, wlen * (r.n_heads + 2l * nkh))
    } elif (!L.kv_shared) {
        var pcs = KvQStoreArgs(kvd = uint(kvd), rows = uint(wlen), layerbase = mir_base, pos0 = uint(pos0w), ring = uint(L.ring))
        if (r.kv_dt == KVDtype.nvfp4) {
            enc_kv_nv4_store_b_cls(s, fixed_array(r.pf_kst, r.pf_vst, kreg, vreg), pcs, kv_store_wgs(wlen * kvd))
        } else {
            enc_kv_q8_store_b_cls(s, fixed_array(r.pf_kst, r.pf_vst, kreg, vreg), pcs, kv_store_wgs(wlen * kvd))
        }
    }
    return if (crd_window_nv4_gathers(r, L, wsegs))
    let kvlen = pos0w + wlen
    let shadow_pos0 = kv_shadow_pos0(L.window, pos0w)
    var pch = KvQShadowArgs(kvd = uint(kvd), pos0 = uint(shadow_pos0), rows = uint(kvlen - shadow_pos0), layerbase = mir_base, ring = uint(L.ring))
    let shwgs = (kv_row_units(g_crd.kv_dt, kvd) * (kvlen - shadow_pos0) + 255l) / 256l
    if (tq4) {
        enc_kv_tq4_shadow_cls(s, fixed_array(kreg, vreg, r.ksh, r.vsh), pch, shwgs)
    } elif (r.kv_dt == KVDtype.nvfp4) {
        enc_kv_nv4_shadow_cls(s, fixed_array(kreg, vreg, r.ksh, r.vsh), pch, shwgs)
    } else {
        enc_kv_q8_shadow_cls(s, fixed_array(kreg, vreg, r.ksh, r.vsh), pch, shwgs)
    }
}

let private CUD_MOE_SCHED_BYTES = 262_144l         //! an expert tile schedule's plane: the records, then the s and m dispatches' maps
def private crd_moe_bounds(r : CudRdec; nk : int64) : tuple<gu : int64; dn : int64; mgu : int64; mdn : int64> => moe_sched_bounds(r.ne, r.nfe, r.dim, nk, false)

//! the window chain's routed-block planes, once a residency
def private crd_pf_moe_setup(var r : CudRdec; np : int64) {
    let dim = r.dim
    let nfe = r.nfe
    let nk = np * r.k
    r.pf_nk = nk
    let bounds = crd_moe_bounds(r, nk)
    verify((MOE_SCHED_MAP_OFF + max(bounds.gu + bounds.mgu, bounds.dn + bounds.mdn)) * 4l <= CUD_MOE_SCHED_BYTES, "cud prefill: the routed block's schedule exceeds its plane")
    verify(max(max(bounds.gu, bounds.dn), max(bounds.mgu, bounds.mdn)) <= 65535l, "cud prefill: the routed block's s or m dispatch outgrows the schedule's 16-bit workgroup count")
    r.pf_xb = crd_pf_dev(r, np * dim * 4l)
    r.pf_mlog = crd_pf_dev(r, np * r.ner * 4l)
    r.pf_midx = crd_pf_dev(r, nk * 4l)
    r.pf_mw = crd_pf_dev(r, nk * 4l)
    r.pf_minv = crd_pf_dev(r, nk * 4l)
    r.pf_bex = crd_pf_dev(r, nk * 4l)
    r.pf_msch1 = crd_pf_dev(r, CUD_MOE_SCHED_BYTES)
    r.pf_msch3 = crd_pf_dev(r, CUD_MOE_SCHED_BYTES)
    r.pf_msch2 = crd_pf_dev(r, CUD_MOE_SCHED_BYTES)
    r.pf_mxg = crd_pf_dev(r, (nk + TILE_READ_SLACK) * dim * 2l)
    r.pf_mhf = crd_pf_dev(r, (nk + TILE_READ_SLACK) * nfe * 2l)
    r.pf_my1 = crd_pf_dev(r, nk * nfe * 4l)
    r.pf_my2 = crd_pf_dev(r, nk * nfe * 4l)
    r.pf_mdn = crd_pf_dev(r, nk * dim * 4l)
    if (r.experts_host && r.pf_relay) {
        r.pf_hacc_dev = r.pf_mdn
    } elif (r.experts_host) {
        let hx = cuda_mem_alloc_host_mapped(uint64(np * dim * 4l))
        let hl = cuda_mem_alloc_host_mapped(uint64(np * r.ner * 4l))
        let ha = cuda_mem_alloc_host_mapped(uint64(np * dim * 4l))
        r.pf_hx_host = hx.host; r.pf_hx_dev = hx.dev
        r.pf_hlog_host = hl.host; r.pf_hlog_dev = hl.dev
        r.pf_hacc_host = ha.host; r.pf_hacc_dev = r.pf_mdn
        if (r.pf_hx_host == null || r.pf_hlog_host == null || r.pf_hacc_host == null) {
            panic("cud prefill: the window's host cut blocks did not allocate ({cuda_last_error()})")
        }
        var ones <- [for (_i in range64(np)); 1.0]
        r.pf_ones = buf_upload(ones, g_cud.stream)
        r.pf_ident = cud_ramp(np)
    } else {   // the chain's device routed layers' sum rows, a row a position
        r.pf_hacc_dev = crd_pf_dev(r, np * dim * 4l)
    }
    var any_mmq = false
    for (L in r.layers) {
        any_mmq ||= L.moe_mmq
    }
    if (any_mmq && (r.pf_mmq_rows == 0l || r.pf_relay)) {
        crd_pf_moe_mmq_setup(r)
    }
}

//! the FP4 expert chain's planes, once a residency, made on the first routed layer whose stacks take the leaf (`CudLayer.moe_mmq`)
def private crd_pf_moe_mmq_setup(var r : CudRdec) {
    let dim = r.dim
    let nfe = r.nfe
    let rows = r.pf_nk
    let xrows = rows + TILE_READ_SLACK
    let failures = cud_dev_failures()
    r.pf_mmq_rows = rows
    r.pf_mxf = crd_pf_dev(r, xrows * dim * 4l)
    r.pf_mx4q = crd_pf_dev(r, xrows * dim / FP4_NIBBLES_PER_BYTE)
    r.pf_mx4s = crd_pf_dev(r, xrows * (dim / MX4_FEED_WORD_ELEMS) * 4l)
    r.pf_mxrs = crd_pf_dev(r, xrows * 4l)
    r.pf_mh4q = crd_pf_dev(r, xrows * nfe / FP4_NIBBLES_PER_BYTE)
    r.pf_mh4s = crd_pf_dev(r, xrows * (nfe / MX4_FEED_WORD_ELEMS) * 4l)
    r.pf_mhrs = crd_pf_dev(r, xrows * 4l)
    r.pf_mmy1 = crd_pf_dev(r, rows * nfe * 4l)
    r.pf_mmy2 = crd_pf_dev(r, rows * nfe * 4l)
    r.pf_mmdn = crd_pf_dev(r, rows * dim * 4l)
    return if (r.pf_relay)
    if (r.pf_fit) {
        crd_pf_lay(r, r.pf_np)
        if (r.win_held) {
            crd_window_take(r)
        }
    }
    if ((g_crd_mmq_fault || cud_dev_failures() != failures) && !r.pf_failed) {   // past the arm's own count where `set_moe_experts` sizes the chain: the window refuses by name as for the arm's planes
        r.pf_failed = true
        to_log(LOG_ERROR, "dasLLAMA cuda resident: the FP4 expert chain's planes ({rows} rows) found no room on the device ({cuda_last_error()}) - a prompt window will refuse by name\n")
    }
    to_log(LOG_INFO, "dasLLAMA cuda resident: the routed block's expert pieces on the FP4 expert chain under DASLLAMA_CUDA_MMQ={r.pf_knob != CUDA_MMQ_UNPINNED ? r.pf_knob : crd_mmq_knob()} (set_cuda_mmq_pin under a test's pin; 0 keeps them on the cm2 s and e tiles) - the gathered rows as the stacks' FP4 feed over the schedule's s and m columns ({rows} bucket rows a window)\n")
}

//! one expert plane's FP4 tiles over the window's schedule - its m and s pieces, each dispatch at its map - the rows into `y` [bucket rows x d]
def private crd_moe_mmq(var s : void?; fmt : int; sched : uint64; map_s, map_m, wgs_s, wgs_m : int64; x4q, x4s, xrs, y : uint64; n, d : int64) {
    let a = g_cud_arenas[fmt]
    var pcm = MmqFp4Args(n = uint(n), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(map_m))
    var pcs = MmqFp4Args(n = uint(n), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(map_s))
    var bufs = fixed_array(a.wq, a.ws, x4q, x4s, xrs, y, sched)
    if (fmt == int(KqFmt.mx4)) {
        enc_mx4_fp4_mmq_moe(s, bufs, pcm, wgs_m)
        enc_mx4_fp4_mmq_moe_s(s, bufs, pcs, wgs_s)
    } else {
        verify(fmt == int(KqFmt.nv4), "cud prefill: the FP4 expert chain serves the mx4 and nv4 stacks alone")
        enc_nv4_fp4_mmq_moe(s, bufs, pcm, wgs_m)
        enc_nv4_fp4_mmq_moe_s(s, bufs, pcs, wgs_s)
    }
}

def private crd_x_feeds_from(r : CudRdec; var s : void?; src : uint64; wlen : int64; feeds : tuple<mmq : bool; fp4 : bool; f16 : bool>) {
    let dim = r.dim
    if (feeds.f16) {
        var pcc = gk_f16_rows_args(uint(wlen * dim))
        enc_tower_clamp_cvt_cls(s, fixed_array(src, r.pf_xf), pcc, rq_wgs(false, wlen * dim))
    }
    if (feeds.mmq) {
        var pcq = RqArgs(inbase = 0u, nblk = uint(wlen * dim / kq_unit(false)), lo = 0.0, hi = 0.0)
        if (r.pf_mmq_min) {
            enc_cls_dn_rq_sum(s, fixed_array(src, r.pf_xq, r.pf_xs, r.pf_xsum), pcq, rq_wgs(false, wlen * dim))
        } else {
            enc_cls_dn_rq(s, fixed_array(src, r.pf_xq, r.pf_xs), pcq, rq_wgs(false, wlen * dim))
        }
    }
    if (feeds.fp4) {
        var pcf = Fp4RowsArgs(k = uint(dim), inbase = 0u)
        enc_fp4_rows(s, fixed_array(src, r.pf_x4q, r.pf_x4s, r.pf_xrs), pcf, wlen)
    }
}

//! one expert stack's tiles over the window's schedule: the m pieces on the e column, then the s pieces on the s column, each
//! dispatch over [wq, ws, schedule, xg, y] at its map
def private crd_moe_tiles(var s : void?; fmt : int; sched, xg, y : uint64; n, d : int64; map_s, map_m, wgs_s, wgs_m : int64) {
    let a = g_cud_arenas[fmt]
    var pcm = BatchArgs(n = uint(n), d = uint(d), map_off = uint(map_m), ksplit = 0u)
    cud_cm2_enc(fmt, CUD_CM2_TC_E, s, fixed_array(a.wq, a.ws, sched, xg, y), pcm, wgs_m)
    var pcs = BatchArgs(n = uint(n), d = uint(d), map_off = uint(map_s), ksplit = 0u)
    cud_cm2_enc(fmt, CUD_CM2_TC_S, s, fixed_array(a.wq, a.ws, sched, xg, y), pcs, wgs_s)
}

//! the window's dense FFN over the fed normed rows: the gate and up sites, the activation into the down site's feed, the down site into ffnout
def private crd_window_ffn(r : CudRdec; var s : void?; var L : CudLayer; wlen : int64) {
    let dim = r.dim
    let hid = L.hid
    crd_site(r, L.sch[SCH_G], L.f1, L.b1, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_gate, dim, hid, wlen)
    crd_site(r, L.sch[SCH_U], L.f3, L.b3, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_up, dim, hid, wlen)
    var pc12 = ActArgs(nelem = uint(wlen * hid), act = L.gelu ? ACT_GELU : ACT_SILU, nblk = uint(wlen * hid / kq_unit(false)), elem0 = 0u)
    let feed = crd_feed_of(crd_site_mmq(r, L.f2, hid, dim, L.b2), L.f2, r.pf_mmq_min)
    if (feed == CrdFeed.f16) {
        enc_actf16_cls(s, fixed_array(r.pf_gate, r.pf_up, r.pf_hf), pc12, rq_wgs(false, wlen * hid))
    } elif (feed == CrdFeed.fp4) {
        var pcf = Fp4RowsArgs(k = uint(hid), inbase = 0u, act = L.gelu ? ACT_GELU : ACT_SILU)
        enc_fp4_actrows(s, fixed_array(r.pf_gate, r.pf_up, r.pf_h4q, r.pf_h4s, r.pf_hrs), pcf, wlen)
    } elif (feed == CrdFeed.q8sum) {
        enc_q8_actrq_sum_cls(s, fixed_array(r.pf_gate, r.pf_up, r.pf_hq, r.pf_hs, r.pf_hsum), pc12, rq_wgs(false, wlen * hid))
    } else {
        enc_q8_actrq_cls(s, fixed_array(r.pf_gate, r.pf_up, r.pf_hq, r.pf_hs), pc12, rq_wgs(false, wlen * hid))
    }
    crd_site(r, L.sch[SCH_D], L.f2, L.b2, r.pf_hf, r.pf_hq, r.pf_hs, r.pf_hsum, r.pf_h4q, r.pf_h4s, r.pf_hrs, r.pf_ffnout, hid, dim, wlen)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_MOE.md#vk-prefill-moe-block")]
def private crd_window_moe(r : CudRdec; var s : void?; l : int64; var L : CudLayer; wlen : int64; segs, wsegs : array<RdecPfSeg>; experts : RdecHostExpertsRowsFn) {
    var pc8 = crd_wo_ar_args(r, L)
    enc_cls_ar(s, fixed_array(r.pf_x, r.pf_xb2, r.norms, r.pf_xb), pc8, wlen)
    if (L.experts_host) {
        crd_window_host_cut(r, s, l, L, wlen, segs, wsegs, experts)
        return
    }
    let mdn = crd_window_moe_slots(r, s, L, wlen)
    let last_layer = l + 1l == r.n_layers
    if (L.moe_g4) {
        var pcg4 = crd_g4_comb_args(r, L)
        enc_cls_ar_comb_g4(s, fixed_array(r.pf_x, r.pf_minv, r.pf_mw, mdn, r.pf_ffnout, r.norms, r.pf_xb), pcg4, wlen)
    } else {
        var pc14 = crd_comb_args(r, L)
        enc_cls_ar_comb(s, fixed_array(r.pf_x, r.pf_ffnout, r.norms, r.pf_xb, r.pf_minv, r.pf_mw, mdn, r.pf_mlog, r.moe_db, r.pf_midx), pc14, wlen)
    }
    if (!last_layer) {
        crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_head_feeds(r, r.layers[l + 1l]))
        return
    }
    crd_window_cls_feed(r, s, r.pf_xb, segs, wsegs)
}

//! a device routed layer's window rows, the shared tail through the down tiles; returns the plane of the slots' down rows in bucket
//! order - a slot's row is found through pf_minv
def private crd_window_moe_slots(r : CudRdec; var s : void?; var L : CudLayer; wlen : int64) : uint64 {
    let dim = r.dim
    let nfe = r.nfe
    let k = r.k
    let ne = r.ne
    let nk = wlen * k
    if (L.b1 >= 0l) {
        crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_gu_feeds(r, L))
        crd_window_ffn(r, s, L, wlen)
    }
    crd_window_router(r, s, L, wlen)
    var pct = crd_topk_args(r, L)
    cud_topk_rows_enc(ne, s, fixed_array(r.pf_mlog, r.pf_mw, r.moe_ds, r.moe_rb, r.pf_midx), pct, wlen)
    if (L.moe_g4) {   // the routed feed the gather reads
        crd_g4_feed(r, s, L, r.pf_x, r.pf_ffnout, r.pf_xb, wlen)
    }
    let bounds = crd_moe_bounds(r, nk)
    let map_m_gu = MOE_SCHED_MAP_OFF + bounds.gu
    let map_m_dn = MOE_SCHED_MAP_OFF + bounds.dn
    var pcs = gk_sched_args(nk, ne, nfe, dim, 128u, false, bounds, L.be1, L.be3, L.be2, L.fe1, L.fe3, L.fe2)
    cud_moe_sched_enc(ne, s, fixed_array(r.pf_midx, r.pf_minv, r.pf_msch1, r.pf_msch3, r.pf_msch2, r.pf_bex), pcs)
    var pca = ActArgs(nelem = uint(nk * nfe), act = act_code(r.act_oai, r.is_gelu), nblk = uint(nk * nfe / kq_unit(false)), elem0 = 0u,
        bias_on = r.exps_bias ? 1u : 0u, gboff = uint(L.router_slot * ne * nfe), brow = uint(nfe))
    var mdn = r.pf_mdn
    if (L.moe_mmq) {
        let nv4 = L.fe1 == int(KqFmt.nv4)
        var pcx = Fp4RowsArgs(k = uint(dim), inbase = 0u)
        if (cud_alt(CUD_ALT_PF_MOE_FEED)) {
            // the positions' feed stands in the float gather's plane, unused on this path: nibble words, then code words, then row scales
            let pq = r.pf_mxf
            let ps = pq + uint64(wlen * dim / FP4_NIBBLES_PER_BYTE)
            let prs = ps + uint64(wlen * (dim / MX4_FEED_WORD_ELEMS) * 4l)
            var pin = fixed_array(r.pf_xb, pq, ps, prs)
            if (nv4) {
                enc_fp4_rows(s, pin, pcx, wlen)
            } else {
                enc_mx4_rows(s, pin, pcx, wlen)
            }
            var pcgf = GatherFp4Args(n = uint(dim), k = uint(k), r1 = uint(nk))
            enc_moe_gather_fp4_cls(s, fixed_array(pq, ps, prs, r.pf_minv, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs), pcgf, nk)
        } else {
            var pcgp = GatherArgs(n = uint(dim), k = uint(k), r0 = 0u, r1 = uint(nk))
            enc_moe_gather_f32_cls(s, fixed_array(r.pf_xb, r.pf_minv, r.pf_mxf), pcgp, nk)
            var xin = fixed_array(r.pf_mxf, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs)
            if (nv4) {
                enc_fp4_rows(s, xin, pcx, nk + TILE_READ_SLACK)
            } else {
                enc_mx4_rows(s, xin, pcx, nk + TILE_READ_SLACK)
            }
        }
        crd_moe_mmq(s, L.fe1, r.pf_msch1, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs, r.pf_mmy1, dim, nfe)
        crd_moe_mmq(s, L.fe3, r.pf_msch3, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu, r.pf_mx4q, r.pf_mx4s, r.pf_mxrs, r.pf_mmy2, dim, nfe)
        var pch = Fp4RowsArgs(k = uint(nfe), inbase = 0u, act = pca.act, gboff = pca.gboff)
        var hin = fixed_array(r.pf_mmy1, r.pf_mmy2, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs)
        if (nv4) {
            enc_fp4_actrows(s, hin, pch, nk)
        } elif (r.exps_bias) {
            enc_mx4_actrows_b(s, fixed_array(r.pf_mmy1, r.pf_mmy2, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs, r.moe_gb, r.moe_ub, r.pf_bex), pch, nk)
        } else {
            enc_mx4_actrows(s, hin, pch, nk)
        }
        crd_moe_mmq(s, L.fe2, r.pf_msch2, MOE_SCHED_MAP_OFF, map_m_dn, bounds.dn, bounds.mdn, r.pf_mh4q, r.pf_mh4s, r.pf_mhrs, r.pf_mmdn, nfe, dim)
        mdn = r.pf_mmdn
    } else {
        var pcgt = GatherArgs(n = uint(dim), k = uint(k), r0 = 0u, r1 = uint(nk))
        enc_moe_gather_f16_cls(s, fixed_array(r.pf_xb, r.pf_minv, r.pf_mxg), pcgt, nk)
        crd_moe_tiles(s, L.fe1, r.pf_msch1, r.pf_mxg, r.pf_my1, dim, nfe, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu)
        crd_moe_tiles(s, L.fe3, r.pf_msch3, r.pf_mxg, r.pf_my2, dim, nfe, MOE_SCHED_MAP_OFF, map_m_gu, bounds.gu, bounds.mgu)
        if (r.exps_bias) {   // the bucket rows' experts (`pf_bex`) name the gate and up bias rows that join before the activation
            enc_actf16_b_cls(s, fixed_array(r.pf_my1, r.pf_my2, r.pf_mhf, r.moe_gb, r.moe_ub, r.pf_bex), pca, rq_wgs(false, nk * nfe))
        } else {
            enc_actf16_cls(s, fixed_array(r.pf_my1, r.pf_my2, r.pf_mhf), pca, rq_wgs(false, nk * nfe))
        }
        crd_moe_tiles(s, L.fe2, r.pf_msch2, r.pf_mhf, r.pf_mdn, nfe, dim, MOE_SCHED_MAP_OFF, map_m_dn, bounds.dn, bounds.mdn)
    }
    return mdn
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc_routed(r : CudRdec; var s : void?; var L : CudLayer; wlen : int64) : uint64 {
    verify(!L.moe_g4 && wlen * r.k <= r.pf_nk, "cud prefill: the hyper-connection chain's device routed window serves a plain routed layer's rows within the window's slots")
    cud_time_site("routed experts")
    let mdn = crd_window_moe_slots(r, s, L, wlen)
    var pcc = GkMoeCombArgs(n = uint(r.dim), k = uint(r.k), r0 = 0u, r1 = uint(wlen * r.k))
    enc_combine_cls(s, fixed_array(r.pf_hacc_dev, r.pf_minv, r.pf_mw, mdn), pcc, wlen)
    return r.pf_hacc_dev
}

//! the window's router GEMM over the rows into pf_mlog: the stored normed rows, or (the gemma-4 form) x under a weightless rms and the
//! router scale row, normed into pf_xb first
def private crd_window_router(r : CudRdec; var s : void?; L : CudLayer; wlen : int64) {
    if (L.moe_g4) {
        var pcn = crd_rms_args(r, L.n_router)
        enc_cls_ar(s, fixed_array(r.pf_x, r.pf_ffnout, r.norms, r.pf_xb), pcn, wlen)
    }
    var pcg = RouterGemmArgs(npos = uint(wlen), ne = uint(r.ner), dim = uint(r.dim), woff = uint(L.router_slot * r.ner * r.dim))
    enc_router_gemm_half_cls(s, fixed_array(r.router, r.pf_xb, r.pf_mlog), pcg, router_gemm_wgs(wlen, r.ner))
}

//! a host layer's window up to its sums: the host's routed sums over every row (`experts`) up into pf_hacc_dev, or - where the
//! window stays on the device (`rdec_window_device`) - `experts` handed no rows and the sums left in the chain's accumulator.
//! Returns the plane holding the sums
def private crd_window_host_sums(r : CudRdec; var s : void?; l : int64; var L : CudLayer; wlen : int64; experts : RdecHostExpertsRowsFn) : uint64 {
    let dim = r.dim
    if (L.b1 >= 0l) {
        cud_time_site("shared expert")
        crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_gu_feeds(r, L))
        crd_window_ffn(r, s, L, wlen)
    }
    cud_time_site("router")
    crd_window_router(r, s, L, wlen)
    if (L.moe_g4) {   // the routed feed the host reads
        crd_g4_feed(r, s, L, r.pf_x, r.pf_ffnout, r.pf_xb, wlen)
    }
    cud_time_site("routed experts")
    let on_device = g_crd_ride || rdec_window_device(l, wlen)
    if (on_device) {
        cud_words(s, r.pf_mlog, r.pf_hlog_dev, wlen * r.ner)
    } else {
        cud_ring_ahead_more()   // the layer's kernels are queued and its reads are not yet: the host queues the batch while the card computes, and the link carries it meanwhile
        cud_ring_ahead_cut_mark(s)
        cuda_memcpy_dtoh(r.pf_hx_host, r.pf_xb, uint64(wlen * dim * 4l), s)
        cuda_memcpy_dtoh(r.pf_hlog_host, r.pf_mlog, uint64(wlen * r.ner * 4l), s)
    }
    let t_cut = ref_time_ticks()
    if (!cud_sync()) {
        panic("dasLLAMA cuda resident: the window's host cut did not land: {cuda_last_error()}")
    }
    cud_ring_ahead_cut_judge()
    let cut_us = get_time_usec(t_cut)
    if (on_device) {
        cud_xf_device_rows(r.pf_xb)
        invoke(experts, l, null, unsafe(reinterpret<float const?>(r.pf_hlog_host)), null, 0l, wlen)
        cud_xf_device_rows(0ul)
    } else {
        unsafe {
            invoke(experts, l, reinterpret<float const?>(r.pf_hx_host), reinterpret<float const?>(r.pf_hlog_host), reinterpret<float?>(r.pf_hacc_host), 0l, wlen)
        }
    }
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "crd_cut l{l}: {wlen} rows, {cut_us} us the wait for the cut, {get_time_usec(t_cut) - cut_us} us the {on_device ? "device's" : "host's"} sums\n")   // nolint:PERF026,PERF028,LINT019 — gpu_prof-gated report leg
    }
    return cud_xf_acc() if (on_device)
    cuda_memcpy_htod(r.pf_hacc_dev, r.pf_hacc_host, uint64(wlen * dim * 4l), s)
    return r.pf_hacc_dev
}

//! a host layer's window: the shared expert's dense tail into pf_ffnout, the router GEMM over the normed rows, the rows and the logits
//! landed and the stream waited, the host's routed sums over every row (`experts`), the sums up, then the combine over them as the one
//! routed row of weight one a position beside the shared expert's row at its gate, and the next layer's feed
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_host_cut(r : CudRdec; var s : void?; l : int64; var L : CudLayer; wlen : int64; segs, wsegs : array<RdecPfSeg>; experts : RdecHostExpertsRowsFn) {
    let sums = crd_window_host_sums(r, s, l, L, wlen, experts)
    if (L.moe_g4) {
        var pcg4 = crd_g4_comb_args(r, L)
        enc_cls_ar_comb_g4(s, fixed_array(r.pf_x, r.pf_ident, r.pf_ones, sums, r.pf_ffnout, r.norms, r.pf_xb), pcg4, wlen)
    } else {
        var pc14 = crd_comb_args(r, L)
        pc14.slots = 1u
        pc14.dbias_on = 0u   // the host summed the bias rows
        enc_cls_ar_comb(s, fixed_array(r.pf_x, r.pf_ffnout, r.norms, r.pf_xb, r.pf_ident, r.pf_ones, sums, r.pf_mlog, r.moe_db, r.pf_midx), pc14, wlen)
    }
    if (l + 1l < r.n_layers) {
        crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_head_feeds(r, r.layers[l + 1l]))
        return
    }
    crd_window_cls_feed(r, s, r.pf_xb, segs, wsegs)
}

//! the classifier's feed off each ending segment's last normed row of `hrows`
def private crd_window_cls_feed(r : CudRdec; var s : void?; hrows : uint64; segs, wsegs : array<RdecPfSeg>) {
    let dim = r.dim
    for (ws in wsegs) {
        let lr = ws.row0 + ws.npos - 1l
        continue if (rdec_part_end_slot(segs, ws) < 0l)
        crd_rq_rows(s, r.cls_fmt, hrows + uint64(lr * dim * 4l), r.pf_xq + uint64(lr * dim), r.pf_xs + uint64(lr * (dim / Q8_BLOCK_ELEMS) * 4l), dim)
    }
}

//! layer `l` reads a donor layer's K/V rows and keeps no row state, and nothing captures its rows: a row nobody reads may skip it
def private crd_layer_in_tail(r : CudRdec; l : int64) : bool =>
    r.layers[l].kv_shared && !r.layers[l].recurrent && !r.layers[l].moe && !rdec_caps_layer(r.cap_slots, l)

//! the layer the window's shared-K/V tail starts at, `n_layers` where every row walks to the end: an embedding's rows (`hidden`)
//! and the head's prompt warm (`warm`) read every row's last layer
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-tail-cut")]
def private crd_window_tail_from(r : CudRdec; hidden, warm : bool) : int64 {
    return r.n_layers if (hidden || warm || !rdec_prefill_tail_cut())
    var cut = r.n_layers
    while (cut > 0l && crd_layer_in_tail(r, cut - 1l)) {
        cut--
    }
    return cut > 0l ? cut : r.n_layers
}

//! the rows that walk the tail from layer `cut`: the last row of each part that ends its segment, gathered to the front of the
//! window's planes - the residual, the rope rows, the per-layer-embedding side rows - as one-row parts at their own positions in
//! `tsegs`, and layer `cut`'s head feeds normed over them at the tail's row count; the rows kept
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-tail-cut")]
def private crd_window_tail_rows(var r : CudRdec; cut, wlen : int64; segs, wsegs : array<RdecPfSeg>; var tsegs : array<RdecPfSeg>) : int64 {
    var s = g_cud.stream
    let dim = r.dim
    tsegs |> clear()
    for (ws in wsegs) {
        continue if (rdec_part_end_slot(segs, ws) < 0l)
        let lr = ws.row0 + ws.npos - 1l
        let k = long_length(tsegs)
        if (lr != k) {
            cuda_memcpy_dtod(r.pf_x + uint64(k * dim * 4l), r.pf_x + uint64(lr * dim * 4l), uint64(dim * 4l), s)
            cuda_memcpy_dtod(r.pf_cos + uint64(k * r.cos_elems * 4l), r.pf_cos + uint64(lr * r.cos_elems * 4l), uint64(r.cos_elems * 4l), s)
            if (r.ple > 0l) {
                cuda_memcpy_dtod(r.pf_ple + uint64(k * r.ple_all * 4l), r.pf_ple + uint64(lr * r.ple_all * 4l), uint64(r.ple_all * 4l), s)
            }
        }
        tsegs |> push(RdecPfSeg(row0 = k, npos = 1l, pos0 = ws.pos0 + ws.npos - 1l, region = ws.region, seg = ws.seg, koff = ws.koff))
    }
    let n = long_length(tsegs)
    r.tail_cut_rows += wlen - n
    return 0l if (n == 0l)
    r.pf_wlen = n
    let pc = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = uint(norm_off(cut, RDEC_NORM_ATT)), eps = r.eps, ascale = 1.0)
    crd_x_norm(r, s, r.pf_x, pc, n, crd_head_feeds(r, r.layers[cut]))
    return n
}

var private @scratch g_crd_tsegs : array<RdecPfSeg>   //! the one-row parts that walk the window's shared-K/V tail

//! a segment ending in the window (`wsegs` its parts, `segs` the call's) takes the classifier at its last row; under `hidden` every
//! row's final residual stays in pf_x for the host and no classifier runs; past a shared-K/V tail's first layer only the ending rows walk on
def private crd_window(var r : CudRdec; w0, wlen : int64; segs, wsegs : array<RdecPfSeg>; last, hidden : bool; experts : RdecHostExpertsRowsFn) {
    var s = g_cud.stream
    let dim = r.dim
    if (r.hc) {
        verify(!hidden, "cud prefill: an embedding's call on the hyper-connection chain - its rows are the wide residual's")
        crd_window_hc(r, w0, wlen, segs, wsegs, last, experts)
        return
    }
    let warm = !hidden && crd_window_warm_on(r, segs)
    if (warm) {   // the window's embed rows before layer 0 overwrites the residual: the head reads them unscaled
        cuda_memcpy_dtod(r.pf_hemb, r.pf_x, uint64(wlen * dim * 4l), s)
    }
    let pc_pro = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = 0u, eps = r.eps, ascale = 1.0)
    crd_x_norm(r, s, r.pf_x, pc_pro, wlen, crd_head_feeds(r, r.layers[0]))
    let cut = crd_window_tail_from(r, hidden, warm)
    var hrows = crd_window_layers(r, 0l, cut, w0, wlen, segs, wsegs, hidden, warm, experts)
    return if (hidden)
    var ends = 0l
    if (cut < r.n_layers) {
        let n = crd_window_tail_rows(r, cut, wlen, segs, wsegs, g_crd_tsegs)
        if (n > 0l) {
            hrows = crd_window_layers(r, cut, r.n_layers, w0, n, segs, g_crd_tsegs, false, false, experts)
            ends = crd_window_cls(r, segs, g_crd_tsegs, hrows)
        }
    } else {
        ends = crd_window_cls(r, segs, wsegs, hrows)
    }
    verify(!last || ends > 0l, "cud prefill: the last window ends no segment")
    if (warm) {
        crd_window_head_warm(r, w0, wlen, wsegs[0], hrows)
    }
}

//! layers `lo` up to `hi` of the window chain over `wlen` rows, `wsegs` their parts; the window's post-norm rows' plane - the head
//! warm's carry halves, the combine's plane on a routed last layer
def private crd_window_layers(var r : CudRdec; lo, hi, w0, wlen : int64; segs, wsegs : array<RdecPfSeg>; hidden, warm : bool; experts : RdecHostExpertsRowsFn) : uint64 {
    var s = g_cud.stream
    let dim = r.dim
    let nlfin = uint(rdec_norms_final_base(r.n_layers, dim))
    var hrows = r.pf_xb
    for (l in range64(lo, hi)) {
        var L & = unsafe(r.layers[l])
        let qd = L.qd
        if (L.recurrent) {
            crd_window_dn(r, L, wlen, wsegs)
        } else {
        let kmir = r.k_slabs[L.mir_slab]
        let vmir = r.v_slabs[L.mir_slab]
        crd_window_qkv(r, l, L, wsegs, wlen, false)
        let kvq = kv_block_codec(r.kv_dt)
        crd_window_attn(r, l, L, kvq ? r.ksh : kmir, kvq ? r.vsh : vmir, wsegs, wlen, kvq, r.kv_dt == KVDtype.tq4)
        crd_site(r, L.sch[SCH_O], L.fo, L.bo, r.pf_af, r.pf_aq, r.pf_as, r.pf_asum, r.pf_a4q, r.pf_a4s, r.pf_ars, r.pf_xb2, qd, dim, wlen)
        }
        if (L.moe) {
            crd_window_moe(r, s, l, L, wlen, segs, wsegs, experts)
            crd_cap_win(r, s, l, w0, wlen, hidden)   // the combine left the layer's rows in pf_x
            continue
        }
        let pc8 = crd_wo_ar_args(r, L)
        crd_x_norm(r, s, r.pf_xb2, pc8, wlen, crd_gu_feeds(r, L))
        crd_window_ffn(r, s, L, wlen)
        let last_layer = l + 1l == r.n_layers
        var pc14 = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = last_layer ? nlfin : uint(norm_off(l + 1l, RDEC_NORM_ATT)), eps = r.eps,
            ascale = L.out_scale, pre_on = L.pre_post ? 1u : 0u, pwoff = uint(norm_off(l, RDEC_NORM_POST_FFN)))
        if (L.ple) {   // the FFN's residual step first at scale 1 (its next feed goes unread), then the branch, whose residual step under the ple post norm and the layer's out scale feeds the next head
            var pcf = pc14
            pcf.ascale = 1.0
            crd_x_norm(r, s, r.pf_ffnout, pcf, wlen, crd_head_feeds(r, last_layer ? r.layers[l] : r.layers[l + 1l]))
            crd_window_ple(r, s, l, L, wlen)
            pc14.pre_on = 1u
            pc14.pwoff = uint(L.n_ple_post)
        }
        if (!last_layer) {
            crd_x_norm(r, s, r.pf_ffnout, pc14, wlen, crd_head_feeds(r, r.layers[l + 1l]))
            crd_cap_win(r, s, l, w0, wlen, hidden)
        } elif (hidden) {   // every row's final residual into pf_x, the normed rows unread: the host pools the residual under the final norm
            enc_cls_ar(s, fixed_array(r.pf_x, r.pf_ffnout, r.norms, r.pf_xb2), pc14, wlen)
        } elif (warm || r.carry || rdec_caps_layer(r.cap_slots, l)) {   // the final norm over every row as floats (the head reads them all, the carry lands the ending rows', a captured last layer needs every row's residual), the ending rows' classifier feed off the normed rows
            enc_cls_ar(s, fixed_array(r.pf_x, r.pf_ffnout, r.norms, r.pf_xb2), pc14, wlen)
            hrows = r.pf_xb2
            crd_window_cls_feed(r, s, hrows, segs, wsegs)
            crd_cap_win(r, s, l, w0, wlen, hidden)
        } else {
            for (ws in wsegs) {
                let lr = ws.row0 + ws.npos - 1l
                continue if (rdec_part_end_slot(segs, ws) < 0l)
                var cbufs = fixed_array(r.pf_x + uint64(lr * dim * 4l), r.pf_ffnout + uint64(lr * dim * 4l), r.norms, r.pf_xq + uint64(lr * dim), r.pf_xs + uint64(lr * (dim / Q8_BLOCK_ELEMS) * 4l))
                if (kq_sb(r.cls_fmt)) {
                    enc_cls_ar_rqk(s, cbufs, pc14, 1l)
                } else {
                    enc_cls_ar_rq_b(s, cbufs, pc14, 1l)
                }
            }
        }
    }
    return hrows
}

//! the head's prompt warm runs over this call's windows: asked by the engine, the head on the device, the planes made, and the
//! call one session's segment - a segmented call warms no head row and latches nothing, the next one-session call warms
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def private crd_window_warm_on(var r : CudRdec; segs : array<RdecPfSeg>) : bool {
    return false if (!r.pf_head_ask || !r.head_on || !r.carry || r.pf_head_declined || long_length(segs) != 1l)
    if (r.pf_hemb == 0ul) {
        crd_pf_head_setup(r)
    }
    return !r.pf_head_declined
}

//! the head warm's planes, once a residency (the caller holds it to the first head window): the window's embed rows, the shifted
//! carry rows, the two normed halves, the cat rows and their feed in the eh_proj site's form, the head rows' rope rows, the head's
//! three schedules
[cold_path]
def private crd_pf_head_setup(var r : CudRdec) {
    crd_window_hold(r)
    let np = r.pf_np
    let dim = r.dim
    let nc = np * (r.hc ? r.hc_n : 1l)   //! the cat rows: hc a head row on the chain
    let slack = nc + TILE_READ_SLACK
    let failures = cud_dev_failures()
    r.pf_hemb = crd_pf_dev(r, np * dim * 4l)
    r.pf_hsrc = crd_pf_dev(r, np * r.hid_w * 4l)
    r.pf_hna = crd_pf_dev(r, np * dim * 4l)
    r.pf_hnb = crd_pf_dev(r, np * dim * 4l)
    r.pf_hcat = crd_pf_dev(r, nc * 2l * dim * 4l)
    r.pf_hcos = crd_pf_dev(r, np * r.cos_elems * 4l)
    r.pf_hcatf = crd_pf_dev(r, slack * 2l * dim * 2l)   // the tiles' feed: a window under the leaf's rows takes it whatever window set the planes up
    let feed = crd_feed_of(crd_site_mmq_able(r, r.head_eh_fmt, 2l * dim, dim, r.head_eh_blk), r.head_eh_fmt, r.pf_mmq_min)
    if (feed == CrdFeed.fp4) {
        r.pf_hcat4q = crd_pf_dev(r, nc * 2l * dim / FP4_NIBBLES_PER_BYTE)
        r.pf_hcat4s = crd_pf_dev(r, nc * 2l * dim / NV4_FEED_STRIP)
        r.pf_hcatrs = crd_pf_dev(r, nc * 4l)
    } elif (feed != CrdFeed.f16) {
        r.pf_hcatq = crd_pf_dev(r, nc * 2l * dim)
        r.pf_hcats = crd_pf_dev(r, nc * (2l * dim / Q8_BLOCK_ELEMS) * 4l)
        if (feed == CrdFeed.q8sum) {
            r.pf_hcatsum = crd_pf_dev(r, nc * (2l * dim / Q8_BLOCK_ELEMS) * 4l)
        }
    }
    return if (r.pf_relay)   // the schedules are device allocations, made once at the full window
    if (r.hc) {   //! the chain's eh_proj maps all of a window's cat rows at once
        let nc_full = max(np, r.pf_np_full) * r.hc_n
        r.pf_sched_words = max(r.pf_sched_words, 4l + max(cm2_tiles_at(dim, nc_full, 32l), 8l * cm2_tiles_at(dim, nc_full, 128l)))
    }
    for (i in range(3)) {
        r.pf_hsch[i] = cud_sched_make(r.pf_sched_words)
    }
    if (g_crd_head_warm_fault || cud_dev_failures() != failures) {
        r.pf_head_declined = true
        to_log(LOG_WARNING, "dasLLAMA cuda resident: the NextN head's prompt warm found no room on the device for its planes; the head's prompt rows stay as the host holds them\n")
    }
    r.pf_head_set = true
    if (r.pf_fit) {
        crd_pf_lay(r, r.pf_np)
        crd_window_take(r)
    }
}

//! the window's head rows after the trunk: head row j at the part's position less `carry` plus j takes [enorm(embed row j + 1 - carry) ;
//! hnorm(post-norm row j - carry)] - the previous window's last post-norm row at carry row 0 from the second window on - through
//! eh_proj and the head's k and v store into its mirror slot over the head rows' own rope rows (`pf_hcos`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def private crd_window_head_warm(var r : CudRdec; w0, wlen : int64; ws : RdecPfSeg; hrows : uint64) {
    var s = g_cud.stream
    let dim = r.dim
    let rowb = uint64(dim * 4l)
    let carry = w0 > 0l ? 1l : 0l
    let nh = wlen - 1l + carry
    let hb = uint(r.head_norm_base)
    var L & = unsafe(r.head)
    if (nh > 0l) {
        if (wlen > 1l) {
            cuda_memcpy_dtod(r.pf_hsrc + rowb, hrows, rowb * uint64(wlen - 1l), s)
        }
        let src_row0 = uint(1l - carry)
        var pch = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_HNORM * dim), eps = r.eps, ascale = 1.0, row0 = src_row0)
        enc_cls_ar(s, fixed_array(r.pf_hsrc, r.pf_hsrc, r.norms, r.pf_hnb), pch, nh)
        var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ENORM * dim), eps = r.eps, ascale = 1.0, row0 = src_row0)
        enc_cls_ar(s, fixed_array(r.pf_hemb, r.pf_hemb, r.norms, r.pf_hna), pce, nh)
        var pcc = GkCat2Args(d = uint(dim), rows = uint(nh), a0 = src_row0, b0 = src_row0)
        enc_cat2_cls(s, fixed_array(r.pf_hcat, r.pf_hna, r.pf_hnb), pcc, (nh * dim + 255l) / 256l)
    }
    // the next window's carry row lands at row 0 after the norm above read the previous one there
    cuda_memcpy_dtod(r.pf_hsrc, hrows + rowb * uint64(wlen - 1l), rowb, s)
    return if (nh <= 0l)
    crd_pf_head_eh(r, s, nh, r.pf_x)
    let pca = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = hb + uint(RDEC_HEAD_ATT * dim), eps = r.eps, ascale = 1.0)
    crd_x_norm(r, s, r.pf_x, pca, nh, crd_head_feeds(r, L))
    var hseg <- [RdecPfSeg(row0 = 0l, npos = nh, pos0 = ws.pos0 - carry, region = ws.region)]   // the part's position is the window's first row's already
    crd_window_qkv(r, r.n_layers, L, hseg, nh, true)
    r.pf_head_rows += nh
    delete hseg
}

//! the prompt warm's eh_proj over `rows` cat rows of `pf_hcat` into `y`: their feed in the site's form, then the site
def private crd_pf_head_eh(var r : CudRdec; var s : void?; rows : int64; y : uint64) {
    let dim = r.dim
    let wide = 2l * dim
    let feed = crd_feed_of(crd_site_mmq(r, r.head_eh_fmt, wide, dim, r.head_eh_blk), r.head_eh_fmt, r.pf_mmq_min)
    if (feed == CrdFeed.f16) {
        var pcv = gk_f16_rows_args(uint(rows * wide))
        enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_hcat, r.pf_hcatf), pcv, rq_wgs(false, rows * wide))
    } elif (feed == CrdFeed.fp4) {
        var pcf = Fp4RowsArgs(k = uint(wide), inbase = 0u)
        enc_fp4_rows(s, fixed_array(r.pf_hcat, r.pf_hcat4q, r.pf_hcat4s, r.pf_hcatrs), pcf, rows)
    } else {
        var pcq = RqArgs(inbase = 0u, nblk = uint(rows * wide / kq_unit(false)), lo = 0.0, hi = 0.0)
        if (feed == CrdFeed.q8sum) {
            enc_cls_dn_rq_sum(s, fixed_array(r.pf_hcat, r.pf_hcatq, r.pf_hcats, r.pf_hcatsum), pcq, rq_wgs(false, rows * wide))
        } else {
            enc_cls_dn_rq(s, fixed_array(r.pf_hcat, r.pf_hcatq, r.pf_hcats), pcq, rq_wgs(false, rows * wide))
        }
    }
    crd_site(r, r.pf_hsch[0], r.head_eh_fmt, r.head_eh_blk, r.pf_hcatf, r.pf_hcatq, r.pf_hcats, r.pf_hcatsum, r.pf_hcat4q, r.pf_hcat4s, r.pf_hcatrs, y, wide, dim, rows)
}

//! the window's head rows on the chain after the trunk (`crd_window_head_warm`'s pairs): head row j takes [enorm(embed row j + 1 -
//! carry) ; hnorm_c(wide row j - carry)] as hc cat rows - the previous window's last wide row at carry row 0 from the second window
//! on - through eh_proj into the head rows' wide rows over the window's wide panel (dead past the head mixer), the head's attention
//! mixer, and the head's k and v store into its mirror slot
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_MTP.md#hc-draft-head")]
def private crd_window_hc_head_warm(var r : CudRdec; w0, wlen : int64; ws : RdecPfSeg) {
    var s = g_cud.stream
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let wrowb = uint64(hcd * 4l)
    let carry = w0 > 0l ? 1l : 0l
    let nh = wlen - 1l + carry
    var L & = unsafe(r.head)
    if (nh > 0l) {
        if (wlen > 1l) {
            cuda_memcpy_dtod(r.pf_hsrc + wrowb, r.pf_hcres, wrowb * uint64(wlen - 1l), s)
        }
        let src_row0 = uint(1l - carry)
        var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(r.hc_hnorm_row * hcd), row0 = src_row0, eps = r.eps)
        enc_hc_norm_cls(s, fixed_array(r.pf_hsrc, r.pf_hcxn, r.hcn), pcn, hc * nh)
        var pce = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = uint(r.head_norm_base + RDEC_HEAD_ENORM * dim), eps = r.eps, ascale = 1.0, row0 = src_row0)
        enc_cls_ar(s, fixed_array(r.pf_hemb, r.pf_hemb, r.norms, r.pf_hna), pce, nh)
        var pcc = GkCat2Args(d = uint(dim), rows = uint(nh * hc), rep = uint(hc), a0 = src_row0, b0 = 0u)   //! the normed streams land from row 0
        enc_cat2_cls(s, fixed_array(r.pf_hcat, r.pf_hna, r.pf_hcxn), pcc, (nh * hc * dim + 255l) / 256l)
    }
    cuda_memcpy_dtod(r.pf_hsrc, r.pf_hcres + wrowb * uint64(wlen - 1l), wrowb, s)
    return if (nh <= 0l)
    crd_pf_head_eh(r, s, nh * hc, r.pf_hcres)
    crd_window_hc_mix(r, s, 2l * r.n_layers, nh)
    crd_x_feeds_from(r, s, r.pf_xb, nh, crd_head_feeds(r, L))
    var hseg <- [RdecPfSeg(row0 = 0l, npos = nh, pos0 = ws.pos0 - carry, region = ws.region)]
    let qslot = crd_qsa_slot(r, r.n_layers)
    if (qslot >= 0l) {
        crd_window_qsa_keys(r, s, qslot, nh, hseg, true)
    }
    crd_window_qkv(r, r.n_layers, L, hseg, nh, true)
    r.pf_head_rows += nh
    delete hseg
}

//! a window site over the window's x feeds (the normed rows in every form the chain made)
def private crd_x_site(r : CudRdec; var sc : CudSched; fmt : int; wblk : int64; y : uint64; d, rows : int64) {
    crd_site(r, sc, fmt, wblk, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, y, r.dim, d, rows)
}

//! the attention layer's window projections and store: the q site (not under `kv_only`), the k and v sites, the rope and K/V store
//! of the rows into the layer's mirror slot of each part's region; the head warm's rows take `kv_only` with the head's own rope rows
def private crd_window_qkv(var r : CudRdec; l : int64; var L : CudLayer; wsegs : array<RdecPfSeg>; wlen : int64; kv_only : bool) {
    var s = g_cud.stream
    let dim = r.dim
    let kvd = L.kvd
    let kmir = r.k_slabs[L.mir_slab]
    let vmir = r.v_slabs[L.mir_slab]
    if (!kv_only) {
        crd_x_site(r, L.sch[SCH_Q], L.fq, L.bq, r.pf_q, crd_pf_q_row_stride(r, L), wlen)
    }
    let kv_merged = crd_kv_merged(dim, L)
    var voff = kvd
    var kstride = 2l * kvd
    if (L.kv_shared) {   // q alone: the rope runs over it, the store stays off (the kernel's k-head count is 0), the donor's rows serve the attention
        crd_window_kv(r, l, L, kmir, vmir, wsegs, wlen, 0l, kvd, kv_only)
        return
    }
    if (kv_merged) {
        crd_x_site(r, kv_only ? r.pf_hsch[1] : L.sch[SCH_K], L.fk, L.bk, r.pf_kv, 2l * kvd, wlen)
    } elif (L.vfk) {   // no v plane: the rope store takes V off the k rows
        crd_x_site(r, kv_only ? r.pf_hsch[1] : L.sch[SCH_K], L.fk, L.bk, r.pf_kv, kvd, wlen)
        voff = 0l
        kstride = kvd
    } else {
        crd_x_site(r, kv_only ? r.pf_hsch[1] : L.sch[SCH_K], L.fk, L.bk, r.pf_kv, kvd, wlen)
        crd_x_site(r, kv_only ? r.pf_hsch[2] : L.sch[SCH_V], L.fv, L.bv, r.pf_v, kvd, wlen)
        cuda_memcpy_dtod(r.pf_kv + uint64(wlen * kvd * 4l), r.pf_v, uint64(wlen * kvd * 4l), s)
        voff = wlen * kvd
        kstride = kvd
    }
    crd_window_kv(r, l, L, kmir, vmir, wsegs, wlen, voff, kstride, kv_only)
}

//! the window's checkpoint capture records for its parts: a capture inside a part records the row the state stands after and the
//! checkpoint row's float base; the records go up once a window, and each part's count and first record ride its scan dispatch
def private crd_window_caps(r : CudRdec; w0 : int64; segs, wsegs : array<RdecPfSeg>) {
    g_crd_wcaps |> clear()
    g_crd_cap_words |> clear()
    return if (empty(g_crd_caps))
    g_crd_wcaps |> reserve(length(wsegs))
    g_crd_cap_words |> reserve(2l * long_length(g_crd_caps))
    for (ws in wsegs) {
        let sg = segs[ws.seg]
        let part_row0_in_seg = w0 + ws.row0 - sg.row0
        var n = 0l
        let rec = long_length(g_crd_cap_words)
        for (cap in g_crd_caps) {
            continue if (cap.seg != ws.seg || cap.row <= part_row0_in_seg || cap.row >= part_row0_in_seg + ws.npos)
            g_crd_cap_words |> push(uint(cap.row - part_row0_in_seg))
            g_crd_cap_words |> push(uint(((ws.region * int64(rdec_dn_snaps()) + cap.slot) * r.snap_row_bytes) / 4l))
            n++
        }
        g_crd_wcaps |> push((n = n, rec = rec))
    }
    if (long_length(g_crd_cap_words) > PF_CAP_WORDS) {
        panic("cud prefill: {long_length(g_crd_cap_words) / 2l} checkpoint captures in one window, past the {PF_CAP_WORDS / 2l} the records hold")
    }
    if (!empty(g_crd_cap_words)) {
        cuda_memcpy_htod(r.pf_cap_dev, unsafe(addr<void?>(g_crd_cap_words[0])), uint64(long_length(g_crd_cap_words) * 4l), g_cud.stream)
    }
}

var private @scratch g_crd_caps : array<RdecPfCap>   //! the next prefill call's checkpoint captures (`cud_rdec_prefill_caps`)
var private @scratch g_crd_wcaps : array<tuple<n : int64; rec : int64>>   //! each window part's captures: their count and first record word
var private @scratch g_crd_cap_words : array<uint>

//! a part's captures: its count and first record word (none where the window planned none)
def private crd_part_caps(wi : int64) : tuple<n : int64; rec : int64> => wi < long_length(g_crd_wcaps) ? g_crd_wcaps[wi] : (n = 0l, rec = 0l)

//! the chunks the chunked scan cuts a part of `npos` rows into: sixteen rows a chunk from the part's start and from each capture row
def private crd_dn_part_chunks(npos : int64; wc : tuple<n : int64; rec : int64>) : int64 {
    let per = int64(DN_CHUNK_C)
    var chunks = 0l
    var start = 0l
    while (start < npos) {
        var next = npos
        for (ci in range64(wc.n)) {
            let cr = int64(g_crd_cap_words[wc.rec + ci * 2l])
            if (cr > start && cr < next) {
                next = cr
            }
        }
        chunks += (next - start + per - 1l) / per
        start = next
    }
    return chunks
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def private crd_window_dn(r : CudRdec; var L : CudLayer; wlen : int64; wsegs : array<RdecPfSeg>) {
    var s = g_cud.stream
    let dim = r.dim
    let cd = r.dn_cd
    let di = r.dn_di
    let nvh = r.dn_nvh
    let ds = r.dn_ds
    let taps = r.dn_dconv - 1l
    let st0 & = unsafe(L.dn[0])
    let smalls = st0.smalls_dev
    crd_site(r, L.sch[SCH_DNQKV], L.fqkv, L.bqkv, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_dnqkv, dim, cd, wlen)
    crd_site(r, L.sch[SCH_DNZ], L.fz, L.bz, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_dnz, dim, di, wlen)
    if (r.dn_ba_f32) {
        var pcb = DnBaArgs(npos = uint(wlen), dim = uint(dim), nvh = uint(nvh), woff = uint(L.ba_off), xstride = uint(dim),
            obase_b = uint(DN_SM_BETA), obase_g = uint(dn_sm_g(r.dn_w)), ostride = uint(nvh))
        enc_dn_ba_cls(s, fixed_array(r.dn_ba, r.pf_xf, smalls), pcb, dn_ba_wgs(wlen, nvh))
    } else {
        crd_site(r, L.sch[SCH_DNBETA], L.fbeta, L.bbeta, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_dnbg, dim, nvh, wlen)
        cuda_memcpy_dtod(smalls + uint64(DN_SM_BETA * 4l), r.pf_dnbg, uint64(wlen * nvh * 4l), s)
        crd_site(r, L.sch[SCH_DNALPHA], L.falpha, L.balpha, r.pf_xf, r.pf_xq, r.pf_xs, r.pf_xsum, r.pf_x4q, r.pf_x4s, r.pf_xrs, r.pf_dnbg, dim, nvh, wlen)
        cuda_memcpy_dtod(smalls + uint64(dn_sm_g(r.dn_w) * 4l), r.pf_dnbg, uint64(wlen * nvh * 4l), s)
    }
    let img = uint(st0.ring_image_bytes / 4l)
    for (ws in wsegs) {
        let st & = unsafe(L.dn[ws.region])
        let cur = uint(r.pf_dn_cur[ws.region])
        var pcc = GkDnConvArgs(npos = uint(ws.npos), cd = uint(cd), kd = uint(r.dn_kd), ds = uint(ds), dconv = uint(r.dn_dconv),
            hist_mode = 1u, taps_off = uint(dn_sm_taps(r.dn_w)), hist_off = uint(st.hist_float_off) + cur * img,
            eps = r.eps, qscale = 1.0 / sqrt(float(ds)), row0 = uint(ws.row0))
        enc_dn_conv_cls(s, fixed_array(r.pf_dnqkv, r.pf_dnconv, smalls), pcc, dn_conv_wgs(cd, ws.npos))
    }
    for (ws, wi in wsegs, count()) {
        let st & = unsafe(L.dn[ws.region])
        let wc = crd_part_caps(int64(wi))
        var pcs = DnScanArgs(npos = uint(ws.npos), cd = uint(cd), kd = uint(r.dn_kd), nvh = uint(nvh), nkh = uint(r.dn_nkh), ds = uint(ds),
            beta_off = uint(DN_SM_BETA), g_off = uint(dn_sm_g(r.dn_w)), a_off = uint(dn_sm_a(r.dn_w)), dt_off = uint(dn_sm_dt(r.dn_w)),
            o_off = uint(DN_O_OFF), di = uint(di), region_state_base = crd_dn_state_base(r, st), row0 = uint(ws.row0),
            cap_n = uint(wc.n), cap_rec = uint(wc.rec), cap_state_off = uint(L.snap_off / rdec_dn_state_elem_bytes(r.dn_state_f16)))
        let caps = wc.n > 0l ? r.pf_cap_dev : r.dummy
        let capst = wc.n > 0l ? r.snap_dev : r.dummy
        let chunk = crd_dn_chunk_on(r)
        let pre = chunk && cud_alt(CUD_ALT_PF_DN_PRE) && r.pf_dnpre != 0ul && ensure_dn_chunk_intra_cls() && crd_dn_chunk_pre_compiled(r)
        let scan_bufs = fixed_array(r.pf_dnconv, st.state_dev, smalls, r.pf_dnws, caps, capst, pre ? r.pf_dnpre : r.dummy)
        if (pre) {
            crd_enc_dn_scan(r, s, scan_bufs, pcs, CrdDnScan.chunk_pre, crd_dn_part_chunks(ws.npos, wc) * nvh)
        } else {
            crd_enc_dn_scan(r, s, scan_bufs, pcs, chunk ? CrdDnScan.chunk : CrdDnScan.token)
        }
        if (wc.n > 0l) {   // the capture's conv history: the taps rows before its row, the rows before the part off the entry image
            let cur = uint(r.pf_dn_cur[ws.region])
            var pcx = DnCapTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(ws.row0), entry_off = uint(st.hist_float_off) + cur * img,
                cap_rec = uint(wc.rec), cap_hist_off = uint((L.snap_off + st.slot_state_bytes) / 4l))
            enc_dn_cap_tail_cls(s, fixed_array(r.pf_dnqkv, smalls, r.pf_cap_dev, r.snap_dev), pcx, dn_cap_tail_wgs(cd, taps) * wc.n)
        }
    }
    var pc3 = GkDnGateArgs(nvh = uint(nvh), di = uint(di), ds = uint(ds), o_off = uint(DN_O_OFF), wnorm_off = uint(dn_sm_wnorm(r.dn_w)), eps = r.eps)
    if (r.dn_zsig) {
        enc_dn_scan_p3_sig_cls(s, fixed_array(r.pf_dnz, r.pf_dnws, smalls), pc3, wlen)
    } else {
        enc_dn_scan_p3_cls(s, fixed_array(r.pf_dnz, r.pf_dnws, smalls), pc3, wlen)
    }
    for (ws in wsegs) {
        let st & = unsafe(L.dn[ws.region])
        let cur = uint(r.pf_dn_cur[ws.region])
        var pct = DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(ws.row0 + max(ws.npos - taps, 0l)), hist_off = uint(st.hist_float_off) + (1u - cur) * img,
            old_rows = uint(max(taps - ws.npos, 0l)), old_off = uint(st.hist_float_off) + cur * img)
        enc_dn_tail_cls(s, fixed_array(r.pf_dnqkv, smalls), pct, (cd * taps + 255l) / 256l)
    }
    if (!crd_site_mmq(r, L.fout, di, dim, L.bout)) {   // the o rows to the cm2 tiles' f16 feed
        var pcc = gk_f16_rows_args(uint(wlen * di))
        enc_tower_clamp_cvt_cls(s, fixed_array(r.pf_dnws, r.pf_dnof), pcc, rq_wgs(false, wlen * di))
    } elif (L.fout == int(KqFmt.nv4)) {
        var pcf = Fp4RowsArgs(k = uint(di), inbase = 0u)
        enc_fp4_rows(s, fixed_array(r.pf_dnws, r.pf_dno4q, r.pf_dno4s, r.pf_dnors), pcf, wlen)
    } else {
        var pcq = RqArgs(inbase = 0u, nblk = uint(wlen * di / kq_unit(false)), lo = 0.0, hi = 0.0)
        if (r.pf_mmq_min) {
            enc_cls_dn_rq_sum(s, fixed_array(r.pf_dnws, r.pf_dnoq, r.pf_dnos, r.pf_dnosum), pcq, rq_wgs(false, wlen * di))
        } else {
            enc_cls_dn_rq(s, fixed_array(r.pf_dnws, r.pf_dnoq, r.pf_dnos), pcq, rq_wgs(false, wlen * di))
        }
    }
    crd_site(r, L.sch[SCH_DNOUT], L.fout, L.bout, r.pf_dnof, r.pf_dnoq, r.pf_dnos, r.pf_dnosum, r.pf_dno4q, r.pf_dno4s, r.pf_dnors, r.pf_xb2, di, dim, wlen)
}

//! the classifier over each ending segment's last-row quants and its epilogue, the logits down into the segment's slot of the
//! out block, the carry's row beside them off `hrows` (the window's post-norm floats) under the carry; the segments ended
def private crd_window_cls(r : CudRdec; segs, wsegs : array<RdecPfSeg>; hrows : uint64) : int64 {
    var s = g_cud.stream
    let dim = r.dim
    var ends = 0l
    for (ws in wsegs) {
        let lr = ws.row0 + ws.npos - 1l
        let slot = rdec_part_end_slot(segs, ws)
        continue if (slot < 0l)
        ends++
        if (r.carry) {   // the segment's carry: its last row's post-norm floats - the chain's wide row - at its slot of the out block
            let src = r.hc ? r.pf_hcres : hrows
            crd_land(s, r, src + uint64(lr * r.hid_w * 4l), r.out_hid_word + slot * r.hid_w, r.hid_w)
        }
        let lg = r.logits + uint64(slot * r.vocab * 4l)
        crd_gemv(s, r.cls_fmt, r.cls_regs, r.pf_xq + uint64(lr * dim), r.pf_xs + uint64(lr * (dim / Q8_BLOCK_ELEMS) * 4l), lg, dim, r.vocab, 0u)
        if (r.cls_cap > 0.0 || r.nsupp > 0l) {
            var pce = GkClsEpiArgs(vocab = uint(r.vocab), cap = r.cls_cap, nsupp = uint(r.nsupp), rows = 1u)
            enc_cls_epi(s, fixed_array(lg, r.nsupp > 0l ? r.supp : r.dummy), pce, cls_epi_wgs(r.vocab, 1l))
        }
        crd_land(s, r, lg, int64(CRD_OUT_LOGITS_WORDS) + slot * r.vocab, r.vocab)
    }
    return ends
}

var private @scratch g_crd_wsegs : array<RdecPfSeg>   //! the parts of the call's segments inside the window being run

//! a prefill call's capture rows where the block drafter's layers are armed: the mapped block regrown to the call's `npos` rows
//! (an embedding's call, `hidden`, captures none)
def private crd_cap_win_room(var r : CudRdec; npos : int64; hidden : bool) {
    return if (hidden || r.cap_n <= 0l || npos <= r.cap_win_rows)
    if (r.cap_win_host != null) {
        cuda_mem_free_host(r.cap_win_host)
    }
    let cw = cuda_mem_alloc_host_mapped(uint64(r.cap_n * npos * r.dim * 4l))
    r.cap_win_host = cw.host
    r.cap_win_rows = cw.host != null ? npos : 0l
    panic("cud prefill: the block drafter's capture rows did not allocate ({cuda_last_error()})") if (cw.host == null)
}

//! whether a window of `wlen` rows keeps a streamed layer on the device, its stack swept ahead on the copy stream
def private crd_window_swept(r : CudRdec; wlen : int64) : bool {
    return true if (g_crd_ride)
    for (l in range64(r.n_layers)) {
        return true if (rdec_window_device(l, wlen))
    }
    return false
}

//! RdecHomeScratchFn: this home's device scratch past the plan's shared formulas, each term the allocation it counts - the indexer's
//! and the window's recurrent planes, the recurrent layers' state slots and smalls, the head warm's planes on the chain, the schedules,
//! the routed window's rows and the streamed chain's row planes (`cxf_planes`), and the rows DASLLAMA_GPU_PF_LAYERS has a call park
def cud_rdec_home_scratch(ask : RdecHomeScratchAsk) : int64 {
    let np = ask.rows
    var bytes = 0l
    if (ask.qsa_slots > 0l && qsa_indexer_seat() != 0l) {   // the indexer's planes (`cud_rdec_set_qsa`)
        let prow = ask.qsa_hs * (1l + ask.qsa_nh)
        let cap = qsa_score_cap(ask.seq_cap, ask.qsa_ratio)
        let runs = ask.regions * ask.qsa_slots
        let pool_bytes = qsa_pool_bytes(runs, ask.seq_cap, ask.qsa_ratio, ask.qsa_hs)
        bytes += qsa_raw_bytes(runs, ask.seq_cap, ask.qsa_hs) + pool_bytes
        if (cud_alt(CUD_ALT_QSA_POOL_F8) && qsa_score_heads_fits(ask.qsa_hs, prow)) {   // the pooled keys' FP8 bytes beside their halves
            bytes += pool_bytes / 2l
        }
        let step = qsa_row_planes_bytes(CRD_NB, prow, cap, ask.qsa_keep)
        let window = qsa_row_planes_bytes(np, prow, cap, ask.qsa_keep)
        bytes += step.proj + step.score + step.mask + step.list + window.proj
        bytes += ask.qsa_slots * prow * ask.dim * 2l + max(CRD_PF_QSA_SCORE_BYTES, cap * 4l) + window.mask + (np + TILE_READ_SLACK) * ask.dim * 2l
        bytes += CRD_PF_QSA_SCORE_BYTES + (np * ask.qsa_nh + TILE_READ_SLACK) * ask.qsa_hs * 2l   // the matrix tile's products and its feed of query heads
        bytes += window.list
    }
    if (ask.n_recurrent > 0l) {
        let cd = ask.dng.cd
        let di = ask.dng.di
        bytes += np * cd * 8l + np * di * 8l + np * ask.dng.nvh * 4l + (np + TILE_READ_SLACK) * di * 2l + np * di + np * (di / Q8_BLOCK_ELEMS) * 4l + PF_CAP_WORDS * 4l
        let state = ask.dng.nvh * ask.dng.ds * ask.dng.ds * rdec_dn_state_elem_bytes(ask.dng.state_f16) * ask.regions
        let smalls = (dn_sm_hist(max(DN_WINDOW, np)) + ask.regions * 2l * cd * (ask.dng.dconv - 1l) + DN_SM_SLACK) * 4l
        bytes += ask.n_recurrent * (state + smalls)
    }
    if (ask.head && ask.hc_n > 0l) {   // the head warm's planes on the chain (`crd_pf_head_setup`), set up past the ring's window spans
        let nc = np * ask.hc_n
        bytes += 3l * np * ask.dim * 4l + nc * ask.dim * 4l + nc * 2l * ask.dim * 4l
        bytes += (nc + TILE_READ_SLACK) * 2l * ask.dim * 2l + nc * 2l * ask.dim + 2l * nc * (2l * ask.dim / Q8_BLOCK_ELEMS) * 4l
    }
    let words = 4l + max(cm2_tiles_at(ask.wide, np, 32l), 8l * cm2_tiles_at(ask.wide, np, 128l))
    bytes += int64(SCH_COUNT) * ask.n_layers * words * 4l
    let xb = np * ask.dim * 4l
    if (ask.n_expert > 0l) {
        bytes += xb + 2l * xb + xb / 4l + xb / 32l
    }
    if (g_env_gpu.gpu_pf_layers != 0l) {   // a plain window parks its residual rows; a hyper-connection window keeps its wide rows in a plane of its own past the first
        let cap = g_env_gpu.gpu_pf_layers == 1l ? ask.seq_cap : min(g_env_gpu.gpu_pf_layers, ask.seq_cap)
        bytes += ask.hc_n > 0l ? max(cap - np, 0l) * ask.hc_n * ask.dim * 4l : max(cap, np) * ask.dim * 4l
    } elif (g_env_gpu.gpu_pf_ride != 0l) {   // a ridden tail's wide rows, or the pair's parked rows: the tail is under a streamed layer's device rows
        bytes += ask.hc_n > 0l ? CRD_RIDE_ROWS * ask.hc_n * ask.dim * 4l : (np + CRD_RIDE_ROWS) * ask.dim * 4l
    }
    return bytes
}

var private @scratch g_crd_lf_par0 : array<int>       //! a layers-first call's segments: the recurrent image each one's region stood on as the call began,
var private @scratch g_crd_lf_wfirst : array<int64>   //! ... the first window holding its rows,
var private @scratch g_crd_lf_wcount : array<int64>   //! ... and how many do

//! a recurrent layer's state image flips a window a region; every layer starts the call on the same images, so a segment's
//! part in window `w` of any slice runs on the image its region reached after the windows ahead of `w` that held its rows
def private crd_lf_images_begin(r : CudRdec; segs : array<RdecPfSeg>) {
    g_crd_lf_par0 |> clear()
    g_crd_lf_wfirst |> clear()
    g_crd_lf_wcount |> clear()
    g_crd_lf_par0 |> reserve(length(segs))
    g_crd_lf_wfirst |> reserve(length(segs))
    g_crd_lf_wcount |> reserve(length(segs))
    for (sg in segs) {
        var first = -1l
        var count = 0l
        for (w0, wl, w in g_crd_lf_w0, g_crd_lf_wlen, count()) {
            continue if (w0 + wl <= sg.row0 || w0 >= sg.row0 + sg.npos)
            first = first < 0l ? int64(w) : first
            count++
        }
        g_crd_lf_par0 |> push(r.hybrid ? r.pf_dn_cur[sg.region] : 0)
        g_crd_lf_wfirst |> push(first)
        g_crd_lf_wcount |> push(count)
    }
}

def private crd_lf_images_at(var r : CudRdec; w : int64; wsegs : array<RdecPfSeg>) {
    for (ws in wsegs) {
        let flips = w - g_crd_lf_wfirst[ws.seg]
        r.pf_dn_cur[ws.region] = (flips % 2l == 0l) ? g_crd_lf_par0[ws.seg] : 1 - g_crd_lf_par0[ws.seg]
    }
}

def private crd_lf_images_end(var r : CudRdec; segs : array<RdecPfSeg>) {
    for (sg, i in segs, count()) {
        r.pf_dn_cur[sg.region] = (g_crd_lf_wcount[i] % 2l == 0l) ? g_crd_lf_par0[i] : 1 - g_crd_lf_par0[i]
    }
}

var private g_crd_lf_preset = false   //! the walk's windows were cut by its caller (a ridden tail): the walk takes them as they stand
var private g_crd_ride = false        //! the window being run is a ridden tail: every routed layer keeps it on the device, on the stack the window before it brought up
let private CRD_RIDE_MIN = 128l       //! a ridden tail's rows at the least: the expert chain serves no window under its tile, and a tail short of this takes rows off the full window's end
let private CRD_RIDE_ROWS = 1536l     //! the widest ridden tail the plan sets a plane aside for: the rows from which a streamed layer keeps a window on the device (RDEC_SWEEP_ROWS)
var g_crd_ride_calls = 0l             //! the prefill calls whose tail rode, since the load

//! the walk's windows: cut evenly over the call's `npos` rows, or as its caller cut them; the widest one's rows
def private crd_lf_cut(r : CudRdec; npos : int64) : int64 {
    if (!g_crd_lf_preset) {
        let nwin = (npos + r.pf_np - 1l) / r.pf_np
        g_crd_lf_w0 |> clear()
        g_crd_lf_wlen |> clear()
        g_crd_lf_w0 |> reserve(nwin)
        g_crd_lf_wlen |> reserve(nwin)
        var at = 0l
        for (w in range64(nwin)) {
            let wl = (npos - at) / (nwin - w)
            g_crd_lf_w0 |> push(at)
            g_crd_lf_wlen |> push(wl)
            at += wl
        }
    }
    var wmax = 0l
    for (wl in g_crd_lf_wlen) {
        wmax = max(wmax, wl)
    }
    return wmax
}

//! DASLLAMA_GPU_PF_RIDE: whether the window at `w0` and the call's remainder behind it walk as a pair - the remainder short of the
//! rows a streamed layer keeps on the device, the window (less what a remainder under CRD_RIDE_MIN takes off its end) still wide
//! enough for each streamed layer to bring its stack up - cutting the pair where they do
def private crd_ride_cut(r : CudRdec; segs : array<RdecPfSeg>; npos, w0, wlen : int64; hidden : bool) : bool {
    return false if (g_env_gpu.gpu_pf_ride == 0l || hidden || long_length(segs) != 1l)
    let rem = npos - w0 - wlen
    return false if (rem <= 0l || r.pf_head_ask && r.head_on && r.carry && !r.pf_head_declined || !r.hc && crd_window_tail_from(r, false, false) != r.n_layers)
    let tail = max(rem, CRD_RIDE_MIN)
    let full = wlen - (tail - rem)
    var streamed = false
    for (l in range64(r.n_layers)) {
        continue if (!r.layers[l].moe || !r.layers[l].experts_host)
        return false if (!rdec_window_device(l, full) || rdec_window_device(l, tail))
        streamed = true
    }
    return false if (!streamed)
    g_crd_lf_w0 |> clear()
    g_crd_lf_wlen |> clear()
    g_crd_lf_w0 |> push(w0)
    g_crd_lf_wlen |> push(full)
    g_crd_lf_w0 |> push(w0 + full)
    g_crd_lf_wlen |> push(tail)
    return true
}

var private @scratch g_crd_lf_w0 : array<int64>      //! a layers-first call's windows: each one's first row, its rows,
var private @scratch g_crd_lf_wlen : array<int64>
var private @scratch g_crd_lf_park : array<uint64>   //! ... and the device block its residual rows wait in between slices
var g_crd_lf_calls = 0l                              //! the prefill calls walked layer by layer since the load, and their windows
var g_crd_lf_windows = 0l

//! DASLLAMA_GPU_PF_LAYERS: whether a call of `npos` rows walks its windows layer by layer - more than one window,
//! no embedding's rows, no head warm, no shared-K/V tail, and every
//! evenly cut window wide enough for each streamed layer to keep it on the device
def private crd_layers_first(r : CudRdec; npos : int64; hidden : bool) : bool {
    return false if (g_env_gpu.gpu_pf_layers == 0l || npos <= r.pf_np)
    var why = ""
    if (g_env_gpu.gpu_pf_layers > 1l && npos > g_env_gpu.gpu_pf_layers) {
        why = "a call past the {g_env_gpu.gpu_pf_layers} rows the knob sets aside"
    } elif (hidden) {
        why = "an embedding's call"
    } elif (r.pf_head_ask && r.head_on && r.carry && !r.pf_head_declined) {   // the head's prompt warm reads a window's embed rows after its last layer
        why = "the head's prompt warm"
    } elif (!r.hc && crd_window_tail_from(r, false, false) != r.n_layers) {
        why = "a shared-K/V tail"
    }
    let nwin = (npos + r.pf_np - 1l) / r.pf_np
    let wmin = npos / nwin
    var streamed = 0l
    if (empty(why)) {
        for (l in range64(r.n_layers)) {
            continue if (!r.layers[l].moe || !r.layers[l].experts_host)
            if (!rdec_window_device(l, wmin)) {
                why = "a streamed layer that leaves a window of {wmin} rows to the host"
                break
            }
            streamed++
        }
        if (empty(why) && streamed == 0l) {
            why = "no streamed layer"
        }
    }
    if (!empty(why) && g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cud prefill: {npos} rows walk window by window - DASLLAMA_GPU_PF_LAYERS declined: {why}\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
    return empty(why)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#cuda-layers-first")]
def private crd_prefill_layers_first(var r : CudRdec; cos_batch : array<float>; segs : array<RdecPfSeg>; npos : int64; experts : RdecHostExpertsRowsFn; feed : block<(w0 : int64; wlen : int64) : void>) : bool {
    var s = g_cud.stream
    let dim = r.dim
    let wmax = crd_lf_cut(r, npos)
    let nwin = long_length(g_crd_lf_w0)
    g_crd_lf_park |> clear()
    g_crd_lf_park |> reserve(nwin)
    var fits = true
    for (w in range64(nwin)) {
        let d = cuda_mem_alloc(uint64(g_crd_lf_wlen[w] * dim * 4l))
        fits = fits && d != 0ul
        g_crd_lf_park |> push(d)
    }
    if (!fits) {
        for (d in g_crd_lf_park) {
            if (d != 0ul) {
                cuda_mem_free(d)
            }
        }
        g_crd_lf_park |> clear()
        return false
    }
    crd_lf_images_begin(r, segs)
    var us_head = 0l     // the host's time a step, summed: the rows brought back and the head feeds queued (the rope rows' copy in it),
    var us_cos = 0l
    var us_layers = 0l   // ... the slice (its cut's wait and the host's part in it),
    var us_tail = 0l     // ... and the rows parked and the step's end waited
    var slices = 0l
    var lo = 0l
    while (lo < r.n_layers) {
        var hi = lo + 1l
        while (hi < r.n_layers && !(r.layers[hi - 1l].moe && r.layers[hi - 1l].experts_host)) {
            hi++
        }
        let ends_stack = hi == r.n_layers
        for (w in range64(nwin)) {
            let w0 = g_crd_lf_w0[w]
            let wlen = g_crd_lf_wlen[w]
            r.pf_wlen = wlen
            let t_step = ref_time_ticks()
            rdec_window_segs(segs, w0, wlen, g_crd_wsegs)
            if (r.hybrid) {
                crd_lf_images_at(r, w, g_crd_wsegs)
                crd_window_caps(r, w0, segs, g_crd_wsegs)
            }
            if (lo == 0l) {
                invoke(feed, w0, wlen)
            } else {
                cuda_memcpy_dtod(r.pf_x, g_crd_lf_park[w], uint64(wlen * dim * 4l), s)
            }
            let t_cos = ref_time_ticks()
            cud_up_on(true)   // the rope rows cross staged: a copy of them would wait on the link behind the next layer's whole stack
            cud_up(r.pf_cos, unsafe(addr<void?>(cos_batch[w0 * r.cos_elems])), wlen * r.cos_elems * 4l)
            us_cos += get_time_nsec(t_cos) / 1000l
            if (r.hybrid && lo == 0l) {   // a fresh sequence's recurrent state zeroed once, before its first layer runs
                crd_dn_zero_fresh(r, g_crd_wsegs)
            }
            let pc = GkAddRmsArgs(dim = uint(dim), add_on = 0u, woff = lo == 0l ? 0u : uint(norm_off(lo, RDEC_NORM_ATT)), eps = r.eps, ascale = 1.0)
            crd_x_norm(r, s, r.pf_x, pc, wlen, crd_head_feeds(r, r.layers[lo]))
            g_crd_ride = g_crd_lf_preset && w + 1l == nwin
            cud_up_on(crd_window_swept(r, wlen))
            us_head += get_time_nsec(t_step) / 1000l
            let t_layers = ref_time_ticks()
            let hrows = crd_window_layers(r, lo, hi, w0, wlen, segs, g_crd_wsegs, false, false, experts)
            us_layers += get_time_nsec(t_layers) / 1000l
            let t_tail = ref_time_ticks()
            cud_up_on(false)
            if (ends_stack) {
                let ends = crd_window_cls(r, segs, g_crd_wsegs, hrows)
                verify(w + 1l < nwin || ends > 0l, "cud prefill: the last window ends no segment")
            } else {
                cuda_memcpy_dtod(g_crd_lf_park[w], r.pf_x, uint64(wlen * dim * 4l), s)
            }
            if (!cud_sync()) {
                panic("dasLLAMA cuda resident: the window chain failed on the device: {cuda_last_error()}")
            }
            us_tail += get_time_nsec(t_tail) / 1000l
            if (ends_stack) {
                r.windows++
                crd_served(r, wlen)
            }
        }
        slices++
        lo = hi
    }
    g_crd_ride = false
    if (r.hybrid) {
        crd_lf_images_end(r, segs)
    }
    for (d in g_crd_lf_park) {
        cuda_mem_free(d)
    }
    g_crd_lf_park |> clear()
    g_crd_lf_calls++
    g_crd_lf_windows += nwin
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cud prefill: {npos} rows walked layer by layer - {nwin} windows of {wmax} rows at the most, {slices} slices of the {r.n_layers} layers; the host's time: {us_head / 1000l} ms to bring the rows back and queue the head ({us_cos / 1000l} ms of it the rope rows' copy), {us_layers / 1000l} ms in the slices, {us_tail / 1000l} ms to park and wait a step's end\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
    return true
}

//! `crd_prefill_layers_first` on the hyper-connection chain: each window keeps its wide rows in a plane of its own (pf_hcres for the
//! first, a device block for each other), so a step repoints pf_hcres and copies nothing; the side rows go up again ahead of the
//! n-gram layer's slice. False where the planes do not fit the card
def private crd_prefill_hc_layers_first(var r : CudRdec; cos_batch : array<float>; segs : array<RdecPfSeg>; npos : int64; experts : RdecHostExpertsRowsFn; feed : block<(w0 : int64; wlen : int64) : void>) : bool {
    var s = g_cud.stream
    let dim = r.dim
    let hcd = r.hc_n * dim
    let wmax = crd_lf_cut(r, npos)
    let nwin = long_length(g_crd_lf_w0)
    let home = r.pf_hcres
    g_crd_lf_park |> clear()
    g_crd_lf_park |> reserve(nwin)
    g_crd_lf_park |> push(home)
    var fits = true
    for (w in range64(1l, nwin)) {
        let d = cuda_mem_alloc(uint64(g_crd_lf_wlen[w] * hcd * 4l))
        fits = fits && d != 0ul
        g_crd_lf_park |> push(d)
    }
    if (!fits) {
        for (w in range64(1l, nwin)) {
            if (g_crd_lf_park[w] != 0ul) {
                cuda_mem_free(g_crd_lf_park[w])
            }
        }
        g_crd_lf_park |> clear()
        return false
    }
    crd_lf_images_begin(r, segs)
    var us_layers = 0l
    var us_tail = 0l
    var slices = 0l
    var lo = 0l
    while (lo < r.n_layers) {
        var hi = lo + 1l
        while (hi < r.n_layers && !(r.layers[hi - 1l].moe && r.layers[hi - 1l].experts_host)) {
            hi++
        }
        let ends_stack = hi == r.n_layers
        for (w in range64(nwin)) {
            let w0 = g_crd_lf_w0[w]
            let wlen = g_crd_lf_wlen[w]
            r.pf_wlen = wlen
            rdec_window_segs(segs, w0, wlen, g_crd_wsegs)
            if (r.hybrid) {
                crd_lf_images_at(r, w, g_crd_wsegs)
                crd_window_caps(r, w0, segs, g_crd_wsegs)
            }
            r.pf_hcres = g_crd_lf_park[w]
            if (lo == 0l) {
                invoke(feed, w0, wlen)
                var pci = GkHcInitArgs(dim = uint(dim), hc = uint(r.hc_n), rows = uint(wlen))
                enc_hc_init_cls(s, fixed_array(r.pf_x, r.pf_hcres), pci, (wlen * hcd + 255l) / 256l)
            } elif (r.ngram && r.ngram_layer >= lo && r.ngram_layer < hi) {
                invoke(feed, w0, wlen)
            }
            cud_up_on(true)   // the rope rows cross staged: a copy of them would wait on the link behind the next layer's whole stack
            cud_up(r.pf_cos, unsafe(addr<void?>(cos_batch[w0 * r.cos_elems])), wlen * r.cos_elems * 4l)
            if (r.hybrid && lo == 0l) {
                crd_dn_zero_fresh(r, g_crd_wsegs)
            }
            g_crd_ride = g_crd_lf_preset && w + 1l == nwin
            cud_up_on(crd_window_swept(r, wlen))
            let t_layers = ref_time_ticks()
            crd_window_hc_layers(r, s, lo, hi, wlen, g_crd_wsegs, experts)
            us_layers += get_time_nsec(t_layers) / 1000l
            let t_tail = ref_time_ticks()
            cud_up_on(false)
            if (ends_stack) {
                crd_window_hc_end(r, s, segs, g_crd_wsegs, wlen, w + 1l == nwin)
            }
            if (!cud_sync()) {
                panic("dasLLAMA cuda resident: the window chain failed on the device: {cuda_last_error()}")
            }
            us_tail += get_time_nsec(t_tail) / 1000l
            if (ends_stack) {
                r.windows++
                crd_served(r, wlen)
            }
        }
        slices++
        lo = hi
    }
    cud_time_site("")
    g_crd_ride = false
    r.pf_hcres = home
    if (r.hybrid) {
        crd_lf_images_end(r, segs)
    }
    for (w in range64(1l, nwin)) {
        cuda_mem_free(g_crd_lf_park[w])
    }
    g_crd_lf_park |> clear()
    g_crd_lf_calls++
    g_crd_lf_windows += nwin
    if (g_env_gpu.gpu_prof) {
        to_log(LOG_INFO, "cud prefill: {npos} rows walked layer by layer on the hyper-connection chain - {nwin} windows of {wmax} rows at the most, {slices} slices of the {r.n_layers} layers; the host's time: {us_layers / 1000l} ms in the slices, {us_tail / 1000l} ms waiting a step's end\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
    }
    return true
}

//! the call's segments as the window chain: windows of the engine's prompt-window rows over the segments' rows back to back,
//! `feed(w0, wlen)` putting a window's rows into pf_x, its rope rows up, the chain, and each segment's logits off its slot of the
//! out block
def private crd_prefill_windows(var r : CudRdec; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn; feed : block<(w0 : int64; wlen : int64) : void>) {   // nolint:STYLE037 - one prompt call's window walk: the layers-first and ridden-tail exits and each window's phases share its planes and cut state
    var npos = 0l
    for (sg in segs) {
        npos += sg.npos
    }
    crd_memory_say("before", npos)
    crd_pf_ready(r, npos)
    let hidden = g_crd_hidden_ask   // an embedding's call: every row's final residual lands, no classifier runs, no segment needs a logits slot
    if (empty(segs) || (!hidden && long_length(segs) > CRD_NB)) {
        panic("cud prefill: {long_length(segs)} segments - the out block holds {CRD_NB} logits slots")
    }
    if (r.pf_fit && r.pf_hemb == 0ul && r.pf_head_ask && r.head_on && r.carry && !r.pf_head_declined && long_length(segs) == 1l) {
        crd_pf_head_setup(r)   // ahead of the first window's feed: the lay that follows the setup moves the planes
    }
    if (hidden) {
        g_crd_hidden |> reserve(npos * r.dim)
        g_crd_hidden |> resize(npos * r.dim)
    }
    if (r.hybrid) {
        crd_dn_begin(r, segs)
    }
    r.pf_head_rows = 0l
    crd_cap_win_room(r, npos, hidden)
    var w0 = 0l
    if (crd_layers_first(r, npos, hidden)) {
        let walked = r.hc ? crd_prefill_hc_layers_first(r, cos_batch, segs, npos, experts, feed) : crd_prefill_layers_first(r, cos_batch, segs, npos, experts, feed)
        if (walked) {
            w0 = npos
        }
    }
    while (w0 < npos) {
        let wlen = rdec_pf_window_take(npos - w0, r.pf_np, g_env_gpu.gpu_pf_odd_first)
        if (crd_ride_cut(r, segs, npos, w0, wlen, hidden)) {
            g_crd_lf_preset = true
            let rode = r.hc ? crd_prefill_hc_layers_first(r, cos_batch, segs, npos, experts, feed) : crd_prefill_layers_first(r, cos_batch, segs, npos, experts, feed)
            g_crd_lf_preset = false
            if (rode) {
                g_crd_ride_calls++
                break
            }
        }
        let last = w0 + wlen >= npos
        r.pf_wlen = wlen
        rdec_window_segs(segs, w0, wlen, g_crd_wsegs)
        if (long_length(g_crd_wsegs) > 1l) {
            r.seg_windows++
        }
        if (r.hybrid) {
            crd_window_caps(r, w0, segs, g_crd_wsegs)
        }
        invoke(feed, w0, wlen)
        cuda_memcpy_htod(r.pf_cos, unsafe(addr<void?>(cos_batch[w0 * r.cos_elems])), uint64(wlen * r.cos_elems * 4l), g_cud.stream)
        if (r.pf_head_ask && r.head_on && r.carry && !r.pf_head_declined && long_length(segs) == 1l) {   // the head rows' rope rows: a row behind the trunk's from the second window on
            if (r.pf_hemb == 0ul) {
                crd_pf_head_setup(r)
            }
            let carry = w0 > 0l ? 1l : 0l
            let nh = wlen - 1l + carry
            if (nh > 0l && !r.pf_head_declined) {
                cuda_memcpy_htod(r.pf_hcos, unsafe(addr<void?>(cos_batch[(w0 - carry) * r.cos_elems])), uint64(nh * r.cos_elems * 4l), g_cud.stream)
            }
        }
        if (r.hybrid) {
            crd_dn_zero_fresh(r, g_crd_wsegs)
        }
        cud_up_on(crd_window_swept(r, wlen))
        crd_window(r, w0, wlen, segs, g_crd_wsegs, last, hidden, experts)
        cud_up_on(false)
        if (hidden) {   // the window's final residual rows, read off the device under the sync below
            cuda_memcpy_dtoh(unsafe(addr<void?>(g_crd_hidden[w0 * r.dim])), r.pf_x, uint64(wlen * r.dim * 4l), g_cud.stream)
        }
        if (!cud_sync()) {
            panic("dasLLAMA cuda resident: the window chain failed on the device: {cuda_last_error()}")
        }
        if (r.hybrid) {
            crd_dn_window_done(r, g_crd_wsegs)
        }
        r.windows++
        crd_served(r, wlen)
        w0 += wlen
    }
    if (r.hybrid) {
        crd_dn_end(r, segs)
        for (cap in g_crd_caps) {   // a captured row's ring parity is image 0: the capture tail wrote it there
            r.snap_par[segs[cap.seg].region * int64(rdec_dn_snaps()) + cap.slot] = 0
        }
        g_crd_caps |> clear()
    }
    crd_memory_say("after", npos)
    return if (hidden)
    for (i in range64(long_length(segs))) {
        crd_logits_out(r, logits, i, i * r.vocab)
    }
}

//! under the profile flag: this process's device allocations beside the card's use, at a prefill call's two ends - the first
//! against the plan's total says what the plan did not count, the second less the first what the driver holds past them
[cold_path]
def private crd_memory_say(when : string; npos : int64) {
    return if (!g_env_gpu.gpu_prof)
    let total = int64(cuda_device_total_memory(g_cud.cc))
    let free_ = int64(cuda_device_free_memory())
    to_log(LOG_INFO, "cud memory {when} a prefill call of {npos} rows: this process's device allocations {cuda_device_bytes_allocated() >> 20l} MB, the card {(total - free_) >> 20l} of {total >> 20l} MB in use\n")   // nolint:PERF026,PERF028,LINT019 - gpu_prof-gated report leg
}

//! the segments over the host's rows (and, on a per-layer-embedding model, the host's side rows: finished, or gathered for the
//! device to finish where the projection rides it)
def private crd_prefill_x(var r : CudRdec; x_batch, cos_batch, ple_rows : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    if (r.ple > 0l) {
        var npos = 0l
        for (sg in segs) {
            npos = max(npos, sg.row0 + sg.npos)
        }
        verify(long_length(ple_rows) >= r.ple_all * npos, "cud prefill: the per-layer-embedding side rows are short of the rows")
    }
    crd_prefill_windows(r, cos_batch, segs, logits, experts) $(w0, wlen) {
        cuda_memcpy_htod(r.pf_x, unsafe(addr<void?>(x_batch[w0 * r.dim])), uint64(wlen * r.dim * 4l), g_cud.stream)
        if (r.ple > 0l) {
            cuda_memcpy_htod(r.pf_ple, unsafe(addr<void?>(ple_rows[w0 * r.ple_all])), uint64(wlen * r.ple_all * 4l), g_cud.stream)
            if (r.ple_gpu) {
                crd_ple_pre_window(r, g_cud.stream, wlen)
            }
        }
    }
}

//! the segments over token ids: every window's rows gathered off the placed table on the device - or, where `x_batch` holds
//! rows (a media span: its rows embedded on the host, its ids the side rows' pad ids), copied from the host - and on a
//! per-layer-embedding model its side rows off the per-layer table at the ids, finished under the projection
def private crd_prefill_ids(var r : CudRdec; tokens : array<int64>; emb_scale : float; x_batch : array<float>; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    let x_host = !empty(x_batch)
    if (x_host) {
        verify(r.ple > 0l && crd_side_gather_on(r), "cud prefill: side rows by id without the per-layer table and the projection on the device")
        let npos = segs[0].npos
        verify(long_length(tokens) >= npos && long_length(x_batch) >= npos * r.dim, "cud prefill: the rows or the side ids are short of the span")
    } else {
        assert(crd_emb_on(r), "cud prefill over ids without a token table on the device")
        assert(r.ple <= 0l || crd_side_gather_on(r), "cud prefill over ids on a per-layer-embedding model without its table and projection on the device")
    }
    var npos_all = 0l
    for (sg in segs) {
        npos_all += sg.npos
    }
    crd_pf_ready(r, npos_all)   // the refusal by name comes ahead of the ids' upload: a panic past it would leave that buffer on the card
    var inscope words <- [for (tk in tokens); uint(tk)]
    let ids = buf_upload(words, g_cud.stream)
    crd_prefill_windows(r, cos_batch, segs, logits, experts) $(w0, wlen) {
        if (x_host) {
            cuda_memcpy_htod(r.pf_x, unsafe(addr<void?>(x_batch[w0 * r.dim])), uint64(wlen * r.dim * 4l), g_cud.stream)
        } else {
            crd_emb_gather(r, g_cud.stream, ids + uint64(w0 * 4l), r.pf_x, r.pf_x, wlen, emb_scale)
        }
        if (r.ple > 0l) {
            crd_side_gather(r, g_cud.stream, ids + uint64(w0 * 4l), r.pf_ple, r.pf_ple, wlen)
            crd_ple_pre_window(r, g_cud.stream, wlen)
        }
    }
    cuda_mem_free(ids)
    if (x_host) {
        r.pf_side_gathered += segs[0].npos
    }
}

var private g_crd_no_rows : array<float>   //! the empty rows: the segmented x form's side rows (no per-layer-embedding model reaches it), the ids form's host rows

//! the one-session call as one segment at row 0 in the selected region
def private crd_one_seg(r : CudRdec; npos, pos0 : int64) : array<RdecPfSeg> => <- [RdecPfSeg(row0 = 0l, npos = npos, pos0 = pos0, region = r.region)]

//! the hyper-connection window's planes, once a residency: the wide rows, the mixers' normed rows with their f16 and q8 feeds, the
//! low-rank rows and their feeds, the up rows, the scatter logits, the side input's rows, and the sites' GEMM schedules
[cold_path, arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_pf_hc_setup(var r : CudRdec) {
    crd_window_hold(r)
    let np = r.pf_np
    let slack = np + TILE_READ_SLACK
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let lr = r.hc_lr
    let failures = cud_dev_failures()
    r.pf_hcres = crd_pf_dev(r, np * hcd * 4l)
    r.pf_hcxn = crd_pf_dev(r, np * hcd * 4l)
    r.pf_hcxf = crd_pf_dev(r, slack * hcd * 2l)
    r.pf_hcxq = crd_pf_dev(r, np * hcd)
    r.pf_hcxs = crd_pf_dev(r, np * (hcd / Q8_BLOCK_ELEMS) * 4l)
    r.pf_hclo = crd_pf_dev(r, np * lr * 4l)
    r.pf_hclof = crd_pf_dev(r, slack * lr * 2l)
    r.pf_hcloq = crd_pf_dev(r, np * lr)
    r.pf_hclos = crd_pf_dev(r, np * (lr / Q8_BLOCK_ELEMS) * 4l)
    r.pf_hcup = crd_pf_dev(r, np * hcd * 4l)
    r.pf_hcinj = crd_pf_dev(r, np * hc * 4l)
    r.pf_hctok = crd_pf_dev(r, TOK_META_BYTES * CRD_NB)   // a token record a part of the window
    r.pf_hcctx = crd_pf_dev(r, np * NGRAM_CTX_WORDS * 4l)
    if (r.qsa) {
        r.pf_qsa_proj = crd_pf_dev(r, np * (r.qsa_hs + r.qsa_nh * r.qsa_hs) * 4l)
        r.pf_qsa_score = crd_pf_dev(r, max(CRD_PF_QSA_SCORE_BYTES, r.qsa_cap * 4l))
        r.pf_qsa_mask = crd_pf_dev(r, np * r.qsa_cap / 8l)
        r.pf_qsa_fa = (crd_attn_gated(r) ? ensure_fa_mma_h256_g_qsa_cls() && ensure_fa_mma_h256_g_f16_qsa_cls()
            : ensure_fa_mma_h256_qsa_cls() && ensure_fa_mma_h256_f16_qsa_cls())
        let prow = r.qsa_hs + r.qsa_nh * r.qsa_hs
        r.pf_qsa_gemm = (qsa_indexer_seat() != 2l && prow % 128l == 0l && r.dim % int64(F16G_BK) == 0l
            && ensure_f16_gemm_cm2_cls() && ensure_tower_clamp_cvt_cls())
        r.pf_qsa_ga = (ensure_qsa_list_cls() && (crd_attn_gated(r) ? ensure_fa_gather_h256_g_cls() && ensure_fa_gather_h256_g_f16_cls()
            : ensure_fa_gather_h256_cls() && ensure_fa_gather_h256_f16_cls()))
        if (r.pf_qsa_ga) {
            r.pf_qsa_list = crd_pf_dev(r, np * r.qsa_lw * 4l)
        }
        r.pf_qsa_rows8 = (r.qsa_pool8 != 0ul && qsa_score_rows_fits(r.qsa_hs, r.qsa_nh) && cud_alt(CUD_ALT_QSA_SCORE_ROWS)
            && r.qsa_cap * 4l * (16l / r.qsa_nh) <= CRD_PF_QSA_SCORE_BYTES
            && ensure_qsa_query_f16_cls() && ensure_qsa_query_frag_cls() && ensure_qsa_score_rows_cls())
        if (r.pf_qsa_rows8) {
            r.pf_qsa_qf = crd_pf_dev(r, (np * r.qsa_nh + 15l) / 16l * QSA_FRAG_BYTES)
        }
        r.pf_qsa_tile = (!r.pf_qsa_rows8 && r.pf_qsa_gemm && r.qsa_hs % int64(F16G_BK) == 0l && r.qsa_cap * 4l * r.qsa_nh <= CRD_PF_QSA_SCORE_BYTES
            && ensure_qsa_query_f16_cls() && ensure_qsa_score_dots_cls())
        if (r.pf_qsa_tile || r.pf_qsa_rows8) {
            r.pf_qsa_q16 = crd_pf_dev(r, (np * r.qsa_nh + TILE_READ_SLACK) * r.qsa_hs * 2l)
        }
        if (r.pf_qsa_tile) {
            r.pf_qsa_dots = crd_pf_dev(r, CRD_PF_QSA_SCORE_BYTES)
        }
        if (r.pf_qsa_gemm) {
            r.pf_qsa_xf = crd_pf_dev(r, slack * r.dim * 2l)
        }
    }
    var nsch = long_length(r.hc_sites) * 2l
    if (r.ngram) {
        let ind = r.ngram_ind
        r.pf_hcemb = crd_pf_dev(r, np * ind * 4l)
        r.pf_hcembf = crd_pf_dev(r, slack * ind * 2l)
        r.pf_hcembq = crd_pf_dev(r, np * ind)
        r.pf_hcembs = crd_pf_dev(r, np * (ind / Q8_BLOCK_ELEMS) * 4l)
        r.pf_plekey = crd_pf_dev(r, np * hcd * 4l)
        r.pf_pleval = crd_pf_dev(r, np * dim * 4l)
        r.pf_plegated = crd_pf_dev(r, np * hcd * 4l)
        r.pf_hpanel = crd_pf_dev(r, np * hcd * 4l)
        nsch += 2l
    }
    return if (r.pf_relay)   // the schedules are device allocations, made once at the full window
    let np_full = max(np, r.pf_np_full)
    r.pf_sched_words = max(r.pf_sched_words, 4l + max(cm2_tiles_at(hcd, np_full, 32l), 8l * cm2_tiles_at(hcd, np_full, 128l)))
    r.pf_hcsch |> reserve(nsch)
    for (_i in range64(nsch)) {
        r.pf_hcsch |> push(cud_sched_make(r.pf_sched_words))
    }
    if (cud_dev_failures() != failures) {
        panic("dasLLAMA cuda resident: the hyper-connection window's planes ({np} rows) found no room on the device ({cuda_last_error()})")
    }
    r.pf_hc_ready = true
    if (r.pf_fit) {
        crd_pf_lay(r, r.pf_np)
        crd_window_take(r)
    }
}

//! whether a mixer or n-gram plane's window GEMM takes the int8 MMQ leaf: a q8 plane as any window site (`crd_site_mmq`); a plane
//! in another format never - the window's int8 feeds and block sums are sized for the layer sites' leaves, so it runs on its cm2 tiles
def private crd_hc_site_mmq(r : CudRdec; fmt : int; n, d, blk : int64) : bool
    => fmt == int(KqFmt.q8) && crd_site_mmq(r, fmt, n, d, blk)

//! a mixer or n-gram plane's window GEMM in the plane's format `fmt`, on the feed `crd_hc_site_mmq` names
def private crd_hc_site(r : CudRdec; var sc : CudSched; fmt : int; blk : int64; xf, xq, xs, y : uint64; n, d, rows : int64) {
    if (crd_hc_site_mmq(r, fmt, n, d, blk)) {
        crd_site(r, sc, fmt, blk, xf, xq, xs, r.dummy, 0ul, 0ul, 0ul, y, n, d, rows)
    } else {
        crd_gemm(sc, fmt, blk, g_cud_arenas[fmt], xf, y, n, d, rows)
    }
}

//! a window mixer GEMM site's feed off the float rows `src` (`rows` rows of `n`) in the form the site takes (`crd_hc_site_mmq`): the
//! Q8_0 rows of the MMQ leaf, else the f16 rows of the cm2 tiles
def private crd_hc_site_feed(r : CudRdec; var s : void?; fmt : int; src, xf, xq, xs : uint64; n, d, blk, rows : int64) {
    if (crd_hc_site_mmq(r, fmt, n, d, blk)) {
        crd_rq_rows(s, int(KqFmt.q8), src, xq, xs, n * rows)
    } else {
        var pcc = gk_f16_rows_args(uint(n * rows))
        enc_tower_clamp_cvt_cls(s, fixed_array(src, xf), pcc, rq_wgs(false, n * rows))
    }
}

let private HC_SC_NONE = 0   //! `crd_window_hc_mix`'s `sc`: the streams stand scattered
let private HC_SC_ATTN = 1   //! ... layer `scl`'s head-side block output is still to land (`crd_window_hc_scatter` with no `ffn`)
let private HC_SC_FFN = 2    //! ... its FFN-side output is, the routed sums in `sums`

//! whether site `site`'s mixer read over a window's rows runs fused (`crd_window_hc_mix_fused`): the knob's bit, the wide row on
//! the kernel's words, and the site's down plane on the int8 MMQ leaf, whose Q8_0 feed the kernel writes
def private crd_hc_site_fused(r : CudRdec; site : int64) : bool {
    let hcd = r.hc_n * r.dim
    let S & = unsafe(r.hc_sites[site])
    return (cud_alt(CUD_ALT_PF_HC_FUSED) && hc_scat_norm_fits(r.dim, r.hc_n, site * hcd, site * r.hc_n * hcd)
        && crd_hc_site_mmq(r, S.fdown, hcd, r.hc_lr, S.bdown))
}

//! a window mixer site's read on the fused kernel: the scatter `sc` left to it, the norm, the scatter logits, the down GEMM's Q8
//! feed and the half-float streams in one pass, then the down and up GEMMs and the tail off the half floats
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc_mix_fused(var r : CudRdec; var s : void?; site, wlen : int64; sc : int; scl : int64; sums : uint64) {
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let lr = r.hc_lr
    let S & = unsafe(r.hc_sites[site])
    var pcs = HcScatNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), ioff = uint(site * hc * hcd), eps = r.eps)
    var outr = r.dummy
    var acc = r.dummy
    var mlog = r.dummy
    if (sc != HC_SC_NONE) {
        let SL & = unsafe(r.layers[scl])
        let moe = sc == HC_SC_FFN && SL.moe
        pcs.scat = 1u
        pcs.moe_on = moe ? 1u : 0u
        pcs.sh_on = (moe && SL.b1 >= 0l) ? 1u : 0u
        pcs.gated = (moe && r.sh_gated) ? 1u : 0u
        pcs.lstride = uint(r.ner)
        outr = sc == HC_SC_FFN ? r.pf_ffnout : r.pf_xb2
        acc = moe ? sums : r.dummy
        mlog = moe ? r.pf_mlog : r.dummy
    }
    enc_hc_scat_norm_q_cls(s, fixed_array(r.pf_hcres, r.pf_hcxf, r.hcn, r.hcinjw, r.pf_hcinj, outr, acc, mlog, r.pf_hcxq, r.pf_hcxs), pcs, wlen)
    crd_hc_site(r, r.pf_hcsch[site * 2l], S.fdown, S.bdown, r.pf_hcxf, r.pf_hcxq, r.pf_hcxs, r.pf_hclo, hcd, lr, wlen)
    let up_mmq = crd_hc_site_mmq(r, S.fup, lr, hcd, S.bup)
    if (up_mmq) {
        var pcl = HcLoArgs(nblk = uint(wlen * lr / Q8_BLOCK_ELEMS), inv_hc = 1.0 / float(hc))
        enc_hc_lo_rq_cls(s, fixed_array(r.pf_hclo, r.pf_hcloq, r.pf_hclos), pcl, rq_wgs(false, wlen * lr))
    } else {
        var pcf = HcLoF16Args(nelem = uint(wlen * lr), inv_hc = 1.0 / float(hc))
        enc_hc_lo_f16_cls(s, fixed_array(r.pf_hclo, r.pf_hclof), pcf, (wlen * lr + 255l) / 256l)
    }
    var pcm = GkHcMixFArgs(dim = uint(dim), hc = uint(hc), rows = uint(wlen), xs = uint(hcd))
    let rp = (wlen + 127l) / 128l * 128l
    if (up_mmq && cud_alt(CUD_ALT_PF_HC_UP16) && rp <= r.pf_np) {   // the up rows as half floats in the up panel's plane: the tail reads them through a sigmoid
        let a = g_cud_arenas[S.fup]
        var pcu = MmqArgs(n = uint(lr), d = uint(hcd), rows = uint(rp), wblk = uint(S.bup))
        enc_q8_mmq_y16(s, fixed_array(a.wq, a.ws, r.pf_hcloq, r.pf_hclos, r.pf_hcup), pcu, mmq_wgs(hcd, rp))
        enc_hc_mix_g16_cls(s, fixed_array(r.pf_hcxf, r.pf_hcup, r.pf_xb), pcm, (wlen * dim + 255l) / 256l)
        return
    }
    crd_hc_site(r, r.pf_hcsch[site * 2l + 1l], S.fup, S.bup, r.pf_hclof, r.pf_hcloq, r.pf_hclos, r.pf_hcup, lr, hcd, wlen)
    enc_hc_mix_f16_cls(s, fixed_array(r.pf_hcxf, r.pf_hcup, r.pf_xb), pcm, (wlen * dim + 255l) / 256l)
}

//! site `site`'s mixer over the window's wide rows into pf_xb - row `head_row` alone where it names one, into pf_xb's row 0: the
//! same seams as the decode mixer, the inject logits as the router GEMM, the down and up planes as the window's GEMMs in their
//! formats. Under `sc` it first lands the scatter its caller left to it, which only a fused site takes (`crd_hc_site_fused`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc_mix(var r : CudRdec; var s : void?; site, wlen : int64; head_row : int64 = -1l; sc : int = 0; scl : int64 = 0l; sums : uint64 = 0ul) {
    let head = head_row >= 0l
    if (!head && crd_hc_site_fused(r, site)) {
        crd_window_hc_mix_fused(r, s, site, wlen, sc, scl, sums)
        return
    }
    verify(sc == HC_SC_NONE, "cud prefill: a scatter left to a mixer read that has no fused form")
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let lr = r.hc_lr
    let rows = head ? 1l : wlen
    let S & = unsafe(r.hc_sites[site])
    var pcn = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), row0 = uint(head ? head_row : 0l), eps = r.eps)
    if (!head && cud_alt(CUD_ALT_PF_HC_NORM_INJ) && hc_norm_inj_fits(dim, hc, site * hcd, site * hc * hcd)) {
        var pcf = HcNormInjArgs(dim = uint(dim), hc = uint(hc), woff = uint(site * hcd), ioff = uint(site * hc * hcd), row0 = 0u, eps = r.eps)
        enc_hc_norm_inj_cls(s, fixed_array(r.pf_hcres, r.pf_hcxn, r.hcn, r.hcinjw, r.pf_hcinj), pcf, wlen)
    } else {
        enc_hc_norm_cls(s, fixed_array(r.pf_hcres, r.pf_hcxn, r.hcn), pcn, hc * rows)
        if (!head) {
            var pcg = RouterGemmArgs(npos = uint(wlen), ne = uint(hc), dim = uint(hcd), woff = uint(site * hc * hcd))
            enc_router_gemm_cls(s, fixed_array(r.hcinjw, r.pf_hcxn, r.pf_hcinj), pcg, router_gemm_wgs(wlen, hc))
        }
    }
    crd_hc_site_feed(r, s, S.fdown, r.pf_hcxn, r.pf_hcxf, r.pf_hcxq, r.pf_hcxs, hcd, lr, S.bdown, rows)
    crd_hc_site(r, r.pf_hcsch[site * 2l], S.fdown, S.bdown, r.pf_hcxf, r.pf_hcxq, r.pf_hcxs, r.pf_hclo, hcd, lr, rows)
    if (crd_hc_site_mmq(r, S.fup, lr, hcd, S.bup)) {
        var pcl = HcLoArgs(nblk = uint(rows * lr / Q8_BLOCK_ELEMS), inv_hc = 1.0 / float(hc))
        enc_hc_lo_rq_cls(s, fixed_array(r.pf_hclo, r.pf_hcloq, r.pf_hclos), pcl, rq_wgs(false, rows * lr))
    } else {
        var pcf = HcLoF16Args(nelem = uint(rows * lr), inv_hc = 1.0 / float(hc))
        enc_hc_lo_f16_cls(s, fixed_array(r.pf_hclo, r.pf_hclof), pcf, (rows * lr + 255l) / 256l)
    }
    crd_hc_site(r, r.pf_hcsch[site * 2l + 1l], S.fup, S.bup, r.pf_hclof, r.pf_hcloq, r.pf_hclos, r.pf_hcup, lr, hcd, rows)
    var pcm = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(rows))
    enc_hc_mix_cls(s, fixed_array(r.pf_hcxn, r.pf_hcup, r.pf_xb), pcm, (rows * dim + 255l) / 256l)
}

//! the window's block rows scattered into its wide rows (`crd_hc_scatter`'s window form): the wo rows, or the FFN's rows with the
//! host's routed sums on a routed layer
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc_scatter(r : CudRdec; var s : void?; L : CudLayer; wlen : int64; ffn : bool; sums : uint64 = 0ul) {
    let hcd = r.hc_n * r.dim
    let moe = ffn && L.moe
    var pcc = GkHcCombArgs(dim = uint(r.dim), hc = uint(r.hc_n), moe_on = moe ? 1u : 0u, sh_on = (moe && L.b1 >= 0l) ? 1u : 0u,
        gated = (moe && r.sh_gated) ? 1u : 0u, rows = uint(wlen), row0 = 0u, lstride = uint(r.ner))
    let bufs = (ffn ? fixed_array(r.pf_hcres, r.pf_ffnout, r.pf_hcinj, moe ? sums : r.dummy, moe ? r.pf_mlog : r.dummy)
        : fixed_array(r.pf_hcres, r.pf_xb2, r.pf_hcinj, r.dummy, r.dummy))
    enc_hc_comb_cls(s, bufs, pcc, (hcd * wlen + 255l) / 256l)
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc_side(var r : CudRdec; var s : void?; wlen : int64; wsegs : array<RdecPfSeg>) {
    let dim = r.dim
    let hc = r.hc_n
    let hcd = hc * dim
    let ind = r.ngram_ind
    let nrows = r.ngram_nrows
    let nsite = long_length(r.hc_sites) * 2l
    crd_hc_site_feed(r, s, r.ngram_fkey, r.pf_hcemb, r.pf_hcembf, r.pf_hcembq, r.pf_hcembs, ind, hcd, r.ngram_bkey, wlen)
    crd_hc_site(r, r.pf_hcsch[nsite], r.ngram_fkey, r.ngram_bkey, r.pf_hcembf, r.pf_hcembq, r.pf_hcembs, r.pf_plekey, ind, hcd, wlen)
    crd_hc_site_feed(r, s, r.ngram_fval, r.pf_hcemb, r.pf_hcembf, r.pf_hcembq, r.pf_hcembs, ind, dim, r.ngram_bval, wlen)
    crd_hc_site(r, r.pf_hcsch[nsite + 1l], r.ngram_fval, r.ngram_bval, r.pf_hcembf, r.pf_hcembq, r.pf_hcembs, r.pf_pleval, ind, dim, wlen)
    verify(long_length(wsegs) <= CRD_NB, "cud prefill: more parts in a window than its token records")
    for (ws, wi in wsegs, count()) {
        var tm = TokMeta(pos = uint(ws.pos0), cnt = uint(ws.npos), dnslot = uint(ws.region))
        cud_up(r.pf_hctok + uint64(int64(wi) * TOK_META_BYTES), unsafe(addr<void?>(tm)), TOK_META_BYTES)
    }
    var pcg = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(nrows), rows = uint(wlen), pos0 = uint(wsegs[0].pos0), eps = r.eps, inv_sq = 1.0 / sqrt(float(dim)))
    enc_ple_gate_cls(s, fixed_array(r.pf_plekey, r.pf_hcres, r.pf_pleval, r.pf_plegated, r.plehist, r.plew, r.pf_hctok, r.pf_hpanel), pcg, wlen * hc)
    for (ws, wi in wsegs, count()) {   // a part's conv reads its own rows of the planes and its own token record: the kernel's window is the part
        let off = uint64(ws.row0 * hcd * 4l)
        let tok = r.pf_hctok + uint64(int64(wi) * TOK_META_BYTES)
        var pcc = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(r.ngram_kern), dil = uint(r.ngram_dil), rows = uint(ws.npos), pos0 = uint(ws.pos0))
        enc_ple_conv_cls(s, fixed_array(r.pf_hcres + off, r.pf_plegated + off, r.plehist, r.plew, tok, r.pf_hpanel + off), pcc, (ws.npos * hcd + 255l) / 256l)
    }
    for (ws, wi in wsegs, count()) {
        crd_window_ring_caps(r, s, ws, int64(wi))
        for (k in range64(ws.npos - min(ws.npos, nrows), ws.npos)) {
            let slot = (ws.pos0 + k) % nrows
            cuda_memcpy_dtod(r.plehist + uint64((ws.region * nrows + slot) * hcd * 4l), r.pf_hpanel + uint64((ws.row0 + k) * hcd * 4l), uint64(hcd * 4l), s)
        }
    }
}

//! each capture inside part `ws`: the conv ring a window ending at its row leaves, copied into its checkpoint row - a slot the
//! window wrote off the panel, an older one off the region's ring before the window's rows land in it
[arch(at="../ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#device-home-checkpoints")]
def private crd_window_ring_caps(r : CudRdec; var s : void?; ws : RdecPfSeg; wi : int64) {
    let wc = crd_part_caps(wi)
    return if (wc.n == 0l)
    let hcd = r.hc_n * r.dim
    let nrows = r.ngram_nrows
    for (ci in range64(wc.n)) {
        let row = int64(g_crd_cap_words[wc.rec + ci * 2l])
        let dst = r.snap_dev + uint64(int64(g_crd_cap_words[wc.rec + ci * 2l + 1l]) * 4l + r.snap_ring_off)
        cap_ring_rows(row, nrows, ws.pos0) $(rr, slot : int64; from_window : bool) {
            let at = dst + uint64(slot * hcd * 4l)
            if (from_window) {
                cuda_memcpy_dtod(at, r.pf_hpanel + uint64((ws.row0 + rr) * hcd * 4l), uint64(hcd * 4l), s)
            } else {
                cuda_memcpy_dtod(at, r.plehist + uint64((ws.region * nrows + slot) * hcd * 4l), uint64(hcd * 4l), s)
            }
        }
    }
}

//! layers `lo` up to `hi` of the hyper-connection window chain over the window's `wlen` rows, its parts `wsegs`: a slice of
//! `crd_window_hc`'s walk, the wide rows read and left in pf_hcres
def private crd_window_hc_layers(var r : CudRdec; var s : void?; lo, hi, wlen : int64; wsegs : array<RdecPfSeg>; experts : RdecHostExpertsRowsFn) {
    let dim = r.dim
    var ffn_pending = false   // the layer before left its FFN-side scatter to this layer's head mixer, its routed sums in `pending_sums`
    var pending_sums = 0ul
    for (l in range64(lo, hi)) {
        var L & = unsafe(r.layers[l])
        if (r.ngram && l == r.ngram_layer) {
            cud_time_site("n-gram side")
            crd_window_hc_side(r, s, wlen, wsegs)
        }
        cud_time_site("head mixer")
        crd_window_hc_mix(r, s, 2l * l, wlen, -1l, ffn_pending ? HC_SC_FFN : HC_SC_NONE, l - 1l, pending_sums)
        cud_time_site("head feeds")
        crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_head_feeds(r, L))
        if (L.recurrent) {
            cud_time_site("deltanet")
            crd_window_dn(r, L, wlen, wsegs)
        } else {
            let kvq = kv_block_codec(r.kv_dt)
            let qslot = crd_qsa_slot(r, l)
            r.pf_qsa_pick = false
            if (qslot >= 0l) {
                cud_time_site("indexer keys")
                r.pf_qsa_pick = crd_window_qsa_keys(r, s, qslot, wlen, wsegs)
            }
            cud_time_site("attention qkv")
            crd_window_qkv(r, l, L, wsegs, wlen, false)
            cud_time_site("attention")
            crd_window_attn(r, l, L, kvq ? r.ksh : r.k_slabs[L.mir_slab], kvq ? r.vsh : r.v_slabs[L.mir_slab], wsegs, wlen, kvq, r.kv_dt == KVDtype.tq4)
            cud_time_site("attention out")
            crd_site(r, L.sch[SCH_O], L.fo, L.bo, r.pf_af, r.pf_aq, r.pf_as, r.pf_asum, r.pf_a4q, r.pf_a4s, r.pf_ars, r.pf_xb2, L.qd, dim, wlen)
        }
        let head_folds = crd_hc_site_fused(r, 2l * l + 1l)   // the head-side scatter rides the FFN mixer's read: nothing reads the streams between
        if (!head_folds) {
            cud_time_site("head scatter")
            crd_window_hc_scatter(r, s, L, wlen, false)
        }
        cud_time_site("ffn mixer")
        crd_window_hc_mix(r, s, 2l * l + 1l, wlen, -1l, head_folds ? HC_SC_ATTN : HC_SC_NONE, l)
        var sums = 0ul
        if (L.moe && L.experts_host) {
            sums = crd_window_host_sums(r, s, l, L, wlen, experts)
        } elif (L.moe) {
            sums = crd_window_hc_routed(r, s, L, wlen)
        } else {
            cud_time_site("dense ffn")
            crd_x_feeds_from(r, s, r.pf_xb, wlen, crd_gu_feeds(r, L))
            crd_window_ffn(r, s, L, wlen)
        }
        // the FFN-side scatter waits for the next layer's head mixer where that read is fused and nothing reads the streams before it:
        // not at the slice's end, not ahead of the n-gram side input, not where the host summed the experts
        ffn_pending = (l + 1l < hi && crd_hc_site_fused(r, 2l * (l + 1l)) && !(r.ngram && l + 1l == r.ngram_layer)
            && !(L.moe && L.experts_host))
        pending_sums = sums
        if (!ffn_pending) {
            cud_time_site("ffn scatter")
            crd_window_hc_scatter(r, s, L, wlen, true, sums)
        }
    }
}

//! ... and the walk's end: for every part the window ends, the head mixer over the part's last row into the classifier's feed
def private crd_window_hc_end(var r : CudRdec; var s : void?; segs, wsegs : array<RdecPfSeg>; wlen : int64; last : bool) {
    let dim = r.dim
    cud_time_site("classifier")
    for (ws in wsegs) {
        continue if (rdec_part_end_slot(segs, ws) < 0l)
        let lr = ws.row0 + ws.npos - 1l
        crd_window_hc_mix(r, s, r.hc_final_site, wlen, lr)
        crd_rq_rows(s, r.cls_fmt, r.pf_xb, r.pf_xq + uint64(lr * dim), r.pf_xs + uint64(lr * (dim / Q8_BLOCK_ELEMS) * 4l), dim)
    }
    verify(crd_window_cls(r, segs, wsegs, r.pf_xb) > 0l || !last, "cud prefill: the last window ends no segment")
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def private crd_window_hc(var r : CudRdec; w0, wlen : int64; segs, wsegs : array<RdecPfSeg>; last : bool; experts : RdecHostExpertsRowsFn) {
    var s = g_cud.stream
    verify(r.pf_hc_ready, "cud prefill: the hyper-connection window runs on its planes")
    let dim = r.dim
    let hcd = r.hc_n * dim
    let ws = wsegs[0]
    let warm = r.hc_nextn && crd_window_warm_on(r, segs)
    if (warm) {   // the window's embed rows kept for the head, which reads them unscaled
        cuda_memcpy_dtod(r.pf_hemb, r.pf_x, uint64(wlen * dim * 4l), s)
    }
    var pci = GkHcInitArgs(dim = uint(dim), hc = uint(r.hc_n), rows = uint(wlen))
    enc_hc_init_cls(s, fixed_array(r.pf_x, r.pf_hcres), pci, (wlen * hcd + 255l) / 256l)
    crd_window_hc_layers(r, s, 0l, r.n_layers, wlen, wsegs, experts)
    crd_window_hc_end(r, s, segs, wsegs, wlen, last)
    if (warm) {
        crd_window_hc_head_warm(r, w0, wlen, ws)
    }
    cud_time_site("")
}

//! The hyper-connection prefill seam (`RdecPrefillHcFn`): the embedded rows, the rope rows and the n-gram side rows of a prompt
//! through the window chain, `experts` the host's routed sum of a layer's rows between the window's cuts
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
def cud_rdec_prefill_hc(x_batch : array<float>; cos_batch : array<float>; side : array<float>; npos, pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready && g_crd.hc, "cud_rdec_prefill_hc before the driver's hyper-connection seats")
    var r & = unsafe(*g_crd)
    var inscope segs <- crd_one_seg(r, npos, pos0)
    crd_prefill_hc_rows(r, x_batch, cos_batch, side, segs, logits, experts)
}

//! ... and its segmented form (`RdecPrefillHcSegsFn`): several sessions' rows and side rows back to back, each segment's K/V,
//! recurrent state and n-gram ring its own region's, its logits at its slot
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain"), arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-segments")]
def cud_rdec_prefill_hc_segs(x_batch : array<float>; cos_batch : array<float>; side : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready && g_crd.hc && !empty(segs), "cud_rdec_prefill_hc_segs before the driver's hyper-connection seats, or no segment")
    var r & = unsafe(*g_crd)
    verify(!kv_block_codec(r.kv_dt), "cud_rdec_prefill_hc_segs: the window holds one session under a block-codec mirror")
    crd_prefill_hc_rows(r, x_batch, cos_batch, side, segs, logits, experts)
}

def private crd_prefill_hc_rows(var r : CudRdec; x_batch, cos_batch, side : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    let dim = r.dim
    let ind = r.ngram ? r.ngram_ind : 0l
    var npos = 0l
    for (sg in segs) {
        npos = max(npos, sg.row0 + sg.npos)
    }
    let ctx_side = r.ngram && rdec_ngram_ctx_take(r.ngram_dev, npos)   // this call's side rows gather on the card off its ctx words
    verify(long_length(x_batch) >= npos * dim && (!r.ngram || ctx_side || long_length(side) >= npos * ind), "cud prefill: the rows or the side rows are short of the prompt")
    crd_pf_ready(r, npos)
    if (!r.pf_hc_ready) {   //! ahead of the first window's feed, which lands the side rows in them
        crd_pf_hc_setup(r)
    }
    crd_prefill_windows(r, cos_batch, segs, logits, experts) $(w0, wlen) {
        cuda_memcpy_htod(r.pf_x, unsafe(addr<void?>(x_batch[w0 * dim])), uint64(wlen * dim * 4l), g_cud.stream)
        if (ctx_side) {
            cuda_memcpy_htod(r.pf_hcctx, rdec_ngram_ctx_at(w0, r.ngram_n), uint64(wlen * r.ngram_n * 4l), g_cud.stream)
            crd_ngram_gather(r, g_cud.stream, r.pf_hcctx, r.pf_hcemb, wlen)
        } elif (r.ngram) {
            cuda_memcpy_htod(r.pf_hcemb, unsafe(addr<void?>(side[w0 * ind])), uint64(wlen * ind * 4l), g_cud.stream)
        }
    }
}

//! the prefill over the host's rows (and, on a per-layer-embedding model, the host's finished side rows)
def cud_rdec_prefill(x_batch : array<float>; cos_batch : array<float>; ple_rows : array<float>; npos : int64; pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready, "cud_rdec_prefill before prepare/set_cls")
    var r & = unsafe(*g_crd)
    verify(r.ple <= 0l || !r.ple_gpu, "cud prefill: finished per-layer-embedding rows with the projection on device")
    var inscope segs <- crd_one_seg(r, npos, pos0)
    crd_prefill_x(r, x_batch, cos_batch, ple_rows, segs, logits, experts)
}

//! the prefill over the host's rows with the side rows gathered off the per-layer table at `side_ids` (`RdecPrefillSideIdsFn`)
def cud_rdec_prefill_side_ids(x_batch : array<float>; side_ids : array<int64>; cos_batch : array<float>; npos, pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready, "cud_rdec_prefill_side_ids before prepare/set_cls")
    var r & = unsafe(*g_crd)
    var inscope segs <- crd_one_seg(r, npos, pos0)
    crd_prefill_ids(r, side_ids, 1.0, x_batch, cos_batch, segs, logits, experts)
}

//! the prefill over token ids: every window's rows gathered off the placed table on the device
def cud_rdec_prefill_ids(tokens : array<int64>; emb_scale : float; cos_batch : array<float>; npos, pos0 : int64; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready, "cud_rdec_prefill_ids before prepare/set_cls")
    var r & = unsafe(*g_crd)
    var inscope segs <- crd_one_seg(r, npos, pos0)
    crd_prefill_ids(r, tokens, emb_scale, g_crd_no_rows, cos_batch, segs, logits, experts)
}

//! the segmented window (the Vulkan home's form): every segment's rows or ids back to back, each segment's K/V into its own
//! region from its own position, its logits at its slot; a block-codec mirror holds one session a window, so the engine's
//! admission keeps a codec load off this form
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-segments")]
def cud_rdec_prefill_segs(x_batch : array<float>; tokens : array<int64>; use_ids : bool; emb_scale : float; cos_batch : array<float>; segs : array<RdecPfSeg>; var logits : array<float>; experts : RdecHostExpertsRowsFn) {
    crd_state_settle()
    assert(g_crd != null && g_crd.ready && !empty(segs), "cud_rdec_prefill_segs before prepare/set_cls, or no segment")
    var r & = unsafe(*g_crd)
    verify(!kv_block_codec(r.kv_dt), "cud_rdec_prefill_segs: the window holds one session under a block-codec mirror")
    if (use_ids) {
        crd_prefill_ids(r, tokens, emb_scale, g_crd_no_rows, cos_batch, segs, logits, experts)
    } else {
        verify(r.ple <= 0l, "cud prefill: a segmented window over the host's rows on a per-layer-embedding model - the engine takes the ids form there")
        crd_prefill_x(r, x_batch, cos_batch, g_crd_no_rows, segs, logits, experts)
    }
}

//! the windows that held several sessions' chunks as segments in this process (a cell's witness)
def cud_rdec_prefill_segment_windows : int64 => g_crd != null ? g_crd.seg_windows : 0l

//! the window rows that stopped ahead of a shared-K/V tail in this process (a cell's witness)
def cud_rdec_prefill_tail_cut_rows : int64 => g_crd != null ? g_crd.tail_cut_rows : 0l

//! the next prefill call's checkpoint captures (`RdecPrefillCapsFn`): a capture's state and conv history land in its checkpoint row
//! from inside the window (the scan's capture arm, the capture tail)
[arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block")]
def cud_rdec_prefill_caps(caps : array<RdecPfCap>) {
    cud_bind()
    g_crd_caps := caps
    return if (empty(caps) || g_crd == null || !g_crd.hybrid)
    var r & = unsafe(*g_crd)
    crd_snap_alloc(r)
}

var private g_crd_hidden_ask = false
var private @scratch @exact_size g_crd_hidden : array<float>   //! the last chain's final residual rows, [npos x dim], where it was asked for them

//! Whether the next chains land every row's final residual - the rows an embedding pools - in place of the logits; the ask stands
//! until the next ask (`RdecHiddenAskFn`)
[hot_path, arch(at="../ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-hidden-rows")]   //! per prefill call, reached through the tier's registered seat
def cud_rdec_hidden_ask(on : bool) {
    g_crd_hidden_ask = on
}

//! `nrows` of the last chain's final residual rows from window row `src_row` into `dst` at element `dst_off` (`RdecHiddenRowsFn`)
[hot_path]   //! per prefill call, reached through the tier's registered seat
def cud_rdec_hidden_rows(var dst : array<float>; src_row, dst_off, nrows : int64) {
    cud_bind()
    let dim = g_crd.dim
    copy_floats(g_crd_hidden, src_row * dim, dst, dst_off, nrows * dim)
}

//! the engine's per-call ask for the head's prompt warm (`RdecHeadWarmAskFn`)
def cud_rdec_head_warm_ask(on : bool) {
    if (g_crd != null) {
        g_crd.pf_head_ask = on
    }
}

//! the head rows the last prefill call's window chain warmed (`RdecHeadWarmRowsFn`)
[arch(at="../ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm")]
def cud_rdec_head_warm_rows : int64 => g_crd != null ? g_crd.pf_head_rows : 0l

//! layer `l`'s mirror rows [row0, row0 + nrows) up from the host cache (`kp` / `vp` at row 0); a recurrent layer keeps no K/V
def cud_rdec_kv_sync(l, row0, nrows : int64; kp : uint8 const?; vp : uint8 const?) {
    crd_chain_settle()
    assert(g_crd != null, "cud_rdec_kv_sync before prepare")
    return if (nrows <= 0l)
    let L & = crd_layer_at(*g_crd, l)
    return if (L.recurrent || L.kv_shared)
    let units = kv_row_units(g_crd.kv_dt, L.kvd)
    let rowb = units * g_crd.unit_bytes
    let mir_base = crd_mir_base(*g_crd, L)
    kv_ring_runs(row0, row0 + nrows, L.ring) $(p0, n, slot : int64) {
        let base = uint64((mir_base + slot * units) * g_crd.unit_bytes)
        unsafe {
            cuda_memcpy_htod(g_crd.k_slabs[L.mir_slab] + base, reinterpret<void?>(kp + p0 * rowb), uint64(n * rowb), g_cud.stream)
            cuda_memcpy_htod(g_crd.v_slabs[L.mir_slab] + base, reinterpret<void?>(vp + p0 * rowb), uint64(n * rowb), g_cud.stream)
        }
    }
}

//! ... and back into the host cache
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def cud_rdec_kv_read(l, row0, nrows : int64; var kp : uint8?; var vp : uint8?) {
    crd_chain_settle()
    crd_kv_read_queue(l, row0, nrows, kp, vp)
    verify(cud_sync(), "cud decode: the K/V readback did not land - the caller reads the host rows as soon as this returns")
}

//! the readback's copies queued on the stream, the wait the caller's (`cud_rdec_kv_read` one span, `cud_rdec_kv_xfer` a batch)
def private crd_kv_read_queue(l, row0, nrows : int64; var kp : uint8?; var vp : uint8?) {
    assert(g_crd != null, "cud_rdec_kv_read before prepare")
    return if (nrows <= 0l)
    let L & = crd_layer_at(*g_crd, l)
    return if (L.recurrent || L.kv_shared)
    let units = kv_row_units(g_crd.kv_dt, L.kvd)
    let rowb = units * g_crd.unit_bytes
    let mir_base = crd_mir_base(*g_crd, L)
    kv_ring_runs(row0, row0 + nrows, L.ring) $(p0, n, slot : int64) {
        let base = uint64((mir_base + slot * units) * g_crd.unit_bytes)
        unsafe {
            cuda_memcpy_dtoh(reinterpret<void?>(kp + p0 * rowb), g_crd.k_slabs[L.mir_slab] + base, uint64(n * rowb), g_cud.stream)
            cuda_memcpy_dtoh(reinterpret<void?>(vp + p0 * rowb), g_crd.v_slabs[L.mir_slab] + base, uint64(n * rowb), g_cud.stream)
        }
    }
}

//! the token command's attention split count (0 before the driver is armed): the pieces a row's keys split into past the unsplit position
def cud_rdec_attn_nsplit : int64 => g_crd != null ? g_crd.attn_nsplit : 0l

//! the token steps the attention's unsplit form served so far (a cell's witness)
def cud_rdec_unsplit_tokens : int64 => g_crd != null ? g_crd.unsplit_steps : 0l

//! the one-row token steps whose flat layers took the decode tile form so far (a cell's witness)
def cud_rdec_far_tokens : int64 => g_crd != null ? g_crd.far_steps : 0l

//! the driver's counters; `unsplit_form` says the device splits the keys at all, so the unsplit form is a form of its own
def cud_rdec_stats : tuple<tokens : int64; graph : bool; windows : int64; unsplit : int64; unsplit_form : bool> =>
    (tokens = g_crd != null ? g_crd.tokens_served : 0l, graph = g_crd != null && crd_graph_captured(*g_crd), windows = g_crd != null ? g_crd.windows : 0l,
        unsplit = g_crd != null ? g_crd.unsplit_steps : 0l, unsplit_form = g_crd != null && g_crd.unsplit_on)
