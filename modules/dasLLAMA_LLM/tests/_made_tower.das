options gen2
options _dasllama_internal = true

module _made_tower shared public

require dastest/testing_boost public
require dasllama/dasllama_chat_text   // render_parts
require dasllama/dasllama_gguf
require dasllama/dasllama_chat_template   // ModelText, ChatPart
require dasllama/dasllama_vision public
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require dasllama_llm/dasllama_llm
require qwen35/qwen35_tower public
require daslib/f16_cvt
require daslib/fio
require strings
require math

// A picture tower's file made up from hashed weights, and the rows it makes of a picture by the same math in plain floats.

struct private MadeRow {
    name : string
    n : int64               //!< the values of a row
    d : int64 = 1l
    norm : bool             //!< F32; else halves
    base : float            //!< its values lie around this ...
    spread : float          //!< ... this far off at the most
}

//! what a made file has other than a good one
struct MadeTowerWrong {
    key : string            //!< this key of the tower's ...
    said : int64            //!< ... says this
    sort : string = "qwen3vl_merger"
    mean : float = 0.5
    not_gelu : bool            //!< another activation
    without : string        //!< no tensor of this name
    more : string           //!< and one of this name
    typed : string          //!< this tensor ...
    ggml : int              //!< ... of this type
    cut : int64             //!< bytes short
}

def made_tower_shape(dim, heads, ffn, out : int64) : TowerShape =>
    TowerShape(layers = 2l, dim = dim, ffn = ffn, heads = heads, out = out, places_a_side = 5l, eps = 1.0e-6)

//! weights of `n` values a row that keep the size of what they multiply
def private plane(name : string; n, d : int64) : MadeRow => MadeRow(name = name, n = n, d = d, spread = sqrt(3.0 / float(n)))
def private row(name : string; n : int64; base : float = 0.0) : MadeRow => MadeRow(name = name, n = n, norm = true, base = base, spread = 0.25)

def private made_rows(s : TowerShape) : array<MadeRow> {
    let d = s.dim
    let four = 4l * d
    var all <- [MadeRow(name = "v.patch_embd.weight", n = PATCH_FLOATS, d = d, spread = 0.05), MadeRow(name = "v.patch_embd.weight.1", n = PATCH_FLOATS, d = d, spread = 0.05),
        row("v.patch_embd.bias", d), MadeRow(name = "v.position_embd.weight", n = d, d = s.places_a_side * s.places_a_side, norm = true, spread = 1.0),
        row("v.post_ln.weight", d, 1.0), row("v.post_ln.bias", d), plane("mm.0.weight", four, four), row("mm.0.bias", four), plane("mm.2.weight", four, s.out), row("mm.2.bias", s.out)]
    for (l in range64(s.layers)) {
        let b = "v.blk.{l}."
        all |> push_from([row("{b}ln1.weight", d, 1.0), row("{b}ln1.bias", d), row("{b}ln2.weight", d, 1.0), row("{b}ln2.bias", d), plane("{b}attn_qkv.weight", d, 3l * d),
            row("{b}attn_qkv.bias", 3l * d), plane("{b}attn_out.weight", d, d), row("{b}attn_out.bias", d), plane("{b}ffn_up.weight", d, s.ffn), row("{b}ffn_up.bias", s.ffn),
            plane("{b}ffn_down.weight", s.ffn, d), row("{b}ffn_down.bias", d)])
    }
    return <- all
}

def private dims_of(r : MadeRow) : array<uint64> =>
    <- starts_with(r.name, "v.patch_embd.weight") ? [uint64(PATCH), uint64(PATCH), 3ul, uint64(r.d)] : r.d == 1l ? [uint64(r.n)] : [uint64(r.n), uint64(r.d)]

def private bytes_of(r : MadeRow) : int64 => (r.n * r.d * (r.norm ? 4l : 2l) + 31l) / 32l * 32l

def private put_row(var b : array<uint8>; at : int64; r : MadeRow; salt : uint) {
    unsafe {
        var whole = addr<float?>(b[at])
        var half = addr<uint16?>(b[at])
        for (i in range64(r.n * r.d)) {
            var h = (uint(i) + salt * 0x9e3779b9u) * 0x85ebca6bu
            h = (h ^ (h >> 15u)) * 0xc2b2ae35u
            let v = r.base + r.spread * (float((h >> 13u) & 0xffffu) / 32768.0 - 1.0)
            if (r.norm) {
                whole[i] = v
            } else {
                half[i] = uint16(f32_to_f16(v))
            }
        }
    }
}

