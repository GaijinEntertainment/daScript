options gen2
options _dasllama_internal = true

module _discrete_image_cells shared public

require dastest/testing_boost public
require _compares public   // mismatch_exact
require _mul_planes
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_gpu_planes public
require dasllama/dasllama_kqformat
require daslib/fio

// The image a file is served from on a discrete card's home, over a made-up file: a norm row between weight planes of four formats,
// two of one, one with a scale of its own, and one after them all; the last three planes can be left out.

let private N = 1024l
let private FORMATS <- [KqFmt.k4, KqFmt.q8, KqFmt.k4, KqFmt.iq3s, KqFmt.nv4]
let private ROWS <- [64l, 32l, 16l, 48l, 32l]
let private NORM_AFTER = 1
let private APART = 4l          // the last two weight planes and a norm of theirs can be left out of a load

def put_made(path : string; var f : WeightFile) {
    var inscope bytes : array<uint8>
    for (fmt, d, i in FORMATS, ROWS, count()) {
        var inscope one <- random_blocks(fmt, d, N, uint(i) + 7u)
        f.planes |> push(FilePlane(fmt = fmt, values = d * N, n = N, off = uint64(long_length(bytes)), scale = fmt == KqFmt.nv4 ? 0.25 : 1.0))
        bytes |> push_from(one.disk)
        if (i == NORM_AFTER || i == length(FORMATS) - 1) {
            f.planes |> push(FilePlane(norm = true, values = 100l, n = 100l, off = uint64(long_length(bytes))))
            bytes |> push_from([for (b in range(400)); uint8(mix(uint(b + i)) & 255u)])
        }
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

//! A made-up file baked and served as `kind`: every plane where the layout says. `on_card` sees the served file and the bytes of each
//! plane: its quants, then its scales; a norm's floats, then nothing. Then once more with the planes that can be left out taken off it
def discrete_image_round(t : T?; kind : ImageKind; on_card : block<(f : WeightFile; want : array<array<uint8>>) : void>) {
    var err = ""
    let dir_ = create_temp_directory("{kind.home}_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.gguf")
    var inscope f = WeightFile()
    put_made(source, f)
    f.apart = APART
    t |> success(!dev_image_stands(f, source, kind), "nothing baked yet")
    t |> success(!empty(serve_dev_image(f, source, kind)), "and nothing served from it")
    var inscope want : array<array<uint8>>
    want |> reserve(2 * length(f.planes))
    for (p in f.planes) {
        var inscope quants, scales : array<uint8>
        var inscope disk <- bytes_at(f, p.off, p.norm ? p.values * 4l : kq_disk_bytes(p.fmt, p.values))
        if (p.norm) {
            quants := disk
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
        if (!p.norm) {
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
