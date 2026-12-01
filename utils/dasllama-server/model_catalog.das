options gen2
options persistent_heap
options _dasllama_internal = true   // the env rail (g_env_*) is knob-internal; this module consumes no inference facade

// The curated model catalog + the download rail behind GET/POST /catalog.
// entries: commit-pinned HF files, canonical sha256 per entry
// download: sha verified before `<file>.partial` renames into place — never waived
// finish: the house `.sha` sidecar lands beside the file

require daslib/fio
require daslib/defer
require dasllama/dasllama_env   // g_env_harness.models_dir / g_env_core home fields — the env rail
require dasllama/dasllama_gguf   // gguf_header_read / gguf_has: `embedding_gguf` reads a roster file's header alone
require ../../modules/dasLLAMA/performance/model_specs.das public   // the ONE model set — the catalog is a view over it (re-exported: the tests gate its serve rows)
require daslib/json_boost
require daslib/jobque_boost
require daslib/strings_boost
require strings

//! The front-end packs the speech route loads beside a phoneme family's GGUF - the pack rows the
//! /catalog document's `tts` list carries; a model row names the ones its file reads. A companion
//! of the served set outside this list (the browser's American-only phoneme pack) is fetchable
//! through `catalog_download_start_tts` and rides no ladder.
let public TTS_FRONT_END_PACKS : array<string> <- ["tts_g2p.bin", "tts_postag.bin", "tts_g2p_ru.bin"]

//! A catalog row's pinned companion artifact: the file beside the model, its commit-pinned URL, its canonical size and sha
//! (`file` "" = none).
struct public CatalogCompanion {
    file : string
    url : string
    bytes : int64
    sha256 : string
}

//! The companion kinds a catalog row carries - its download id is "<kind>:<name>".
enum public CatalogCompanionKind {
    vision    //! the pinned vision tower (mmproj); none = text only
    drafter   //! the pinned assistant drafter the load attaches beside the file
}

//! One curated model: a commit-pinned, ungated HF file this engine serves today.
//! `vram_hint_gb` is the advertised working-set hint, not a fit check.
struct public CatalogEntry {
    name : string          // route/catalog id (kebab, stable)
    display : string       // human name on the card
    note : string          // one-line what-it-is
    file : string          // upstream filename — the on-disk name in models_dir
    url : string           // commit-pinned resolve URL
    bytes : int64          // canonical size
    sha256 : string        // canonical content sha
    ctx : int              // trained context length
    vram_hint_gb : float
    is_default : bool      // the one the getting-started path recommends
    vision : CatalogCompanion
    drafter : CatalogCompanion
}

def private companion_of(p : ProvEntry) : CatalogCompanion => CatalogCompanion(file = p.name, url = p.url, bytes = p.bytes, sha256 = p.sha256)

//! entry `e`'s companion of kind `kind`
def public catalog_companion(e : CatalogEntry; kind : CatalogCompanionKind) : CatalogCompanion => kind == CatalogCompanionKind.vision ? e.vision : e.drafter

//! the head a catalog row serves the model at `path` with, whatever separators `path` carries; "" where no row names one
[arch(at="README.md#catalog-head-pin")]
def public catalog_head_path(path : string) : string {
    let generic = to_generic_path(path)
    var inscope spec <- spec_by_file(base_name(generic))
    return "" if (empty(spec.serve_drafter) || !(generic |> ends_with(spec.file)))
    return path_join(trim_suffix(generic, spec.file), spec.serve_drafter)
}

[arch(at="README.md#catalog-head-pin")]
def public pin_catalog_head(path : string) : bool {
    return false if (mtp_head_path_pin().set || !empty(g_env_engine.mtp_head))
    let head = catalog_head_path(path)
    return false if (empty(head) || !fexist(head) || gguf_is_assistant(head))
    set_mtp_head_path(head)
    return true
}

