options gen2
options _dasllama_internal = true

module qwen35_tower_cpu shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // add_batch, copy_floats
require dasllama/dasllama_cpu_attn
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_weight_image
require dasllama/dasllama_gpu_math   // each_row_tile
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_math
require dasllama/dasllama_par
require dasllama/dasllama_tower   // a batch's norm, bias and GELU
require dasllama_llm/dasllama_llm
require qwen35/qwen35_file
require qwen35/qwen35_tower
require math

//! The tower of `qwen35_tower` on the CPU. A picture's patches attend to each other in one go, and go through the rest of a layer a slice at a
//! time, so only its rows and their queries, keys and values are as long as the largest picture; all of it is allocated at load.

let private IMAGE_VERSION = 1ul         //!< goes up with the order the planes are taken in
let private SLICE = 2048l               //! the patches of one slice, whole blocks of them: with fewer the job threads wait for each other more

struct private CpuTowerLayer {
    qkv : CpuPlane
    out : CpuPlane
    up : CpuPlane
    down : CpuPlane
    @do_not_delete attn_norm : float const?
    @do_not_delete attn_shift : float const?
    @do_not_delete ffn_norm : float const?
    @do_not_delete ffn_shift : float const?
    @do_not_delete qkv_bias : float const?
    @do_not_delete out_bias : float const?
    @do_not_delete up_bias : float const?
    @do_not_delete down_bias : float const?
}

//! what a picture is worked in: a row a patch of the largest one, then a row a patch of a slice
struct private TowerRoom {
    cosines : array<float>
    sines : array<float>
    @exact_size x : array<float>
    @exact_size q : array<float>        //! ahead of the layers its pixels; behind a layer's attention what comes of it
    @exact_size k : array<float>        //! ... the learned places as they are stretched
    @exact_size v : array<float>        //! ... and those in the order of the rows
    normed : array<float>
    fused : array<float>                //! a row's queries, keys and values
    y : array<float>
    up : array<float>
    rows_in : CpuRows
    up_in : CpuRows
    block_in : CpuRows
    attn : CpuAttnRoom
}

class Qwen35TowerCpu {
    file : TowerFile = TowerFile()
    shape : TowerShape
    cap : int64                         //! the most rows of the trunk's a picture takes
    slice : int64 = SLICE
    layers : array<CpuTowerLayer>
    join : CpuPlane
    emit : CpuPlane
    @do_not_delete first : float const?
    @do_not_delete second : float const?
    @do_not_delete patch_bias : float const?
    @do_not_delete norm : float const?
    @do_not_delete shift : float const?
    @do_not_delete join_bias : float const?
    @do_not_delete emit_bias : float const?
    attn : CpuAttn
    t : TowerRoom = TowerRoom()
    @exact_size made : array<float>     //! the last picture's rows, as the trunk reads them

    //! the picture into `made`
    def encode(picture : VisionImage; grid : int2) {
        let n = patches_in(grid)
        cpu_pass(n)
        stem(picture, grid, n)
        for (l in range64(shape.layers)) {
            turn_heads(l, n)
            unsafe {
                attend_all(attn, addr(t.k[0]), addr(t.v[0]), n, addr<float const?>(t.q[0]), t.attn, addr(t.q[0]))
            }
            each_row_tile(n, slice) $(row, rows) {
                feed_forward(l, row, rows)
            }
        }
        join_blocks(n)
    }

    //! the pixels multiplied into rows, each its learned place added
    def stem(picture : VisionImage; grid : int2; n : int64) {
        let d = shape.dim
        tower_rope(file, grid, t.cosines, t.sines)
        unsafe {
            patches_into(addr(t.q[0]), picture, grid)
            ordered_places_into(addr(t.v[0]), file, grid, t.k)
        }
        each_row_tile(n, slice) $(row, rows) {
            unsafe {
                var x = addr(t.x[row * d])
                let pixels = addr<float const?>(t.q[row * PATCH_FLOATS])
                matmul_batch(x, first, pixels, PATCH_FLOATS, d, rows)
                matmul_batch(addr(t.y[0]), second, pixels, PATCH_FLOATS, d, rows)
                add_batch(x, addr<float const?>(t.y[0]), rows * d)
                add_bias_rows_at(t.x, patch_bias, d, rows, row)
                add_batch(x, addr<float const?>(t.v[row * d]), rows * d)
            }
        }
    }