def write_tower(t : T?; path : string; s : TowerShape; wrong : MadeTowerWrong = MadeTowerWrong()) {
    var inscope rows <- made_rows(s)
    if (!empty(wrong.without)) {
        rows |> erase_if($(r) => r.name == wrong.without)
    }
    if (!empty(wrong.more)) {
        rows |> push(MadeRow(name = wrong.more, n = 32l, norm = true))
    }
    var inscope @exact_size b : array<uint8>
    gguf_header(b, uint64(long_length(rows)), 14ul)
    gguf_kv_str(b, "general.architecture", "clip")
    gguf_kv_str(b, "clip.projector_type", wrong.sort)
    gguf_kv_bool(b, "clip.use_gelu", !wrong.not_gelu)
    for (name, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "projection_dim", "image_size", "patch_size", "spatial_merge_size"],
            [s.layers, s.dim, s.ffn, s.heads, s.out, s.places_a_side * PATCH, PATCH, BLOCK]) {
        gguf_kv_u32(b, "clip.vision.{name}", uint64(name == wrong.key ? wrong.said : v))
    }
    gguf_kv_f32_bits(b, "clip.vision.attention.layer_norm_epsilon", uint64(unsafe(reinterpret<uint>(s.eps))))
    gguf_kv_f32_array(b, "clip.vision.image_mean", [wrong.mean, wrong.mean, wrong.mean])
    gguf_kv_f32_array(b, "clip.vision.image_std", [0.5, 0.5, 0.5])
    var end = 0l
    for (r in rows) {
        gguf_tensor_info(b, r.name, dims_of(r), r.name == wrong.typed ? wrong.ggml : r.norm ? GGML_TYPE_F32 : GGML_TYPE_F16, uint64(end))
        end += bytes_of(r)
    }
    gguf_pad_data(b)
    var at = long_length(b)
    b |> reserve(at + end)
    b |> resize(at + end)
    for (r, i in rows, count(1)) {
        put_row(b, at, r, uint(i))
        at += bytes_of(r)
    }
    b |> resize(at - wrong.cut)
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the tower")
    }
}

//! a picture with no two patches alike
def made_picture(width, height : int; salt : int = 0) : VisionImage {
    var p = VisionImage(width = width, height = height)
    p.rgb <- [for (i in range(width * height * 3)); uint8((i % (width * 3) * 7 / 3 + i / (width * 3) * 5 + i % 3 * 60 + salt * 31) ^ (i / 97 & 15) & 255)]
    return <- p
}

//! `parts` as a chat's template has them, one in angle brackets the marker of that name: `encode` makes none of text
def chat_tokens(words : ModelText; parts : array<string>) : array<int64> {
    var ids : array<int64>
    render_parts(words, [for (p in parts); ChatPart(kind = starts_with(p, "<") ? ChatPartKind.special : ChatPartKind.text, s = p)], "", ids)
    return <- ids
}

//! A 320x256 picture, `colour` above and `below` under it, in a chat's turn that goes on from `ahead` and asks for its colour in a word; it
//! goes with the ask where `shown`. A `large` one is 1280x1024, 1280 rows, those from 1040 on `below` alone, and is asked for both colours
def ask_of_picture(m : LlmModel?; id : int64; words : ModelText; colour, below : uint3; ahead : array<int64>; shown : bool = true; large : bool = false) : StreamAsk {
    var ask = StreamAsk(id = id)
    ask.prompt := ahead
    ask.prompt |> push_from(chat_tokens(words, ["<|im_start|>", "user\n", "<|vision_start|>"]))
    let px = large ? int2(1280, 1024) : int2(320, 256)
    let above = px.x * (large ? 820 : 128) * 3
    let asked = large ? "Which two colors are in this picture?" : "What color is this picture? Answer in one word."
    let grid = m->picture_grid(int64(px.x), int64(px.y))
    let n = rows_of(grid)
    var span = MediaSpan(at = long_length(ask.prompt), n = n, grid = grid, non_causal = true)
    if (shown) {
        span.picture.width = px.x
        span.picture.height = px.y
        span.picture.rgb <- [for (i in range(px.x * px.y * 3)); uint8(i < above ? colour[i % 3] : below[i % 3])]
    }
    ask.spans |> emplace(span)
    let key = hash_combine64(hash("{colour}"), hash("{below}"))
    ask.prompt |> push_from([for (r in range64(n)); media_position_id(key, r)], chat_tokens(words, ["<|vision_end|>", asked, "<|im_end|>", "\n", "<|im_start|>", "assistant\n", "<think>", "\n\n", "</think>", "\n\n"]))
    return <- ask
}

// ===== the same math in plain floats =====

//! a plane's values as its file has them
def private floats_of(f : WeightFile; plane : int) : array<float> {
    let p & = unsafe(f.planes[plane])
    return <- f32_values(f, plane) if (p.norm)
    var out : array<float>
    plane_floats(f, p, 0l, p.values, out)
    return <- out
}

