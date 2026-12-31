options gen2
options _dasllama_internal = true

module qwen35_tower_cuda shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_classes_tts   // two rows added
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete   // FaArgs
require dasllama/dasllama_gpu_math   // BIAS_ACT_NONE, BIAS_ACT_GELU_TANH
require dasllama_llm/dasllama_llm
require qwen35/qwen35_file
require qwen35/qwen35_tower public
require daslib/math_boost
require math

//! The tower on an NVIDIA card: its weights beside the trunk's, in Q8_0, and the launches the trunk's driver makes on its stream, a
//! picture at a time. A picture's rows go through in slices, so no launch grows with the picture but by the keys a slice attends.
//! Nothing here waits for the card

let private IMAGE = ImageKind(family = "qwen35-tower", home = "cuda", version = 1ul)    //!< the version goes up with the order the file's planes are taken in
let private WIDEST_HEAD = 128l
let SLICE = 2048l                       //!< the most patches of a launch; long, as a short last slice leaves the card's cores idle: a 640 by 480 picture is one slice
let private KEY_ROWS = 256l             //!< a multiple of every tile the attention's kernels read keys in

struct private TowerMuls {              //! the names are `TowerLayer`'s; a row of floats is the first of its floats in `weights`
    qkv : CudMul = CudMul()
    out : CudMul = CudMul()
    up : CudMul = CudMul()
    down : CudMul = CudMul()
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
    cosines : uint64
    sines : uint64
    x : uint64
    normed : uint64
    // the stem's, a layer's and the join's share one memory: first the stem's, the last three of a slice
    pixels : uint64
    places : uint64
    patches : CudX = CudX()
    first : uint64
    second : uint64
    // a layer's: queries, keys, values and `heads` as wide as the attention's kernel takes them, all behind `v` of a slice
    q : uint64
    k : uint64
    v : uint64
    rows : CudX = CudX()                //! normed rows as a multiply reads them
    qkv : uint64
    heads : uint64
    att : CudX = CudX()
    y : uint64
    up : CudX = CudX()
    muls : uint64                       //! what the multiplies sum in, the stem's and the join's too
    // the join's, of a slice
    blocks : CudX = CudX()              //! four rows side by side
    joined : CudX = CudX()
}

class Qwen35TowerCuda {
    file : TowerFile = TowerFile()
    shape : TowerShape
    cap : int64                         //! the most rows of the trunk's a picture takes
    kit : CudKit = CudKit()             //! its own, whose window is a slice
    weights : uint64
    layers : array<TowerMuls>
    patch : CudMul = CudMul()           //! `first` and `second` of `TowerFile`
    join : CudMul = CudMul()
    emit : CudMul = CudMul()
    patch_bias : uint
    norm : uint
    shift : uint
    join_bias : uint
    emit_bias : uint
    t : TowerScratch = TowerScratch()
    made : uint64                       //! the last picture's rows, as the trunk reads them
    desk : CudMapped                    //! the pixels, the places and the rope of a picture on their way to the card
    laid : DeskRows = DeskRows()        //! the host's rows of a picture, on their way to the desk

    //! the values of a head as the attention's kernel takes them, zeros behind the head's own
    def const wide_head : int64 => head_of(shape) <= 64l ? 64l : WIDEST_HEAD
    def const most_patches : int64 => cap * BLOCK * BLOCK
    def const pairs : int64 => head_of(shape) / 2l

    //! the picture on the desk; how many patches it is
    def to_desk(picture : VisionImage; grid : int2) : int64 =>
        picture_to_desk(unsafe(reinterpret<float?>(desk.host)), file, cap, picture, grid, laid)

    //! The `n` patches on the desk into rows of the trunk's; false = the card failed. The desk is free once the card is through
    def encode(var s : void?; n : int64) : bool {
        return false if (!stem(s, n))
        for (l in range64(shape.layers)) {
            turn_heads(s, l, n)
            each_row_tile(n, kit.window) $(row, rows) {
                attend_and_feed(s, l, row, rows, n)
            }
        }
        join_blocks(s, n / (BLOCK * BLOCK))
        return true
    }