//! the pin `pin_catalog_head` set, cleared once the slot loaded
def public unpin_catalog_head() {
    clear_mtp_head_path()
}

def private catalog_entry_of(s : ModelSpec) : CatalogEntry {
    let tower <- serve_companion(s.serve_vision)
    let drafter <- serve_companion(s.serve_drafter)
    return CatalogEntry(name = s.serve_name, display = s.serve_display,
        note = s.serve_note, file = s.file, url = s.url, bytes = s.bytes,
        sha256 = s.sha256, ctx = s.serve_ctx, vram_hint_gb = s.serve_vram_gb,
        is_default = s.serve_default,
        vision = companion_of(tower), drafter = companion_of(drafter))
}

//! The serving catalog: a VIEW over `model_specs()` (the one model set) — rows carrying a
//! `serve_name`. Every entry is commit-pinned + sha-canonical there; every one is
//! load-tested on this engine before it ships.
def public model_catalog() : array<CatalogEntry> =>
    <- [for (s in model_specs()); catalog_entry_of(s); where !empty(s.serve_name)]

var private g_catalog_pinned : array<CatalogEntry>   //! rows `catalog_pin_row` added in this context

//! Adds `e` to the rows POST /catalog/download resolves a name against, after the curated set, in this context alone - a test's
//! row whose artifacts sit at a local `file://` source, so the route starts a download with no network
def public catalog_pin_row(e : CatalogEntry) {
    g_catalog_pinned |> push(e)
}

//! The rows POST /catalog/download resolves a name against: the curated set, then the rows `catalog_pin_row` added
def public catalog_download_rows() : array<CatalogEntry> {
    var rows <- model_catalog()
    rows |> push_from(g_catalog_pinned)
    return <- rows
}

//! The pure resolution core: env override > config key > `<dasllama home>/models`;
//! no trailing separator. Split from the wrapper so every arm is testable without
//! touching the process environment.
def public catalog_models_dir_from(cfg_models_dir, env_override, dasllama_home : string) : string {
    if (!empty(env_override)) {
        return strip_trailing_sep(env_override)
    }
    if (!empty(cfg_models_dir)) {
        return strip_trailing_sep(cfg_models_dir)
    }
    return path_join(dasllama_home, "models")
}

//! The SERVER's models-dir resolution: DASLLAMA_MODELS_DIR > the `models_dir` config key >
//! `~/.dasllama/models` (USERPROFILE on Windows). Distinct from the rig/test resolution
//! `models_dir_resolved()` (dasllama_env), whose fallback is the rig dir.
def public catalog_models_dir(cfg_models_dir : string) : string =>
    catalog_models_dir_from(cfg_models_dir, catalog_env_override(), dasllama_home_dir())

//! The env-rail override the resolution honours ("" = unset) — exposed so facade-only
//! callers (main's boot announce, the tests) never touch g_env_* themselves.
def public catalog_env_override : string
    => g_env_harness.models_dir

//! The env rail's GPU master switch read as an explicit OFF (`DASLLAMA_GPU=0`) — exposed like
//! [[catalog_env_override]] so the facade-only server root never touches g_env_* itself. The
//! defaults-first backend pick treats it as the opt-out that knob documents.
def public gpu_env_master_off : bool
    => is_some(g_env_gpu.gpu) && !unwrap(g_env_gpu.gpu)

//! The engine noisy-diagnostics switch (`DASLLAMA_NOISY`) read the facade-only way, like
//! [[gpu_env_master_off]]. The server gates its optional [tickprof] serving-loop profile on it,
//! so a production server pays no clock reads and emits no profile lines unless noisy is on.
def public env_noisy_diag : bool
    => g_env_engine.noisy

//! `DASLLAMA_GC_STRESS`, read off the env rail so the facade-only server root never touches g_env_*
def public env_gc_stress : bool
    => g_env_test.gc_stress

