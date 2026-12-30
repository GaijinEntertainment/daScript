options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_weight_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat public
require dasllama/dasllama_safetensors
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/fio
require daslib/math_boost
require daslib/rtti   // this_context
require daslib/strings_boost

//! A GGUF mapped, its tensors taken by name and shape: what a model family's file reader is made of. No device, no model:
//!
//!     why = read_gguf(weights, path) $(var r, head) {             // head: the bytes gguf_int and its kind read
//!         let q = plane(weights, r, "blk.0.attn_q.weight", d, n)  // a place in `weights.planes`; r.why is the first refusal
//!         refuse_leftovers(r) $(name) => false                    // a tensor nobody took, unless this says to leave it
//!     }
//!
//! `read_weights` takes a safetensors folder too, its tensors under the names a GGUF of the model has them by. A folder's weights are only
//! ever served from an image: the bake puts their rows in order, and joins what the folder keeps apart

//! a tensor's bytes in what is mapped: the file's own, or an image baked from it
struct FilePlane {
    norm : bool                 //!< f32 values; false = weights of format `fmt`
    fmt : KqFmt
    values : int64
    n : int64                   //!< ... of a row
    shard : int
    off : uint64
    scales : uint64             //!< an image alone keeps them apart
    floats : int = -1           //!< the ggml type the file has these weights in where that is not `fmt`: floats, or for a `wide` plane of a folder MLX's codes; -1 = in `fmt`. Served from an image alone: as Q8_0, on Metal as half floats where `wide`, on the CPU whole where `exact`
    scale : float = 1.0         //!< the tensor's own factor over all of its values; a home that has no place for one refuses the file
    book : bool                 //!< a codebook, whose rows are looked up and never multiplied: an image keeps its scales as the file's reader leaves them
    wide : bool                 //!< an image has its rows, and the values of a row, up to a multiple of `WIDE` with zeros
    exact : bool                //!< weights the CPU's image has as whole floats and with no zeros beside them, for `matmul_batch` off `f32_at`: 8 bits lose too much of them
    tensor : int = -1           //!< of a folder alone: the tensor of `WeightFile.folder` the bake makes these weights from
    after : int = -1            //!< ... and the one whose rows come behind it; what neither has is zeros
}

let WIDE = 64l                  //!< what the kernels over a `wide` plane take whole

def wide_of(n : int64) : int64 => round_up(n, WIDE)

//! whether Metal's image has a plane's weights as half floats, which nothing has to unpack
def is_half(p : FilePlane) : bool => p.wide && !p.norm

//! the values of a row of a plane as an image has it
def stored_row(p : FilePlane) : int64 => p.wide ? wide_of(p.n) : p.n

//! ... and of all of it
def stored_values(p : FilePlane) : int64 => !p.wide ? p.values : p.norm ? p.values / p.n * stored_row(p) : wide_of(p.values / p.n) * stored_row(p)

//! the bytes of a plane as a weight file has it, and of a `wide` one as Metal's image does
def stored_bytes(p : FilePlane) : uint64 =>
    p.norm ? uint64(stored_values(p)) * 4ul : p.wide ? uint64(stored_values(p)) * 2ul : uint64(kq_disk_bytes(p.fmt, p.values))

struct MappedShard {
    @do_not_delete base : void?
    bytes : uint64
    made : bool                 //!< it is one of `WeightFile.made`, no file's
}

struct WeightFile {
    shards : array<MappedShard>
    planes : array<FilePlane>
    apart : int64               //!< the planes from this one on can be left out of a load, and an image for a card with memory of its own has them last; 0 = none
    folder : array<GGUFMeta>    //!< a safetensors folder's tensors, one record of them until its image is mapped in place of it; empty = a GGUF
    made : array<array<uint8>>  //!< bytes that are nowhere in a file so: what its reader made of a folder's config and small tensors, and planes brought together
}

