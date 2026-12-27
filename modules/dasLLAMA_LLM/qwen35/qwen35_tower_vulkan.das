options gen2
options _dasllama_internal = true

module qwen35_tower_vulkan shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete   // FaArgs
require dasllama/dasllama_gpu_math   // BIAS_ACT_NONE, BIAS_ACT_GELU_TANH
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul
require dasllama/dasllama_vulkan_weight_image
require dasllama_llm/dasllama_llm
require qwen35/qwen35_card   // WINDOW
require qwen35/qwen35_file
require qwen35/qwen35_tower public
require daslib/math_boost
require math
require vulkan

//! The tower on a Vulkan card: its weights beside the trunk's, in Q8_0, and the launches the trunk's driver records into commands of
//! their own, a picture at a time. A picture's rows go through in slices no longer than the trunk's window, so the trunk's tables
//! serve its multiplies and no launch grows with the picture but by the keys a slice attends. Nothing here waits for the card

let private IMAGE = ImageKind(family = "qwen35-tower", home = "vulkan", version = 1ul, slab = VUL_SLAB)     //!< the version goes up with the order the file's planes are taken in
let private WIDEST_HEAD = 128l
let private KEY_ROWS = 256l             //!< a multiple of every tile the attention's kernels read keys in
let private PICTURE_WORK = 8_388_608l   //!< a picture's command ends past so many times a patch meets a patch

enum private DeskPart {
    pixels
    places
    cosines
    sines
    end
}

struct private TowerMuls {              //! the names are `TowerLayer`'s; a row of floats is the first of its floats in `numbers`
    qkv : VulMul = VulMul()
    out : VulMul = VulMul()
    up : VulMul = VulMul()
    down : VulMul = VulMul()
    attn_norm : uint
    attn_shift : uint
    ffn_norm : uint
    ffn_shift : uint
    qkv_bias : uint
    out_bias : uint
    up_bias : uint
    down_bias : uint
}

//! a picture's scratch: a row a patch, or where it says so a row of a slice
struct private TowerScratch {
    // for the whole picture
    cosines : RailBuf
    sines : RailBuf
    x : RailBuf
    normed : RailBuf
    // the stem's, a layer's and the join's share one memory: first the stem's, the last three of a slice
    pixels : RailBuf
    places : RailBuf
    patches : VulX = VulX()
    first : RailBuf
    second : RailBuf
    // a layer's: queries, keys, values and `heads` as wide as the attention's kernel takes them, all behind `v` of a slice
    q : RailBuf
    k : RailBuf
    v : RailBuf
    rows : VulX = VulX()                //! normed rows as a multiply reads them
    qkv : RailBuf
    heads : RailBuf
    att : VulX = VulX()
    y : RailBuf
    up : VulX = VulX()
    // the join's, of a slice
    blocks : VulX = VulX()              //! four rows side by side
    joined : VulX = VulX()
}

class Qwen35TowerVulkan {
    file : TowerFile = TowerFile()
    shape : TowerShape
    cap : int64                         //! the most rows of the trunk's a picture takes
    khr : bool                          //! the attention is on the KHR matrix cores, not on the vendor's own
    weights : VulWeights = VulWeights()
    layers : array<TowerMuls>
    patch : VulMul = VulMul()           //! `first` and `second` of `TowerFile`
    join : VulMul = VulMul()
    emit : VulMul = VulMul()
    numbers : RailBuf                   //! every row of floats the file has
    patch_bias : uint
    norm : uint
    shift : uint
    join_bias : uint
    emit_bias : uint
    t : TowerScratch = TowerScratch()
    made : RailBuf                      //! the last picture's rows, as the trunk reads them
    muls : RailBuf                      //! the trunk's driver's
    desk : HostBuf                      //! the pixels, the places and the rope of a picture on their way to the card
    @scratch cos_rows : array<float>
    @scratch sin_rows : array<float>
    @scratch place_rows : array<float>

    //! the values of a head as the attention's kernel takes them, zeros behind the head's own
    def const wide_head : int64 => head_of(shape) <= 64l ? 64l : WIDEST_HEAD
    def const most_patches : int64 => cap * BLOCK * BLOCK
    def const pairs : int64 => head_of(shape) / 2l

    //! where the desk has a part, in floats
    def const desk_at(part : DeskPart) : int64 {
        let turns = PATCH_FLOATS + shape.dim
        let of_a_patch = fixed_array(0l, PATCH_FLOATS, turns, turns + pairs(), turns + 2l * pairs())
        return most_patches() * of_a_patch[int(part)]
    }

