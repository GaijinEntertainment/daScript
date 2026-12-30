options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options _metal_manual_dispatch = true   // a driver's own buffers: no `g_pso_*` slot here

module dasllama_metal_memory shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_metal_common   // metal_buffer_from
require dasllama/dasllama_metal_mul public
require dasllama/dasllama_weight_file public
require daslib/linq
require math

//! A Metal driver's memory: a mapped file as weight planes, one buffer handed out in lines, what stays wired. Every buffer is
//! the caller's:
//!
//!     why = map_weights(w, dev, file)                 // then norm_at(w, i), plane_at(w, i): places in file.planes
//!     var count = MetalBump()                         // lay the spans out with no buffer: count.top is the bytes it takes
//!     var b = MetalBump(buf = metal_new_buffer(dev, count.top))       // and once more, the same calls, for the spans
//!     wired = wire_buffers(dev, w, arena, scratch)

//! hands out 256-byte lines of one buffer; with no buffer it only counts
struct MetalBump {
    @do_not_delete buf : MetalBuffer?
    at : uint64
    top : uint64
}

def take(var b : MetalBump; bytes : uint64) : MetalSpan {
    var s = MetalSpan(buf = b.buf, off = b.at)
    b.at += bytes + 255ul & ~255ul
    b.top = max(b.top, b.at)
    return s
}

def take_floats(var b : MetalBump; rows, n : int64) : MetalSpan => take(b, uint64(rows) * uint64(n) * 4ul)

//! rows a multiply reads, in the forms its plan may name; `grouped`: a decode step's too
def take_rows(var b : MetalBump; rows, n : int64; grouped : bool) : MulX {
    var f32 = take_floats(b, rows, n)
    var half = take(b, uint64(rows) * uint64(n) * 2ul)
    return MulX(f32 = f32, half = half) if (!grouped)
    var tab = take(b, uint64(rows) * uint64(n) * 2ul)
    return MulX(f32 = f32, half = half, grouped = tab, sums = take_floats(b, 1l, n))
}

//! a span's bytes on the CPU side of the one memory
def host_at(s : MetalSpan) : float? {
    unsafe {
        return reinterpret<float?>(reinterpret<uint8?>(metal_buffer_contents(s.buf)) + int64(s.off))
    }
}

//! the formats a file's weights are stored in
def formats_of(f : WeightFile) : array<KqFmt> => <- [for (x in metal_formats()); x; where any(f.planes) $(p) => !p.norm && !p.wide && p.fmt == x]

//! "" = there are kernels for every plane the file multiplies by: its format, its size, and no scale beside it. Of a codebook only the scale
//! is looked at: whoever walks it answers for its format
def refuse_planes(f : WeightFile) : string {
    for (p in f.planes) {
        continue if (p.norm || p.wide || (p.book && p.scale == 1.0))
        return "no Metal kernels multiply {format_name(p.fmt)} weights" if (!metal_serves(p.fmt))
        return "no Metal kernel multiplies {format_name(p.fmt)} weights by a scale of their own" if (p.scale != 1.0)
        return "no Metal kernel multiplies {p.values / p.n} rows of {p.n} weights" if (!metal_takes(p.values / p.n, p.n))
    }
    return ""
}

//! a file's planes as the kernels bind them, over its mapped pages: the file outlives them. A second file's planes go behind the first's
struct MetalWeights {
    @do_not_delete bufs : array<MetalBuffer?>
    planes : array<MetalPlane>      //!< `WeightFile.planes`, each; a norm's is its `w` alone
    bytes : uint64                  //!< of the buffers: what the weights keep of the GPU's memory
}

def finalize(var w : MetalWeights) {
    for (b in w.bufs) {
        metal_release(b)
    }
    w.bufs |> clear()
    delete w.planes
}

let private PAGE = 16384ul

def private end_of(p : FilePlane) : uint64 =>
    p.scales > 0ul ? p.scales + uint64(metal_plane_bytes(p.fmt, p.values, p.book).scales) : p.off + stored_bytes(p)

//! the pages of each shard its planes lie in, from the first to the last: what a file holds around them nobody reads. Of a made one, all of it
def private pages_of(f : WeightFile) : array<tuple<first : uint64; end : uint64>> {
    var pages <- [for (s in f.shards); (first = s.bytes - 1ul, end = s.bytes)]
    var inscope ends <- [for (_ in f.shards); 0ul]
    for (p in f.planes) {
        pages[p.shard].first = min(pages[p.shard].first, p.off)
        ends[p.shard] = max(ends[p.shard], end_of(p))
    }
    for (at, end, s in pages, ends, f.shards) {
        if (s.made) {
            at = (first = 0ul, end = s.bytes)
            continue
        }
        at.first = at.first / PAGE * PAGE
        at.end = ((end > 0ul ? end : at.end) + PAGE - 1ul) / PAGE * PAGE
    }
    return <- pages
}

//! "" = every plane of `f` is one of `w`, behind those it had
def map_weights(var w : MetalWeights; dev : MetalDevice?; f : WeightFile) : string {
    let used <- pages_of(f)
    let had = length(w.bufs)
    w.bufs |> reserve(had + length(f.shards))
    for (s, at in f.shards, used) {
        let bytes = at.end - at.first
        return "a weight file of {int64(s.bytes)} bytes is past this GPU's largest buffer" if (bytes > metal_max_buffer_length(dev))
        var buf : MetalBuffer?
        unsafe {
            var pages = reinterpret<uint8?>(s.base) + int64(at.first)
            buf = s.made ? metal_buffer_from(dev, bytes, s.base) : metal_new_buffer_no_copy_untracked(dev, pages, bytes)    // a made shard starts on no page: copied
        }
        return "the GPU cannot map the weight file" if (buf == null)
        w.bufs |> push(buf)
        w.bytes += bytes
    }
    w.planes |> reserve(length(w.planes) + length(f.planes))
    for (p in f.planes) {
        let from = used[p.shard].first
        var at = MetalSpan(buf = w.bufs[had + p.shard], off = p.off - from)
        var scales = MetalSpan(buf = w.bufs[had + p.shard], off = p.scales > 0ul ? p.scales - from : 0ul)
        if (p.norm) {
            w.planes |> push(MetalPlane(w = at))
        } elif (p.book) {
            w.planes |> push(MetalPlane(fmt = p.fmt, w = at + 0ul, strips = p.scales > 0ul ? scales + 0ul : at + 0ul))      // a block of its own has its scale in it
        } elif (p.wide) {
            w.planes |> push(metal_half_plane(at))
        } else {
            w.planes |> push(metal_plane(p.fmt, at, scales, p.values))
        }
    }
    return ""
}

def norm_at(var w : MetalWeights; i : int) : MetalSpan => w.planes[i].w     // nolint:LINT014 - a const one's buffer is const, and a span's is not
def plane_at(var w : MetalWeights; i : int) : MetalPlane => w.planes[i]     // nolint:LINT014 - a const one's buffer is const, and a plane's is not

//! the weights and a driver's two buffers held in memory while the set stands; null = this OS has no such thing
def wire_buffers(dev : MetalDevice?; var w : MetalWeights; var arena, scratch : MetalBuffer?) : MetalResidencySet? {
    var wired = metal_new_residency_set(dev)
    return null if (wired == null)
    for (b in w.bufs) {
        metal_residency_set_add_buffer(wired, b)
    }
    metal_residency_set_add_buffer(wired, arena)
    metal_residency_set_add_buffer(wired, scratch)
    metal_residency_set_commit(wired)
    metal_residency_set_request(wired)
    return wired
}