def unmap(var f : WeightFile) {
    for (s in f.shards) {
        if (!s.made) {
            gguf_release_disarm(s.base)
            unsafe(fmap_close(s.base, s.bytes))
        }
    }
    f.shards |> clear()
    for (m in f.folder) {
        m.shard_base |> clear()
    }
    delete f.folder
    delete f.made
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

//! what lies beside the codes of tensor `name` goes with it: a folder's scales and biases, and the activations' own calibration, nobody's to read
def private take_beside(var r : PlaneReader; name : string) {
    for (kind in ["input_scale", "scales", "biases", "block_scale"]) {
        r.taken |> insert("{trim_suffix(name, ".weight")}.{kind}")
    }
}

//! the factor tensor `name` has beside it, 1 = it has none
def private own_scale(f : WeightFile; var r : PlaneReader; name : string; parts : int64) : float {
    let beside = gguf_scale_name(name)
    take_beside(r, name)
    let i = gguf_find_tensor(r.meta, beside)
    return 1.0 if (i < 0 || parts > 0l)         // of the parts, `part_scales` takes them
    r.taken |> insert(beside)
    let t & = unsafe(r.meta.tensors[i])
    if (t.ggml_type != GGML_TYPE_F32 || t.n_elem != 1l || !lies_in_shard(f, r.meta, t)) {
        refuse(r, "{beside} is not one F32 value")
        return 1.0
    }
    var v = 0.0
    unsafe {
        memcpy(addr(v), reinterpret<uint8 const?>(f.shards[t.shard].base) + r.meta.shard_data_off[t.shard] + t.offset, 4)
    }
    return v
}

//! where tensor `name` is among the file's, read from here on; -1 = the file is refused, for it has none, or has it in FP8 and is a GGUF
def private take(var r : PlaneReader; name : string) : int {
    let i = gguf_find_tensor(r.meta, name)
    if (i < 0) {
        refuse(r, "the file has no {name}")
        return i
    }
    if (r.meta.tensors[i].ggml_type == GGML_TYPE_F8_E4M3 && !r.meta.hf_snapshot) {
        refuse(r, "{name} is stored as F8_E4M3, which is read from a folder alone")
        return -1
    }
    r.taken |> insert(name)
    return i
}

//! tensor `i` lies whole where it is mapped from. One a folder has in pieces is those, and they are taken with it
def private take_whole(f : WeightFile; var r : PlaneReader; i : int) : bool {
    var inscope pieces <- gguf_runs_of(r.meta, r.meta.tensors[i].name)
    return lies_in_shard(f, r.meta, r.meta.tensors[i]) if (empty(pieces))
    var whole = true
    for (at in pieces) {
        let t & = unsafe(r.meta.tensors[at])
        r.taken |> insert(t.name)
        take_beside(r, t.name)
        whole &&= lies_in_shard(f, r.meta, t)
    }
    return whole
}

//! tensor `name`, `d` rows of `n` values, as the next of `f.planes`; its place there. `parts` = its rows are of so many equal parts, which
//! may have a scale each, and it has none of its own
def plane(var f : WeightFile; var r : PlaneReader; name : string; d, n : int64; norm : bool = false; parts : int64 = 0l) : int {
    let i = take(r, name)
    return 0 if (i < 0)
    let whole = take_whole(f, r, i)
    let t & = unsafe(r.meta.tensors[i])
    let codes = r.meta.hf_snapshot && (t.ggml_type == GGML_TYPE_FP4_CODES || t.ggml_type == GGML_TYPE_A4G32_CODES)
    var fmt = gguf_kq_fmt_of_type(t.ggml_type)
    let floats = !norm && ggml_float_type(t.ggml_type)
    let coded = codes || (kq_fmt_of_disk(t.ggml_type, fmt) && (r.meta.hf_snapshot || !kq_mlx_affine(fmt)))
    if (t.n_elem != d * n || t.dims[0] != n) {
        refuse(r, "{name} is not {n} by {d}")
    } elif (parts > 1l && t.dims[length(t.dims) - 1] != parts) {
        refuse(r, "{name} is not of {parts} parts")
    } elif (norm ? t.ggml_type != GGML_TYPE_F32 : !floats && !coded) {
        refuse(r, "{name} is stored as {ggml_type_name(t.ggml_type)}, and this family reads {norm ? "F32" : "quantized weights"} there")
    } elif (floats && n % 32l != 0l) {
        refuse(r, "{name} is floats in rows of {n}, and Q8_0, which they are served as, takes a multiple of 32")
    } elif (!whole) {
        refuse(r, "the file is cut short: {name} runs past its end")
    } elif (key_exists(r.meta.permutes, name) && (norm || codes)) {
        refuse(r, "{name} is stored as {ggml_type_name(t.ggml_type)}, and its heads are in an order that cannot be changed in that format")
    }
    f.planes |> push(FilePlane(norm = norm, fmt = fmt, values = d * n, n = n, shard = t.shard, off = uint64(r.meta.shard_data_off[t.shard] + t.offset),
        floats = floats ? t.ggml_type : -1, scale = norm ? 1.0 : own_scale(f, r, name, parts), tensor = r.meta.hf_snapshot && !norm ? i : -1))
    if (!norm && f.planes[length(f.planes) - 1].scale != 1.0 && fmt != KqFmt.nv4) {
        refuse(r, "{name} has a scale of its own, and only NVFP4 weights are multiplied by one")
    }
    return length(f.planes) - 1
}

//! the scales of the `parts` parts of tensor `name`, plane `weights_plane`, as the next of `f.planes`: a row of F32 values. -1 = it has none
def part_scales(var f : WeightFile; var r : PlaneReader; weights_plane : int; name : string; parts : int64) : int {
    let beside = gguf_scale_name(name)
    return -1 if (gguf_find_tensor(r.meta, beside) < 0)
    let fmt = f.planes[weights_plane].fmt
    if (fmt != KqFmt.nv4) {
        refuse(r, "{name}, in {fmt}, has scales of its own, and only NVFP4 weights are multiplied by them")
    }
    return plane(f, r, beside, 1l, parts, true)
}

//! a folder's planes `first` and `later`, the last taken, as the one plane `first`: their rows, then zeros up to `values`
def join_rows(var f : WeightFile; first, later : int; values : int64) {
    f.planes[first].after = f.planes[later].tensor
    f.planes[first].values = values
    f.planes |> resize(later)
}

//! `bytes` as the last of the shards
def private add_made(var f : WeightFile; var bytes : array<uint8>) {
    f.shards |> push(MappedShard(base = unsafe(addr<void?>(bytes[0])), bytes = uint64(long_length(bytes)), made = true))
    f.made |> emplace(bytes)
}

//! A GGUF's planes `a` and `b`, copied side by side into memory of their own, `a`'s rows first, and zeros behind them up to `values`: for kernels
//! that read both off one address. A model in several files may be cut between them, or right behind
def bring_together(var f : WeightFile; a, b : int; values : int64) {
    let first = disk_bytes(f.planes[a], f.planes[a].values)
    let later = disk_bytes(f.planes[b], f.planes[b].values)
    var inscope @exact_size both : array<uint8>
    let bytes = int64(max(first + later, disk_bytes(f.planes[a], values)))
    both |> reserve(bytes)
    both |> resize(bytes)
    for (i, at, n in [a, b], [0ul, first], [first, later]) {
        var p & = unsafe(f.planes[i])
        unsafe {
            memcpy(addr(both[at]), reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off), int64(n))
        }
        p.shard = length(f.shards)
        p.off = at
    }
    add_made(f, both)
}

