options gen2
options _dasllama_internal = true

module _made_folder shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_mint_only
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image   // plane_rows, plane_codes
require ../../dasLLAMA/tests/_gguf_writer.das      // write_safetensors, half_bytes, le_bytes
require daslib/fio
require daslib/strings_boost
require math
require strings

// A safetensors folder of a small Qwen3.5 made up from hashed weights: a deltanet, an attention and a drafting head, and the value of
// each weight by its name there. In halves, as ModelOpt writes NVFP4 (codes for the feed forward, FP8 for the rest), or as MLX does. A `routed`
// one has experts in place of the model's feed forward: a tensor an expert, MLX's one for all of them, its routers in codes of 8 and of 6 bits.

enum FolderKind {
    halves
    nvfp4
    affine
}

let FOLDER_DIM = 64l                // of the model, its feed forward, its vocabulary, a head and a deltanet's state alike
let FOLDER_HEADS = 4l               // a deltanet's value heads
let FOLDER_KEYS = 2l
let FOLDER_VALUES = 256l            // ... a row of its values
let FOLDER_MIXED = 512l             // ... and of its queries, keys and values
let FOLDER_EXPERTS = 8l
let FOLDER_PICKED = 2l
let FOLDER_EXPERT = 128l            // an expert's own width
let private TAPS = 4l
let private FP8_SCALE = 0.5
let private FP4_SCALE = 0.25
let private GROUP = 64l
let private STACK = "mlp.switch_mlp."

struct FolderTensor {
    name : string
    rows : int64
    cols : int64            //!< 0 = a norm of `rows` values
}

//! what a made folder has other than a good one
struct FolderWrong {
    without : string        //!< no tensor of this name
    mixed_fp4 : bool        //!< the deltanet's queries, keys and values as NVFP4 codes
}

def private mix(name : string; i : int64) : uint {
    var h = uint(hash(name)) ^ (uint(i) * 2654435761u)
    h = (h ^ (h >> 15u)) * 2246822519u
    return h ^ (h >> 13u)
}

def private prefix(kind : FolderKind) : string => kind == FolderKind.affine ? "language_model.model." : "model.language_model."

//! the weights `.weight` names, the drafting head's behind the model's
def folder_tensors(kind : FolderKind; routed : bool = false) : array<FolderTensor> {
    var all : array<FolderTensor>
    all |> reserve(100)
    let p = prefix(kind)
    let d = FOLDER_DIM
    all |> push(FolderTensor(name = "{p}embed_tokens", rows = d, cols = d))
    all |> push(FolderTensor(name = "{p}norm", rows = d))
    for (layer in ["{p}layers.0.", "{p}layers.1.", "mtp.layers.0."]) {
        for (name in ["input_layernorm", "post_attention_layernorm"]) {
            all |> push(FolderTensor(name = "{layer}{name}", rows = d))
        }
        let own = layer |> starts_with("mtp.")
        let experts = routed && (!own || kind == FolderKind.affine)
        let stacked = experts && !own && kind == FolderKind.affine
        for (name in ["gate_proj", "up_proj", "down_proj"]) {
            all |> push(FolderTensor(name = "{layer}mlp.{experts ? "shared_expert." : ""}{name}", rows = d, cols = d))
            let down = name == "down_proj"
            let rows = down ? d : FOLDER_EXPERT
            let cols = down ? FOLDER_EXPERT : d
            if (stacked) {
                all |> push(FolderTensor(name = "{layer}{STACK}{name}", rows = FOLDER_EXPERTS * rows, cols = cols))
            }
            for (e in range64(experts && !stacked ? FOLDER_EXPERTS : 0l)) {
                all |> push(FolderTensor(name = "{layer}mlp.experts.{e}.{name}", rows = rows, cols = cols))
            }
        }
        if (experts) {
            all |> push(FolderTensor(name = "{layer}mlp.gate", rows = FOLDER_EXPERTS, cols = d))
            all |> push(FolderTensor(name = "{layer}mlp.shared_expert_gate", rows = 1l, cols = d))
        }
        if (layer |> ends_with(".layers.0.") && layer |> starts_with(p)) {
            for (name, rows, cols in ["in_proj_qkv", "in_proj_z", "in_proj_a", "in_proj_b", "out_proj", "conv1d"],
                    [FOLDER_MIXED, FOLDER_VALUES, FOLDER_HEADS, FOLDER_HEADS, d, FOLDER_MIXED], [d, d, d, d, FOLDER_VALUES, TAPS]) {
                all |> push(FolderTensor(name = "{layer}linear_attn.{name}", rows = rows, cols = cols))
            }
            all |> push(FolderTensor(name = "{layer}linear_attn.norm", rows = d))
            continue
        }
        for (name, rows in ["q_proj", "k_proj", "v_proj", "o_proj"], [2l * d, d, d, d]) {
            all |> push(FolderTensor(name = "{layer}self_attn.{name}", rows = rows, cols = d))
        }
        for (name in ["q_norm", "k_norm"]) {
            all |> push(FolderTensor(name = "{layer}self_attn.{name}", rows = d))
        }
    }
    all |> push(FolderTensor(name = "mtp.fc", rows = d, cols = 2l * d))
    for (name in ["norm", "pre_fc_norm_embedding", "pre_fc_norm_hidden"]) {
        all |> push(FolderTensor(name = "mtp.{name}", rows = d))
    }
    return <- all
}

