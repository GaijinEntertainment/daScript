options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module qwen35_tower_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_math   // BIAS_ACT_NONE, BIAS_ACT_GELU_TANH
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_weight_image
require dasllama_llm/dasllama_llm
require qwen35/qwen35_file
require qwen35/qwen35_tower public
require daslib/math_boost
require math

//! The tower on Metal: its weights behind the trunk's, as half floats, and the passes that make a picture into rows of the trunk's.
//! One picture at a time, in passes of its own the trunk's driver waits for: its scratch lies where a prompt's window has its own

let private IMAGE = ImageKind(family = "qwen35-tower", home = "metal", version = 1ul)       //!< the version goes up with the order the file's planes are taken in
let private WIDEST_HEAD = 96l
let private LAYERS_A_COMMIT = 4l        //! the GPU starts on a picture's first layers while the rest is encoded

//! the values of a head as the attention's kernel takes them, zeros behind the head's own
def private wide_head(s : TowerShape) : int64 => head_of(s) <= 64l ? 64l : WIDEST_HEAD

def private tower_back_end(var k : MetalKit; s : TowerShape) : AttnSplitBackEnd => attn_back_end(k, KVDtype.f16, wide_head(s))

struct private TowerSpans {             //! the names are `TowerLayer`'s
    attn_norm : MetalSpan
    attn_shift : MetalSpan
    ffn_norm : MetalSpan
    ffn_shift : MetalSpan
    qkv : MetalPlane
    qkv_bias : MetalSpan
    out : MetalPlane
    out_bias : MetalSpan
    up : MetalPlane
    up_bias : MetalSpan
    down : MetalPlane
    down_bias : MetalSpan
}

//! the plans of a picture's multiplies
struct private TowerPlans {
    patch : array<MulPlan>
    qkv : array<MulPlan>
    out : array<MulPlan>
    up : array<MulPlan>
    down : array<MulPlan>
    join : array<MulPlan>
    emit : array<MulPlan>
}

//! a picture's scratch, a row a patch each
struct private TowerScratch {
    q_cosines : MetalSpan               //! the queries' tables have the attention's scale in them
    q_sines : MetalSpan
    cosines : MetalSpan
    sines : MetalSpan
    x : MetalSpan
    normed : MulX
    // the patches', an attention's and a feed-forward's never stand together
    pixels : MetalSpan
    places : MetalSpan
    patches : MulX
    first : MetalSpan
    second : MetalSpan
    qkv : MetalSpan
    heads : MetalSpan                   //! heads widened to what the attention's kernel takes, and its output
    q : MetalSpan
    k : MetalSpan
    v : MetalSpan
    att : MulX
    up : MulX
}

class Qwen35TowerMetal {
    file : TowerFile = TowerFile()
    shape : TowerShape
    cap : int64                         //! the most rows of the trunk's a picture takes
    @do_not_delete k : MetalKit?        //! the trunk's driver's
    box : BoxPicks = BoxPicks()
    layers : array<TowerSpans>
    first : MetalPlane                  //! `TowerFile`'s
    second : MetalPlane
    patch_bias : MetalSpan
    norm : MetalSpan
    shift : MetalSpan
    join : MetalPlane
    join_bias : MetalSpan
    emit : MetalPlane
    emit_bias : MetalSpan
    s : TowerScratch
    rows : MetalSpan                    //! the last picture's, as the trunk reads them
    muls : MetalSpan                    //! the trunk's driver's
    back : AttnSplitBackEnd
    @scratch cos_rows : array<float>
    @scratch sin_rows : array<float>

    //! the picture's rows into `rows`, one of the trunk's after another; it is over when this returns
    def encode(var gpu : MetalPass; picture : VisionImage; grid : int2) {
        let n = patches_in(grid)
        pixels_into(host_at(s.pixels), picture, grid)
        places_into(host_at(s.places), file, grid)
        fill_ropes(grid)
        var inscope plans <- plans_of(n)
        var enc = open_pass(gpu, *k)
        stem(enc, plans.patch, grid, n)
        layer_norm(enc, layers[0].attn_norm, layers[0].attn_shift, n)
        for (l in range64(shape.layers)) {
            attend(enc, layers[l], plans, n)
            feed_forward(enc, l, plans, n)
            if (l % LAYERS_A_COMMIT == LAYERS_A_COMMIT - 1l) {
                send_pass(gpu)
                enc = open_pass(gpu, *k)
            }
        }
        join_blocks(enc, plans, n / (BLOCK * BLOCK))
        await_pass(gpu)
    }

