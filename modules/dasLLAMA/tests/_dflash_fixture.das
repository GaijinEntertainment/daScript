// The synthesized DFlash2 drafter's shared pieces: its one-layer header, the whole one-layer file, a lane's mint beside the
// file, a float plane's bits.
// Model-free: a model-free file may require it.

options gen2
options _dasllama_internal = true

module _dflash_fixture shared public

require daslib/math_bits   // float_bits_to_uint: a float plane compared as bits
require dasllama/dasllama_gguf   // gguf_header, gguf_kv_*, gguf_put_*: the header's records
require dasllama/dasllama_dflash   // DflashDrafter, load_dflash_drafter, dflash_mints: a lane's load and its mint count
require dasllama/dasllama_image   // with_image_destination, image_path_for: a lane's image beside the file
require daslib/fio   // fopen / fwrite: the whole drafter's file
require _gguf_writer   // gguf_tensor_info, gguf_pad_data: the whole drafter's tensor records
require _scratch_dir   // scratch_path: the whole drafter's file in the scratch folder

let GGUF_I32 = 5ul   //! the GGUF value types the synthesized header writes beside `_gguf_writer.das`'s
let GGUF_ARRAY = 9ul

//! the header and the 17 keys of the one-layer DFlash2 fixtures, width 256 over one target layer, an FFN `ffn` wide: `n_tensors`
//! infos follow; `causal` adds the `attention.causal` key, true
def synth_dflash_head(var b : array<uint8>; n_tensors : uint64; causal : bool = false; ffn : uint64 = 256ul) {
    let d = 256ul
    gguf_header(b, n_tensors, causal ? 18ul : 17ul)
    gguf_kv_str(b, "general.architecture", "dflash")
    for (kv in [("block_count", 1ul), ("embedding_length", d), ("feed_forward_length", ffn), ("attention.head_count", 2ul),
                ("attention.head_count_kv", 1ul), ("attention.key_length", 128ul), ("block_size", 8ul), ("conv_kernel_size", 2ul),
                ("conv_group_size", 64ul), ("selector_rank", d), ("selector_top_k", 4ul), ("attention.sliding_window", 2048ul)]) {
        gguf_kv_u32(b, "dflash.{kv._0}", kv._1)
    }
    for (kv in [("attention.layer_norm_rms_epsilon", 0x358637BDul), ("rope.freq_base", 0x49742400ul)]) {   //! 1e-6 and 1e6 as f32 bits
        gguf_kv_f32_bits(b, "dflash.{kv._0}", kv._1)
    }
    gguf_put_str(b, "dflash.target_layers")
    gguf_put_le(b, GGUF_ARRAY, 4)
    gguf_put_le(b, GGUF_I32, 4)
    gguf_put_le(b, 1ul, 8)
    gguf_put_le(b, 1ul, 4)
    gguf_kv_u32(b, "tokenizer.ggml.mask_token_id", 3ul)
    if (causal) {
        gguf_kv_bool(b, "dflash.attention.causal", true)
    }
}

//! a float plane's bit patterns: the hashed fixture's floats hold NaNs, which compare unequal to themselves
def f32_bits(a : array<float>) : array<uint> => <- [for (v in a); float_bits_to_uint(v)]

//! the drafter at `path` minted on `lane` into the lane's image beside it, the mints the load ran
def mint_lane(path, lane : string; var mints : int64&) : DflashDrafter {
    let m0 = dflash_mints()
    var dr : DflashDrafter
    with_image_destination(image_path_for(path, lane)) {
        delete dr
        dr <- load_dflash_drafter(path, lane)
    }
    mints = dflash_mints() - m0
    return <- dr
}