    //! the rows fed last times `plane`, `bias` added, into the rows of `into` from `at` on
    def multiply(plane : CpuPlane; fed : CpuRows; bias : float const?; var into : array<float>; at : int64 = 0l) {
        cpu_mul(plane, fed, unsafe(addr(into[at * plane.d])))
        add_bias_rows_at(into, bias, plane.d, fed.rows, at)
    }

    //! rows `row .. row + rows` of the picture normed, as the planes of a layer read them
    def norm_rows(scale, bias : float const?; row, rows : int64) {
        layernorm_batch_at(t.normed, t.x, scale, bias, shape.dim, rows, shape.eps, row)
        feed_rows(t.rows_in, unsafe(addr<float const?>(t.normed[0])), rows)
    }

    //! layer `l`'s queries, keys and values of every patch, the first two turned by where it is
    def turn_heads(l, n : int64) {
        let y & = unsafe(layers[l])
        each_row_tile(n, slice) $(row, rows) {
            norm_rows(y.attn_norm, y.attn_shift, row, rows)
            multiply(y.qkv, t.rows_in, y.qkv_bias, t.fused)
            split_heads(row, rows, n)
        }
    }

    //! rows `row .. row + rows` of a picture's `n`
    def split_heads(row, rows, n : int64) {
        let d = shape.dim
        let w = head_of(shape)
        unsafe {
            let a = addr(attn)
            var fused = addr(t.fused[0])
            let c = addr<float const?>(t.cosines[row * w / 2l])
            let s = addr<float const?>(t.sines[row * w / 2l])
            var q = addr(t.q[row * d])
            var k = addr(t.k[0])
            var v = addr(t.v[0])
            maybe_parallel_for(0, int(rows), lanes_for_work(rows * d * 8l, 0)) $(r0, r1) {
                unsafe {
                    for (r in range64(int64(r0), int64(r1))) {
                        var from = fused + r * 3l * d
                        copy_floats(q + r * d, from, d)
                        rope_scaled_neox_tab(q + r * d, w, d, c + r * w / 2l, s + r * w / 2l)
                        rope_scaled_neox_tab(from + d, w, d, c + r * w / 2l, s + r * w / 2l)
                        pack_row(*a, k, v, row + r, n, from + d, from + 2l * d)
                    }
                }
            }
        }
    }

    //! layer `l` past its attention, on rows `row .. row + rows` of the picture
    def feed_forward(l, row, rows : int64) {
        let y & = unsafe(layers[l])
        feed_rows(t.rows_in, unsafe(addr<float const?>(t.q[row * shape.dim])), rows)
        add_sublayer(y.out, t.rows_in, y.out_bias, row, rows)
        norm_rows(y.ffn_norm, y.ffn_shift, row, rows)
        multiply(y.up, t.rows_in, y.up_bias, t.up)
        gelu_tanh_lut_batch(t.up, y.up.d, rows)
        feed_rows(t.up_in, unsafe(addr<float const?>(t.up[0])), rows)
        add_sublayer(y.down, t.up_in, y.down_bias, row, rows)
    }

    //! the rows fed last times `plane`, `bias` added, onto the picture's rows from `row` on
    def add_sublayer(plane : CpuPlane; fed : CpuRows; bias : float const?; row, rows : int64) {
        multiply(plane, fed, bias, t.y)
        unsafe {
            add_batch(addr(t.x[row * plane.d]), addr<float const?>(t.y[0]), rows * plane.d)
        }
    }

    //! each block's four rows, normed and side by side, into a row of the trunk's
    def join_blocks(n : int64) {
        let four = BLOCK * BLOCK
        each_row_tile(n, slice) $(row, rows) {
            let blocks = rows / four
            layernorm_batch_at(t.normed, t.x, norm, shift, shape.dim, rows, shape.eps, row)
            feed_rows(t.block_in, unsafe(addr<float const?>(t.normed[0])), blocks)
            multiply(join, t.block_in, join_bias, t.y)
            gelu_tanh_lut_batch(t.y, join.d, blocks)
            feed_rows(t.block_in, unsafe(addr<float const?>(t.y[0])), blocks)
            multiply(emit, t.block_in, emit_bias, made, row / four)
        }
    }

