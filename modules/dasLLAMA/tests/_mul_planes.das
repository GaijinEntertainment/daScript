options gen2
options _dasllama_internal = true

//! What a multiply's cells on any GPU home check it against: a weight plane as random GGUF blocks and the same weights as floats,
//! random rows of x, and the CPU's sums
module _mul_planes shared public

require _compares   // nan_wide_diff
require dasllama/dasllama_gguf
require dasllama/dasllama_gpu_planes public
require dasllama/dasllama_kqformat
require daslib/f16_cvt
require math

struct FileBlocks {
    disk : array<uint8>
    w : array<float>            //! the same weights, by the loader's own reader
}

def mix(i : uint) : uint {
    var h = i * 2654435761u
    h = (h ^ (h >> 15u)) * 2246822519u
    return h ^ (h >> 13u)
}

def private put_half(var to : array<uint8>; at : int64; v : float) {
    let half = f32_to_f16(v)
    to[at] = uint8(half & 255u)
    to[at + 1l] = uint8(half >> 8u)
}

//! where a disk block keeps the halves that scale it, one group of them a scale unit; the other bits may be anything
struct private DiskScales {
    at : array<int64>           //! the plain ones
    mins : array<int64>         //! ... and those a value starts from, seven times the size
}

def private disk_scales(f : KqFmt) : DiskScales {
    let last = kq_disk_bytes(f, kq_group_elems(f)) - 2l
    if (f == KqFmt.k4 || f == KqFmt.k5) return <- DiskScales(at <- [0l], mins <- [2l])
    if (f == KqFmt.k2) return <- DiskScales(at <- [80l], mins <- [82l])
    if (f == KqFmt.k6 || f == KqFmt.k3 || f == KqFmt.tq2 || f == KqFmt.tq1) return <- DiskScales(at <- [last])
    if (f == KqFmt.q51) return <- DiskScales(at <- [0l], mins <- [2l])
    if (f == KqFmt.q40 || f == KqFmt.iq4nl) return <- DiskScales(at <- [for (b in range64(8l)); b * 18l])
    return <- f == KqFmt.iq1m ? DiskScales() : DiskScales(at <- [0l])
}

//! `d` rows of `n` weights in random blocks of format `f`
def random_blocks(f : KqFmt; d, n : int64; salt : uint) : FileBlocks {
    var p = FileBlocks(disk <- [for (i in range64(kq_disk_bytes(f, d * n))); uint8(mix(uint(i) * 5u + salt) & 255u)])
    let group = kq_disk_bytes(f, kq_group_elems(f))
    let where_ <- disk_scales(f)
    for (b in range64(d * n / kq_group_elems(f))) {
        let v = (f == KqFmt.q8 ? 10.0 : 1.0) * (0.0002 + 0.0004 * float(mix(uint(b) + salt) & 255u) / 255.0)
        for (at in where_.at) {
            put_half(p.disk, b * group + at, v)
        }
        for (at in where_.mins) {
            put_half(p.disk, b * group + at, v * 7.0)
        }
        if (f == KqFmt.iq1m) {                  // its half is cut in four, a piece on top of each scale word
            let bits = f32_to_f16(v)
            for (k in range64(4l)) {
                let at = b * group + 49l + k * 2l
                p.disk[at] = uint8((uint(p.disk[at]) & 15u) | (((bits >> uint(k * 4l)) & 15u) << 4u))
            }
        }
        if (f == KqFmt.nv4) {                   // four scale codes ahead of each 64 weights, seven bits each: these are around one
            for (i in range64(group)) {
                let code = uint(p.disk[b * group + i])
                p.disk[b * group + i] = uint8(i % 36l < 4l ? code & 15u | 48u : code)
            }
        }
        if (f == KqFmt.q8) {                    // a quantizer writes no -128
            for (i in range64(2l, group)) {
                p.disk[b * group + i] = p.disk[b * group + i] == 128u8 ? 129u8 : p.disk[b * group + i]
            }
        }
    }
    var inscope m = GGUFMeta()
    m.tensors |> emplace(GGUFTensorInfo(name = "w", ggml_type = kq_ggml_type(f), n_elem = d * n))
    p.w |> resize(d * n)
    gguf_read_tensor_f32(m, p.disk, "w", p.w, 0l, d * n)
    return <- p
}

//! a weight file of the one plane `p` over `bytes`
def with_plane(bytes : array<uint8>; p : FilePlane; blk : block<(f : WeightFile) : void>) {
    var f = WeightFile()
    f.shards |> push(MappedShard(base = unsafe(addr<void?>(bytes[0])), bytes = uint64(long_length(bytes))))
    f.planes |> push(p)
    invoke(blk, f)
    f.shards |> clear()         // not mapped: nothing to close
    delete f
}

//! floats as the bytes they are
def bytes_of(values : array<float>) : array<uint8> {
    var out : array<uint8>
    out |> resize(long_length(values) * 4l)
    unsafe {
        memcpy(addr(out[0]), addr(values[0]), long_length(out))
    }
    return <- out
}

