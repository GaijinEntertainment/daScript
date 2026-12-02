options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_image shared public
options _cyclomatic_complexity = 0   // image walk/GC bodies mirror the archive schema
options _function_length = 0   // same

require daslib/cmp
require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_lever
require dasllama/dasllama_ple
require daslib/fio
require dasllama/dasllama_env
require daslib/apply
require daslib/enum_trait   // the plane table's sections walk the KqFmt enum
require strings
require daslib/strings_boost
require dasllama/dasllama_tokenizer
require daslib/archive
require daslib/array_boost
require dasllama/dasllama_plane
require dasllama/dasllama_common
require dasllama/dasllama_gguf
require dasllama/dasllama_layout
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_math
require dasllama/dasllama_config
require math
require dasllama/dasllama_load
require dasllama/dasllama_gemm_schema   // the q8 block geometry the mint's zero stand-in is sized by
require dasllama/dasllama_tower   // own_home_refusal: an image another home holds

// The prepared-model image (spec: fmap-model-image plan, locked 2026-07-16): the post-load
// Model dumped once — planes POST-repack, page-aligned — then mapped back with zero O(model)
// allocation or copying. Plane fields become borrowed views over the mapping (the Model
// finalizer forgets them and unmaps); everything else (config, scalars, tokenizer, arch
// blocks) rides a daslib/archive blob and is PARSED at load (the small-structure carve-out).
// Images are BOX + KNOB specific (identity below) and versioned — a mismatch regenerates,
// never migrates. The load path touches only the header + meta blob: bigger-than-RAM images
// stay lazy (full verification belongs to the offline tool, not load).
// Nested weight-carriers (a struct field that itself declares image_map, e.g.
// WhisperModel.enc) contribute their planes under dotted names ("enc.fblob"); string-array
// fields ride the meta blob via serialize_strings — raw string pointers can't be planes.

let IMAGE_VERSION = 198   // a Vulkan lane holds its router rows and its indexer projection rows as halves beside the f32 (`router16blob`, `qsa16blob`), the form the prompt window's f16 GEMMs read

//! The metal (blob-only) flavor's identity tag: q8 planes ride the 34B block_q8_0 blob and the
//! kq scale planes their GPU forms — flavors are per-config and
//! self-sufficient, so the tag keeps the two flavors' files and identities apart.
let METAL_IMAGE_TAG = "metal"
let IMAGE_PAGE = 16384l
let IMAGE_HEADER_BYTES = 64l     // magic..source stamp, inside page 0; a split head's record follows it there
let IMAGE_MAGIC = 0x314D4C44u    // 'DLM1'

// public only for the save_image/load_image generics — they instantiate from caller modules
struct ImgSection {
    name : string
    off : uint64      // absolute byte offset
    bytes : uint64
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-backend-order")]
def image_identity(tag : string = ""; quant : string = "q8"; version : int = IMAGE_VERSION) : string =>
    image_identity_of(image_config_for(tag, quant), tag, version)

def image_config_for(tag : string; quant : string = "q8") : DlimConfiguration {
    //! The configuration an image under `tag` is keyed and stored by: the box's current one, or the default one for a family
    //! registered config-free (no CPU knob shapes its bytes: one image a box, not one a tune state) - with the row form the
    //! target serves, which is no knob: a transducer's baked rows are floats where the target converts halves in software.
    if (tag != "" && has_value(g_config_free_tags, tag)) {
        var c <- DlimConfiguration(quant = quant)
        c.cpu.rows_f32 = active_rows_f32()
        return <- c
    }
    return <- dlim_config_current(quant)
}

//! The identity of an explicit configuration — the ONE spelling every identity consumer (the
//! loader, the peek verdicts, the converter's want/have compare, the tests) formats through, so
//! the schema version and the pack-code version can never be folded in two different ways.
def image_identity_of(c : DlimConfiguration; tag : string = ""; version : int = IMAGE_VERSION) : string =>
    dlim_identity(c, version, tag, PACK_VERSION)

//! the CPU lane's spelling: the box's tune class where the tune framework is built, the architecture alone otherwise -
//! never the active backend, which is a pin the identity supersedes
def private image_cpu_class() : string {
    static_if (typeinfo builtin_module_exists(llvm)) {
        let klass = tune_native_target().klass
        return klass == CpuClass.none ? "{get_platform_name()}-{get_architecture_name()}" : cpu_class_name(klass)
    } else {
        return get_architecture_name()
    }
}

//! a lane keeps [A-Za-z0-9_-] - a tag spelling pipes or spaces (the vulkan plan) never reaches a file name whole
def private lane_sanitize(s : string) : string {
    return build_string() $(var w) {
        for (ch in s) {
            let ok = is_alpha(ch) || is_number(ch) || ch == '_' || ch == '-'
            write_char(w, ok ? ch : '-')
        }
    }
}

//! the head's fold into a lane: its file's stem with the `mtp-` prefix dropped, sanitized - two heads on one trunk take two lanes
def private head_lane_fold(head : string) : string {
    let st = stem(base_name(head))
    return lane_sanitize((st |> starts_with("mtp-")) ? slice(st, 4, length(st)) : st)
}

//! the lane's last segment where the head at `head` rides the load
def private head_lane_suffix(head : string) : string => "-mtp-{head_lane_fold(head)}"

//! `with_head`: a split NextN head rides the load, so the trunk-alone and the headed image never share a path
[arch(at = "../ARCHITECTURE_IMAGE.md#image-lane-name")]
def image_lane_name(tag : string = ""; quant : string = "q8"; with_head : bool = false; head : string = "";
                    host_layers : int64 = 0l) : string {
    var lane = ""
    let serve = iq3s_serve_mode()
    let serve_fold = serve == "lut" || serve == "grid" ? "-{serve}" : ""
    if (tag == "") {
        lane = "cpu-{image_cpu_class()}{serve_fold}"
    } elif (tag |> starts_with("vulkan")) {
        lane = host_layers > 0l ? "vulkan-h{host_layers}" : "vulkan"
    } elif (tag |> starts_with("cuda")) {
        lane = host_layers > 0l ? "cuda-h{host_layers}" : "cuda"
    } elif (tag == METAL_IMAGE_TAG) {
        lane = "{tag}{serve_fold}"
    } else {
        lane = tag
    }
    // a config-free family's identity carries no rope override and no head ask, so its lane takes neither
    let config_free = tag != "" && has_value(g_config_free_tags, tag)
    let rope = config_free ? "" : rope_override_lane()
    if (!empty(rope)) {
        lane = "{lane}-{rope}"
    }
    if (!config_free && !nextn_head_ask()) {
        lane = "{lane}-nohead"
    }
    if (quant != "q8") {
        lane = "{lane}-{quant}"
    }
    if (with_head) {
        lane = empty(head) ? "{lane}-mtp" : "{lane}{head_lane_suffix(head)}"
    }
    return lane_sanitize(lane)
}

//! the file name an image would have carried before lanes named it - the identity hash, the head folded in
def private legacy_image_path(gguf_path : string; tag : string; quant : string) : string {
    let side = mtp_head_sidecar(gguf_path)
    let fold = empty(side) ? "" : "|mtp:{base_name(side)}:{stat(side).size}"
    return "{gguf_path}.{hash(image_identity(tag, quant) + fold)}.dlim"
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-lane-name"), arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-head-fold")]
def image_path_for(gguf_path : string; tag : string = ""; quant : string = "q8"; host_layers : int64 = 0l) : string {
    let side = mtp_head_sidecar(gguf_path)
    let lane = image_lane_name(tag, quant, !empty(side), side, host_layers)
    let path = "{gguf_path}.{lane}.dlim"
    if (!stat(path).is_valid) {
        let old = legacy_image_path(gguf_path, tag, quant)
        if (stat(old).is_valid && rename(old, path)) {
            to_log(LOG_INFO, "dasLLAMA image: adopted {base_name(old)} as {base_name(path)}\n")
        }
    }
    return path
}

//! the lane a `.dlim` file name spells - its last dot-segment - or "" for a hash-named legacy image
def dlim_file_lane(name : string) : string {
    if (!(name |> ends_with(".dlim"))) {
        return ""
    }
    let seg = extension(stem(name))   // ".<lane>"
    return (empty(seg) || (seg |> starts_with(".0x"))) ? "" : slice(seg, 1, length(seg))
}

//! What list/GC tooling reads from an image WITHOUT loading it: the header fields plus the
//! meta head's baked identity and embedded config JSON (empty when the version's layout is
//! unknown — pre-v7 images carry no readable head).
struct DlimPeek {
    valid : bool          //!< magic/page/bounds all sane (any version)
    version : int
    bytes : int64
    identity : string
    config_json : string
    layout : uint64       //!< the header's meta-layout fingerprint - what parse_image refuses on
    source_moved : bool   //!< a source stands beside the image and is not the one it was minted from
    head_moved : bool     //!< the split head the image records stands where it was and is not the one it was minted with
}

let private IMAGE_STAMP_AT = 56l        //! the header's source stamp
let private IMAGE_HEAD_STAMP_AT = 64l   //! the split head's stamp, 0 where the image folds none
let private IMAGE_HEAD_PATH_AT = 72l    //! the head's path: a 32-bit length, then its bytes, inside page 0
let private IMAGE_HEAD_PATH_MAX = IMAGE_PAGE - IMAGE_HEAD_PATH_AT - 4l
let private STAMP_WINDOWS = 16ul
let private STAMP_WINDOW = 65536ul

//! The file or directory the image named `<source>.<lane>.dlim` stands beside, or "" where the name spells no lane or
//! nothing is there.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-source-stamp")]
def image_source_beside(img : string) : string {
    return "" if (!(img |> ends_with(".dlim")))
    let named = stem(base_name(img))
    return "" if (empty(extension(named)))
    let source = path_join(dir_name(img), stem(named))
    return stat(source).is_valid ? source : ""
}

//! the bytes of `[at, at + n)` folded into `h`, a word at a time and the last few a byte at a time; `at` sits on a word
def private stamp_span(bp : uint8 const?; at, n : uint64; h : uint64) : uint64 {
    var acc = h
    let words = int64(n >> 3ul)
    unsafe {
        let wp = reinterpret<uint64 const?>(bp + int64(at))
        for (i in range64(words)) {
            acc = hash_combine64(acc, wp[i])
        }
        for (i in range64(words << 3l, int64(n))) {
            acc = hash_combine64(acc, uint64(bp[int64(at) + i]))
        }
    }
    return acc
}

//! A stamp of the file at `path`: its size, then the whole file where it is no longer than sixteen 64 KiB windows, else
//! those windows spread from its first byte to its last. 0 where the file does not map.
def private file_stamp(path : string) : uint64 {
    var size = 0ul
    var base : void?
    unsafe {
        base = fmap_open(path, addr(size))
    }
    return 0ul if (base == null)
    let bp = unsafe(reinterpret<uint8 const?>(base))
    var h = hash_combine64(STAMP_WINDOW, size)
    if (size <= STAMP_WINDOWS * STAMP_WINDOW) {
        h = stamp_span(bp, 0ul, size, h)
    } else {
        let last = size - STAMP_WINDOW
        for (i in urange64(STAMP_WINDOWS)) {
            let at = (last * i / (STAMP_WINDOWS - 1ul)) & ~7ul
            h = stamp_span(bp, at, i + 1ul == STAMP_WINDOWS ? size - at : STAMP_WINDOW, h)
        }
    }
    unsafe(fmap_close(base, size))
    return h
}

//! the files a source is read from, in name order: a directory's entries, a split GGUF's shards, else the file itself
def private source_files(source : string; is_dir : bool) : array<string> {
    if (!is_dir) {
        var shards <- gguf_split_paths(source, true)
        if (empty(shards)) {
            shards |> push(source)
        }
        return <- shards
    }
    var files : array<string>
    dir(source) $(name : string) {
        if (name != "." && name != "..") {
            files |> push(path_join(source, name))
        }
    }
    sort(files)
    return <- files
}

//! The stamp an image records of its source and a load compares: a split GGUF's shards and a directory's files in name
//! order, each by its size and sampled bytes; any other file by its own. 0 where nothing is there to read.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-source-stamp")]
def image_source_stamp(source : string) : uint64 {
    let st = stat(source)
    return 0ul if (!st.is_valid)
    var files <- source_files(source, st.is_dir)
    var h = uint64(long_length(files))
    for (f in files) {
        h = hash_combine64(h, file_stamp(f))
    }
    delete files
    return h == 0ul ? 1ul : h
}

//! Whether the image whose header is at `bp` was minted from another source than `source`, the one beside it now. An
//! image that recorded no stamp, or stands beside no source, answers false.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-source-stamp")]
def private image_source_moved(bp : uint8 const?; source : string) : bool {
    let minted_from = read_u64(bp, IMAGE_STAMP_AT)
    return minted_from != 0ul && !empty(source) && image_source_stamp(source) != minted_from
}

//! The split head `source`'s load resolves now, where the image named `img` is the lane that folds it; "" otherwise.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-head-fold")]
def private image_lane_head(img, source : string) : string {
    return "" if (empty(source))
    let head = mtp_head_sidecar(source)
    let folds = !empty(head) && (dlim_file_lane(base_name(img)) |> ends_with(head_lane_suffix(head)))
    return folds ? head : ""
}

//! The head's record appended to the header `hdr`: its stamp, then its path where that fits the page - its name alone
//! where it stands beside `source`.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-head-fold")]
def private store_head_record(var hdr : array<uint8>; head, source : string) {
    return if (empty(head))
    let rec = dir_name(head) == dir_name(source) ? base_name(head) : head
    let n = long_length(rec) <= IMAGE_HEAD_PATH_MAX ? length(rec) : 0
    let at = int(IMAGE_HEAD_PATH_AT) + 4
    hdr |> resize(at + n)
    store_at(hdr, int(IMAGE_HEAD_STAMP_AT), file_stamp(head))
    store_at(hdr, int(IMAGE_HEAD_PATH_AT), uint(n))
    for (i, ch in range(n), rec) {
        hdr[at + i] = uint8(ch)
    }
}

//! The split head the header at `bp` records for the image at `img`: its stamp, 0 where it records none, and its file -
//! a bare name read beside the image, "" where the path was not recorded.
def private image_recorded_head(bp : uint8 const?; msize : uint64; img : string) : tuple<stamp : uint64; file : string> {
    return (stamp = 0ul, file = "") if (int64(msize) < IMAGE_PAGE)
    let stamp = read_u64(bp, IMAGE_HEAD_STAMP_AT)
    let n = int(read_u32(bp, IMAGE_HEAD_PATH_AT))
    return (stamp = stamp, file = "") if (stamp == 0ul || n <= 0 || int64(n) > IMAGE_HEAD_PATH_MAX)
    let text = unsafe(bp + (IMAGE_HEAD_PATH_AT + 4l))
    let rec = string(unsafe(temp_array(text, n, type<uint8>)))
    return (stamp = stamp, file = base_name(rec) == rec ? path_join(dir_name(img), rec) : rec)
}

//! Whether the image at `img`, beside `source`, was minted with another split head than the one it answers for: to a
//! load, the head its lane folds; otherwise the file its header records, where that file still stands.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-head-fold")]
def private image_head_moved(bp : uint8 const?; msize : uint64; img, source : string; loading : bool) : bool {
    return false if (empty(source))
    let rec = image_recorded_head(bp, msize, img)
    let riding = loading ? image_lane_head(img, source) : ""
    return file_stamp(riding) != rec.stamp if (!empty(riding))
    return fexist(rec.file) && file_stamp(rec.file) != rec.stamp
}

//! Panics where the image named by `path` declines because its source, or the split head it records, was replaced: the
//! one decline of a named image that moving a file settles, so it is named apart from the box's identity.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-source-stamp")]
def refuse_moved_source(path : string) {
    let pk = image_peek(path)
    if (pk.source_moved) {
        panic("dasLLAMA: '{path}' was minted from another file than '{image_source_beside(path)}', which stands beside it now - regenerate the image from that source, or keep it apart from it")
    }
    if (pk.head_moved) {
        panic("dasLLAMA: '{path}' was minted with another split head than the file its header names, which stands there now - regenerate the image from its source and that head")
    }
}

//! the leading 64 KiB of the meta blob at `meta_off`, read through `read`; answers whether the reads stayed inside it
[arch(at = "../ARCHITECTURE_IMAGE.md#dlim-meta-head")]
def private read_meta_head(bp : uint8 const?; meta_off, meta_bytes : uint64; read : block<(var arch : Archive) : void>) : bool {
    var head : array<uint8>
    head |> resize(int64(min(meta_bytes, 65536ul)))
    unsafe {
        memcpy(addr(head[0]), reinterpret<void?>(bp + int64(meta_off)), uint64(long_length(head)))
    }
    var hmeta <- new MemSerializer(head)
    var harch = Archive(reading = true, stream = hmeta)
    invoke(read, harch)
    let ok = hmeta->OK()
    delete head
    unsafe {
        delete hmeta
    }
    return ok
}

def image_peek(path : string) : DlimPeek {
    var msize = 0ul
    var base : void?
    unsafe {
        base = fmap_open(path, addr(msize))
    }
    var p = image_peek_memory(base, msize)
    if (base != null) {
        let bp = unsafe(reinterpret<uint8 const?>(base))
        let source = image_source_beside(path)
        p.source_moved = p.valid && image_source_moved(bp, source)
        p.head_moved = p.valid && image_head_moved(bp, msize, path, source, false)
        unsafe(fmap_close(base, msize))
    }
    return p
}

//! how a log line and a panic name an image that has no file
let IMAGE_IN_MEMORY = "<memory>"

//! `image_peek` of an image held in memory: `bytes` at `base`, neither kept nor released.
[arch(at = "../ARCHITECTURE_IMAGE.md#dlim-meta-head")]
def image_peek_memory(base : void?; bytes : uint64) : DlimPeek {
    var p = DlimPeek()
    return p if (base == null || int64(bytes) < IMAGE_HEADER_BYTES)
    let bp = unsafe(reinterpret<uint8 const?>(base))
    p.bytes = int64(bytes)
    p.version = int(read_u32(bp, 4l))
    p.layout = read_u64(bp, 48l)
    let meta_off = read_u64(bp, 16l)
    let meta_bytes = read_u64(bp, 24l)
    p.valid = (read_u32(bp, 0l) == IMAGE_MAGIC && read_u32(bp, 8l) == uint(IMAGE_PAGE)
        && read_u64(bp, 32l) == bytes && meta_bytes != 0ul && meta_bytes <= bytes
        && meta_off <= bytes - meta_bytes && meta_bytes <= uint64(INT_MAX))
    if (p.valid && p.version >= 7) {
        let read = read_meta_head(bp, meta_off, meta_bytes) $(var harch : Archive) {
            harch |> serialize(p.identity)
            harch |> serialize(p.config_json)
        }
        if (!read) {
            p.identity = ""
            p.config_json = ""
        }
    }
    return p
}

