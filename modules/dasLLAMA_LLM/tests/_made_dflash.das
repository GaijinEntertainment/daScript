options gen2
options _dasllama_internal = true

module _made_dflash shared public

require dastest/testing_boost public
require dasllama/dasllama_convert   // dequant_q4k_superblock_p
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_weight_file
require qwen35/qwen35_dflash
require qwen35/qwen35_file
require daslib/f16_cvt
require daslib/fio
require math
require strings

// A block drafter's file made up for a model: each token it drafts is the one the model's last rows call for most, taken all together,
// so a reply that says one thing over and over has its drafts stand and any other few. Or one whose every weight is hashed, and beside it
// the tokens it drafts by the same math in plain floats.

struct private MadePlane {
    name : string
    n : int64               //!< the values of a row
    rows : int64
    floats : bool           //!< F32, `value` but where `put_plane` says otherwise; else `kind`
    value : float
    ones_at : int64 = -1l   //!< Q8_0: row r has a one at `ones_at` + r; -1 = all zeros
    seed : uint             //!< other than 0: the values are hashed from it
    kind : int = GGML_TYPE_Q8_0     //!< ... in this format, or in Q4_0 or Q4_K
}

//! what a made file has other than a good one
struct MadeWrong {
    key : string            //!< this key ...
    said : int64            //!< ... says this
    without : string        //!< no tensor of this name
    more : string           //!< and one of this name
    in_q4 : string          //!< the one of this name in Q4_0
    also : string           //!< "scaling" = a rope of its own, "whole" = a layer that reaches back past the window
}