def private strip_trailing_sep(p : string) : string {
    if (!ends_with(p, "/") && !ends_with(p, "\\")) {
        return p
    }
    let trimmed = slice(p, 0, length(p) - 1)
    // a bare root must keep its separator: "/" and "C:\" would otherwise turn into the
    // working directory ("") or a drive-relative path ("C:")
    return empty(trimmed) || ends_with(trimmed, ":") ? p : trimmed
}

def public catalog_local_path(dir : string; e : CatalogEntry) : string => present_path(dir, e.file)

//! `file` under `dir` where it is on disk, else ""
def private present_path(dir, file : string) : string {
    let p = path_join(dir, file)
    return stat(p).is_valid ? p : ""
}

// ===== download state (bake-pattern: worker thread + Channel, drained on the HTTP tick) =====

var private g_dl_state = "idle"          // idle | downloading | verifying | done | failed
var private g_dl_name = ""               // catalog name of the running/last download
var private g_dl_error = ""
var private g_dl_partial = ""            // the .partial path — progress = its size
var private g_dl_want_bytes = 0l
var private g_dl_events : Channel?
// parent-side anchors for the worker's captured strings: the capture block of a context-clone
// thread is invisible to the parent GC, so these keep the sources alive until the run ends
var private g_dl_url = ""
var private g_dl_final = ""
var private g_dl_sha_path = ""
var private g_dl_want_sha = ""

enum private DlEventKind {
    verifying
    done
    failed
}

struct private DlEvent {
    kind : DlEventKind
    text : string      // failed: the reason
}

def public catalog_download_running() : bool =>
    g_dl_state == "downloading" || g_dl_state == "verifying"

//! Create the standing download-events channel (call from init_server, like the bake channel).
def public catalog_events_init {
    g_dl_events = unsafe(channel_create())
}

//! Destroy it (call from the server shutdown path, like the bake channel). A still-running
//! worker holds a ref and channel_remove throws on outstanding refs — leave the channel to
//! the worker (bench/bake shutdown carries the same guard) instead of aborting the stop.
def public catalog_events_shutdown {
    var ev = g_dl_events
    g_dl_events = null
    if (ev != null) {
        if (catalog_download_running()) {
            to_log(LOG_WARNING, "dasllama-server: shutdown with a catalog download still running — channel left to the worker\n")
        } else {
            unsafe(ev |> channel_remove)
        }
    }
}

def private sha_cmd(path : string) : array<string> {
    if (get_platform_name() == "windows") {
        return <- ["certutil", "-hashfile", path, "SHA256"]
    }
    if (get_platform_name() == "darwin") {
        return <- ["shasum", "-a", "256", path]
    }
    return <- ["sha256sum", path]
}

// hex sha256 via the OS tool (certutil / sha256sum / shasum) — "" on failure
def private file_sha256(path : string) : string {
    var out = ""
    var args <- sha_cmd(path)
    var captured = ""
    let rc = run_and_capture(args, captured, 3600.0)
    delete args
    if (rc != 0) {
        return ""
    }
    // certutil: the digest is line 2; sha256sum/shasum: first token of line 1
    var lines <- split(captured, "\n")
    defer() {
        delete lines
    }
    if (get_platform_name() == "windows") {
        if (length(lines) >= 2) {
            out = to_lower(replace(strip(lines[1]), " ", ""))
        }
    } elif (!empty(lines)) {
        var toks <- split(strip(lines[0]), " ")
        if (!empty(toks)) {
            out = to_lower(toks[0])
        }
        delete toks
    }
    return length(out) == 64 ? out : ""
}

