options gen2
options _dasllama_internal = true

module _qwen35_image_cells shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_mul
require qwen35/qwen35_file
require qwen35/qwen35_metal_image
require daslib/fio

// The image a k-quant Qwen3.5 is served from, over a made-up file of four planes: no model, no GPU work.

let private WEIGHTS = 65536l

def private put_file(path : string; bytes : array<uint8>) {
    fopen(path, "wb") $(f) {
        fwrite(f, bytes)
    }
}

def private random_bytes(n : int64; salt : uint) : array<uint8> => <- [for (i in range64(n)); uint8(((uint(i) + salt) * 2654435761u) >> 23u & 255u)]

//! a norm row, then a plane of each format, mapped from `path`
def private open_planes(path : string) : Qwen35File {
    var f = Qwen35File()
    var bytes = 0ul
    var base = unsafe(fmap_open(path, unsafe(addr(bytes))))
    f.shards |> push(MappedShard(base = base, bytes = bytes))
    f.planes |> reserve(4)
    f.planes |> push(FilePlane(norm = true, values = 100l, off = 32ul))
    var at = 432ul
    for (fmt in [KqFmt.k4, KqFmt.q8, KqFmt.k6]) {
        f.planes |> push(FilePlane(fmt = fmt, values = WEIGHTS, off = at))
        at += uint64(kq_disk_bytes(fmt, WEIGHTS))
    }
    return <- f
}

def private same_bytes(t : T?; f : Qwen35File; at : uint64; want : array<uint8>; from : int64; n : int64; what : string) {
    var off = 0l
    unsafe {
        let have = reinterpret<uint8 const?>(f.shards[0].base) + int64(at)
        for (i in range64(n)) {
            off += have[i] == want[from + i] ? 0l : 1l
        }
    }
    t |> equal(off, 0l, what)
}

def image_round(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.up.gguf")
    let image = path_join(dir_, "made.up.qwen35-metal.dlim")
    var inscope disk <- random_bytes(432l + kq_disk_bytes(KqFmt.k4, WEIGHTS) + kq_disk_bytes(KqFmt.q8, WEIGHTS) + kq_disk_bytes(KqFmt.k6, WEIGHTS), 1u)
    put_file(source, disk)
    var inscope f <- open_planes(source)
    t |> equal(qwen35_image_path(source), image)
    t |> success(needs_image(f))
    t |> success(!image_stands(f, source), "nothing baked yet")
    t |> success(!empty(serve_image(f, source)), "and nothing served from it")
    t |> equal(bake_image(f, source), "")
    t |> success(image_stands(f, source))
    var inscope old := f.planes
    t |> equal(serve_image(f, source), "")
    for (p, was in f.planes, old) {
        t |> equal(p.off % 256ul, 0ul)
        if (p.norm || p.fmt == KqFmt.q8) {
            same_bytes(t, f, p.off, disk, int64(was.off), p.norm ? p.values * 4l : kq_disk_bytes(p.fmt, p.values), "a plane kept as it was")
        } else {
            var inscope quants, scales : array<uint8>
            bake_metal_plane(p.fmt, unsafe(addr<uint8 const?>(disk[int64(was.off)])), p.values, quants, scales)
            same_bytes(t, f, p.off, quants, 0l, long_length(quants), "{p.fmt} quants")
            same_bytes(t, f, p.scales, scales, 0l, long_length(scales), "{p.fmt} scales")
        }
    }
    // another file under the same name
    disk[1000] = uint8(uint(disk[1000]) ^ 1u)
    put_file(source, disk)
    var inscope other <- open_planes(source)
    t |> success(!image_stands(other, source), "an image of the file that was there before")
    t |> equal(bake_image(other, source), "")
    t |> success(image_stands(other, source), "baked over")
    var inscope cut <- random_bytes(5000l, 3u)
    put_file(image, cut)
    t |> success(!image_stands(other, source), "a file that is no image")
    t |> success(!empty(bake_image(other, path_join(path_join(dir_, "nowhere"), "x.gguf"))), "a folder that is not there")
    rmdir_rec(dir_)
}