    //! the picture on the desk; how many patches it is
    def to_desk(picture : VisionImage; grid : int2) : int64 {
        tower_rope(file, grid, cos_rows, sin_rows)
        unsafe {
            var to = reinterpret<float?>(desk.mapped)
            patches_into(to + desk_at(DeskPart.pixels), picture, grid)
            ordered_places_into(to + desk_at(DeskPart.places), file, grid, place_rows)
            memcpy(to + desk_at(DeskPart.cosines), addr(cos_rows[0]), long_length(cos_rows) * 4l)
            memcpy(to + desk_at(DeskPart.sines), addr(sin_rows[0]), long_length(sin_rows) * 4l)
        }
        return patches_in(grid)
    }

    //! the most rows one launch may take over the keys of a picture of `n` patches
    def const slice_rows(n : int64) : int64 => vk_pf_window_rows(WINDOW, n, shape.heads * wide_head())

    def const each_slice(n, most : int64; blk : block<(row, rows : int64) : void>) {
        for (i in range64((n + most - 1l) / most)) {
            invoke(blk, i * most, min(most, n - i * most))
        }
    }

    //! a slice's place in what has a row a patch. It is as long whatever the picture's size, and on a card with memory of its own
    //! starts where every picture's does, so there its bindings are made once
    def const slice_at(r : RailBuf; row, bytes : int64) : RailBuf => rows_at(r, row, min(WINDOW, r.bytes / bytes - row), bytes)

    //! The `n` patches on the desk into rows of the trunk's. `cut` runs wherever the parts share memory, and often enough between for
    //! a command that ends there to be a short one
    def encode(var s : VulCmd; k : VulKit; n : int64; cut : block) {
        stem(s, k, n)
        invoke(cut)
        var work = 0l
        for (l in range64(shape.layers)) {
            turn_heads(s, k, l, n)
            each_slice(n, slice_rows(n)) $(row, rows) {
                attend_and_feed(s, k, l, row, rows, n)
                work += rows * n
                if (work >= PICTURE_WORK) {
                    invoke(cut)
                    work = 0l
                }
            }
        }
        invoke(cut)
        join_blocks(s, k, n / (BLOCK * BLOCK))
    }

    //! the patches off the desk, multiplied into rows, each its learned place added, and normed for the first layer
    def stem(var s : VulCmd; k : VulKit; n : int64) {
        let d = shape.dim
        for (to, part, row in [t.pixels, t.places, t.cosines, t.sines], [DeskPart.pixels, DeskPart.places, DeskPart.cosines, DeskPart.sines], [PATCH_FLOATS, d, pairs(), pairs()]) {
            carry(s, RailBuf(dev = desk.buf, bytes = n * row * 4l, off = desk_at(part) * 4l), to, n * row * 4l)
        }
        each_slice(n, slice_rows(n)) $(row, rows) {
            let run = window_rows(rows)
            var x = t.patches
            x.floats = slice_at(t.pixels, row, PATCH_FLOATS * 4l)
            convert_rows(s, x, mul_forms(patch, run), PATCH_FLOATS, run)
            run_mul(s, k, patch, run, x, [VulY(at = t.first, stride = d), VulY(at = t.second, stride = d)], muls)
            add_rows(s, t.first, t.second, t.first, rows * d)
            add_bias(s, t.first, patch_bias, d, rows, BIAS_ACT_NONE)
            let into = slice_at(t.x, row, d * 4l)
            add_rows(s, t.first, slice_at(t.places, row, d * 4l), into, rows * d)
            var pc = gk_ln_args(uint(d), uint(rows), shape.eps, layers[0].attn_norm, layers[0].attn_shift)
            var at = seat_tower_ln_cls(fixed_array(into, slice_at(t.normed, row, d * 4l), numbers))
            enc_tower_ln_cls(s.raw, s.h, at, pc, rows)
        }
    }