//! a whole one-layer DFlash2 drafter of `vocab` 4 and width 256: the selector projection, predecessor codebook and the
//! attention and FFN planes across Q4_K / Q5_K / Q6_K, the successor codebook and the rest Q8_0, the norms and conv bases f32,
//! every data byte hashed; `causal` writes the file's `attention.causal` key. Under `floats` every matrix is F32 instead, its
//! values `synth_float`'s; the FFN is `ffn` wide
def synth_dflash_full(causal : bool = false; floats : bool = false; ffn : uint64 = 256ul) : array<uint8> {
    let d = 256ul
    let f32 = GGML_TYPE_F32
    let q8 = GGML_TYPE_Q8_0
    let ts <- [(name = "fc.weight", k = d, rows = d, gt = q8), (name = "selector_hidden.weight", k = d, rows = d, gt = GGML_TYPE_Q4_K),
        (name = "selector_predecessor.weight", k = d, rows = 4ul, gt = GGML_TYPE_Q4_K), (name = "selector_successor.weight", k = d, rows = 4ul, gt = q8),
        (name = "enc.output_norm.weight", k = d, rows = 1ul, gt = f32), (name = "output_norm.weight", k = d, rows = 1ul, gt = f32),
        (name = "blk.0.attn_q.weight", k = d, rows = d, gt = GGML_TYPE_Q4_K), (name = "blk.0.attn_k.weight", k = d, rows = 128ul, gt = GGML_TYPE_Q6_K),
        (name = "blk.0.attn_v.weight", k = d, rows = 128ul, gt = q8), (name = "blk.0.attn_output.weight", k = d, rows = d, gt = GGML_TYPE_Q5_K),
        (name = "blk.0.ffn_gate.weight", k = d, rows = ffn, gt = GGML_TYPE_Q4_K), (name = "blk.0.ffn_up.weight", k = d, rows = ffn, gt = q8),
        (name = "blk.0.ffn_down.weight", k = ffn, rows = d, gt = GGML_TYPE_Q6_K), (name = "blk.0.attn_conv_proj.weight", k = d, rows = 16ul, gt = q8),
        (name = "blk.0.ffn_conv_proj.weight", k = d, rows = 16ul, gt = q8), (name = "blk.0.attn_conv_base", k = 4ul * d, rows = 1ul, gt = f32),
        (name = "blk.0.ffn_conv_base", k = 4ul * d, rows = 1ul, gt = f32), (name = "blk.0.attn_norm.weight", k = d, rows = 1ul, gt = f32),
        (name = "blk.0.ffn_norm.weight", k = d, rows = 1ul, gt = f32), (name = "blk.0.attn_q_norm.weight", k = 128ul, rows = 1ul, gt = f32),
        (name = "blk.0.attn_k_norm.weight", k = 128ul, rows = 1ul, gt = f32)]
    var b : array<uint8>
    synth_dflash_head(b, uint64(long_length(ts)), causal, ffn)
    var off = 0l
    var inscope mats : array<tuple<ti : int; off : int64; n : int64>>
    for (te, ti in ts, count()) {
        let mat = floats && te.rows > 1ul
        let gt = mat ? f32 : te.gt
        gguf_tensor_info(b, te.name, te.rows == 1ul ? [te.k] : [te.k, te.rows], gt, uint64(off))
        if (mat) {
            mats |> push((ti = ti, off = off, n = int64(te.k * te.rows)))
        }
        off += (ggml_type_bytes(gt, int64(te.k * te.rows)) + 31l) & ~31l
    }
    gguf_pad_data(b)
    let data0 = long_length(b)
    b |> resize(data0 + off)
    for (i in range64(off)) {
        b[data0 + i] = uint8(((uint(i) + 7u) * 2654435761u) >> 24u)
    }
    for (mt in mats) {
        unsafe {
            var fp = addr<float?>(b[data0 + mt.off])
            for (e in range64(mt.n)) {
                fp[e] = synth_float(mt.ti, e)
            }
        }
    }
    return <- b
}

let SYNTH_FC = 0            //! the fc projection's place among `synth_dflash_full`'s tensors
let SYNTH_PREDECESSOR = 2   //! the predecessor codebook's

//! element `e` of a float drafter's matrix `ti`: a hashed value in [-1, 1)
def synth_float(ti : int; e : int64) : float => float(int(((uint(e) + uint(ti) * 7919u + 13u) * 2654435761u) >> 21u) - 1024) / 1024.0

//! the synthesized whole drafter written to `name` in the scratch folder; its path back
def synth_dflash_file(name : string; causal : bool = false; floats : bool = false; ffn : uint64 = 256ul) : string {
    var inscope bytes <- synth_dflash_full(causal, floats, ffn)
    let p = path_join(scratch_path("."), name)
    fopen(p, "wb") $(f) {
        fwrite(f, bytes)
    }
    return p
}
