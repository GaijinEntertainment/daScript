options gen2
options _dasllama_internal = true

module qwen35_tower shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gguf
require dasllama/dasllama_math   // lanes_for_work, reserve_resize
require dasllama/dasllama_par
require dasllama/dasllama_rope
require dasllama/dasllama_vision public
require dasllama/dasllama_weight_file public
require dasllama_llm/dasllama_llm
require qwen35/qwen35_file
require daslib/fio
require math

//! The file that lets the family see, mapped and read, and what a picture is to the trunk. The tower cuts a picture into patches of
//! 16 by 16 pixels, runs them through layers whose rows all attend to each other, and joins each two by two into a row of the
//! trunk's. Its rows go block by block, the four of a block one after another. No device here

struct TowerShape {
    layers : int64
    dim : int64
    ffn : int64
    heads : int64
    out : int64                 //! the trunk's width
    places_a_side : int64       //! ... of the file's grid of learned ones
    eps : float
}

let PATCH = 16l                 //! pixels a side
let PATCH_FLOATS = PATCH * PATCH * 3l
let BLOCK = 2l                  //! patches a side of what one row of the trunk's is made of
let TOWER_CAP = 4096l           //! the most rows a picture may take, and does where the settings do not say
let private FEWEST = 8l         //! ... and the fewest, which a small picture is scaled up to
let private THETA = 10000.0     //! the file does not say
let private ROPE = 64l          //! the trunk's: its pairs take turns on a picture's three places, 11 and 11 and 10 of them

def head_of(s : TowerShape) : int64 => s.dim / s.heads
def cap_of(how : LlmSettings) : int64 => how.picture_cap > 0l ? how.picture_cap : TOWER_CAP

//! a layer's tensors, each a place in `weights.planes`
struct TowerLayer {
    attn_norm : int             //! a norm's values, then what is added to them
    attn_shift : int
    ffn_norm : int
    ffn_shift : int
    qkv : int
    qkv_bias : int
    out : int
    out_bias : int
    up : int
    up_bias : int
    down : int
    down_bias : int
}

struct TowerFile {
    path : string               //! "" = no file was named
    why : string                //! why it does not see for the trunk; empty = everything below stands
    shape : TowerShape
    weights : WeightFile
    first : int                 //! a patch into a row: a film's even frames by one, its odd frames by the other, a still by both
    second : int
    patch_bias : int
    places : int
    norm : int
    shift : int
    join : int                  //! a block's rows side by side into one
    join_bias : int
    emit : int                  //! ... and that into a row of the trunk's
    emit_bias : int
    layers : array<TowerLayer>
}

def private read_tower_shape(var f : TowerFile; m : GGUFMeta; bytes : array<uint8> | #) : string {
    let arch = gguf_str_or(m, bytes, "general.architecture", "")
    let sort = gguf_str_or(m, bytes, "clip.projector_type", "")
    if (arch != "clip" || sort != "qwen3vl_merger") return "the file is a {empty(sort) ? arch : sort}, not a qwen3vl_merger"
    for (key in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "projection_dim", "image_size", "patch_size"]) {
        if (!gguf_has(m, "clip.vision.{key}")) return "the file has no clip.vision.{key}"
        let n = gguf_int(m, bytes, "clip.vision.{key}")
        if (n < 1l) return "clip.vision.{key} is {n}"
    }
    let patch = gguf_int(m, bytes, "clip.vision.patch_size")
    if (patch != PATCH) return "patches of {patch} pixels: {PATCH} are served"
    let side = gguf_int_or(m, bytes, "clip.vision.spatial_merge_size", BLOCK)
    if (side != BLOCK) return "blocks of {side} by {side} patches: {BLOCK} by {BLOCK} are served"
    if (!gguf_bool_or(m, bytes, "clip.use_gelu", false)) return "an activation that is not GELU"
    for (key in ["image_mean", "image_std"]) {
        if (!gguf_is_array(m, "clip.vision.{key}")) return "the file has no clip.vision.{key}"
        for (v in gguf_f32_array(m, bytes, "clip.vision.{key}")) {
            if (v != 0.5) return "clip.vision.{key} is {v}: 0.5 is served"
        }
    }
    f.shape = TowerShape(layers = gguf_int(m, bytes, "clip.vision.block_count"), dim = gguf_int(m, bytes, "clip.vision.embedding_length"),
        ffn = gguf_int(m, bytes, "clip.vision.feed_forward_length"), heads = gguf_int(m, bytes, "clip.vision.attention.head_count"),
        out = gguf_int(m, bytes, "clip.vision.projection_dim"), places_a_side = gguf_int(m, bytes, "clip.vision.image_size") / PATCH,
        eps = gguf_f32_or(m, bytes, "clip.vision.attention.layer_norm_epsilon", 1.0e-6))
    let s & = unsafe(f.shape)
    if (s.dim % s.heads != 0l || head_of(s) % 4l != 0l) return "{s.heads} heads in a row of {s.dim}"
    if (s.places_a_side < 1l) return "no learned places"
    return s.dim % WIDE != 0l || s.out % WIDE != 0l ? "rows of {s.dim} and {s.out} values: multiples of {WIDE} are served" : ""
}

