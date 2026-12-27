options gen2
options _dasllama_internal = true

module _discrete_image_cells shared public

require dastest/testing_boost public
require _compares public   // mismatch_exact
require _gguf_writer   // half_bytes
require _mul_planes
require dasllama/dasllama_convert   // kq_transcode_units
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_gpu_planes public
require dasllama/dasllama_kqformat
require daslib/fio

// The image a file is served from on a discrete card's home, over a made-up file: a norm row between weight planes of four formats,
// two of one, one with a scale of its own, and one after them all; two codebooks behind the first norm; behind them all, in a card's
// file, floats: a plane of whole rows, and one and a row that are no whole 64s. From the last two weight planes on all can be left out.

let private N = 1024l
let private FORMATS <- [KqFmt.k4, KqFmt.q8, KqFmt.k4, KqFmt.iq3s, KqFmt.nv4]
let private ROWS <- [64l, 32l, 16l, 48l, 32l]
let private NORM_AFTER = 1
let private BOOKS <- [KqFmt.k4, KqFmt.q8]
let private APART = 6l          // the last two weight planes, a norm of theirs and what is behind them can be left out of a load
let private WIDE_ROWS = 90l
let private WIDE_ROW = 100l

//! whether a plane has scales apart from its quants: a norm has none, and a Q8_0 codebook's lie in its blocks
def has_scales(p : FilePlane) : bool => !p.norm && !(p.book && p.fmt == KqFmt.q8)

//! value `col` of row `row` of the floats, zeros past them: whole in half floats too
def private wide_value(row, col : int64) : float => row < WIDE_ROWS && col < WIDE_ROW ? float((row * 37l + col * 11l) % 255l - 127l) / 64.0 : 0.0

//! rows of `n` floats as the card is to have them, by way of Q8_0's blocks
def private floats_as_baked(floats : array<uint8>; n : int64; var quants, scales : array<uint8>) {
    let values = long_length(floats) / 4l
    with_plane(floats, FilePlane(floats = GGML_TYPE_F32, values = values, n = n)) $(f) {
        var inscope room : array<uint8>
        bake_dev_plane(KqFmt.q8, plane_blocks(f, f.planes[0], room), values / n, n, quants, scales)
    }
}

def private put_floats(var f : WeightFile; var bytes : array<uint8>) {
    f.planes |> push(FilePlane(floats = GGML_TYPE_F32, values = 48l * 128l, n = 128l, off = uint64(long_length(bytes))))
    bytes |> push_from(bytes_of(make_rows(48l, 128l, 21u)))
    f.planes |> push(FilePlane(floats = GGML_TYPE_F16, values = WIDE_ROWS * WIDE_ROW, n = WIDE_ROW, off = uint64(long_length(bytes)), wide = true))
    bytes |> push_from(half_bytes([for (i in range64(WIDE_ROWS * WIDE_ROW)); wide_value(i / WIDE_ROW, i % WIDE_ROW)], false))
    f.planes |> push(FilePlane(norm = true, values = WIDE_ROW, n = WIDE_ROW, off = uint64(long_length(bytes)), wide = true))
    bytes |> push_from(bytes_of([for (i in range64(WIDE_ROW)); wide_value(1l, i)]))
}

def put_made(path : string; var f : WeightFile; floats : bool = false) {
    var inscope bytes : array<uint8>
    f.planes |> reserve(length(FORMATS) + length(BOOKS) + 5)
    for (fmt, d, i in FORMATS, ROWS, count()) {
        var inscope one <- random_blocks(fmt, d, N, uint(i) + 7u)
        f.planes |> push(FilePlane(fmt = fmt, values = d * N, n = N, off = uint64(long_length(bytes)), scale = fmt == KqFmt.nv4 ? 0.25 : 1.0))
        bytes |> push_from(one.disk)
        if (i == NORM_AFTER || i == length(FORMATS) - 1) {
            f.planes |> push(FilePlane(norm = true, values = 100l, n = 100l, off = uint64(long_length(bytes))))
            bytes |> push_from([for (b in range(400)); uint8(mix(uint(b + i)) & 255u)])
        }
        if (i == NORM_AFTER) {
            for (book in BOOKS) {
                var inscope table_ <- random_blocks(book, 48l, 256l, uint(book) + 70u)      // less than any plane beside them
                f.planes |> push(FilePlane(fmt = book, values = 48l * 256l, n = 256l, off = uint64(long_length(bytes)), book = true))
                bytes |> push_from(table_.disk)
            }
        }
    }
    if (floats) {
        put_floats(f, bytes)
    }
    f.shards |> push(map_made(path, bytes))
}

def map_made(path : string; bytes : array<uint8>) : MappedShard {
    fopen(path, "wb") $(file) {
        fwrite(file, bytes)
    }
    var size = 0ul
    var base = unsafe(fmap_open(path, unsafe(addr(size))))
    return MappedShard(base = base, bytes = size)
}