    def fill_ropes(grid : int2) {
        tower_rope(file, grid, cos_rows, sin_rows)
        let scale = 1.0 / sqrt(float(head_of(shape)))
        unsafe {
            memcpy(host_at(s.cosines), addr(cos_rows[0]), long_length(cos_rows) * 4l)
            memcpy(host_at(s.sines), addr(sin_rows[0]), long_length(sin_rows) * 4l)
            var c = host_at(s.q_cosines)
            var t = host_at(s.q_sines)
            for (i in range64(long_length(cos_rows))) {
                c[i] = cos_rows[i] * scale
                t[i] = sin_rows[i] * scale
            }
        }
    }

    //! the pixels cut into patches, each a row, in the order of the blocks, its learned place added
    def stem(enc : MetalComputeEncoder?; plan : array<MulPlan>; grid : int2; n : int64) {
        let mp = round_up(n, 32l)
        use_kernel(enc, *k, "metal_tw_patch_im2col")
        bind(enc, 0, (s.pixels, s.patches.f32, GkPatchIm2colArgs(w = uint(grid.x) * uint(PATCH * BLOCK), p = uint(PATCH), row_dim = uint(PATCH_FLOATS), npos = uint(n),
            total = uint(mp * PATCH_FLOATS), scale = 1.0)))
        go(enc, 64l, mp * PATCH_FLOATS, 64l)
        fence(enc)
        halve(enc, s.patches.f32, s.patches.half, mp, PATCH_FLOATS)
        var inscope sites <- [mul_site(first, shape.dim, s.first, shape.dim), mul_site(second, shape.dim, s.second, shape.dim)]
        multiply(enc, plan, sites, PATCH_FLOATS, s.patches)
        use_kernel(enc, *k, "MetalAdd_metal_ew2")
        bind(enc, 0, (s.first, s.second, uint(n * shape.dim), 1.0))
        go(enc, 64l, n * shape.dim, 64l)
        fence(enc)
        use_kernel(enc, *k, "metal_q3v_stem")
        bind(enc, 0, (s.first, buffer_of(patch_bias), s.places, s.x,
            GkStemAsmArgs(dim = uint(shape.dim), pw = uint(grid.x) * uint(BLOCK), total = uint(n * shape.dim), boff = first_float(patch_bias))))
        go(enc, 64l, n * shape.dim, 64l)
        fence(enc)
    }