def private peeked_family_tag(p : DlimPeek; source_name : string) : string {
    if (!p.valid || empty(p.identity)) {
        panic("dasLLAMA: {source_name} is not a readable prepared image (see the log above)")
    }
    var parts <- split(p.identity, "|")
    let tag = parts[length(parts) - 1]
    delete parts
    return tag
}

//! Whether `base` sits on the image page: a prepared image's planes are aligned from its first byte.
def private on_image_page(base : void?) : bool => (intptr(base) & uint64(IMAGE_PAGE - 1l)) == 0ul

//! Panics unless `base` sits on the image page.
def private require_image_on_page(base : void?) {
    if (!on_image_page(base)) {
        panic("dasLLAMA: a prepared image in memory starts on a {IMAGE_PAGE}-byte boundary - this one starts at {intptr(base)}")
    }
}

//! The lane the baked tag `baked` of an image in memory serves, for the family whose lanes start with `prefix`. Another
//! family's image panics by name - its meta would be read as the wrong carrier - and so does a GPU flavor of the lane.
def private memory_lane_of(baked, prefix, who : string) : string {
    let lane = image_tag_lane(baked)
    if (!(lane |> starts_with(prefix))) {
        panic("dasLLAMA: {IMAGE_IN_MEMORY} is baked as '{baked}' - not a {who} image")
    }
    if (baked != lane) {
        panic("dasLLAMA: {IMAGE_IN_MEMORY} is the '{baked}' image, a GPU flavor of the lane '{lane}' - an image in memory serves on the CPU alone; hand over the lane's CPU image")
    }
    return lane
}

//! A prepared image's family, from the baked identity's trailing tag ("" = no family tag — a
//! decoder image, which routes on its gguf instead). Panics on an unreadable image.
def image_family_tag(path : string) : string => peeked_family_tag(image_peek(path), "'{path}'")

//! `image_family_tag` of a file that may not be a readable image: "" where it is not one, and no panic - the question a
//! caller asks before it knows a load will follow.
def image_family_tag_if_readable(path : string) : string {
    let p = image_peek(path)
    return (p.valid && !empty(p.identity)) ? peeked_family_tag(p, "'{path}'") : ""
}

//! The lane a load of `path` serves, for the family whose lanes start with `prefix`: a prepared image's own baked lane - a
//! `.dlim` names its lane, whatever the load asks - else `asked`. Another family's image answers `asked`, whose identity
//! then names the refusal.
def image_path_lane(path, asked, prefix : string) : string {
    return asked if (!(path |> ends_with(".dlim")))
    let lane = image_tag_lane(image_family_tag(path))
    return lane |> starts_with(prefix) ? lane : asked
}

//! `image_family_tag` of an image the image rail mapped from its file, read where the map
//! lands: the OS's page, which on a 4 KB-page box sits off the image's own
def image_family_tag_mapped(base : void?; bytes : uint64) : string
    => peeked_family_tag(image_peek_memory(base, bytes), IMAGE_IN_MEMORY)

//! `image_family_tag` of an image held in memory.
def image_family_tag_memory(base : void?; bytes : uint64) : string {
    require_image_on_page(base)
    return peeked_family_tag(image_peek_memory(base, bytes), IMAGE_IN_MEMORY)
}


//! The lane an image held in memory serves, for the family whose lanes start with `prefix`; another family's image and a
//! GPU flavor panic by name.
def image_memory_lane(base : void?; bytes : uint64; prefix, who : string) : string =>
    memory_lane_of(image_family_tag_memory(base, bytes), prefix, who)

//! `image_memory_lane` of bytes that may not be such an image: "" where they are no readable image on the image page,
//! another family's, or a GPU flavor of the lane, and no panic - the question a caller asks before it knows a load
//! will follow.
def image_memory_lane_if_readable(base : void?; bytes : uint64; prefix : string) : string {
    return "" if (base == null || !on_image_page(base))
    let p = image_peek_memory(base, bytes)
    return "" if (!p.valid || empty(p.identity))
    let baked = peeked_family_tag(p, IMAGE_IN_MEMORY)
    let lane = image_tag_lane(baked)
    return (baked == lane && lane |> starts_with(prefix)) ? lane : ""
}

//! One .dlim sibling of a GGUF, as list/GC tooling sees it (converter --list, the server page).
struct DlimImageInfo {
    file : string         //!< basename
    path : string
    lane : string         //!< the lane the file name spells; "" for a hash-named legacy image
    bytes : int64
    version : int
    verdict : string      //!< CURRENT | OTHER | STALE vN | BROKEN
    identity : string
}

var private g_family_tags : array<string>
var private g_config_free_tags : array<string>
var private g_family_layouts : table<string; function<() : uint64>>

var private g_image_frozen = false

//! Artifact-frozen mode — the perf-oracle contract: ``load_model_cached`` loads ONLY existing
//! prepared images, and any load that would mint/bake a flavor panics instead of falling
//! through to the gguf. Arms via lcpp_bench ``--frozen``.
def set_image_artifacts_frozen(frozen : bool) {
    g_image_frozen = frozen
}

//! Register an image family/flavor tag (call from the family module's [init]) so
//! ``dlim_current_identities`` — and with it every list/GC verdict — covers its images.
def register_image_family_tag(tag : string; config_free : bool = false) {
    if (!has_value(g_family_tags, tag)) {
        g_family_tags |> push(tag)
    }
    if (config_free && !has_value(g_config_free_tags, tag)) {
        g_config_free_tags |> push(tag)
    }
}

var private g_flavor_lane : table<string; string>   //! a GPU flavor's image tag -> the lane it serves (`#tower-dev-block`)

//! Register `tag` as a GPU flavor of the lane `lane` (`#tower-dev-block`): a family tag of its own - config-free, unless a CPU
//! backend lays planes of its image - and a named image baked under it serves wherever `lane` is asked for
def register_image_flavor_tag(tag, lane : string; config_free : bool = true) {
    register_image_family_tag(tag, config_free)
    g_flavor_lane |> insert(tag, lane)
}

//! The lane a baked family tag serves: a GPU flavor's lane, else the tag itself (`#tower-dev-block`)
def image_tag_lane(tag : string) : string => g_flavor_lane?[tag] ?? tag

//! The home whose kernels an image tagged `tag` feeds: `Metal`, `Vulkan` or `CUDA` for the model's GPU lanes and every GPU flavor
//! of a lane, `CPU` for the rest
def image_tag_home(tag : string) : string {
    let lane = image_tag_lane(tag)
    let flavor = lane != tag ? slice(tag, length(lane) + 1) : tag
    let word = (flavor |> starts_with("vulkan|")) ? "vulkan" : ((flavor |> starts_with("cuda|")) ? "cuda" : flavor)
    if (word == METAL_IMAGE_TAG) return "Metal"
    if (word == "vulkan") return "Vulkan"
    if (word == "cuda") return "CUDA"
    return "CPU"
}

//! the tag a baked identity ends in (`dlim_identity`): a discrete lane's from its home's word on (`dlim_vulkan_tag`), else the
//! last field - a configuration-only identity's last field is no tag, and reads as the CPU's
def private identity_tag(ident : string) : string {
    for (home in fixed_array("vulkan", "cuda")) {
        let at = find(ident, "|{home}|")
        return slice(ident, at + 1) if (at >= 0)
    }
    let at = rfind(ident, "|")
    return at >= 0 ? slice(ident, at + 1) : ident
}

