options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_mtp_gemma shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_common   // Model/Session, embed_row, the KV-cache row accessors
require dasllama/dasllama_gguf     // the container reader (+ f16_to_f32 through its public re-export)
require dasllama/dasllama_math     // rmsnorm / geglu / softmax / rope_scaled_neox_tab
require dasllama/dasllama_rope     // build_rope_tabs — the anchor's two RoPE class rows
require dasllama/dasllama_convert  // dot_q8_blocks: the Q8_0 blob rows' dot
require dasllama/dasllama_image   // load_through_image, cache_via_image: the drafter's one load
require dasllama/dasllama_layout   // q8_repack: the discrete lanes' mint form
require daslib/apply   // finalize: every plane released
require daslib/archive   // serialize_image_meta
require daslib/fio
require daslib/strings_boost   // trim_suffix — the sidecar name stem
require strings
require math

// The gemma-4 assistant drafter ("gemma4-assistant"): a 4-layer Q-only head that borrows the
// TARGET trunk's K/V at two capture layers and drafts k tokens at ONE frozen anchor position.
// This file owns the sidecar's image, its loader and the CPU reference forward; the GPU encoders consume
// the same `GemmaDrafter` struct.

//! A drafter layer's capture layer in the target: `layer[l]` NEGATIVE until bound (-2 the target's last sliding layer, -1
//! its last global), absolute once `gemma_drafter_bind_target` sets `bound`. The attach's, outside the image
struct GemmaKvBind {
    layer : array<int64>
    bound : bool
}

//! The drafter served from its home's image (`ARCHITECTURE_IMAGE_GPU_PLANES.md#assistant-drafter-image`). A host lane's `blob`
//! is the sidecar's Q8_0 blocks verbatim (34 bytes a 32 elements, each tensor 32-byte aligned; `*_off` its BYTE offsets),
//! a discrete lane's `dq` / `ds` the device form (`dev_base` a GEMV site's first block); `fblob` the f32 rows (ELEMENT offsets)
struct GemmaDrafter {
    ok : bool
    why : string
    fmt : KqFmt                 //! the weight planes' format, tagged from the sidecar's disk type - the GEMV sites read it
    dim : int64
    tdim : int64
    hidden : int64
    vocab : int64
    n_layers : int64
    n_heads : int64
    eps : float
    sliding_window : int64
    rope_theta : float
    rope_theta_swa : float
    hs : array<int64>
    kvh : array<int64>
    sliding : array<bool>
    kv : GemmaKvBind            //! the attach's capture layers, outside the image
    lane : string               //! the image lane the planes are laid for
    layer_scale : array<float>
    blob : array<uint8>
    pre_proj_off : int64
    post_proj_off : int64
    tok_emb_off : int64
    wq_offs : array<int64>
    wo_offs : array<int64>
    w1_offs : array<int64>
    w3_offs : array<int64>
    w2_offs : array<int64>
    fblob : array<float>
    out_norm_off : int64
    rope_freqs_off : int64
    rope_freqs_n : int64
    attn_norm_offs : array<int64>
    post_attn_norm_offs : array<int64>
    ffn_norm_offs : array<int64>
    post_ffn_norm_offs : array<int64>
    q_norm_offs : array<int64>
    dq : array<uint8>           //! a discrete lane's Q8_0 planes in the device form: 32 quant bytes a block
    ds : array<uint8>           //! ... and an f16 scale a block
    dev_base : array<int64>     //! ... each GEMV site's first block, in `q8_tensors`' order
    image_map : void?
    image_bytes : uint64
}

let GEMMA_LANE_CPU = "gemma-assistant-cpu"
let GEMMA_LANE_METAL = "gemma-assistant-metal"
let GEMMA_LANE_VULKAN = "gemma-assistant-vulkan"
let GEMMA_LANE_CUDA = "gemma-assistant-cuda"

//! a lane whose GEMV planes are the discrete homes' device form
def gemma_lane_discrete(lane : string) : bool => lane == GEMMA_LANE_VULKAN || lane == GEMMA_LANE_CUDA

[init]
def private register_gemma_image_tags {
    for (lane in fixed_array(GEMMA_LANE_CPU, GEMMA_LANE_METAL, GEMMA_LANE_VULKAN, GEMMA_LANE_CUDA)) {
        register_image_family_tag(lane, true)   //! config-free: every lane's bytes follow the file and the lane alone
    }
}