def private dl_worker(url_, partial_, final_path_, sha_path_, want_sha_ : string; want_bytes : int64; var events : Channel?&) {
    defer() {
        events |> release
    }
    // context-clone: captured handles live in the PARENT string heap, so a mid-download GC
    // can retarget these paths - copy into this context first
    let url = clone_string(url_)
    let partial = clone_string(partial_)
    let final_path = clone_string(final_path_)
    let sha_path = clone_string(sha_path_)
    let want_sha = clone_string(want_sha_)
    // curl owns resume (-C -) and retries; its exit status is advisory — the verify is the gate
    var args <- ["curl", "-sSL", "-C", "-", "--retry", "5", "--retry-delay", "10", "-o", partial, url]
    var out = ""
    let spawned = run_and_capture(args, out, 86400.0)
    delete args
    if (spawned == -1) {
        events |> push_clone(DlEvent(kind = DlEventKind.failed,
            text = "curl is not installed - the catalog downloads through curl; install it, or place the file in the models directory yourself"))
        return
    }
    let st = stat(partial)
    if (!st.is_valid || int64(st.size) != want_bytes) {
        events |> push_clone(DlEvent(kind = DlEventKind.failed,
            text = "download incomplete ({st.is_valid ? int64(st.size) : 0l} of {want_bytes} bytes) - network trouble; retry resumes where it stopped"))
        return
    }
    events |> push_clone(DlEvent(kind = DlEventKind.verifying, text = ""))
    let have = file_sha256(partial)
    if (have != want_sha) {
        remove(partial)   // wrong bytes re-download from zero — resume would keep the corruption
        events |> push_clone(DlEvent(kind = DlEventKind.failed,
            text = "sha256 MISMATCH (have {empty(have) ? "unhashable" : slice(have, 0, 12)}..., want {slice(want_sha, 0, 12)}...) - deleted; the pinned upstream file changed or the transfer corrupted"))
        return
    }
    if (!rename(partial, final_path)) {
        events |> push_clone(DlEvent(kind = DlEventKind.failed, text = "verified but could not rename into place: {final_path}"))
        return
    }
    fopen(sha_path, "wb") $(f) {
        if (f != null) {
            let fst = stat(final_path)
            // the exact file_identity sidecar shape (profile_common): size prints as the raw
            // uint64 (hex) and the mtime as ISO seconds - any drift and the cache silently re-hashes
            f |> fwrite("{want_sha}\t{fst.size}\t{format_time(fst.mtime, "%Y-%m-%dT%H:%M:%S")}")
        }
    }
    events |> push_clone(DlEvent(kind = DlEventKind.done, text = ""))
}

// the shared start core: one download at a time, any pinned catalog artifact (model or tower)
def private download_start_item(dir, id, file, url, want_sha : string; want_bytes : int64) : string {
    if (catalog_download_running()) {
        return "a download is already running ({g_dl_name})"
    }
    if (empty(url) || empty(want_sha)) {
        return "no pinned artifact for '{id}'"
    }
    if (stat(path_join(dir, file)).is_valid) {
        return "{file} is already present"
    }
    if (!mkdir_rec(dir)) {
        return "cannot create models dir {dir}"
    }
    let free = int64(disk_space(dir).available)
    if (free > 0l && free < want_bytes + (1l << 30l)) {
        return "not enough disk space in {dir}: need {(want_bytes >> 30l) + 2l} GB free, have {free >> 30l} GB"
    }
    if (g_dl_events == null) {
        return "the download rail is not initialized (server boot owns the channel)"
    }
    g_dl_state = "downloading"
    g_dl_name = id
    g_dl_error = ""
    g_dl_want_bytes = want_bytes
    g_dl_partial = path_join(dir, "{file}.partial")
    g_dl_url = url
    g_dl_final = path_join(dir, file)
    g_dl_sha_path = path_join(dir, "{file}.sha")
    g_dl_want_sha = want_sha
    let url_c = g_dl_url
    let partial = g_dl_partial
    let final_path = g_dl_final
    let sha_path = g_dl_sha_path
    let want_sha_c = g_dl_want_sha
    var events_capture = g_dl_events
    new_thread() <| @capture(= url_c, = partial, = final_path, = sha_path, = want_sha_c, = want_bytes, = events_capture) {
        dl_worker(url_c, partial, final_path, sha_path, want_sha_c, want_bytes, events_capture)
    }
    return ""
}

