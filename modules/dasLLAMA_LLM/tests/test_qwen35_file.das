options gen2
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gguf
require qwen35/qwen35_file
require qwen35/qwen35_card
require daslib/fio
require daslib/math_bits
require strings
require math

let private DIM = 32l
let private HEADS = 16l             // of a deltanet, values and keys alike; an attention layer has one
let private MADE_STATE = 32l
let private TAPS = 4l

struct private MadeTensor {
    name : string
    dims : array<int64>
    kind : int
    off : int64
    value : float               //!< the first of it; all else is zeros
}

//! the numbers of a file's shape that a card has no kernel for; 0 leaves one as it is
struct private Wrong {
    head, heads, kv_heads, state, taps, key_heads, value_heads : int64
}

def private put(var b : array<uint8>; v : uint64; n : int) {
    b |> reserve(length(b) + n)
    for (i in range(n)) {
        b |> push(uint8(uint(v >> uint64(8 * i)) & 255u))
    }
}

def private put(var b : array<uint8>; s : string) {
    put(b, uint64(long_length(s)), 8)
    b |> reserve(length(b) + length(s))
    for (c in s) {
        b |> push(uint8(c))
    }
}

//! a deltanet and an attention layer of zero weights, the deltanet's two gates side by side in `gates` format, `last` the later one
def private made_tensors(gates : int = GGML_TYPE_Q8_0; last : string = "ssm_beta") : array<MadeTensor> {
    var all : array<MadeTensor>
    all |> reserve(32)
    let wide = HEADS * MADE_STATE
    let first = last == "ssm_beta" ? "ssm_alpha" : "ssm_beta"
    let q8 = GGML_TYPE_Q8_0
    let f32 = GGML_TYPE_F32
    for (name, n, d, kind in ["blk.0.{first}.weight", "blk.0.{last}.weight", "blk.0.attn_qkv.weight", "blk.0.attn_gate.weight", "blk.0.ssm_out.weight",
            "blk.0.ssm_conv1d.weight", "blk.0.ssm_norm.weight", "blk.0.ssm_a", "blk.0.ssm_dt.bias",
            "blk.1.attn_q.weight", "blk.1.attn_k.weight", "blk.1.attn_v.weight", "blk.1.attn_output.weight", "blk.1.attn_q_norm.weight", "blk.1.attn_k_norm.weight",
            "token_embd.weight", "output_norm.weight"],
            [DIM, DIM, DIM, DIM, wide, TAPS, MADE_STATE, HEADS, HEADS, DIM, DIM, DIM, DIM, DIM, DIM, DIM, DIM],
            [HEADS, HEADS, 3l * wide, wide, DIM, 3l * wide, 1l, 1l, 1l, 2l * DIM, DIM, DIM, DIM, 1l, 1l, DIM, 1l],
            [gates, gates, q8, q8, q8, f32, f32, f32, f32, q8, q8, q8, q8, f32, f32, q8, f32]) {
        all |> emplace(MadeTensor(name = name, dims <- d == 1l ? [n] : [n, d], kind = kind))
    }
    for (l in range(2)) {
        for (name in ["attn_norm", "post_attention_norm"]) {
            all |> emplace(MadeTensor(name = "blk.{l}.{name}.weight", dims <- [DIM], kind = f32))
        }
        for (name in ["ffn_gate", "ffn_up", "ffn_down"]) {
            all |> emplace(MadeTensor(name = "blk.{l}.{name}.weight", dims <- [DIM, DIM], kind = q8))
        }
    }
    place(all)
    return <- all
}

def private bytes_of(x : MadeTensor) : int64 {
    var n = 1l
    for (d in x.dims) {
        n *= d
    }
    return ggml_type_bytes(x.kind, n)
}

//! each tensor behind the one before it; what they come to
def private place(var all : array<MadeTensor>) : int64 {
    var at = 0l
    for (x in all) {
        x.off = at
        at += (bytes_of(x) + 31l) / 32l * 32l
    }
    return at
}