    //! layer `l`'s queries, keys and values of every patch, turned by where it is
    def turn_heads(var s : VulCmd; k : VulKit; l, n : int64) {
        let y & = unsafe(layers[l])
        let d = shape.dim
        let wide = shape.heads * wide_head()
        each_slice(n, slice_rows(n)) $(row, rows) {
            let run = window_rows(rows)
            run_mul(s, k, y.qkv, run, normed_rows(s, y.qkv, row, run), [VulY(at = t.qkv, stride = 3l * d)], muls)
            add_bias(s, t.qkv, y.qkv_bias, 3l * d, rows, BIAS_ACT_NONE)
            var rope_at = seat_tower_rope_tab_cls(fixed_array(t.qkv, slice_at(t.cosines, row, pairs() * 4l), slice_at(t.sines, row, pairs() * 4l)))
            for (from in [0l, d]) {
                var pc = GkRopeTabArgs(rows = uint(rows), qs = uint(3l * d), col = uint(from), d = uint(d), dh = uint(head_of(shape)))
                enc_tower_rope_tab_cls(s.raw, s.h, rope_at, pc, (rows * d / 2l + 255l) / 256l)
            }
            // the attention's kernel reads its keys a whole tile at a time: past the last of them are zeros
            let whole = row + rows == n ? round_up(n, KEY_ROWS) - row : rows
            let wgs = (whole * wide + 255l) / 256l
            var pc = GkRestrideArgs(rows = uint(rows), rows_pad = uint(whole), nheads = uint(shape.heads), hs = uint(head_of(shape)), hsp = uint(wide_head()), sstride = uint(3l * d))
            var q_at = seat_tower_hpad_cls(fixed_array(t.qkv, slice_at(t.q, row, wide * 4l)))
            enc_tower_hpad_cls(s.raw, s.h, q_at, pc, wgs)
            for (to, from in [t.k, t.v], [d, 2l * d]) {
                pc.soff = uint(from)
                var at = seat_tower_hpad16_cls(fixed_array(t.qkv, slice_at(to, row, wide * 2l)))
                enc_tower_hpad16_cls(s.raw, s.h, at, pc, wgs)
            }
        }
    }

    //! layer `l` on rows `row .. row + rows` of the picture's `n`: each over all of them, then through the feed-forward
    def attend_and_feed(var s : VulCmd; k : VulKit; l, row, rows, n : int64) {
        let y & = unsafe(layers[l])
        let d = shape.dim
        let ffn = wide_of(shape.ffn)
        let wide = shape.heads * wide_head()
        let run = window_rows(rows)
        var asked = FaArgs(rows = uint(rows), w0 = uint(n - rows), qd = uint(wide), kvd = uint(wide), kv_mul = 1u, scale = 1.0 / sqrt(float(head_of(shape))))
        var over = fa_stamp_seat(khr, fixed_array(slice_at(t.q, row, wide * 4l), t.k, t.v, t.heads))
        fa_stamp_enc(khr, wide_head(), false, false, false, false, s.raw, s.h, over, asked, fa_stamp_wgs(khr, shape.heads, rows), true)
        var pc = GkRestrideArgs(rows = uint(rows), rows_pad = uint(rows), nheads = uint(shape.heads), hs = uint(head_of(shape)), hsp = uint(wide_head()), sstride = uint(d))
        var at = seat_tower_hunpad_cls(fixed_array(t.heads, t.att.floats))
        enc_tower_hunpad_cls(s.raw, s.h, at, pc, (rows * wide + 255l) / 256l)
        convert_rows(s, t.att, mul_forms(y.out, run), d, run)
        run_mul(s, k, y.out, run, t.att, [VulY(at = t.y, stride = d)], muls)
        add_norm(s, y.out_bias, y.ffn_norm, y.ffn_shift, row, rows)
        run_mul(s, k, y.up, run, normed_rows(s, y.up, row, run), [VulY(at = t.up.floats, stride = ffn)], muls)
        add_bias(s, t.up.floats, y.up_bias, ffn, rows, BIAS_ACT_GELU_TANH)
        convert_rows(s, t.up, mul_forms(y.down, run), ffn, run)
        run_mul(s, k, y.down, run, t.up, [VulY(at = t.y, stride = d)], muls)
        let last = l + 1l == shape.layers
        add_norm(s, y.down_bias, last ? norm : layers[l + 1l].attn_norm, last ? shift : layers[l + 1l].attn_shift, row, rows)
    }