    //! the patches off the desk, multiplied into rows, each its learned place added, and normed for the first layer
    def stem(var s : void?; n : int64) : bool {
        let d = shape.dim
        for (to, part, row in [t.pixels, t.places, t.cosines, t.sines], [DeskPart.pixels, DeskPart.places, DeskPart.cosines, DeskPart.sines], [PATCH_FLOATS, d, pairs(), pairs()]) {
            return false if (!cuda_memcpy_dtod(to, desk.dev + uint64(desk_at(shape, cap, part)) * 4ul, uint64(n * row) * 4ul, s))
        }
        each_row_tile(n, kit.window) $(row, rows) {
            let run = window_rows(rows)
            var x = t.patches
            x.floats = float_row(t.pixels, row, PATCH_FLOATS)
            convert_rows(s, x, mul_forms(kit, patch, run), PATCH_FLOATS, run)
            run_mul(s, kit, patch, run, x, [CudY(at = t.first, stride = d), CudY(at = t.second, stride = d)], t.muls)
            add_rows(s, t.first, t.second, t.first, rows * d)
            add_bias(s, t.first, patch_bias, d, rows, BIAS_ACT_NONE)
            let into = float_row(t.x, row, d)
            add_rows(s, t.first, float_row(t.places, row, d), into, rows * d)
            enc_tower_ln_cls(s, fixed_array(into, float_row(t.normed, row, d), weights),
                gk_ln_args(uint(d), uint(rows), shape.eps, layers[0].attn_norm, layers[0].attn_shift), rows)
        }
        return true
    }

    //! layer `l`'s queries, keys and values of every patch, turned by where it is
    def turn_heads(var s : void?; l, n : int64) {
        let y & = unsafe(layers[l])
        let d = shape.dim
        let wide = shape.heads * wide_head()
        each_row_tile(n, kit.window) $(row, rows) {
            let run = window_rows(rows)
            run_mul(s, kit, y.qkv, run, normed_rows(s, y.qkv, row, run), [CudY(at = t.qkv, stride = 3l * d)], t.muls)
            add_bias(s, t.qkv, y.qkv_bias, 3l * d, rows, BIAS_ACT_NONE)
            for (from in [0l, d]) {
                enc_tower_rope_tab_cls(s, fixed_array(t.qkv, float_row(t.cosines, row, pairs()), float_row(t.sines, row, pairs())),
                    GkRopeTabArgs(rows = uint(rows), qs = uint(3l * d), col = uint(from), d = uint(d), dh = uint(head_of(shape))), (rows * d / 2l + 255l) / 256l)
            }
            // the attention's kernel reads its keys a whole tile at a time: past the last of them are zeros
            let whole = row + rows == n ? round_up(n, KEY_ROWS) - row : rows
            let wgs = (whole * wide + 255l) / 256l
            var pc = GkRestrideArgs(rows = uint(rows), rows_pad = uint(whole), nheads = uint(shape.heads), hs = uint(head_of(shape)), hsp = uint(wide_head()), sstride = uint(3l * d))
            enc_tower_hpad_cls(s, fixed_array(t.qkv, float_row(t.q, row, wide)), pc, wgs)
            for (to, from in [t.k, t.v], [d, 2l * d]) {
                pc.soff = uint(from)
                enc_tower_hpad16_cls(s, fixed_array(t.qkv, to + uint64(row * wide) * 2ul), pc, wgs)
            }
        }
    }

    //! layer `l` on rows `row .. row + rows` of the picture's `n`: each over all of them, then through the feed-forward
    def attend_and_feed(var s : void?; l, row, rows, n : int64) {
        let y & = unsafe(layers[l])
        let d = shape.dim
        let ffn = wide_of(shape.ffn)
        let wide = shape.heads * wide_head()
        let run = window_rows(rows)
        var asked = FaArgs(rows = uint(rows), w0 = uint(n - rows), qd = uint(wide), kvd = uint(wide), kv_mul = 1u, scale = 1.0 / sqrt(float(head_of(shape))))
        cud_fa_enc(s, wide_head(), false, false, false, fixed_array(float_row(t.q, row, wide), t.k, t.v, t.heads), 0ul, asked, fa_stamp_wgs(false, shape.heads, rows), true)
        enc_tower_hunpad_cls(s, fixed_array(t.heads, t.att.floats),
            GkRestrideArgs(rows = uint(rows), rows_pad = uint(rows), nheads = uint(shape.heads), hs = uint(head_of(shape)), hsp = uint(wide_head()), sstride = uint(d)), (rows * wide + 255l) / 256l)
        convert_rows(s, t.att, mul_forms(kit, y.out, run), d, run)
        run_mul(s, kit, y.out, run, t.att, [CudY(at = t.y, stride = d)], t.muls)
        add_norm(s, y.out_bias, y.ffn_norm, y.ffn_shift, row, rows)
        run_mul(s, kit, y.up, run, normed_rows(s, y.up, row, run), [CudY(at = t.up.floats, stride = ffn)], t.muls)
        add_bias(s, t.up.floats, y.up_bias, ffn, rows, BIAS_ACT_GELU_TANH)
        convert_rows(s, t.up, mul_forms(kit, y.down, run), ffn, run)
        run_mul(s, kit, y.down, run, t.up, [CudY(at = t.y, stride = d)], t.muls)
        let last = l + 1l == shape.layers
        add_norm(s, y.down_bias, last ? norm : layers[l + 1l].attn_norm, last ? shift : layers[l + 1l].attn_shift, row, rows)
    }