//! the file these tensors make, `cut` bytes short, opened
def private opened(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; drafts : int64 = 0l; rope : int64 = 8l) : Qwen35File {
    var inscope b : array<uint8>
    put(b, 0x46554747ul, 4)
    put(b, 3ul, 4)
    put(b, uint64(long_length(all)), 8)
    put(b, 15ul, 8)
    put(b, "general.architecture")
    put(b, 8ul, 4)
    put(b, "qwen35")
    for (key, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length",
            "context_length", "rope.dimension_count", "ssm.conv_kernel", "ssm.state_size", "ssm.group_count", "ssm.time_step_rank", "ssm.inner_size",
            "nextn_predict_layers"], [2l + drafts, DIM, DIM, 1l, 1l, DIM, 64l, rope, TAPS, MADE_STATE, HEADS, HEADS, HEADS * MADE_STATE, drafts]) {
        put(b, "qwen35.{key}")
        put(b, 4ul, 4)
        put(b, uint64(v), 4)
    }
    var end = 0l
    for (x in all) {
        put(b, x.name)
        put(b, uint64(long_length(x.dims)), 4)
        for (d in x.dims) {
            put(b, uint64(d), 8)
        }
        put(b, uint64(x.kind), 4)
        put(b, uint64(x.off), 8)
        end = max(end, x.off + bytes_of(x))
    }
    b |> reserve(long_length(b) + end + 64l)
    let data = (long_length(b) + 31l) / 32l * 32l
    b |> resize(data + end - cut)
    for (x in all) {
        for (i in range64(x.value != 0.0 ? 4l : 0l)) {
            b[data + x.off + i] = uint8((float_bits_to_uint(x.value) >> uint(8l * i)) & 255u)
        }
    }
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the file")
    }
    return <- open_qwen35(path, false)
}

def private in_a_folder(t : T?; body : block<(path : string) : void>) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_file", err)
    t |> equal(err, "")
    body |> invoke(path_join(dir_, "made_qwen35.gguf"))
    rmdir_rec(dir_)
}

[test(description = "a Qwen3.5 file reads as its deltanets and its attentions, the two small gates as one plane whichever comes first, a drafting block left out")]
def test_qwen35_file_reads(t : T?) {
    in_a_folder(t) $(path) {
        for (last, kind in ["ssm_beta", "ssm_alpha", "ssm_beta"], [GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_F32]) {
            var inscope all <- made_tensors(kind, last)
            var inscope f <- opened(t, path, all)
            t |> equal(f.why, "")
            t |> equal([for (y in f.layers); y.deltanet], [true, false])
            t |> equal([for (y in f.layers); y.nth], [0l, 0l])
            let gates = f.weights.planes[f.layers[0].v]
            t |> equal(f.layers[0].decay_first, last == "ssm_beta")
            t |> equal(gates.values, 64l * DIM, "both gates, and rows nobody reads up to the kernels' 64")
            t |> equal(gates.norm, kind == GGML_TYPE_F32)
            t |> equal(f.head, f.embed, "one table for the words in and out")
        }
        var inscope more <- made_tensors()
        more |> emplace(MadeTensor(name = "blk.2.nextn.eh_proj.weight", dims <- [DIM, DIM], kind = GGML_TYPE_Q8_0))
        place(more)
        var inscope drafting <- opened(t, path, more, 0l, 1l)
        t |> equal(drafting.why, "")
        t |> success(drafting.shape.drafts && length(drafting.layers) == 2)
        unmap(drafting.weights)     // Windows does not rewrite a file that is mapped
        var inscope plain <- opened(t, path, more)
        t |> success(find(plain.why, "does not run: blk.2.nextn") >= 0, "the same tensor in a file that says nothing of drafting")
    }
}