    //! `n` blocks, each its four normed rows side by side, into rows of the trunk's
    def join_blocks(var s : VulCmd; k : VulKit; n : int64) {
        let d = BLOCK * BLOCK * shape.dim
        each_slice(n, WINDOW) $(row, rows) {
            let run = window_rows(rows)
            var x = t.blocks
            x.floats = slice_at(t.normed, row, d * 4l)
            convert_rows(s, x, mul_forms(join, run), d, run)
            run_mul(s, k, join, run, x, [VulY(at = t.joined.floats, stride = d)], muls)
            add_bias(s, t.joined.floats, join_bias, d, rows, BIAS_ACT_GELU_TANH)
            convert_rows(s, t.joined, mul_forms(emit, run), d, run)
            let to = slice_at(made, row, shape.out * 4l)
            run_mul(s, k, emit, run, t.joined, [VulY(at = to, stride = shape.out)], muls)
            add_bias(s, to, emit_bias, shape.out, rows, BIAS_ACT_NONE)
        }
    }

    // ===== what the parts share =====

    //! the normed rows from row `row` on in the form `m` reads
    def normed_rows(var s : VulCmd; m : VulMul; row : int64; run : MulRun) : VulX {
        var x = t.rows
        x.floats = slice_at(t.normed, row, shape.dim * 4l)
        convert_rows(s, x, mul_forms(m, run), shape.dim, run)
        return x
    }

    def add_rows(var s : VulCmd; a, b, to : RailBuf; n : int64) {
        var at = seat_tts_add_scale_cls(fixed_array(a, b, to))
        var pc = GkAddScaleArgs(nelem = uint(n), scale = 1.0)
        enc_tts_add_scale_cls(s.raw, s.h, at, pc, n)
    }

    //! the row at `bias` added to each of `n` rows of `d` values, then the activation
    def add_bias(var s : VulCmd; x : RailBuf; bias : uint; d, n : int64; act : uint) {
        var at = seat_tower_bias_act_cls(fixed_array(x, numbers))
        var pc = GkBiasActArgs(d = uint(d), nelem = uint(n * d), boff = bias, act = act)
        enc_tower_bias_act_cls(s.raw, s.h, at, pc, rq_wgs(false, n * d))
    }

    //! the rows of a sublayer in `t.y`, `bias` added, onto the picture's rows from `row` on, and what comes of it normed for the next one
    def add_norm(var s : VulCmd; bias, norm_at, shift_at : uint; row, rows : int64) {
        let bytes = shape.dim * 4l
        var at = seat_tower_post_add_ln_cls(fixed_array(slice_at(t.x, row, bytes), t.y, slice_at(t.normed, row, bytes), numbers))
        var pc = gk_add_ln_args(uint(shape.dim), uint(rows), shape.eps, bias, true, norm_at, shift_at)
        enc_tower_post_add_ln_cls(s.raw, s.h, at, pc, rows)
    }

    // ===== at load =====

    //! the multiplies of the file's planes, once its weights have their buffers
    def lay_weights(var k : VulKit) {
        let last = length(weights.bufs) - 1         // the floats fill it alone
        numbers = RailBuf(dev = vul_norm_at(file.weights, weights, file.patch_bias).dev, bytes = int64(weights.ends[last] - (last > 0 ? weights.ends[last - 1] : 0ul)))
        patch_bias = first_float(file.patch_bias)
        norm = first_float(file.norm)
        shift = first_float(file.shift)
        join_bias = first_float(file.join_bias)
        emit_bias = first_float(file.emit_bias)
        patch <- vul_mul(k, weights, [plane(file.first), plane(file.second)])
        join <- vul_mul(k, weights, [plane(file.join)])
        emit <- vul_mul(k, weights, [plane(file.emit)])
        layers |> reserve(shape.layers)
        for (l in file.layers) {
            var y = TowerMuls(attn_norm = first_float(l.attn_norm), attn_shift = first_float(l.attn_shift), ffn_norm = first_float(l.ffn_norm), ffn_shift = first_float(l.ffn_shift),
                qkv_bias = first_float(l.qkv_bias), out_bias = first_float(l.out_bias), up_bias = first_float(l.up_bias), down_bias = first_float(l.down_bias))
            y.qkv <- vul_mul(k, weights, [plane(l.qkv)])
            y.out <- vul_mul(k, weights, [plane(l.out)])
            y.up <- vul_mul(k, weights, [plane(l.up)])
            y.down <- vul_mul(k, weights, [plane(l.down)])
            layers |> emplace(y)
        }
    }

    def const plane(nth : int) : DevPlane => vul_plane_at(file.weights, weights, nth)
    def const first_float(plane : int) : uint => uint(vul_norm_at(file.weights, weights, plane).off / 4l)

