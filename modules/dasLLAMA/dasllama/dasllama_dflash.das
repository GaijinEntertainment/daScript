options gen2
options _dasllama_internal = true

module dasllama_dflash shared public

// dasllama_dflash.das - the DFlash2 block drafter on the CPU route: the `dflash` GGUF's loader, the per-session context
// ring the target's layer outputs feed, the one pass that drafts a block of seven from the anchor, and the selector's walk.
// The round is the common one (`mtp_spec_round_k`): this file fills its block-drafter seams.

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_common   // Model / Session, the round's block seams, embed_row, mm_b_f
require dasllama/dasllama_gpu_tier   // gpu_home_: the discrete home an attach serves
require dasllama/dasllama_gguf     // the container reader (+ f16_to_f32 through its public re-export)
require dasllama/dasllama_safetensors   // hf_snapshot, with_hf_snapshot: a drafter's folder read as its GGUF; DFLASH_ARCH
require dasllama/dasllama_math     // reserve_resize
require dasllama/dasllama_math_default   // matmul_kq: the CPU decode's K-quant plane GEMV over disk-order planes
require dasllama/dasllama_convert   // quantize_q8_k_into_ptr, dequant_kq_plane_sb: the K-quant planes' activation rows and codebook rows
require dasllama/dasllama_tower    // add_bias_rows: a projection's bias row onto every row
require dasllama/dasllama_par      // maybe_parallel_for: the q8 rows thread when a jobque is up
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS / Q8_BLOCK_BYTES: the q8 planes' block strides
require dasllama/dasllama_image   // load_through_image, cache_via_image: the drafter's one load
require dasllama/dasllama_layout   // q8_repack, metal_kq_scale_land: the discrete and Metal lanes' mint forms
require daslib/apply   // finalize: every plane released
require daslib/archive   // serialize_image_meta
require dasllama/dasllama_env      // g_env_engine.dflash_confidence: the confidence cut's default
require daslib/enum_trait   // the refusal names the KqFmt member a disk type is
require daslib/fio
require daslib/strings_boost
require daslib/random   // random_float: a sampled draft's draw off the session's rng
require strings
require math

let DFLASH_RING = 2048l       //! the context ring of a file that names no sliding window
let DFLASH_PLAIN_DRAFTS = 3l   //! a drafter with no selector drafts this many a round by default: its fourth draft on lands too seldom for its verify row
let DFLASH_ROUTED_DRAFTS = 5l   //! ... and any drafter over a trunk of routed experts this many where no confidence cut ends the round (`dflash_default_drafts`)
let DFLASH_ROUTED_CUT = 0.5   //! the confidence cut a round over routed experts runs where none is set, on the trunks `dflash_trunk_cut` names
let DFLASH_DEPTH_CUT = 0.25   //! ... and a round over any routed trunk where the seat applies the cut on the device: a row there costs its experts alone
let DFLASH_MAX_BLOCK = 32l   //! the widest block a pass runs; a round verifies the first MTP_MAX_ROWS - 1 of its drafts
let private DFLASH_FMTS = fixed_array(KqFmt.q8, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.nv4)   //! the plane formats the CPU arm serves

//! a weight plane in its own format: a Q8_0 plane at a byte offset into `blob`, a superblock plane at an element offset into
//! its format's `kq` planes; `scale` the factor its rows carry past the plane (an NVFP4 tensor's `.scale`), 0 = none.
//! An image plane's record, stored as its bytes: `pad_fmt` / `pad_tail` declare the alignment gaps, so no byte is left to what memory held
struct DflashW {
    fmt : KqFmt
    pad_fmt : uint8[7]
    off : int64
    scale : float
    pad_tail : uint8[4]
}

//! A drafter ring's reading of the file's layers under the knobs of its attach: `dense` the layers that attend their whole
//! context, `idx` a layer's place among the layers of its kind, `n_win` the windowed layers, `first` a new ring's dense slots
struct DflashRingLayout {
    dense : array<bool>
    idx : array<int64>
    n_win : int64
    first : int64
}

//! The drafter served from its home's image (`ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image`): the CPU and Metal lanes' GEMV
//! planes in `blob` (Q8_0 blocks verbatim) and `kq` (superblock planes in disk order, Metal's scale planes in the Metal form),
//! a discrete lane's in the device form (`dq` / `ds` its Q8_0, `kq` its superblock formats), the selector's codebooks in
//! `book_q` / `book_s` (the walk's form), the f32 norms and conv bases in `fblob`
struct DflashDrafter {
    ok : bool
    why : string
    dim : int64
    hidden : int64
    vocab : int64
    n_layers : int64
    n_heads : int64
    n_kv : int64
    hs : int64
    nblock : int64       //! the pass's rows: the anchor and nblock - 1 masks
    v2 : bool            //! a DFlash2 file: the dynamic convs and the selector; else a DFlash file, each draft its row's best id
    conv_k : int64
    conv_g : int64       //! channels a dynamic coefficient
    rank : int64
    topk : int64
    window : int64
    causal : bool             //! a block row attends no row past its own (the file's `attention.causal`); else the block attends both ways
    dense : array<bool>       //! a layer the file's sliding_window_pattern leaves unwindowed
    ring : DflashRingLayout   //! the attach's ring reading (`dflash_ring_layout`), outside the image
    lane : string             //! the image lane the planes are laid for
    float_fmt : KqFmt         //! the format a tensor the source stores as floats mints as on that lane (`dflash_float_fmt`)
    eps : float
    theta : float
    inv_freq : array<float>   //! [hs/2] the rope's inverse frequencies, YaRN's per-pair divisors folded in
    attn_scale : float        //! a score's scale: 1/sqrt(hs), under YaRN's squared magnitude where the file scales its rope
    mask_id : int64
    target_layers : array<int64>   //! trunk layers (0-based) whose OUTPUT rows the context reads, in fc's order
    blob : array<uint8>
    @safe_when_uninitialized kq : KqPlanes[KQ_FMT_COUNT]
    dq : array<uint8>   //! a discrete lane's Q8_0 GEMV planes in the device form: 32 quant bytes a block
    @exact_size ds : array<uint8>   //! ... and an f16 scale a block
    book_q : array<uint8>
    book_s : array<uint8>
    fblob : array<float>
    fc : DflashW
    sel_h : DflashW
    sel_prev : DflashW
    sel_next : DflashW
    hnorm_off : int64
    norm_off : int64
    wq : array<DflashW>
    wk : array<DflashW>
    wv : array<DflashW>
    wo : array<DflashW>
    w1 : array<DflashW>
    w3 : array<DflashW>
    w2 : array<DflashW>
    aconv_proj : array<DflashW>
    fconv_proj : array<DflashW>
    attn_norm_offs : array<int64>
    ffn_norm_offs : array<int64>
    qn_offs : array<int64>
    kn_offs : array<int64>
    aconv_base_offs : array<int64>   //! f32 [side][tap][dim]
    fconv_base_offs : array<int64>
    biased : bool                    //! the attention planes carry bias rows (a gpt-oss draft)
    bq_offs : array<int64>
    bk_offs : array<int64>
    bv_offs : array<int64>
    bo_offs : array<int64>
    image_map : void?
    image_bytes : uint64
}

let DFLASH_LANE_CPU = "dflash-cpu"
let DFLASH_LANE_METAL = "dflash-metal"
let DFLASH_LANE_VULKAN = "dflash-vulkan"
let DFLASH_LANE_CUDA = "dflash-cuda"

//! a lane whose GEMV planes are the discrete homes' device form
def dflash_lane_discrete(lane : string) : bool => lane == DFLASH_LANE_VULKAN || lane == DFLASH_LANE_CUDA

[init]
def private register_dflash_image_tags {
    for (lane in fixed_array(DFLASH_LANE_CPU, DFLASH_LANE_METAL, DFLASH_LANE_VULKAN, DFLASH_LANE_CUDA)) {
        register_image_family_tag(lane, true)   //! config-free: every lane's bytes follow the file and the lane alone
    }
}

//! every plane forgotten or freed, then the image backing released
def finalize(var dr : DflashDrafter) {
    apply(dr) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            release_plane(field)
        } static_elif (typeinfo is_dim(field)) {
            for (el in field) {
                release_plane(el.q)
                release_plane(el.s)
            }
        } static_elif (typeinfo is_struct(field)) {
            delete field
        }
    }
    if (dr.image_map != null) {
        image_backing_release(dr.image_map, dr.image_bytes)
        dr.image_map = null
        dr.image_bytes = 0ul
    }
}

//! the meta fields `serialize_image_meta` lists, and the four it skips: `kq` rides sections, `ring` is the attach's,
//! `image_map` / `image_bytes` the backing's
let private DFLASH_META_FIELDS = 30 + 4

def private serialize_image_meta(var arch : Archive; var dr : DflashDrafter) {
    verify(count_meta_fields(dr) == DFLASH_META_FIELDS)
    arch |> serialize_raw(dr.ok)
    arch |> serialize(dr.why)
    arch |> serialize_raw(dr.dim)
    arch |> serialize_raw(dr.hidden)
    arch |> serialize_raw(dr.vocab)
    arch |> serialize_raw(dr.n_layers)
    arch |> serialize_raw(dr.n_heads)
    arch |> serialize_raw(dr.n_kv)
    arch |> serialize_raw(dr.hs)
    arch |> serialize_raw(dr.nblock)
    arch |> serialize_raw(dr.v2)
    arch |> serialize_raw(dr.conv_k)
    arch |> serialize_raw(dr.conv_g)
    arch |> serialize_raw(dr.rank)
    arch |> serialize_raw(dr.topk)
    arch |> serialize_raw(dr.window)
    arch |> serialize_raw(dr.causal)
    arch |> serialize(dr.lane)
    arch |> serialize_raw(dr.float_fmt)
    arch |> serialize_raw(dr.eps)
    arch |> serialize_raw(dr.theta)
    arch |> serialize_raw(dr.attn_scale)
    arch |> serialize_raw(dr.mask_id)
    arch |> serialize_raw(dr.fc.fmt)
    arch |> serialize_raw(dr.fc.off)
    arch |> serialize_raw(dr.fc.scale)
    arch |> serialize_raw(dr.sel_h.fmt)
    arch |> serialize_raw(dr.sel_h.off)
    arch |> serialize_raw(dr.sel_h.scale)
    arch |> serialize_raw(dr.sel_prev.fmt)
    arch |> serialize_raw(dr.sel_prev.off)
    arch |> serialize_raw(dr.sel_prev.scale)
    arch |> serialize_raw(dr.sel_next.fmt)
    arch |> serialize_raw(dr.sel_next.off)
    arch |> serialize_raw(dr.sel_next.scale)
    arch |> serialize_raw(dr.hnorm_off)
    arch |> serialize_raw(dr.norm_off)
    arch |> serialize_raw(dr.biased)
}

[unused_argument(dr)]
def private image_post_load(var dr : DflashDrafter) {}

//! A session's drafter state: the context ring (a layer's K and V rows a slot, slot = position mod the layer's slots), the
//! positions it holds, and the target's captured layer outputs of the last forward's rows
struct private DflashSeq {
    ring_k : array<float>   //! the windowed layers' [window][n_kv * hs], then the dense layers' [dense_cap][n_kv * hs]
    ring_v : array<float>
    dense_cap : int64       //! the slots a dense layer holds: grown as the context does
    ctx : int64             //! positions 0 .. ctx-1 committed (the ring holds the last `window`)
    valid_lo : int64        //! the lowest position whose slot is valid (a gap in the commits moves it)
    caps : array<float>     //! [rows][ncap][dim]
    caps_rows : int64
    caps_pos0 : int64
}

var private g_dflash : DflashDrafter
var private g_dflash_on = false
var private g_dflash_hc = 0l     //! the attached trunk's hyper-connection stream count (0 = a single residual stream): the capture's mean
var private g_dflash_trace = false
var private g_dflash_walk_steps_on = false   //! a tape replay's greedy walks record their positions (`dflash_tape_replay`)
var private @scratch g_dflash_walk_steps : array<DflashWalkStep>
var private g_seqs : table<uint64; DflashSeq>

//! A device home's arm of the drafter, registered under the decode override's name: `lane` the image lane its planes are laid
//! for; `ready` binds the drafter's mapped planes for `t` ("" = ready, else why the home declines - the attach fails); `commit` writes the rows' context (`caps` [rows][slot][dim]) into the session's
//! device ring at `pos0 ..`; `pass` runs the block of `rows` (the anchor and the masks) at `pos` against the ring's positions
//! `lo .. lo + nctx - 1` (a dense layer's from `dlo`) and lands the first `nd` draft rows' logits ([nd][vocab]) and selector projections ([nd][rank]); `drop`
//! frees a session's ring; `detach` every plane. Where `selects` (a sampled round's drafts asked with `soft`), `select_pass` runs
//! the same pass with the selector on the device too: its `nd` picks landed into drafts[1 ..], or, where the round lets it hold,
//! left on the device as the verify's rows, the pass committed unwaited - `land` then waits it and lands the picks, its GPU
//! milliseconds back (negative = failed); at `temp` above 0 the picks are drawn off `rng` as `dflash_walk_sampled` draws them,
//! each position's candidates and q landed into `cids` / `qs` [nd][topk] - by `land` where the pass held. `may_hold` = the round
//! lands no selection (the greedy hold); `may_hold_ahead` = its verify reads no drafted id on the host before the join
struct DflashDeviceSeams {
    lane : string
    ready : function<(t : Model; dr : DflashDrafter) : string>
    commit : function<(dr : DflashDrafter; uid : uint64; caps : array<float>; rows, pos0 : int64) : bool>
    draft_pass : function<(t : Model; dr : DflashDrafter; uid : uint64; tok, pos, rows, nd, lo, nctx, dlo : int64; var logits : array<float>; var hsel : array<float>) : bool>
    selects : function<(soft : bool) : bool>
    select_pass : function<(t : Model; dr : DflashDrafter; uid : uint64; tok, pos, rows, nd, lo, nctx, dlo : int64; may_hold, may_hold_ahead : bool; temp : float;
                            var rng : int4&; var drafts : array<int64>; var cids : array<int64>; var qs : array<float>) : DflashSelect>
    land : function<(var drafts : array<int64>; nd : int64; var rng : int4&; var cids : array<int64>; var qs : array<float>) : double>
    drop : function<(uid : uint64) : void>
    detach : function<() : void>
    stats : function<() : DflashDeviceStats>              //! the arm's counters since the attach (unset: the home keeps none here)
    //! the last landed pass's candidate lists of `nd` draft rows from row `at`: [nd][k] ids (-1 an empty slot) and logits
    cands : function<(nd, at, k : int64; var cids : array<int64>; var cvals : array<float>) : bool>
    select_conf : bool = false                            //! a landed greedy `select_pass` leaves each pick's confidence in qs[0 .. nd) (`dflash_pick_conf`'s value)
    //! a held greedy pass applies the round's cut on the device - its verify's live rows (`depth_cut` hands it the cut ahead of
    //! `select_pass`) - so a cut round holds its pass like any other
    select_depth : bool = false
    depth_cut : function<(cut : float) : void>
    //! the rows a tile of the home's verify holds, where its dense products run their rows a tile at a time: a default round's
    //! anchor and drafts fill one, since a row past it runs every product a second tile over the same weights (0 = no tile)
    verify_tile : int64 = 0l
}

//! a device arm's counters since the drafter attached: its passes and context commits with their wall, the passes whose top-k
//! ran on the device and whose selector walk did
struct DflashDeviceStats {
    passes : int64
    commits : int64
    pass_us : int64
    commit_us : int64
    selected : int64
    walked : int64
    grows : int64   //! the times a session's ring grew its dense layers
    soft : int64    //! the passes whose walk drew a sampled round's drafts on the device
}

//! how a device pass with the selector on the device ended
enum DflashSelect {
    failed
    landed   //! the picks are in the drafts
    held     //! the picks are the verify's rows on the device, `land` lands them
}
var private g_dflash_dev : table<string; DflashDeviceSeams>
var private g_dflash_dev_on = false   //! the attached drafter's ring and pass are the active home's
var private g_dflash_dense_knob = -1   //! 1 / 0: pinned by `set_dflash_dense`; -1: the default - dense on a device arm, windowed on the CPU arm
var private g_dflash_dense_reserve = 0l   //! the slots a new ring's dense layers hold; under the window, the window
var private g_dflash_land_nd = 0l       //! the last draft's picks the round's land still owes the record
var private g_dflash_land_rows = 0l
var private g_dflash_held = false       //! ... left on the device as the verify's rows
var private g_dflash_held_soft = false  //! ... drawn: their candidates and q land with them
var private g_dflash_record = false
var private g_dflash_recorded : array<int64>
var private g_dflash_prompt_sums : array<float>
var private g_dflash_draft_temp = -1.0   //! a rejection-sampling round's drafter temperature; negative = the stream's sampler temperature, 0 = the greedy walk, its drafts a point-mass q
var private g_dflash_point_q = false    //! the round in flight records its greedy drafts as point masses at the land

//! a home's joint select: every stream's pass and select in one submission, stream b's `nd` picks into picks[b * nd ..]
typedef DflashJointSelect = function<(t : Model; dr : DflashDrafter; uids : array<uint64>; toks, pos, lo, nctx, dlo : array<int64>; rows, nd : int64; var picks : array<int64>) : bool>
var private g_dflash_joint : DflashJointSelect
var private g_dflash_joint_on = false
var private @scratch g_jt_uids : array<uint64>
var private @scratch g_jt_toks : array<int64>
var private @scratch g_jt_lo : array<int64>
var private @scratch g_jt_nctx : array<int64>
var private @scratch g_jt_dlo : array<int64>
var private @scratch g_jt_picks : array<int64>

