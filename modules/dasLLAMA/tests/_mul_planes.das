options gen2
options _dasllama_internal = true

//! What a multiply's cells on any GPU home check it against: a weight plane as random GGUF blocks and the same weights as floats,
//! random rows of x, and the CPU's sums
module _mul_planes shared public

require _compares   // nan_wide_diff
require dasllama/dasllama_gguf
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