enum private Stored {
    halves
    fp8
    fp4
    affine
    affine32        //!< ... a scale and a bias every 32
    router8
    router6
}

//! of an MLX code; 0 = stored otherwise
def private bits_of(as_ : Stored) : int64 => as_ == Stored.affine || as_ == Stored.affine32 ? 4l : as_ == Stored.router8 ? 8l : as_ == Stored.router6 ? 6l : 0l

def private group_of(as_ : Stored) : int64 => as_ == Stored.affine32 ? 32l : GROUP

def private stored_as(x : FolderTensor; kind : FolderKind; wrong : FolderWrong) : Stored {
    let router = x.name |> ends_with("mlp.gate") || x.name |> ends_with("shared_expert_gate")
    let head = x.name |> starts_with("mtp.")
    if (head && kind == FolderKind.affine && find(x.name, ".experts.") >= 0) return Stored.affine32
    if (router && !head && kind == FolderKind.affine) return find(x.name, ".layers.0.") >= 0 ? Stored.router8 : Stored.router6
    let small_or_head = x.cols == 0l || router || head || x.name |> ends_with("conv1d")
    return Stored.halves if (small_or_head || kind == FolderKind.halves)
    return Stored.affine if (kind == FolderKind.affine)
    return Stored.fp4 if (find(x.name, ".mlp.") >= 0 || (wrong.mixed_fp4 && x.name |> ends_with("in_proj_qkv")))
    let small = x.name |> ends_with("embed_tokens") || x.name |> ends_with("in_proj_a") || x.name |> ends_with("in_proj_b")
    return small ? Stored.halves : Stored.fp8
}

//! E4M3's value of a code; the one code that is no number is not made here
def private e4m3(code : uint) : float {
    let mantissa = float(code & 7u) / 8.0
    let e = int((code >> 3u) & 15u)
    let mag = e == 0 ? mantissa * pow(2.0, -6.0) : (1.0 + mantissa) * pow(2.0, float(e - 7))
    return (code & 128u) != 0u ? -mag : mag
}

def private fp8_code(name : string; i : int64) : uint {
    let c = mix(name, i) & 255u
    return (c & 127u) == 127u ? 1u : c
}

let private E2M1 = fixed_array(0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0)

//! NVFP4's one factor of tensor `name`: an expert's is its own
def folder_factor(name : string) : float => find(name, ".experts.") < 0 ? FP4_SCALE : float(1u + (mix(name, 0l) & 7u)) / 8.0

def private fp4_scale_code(name : string; at : int64) : uint => 16u + (mix("{name} scales", at) & 63u)