def register_dflash_joint(fn : DflashJointSelect) {
    g_dflash_joint = fn
    g_dflash_joint_on = true
}

//! the attached drafter's context for `s` ends at `pos`: a block drafts from there
def dflash_ctx_reaches(s : Session; pos : int64) : bool {
    let q = seq_of(s)
    return q != null && q.ctx == pos
}

//! Every session's block drafted in one device submission from its anchor (`mtp_vbatch[0]`) at pos[i]: the greedy picks into
//! each `mtp_vbatch[1 .. nd]`. False where the device arm has no joint select, a session samples its drafts, a context does not
//! reach its position, or the submission fails - the caller drafts a stream at a time
def dflash_draft_joint(t : Model; var sessions : array<Session?>; pos : array<int64>; nd : int64) : bool {
    let dr & = g_dflash
    let ns = long_length(sessions)
    return false if (!g_dflash_dev_on || !g_dflash_joint_on || nd < 1l || nd >= dr.nblock)
    g_jt_uids |> resize(ns)
    g_jt_toks |> resize(ns)
    g_jt_lo |> resize(ns)
    g_jt_nctx |> resize(ns)
    g_jt_dlo |> resize(ns)
    for (i in range64(ns)) {
        let q = seq_of(*sessions[i])
        return false if (q == null || q.ctx != pos[i] || mtp_drafts_sampled(*sessions[i]))
        let span = ring_span(*q, pos[i], dr.nblock, dr.window)
        g_jt_uids[i] = sessions[i].uid
        g_jt_toks[i] = sessions[i].mtp_vbatch[0]
        g_jt_lo[i] = span.lo
        g_jt_nctx[i] = span.nctx
        g_jt_dlo[i] = q.valid_lo
    }
    g_dflash_land_nd = 0l
    g_dflash_held = false
    delete g_dflash_land_cids
    delete g_dflash_land_cvals
    return false if (!invoke(g_dflash_joint, t, dr, g_jt_uids, g_jt_toks, pos, g_jt_lo, g_jt_nctx, g_jt_dlo, dr.nblock, nd, g_jt_picks))
    for (i in range64(ns)) {
        var s & = unsafe(*sessions[i])
        for (r in range64(nd)) {
            s.mtp_vbatch[r + 1l] = g_jt_picks[i * nd + r]
        }
        if (g_dflash_record) {
            g_dflash_recorded |> reserve(long_length(g_dflash_recorded) + nd)
            for (r in range64(nd)) {
                g_dflash_recorded |> push(s.mtp_vbatch[r + 1l])
            }
        }
        if (g_dflash_taping) {
            tape_drafts(s, g_jt_toks[i], pos[i], nd, nd, i * nd)
        }
    }
    return true
}

def register_dflash_device(name : string; var seams : DflashDeviceSeams) {
    g_dflash_dev[name] <- seams
}

//! true = a layer the file leaves unwindowed attends its whole context; false = every layer rings at the window. Unset, the
//! reading follows the arm: dense where a device arm serves the pass, windowed on the CPU arm. Set ahead of the attach: the
//! ring's layout follows it
def set_dflash_dense(on : bool) {
    g_dflash_dense_knob = on ? 1 : 0
    to_log(LOG_INFO, "dasLLAMA: set_dflash_dense({on}) - the block drafter's unwindowed layers {on ? "attend their whole context" : "ring at the window"} on every arm (reset_dflash_dense puts the default back: dense on a device arm, windowed on the CPU arm)\n")
}

//! the dense reading back to its default (`set_dflash_dense`)
def reset_dflash_dense {
    g_dflash_dense_knob = -1
}

//! what `set_dflash_dense` or `reset_dflash_dense` last wrote: 1 dense, 0 windowed, -1 the default
def dflash_dense_knob() : int => g_dflash_dense_knob

//! `dflash_dense_knob`'s earlier answer written back
def restore_dflash_dense(knob : int) {
    g_dflash_dense_knob = knob
}

//! whether the file's unwindowed layers are dense, the pass on a device arm or on the CPU's
def private dflash_dense_reading(device : bool) : bool => g_dflash_dense_knob > 0 || (g_dflash_dense_knob < 0 && device)

//! the slots a session's dense layers start with (0 = the window, grown as the context does): a ring made as wide as its
//! context never grows. Set ahead of the attach: the arms size their planes to it
def set_dflash_dense_reserve(slots : int64) {
    g_dflash_dense_reserve = slots
}

//! what `set_dflash_dense_reserve` last wrote
def dflash_dense_reserve() : int64 => g_dflash_dense_reserve

def dflash_on_device() : bool => g_dflash_dev_on

//! the attached device arm's counters (zeros with the pass on the CPU, or on a home that keeps none behind the seam)
def dflash_device_stats() : DflashDeviceStats {
    return DflashDeviceStats() if (!g_dflash_dev_on || dev_seams().stats == null)
    return invoke(dev_seams().stats)
}

var private g_dflash_dev_topk = true
var private g_dflash_dev_walk = true

//! Test A/B seat of the discrete homes' arms: the selector's top-k on the device (`topk`, the default) or the pass's logits
//! landed whole for the host's; its walk on the device where the codebooks let it (`walk`, the default) or on the host over
//! the landed lists
def set_dflash_device_selector(topk, walk : bool) {
    g_dflash_dev_topk = topk
    g_dflash_dev_walk = walk
}

//! a discrete arm selects a greedy round's drafts where its selector is `ready`, a sampled round's where its walk draws them
//! on the device too (`soft_ready`); else the round takes the landed logits
def dflash_device_selects(soft, soft_ready, ready : bool) : bool => (!soft || soft_ready) && g_dflash_dev_topk && ready

//! a discrete arm's selector walk runs on the device
def dflash_device_walk_on : bool => g_dflash_dev_walk

//! the two knobs `set_dflash_device_selector` last wrote
def dflash_device_selector() : tuple<topk : bool; walk : bool> => (topk = g_dflash_dev_topk, walk = g_dflash_dev_walk)

//! the `land` seam of an arm whose select pass never holds: nothing to land
[unused_argument(drafts, nd, rng, cids, qs)]
def dflash_land_none(var drafts : array<int64>; nd : int64; var rng : int4&; var cids : array<int64>; var qs : array<float>) : double => -1.0lf

//! a discrete arm has no room for a session's context ring of `bytes` a plane: said at an attach's first such session
[cold_path]
def dflash_ring_room_say(home : string; bytes : int64) {
    to_log(LOG_WARNING, "dasLLAMA {home} dflash: the card has no room for a session's context ring ({bytes >> 20l} MiB a plane, K and V) - that session's rounds step plain\n")
}

let DFLASH_DEVICE_ROWS = 16l    //! the rows a discrete arm's activation planes hold: a block's rows, a commit's chunk

let DFLASH_SITE_FC = 0          //! a device arm's GEMV sites in order: the capture projection, the selector's projection,
let DFLASH_SITE_SELH = 1        //! then a layer's nine from `DFLASH_SITE_L0`
let DFLASH_SITE_L0 = 2
let DFLASH_SITES_LAYER = 9      //! a layer's sites: aconv_proj, wq, wk, wv, wo, fconv_proj, w1, w3, w2

//! layer `l`'s site `k` of a device arm's GEMV sites
def dflash_site(l : int64; k : int) : int => DFLASH_SITE_L0 + int(l) * DFLASH_SITES_LAYER + k

//! a device arm's GEMV site: the plane as the drafter holds it and its shape; `on` false = the file has no such tensor (a
//! DFlash file has no convs and no selector)
struct DflashSitePlane {
    w : DflashW
    n : int64
    d : int64
    on : bool
}

//! the dynamic conv's projection width (0 on a file with no convs)
def dflash_projw(dr : DflashDrafter) : int64 => dr.v2 ? 2l * dr.conv_k * (dr.dim / dr.conv_g) : 0l

//! the drafter's planes in site order (`DFLASH_SITE_*`)
def dflash_device_sites(dr : DflashDrafter; var sites : array<DflashSitePlane>) {
    let d = dr.dim
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let ncap = long_length(dr.target_layers)
    let projw = dflash_projw(dr)
    sites |> reserve(long_length(sites) + 2l + dr.n_layers * int64(DFLASH_SITES_LAYER))
    sites |> push(DflashSitePlane(w = dr.fc, n = ncap * d, d = d, on = true))
    sites |> push(DflashSitePlane(w = dr.sel_h, n = d, d = dr.rank, on = dr.v2))
    for (l in range64(dr.n_layers)) {
        sites |> push(dr.v2 ? DflashSitePlane(w = dr.aconv_proj[l], n = d, d = projw, on = true) : DflashSitePlane())
        sites |> push(DflashSitePlane(w = dr.wq[l], n = d, d = qd, on = true))
        sites |> push(DflashSitePlane(w = dr.wk[l], n = d, d = kvd, on = true))
        sites |> push(DflashSitePlane(w = dr.wv[l], n = d, d = kvd, on = true))
        sites |> push(DflashSitePlane(w = dr.wo[l], n = qd, d = d, on = true))
        sites |> push(dr.v2 ? DflashSitePlane(w = dr.fconv_proj[l], n = d, d = projw, on = true) : DflashSitePlane())
        sites |> push(DflashSitePlane(w = dr.w1[l], n = d, d = dr.hidden, on = true))
        sites |> push(DflashSitePlane(w = dr.w3[l], n = d, d = dr.hidden, on = true))
        sites |> push(DflashSitePlane(w = dr.w2[l], n = dr.hidden, d = d, on = true))
    }
}

//! why a discrete device arm cannot take the drafter's shape ("" = it can): its row kernels stage a head of `hs_max` and
//! `keys_max` keys, its planes hold `rows` rows
def dflash_device_shape_why(dr : DflashDrafter; hs_max, keys_max, rows : int64) : string {
    return "the drafter's attention planes carry bias rows" if (dr.biased)
    return "a head of {dr.hs} is past the row kernels' {hs_max}" if (dr.hs > hs_max || dr.hs % 2l != 0l)
    return "a window of {dr.window} and a block of {dr.nblock} pass the attention's {keys_max} staged keys" if (dr.window + dr.nblock > keys_max)
    return "a block of {dr.nblock} rows passes the planes' {rows}" if (dr.nblock > rows)
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    if (dr.dim % Q8_BLOCK_ELEMS != 0l || qd % Q8_BLOCK_ELEMS != 0l || dr.hidden % Q8_BLOCK_ELEMS != 0l || kvd % Q8_BLOCK_ELEMS != 0l) {
        return "a row width off the Q8_0 block"
    }
    return ""
}

//! a landed id word as the host reads it: a slot no id filled (all ones) is -1
def dflash_slot_id(w : uint) : int64 => w == 0xFFFFFFFFu ? -1l : int64(w)

//! a discrete home's greedy walk's confidences out of the landing at `land`, a pick's after the `nd + 1` picks (`select_conf`)
def dflash_land_conf(land : void?; nd : int64; var qs : array<float>) {
    qs |> resize(nd)
    unsafe {
        let cw = reinterpret<float?>(land)
        for (r in range64(nd)) {
            qs[r] = cw[nd + 1l + r]
        }
    }
}

//! a discrete home's sampled walk landing at `land` (its host view of the landing buffer), read behind the `nd + 1` picks: every
//! position's `k` candidates into cids[r * k ..] (an empty slot as -1), their q into qs[r * k ..], and the LCG state the walk
//! stepped back into `rng`
def dflash_land_soft(land : void?; nd, k : int64; var rng : int4&; var cids : array<int64>; var qs : array<float>) {
    cids |> reserve_resize(nd * k)
    qs |> reserve_resize(nd * k)
    unsafe {
        let host = reinterpret<uint8?>(land) + (nd + 1l) * 4l
        let cp = reinterpret<uint const?>(host)
        for (i in range64(nd * k)) {
            cids[i] = dflash_slot_id(cp[i])
        }
        memcpy(addr<void?>(qs[0]), reinterpret<void?>(host + nd * k * 4l), nd * k * 4l)
        rng.x = *reinterpret<int const?>(host + 2l * nd * k * 4l)
    }
}

//! a pass's candidate lists as the round's drafts in drafts[1 ..]: the selector's walk over them, or - a file with no
//! selector - each position's first candidate
def dflash_drafts_of_lists(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; var drafts : array<int64>) {
    if (dr.v2) {
        dflash_walk(dr, tok, nd, cids, cvals, hsel, drafts)
    } else {
        for (r in range64(nd)) {
            drafts[r + 1l] = cids[r * dr.topk]
        }
    }
}

//! ... off a device landing: `nd` lists of `topk` id words (an empty slot all ones), their logits, and the selector rows
//! ([nd][rank]; unread on a file with no selector)
def dflash_drafts_of_landing(dr : DflashDrafter; tok, nd : int64; idw : uint const?; vals, hrows : float const?; var drafts : array<int64>) {
    let k = dr.topk
    let rank = dr.v2 ? dr.rank : 0l
    var inscope ids64 : array<int64>
    var inscope cvals, hsel : array<float>
    ids64 |> reserve_resize(nd * k)
    cvals |> reserve_resize(nd * k)
    hsel |> reserve_resize(max(nd * rank, 1l))
    unsafe {
        for (i in range64(nd * k)) {
            ids64[i] = dflash_slot_id(idw[i])
        }
        memcpy(addr<void?>(cvals[0]), reinterpret<void const?>(vals), nd * k * 4l)
        if (rank > 0l) {
            memcpy(addr<void?>(hsel[0]), reinterpret<void const?>(hrows), nd * rank * 4l)
        }
    }
    dflash_drafts_of_lists(dr, tok, nd, ids64, cvals, hsel, drafts)
}

//! a discrete home's pass submitted unwaited, its drafts the verify's rows: how many, off which anchor, whether the device
//! walked them, and whether the verify seat has landed them
struct DflashHeldPass {
    nd : int64
    tok : int64
    walked : bool
    landed : bool
}

//! a pass's landing at `host` as the round's drafts in drafts[1 ..]: the walk's picks (a word a pick past the anchor's), or
//! the lists through the host's walk
def dflash_landed_drafts(dr : DflashDrafter; tok, nd : int64; walked : bool; host : void?; var drafts : array<int64>) {
    unsafe {
        if (walked) {
            let idw = reinterpret<uint?>(host)
            for (r in range64(nd)) {
                drafts[r + 1l] = dflash_slot_id(idw[r + 1l])
            }
        } else {
            let lists = nd * dr.topk * 4l
            let bytes = reinterpret<uint8?>(host)
            dflash_drafts_of_landing(dr, tok, nd, reinterpret<uint const?>(bytes), reinterpret<float const?>(bytes + lists),
                reinterpret<float const?>(bytes + 2l * lists), drafts)
        }
    }
}

//! a home's `RdecHeldDraftsFn` over its held pass: the drafts off the landing at `host` once the verify's wait returned; false
//! where `nd` is not the held pass's, the pass landed already, or the home holds none (`dr` null)
def dflash_held_drafts(var held : DflashHeldPass&; dr : DflashDrafter const?; host : void?; var drafts : array<int64>; nd : int64) : bool {
    return false if (held.nd != nd || held.landed || dr == null)
    dflash_landed_drafts(*dr, held.tok, nd, held.walked, host, drafts)
    held.landed = true
    return true
}

//! a home's `land` seam over its held pass: where no verify came for the drafts the home's queue is waited (`wait`, false = the
//! wait failed) and they land here; the pass is then let go. Returns the pass's GPU milliseconds - not told apart from the
//! verify's on a discrete home, so 0 - or a negative for a pass that is not the held one or a wait that failed
def dflash_held_land(var held : DflashHeldPass&; dr : DflashDrafter const?; host : void?; var drafts : array<int64>; nd : int64;
                     wait : block<() : bool>) : double {
    return -1.0lf if (held.nd != nd || dr == null)
    if (!held.landed) {
        return -1.0lf if (!invoke(wait))
        dflash_landed_drafts(*dr, held.tok, nd, held.walked, host, drafts)
    }
    held = DflashHeldPass()
    return 0.0lf
}

var private g_dflash_home = ""   //! the home whose seams the attach found ready; the override may move after it
var private g_dflash_release_listening = false

//! the attached home's seams; valid while `g_dflash_dev_on` (the key exists: the attach checked it)
def private dev_seams() : DflashDeviceSeams? {
    unsafe {
        return addr(g_dflash_dev[g_dflash_home])
    }
}

//! print every commit's last row as a sum of magnitudes a captured layer (the two routes' captures compared by eye)
def set_dflash_trace(on : bool) {
    g_dflash_trace = on
}

def dflash_trace_on() : bool => g_dflash_trace

//! keep every round's drafts, in order, from now on (`on`), the record cleared either way
def set_dflash_record(on : bool) {
    g_dflash_record = on
    g_dflash_recorded |> clear()
}

//! the knob `set_dflash_record` last wrote
def dflash_record_on() : bool => g_dflash_record

//! the drafts every round drafted since `set_dflash_record(true)`, in order
def dflash_recorded_drafts : array<int64> => clone_to_move(g_dflash_recorded)

