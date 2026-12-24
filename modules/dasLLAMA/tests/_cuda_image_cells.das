options gen2
options _dasllama_internal = true

module _cuda_image_cells shared public

require dastest/testing_boost public
require _mul_planes
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_kqformat
require daslib/fio

// The image a file is served from on CUDA, over a made-up file: a norm row between weight planes of four formats, two of one, one
// with a scale of its own.

let private KIND = ImageKind(family = "made", home = "cuda", version = 1ul)
let private N = 1024l
let private FORMATS <- [KqFmt.k4, KqFmt.q8, KqFmt.k4, KqFmt.iq3s, KqFmt.nv4]
let private ROWS <- [64l, 32l, 16l, 48l, 32l]
let private NORM_AFTER = 1

def private put_made(path : string; var f : WeightFile) {
    var inscope bytes : array<uint8>
    for (fmt, d, i in FORMATS, ROWS, count()) {
        var inscope one <- random_blocks(fmt, d, N, uint(i) + 7u)
        f.planes |> push(FilePlane(fmt = fmt, values = d * N, n = N, off = uint64(long_length(bytes)), scale = fmt == KqFmt.nv4 ? 0.25 : 1.0))
        bytes |> push_from(one.disk)
        if (i == NORM_AFTER) {
            f.planes |> push(FilePlane(norm = true, values = 100l, n = 100l, off = uint64(long_length(bytes))))
            bytes |> push_from([for (b in range(400)); uint8(mix(uint(b)) & 255u)])
        }
    }
    fopen(path, "wb") $(file) {
        fwrite(file, bytes)
    }
    var size = 0ul
    var base = unsafe(fmap_open(path, unsafe(addr(size))))
    f.shards |> push(MappedShard(base = base, bytes = size))
}

def private bytes_at(f : WeightFile; off : uint64; n : int64) : array<uint8> {
    var out : array<uint8>
    out |> resize(n)
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint8 const?>(f.shards[0].base) + int64(off), n)
    }
    return <- out
}

def private off_by(have, want : array<uint8>) : int64 {
    var n = long_length(have) == long_length(want) ? 0l : 1l
    for (h, w in have, want) {
        n += h == w ? 0l : 1l
    }
    return n
}

def cuda_image_round(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("cuda_image", err)
    t |> equal(err, "")
    let source = path_join(dir_, "made.gguf")
    var inscope f = WeightFile()
    put_made(source, f)
    t |> success(!cud_image_stands(f, source, KIND), "nothing baked yet")
    t |> success(!empty(serve_cud_image(f, source, KIND)), "and nothing served from it")
    var inscope want : array<array<uint8>>      // a plane's quants, then its scales; a norm's floats, then nothing
    want |> reserve(2 * length(f.planes))
    for (p in f.planes) {
        var inscope quants, scales : array<uint8>
        var inscope disk <- bytes_at(f, p.off, p.norm ? p.values * 4l : kq_disk_bytes(p.fmt, p.values))
        if (p.norm) {
            quants := disk
        } else {
            bake_cud_plane(p.fmt, unsafe(addr<uint8 const?>(disk[0])), p.values / p.n, p.n, quants, scales, p.scale)
        }
        want |> emplace(quants)
        want |> emplace(scales)
    }
    t |> equal(bake_cud_image(f, source, KIND), "")
    t |> success(cud_image_stands(f, source, KIND))
    t |> equal(serve_cud_image(f, source, KIND), "")
    for (p, i in f.planes, count()) {
        var inscope quants <- bytes_at(f, p.off, long_length(want[i * 2]))
        t |> equal(off_by(quants, want[i * 2]), 0l, "plane {i} at {p.off}")
        if (!p.norm) {
            var inscope scales <- bytes_at(f, p.scales, long_length(want[i * 2 + 1]))
            t |> equal(off_by(scales, want[i * 2 + 1]), 0l, "plane {i}'s scales at {p.scales}")
        }
    }
    if (cud_init()) {
        planes_on_card(t, f, want)
    }
    rmdir_rec(dir_)
}

//! the card holds at every plane's address what the image holds
def private planes_on_card(t : T?; f : WeightFile; want : array<array<uint8>>) {
    let card = cuda_mem_alloc(cud_image_bytes(f))
    t |> success(card != 0ul && land_cud_image(f, card, g_cud.stream))
    return if (card == 0ul)
    for (p, i in f.planes, count()) {
        let w = cud_plane_at(f, card, i)
        var inscope quants <- buf_download(p.norm ? cud_norm_at(f, card, i) : w.quants, length(want[i * 2]), type<uint8>)
        t |> equal(off_by(quants, want[i * 2]), 0l, "plane {i} on the card")
        if (!p.norm) {
            t |> equal(w.d * w.n, p.values)
            var inscope scales <- buf_download(w.scales, length(want[i * 2 + 1]), type<uint8>)
            t |> equal(off_by(scales, want[i * 2 + 1]), 0l, "plane {i}'s scales on the card")
        }
    }
    cuda_mem_free(card)
}