    // ===== at load =====

    def const floats(plane : int) : float const? => f32_at(file.weights, plane)

    //! the planes of a served file, and the room for a picture of `cap` rows
    def lay(box : CpuBox) {
        first = floats(file.first)
        second = floats(file.second)
        join = cpu_plane_at(box, file.weights, file.join)
        emit = cpu_plane_at(box, file.weights, file.emit)
        patch_bias = floats(file.patch_bias)
        norm = floats(file.norm)
        shift = floats(file.shift)
        join_bias = floats(file.join_bias)
        emit_bias = floats(file.emit_bias)
        layers <- [for (y in file.layers); CpuTowerLayer(qkv = cpu_plane_at(box, file.weights, y.qkv), out = cpu_plane_at(box, file.weights, y.out), up = cpu_plane_at(box, file.weights, y.up),
            down = cpu_plane_at(box, file.weights, y.down), attn_norm = floats(y.attn_norm), attn_shift = floats(y.attn_shift), ffn_norm = floats(y.ffn_norm), ffn_shift = floats(y.ffn_shift),
            qkv_bias = floats(y.qkv_bias), out_bias = floats(y.out_bias), up_bias = floats(y.up_bias), down_bias = floats(y.down_bias))]
        attn = CpuAttn(heads = shape.heads, kv_heads = shape.heads, width = head_of(shape), scale = 1.0 / sqrt(float(head_of(shape))), keys = KVDtype.f32, values = KVDtype.f32)
        lay_room()
    }

    def lay_room {
        let n = cap * BLOCK * BLOCK
        slice = min(slice, n)
        let d = shape.dim
        let own & = unsafe(layers[0])
        t.cosines |> reserve_resize(n * head_of(shape) / 2l)
        t.sines |> reserve_resize(n * head_of(shape) / 2l)
        t.x |> reserve_resize(n * d)
        t.q |> reserve_resize(n * max(d, PATCH_FLOATS))
        t.k |> reserve_resize(packed_floats(attn, n))
        t.v |> reserve_resize(packed_floats(attn, n))
        t.normed |> reserve_resize(slice * d)
        t.fused |> reserve_resize(slice * 3l * d)
        t.y |> reserve_resize(slice * d)
        t.up |> reserve_resize(slice * own.up.d)
        t.rows_in <- cpu_rows(d, slice, [own.qkv, own.out, own.up])
        t.up_in <- cpu_rows(own.up.d, slice, [own.down])
        t.block_in <- cpu_rows(join.n, slice / (BLOCK * BLOCK), [join, emit])
        t.attn <- cpu_attn_room(attn, 0l, 0l)
        made |> reserve_resize(cap * shape.out)
    }

    //! the floats a picture takes beside the weights, in bytes
    def const room_bytes : int64 {
        let whole = long_capacity(t.cosines) + long_capacity(t.sines) + long_capacity(t.x) + long_capacity(t.q) + long_capacity(t.k) + long_capacity(t.v) + long_capacity(made)
        return (whole + long_capacity(t.normed) + long_capacity(t.fused) + long_capacity(t.y) + long_capacity(t.up)) * 4l
    }
}

//! the tower's file the settings name, for `trunk`; `why` = what keeps it from seeing here. With none named `path` is empty
def open_tower_cpu(how : LlmSettings; trunk : Qwen35Shape) : TowerFile {
    var f <- open_tower_as_asked(how, trunk, LONG_MAX)
    if (empty(f.why) && !empty(f.path)) {
        f.why = refuse_cpu_planes(f.weights)
    }
    return <- f
}

def private image_kind : ImageKind => cpu_image_kind("qwen35-tower", IMAGE_VERSION)

def tower_image(f : TowerFile) : string => image_path(f.path, image_kind())
def tower_image_ready(box : CpuBox; f : TowerFile) : bool => empty(f.path) || cpu_image_stands(box, f.weights, f.path, image_kind())
def bake_tower(box : CpuBox; f : TowerFile) : string => tower_image_ready(box, f) ? "" : bake_cpu_image(box, f.weights, f.path, image_kind())
def serve_tower(box : CpuBox; var f : TowerFile) : string => serve_cpu_image(box, f.weights, f.path, image_kind())