//! One drafter call a taped walk made: a commit of `rows` captured rows at `pos` (`caps` their [rows][slot][dim] image), or
//! a block drafted from the anchor `tok` at `pos` asking `k` (`draft`, `drafts` the ids it landed, `cids` / `cvals` the
//! trunk classifier's [drafts][topk] candidate lists its selector read - empty where the arm landed none)
struct DflashTapeCall {
    draft : bool
    tok : int64
    pos : int64
    rows : int64
    k : int64
    caps : array<float>
    drafts : array<int64>
    cids : array<int64>
    cvals : array<float>
}

var private g_dflash_taping = false
var private g_dflash_tape : array<DflashTapeCall>
var private g_dflash_land_tok = 0l
var private g_dflash_land_pos = 0l
var private g_dflash_land_k = 0l
var private g_dflash_land_cids : array<int64>   //! under the tape, a host-selected block's candidate lists
var private g_dflash_land_cvals : array<float>

//! keep every commit's captures and every block's drafts, in order, from now on (`on`), the tape cleared either way
def set_dflash_tape(on : bool) {
    g_dflash_taping = on
    delete g_dflash_tape
}

//! the calls taped since `set_dflash_tape(true)`, in order
def dflash_taped : array<DflashTapeCall> => clone_to_move(g_dflash_tape)

//! a landed block onto the tape, its candidate lists the host's selection read, else the device's from draft row `at`
def private tape_drafts(s : Session; tok, pos, k, nd, at : int64) {
    var inscope cids <- g_dflash_land_cids
    var inscope cvals <- g_dflash_land_cvals
    if (empty(cids) && g_dflash_dev_on && dev_seams().cands != null) {
        if (!invoke(dev_seams().cands, nd, at, g_dflash.topk, cids, cvals)) {
            delete cids
            delete cvals
        }
    }
    g_dflash_tape |> emplace(DflashTapeCall(draft = true, tok = tok, pos = pos, k = k,
        drafts <- [for (r in range64(nd)); s.mtp_vbatch[r + 1l]], cids <- cids, cvals <- cvals))
}

//! A greedy walk position of a replayed block: the pick, the runner-up's id (-1 with one slot) and the pick's score and its
//! lead over the runner-up's
struct DflashWalkStep {
    pick : int64
    runner : int64
    score : float
    margin : float
}

//! A tape's replay: one array a taped block of its drafts, and of the selector's greedy walk positions behind them (empty
//! for a file with no selector)
struct DflashTapeReplay {
    drafts : array<array<int64>>
    walks : array<array<DflashWalkStep>>
}

//! The drafts of the attached drafter's arm over `tape` on the session `s`, the tape knob off: each commit's captures into
//! the context, each block drafted from its anchor - its selector over the block's taped candidate lists where it carries
//! them, else over the trunk's classifier - and landed; one array a taped block, empty where the context does not reach
def dflash_tape_replay(t : Model; var s : Session; tape : array<DflashTapeCall>) : DflashTapeReplay {
    verify(!g_dflash_taping, "dasLLAMA: a tape replays with the tape knob off")
    let rows = g_dflash.nblock * t.config.dim   //! the classifier's batch scratch a walk's prefill would have sized
    s.xqb |> grow_resize(rows)
    s.xsb |> grow_resize(rows / 32l)
    s.xbsb |> grow_resize(rows / 16l)
    var out : DflashTapeReplay
    g_dflash_walk_steps_on = true
    for (c in tape) {
        if (c.draft) {
            if (long_length(s.mtp_vbatch) < c.k + 1l) {
                s.mtp_vbatch |> reserve_resize(c.k + 1l)
            }
            g_dflash_walk_steps |> clear()
            let nd = dflash_block_draft_given(t, s, c.tok, c.pos, c.k, true, c.cids, c.cvals)
            dflash_land(s)
            out.drafts |> emplace([for (r in range64(nd)); s.mtp_vbatch[r + 1l]])
            out.walks |> emplace(clone_to_move(g_dflash_walk_steps))
        } else {
            dflash_capture_rows(s, c.caps, c.rows, c.pos)
            dflash_commit(s, c.pos, c.rows)
        }
    }
    g_dflash_walk_steps_on = false
    g_dflash_walk_steps |> clear()
    return <- out
}

//! Under `set_dflash_record`, the last commit from position 0: its last row's captured layer outputs, a sum of magnitudes a
//! captured layer - what the prompt's forward handed the drafter
def dflash_recorded_prompt_sums : array<float> => clone_to_move(g_dflash_prompt_sums)