def private affine_scale(name : string; group : int64) : float => float(1u + (mix("{name} scales", group) & 63u)) / 1024.0
def private affine_bias(name : string; group : int64) : float => -8.0 * affine_scale(name, group)
def private affine_code(name : string; i, bits : int64) : uint => mix(name, i) & ((1u << uint(bits)) - 1u)

//! value `i` of tensor `x`, its rows one behind the other, as the folder has it
def folder_value(x : FolderTensor; kind : FolderKind; i : int64) : float {
    let as_ = stored_as(x, kind, FolderWrong())
    if (as_ == Stored.fp8) return e4m3(fp8_code(x.name, i)) * FP8_SCALE
    if (bits_of(as_) > 0l) return float(affine_code(x.name, i, bits_of(as_))) * affine_scale(x.name, i / group_of(as_)) + affine_bias(x.name, i / group_of(as_))
    if (as_ == Stored.fp4) {
        let c = affine_code(x.name, i, 4l)
        return E2M1[c & 7u] * (c > 7u ? -1.0 : 1.0) * e4m3(fp4_scale_code(x.name, i / 16l)) * folder_factor(x.name)
    }
    let byte = mix(x.name, i) & 255u
    return x.cols == 0l ? 0.5 + float(byte & 127u) / 128.0 : (float(byte) - 128.0) / 256.0
}

typedef private Written = array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>

def private put(var w : Written; name, dtype, shape : string; bytes : array<uint8>) {
    var x : tuple<name : string; dtype : string; shape : string; data : array<uint8>>
    x.name = name
    x.dtype = dtype
    x.shape = "[{shape}]"
    x.data := bytes
    w |> emplace(x)
}

def private bf16(values : array<float>) : array<uint8> => <- half_bytes(values, true)

def private f32(v : float) : array<uint8> => <- le_bytes([v])

//! codes of `bits` bits, the first in the lowest
def private packed(name : string; values, bits : int64) : array<uint8> {
    var out : array<uint8>
    out |> reserve(values * bits / 8l)
    for (at in range64(values * bits / 8l)) {
        var byte = 0u
        for (b in range64(8l)) {
            let bit = at * 8l + b
            byte |= ((affine_code(name, bit / bits, bits) >> uint(bit % bits)) & 1u) << uint(b)
        }
        out |> push(uint8(byte))
    }
    return <- out
}

def private put_tensor(var w : Written; x : FolderTensor; kind : FolderKind; wrong : FolderWrong) {
    let values = x.rows * max(x.cols, 1l)
    let name = x.name
    let as_ = stored_as(x, kind, wrong)
    let bits = bits_of(as_)
    if (as_ == Stored.fp8) {
        put(w, "{name}.weight", "F8_E4M3", "{x.rows},{x.cols}", [for (i in range64(values)); uint8(fp8_code(name, i))])
        put(w, "{name}.weight_scale", "F32", "", f32(FP8_SCALE))
        put(w, "{name}.input_scale", "F32", "", f32(3.0))
    } elif (as_ == Stored.fp4) {
        put(w, "{name}.weight", "U8", "{x.rows},{x.cols / 2l}", packed(name, values, 4l))
        put(w, "{name}.weight_scale", "F8_E4M3", "{x.rows},{x.cols / 16l}", [for (i in range64(values / 16l)); uint8(fp4_scale_code(name, i))])
        put(w, "{name}.weight_scale_2", "F32", "", f32(folder_factor(name)))
        put(w, "{name}.input_scale", "F32", "", f32(3.0))
    } elif (bits > 0l) {
        let group = group_of(as_)
        let rows = find(name, STACK) >= 0 ? "{FOLDER_EXPERTS},{x.rows / FOLDER_EXPERTS}" : "{x.rows}"
        put(w, "{name}.weight", "U32", "{rows},{x.cols * bits / 32l}", packed(name, values, bits))
        put(w, "{name}.scales", "BF16", "{rows},{x.cols / group}", bf16([for (i in range64(values / group)); affine_scale(name, i)]))
        put(w, "{name}.biases", "BF16", "{rows},{x.cols / group}", bf16([for (i in range64(values / group)); affine_bias(name, i)]))
    } else {
        let shape = x.cols == 0l ? "{x.rows}" : name |> ends_with("conv1d") ? "{x.rows},1,{x.cols}" : "{x.rows},{x.cols}"
        put(w, "{name}.weight", "BF16", shape, bf16([for (i in range64(values)); folder_value(x, FolderKind.halves, i)]))
    }
}