//! The download id the state machine registers for entry `e`'s own file (`tower` "") or its companion (`tower` "vision" |
//! "drafter") - the `download.name` a caller polls
def public catalog_download_id(e : CatalogEntry; tower : string) : string => empty(tower) ? e.name : "{tower}:{e.name}"

//! The companion a request's `tower` word names: "vision" the vision tower, any other the drafter
def public catalog_companion_kind(tower : string) : CatalogCompanionKind
    => tower == "vision" ? CatalogCompanionKind.vision : CatalogCompanionKind.drafter

//! The POST /catalog/download ACCEPTED body for entry `e`'s own file (`tower` "") or its companion: the download id and the bytes
//! the download brings
def public catalog_download_accepted_json(e : CatalogEntry; tower : string) : string {
    let bytes = empty(tower) ? e.bytes : catalog_companion(e, catalog_companion_kind(tower)).bytes
    var doc = JV((ok = true, name = catalog_download_id(e, tower), bytes = bytes))
    let text = write_json_compact(doc)
    unsafe {
        delete doc
    }
    return text
}

//! Start downloading catalog entry `e` into `dir`. One at a time; "" on success, else the refusal.
def public catalog_download_start(dir : string; e : CatalogEntry) : string =>
    download_start_item(dir, catalog_download_id(e, ""), e.file, e.url, e.sha256, e.bytes)

//! Start downloading entry `e`'s companion of kind `kind` (download id "<kind>:<name>") beside its file, where the load's
//! sidecar resolver finds it. "" on success.
def public catalog_download_start_companion(dir : string; e : CatalogEntry; kind : CatalogCompanionKind) : string {
    let c = catalog_companion(e, kind)
    if (empty(c.file)) {
        return "'{e.name}' has no {kind == CatalogCompanionKind.vision ? "vision tower" : "assistant drafter"}"
    }
    return download_start_item(dir, catalog_download_id(e, "{kind}"), c.file, c.url, c.sha256, c.bytes)
}

//! Start downloading the ASR tower (parakeet v3; download id "asr"). "" on success.
def public catalog_download_start_asr(dir : string) : string {
    let tower <- serve_asr_tower()
    return download_start_item(dir, "asr", tower.name, tower.url, tower.sha256, tower.bytes)
}

//! Start downloading one file of the text-to-speech set - a model GGUF or one of its
//! front-end packs (download id "tts:<file>"). "" on success, else the refusal.
def public catalog_download_start_tts(dir : string; file : string) : string {
    var inscope set <- serve_tts_set()
    for (item in set) {
        if (item.entry.name == file) {
            return download_start_item(dir, "tts:{file}", item.entry.name, item.entry.url, item.entry.sha256, item.entry.bytes)
        }
    }
    return "'{file}' is not in the text-to-speech set"
}

//! Drain worker events; call once per HTTP tick.
def public catalog_download_tick() {
    if (g_dl_events == null) {
        return
    }
    var more = true
    while (more) {
        more = g_dl_events |> try_pop_clone() $(ev : DlEvent#) {
            if (ev.kind == DlEventKind.verifying) {
                g_dl_state = "verifying"
            } elif (ev.kind == DlEventKind.done) {
                g_dl_state = "done"
            } else {
                g_dl_state = "failed"
                g_dl_error = clone_string(ev.text)
            }
        }
    }
}

//! the `serve_packs` the row of speech model `file` states; none where no row names it
def private stated_packs(specs : array<ModelSpec>; file : string) : array<string> {
    var out : array<string>
    for (s in specs) {
        if (s.file == file) {
            out := s.serve_packs
            break
        }
    }
    return <- out
}

//! companion `c`'s path under `dir` where it is present, else ""
def private companion_local_path(dir : string; c : CatalogCompanion) : string {
    return "" if (empty(c.file))
    return present_path(dir, c.file)
}