//! each row of `x` times the plane, `bias` added
def private times(f : WeightFile; plane, bias : int; x : array<float>) : array<float> {
    let n = f.planes[plane].n
    let d = f.planes[plane].values / n
    let rows = long_length(x) / n
    let w <- floats_of(f, plane)
    let b <- floats_of(f, bias)
    var out : array<float>
    out |> resize(rows * d)
    for (r in range64(rows)) {
        for (c in range64(d)) {
            var sum = float4(0.0)
            unsafe {
                let a = addr<float4 const?>(w[c * n])
                let v = addr<float4 const?>(x[r * n])
                for (i in range64(n / 4l)) {
                    sum += a[i] * v[i]
                }
            }
            out[r * d + c] = sum.x + sum.y + sum.z + sum.w + b[c]
        }
    }
    return <- out
}

def private normed(f : WeightFile; scale, shift : int; x : array<float>; eps : float) : array<float> {
    let w <- floats_of(f, scale)
    let b <- floats_of(f, shift)
    let n = long_length(w)
    var out : array<float>
    out |> resize(length(x))
    for (r in range64(long_length(x) / n)) {
        var sum = 0.0lf
        for (i in range64(n)) {
            sum += double(x[r * n + i])
        }
        let mean = float(sum / double(n))
        sum = 0.0lf
        for (i in range64(n)) {
            sum += double((x[r * n + i] - mean) * (x[r * n + i] - mean))
        }
        let by = 1.0 / sqrt(float(sum / double(n)) + eps)
        for (i in range64(n)) {
            out[r * n + i] = (x[r * n + i] - mean) * by * w[i] + b[i]
        }
    }
    return <- out
}

def private gelu(x : array<float>) : array<float> =>
    <- [for (v in x); 0.5 * v * (1.0 + tanh(0.7978845608 * (v + 0.044715 * v * v * v)))]

//! a head's values at patch `at`, across and down: the first half of the pairs turn by how far down, the rest by how far across
def private turned(x : array<float>; from, head : int64; at : int2) : array<float> {
    let half = head / 2l
    let part = half / 2l
    var out : array<float>
    out |> resize(head)
    for (i in range64(half)) {
        let angle = float(i < part ? at.y : at.x) * pow(10000.0, -float(i % part) / float(part))
        let a = x[from + i]
        let b = x[from + half + i]
        out[i] = a * cos(angle) - b * sin(angle)
        out[half + i] = a * sin(angle) + b * cos(angle)
    }
    return <- out
}

//! rows of queries, keys and values side by side: every patch over all
def private attended(qkv : array<float>; s : TowerShape; at : array<int2>) : array<float> {
    let hs = head_of(s)
    let n = long_length(at)
    var out : array<float>
    out |> resize(n * s.dim)
    for (h in range64(s.heads)) {
        var inscope q <- [for (r in range64(n)); turned(qkv, r * 3l * s.dim + h * hs, hs, at[r])]
        var inscope k <- [for (r in range64(n)); turned(qkv, (r * 3l + 1l) * s.dim + h * hs, hs, at[r])]
        for (r in range64(n)) {
            var inscope weights <- [for (_j in range64(n)); 0.0]
            var sum = 0.0
            for (j in range64(n)) {
                var dot = 0.0
                for (a, b in q[r], k[j]) {
                    dot += a * b
                }
                weights[j] = exp(dot / sqrt(float(hs)))
                sum += weights[j]
            }
            for (j in range64(n)) {
                for (i in range64(hs)) {
                    out[r * s.dim + h * hs + i] += weights[j] / sum * qkv[(j * 3l + 2l) * s.dim + h * hs + i]
                }
            }
        }
    }
    return <- out
}

//! the picture's patches, blocks of two by two left to right and then down, each its place across and down
def patches_of(grid : int2) : array<int2> {
    var all : array<int2>
    all |> reserve(grid.x * grid.y * 4)
    for (by in range(grid.y)) {
        for (bx in range(grid.x)) {
            all |> push_from([int2(bx, by) * 2, int2(bx * 2 + 1, by * 2), int2(bx * 2, by * 2 + 1), int2(bx * 2 + 1, by * 2 + 1)])
        }
    }
    return <- all
}

//! float `i` of a patch, the reds row by row first, of the picture's -1 to 1
def private pixel(picture : VisionImage; patch : int2; i : int) : float {
    let x = patch.x * 16 + i % 16
    let y = patch.y * 16 + i / 16 % 16
    return (float(picture.rgb[(y * picture.width + x) * 3 + i / 256]) / 255.0 - 0.5) / 0.5
}

def private added(var x : array<float>; y : array<float>) {
    for (a, b in x, y) {
        a += b
    }
}

def private spot(p : int2; side : int64) : int64 => int64(p.y) * side + int64(p.x)