//! the deltanet's decay before its heads are put in our order
def folder_decay(head : int64) : float => 0.25 * float(1l + head)

def private folder_config(kind : FolderKind; routed : bool) : string {
    var inscope routers <- [for (x in folder_tensors(kind, routed)); (name = x.name, bits = bits_of(stored_as(x, kind, FolderWrong()))); where bits_of(stored_as(x, kind, FolderWrong())) > 4l]
    let own = join([for (r in routers); ", \"{r.name}\": \{\"group_size\": 64, \"bits\": {r.bits}\}"], "")
    let quant = kind == FolderKind.affine ? "\"quantization\": \{\"group_size\": 64, \"bits\": 4{own}\}, " : ""
    let experts = routed ? ("\"num_experts\": {FOLDER_EXPERTS}, \"num_experts_per_tok\": {FOLDER_PICKED}, \"moe_intermediate_size\": {FOLDER_EXPERT}, "
        + "\"shared_expert_intermediate_size\": 64, ") : ""
    return ("\{\"model_type\": \"{routed ? "qwen3_5_moe" : "qwen3_5"}\", {quant}\"text_config\": \{{experts}\"hidden_size\": 64, \"intermediate_size\": 64, \"num_hidden_layers\": 2, "
        + "\"num_attention_heads\": 1, \"num_key_value_heads\": 1, \"head_dim\": 64, \"max_position_embeddings\": 128, \"rms_norm_eps\": 1e-06, "
        + "\"linear_conv_kernel_dim\": 4, \"linear_key_head_dim\": 64, \"linear_value_head_dim\": 64, \"linear_num_key_heads\": 2, "
        + "\"linear_num_value_heads\": 4, \"mtp_num_hidden_layers\": 1, \"vocab_size\": 64, "
        + "\"rope_parameters\": \{\"partial_rotary_factor\": 0.25, \"rope_theta\": 10000000\}\}\}")
}

//! the folder at `path`, which is there already
def write_folder(t : T?; path : string; kind : FolderKind; wrong : FolderWrong = FolderWrong(); routed : bool = false) {
    var inscope w : Written
    for (x in folder_tensors(kind, routed)) {
        if (x.name != wrong.without) {
            put_tensor(w, x, kind, wrong)
        }
    }
    let gates = "{prefix(kind)}layers.0.linear_attn."
    put(w, "{gates}A_log", "BF16", "{FOLDER_HEADS}", bf16([for (h in range64(FOLDER_HEADS)); folder_decay(h)]))
    put(w, "{gates}dt_bias", "BF16", "{FOLDER_HEADS}", bf16([for (h in range64(FOLDER_HEADS)); folder_decay(h)]))
    put(w, "vision_tower.blocks.0.attn.proj.weight", "BF16", "2", bf16([1.0, 2.0]))
    write_written(t, path, w, folder_config(kind, routed))
}

def private write_written(t : T?; path : string; w : Written; config : string) {
    let wrote = write_safetensors(path_join(path, "model.safetensors"), w) && fwrite(path_join(path, "config.json"), config)
    t |> success(wrote, "wrote the folder")
}

let DRAFTER_DIM = 256l

//! value `i` of a made drafter's tensor `name`
def drafter_value(name : string; i : int64) : float => (float(mix(name, i) & 255u) - 128.0) / 256.0