//! An image is opened by its own home alone (`#image-own-home`): an image baked for another home than the tag `tag` asks for
//! panics naming both, before the image's meta or any plane is read
[arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-own-home")]
def refuse_other_home_image(path, baked_ident, tag : string) {
    let baked = identity_tag(baked_ident)
    let home = image_tag_home(baked)
    let asked = image_tag_home(tag)
    if (home != asked) {
        panic(own_home_refusal("dasLLAMA: '{path}' ('{baked}')", asked, home))
    }
}

//! every image family tag the loaded modules registered (`register_image_family_tag`), in registration order
def image_family_tags() : array<string> => <- clone_to_move(g_family_tags)

//! The same registration with a function answering ``layout_fingerprint`` of the family's
//! carrier, which adds the ``STALE layout`` verdict. A function, not the value: the describe walks
//! the whole carrier, and at [init] that walk runs on every program's init stack.
def register_image_family_tag(tag : string; config_free : bool; layout_of : function<() : uint64>) {
    register_image_family_tag(tag, config_free)
    g_family_layouts[tag] = layout_of
}

//! The identities THIS box would produce right now, across flavors and quants — the CURRENT
//! verdict's reference set. Callers pin the box profile first (same ordering as the load path).
def dlim_current_identities : table<string> {
    var idents : table<string>
    for (q in ["q8", "fp32"]) {
        idents |> insert(image_identity("", q))
        idents |> insert(image_identity(METAL_IMAGE_TAG, q))
        let vk = moe_gpu_bake_tag()
        if (vk != "") {
            idents |> insert(image_identity(vk, q))
        }
    }
    for (t in g_family_tags) {
        idents |> insert(image_identity(t))   // family tags fold their flavor into the tag itself
    }
    return <- idents
}

//! The (quant, tag) LANE of an identity — the coexistence unit: flavors and quants coexist as
//! lanes, and a bake can prove staleness only inside its own lane.
def dlim_identity_lane(identity : string) : string {
    var parts <- split(identity, "|")
    if (length(parts) < DLIM_IDENTITY_FIELDS) {
        delete parts
        return identity   // malformed/pre-v7 — its own lane, never cross-matched
    }
    let quant = parts[1]
    delete parts
    return "{quant}#{dlim_identity_tag(identity)}"
}

//! The flavor/family tag an identity was baked under ("" when it carries none); a tag spelling
//! its own pipes (the vulkan plan) comes back whole.
def dlim_identity_tag(identity : string) : string {
    var parts <- split(identity, "|")
    var tag = ""
    for (i in range(DLIM_IDENTITY_FIELDS, length(parts))) {
        tag = empty(tag) ? parts[i] : "{tag}|{parts[i]}"
    }
    delete parts
    return tag
}

// A registered family's carrier shape is knowable here, so an image whose header pins a
// different one is provably unloadable - parse_image refuses it by fingerprint.
def private dlim_layout_stale(p : DlimPeek) : bool {
    var stale = false
    g_family_layouts |> get(dlim_identity_tag(p.identity)) $(layout_of) {
        stale = p.layout != invoke(layout_of)
    }
    return stale
}

def private dlim_lane_foreign(lane : string) : bool {
    let tag = slice(lane, find(lane, "#") + 1, length(lane))
    if (empty(tag)) {
        return false
    }
    if (tag == METAL_IMAGE_TAG || (tag |> starts_with("vulkan"))) {
        return true
    }
    return !has_value(g_family_tags, tag)
}

//! a peeked image's verdict where it cannot map - broken, another IMAGE_VERSION, a stale layout stamp - else ""
def private dlim_peek_stale(p : DlimPeek) : string {
    return "BROKEN" if (!p.valid)
    return "STALE v{p.version}" if (p.version != IMAGE_VERSION)
    return "STALE layout" if (dlim_layout_stale(p))
    return ""
}

//! the lane at `path` reads current - this IMAGE_VERSION, its layout stamp - so it maps; a stale or broken one is minted over
def private dlim_lane_current(path : string) : bool => empty(dlim_peek_stale(image_peek(path)))

def dlim_image_verdict(p : DlimPeek; current : table<string>) : string {
    let stale = dlim_peek_stale(p)
    return stale if (!empty(stale))
    if (p.source_moved || p.head_moved) {
        return "STALE source"
    }
    if (key_exists(current, p.identity)) {
        return "CURRENT"
    }
    return dlim_lane_foreign(dlim_identity_lane(p.identity)) ? "FOREIGN" : "OTHER"
}

//! The folder the images of `gguf_path` sit in: the directory itself, or the one a model file is in.
def private dlim_folder(gguf_path : string) : string {
    var st : FStat
    return stat(gguf_path, st) && st.is_dir ? gguf_path : dir_name(gguf_path)
}

//! The name of every .dlim beside `gguf_path`: one model file's - to the dot, so "foo.gguf" never takes "foo.gguf2"'s -
//! or, for a directory, every image in it. Empty where the path is not there.
def dlim_names_beside(gguf_path : string) : array<string> {
    var names : array<string>
    var st : FStat
    if (!stat(gguf_path, st)) {
        return <- names
    }
    let base = st.is_dir ? "" : "{base_name(gguf_path)}."
    dir(dlim_folder(gguf_path)) $(name : string) {
        if (name |> ends_with(".dlim") && (base == "" || name |> starts_with(base))) {
            names |> push(clone_string(name))
        }
    }
    return <- names
}

//! Every .dlim beside `gguf_path` (or in a directory), with sizes and verdicts.
def dlim_inventory_(gguf_path : string) : array<DlimImageInfo> {
    var out : array<DlimImageInfo>
    var inscope names <- dlim_names_beside(gguf_path)
    var current <- dlim_current_identities()
    out |> reserve(length(names))
    for (name in names) {
        let full = path_join(dlim_folder(gguf_path), name)
        let p = image_peek(full)
        out |> push(DlimImageInfo(file = name, path = full, lane = dlim_file_lane(name), bytes = p.bytes, version = p.version,
                                  verdict = dlim_image_verdict(p, current), identity = p.identity))
    }
    delete current
    return <- out
}

//! GC-after-save: a fresh bake proves dead the non-current siblings of ITS OWN LANE (the file name's
//! lane; a hash-named legacy image's is the identity's (quant, tag)) plus BROKEN and version-stale
//! images anywhere - other lanes fold other bake contexts' state, and this save proves nothing there
[arch(at = "../ARCHITECTURE_IMAGE.md#image-lane-name")]
def dlim_gc_stale(source_path : string; tag : string = ""; quant : string = "q8"; host_layers : int64 = 0l) {
    let keep = image_path_for(source_path, tag, quant, host_layers)
    let lane = dlim_file_lane(base_name(keep))
    let legacy_lane = "{quant}#{tag}"
    var inv <- dlim_inventory_(source_path)
    var removed = 0
    var freed = 0l
    for (im in inv) {
        // a replaced source may come back under its name, so a save leaves another lane's image of it to the explicit GC
        let stale_any = im.verdict == "BROKEN" || ((im.verdict |> starts_with("STALE")) && im.verdict != "STALE source")
        let other = im.verdict == "OTHER" || im.verdict == "FOREIGN"
        let same_lane = empty(im.lane) ? dlim_identity_lane(im.identity) == legacy_lane : im.lane == lane
        let lane_dead = other && im.path != keep && same_lane
        continue if (!(stale_any || lane_dead))
        if (remove(im.path)) {
            removed++
            freed += im.bytes
            to_log(LOG_INFO, "dasLLAMA image: GC removed {im.file} ({im.bytes >> 20l} MB, {im.verdict})\n")
        }
    }
    delete inv
    if (removed > 0) {
        to_log(LOG_INFO, "dasLLAMA image: GC freed {freed >> 20l} MB - {removed} dead sibling(s) of {base_name(source_path)}\n")
    }
}

//! `prepared_image_alignment`'s engine half (`dasllama_core`): the boundary a prepared image held in memory starts on
def prepared_image_alignment_() : int64 => IMAGE_PAGE

//! `read_prepared_image`'s engine half (`dasllama_core`): the file at `path` copied into `raw`, `skew` bytes past an
//! `IMAGE_PAGE` boundary - 0 for an image as a load takes it. Answers the copy's base and size, a null base where the
//! file does not open. `raw` owns the bytes: it outlives every model that borrows them.
def read_prepared_image_(path : string; var raw : array<uint8>; skew : int64 = 0l) : tuple<base : void?; size : uint64> {
    let size = stat(path).size
    raw |> reserve(int64(size) + IMAGE_PAGE + skew)
    raw |> resize(int64(size) + IMAGE_PAGE + skew)
    var base : void?
    unsafe {
        let first = reinterpret<uint64>(addr(raw[0]))
        let page = uint64(IMAGE_PAGE)
        base = reinterpret<void?>((first + page - 1ul) / page * page + uint64(skew))
    }
    let f = fopen(path, "rb")
    if (f == null) {
        base = null
        return (base = base, size = size)
    }
    fmap(f) $(var mapped : array<uint8>#) {
        unsafe(memcpy(base, addr(mapped[0]), size))
    }
    fclose(f)
    return (base = base, size = size)
}

//! The dlim GC beside `gguf_path`: BROKEN, version-stale and hash-named legacy images of another identity go;
//! a lane-named image of another identity is a lane someone switched away from and stays, like a FOREIGN one
//! (``keep_other = true`` spares the legacy others too - a bake deliberately carried from another box)
def dlim_clean_(gguf_path : string; apply : bool; keep_other : bool = false) : tuple<total : int; stale : int; removed : int; freed : int64> {
    var r = (total = 0, stale = 0, removed = 0, freed = 0l)
    var inv <- dlim_inventory_(gguf_path)
    var foreign_kept = 0
    for (im in inv) {
        r.total++
        if (im.verdict == "FOREIGN" || (im.verdict == "OTHER" && !empty(im.lane))) {
            foreign_kept++
            continue
        }
        continue if (im.verdict == "CURRENT" || (keep_other && im.verdict == "OTHER"))
        r.stale++
        if (apply && remove(im.path)) {
            r.removed++
            r.freed += im.bytes
            to_log(LOG_INFO, "dasLLAMA image: GC removed {im.file} ({im.bytes >> 20l} MB, {im.verdict})\n")
        }
    }
    delete inv
    if (foreign_kept > 0) {
        to_log(LOG_INFO, "dasLLAMA image: GC kept {foreign_kept} image(s) of other lanes or bake contexts - their own loads judge them\n")
    }
    return r
}

//! The batch-lifecycle sink: delete EVERY image beside `gguf_path` (one model file, or a whole
//! directory), regardless of verdict or lane — for rigs that own the model dirs for a whole
//! batch. The names alone on purpose: the wipe ignores identities, peeking would be waste.
def dlim_wipe(gguf_path : string) : tuple<removed : int; freed : int64> {
    var r = (removed = 0, freed = 0l)
    var inscope names <- dlim_names_beside(gguf_path)
    for (name in names) {
        let full = path_join(dlim_folder(gguf_path), name)
        let sz = int64(stat(full).size)
        if (remove(full)) {
            r.removed++
            r.freed += sz
        }
    }
    return r
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-page-alignment")]
def pad_to_page(cur : uint64) : uint64 => round_up(cur, uint64(IMAGE_PAGE))

//! pad the writer to the next page and answer that offset, where the next section starts
def w_page(var w : ImgWriter) : uint64 {
    w_zeros(w, pad_to_page(w.cur) - w.cur)
    return w.cur
}

let private DWRITE_STAGING_BAND = 16l * 1024l * 1024l
let private SECTION_TABLE_SLACK = 65536ul
let private IMAGE_RESERVE_SLACK = SECTION_TABLE_SLACK + uint64(IMAGE_PAGE)

//! The mint sink: append-only and strictly ascending (what keeps NTFS from charging
//! valid-data-length zero-fill on the preallocated file), one walk over two backings (memory
//! chunk / direct file writer). Public so family streamers append planes from their hooks.
struct ImgWriter {
    dwrite_h : void? = null
    chunk_base : void? = null
    chunk_cap : uint64 = 0ul
    cur : uint64 = 0ul
    ok : bool = true
}

var private g_image_write_fails_after_bytes = 0ul
var private g_image_write_fault_hits = 0

//! Test seam: a file save that carries an image past `after_bytes` fails as a full disk does; 0 turns it off.
def set_image_write_fault(after_bytes : uint64) {
    g_image_write_fails_after_bytes = after_bytes
}

//! Current value of the [[set_image_write_fault]] seam (0 = off), so a fixture restores what it found.
def get_image_write_fault() : uint64 => g_image_write_fails_after_bytes

//! How many saves the [[set_image_write_fault]] seam has failed in this process.
def image_write_fault_hits() : int => g_image_write_fault_hits

def private image_write_faulted(bytes : uint64) : bool {
    return false if (g_image_write_fails_after_bytes == 0ul || bytes <= g_image_write_fails_after_bytes)
    g_image_write_fault_hits++
    return true
}

//! one stage of a lane's mint or load: its nanoseconds, bytes and calls under the stage's path name (a child's time sits inside its parent's)
struct private LaneStage {
    name : string
    nsec : int64
    bytes : int64
    calls : int64
}

var private g_lane_stages : array<LaneStage>

def private lane_stage_add(name : string; nsec, bytes : int64) {
    var at = g_lane_stages |> find_index_if($(st) => st.name == name)
    if (at < 0) {
        at = length(g_lane_stages)
        g_lane_stages |> emplace(LaneStage(name = name))
    }
    g_lane_stages[at].nsec += nsec
    g_lane_stages[at].bytes += bytes
    g_lane_stages[at].calls++
}

def private lane_stage_since(name : string; t0, bytes : int64) {
    lane_stage_add(name, get_time_nsec(t0), bytes)
}

//! what the source's read-aheads and page releases took since `clock0`, booked as `parent`'s children; returns their nanoseconds
def private lane_stage_book_source(parent : string; clock0 : tuple<read_ns : int64; read_bytes : int64; release_ns : int64>) : int64 {
    let c = gguf_source_clock()
    let read_ns = c.read_ns - clock0.read_ns
    let release_ns = c.release_ns - clock0.release_ns
    if (c.read_bytes != clock0.read_bytes) {
        lane_stage_add("{parent}/a source read-ahead", read_ns, c.read_bytes - clock0.read_bytes)
    }
    if (release_ns > 0l) {
        lane_stage_add("{parent}/a source page release", release_ns, 0l)
    }
    return read_ns + release_ns
}

def private lane_stage_since_net_of_source(parent, name : string; t0, bytes : int64; clock0 : tuple<read_ns : int64; read_bytes : int64; release_ns : int64>) {
    let took = get_time_nsec(t0)
    lane_stage_add("{parent}/{name}", max(took - lane_stage_book_source(parent, clock0), 0l), bytes)
}

//! the stages of the lane load in flight logged in path order against the load's `wall_ns` under `what`, then dropped
def private lane_stage_report(what : string; wall_ns : int64) {
    sort(g_lane_stages) <| cmp_by(_.name)
    to_log(LOG_INFO, "dasLLAMA lane: {what} {wall_ns / 1000000l} ms by stage (a child's time is inside its parent's)\n")
    for (st in g_lane_stages) {
        let ms = st.nsec / 1000000l
        let mb = st.bytes >> 20l
        let pct = wall_ns > 0l ? 100.0lf * double(st.nsec) / double(wall_ns) : 0.0lf
        let rate = ms > 0l ? " = {mb * 1000l / ms} MB/s" : ""
        let size = st.bytes > 0l ? ", {mb} MB{rate}" : ""
        to_log(LOG_INFO, "dasLLAMA lane:   {st.name}: {ms} ms ({pct:.1f}%){size}, {st.calls} call(s)\n")
    }
    delete g_lane_stages
}

def private w_open(path : string; total : uint64) : ImgWriter {
    let h = unsafe(dwrite_open(path, total, uint64(DWRITE_STAGING_BAND)))
    return ImgWriter(dwrite_h = h, ok = h != null)
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def private w_open_mem(total : uint64) : ImgWriter {
    let base = image_chunk_alloc(total, uint64(IMAGE_PAGE))
    if (base == null) {
        to_log(LOG_WARNING, "dasLLAMA image: cannot allocate a {int64(total) >> 20l} MB image chunk\n")
    }
    return ImgWriter(chunk_base = base, chunk_cap = total, ok = base != null)
}

def private mem_at(base : void?; off : uint64) : void? {
    let at = unsafe(reinterpret<uint64>(base)) + off
    return unsafe(reinterpret<void?>(at))
}

def w_append(var w : ImgWriter; p : void?; nbytes : uint64) {
    if (!w.ok || nbytes == 0ul) {
        return
    }
    if (w.chunk_base != null) {
        if (nbytes > w.chunk_cap - w.cur) {
            to_log(LOG_ERROR, "dasLLAMA image: chunk overrun at {int64(w.cur)} + {int64(nbytes)} > {int64(w.chunk_cap)} - image sizing is wrong\n")
            w.ok = false
            return
        }
        unsafe(memcpy(mem_at(w.chunk_base, w.cur), p, nbytes))
    } elif (!unsafe(dwrite_append(w.dwrite_h, p, nbytes))) {
        w.ok = false   // a dead save stays dead — don't keep pushing bytes at a full disk
        return
    }
    w.cur += nbytes
}

def w_zeros(var w : ImgWriter; n : uint64) {
    if (n == 0ul || !w.ok) {
        return
    }
    var z : array<uint8>
    z |> reserve(int64(n))
    z |> resize(int64(n))
    w_append(w, unsafe(addr<void?>(z[0])), n)
    delete z
}

def private w_close(var w : ImgWriter) : bool {
    if (w.chunk_base != null) {
        return w.ok   // nothing to flush: the chunk IS the image
    }
    if (w.dwrite_h == null) {
        return false
    }
    let flushed = unsafe(dwrite_close(w.dwrite_h))
    w.dwrite_h = null
    return flushed && w.ok
}

// the direct writer is append-only, so page 0 is patched through an ordinary handle after close - hence the `path` parameter
def private w_header(var w : ImgWriter; path : string; var hdr : array<uint8>) : bool {
    if (w.chunk_base != null) {
        unsafe {
            memcpy(w.chunk_base, addr<void?>(hdr[0]), uint64(long_length(hdr)))
        }
        return true
    }
    var ok = false
    fopen(path, "r+b") $(hf) {
        if (hf != null) {
            fseek(hf, 0l, seek_set)
            ok = (hf |> long_fwrite(hdr)) == long_length(hdr)
        }
    }
    return ok
}

def private plane_end(cur : uint64; field : array<auto(TT)>) : uint64 {
    if (empty(field)) {
        return cur
    }
    return pad_to_page(cur) + uint64(long_length(field)) * uint64(typeinfo sizeof(field[0]))
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def private image_total_bytes(var t; meta_bytes : uint64) : uint64 {
    var cur = uint64(IMAGE_PAGE)
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            static_if (!typeinfo is_string(field[0])) {
                cur = plane_end(cur, field)
            }
        } static_elif (typeinfo is_dim(field)) {
            for (el, i in field, count()) {
                continue if (!kq_sb(kq_fmt_of_slot(i)))   //! the writer's skip: a format with a top-level pair writes no section from its table slot
                apply(el) $ [unused_argument(iname)] (iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        cur = plane_end(cur, ifield)
                    }
                }
            }
        } static_elif (typeinfo safe_has_field < image_planes > (field)) {
            // a staging plane-group (nested carrier's bytes) — sized exactly like nested planes
            apply(field) $ [unused_argument(iname)] (iname : string; var ifield) {
                static_if (typeinfo is_array(ifield)) {
                    cur = plane_end(cur, ifield)
                }
            }
        } static_elif (typeinfo safe_has_field < image_map > (field)) {
            apply(field) $ [unused_argument(iname)] (iname : string; var ifield) {
                static_if (typeinfo is_array(ifield)) {
                    static_if (!typeinfo is_string(ifield[0])) {
                        cur = plane_end(cur, ifield)
                    }
                }
            }
        }
    }
    return pad_to_page(cur + meta_bytes)
}

def private store_at(var b : array<uint8>; at : int; v : auto(TT)) {
    unsafe {
        var p = addr<TT -const?>(b[at])
        p[0] = v
    }
}

def private read_u32(p : uint8 const?; at : int64) : uint {
    unsafe {
        let q = reinterpret<uint const?>(p + at)
        return q[0]
    }
}

def private read_u64(p : uint8 const?; at : int64) : uint64 {
    unsafe {
        let q = reinterpret<uint64 const?>(p + at)
        return q[0]
    }
}



//! A POD array as its length and one bulk payload - the form a family's meta serializer routes a scalar table through.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-bulk-serialize")]
def serialize_pod_array(var arch : Archive; var a : array<auto(TT)>) {
    var n = length(a)
    arch |> serialize_raw(n)
    if (arch.reading) {
        a |> reserve(n)
        a |> resize(n)
    }
    if (n > 0) {
        let nbytes = n * typeinfo sizeof(type<TT>)
        unsafe {
            if (arch.reading) {
                arch.stream->read(addr(a[0]), nbytes)
            } else {
                arch.stream->write(addr(a[0]), nbytes)
            }
        }
    }
}

//! String arrays as [lengths][one blob] — two bulk payloads instead of per-string dispatch.
//! Public because string-array fields cannot be raw planes (they hold pointers) — a type's
//! serialize_image_meta must route them through this instead.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-bulk-serialize")]
def serialize_strings(var arch : Archive; var a : array<string>) {
    var lens : array<int>
    var blob : array<uint8>
    if (!arch.reading) {
        lens |> reserve(length(a))
        var total = 0
        for (v in a) {
            let n = length(v)
            lens |> push(n)
            total += n
        }
        blob |> reserve(total)
        blob |> resize(total)
        var at = 0
        for (v in a) {
            let n = length(v)
            if (n > 0) {
                peek_data(v) $(bytes : array<uint8> const#) {
                    unsafe {
                        memcpy(addr(blob[at]), addr(bytes[0]), n)
                    }
                }
            }
            at += n
        }
    }
    serialize_pod_array(arch, lens)
    serialize_pod_array(arch, blob)
    if (arch.reading) {
        a |> resize(length(lens))
        var at = 0
        for (n, s in lens, a) {
            if (n > 0) {
                s = string(unsafe(temp_array(unsafe(addr<uint8?>(blob[at])), n, type<uint8>)))
            } else {
                s = ""
            }
            at += n
        }
    }
    delete lens
    delete blob
}

//! A SentencePiece vocabulary's stored half, both directions; a read rebuilds the piece lookup and the derived tables.
def serialize_spm(var arch : Archive; var spm : SpmTokenizer) {
    verify(count_meta_fields(spm) == SPM_META_FIELDS)   // grew SpmTokenizer? extend this list
    serialize_strings(arch, spm.vocab)
    serialize_pod_array(arch, spm.scores)
    arch |> serialize_raw(spm.max_token_length)
    arch |> serialize_raw(spm.add_space_prefix)
    arch |> serialize_raw(spm.bos_id)
    arch |> serialize_raw(spm.eos_id)
    arch |> serialize_raw(spm.add_eos)
    if (arch.reading) {
        for (i, v in count(), spm.vocab) {
            spm.lookup[v] = int64(i)
        }
        build_spm_derived(spm)
    }
}

// derived state (piece -> index, merge -> rank) is never stored: it rebuilds in milliseconds at load
def private serialize_tokenizer(var arch : Archive; var tk : Tokenizer) {
    verify(count_meta_fields(tk) == TOKENIZER_META_FIELDS)   // grew Tokenizer? extend this list
    verify(count_meta_fields(tk.bpe) == BPE_META_FIELDS)   // grew BpeTokenizer? extend this list
    arch |> serialize_raw(tk.kind)
    serialize_spm(arch, tk.spm)
    serialize_strings(arch, tk.bpe.vocab)
    serialize_pod_array(arch, tk.bpe.token_type)
    arch |> serialize(tk.bpe.pre)
    arch |> serialize_raw(tk.bpe.bos_id)
    arch |> serialize_raw(tk.bpe.eos_id)
    arch |> serialize_raw(tk.bpe.spm_space)
    arch |> serialize_raw(tk.bpe.add_bos)
    arch |> serialize_raw(tk.bpe.add_eos)
    var merges : array<string>
    if (!arch.reading) {
        merges |> resize(length(tk.bpe.merge_rank))
        for (k, v in keys(tk.bpe.merge_rank), values(tk.bpe.merge_rank)) {
            merges[int(v)] = k
        }
    }
    serialize_strings(arch, merges)
    if (arch.reading) {
        for (i, v in count(), tk.bpe.vocab) {
            tk.bpe.lookup[v] = int64(i)
        }
        for (i, v in count(), merges) {
            tk.bpe.merge_rank[v] = int64(i)
        }
        build_bpe_derived(tk.bpe)
    }
    delete merges
}

//! Model's half of the image contract: every non-array field, both directions, with a count
//! tripwire so the list grows with the struct (blocks re-binds in image_post_load instead).
//! Public only because build/parse resolve `_::` at the instantiation ROOT — not a call-me API.
def serialize_image_meta(var arch : Archive; var t : Model) {
    verify(count_meta_fields(t) == IMAGE_META_FIELDS)
    arch |> serialize(t.config)
    arch |> serialize(t.arch)
    arch |> serialize(t.chat_template_str)
    serialize_tokenizer(arch, t.tok)
    arch |> serialize_raw(t.tok_emb_off)
    arch |> serialize_raw(t.rms_att_off)
    arch |> serialize_raw(t.rms_ffn_off)
    arch |> serialize_raw(t.rms_final_off)
    arch |> serialize_raw(t.rms_post_att_off)
    arch |> serialize_raw(t.rms_post_ffn_off)
    arch |> serialize_raw(t.rms_ones_off)
    arch |> serialize_raw(t.out_scale_off)
    arch |> serialize_raw(t.ple_emb_off)
    arch |> serialize_raw(t.ple_model_off)
    arch |> serialize_raw(t.ple_pnorm_off)
    arch |> serialize_raw(t.ple_gate_f32)
    arch |> serialize_raw(t.ple_proj_f32)
    arch |> serialize_raw(t.ple_post_off)
    arch |> serialize_raw(t.wscale_f16)
    arch |> serialize_raw(t.metal_blob)
    arch |> serialize_raw(t.planes_trimmed)
    arch |> serialize_raw(t.experts_mx4)
    arch |> serialize_raw(t.ple_model_bf16)
    arch |> serialize_raw(t.ple_model_f16)
    arch |> serialize_raw(t.kquant_native)
    arch |> serialize_raw(t.kq_repacked)
    arch |> serialize_raw(t.mx4_repacked)
    for (f in type<KqFmt>) {
        if (kq_sb(f)) {
            arch |> serialize_raw(t.kq[int(f)].mr)
        }
    }
    arch |> serialize_raw(t.wcls_fmt)
    arch |> serialize_raw(t.emb_fmt)
    arch |> serialize_raw(t.ple_emb_fmt)
    arch |> serialize(t.site_scale)
    arch |> serialize(t.exps_scale)
    arch |> serialize_raw(t.router_off)
    arch |> serialize_raw(t.shexp_gate_off)
    arch |> serialize_raw(t.moe_router_scale_off)
    arch |> serialize_raw(t.moe_down_scale_off)
    arch |> serialize_raw(t.rms_pre_ffn2_off)
    arch |> serialize_raw(t.rms_post_ffn1_off)
    arch |> serialize_raw(t.rms_post_ffn2_off)
    arch |> serialize_raw(t.router_b_off)
    arch |> serialize_raw(t.exp_probs_off)
    arch |> serialize_raw(t.web1_off)
    arch |> serialize_raw(t.web2_off)
    arch |> serialize_raw(t.web3_off)
    arch |> serialize_raw(t.sinks_off)
    arch |> serialize_raw(t.wsh1_off)
    arch |> serialize_raw(t.wsh2_off)
    arch |> serialize_raw(t.wsh3_off)
    arch |> serialize_raw(t.wcls_off)
    arch |> serialize_raw(t.cls_q8)
    arch |> serialize_raw(t.emb_q8)
    arch |> serialize_raw(t.emb_q8_off)
    arch |> serialize_raw(t.emb_kq_off)
    arch |> serialize_raw(t.quant)
    arch |> serialize_raw(t.dn_conv_off)
    arch |> serialize_raw(t.dn_dt_off)
    arch |> serialize_raw(t.dn_a_off)
    arch |> serialize_raw(t.dn_norm_off)
    arch |> serialize_raw(t.dn_ba_f32)
    arch |> serialize_raw(t.dn_betaf_off)
    arch |> serialize_raw(t.dn_alphaf_off)
    arch |> serialize_raw(t.dn_grouped)
    arch |> serialize_raw(t.mtp_ehproj_off)
    arch |> serialize_raw(t.mtp_ehproj_fmt)
    arch |> serialize_raw(t.mtp_enorm_off)
    arch |> serialize_raw(t.mtp_hnorm_off)
    arch |> serialize_raw(t.mtp_headnorm_off)
    arch |> serialize_raw(t.mtp_hc_head_norm_off)
    arch |> serialize_raw(t.mtp_hc_head_down_off)
    arch |> serialize_raw(t.mtp_hc_head_up_off)
    arch |> serialize_raw(t.hc_norm_off)
    arch |> serialize_raw(t.hc_inject_off)
    arch |> serialize_raw(t.hc_head_norm_off)
    arch |> serialize_raw(t.hc_head_down_off)
    arch |> serialize_raw(t.hc_head_up_off)
    arch |> serialize_raw(t.ngram_type)
    arch |> serialize_raw(t.ngram_rows)
    arch |> serialize_raw(t.ngram_row_bytes)
    arch |> serialize_raw(t.ngram_shard_rows)
    arch |> serialize_raw(t.ple_key_off)
    arch |> serialize_raw(t.ple_val_off)
    arch |> serialize_raw(t.ple_nkey_off)
    arch |> serialize_raw(t.ple_nquery_off)
    arch |> serialize_raw(t.ple_nconv_off)
    arch |> serialize_raw(t.ple_conv_off)
}

//! the 6 deliberate skips: blocks, image_map, image_bytes, ngram_map, ngram_map_bytes (the image holds the table itself),
//! nextn_ask (the lane and the identity carry it); the plane table counts as ONE field.
let IMAGE_META_FIELDS = 86 + 6

// the tokenizer's tripwires: the SentencePiece backend's six serialized meta fields + its three
// derived tables (lookup, pair_merge, bkey_id); the BPE backend's eight (merge_rank rides as the
// merges array) + its three (lookup, pair_merge, cpt_id)
let private TOKENIZER_META_FIELDS = 3
let private SPM_META_FIELDS = 6 + 3
let private BPE_META_FIELDS = 8 + 3

//! Count of meta-carried fields of any struct: non-arrays plus string arrays (those cannot
//! be raw planes — see serialize_strings). Pair with a per-type field-count constant to
//! tripwire an explicit serialize_image_meta list against struct growth.
def count_meta_fields(var t) : int {
    var n = 0
    apply(t) $ [unused_argument(name, field)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            static_if (typeinfo is_string(field[0])) {
                n++
            }
        } static_elif (!typeinfo safe_has_field < borrowed_plane > (field)) {
            n++   // a borrowed plane is a section, not a meta field
        }
    }
    return n
}