//! the rows of the trunk's a picture of whole blocks is, by the file alone
def reference_rows(f : TowerFile; picture : VisionImage) : array<float> {
    let s = f.shape
    let grid = int2(picture.width, picture.height) / 32
    let at <- patches_of(grid)
    let pixels <- [for (i in range(length(at) * 768)); pixel(picture, at[i / 768], i % 768)]
    var x <- times(f.weights, f.first, f.patch_bias, pixels)
    let second <- times(f.weights, f.second, f.patch_bias, pixels)
    let bias <- floats_of(f.weights, f.patch_bias)
    let places <- floats_of(f.weights, f.places)
    for (p, r in at, count()) {
        let far = float2(p) * float(s.places_a_side - 1l) / float2(grid * 2 - int2(1))
        let lo = min(int2(floor(far)), int2(int(s.places_a_side) - 1))
        let hi = min(lo + int2(1), int2(int(s.places_a_side) - 1))
        let w = far - float2(lo)
        for (i in range64(s.dim)) {
            let up = lerp(places[spot(lo, s.places_a_side) * s.dim + i], places[spot(int2(hi.x, lo.y), s.places_a_side) * s.dim + i], w.x)
            let down = lerp(places[spot(int2(lo.x, hi.y), s.places_a_side) * s.dim + i], places[spot(hi, s.places_a_side) * s.dim + i], w.x)
            let o = int64(r) * s.dim + i
            x[o] += second[o] - bias[i] + lerp(up, down, w.y)
        }
    }
    for (l in f.layers) {
        var inscope qkv <- times(f.weights, l.qkv, l.qkv_bias, normed(f.weights, l.attn_norm, l.attn_shift, x, s.eps))
        added(x, times(f.weights, l.out, l.out_bias, attended(qkv, s, at)))
        var inscope up <- gelu(times(f.weights, l.up, l.up_bias, normed(f.weights, l.ffn_norm, l.ffn_shift, x, s.eps)))
        added(x, times(f.weights, l.down, l.down_bias, up))
    }
    let joined <- gelu(times(f.weights, f.join, f.join_bias, normed(f.weights, f.norm, f.shift, x, s.eps)))
    return <- times(f.weights, f.emit, f.emit_bias, joined)
}

def with_a_made_tower(t : T?; body : block<(path : string) : void>) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_tower", err)
    t |> equal(err, "")
    body |> invoke(path_join(dir_, "made_mmproj.gguf"))
    rmdir_rec(dir_)
}

//! `blk` with the file of each shape every home is asked, and of `more`; `large` = the shape to ask the larger pictures of
def each_made_tower(t : T?; more : array<TowerShape>; blk : block<(path : string; s : TowerShape; large : bool) : void>) {
    var inscope shapes <- [made_tower_shape(128l, 2l, 200l, 192l), made_tower_shape(320l, 4l, 320l, 128l), made_tower_shape(128l, 2l, 64l, 192l)]
    shapes |> push_from(more)
    for (s, i in shapes, count()) {
        with_a_made_tower(t) $(path) {
            write_tower(t, path, s)
            invoke(blk, path, s, i == 1)
        }
    }
}

def each_made_tower(t : T?; blk : block<(path : string; s : TowerShape; large : bool) : void>) {
    each_made_tower(t, array<TowerShape>(), blk)
}

//! how far `got` is from `want` over all, in parts of the size of `want`
def off_by(got : float const?; want : array<float>) : float {
    var miss, size = 0.0lf
    for (w, i in want, count()) {
        let d = double(unsafe(got[i]) - w)
        miss += d * d
        size += double(w) * double(w)
    }
    return float(sqrt(miss / size))
}

//! pictures of a few sizes as a card makes them into rows, against the same math in floats over `own`, the file's. That math is nearly all the
//! time this takes, and it grows as the square of a picture's: the largest is for one tower alone, the control for the smallest picture
def check_pictures(t : T?; own : TowerFile; cap : int64; large : bool; rows_on_card : block<(picture : VisionImage; grid : int2) : float const?>) {
    for (px in [int2(128, 96), int2(96, 160), int2(384, 320), int2(544, 512), int2(100, 70)]) {
        continue if (px.x == 544 && !large)
        let picture <- made_picture(px.x, px.y)
        let grid = picture_grid(int64(px.x), int64(px.y), cap)
        t |> success(px.x == 100 || grid == px / 32, "a picture of whole blocks is taken as it is, {px} on {grid}")
        let got = invoke(rows_on_card, picture, grid)
        var inscope whole <- vision_letterbox(picture, grid * 32)
        var inscope want <- reference_rows(own, whole)
        let off = off_by(got, want)
        t |> success(off < 0.02, "heads of {head_of(own.shape)}, {grid}: off by {off}")
        continue if (px.x != 128)
        var inscope other <- reference_rows(own, made_picture(px.x, px.y, 1))
        t |> success(off_by(got, other) > 0.1, "the control: another picture's rows, {off_by(got, other)}")
    }
}