//! every plane forgotten or freed, then the image backing released
def finalize(var dr : GemmaDrafter) {
    apply(dr) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            release_plane(field)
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

//! the meta fields `serialize_image_meta` lists, and the three it skips: `kv` is the attach's, `image_map` / `image_bytes` the
//! backing's
let private GEMMA_META_FIELDS = 20 + 3

def private serialize_image_meta(var arch : Archive; var dr : GemmaDrafter) {
    verify(count_meta_fields(dr) == GEMMA_META_FIELDS)
    arch |> serialize_raw(dr.ok)
    arch |> serialize(dr.why)
    arch |> serialize_raw(dr.fmt)
    arch |> serialize_raw(dr.dim)
    arch |> serialize_raw(dr.tdim)
    arch |> serialize_raw(dr.hidden)
    arch |> serialize_raw(dr.vocab)
    arch |> serialize_raw(dr.n_layers)
    arch |> serialize_raw(dr.n_heads)
    arch |> serialize_raw(dr.eps)
    arch |> serialize_raw(dr.sliding_window)
    arch |> serialize_raw(dr.rope_theta)
    arch |> serialize_raw(dr.rope_theta_swa)
    arch |> serialize(dr.lane)
    arch |> serialize_raw(dr.pre_proj_off)
    arch |> serialize_raw(dr.post_proj_off)
    arch |> serialize_raw(dr.tok_emb_off)
    arch |> serialize_raw(dr.out_norm_off)
    arch |> serialize_raw(dr.rope_freqs_off)
    arch |> serialize_raw(dr.rope_freqs_n)
}

[unused_argument(dr)]
def private image_post_load(var dr : GemmaDrafter) {}

//! One drafter step's output: the greedy token, the 2816-wide hidden the NEXT step consumes in
//! the target hidden's slot, and the full-vocab logits the token came from.
struct GemmaDraftOut {
    token : int64
    h_next : array<float>
    logits : array<float>
}

let private GEMMA_DRAFTER_ARCH = "gemma4-assistant"
let private Q8_BLK_BYTES = 34l
let private Q8_BLK_ELEMS = 32l

//! the drafter's q8 GEMV sites as the discrete homes' graphs order them: the three step projections, then five a layer
let G_PRE = 0
let G_POST = 1
let G_CLS = 2
let G_LAYER0 = 3
let G_PER_LAYER = 5

//! layer `l`'s GEMV site `site` (0 q, 1 o, 2 gate, 3 up, 4 down)
def g_layer(l : int64; site : int) : int => G_LAYER0 + int(l) * G_PER_LAYER + site

//! the q8 tensors of the drafter in the planes' order: (byte offset in the GGUF blob, elements) - the GEMV sites' order
def q8_tensors(dr : GemmaDrafter) : array<tuple<boff : int64; n : int64>> {
    var out <- [(boff = dr.pre_proj_off, n = 2l * dr.tdim * dr.dim), (boff = dr.post_proj_off, n = dr.dim * dr.tdim),
        (boff = dr.tok_emb_off, n = dr.dim * dr.vocab)]
    out |> reserve(3l + int64(G_PER_LAYER) * dr.n_layers)
    for (l in range64(dr.n_layers)) {
        let qd = dr.n_heads * dr.hs[l]
        out |> push((boff = dr.wq_offs[l], n = dr.dim * qd))
        out |> push((boff = dr.wo_offs[l], n = qd * dr.dim))
        out |> push((boff = dr.w1_offs[l], n = dr.dim * dr.hidden))
        out |> push((boff = dr.w3_offs[l], n = dr.dim * dr.hidden))
        out |> push((boff = dr.w2_offs[l], n = dr.hidden * dr.dim))
    }
    return <- out
}

// one planned tensor copy: where it lives on disk and where it lands in blob/fblob
struct private DrPlan {
    ti : int
    dst : int64
    n : int64
    q8 : bool
}

// ===== sidecar discovery =====

//! The gemma-4 drafter sidecar beside `model_path` - `mtp-<stem>-Q8_0.gguf` for the quant stem, then for it without `-UD`,
//! then the exact-name `mtp-<basename>`, each only an assistant's file (never a split NextN head), else "" - and never for a
//! path naming a head
[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-attach")]
def gemma_drafter_sidecar(model_path : string) : string {
    let name = base_name(model_path)
    if (name |> starts_with("mtp-")) {
        return ""
    }
    let dir = dir_name(model_path)
    let stem = quant_stem(trim_suffix(name, ".gguf"))
    for (head in [stem, trim_suffix(stem, "-UD")]) {
        let pref = path_join(dir, "mtp-{head}-Q8_0.gguf")
        return pref if (assistant_file(pref))
    }
    let exact = path_join(dir, "mtp-{name}")
    return assistant_file(exact) ? exact : ""
}

def private assistant_file(path : string) : bool => fexist(path) && gguf_is_assistant(path)

// ===== loader =====

def private refuse(var dr : GemmaDrafter; why : string) : bool {
    dr.ok = false
    dr.why = why
    return false
}

// refuse()'s offset-returning twin: -1 is never a valid blob/fblob offset
def private refuse_off(var dr : GemmaDrafter; why : string) : int64 {
    dr.ok = false
    dr.why = why
    return -1l
}

// a tensor's byte base inside the mapped single-shard file
def private tensor_byte_base(m : GGUFMeta; ti : int) : int64 => m.data_offset + m.tensors[ti].offset

// plan one tensor: presence, on-disk type and element count all have to match, or the load refuses
def private plan_tensor(var dr : GemmaDrafter; m : GGUFMeta; var plans : array<DrPlan>;
                        var bcur : int64&; var fcur : int64&;
                        name : string; want_n : int64; q8 : bool) : int64 {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        return refuse_off(dr, "missing tensor '{name}'")
    }
    let want_type = q8 ? GGML_TYPE_Q8_0 : GGML_TYPE_F32
    if (m.tensors[ti].ggml_type != want_type) {
        return refuse_off(dr, "tensor '{name}' is {ggml_type_name(m.tensors[ti].ggml_type)}, expected {ggml_type_name(want_type)}: the drafter serves a Q8_0 sidecar alone")
    }
    if (q8) {
        dr.fmt = gguf_kq_fmt_of_type(m.tensors[ti].ggml_type)
    }
    if (m.tensors[ti].n_elem != want_n) {
        return refuse_off(dr, "tensor '{name}' has {m.tensors[ti].n_elem} elements, expected {want_n}")
    }
    if (q8 && want_n % Q8_BLK_ELEMS != 0l) {
        return refuse_off(dr, "tensor '{name}' element count {want_n} is not a whole Q8_0 block")
    }
    var off = 0l
    if (q8) {
        off = bcur
        bcur += ((want_n / Q8_BLK_ELEMS) * Q8_BLK_BYTES + 31l) / 32l * 32l
    } else {
        off = fcur
        fcur += want_n
    }
    plans |> emplace(DrPlan(ti = ti, dst = off, n = want_n, q8 = q8))
    return off
}

//! the drafter owns no K/V projection: a stray k/v weight is a hard refusal, never a silent drop
def private has_stray_kv(m : GGUFMeta) : string {
    for (ti in range(length(m.tensors))) {
        let n = m.tensors[ti].name
        if (find(n, "attn_k") >= 0 || find(n, "attn_v") >= 0) {
            return n
        }
    }
    return ""
}

def private read_drafter_meta(var dr : GemmaDrafter; m : GGUFMeta; bytes : array<uint8> | #) : bool {
    if (!gguf_has(m, "general.architecture")) {
        return refuse(dr, "no general.architecture (not a GGUF model file)")
    }
    let arch = gguf_str(m, bytes, "general.architecture")
    if (arch != GEMMA_DRAFTER_ARCH) {
        return refuse(dr, "architecture is '{arch}', expected '{GEMMA_DRAFTER_ARCH}'")
    }
    let stray = has_stray_kv(m)
    if (!empty(stray)) {
        return refuse(dr, "checkpoint carries '{stray}': every drafter layer is kv-shared by construction")
    }
    let p = "{GEMMA_DRAFTER_ARCH}."
    var need <- ["block_count", "embedding_length", "embedding_length_out", "feed_forward_length",
                 "attention.head_count", "attention.head_count_kv", "attention.sliding_window",
                 "attention.sliding_window_pattern", "attention.key_length", "attention.key_length_swa",
                 "attention.layer_norm_rms_epsilon", "rope.freq_base", "rope.freq_base_swa"]
    for (k in need) {
        if (!gguf_has(m, "{p}{k}")) {
            return refuse(dr, "missing metadata key '{p}{k}'")
        }
    }
    dr.n_layers = gguf_int(m, bytes, "{p}block_count")
    dr.dim = gguf_int(m, bytes, "{p}embedding_length")
    dr.tdim = gguf_int(m, bytes, "{p}embedding_length_out")
    dr.hidden = gguf_int(m, bytes, "{p}feed_forward_length")
    dr.n_heads = gguf_int(m, bytes, "{p}attention.head_count")
    dr.sliding_window = gguf_int(m, bytes, "{p}attention.sliding_window")
    dr.eps = gguf_f32(m, bytes, "{p}attention.layer_norm_rms_epsilon")
    dr.rope_theta = gguf_f32(m, bytes, "{p}rope.freq_base")
    dr.rope_theta_swa = gguf_f32(m, bytes, "{p}rope.freq_base_swa")
    if (dr.n_layers <= 0l || dr.dim <= 0l || dr.tdim <= 0l || dr.hidden <= 0l || dr.n_heads <= 0l) {
        return refuse(dr, "degenerate geometry (layers {dr.n_layers} dim {dr.dim} out {dr.tdim})")
    }
    if (dr.tdim == dr.dim) {
        return refuse(dr, "embedding_length_out equals embedding_length: this is not a drafter head")
    }
    let hs_full = gguf_int(m, bytes, "{p}attention.key_length")
    let hs_swa = gguf_int(m, bytes, "{p}attention.key_length_swa")
    if (!gguf_is_array(m, "{p}attention.head_count_kv")
        || !gguf_is_array(m, "{p}attention.sliding_window_pattern")) {
        return refuse(dr, "head_count_kv / sliding_window_pattern must be per-layer arrays")
    }
    var kvh <- gguf_int_array(m, bytes, "{p}attention.head_count_kv")
    let pat <- gguf_int_array(m, bytes, "{p}attention.sliding_window_pattern")
    if (long_length(kvh) != dr.n_layers || long_length(pat) != dr.n_layers) {
        return refuse(dr, "per-layer arrays are {long_length(kvh)}/{long_length(pat)} long, expected {dr.n_layers}")
    }
    dr.kvh <- kvh
    dr.hs |> reserve(dr.n_layers)
    dr.sliding |> reserve(dr.n_layers)
    for (l in range64(dr.n_layers)) {
        let sl = pat[l] != 0l
        dr.sliding |> push(sl)
        dr.hs |> push(sl ? hs_swa : hs_full)
        if (dr.kvh[l] <= 0l || dr.n_heads % dr.kvh[l] != 0l) {
            return refuse(dr, "layer {l}: {dr.n_heads} q heads do not divide over {dr.kvh[l]} kv heads")
        }
    }
    let temb = gguf_find_tensor(m, "token_embd.weight")
    if (temb < 0 || length(m.tensors[temb].dims) < 2) {
        return refuse(dr, "missing or malformed token_embd.weight")
    }
    dr.vocab = m.tensors[temb].dims[1]
    return true
}

def private plan_drafter(var dr : GemmaDrafter; m : GGUFMeta; var plans : array<DrPlan>;
                         var nblob : int64&; var nfblob : int64&) : bool {
    var b = 0l
    var f = 0l
    dr.pre_proj_off = plan_tensor(dr, m, plans, b, f, "nextn.pre_projection.weight", 2l * dr.tdim * dr.dim, true)
    dr.post_proj_off = plan_tensor(dr, m, plans, b, f, "nextn.post_projection.weight", dr.dim * dr.tdim, true)
    dr.tok_emb_off = plan_tensor(dr, m, plans, b, f, "token_embd.weight", dr.dim * dr.vocab, true)
    dr.out_norm_off = plan_tensor(dr, m, plans, b, f, "output_norm.weight", dr.dim, false)
    dr.wq_offs |> reserve(dr.n_layers)
    dr.wo_offs |> reserve(dr.n_layers)
    dr.w1_offs |> reserve(dr.n_layers)
    dr.w3_offs |> reserve(dr.n_layers)
    dr.w2_offs |> reserve(dr.n_layers)
    dr.attn_norm_offs |> reserve(dr.n_layers)
    dr.post_attn_norm_offs |> reserve(dr.n_layers)
    dr.ffn_norm_offs |> reserve(dr.n_layers)
    dr.post_ffn_norm_offs |> reserve(dr.n_layers)
    dr.q_norm_offs |> reserve(dr.n_layers)
    for (l in range64(dr.n_layers)) {
        let hs = dr.hs[l]
        let qd = dr.n_heads * hs
        dr.wq_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.attn_q.weight", dr.dim * qd, true))
        dr.wo_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.attn_output.weight", qd * dr.dim, true))
        dr.w1_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.ffn_gate.weight", dr.dim * dr.hidden, true))
        dr.w3_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.ffn_up.weight", dr.dim * dr.hidden, true))
        dr.w2_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.ffn_down.weight", dr.hidden * dr.dim, true))
        dr.attn_norm_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.attn_norm.weight", dr.dim, false))
        dr.post_attn_norm_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.post_attention_norm.weight", dr.dim, false))
        dr.ffn_norm_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.ffn_norm.weight", dr.dim, false))
        dr.post_ffn_norm_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.post_ffw_norm.weight", dr.dim, false))
        dr.q_norm_offs |> push(plan_tensor(dr, m, plans, b, f, "blk.{l}.attn_q_norm.weight", hs, false))
        if (!empty(dr.why)) {
            return false
        }
    }
    // rope_freqs rides the full-attention class only; a drafter with no full layer never reads it
    let rfi = gguf_find_tensor(m, "rope_freqs.weight")
    if (rfi >= 0) {
        dr.rope_freqs_n = m.tensors[rfi].n_elem
        dr.rope_freqs_off = plan_tensor(dr, m, plans, b, f, "rope_freqs.weight", dr.rope_freqs_n, false)
    } else {
        dr.rope_freqs_off = -1l
    }
    if (!empty(dr.why)) {
        return false
    }
    dr.layer_scale |> reserve(dr.n_layers)
    nblob = b
    nfblob = f
    return true
}

//! The discrete homes' device form of the sidecar's Q8_0 tensor `ti`, the one writer of the Vulkan and CUDA lanes: the file's
//! blocks split (`q8_repack`) into `dq` (32 quant bytes a block) and `ds` (an f16 scale a block); its first block back
[mint_only(root = true, description = "this mints a Gemma assistant drafter tensor's discrete-home device form")]
def private gemma_dev_w(var dr : GemmaDrafter; m : GGUFMeta; bytes : array<uint8> | #; ti : int; n : int64) : int64 {
    var raw : array<uint8>
    gguf_read_tensor_raw(m, bytes, m.tensors[ti].name, raw)
    var @exact_size tq : array<uint8>
    var @exact_size ts : array<uint16>
    var tensor <- [(boff = 0l, n = n)]
    var qb <- q8_repack(raw, tensor, tq, ts)
    let base = long_length(dr.dq) / Q8_BLK_ELEMS
    dr.dq |> push_from(tq)
    let s0 = long_length(dr.ds)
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

//! the planned tensors into the lane's planes: a host lane's Q8_0 blocks verbatim into `blob`, a discrete lane's through
//! `gemma_dev_w`; the f32 rows into `fblob` on every lane
def private copy_planned(var dr : GemmaDrafter; m : GGUFMeta; bytes : array<uint8> | #;
                         plans : array<DrPlan>; nblob, nfblob : int64) {
    let dev = gemma_lane_discrete(dr.lane)
    if (!dev) {
        dr.blob |> reserve(nblob)
        dr.blob |> resize(nblob)
    }
    dr.fblob |> reserve(nfblob)
    dr.fblob |> resize(nfblob)
    for (pl in plans) {
        if (pl.q8 && dev) {
            dr.dev_base |> push(gemma_dev_w(dr, m, bytes, pl.ti, pl.n))
        } elif (pl.q8) {
            let nbytes = (pl.n / Q8_BLK_ELEMS) * Q8_BLK_BYTES
            unsafe {
                memcpy(addr<void?>(dr.blob[pl.dst]), addr<void?>(bytes[tensor_byte_base(m, pl.ti)]), nbytes)
            }
        } else {
            gguf_read_tensor_f32(m, bytes, m.tensors[pl.ti].name, dr.fblob, pl.dst, pl.n)
        }
    }
}

//! what an armed resident driver holds of the trunk, as a discrete home's attach reads it (`drafter_trunk_why`)
struct public DrafterTrunk {
    served : bool               //! the resident driver serves the trunk whole
    hc : bool                   //! a hyper-connection trunk
    emb_table : bool            //! the device holds a token table to gather the seed rows from
    assist_rows : int64         //! the rows the N-row token command takes (`gpu_resident_assist_rows`)
    own_kv : array<bool>        //! per trunk layer: it keeps K/V rows of its own on the device
}

//! why the `home` (the word in the refusal: "Vulkan", "CUDA") resident driver holding `f` cannot take the drafter ("" = it can):
//! the device must hold the trunk whole on the resident driver, gather its token table, run the N-row command a round's verify
//! rides, and hold the capture layers' K/V rows itself
def public drafter_trunk_why(home : string; f : DrafterTrunk; dr : GemmaDrafter) : string {
    if (!f.served) {
        return "the {home} resident driver does not serve the trunk whole (the load log names why)"
    }
    if (f.hc) {
        return "a hyper-connection trunk"
    }
    if (!f.emb_table) {
        return "the device holds no token table to gather the seed rows from"
    }
    if (f.assist_rows < 2l) {
        return "the N-row token command declined the trunk (its line above), and the round's verify rides it"
    }
    for (l in range64(dr.n_layers)) {
        let kvl = dr.kv.layer[l]
        if (kvl < 0l || kvl >= long_length(f.own_kv) || !f.own_kv[kvl]) {
            return "the capture layer {kvl} keeps no K/V rows of its own on the device"
        }
    }
    return ""
}

//! Resolve `kv.layer` against the target's layer count: a sliding drafter layer reads the target's
//! LAST sliding layer (n_layers-2), a full one its last global layer (n_layers-1). Idempotent.
def gemma_drafter_bind_target(var dr : GemmaDrafter; target_n_layers : int64) {
    if (dr.kv.bound || target_n_layers <= 2l) {
        return
    }
    for (l in range64(dr.n_layers)) {
        dr.kv.layer[l] = target_n_layers + dr.kv.layer[l]
    }
    dr.kv.bound = true
}

//! Why the drafter `dr` cannot serve the trunk `t` ("" = it can): a per-layer-embedding trunk (the E-series) has no sidecar and
//! its verify rows need the side input the draft ids index; the trunk's hidden is the drafter's `tdim`; and each drafter layer's
//! capture layer - the trunk's last of its attention class - carries the drafter's head size and kv heads. Every attach asks it.
[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-attach")]
def gemma_drafter_target_why(t : Model; dr : GemmaDrafter) : string {
    let c = t.config
    let miss = gemma_drafter_target_miss(t, dr)
    return "" if (miss == TARGET_OK)
    return "the trunk carries per-layer embeddings (an E-series model), and no drafter sidecar for one exists" if (miss == TARGET_MISS_PLE)
    return "the trunk's hidden is {c.dim} wide, the drafter reads {dr.tdim}" if (miss == TARGET_MISS_DIM)
    return "the trunk has {c.n_layers} layers, short of the two capture layers" if (miss == TARGET_MISS_LAYERS)
    let l = miss - TARGET_MISS_CAPTURE
    let kvl = gemma_drafter_capture_layer(c, dr, l)
    return "drafter layer {l} reads trunk layer {kvl}, which is {layer_n_kv_heads(c, kvl)}x{layer_head_size(c, kvl)} sliding {layer_is_sliding(c, kvl)} - the drafter wants {dr.kvh[l]}x{dr.hs[l]} sliding {dr.sliding[l]}"
}

let private TARGET_OK = 0l
let private TARGET_MISS_PLE = 1l
let private TARGET_MISS_DIM = 2l
let private TARGET_MISS_LAYERS = 3l
let private TARGET_MISS_CAPTURE = 4l   //! plus the drafter layer whose capture layer misses

//! the trunk layer drafter layer `l` captures
def private gemma_drafter_capture_layer(c : Config; dr : GemmaDrafter; l : int64) : int64 => dr.kv.bound ? dr.kv.layer[l] : c.n_layers + dr.kv.layer[l]

//! the clause of the target check `t` misses for `dr`, `TARGET_OK` where it misses none
def private gemma_drafter_target_miss(t : Model; dr : GemmaDrafter) : int64 {
    let c = t.config
    return TARGET_MISS_PLE if (has_ple(c))
    return TARGET_MISS_DIM if (dr.tdim != c.dim)
    return TARGET_MISS_LAYERS if (c.n_layers <= 2l)
    for (l in range64(dr.n_layers)) {
        let kvl = gemma_drafter_capture_layer(c, dr, l)
        if (layer_is_sliding(c, kvl) != dr.sliding[l] || layer_head_size(c, kvl) != dr.hs[l] || layer_n_kv_heads(c, kvl) != dr.kvh[l]) {
            return TARGET_MISS_CAPTURE + l
        }
    }
    return TARGET_OK
}

//! `t` is a trunk of `dr`'s target geometry: the attach's check as a word, for a caller that wants no text
def gemma_drafter_targets(t : Model; dr : GemmaDrafter) : bool => gemma_drafter_target_miss(t, dr) == TARGET_OK

var private g_gemma_mints = 0l

//! the drafter mints this process ran: a load that maps its image adds none
def gemma_drafter_mints() : int64 => g_gemma_mints

//! The drafter at `path` minted for `lane` straight from the sidecar, owning its planes; `ok` false names why it refused
def private mint_gemma_drafter(path, lane : string) : GemmaDrafter {
    g_gemma_mints++
    var dr <- GemmaDrafter(lane = lane)
    if (!fexist(path)) {
        dr.why = "no such file: '{path}'"
        return <- dr
    }
    fopen(path, "rb") $(f) {
        if (f == null) {
            dr.why = "cannot open '{path}'"
            return
        }
        fmap(f) $(var bytes : array<uint8>#) {
            if (long_length(bytes) < 24l) {
                dr.why = "'{path}' is too short to be a GGUF file"
                return
            }
            if (!(int(bytes[0]) == 'G' && int(bytes[1]) == 'G' && int(bytes[2]) == 'U' && int(bytes[3]) == 'F')) {
                dr.why = "'{path}' has no GGUF magic"
                return
            }
            var m <- parse_gguf_meta(bytes)
            if (read_drafter_meta(dr, m, bytes)) {
                var plans : array<DrPlan>
                var nblob = 0l
                var nfblob = 0l
                if (plan_drafter(dr, m, plans, nblob, nfblob)) {
                    copy_planned(dr, m, bytes, plans, nblob, nfblob)
                    for (l in range64(dr.n_layers)) {
                        var inscope sc : array<float>
                        sc |> resize(1)
                        gguf_read_tensor_f32(m, bytes, "blk.{l}.layer_output_scale.weight", sc, 0l, 1l)
                        dr.layer_scale |> push(sc[0])
                    }
                    dr.ok = true
                }
            }
        }
    }
    return <- dr
}

//! The gemma-4 assistant drafter at `path` served from its `lane` image, minted from the sidecar where the image is missing.
//! Never panics: a refusal - a wrong architecture, a missing or non-Q8_0 weight, a stray K/V tensor - lands as `ok = false`
//! plus a `why`, owning nothing. `target_n_layers > 0` binds `kv` in the same call.
[arch(at="../ARCHITECTURE_IMAGE_GPU_PLANES.md#assistant-drafter-image")]
def load_gemma_drafter(path : string; target_n_layers : int64 = 0l; lane : string = GEMMA_LANE_CPU) : GemmaDrafter {
    var dr <- load_through_image(path, lane, "gemma drafter", "source drafter gguf", type<GemmaDrafter>, $(img : string; var out : GemmaDrafter) {
        var built <- mint_gemma_drafter(path, lane)
        if (!built.ok) {
            out <- built   // nolint:PERF030 - `out` is the load's fresh carrier
            return false
        }
        return cache_via_image(built, out, img, lane)
    }, $(t : GemmaDrafter) => t.lane == lane, $ [unused_argument(t, src)] (t : GemmaDrafter; src : string) {})
    if (dr.ok) {
        dr.kv.layer <- [for (sl in dr.sliding); sl ? -2l : -1l]
    }
    if (dr.ok && target_n_layers > 0l) {
        gemma_drafter_bind_target(dr, target_n_layers)
    }
    return <- dr
}

//! `dr`'s geometry and capture layers alone, owning every array it holds: what a discrete home keeps once the planes are on
//! the device, so no host copy of a weight stays beside the device's
def gemma_drafter_shape(dr : GemmaDrafter) : GemmaDrafter {
    var s <- GemmaDrafter(ok = dr.ok, fmt = dr.fmt, dim = dr.dim, tdim = dr.tdim, hidden = dr.hidden, vocab = dr.vocab,
        n_layers = dr.n_layers, n_heads = dr.n_heads, eps = dr.eps, sliding_window = dr.sliding_window, rope_theta = dr.rope_theta,
        rope_theta_swa = dr.rope_theta_swa, pre_proj_off = dr.pre_proj_off, post_proj_off = dr.post_proj_off,
        tok_emb_off = dr.tok_emb_off, out_norm_off = dr.out_norm_off, rope_freqs_off = dr.rope_freqs_off, rope_freqs_n = dr.rope_freqs_n)
    s.why = clone_string(dr.why)
    s.lane = clone_string(dr.lane)
    s.hs := dr.hs
    s.kvh := dr.kvh
    s.sliding := dr.sliding
    s.kv.layer := dr.kv.layer
    s.kv.bound = dr.kv.bound
    s.layer_scale := dr.layer_scale
    s.wq_offs := dr.wq_offs
    s.wo_offs := dr.wo_offs
    s.w1_offs := dr.w1_offs
    s.w3_offs := dr.w3_offs
    s.w2_offs := dr.w2_offs
    s.attn_norm_offs := dr.attn_norm_offs
    s.post_attn_norm_offs := dr.post_attn_norm_offs
    s.ffn_norm_offs := dr.ffn_norm_offs
    s.post_ffn_norm_offs := dr.post_ffn_norm_offs
    s.q_norm_offs := dr.q_norm_offs
    s.dev_base := dr.dev_base
    return <- s
}

[init]
def private gemma_drafter_sidecar_init {
    register_mtp_sidecar(@@gemma_drafter_sidecar)
}

// ===== CPU reference forward =====

//! One Q8_0 row dot over a 34-byte-block blob: row `row` of a `[rows x n]` weight at BYTE offset
//! `boff`, against the first `n` floats of `x`.
def dot_q8_blob(blob : array<uint8>; boff, row, n : int64; x : array<float>) : float {
    let nb = n / Q8_BLK_ELEMS
    unsafe {
        return dot_q8_blocks(addr<uint8 const?>(blob[boff + row * nb * Q8_BLK_BYTES]), nb, addr<float const?>(x[0]))
    }
}

// y[0..d) = W . x, W stored as d rows of n inputs in the 34-byte-block blob
def private mv_q8_blob(var y : array<float>; blob : array<uint8>; boff : int64; x : array<float>; n, d : int64) {
    for (r in range64(d)) {
        y[r] = dot_q8_blob(blob, boff, r, n, x)
    }
}

//! the GEMV's input under `q8`: its first `n` through the Q8_0 activation quantizer and back - the row a device requant feeds
def private q8_feed(var x : array<float>; n : int64; q8 : bool; var xq : array<int8>; var xs : array<float>) {
    return if (!q8)
    requant_rows_q8_sized(x, n, 1l, xq, xs)
    for (i in range64(n)) {
        x[i] = float(xq[i]) * xs[i / KQ_B32_ELEMS]
    }
}

def private rms_f(var o : array<float>; x : array<float>; w : array<float>; woff, n : int64; eps : float) {
    unsafe {
        rmsnorm(addr(o[0]), addr<float const?>(x[0]), addr<float const?>(w[woff]), n, eps)
    }
}

//! The target trunk's hidden that the drafter's `pre_projection` consumes, read after a decode
//! step at the last position. `post_norm` picks the reading: true applies the trunk's final RMS
//! norm, false returns the last decoder layer's output unnormed. The two are different tensors.
def gemma_target_hidden(t : Model; var s : Session; post_norm : bool; var dst : array<float>) {
    let dim = t.config.dim
    dst |> resize(dim)
    if (post_norm) {
        rms_at(dst, t, t.rms_final_off, s.x, dim)
    } else {
        copy_floats(s.x, 0l, dst, 0l, dim)
    }
}

[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-step")]
def private drafter_rope_row(dr : GemmaDrafter; var cosr : array<float>; var sinr : array<float>;
                             var ff : array<float>; anchor, hs : int64; slid : bool) {
    let theta = slid ? dr.rope_theta_swa : dr.rope_theta
    let use_ff = !slid && dr.rope_freqs_off >= 0l
    if (use_ff && long_length(ff) != dr.rope_freqs_n) {
        ff |> resize(dr.rope_freqs_n)
        copy_floats(dr.fblob, dr.rope_freqs_off, ff, 0l, dr.rope_freqs_n)
    }
    build_rope_tabs(cosr, sinr, theta, 1.0, 1.0, ff, use_ff, anchor, 1l, hs)
}

[arch(at="../ARCHITECTURE_GPU_MTP_ASSISTANT.md#assistant-drafter-step")]
def private drafter_attention(t : Model; var s : Session; dr : GemmaDrafter; l, anchor : int64;
                              q : array<float>; var attn : array<float>; var scores : array<float>;
                              var kvrow : array<float>) {
    let c = t.config
    let kvl = dr.kv.layer[l]
    let hs = dr.hs[l]
    if (layer_head_size(c, kvl) != hs || layer_n_kv_heads(c, kvl) != dr.kvh[l]) {
        panic("gemma drafter layer {l}: target layer {kvl} is {layer_n_kv_heads(c, kvl)}x{layer_head_size(c, kvl)}, drafter wants {dr.kvh[l]}x{hs}")
    }
    let kv_dim = layer_kv_dim(c, kvl)
    let kv_mul = dr.n_heads / dr.kvh[l]
    let lo = dr.sliding[l] ? max(0l, anchor - dr.sliding_window + 1l) : 0l
    let cnt = anchor - lo
    let kcl = kv_layer_kbase(s, kvl, c.seq_len)
    let vcl = kv_layer_vbase(s, kvl, c.seq_len)
    for (hq in range64(dr.n_heads)) {
        let qoff = hq * hs
        let sub = (hq / kv_mul) * hs
        for (j in range64(lo, anchor)) {
            let prow = kv_phys_row(s, j)
            kv_load_row(kcl, s.kv_dtype_k, kv_dim, prow, sub, hs, unsafe(addr(kvrow[0])))
            var acc = 0.0
            for (i in range64(hs)) {
                acc += q[qoff + i] * kvrow[i]
            }
            scores[j - lo] = acc
        }
        softmax(scores, cnt)
        for (i in range64(hs)) {
            attn[qoff + i] = 0.0
        }
        for (j in range64(lo, anchor)) {
            let prow = kv_phys_row(s, j)
            kv_load_row(vcl, s.kv_dtype_v, kv_dim, prow, sub, hs, unsafe(addr(kvrow[0])))
            let w = scores[j - lo]
            for (i in range64(hs)) {
                attn[qoff + i] += w * kvrow[i]
            }
        }
    }
}

//! The drafter's CPU oracle, not a serving rail (it sizes its scratch per call): one step at `anchor` (the target's n_past;
//! the query sees the target keys [0, anchor)) from `tok` and target hidden `h` into `out` (token, logits, next h);
//! `q8_feed` rounds every GEMV's input through the Q8_0 activation quantizer, as a device whose GEMVs read Q8_0 rows does.
[cold_path]
def gemma_draft_step_cpu(t : Model; var s : Session; dr : GemmaDrafter; tok : int64;   // nolint:STYLE038 - one forward pass; the phases share the scratch and must stay in order
                         h : array<float>; anchor : int64; var out : GemmaDraftOut; q8_feed : bool = false) {
    if (!dr.ok) {
        panic("gemma_draft_step_cpu: drafter did not load ({dr.why})")
    }
    if (gemma_lane_discrete(dr.lane)) {
        panic("gemma_draft_step_cpu: the {dr.lane} image holds the device form, not the blob the oracle dots")
    }
    if (!dr.kv.bound) {
        panic("gemma_draft_step_cpu: kv.layer is unbound - call gemma_drafter_bind_target first")
    }
    if (long_length(h) < dr.tdim) {
        panic("gemma_draft_step_cpu: hidden is {long_length(h)} wide, expected {dr.tdim}")
    }
    let dim = dr.dim
    let eps = dr.eps
    var xcat : array<float>
    xcat |> reserve_resize(2l * dr.tdim)
    embed_row(t, tok, unsafe(addr(xcat[0])))
    let escale = sqrt(float(dr.tdim))
    for (i in range64(dr.tdim)) {
        xcat[i] *= escale
    }
    copy_floats(h, 0l, xcat, dr.tdim, dr.tdim)
    var xq : array<int8>
    var xs : array<float>
    q8_feed(xcat, 2l * dr.tdim, q8_feed, xq, xs)
    var xin : array<float>
    xin |> reserve_resize(dim)
    mv_q8_blob(xin, dr.blob, dr.pre_proj_off, xcat, 2l * dr.tdim, dim)

    var nrm : array<float>
    nrm |> reserve_resize(dim)
    var o : array<float>
    o |> reserve_resize(dim)
    var x1 : array<float>
    x1 |> reserve_resize(dim)
    var g : array<float>
    g |> reserve_resize(dr.hidden)
    var u : array<float>
    u |> reserve_resize(dr.hidden)
    var maxhs = 0l
    for (v in dr.hs) {
        maxhs = max(maxhs, v)
    }
    var q : array<float>
    q |> reserve_resize(dr.n_heads * maxhs)
    var attn : array<float>
    attn |> reserve_resize(dr.n_heads * maxhs)
    var kvrow : array<float>
    kvrow |> reserve_resize(maxhs)
    var scores : array<float>
    scores |> reserve_resize(anchor + 1l)
    var cosr, sinr, ff : array<float>

    for (l in range64(dr.n_layers)) {
        let hs = dr.hs[l]
        let qd = dr.n_heads * hs
        rms_f(nrm, xin, dr.fblob, dr.attn_norm_offs[l], dim, eps)
        q8_feed(nrm, dim, q8_feed, xq, xs)
        mv_q8_blob(q, dr.blob, dr.wq_offs[l], nrm, dim, qd)
        unsafe {
            let qnp = addr<float const?>(dr.fblob[dr.q_norm_offs[l]])
            for (hq in range64(dr.n_heads)) {
                var qp = addr(q[hq * hs])
                rmsnorm(qp, qp, qnp, hs, eps)
            }
        }
        drafter_rope_row(dr, cosr, sinr, ff, anchor, hs, dr.sliding[l])
        unsafe {
            rope_scaled_neox_tab(addr(q[0]), hs, qd, addr<float const?>(cosr[0]), addr<float const?>(sinr[0]))
        }
        drafter_attention(t, s, dr, l, anchor, q, attn, scores, kvrow)
        q8_feed(attn, qd, q8_feed, xq, xs)
        mv_q8_blob(o, dr.blob, dr.wo_offs[l], attn, qd, dim)
        rms_f(o, o, dr.fblob, dr.post_attn_norm_offs[l], dim, eps)
        for (i in range64(dim)) {
            x1[i] = xin[i] + o[i]
        }
        rms_f(nrm, x1, dr.fblob, dr.ffn_norm_offs[l], dim, eps)
        q8_feed(nrm, dim, q8_feed, xq, xs)
        mv_q8_blob(g, dr.blob, dr.w1_offs[l], nrm, dim, dr.hidden)
        mv_q8_blob(u, dr.blob, dr.w3_offs[l], nrm, dim, dr.hidden)
        geglu(g, u, dr.hidden)
        q8_feed(g, dr.hidden, q8_feed, xq, xs)
        mv_q8_blob(o, dr.blob, dr.w2_offs[l], g, dr.hidden, dim)
        rms_f(o, o, dr.fblob, dr.post_ffn_norm_offs[l], dim, eps)
        let ls = dr.layer_scale[l]
        for (i in range64(dim)) {
            xin[i] = (x1[i] + o[i]) * ls
        }
    }
    rms_f(nrm, xin, dr.fblob, dr.out_norm_off, dim, eps)
    q8_feed(nrm, dim, q8_feed, xq, xs)
    out.logits |> reserve_resize(dr.vocab)
    mv_q8_blob(out.logits, dr.blob, dr.tok_emb_off, nrm, dim, dr.vocab)
    var best = 0l
    var bv = out.logits[0]
    for (v in range64(dr.vocab)) {
        if (out.logits[v] > bv) {
            bv = out.logits[v]
            best = v
        }
    }
    out.token = best
    out.h_next |> reserve_resize(dr.tdim)
    mv_q8_blob(out.h_next, dr.blob, dr.post_proj_off, nrm, dim, dr.tdim)
}
