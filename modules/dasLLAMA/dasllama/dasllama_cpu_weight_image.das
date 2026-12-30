options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cpu_mul public
require dasllama/dasllama_image   // image_cpu_class
require dasllama/dasllama_layout   // PACK_VERSION
require dasllama/dasllama_mint_only public
require dasllama/dasllama_weight_image public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/strings_boost   // fnv1a

//! The image a file's weights are served from on the CPU, its planes in the order this box's kernels read. Every file needs one:
//!
//!     let box = profiled_cpu_box()
//!     let KIND = cpu_image_kind("qwen35", 1ul)                    // the image's name says which processor it is for
//!     if (!cpu_image_stands(box, file, path, KIND)) { why = bake_cpu_image(box, file, path, KIND) }       // the server's bake
//!     why = serve_cpu_image(box, file, path, KIND)                // at load: the planes are the image's from here on
//!     let q = cpu_plane_at(box, file, y.q)                        // for `cpu_mul`

let private VERSION = 1ul           //!< bumped with any change to where a plane goes, or to the bytes it is baked to: a kernel's order has a number of its own

//! an image of another kind of processor stands beside this one's; of one kind, the boxes that want another order bake over each other
def cpu_image_kind(family : string; version : uint64) : ImageKind => ImageKind(family = family, home = "cpu-{image_cpu_class()}", version = version)

//! "" = this box's kernels multiply every weight of the file: its format, and rows of whole groups of its blocks
def refuse_cpu_planes(f : WeightFile) : string {
    for (p in f.planes) {
        continue if (p.norm || p.exact)
        if (!cpu_serves(p.fmt)) return "{p.fmt} weights are not served on the CPU"
        let whole = kq_group_elems(p.fmt)
        if (stored_row(p) % whole != 0l) return "no CPU kernel multiplies rows of {p.n} values by {p.fmt} weights: they go by whole {whole}s"
    }
    return ""
}

def private lay_cpu_image(box : CpuBox; f : WeightFile) : ImageLayout {
    var lay = ImageLayout(version = fnv1a("{VERSION} {PACK_VERSION}", layout_stamp(box)), bytes = IMAGE_HEAD)
    lay.planes |> reserve(length(f.planes))
    for (p in f.planes) {
        var at = p.exact ? p : as_stored(p)
        at.wide = false
        at.shard = 0
        at.off = lay.bytes
        if (p.norm || p.exact) {
            lay.bytes = image_line(lay.bytes + uint64(at.values) * 4ul)
        } else {
            let b = cpu_plane_bytes(box, p.fmt, at.values)
            at.scales = image_line(at.off + uint64(b.quants))
            lay.bytes = image_line(at.scales + uint64(b.scales))
        }
        lay.planes |> push(at)
    }
    return <- lay
}

def cpu_image_stands(box : CpuBox; f : WeightFile; source : string; kind : ImageKind) : bool {
    var inscope lay <- lay_cpu_image(box, f)
    return layout_stands(lay, source, kind)
}

//! writes the image of `f`, opened from `source`, beside it; "" = it stands, else why not
[mint_only(root = true, description = "this bakes a file's image for this box's CPU")]
def bake_cpu_image(box : CpuBox; f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_cpu_image(box, f)
    var inscope room : array<uint8>
    var inscope @exact_size wide : array<float>
    var inscope @exact_size quants : array<uint8>
    var inscope @exact_size scales : array<uint8>
    return write_image(lay, source, kind) $(var w) {
        for (p, to in f.planes, lay.planes) {
            break if (w.failed)
            if (p.norm) {
                put_at(w, to.off, unsafe(temp_array(plane_blocks(f, p, room), p.values * 4l, type<uint8>)))
                continue
            }
            if (p.exact) {
                plane_floats(f, p, 0l, p.values, wide)
                unsafe {
                    put_at(w, to.off, temp_array(addr<uint8 const?>(wide[0]), to.values * 4l, type<uint8>))
                }
                continue
            }
            let n = to.n
            if (p.floats >= 0) {
                bake_cpu_floats(box, to.values / n, n, max(FLOATS_AT_ONCE / n, 1l) * n, quants, scales) $(at, count) {
                    plane_rows(f, p, at / n, count / n, wide)
                    return unsafe(addr<float const?>(wide[0]))
                }
            } elif (is_folder_coded(p)) {
                plane_codes(f, p, quants, scales)
                pack_cpu_plane(box, p.fmt, p.values / p.n, p.n, quants, scales)
            } else {
                bake_cpu_plane(box, p.fmt, plane_blocks(f, p, room), p.values / p.n, p.n, quants, scales)
            }
            put_at(w, to.off, quants)
            put_at(w, to.scales, scales)
        }
    }
}

//! `f`'s planes where its image has them, the file let go
def serve_cpu_image(box : CpuBox; var f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_cpu_image(box, f)
    return map_image(f, lay, source, kind)
}

def cpu_plane_at(box : CpuBox; f : WeightFile; plane : int) : CpuPlane {
    let p & = unsafe(f.planes[plane])
    unsafe {
        let base = reinterpret<uint8 const?>(f.shards[p.shard].base)
        return cpu_plane(box, p.fmt, p.values / p.n, p.n, base + int64(p.off), base + int64(p.scales), p.scale)
    }
}
