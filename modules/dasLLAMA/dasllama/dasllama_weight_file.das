options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_weight_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/fio

//! A GGUF mapped, its tensors taken by name and shape: what a model family's file reader is made of. No device, no model:
//!
//!     why = read_gguf(weights, path) $(var r, head) {             // head: the bytes gguf_int and its kind read
//!         let q = plane(weights, r, "blk.0.attn_q.weight", d, n)  // a place in `weights.planes`; r.why is the first refusal
//!         refuse_leftovers(r) $(name) => false                    // a tensor nobody took, unless this says to leave it
//!     }

//! a tensor's bytes in what is mapped: the file's own, or an image baked from it
struct FilePlane {
    norm : bool                 //!< f32 values; false = weights of format `fmt`
    fmt : KqFmt
    values : int64
    n : int64                   //!< ... of a row
    shard : int
    off : uint64
    scales : uint64             //!< an image alone keeps them apart
}

struct MappedShard {
    @do_not_delete base : void?
    bytes : uint64
}

struct WeightFile {
    shards : array<MappedShard>
    planes : array<FilePlane>
}

def unmap(var f : WeightFile) {
    for (s in f.shards) {
        unsafe(fmap_close(s.base, s.bytes))
    }
    f.shards |> clear()
}

def finalize(var f : WeightFile) {
    unmap(f)
    delete f.shards
    delete f.planes
}

def file_bytes(f : WeightFile) : uint64 {
    var n = 0ul
    for (s in f.shards) {
        n += s.bytes
    }
    return n
}

struct PlaneReader {
    meta : GGUFMeta
    taken : table<string>
    why : string
}

def refuse(var r : PlaneReader; why : string) {
    r.why = empty(r.why) ? why : r.why
}

//! tensor `t` lies whole in the shard it is mapped from; the counts are the file's own and may be anything
def private lies_in_shard(f : WeightFile; m : GGUFMeta; t : GGUFTensorInfo) : bool {
    let all = int64(f.shards[t.shard].bytes)
    var values = 1l
    for (d in t.dims) {
        return false if (d < 1l || d > all * 8l / values)     // no format stores a value in under a bit
        values *= d
    }
    let off = m.shard_data_off[t.shard] + t.offset
    return t.offset >= 0l && off >= 0l && off <= all && ggml_type_bytes(t.ggml_type, values) <= all - off
}

//! tensor `name`, `d` rows of `n` values, as the next of `f.planes`; its place there
def plane(var f : WeightFile; var r : PlaneReader; name : string; d, n : int64; norm : bool = false) : int {
    let i = gguf_find_tensor(r.meta, name)
    if (i < 0) {
        refuse(r, "the file has no {name}")
        return 0
    }
    r.taken |> insert(name)
    let t & = unsafe(r.meta.tensors[i])
    var fmt : KqFmt
    if (t.n_elem != d * n || t.dims[0] != n) {
        refuse(r, "{name} is not {n} by {d}")
    } elif (norm ? t.ggml_type != GGML_TYPE_F32 : !kq_fmt_of_disk(t.ggml_type, fmt)) {
        refuse(r, "{name} is stored as {ggml_type_name(t.ggml_type)}, and this family reads {norm ? "F32" : "quantized weights"} there")
    } elif (!lies_in_shard(f, r.meta, t)) {
        refuse(r, "the file is cut short: {name} runs past its end")
    }
    f.planes |> push(FilePlane(norm = norm, fmt = fmt, values = d * n, n = n, shard = t.shard, off = uint64(r.meta.shard_data_off[t.shard] + t.offset)))
    return length(f.planes) - 1
}

//! refuses a file with a tensor no `plane` took and `leave` does not name
def refuse_leftovers(var r : PlaneReader; leave : block<(name : string) : bool>) {
    for (t in r.meta.tensors) {
        break if (!empty(r.why))
        if (!key_exists(r.taken, t.name) && !invoke(leave, t.name)) {
            refuse(r, "the file has a tensor this family does not run: {t.name}")
        }
    }
}

//! the values of an F32 plane, where they are mapped
def f32_values(f : WeightFile; plane : int) : array<float> {
    let p = f.planes[plane]
    var out : array<float>
    out |> resize(p.values)
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off), p.values * 4l)
    }
    return <- out
}

//! the file at `path`, every shard of it, mapped into `f` and handed to `body`; "" = `body` refused nothing
def read_gguf(var f : WeightFile; path : string; body : block<(var r : PlaneReader; head : array<uint8>) : void>) : string {
    let paths <- gguf_shard_paths(path)
    var inscope bases : array<void?>
    var inscope sizes : array<int64>
    f.shards |> reserve(length(paths))
    bases |> reserve(length(paths))
    sizes |> reserve(length(paths))
    for (p in paths) {
        var bytes = 0ul
        var base = unsafe(fmap_open(p, unsafe(addr(bytes))))
        return "cannot map {p}" if (base == null)
        f.shards |> push(MappedShard(base = base, bytes = bytes))
        bases |> push(base)
        sizes |> push(int64(bytes))
    }
    var inscope r = PlaneReader(meta <- parse_gguf_meta_shards(bases, sizes))
    unsafe {
        invoke(body, r, temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>))
    }
    return clone_string(r.why)
}