[test(description = "a Qwen3.5 file this family cannot run is refused by the tensor's name: cut short, gates apart, a number of the layers' own not in F32, a tensor missing")]
def test_qwen35_file_refused(t : T?) {
    in_a_folder(t) $(path) {
        var inscope all <- made_tensors()
        var inscope cut <- opened(t, path, all, 1l)
        t |> success(find(cut.why, "blk.1.ffn_down.weight runs past") >= 0, cut.why)
        unmap(cut.weights)
        var inscope apart := all
        apart[0].off = apart[3].off
        var inscope gates <- opened(t, path, apart)
        t |> success(find(gates.why, "do not lie side by side") >= 0, gates.why)
        unmap(gates.weights)
        var inscope halves := all
        for (x in halves) {
            x.kind = x.name == "blk.0.ssm_a" ? GGML_TYPE_BF16 : x.kind
        }
        var inscope bf16 <- opened(t, path, halves)
        t |> success(find(bf16.why, "blk.0.ssm_a is stored as") >= 0, bf16.why)
        unmap(bf16.weights)
        var inscope less := all
        less |> pop()
        var inscope short <- opened(t, path, less)
        t |> equal(short.why, "the file has no blk.1.ffn_down.weight")
        unmap(short.weights)
        for (rope in [DIM + 2l, 7l]) {
            var inscope wide <- opened(t, path, all, 0l, 0l, rope)
            t |> success(find(wide.why, "a rope over {rope} of a head's {DIM}") >= 0, wide.why)
        }
    }
}