//! The drafter's own temperature under a rejection-sampling round (`MtpAccept.rejection` on a sampled stream): above 0 each
//! position's draft is drawn from the softmax of its top-k selector scores at it, on the device selector where it serves, else on
//! the host; 0 keeps the greedy walk; negative (default) takes the stream's own temperature
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts")]
def set_dflash_draft_temp(temp : float) {
    g_dflash_draft_temp = temp
    to_log(LOG_INFO, "dasLLAMA: set_dflash_draft_temp({temp}) - a rejection-sampling round's block drafts {temp < 0.0 ? "draw each position from its candidates' softmax at the stream's own temperature (greedy under an argmax sampler)" : temp > 0.0 ? "draw each position from its candidates' softmax, on the device selector where it serves" : "walk greedy, each a point-mass q"}\n")
}

def get_dflash_draft_temp() : float => g_dflash_draft_temp

var private g_dflash_confidence = max(g_env_engine.dflash_confidence, 0.0)
var private g_dflash_confidence_set = g_env_engine.dflash_confidence != 0.0   //! a cut the environment or a caller set stands; unset, a trunk runs its own default

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-confidence-cut")]
def set_dflash_confidence(cut : float) {
    g_dflash_confidence = max(cut, 0.0)
    g_dflash_confidence_set = true
    dflash_drafts_refresh()
    to_log(LOG_INFO, "dasLLAMA: set_block_drafter_confidence({cut}) - a greedy block round {cut > 0.0 ? "keeps its drafts while their confidences' product stays at or above it" : "keeps every draft"}\n")
}

def get_dflash_confidence() : float => g_dflash_confidence

//! the cut back to the environment's ask: where that names none, a trunk runs its own default again
def unset_dflash_confidence() {
    g_dflash_confidence = max(g_env_engine.dflash_confidence, 0.0)
    g_dflash_confidence_set = g_env_engine.dflash_confidence != 0.0
    dflash_drafts_refresh()
}

var private g_dflash_routed = false   //! the attached drafter's trunk routes experts: its rounds take the routed cap
var private g_dflash_trunk_cut = 0.0   //! the attached trunk's own cut (`dflash_trunk_cut`), read at the attach

//! whether the cut that runs ends the attached drafter's rounds in place of the routed cap: one a caller or the environment
//! set, or the trunk's own on a discrete home
def private dflash_cut_ends() : bool {
    return g_dflash_confidence > 0.0 if (g_dflash_confidence_set)
    return g_dflash_trunk_cut > 0.0 && (g_dflash_home == "vulkan" || g_dflash_home == "cuda")
}

//! the attached drafter's drafts a round under the cut as it now stands
def private dflash_drafts_refresh() {
    if (g_dflash_on) {
        mtp_block_drafts_set(dflash_default_drafts(g_dflash_routed, g_dflash, dflash_cut_ends()))
    }
}

//! whether the environment or a caller set the cut
def dflash_confidence_set() : bool => g_dflash_confidence_set

[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-confidence-cut")]
def dflash_round_cut(t : Model) : float {
    return g_dflash_confidence if (g_dflash_confidence_set)
    //! a seat that applies the cut on the device runs it over every routed trunk: a verify row pays its own experts
    return DFLASH_DEPTH_CUT if (dflash_device_depth() && t.config.n_expert > 0l)
    return dflash_trunk_cut(t.config.n_expert > 0l, hc_routed_trunk(t), g_dflash_dev_on ? g_dflash_home : "", !g_dflash_dev_on || dev_seams().select_conf)
}

//! a trunk's own confidence cut where none is set: `DFLASH_ROUTED_CUT` or 0. Non-private: the drafter's tests hold it
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-confidence-cut")]
def dflash_trunk_cut(routed, hc_routed : bool; home : string; lands : bool) : float
    => lands && (hc_routed || (routed && (home == "vulkan" || home == "cuda"))) ? DFLASH_ROUTED_CUT : 0.0

//! the attached device seat applies a round's cut on the device (`DflashDeviceSeams.select_depth`)
def dflash_device_depth() : bool => g_dflash_dev_on && dev_seams().select_depth

//! the rows a tile of the attached home's verify holds (`DflashDeviceSeams.verify_tile`), 0 where it has none
def dflash_verify_tile() : int64 => g_dflash_dev_on ? dev_seams().verify_tile : 0l

//! a pick's confidence: its share of the softmax over its position's `n` scored slots (an empty slot adds nothing)
def dflash_pick_conf(scores : array<float>; n, pick : int64) : float {
    var z = 0.0
    for (j in range64(n)) {
        z += exp(max(scores[j] - scores[pick], -80.0))
    }
    return z > 0.0 ? 1.0 / z : 0.0
}

def dflash_conf_keep(conf : array<float>; nd : int64; cut : float) : int64 {
    var keep = 0l
    var p = 1.0
    while (keep < nd) {
        p *= conf[keep]
        break if (p < cut)
        keep++
    }
    return keep
}

//! the load refused; the first reason stands, since the planes after a refused one are still planned
def private refuse(var dr : DflashDrafter; why : string) : bool {
    if (dr.ok) {
        dr.ok = false
        dr.why = why
    }
    return false
}

//! the index in `DFLASH_FMTS` of the format disk type `gt` serves as (-1 = none): its own member's, a float type's Q8_0
def private dflash_fmt_index(gt : int) : int {
    let served = ggml_float_type(gt) ? GGML_TYPE_Q8_0 : gt
    for (f, i in DFLASH_FMTS, count()) {
        return i if (kq_ggml_type(f) == served)
    }
    return -1
}

//! the format a tensor the source stores as floats mints as on `lane`: Q4_K on the Metal lane, whose drafter kernels read K4
//! planes, Q8_0 on every other
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image")]
def dflash_float_fmt(lane : string) : KqFmt => lane == DFLASH_LANE_METAL ? KqFmt.k4 : KqFmt.q8

//! tensor `name`'s `n` floats encoded as whole superblocks of `fmt` into the planes `q` and `s`, which hold them from element
//! `eloff`
[mint_only(description = "this converts a drafter tensor a file stores as floats into K-quant superblocks")]
def private dflash_kq_quantize(m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; n : int64; var q : array<uint8>;
                               var s : array<uint8>; eloff : int64) {
    var @exact_size vals : array<float>
    vals |> reserve(n)
    vals |> resize_no_init(n)
    gguf_read_tensor_f32(m, bytes, name, vals, 0l, n)
    quantize_kq_plane(fmt, vals, n, q, s, eloff)
    delete vals
}

//! tensor `name`'s floats quantized a block of 32 into `quants` and `scales`: the scale the block's largest magnitude over 127,
//! each quant the value over that scale, rounded
[mint_only(description = "this converts a drafter tensor a file stores as floats into Q8_0 quants and their scales")]
def private dflash_q8_quantize(m : GGUFMeta; bytes : array<uint8> | #; name : string; @exact_size var quants : array<int8>;
                               @exact_size var scales : array<float>) {
    let n = m.tensors[gguf_find_tensor(m, name)].n_elem
    var @exact_size vals : array<float>
    vals |> reserve_resize(n)
    quants |> reserve_resize(n)
    scales |> reserve_resize(n / Q8_BLOCK_ELEMS)
    gguf_read_tensor_f32(m, bytes, name, vals, 0l, n)
    quantize_q8_0_into(vals, n, quants, scales, 0l, 0l)
    delete vals
}

//! tensor `name`'s Q8_0 blocks into `raw`: the file's own where it stores them, else its floats quantized
//! (`dflash_q8_quantize`), each block's scale stored as a half ahead of its 32 quants
[mint_only(root = true, description = "this mints a drafter tensor a file stores as floats into Q8_0 blocks")]
def private dflash_q8_blocks(m : GGUFMeta; bytes : array<uint8> | #; name : string; var raw : array<uint8>) {
    let ti = gguf_find_tensor(m, name)
    if (!ggml_float_type(m.tensors[ti].ggml_type)) {
        gguf_read_tensor_raw(m, bytes, name, raw)
        return
    }
    let n = m.tensors[ti].n_elem
    var @exact_size quants : array<int8>
    var @exact_size scales : array<float>
    dflash_q8_quantize(m, bytes, name, quants, scales)
    raw |> reserve_resize(n / Q8_BLOCK_ELEMS * Q8_BLOCK_BYTES)
    unsafe {
        var dst = addr(raw[0])
        let qp = addr<uint8 const?>(quants[0])
        for (b in range64(n / Q8_BLOCK_ELEMS)) {
            let half = uint(f32_to_f16(scales[b]))
            dst[b * Q8_BLOCK_BYTES] = uint8(half & 0xffu)
            dst[b * Q8_BLOCK_BYTES + 1l] = uint8(half >> 8u)
            memcpy(dst + b * Q8_BLOCK_BYTES + 2l, qp + b * Q8_BLOCK_ELEMS, Q8_BLOCK_ELEMS)
        }
    }
    delete quants
    delete scales
}

//! why site `name` of disk type `gt` is refused: the type, the `KqFmt` member it is where one is, the formats the drafter serves
def private dflash_fmt_refusal(name : string; gt : int) : string {
    var member = ""
    for (f in type<KqFmt>) {
        if (kq_ggml_type(f) == gt) {
            member = " ({f})"
            break
        }
    }
    let served <- [for (f in DFLASH_FMTS); ggml_type_name(kq_ggml_type(f))]
    return "'{name}' is {ggml_type_name(gt)}{member}, the drafter serves its planes in {join(served, ", ")} alone"
}

//! a superblock index rounded up to even: a split scale plane's d row (two bytes a superblock) binds four-aligned there
def private even_sb(sb : int64) : int64 => (sb + 1l) & ~1l

//! the kq planes reserved for every K-quant tensor the file carries, so the planes' appends never move them
def private reserve_kq_planes(var dr : DflashDrafter; m : GGUFMeta) {
    var sbs : int64[KQ_FMT_COUNT]
    for (ti in m.tensors) {
        let fi = dflash_fmt_index(ti.ggml_type)
        continue if (fi < 0 || !kq_sb(DFLASH_FMTS[fi]))
        let f = DFLASH_FMTS[fi]
        sbs[int(f)] = even_sb(sbs[int(f)]) + ti.n_elem / kq_elems(f)
    }
    for (f in DFLASH_FMTS) {
        continue if (!kq_sb(f) || sbs[int(f)] == 0l)
        dr.kq[int(f)].q |> reserve(sbs[int(f)] * kq_qsb(f))
        dr.kq[int(f)].s |> reserve(sbs[int(f)] * kq_ssb(f))
    }
}

//! the Metal lane's sizing pass: `on` while `plan_planes` counts, no weight plane read; `sbs` each superblock format's
//! plane total in plan order (the even-superblock starts make it order-dependent)
struct private DflashSizing {
    on : bool
    sbs : int64[KQ_FMT_COUNT]
}

//! the superblock totals of the drafter's planes as `plan_planes` lays them, counted over a probe drafter; a refusal
//! counts the sites before it, the ones the real pass writes before it refuses at the same site
def private dflash_sizing(m : GGUFMeta; bytes : array<uint8> | #; lane : string) : DflashSizing {
    var sz = DflashSizing(on = true)
    var probe <- DflashDrafter(ok = true, lane = lane, float_fmt = dflash_float_fmt(lane))
    if (read_meta(probe, m, bytes)) {
        plan_planes(probe, sz, m, bytes)
    }
    delete probe
    sz.on = false
    return sz
}

//! the Metal lane's kq planes for the totals `sz` counted: each quant plane reserved whole, each moving scale plane at its
//! Metal form's bytes (zeros: a gap superblock's form is zeros), a kept one reserved at the engine stride
def private size_metal_kq_planes(var dr : DflashDrafter; sz : DflashSizing) {
    for (f in DFLASH_FMTS) {
        let nsb = sz.sbs[int(f)]
        continue if (!kq_sb(f) || nsb == 0l)
        dr.kq[int(f)].q |> reserve(nsb * kq_qsb(f))
        if (metal_kq_scale_form_of(f) == KqScaleForm.kept) {
            dr.kq[int(f)].s |> reserve(nsb * kq_ssb(f))
        } else {
            dr.kq[int(f)].s |> reserve_resize(metal_kq_scale_form_bytes(f, nsb * kq_ssb(f)))
        }
    }
}

//! tensor `name`'s `n` elements transcoded into the format's planes at an even superblock; its element offset back. On
//! the Metal lane (`metal`) a moving scale plane, sized whole by `size_metal_kq_planes`, takes the tensor's rows in its
//! Metal form at their superblock, written once
[mint_only(root = true, description = "this mints a drafter tensor into its K-quant planes, the Metal lane's scale rows in their Metal form")]
def private append_kq(var p : KqPlanes; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; n : int64;
                      metal : bool) : int64 {
    let sb0 = even_sb(long_length(p.q) / kq_qsb(fmt))
    let nsb = n / kq_elems(fmt)
    p.q |> resize((sb0 + nsb) * kq_qsb(fmt))
    if (ggml_float_type(m.tensors[gguf_find_tensor(m, name)].ggml_type)) {   //! floats: encoded here, where a K-quant file's blocks are transcoded
        if (!metal || metal_kq_scale_form_of(fmt) == KqScaleForm.kept) {
            p.s |> resize((sb0 + nsb) * kq_ssb(fmt))
            dflash_kq_quantize(m, bytes, name, fmt, n, p.q, p.s, sb0 * kq_elems(fmt))
            return sb0 * kq_elems(fmt)
        }
        var @exact_size q, rows : array<uint8>   //! the encoder writes both planes at one offset: the moving scale rows land from their own
        q |> reserve(nsb * kq_qsb(fmt))
        q |> resize_no_init(nsb * kq_qsb(fmt))
        rows |> reserve(nsb * kq_ssb(fmt))
        rows |> resize_no_init(nsb * kq_ssb(fmt))
        dflash_kq_quantize(m, bytes, name, fmt, n, q, rows, 0l)
        unsafe {
            memcpy(addr<void?>(p.q[sb0 * kq_qsb(fmt)]), addr<void?>(q[0]), nsb * kq_qsb(fmt))
        }
        metal_kq_scale_land(fmt, unsafe(addr<uint8 const?>(rows[0])), nsb, sb0, p.s)
        delete q
        delete rows
        return sb0 * kq_elems(fmt)
    }
    if (metal && metal_kq_scale_form_of(fmt) != KqScaleForm.kept) {
        var @exact_size rows : array<uint8>
        rows |> reserve_resize(nsb * kq_ssb(fmt))
        gguf_transcode_kq_at(m, bytes, name, fmt, p.q, rows, sb0 * kq_qsb(fmt), 0l, n)
        metal_kq_scale_land(fmt, unsafe(addr<uint8 const?>(rows[0])), nsb, sb0, p.s)
        delete rows
    } else {
        p.s |> resize((sb0 + nsb) * kq_ssb(fmt))
        gguf_transcode_kq(m, bytes, name, fmt, p.q, p.s, sb0 * kq_elems(fmt), n)
    }
    return sb0 * kq_elems(fmt)
}

//! tensor `name` ([rows][k]) as the plane its disk type serves in the lane's form: a codebook (`book`) into the book planes,
//! a discrete lane's GEMV plane in the device form, else Q8_0 blocks verbatim into the blob and a K-quant into its format's
//! planes; `off` -1 = refused. Under the sizing pass (`sz.on`) a superblock site is counted, nothing read
def private plan_w(var dr : DflashDrafter; var sz : DflashSizing; m : GGUFMeta; bytes : array<uint8> | #; name : string;
                   k, rows : int64; book : bool = false) : DflashW {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        refuse(dr, "missing tensor '{name}'")
        return DflashW(off = -1l)
    }
    let gt = m.tensors[ti].ggml_type
    let fi = dflash_fmt_index(gt)
    if (fi < 0) {
        refuse(dr, dflash_fmt_refusal(name, gt))
        return DflashW(off = -1l)
    }
    //! floats mint as the lane's float format where the rows are whole blocks of it, as Q8_0 otherwise
    let fmt = ggml_float_type(gt) && kq_rows_ok(k, dr.float_fmt) ? dr.float_fmt : DFLASH_FMTS[fi]
    if (m.tensors[ti].n_elem != k * rows) {
        refuse(dr, "'{name}' holds {m.tensors[ti].n_elem} elements, expected {k * rows}")
        return DflashW(off = -1l)
    }
    if (!kq_rows_ok(k, fmt)) {
        refuse(dr, "'{name}' rows of {k} are off the {ggml_type_name(gt)} ({fmt}) block")
        return DflashW(off = -1l)
    }
    var scale = 0.0
    if (gguf_find_tensor(m, gguf_scale_name(name)) >= 0) {
        if (fmt != KqFmt.nv4) {
            refuse(dr, "'{name}' carries a per-tensor scale and is {ggml_type_name(gt)} ({fmt}): the scale rides the NVFP4 planes alone")
            return DflashW(off = -1l)
        }
        var v : array<float>
        v |> resize(1)
        gguf_read_tensor_f32(m, bytes, gguf_scale_name(name), v, 0l, 1l, 0l)
        scale = v[0]
        delete v
    }
    if (sz.on) {
        if (!book && kq_sb(fmt)) {
            sz.sbs[int(fmt)] = even_sb(sz.sbs[int(fmt)]) + k * rows / kq_elems(fmt)
        }
        return DflashW(fmt = fmt)
    }
    if (book) {
        return DflashW(fmt = fmt, off = dflash_book_w(dr, m, bytes, name, fmt, k * rows), scale = scale)
    }
    if (dflash_lane_discrete(dr.lane)) {
        return DflashW(fmt = fmt, off = dflash_dev_w(dr, m, bytes, name, fmt, k, rows, scale), scale = scale)
    }
    if (fmt != KqFmt.q8) {
        return DflashW(fmt = fmt, off = append_kq(dr.kq[int(fmt)], m, bytes, name, fmt, k * rows, dr.lane == DFLASH_LANE_METAL),
                       scale = scale)
    }
    let off = long_length(dr.blob)
    var raw : array<uint8>
    dflash_q8_blocks(m, bytes, name, raw)
    dr.blob |> push_from(raw)
    delete raw
    return DflashW(fmt = fmt, off = off)
}

//! A codebook tensor `name` of `n` elements in format `fmt` appended to the book planes in the walk's form: Q8_0 blocks verbatim
//! into `book_q` (their byte offset back), a superblock format's quants into `book_q` and its scale rows into `book_s` at the
//! first superblock both planes reach (its element offset back)
[mint_only(root = true, description = "this mints a drafter's codebook tensor into the book planes, a float one encoded as its lane's format")]
def private dflash_book_w(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; n : int64) : int64 {
    if (fmt == KqFmt.q8) {
        let off = long_length(dr.book_q)
        var raw : array<uint8>
        dflash_q8_blocks(m, bytes, name, raw)
        dr.book_q |> push_from(raw)
        delete raw
        return off
    }
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let sb0 = max((long_length(dr.book_q) + qsb - 1l) / qsb, (long_length(dr.book_s) + ssb - 1l) / ssb)
    let sb1 = sb0 + n / kq_elems(fmt)
    dr.book_q |> resize(sb1 * qsb)
    dr.book_s |> resize(sb1 * ssb)
    if (ggml_float_type(m.tensors[gguf_find_tensor(m, name)].ggml_type)) {
        dflash_kq_quantize(m, bytes, name, fmt, n, dr.book_q, dr.book_s, sb0 * kq_elems(fmt))
    } else {
        gguf_transcode_kq(m, bytes, name, fmt, dr.book_q, dr.book_s, sb0 * kq_elems(fmt), n)
    }
    return sb0 * kq_elems(fmt)
}

//! The discrete homes' device form of GEMV tensor `name` ([rows][k], format `fmt`, per-tensor `scale`), the one writer of the
//! Vulkan and CUDA lanes, appended to its format's planes: a Q8_0 tensor split off the file's blocks (`q8_repack`) into `dq` /
//! `ds`, a float tensor quantized straight into them, a superblock tensor transcoded alone and gathered row-major in disk order into `kq`; its first device block back
[mint_only(root = true, description = "this mints a DFlash drafter tensor's discrete-home device form")]
def private dflash_dev_w(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #; name : string; fmt : KqFmt; k, rows : int64;
                         scale : float) : int64 {
    if (fmt == KqFmt.q8 && ggml_float_type(m.tensors[gguf_find_tensor(m, name)].ggml_type)) {
        //! a float source quantized straight into the two planes: the quants as they are, each scale as a half
        var @exact_size quants : array<int8>
        var @exact_size scales : array<float>
        dflash_q8_quantize(m, bytes, name, quants, scales)
        let base = long_length(dr.dq) / Q8_BLOCK_ELEMS
        let q0 = long_length(dr.dq)
        dr.dq |> ensure_capacity(q0 + long_length(quants))
        dr.dq |> resize(q0 + long_length(quants))
        let s0 = long_length(dr.ds)
        dr.ds |> ensure_capacity(s0 + long_length(scales) * 2l)
        dr.ds |> resize(s0 + long_length(scales) * 2l)
        unsafe {
            memcpy(addr(dr.dq[q0]), addr(quants[0]), long_length(quants))
        }
        for (sc, b in scales, count()) {
            let half = uint(f32_to_f16(sc))
            dr.ds[s0 + int64(b) * 2l] = uint8(half & 0xffu)
            dr.ds[s0 + int64(b) * 2l + 1l] = uint8(half >> 8u)
        }
        delete quants
        delete scales
        return base
    }
    if (fmt == KqFmt.q8) {
        var raw : array<uint8>
        gguf_read_tensor_raw(m, bytes, name, raw)
        var @exact_size tq : array<uint8>
        var @exact_size ts : array<uint16>
        var tensor <- [(boff = 0l, n = k * rows)]
        var qb <- q8_repack(raw, tensor, tq, ts)
        let base = long_length(dr.dq) / Q8_BLOCK_ELEMS
        dr.dq |> push_from(tq)
        let s0 = long_length(dr.ds)
        dr.ds |> ensure_capacity(s0 + long_length(ts) * 2l)
        dr.ds |> resize(s0 + long_length(ts) * 2l)
        unsafe {
            memcpy(addr(dr.ds[s0]), addr(ts[0]), long_length(ts) * 2l)
        }
        delete qb
        delete tensor
        delete tq
        delete ts
        delete raw
        return base
    }
    let fi = int(fmt)
    let n = k * rows
    var shell = Model()   // the gather reads a model's planes: this one tensor's, in the file's order
    shell.kq[fi].q |> reserve_resize(n / kq_elems(fmt) * kq_qsb(fmt))
    shell.kq[fi].s |> reserve_resize(n / kq_elems(fmt) * kq_ssb(fmt))
    gguf_transcode_kq(m, bytes, name, fmt, shell.kq[fi].q, shell.kq[fi].s, 0l, n)
    if (scale != 0.0) {   // a tensor's scale rides its rows on the device
        shell.site_scale[site_scale_key(fmt, 0l)] = scale
    }
    var @exact_size tq : array<uint8>
    var @exact_size ts : array<uint8>
    layout_gather_dispatch(shell, fmt, 0l, k, rows, 0l, tq, ts)
    let base = long_length(dr.kq[fi].q) / dev_block_bytes(fmt).qsb
    dr.kq[fi].q |> push_from(tq)
    dr.kq[fi].s |> push_from(ts)
    delete tq
    delete ts
    delete shell
    return base
}

//! why codebook `w` (`tag`) has no device walk form ("" = it has one): the walk reads its own formats, on their block lattice,
//! and folds no per-tensor scale
def private dflash_book_walk_why(dr : DflashDrafter; w : DflashW; tag : string) : string {
    return "the {tag} codebook's format {w.fmt} has no walk code" if (dflash_walk_fmt_code(w.fmt) < 0)
    return "the {tag} codebook carries a per-tensor scale ({w.scale}), which the device walk does not fold" if (w.scale != 0.0)
    let e = w.fmt == KqFmt.q8 ? Q8_BLOCK_ELEMS : kq_elems(w.fmt)
    return "the {tag} codebook's rows of rank {dr.rank} at {w.off} sit off its {e}-element blocks" if (dr.rank % e != 0l || (w.fmt != KqFmt.q8 && w.off % e != 0l))
    return ""
}

//! why a selector drafter's walk has no device form on a discrete home ("" = it has one, or the drafter has no selector): the
//! candidate lists the walk reads (`sel_k` a row), its staged row of 1024 and 4096 products, the home's walk kernels
//! (`kernels`) and both codebooks; the home's attach fails naming it
def dflash_device_walk_why(dr : DflashDrafter; sel_k : int64; kernels : bool) : string {
    return "" if (!dr.v2)
    return "its {dr.topk} candidates a row pass the device lists' {sel_k}" if (dr.topk < 1l || dr.topk > sel_k)
    return "rank {dr.rank} with {dr.topk} candidates passes the walk's staged row (1024 and 4096 products)" if (dr.rank > 1024l || dr.topk * dr.rank > 4096l)
    return "its kernels did not build on this device" if (!kernels)
    let prev = dflash_book_walk_why(dr, dr.sel_prev, "previous-token")
    return prev if (!empty(prev))
    return dflash_book_walk_why(dr, dr.sel_next, "next-token")
}

//! the selector walk kernel's code for a codebook of format `f` (the formats `GkDflashWalk` dequantizes), -1 = none
def dflash_walk_fmt_code(f : KqFmt) : int {
    return 0 if (f == KqFmt.q8)
    return 4 if (f == KqFmt.k4)
    return 5 if (f == KqFmt.k5)
    return 6 if (f == KqFmt.k6)
    return 9 if (f == KqFmt.nv4)
    return -1
}

def private planes_scaled(ws : array<DflashW>) : bool {
    for (w in ws) {
        return true if (w.scale != 0.0)
    }
    return false
}

//! a plane of the drafter carries a per-tensor scale: a device arm whose stamps apply none leaves the pass to an arm that does
def dflash_scaled(dr : DflashDrafter) : bool
    => (dr.fc.scale != 0.0 || dr.sel_h.scale != 0.0 || dr.sel_prev.scale != 0.0 || dr.sel_next.scale != 0.0
        || planes_scaled(dr.wq) || planes_scaled(dr.wk) || planes_scaled(dr.wv) || planes_scaled(dr.wo) || planes_scaled(dr.w1)
        || planes_scaled(dr.w3) || planes_scaled(dr.w2) || planes_scaled(dr.aconv_proj) || planes_scaled(dr.fconv_proj))

//! append tensor `name`'s f32 values to fblob; its offset back (-1 = refused)
def private plan_f32(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #; name : string; n : int64) : int64 {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0 || m.tensors[ti].n_elem != n) {
        refuse(dr, ti < 0 ? "missing tensor '{name}'" : "'{name}' holds {m.tensors[ti].n_elem} elements, expected {n}")
        return -1l
    }
    let off = long_length(dr.fblob)
    dr.fblob |> reserve_resize(off + n)
    gguf_read_tensor_f32(m, bytes, name, dr.fblob, off, n)
    return off
}

//! the rope's inverse frequencies and the score scale: pow(theta, -2i/hs) a pair, under YaRN (`rope.scaling.type` yarn) over
//! its per-pair divisors with the rotation's magnitude 1 + 0.1 ln(factor) squared into the scores
def private rope_table(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #) {
    let p = "{DFLASH_ARCH}.rope.scaling."
    let half = dr.hs / 2l
    dr.inv_freq |> reserve_resize(half)
    for (i in range64(half)) {
        dr.inv_freq[i] = pow(dr.theta, -2.0 * float(i) / float(dr.hs))
    }
    dr.attn_scale = 1.0 / sqrt(float(dr.hs))
    return if (!gguf_has(m, "{p}type") || gguf_str(m, bytes, "{p}type") != "yarn" || !gguf_has(m, "{p}factor"))
    let factor = gguf_f32(m, bytes, "{p}factor")
    let orig = gguf_has(m, "{p}original_context_length") ? gguf_int(m, bytes, "{p}original_context_length") : 4096l
    let beta_fast = gguf_has(m, "{p}yarn_beta_fast") ? gguf_f32(m, bytes, "{p}yarn_beta_fast") : 32.0
    let beta_slow = gguf_has(m, "{p}yarn_beta_slow") ? gguf_f32(m, bytes, "{p}yarn_beta_slow") : 1.0
    return if (factor <= 1.0 || orig <= 0l || beta_fast <= 0.0 || beta_slow <= 0.0)
    var divs <- yarn_rope_freqs(dr.hs, dr.theta, factor, beta_fast, beta_slow, orig)
    for (i in range64(half)) {
        dr.inv_freq[i] /= divs[i]
    }
    delete divs
    let mscale = 1.0 + 0.1 * log(factor)
    dr.attn_scale *= mscale * mscale
}

def private read_meta(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #) : bool {
    if (!gguf_has(m, "general.architecture")) {
        return refuse(dr, "no general.architecture (not a GGUF model file)")
    }
    let arch = gguf_str(m, bytes, "general.architecture")
    if (arch != DFLASH_ARCH) {
        return refuse(dr, "architecture is '{arch}', expected '{DFLASH_ARCH}'")
    }
    let p = "{DFLASH_ARCH}."
    for (k in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv",
               "attention.key_length", "attention.layer_norm_rms_epsilon", "rope.freq_base", "block_size", "target_layers"]) {
        if (!gguf_has(m, "{p}{k}")) {
            return refuse(dr, "missing metadata key '{p}{k}'")
        }
    }
    //! the four DFlash2 keys stand together: a file with none of them is a DFlash file
    let v2_keys = fixed_array("conv_kernel_size", "conv_group_size", "selector_rank", "selector_top_k")
    var v2_has = 0
    for (k in v2_keys) {
        v2_has += gguf_has(m, "{p}{k}") ? 1 : 0
    }
    if (v2_has != 0 && v2_has != length(v2_keys)) {
        return refuse(dr, "a DFlash2 file carries all of conv_kernel_size, conv_group_size, selector_rank and selector_top_k; this one carries {v2_has}")
    }
    dr.v2 = v2_has != 0
    dr.n_layers = gguf_int(m, bytes, "{p}block_count")
    dr.dim = gguf_int(m, bytes, "{p}embedding_length")
    dr.hidden = gguf_int(m, bytes, "{p}feed_forward_length")
    dr.n_heads = gguf_int(m, bytes, "{p}attention.head_count")
    dr.n_kv = gguf_int(m, bytes, "{p}attention.head_count_kv")
    dr.hs = gguf_int(m, bytes, "{p}attention.key_length")
    dr.eps = gguf_f32(m, bytes, "{p}attention.layer_norm_rms_epsilon")
    dr.theta = gguf_f32(m, bytes, "{p}rope.freq_base")
    dr.nblock = gguf_int(m, bytes, "{p}block_size")
    dr.topk = 1l
    if (dr.v2) {
        dr.conv_k = gguf_int(m, bytes, "{p}conv_kernel_size")
        dr.conv_g = gguf_int(m, bytes, "{p}conv_group_size")
        dr.rank = gguf_int(m, bytes, "{p}selector_rank")
        dr.topk = gguf_int(m, bytes, "{p}selector_top_k")
    }
    //! a file with no window attends its whole context: the ring holds the last DFLASH_RING positions of it
    dr.window = gguf_has(m, "{p}attention.sliding_window") ? gguf_int(m, bytes, "{p}attention.sliding_window") : DFLASH_RING
    dr.causal = gguf_bool_or(m, bytes, "{p}attention.causal", false)
    dr.mask_id = gguf_int_or(m, bytes, "tokenizer.ggml.mask_token_id", -1l)
    let tl <- gguf_int_array(m, bytes, "{p}target_layers")
    dr.target_layers |> reserve(length(tl))
    for (l in tl) {
        dr.target_layers |> push(l - 1l)   //! the file counts a layer's output from one: the trunk's 0-based layer whose output it is
    }
    if (dr.n_layers <= 0l || dr.dim <= 0l || dr.hidden <= 0l || dr.n_heads <= 0l || dr.n_kv <= 0l || dr.hs <= 0l
        || dr.n_heads % dr.n_kv != 0l || empty(dr.target_layers) || (dr.v2 && dr.conv_g <= 0l) || dr.window <= 0l) {
        return refuse(dr, "degenerate geometry (layers {dr.n_layers} dim {dr.dim} heads {dr.n_heads}/{dr.n_kv} targets {length(dr.target_layers)} conv group {dr.conv_g} window {dr.window})")
    }
    if (dr.nblock < 2l || dr.nblock > DFLASH_MAX_BLOCK || dr.mask_id < 0l) {
        return refuse(dr, "unsupported block {dr.nblock}, mask id {dr.mask_id}")
    }
    dr.dense |> resize(dr.n_layers)
    if (gguf_is_array(m, "{p}attention.sliding_window_pattern")) {
        let pat <- gguf_int_array(m, bytes, "{p}attention.sliding_window_pattern")
        for (l in range64(min(dr.n_layers, long_length(pat)))) {
            dr.dense[l] = pat[l] == 0l
        }
    }
    rope_table(dr, m, bytes)
    return true if (!dr.v2)   //! a DFlash file names no vocabulary: its drafts are the trunk classifier's ids
    if (dr.conv_k != 2l || dr.dim % dr.conv_g != 0l || dr.topk < 1l || dr.rank <= 0l) {
        return refuse(dr, "unsupported conv kernel {dr.conv_k}, group {dr.conv_g}, top-k {dr.topk}, rank {dr.rank}")
    }
    let sp = gguf_find_tensor(m, "selector_predecessor.weight")
    if (sp < 0 || length(m.tensors[sp].dims) < 2) {
        return refuse(dr, "missing or malformed selector_predecessor.weight")
    }
    dr.vocab = m.tensors[sp].dims[1]
    return true
}