def private read_tower_layer(var f : TowerFile; var r : PlaneReader; l : int64) : TowerLayer {
    let s = f.shape
    let b = "v.blk.{l}."
    var y : TowerLayer   // nolint:STYLE013 - a plane's place is the order it is read in: a constructor's argument order is undefined
    y.attn_norm = wide_row(f.weights, r, "{b}ln1.weight", s.dim)
    y.attn_shift = wide_row(f.weights, r, "{b}ln1.bias", s.dim)
    y.ffn_norm = wide_row(f.weights, r, "{b}ln2.weight", s.dim)
    y.ffn_shift = wide_row(f.weights, r, "{b}ln2.bias", s.dim)
    y.qkv = wide_plane(f.weights, r, "{b}attn_qkv.weight", 3l * s.dim, s.dim)
    y.qkv_bias = wide_row(f.weights, r, "{b}attn_qkv.bias", 3l * s.dim)
    y.out = wide_plane(f.weights, r, "{b}attn_out.weight", s.dim, s.dim)
    y.out_bias = wide_row(f.weights, r, "{b}attn_out.bias", s.dim)
    y.up = wide_plane(f.weights, r, "{b}ffn_up.weight", s.ffn, s.dim)
    y.up_bias = wide_row(f.weights, r, "{b}ffn_up.bias", s.ffn)
    y.down = wide_plane(f.weights, r, "{b}ffn_down.weight", s.dim, s.ffn)
    y.down_bias = wide_row(f.weights, r, "{b}ffn_down.bias", s.dim)
    return y
}

//! the file mapped and read; `why` names what keeps it from seeing for `trunk`
def open_tower(path : string; trunk : Qwen35Shape) : TowerFile {
    var f = TowerFile(path = clone_string(path))
    f.why = read_gguf(f.weights, path) $(var r, head) {
        r.why = read_tower_shape(f, r.meta, head)
        let s = f.shape
        if (empty(r.why) && s.out != trunk.dim) {
            r.why = "it sees for a model of {s.out} values a row, and this one has {trunk.dim}"
        }
        if (empty(r.why) && trunk.rope != ROPE) {
            r.why = "it sees for a model whose rope turns {ROPE} values a head, and this one's turns {trunk.rope}"
        }
        if (empty(r.why)) {
            let wide = BLOCK * BLOCK * s.dim
            f.first = exact_plane(f.weights, r, "v.patch_embd.weight", s.dim, PATCH_FLOATS)
            f.second = exact_plane(f.weights, r, "v.patch_embd.weight.1", s.dim, PATCH_FLOATS)
            f.patch_bias = wide_row(f.weights, r, "v.patch_embd.bias", s.dim)
            f.places = wide_row(f.weights, r, "v.position_embd.weight", s.places_a_side * s.places_a_side * s.dim)
            f.layers |> reserve(s.layers)
            for (l in range64(s.layers)) {
                f.layers |> push(read_tower_layer(f, r, l))
            }
            f.norm = wide_row(f.weights, r, "v.post_ln.weight", s.dim)
            f.shift = wide_row(f.weights, r, "v.post_ln.bias", s.dim)
            f.join = wide_plane(f.weights, r, "mm.0.weight", wide, wide)
            f.join_bias = wide_row(f.weights, r, "mm.0.bias", wide)
            f.emit = wide_plane(f.weights, r, "mm.2.weight", s.out, wide)
            f.emit_bias = wide_row(f.weights, r, "mm.2.bias", s.out)
            refuse_leftovers(r) $(_name) => false
        }
    }
    if (!empty(f.why)) {
        f.why = "{base_name(path)}: {f.why}"
    }
    return <- f
}

//! the tower's file the settings name, for `trunk`, on a home whose attention takes heads up to `widest` values; `why` = what keeps it from
//! seeing there. With none named `path` is empty
def open_tower_as_asked(how : LlmSettings; trunk : Qwen35Shape; widest : int64) : TowerFile {
    var f : TowerFile
    return <- f if (empty(how.tower))
    f <- open_tower(how.tower, trunk)
    if (empty(f.why) && head_of(f.shape) > widest) {
        f.why = "{base_name(how.tower)}: a head of {head_of(f.shape)} values: {widest} at the most are served"
    }
    if (empty(f.why) && cap_of(how) > TOWER_CAP) {
        f.why = "pictures of {cap_of(how)} tokens: {TOWER_CAP} at the most are served"
    }
    return <- f
}