    def const each_mul(blk : block<(what : VulMul) : void>) {
        invoke(blk, patch)
        invoke(blk, join)
        invoke(blk, emit)
        for (y in layers) {
            invoke(blk, y.qkv)
            invoke(blk, y.out)
            invoke(blk, y.up)
            invoke(blk, y.down)
        }
    }

    def lay_scratch(var m : VulBump) {
        let n = round_up(most_patches(), KEY_ROWS)
        let d = shape.dim
        let four = BLOCK * BLOCK * d
        let wide = shape.heads * wide_head()
        let ffn = wide_of(shape.ffn)
        let run = window_rows(WINDOW)
        let own & = unsafe(layers[0])
        cos_rows |> reserve(most_patches() * pairs())
        sin_rows |> reserve(most_patches() * pairs())
        place_rows |> reserve(most_patches() * d)
        t.cosines = take_floats(m, n, pairs())
        t.sines = take_floats(m, n, pairs())
        t.x = take_floats(m, n, d)
        t.normed = take_floats(m, n, d)
        let fork = m.bytes
        t.pixels = take_floats(m, n, PATCH_FLOATS)
        t.places = take_floats(m, n, d)
        t.patches = take_x(m, WINDOW, PATCH_FLOATS, mul_forms(patch, run))
        t.first = take_floats(m, WINDOW, d)
        t.second = take_floats(m, WINDOW, d)
        var end = m.bytes
        m.bytes = fork
        t.q = take_floats(m, n, wide)
        t.k = take(m, n * wide * 2l)
        t.v = take(m, n * wide * 2l)
        t.rows = take_x(m, WINDOW, d, mul_forms(own.qkv, run) | mul_forms(own.up, run))
        t.qkv = take_floats(m, WINDOW, 3l * d)
        t.heads = take_floats(m, WINDOW, wide)
        t.att = take_x(m, WINDOW, d, mul_forms(own.out, run) | VulForms.floats)
        t.y = take_floats(m, WINDOW, d)
        t.up = take_x(m, WINDOW, ffn, mul_forms(own.down, run) | VulForms.floats)
        end = max(end, m.bytes)
        m.bytes = fork
        t.blocks = take_x(m, WINDOW, four, mul_forms(join, run))
        t.joined = take_x(m, WINDOW, four, mul_forms(emit, run) | VulForms.floats)
        m.bytes = max(end, m.bytes)
    }

    //! the host's side of a picture; "" = the card's driver gave it
    def take_desk : string {
        let bytes = desk_at(DeskPart.end) * 4l
        desk = make_host_buf(bytes, false, [soft = true])
        return desk.buf == 0ul ? "no {bytes >> 20l} MB of memory both sides reach for a picture" : ""
    }
}

//! every kernel the tower launches itself is on the card; settles which matrix cores its attention takes
def tower_kernels_there(var m : Qwen35TowerVulkan) : bool {
    m.khr = !cm2_fa_on()
    return (vulkan_tower_tiles_on() && fa_stamp_ensure(m.khr, m->wide_head(), false, false, false, false, true) && ensure_tower_ln_cls() && ensure_tower_post_add_ln_cls()
        && ensure_tower_bias_act_cls() && ensure_tower_rope_tab_cls() && ensure_tower_hpad_cls() && ensure_tower_hpad16_cls() && ensure_tower_hunpad_cls() && ensure_tts_add_scale_cls())
}

//! the tower's file the settings name, for `trunk`; `why` = what keeps it from seeing here. With none named `path` is empty
def open_tower_vulkan(how : LlmSettings; trunk : Qwen35Shape) : TowerFile => <- open_tower_as_asked(how, trunk, WIDEST_HEAD)

def tower_image(f : TowerFile) : string => image_path(f.path, IMAGE)
def tower_image_ready(f : TowerFile) : bool => empty(f.path) || dev_image_stands(f.weights, f.path, IMAGE)
def bake_tower(f : TowerFile) : string => tower_image_ready(f) ? "" : bake_dev_image(f.weights, f.path, IMAGE)
def serve_tower(var f : TowerFile) : string => serve_dev_image(f.weights, f.path, IMAGE)
def tower_image_bytes(f : TowerFile) : uint64 => dev_image_bytes(f.weights, IMAGE.slab)
def tower_image_room(f : TowerFile) : VulWeights => <- vul_image_room(f.weights, IMAGE)