def private plan_planes(var dr : DflashDrafter; var sz : DflashSizing; m : GGUFMeta; bytes : array<uint8> | #) : bool {
    let d = dr.dim
    let ncap = long_length(dr.target_layers)
    if (dr.lane == DFLASH_LANE_CPU) {
        reserve_kq_planes(dr, m)
    }
    dr.fc = plan_w(dr, sz, m, bytes, "fc.weight", ncap * d, d)
    if (dr.v2) {
        dr.sel_h = plan_w(dr, sz, m, bytes, "selector_hidden.weight", d, dr.rank)
        dr.sel_prev = plan_w(dr, sz, m, bytes, "selector_predecessor.weight", dr.rank, dr.vocab, true)
        dr.sel_next = plan_w(dr, sz, m, bytes, "selector_successor.weight", dr.rank, dr.vocab, true)
    }
    dr.hnorm_off = plan_f32(dr, m, bytes, "enc.output_norm.weight", d)
    dr.norm_off = plan_f32(dr, m, bytes, "output_norm.weight", d)
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let projw = dr.v2 ? 2l * dr.conv_k * (d / dr.conv_g) : 0l
    dr.wq |> reserve(dr.n_layers)
    dr.wk |> reserve(dr.n_layers)
    dr.wv |> reserve(dr.n_layers)
    dr.wo |> reserve(dr.n_layers)
    dr.w1 |> reserve(dr.n_layers)
    dr.w3 |> reserve(dr.n_layers)
    dr.w2 |> reserve(dr.n_layers)
    dr.aconv_proj |> reserve(dr.n_layers)
    dr.fconv_proj |> reserve(dr.n_layers)
    dr.attn_norm_offs |> reserve(dr.n_layers)
    dr.ffn_norm_offs |> reserve(dr.n_layers)
    dr.qn_offs |> reserve(dr.n_layers)
    dr.kn_offs |> reserve(dr.n_layers)
    dr.aconv_base_offs |> reserve(dr.n_layers)
    dr.fconv_base_offs |> reserve(dr.n_layers)
    dr.biased = gguf_find_tensor(m, "blk.0.attn_q.bias") >= 0
    for (l in range64(dr.n_layers)) {
        if (dr.biased) {
            dr.bq_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_q.bias", qd))
            dr.bk_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_k.bias", kvd))
            dr.bv_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_v.bias", kvd))
            dr.bo_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_output.bias", d))
        }
        dr.wq |> push(plan_w(dr, sz, m, bytes, "blk.{l}.attn_q.weight", d, qd))
        dr.wk |> push(plan_w(dr, sz, m, bytes, "blk.{l}.attn_k.weight", d, kvd))
        dr.wv |> push(plan_w(dr, sz, m, bytes, "blk.{l}.attn_v.weight", d, kvd))
        dr.wo |> push(plan_w(dr, sz, m, bytes, "blk.{l}.attn_output.weight", qd, d))
        dr.w1 |> push(plan_w(dr, sz, m, bytes, "blk.{l}.ffn_gate.weight", d, dr.hidden))
        dr.w3 |> push(plan_w(dr, sz, m, bytes, "blk.{l}.ffn_up.weight", d, dr.hidden))
        dr.w2 |> push(plan_w(dr, sz, m, bytes, "blk.{l}.ffn_down.weight", dr.hidden, d))
        if (dr.v2) {
            dr.aconv_proj |> push(plan_w(dr, sz, m, bytes, "blk.{l}.attn_conv_proj.weight", d, projw))
            dr.fconv_proj |> push(plan_w(dr, sz, m, bytes, "blk.{l}.ffn_conv_proj.weight", d, projw))
            dr.aconv_base_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_conv_base", 2l * dr.conv_k * d))
            dr.fconv_base_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.ffn_conv_base", 2l * dr.conv_k * d))
        }
        dr.attn_norm_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_norm.weight", d))
        dr.ffn_norm_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.ffn_norm.weight", d))
        dr.qn_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_q_norm.weight", dr.hs))
        dr.kn_offs |> push(plan_f32(dr, m, bytes, "blk.{l}.attn_k_norm.weight", dr.hs))
        return false if (!empty(dr.why))
    }
    return empty(dr.why)
}

var private g_dflash_mints = 0l

//! the drafter mints this process ran: a load that maps its image adds none
def dflash_mints() : int64 => g_dflash_mints

//! the drafter's meta read and its planes planned off source meta `m` for `dr`'s lane
def private mint_from_meta(var dr : DflashDrafter; m : GGUFMeta; bytes : array<uint8> | #) {
    return if (!read_meta(dr, m, bytes))
    var sz = DflashSizing()
    if (dr.lane == DFLASH_LANE_METAL) {
        size_metal_kq_planes(dr, dflash_sizing(m, bytes, dr.lane))
    }
    plan_planes(dr, sz, m, bytes)
}

//! The drafter at `path` minted for `lane` straight from its source - a `dflash` GGUF, or the folder a drafter's checkpoint
//! ships as (`config.json` beside its safetensors, read through the GGUF meta `hf_snapshot_meta` synthesizes) - owning its
//! planes; `ok` false names why it refused
def private mint_dflash_drafter(path, lane : string) : DflashDrafter {
    g_dflash_mints++
    var dr <- DflashDrafter(ok = true, lane = lane, float_fmt = dflash_float_fmt(lane))
    var read = false
    if (hf_snapshot(path)) {
        try {
            with_hf_snapshot(path) $(m; bytes) {
                mint_from_meta(dr, m, bytes)
                read = true
            }
        } recover {
            read = false
        }
    } else {
        read = gguf_header_read(path) $(m; bytes) {
            mint_from_meta(dr, m, bytes)
        }
    }
    if (!read && dr.ok) {
        refuse(dr, "cannot read {path} as a drafter GGUF or a drafter's checkpoint folder")
    }
    return <- dr
}

//! The drafter at `path` served from its `lane` image (`ARCHITECTURE_IMAGE_GPU_PLANES.md#dflash-drafter-image`): the lane's
//! `.dlim` beside the file or folder maps, else the mint builds it from that source - written beside it, in memory with the
//! rail off - and serves that image; a refused source comes back owning nothing, `ok` false naming why
def load_dflash_drafter(path : string; lane : string = DFLASH_LANE_CPU) : DflashDrafter {
    return <- load_through_image(path, lane, "dflash drafter", "source drafter", type<DflashDrafter>, $(img : string; var out : DflashDrafter) {
        var dr <- mint_dflash_drafter(path, lane)
        if (!dr.ok) {
            out <- dr   // nolint:PERF030 - `out` is the load's fresh carrier
            return false
        }
        return cache_via_image(dr, out, img, lane)
    }, $(t : DflashDrafter) => t.lane == lane && t.float_fmt == dflash_float_fmt(lane), $ [unused_argument(t, src)] (t : DflashDrafter; src : string) {})
}

//! why drafter `dr` cannot draft for `t` ("" = it can): the trunk's width, vocabulary and depth, and the classifier the
//! draft rows take (the batched classifier over the trunk's own plane)
def dflash_target_why(t : Model; dr : DflashDrafter) : string {
    let c = t.config
    return "trunk dim {c.dim} is not the drafter's {dr.dim}" if (c.dim != dr.dim)
    return "trunk vocabulary {c.vocab_size} is not the drafter's {dr.vocab}" if (dr.v2 && c.vocab_size != dr.vocab)
    for (l in dr.target_layers) {
        return "the drafter reads layer {l}'s output of a {c.n_layers}-layer trunk" if (l < 0l || l >= c.n_layers)
    }
    let cls_fmt = c.shared_weights ? t.emb_fmt : t.wcls_fmt
    let tied_f32 = c.shared_weights && !t.cls_q8 && cls_fmt == KqFmt.q8
    return "the trunk's tied f32 classifier has no batched form for the draft rows" if (tied_f32)
    return ""
}

//! the drafter attached serves `t`: one drafter a process, and a trunk of its target's geometry is its target
def private dflash_attached(t : Model) : bool => g_dflash_on && empty(dflash_target_why(t, g_dflash))

def private dflash_release(uid : uint64) {
    if (key_exists(g_seqs, uid)) {
        g_seqs |> erase(uid)
    }
    if (g_dflash_dev_on) {
        invoke(dev_seams().drop, uid)
    }
}

//! The facade's spellings: attach the block drafter at `path` to `t` ("" = attached, else why not), detach the process's,
//! and whether one is attached to `t`
def attach_block_drafter_(t : Model; path : string) : string => attach_dflash_drafter(t, path)

let DFLASH_PACK_FOLDER = "dflash2"   //! the folder a model's checkpoint folder ships its own block drafter in

//! the block drafter the checkpoint folder at `model_path` ships - its `dflash2` folder, a `config.json` beside the weights - else ""
def pack_block_drafter_(model_path : string) : string {
    return "" if (!hf_snapshot(model_path))
    let folder = path_join(model_path, DFLASH_PACK_FOLDER)
    return hf_snapshot(folder) ? folder : ""
}

def detach_block_drafter_() {
    detach_dflash_drafter()
}

def block_drafter_attached_(t : Model) : bool => mtp_block_attached(t)

def set_block_drafter_confidence_(cut : float) {
    set_dflash_confidence(cut)
}

def block_drafter_confidence_() : float => get_dflash_confidence()

//! A joint round's wall split, microseconds summed since the attach: the drafts, the verify, the rejects' rollbacks, the
//! drafter's context commits, the rounds whole, and their count
struct public DflashTickSplit {
    draft_us : int64
    verify_us : int64
    rollback_us : int64
    commit_us : int64
    round_us : int64
    rounds : int64
}

//! the image lane an attach to the active home takes: the home's arm's, the CPU's on the CPU home; "" where a GPU home is
//! active with no drafter arm in this build
def private dflash_attach_lane(home : string) : string {
    return DFLASH_LANE_CPU if (empty(home))
    return key_exists(g_dflash_dev, home) ? g_dflash_dev[home].lane : ""
}

//! the home a decode override `o` serves: the discrete homes' one override (`vulkan`) is the tier's discrete home `discrete`
def dflash_home_of(o, discrete : string) : string => o == "vulkan" ? discrete : o

//! the home an attach serves (`dflash_home_of` the active override and `gpu_home_`): each home's arm is seated under its name
def dflash_home_asked : string => dflash_home_of(active_decode_override(), gpu_home_())

//! whether a block-drafter arm is seated under `home`
def dflash_seated(home : string) : bool => key_exists(g_dflash_dev, home)

//! the attach refused, said and handed back
def private dflash_refused(path, why : string; trunk : bool) : string {
    to_log(LOG_WARNING, "dasLLAMA: DFlash2 drafter {path} refused{trunk ? " for this trunk" : ""} - {why}\n")
    return why
}

let private DFLASH_PLAN_SLACK = 16l * 1024l * 1024l   //! the device arm's planes the sizing has no term for: the attention's partials, the top-k lists, the walk's rows

//! The device bytes drafter `dr` takes on a discrete home, as the resident plan sets them aside (`RdecDrafterNeed`): its
//! planes as the image stores them and a pass's activation rows, whatever the context, and a session's K and V ring planes -
//! a base, and its dense layers' slots a position. `dr`'s ring is laid out (`dflash_ring_layout`)
def dflash_device_need(dr : DflashDrafter) : RdecDrafterNeed {
    let d = dr.dim
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let rows = DFLASH_DEVICE_ROWS
    let ncap = long_length(dr.target_layers)
    var planes = long_length(dr.dq) + long_length(dr.ds) + long_length(dr.book_q) + long_length(dr.book_s) + long_length(dr.fblob) * 4l
    for (kq in dr.kq) {
        planes += long_length(kq.q) + long_length(kq.s)
    }
    let wide = rows * max(max(max(qd, dr.hidden), d), ncap * d)
    let acts = (rows * (4l * d + max(dflash_projw(dr), 4l) + 3l * qd + 3l * kvd + 2l * dr.hidden + ncap * d) * 4l
        + wide + wide / 4l + (dr.nblock - 1l) * (dr.vocab + max(dr.rank, 4l)) * 4l)
    let ring0 = dflash_ring_bytes(dr, 0l, rows)
    return RdecDrafterNeed(fixed = planes + acts + DFLASH_PLAN_SLACK, ring_base = 2l * ring0, ring_pos = 2l * (dflash_ring_bytes(dr, 1l, rows) - ring0))
}

var private g_dflash_need_key = ""   //! the drafter file and home `g_dflash_need` was sized for
var private g_dflash_need = RdecDrafterNeed()

//! the device need of the drafter file `path` on the discrete home the tier is asked for; the zero record where no discrete
//! home is asked, the home has no drafter arm, or the file does not load - the attach says why
def private dflash_plan_need(path : string) : RdecDrafterNeed {
    let home = gpu_home_()
    return RdecDrafterNeed() if (!gpu_want_arms_tier() || (home != "vulkan" && home != "cuda") || !key_exists(g_dflash_dev, home))
    let key = "{home}:{path}"
    return g_dflash_need if (key == g_dflash_need_key)
    var dr <- load_dflash_drafter(path, g_dflash_dev[home].lane)
    var need = RdecDrafterNeed()
    if (dr.ok) {
        dflash_ring_layout(dr, true)
        need = dflash_device_need(dr)
        to_log(LOG_INFO, "dasLLAMA: the {home} home's plan sets room aside for the block drafter {base_name(path)}: {need.fixed >> 20l} MB of planes and rows, and a region's ring of {need.ring_base >> 20l} MB plus {need.ring_pos * 1000l >> 20l} MB a thousand positions\n")
    }
    delete dr
    g_dflash_need_key = key
    g_dflash_need = need
    return need
}

//! The facade's spelling: what speculates on the models loaded next (`set_rdec_spec_plan`) - the block drafter file `drafter`
//! where one is named, its device bytes sized off the file for the home asked; else the model's own NextN head (`nextn`),
//! else nothing
def set_gpu_resident_speculation_(nextn : bool; drafter : string = "") {
    if (empty(drafter)) {
        set_rdec_spec_plan(nextn ? RdecSpec.nextn : RdecSpec.none)
    } else {
        set_rdec_spec_plan(RdecSpec.drafter, dflash_plan_need(drafter))
    }
}