// ===== a picture =====

def patches_in(grid : int2) : int64 => rows_of(grid) * BLOCK * BLOCK

//! the rows a picture of that size takes, across and down, `cap` in all at the most; its shape is kept as near as whole rows allow
def picture_grid(width, height, cap : int64) : int2 {
    let side = int(PATCH * BLOCK)
    return width < 1l || height < 1l || cap < 1l ? int2(0) : vision_target_size(int(width), int(height), side, int(min(FEWEST, cap)), int(cap)) / side
}

//! Whether the pictures of an ask are ones the family takes, `cap` rows each at the most, 0 = it has no tower; the rows of the prompt's first `had`
//! entries are cached, and need no pixels
def admit_pictures(spans : array<MediaSpan>; cap, had : int64) : BeginAnswer {
    for (p in spans) {
        return BeginAnswer(state = BeginState.refused, why = "this model takes no audio") if (!p.non_causal)
        return BeginAnswer(state = BeginState.refused, why = "this model is served with no tower to see through") if (cap == 0l)
        let why = refuse_picture(p, picture_grid(int64(p.picture.width), int64(p.picture.height), cap))
        return BeginAnswer(state = BeginState.refused, why = why) if (!empty(why))
        return BeginAnswer(state = BeginState.need_media) if (empty(p.picture.rgb) && p.at + p.n > had)
    }
    return BeginAnswer(state = BeginState.ok)
}

//! frees the pixels of every picture that lies whole in the prompt's first `rows` entries: its rows are cached
def drop_cached_pixels(var spans : array<MediaSpan>; rows : int64) {
    for (p in spans) {
        if (p.at + p.n <= rows) {
            delete p.picture
        }
    }
}

//! the patch row `r` of the tower is, across and down: blocks go left to right, then down
def patch_at(r : int64; grid : int2) : int2 {
    let side = int(BLOCK)
    let nth = int(r / (BLOCK * BLOCK))
    let part = int(r % (BLOCK * BLOCK))
    return int2(nth % grid.x, nth / grid.x) * side + int2(part % side, part / side)
}

//! the picture scaled to fit `grid`, black around it, as the tower reads its pixels
def pixels_into(var to : float?; picture : VisionImage; grid : int2) {
    var inscope canvas <- vision_letterbox(picture, grid * int(PATCH * BLOCK))
    vision_normalize_into(to, canvas, 0.5, 0.5)
}

//! ... the same pixels as patches, a row each in the order of the tower's rows: all the reds, the greens, the blues
def patches_into(var to : float?; picture : VisionImage; grid : int2) {
    var inscope canvas <- vision_letterbox(picture, grid * int(PATCH * BLOCK))
    let side = int(PATCH)
    let n = patches_in(grid)
    let across = int64(canvas.width)
    let bytes = unsafe(addr<uint8 const?>(canvas.rgb[0]))
    maybe_parallel_for(0, int(n), lanes_for_work(n * PATCH_FLOATS, 0)) $(r0, r1) {
        for (r in range(r0, r1)) {
            let corner = patch_at(int64(r), grid)
            for (y in range(side)) {
                let from = ((int64(corner.y) * PATCH + int64(y)) * across + int64(corner.x) * PATCH) * 3l
                let at = int64(r) * PATCH_FLOATS + int64(y) * PATCH
                for (x in range(side)) {
                    for (c in range(3)) {
                        unsafe(to[at + int64(c * side * side + x)]) = float(unsafe(bytes[from + int64(x * 3 + c)])) / 127.5 - 1.0
                    }
                }
            }
        }
    }
}

//! the learned place of each patch, a row of patches after another: the file's grid stretched over the picture
def places_into(var to : float?; f : TowerFile; grid : int2) {
    interpolate_grid_bilinear_corners(to, f32_at(f.weights, f.places), f.shape.places_a_side, f.shape.places_a_side, int64(grid.x) * BLOCK, int64(grid.y) * BLOCK, f.shape.dim)
}

//! the learned places in the order of the tower's rows; `room` holds the grid as it was stretched
def ordered_places_into(var to : float?; f : TowerFile; grid : int2; @exact_size var room : array<float>) {
    let d = f.shape.dim
    let n = patches_in(grid)
    room |> reserve_resize(n * d)
    unsafe {
        places_into(addr(room[0]), f, grid)
        for (r in range64(n)) {
            let at = patch_at(r, grid)
            memcpy(to + r * d, addr(room[(int64(at.y) * int64(grid.x) * BLOCK + int64(at.x)) * d]), d * 4l)
        }
    }
}