def private layer_planes(s : DflashShape; l : int64) : array<MadePlane> {
    let d = s.dim
    let b = "blk.{l}."
    return <- [MadePlane(name = "{b}attn_q.weight", n = d, rows = q_dim(s)), MadePlane(name = "{b}attn_k.weight", n = d, rows = kv_dim(s)),
        MadePlane(name = "{b}attn_v.weight", n = d, rows = kv_dim(s), ones_at = 0l), MadePlane(name = "{b}attn_output.weight", n = q_dim(s), rows = d, ones_at = 0l),
        MadePlane(name = "{b}ffn_gate.weight", n = d, rows = s.ffn), MadePlane(name = "{b}ffn_up.weight", n = d, rows = s.ffn), MadePlane(name = "{b}ffn_down.weight", n = s.ffn, rows = d),
        MadePlane(name = "{b}attn_norm.weight", n = d, rows = 1l, floats = true, value = 1.0), MadePlane(name = "{b}ffn_norm.weight", n = d, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_q_norm.weight", n = s.head, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_k_norm.weight", n = s.head, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_conv_proj.weight", n = d, rows = mix_dim(s)), MadePlane(name = "{b}ffn_conv_proj.weight", n = d, rows = mix_dim(s)),
        MadePlane(name = "{b}attn_conv_base", n = d, rows = 4l, floats = true, value = 1.0), MadePlane(name = "{b}ffn_conv_base", n = d, rows = 4l, floats = true, value = 1.0)]
}

//! a layer's weights hand a row's values on as they are, and every key weighs the same; its join copies layer number `copied` of the `reads` it reads and drops the rest; `hashed` = every weight is a number of its own, two planes' in Q4_0 or,
//! where the rank is 256, both tables' in Q4_K
def private made_planes(s : DflashShape; reads, copied : int64; hashed : bool) : array<MadePlane> {
    let d = s.dim
    var all <- [MadePlane(name = "fc.weight", n = reads * d, rows = d, ones_at = copied * d),
        MadePlane(name = "enc.output_norm.weight", n = d, rows = 1l, floats = true, value = 64.0),
        MadePlane(name = "output_norm.weight", n = d, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "selector_hidden.weight", n = d, rows = s.rank),
        MadePlane(name = "selector_predecessor.weight", n = s.rank, rows = s.vocab),
        MadePlane(name = "selector_successor.weight", n = s.rank, rows = s.vocab)]
    for (l in range64(s.layers)) {
        all |> push_from(layer_planes(s, l))
    }
    if (hashed) {
        for (p, i in all, count(1)) {
            p.seed = uint(i)
            if (s.rank != 256l && (p.name == "blk.0.attn_q.weight" || p.name == "blk.0.ffn_gate.weight")) {
                p.kind = GGML_TYPE_Q4_0
            } elif (s.rank == 256l && starts_with(p.name, "selector_") && p.name != "selector_hidden.weight") {      // a row is a whole block
                p.kind = GGML_TYPE_Q4_K
            }
        }
    }
    return <- all
}

def private kind_of(p : MadePlane) : int => p.floats ? GGML_TYPE_F32 : p.kind
def private bytes_of(p : MadePlane) : int64 => (ggml_type_bytes(kind_of(p), p.n * p.rows) + 31l) / 32l * 32l

def private hash_of(seed : uint; i : int64) : uint {
    var h = (uint(i) + seed * 0x9e3779b9u) * 0x85ebca6bu
    h ^= h >> 15u
    h *= 0xc2b2ae35u
    return h ^ (h >> 13u)
}

//! floats from 0.5 to 1.5, or blocks of 32 under one scale: a row of 1024 such weights makes values about as large as those it reads
def private put_hashed(var b : array<uint8>; at : int64; p : MadePlane) {
    if (p.floats) {
        unsafe {
            var f = addr<float?>(b[at])
            for (i in range64(p.n * p.rows)) {
                f[i] = 0.5 + float(hash_of(p.seed, i) & 0xffffu) / 65536.0
            }
        }
        return
    }
    if (p.kind == GGML_TYPE_Q4_K) {
        for (i in range64(p.n * p.rows / 256l * 144l)) {
            let k = i % 144l            // two halves, 1/512 and 1/64, then the scales and the weights
            b[at + i] = k == 1l ? 0x18u8 : k == 3l ? 0x24u8 : k < 4l ? 0u8 : uint8(hash_of(p.seed, i) >> 24u)
        }
        return
    }
    let bytes = p.kind == GGML_TYPE_Q4_0 ? 16l : 32l
    let scale = p.kind == GGML_TYPE_Q4_0 ? 0x20u8 : starts_with(p.name, "selector_") ? 0x1cu8 : 0x10u8     // 1/128, 1/256 and 1/2048 as halves
    for (i in range64(p.n * p.rows / 32l * bytes)) {
        let from = at + i / bytes * (bytes + 2l)
        b[from + 1l] = scale
        b[from + 2l + i % bytes] = uint8(hash_of(p.seed, i) >> 24u)
    }
}

def private put_plane(var b : array<uint8>; at : int64; p : MadePlane; norm : array<float>) {
    if (p.seed != 0u) {
        put_hashed(b, at, p)
        return
    }
    unsafe {
        if (p.floats) {
            var f = addr<float?>(b[at])
            for (i in range64(p.n * p.rows)) {
                f[i] = p.name == "output_norm.weight" ? norm[i] : find(p.name, "conv_base") >= 0 && i / p.n % 2l == 1l ? 0.0 : p.value   // no part of the row before
            }
        } elif (p.ones_at >= 0l) {
            for (r in range64(p.rows)) {
                let one = r * p.n + p.ones_at + r
                let bytes = at + one / 32l * 34l        // a scale of 1.0 as a half, then 32 bytes
                b[bytes + 1l] = 0x3cu8
                b[bytes + 2l + one % 32l] = 1u8
            }
        }
    }
}

//! the shape that fits a model of `dim` values a row (1024: eight heads of 128) and `vocab` tokens
def made_shape(dim, vocab : int64; window : int64 = 256l) : DflashShape =>
    DflashShape(layers = 1l, dim = dim, ffn = 256l, heads = dim / 128l, kv_heads = dim / 128l, head = 128l, vocab = vocab, eps = 1.0e-6, theta = 10000.0, rows = 8l,
        mask = 3l, window = window, group = 64l, rank = 64l, top = 4l)

//! ... written to `path`, over the trunk's layers `reads`, whose own last norm is `norm`; with none given every weight is hashed. `copied` = the index in `reads` of the layer the drafter goes by, -1 = the last
def write_dflash(t : T?; path : string; s : DflashShape; reads : array<int64>; norm : array<float>; wrong : MadeWrong = MadeWrong(); copied : int64 = -1l) {
    var inscope planes <- made_planes(s, long_length(reads), copied < 0l ? long_length(reads) - 1l : copied, empty(norm))
    if (!empty(wrong.without)) {
        planes |> erase_if($(p) => p.name == wrong.without)
    }
    if (!empty(wrong.more)) {
        planes |> push(MadePlane(name = wrong.more, n = 32l, rows = 1l, floats = true))
    }
    for (p in planes) {
        p.kind = p.name == wrong.in_q4 ? GGML_TYPE_Q4_0 : p.kind
    }
    var inscope @exact_size b : array<uint8>
    gguf_header(b, uint64(long_length(planes)), empty(wrong.also) ? 17ul : 18ul)
    gguf_kv_str(b, "general.architecture", "dflash")
    for (name, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length", "block_size",
            "attention.sliding_window", "conv_kernel_size", "conv_group_size", "selector_rank", "selector_top_k"],
            [s.layers, s.dim, s.ffn, s.heads, s.kv_heads, s.head, s.rows, s.window, 2l, s.group, s.rank, s.top]) {
        gguf_kv_u32(b, "dflash.{name}", uint64(name == wrong.key ? wrong.said : v))
    }
    gguf_kv_f32_bits(b, "dflash.attention.layer_norm_rms_epsilon", 0x358637BDul)
    gguf_kv_f32_bits(b, "dflash.rope.freq_base", 0x461C4000ul)
    gguf_kv_u32(b, "tokenizer.ggml.mask_token_id", uint64(wrong.key == "mask" ? wrong.said : s.mask))
    gguf_kv_i32_array(b, "dflash.target_layers", [for (l in reads); int(l + 1l)])
    if (wrong.also == "scaling") {
        gguf_kv_str(b, "dflash.rope.scaling.type", "yarn")
    } elif (wrong.also == "whole") {
        gguf_kv_i32_array(b, "dflash.attention.sliding_window_pattern", [0])
    }
    var end = 0l
    for (p in planes) {
        gguf_tensor_info(b, p.name, p.rows == 1l ? [uint64(p.n)] : [uint64(p.n), uint64(p.rows)], kind_of(p), uint64(end))
        end += bytes_of(p)
    }
    gguf_pad_data(b)
    var at = long_length(b)
    b |> reserve(at + end)
    b |> resize(at + end)
    for (p in planes) {
        put_plane(b, at, p, norm)
        at += bytes_of(p)
    }
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the drafter")
    }
}