//! the drafter's arm landed on `home` holding `landed` device bytes: handed to the tier, and said against what the load's plan set aside
def private dflash_landed(home : string; landed : int64) {
    set_rdec_drafter_landed(max(landed, 0l))
    let need = rdec_drafter_need()
    let planned = (rdec_spec_plan() == RdecSpec.drafter && need.fixed > 0l
        ? "the load's plan set {need.fixed >> 20l} MB aside for them, and a ring's bytes a region beside"
        : "the load's plan set none aside (a speculation ask naming the drafter ahead of the load sizes them)")
    to_log(LOG_INFO, "dasLLAMA {home} dflash: the drafter's planes and rows hold {max(landed, 0l) >> 20l} MB of the card - {planned}\n")
}

//! Attach the drafter at `path` to `t`; "" = attached, else why not (logged). With a GPU home active the pass is the home's arm
//! over the home's image, or the attach fails naming why; the CPU arm runs on the CPU home alone
def attach_dflash_drafter(t : Model; path : string) : string {
    let home = dflash_home_asked()
    let lane = dflash_attach_lane(home)
    if (empty(lane)) {
        return dflash_refused(path, "the {home} home has no block-drafter arm in this build, and the pass runs on the home asked", false)
    }
    if ((home == "vulkan" || home == "cuda") && rdec_verify_rows() < 2l) {
        return dflash_refused(path, "the {home} home's verify steps {rdec_verify_rows()} rows of a round - {rdec_verify_why()}", true)
    }
    var dr <- load_dflash_drafter(path, lane)
    if (!dr.ok) {
        let why = dr.why
        delete dr
        return dflash_refused(path, why, false)
    }
    let why = dflash_target_why(t, dr)
    if (!empty(why)) {
        delete dr
        return dflash_refused(path, why, true)
    }
    detach_dflash_drafter()
    delete g_dflash
    g_dflash <- dr
    let dev_home = lane != DFLASH_LANE_CPU
    dflash_ring_layout(g_dflash, dev_home)
    g_dflash_on = true
    g_dflash_hc = t.config.hyper_conn ? t.config.hc_count : 0l
    g_dflash_routed = t.config.n_expert > 0l
    if (dev_home) {
        let held0 = moe_gpu_os_memory().usage
        let declined = invoke(g_dflash_dev[home].ready, t, g_dflash)
        if (!empty(declined)) {
            invoke(g_dflash_dev[home].detach)
            detach_dflash_drafter()
            return dflash_refused(path, "the {home} arm declines the drafter: {declined}", true)
        }
        g_dflash_dev_on = true
        dflash_landed(home, moe_gpu_os_memory().usage - held0)
    }
    g_dflash_home = g_dflash_dev_on ? home : ""
    if (!g_dflash_dev_on && t.planes_trimmed) {   // the CPU pass reads the trunk's classifier rows, which a trimmed lane does not hold
        detach_dflash_drafter()
        return dflash_refused(path, "the drafter's pass is on the CPU and the trunk's image is planes-trimmed: the CPU pass reads classifier planes the image does not hold", true)
    }
    g_dflash_trunk_cut = dflash_trunk_cut(g_dflash_routed, hc_routed_trunk(t), g_dflash_home, !g_dflash_dev_on || dev_seams().select_conf)
    var layers := g_dflash.target_layers
    register_mtp_block_drafter(MtpBlockSeams(attached = @@dflash_attached, captured = @@dflash_capture, captured_rows = @@dflash_capture_rows,
        draft = @@dflash_block_draft, land = @@dflash_land, commit = @@dflash_commit, layers <- layers, drafts = dflash_default_drafts(g_dflash_routed, g_dflash, dflash_cut_ends())))
    if (!g_dflash_release_listening) {   //! the listener registry has no unregister: one registration a process
        register_session_release_listener(@@dflash_release)
        g_dflash_release_listening = true
    }
    to_log(LOG_INFO, "dasLLAMA: {g_dflash.v2 ? "DFlash2" : "DFlash"} drafter {base_name(path)} attached - {g_dflash.n_layers} layers, block {g_dflash.nblock}, top-{g_dflash.topk} over {length(g_dflash.target_layers)} target layers, the pass on the {g_dflash_dev_on ? home : "CPU"} over the {lane} image\n")
    if (g_env_engine.dflash_confidence != 0.0) {
        to_log(LOG_INFO, "dasLLAMA: DASLLAMA_DFLASH_CONFIDENCE={g_env_engine.dflash_confidence} - a greedy block round keeps its drafts while their confidences' product stays at or above {g_dflash_confidence}\n")
    }
    return ""
}

def detach_dflash_drafter() {
    return if (!g_dflash_on)
    g_dflash_on = false
    g_dflash_trunk_cut = 0.0
    set_rdec_drafter_landed(0l)
    g_dflash_hc = 0l
    g_dflash_land_nd = 0l
    g_dflash_held = false
    g_dflash_held_soft = false
    if (g_dflash_dev_on) {
        invoke(dev_seams().detach)
        g_dflash_dev_on = false
    }
    delete g_dflash
    delete g_seqs
    unregister_mtp_block_drafter()
}

def dflash_drafter_attached(t : Model) : bool => dflash_attached(t)

//! o[ooff ..+n) = x[xoff ..] * w[woff ..] / rms(x)
def private rms_w(var o : array<float>; ooff : int64; x : array<float>; xoff : int64; w : array<float>; woff, n : int64; eps : float) {
    unsafe {
        rmsnorm(addr(o[ooff]), addr<float const?>(x[xoff]), addr<float const?>(w[woff]), n, eps)
    }
}

//! y rows = W . x rows: W `d` rows of `n` at `boff`, `rows` input rows `n` apart at xoff, output rows `d` apart at yoff
def private mm_q8(var y : array<float>; yoff : int64; blob : array<uint8>; boff : int64; x : array<float>; xoff, n, d, rows : int64) {
    let jobs = int(clamp(d / 256l, 1l, 64l))
    let rowb = (n / Q8_BLOCK_ELEMS) * Q8_BLOCK_BYTES
    unsafe {
        let bp = addr<uint8 const?>(blob[boff])
        let xp = addr<float const?>(x[xoff])
        var yp = addr(y[yoff])
        maybe_parallel_for(0, int(d), jobs) $(rb, re) {
            unsafe {
                for (r in range(rb, re)) {
                    for (t in range64(rows)) {
                        yp[t * d + int64(r)] = dot_q8_blocks(bp + int64(r) * rowb, n / Q8_BLOCK_ELEMS, xp + t * n)
                    }
                }
            }
        }
    }
}

//! the K-quant rows of `mm_w`: each input row Q8_K-quantized, then the format's plane GEMV - the CPU decode's own pair
def private mm_kq(var y : array<float>; yoff : int64; p : KqPlanes; w : DflashW; x : array<float>; xoff, n, d, rows : int64) {
    var xq : array<int8>
    xq |> reserve_resize(n)
    var xs : array<float>
    xs |> reserve_resize(n / KQ_SB_ELEMS)
    var xbs : array<int>
    xbs |> reserve_resize(n / 16l)
    for (t in range64(rows)) {
        unsafe {
            quantize_q8_k_into_ptr(addr<float const?>(x[xoff + t * n]), n, addr(xq[0]), addr(xs[0]), addr(xbs[0]), 0l, 0l, 0l)
        }
        matmul_kq(kq_schema_id(w.fmt), y, p.q, p.s, w.off, xq, xs, xbs, n, d, yoff + t * d)
    }
    if (w.scale != 0.0) {
        for (i in range64(rows * d)) {
            y[yoff + i] *= w.scale
        }
    }
    delete xq
    delete xs
    delete xbs
}

//! y rows = W . x rows over plane `w` in its own format: W `d` rows of `n`, `rows` input rows `n` apart at xoff, output rows `d`
//! apart at yoff
def private mm_w(var y : array<float>; yoff : int64; dr : DflashDrafter; w : DflashW; x : array<float>; xoff, n, d, rows : int64) {
    if (w.fmt == KqFmt.q8) {
        mm_q8(y, yoff, dr.blob, w.off, x, xoff, n, d, rows)
    } else {
        mm_kq(y, yoff, dr.kq[int(w.fmt)], w, x, xoff, n, d, rows)
    }
}

//! NEOX rope of a head's `hs` values at `off` for position `pos`: the pair (i, i + hs/2); pow(theta, -2i/hs) is the device
//! pass's invf table bit for bit, which rope_scaled_neox's 1/pow(theta, 2i/hs) is not
def private rope_head(var v : array<float>; off, hs, pos : int64; inv_freq : array<float>) {
    let half = hs / 2l
    for (i in range64(half)) {
        let ang = float(pos) * inv_freq[i]
        let c = cos(ang)
        let s = sin(ang)
        let a = v[off + i]
        let b = v[off + half + i]
        v[off + i] = a * c - b * s
        v[off + half + i] = a * s + b * c
    }
}

//! the two-tap grouped dynamic convolution over the block's rows in place: row t mixes itself (tap 0) and its predecessor
//! (tap 1; row 0 has none) under base[side][tap] plus the row's own dynamic coefficient a group of channels; `dyn` holds a
//! row's projection as [side][tap][group]
def private conv_taps(dr : DflashDrafter; var x : array<float>; rows : int64; dyn : array<float>; base_off : int64; side : int64) {
    let d = dr.dim
    let g = dr.conv_g
    let ng = d / g
    let projw = 2l * dr.conv_k * ng
    var prev : array<float>
    prev |> reserve_resize(d)
    var cur : array<float>
    cur |> reserve_resize(d)
    for (t in range64(rows)) {
        for (c in range64(d)) {
            cur[c] = x[t * d + c]
        }
        for (c in range64(d)) {
            let gi = c / g
            let w0 = dr.fblob[base_off + (side * dr.conv_k + 0l) * d + c] + dyn[t * projw + (side * dr.conv_k + 0l) * ng + gi]
            var o = w0 * cur[c]
            if (t > 0l) {
                let w1 = dr.fblob[base_off + (side * dr.conv_k + 1l) * d + c] + dyn[t * projw + (side * dr.conv_k + 1l) * ng + gi]
                o += w1 * prev[c]
            }
            x[t * d + c] = o
        }
        for (c in range64(d)) {
            prev[c] = cur[c]
        }
    }
    delete prev
    delete cur
}

//! the session's drafter state (made at first use); the pointer stands for one call, no other session inserted meanwhile
def private seq_of(s : Session) : DflashSeq? {
    if (!key_exists(g_seqs, s.uid)) {
        g_seqs[s.uid] <- DflashSeq()
    }
    unsafe {
        return addr(g_seqs[s.uid])
    }
}

//! row `r` of the wide residual `res` (rows of `nh` streams of `d`) as the streams' plain mean at `dst[doff ..]`
def private stream_mean_row(var dst : array<float>; doff : int64; res : array<float>; r, d, nh : int64) {
    let scale = 1.0 / float(nh)
    for (i in range64(d)) {
        var acc = 0.0
        for (c in range64(nh)) {
            acc += res[(r * nh + c) * d + i]
        }
        dst[doff + i] = acc * scale
    }
}