//! the rope of the tower's rows: a head's first pairs turn by how far down a patch is, the rest by how far across
def tower_rope(f : TowerFile; grid : int2; var cosines, sines : array<float>) {
    var inscope at <- [for (r in range64(patches_in(grid))); patch_at(r, grid).yx]
    build_rope_tabs_vision(cosines, sines, THETA, at, long_length(at), head_of(f.shape))
}

// ===== the desk: a picture on its way to a card =====

//! The desk is the memory of the host's a card copies a picture from. Its parts lie in this order, each with room for a row a patch of the largest
//! picture; `end` = its length
enum DeskPart {
    pixels
    places
    cosines
    sines
    end
}

//! what a picture's rope and places are worked out in, before they are copied to the desk
struct DeskRows {
    @scratch cosines : array<float>
    @scratch sines : array<float>
    @scratch places : array<float>
}

def desk_rows(s : TowerShape; cap : int64) : DeskRows {
    let n = cap * BLOCK * BLOCK
    var rows : DeskRows
    rows.cosines |> reserve(n * head_of(s) / 2l)
    rows.sines |> reserve(n * head_of(s) / 2l)
    rows.places |> reserve(n * s.dim)
    return <- rows
}

//! where the desk of a tower of `cap` rows a picture has a part, in floats
def desk_at(s : TowerShape; cap : int64; part : DeskPart) : int64 {
    let turns = PATCH_FLOATS + s.dim
    let pairs = head_of(s) / 2l
    let of_a_patch = fixed_array(0l, PATCH_FLOATS, turns, turns + pairs, turns + 2l * pairs)
    return cap * BLOCK * BLOCK * of_a_patch[int(part)]
}

def desk_bytes(s : TowerShape; cap : int64) : int64 => desk_at(s, cap, DeskPart.end) * 4l
def no_desk(bytes : int64) : string => "no {bytes >> 20l} MB of memory both sides reach for a picture"

//! the picture on the desk at `to`; how many patches it is
def picture_to_desk(var to : float?; f : TowerFile; cap : int64; picture : VisionImage; grid : int2; var rows : DeskRows) : int64 {
    tower_rope(f, grid, rows.cosines, rows.sines)
    unsafe {
        patches_into(to + desk_at(f.shape, cap, DeskPart.pixels), picture, grid)
        ordered_places_into(to + desk_at(f.shape, cap, DeskPart.places), f, grid, rows.places)
        memcpy(to + desk_at(f.shape, cap, DeskPart.cosines), addr(rows.cosines[0]), long_length(rows.cosines) * 4l)
        memcpy(to + desk_at(f.shape, cap, DeskPart.sines), addr(rows.sines[0]), long_length(rows.sines) * 4l)
    }
    return patches_in(grid)
}

// ===== a picture's rows in the trunk =====

//! rows `row .. row + rows` of a prompt in order, as runs of text (`span` = -1) and of one picture each
def each_run(spans : array<MediaSpan>; row, rows : int64; blk : block<(span, row, rows : int64) : void>) {
    var at = row
    let end = row + rows
    for (s, i in spans, count()) {
        continue if (s.at + s.n <= at)
        break if (s.at >= end)
        if (s.at > at) {
            invoke(blk, -1l, at, s.at - at)
            at = s.at
        }
        let n = min(s.at + s.n, end) - at
        invoke(blk, int64(i), at, n)
        at += n
    }
    if (at < end) {
        invoke(blk, -1l, at, end - at)
    }
}

//! The place of row `row` in its text for the trunk's rope, a picture's own rows aside: the text behind a picture goes on from its
//! longer side, not from its last row
def text_place(spans : array<MediaSpan>; row : int64) : int64 {
    var at = row
    for (s in spans) {
        break if (s.at + s.n > row)
        at -= s.n - int64(max(s.grid.x, s.grid.y))
    }
    return at
}

//! Row `i` of a picture whose first one is at `place` turns by three places, each of three pairs by the next: its own, one by how far down it
//! is from there, one by how far across
def places_of(place : int64; grid : int2; i : int64) : int64[3] {
    let nx = int64(grid.x)
    return fixed_array(place, place + i / nx, place + i % nx)
}

//! ... the rope's row it is; `cosines` and `sines` have a row a place, `apart` floats from one to the next
def picture_rope(var cos_to, sin_to : float?; cosines, sines : float const?; apart, half, place : int64; grid : int2; i : int64) {
    let at = places_of(place, grid, i)
    for (j in range64(half)) {
        let turn = at[j % 3l] * apart + j
        unsafe {
            cos_to[j] = cosines[turn]
            sin_to[j] = sines[turn]
        }
    }
}