//! The GET /catalog document: entries with local presence (model AND vision tower), the ASR
//! tower, the `tts` list (the front-end packs, then every served speech model; a model row's
//! `packs` is `pack_names(path)` on the file once it is here - the server passes the engine's
//! answer - and the `serve_packs` its model row states until then; its `needs_packs` true until
//! then and else whether `packs` names any), the box's memory facts (`ram_gb` in GiB,
//! `vram_mb` in MiB, 0 = unknown — the page's fit badges), plus the download state machine.
def public catalog_state_json(dir : string; ram_gb : int; vram_mb : int64;
                              pack_names : function<(path : string) : array<string>>) : string {
    var cat <- model_catalog()
    var entries : array<JsonValue?>
    entries |> reserve(length(cat))
    for (e in cat) {
        let local = catalog_local_path(dir, e)
        let vision_path = companion_local_path(dir, e.vision)
        let drafter_path = companion_local_path(dir, e.drafter)
        entries |> push(JV((
            name = e.name, display = e.display, note = e.note, file = e.file,
            bytes = e.bytes, sha256 = e.sha256, ctx = e.ctx,
            vram_hint_gb = e.vram_hint_gb, is_default = e.is_default,
            present = !empty(local), path = local,
            vision_file = e.vision.file, vision_bytes = e.vision.bytes,
            vision_present = !empty(vision_path),
            vision_path = vision_path,
            drafter_file = e.drafter.file, drafter_bytes = e.drafter.bytes,
            drafter_present = !empty(drafter_path))))
    }
    let asr_tower <- serve_asr_tower()
    let asr_path = path_join(dir, asr_tower.name)
    let asr_present = stat(asr_path).is_valid
    var inscope tts_set <- serve_tts_set()
    var inscope specs <- model_specs()
    var tts_items : array<JsonValue?>
    tts_items |> reserve(length(tts_set))
    for (item in tts_set) {
        continue if (item.pack && !has_value(TTS_FRONT_END_PACKS, item.entry.name))
        let p = path_join(dir, item.entry.name)
        let present = stat(p).is_valid
        var inscope packs <- (item.pack ? array<string>()
            : present ? invoke(pack_names, p) : stated_packs(specs, item.entry.name))
        let needs = !item.pack && (!present || !empty(packs))
        tts_items |> push(JV((file = item.entry.name, bytes = item.entry.bytes, pack = item.pack,
            present = present, path = present ? p : "", needs_packs = needs, packs <- packs)))
    }
    var got = 0l
    if (g_dl_state == "downloading") {
        let st = stat(g_dl_partial)
        got = st.is_valid ? int64(st.size) : 0l
    } elif (g_dl_state == "verifying") {
        got = g_dl_want_bytes
    }
    var doc = JV((
        models_dir = dir,
        entries = JV(entries),
        asr = (file = asr_tower.name, bytes = asr_tower.bytes,
            present = asr_present, path = asr_present ? asr_path : ""),
        tts = JV(tts_items),
        box = (ram_gb = ram_gb, vram_mb = vram_mb),
        download = (state = g_dl_state, name = g_dl_name, got = got,
            total = g_dl_want_bytes, error = g_dl_error)))
    let text = write_json_compact(doc)
    unsafe {
        delete doc
    }
    return text
}

//! Whether the GGUF at `path` names its pooling (`<arch>.pooling_type`): an embedding model, which the server serves on a worker
//! of its own (``add_embedding_model``). A header-only read; false for a file that is missing, not a GGUF, or cut short.
def embedding_gguf(path : string) : bool {
    var found = false
    let read = gguf_header_read(path) $(m; bytes) {
        found = gguf_has(m, "general.architecture") && gguf_has(m, "{gguf_str(m, bytes, "general.architecture")}.pooling_type")
    }
    return read && found
}