def bytes_at(f : WeightFile; off : uint64; n : int64) : array<uint8> {
    var out : array<uint8>
    out |> resize(n)
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint8 const?>(f.shards[0].base) + int64(off), n)
    }
    return <- out
}

//! a codebook as its reader leaves it: a Q8_0 one's blocks as they lie, else the quants and the scales apart
def private book_as_read(p : FilePlane; disk : array<uint8>) : tuple<quants : array<uint8>; scales : array<uint8>> {
    var quants, scales : array<uint8>
    if (p.fmt == KqFmt.q8) {
        quants := disk
    } else {
        let units = kq_group_elems(p.fmt)
        quants |> resize(p.values / kq_unit(p.fmt) * kq_qsb(p.fmt))
        scales |> resize(kq_sbytes(p.fmt, p.values / kq_unit(p.fmt)))
        kq_transcode_units(p.fmt, unsafe(addr<uint8 const?>(disk[0])), unsafe(addr(quants[0])), unsafe(addr(scales[0])), 0l, p.values / units, kq_disk_bytes(p.fmt, units),
            kq_qsb(p.fmt) * kq_sgroup(p.fmt), kq_sbytes(p.fmt, kq_sgroup(p.fmt)))
    }
    return <- (quants <- quants, scales <- scales)
}

//! A made-up file baked and served as `kind`: every plane where the layout says. `on_card` sees the served file and the bytes of each
//! plane: its quants, then its scales; a norm's floats or a Q8_0 codebook's blocks, then nothing. Then once more with the planes that can be left out taken off it
def discrete_image_round(t : T?; kind : ImageKind; on_card : block<(f : WeightFile; want : array<array<uint8>>) : void>) {
    var err = ""
    let dir_ = create_temp_directory("{kind.home}_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.gguf")
    var inscope f = WeightFile()
    put_made(source, f, true)
    f.apart = APART
    t |> success(!dev_image_stands(f, source, kind), "nothing baked yet")
    t |> success(!empty(serve_dev_image(f, source, kind)), "and nothing served from it")
    var inscope want : array<array<uint8>>
    want |> reserve(2 * length(f.planes))
    for (p in f.planes) {
        var inscope quants, scales : array<uint8>
        var inscope disk <- bytes_at(f, p.off, p.norm || p.floats == GGML_TYPE_F32 ? p.values * 4l : p.wide ? p.values * 2l : kq_disk_bytes(p.fmt, p.values))
        if (p.wide && p.norm) {
            quants |> push_from(bytes_of([for (i in range64(128l)); wide_value(1l, i)]))
        } elif (p.wide) {
            var inscope padded <- bytes_of([for (i in range64(128l * 128l)); wide_value(i / 128l, i % 128l)])
            floats_as_baked(padded, 128l, quants, scales)
        } elif (p.floats >= 0) {
            floats_as_baked(disk, p.n, quants, scales)
        } elif (p.norm) {
            quants := disk
        } elif (p.book) {
            var inscope book <- book_as_read(p, disk)
            quants := book.quants
            scales := book.scales
        } else {
            bake_dev_plane(p.fmt, unsafe(addr<uint8 const?>(disk[0])), p.values / p.n, p.n, quants, scales, p.scale)
        }
        want |> emplace(quants)
        want |> emplace(scales)
    }
    t |> equal(bake_dev_image(f, source, kind), "")
    t |> success(dev_image_stands(f, source, kind))
    var other = kind
    other.slab = kind.slab / 2ul
    t |> success(!dev_image_stands(f, source, other), "an image is not one for smaller buffers")
    t |> equal(serve_dev_image(f, source, kind), "")
    for (p, i in f.planes, count()) {
        var inscope quants <- bytes_at(f, p.off, long_length(want[i * 2]))
        t |> equal(mismatch_exact(quants, want[i * 2]), 0, "plane {i} at {p.off}")
        if (has_scales(p)) {
            var inscope scales <- bytes_at(f, p.scales, long_length(want[i * 2 + 1]))
            t |> equal(mismatch_exact(scales, want[i * 2 + 1]), 0, "plane {i}'s scales at {p.scales}")
        }
    }
    let whole = dev_image_bytes(f, kind.slab)
    var inscope all := f.planes
    f.planes |> resize(APART)
    var inscope lay <- lay_dev_image(f, kind.slab)
    for (p, to, i in f.planes, lay.file.planes, count()) {
        t |> equal([p.off, p.scales], [to.off, to.scales], "plane {i} stands where it stood with the others taken off")
    }
    let left = dev_image_bytes(f, kind.slab)
    t |> success(left < whole, "{left} bytes of card memory for the planes left, {whole} for all")
    f.planes := all
    invoke(on_card, f, want)
    f.planes |> resize(APART)
    invoke(on_card, f, want)
    rmdir_rec(dir_)
}
