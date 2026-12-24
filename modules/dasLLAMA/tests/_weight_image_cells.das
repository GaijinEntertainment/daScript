options gen2
options _dasllama_internal = true

module _weight_image_cells shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_weight_file
require dasllama/dasllama_metal_weight_image
require daslib/fio

// The image k-quant weights are served from, over a made-up file of four planes: no model, no GPU work.

let private WEIGHTS = 65536l
let private KIND = ImageKind(family = "made", home = "metal", version = 1ul)

def private put_file(path : string; bytes : array<uint8>) {
    fopen(path, "wb") $(f) {
        fwrite(f, bytes)
    }
}

def private random_bytes(n : int64; salt : uint) : array<uint8> => <- [for (i in range64(n)); uint8(((uint(i) + salt) * 2654435761u) >> 23u & 255u)]

//! a norm row, then a plane of each format, mapped from `path`
def private open_planes(path : string) : WeightFile {
    var f = WeightFile()
    var bytes = 0ul
    var base = unsafe(fmap_open(path, unsafe(addr(bytes))))
    f.shards |> push(MappedShard(base = base, bytes = bytes))
    f.planes |> reserve(4)
    f.planes |> push(FilePlane(norm = true, values = 100l, n = 100l, off = 32ul))
    var at = 432ul
    for (fmt in [KqFmt.k4, KqFmt.q8, KqFmt.k6]) {
        f.planes |> push(FilePlane(fmt = fmt, values = WEIGHTS, n = 1024l, off = at))
        at += uint64(kq_disk_bytes(fmt, WEIGHTS))
    }
    return <- f
}

def private same_bytes(t : T?; f : WeightFile; at : uint64; want : array<uint8>; from : int64; n : int64; what : string) {
    var off = 0l
    unsafe {
        let have = reinterpret<uint8 const?>(f.shards[0].base) + int64(at)
        for (i in range64(n)) {
            off += have[i] == want[from + i] ? 0l : 1l
        }
    }
    t |> equal(off, 0l, what)
}

//! the planes over the mapped image, each where the file has it
def private planes_on_device(t : T?; f : WeightFile) {
    var inscope k <- make_kit()
    return if (!empty(k.err))
    var inscope w = MetalWeights()
    t |> equal(map_weights(w, k.dev, f), "")
    for (p, i in f.planes, count()) {
        t |> equal(norm_at(w, i).off, p.off)
        if (!p.norm) {
            t |> equal(plane_at(w, i).fmt, p.fmt)
            t |> equal(plane_at(w, i).strips.off, p.fmt == KqFmt.q8 ? p.off : p.scales)
        }
    }
    t |> equal(formats_of(f), [KqFmt.q8, KqFmt.k4, KqFmt.k6])
    t |> equal(refuse_formats(f), "")
}

def buffer_lines(t : T?) {
    var count = MetalBump()
    let rows = take_rows(count, 3l, 100l, false)
    t |> equal(rows.half.off, 1280ul, "1200 bytes of floats, up to a line")
    t |> equal(count.top, 2048ul, "600 bytes of halves")
    let step = take_rows(count, 8l, 64l, true)
    t |> equal([step.f32.off, step.half.off, step.grouped.off, step.sums.off], [2048ul, 4096ul, 5120ul, 6144ul])
    count.at = 0ul
    take(count, 1ul)
    t |> equal(count.top, 6400ul, "the most it ever held")
}

def image_round(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("weight_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.up.gguf")
    let image = path_join(dir_, "made.up.made-metal.dlim")
    var inscope disk <- random_bytes(432l + kq_disk_bytes(KqFmt.k4, WEIGHTS) + kq_disk_bytes(KqFmt.q8, WEIGHTS) + kq_disk_bytes(KqFmt.k6, WEIGHTS), 1u)
    put_file(source, disk)
    var inscope f <- open_planes(source)
    t |> equal(image_path(source, KIND), image)
    t |> success(needs_image(f))
    t |> success(!image_stands(f, source, KIND), "nothing baked yet")
    t |> success(!empty(serve_image(f, source, KIND)), "and nothing served from it")
    t |> equal(bake_image(f, source, KIND), "")
    t |> success(image_stands(f, source, KIND))
    t |> success(!image_stands(f, source, ImageKind(family = "made", home = "metal", version = 2ul)), "planes taken in another order")
    var inscope old := f.planes
    t |> equal(serve_image(f, source, KIND), "")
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
    planes_on_device(t, f)
    // another file under the same name
    disk[1000] = uint8(uint(disk[1000]) ^ 1u)
    put_file(source, disk)
    var inscope other <- open_planes(source)
    t |> success(!image_stands(other, source, KIND), "an image of the file that was there before")
    t |> equal(bake_image(other, source, KIND), "")
    t |> success(image_stands(other, source, KIND), "baked over")
    var inscope cut <- random_bytes(5000l, 3u)
    put_file(image, cut)
    t |> success(!image_stands(other, source, KIND), "a file that is no image")
    t |> success(!empty(bake_image(other, path_join(path_join(dir_, "nowhere"), "x.gguf"), KIND)), "a folder that is not there")
    rmdir_rec(dir_)
}
