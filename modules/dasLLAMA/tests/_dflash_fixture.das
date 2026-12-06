// The synthesized DFlash2 drafter's shared pieces: its one-layer header, a lane's mint beside the file, a float plane's bits.
// Model-free: a model-free file may require it.

options gen2
options _dasllama_internal = true

module _dflash_fixture shared public

require daslib/math_bits   // float_bits_to_uint: a float plane compared as bits
require dasllama/dasllama_gguf   // gguf_header, gguf_kv_*, gguf_put_*: the header's records
require dasllama/dasllama_dflash   // DflashDrafter, load_dflash_drafter, dflash_mints: a lane's load and its mint count
require dasllama/dasllama_image   // with_image_destination, image_path_for: a lane's image beside the file

let GGUF_I32 = 5ul   //! the GGUF value types the synthesized header writes beside `_gguf_writer.das`'s
let GGUF_ARRAY = 9ul

//! the header and the 17 keys of the one-layer DFlash2 fixtures, width 256 over one target layer: `n_tensors` infos follow;
//! `causal` adds the `attention.causal` key, true
def synth_dflash_head(var b : array<uint8>; n_tensors : uint64; causal : bool = false) {
    let d = 256ul
    gguf_header(b, n_tensors, causal ? 18ul : 17ul)
    gguf_kv_str(b, "general.architecture", "dflash")
    for (kv in [("block_count", 1ul), ("embedding_length", d), ("feed_forward_length", d), ("attention.head_count", 2ul),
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