    //! every row over all rows of the picture
    def attend(enc : MetalComputeEncoder?; y : TowerSpans; p : TowerPlans; n : int64) {
        let d = shape.dim
        let head = uint(head_of(shape))
        let wide = wide_head(shape)
        let keys = max(n, attn_flash_step(back))        // zeros behind a small picture's own, which no row sees
        let mp = round_up(keys, 32l)
        halve(enc, s.normed.f32, s.normed.half, n, d)
        var inscope sites <- [mul_site(y.qkv, 3l * d, s.qkv, 3l * d)]
        multiply(enc, p.qkv, sites, d, s.normed)
        add_bias(enc, s.qkv, y.qkv_bias, 3l * d, n, BIAS_ACT_NONE)
        turn(enc, 0l, s.q_cosines, s.q_sines, n)
        turn(enc, d, s.cosines, s.sines, n)
        fence(enc)
        for (part, i in [unsafe(addr(s.q)), unsafe(addr(s.k)), unsafe(addr(s.v))], count()) {
            use_kernel(enc, *k, "metal_head_pad")
            bind(enc, 0, (s.qkv, s.heads, GkRestrideArgs(rows = uint(n), rows_pad = uint(mp), nheads = uint(shape.heads), hs = head, hsp = uint(wide),
                sstride = uint(3l * d), soff = uint(int64(i) * d))))
            go(enc, 64l, mp * shape.heads * wide, 64l)
            fence(enc)
            halve(enc, s.heads, *part, mp, shape.heads * wide)
        }
        let asked = AttnArgs(qd = uint(shape.heads * wide), kv_dim = uint(shape.heads * wide), head_size = uint(wide), kv_mul = 1u, npos = uint(keys), np32 = uint(mp), scale = 1.0,
            qrows = uint(n), uend = uint(n))
        let sp = attn_flash_split_plan(back, KVDtype.f16, wide, shape.heads, n, keys, 0l, 1l)
        use_kernel(enc, *k, "metal_attn_flash_{back == AttnSplitBackEnd.matrix_unit ? "split" : "sg"}{wide}")
        bind(enc, 0, (s.q, s.k, s.v, s.heads, attn_flash_split_args(asked, uint(sp.split_keys), uint(sp.nsplit))))
        metal_dispatch_threadgroups(enc, uint3(uint(sp.tiles), uint(shape.heads), uint(sp.nsplit)), uint3(back == AttnSplitBackEnd.matrix_unit ? 64u : 128u, 1u, 1u))
        fence(enc)
        use_kernel(enc, *k, "metal_head_unpad")
        bind(enc, 0, (s.heads, s.att.f32, GkRestrideArgs(rows = uint(n), rows_pad = uint(n), nheads = uint(shape.heads), hs = head, hsp = uint(wide), sstride = uint(d))))
        go(enc, 64l, n * shape.heads * wide, 64l)
        fence(enc)
        halve(enc, s.att.f32, s.att.half, n, d)
        var inscope out_site <- [mul_site(y.out, d, s.normed.f32, d)]
        multiply(enc, p.out, out_site, d, s.att)
        add_norm(enc, y.out_bias, y.ffn_norm, y.ffn_shift, n)
    }

    //! the rows' queries (`from` = 0) or keys turned by where their patches are
    def turn(enc : MetalComputeEncoder?; from : int64; cosines, sines : MetalSpan; n : int64) {
        use_kernel(enc, *k, "metal_tw_rope_tab")
        bind(enc, 0, (s.qkv, cosines, sines, GkRopeTabArgs(rows = uint(n), qs = uint(3l * shape.dim), col = uint(from), d = uint(shape.dim), dh = uint(head_of(shape)))))
        go(enc, 64l, n * shape.dim / 2l, 64l)
    }

    def feed_forward(enc : MetalComputeEncoder?; l : int64; p : TowerPlans; n : int64) {
        let y & = unsafe(layers[l])
        let ffn = wide_of(shape.ffn)
        halve(enc, s.normed.f32, s.normed.half, n, shape.dim)
        var inscope sites <- [mul_site(y.up, ffn, s.up.f32, ffn)]
        multiply(enc, p.up, sites, shape.dim, s.normed)
        add_bias(enc, s.up.f32, y.up_bias, ffn, n, BIAS_ACT_GELU_TANH)
        halve(enc, s.up.f32, s.up.half, n, ffn)
        var inscope down_site <- [mul_site(y.down, shape.dim, s.normed.f32, shape.dim)]
        multiply(enc, p.down, down_site, ffn, s.up)
        let last = l + 1l == shape.layers
        add_norm(enc, y.down_bias, last ? norm : layers[l + 1l].attn_norm, last ? shift : layers[l + 1l].attn_shift, n)
    }

    //! `n` blocks, each its four normed rows side by side, into rows of the trunk's
    def join_blocks(enc : MetalComputeEncoder?; p : TowerPlans; n : int64) {
        let d = BLOCK * BLOCK * shape.dim
        halve(enc, s.normed.f32, s.normed.half, n, d)
        var inscope sites <- [mul_site(join, d, s.up.f32, d)]
        multiply(enc, p.join, sites, d, s.normed)
        add_bias(enc, s.up.f32, join_bias, d, n, BIAS_ACT_GELU_TANH)
        halve(enc, s.up.f32, s.up.half, n, d)
        var inscope out_site <- [mul_site(emit, shape.out, rows, shape.out)]
        multiply(enc, p.emit, out_site, d, s.up)
        add_bias(enc, rows, emit_bias, shape.out, n, BIAS_ACT_NONE)
    }

    // ===== what the parts share =====