//! The reflected-layout fingerprint the image header pins beside IMAGE_VERSION: every field's
//! name + full type name + byte size in order, recursing into struct fields and array-element
//! structs — any meta-closure shape change refuses by name; IMAGE_VERSION covers behavior.
def layout_fingerprint(var t) : uint64 {
    let d = build_string() $(var w) {
        layout_describe(t, w)
    }
    return hash(d)
}

def private layout_describe(var t; var d : StringBuilderWriter) {
    apply(t) $(name : string; var field) {
        d |> write("{name}:{typeinfo typename(field)}:{typeinfo sizeof(field)};")
        static_if (typeinfo is_struct(field)) {
            layout_describe(field, d)
            d |> write("^")   // close the nesting so sibling boundaries stay unambiguous
        } static_elif (typeinfo is_dim(field)) {
            static_if (typeinfo is_struct(field[0])) {   // a scalar table's line above is its whole shape
                layout_describe(field[0], d)   // one element's shape stands for the table
                d |> write("^")
            }
        } static_elif (typeinfo is_array(field)) {
            layout_describe_elem(field, d)
        }
    }
}

// an array field's ELEMENT struct also serializes element-wise — its shape is load-bearing
def private layout_describe_elem(var a : array<auto(TT)>; var d : StringBuilderWriter) {
    static_if (typeinfo is_struct(type<TT>)) {
        unsafe {   //! the zeroed value: a nested carrier's initializer chain overflows the init script's stack, and only the type is read
            var tmp : TT
            layout_describe(tmp, d)
            d |> write("^")
            delete tmp
        }
    }
}

//! Model's post-read fix-up: blocks re-bind from the registry. Deliberately NOT resolve_arch —
//! its configure would clobber serialized gguf overrides with the arch's fallbacks. Public for
//! the same `_::` reason as serialize_image_meta.
def image_post_load(var t : Model) {
    rebind_arch_blocks(t, t.arch)
}

// long_ forms: a plane past 2 GiB (voxtral-mini qblob = 3.6 G elements) does not fit the int32 rail
def private write_plane(var w : ImgWriter; var sections : array<ImgSection>;
                        name : string; var field : array<auto(TT)>) {
    if (empty(field) || !w.ok) {
        return
    }
    let nbytes = uint64(long_length(field)) * uint64(typeinfo sizeof(field[0]))
    // >=256 MB only: a per-plane rate separates systemic cost from stalls, and small models stay quiet
    write_section(w, sections, name, nbytes, 256ul * 1024ul * 1024ul, "") $ {
        unsafe {
            w_append(w, addr<void?>(field[0]), nbytes)
        }
    }
}

//! One plane section of `nbytes`, page-aligned, the bytes `fill` appends: a failed write logged and left out of the table,
//! a written one logged with its rate from `rate_from` bytes up (`how` names what produced the bytes) and pushed to `sections`
def private write_section(var w : ImgWriter; var sections : array<ImgSection>; name : string; nbytes, rate_from : uint64; how : string;
                          fill : block<() : void>) {
    let at = w_page(w)
    let ts = ref_time_ticks()
    invoke(fill)
    if (!w.ok) {
        to_log(LOG_ERROR, "dasLLAMA image: plane '{name}' failed writing {int64(nbytes)} bytes at offset {int64(at)} - disk full? image save aborted\n")
        return
    }
    lane_stage_since("{PLANES_STAGE}/3 planes held in memory", ts, int64(nbytes))
    if (nbytes >= rate_from) {
        let ms = int64(get_time_usec(ts)) / 1000l
        let mb = int64(nbytes) >> 20l
        to_log(LOG_INFO, "dasLLAMA image:   plane {name} {mb} MB {how}in {ms} ms = {ms > 0l ? mb * 1000l / ms : 0l} MB/s\n")
    }
    sections |> push(ImgSection(name = name, off = at, bytes = nbytes))
}

//! THE image build — every prepared image in the process comes out of this walk, whichever sink it lands in: planes
//! page-aligned raw (borrowed back at load), everything else archived. `plane` gets first refusal on each plane by name;
//! `consume` frees each owned plane as it lands; `beside` is the path the image publishes at, whose source the header stamps.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-page-alignment"), arch(at = "../ARCHITECTURE_IMAGE.md#dlim-meta-head"),
    arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness"),
    arch(at = "../ARCHITECTURE_IMAGE.md#image-kq-table-sb-only"),
    arch(at = "../ARCHITECTURE_ENGINE_FORMATS.md#model-plane-table-dim")]
def private build_image(var t; dst, beside : string; in_mem : bool; extra : uint64;
                        tag : string; quant : string; consume : bool; layout : uint64;
                        plane : block<(name : string; var w : ImgWriter; var sections : array<ImgSection>) : bool>) : ImgWriter {
    // one config snapshot serves the meta embed AND the header hash — they must agree
    let dcfg = image_config_for(tag, quant)
    let ident = image_identity_of(dcfg, tag)
    var fend = 0ul
    var meta_off = 0ul
    var meta_bytes = 0ul
    var nsections = 0
    var meta <- new MemSerializer()
    var warch = Archive(reading = false, stream = meta)
    var sections : array<ImgSection>
    let ts_meta = ref_time_ticks()
    _::serialize_image_meta(warch, t)
    lane_stage_since("{SAVE_STAGE}/3 meta serialize", ts_meta, 0l)
    to_log(LOG_INFO, "dasLLAMA image: meta serialize {get_time_usec(ts_meta) / 1000}ms\n")
    var scalar_blob <- meta->extractData()
    unsafe {
        delete meta
    }
    let total = image_total_bytes(t, uint64(long_length(scalar_blob)) + SECTION_TABLE_SLACK) + extra
    let ts_open = ref_time_ticks()
    var w = in_mem ? w_open_mem(total) : w_open(dst, total)
    lane_stage_since("{SAVE_STAGE}/4 open + reserve", ts_open, int64(total))
    if (w.ok) {
        w_zeros(w, uint64(IMAGE_PAGE))   // page 0: header placeholder — stored once the walk knows it
        let ts_planes = ref_time_ticks()
        // a failed write ends the walk: nothing after it is written, and nothing is consumed - the model stays whole for the fallback
        apply(t) $(name : string; var field) {
            if (!w.ok) {
                return
            }
            static_if (typeinfo is_array(field)) {
                static_if (!typeinfo is_string(field[0])) {   // string arrays ride the meta blob
                    if (!invoke(plane, name, w, sections) && w.ok) {
                        write_plane(w, sections, name, field)
                    }
                    // lock_count != 0 is a BORROWED view over some other image — never ours to free
                    if (w.ok && consume && lock_count(field) == 0) {
                        delete field
                    }
                }
            } static_elif (typeinfo is_dim(field)) {
                for (el, i in field, count()) {
                    let fmt = unsafe(reinterpret<KqFmt>(uint8(i)))
                    if (!kq_sb(fmt) || !w.ok) {
                        continue
                    }
                    apply(el) $(iname : string; var ifield) {
                        static_if (typeinfo is_array(ifield)) {
                            let pname = kq_plane_name(fmt, iname)
                            if (!invoke(plane, pname, w, sections) && w.ok) {
                                write_plane(w, sections, pname, ifield)
                            }
                            if (w.ok && consume && lock_count(ifield) == 0) {
                                delete ifield
                            }
                        }
                    }
                }
            } static_elif (typeinfo safe_has_field < image_planes > (field)) {
                // a staging plane-group: the hook gets the same first refusal here as at the top level
                apply(field) $(iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        if (!invoke(plane, "{name}.{iname}", w, sections) && w.ok) {
                            write_plane(w, sections, "{name}.{iname}", ifield)
                        }
                        if (w.ok && consume) {
                            delete ifield
                        }
                    }
                }
            } static_elif (typeinfo safe_has_field < image_map > (field)) {
                apply(field) $(iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        static_if (!typeinfo is_string(ifield[0])) {
                            if (w.ok) {
                                write_plane(w, sections, "{name}.{iname}", ifield)
                            }
                            if (w.ok && consume && lock_count(ifield) == 0) {
                                delete ifield
                            }
                        }
                    }
                }
            }
        }
        lane_stage_since(PLANES_STAGE, ts_planes, int64(w.cur))
        let planes_ms = int64(get_time_usec(ts_planes)) / 1000l
        let planes_mb = int64(w.cur) >> 20l
        to_log(LOG_INFO, "dasLLAMA image: planes write {planes_ms}ms ({planes_mb} MB at {planes_ms > 0l ? planes_mb * 1000l / planes_ms : 0l} MB/s)\n")
        if (w.dwrite_h != null) {
            // stage vs syscall vs unaccounted: what neither accounts for was spent outside the writer
            let copy_ms = int64(unsafe(dwrite_stat(w.dwrite_h, 0))) / 1000000l
            let write_ms = int64(unsafe(dwrite_stat(w.dwrite_h, 1))) / 1000000l
            let direct_mb = int64(unsafe(dwrite_stat(w.dwrite_h, 2))) >> 20l
            let bounce_mb = int64(unsafe(dwrite_stat(w.dwrite_h, 3))) >> 20l
            to_log(LOG_INFO, "dasLLAMA image:   writer split: stage {copy_ms}ms ({bounce_mb} MB bounced), syscall {write_ms}ms ({direct_mb} MB direct), unaccounted {planes_ms - copy_ms - write_ms}ms\n")
            lane_stage_add("{PLANES_STAGE}/x the writer's staging copies, all planes", int64(unsafe(dwrite_stat(w.dwrite_h, 0))), bounce_mb << 20l)
            lane_stage_add("{PLANES_STAGE}/y the writer's device writes, all planes (its own thread)", int64(unsafe(dwrite_stat(w.dwrite_h, 1))), (bounce_mb + direct_mb) << 20l)
        }
        var smeta <- new MemSerializer()
        var sarch = Archive(reading = false, stream = smeta)
        var m_ident = ident
        var m_cfg = dlim_config_json(dcfg)
        sarch |> serialize(m_ident)
        sarch |> serialize(m_cfg)
        sarch |> serialize(sections)
        var meta_blob <- smeta->extractData()
        meta_blob |> push_from(scalar_blob)
        nsections = length(sections)
        meta_off = w.cur
        meta_bytes = uint64(long_length(meta_blob))
        if (meta_bytes > 0ul) {   // never empty in practice — the section table always rides here
            unsafe {
                w_append(w, addr<void?>(meta_blob[0]), meta_bytes)
            }
        }
        fend = w_page(w)
        delete meta_blob
        unsafe {
            delete smeta
        }
        delete sections
    }
    delete scalar_blob
    let ts_close = ref_time_ticks()
    w.ok = w_close(w)
    lane_stage_since("{SAVE_STAGE}/6 close (the tail, the cut to size)", ts_close, 0l)
    let ts_hdr = ref_time_ticks()
    if (w.ok) {
        var hdr : array<uint8>
        hdr |> resize(int(IMAGE_HEADER_BYTES))
        store_at(hdr, 0, IMAGE_MAGIC)
        store_at(hdr, 4, uint(IMAGE_VERSION))
        store_at(hdr, 8, uint(IMAGE_PAGE))
        store_at(hdr, 12, uint(nsections))
        store_at(hdr, 16, meta_off)
        store_at(hdr, 24, meta_bytes)
        store_at(hdr, 32, fend)
        store_at(hdr, 40, hash(ident))
        store_at(hdr, 48, layout)
        let source = image_source_beside(beside)
        store_at(hdr, int(IMAGE_STAMP_AT), image_source_stamp(source))
        store_head_record(hdr, image_lane_head(beside, source), source)
        w.ok = w_header(w, dst, hdr)
        if (!w.ok) {
            to_log(LOG_ERROR, "dasLLAMA image: '{dst}' header write failed - image build aborted\n")
        }
        delete hdr
    }
    lane_stage_since("{SAVE_STAGE}/7 header (the source stamp, the patch of page 0)", ts_hdr, 0l)
    w.cur = fend   // the image's true extent, for whoever maps or adopts it
    assert(!w.ok || total - fend <= IMAGE_RESERVE_SLACK, "dasLLAMA image: the reserve exceeds what the image wrote")
    return w
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-publish")]
def private promote_tmp(tmp_path : string; path : string; built : bool; want_bytes : uint64) : bool {
    var ok = built
    if (!ok) {
        to_log(LOG_ERROR, "dasLLAMA image: the save of '{path}' lost a write or its open - disk full or over quota? the save declines\n")
    } else {
        // an ENOSPC that only surfaces at close still leaves a short file — check what landed
        var st : FStat
        if (!stat(tmp_path, st) || st.size != want_bytes) {
            to_log(LOG_ERROR, "dasLLAMA image: '{tmp_path}' is {int64(st.size)} bytes on disk, expected {int64(want_bytes)} - disk full? image save aborted\n")
            ok = false
        }
    }
    if (!ok) {
        // a failed OPEN never created the file, so only warn about a tmp that is actually there
        if (stat(tmp_path).is_valid && !remove(tmp_path)) {
            to_log(LOG_WARNING, "dasLLAMA image: orphaned tmp '{tmp_path}' could not be removed - clean it up by hand\n")
        }
        return false
    }
    if (rename(tmp_path, path)) {
        return true
    }
    remove(path)
    if (!rename(tmp_path, path)) {
        if (!remove(tmp_path)) {
            to_log(LOG_WARNING, "dasLLAMA image: orphaned tmp '{tmp_path}' could not be removed - clean it up by hand\n")
        }
        return false
    }
    return true
}

// per-writer name: concurrent savers must not clobber each other; last rename wins, same content
[arch(at = "../ARCHITECTURE_IMAGE.md#image-publish")]
def private tmp_name_for(path : string) : string =>
    "{path}.{ref_time_ticks()}{IMAGE_TMP_SUFFIX}"  // clock: control — unique temp-name suffix, not timing

let private IMAGE_TMP_SUFFIX = ".tmp"

let private TMP_STALE_S = 3600l   //! a temp file this long unwritten has no live writer

//! Removes the image temp files beside `stem` - names that start with its file name, carry `.dlim.` and end in the
//! temp suffix - that have gone `min_age_s` seconds unwritten; `stem` is an image path or the gguf every lane's image is named from.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-publish")]
def sweep_image_tmps(stem : string; min_age_s : int64) : tuple<removed : int; freed : int64> {
    let folder = dir_name(stem)
    let base = base_name(stem)
    let now = int64(get_clock())   // clock: control — a temp file's age decides its removal
    var stale : array<string>
    dir(folder) $(name) {
        if (name |> starts_with(base) && name |> ends_with(IMAGE_TMP_SUFFIX) && find(name, ".dlim.") >= 0) {
            let full = path_join(folder, name)
            let st = stat(full)
            if (st.is_valid && !st.is_dir && now - int64(st.mtime) >= min_age_s) {
                stale |> push(full)
            }
        }
    }
    var swept : tuple<removed : int; freed : int64>
    for (full in stale) {
        let bytes = int64(stat(full).size)
        if (remove(full)) {
            swept.removed++
            swept.freed += bytes
            to_log(LOG_WARNING, "dasLLAMA image: removed '{full}' ({bytes >> 20l} MB) - a temp file an earlier save left behind\n")
        } else {
            to_log(LOG_WARNING, "dasLLAMA image: could not remove the stale temp file '{full}' - in use by a live writer?\n")
        }
    }
    return swept
}

def private save_image_to_file(var t; path : string; extra : uint64; tag : string; quant : string; layout : uint64;
                               plane : block<(name : string; var w : ImgWriter; var sections : array<ImgSection>) : bool>) : bool {
    let ts_sweep = ref_time_ticks()
    sweep_image_tmps(path, TMP_STALE_S)
    lane_stage_since("{SAVE_STAGE}/1 sweep of stale temp files", ts_sweep, 0l)
    let tmp_path = tmp_name_for(path)
    let w = build_image(t, tmp_path, path, false, extra, tag, quant, false, layout, plane)
    let ts_publish = ref_time_ticks()
    let published = promote_tmp(tmp_path, path, w.ok && !image_write_faulted(w.cur), w.cur)
    lane_stage_since("{SAVE_STAGE}/8 publish (the rename)", ts_publish, 0l)
    return published
}

// a finished chunk to disk, header and all — one append, no patch pass (page 0 is already stored)
def private write_chunk(base : void?; bytes : uint64; path : string) : bool {
    sweep_image_tmps(path, TMP_STALE_S)
    let tmp_path = tmp_name_for(path)
    var w = w_open(tmp_path, bytes)
    let ts = ref_time_ticks()
    w_append(w, base, bytes)
    let ok = w_close(w)
    if (ok) {
        let mb = int64(bytes) >> 20l
        let ms = int64(get_time_usec(ts)) / 1000l
        to_log(LOG_INFO, "dasLLAMA image: chunk written in {ms} ms ({mb} MB at {ms > 0l ? mb * 1000l / ms : 0l} MB/s)\n")
    }
    return promote_tmp(tmp_path, path, ok, bytes)
}

//! Serialize a loaded weight-carrying struct as a prepared image on disk (see build_image).
def save_image(var t; path : string; tag : string = ""; quant : string = "q8") : bool {
    return save_image_to_file(t, path, 0ul, tag, quant, layout_fingerprint(t)) $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
        return false
    }
}

//! Model entry point (the AudioTower one is load_audio_tower's cache in dasllama_audio).
//! `tag` names the flavor (METAL_IMAGE_TAG for blob-only metal-flavor models, "" planar).
def save_model_image(var t : Model; path : string; tag : string = ""; quant : string = "q8") : bool =>
    save_image(t, path, tag, quant)

//! the planes a streaming save sizes as empty and fills from the gguf mapping - the quant halves the loader streams
def private streamed_q_planes() : array<string> {
    var names <- [for (f in type<KqFmt>); kq_plane_name(f, "q"); where kq_sb(f)]
    names |> push("qblob")
    names |> push("mblob")
    names |> push("q51q")
    names |> push("iq4nl32q")
    names |> push("q4032q")
    names |> push("q5032q")
    names |> push("mxq")
    names |> push_from([for (f in [KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b, KqFmt.q20, KqFmt.q10]); "{f}q"])
    return <- names
}

