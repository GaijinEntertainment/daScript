options gen2
options _dasllama_internal = true

module _cpu_image_cells shared public

require dastest/testing_boost public
require _cpu_planes
require _discrete_image_cells   // the made-up file
require _mul_planes   // bytes_of
require dasllama/dasllama_cpu_weight_image public
require dasllama/dasllama_gguf   // kq_disk_bytes
require daslib/fio
require daslib/math_bits   // float_bits_to_uint
require strings

def private refused(t : T?) {
    for (p, want in [FilePlane(fmt = KqFmt.mx4, values = 65536l, n = 1024l), FilePlane(fmt = KqFmt.k4, values = 576l * 64l, n = 576l),
            FilePlane(fmt = KqFmt.q8, values = 40l * 64l, n = 40l)], ["mx4 weights are not served", "rows of 576 values by k4", "whole 32s"]) {
        var inscope f = WeightFile()
        f.planes |> push(p)
        t |> success(find(refuse_cpu_planes(f), want) >= 0, "'{refuse_cpu_planes(f)}', '{want}' expected")
    }
}

def private float_at(bytes : array<uint8>; i : int64) : float {
    unsafe {
        return *addr<float const?>(bytes[i * 4l])
    }
}

//! every plane of the served file, against the file's tensors baked one by one
def private planes_served(t : T?; box : CpuBox; served, file : WeightFile) {
    for (p, i in file.planes, count()) {
        var inscope room, disk : array<uint8>
        disk |> resize(p.norm ? p.values * 4l : kq_disk_bytes(p.fmt, p.values))
        unsafe {
            memcpy(addr(disk[0]), plane_blocks(file, p, room), long_length(disk))
        }
        let at = served.planes[i]
        t |> equal(at.off % 256ul, 0ul)
        if (p.norm) {
            var inscope floats <- bytes_at(served, at.off, p.values * 4l)
            same(t, floats, disk, "the norm at {at.off}")
            t |> equal(unsafe(f32_at(served, i)[3]), float_at(floats, 3l))
        } else {
            var inscope @exact_size quants : array<uint8>
            var inscope @exact_size scales : array<uint8>
            bake_cpu_plane(box, p.fmt, unsafe(addr<uint8 const?>(disk[0])), p.values / p.n, p.n, quants, scales)
            var inscope q <- bytes_at(served, at.off, long_length(quants))
            var inscope s <- bytes_at(served, at.scales, long_length(scales))
            same(t, q, quants, "plane {i}, {p.fmt}")
            if (p.floats < 0 || box.halves) {       // whole floats keep more of a scale than the blocks' halves do
                same(t, s, scales, "plane {i}'s scales")
            }
            let w = cpu_plane_at(box, served, i)
            t |> equal([w.d, w.n], [p.values / p.n, p.n])
            t |> success(w.fmt == p.fmt && w.scale == p.scale, "plane {i}: {w.fmt}, times {w.scale}")
            t |> equal(unsafe(w.quants[77]), quants[77], "the plane's own place")
            t |> equal(unsafe(w.scales[5]), s[5], "and its scales'")
        }
    }
}

//! the made-up file at `path` in three parts: its last plane is taken from a second map of it, and a plane of floats is a file of its own
def private put_parts(path : string; var f : WeightFile) {
    put_made(path, f)
    var size = 0ul
    var again = unsafe(fmap_open(path, unsafe(addr(size))))
    f.shards |> push(MappedShard(base = again, bytes = size))
    f.planes[length(f.planes) - 1].shard = 1
    var inscope halves : array<uint8>
    halves |> reserve(2l * 32l * 256l)
    for (v in make_rows(32l, 256l, 9u)) {
        let bits = float_bits_to_uint(v) >> 16u
        halves |> push(uint8(bits & 255u))
        halves |> push(uint8(bits >> 8u))
    }
    f.shards |> push(map_made("{path}.floats", halves))
    f.planes |> push(FilePlane(fmt = KqFmt.q8, floats = GGML_TYPE_BF16, values = 32l * 256l, n = 256l, shard = 2))
}

//! a plane and a norm an image makes whole, more of the plane than is read at once, served as planes the file has whole are; and one that stays in
//! floats, served as the file has it
def cpu_image_made_whole(t : T?) {
    let rows = 1000l
    let n = 4304l
    let d = wide_of(rows)
    let wide = wide_of(n)
    t |> success(d * wide > FLOATS_AT_ONCE, "more than is read at once")
    var inscope made <- rows_made_whole(rows, n, d, wide)
    var whole & = made.whole
    with_cpu_box() $(box) {
        let source = path_join(test_temp_dir(), "narrow.gguf")
        let kind = cpu_image_kind("narrow", 1ul)
        var inscope f = WeightFile()
        f.shards |> push(map_made(source, bytes_of(made.file)))
        f.planes <- [FilePlane(floats = GGML_TYPE_F32, values = rows * n, n = n, wide = true), FilePlane(norm = true, values = n, n = n, wide = true),
            FilePlane(floats = GGML_TYPE_F32, values = rows * n, n = n, wide = true, exact = true)]
        t |> equal(refuse_cpu_planes(f), "")
        t |> equal(bake_cpu_image(box, f, source, kind), "")
        t |> equal(serve_cpu_image(box, f, source, kind), "")
        var inscope @exact_size quants : array<uint8>
        var inscope @exact_size scales : array<uint8>
        bake_cpu_floats(box, d, wide, d * wide, quants, scales) $(at, _count) => unsafe(addr<float const?>(whole[at]))
        let w = cpu_plane_at(box, f, 0)
        t |> equal([w.d, w.n], [d, wide])
        var inscope q <- bytes_at(f, f.planes[0].off, long_length(quants))
        var inscope s <- bytes_at(f, f.planes[0].scales, long_length(scales))
        same(t, q, quants, "the quants")
        same(t, s, scales, "their scales")
        t |> equal(f.planes[1].values, wide)
        var inscope exact <- f32_values(f, 2)
        same(t, exact, made.file, "weights that stay whole floats, no zeros beside them")
        var inscope norm <- f32_values(f, 1)
        whole |> resize(wide)
        same(t, norm, whole, "the norm, zeros behind it")
    }
}

def cpu_image_round(t : T?) {
    refused(t)
    with_cpu_box() $(box) {
        image_of(t, box)
    }
}

def private image_of(t : T?; box : CpuBox) {
    let dir_ = test_temp_dir()
    let source = path_join(dir_, "made.gguf")
    let kind = cpu_image_kind("made", 1ul)
    t |> success(starts_with(kind.home, "cpu-"), kind.home)
    var inscope file = WeightFile()
    put_parts(path_join(dir_, "kept.gguf"), file)
    t |> equal(refuse_cpu_planes(file), "")
    var inscope f = WeightFile()
    put_parts(source, f)
    t |> success(!cpu_image_stands(box, f, source, kind), "nothing baked yet")
    t |> success(!empty(serve_cpu_image(box, f, source, kind)), "and nothing served from it")
    t |> equal(bake_cpu_image(box, f, source, kind), "")
    t |> success(cpu_image_stands(box, f, source, kind))
    var other = box
    other.mr[int(KqFmt.k4)] *= 2l
    t |> success(!cpu_image_stands(other, f, source, kind), "nor one for kernels that read another order")
    t |> equal(serve_cpu_image(box, f, source, kind), "")
    planes_served(t, box, f, file)
}