    //! `n` blocks, each its four normed rows side by side, into rows of the trunk's
    def join_blocks(var s : void?; n : int64) {
        let d = BLOCK * BLOCK * shape.dim
        each_row_tile(n, kit.window) $(row, rows) {
            let run = window_rows(rows)
            var x = t.blocks
            x.floats = float_row(t.normed, row, d)
            convert_rows(s, x, mul_forms(kit, join, run), d, run)
            run_mul(s, kit, join, run, x, [CudY(at = t.joined.floats, stride = d)], t.muls)
            add_bias(s, t.joined.floats, join_bias, d, rows, BIAS_ACT_GELU_TANH)
            convert_rows(s, t.joined, mul_forms(kit, emit, run), d, run)
            let to = float_row(made, row, shape.out)
            run_mul(s, kit, emit, run, t.joined, [CudY(at = to, stride = shape.out)], t.muls)
            add_bias(s, to, emit_bias, shape.out, rows, BIAS_ACT_NONE)
        }
    }

    // ===== what the parts share =====

    //! the normed rows from row `row` on in the form `m` reads
    def normed_rows(var s : void?; m : CudMul; row : int64; run : MulRun) : CudX {
        var x = t.rows
        x.floats = float_row(t.normed, row, shape.dim)
        convert_rows(s, x, mul_forms(kit, m, run), shape.dim, run)
        return x
    }

    def add_rows(var s : void?; a, b, to : uint64; n : int64) {
        enc_tts_add_scale_cls(s, fixed_array(a, b, to), GkAddScaleArgs(nelem = uint(n), scale = 1.0), n)
    }

    //! the row at `bias` added to each of `n` rows of `d` values, then the activation
    def add_bias(var s : void?; x : uint64; bias : uint; d, n : int64; act : uint) {
        enc_tower_bias_act_cls(s, fixed_array(x, weights), GkBiasActArgs(d = uint(d), nelem = uint(n * d), boff = bias, act = act), rq_wgs(false, n * d))
    }

    //! the rows of a sublayer in `t.y`, `bias` added, onto the picture's rows from `row` on, and what comes of it normed for the next one
    def add_norm(var s : void?; bias, norm_at, shift_at : uint; row, rows : int64) {
        enc_tower_post_add_ln_cls(s, fixed_array(float_row(t.x, row, shape.dim), t.y, float_row(t.normed, row, shape.dim), weights),
            gk_add_ln_args(uint(shape.dim), uint(rows), shape.eps, bias, true, norm_at, shift_at), rows)
    }

    // ===== at load =====

    //! the multiplies of the file's planes, once its weights have their memory
    def lay_weights {
        patch_bias = first_float(file.patch_bias)
        norm = first_float(file.norm)
        shift = first_float(file.shift)
        join_bias = first_float(file.join_bias)
        emit_bias = first_float(file.emit_bias)
        patch <- cud_mul(kit, [plane(file.first), plane(file.second)])
        join <- cud_mul(kit, [plane(file.join)])
        emit <- cud_mul(kit, [plane(file.emit)])
        layers |> reserve(shape.layers)
        for (l in file.layers) {
            var y = TowerMuls(attn_norm = first_float(l.attn_norm), attn_shift = first_float(l.attn_shift), ffn_norm = first_float(l.ffn_norm), ffn_shift = first_float(l.ffn_shift),
                qkv_bias = first_float(l.qkv_bias), out_bias = first_float(l.out_bias), up_bias = first_float(l.up_bias), down_bias = first_float(l.down_bias))
            y.qkv <- cud_mul(kit, [plane(l.qkv)])
            y.out <- cud_mul(kit, [plane(l.out)])
            y.up <- cud_mul(kit, [plane(l.up)])
            y.down <- cud_mul(kit, [plane(l.down)])
            layers |> emplace(y)
        }
    }

    def const plane(nth : int) : DevPlane => cud_plane_at(file.weights, weights, nth)
    def const first_float(plane : int) : uint => uint((cud_norm_at(file.weights, weights, plane) - weights) / 4ul)