[test(description = "a weight's own scale is read with it, the activations' beside it left alone; a scale on a format that has no place for one is refused, and weights in floats are read as such")]
def test_qwen35_file_scales(t : T?) {
    in_a_folder(t) $(path) {
        for (kind in [GGML_TYPE_NVFP4, GGML_TYPE_Q8_0]) {
            var inscope all <- made_tensors(GGML_TYPE_BF16)
            for (x in all) {
                x.kind = x.name == "blk.1.ffn_up.weight" ? kind : x.kind
            }
            all |> emplace(MadeTensor(name = "blk.1.ffn_up.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.25))
            all |> emplace(MadeTensor(name = "blk.1.ffn_up.input_scale", dims <- [1l], kind = GGML_TYPE_F32, value = 3.0))
            place(all)
            var inscope f <- opened(t, path, all)
            if (kind == GGML_TYPE_NVFP4) {
                t |> equal(f.why, "")
                t |> equal(f.weights.planes[f.layers[1].up].scale, 0.25)
                t |> equal(f.weights.planes[f.layers[1].gate].scale, 1.0)
                let gates = f.weights.planes[f.layers[0].v]
                t |> equal(gates.floats, GGML_TYPE_BF16)
                t |> equal(gates.fmt, KqFmt.q8)
                t |> equal(f.weights.planes[f.layers[0].q].floats, -1)
            } else {
                t |> success(find(f.why, "blk.1.ffn_up.weight has a scale of its own") >= 0, f.why)
            }
            unmap(f.weights)
        }
    }
}

[test(description = "for a home that bakes the gates apart quantized ones are a plane each, each with its own scale, whichever the file has first, and F32 ones stay one run")]
def test_qwen35_file_split_gates(t : T?) {
    in_a_folder(t) $(path) {
        for (last, kind in ["ssm_beta", "ssm_alpha", "ssm_beta"], [GGML_TYPE_NVFP4, GGML_TYPE_NVFP4, GGML_TYPE_F32]) {
            var inscope all <- made_tensors(kind, last)
            let scaled = kind == GGML_TYPE_NVFP4
            if (scaled) {
                all |> emplace(MadeTensor(name = "blk.0.ssm_alpha.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.5))
                all |> emplace(MadeTensor(name = "blk.0.ssm_beta.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.25))
                place(all)
            }
            var inscope f <- opened(t, path, all)
            t |> equal(f.why, "")
            let planes = length(f.weights.planes)
            split_gates(f)
            let y = f.layers[0]
            let first = f.weights.planes[y.v]
            if (scaled) {
                t |> equal(length(f.weights.planes), planes + 1)
                let later = f.weights.planes[y.later]
                t |> equal(first.values, HEADS * DIM)
                t |> equal(later.values, HEADS * DIM)
                t |> equal(later.off - first.off, uint64(all[1].off - all[0].off), "where the file has it")
                t |> equal(first.scale, last == "ssm_beta" ? 0.5 : 0.25)
                t |> equal(later.scale, last == "ssm_beta" ? 0.25 : 0.5)
            } else {
                t |> equal(length(f.weights.planes), planes)
                t |> equal(first.values, 2l * HEADS * DIM, "both gates")
            }
            unmap(f.weights)
        }
    }
}

[test(description = "a file the reader takes and a card's kernels do not is refused for what the kernels lack: a head, a state, taps, value heads, the last layer, a growing state, two files, a format")]
def test_qwen35_card_refuses(t : T?) {
    in_a_folder(t) $(path) {
        var inscope all <- made_tensors()
        var inscope f <- opened(t, path, all)
        f.shape.head = 256l
        f.shape.state = 128l
        t |> equal(refuse_qwen35_card(f, "home"), "", "the control: as it stands it is served")
        let s = f.shape
        for (say, wrong in ["a head of 128 values", "3 heads over 2", "deltanet states 64 wide", "deltanets of 1 taps", "16 heads over 5", "128 heads over 16"],
                [Wrong(head = 128l), Wrong(heads = 3l, kv_heads = 2l), Wrong(state = 64l), Wrong(taps = 1l), Wrong(key_heads = 5l), Wrong(value_heads = 128l)]) {
            f.shape.head = wrong.head > 0l ? wrong.head : s.head
            f.shape.heads = wrong.heads > 0l ? wrong.heads : s.heads
            f.shape.kv_heads = wrong.kv_heads > 0l ? wrong.kv_heads : s.kv_heads
            f.shape.state = wrong.state > 0l ? wrong.state : s.state
            f.shape.taps = wrong.taps > 0l ? wrong.taps : s.taps
            f.shape.key_heads = wrong.key_heads > 0l ? wrong.key_heads : s.key_heads
            f.shape.value_heads = wrong.value_heads > 0l ? wrong.value_heads : s.value_heads
            t |> success(find(refuse_qwen35_card(f, "home"), say) >= 0, "{say}: '{refuse_qwen35_card(f, "home")}'")
            f.shape = s
        }
        f.layers[1].deltanet = true
        t |> success(find(refuse_qwen35_card(f, "home"), "a last layer") >= 0)
        f.layers[1].deltanet = false
        f.weights.planes[f.layers[1].k_norm].shard++
        t |> success(find(refuse_qwen35_card(f, "home"), "in two files") >= 0)
        f.weights.planes[f.layers[1].k_norm].shard--
        f.weights.planes[f.layers[1].up].fmt = KqFmt.mx4
        t |> success(find(refuse_qwen35_card(f, "home"), "no home kernels") >= 0)
        unmap(f.weights)
        for (x in all) {
            x.value = x.name == "blk.0.ssm_a" ? 0.5 : x.value
        }
        var inscope grows <- opened(t, path, all)
        grows.shape.head = 256l
        grows.shape.state = 128l
        t |> success(find(refuse_qwen35_card(grows, "home"), "a deltanet whose state grows") >= 0)
        unmap(grows.weights)
    }
}

[test(description = "a file whose every layer is an attention is refused by name: the drivers lay out the deltanets' states")]
def test_qwen35_file_attentions_alone(t : T?) {
    in_a_folder(t) $(path) {
        var inscope all <- [for (x in made_tensors()); clone_to_move(x); where !(x.name |> starts_with("blk.0."))]
        var inscope first <- [for (x in all); clone_to_move(x); where x.name |> starts_with("blk.1.")]
        for (x in first) {
            x.name = "blk.0.{x.name |> slice(6)}"
        }
        all |> emplace_from(first)
        place(all)
        var inscope f <- opened(t, path, all)
        t |> success(find(f.why, "no deltanet") >= 0, "'{f.why}'")
        unmap(f.weights)
    }
}