//! what a section of `n` bytes a plane hook streams adds to the image's reserve: the bytes up to a whole page, nothing when empty
[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def section_bytes(n : int64) : uint64 => n > 0l ? pad_to_page(uint64(n)) : 0ul

def private stream_extra_bytes(t : Model; jobs : array<FillJob>) : uint64 {
    var extra = 0ul
    for (fname in streamed_q_planes()) {
        extra += section_bytes(stream_plane_bytes(t, jobs, fname))
    }
    return extra
}

var private g_vk_mint_walk_writer : ImgWriter?           //! the writer the walk's entries stream into, for the length of one vkblob plane
var private g_vk_mint_meta : GGUFMeta const?
var private g_vk_mint_bytes : uint8 const?
var private g_vk_mint_nbytes = 0l
var private g_vk_mint_streamed_model : Model const?      //! the streamed model: its offsets and flags shape every job's view
var private g_vk_mint_jobs : array<FillJob>
var private g_vk_mint_job_view = Model()           //! the last span's view - an entry's pieces (a token table's rows) share one transcode
var private g_vk_mint_view_run : array<int>        //! the jobs the view spans, ascending; empty = no view
var private g_vk_mint_view_rebase = 0l
var private g_vk_mint_walked = false
var private g_vk_mint_declined = false             //! the walk declined this load's mint: no lane is written, the load fails
var private g_vk_mint_why = ""                     //! why the walk declined, for the load's failure
var private g_vk_mint_decline_reason = ""          //! the first reason the gather hook could not feed the walk, read after it

def private vk_mint_release() {
    delete g_vk_mint_job_view
    g_vk_mint_view_run |> clear()
    delete g_vk_mint_jobs
    g_vk_mint_walk_writer = null
    g_vk_mint_meta = null
    g_vk_mint_bytes = null
    g_vk_mint_streamed_model = null
}

//! the mint's state before a cold load's saves: no walk ran, nothing declined
def private vk_mint_reset() {
    vk_mint_release()
    g_vk_mint_walked = false
    g_vk_mint_declined = false
    g_vk_mint_why = ""
}

//! whether this save mints through the walk: the tag is the armed tier's bake tag, and no earlier save of this load declined
def private vk_mint_arm_walk(tag : string) : bool {
    g_vk_mint_walked = false
    return !empty(tag) && !g_vk_mint_declined && tag == moe_gpu_bake_tag()
}

//! only an overrun panics - a dead memory-chunk writer; a file writer a lost write killed drops the rest of the walk and the save declines at the publish
def private vk_mint_sink(p : void?; nbytes : uint64) {
    if (!g_vk_mint_walk_writer.ok && g_vk_mint_walk_writer.chunk_base != null) {
        panic("dasLLAMA image: the {moe_gpu_backend_name()} lane's device twin overran the image's reserve mid-walk - the sizing is wrong, see the error above")
    }
    if (g_vk_mint_walk_writer.ok && g_vk_mint_walk_writer.chunk_base == null && image_write_faulted(g_vk_mint_walk_writer.cur + nbytes)) {
        g_vk_mint_walk_writer.ok = false
    }
    let ts_sink = ref_time_ticks()
    w_append(*g_vk_mint_walk_writer, p, nbytes)
    lane_stage_since("{VK_WALK_STAGE}/e writer (staging copy + wait on the device)", ts_sink, int64(nbytes))
    if (g_vk_mint_walk_writer.cur >> 32ul != g_vk_mint_census_gb4) {   //! a census every 4 GB of the twin written: what the mint holds while it streams
        g_vk_mint_census_gb4 = g_vk_mint_walk_writer.cur >> 32ul
        to_log(LOG_INFO, "dasLLAMA image:   mint census at {g_vk_mint_walk_writer.cur >> 20ul} MB written: das heap {int64(heap_bytes_allocated()) >> 20l} MB, host-visible buffers {moe_gpu_host_bytes() >> 20l} MB\n")
    }
}

var private g_vk_mint_census_gb4 = 0ul

let private SAVE_STAGE = "4 save"
let private PLANES_STAGE = "4 save/5 planes"
let private VK_WALK_STAGE = "4 save/5 planes/1 vkblob walk"
let private NGRAM_STREAM_STAGE = "4 save/5 planes/2 ngram_tab stream"
let private LANE_ARM_STAGE = "6 lane arm"

def private same_run(a, b : array<int>) : bool
    => length(a) == length(b) && !empty(a) && a[0] == b[0] && a[length(a) - 1] == b[length(b) - 1]

//! the view over the run of streamed jobs holding `n` elements of `f`'s plane at `woff`, in the file's order, kept while the
//! next entry sits in the same run; false = no such run
def private vk_mint_view_at(f : KqFmt; woff, n : int64) : bool {
    var run <- stream_job_span(*g_vk_mint_streamed_model, g_vk_mint_jobs, f, woff, n)
    if (empty(run)) {
        return false
    }
    if (!same_run(run, g_vk_mint_view_run)) {
        delete g_vk_mint_job_view
        g_vk_mint_job_view = Model()
        let ts_view = ref_time_ticks()
        let clock0 = gguf_source_clock()
        g_vk_mint_view_rebase = stream_job_view(*g_vk_mint_meta, unsafe(temp_array(g_vk_mint_bytes, g_vk_mint_nbytes, type<uint8>)),
            *g_vk_mint_streamed_model, g_vk_mint_jobs, run, g_vk_mint_job_view)
        lane_stage_since_net_of_source(VK_WALK_STAGE, "b transcode {f}", ts_view, 0l, clock0)
        delete g_vk_mint_view_run
        g_vk_mint_view_run <- run
    }
    delete run
    return true
}

//! a Q8_0 entry split straight off the file's blocks; false where the run holding it is not Q8_0 on disk
[mint_only(description = "this converts a Q8_0 entry's file blocks into a discrete home's quant and halfword scale planes")]
def private vk_mint_split_q8(woff, n : int64; var wq : array<uint8>; var ws : array<uint8>) : bool {
    var run <- stream_job_span(*g_vk_mint_streamed_model, g_vk_mint_jobs, KqFmt.q8, woff, n)
    let direct = stream_run_q8_on_disk(*g_vk_mint_meta, g_vk_mint_jobs, run)
    if (direct) {
        let ts_split = ref_time_ticks()
        let clock0 = gguf_source_clock()
        stream_run_split_q8(*g_vk_mint_meta, unsafe(temp_array(g_vk_mint_bytes, g_vk_mint_nbytes, type<uint8>)), g_vk_mint_jobs, run,
            woff, n, wq, ws)
        lane_stage_since_net_of_source(VK_WALK_STAGE, "c q8 split off the file's blocks", ts_split, n, clock0)
    }
    delete run
    return direct
}

[arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint"), unused_argument(disk), mint_only(description = "this converts one region of the source into a discrete home's device layout")]
def private vk_mint_gather_hook(fmt : int; woff, n, rows, slice_rows : int64;
                                var wq : array<uint8>; var ws : array<uint8>; disk : bool) : bool {
    let f = kq_fmt_of_slot(fmt)
    return true if (f == KqFmt.q8 && vk_mint_split_q8(woff, n * rows, wq, ws))
    if (!vk_mint_view_at(f, woff, n * rows)) {
        if (empty(g_vk_mint_jobs)) {
            return false   // no streaming plan: the planes are whole in RAM, and the layout gather reads them
        }
        // an entry shape the mint does not know: the walk runs to its end over a zero stand-in and the mint declines after it
        if (empty(g_vk_mint_decline_reason)) {
            g_vk_mint_decline_reason = "the mint cannot gather {f} at element {woff} ({n}x{rows}) off the gguf - no run of streamed jobs holds it, an entry shape the mint does not know"
        }
        vk_mint_zero_view(f, woff, n * rows)
    }
    if (f == KqFmt.nv4) {
        for (sl in range64(rows / slice_rows)) {
            let at = woff + sl * slice_rows * n
            g_vk_mint_job_view.site_scale[site_scale_key(f, at - g_vk_mint_view_rebase)] = site_scale(*g_vk_mint_streamed_model, f, at)
        }
    }
    //! the view is in the file's order: a q8 entry gathers at one row a group and no bias, cut into the parallel slice
    let srows = f == KqFmt.q8 ? q8_gather_slice(rows) : slice_rows
    let ts_gather = ref_time_ticks()
    layout_gather_dispatch(g_vk_mint_job_view, f, woff - g_vk_mint_view_rebase, n, rows, srows, wq, ws)
    lane_stage_since("{VK_WALK_STAGE}/d gather {f}", ts_gather, long_length(wq) + long_length(ws))
    return true
}

//! a view of zeroed planes standing in for `n` elements of `f`'s plane at `woff`, so a walk the mint cannot feed still runs to its end
def private vk_mint_zero_view(f : KqFmt; woff, n : int64) {
    delete g_vk_mint_job_view
    g_vk_mint_job_view = Model()
    g_vk_mint_view_run |> clear()
    g_vk_mint_view_rebase = woff
    g_vk_mint_job_view.quant = g_vk_mint_streamed_model.quant
    let units = n / kq_elems(f) + kq_sgroup(f)
    let paired = kq_plane_pair(g_vk_mint_job_view, f) $(@exact_size var q : array<uint8>; @exact_size var s : array<uint8>) {
        q |> reserve_resize(units * kq_qsb(f))
        s |> reserve_resize(kq_sbytes(f, units))
    }
    if (!paired) {
        g_vk_mint_job_view.qblob |> reserve_resize(n)
        g_vk_mint_job_view.qscales |> reserve_resize(n / Q8_BLOCK_ELEMS + 1l)
    }
}

[arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def private vk_mint_planned_bytes(var t : Model) : uint64 {
    let twin = vulkan_mint_measure() $ {
        moe_gpu_upload_resident(t)
    }
    var bytes = section_bytes(twin.bytes) + section_bytes(twin.entries * int64(typeinfo sizeof(type<VkPlanEntry>)))
    if (t.planes_trimmed) {
        let emb = trim_emb_plane_bytes(t)
        bytes += section_bytes(emb.q) + section_bytes(emb.s)
    }
    return bytes
}

def private vk_mint_plane(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; name : string; var w : ImgWriter;
                          var sections : array<ImgSection>; jobs : array<FillJob>) : bool {
    if (!g_vk_mint_walked) {   // at the first plane's turn, before any planar family: the plan decides what the families' turns write
        g_vk_mint_walked = true
        vk_mint_walk(m, bytes, t, w, sections, jobs)
    }
    return name == "vkblob" || (t.planes_trimmed && trim_plane_dropped(name))   // written at the walk; dropped: no section, the field maps back empty
}

//! why the trimmed lane cannot be minted off this walk, "" where it can: the plan must sit whole in the driver's arena and the
//! token table must be written in device layout off its jobs, or off the planes the load left whole
def private vk_mint_trim_decline(var t : Model; jobs : array<FillJob>) : string {
    let why = trim_plan_decline(t, moe_gpu_resident_active())
    if (!empty(why)) {
        return why
    }
    return vk_mint_emb_decline(t, jobs, true)
}

//! the token table written into `t.embq` / `t.embs` in device layout straight off the gguf, as the walk's gathers write an entry -
//! nothing for a tied table where `tied_once` (the image's classifier entry holds it); "" where it wrote or nothing writes
[arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint"), mint_only(root = true, description = "this mints the token table into the device layout straight off the gguf")]
def private vk_mint_emb_decline(var t : Model; jobs : array<FillJob>; tied_once : bool) : string {
    let why = trim_emb_decline(t)
    return why if (!empty(why))
    return "" if (!(t.emb_q8 || emb_kq(t)) || (tied_once && trim_emb_tied(t)))
    return "the load streamed no job the token table's rows ride" if (empty(jobs))
    let r = trim_emb_region(t)
    let dim = t.config.dim
    let vocab = t.config.vocab_size
    g_vk_mint_decline_reason = ""
    var wq, ws : array<uint8>
    vk_mint_gather_hook(int(r.f), r.off, dim, vocab, vocab, wq, ws, true)
    delete t.embq
    delete t.embs
    t.embq <- wq
    t.embs <- ws
    return g_vk_mint_decline_reason
}

//! the gather hook's source for a walk over `t`: the gguf mapping, the plan-load's jobs and their regions, no view staged
//! and no decline said
def private vk_mint_source_set(m : GGUFMeta; bytes : array<uint8> | #; t : Model; jobs : array<FillJob>) {
    unsafe {
        g_vk_mint_meta = addr(m)
        g_vk_mint_bytes = addr(bytes[0])
        g_vk_mint_nbytes = long_length(bytes)
        g_vk_mint_streamed_model = addr(t)
    }
    g_vk_mint_jobs := jobs
    g_vk_mint_view_run |> clear()
    g_vk_mint_decline_reason = ""
}

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def private vk_mint_tensor_order(m : GGUFMeta; t : Model; jobs : array<FillJob>) : array<int> {
    var order : array<int>
    var seen : array<bool>
    seen |> reserve(length(m.tensors))
    seen |> resize(length(m.tensors))
    vulkan_mint_measured_asks() $(asks) {
        for (a in asks) {
            var run <- stream_job_span(t, jobs, kq_fmt_of_slot(a.fmt), a.woff, a.n)
            for (i in run) {
                let ti = gguf_find_tensor(m, jobs[i].name)
                if (ti >= 0 && !seen[ti]) {
                    seen[ti] = true
                    order |> push(ti)
                }
            }
            delete run
        }
    }
    delete seen
    return <- order
}

[arch(at="../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint"), mint_only(root = true, description = "this mints a discrete home's lane off the gguf")]
def private vk_mint_walk(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; var w : ImgWriter;
                         var sections : array<ImgSection>; jobs : array<FillJob>) {
    let at = w_page(w)
    let ts = ref_time_ticks()
    g_vk_mint_walk_writer = unsafe(addr(w))
    vk_mint_source_set(m, bytes, t, jobs)
    var order <- vk_mint_tensor_order(m, t, jobs)
    vulkan_mint_begin(@@vk_mint_gather_hook, @@vk_mint_sink)
    gguf_with_read_ahead(order) $ {
        moe_gpu_upload_resident(t)
    }
    vulkan_mint_end()
    delete order
    lane_stage_since(VK_WALK_STAGE, ts, int64(w.cur - at))
    let ts_take = ref_time_ticks()
    let took = vulkan_bake_take(t)
    lane_stage_since("{VK_WALK_STAGE} then: the plan taken", ts_take, 0l)
    let ts_emb = ref_time_ticks()
    var declined = g_vk_mint_decline_reason
    if (!empty(declined)) {
        // the gather hook's answer stands: the walk ran to its end over a zero stand-in
    } elif (!took) {
        declined = "the GPU walk placed nothing, and the lane has nothing to serve from"
    } else {
        declined = vk_mint_trim_decline(t, jobs)
    }
    lane_stage_since("{VK_WALK_STAGE} then: the token table", ts_emb, 0l)
    vk_mint_release()
    if (!empty(declined)) {
        to_log(LOG_ERROR, "dasLLAMA image: the {moe_gpu_backend_name()} mint declined - {declined}; this save is abandoned\n")
        delete t.vkplan
        delete t.vkblob
        delete t.embq
        delete t.embs
        g_vk_mint_declined = true
        g_vk_mint_why = declined
        w.ok = false
        return
    }
    if (took) {
        let ms = int64(get_time_usec(ts)) / 1000l
        let mb = int64(w.cur - at) >> 20l
        to_log(LOG_INFO, "dasLLAMA image:   plane vkblob {mb} MB minted off the gguf in {ms} ms ({length(t.vkplan)} entries)\n")
        sections |> push(ImgSection(name = "vkblob", off = at, bytes = w.cur - at))
    }
}

//! Writes the page-aligned section `name` that `fill` streams and pushes it to `sections`. A fill that
//! fails, or writes other than `want` bytes (a short plane maps back as a silently truncated borrow),
//! kills the sink so the tmp never gets promoted; the abort lines name `fail`, `writer` and `plan`, and the sink's `what`
def private w_stream_section(var w : ImgWriter; var sections : array<ImgSection>; name, fail, writer, plan, what : string;
                             want : int64; fill : block<() : bool>) {
    let at = w_page(w)
    if (!invoke(fill)) {
        to_log(LOG_ERROR, "dasLLAMA image: {fail} failed - image {what} aborted\n")
        w.ok = false
    }
    if (w.ok && w.cur - at != uint64(want)) {
        to_log(LOG_ERROR, "dasLLAMA image: {writer} wrote {int64(w.cur - at)} bytes, {plan} {want} - image {what} aborted\n")
        w.ok = false
    }
    sections |> push(ImgSection(name = name, off = at, bytes = w.cur - at))
}

//! what a streaming mint adds to the eager walk: the GPU lane's walk armed and the bytes past the eager planes
struct private StreamSave {
    vk_mint : bool
    extra : uint64
}

//! The two streaming sinks' prologue
def private stream_save_prologue(var t : Model; jobs : array<FillJob>; tag : string) : StreamSave {
    let vk_mint = vk_mint_arm_walk(tag)
    let ts_plan = ref_time_ticks()
    let vk_extra = vk_mint ? vk_mint_planned_bytes(t) : 0ul
    lane_stage_since("{SAVE_STAGE}/2 plan (a measuring walk)", ts_plan, int64(vk_extra))
    let planar_extra = vk_mint && t.planes_trimmed ? 0ul : stream_extra_bytes(t, jobs)   // a trimmed lane writes no streamed family
    let trimmed = vk_mint && t.planes_trimmed
    let ngram = ngram_stream_source().bytes   //! the n-gram table left on the mapping is sized here, the field being empty
    let added = planar_extra + vk_extra + section_bytes(ngram)
    let skipped = stream_skipped_bytes(t, trimmed)
    assert(added >= skipped, "dasLLAMA image: the sections a save skips outweigh the ones it adds")
    return StreamSave(vk_mint = vk_mint, extra = added - skipped)
}

def private plane_bytes(field) : int64 {
    static_if (typeinfo is_array(field)) {
        static_if (!typeinfo is_string(field[0])) {
            return long_length(field) * int64(typeinfo sizeof(field[0]))
        }
    }
    return 0l
}

def private kq_trim_dropped_bytes(field) : uint64 {
    var bytes = 0ul
    static_if (typeinfo is_dim(field)) {
        for (el, i in field, count()) {
            let fmt = kq_fmt_of_slot(i)
            apply(el) $(iname : string; var ifield) {
                if (kq_sb(fmt) && trim_plane_dropped(kq_plane_name(fmt, iname))) {
                    bytes += section_bytes(plane_bytes(ifield))
                }
            }
        }
    }
    return bytes
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def private stream_skipped_bytes(var t : Model; trimmed : bool) : uint64 {
    var skipped = 0ul
    return skipped if (!trimmed)
    apply(t) $(name : string; var field) {
        if (trim_plane_dropped(name)) {
            skipped += section_bytes(plane_bytes(field))
        }
        skipped += kq_trim_dropped_bytes(field)
    }
    return skipped
}

//! One plane's turn in either streaming sink: the GPU lane's planes and a streamed plane write here and answer
//! true; false hands the plane to the eager walk. `what` is the sink's verb in its abort lines
def private stream_plane_turn(m : GGUFMeta; bytes : array<uint8> | #; var t : Model; name : string; var w : ImgWriter;
                              var sections : array<ImgSection>; jobs : array<FillJob>; regs : array<StreamReg>;
                              ss : StreamSave; what : string) : bool {
    if (ss.vk_mint && vk_mint_plane(m, bytes, t, name, w, sections, jobs)) {
        return true
    }
    if (name == "ngram_tab" && ngram_stream_source().bytes > 0l) {
        let src = ngram_stream_source()
        let ts_ngram = ref_time_ticks()
        let clock0 = gguf_source_clock()
        w_stream_section(w, sections, name, "n-gram table", "ngram_tab plane", "the gguf says", what, src.bytes) $ {
            gguf_stream_tensor_raw_no_read_ahead(m, bytes, src.ti) $(p : void?; nb : uint64) {
                let ts_stream = ref_time_ticks()
                var write_ns = 0l
                stream_ngram_table(p, int64(nb), g_env_engine.prefetch) $(gp : void?; gnb : int64) {
                    let ts_sink = ref_time_ticks()
                    w_append(w, gp, uint64(gnb))
                    write_ns += get_time_nsec(ts_sink)
                    lane_stage_since("{NGRAM_STREAM_STAGE}/e writer (staging copy off the mapping + wait on the device)", ts_sink, gnb)
                }
                lane_stage_add("{NGRAM_STREAM_STAGE}/a groups read ahead and touched (the next group's read rides a job)", get_time_nsec(ts_stream) - write_ns, int64(nb))
            }
            return true
        }
        lane_stage_since(NGRAM_STREAM_STAGE, ts_ngram, src.bytes)
        lane_stage_book_source(NGRAM_STREAM_STAGE, clock0)
        return true
    }
    let want = stream_plane_bytes(t, jobs, name)
    if (want <= 0l) {
        return false   // not a streamed plane — the walk writes it from RAM
    }
    w_stream_section(w, sections, name, "streamed fill of plane '{name}'", "streamed plane '{name}'", "plan says", what, want) $ {
        return fill_stream_plane(m, bytes, t, name, jobs, regs) $(p : void?; nb : uint64) { w_append(w, p, nb) }
    }
    return true
}

//! save_image's STREAMING form (Model-only): planes with recorded FillJobs are transcoded from the
//! gguf mapping straight into the image and never materialize in RAM; empty `jobs` degrades to the
//! eager walk exactly. Call from load_gguf_streaming's block — m/bytes must still be alive.
def save_model_image_streaming(var t : Model; m : GGUFMeta; bytes : array<uint8> | #;
                               var jobs : array<FillJob>; path : string; tag : string = ""; quant : string = "q8") : bool {
    var regs : array<StreamReg>
    stream_collect_regions(t, regs)
    let ss = stream_save_prologue(t, jobs, tag)
    let ok = save_image_to_file(t, path, ss.extra, tag, quant, layout_fingerprint(t)) $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
        return stream_plane_turn(m, bytes, t, name, w, sections, jobs, regs, ss, "save")
    }
    delete regs
    return ok
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-page-alignment")]
def private borrow_plane(bp : uint8 const?; msize : uint64; path : string;
                         by_name : table<string; ImgSection>; var ok : bool&;
                         name : string; var field : array<auto(TT)>) {
    let esz = uint64(typeinfo sizeof(field[0]))
    let s = image_section(by_name, msize, path, name, esz, " (esz {esz})", ok)
    if (s.found) {
        unsafe {
            _builtin_make_temp_array_i64(field, reinterpret<void?>(bp + int64(s.sec.off)), int64(s.sec.bytes / esz))
        }
    }
}

//! the table's section `name` when it is page-aligned inside the `msize` mapping in whole `esz`-byte elements; a malformed
//! one declines through `ok`, its line carrying `detail`; `found` false for a section the table does not name
def private image_section(by_name : table<string; ImgSection>; msize : uint64; path, name : string; esz : uint64; detail : string;
                          var ok : bool&) : tuple<found : bool; sec : ImgSection> {
    if (!key_exists(by_name, name)) {
        return (found = false, sec = ImgSection())
    }
    let sec = by_name?[name] ?? ImgSection()
    if (sec.off % uint64(IMAGE_PAGE) != 0ul || sec.bytes > msize || sec.off > msize - sec.bytes || sec.bytes % esz != 0ul) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - section '{name}' at {sec.off}+{sec.bytes}{detail} is malformed\n")
        ok = false
        return (found = false, sec = sec)
    }
    return (found = true, sec = sec)
}

def private bind_plane_section(bp : uint8 const?; msize : uint64; path : string;
                               by_name : table<string; ImgSection>; var ok : bool&;
                               name : string; var pl) {
    let s = image_section(by_name, msize, path, name, 1ul, "", ok)
    return if (!s.found)
    let sec = s.sec
    if (!_::plane_bind(pl, bp, int64(sec.off), int64(sec.bytes))) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - section '{name}' is {sec.bytes} bytes, not a whole number of elements\n")
        ok = false
    }
}

//! THE image parse — the only way a prepared image becomes a struct, mapped .dlim or chunk this
//! process just built alike: plane fields borrow `base` in place, the archive blob restores
//! everything else. false = decline (the caller owns `base` and releases it either way).
[arch(at = "../ARCHITECTURE_IMAGE.md#dlim-meta-head"),
    arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-backend-order"),
    arch(at = "../ARCHITECTURE_IMAGE.md#image-kq-table-sb-only"),
    arch(at = "../ARCHITECTURE_ENGINE_FORMATS.md#model-plane-table-dim")]
def private parse_image(base : void?; msize : uint64; path : string; var t; tag : string; quant : string) : bool {
    select_matmul_backend_for_load_()
    var bp = unsafe(reinterpret<uint8 const?>(base))
    let baked_version = int(read_u32(bp, 4l))
    if (read_u32(bp, 0l) != IMAGE_MAGIC || baked_version != IMAGE_VERSION
            || read_u32(bp, 8l) != uint(IMAGE_PAGE)) {
        // a version mismatch makes the meta layout unknowable, so this arm names raw fields, not the baked identity
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - size {msize} magic {read_u32(bp, 0l)} version {read_u32(bp, 4l)} (want {IMAGE_VERSION}) page {read_u32(bp, 8l)}\n")
        return false
    }
    let nsections = int(read_u32(bp, 12l))
    let meta_off = read_u64(bp, 16l)
    let meta_bytes = read_u64(bp, 24l)
    let file_bytes = read_u64(bp, 32l)
    // the INT_MAX cap bounds the int() casts below; addr(meta_blob[0]) needs a nonzero resize
    if (file_bytes != msize || meta_bytes == 0ul || meta_bytes > msize || meta_off > msize - meta_bytes || meta_bytes > uint64(INT_MAX)) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - header says {file_bytes} bytes / meta {meta_off}+{meta_bytes}, mapped {msize}\n")
        return false
    }
    var head_ident = ""
    if (read_meta_head(bp, meta_off, meta_bytes) $(var harch : Archive) { harch |> serialize(head_ident); }) {
        refuse_other_home_image(path, head_ident, tag)
    }
    if (read_u64(bp, 48l) != layout_fingerprint(t)) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - meta layout fingerprint {read_u64(bp, 48l)} vs this build's {layout_fingerprint(t)} (a struct in the meta closure changed shape) - regenerate from the source\n")
        return false
    }
    let want_ident = image_identity(tag, quant)
    if (read_u64(bp, 40l) != hash(want_ident)) {
        var baked_ident = ""
        let read = read_meta_head(bp, meta_off, meta_bytes) $(var harch : Archive) {
            harch |> serialize(baked_ident)
        }
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - baked for '{read ? baked_ident : "(unreadable)"}', this run is '{want_ident}'\n")
        return false
    }
    let source = image_source_beside(path)
    if (image_source_moved(bp, source)) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - '{source}' is not the source it was minted from; the load mints it again\n")
        return false
    }
    if (image_head_moved(bp, msize, path, source, true)) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - it was not minted with the split head that rides this load; the load mints it again\n")
        return false
    }
    var meta_blob : array<uint8>
    meta_blob |> reserve(int(meta_bytes))
    meta_blob |> resize(int(meta_bytes))
    unsafe {
        memcpy(addr(meta_blob[0]), reinterpret<void?>(bp + int64(meta_off)), meta_bytes)
    }
    var meta <- new MemSerializer(meta_blob)
    var rarch = Archive(reading = true, stream = meta)
    var baked_ident = ""
    var baked_cfg = ""
    rarch |> serialize(baked_ident)
    rarch |> serialize(baked_cfg)
    var sections : array<ImgSection>
    rarch |> serialize(sections)
    // silently-absent sections would leave planes EMPTY, indistinguishable from legitimately-empty ones
    if (length(sections) != nsections) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - header says {nsections} sections, meta carries {length(sections)}\n")
        delete sections
        delete meta_blob
        unsafe {
            delete meta
        }
        return false
    }
    var by_name <- {for (sec in sections); sec.name => sec}
    g_parsed_vkblob = by_name?["vkblob"] ?? ImgSection()
    // duplicate names would overwrite table entries and borrow the wrong plane
    if (length(by_name) != length(sections)) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - {length(sections)} sections carry duplicate names\n")
        delete by_name
        delete sections
        delete meta_blob
        unsafe {
            delete meta
        }
        return false
    }
    _::serialize_image_meta(rarch, t)
    // MemSerializer fails silently (lastError, no panic), so decline here - before post_load panics on garbage and before any plane borrows
    if (!meta->OK()) {
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - meta blob is truncated/corrupt ({meta->getLastError()})\n")
        delete t   // half-deserialized, all owned — nothing is borrowed yet
        delete meta_blob
        delete sections
        delete by_name
        unsafe {
            delete meta
        }
        return false
    }
    _::image_post_load(t)
    var ok = true
    apply(t) $(name : string; var field) {
        static_if (typeinfo is_array(field)) {
            static_if (!typeinfo is_string(field[0])) {   // string arrays ride the meta blob
                borrow_plane(bp, msize, path, by_name, ok, name, field)
            }
        } static_elif (typeinfo is_dim(field)) {
            for (el, i in field, count()) {
                let fmt = unsafe(reinterpret<KqFmt>(uint8(i)))
                if (!kq_sb(fmt)) {
                    continue
                }
                apply(el) $(iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        borrow_plane(bp, msize, path, by_name, ok, kq_plane_name(fmt, iname), ifield)
                    }
                }
            }
        } static_elif (typeinfo safe_has_field < borrowed_plane > (field)) {
            bind_plane_section(bp, msize, path, by_name, ok, name, field)
        } static_elif (typeinfo safe_has_field < image_map > (field)) {
            // the nested image_map stays null: the OUTER struct owns this mapping
            apply(field) $(iname : string; var ifield) {
                static_if (typeinfo is_array(ifield)) {
                    static_if (!typeinfo is_string(ifield[0])) {
                        borrow_plane(bp, msize, path, by_name, ok, "{name}.{iname}", ifield)
                    }
                } static_elif (typeinfo safe_has_field < borrowed_plane > (ifield)) {
                    bind_plane_section(bp, msize, path, by_name, ok, "{name}.{iname}", ifield)
                }
            }
        }
    }
    delete meta_blob
    delete sections
    delete by_name
    unsafe {
        delete meta
    }
    static_if (typeinfo safe_has_field < embq > (t)) {
        let tied_why = ok ? trim_emb_alias_cls(t) : ""   //! a trimmed lane's tied table is the classifier's baked entry, viewed
        if (!empty(tied_why)) {
            to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - {tied_why}\n")
            ok = false
        }
    }
    if (!ok) {
        // image_map is not set yet, so the finalizer forgets the borrows and leaves the backing to the caller
        delete t
        return false
    }
    vk_image_source_forget(base)
    t.image_map = base
    t.image_bytes = msize
    static_if (typeinfo safe_has_field < nextn_ask > (t)) {
        t.nextn_ask = nextn_head_ask()   //! the identity it matched spells the ask
    }
    return true
}