def private wide(var f : WeightFile; var r : PlaneReader; name : string; d, n : int64; norm, exact : bool) : int {
    let i = take(r, name)
    return 0 if (i < 0)
    let t & = unsafe(r.meta.tensors[i])
    if (t.n_elem != d * n || (!norm && d > 1l && (length(t.dims) < 2 || t.dims[length(t.dims) - 1] != d))) {
        refuse(r, "{name} is not {n} by {d}")
    } elif (r.meta.hf_snapshot && !norm && length(t.dims) > 2) {
        refuse(r, "{name}, of {length(t.dims)} dimensions, is read from a GGUF alone")
    } elif (norm ? t.ggml_type != GGML_TYPE_F32 : !ggml_float_type(t.ggml_type) && !(r.meta.hf_snapshot && mlx_affine_bits(t.ggml_type) > 0l)) {
        refuse(r, "{name} is stored as {ggml_type_name(t.ggml_type)}, and this family reads {norm ? "F32" : "floats"} there")
    } elif (!lies_in_shard(f, r.meta, t)) {
        refuse(r, "the file is cut short: {name} runs past its end")
    }
    f.planes |> push(FilePlane(norm = norm, values = d * n, n = n, shard = t.shard, off = uint64(r.meta.shard_data_off[t.shard] + t.offset),
        floats = norm ? -1 : t.ggml_type, wide = true, exact = exact, tensor = r.meta.hf_snapshot && !norm ? i : -1))
    take_beside(r, name)
    return length(f.planes) - 1
}

//! tensor `name`, `d` rows of `n` floats of any sort whatever its own inner dimensions are, as the next of `f.planes`: `wide` weights
def wide_plane(var f : WeightFile; var r : PlaneReader; name : string; d, n : int64) : int => wide(f, r, name, d, n, false, false)

//! ... that the CPU's image keeps `exact`
def exact_plane(var f : WeightFile; var r : PlaneReader; name : string; d, n : int64) : int => wide(f, r, name, d, n, false, true)

//! ... and `n` F32 values, a `wide` norm
def wide_row(var f : WeightFile; var r : PlaneReader; name : string; n : int64) : int => wide(f, r, name, 1l, n, true, false)