//! a block drafter's folder at `path`, which is there already, in halves throughout: one layer that reads layers 0 and 1 of a model of 64 tokens
def write_drafter_folder(t : T?; path : string) {
    var inscope w : Written
    let d = DRAFTER_DIM
    for (name, rows, cols in ["fc.weight", "hidden_norm.weight", "norm.weight", "candidate_selector.hidden_projection.weight", "candidate_selector.predecessor_codebook",
                "candidate_selector.successor_codebook", "layers.0.input_layernorm.weight", "layers.0.post_attention_layernorm.weight", "layers.0.self_attn.q_proj.weight",
                "layers.0.self_attn.k_proj.weight", "layers.0.self_attn.v_proj.weight", "layers.0.self_attn.o_proj.weight", "layers.0.self_attn.q_norm.weight",
                "layers.0.self_attn.k_norm.weight", "layers.0.attention_conv.kernel_projection.weight", "layers.0.mlp_conv.kernel_projection.weight",
                "layers.0.attention_conv.base_kernel", "layers.0.mlp_conv.base_kernel", "layers.0.mlp.gate_proj.weight", "layers.0.mlp.up_proj.weight", "layers.0.mlp.down_proj.weight"],
            [d, d, d, 64l, 64l, 64l, d, d, d, d, d, d, 128l, 128l, 16l, 16l, 4l, 4l, d, d, d],
            [2l * d, 0l, 0l, d, 64l, 64l, 0l, 0l, d, d, d, d, 0l, 0l, d, d, d, d, d, d, d]) {
        let shape = cols == 0l ? "{rows}" : name |> ends_with("base_kernel") ? "2,2,{cols}" : "{rows},{cols}"
        put(w, name, "BF16", shape, bf16([for (i in range64(rows * max(cols, 1l))); drafter_value(name, i)]))
    }
    write_written(t, path, w, "\{\"model_type\": \"qwen3\", \"num_hidden_layers\": 1, \"hidden_size\": 256, \"intermediate_size\": 256, \"num_attention_heads\": 2, "
        + "\"num_key_value_heads\": 2, \"head_dim\": 128, \"rms_norm_eps\": 1e-06, \"rope_theta\": 10000, \"use_sliding_window\": true, \"sliding_window\": 256, "
        + "\"dflash_config\": \{\"block_size\": 8, \"conv_group_size\": 64, \"conv_kernel_size\": 2, \"mask_token_id\": 3, \"selector_rank\": 64, "
        + "\"selector_top_k\": 4, \"target_layer_ids\": [0, 1]\}\}")
}

//! plane `p` of NVFP4 or MLX's codes, its quants and scales in file order, as values
def coded_values(p : FilePlane; quants, scales : array<uint8>; var out : array<float>) {
    if (p.fmt == KqFmt.nv4) {
        for (g in range64(p.values / KQ_SB_ELEMS)) {
            dequant_nv4_plane_superblock(quants, g * kq_qsb(p.fmt), scales, g * kq_ssb(p.fmt), out, g * KQ_SB_ELEMS)
        }
        for (v in out) {
            v *= p.scale
        }
        return
    }
    for (b in range64(p.values / 32l)) {
        dequant_b32_plane_block(p.fmt, quants, scales, b, out, b * 32l)
    }
}

//! what plane `at` holds, however it is stored, its factor over it
[mint_only(root = true, description = "a test reads what a bake makes of a folder")]
def plane_values(f : WeightFile; at : int) : array<float> {
    let p = f.planes[at]
    var out : array<float>
    out |> reserve(p.values)
    out |> resize(p.values)
    if (p.norm) {
        unsafe {
            memcpy(addr(out[0]), f32_at(f, at), p.values * 4l)
        }
    } elif (p.floats >= 0) {
        plane_rows(f, p, 0l, p.values / p.n, out)
    } else {
        var inscope @exact_size quants : array<uint8>
        var inscope @exact_size scales : array<uint8>
        plane_codes(f, p, quants, scales)
        coded_values(p, quants, scales, out)
    }
    return <- out
}

def in_a_made_folder(t : T?; body : block<(path : string) : void>) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_folder", err)
    t |> equal(err, "")
    let path = path_join(dir_, "made")
    mkdir(path)
    body |> invoke(path)
    rmdir_rec(dir_)
}