    //! the buffer a row of values lies in, and which of its floats the first of them is
    def const buffer_of(row : MetalSpan) : MetalSpan => MetalSpan(buf = unsafe(reinterpret<MetalBuffer?>(row.buf)))
    def const first_float(row : MetalSpan) : uint => uint(row.off / 4ul)

    def halve(enc : MetalComputeEncoder?; x, to : MetalSpan; n, d : int64) {
        encode_halves(enc, *k, x, to, n * d)
        fence(enc)
    }

    def multiply(enc : MetalComputeEncoder?; plan : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX) {
        encode_muls(enc, *k, plan, sites, n, x, muls)
        fence(enc)
    }

    //! `bias` added to each of `n` rows of `d` values, then the activation
    def add_bias(enc : MetalComputeEncoder?; x, bias : MetalSpan; d, n : int64; act : uint) {
        use_kernel(enc, *k, "metal_bias_act")
        bind(enc, 0, (x, buffer_of(bias), GkBiasActArgs(d = uint(d), nelem = uint(n * d), boff = first_float(bias), act = act)))
        go(enc, 64l, n * d / 4l, 64l)
        fence(enc)
    }

    //! the rows of a sublayer in `normed`, `bias` added, into `x`, and what comes of it normed for the next one
    def add_norm(enc : MetalComputeEncoder?; bias, weights, added : MetalSpan; n : int64) {
        use_kernel(enc, *k, "metal_tw_add_ln")
        bind(enc, 0, (s.x, s.normed.f32, s.normed.f32, buffer_of(weights),
            gk_add_ln_args(uint(shape.dim), uint(n), shape.eps, first_float(bias), true, first_float(weights), first_float(added))))
        go(enc, 256l, n, 1l)
        fence(enc)
    }

    def layer_norm(enc : MetalComputeEncoder?; weights, added : MetalSpan; n : int64) {
        use_kernel(enc, *k, "metal_layernorm")
        bind(enc, 0, s.x)
        bind(enc, 2, (s.normed.f32, buffer_of(weights), gk_ln_args(uint(shape.dim), uint(n), shape.eps, first_float(weights), first_float(added))))
        go(enc, 256l, n, 1l)
        fence(enc)
    }

    // ===== at load =====

    def const plans_of(n : int64) : TowerPlans {
        let d = shape.dim
        let four = BLOCK * BLOCK
        return <- TowerPlans(patch <- [pick_half_mul(d, PATCH_FLOATS, n, box), pick_half_mul(d, PATCH_FLOATS, n, box)], qkv <- [pick_half_mul(3l * d, d, n, box)],
            out <- [pick_half_mul(d, d, n, box)], up <- [pick_half_mul(wide_of(shape.ffn), d, n, box)], down <- [pick_half_mul(d, wide_of(shape.ffn), n, box)],
            join <- [pick_half_mul(four * d, four * d, n / four, box)], emit <- [pick_half_mul(shape.out, four * d, n / four, box)])
    }

    //! the plans of every picture there is, a group of multiplies at a time
    def const each_plans(blk : block<(plans : array<MulPlan>) : void>) {
        for (n in range64(1l, most_patches() / 32l + 1l)) {
            var inscope p <- plans_of(n * 32l)
            for (group in [unsafe(addr(p.patch)), unsafe(addr(p.qkv)), unsafe(addr(p.out)), unsafe(addr(p.up)), unsafe(addr(p.down)), unsafe(addr(p.join)), unsafe(addr(p.emit))]) {
                invoke(blk, *group)
            }
        }
    }

    //! the most patches of a picture, in whole tiles of the trunk's rows too
    def const most_patches : int64 => round_up(cap, 32l) * BLOCK * BLOCK