//! the trunk's layer `l` output rows of the forward in flight: a decode step's row in `s.x` (rows 1), a window's `rows` in
//! `s.x_b` from position `pos0` - under hyper-connections the streams' mean of the wide rows in `s.hc_res` / `s.hc_res_b`
//! (`ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-hc-capture`) - into the session's capture image at the layer's slot
[no_env, arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-hc-capture")]
def private dflash_capture(var s : Session; l, rows, pos0 : int64; window : bool) {
    let d = g_dflash.dim
    let ncap = long_length(g_dflash.target_layers)
    var slot = -1l
    for (i in range64(ncap)) {
        if (g_dflash.target_layers[i] == l) {
            slot = i
        }
    }
    return if (slot < 0l)
    var q = seq_of(s)
    if (q.caps_rows != rows || q.caps_pos0 != pos0 || slot == 0l) {
        q.caps |> reserve_resize(rows * ncap * d)
        q.caps_rows = rows
        q.caps_pos0 = pos0
    }
    for (r in range64(rows)) {
        if (g_dflash_hc > 0l) {
            stream_mean_row(q.caps, (r * ncap + slot) * d, window ? s.hc_res_b : s.hc_res, r, d, g_dflash_hc)
        } elif (window) {
            copy_floats(s.x_b, r * d, q.caps, (r * ncap + slot) * d, d)
        } else {
            copy_floats(s.x, 0l, q.caps, (r * ncap + slot) * d, d)
        }
    }
}

//! a device step's whole capture image ([rows][slot][dim]) as the session's
[no_env]
def private dflash_capture_rows(var s : Session; img : array<float>; rows, pos0 : int64) {
    var q = seq_of(s)
    q.caps := img
    q.caps_rows = rows
    q.caps_pos0 = pos0
}

//! the drafts a round asks where no depth is set; `cut_ends`: a cut that runs ends the round (one a caller or the environment
//! set, or the trunk's own on a discrete home). Non-private: the drafter's tests hold it
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-confidence-cut")]
def dflash_default_drafts(routed : bool; dr : DflashDrafter; cut_ends : bool) : int64 {
    let tile = dflash_verify_tile()
    let whole = tile > 0l ? min(dr.nblock - 1l, tile - 1l) : dr.nblock - 1l
    let cap = !dr.v2 ? DFLASH_PLAIN_DRAFTS : (routed && !cut_ends && !dflash_device_depth()) ? DFLASH_ROUTED_DRAFTS : whole
    return min(dr.nblock - 1l, cap)
}

//! the captured rows of positions pos0 .. pos0 + rows - 1 into the ring: c = norm(fc . [the layer outputs]), a layer's K
//! (normed, roped at the position) and V rows into the position's slot; a commit past the ring's end starts the context over
[no_env]
def private dflash_commit(var s : Session; pos0, rows : int64) {
    var q = seq_of(s)
    return if (rows <= 0l || q.caps_rows < rows || q.caps_pos0 != pos0)
    let dr & = g_dflash
    let d = dr.dim
    let ncap = long_length(dr.target_layers)
    let kvd = dr.n_kv * dr.hs
    if (g_dflash_taping) {
        g_dflash_tape |> emplace(DflashTapeCall(pos = pos0, rows = rows, caps <- [for (i in range64(rows * ncap * d)); q.caps[i]]))
    }
    if (pos0 > q.ctx) {
        q.valid_lo = pos0
    }
    if (g_dflash_trace || (g_dflash_record && pos0 == 0l)) {
        var line = "dflash commit {pos0}+{rows}: last row slot sums"
        if (pos0 == 0l) {
            g_dflash_prompt_sums |> clear()
        }
        for (sl in range64(ncap)) {
            var sum = 0.0
            for (i in range64(d)) {
                sum += abs(q.caps[((rows - 1l) * ncap + sl) * d + i])
            }
            if (pos0 == 0l) {
                g_dflash_prompt_sums |> push(sum)
            }
            line += " {sum}"   // nolint:PERF001 - a handful of slots, under the trace or record flag alone
        }
        if (g_dflash_trace) {
            print("{line}\n")
        }
    }
    if (g_dflash_dev_on) {
        if (!invoke(dev_seams().commit, dr, s.uid, q.caps, rows, pos0)) {
            to_log(LOG_ERROR, "dasLLAMA: the block drafter's device commit of {rows} rows at {pos0} failed - the context starts over past them\n")
            q.valid_lo = pos0 + rows
        }
        q.ctx = pos0 + rows
        return
    }
    q.dense_cap = dflash_ring_reach(dr, q.ring_k, q.ring_v, q.dense_cap, pos0 + rows)
    var cr : array<float>
    cr |> reserve_resize(rows * d)
    var kv : array<float>
    kv |> reserve_resize(rows * kvd)
    var fcv : array<float>
    fcv |> reserve_resize(rows * d)
    mm_w(fcv, 0l, dr, dr.fc, q.caps, 0l, ncap * d, d, rows)
    for (r in range64(rows)) {
        rms_w(cr, r * d, fcv, r * d, dr.fblob, dr.hnorm_off, d, dr.eps)
    }
    for (l in range64(dr.n_layers)) {
        mm_w(kv, 0l, dr, dr.wk[l], cr, 0l, d, kvd, rows)
        if (dr.biased) {
            add_bias_rows(kv, dr.fblob, dr.bk_offs[l], kvd, rows)
        }
        let w = dflash_ring_slots(dr, l, q.dense_cap)
        let base = dflash_ring_off(dr, l, q.dense_cap)
        for (r in range64(rows)) {
            let pos = pos0 + r
            let slot = base + (pos % w) * kvd
            for (h in range64(dr.n_kv)) {
                rms_w(q.ring_k, slot + h * dr.hs, kv, r * kvd + h * dr.hs, dr.fblob, dr.kn_offs[l], dr.hs, dr.eps)
                rope_head(q.ring_k, slot + h * dr.hs, dr.hs, pos, dr.inv_freq)
            }
        }
        mm_w(kv, 0l, dr, dr.wv[l], cr, 0l, d, kvd, rows)
        if (dr.biased) {
            add_bias_rows(kv, dr.fblob, dr.bv_offs[l], kvd, rows)
        }
        for (r in range64(rows)) {
            copy_floats(kv, r * kvd, q.ring_v, base + ((pos0 + r) % w) * kvd, kvd)
        }
    }
    q.ctx = pos0 + rows
    delete cr
    delete kv
    delete fcv
}

//! the ring positions a block of `rows` at `pos0` attends in a ring of `w` slots: from the oldest position its last row still
//! sees (or the oldest the ring holds valid) up to the context's end
def private ring_span(q : DflashSeq; pos0, rows, w : int64) : tuple<lo : int64; nctx : int64> => dflash_span(q.valid_lo, q.ctx, pos0, rows, w)

//! ... of a context valid from `valid_lo` and committed to `ctx`
def dflash_span(valid_lo, ctx, pos0, rows, w : int64) : tuple<lo : int64; nctx : int64> {
    let lo = max(valid_lo, max(0l, pos0 + rows - 1l - (w - 1l)))
    return (lo = lo, nctx = max(0l, ctx - lo))
}

//! the slots of layer `l` in a ring whose dense layers hold `cap`: its window, or `cap`
def dflash_ring_slots(dr : DflashDrafter; l, cap : int64) : int64 => dr.ring.dense[l] ? cap : dr.window

//! layer `l`'s first element in such a ring: the windowed layers back to back, then the dense
def dflash_ring_off(dr : DflashDrafter; l, cap : int64) : int64 {
    let kvd = dr.n_kv * dr.hs
    return dr.ring.dense[l] ? (dr.ring.n_win * dr.window + dr.ring.idx[l] * cap) * kvd : dr.ring.idx[l] * dr.window * kvd
}

def dflash_ring_elems(dr : DflashDrafter; cap : int64) : int64 => (dr.ring.n_win * dr.window + (dr.n_layers - dr.ring.n_win) * cap) * dr.n_kv * dr.hs

//! whether a ring whose dense layers hold `cap` slots must grow before it holds positions under `need`
def dflash_ring_short(dr : DflashDrafter; cap, need : int64) : bool => dr.ring.n_win < dr.n_layers && need > cap

//! the slots a new ring's dense layers hold
def dflash_ring_first(dr : DflashDrafter) : int64 => max(dr.window, dr.ring.first)

//! the dense slots a ring grows to: twice what it held, a new ring's at least
def dflash_ring_grown(dr : DflashDrafter; cap, need : int64) : int64 => max(max(dflash_ring_first(dr), need), cap * 2l)

let DFLASH_RING_SLACK = 64l   //! the slots a device ring's planes carry past the last layer: a step of an attention kernel's 64 keys loads past a layer's last slot (masked)

//! a device ring plane's bytes for dense layers of `cap` slots, its rows halves: the layers, `joined` slots for the block rows a
//! home joins past a dense layer's context, and the slack
def dflash_ring_bytes(dr : DflashDrafter; cap, joined : int64) : int64
    => (dflash_ring_elems(dr, cap) + (joined + DFLASH_RING_SLACK) * dr.n_kv * dr.hs) * 2l

//! the moves a ring makes as its dense layers grow from `old` slots to `cap`: `blk(from, to, n)` a layer, its `n` elements from
//! its first in the old ring to its first in the new, the last layer first - so a ring grown in place writes over no row it has
//! yet to move. A windowed layer stays where it is (`from` == `to`)
def dflash_ring_moves(dr : DflashDrafter; old, cap : int64; blk : block<(from, to, n : int64) : void>) {
    let kvd = dr.n_kv * dr.hs
    var l = dr.n_layers
    while (l > 0l) {
        l--
        invoke(blk, dflash_ring_off(dr, l, old), dflash_ring_off(dr, l, cap), dflash_ring_slots(dr, l, old) * kvd)
    }
}

//! the positions layer `l` attends in a pass whose windowed layers attend `lo .. lo + nctx - 1`: a dense layer from `dlo`
def dflash_layer_span(dr : DflashDrafter; l, lo, nctx, dlo : int64) : tuple<lo : int64; nctx : int64>
    => dr.ring.dense[l] ? (lo = dlo, nctx = lo + nctx - dlo) : (lo = lo, nctx = nctx)

//! a layer's place among the layers of its kind and a new ring's dense slots, as the knobs stand for a pass on a device arm
//! (`device`) or on the CPU's: where the dense reading is off every layer is windowed
def dflash_ring_layout(var dr : DflashDrafter; device : bool = true) {
    dr.ring.dense |> resize(dr.n_layers)
    dr.ring.idx |> resize(dr.n_layers)
    dr.ring.n_win = 0l
    dr.ring.first = g_dflash_dense_reserve
    for (l in range64(dr.n_layers)) {
        dr.ring.dense[l] = l < long_length(dr.dense) && dr.dense[l] && dflash_dense_reading(device)
        dr.ring.idx[l] = dr.ring.dense[l] ? l - dr.ring.n_win : dr.ring.n_win
        dr.ring.n_win += dr.ring.dense[l] ? 0l : 1l
    }
}

//! the CPU arm's ring planes `rk` and `rv` hold positions under `need`: made at the first commit, their dense layers grown from
//! `cap` slots and moved to their new places, the last first. Returns the slots a dense layer holds after
def dflash_ring_reach(dr : DflashDrafter; var rk, rv : array<float>; cap, need : int64) : int64 {
    return cap if (!empty(rk) && !dflash_ring_short(dr, cap, need))
    let grown = dflash_ring_grown(dr, cap, need)
    rk |> reserve_resize(dflash_ring_elems(dr, grown))
    rv |> reserve_resize(dflash_ring_elems(dr, grown))
    dflash_ring_moves(dr, cap, grown) $(from, to, n) {
        return if (from == to)
        var i = n - 1l
        while (i >= 0l) {
            rk[to + i] = rk[from + i]
            rv[to + i] = rv[from + i]
            i--
        }
    }
    return grown
}

//! attention of the block's `rows` q rows (positions pos0 + t) over the ring's positions within the window and the block's own
//! rows (both ways), a head at a time; `k`, `v` the block rows' [rows][kvd]; out [rows][n_heads * hs]
def private block_attention(dr : DflashDrafter; q : DflashSeq; l : int64; qv : array<float>; k, v : array<float>; rows, pos0 : int64;
                            var out : array<float>) {
    let hs = dr.hs
    let kvd = dr.n_kv * dr.hs
    let qd = dr.n_heads * hs
    let w = dflash_ring_slots(dr, l, q.dense_cap)
    let base = dflash_ring_off(dr, l, q.dense_cap)
    let grp = dr.n_heads / dr.n_kv
    let scale = dr.attn_scale
    let span = ring_span(q, pos0, rows, w)
    let lo = span.lo
    let nctx = span.nctx
    let nkeys = nctx + rows
    var sc : array<float>
    sc |> reserve_resize(nkeys)
    for (t in range64(rows)) {
        let qpos = pos0 + t
        for (h in range64(dr.n_heads)) {
            let kh = h / grp
            var mx = -3.0e38
            for (j in range64(nkeys)) {
                let kpos = j < nctx ? lo + j : pos0 + (j - nctx)
                if (qpos - kpos >= w || kpos - qpos >= w || (dr.causal && kpos > qpos)) {
                    sc[j] = -3.0e38
                    continue
                }
                var dot = 0.0
                if (j < nctx) {
                    let kb = base + (kpos % w) * kvd + kh * hs
                    for (i in range64(hs)) {
                        dot += qv[t * qd + h * hs + i] * q.ring_k[kb + i]
                    }
                } else {
                    let kb = (j - nctx) * kvd + kh * hs
                    for (i in range64(hs)) {
                        dot += qv[t * qd + h * hs + i] * k[kb + i]
                    }
                }
                sc[j] = dot * scale
                mx = max(mx, sc[j])
            }
            var sum = 0.0
            for (j in range64(nkeys)) {
                sc[j] = sc[j] <= -1.0e38 ? 0.0 : exp(sc[j] - mx)
                sum += sc[j]
            }
            let inv = 1.0 / sum
            for (i in range64(hs)) {
                out[t * qd + h * hs + i] = 0.0
            }
            for (j in range64(nkeys)) {
                continue if (sc[j] == 0.0)
                let p = sc[j] * inv
                if (j < nctx) {
                    let vb = base + ((lo + j) % w) * kvd + kh * hs
                    for (i in range64(hs)) {
                        out[t * qd + h * hs + i] += p * q.ring_v[vb + i]
                    }
                } else {
                    let vb = (j - nctx) * kvd + kh * hs
                    for (i in range64(hs)) {
                        out[t * qd + h * hs + i] += p * v[vb + i]
                    }
                }
            }
        }
    }
    delete sc
}

//! every head of `rows` rows of `heads` heads in `v` under the norm row at `noff`, then roped at its row's position from `pos0`
def private heads_norm_rope(dr : DflashDrafter; var v : array<float>; heads, noff, rows, pos0 : int64) {
    var tmp : array<float>
    tmp |> reserve_resize(dr.hs)
    for (t in range64(rows)) {
        for (h in range64(heads)) {
            let at = (t * heads + h) * dr.hs
            rms_w(tmp, 0l, v, at, dr.fblob, noff, dr.hs, dr.eps)
            copy_floats(tmp, 0l, v, at, dr.hs)
            rope_head(v, at, dr.hs, pos0 + t, dr.inv_freq)
        }
    }
    delete tmp
}

//! one drafter layer over the block's rows in place
def private block_layer(dr : DflashDrafter; q : DflashSeq; l : int64; var x : array<float>; rows, pos0 : int64) {
    let d = dr.dim
    let qd = dr.n_heads * dr.hs
    let kvd = dr.n_kv * dr.hs
    let projw = dr.v2 ? 2l * dr.conv_k * (d / dr.conv_g) : 0l
    var hn : array<float>
    hn |> reserve_resize(rows * d)
    var dyn : array<float>
    dyn |> reserve_resize(rows * projw)
    for (t in range64(rows)) {
        rms_w(hn, t * d, x, t * d, dr.fblob, dr.attn_norm_offs[l], d, dr.eps)
    }
    if (dr.v2) {
        mm_w(dyn, 0l, dr, dr.aconv_proj[l], hn, 0l, d, projw, rows)
        conv_taps(dr, hn, rows, dyn, dr.aconv_base_offs[l], 0l)
    }
    var qv : array<float>
    qv |> reserve_resize(rows * qd)
    var kv : array<float>
    kv |> reserve_resize(rows * kvd)
    var vv : array<float>
    vv |> reserve_resize(rows * kvd)
    mm_w(qv, 0l, dr, dr.wq[l], hn, 0l, d, qd, rows)
    mm_w(kv, 0l, dr, dr.wk[l], hn, 0l, d, kvd, rows)
    mm_w(vv, 0l, dr, dr.wv[l], hn, 0l, d, kvd, rows)
    if (dr.biased) {
        add_bias_rows(qv, dr.fblob, dr.bq_offs[l], qd, rows)
        add_bias_rows(kv, dr.fblob, dr.bk_offs[l], kvd, rows)
        add_bias_rows(vv, dr.fblob, dr.bv_offs[l], kvd, rows)
    }
    heads_norm_rope(dr, qv, dr.n_heads, dr.qn_offs[l], rows, pos0)
    heads_norm_rope(dr, kv, dr.n_kv, dr.kn_offs[l], rows, pos0)
    var att : array<float>
    att |> reserve_resize(rows * qd)
    block_attention(dr, q, l, qv, kv, vv, rows, pos0, att)
    var o : array<float>
    o |> reserve_resize(rows * d)
    mm_w(o, 0l, dr, dr.wo[l], att, 0l, qd, d, rows)
    if (dr.biased) {
        add_bias_rows(o, dr.fblob, dr.bo_offs[l], d, rows)
    }
    if (dr.v2) {
        conv_taps(dr, o, rows, dyn, dr.aconv_base_offs[l], 1l)
    }
    for (i in range64(rows * d)) {
        x[i] += o[i]
    }
    for (t in range64(rows)) {
        rms_w(hn, t * d, x, t * d, dr.fblob, dr.ffn_norm_offs[l], d, dr.eps)
    }
    if (dr.v2) {
        mm_w(dyn, 0l, dr, dr.fconv_proj[l], hn, 0l, d, projw, rows)
        conv_taps(dr, hn, rows, dyn, dr.fconv_base_offs[l], 0l)
    }
    var g : array<float>
    g |> reserve_resize(rows * dr.hidden)
    var u : array<float>
    u |> reserve_resize(rows * dr.hidden)
    mm_w(g, 0l, dr, dr.w1[l], hn, 0l, d, dr.hidden, rows)
    mm_w(u, 0l, dr, dr.w3[l], hn, 0l, d, dr.hidden, rows)
    for (i in range64(rows * dr.hidden)) {
        g[i] = g[i] / (1.0 + exp(-g[i])) * u[i]
    }
    mm_w(o, 0l, dr, dr.w2[l], g, 0l, dr.hidden, d, rows)
    if (dr.v2) {
        conv_taps(dr, o, rows, dyn, dr.fconv_base_offs[l], 1l)
    }
    for (i in range64(rows * d)) {
        x[i] += o[i]
    }
    delete hn
    delete dyn
    delete qv
    delete kv
    delete vv
    delete att
    delete o
    delete g
    delete u
}

//! the `topk` best logits of a row at `off`, best first under (logit desc, id asc), NaN never taken: ids into ids[dst ..], values
//! into vals[dst ..]; a slot past the row's ids holds -1 under -3.4e38 - the device selector's `MetalDflashTopk` bit for bit
def dflash_top_k_row(logits : array<float>; off, vocab, topk : int64; var ids : array<int64>; var vals : array<float>; dst : int64) {
    for (j in range64(topk)) {
        ids[dst + j] = -1l
        vals[dst + j] = -3.4e38
    }
    let last = dst + topk - 1l
    for (i in range64(vocab)) {
        let v = logits[off + i]
        continue if (!(v > vals[last]))
        var p = last
        while (p > dst && v > vals[p - 1l]) {
            ids[p] = ids[p - 1l]
            vals[p] = vals[p - 1l]
            p--
        }
        ids[p] = i
        vals[p] = v
    }
}

//! a row of the selector's codebook `w` (rank values a token) dequantized off the book planes into out[ooff..), a K-quant
//! row through the engine's plane dequant
def private codebook_row(dr : DflashDrafter; w : DflashW; tok : int64; var out : array<float>; ooff : int64) {
    if (w.fmt != KqFmt.q8) {
        let e = kq_elems(w.fmt)
        let sb0 = (w.off + tok * dr.rank) / e
        for (b in range64(dr.rank / e)) {
            dequant_kq_plane_sb(w.fmt, dr.book_q, dr.book_s, sb0 + b, false, out, ooff + b * e)
        }
        if (w.scale != 0.0) {
            for (i in range64(dr.rank)) {
                out[ooff + i] *= w.scale
            }
        }
        return
    }
    let nb = dr.rank / Q8_BLOCK_ELEMS
    unsafe {
        dequant_q8_blocks(addr<uint8 const?>(dr.book_q[w.off + tok * nb * Q8_BLOCK_BYTES]), nb, addr(out[ooff]))
    }
}

//! the block's input rows: the anchor's token row, then the mask token's - off the trunk's table, through the device where the
//! image carries no CPU planes
def private block_embed(t : Model; dr : DflashDrafter; tok, rows : int64; var x : array<float>) {
    let d = dr.dim
    if (t.metal_blob) {
        var toks : array<int64>
        toks |> reserve_resize(rows)
        toks[0] = tok
        for (r in range64(1l, rows)) {
            toks[r] = dr.mask_id
        }
        verify(mtp_block_device_embed(t, toks, x), "dasLLAMA: the block drafter's device home gathers no token rows on a blob-only image")
        delete toks
        return
    }
    unsafe {
        embed_row(t, tok, addr(x[0]))
        for (r in range64(1l, rows)) {
            embed_row(t, dr.mask_id, addr(x[r * d]))
        }
        if (t.config.embed_scale != 1.0) {
            scale_inplace(addr(x[0]), t.config.embed_scale, rows * d)
        }
    }
}

let private DFLASH_NO_SCORE = -3.4e38   //! an empty candidate slot's score: under every live score and the walk's first best

//! position r's top-k scores into scores[0 .. topk): unary + <A[pred] * H(h_r), B[cand]> summed in ascending i, `arow` holding
//! A[pred]; an empty slot scores DFLASH_NO_SCORE
def private dflash_scores(dr : DflashDrafter; r : int64; arow : array<float>; cids : array<int64>; cvals, hsel : array<float>;
                          var brow : array<float>; var scores : array<float>) {
    let topk = dr.topk
    for (j in range64(topk)) {
        let cand = cids[r * topk + j]
        if (cand < 0l) {
            scores[j] = DFLASH_NO_SCORE
            continue
        }
        codebook_row(dr, dr.sel_next, cand, brow, 0l)
        var sc = cvals[r * topk + j]
        for (i in range64(dr.rank)) {
            sc += arow[i] * hsel[r * dr.rank + i] * brow[i]
        }
        scores[j] = sc
    }
}

//! the selector's walk over `nd` positions from the anchor `tok`: each position's top-k scored, `pick(r, scores)` its slot - the
//! pick and the next position's predecessor, into picks[r + 1]
def private dflash_walk_with(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; var picks : array<int64>;
                             pick : block<(r : int64; scores : array<float>) : int64>) {
    let topk = dr.topk
    var arow, brow, scores : array<float>
    arow |> reserve_resize(dr.rank)
    brow |> reserve_resize(dr.rank)
    scores |> reserve_resize(topk)
    var pred = tok
    for (r in range64(nd)) {
        codebook_row(dr, dr.sel_prev, pred, arow, 0l)
        dflash_scores(dr, r, arow, cids, cvals, hsel, brow, scores)
        pred = cids[r * topk + invoke(pick, r, scores)]
        picks[r + 1l] = pred
    }
    delete arow
    delete brow
    delete scores
}

//! the greedy walk's confidences, a pick's into conf[r] (`dflash_pick_conf`): the host's cut where the picks' walk was the host's too
def dflash_walk_conf(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; var conf : array<float>) {
    var picks : array<int64>
    picks |> resize(nd + 1l)
    conf |> resize(nd)
    dflash_walk_with(dr, tok, nd, cids, cvals, hsel, picks) $(r : int64; scores : array<float>) : int64 {
        let b = dflash_first_best(scores, dr.topk)
        conf[r] = dflash_pick_conf(scores, dr.topk, b)
        return b
    }
    delete picks
}

//! the first slot of `scores[0 .. n)` but `skip` at its maximum (`none` where no slot is left)
def dflash_first_best(scores : array<float>; n : int64; skip : int64 = -1l; none : int64 = 0l) : int64 {
    var best = none
    var bests = -3.0e38
    for (j in range64(n)) {
        if (j != skip && scores[j] > bests) {
            bests = scores[j]
            best = j
        }
    }
    return best
}

//! one greedy walk position on the replay's record: its pick `b` of `scores[0 .. n)`, the best of the other slots and the gap
[cold_path]
def private walk_step_record(cids : array<int64>; scores : array<float>; n, r, b : int64) {
    let runner = dflash_first_best(scores, n, b, -1l)
    let second = runner >= 0l ? scores[runner] : -3.0e38
    g_dflash_walk_steps |> push(DflashWalkStep(pick = cids[r * n + b], runner = runner >= 0l ? cids[r * n + runner] : -1l,
        score = scores[b], margin = scores[b] - second))
}

//! the selector's greedy walk: position r's pick the first best of its top-k scores (`dflash_scores`), the next position's
//! predecessor; the picks into picks[1 .. nd]
def dflash_walk(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; var picks : array<int64>) {
    dflash_walk_with(dr, tok, nd, cids, cvals, hsel, picks) $(_r : int64; scores : array<float>) : int64 {
        let b = dflash_first_best(scores, dr.topk)
        if (g_dflash_walk_steps_on) {
            walk_step_record(cids, scores, dr.topk, _r, b)
        }
        return b
    }
}

//! A sampled draft's pick off one position's `n` candidate scores: their softmax at `temp` into q[qoff .. qoff + n) (an empty
//! slot at 0) and one draw of `rng` over it, the slot back; at `temp` <= 0 a point mass on the first best and no draw
def dflash_soft_pick(scores : array<float>; n : int64; temp : float; var rng : int4&; var q : array<float>; qoff : int64) : int64 {
    for (j in range64(n)) {
        q[qoff + j] = 0.0
    }
    let best = dflash_first_best(scores, n)
    if (temp <= 0.0 || !(scores[best] > DFLASH_NO_SCORE)) {
        q[qoff + best] = 1.0
        return best
    }
    let inv = 1.0 / temp
    var sum = 0.0
    for (j in range64(n)) {
        if (scores[j] > DFLASH_NO_SCORE) {
            q[qoff + j] = exp(max((scores[j] - scores[best]) * inv, -80.0))
            sum += q[qoff + j]
        }
    }
    let inv_sum = 1.0 / sum
    for (j in range64(n)) {
        q[qoff + j] *= inv_sum
    }
    let u = random_float(rng)
    var cdf = 0.0
    var last = best
    for (j in range64(n)) {
        continue if (q[qoff + j] <= 0.0)
        last = j
        cdf += q[qoff + j]
        return j if (u < cdf)
    }
    return last
}

//! the selector's sampled walk: position r's pick drawn from the softmax of its top-k scores at `temp` (`dflash_soft_pick`, `rng`),
//! the next position's predecessor as the greedy walk's; the picks into picks[1 .. nd], each position's q into q[r * topk ..]
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-sampled-drafts")]
def dflash_walk_sampled(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; temp : float; var rng : int4&;
                        var picks : array<int64>; var q : array<float>) {
    q |> reserve_resize(nd * dr.topk)
    dflash_walk_with(dr, tok, nd, cids, cvals, hsel, picks) $(r : int64; scores : array<float>) : int64 {
        return dflash_soft_pick(scores, dr.topk, temp, rng, q, r * dr.topk)
    }
}

//! draft row `qi`'s q recorded off `n` candidates (`ids[ioff ..]` with mass `q[qoff ..]`, the positive ones) as the rejection
//! walk reads it: `s.mtp_q[qi * MTP_Q_CAP ..]`, id ascending, `s.mtp_qn[qi]` entries
def dflash_record_q(var s : Session; qi : int64; ids : array<int64>; ioff : int64; q : array<float>; qoff, n : int64) {
    let base = qi * MTP_Q_CAP
    s.mtp_q |> grow_resize(base + MTP_Q_CAP)
    s.mtp_qn |> grow_resize(qi + 1l)
    var m = 0l
    for (j in range64(min(n, MTP_Q_CAP))) {
        let id = ids[ioff + j]
        continue if (id < 0l || !(q[qoff + j] > 0.0))
        var p = base + m
        while (p > base && s.mtp_q[p - 1l].id > id) {
            s.mtp_q[p] = s.mtp_q[p - 1l]
            p--
        }
        s.mtp_q[p] = SampleCand(id = id, v = q[qoff + j])
        m++
    }
    s.mtp_qn[qi] = m
}

//! the CPU arm of the pass: the block's rows through the layers, the first `nd` draft rows normed, where `classify` the trunk's
//! classifier over them (the device's on a blob-only image) into `logits` ([nd][vocab]), the selector's projection into `hsel`
def private cpu_block_pass(t : Model; var s : Session; dr : DflashDrafter; q : DflashSeq; tok, pos, rows, nd : int64; classify : bool; var logits : array<float>;
                           var hsel : array<float>) {
    let d = dr.dim
    var x : array<float>
    x |> reserve_resize(rows * d)
    block_embed(t, dr, tok, rows, x)
    for (l in range64(dr.n_layers)) {
        block_layer(dr, q, l, x, rows, pos)
    }
    var hn : array<float>
    hn |> reserve_resize(nd * d)
    for (r in range64(nd)) {
        rms_w(hn, r * d, x, (r + 1l) * d, dr.fblob, dr.norm_off, d, dr.eps)
    }
    if (classify) {
        let vocab = t.config.vocab_size
        logits |> reserve_resize(nd * vocab)
        if (t.metal_blob) {   //! no CPU planes: the device's classifier over the drafter's normed rows
            verify(mtp_block_device_cls(t, hn, nd, logits), "dasLLAMA: the block drafter's device home runs no classifier rows on a blob-only image")
        } else {
            mm_b_f(s, logits, t, cls_fmt_of(t), t.wcls_off, hn, d, vocab, nd)
        }
    }
    if (dr.v2) {
        hsel |> reserve_resize(nd * dr.rank)
        mm_w(hsel, 0l, dr, dr.sel_h, hn, 0l, d, dr.rank, nd)
    }
    delete x
    delete hn
}

//! The block drafted from the anchor `tok` at `pos`: the whole block's pass (where its attention runs both ways a shorter
//! block would draft other ids), its first `k` drafts into `s.mtp_vbatch[1 ..]` (the selector's path through each position's
//! top-k under the pairwise scores: greedy, or drawn at the drafter's temperature in a rejection-sampling round with its q
//! recorded), their count back; 0 = the context ring does not reach `pos` (a plain step), or the device pass failed
[no_env]
def private dflash_block_draft(t : Model; var s : Session; tok, pos, k : int64; landed : bool) : int64 {
    let none : array<int64>
    let no_vals : array<float>
    return dflash_block_draft_given(t, s, tok, pos, k, landed, none, no_vals)
}

//! the drafts of `nd` a greedy round keeps under `cut`: every one where no cut is set or the drafter carries no selector
def private dflash_kept_under_cut(dr : DflashDrafter; tok, nd : int64; cids : array<int64>; cvals, hsel : array<float>; cut : float) : int64 {
    return nd if (cut <= 0.0 || !dr.v2)
    var conf : array<float>
    dflash_walk_conf(dr, tok, nd, cids, cvals, hsel, conf)
    let kept = dflash_conf_keep(conf, nd, cut)
    delete conf
    return kept
}

//! ... on the CPU arm with the trunk classifier's candidate lists `given_cids` / `given_cvals` ([nd][topk]) in place of its
//! own classifier where they are not empty (a taped block's replay)
[no_env]
def private dflash_block_draft_given(t : Model; var s : Session; tok, pos, k : int64; landed : bool; given_cids : array<int64>; given_cvals : array<float>) : int64 {
    let dr & = g_dflash
    let given = !empty(given_cids)
    delete g_dflash_land_cids
    delete g_dflash_land_cvals
    let q = seq_of(s)
    g_dflash_land_nd = 0l
    g_dflash_held = false
    g_dflash_held_soft = false
    g_dflash_point_q = false
    return 0l if (q.ctx != pos || k <= 0l)
    let rows = dr.nblock
    let nd = min(k, rows - 1l)
    let vocab = t.config.vocab_size
    let t0 = ref_time_ticks()
    let records_q = mtp_drafts_sampled(s)
    //! a DFlash file's drafts are its rows' best ids at any temperature: point masses in a rejection-sampling round
    let draft_temp = !records_q || !dr.v2 ? 0.0 : g_dflash_draft_temp >= 0.0 ? g_dflash_draft_temp : s.spec_params != null ? deref(s.spec_params).temp : 0.0
    g_dflash_point_q = records_q && draft_temp <= 0.0
    let soft = draft_temp > 0.0
    g_dflash_land_tok = tok
    g_dflash_land_pos = pos
    g_dflash_land_k = k
    verify(!given || (!g_dflash_dev_on && draft_temp <= 0.0 && long_length(given_cids) == nd * dr.topk && long_length(given_cvals) == nd * dr.topk),
        "dasLLAMA: a block's taped candidate lists replay on the CPU arm's greedy selector, [drafts][topk] each")
    let cut = soft ? 0.0 : dflash_round_cut(t)
    if (g_dflash_dev_on && invoke(dev_seams().selects, soft) && (cut <= 0.0 || dev_seams().select_conf || dev_seams().select_depth)) {   // a home whose selector lands no confidence leaves a cut round to the host's walk
        return dflash_device_select(t, s, dr, *q, tok, pos, rows, nd, soft, draft_temp, t0, landed, cut)
    }
    var logits, hsel : array<float>
    if (g_dflash_dev_on) {
        let span = ring_span(*q, pos, rows, g_dflash.window)
        if (!invoke(dev_seams().draft_pass, t, dr, s.uid, tok, pos, rows, nd, span.lo, span.nctx, q.valid_lo, logits, hsel)) {
            to_log(LOG_ERROR, "dasLLAMA: the block drafter's device pass at {pos} failed - the round steps plain\n")
            return 0l
        }
    } else {
        cpu_block_pass(t, s, dr, *q, tok, pos, rows, nd, !given, logits, hsel)
    }
    let t_pass = get_time_usec(t0)
    let topk = dr.topk
    var cids : array<int64>
    var cvals : array<float>
    if (given) {
        cids := given_cids
        cvals := given_cvals
    } else {
        cids |> reserve_resize(nd * topk)
        cvals |> reserve_resize(nd * topk)
        for (r in range64(nd)) {
            dflash_top_k_row(logits, r * vocab, vocab, topk, cids, cvals, r * topk)
        }
    }
    if (g_dflash_taping) {
        g_dflash_land_cids := cids
        g_dflash_land_cvals := cvals
    }
    if (draft_temp > 0.0) {
        var qs : array<float>
        dflash_walk_sampled(dr, tok, nd, cids, cvals, hsel, draft_temp, s.rng, s.mtp_vbatch, qs)
        for (r in range64(nd)) {
            dflash_record_q(s, r, cids, r * topk, qs, r * topk, topk)
        }
        delete qs
    } else {
        dflash_drafts_of_lists(dr, tok, nd, cids, cvals, hsel, s.mtp_vbatch)
    }
    let kept = dflash_kept_under_cut(dr, tok, nd, cids, cvals, hsel, cut)
    if (g_dflash_trace) {
        print("  draft pass {rows} rows, {kept} of {nd} drafts kept: pass {t_pass / 1000} ms, select {(get_time_usec(t0) - t_pass) / 1000} ms\n")
    }
    delete logits
    delete cids
    delete cvals
    delete hsel
    g_dflash_land_nd = kept
    g_dflash_land_rows = rows
    return kept
}

//! the device's own select - the pass and the pick one submission - its `nd` drafts (a held pass's land later) and their
//! count; 0 = the pass failed (the round steps plain). A `landed` draft holds no pass: its caller reads the ids before its verify
def private dflash_device_select(t : Model; var s : Session; dr : DflashDrafter; q : DflashSeq; tok, pos, rows, nd : int64; soft : bool; draft_temp : float; t0 : int64;
                                 landed : bool; cut : float) : int64 {
    let span = ring_span(q, pos, rows, g_dflash.window)
    var cids : array<int64>
    var qs : array<float>
    let depth = dev_seams().select_depth   //! the seat cuts on the device: the round holds its pass
    if (depth) {
        invoke(dev_seams().depth_cut, cut)
    }
    let lands = landed || (cut > 0.0 && !depth)   // a cut round reads its picks' confidences before its verify
    let got = invoke(dev_seams().select_pass, t, dr, s.uid, tok, pos, rows, nd, span.lo, span.nctx, q.valid_lo, !lands && !sel_wanted(s), !lands && !sel_ask_reads_drafts(s), draft_temp,
        s.rng, s.mtp_vbatch, cids, qs)
    if (got == DflashSelect.failed) {
        to_log(LOG_ERROR, "dasLLAMA: the block drafter's device pass at {pos} failed - the round steps plain\n")
        return 0l
    }
    g_dflash_held = got == DflashSelect.held
    g_dflash_held_soft = g_dflash_held && soft
    if (soft && !g_dflash_held) {
        for (r in range64(nd)) {
            dflash_record_q(s, r, cids, r * dr.topk, qs, r * dr.topk, dr.topk)
        }
    }
    let kept = cut > 0.0 && !g_dflash_held && long_length(qs) >= nd ? dflash_conf_keep(qs, nd, cut) : nd
    delete cids
    delete qs
    if (g_dflash_trace && !g_dflash_held) {
        print("  draft pass {rows} rows, {kept} of {nd} drafts kept: pass and {soft ? "drawn" : "greedy"} select {get_time_usec(t0) / 1000} ms on the device\n")
    }
    g_dflash_land_nd = kept
    g_dflash_land_rows = rows
    return kept
}

//! the drafts of a landed round's `nd` (`vbatch[1 ..]`) no verify row ran: a cut applied on the device lands the drafts past
//! its kept depth as -1 (`DflashDeviceSeams.select_depth`)
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-device-depth")]
def dflash_unverified(vbatch : array<int64>; nd : int64) : int64 {
    var n = 0l
    for (r in range64(nd)) {
        n += vbatch[r + 1l] < 0l ? 1l : 0l
    }
    return n
}

//! the round's land, after its verify: a held pass's picks into `s.mtp_vbatch[1 ..]` (a failed one's as -1, which the walk
//! accepts none of), then the round's drafts onto the record; once a draft, a second call lands nothing
[no_env]
def private dflash_land(var s : Session) {
    let nd = g_dflash_land_nd
    return if (nd <= 0l)
    g_dflash_land_nd = 0l
    if (g_dflash_held) {
        g_dflash_held = false
        var cids : array<int64>
        var qs : array<float>
        let ms = invoke(dev_seams().land, s.mtp_vbatch, nd, s.rng, cids, qs)
        if (ms < 0.0lf) {
            to_log(LOG_ERROR, "dasLLAMA: the block drafter's held device pass failed - its {nd} drafts stand rejected\n")
            for (r in range64(nd)) {
                s.mtp_vbatch[r + 1l] = -1l
            }
        } else {
            s.mtp_drafted -= dflash_unverified(s.mtp_vbatch, nd)   //! the round drafted the ones its verify ran
            if (g_dflash_held_soft) {
                let topk = g_dflash.topk
                for (r in range64(nd)) {
                    dflash_record_q(s, r, cids, r * topk, qs, r * topk, topk)
                }
            }
            if (g_dflash_trace) {
                print("  draft pass {g_dflash_land_rows} rows, {nd} drafts: pass and select {ms} ms on the GPU, held for the verify\n")
            }
        }
        g_dflash_held_soft = false
        delete cids
        delete qs
    }
    if (g_dflash_point_q) {
        g_dflash_point_q = false
        let one <- [1.0]
        for (r in range64(nd)) {
            dflash_record_q(s, r, s.mtp_vbatch, r + 1l, one, 0l, 1l)
        }
    }
    if (g_dflash_record) {
        g_dflash_recorded |> reserve(long_length(g_dflash_recorded) + nd)
        for (r in range64(nd)) {
            g_dflash_recorded |> push(s.mtp_vbatch[r + 1l])
        }
    }
    if (g_dflash_taping) {
        tape_drafts(s, g_dflash_land_tok, g_dflash_land_pos, g_dflash_land_k, nd, 0l)
    }
}