//! Map a prepared image off disk and parse it: plane fields become borrowed views over the
//! mapping (the finalizer forgets them and unmaps). false = absent / wrong identity / wrong
//! version — the caller regenerates from gguf. Same `_::` contract as save_image.
def load_image(path : string; var t; tag : string = ""; quant : string = "q8") : bool {
    if (!stat(path).is_valid) {
        return false
    }
    var msize = 0ul
    var base : void?
    unsafe {
        base = fmap_open(path, addr(msize))
    }
    if (base == null || int64(msize) < IMAGE_HEADER_BYTES) {
        // fmap_open declines with null (vanished file, mmap failure, >size_t on 32-bit)
        to_log(LOG_WARNING, "dasLLAMA image: '{path}' declined - cannot map ({msize} bytes)\n")
        if (base != null) {
            unsafe(fmap_close(base, msize))
        }
        return false
    }
    if (g_env_engine.prefetch_image) {
        let ts_pf = ref_time_ticks()
        if (unsafe(prefetch_map(base, msize))) {
            to_log(LOG_INFO, "dasLLAMA image: prefetch read {int64(msize >> 20ul)} MB in {get_time_usec(ts_pf) / 1000} ms\n")
        }
    }
    if (parse_image(base, msize, path, t, tag, quant)) {
        vk_image_source_set(path, int64(g_parsed_vkblob.off), int64(g_parsed_vkblob.bytes), base)
        static_if (typeinfo safe_has_field < ngram_tab > (t)) {
            if (long_length(t.ngram_tab) > 0l) {
                touch_ngram_table(unsafe(addr<void?>(t.ngram_tab[0])), long_length(t.ngram_tab), !g_env_engine.prefetch_image)
            }
        }
        return true
    }
    unsafe(fmap_close(base, msize))
    return false
}

//! the vkblob section the last parse found, for the file source a mapped load names (empty where the image carries none)
var private g_parsed_vkblob : ImgSection

// on a decline the chunk is freed; on success the carrier's finalizer releases it like a mapping
def private adopt_image(base : void?; msize : uint64; src : string; var t; tag : string; quant : string) : bool {
    if (parse_image(base, msize, src, t, tag, quant)) {
        vk_image_source_clear()   //! a chunk has no file to read from
        return true
    }
    image_chunk_free(base)
    return false
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-sizing-exactness")]
def private chunk_rail(var t; var out; save_to : string; extra : uint64; tag : string; quant : string;
                       plane : block<(name : string; var w : ImgWriter; var sections : array<ImgSection>) : bool>) : bool {
    let ts = ref_time_ticks()
    var w = build_image(t, "", save_to, true, extra, tag, quant, true, layout_fingerprint(out), plane)
    if (!w.ok) {
        if (w.chunk_base == null) {
            return false
        }
        image_chunk_free(w.chunk_base)
        if (g_vk_mint_declined) {
            return false   // the mint declined at the first plane's turn, before any plane was consumed: the model is whole
        }
        panic("dasLLAMA: the image build failed after it began consuming the model - see the error above")
    }
    to_log(LOG_INFO, "dasLLAMA image: built in memory in {get_time_usec(ts) / 1000} ms ({int64(w.cur) >> 20l} MB)\n")
    let written = save_to != "" && write_chunk(w.chunk_base, w.cur, save_to)
    if (save_to != "" && !written) {
        to_log(LOG_WARNING, "dasLLAMA image: could not write '{save_to}' - this run still serves the image it built\n")
    }
    if (!adopt_image(w.chunk_base, w.cur, save_to != "" ? save_to : "<in-memory image>", out, tag, quant)) {
        panic("dasLLAMA: the image this process just built would not parse back - see the decline above")
    }
    if (written && g_parsed_vkblob.bytes > 0ul) {   //! the lane just written lays out as the chunk does: the expert cache reads its misses off it at once
        vk_image_source_set(save_to, int64(g_parsed_vkblob.off), int64(g_parsed_vkblob.bytes), w.chunk_base)
    }
    return true
}

//! THE cold load: build `t`'s image once into one page-aligned chunk, optionally write it to
//! `save_to`, then serve `out` from that chunk — the same borrowed-plane struct the mapped rail
//! yields. `t`'s planes free as they land, so this never holds two copies; `t` ends up spent.
def image_from_carrier(var t; var out; save_to : string; tag : string = ""; quant : string = "q8") : bool {
    return chunk_rail(t, out, save_to, 0ul, tag, quant) $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
        return false
    }
}

//! image_from_carrier's STREAMING form: a plane with a recorded FillJob is transcoded from the
//! gguf mapping DIRECTLY into the image and never becomes a model plane — the difference between
//! peaking at one copy of the model and two. Call inside load_gguf_streaming's block.
def image_from_model_streaming(var t : Model; var out : Model; m : GGUFMeta; bytes : array<uint8> | #;
                               var jobs : array<FillJob>; save_to : string;
                               tag : string = ""; quant : string = "q8") : bool {
    var regs : array<StreamReg>
    stream_collect_regions(t, regs)
    let ss = stream_save_prologue(t, jobs, tag)
    let ok = chunk_rail(t, out, save_to, ss.extra, tag, quant) $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
        return stream_plane_turn(m, bytes, t, name, w, sections, jobs, regs, ss, "build")
    }
    delete regs
    return ok
}

//! Whether a cold build persists its image. Off = build it in memory and serve that, leaving no
//! .dlim behind; every load then mints again, so on by default. The lever (`set_image_save`), else `DASLLAMA_IMAGE_SAVE`.
[lever(name = image_save)]
def image_save_enabled : bool => g_env_engine.image_save

var g_image_destination = ""   //! the one sink a mint under `with_image_destination` writes; "" = the lane's path beside the source

//! Whether a mint writes the file at `img`: the lane's path under the save switch, or the destination the converter named.
def image_sink_writes(img : string) : bool => img != "" && (image_save_enabled() || img == g_image_destination)

//! Every mint inside `blk` writes its image to `out` alone; an empty `out` names no destination, and `blk` runs as any load does.
//! The destination is put back however `blk` leaves, a panic inside included (`with_put_back`)
[arch(at = "../ARCHITECTURE_IMAGE.md#image-destination")]
def with_image_destination(out : string; blk : block<() : void>) {
    let prev = g_image_destination
    g_image_destination = out
    with_put_back($ {
        g_image_destination = prev
    }) {
        invoke(blk)
    }
}

