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
require daslib/f16_cvt
require daslib/fio
require daslib/math_bits
require strings

// The image k-quant weights are served from, over a made-up file in two parts: no model, no GPU work.

let private WEIGHTS = 65536l
let private KIND = ImageKind(family = "made", home = "metal", version = 1ul)

def private put_file(path : string; bytes : array<uint8>) {
    fopen(path, "wb") $(f) {
        fwrite(f, bytes)
    }
}

def private random_bytes(n : int64; salt : uint) : array<uint8> => <- [for (i in range64(n)); uint8(((uint(i) + salt) * 2654435761u) >> 23u & 255u)]

let private WIDE_ROWS = 90l
let private WIDE_ROW = 100l

//! a norm row, a plane of each format and the first of them once more as a codebook mapped from `path`, a norm row and a plane in floats from
//! `more`, and there a plane and a row of floats that are neither whole 64s
def private open_planes(path : string; more : string) : WeightFile {
    var f = WeightFile()
    f.shards |> reserve(2)
    for (p in [path, more]) {
        var bytes = 0ul
        var base = unsafe(fmap_open(p, unsafe(addr(bytes))))
        f.shards |> push(MappedShard(base = base, bytes = bytes))
    }
    f.planes |> reserve(9)
    f.planes |> push(FilePlane(norm = true, values = 100l, n = 100l, off = 32ul))
    var at = 432ul
    for (fmt in [KqFmt.k4, KqFmt.q8, KqFmt.k6]) {
        f.planes |> push(FilePlane(fmt = fmt, values = WEIGHTS, n = 1024l, off = at))
        at += uint64(kq_disk_bytes(fmt, WEIGHTS))
    }
    f.planes |> push_from([FilePlane(norm = true, values = 100l, n = 100l, shard = 1, off = 64ul),
        FilePlane(fmt = KqFmt.q8, floats = GGML_TYPE_BF16, values = WEIGHTS, n = 1024l, shard = 1, off = 512ul),
        FilePlane(fmt = KqFmt.k4, values = WEIGHTS, n = 1024l, off = 432ul, book = true),
        FilePlane(floats = GGML_TYPE_BF16, values = WIDE_ROWS * WIDE_ROW, n = WIDE_ROW, shard = 1, off = 512ul, wide = true),
        FilePlane(norm = true, values = WIDE_ROW, n = WIDE_ROW, shard = 1, off = 64ul, wide = true)])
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

//! the planes over the mapped image, each where the file has it: its buffer starts past the header's page, which nobody reads
def private planes_on_device(t : T?; k : MetalKit; f : WeightFile) {
    var inscope w = MetalWeights()
    t |> equal(map_weights(w, k.dev, f), "")
    t |> equal(w.bytes, (f.shards[0].bytes - IMAGE_HEAD + 16383ul) / 16384ul * 16384ul)
    for (p, i in f.planes, count()) {
        t |> equal(norm_at(w, i).off, p.off - IMAGE_HEAD)
        if (is_half(p)) {
            t |> equal(plane_at(w, i).w.off, p.off - IMAGE_HEAD)
        } elif (!p.norm) {
            t |> equal(plane_at(w, i).fmt, p.fmt)
            t |> equal(plane_at(w, i).strips.off, (p.fmt == KqFmt.q8 ? p.off : p.scales) - IMAGE_HEAD)
        }
    }
    var inscope one = WeightFile()
    one.shards |> push(f.shards[0])
    one.planes |> push(f.planes[0])
    var inscope alone = MetalWeights()
    t |> equal(map_weights(alone, k.dev, one), "")
    t |> equal(alone.bytes, (stored_bytes(one.planes[0]) + 16383ul) / 16384ul * 16384ul, "nothing past the last plane")
    let had = length(w.planes)
    t |> equal(map_weights(w, k.dev, one), "")
    t |> equal(length(w.planes), had + 1, "a second file's planes behind the first's")
    t |> success(norm_at(w, had).buf == w.bufs[1] && norm_at(w, 0).buf == w.bufs[0], "each in a buffer of its own file")
    one.shards |> clear()     // the file closes it
    t |> equal(formats_of(f), [KqFmt.q8, KqFmt.k4, KqFmt.k6])
    t |> equal(refuse_planes(f), "")
}

//! a file in two parts, each plane bound in the buffer of its own; planes and a part this GPU cannot take
def private parts_on_device(t : T?; k : MetalKit; f : WeightFile) {
    var inscope w = MetalWeights()
    t |> equal(map_weights(w, k.dev, f), "")
    for (p, i in f.planes, count()) {
        t |> success((p.norm ? norm_at(w, i).buf : plane_at(w, i).strips.buf) == w.bufs[p.shard], "plane {i} in part {p.shard}")
    }
    var inscope vast = WeightFile()
    vast.shards |> push(MappedShard(base = null, bytes = 1ul << 60ul))
    vast.planes |> push(FilePlane(norm = true, values = 1l << 58l))
    var inscope none = MetalWeights()
    t |> success(find(map_weights(none, k.dev, vast), "largest buffer") >= 0)
    vast.shards |> clear()     // not mapped: nothing to close
}

//! two norms of two parts, brought together: they lie in one buffer, one behind the other, with the bytes they have in their files
def private brought_on_device(t : T?; k : MetalKit; path, more : string) {
    var inscope was <- open_planes(path, more)
    var inscope f <- open_planes(path, more)
    bring_together(f, 4, 0, 250l)
    t |> equal(f.shards[2].bytes, 1000ul, "zeros behind the two")
    var inscope w = MetalWeights()
    t |> equal(map_weights(w, k.dev, f), "")
    for (i, off in [4, 0], [0ul, 400ul]) {
        let at = norm_at(w, i)
        t |> success(at.buf == w.bufs[2] && at.off == off, "norm {i}")
        t |> equal(unsafe(memcmp(host_at(at), f32_at(was, i), 400l)), 0, "norm {i}, byte for byte")
    }
}

def private planes_refused(t : T?) {
    for (p, want in [FilePlane(fmt = KqFmt.mx4, values = WEIGHTS, n = 1024l), FilePlane(fmt = KqFmt.nv4, values = WEIGHTS, n = 1024l, scale = 2.0),
            FilePlane(values = 576l * 64l, n = 576l), FilePlane(values = 256l * 32l, n = 256l), FilePlane(fmt = KqFmt.k4, values = WEIGHTS, n = 1024l, scale = 2.0, book = true)],
            ["no Metal kernels multiply", "a scale of their own", "multiplies 64 rows of 576", "multiplies 32 rows of 256", "a scale of their own"]) {
        var inscope f = WeightFile()
        f.planes |> push(p)
        t |> success(find(refuse_planes(f), want) >= 0, "'{refuse_planes(f)}'")
    }
    var inscope book = WeightFile()
    book.planes |> push(FilePlane(values = 256l * 32l, n = 256l, book = true))
    t |> equal(refuse_planes(book), "", "a codebook is not multiplied")
    var inscope halves = WeightFile()
    halves.planes |> push(FilePlane(floats = GGML_TYPE_F16, values = 90l * 100l, n = 100l, wide = true))
    t |> equal(refuse_planes(halves), "", "rows of any size are whole tiles as an image has them")
    t |> equal(length(formats_of(halves)), 0, "half floats are no format of blocks")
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

//! `p` of the image against its blocks at `disk` baked on their own; a codebook's scales are as the reader leaves them
def private baked_plane(t : T?; f : WeightFile; p : FilePlane; disk : uint8 const?) {
    var inscope quants, scales : array<uint8>
    bake_metal_plane(p.fmt, disk, p.values, quants, scales, p.book)
    if (p.book) {
        let units = kq_group_elems(p.fmt)
        var inscope as_read <- [for (_ in range64(kq_sbytes(p.fmt, p.values / kq_unit(p.fmt)))); 0u8]
        kq_transcode_units(p.fmt, disk, unsafe(addr(quants[0])), unsafe(addr(as_read[0])), 0l, p.values / units, kq_disk_bytes(p.fmt, units),
            kq_qsb(p.fmt) * kq_sgroup(p.fmt), kq_sbytes(p.fmt, kq_sgroup(p.fmt)))
        t |> equal(scales, as_read, "a codebook's scales")
    }
    same_bytes(t, f, p.off, quants, 0l, long_length(quants), "{p.fmt} quants")
    same_bytes(t, f, p.scales, scales, 0l, long_length(scales), "{p.fmt} scales")
}

//! what is under an image's name and is no image of the file: one of the file that was there before, one cut short, any other file
def private other_images(t : T?; source, more : string; var disk : array<uint8>) {
    let image = image_path(source, KIND)
    disk[1000] = uint8(uint(disk[1000]) ^ 1u)
    put_file(source, disk)
    var inscope other <- open_planes(source, more)
    t |> success(!image_stands(other, source, KIND), "an image of the file that was there before")
    t |> equal(bake_image(other, source, KIND), "")
    t |> success(image_stands(other, source, KIND), "baked over")
    var inscope whole : array<uint8>
    fopen(image, "rb") $(file) {
        whole |> resize(int64(stat(image).size))
        fread(file, whole)
    }
    whole |> resize(long_length(whole) - 16384l)
    put_file(image, whole)
    t |> success(!image_stands(other, source, KIND), "a copy of it that was cut short")
    var inscope cut <- random_bytes(5000l, 3u)
    put_file(image, cut)
    t |> success(!image_stands(other, source, KIND), "a file that is no image")
    t |> success(!empty(bake_image(other, path_join(path_join(dir_name(source), "nowhere"), "x.gguf"), KIND)), "a folder that is not there")
}

//! `p` of the image against the BF16 values at `from`: half floats in 128 rows of 128, zeros past the file's rows and past its values of a row
def private wide_plane_stands(t : T?; f : WeightFile; p : FilePlane; from : array<uint8>; off : int64) {
    t |> equal(stored_bytes(p), 128ul * 128ul * 2ul)
    var out, zeros = 0
    unsafe {
        let have = reinterpret<uint16 const?>(reinterpret<uint8 const?>(f.shards[0].base) + int64(p.off))
        for (i in range64(128l * 128l)) {
            let (row, col) = (i / 128l, i % 128l)
            let inside = row < WIDE_ROWS && col < WIDE_ROW
            let at = off + (row * WIDE_ROW + col) * 2l
            let want = inside ? uint_bits_to_float((uint(from[at]) << 16u) | (uint(from[at + 1l]) << 24u)) : 0.0
            zeros += inside ? 0 : 1
            out += f16_to_f32(uint(have[i])) == f16_to_f32(f32_to_f16(want)) ? 0 : 1
        }
    }
    t |> equal([out, zeros], [0, 128 * 128 - 90 * 100], "a plane of floats as half floats, and its zeros")
}

def image_round(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("weight_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.up.gguf")
    let image = path_join(dir_, "made.up.made-metal.dlim")
    var inscope disk <- random_bytes(432l + kq_disk_bytes(KqFmt.k4, WEIGHTS) + kq_disk_bytes(KqFmt.q8, WEIGHTS) + kq_disk_bytes(KqFmt.k6, WEIGHTS), 1u)
    put_file(source, disk)
    let more = path_join(dir_, "more.gguf")
    var inscope halves <- random_bytes(512l + WEIGHTS * 2l, 9u)
    for (i in range64(WEIGHTS)) {
        halves[513l + i * 2l] = uint8((uint(halves[513l + i * 2l]) & 129u) | 62u)     // finite, and near 1
    }
    put_file(more, halves)
    planes_refused(t)
    var inscope f <- open_planes(source, more)
    var inscope k <- make_kit()
    let device = empty(k.err)
    if (device) {
        parts_on_device(t, k, f)
        brought_on_device(t, k, source, more)
    }
    t |> equal(image_path(source, KIND), image)
    t |> equal(image_path(path_join(dir_, "a-00002-of-00003.gguf"), KIND), path_join(dir_, "a-00001-of-00003.made-metal.dlim"), "one image whichever part a split model is opened by")
    var beside := KIND
    beside.beside = path_join(dir_, "mtp-made.gguf")
    t |> equal(image_path(source, beside), path_join(dir_, "made.up.made-metal-mtp-made.dlim"), "one name a file beside")
    var inscope head <- random_bytes(3000l, 5u)
    put_file(beside.beside, head)
    t |> equal(bake_image(f, source, beside), "")
    t |> success(image_stands(f, source, beside))
    head[1000] = uint8(uint(head[1000]) ^ 1u)
    put_file(beside.beside, head)
    t |> success(!image_stands(f, source, beside), "another file of that name is beside it now")
    t |> success(needs_image(f))
    t |> success(!image_stands(f, source, KIND), "nothing baked yet")
    t |> success(!empty(serve_image(f, source, KIND)), "and nothing served from it")
    t |> equal(bake_image(f, source, KIND), "")
    t |> success(image_stands(f, source, KIND))
    t |> success(!image_stands(f, source, ImageKind(family = "made", home = "metal", version = 2ul)), "planes taken in another order")
    var inscope later <- lay_image(f)
    later.version++
    t |> success(!layout_stands(later, source, KIND), "planes laid out as a later build has them")
    var inscope old := f.planes
    var inscope room, blocks : array<uint8>
    let made = plane_blocks(f, f.planes[5], room)
    blocks |> resize(kq_disk_bytes(KqFmt.q8, WEIGHTS))
    unsafe {
        memcpy(addr(blocks[0]), made, long_length(blocks))
    }
    t |> equal(serve_image(f, source, KIND), "")
    for (p, was in f.planes, old) {
        t |> equal(p.off % 256ul, 0ul)
        if (is_half(p)) {
            wide_plane_stands(t, f, p, halves, int64(was.off))
        } elif (p.wide) {
            var inscope row <- [for (i in range64(512l)); i < WIDE_ROW * 4l ? halves[int64(was.off) + i] : 0u8]
            t |> equal(stored_bytes(p), 512ul)
            same_bytes(t, f, p.off, row, 0l, 512l, "a row of floats, and its zeros")
        } elif (was.floats >= 0) {
            same_bytes(t, f, p.off, blocks, 0l, long_length(blocks), "floats as Q8_0")
        } elif (was.shard == 1) {
            same_bytes(t, f, p.off, halves, int64(was.off), p.values * 4l, "a norm of the second part")
        } elif (p.norm || p.fmt == KqFmt.q8) {
            same_bytes(t, f, p.off, disk, int64(was.off), p.norm ? p.values * 4l : kq_disk_bytes(p.fmt, p.values), "a plane kept as it was")
        } else {
            baked_plane(t, f, p, unsafe(addr<uint8 const?>(disk[int64(was.off)])))
        }
    }
    if (device) {
        planes_on_device(t, k, f)
    }
    other_images(t, source, more, disk)
    rmdir_rec(dir_)
    if (!device) {
        t |> skip("the file's half held; {k.err}")
    }
}