//! `rows` rows of `n` floats as a file has them, and as an image makes them whole: `d` rows of `wide`, zeros behind
def rows_made_whole(rows, n, d, wide : int64) : tuple<file : array<float>; whole : array<float>> {
    var file <- [for (i in range64(rows * n)); float((i * 37l) % 251l - 125l)]
    var whole <- [for (i in range64(d * wide)); i % wide < n && i / wide < rows ? file[i / wide * n + i % wide] : 0.0]
    return <- (file <- file, whole <- whole)
}

def make_rows(rows, n : int64; salt : uint) : array<float> =>
    <- [for (i in range64(rows * n)); f16_to_f32(f32_to_f16(float(mix(uint(i) * 3u + salt) & 1023u) / 512.0 - 1.0))]

//! the largest difference of any output from the CPU's, over the size of that sum's terms
def worst(w : array<float>; d, n : int64; x : array<float>; rows, stride : int64; y : float const?) : float {
    var far = 0.0
    for (r in range64(rows)) {
        for (i in range64(d)) {
            var sum, size = 0.0
            for (j in range64(n)) {
                let v = w[i * n + j] * x[r * n + j]
                sum += v
                size += v * v
            }
            far = max(far, nan_wide_diff(unsafe(y[r * stride + i]), sum) / (sqrt(size) + 1.0e-6))
        }
    }
    return far
}

//! `rows` rows of x from row `from` on times `d` rows of `n` weights, those past the first `skip`
def mul_floats(w : array<float>; d, n : int64; x : array<float>; rows : int64; skip : int64 = 0l; from : int64 = 0l) : array<float> {
    var y : array<float>
    y |> resize(rows * d)
    for (r in range64(rows)) {
        for (i in range64(d)) {
            var sum = 0.0
            for (j in range64(n)) {
                sum += w[(skip + i) * n + j] * x[(from + r) * n + j]
            }
            y[r * d + i] = sum
        }
    }
    return <- y
}

//! rows of x over their root mean square, times `norm`
def normed(x, norm : array<float>; n, rows : int64; eps : float) : array<float> {
    var y : array<float>
    y |> resize(rows * n)
    for (r in range64(rows)) {
        var sq = 0.0
        for (i in range64(n)) {
            sq += x[r * n + i] * x[r * n + i]
        }
        let inv = 1.0 / sqrt(sq / float(n) + eps)
        for (i in range64(n)) {
            y[r * n + i] = x[r * n + i] * inv * norm[i]
        }
    }
    return <- y
}

//! the size of the difference over the size of what it should be
def off_by(got, want : array<float>) : float {
    var diff, size = 0.0
    for (g, w in got, want) {
        diff += (g - w) * (g - w)
        size += w * w
    }
    return sqrt(diff / size)
}

//! What two turns of a feed-forward block come to on the CPU: `x` takes `more`, then the first turn's product; `y` is the second's.
//! A turn norms x under `norm`, multiplies it by `into`'s gate and up, and by `back` what silu(gate) * up is
def ffn_twice(into : array<FileBlocks>; back : FileBlocks; var x : array<float>; more, norm : array<float>; dim, hidden, rows : int64; eps : float; var y : array<float>) {
    for (v, m in x, more) {
        v += m
    }
    for (turn in range(2)) {
        var inscope rows_in <- normed(x, norm, dim, rows, eps)
        var inscope gate <- mul_floats(into[0].w, hidden, dim, rows_in, rows)
        var inscope up <- mul_floats(into[1].w, hidden, dim, rows_in, rows)
        for (a, u in gate, up) {
            a = a / (1.0 + exp(-a)) * u
        }
        delete y
        y <- mul_floats(back.w, dim, hidden, gate, rows)
        if (turn == 0) {
            for (v, m in x, y) {
                v += m
            }
        }
    }
}

//! `random_blocks` baked as a discrete card reads them: the tensor's scale is 0.75 where the format has a place for one, and in the floats
struct BakedPlane {
    file : FileBlocks
    @exact_size quants : array<uint8>
    @exact_size scales : array<uint8>
}

def baked_plane(p : DevPlane; salt : uint) : BakedPlane {
    var b = BakedPlane(file <- random_blocks(p.fmt, p.d, p.n, salt))
    let scale = p.fmt == KqFmt.nv4 ? 0.75 : 1.0
    for (v in b.file.w) {
        v *= scale
    }
    bake_dev_plane(p.fmt, unsafe(addr<uint8 const?>(b.file.disk[0])), p.d, p.n, b.quants, b.scales, scale)
    return <- b
}

let TABLE_IDS = fixed_array(5u, 63u, 0u, 5u)        //!< the token rows a table's cell asks for
let TABLE_SCALE = 2.0

//! how far the rows a card read off a table are from the file's at `TABLE_IDS`, over the largest of them; `shift` = the ids are off by so many
def table_miss(got, w : array<float>; n : int64; shift : int64 = 0l) : float {
    var far, top = 0.0
    for (id, r in TABLE_IDS, count()) {
        for (i in range64(n)) {
            let want = w[(int64(id) + shift) * n + i] * TABLE_SCALE
            far = max(far, nan_wide_diff(got[int64(r) * n + i], want))
            top = max(top, abs(want))
        }
    }
    return far / top
}