//! The cold half of a cached load, for any carrier: turn the freshly-loaded `m` into its prepared image and put the image-served struct in `out`.
//! With a target path the FILE is the handoff (`m` is dropped between write and map); without one the image is built in memory. `m` is spent.
//! True only when the FILE was written: only then may the caller reap its lane.
def cache_via_image(var m; var out; img : string; tag : string = ""; quant : string = "q8") : bool {
    return cache_via_image_(m, out, img, tag, quant) $(name : string; var w : ImgWriter; var sections : array<ImgSection>) {
        return false
    }
}

//! cache_via_image for a carrier whose MINT form differs from its SERVED form: `st` carries owned
//! plane arrays, `out` comes back borrowing the image. A staging struct is not servable, so a
//! build that cannot produce an image panics rather than handing anything back.
def cache_via_image_staged(var st; var out; img : string; tag : string = ""; quant : string = "q8") : bool {
    return cache_via_image_staged_hooked(st, out, img, 0ul, tag, quant) $ [unused_argument(name, w, sections)] (name : string;
                                                                                                                var w : ImgWriter; var sections : array<ImgSection>) {
        return false
    }
}

//! cache_via_image_staged with the walk's plane hook exposed plus a pre-sized `extra` for the
//! bytes the hook streams — the streamed mints serve their big planes straight from the source
//! mapping. True only when the FILE was written: only then may the caller reap its lane.
def cache_via_image_staged_hooked(var st; var out; img : string; extra : uint64; tag : string; quant : string;
                                  plane : block<(name : string; var w : ImgWriter; var sections : array<ImgSection>) : bool>) : bool {
    if (image_sink_writes(img)) {
        let ts = ref_time_ticks()
        if (save_image_to_file(st, img, extra, tag, quant, layout_fingerprint(out), plane)) {
            map_written_image(st, out, img, tag, quant, ts)
            return true
        }
        to_log(LOG_WARNING, "dasLLAMA: could not write '{img}' - building the image in memory instead\n")
    }
    if (!chunk_rail(st, out, "", extra, tag, quant, plane)) {
        panic("dasLLAMA: could not build the prepared image in memory - there is no other form to serve")
    }
    return false
}

//! Parse a prepared image its host holds in memory (`ARCHITECTURE_IMAGE.md#image-borrowed-memory`): the carrier's planes
//! borrow `base` in place and its finalizer releases nothing. false = wrong identity or version, as `load_image`.
[arch(at = "../ARCHITECTURE_IMAGE.md#image-borrowed-memory")]
def load_image_memory(base : void?; bytes : uint64; var t; tag : string = ""; quant : string = "q8") : bool {
    if (base == null || int64(bytes) < IMAGE_HEADER_BYTES) {
        to_log(LOG_WARNING, "dasLLAMA image: {IMAGE_IN_MEMORY} declined - {bytes} bytes at {intptr(base)}\n")
        return false
    }
    require_image_on_page(base)
    return borrow_parsed_image(base, bytes, t, tag, quant)
}

//! `t` parsed over the bytes at `base`, which is then one more borrower of them; false where the parse declines
def private borrow_parsed_image(base : void?; bytes : uint64; var t; tag, quant : string) : bool {
    return false if (!parse_image(base, bytes, IMAGE_IN_MEMORY, t, tag, quant))
    image_backing_borrow(base)
    return true
}

//! `load_through_image` for an image its host holds in memory, of the family whose lanes start with `prefix`: it parses on
//! the lane the image was baked on or panics, and nothing is minted, written or collected. `describe` words the loaded
//! carrier for the log line.
[unused_argument(carrier)]
def load_through_memory(base : void?; bytes : uint64; prefix, who : string; carrier : auto(T);
                        describe : block<(t : T) : string>) : T -const {
    apply_box_profile_runtime()
    let ts_img = ref_time_ticks()
    let lane = image_memory_lane(base, bytes, prefix, who)
    var t = T()
    if (!borrow_parsed_image(base, bytes, t, lane, "q8")) {
        panic("dasLLAMA: {IMAGE_IN_MEMORY} is not a prepared {who} image for this box/knobs (identity {image_identity(lane)})")
    }
    let ms = get_time_usec(ts_img) / 1000
    to_log(LOG_INFO, "dasLLAMA {who}: lane {lane} ({invoke(describe, t)}) - the image its host holds in memory, {int64(bytes >> 20ul)} MB, parsed in {ms} ms\n")
    return <- t
}

//! The one carrier load (`carrier` = `type<T>`): a named `.dlim` maps or panics; else the lane's image maps when `accept`
//! takes it, or `mint` builds `out` through `img` ("" with the rail off) and says whether the FILE was written - only that
//! reaps the lane. `check` vets every carrier handed back against its file; `who`/`source` name image and source in logs.
[unused_argument(carrier)]
def load_through_image(path, tag, who, source : string; carrier : auto(T);
                       mint : block<(img : string; var out : T) : bool>; accept : block<(t : T) : bool>;
                       check : block<(t : T; src : string) : void>) : T -const {
    if (path |> ends_with(".dlim")) {
        apply_box_profile_runtime()
        let ts_img = ref_time_ticks()
        var t = T()
        if (!load_image(path, t, tag)) {
            refuse_moved_source(path)
            panic("dasLLAMA: '{path}' is not a prepared {who} image for this box/knobs (identity {image_identity(tag)}) - regenerate it from the {source}")
        }
        to_log(LOG_INFO, "dasLLAMA: prepared {who} image mapped in {get_time_usec(ts_img) / 1000} ms - {path}\n")
        invoke(check, t, path)
        return <- t
    }
    var img = ""
    let to_destination = !empty(g_image_destination)
    if (to_destination) {
        img = g_image_destination
    } elif (g_env_engine.image) {
        apply_box_profile_runtime()
        img = image_path_for(path, tag)
        let ts_img = ref_time_ticks()
        var t = T()
        if (load_image(img, t, tag) && invoke(accept, t)) {
            to_log(LOG_INFO, "dasLLAMA: prepared {who} image mapped in {get_time_usec(ts_img) / 1000} ms - {img}\n")
            invoke(check, t, img)
            return <- t
        }
        delete t
    }
    var built = T()
    if (invoke(mint, img, built) && !to_destination) {
        dlim_gc_stale(path, tag)
    }
    invoke(check, built, img != "" ? img : path)
    return <- built
}

//! The staged-mint line: a staging holds its whole source widened in RAM, so a source at or past 1 GiB is refused.
let STAGED_MINT_CAP = 1073741824ul

//! Panics `who: '<path>' is N MB - at or past the 1 GiB staged-mint line; <hint>` where the source at `path` is at or past
//! ``STAGED_MINT_CAP``.
def refuse_staged_source_past_cap(path, who, hint : string) {
    let size = stat(path).size
    if (size >= STAGED_MINT_CAP) {
        panic("{who}: '{path}' is {int64(size / 1048576ul)} MB - at or past the 1 GiB staged-mint line; {hint}")
    }
}

//! load_through_image for a staged carrier: `stage` reads the source into its mint-side staging, and the mint is
//! `cache_via_image_staged`.
[unused_argument(carrier)]
def load_staged_image(path, tag, who, source : string; carrier : auto(T); stage : block<() : auto(S)>;
                      accept : block<(t : T) : bool>; check : block<(t : T; src : string) : void>) : T -const {
    return <- load_through_image(path, tag, who, source, type<T>, $(img : string; var out : T) {
        var inscope st <- invoke(stage)
        return cache_via_image_staged(st, out, img, tag)
    }, accept, check)
}

//! load_staged_image taking every mapped image of the lane, with no plane check.
[unused_argument(carrier)]
def load_staged_image(path, tag, who, source : string; carrier : auto(T); stage : block<() : auto(S)>) : T -const {
    return <- load_staged_image(path, tag, who, source, type<T>, stage, $ [unused_argument(t)] (t : T) => true,
                                $ [unused_argument(t, src)] (t : T; src : string) {})
}

//! A staging carrier's finalizer body: a staging owns every array and struct field it holds outright, so all are freed.
def delete_staging(var st) {
    apply(st) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            delete field
        } static_elif (typeinfo is_struct(field)) {
            delete field
        }
    }
}

def private cache_via_image_(var m; var out; img : string; tag : string; quant : string;
                             plane : block<(name : string; var w : ImgWriter; var sections : array<ImgSection>) : bool>) : bool {
    if (!image_sink_writes(img)) {
        if (!chunk_rail(m, out, "", 0ul, tag, quant, plane)) {
            out <- m   // nolint:PERF030 — `out` is the caller's fresh destination (the cache_via_image contract); m is spent
        }
        return false
    }
    let ts = ref_time_ticks()
    if (!save_image_to_file(m, img, 0ul, tag, quant, layout_fingerprint(out), plane)) {
        to_log(LOG_WARNING, "dasLLAMA: could not write '{img}' - serving the carrier as loaded\n")
        out <- m   // nolint:PERF030 — `out` is the caller's fresh destination (the cache_via_image contract); m is spent
        return false
    }
    map_written_image(m, out, img, tag, quant, ts)
    return true
}

//! the image just written to `img` from `src`: the write time logged, `src` released, `out` mapped back from the file -
//! a written image that will not map back panics
def private map_written_image(var src; var out; img, tag, quant : string; ts : int64) {
    to_log(LOG_INFO, "dasLLAMA: prepared image written in {get_time_usec(ts) / 1000} ms - {img}\n")
    delete src
    if (!load_image(img, out, tag, quant)) {
        panic("dasLLAMA: '{img}' was just written and verified, and will not map back - see the decline above")
    }
}

//! `load_model_cached` on the CPU home whatever GPU home is asked (`with_cpu_home_`)
def load_model_on_cpu_home_(path : string; mode : QuantMode) : Model => <- cpu_flavor_value() $() : Model => <- load_model_cached(path, mode)