//! the bytes `values` of plane `p` take in the file
def disk_bytes(p : FilePlane; values : int64) : uint64 =>
    uint64(p.norm ? values * 4l : p.floats >= 0 ? ggml_type_bytes(p.floats, values) : kq_disk_bytes(p.fmt, values))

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
def f32_at(f : WeightFile; plane : int) : float const? {
    let p = f.planes[plane]
    unsafe {
        return reinterpret<float const?>(reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off))
    }
}

//! ... a copy of them
def f32_values(f : WeightFile; plane : int) : array<float> {
    let values = f.planes[plane].values
    var out : array<float>
    out |> resize(values)
    unsafe {
        memcpy(addr(out[0]), f32_at(f, plane), values * 4l)
    }
    return <- out
}

def private starts_as_gguf(base : void?; bytes : uint64) : bool {
    unsafe {
        return gguf_has_header(temp_array(reinterpret<uint8?>(base), int64(bytes), type<uint8>))
    }
}

//! the files at `paths` mapped as the shards of `f`; "" = they are, else which is not
def private map_files(var f : WeightFile; paths : array<string>; var bases : array<void?>; var sizes : array<int64>) : string {
    f.shards |> reserve(length(paths) + 1)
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
    return ""
}

//! The file at `path`, every shard of it, mapped into `f` and handed to `body`; "" = `body` refused nothing. A drafting head or a
//! table that lies beside it in a file of its own is not a shard of it: `beside` names the one to read as the last of them, and a
//! tensor both files have is the first's
def read_gguf(var f : WeightFile; path, beside : string; body : block<(var r : PlaneReader; head : array<uint8>) : void>) : string {
    var inscope parts <- gguf_parts(path)
    if (!empty(parts.missing)) return "{base_name(path)} is one part of several, and {parts.missing} is missing"
    var paths & = unsafe(parts.paths)
    if (!empty(beside)) {
        paths |> push(beside)
    }
    var inscope bases : array<void?>
    var inscope sizes : array<int64>
    let unmapped = map_files(f, paths, bases, sizes)
    return unmapped if (!empty(unmapped))
    for (p, s in paths, f.shards) {
        return "{base_name(p)} is not a GGUF file" if (!starts_as_gguf(s.base, s.bytes))
    }
    var inscope r = PlaneReader()
    try {
        r.meta <- parse_gguf_meta_shards(bases, sizes)
        unsafe {
            invoke(body, r, temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>))
        }
    } recover {
        let files = empty(beside) ? base_name(path) : "{base_name(path)} with {base_name(beside)}"
        r.why = "{files} cannot be read, cut short or damaged: {this_context().last_exception |> rtrim}"
    }
    return clone_string(r.why)
}

def read_gguf(var f : WeightFile; path : string; body : block<(var r : PlaneReader; head : array<uint8>) : void>) : string =>
    read_gguf(f, path, "", body)

//! The safetensors folder at `path`, a drafting head it has among its tensors, handed to `body` as `read_gguf` hands a file
def private read_folder(var f : WeightFile; path : string; body : block<(var r : PlaneReader; head : array<uint8>) : void>) : string {
    var inscope r = PlaneReader()
    var inscope bases : array<void?>
    var inscope sizes : array<int64>
    with_nextn_head_(true) {
        try {
            var inscope files <- hf_shard_files(path)
            r.why = map_files(f, files, bases, sizes)
            if (empty(r.why)) {
                for (s in f.shards) {
                    gguf_release_arm(s.base)
                }
                var inscope small : array<uint8>
                r.meta <- hf_snapshot_meta(path, bases, sizes, small, true)
                add_made(f, small)
                invoke(body, r, f.made[0])
                f.folder |> emplace(r.meta)
            }
        } recover {
            r.why = "{base_name(path)} cannot be read: {this_context().last_exception |> rtrim}"
        }
    }
    return clone_string(r.why)
}

//! `read_gguf` of the file at `path`, or of the safetensors folder there: that one's drafting head is its own, with none `beside` it
def read_weights(var f : WeightFile; path, beside : string; body : block<(var r : PlaneReader; head : array<uint8>) : void>) : string {
    return read_gguf(f, path, beside, body) if (!hf_snapshot(path))
    return "{base_name(path)} is a folder, and takes no drafting head from {base_name(beside)}" if (!empty(beside))
    return read_folder(f, path, body)
}

//! the architecture the GGUF or the safetensors folder at `path` names, "" = it is neither
def weights_arch(path : string) : string {
    return gguf_file_arch(path) if (!hf_snapshot(path))
    var arch = ""
    try {
        arch = hf_snapshot_arch(path)
    } recover {
        to_log(LOG_WARNING, "{base_name(path)}: {this_context().last_exception |> rtrim}\n")
    }
    return arch
}