    def lay_weights(var w : MetalWeights; from : int) {
        back = tower_back_end(*k, shape)
        first = plane_at(w, from + file.first)
        second = plane_at(w, from + file.second)
        patch_bias = norm_at(w, from + file.patch_bias)
        norm = norm_at(w, from + file.norm)
        shift = norm_at(w, from + file.shift)
        join = plane_at(w, from + file.join)
        join_bias = norm_at(w, from + file.join_bias)
        emit = plane_at(w, from + file.emit)
        emit_bias = norm_at(w, from + file.emit_bias)
        layers <- [for (l in file.layers); TowerSpans(attn_norm = norm_at(w, from + l.attn_norm), attn_shift = norm_at(w, from + l.attn_shift),
            ffn_norm = norm_at(w, from + l.ffn_norm), ffn_shift = norm_at(w, from + l.ffn_shift), qkv = plane_at(w, from + l.qkv), qkv_bias = norm_at(w, from + l.qkv_bias),
            out = plane_at(w, from + l.out), out_bias = norm_at(w, from + l.out_bias), up = plane_at(w, from + l.up), up_bias = norm_at(w, from + l.up_bias),
            down = plane_at(w, from + l.down), down_bias = norm_at(w, from + l.down_bias))]
    }

    def lay_scratch(var m : MetalBump) {
        let n = most_patches()
        let d = shape.dim
        let pairs = head_of(shape) / 2l
        let wide = shape.heads * wide_head(shape)
        cos_rows |> reserve(n * pairs)
        sin_rows |> reserve(n * pairs)
        s.q_cosines = take_floats(m, n, pairs)
        s.q_sines = take_floats(m, n, pairs)
        s.cosines = take_floats(m, n, pairs)
        s.sines = take_floats(m, n, pairs)
        s.x = take_floats(m, n, d)
        s.normed = take_rows(m, n, d, false)
        let fork = m.at
        s.pixels = take_floats(m, n, PATCH_FLOATS)
        s.places = take_floats(m, n, d)
        s.patches = take_rows(m, n, PATCH_FLOATS, false)
        s.first = take_floats(m, n, d)
        s.second = take_floats(m, n, d)
        m.at = fork
        s.qkv = take_floats(m, n, 3l * d)
        let past = m.at
        m.at = fork
        s.att = take_rows(m, n, d, false)       // the rows it is made from are in halves by then
        m.at = past
        s.heads = take_floats(m, n, wide)
        s.q = take(m, uint64(n * wide) * 2ul)
        s.k = take(m, uint64(n * wide) * 2ul)
        s.v = take(m, uint64(n * wide) * 2ul)
        m.at = fork
        s.up = take_rows(m, n, max(wide_of(shape.ffn), d), false)        // the join has four rows in one here
    }
}

//! what the tower's passes run beside the kernels the trunk's driver has
def add_tower_kernels(var k : MetalKit; f : TowerFile) {
    kit_add_halves(k)
    race_stems(kit_add, k, metal_tw_patch_im2col_msl)
    race_stems(kit_add, k, metal_q3v_stem_msl)
    race_stems(kit_add, k, metal_layernorm_msl)
    race_stems(kit_add, k, metal_tw_add_ln_msl)
    race_stems(kit_add, k, metal_bias_act_msl)
    race_stems(kit_add, k, metal_tw_rope_tab_msl)
    race_stems(kit_add, k, metal_head_pad_msl)
    race_stems(kit_add, k, metal_head_unpad_msl)
    race_stems(kit_add, k, MetalAdd_metal_ew2_msl)
    let small = wide_head(f.shape) == 64l
    let unit = tower_back_end(k, f.shape) == AttnSplitBackEnd.matrix_unit
    if (unit && small) {
        race_stems(kit_add, k, metal_attn_flash_split64_msl)
    } elif (unit) {
        race_stems(kit_add, k, metal_attn_flash_split96_msl)
    } elif (small) {
        race_stems(kit_add, k, metal_attn_flash_sg64_msl)
    } else {
        race_stems(kit_add, k, metal_attn_flash_sg96_msl)
    }
}

//! the tower's file the settings name, for `trunk`; `why` = what keeps it from seeing here. With none named `path` is empty
def open_tower_metal(how : LlmSettings; trunk : Qwen35Shape) : TowerFile => <- open_tower_as_asked(how, trunk, WIDEST_HEAD)

def tower_image(f : TowerFile) : string => image_path(f.path, IMAGE)
def tower_image_ready(f : TowerFile) : bool => empty(f.path) || image_ready(f.weights, f.path, IMAGE)
def bake_tower(f : TowerFile) : string => tower_image_ready(f) ? "" : bake_image(f.weights, f.path, IMAGE)
def serve_tower(var f : TowerFile) : string => serve_image(f.weights, f.path, IMAGE)