[arch(at = "../ARCHITECTURE_IMAGE.md#image-interp-load"), arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def private guard_interp_gguf_load(path : string) {
    if (jit_enabled() || is_standalone_exe() || aot_kernels_linked()) {
        return
    }
    var st : FStat
    if (!stat(path, st) || int64(st.size) <= 4_294_967_296l) {
        return
    }
    if (g_env_engine.allow_interp_load) {
        to_log(LOG_WARNING, "dasLLAMA: interpreted gguf load of {int64(st.size) >> 20l} MB - expect minutes per GB (DASLLAMA_ALLOW_INTERP_LOAD)\n")
        return
    }
    panic("dasLLAMA: loading a {int64(st.size) >> 30l} GB gguf without -jit runs the load transforms interpreted (an hour on big models) - run with -jit, load a prepared .dlim, or set DASLLAMA_ALLOW_INTERP_LOAD=1")
}

//! the home a trimmed lane at `path` names in a decline: the file name's lane segment, else the armed home, else "GPU" (a lane
//! saved under no name, mapped with no home armed)
def private trim_lane_home(path : string) : string {
    let lane = dlim_file_lane(path)
    return lane if (!empty(lane))
    return moe_gpu_home_word()
}

//! the image tag of the home a load asks - "" (the CPU's) for a `planar_only` load or inside the CPU-home scope, Metal's under a
//! Metal mode, else the asked discrete home's lane tag (`moe_gpu_bake_tag`: "" with no GPU home asked)
[arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#image-own-home")]
def asked_image_tag(planar_only : bool = false) : string {
    return "" if (planar_only || cpu_flavor_pinned())
    return METAL_IMAGE_TAG if (get_metal_mode() != MetalMode.off)
    return moe_gpu_bake_tag()
}

//! Model entry point — see load_image (`tag` = the flavor, like save_model_image); the tag defaults to the asked home's, so another
//! home's image refuses before its meta is read
def load_model_image(path : string; var t : Model; tag : string = asked_image_tag(); quant : string = "q8") : bool {
    if (!load_image(path, t, tag, quant)) {
        return false
    }
    if (t.planes_trimmed) {
        let why = resident_trim_decline(t)
        if (!empty(why)) {
            vulkan_bake_disarm()
            panic("dasLLAMA: '{path}' is a {trim_lane_home(path)} lane the whole-model driver does not serve this run ({why}; {trim_lane_run_knobs()} sit outside the lane's identity) - the home serves its own lane or fails the load")
        }
    }
    // after the plane borrows: the PLE tripwire and the MoE gather both need bound planes
    ple_check_table(t, "prepared image '{path}'")
    moe_gpu_upload_lane(t, path)
    return true
}

var private g_gguf_live_loads = 0l   //! the ggufs loaded live onto a discrete home since the process began

//! the ggufs the live streamed load served since the process began
def gguf_live_loads() : int64 => g_gguf_live_loads

//! whether `t` was loaded live off a gguf - no planar plane, no image, no baked plan - so its re-arm streams the file again
def gguf_live_loaded(t : Model) : bool
    => t.planes_trimmed && t.image_map == null && empty(t.vkplan) && !empty(rearm_source(model_planes_key(t)).path)

//! the GPU walk over `t` with every region gathered off the gguf mapping (`gm`, `gbytes`) through the mint's hook and placed on
//! the device as the walk goes: no plan collected, no sink. "" where the whole-model driver armed and every host layer streams
[mint_only(root = true, description = "this mints a discrete home's regions off the gguf mapping as the live load places them")]
def private gguf_live_walk(t : Model; gm : GGUFMeta; gbytes : array<uint8>; jobs : array<FillJob>) : string {
    vk_mint_source_set(gm, gbytes, t, jobs)
    vulkan_live_begin(@@vk_mint_gather_hook)
    moe_gpu_upload_resident(t)
    vulkan_live_end()
    var why = g_vk_mint_decline_reason
    if (empty(why) && !moe_gpu_resident_active()) {
        why = "the whole-model driver did not arm (the decline line above)"
    }
    if (empty(why)) {
        why = trim_stream_decline(t)
    }
    return why
}

//! `path` loaded onto the armed discrete home with no weight plane built on the host: the plan-load records every plane's
//! jobs, the GPU walk gathers each region off the gguf mapping through the mint's hook and places it on the device, and `out`
//! keeps what a trimmed lane keeps. "" where it served, else why the home cannot serve the model so - `out` untouched
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load")]
def private load_gguf_live(path : string; mode : QuantMode; var out : Model; via : string) : string {
    var mt = Model()
    var jobs : array<FillJob>
    var why = ""
    let ts = ref_time_ticks()
    vk_mint_reset()
    let ran = load_gguf_streaming(path, mode, mt, jobs, false) $(gm : GGUFMeta; gbytes : array<uint8>) {
        if (empty(jobs)) {
            why = "the load streams no plane of this model"
            return false
        }
        if (ngram_stream_source().bytes > 0l) {   //! the n-gram table the image would carry raw, copied off the mapping
            gguf_read_tensor_raw(gm, gbytes, "per_layer_token_embd.weight", mt.ngram_tab)
        }
        why = resident_trim_decline(mt)
        return false if (!empty(why))
        mt.planes_trimmed = true
        why = gguf_live_walk(mt, gm, gbytes, jobs)
        if (empty(why)) {
            why = vk_mint_emb_decline(mt, jobs, false)   //! no image holds the classifier's entry: the host keeps its copy of the table
        }
        vk_mint_release()
        return empty(why)
    }
    delete jobs
    if (ran) {
        trim_drop_planes(mt)   //! the scale halves the plan-load read: the device holds them now
        delete mt.ple16blob   //! the card holds the projection; a re-arm reads it off the gguf again
        g_gguf_live_loads++
        rearm_source_set(model_planes_key(mt), path, 0l, 0l)
        to_log(LOG_INFO, "dasLLAMA: gguf streamed onto the {moe_gpu_backend_name()} home in {get_time_usec(ts) / 1000} ms, no plane kept on the host - {via} - {path}\n")
        delete out
        out <- mt
        return ""
    }
    moe_gpu_drop_model_()
    delete mt
    return empty(why) ? "the gguf would not open for the streamed load" : why
}

//! `gpu_slot_rearm` for a model `load_gguf_live` loaded: the tier armed at `want`, then the gguf streamed onto the device
//! again over `t`, which keeps its host half as it was. Returns "gpu:resident"; a stream that does not land fails naming why
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load")]
def gguf_live_rearm(want : GpuTierWant; t : Model) : string {
    let path = rearm_source(model_planes_key(t)).path
    gpu_tier_arm_at(want)
    var scratch = Model()
    var jobs : array<FillJob>
    var why = ""
    vk_mint_reset()
    var ran = false
    with_nextn_head_ask(t.nextn_ask) {   //! the re-parse takes the head the load took, whatever the process asks now
        ran = load_gguf_streaming(path, QuantMode.q8, scratch, jobs, false) $(gm : GGUFMeta; gbytes : array<uint8>) {
            if (scratch.config.n_layer_nextn != t.config.n_layer_nextn) {
                why = "the gguf parses to {scratch.config.n_layer_nextn} NextN layers where the loaded model holds {t.config.n_layer_nextn}"
                return false
            }
            resident_ple_rows_lend(scratch.ple16blob)   //! the projection the plan-load read off the gguf, for the walk over `t`
            why = gguf_live_walk(t, gm, gbytes, jobs)
            resident_ple_rows_drop()
            vk_mint_release()
            return empty(why)
        }
    }
    delete jobs
    delete scratch
    return "gpu:resident" if (ran)
    moe_gpu_drop_model_()   //! a walk that declined placed zeros for what it could not gather: nothing of it serves
    panic("dasLLAMA: '{path}' did not stream onto the {moe_gpu_backend_name()} home again ({empty(why) ? "the gguf would not open" : why}) - the model holds no planes to serve from")
}

//! A gguf loaded with no image read or written, inside ``with_job_que()``: an armed discrete home streams a q8 load onto the
//! card (`load_gguf_live`) or fails naming why, the CPU home serves the streamed mint built in memory, the Metal mode its
//! blob image minted in memory (a mode other than q8 fails naming it)
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-live-load"), arch(at="../ARCHITECTURE_IMAGE_LEDGER.md#live-load-non-image")]
def load_model_uncached(path : string; mode : QuantMode = QuantMode.q8) : Model {
    apply_box_profile_runtime()
    load_arm_tier()
    if (get_metal_mode() != MetalMode.off) {
        metal_refuse_quant(path, mode)
        return <- home_minted(path, true)
    }
    if (mode == QuantMode.q8 && moe_gpu_bake_tag() != "") {
        return <- discrete_live(path, mode, "the load reads and writes no image (DASLLAMA_IMAGE=0, or a load_model_uncached call)")
    }
    return <- load_cpu_unsaved(path, mode)
}

//! The CPU home's load with no image read or written: a q8 load is the streamed mint into memory - the image a save writes,
//! served from the chunk; an fp32 load widens its planes as they are read
[arch(at="../ARCHITECTURE_IMAGE_LEDGER.md#fp32-no-image")]
def private load_cpu_unsaved(path : string; mode : QuantMode) : Model {
    return <- load_model_(path, mode) if (mode != QuantMode.q8)
    apply_box_profile_runtime()
    load_arm_tier()
    return <- home_minted(path, false)
}

//! the discrete home's load of `path` with no image written, the one a q8 `load_gguf` / `load_model_` on that home serves
def private mint_discrete_live(path : string) : Model {
    apply_box_profile_runtime()
    return <- discrete_live(path, QuantMode.q8, "a load_gguf / load_model_ call reads and writes no image")
}

//! the homes' in-memory mint, the one a q8 `load_gguf` / `load_model_` with no discrete home asked serves, and the
//! discrete home's live load
[init]
def private register_home_memory_mint {
    register_home_mint(@@mint_memory)
    register_discrete_mint(@@mint_discrete_live)
}

//! what refuses `t` the Metal image: the drivers' shape gate, else the blob layout's
def private metal_refusal(t : Model) : string {
    let shape = metal_model_unserved(t)
    let layout = empty(shape) ? blob_stream_why(t) : shape
    return empty(layout) ? "the streamed plan did not mint the blob flavor" : layout
}

//! `path` minted into memory as one home's image, nothing written: the Metal home's blob flavor (`metal`), else the CPU home's
//! planar one. "" where `out` serves it, else the gate the home declined the model at, `out` empty
def private mint_memory(path : string; metal : bool; var out : Model) : string {
    var mt = Model()
    var jobs : array<FillJob>
    var why = "its file does not open"
    load_gguf_streaming(path, QuantMode.q8, mt, jobs, metal) $(gm : GGUFMeta; gbytes : array<uint8>) {
        if (metal && !mt.metal_blob) {
            why = metal_refusal(mt)
            return false
        }
        let served = image_from_model_streaming(mt, out, gm, gbytes, jobs, "", metal ? METAL_IMAGE_TAG : "")
        why = served ? "" : "the in-memory mint declined"
        return served
    }
    delete jobs
    delete mt
    return why
}

//! The Metal home's image of `path` minted into memory, nothing written: the model a Metal run serves with no image rail.
//! Panics naming the gate where the Metal home does not take the model. Call inside ``with_job_que()``.
def load_model_metal_memory(path : string) : Model {
    apply_box_profile_runtime()   // before the load, as every load does: the box's crowns and knees are the served route's
    guard_interp_gguf_load(path)
    return <- home_minted(path, true)
}

//! `path` minted as the Metal home's image and saved at `img`, then mapped into `out`: `why` "" where it serves, else the gate
//! the model failed; `lost` where the save lost a write part way, nothing written - the caller mints into memory
def private mint_metal_saved(path, img : string; var out : Model) : tuple<why : string; lost : bool> {
    var mt = Model()
    var jobs : array<FillJob>
    var why = "its file does not open"
    var lost = false
    load_gguf_streaming(path, QuantMode.q8, mt, jobs, true) $(gm : GGUFMeta; gbytes : array<uint8>) {
        if (!mt.metal_blob) {
            why = metal_refusal(mt)
            return false
        }
        lost = !save_model_image_streaming(mt, gm, gbytes, jobs, img, METAL_IMAGE_TAG)
        why = lost ? "the image save lost a write" : ""
        return !lost
    }
    delete jobs
    delete mt
    return (why = why, lost = lost) if (!empty(why))
    if (!load_image(img, out, METAL_IMAGE_TAG)) {
        panic("dasLLAMA: '{img}' was just streamed out and will not map back - see the decline above")
    }
    dlim_gc_stale(path, METAL_IMAGE_TAG)
    return (why = "", lost = false)
}

//! The gguf `path` on the Metal home: its saved metal-blob image mapped, else minted from the file - saved beside it on the
//! image rail, into memory off it. Panics naming the gate where the Metal home does not take the model: a Metal load never
//! serves the CPU's planes
def private load_model_metal(path : string) : Model {
    apply_box_profile_runtime()
    let ts_img = ref_time_ticks()
    var t = Model()
    let img = image_path_for(path, METAL_IMAGE_TAG)
    let rail = g_env_engine.image
    if (rail && load_model_image(img, t, METAL_IMAGE_TAG)) {
        to_log(LOG_INFO, "dasLLAMA: prepared image mapped in {get_time_usec(ts_img) / 1000} ms - {img}\n")
        return <- t
    }
    if (g_image_frozen) {
        panic(rail ? "dasLLAMA: no prepared image for '{path}' ({img}) and artifacts are frozen - pre-mint it"
            : "dasLLAMA: the image rail is off for '{path}' and artifacts are frozen - the oracle contract needs a prepared image")
    }
    guard_interp_gguf_load(path)
    var minted = (why = "", lost = true)   //! no save asked: the mint goes into memory
    if (rail && image_save_enabled()) {
        let ts_s = ref_time_ticks()
        minted = mint_metal_saved(path, img, t)
        if (empty(minted.why)) {
            to_log(LOG_INFO, "dasLLAMA: prepared image streamed in {get_time_usec(ts_s) / 1000} ms - {img}\n")
            return <- t
        }
        if (minted.lost) {
            to_log(LOG_WARNING, "dasLLAMA: the image save for '{path}' lost a write part way - no image is written, the mint goes into memory\n")
        }
    }
    let why = minted.lost ? mint_memory(path, true, t) : minted.why
    if (!empty(why)) {
        panic("dasLLAMA: metal mode `required`, and '{path}' has no Metal image - {why}")
    }
    return <- t
}

//! The image-cached model load — ``load_model``'s engine half, public for callers bypassing the facade. ``.dlim`` maps directly (wrong identity panics); q8-mode gguf maps/saves a prepared image (``DASLLAMA_IMAGE=0`` disables); an fp32-mode gguf takes the full parse, no image.
//! Under the Metal mode the model is the BLOB-ONLY metal flavor (CPU inference against it panics), or the load panics naming the gate the Metal home refuses it at: the mode, a planar ``.dlim``, the shape, the layout; ``planar_only`` asks the planar CPU flavor whatever home is armed.
//! Call inside ``with_job_que()``.
let private NO_LANE = "no lane maps"

//! the lane at `img_v` mapped into `t` and armed on the discrete home: `why` "" where it serves this run, `NO_LANE` where none
//! maps, else why the driver does not serve it (`t` emptied); `split` is this run's host-layer split for the mapped model
def private discrete_lane_arm(img_v, vk_tag : string; var t : Model) : tuple<why : string; split : int64> {
    let ts_arm = ref_time_ticks()
    vulkan_bake_slice_begin()
    if (!load_image(img_v, t, vk_tag)) {
        vulkan_bake_disarm()
        return (why = NO_LANE, split = 0l)
    }
    lane_stage_since("{LANE_ARM_STAGE}/1 map + parse (the n-gram table's read-ahead inside)", ts_arm, 0l)
    let ts_trim = ref_time_ticks()
    let why = t.planes_trimmed ? resident_trim_decline(t) : "the lane carries planar families beside its device twin"
    let split = resident_run_host_layers(t)
    lane_stage_since("{LANE_ARM_STAGE}/2 trim check", ts_trim, 0l)
    if (empty(why)) {
        let ts_ple = ref_time_ticks()
        ple_check_table(t, "prepared image '{img_v}'")
        lane_stage_since("{LANE_ARM_STAGE}/3 n-gram table check (its pages touched)", ts_ple, long_length(t.ngram_tab))
        let ts_up = ref_time_ticks()
        let file0 = vk_slice_file_clock()
        moe_gpu_upload_lane(t, img_v)
        lane_stage_since("{LANE_ARM_STAGE}/4 lane upload (the device twin read off the file, the driver armed)", ts_up, long_length(t.vkblob))
        let file1 = vk_slice_file_clock()
        if (file1.read_bytes != file0.read_bytes) {
            lane_stage_add("{LANE_ARM_STAGE}/4 lane upload/a lane file read", file1.read_ns - file0.read_ns, file1.read_bytes - file0.read_bytes)
        }
        let ts_end = ref_time_ticks()
        vulkan_bake_slice_end(t)
        lane_stage_since("{LANE_ARM_STAGE}/5 slice end", ts_end, 0l)
        return (why = "", split = split)
    }
    vulkan_bake_disarm()
    delete t
    return (why = why, split = split)
}

//! `path` streamed onto the armed discrete home with no image written (`load_gguf_live`), or the load fails naming why
def private discrete_live(path : string; mode : QuantMode; via : string) : Model {
    var out = Model()
    let why = load_gguf_live(path, mode, out, via)
    if (!empty(why)) {
        panic("dasLLAMA: '{path}' does not load onto the {moe_gpu_backend_name()} home - {why}")
    }
    return <- out
}

//! `path` served on the armed discrete home off its lane: the lane this run's host-layer split names maps, else the mint writes
//! it straight off the gguf and maps it; a lane this run's driver does not serve, or a model the mint writes no lane for, fails
//! the load naming why
[arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint"), arch(at = "../ARCHITECTURE_ENGINE_MEMORY.md#failed-save-restarts")]
def private load_discrete_lane(path : string; mode : QuantMode; vk_tag : string; ts_img : int64) : Model {
    let home = moe_gpu_backend_name()
    var t = Model()
    var img_v = image_path_for(path, vk_tag)
    let ts_lane = ref_time_ticks()
    delete g_lane_stages
    var r = discrete_lane_arm(img_v, vk_tag, t)
    if (r.why |> starts_with(TRIM_SPLIT_DECLINE)) {
        img_v = image_path_for(path, vk_tag, "q8", r.split)
        r = discrete_lane_arm(img_v, vk_tag, t)
    }
    if (empty(r.why)) {
        to_log(LOG_INFO, "dasLLAMA: prepared {home} image mapped in {get_time_usec(ts_img) / 1000} ms - {img_v}\n")
        lane_stage_report("load of a lane on disk", get_time_nsec(ts_lane))
        return <- t
    }
    delete g_lane_stages
    lane_stage_since("1 lane probe (no lane on disk)", ts_lane, 0l)
    if (r.why != NO_LANE) {
        panic("dasLLAMA: the {home} lane '{img_v}' maps, and the whole-model driver does not serve it this run ({r.why}; {trim_lane_run_knobs()} sit outside the lane's identity) - the {home} home serves its own lane or fails the load")
    }
    if (g_image_frozen) {
        panic("dasLLAMA: no prepared {home} image for '{path}' ({img_v}) and artifacts are frozen - pre-mint it")
    }
    guard_interp_gguf_load(path)
    if (!image_save_enabled()) {
        return <- discrete_live(path, mode, "the image save is off, so no lane is written (DASLLAMA_IMAGE_SAVE=0, or set_image_save(false) in process)")
    }
    vulkan_bake_begin()
    var mt = Model()
    var jobs : array<FillJob>
    var declined = ""
    var split_lane = ""
    var saved = false
    let ts_s = ref_time_ticks()
    var ts_save_end = 0l   // when the save ended inside the load's block: the mapping closes after it
    vk_mint_reset()
    load_gguf_streaming(path, mode, mt, jobs) $(gm : GGUFMeta; gbytes : array<uint8>) {
        lane_stage_since("2 gguf parse (the plan load)", ts_s, 0l)
        let ts_trim = ref_time_ticks()
        declined = resident_trim_decline(mt)
        lane_stage_since("3 trim check", ts_trim, 0l)
        return false if (!empty(declined))
        mt.planes_trimmed = true
        let s_img = image_path_for(path, vk_tag, "q8", resident_run_host_layers(mt))
        if (s_img != img_v) {
            img_v = s_img
            if (dlim_lane_current(s_img)) {   //! this run's split names a CURRENT lane on disk: it maps below, nothing is minted
                split_lane = s_img
                return false
            }
        }
        let ts_save = ref_time_ticks()
        saved = save_model_image_streaming(mt, gm, gbytes, jobs, img_v, vk_tag)
        lane_stage_since(SAVE_STAGE, ts_save, 0l)
        ts_save_end = ref_time_ticks()
        if (!saved && g_vk_mint_declined) {
            declined = g_vk_mint_why
        }
        return saved
    }
    if (ts_save_end != 0l) {
        lane_stage_since("4 then: the source mapping closed", ts_save_end, 0l)
    }
    let ts_drop = ref_time_ticks()
    delete jobs
    moe_gpu_drop_model_()   // the walk armed the device off `mt`, which goes next
    delete mt   // the streamed planes never became model planes; the rest goes now
    lane_stage_since("5 the mint's model dropped (its device state)", ts_drop, 0l)
    if (!empty(declined)) {
        vulkan_bake_disarm()
        panic("dasLLAMA: the {home} home cannot serve '{path}' - {declined}; no lane is written")
    }
    if (saved || !empty(split_lane)) {
        if (saved) {
            to_log(LOG_INFO, "dasLLAMA: prepared {home} image streamed in {get_time_usec(ts_s) / 1000} ms - {img_v}\n")
        }
        let ts_arm = ref_time_ticks()
        r = discrete_lane_arm(img_v, vk_tag, t)
        lane_stage_since(LANE_ARM_STAGE, ts_arm, 0l)
        if (!empty(r.why)) {
            panic("dasLLAMA: the {home} lane '{img_v}' does not serve the run that names it ({r.why})")
        }
        if (saved) {
            let ts_gc = ref_time_ticks()
            dlim_gc_stale(path, vk_tag, "q8", r.split)
            lane_stage_since("7 stale lanes collected", ts_gc, 0l)
            lane_stage_report("cold mint and load", get_time_nsec(ts_lane))
        }
        return <- t
    }
    to_log(LOG_WARNING, "dasLLAMA: the {home} lane for '{path}' was not written (the save lost a write part way) - the gguf streams onto the card\n")
    return <- discrete_live(path, mode, "the lane's save lost a write")
}

[arch(at = "../ARCHITECTURE_IMAGE.md#image-interp-load"), arch(at = "../ARCHITECTURE_IMAGE.md#image-identity-backend-order"), arch(at = "../ARCHITECTURE_IMAGE.md#dlim-meta-head"),
 arch(at = "../ARCHITECTURE_IMAGE_VULKAN.md#image-vulkan-mint")]
def load_model_cached(path : string; mode : QuantMode = QuantMode.q8;
                      planar_only : bool = false) : Model {
    if (planar_only && gpu_want_auto()) {   //! the CPU flavor asked by name: the CPU home's load, which arms nothing
        return <- cpu_flavor_value() $() : Model => <- load_model_cached(path, mode, true)
    }
    // under Metal the GPU serves through the override registries, so "no backend registered" would be a false alarm
    if (get_metal_mode() == MetalMode.off) {
        warn_gpu_backend_absent()
        gpu_home_unarmed_fail()
    }
    if (path |> ends_with(".dlim")) {
        // the one home asked: Metal, else the armed discrete home, else the CPU - another home's image refuses at its open
        apply_box_profile_runtime()
        let ts_img = ref_time_ticks()
        var t = Model()
        let asked = asked_image_tag(planar_only)
        let metal_first = asked == METAL_IMAGE_TAG
        let vk_tag = metal_first ? "" : asked
        var loaded = false
        if (vk_tag != "") {
            vulkan_bake_slice_begin()
            loaded = load_model_image(path, t, vk_tag)
            if (loaded) {
                vulkan_bake_slice_end(t)
            } else {
                vulkan_bake_disarm()
            }
        } elif (metal_first) {
            loaded = load_model_image(path, t, METAL_IMAGE_TAG)
            if (!loaded) {
                refuse_moved_source(path)
                panic("dasLLAMA: metal mode `required`, and '{path}' is not this box's metal-blob image (identity {image_identity(METAL_IMAGE_TAG)}) - the Metal home serves its metal-blob image alone; load the source gguf, which mints it")
            }
        } else {
            loaded = load_model_image(path, t, "")
        }
        if (!loaded) {
            let pk = image_peek(path)
            if (pk.valid && pk.version != IMAGE_VERSION) {
                panic("dasLLAMA: '{path}' was minted at IMAGE_VERSION {pk.version}, this build reads {IMAGE_VERSION} - re-mint it from the source gguf (dasllama-convert --config for the target build)")
            }
            refuse_moved_source(path)
            let vk_ident = vk_tag != "" ? " / {image_identity(vk_tag)}" : ""
            panic("dasLLAMA: '{path}' is not a prepared image for this box/knobs (identity {image_identity()} / {image_identity(METAL_IMAGE_TAG)}{vk_ident}) - regenerate it from the source gguf")
        }
        to_log(LOG_INFO, "dasLLAMA: prepared image mapped in {get_time_usec(ts_img) / 1000} ms - {path}\n")
        return <- t
    }
    if (!planar_only && get_metal_mode() != MetalMode.off) {
        metal_refuse_quant(path, mode)
        return <- load_model_metal(path)
    }
    if (mode == QuantMode.q8 && g_env_engine.image) {
        apply_box_profile_runtime()
        let ts_img = ref_time_ticks()
        let vk_tag = planar_only ? "" : moe_gpu_bake_tag()
        if (vk_tag != "") {
            return <- load_discrete_lane(path, mode, vk_tag, ts_img)
        }
        var t = Model()
        let img = image_path_for(path)
        if (load_model_image(img, t, "")) {
            to_log(LOG_INFO, "dasLLAMA: prepared image mapped in {get_time_usec(ts_img) / 1000} ms - {img}\n")
            return <- t
        }
        if (g_image_frozen) {
            panic("dasLLAMA: no prepared image for '{path}' ({img}) and artifacts are frozen - pre-mint it")
        }
        guard_interp_gguf_load(path)
        var mt = Model()
        var jobs : array<FillJob>
        var streamed = Model()
        var served = false
        var saved = false
        let ts_s = ref_time_ticks()
        let save = image_save_enabled()
        load_gguf_streaming(path, mode, mt, jobs) $(gm : GGUFMeta; gbytes : array<uint8>) {
            if (save) {
                saved = save_model_image_streaming(mt, gm, gbytes, jobs, img, "")
                if (!saved) {
                    to_log(LOG_WARNING, "dasLLAMA: the image save for '{path}' lost a write part way - no image is written, and the load starts again off the gguf\n")
                    return false
                }
            }
            served = saved || image_from_model_streaming(mt, streamed, gm, gbytes, jobs, "", "")
            return served
        }
        delete jobs
        delete mt   // the streamed planes never became model planes; the rest goes now
        if (saved) {
            to_log(LOG_INFO, "dasLLAMA: prepared image streamed in {get_time_usec(ts_s) / 1000} ms - {img}\n")
            if (!load_image(img, streamed)) {
                panic("dasLLAMA: '{img}' was just streamed out and will not map back - see the decline above")
            }
            dlim_gc_stale(path)
        }
        return <- streamed if (served)
        delete streamed
        return <- load_cpu_unsaved(path, mode)   //! the CPU home: a declined or lost save, the same mint into memory
    }
    if (g_image_frozen) {
        panic("dasLLAMA: the image rail is off/ineligible for '{path}' (mode {mode}) and artifacts are frozen - the oracle contract needs a prepared image")
    }
    guard_interp_gguf_load(path)
    return <- planar_only ? load_cpu_unsaved(path, mode) : load_model_uncached(path, mode)
}