// ===== the same math in plain floats =====

//! row `row` of a plane, as its file has it
def private row_into(var w : array<float>; f : WeightFile; plane, row : int64) {
    let p & = unsafe(f.planes[plane])
    w |> resize(p.n)
    if (p.fmt == KqFmt.k4) {
        unsafe {
            let from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off) + row * p.n / 256l * 144l
            for (b in range64(p.n / 256l)) {
                dequant_q4k_superblock_p(from, b * 144l, addr(w[0]), b * 256l)
            }
        }
        return
    }
    let nibbles = p.fmt == KqFmt.q40
    let size = nibbles ? 18l : 34l
    unsafe {
        let from = reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off) + row * p.n / 32l * size
        for (b in range64(p.n / 32l)) {
            let own = from + b * size
            let scale = f16_to_f32(uint(own[0]) | (uint(own[1]) << 8u))
            for (i in range64(32l)) {
                let code = nibbles ? ((int(own[2l + i % 16l]) >> (i < 16l ? 0 : 4)) & 15) - 8 : int(int8(own[2l + i]))
                w[b * 32l + i] = float(code) * scale
            }
        }
    }
}

//! `x`'s rows, each times the plane's rows below `most`
def private times(f : WeightFile; plane : int; x : array<float>; most : int64 = 1l << 40l) : array<float> {
    let p & = unsafe(f.planes[plane])
    let d = min(p.values / p.n, most)
    let rows = long_length(x) / p.n
    var out : array<float>
    out |> resize(rows * d)
    var inscope w : array<float>
    for (c in range64(d)) {
        row_into(w, f, int64(plane), c)
        for (r in range64(rows)) {
            var sum = float4(0.0)
            unsafe {
                let a = addr<float4 const?>(w[0])
                let b = addr<float4 const?>(x[r * p.n])
                for (i in range64(p.n / 4l)) {
                    sum += a[i] * b[i]
                }
            }
            out[r * d + c] = sum.x + sum.y + sum.z + sum.w
        }
    }
    return <- out
}