    def const each_mul(blk : block<(what : CudMul) : void>) {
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

    def lay_scratch(var m : CudBump) {
        let n = round_up(most_patches(), KEY_ROWS)
        let d = shape.dim
        let four = BLOCK * BLOCK * d
        let wide = shape.heads * wide_head()
        let ffn = wide_of(shape.ffn)
        let run = window_rows(kit.window)
        let own & = unsafe(layers[0])
        t.cosines = take_floats(m, n, pairs())
        t.sines = take_floats(m, n, pairs())
        t.x = take_floats(m, n, d)
        t.normed = take_floats(m, n, d)
        let fork = m.bytes
        t.pixels = take_floats(m, n, PATCH_FLOATS)
        t.places = take_floats(m, n, d)
        t.patches = take_x(m, kit.window, PATCH_FLOATS, mul_forms_most(kit, patch, run))
        t.first = take_floats(m, kit.window, d)
        t.second = take_floats(m, kit.window, d)
        var end = m.bytes
        m.bytes = fork
        t.q = take_floats(m, n, wide)
        t.k = take(m, uint64(n * wide) * 2ul)
        t.v = take(m, uint64(n * wide) * 2ul)
        t.rows = take_x(m, kit.window, d, mul_forms_most(kit, own.qkv, run) | mul_forms_most(kit, own.up, run))
        t.qkv = take_floats(m, kit.window, 3l * d)
        t.heads = take_floats(m, kit.window, wide)
        t.att = take_x(m, kit.window, d, mul_forms_most(kit, own.out, run) | CudForms.floats)
        t.y = take_floats(m, kit.window, d)
        t.up = take_x(m, kit.window, ffn, mul_forms_most(kit, own.down, run) | CudForms.floats)
        end = max(end, m.bytes)
        m.bytes = fork
        t.blocks = take_x(m, kit.window, four, mul_forms_most(kit, join, run))
        t.joined = take_x(m, kit.window, four, mul_forms_most(kit, emit, run) | CudForms.floats)
        m.bytes = max(end, m.bytes)
        var most = 0ul
        each_mul() $(what) {
            most = max(most, mul_scratch(kit, what))
        }
        t.muls = take(m, most)
    }

    //! "" = the card has a kernel for every multiply
    def const refuse_kernels : string {
        var why = kit.err
        each_mul() $(what) {
            why = empty(why) ? refuse_mul(kit, what, 1l) : why
        }
        return why
    }

    //! the host's side of a picture; "" = the card's driver gave it
    def take_desk : string {
        laid <- desk_rows(shape, cap)
        let bytes = desk_bytes(shape, cap)
        var oom = false
        desk = cud_mapped_make(oom, bytes)
        return oom ? no_desk(bytes) : ""
    }

    def finalize {
        if (g_cud.ready) {
            if (weights != 0ul) {
                cuda_mem_free(weights)
            }
            cud_mapped_free(desk)
        }
        delete kit
        delete file
        delete layers
        delete patch
        delete join
        delete emit
        delete laid
    }
}

//! row `row` of floats, `n` to a row
def private float_row(at : uint64; row, n : int64) : uint64 => at + uint64(row * n) * 4ul

//! the tower of `f`, whose image is read: of `cap` rows a picture at the most, `slice` patches a launch, and with nothing on the card yet
def tower_on_card(var f : TowerFile; cap : int64; slice : int64 = SLICE) : Qwen35TowerCuda? {
    var tower = new Qwen35TowerCuda(shape = f.shape, cap = cap)
    tower.file <- f
    tower.kit <- make_cud_kit(min(slice, tower.most_patches()), tower = true)
    return tower
}

//! the tower's file the settings name, for `trunk`; `why` = what keeps it from seeing here. With none named `path` is empty
def open_tower_cuda(how : LlmSettings; trunk : Qwen35Shape) : TowerFile => <- open_tower_as_asked(how, trunk, WIDEST_HEAD)

def tower_image(f : TowerFile) : string => image_path(f.path, IMAGE)
def tower_image_ready(f : TowerFile) : bool => empty(f.path) || dev_image_stands(f.weights, f.path, IMAGE)
def bake_tower(f : TowerFile) : string => tower_image_ready(f) ? "" : bake_dev_image(f.weights, f.path, IMAGE)
def serve_tower(var f : TowerFile) : string => serve_dev_image(f.weights, f.path, IMAGE)
def tower_image_bytes(f : TowerFile) : uint64 => dev_image_bytes(f.weights)