//! rows of the norm's own length, each over its root mean square
def private normed(f : WeightFile; plane : int; x : array<float>; eps : float) : array<float> {
    var inscope w <- f32_values(f, plane)
    let n = long_length(w)
    var out : array<float>
    out |> resize(length(x))
    for (r in range64(long_length(x) / n)) {
        var sum = 0.0lf
        for (i in range64(n)) {
            sum += double(x[r * n + i]) * double(x[r * n + i])
        }
        let by = 1.0 / sqrt(float(sum / double(n)) + eps)
        for (i in range64(n)) {
            out[r * n + i] = x[r * n + i] * by * w[i]
        }
    }
    return <- out
}

//! rows of `heads` heads normed and turned by their places, the first at `pos`
def private turned(f : WeightFile; plane : int; x : array<float>; s : DflashShape; heads, pos : int64) : array<float> {
    var out <- normed(f, plane, x, s.eps)
    let half = s.head / 2l
    for (h in range64(long_length(x) / s.head)) {
        for (i in range64(half)) {
            let angle = float(pos + h / heads) * pow(s.theta, -float(i) / float(half))
            let a = out[h * s.head + i]
            let b = out[h * s.head + half + i]
            out[h * s.head + i] = a * cos(angle) - b * sin(angle)
            out[h * s.head + half + i] = a * sin(angle) + b * cos(angle)
        }
    }
    return <- out
}

//! each row of a block mixed with the one before it, `side` 0 into a sublayer and 1 out of it
def private mixed(x, factors, base : array<float>; s : DflashShape; side : int64) : array<float> {
    let groups = s.dim / s.group
    return <- [for (at in range64(long_length(x)));
        x[at] * (base[2l * side * s.dim + at % s.dim] + factors[at / s.dim * mix_dim(s) + 2l * side * groups + at % s.dim / s.group])
        + (at < s.dim ? 0.0
            : x[at - s.dim] * (base[(2l * side + 1l) * s.dim + at % s.dim] + factors[at / s.dim * mix_dim(s) + (2l * side + 1l) * groups + at % s.dim / s.group]))]
}

//! the rows at `pos` on over the keys of the rows from `lo` on, their own the last of them; row 0 of `k` and `v` is the one at `lo`
def private attended(q, k, v : array<float>; s : DflashShape; lo, pos : int64) : array<float> {
    let hs = s.head
    var out : array<float>
    out |> resize(length(q))
    let keys = long_length(k) / kv_dim(s)
    var inscope weights : array<float>
    weights |> resize(keys)
    for (at in range64(long_length(q) / hs)) {
        let place = pos + at / s.heads
        let kv = at % s.heads / (s.heads / s.kv_heads) * hs
        var best = -FLT_MAX
        for (j in range64(keys)) {
            var dot = 0.0
            for (i in range64(hs)) {
                dot += q[at * hs + i] * k[j * kv_dim(s) + kv + i]
            }
            weights[j] = abs(lo + j - place) < s.window ? dot / sqrt(float(hs)) : -FLT_MAX
            best = max(best, weights[j])
        }
        var sum = 0.0
        for (j in range64(keys)) {
            weights[j] = weights[j] == -FLT_MAX ? 0.0 : exp(weights[j] - best)
            sum += weights[j]
        }
        for (j in range64(keys)) {
            for (i in range64(hs)) {
                out[at * hs + i] += weights[j] / sum * v[j * kv_dim(s) + kv + i]
            }
        }
    }
    return <- out
}

//! `kept` from its float `from` on, then `own`
def private behind(kept, own : array<float>; from : int64) : array<float> {
    var all <- [for (i in range64(from, long_length(kept))); kept[i]]
    all |> push_from(own)
    return <- all
}

//! the drafts a walk picks behind `feed`: of each row's best tokens `ids`, whose logits are `vals`, the one that follows the last pick best
//! by the row itself, `by`, in the selector's width
def walked(f : DflashFile; ids : array<int64>; vals, by : array<float>; feed : int64) : array<int64> {
    let s & = unsafe(f.shape)
    var picks : array<int64>
    picks |> reserve(long_length(ids) / s.top)
    var inscope before, after : array<float>
    var pred = feed
    for (r in range64(long_length(ids) / s.top)) {
        row_into(before, f.weights, int64(f.before), pred)
        var best = -FLT_MAX
        for (c in range64(r * s.top, (r + 1l) * s.top)) {
            row_into(after, f.weights, int64(f.after), ids[c])
            var score = vals[c]
            for (i in range64(s.rank)) {
                score += before[i] * after[i] * by[r * s.rank + i]
            }
            if (score > best) {
                best = score
                pred = ids[c]
            }
        }
        picks |> push(pred)
    }
    return <- picks
}

//! what the block's last rows are picked by: the logits of each row's best tokens by the model's own table, best first, and the row
//! itself in the selector's width
struct DflashSays {
    ids : array<int64>
    vals : array<float>
    narrowed : array<float>
}

def private says(f : DflashFile; trunk : Qwen35File; x : array<float>; likely : int64) : DflashSays {
    let s & = unsafe(f.shape)
    var inscope last <- normed(f.weights, f.out_norm, x, s.eps)
    var inscope logits <- times(trunk.weights, trunk.head, last, likely)
    var narrowed <- times(f.weights, f.select, last)
    let rows = long_length(x) / s.dim
    var vals : array<float>
    var ids : array<int64>
    vals |> reserve(rows * s.top)
    ids |> reserve(rows * s.top)
    for (r in range64(rows)) {
        for (_ in range64(s.top)) {
            var top = 0l
            for (c in range64(1l, likely)) {
                top = logits[r * likely + c] > logits[r * likely + top] ? c : top
            }
            vals |> push(logits[r * likely + top])
            ids |> push(top)
            logits[r * likely + top] = -FLT_MAX
        }
    }
    return <- DflashSays(ids <- ids, vals <- vals, narrowed <- narrowed)
}

//! What `f` drafts `n` tokens behind `feed` by: `wide` = the trunk's rows it read, the first at position `start` and the last the one before `feed`
def dflash_says(f : DflashFile; trunk : Qwen35File; wide : array<float>; start, likely, feed, n : int64) : DflashSays {
    let s & = unsafe(f.shape)
    let w & = unsafe(f.weights)
    let pos = start + long_length(wide) / wide_dim(f)
    let lo = max(start, pos + s.rows - s.window)
    var inscope kept <- normed(w, f.join_norm, times(w, f.join, wide), s.eps)
    var x : array<float>
    x |> reserve(s.rows * s.dim)
    var inscope row : array<float>
    for (r in range64(s.rows)) {
        row_into(row, trunk.weights, int64(trunk.embed), r == 0l ? feed : s.mask)
        x |> push_from(row)
    }
    for (y in f.layers) {
        var inscope a <- normed(w, y.attn_norm, x, s.eps)
        var inscope a_factors <- times(w, y.attn_mix, a)
        var inscope a_base <- f32_values(w, y.attn_base)
        var inscope m <- mixed(a, a_factors, a_base, s, 0l)
        let from = (lo - start) * kv_dim(s)
        var inscope k <- behind(turned(w, y.k_norm, times(w, y.k, kept), s, s.kv_heads, start), turned(w, y.k_norm, times(w, y.k, m), s, s.kv_heads, pos), from)
        var inscope v <- behind(times(w, y.v, kept), times(w, y.v, m), from)
        var inscope att <- attended(turned(w, y.q_norm, times(w, y.q, m), s, s.heads, pos), k, v, s, lo, pos)
        var inscope a_out <- mixed(times(w, y.o, att), a_factors, a_base, s, 1l)
        for (to, more in x, a_out) {
            to += more
        }
        var inscope b <- normed(w, y.ffn_norm, x, s.eps)
        var inscope b_factors <- times(w, y.ffn_mix, b)
        var inscope b_base <- f32_values(w, y.ffn_base)
        var inscope g <- mixed(b, b_factors, b_base, s, 0l)
        var inscope gate <- times(w, y.gate, g)
        for (to, up in gate, times(w, y.up, g)) {
            to *= up / (1.0 + exp(-to))
        }
        var inscope b_out <- mixed(times(w, y.down, gate), b_factors, b_base, s, 1l)
        for (to, more in x, b_out) {
            to += more
        }
    }
    return <- says(f, trunk, [for (i in range64(s.dim, (n + 1l) * s.dim)); x[i]], likely)
}
