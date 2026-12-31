options gen2
options persistent_heap   // + explicit deletes: each arm frees its model before the next loads
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _function_length = 0   // test bodies enumerate the fixture arms
options _dasllama_internal = true

require dastest/testing_boost public
require _compares   // nan_wide_diff: a difference a NaN on either side reads as infinite
require dasllama/dasllama            // the facade: load_model's image cache is the surface under test
require dasllama/dasllama_whisper
require dasllama/dasllama_tower     // TowerDev/with_tower_dev_staging - the Metal arms mint each side's flavor (`#tower-dev-block`)
require dasllama/dasllama_tower_image   // tower_dev_halfword - the discrete homes' exact lane is the f16 one
require _gpu_knobs                  // with_cpu_home_/serving_tower_dev - each round trip's CPU image and GPU flavor
require _tower_twin                 // cpu_home_unrouted - the f16 by-path cells' route-counter control
require dasllama/dasllama_gguf       // rd_u32/rd_u16 — the wav fixture reader
require dasllama/dasllama_image
require dasllama/dasllama_plane   // PlaneF — the served side of the round-trip comparisons
require dasllama/dasllama_lever   // with_put_back: the half-GEMM seam put back on a panic too
require dasllama/dasllama_canary  // CanaryStaging/stage_canary_encoder — the off-rail truth read
require dasllama/dasllama_gemma4a // Gemma4aStaging/stage_gemma4a_encoder — same, for the gemma4a arm
require dasllama/dasllama_gemma4uv // Gemma4uvStaging/stage_gemma4uv_embedder — same, for the vision arm
require dasllama/dasllama_gemma4v // Gemma4vStaging/stage_gemma4v_tower — the gemma4v (E-series ViT) arm
require dasllama/dasllama_gemma3v // Gemma3vStaging/stage_gemma3v_tower — the gemma3v (SigLIP) arm
require dasllama/dasllama_vision_embedder // the carrier's .dlim route
require dasllama/dasllama_parakeet // ParakeetStaging/stage_parakeet_model — same, for the parakeet arm
require dasllama/dasllama_gigaam   // stage_gigaam_model/mint_gigaam_model/gigaam_serves_q8 — the gigaam arm's off-rail truth
require dasllama/dasllama_nmt      // stage_nmt_model/mint_nmt_model/load_nmt_model — the bergamot arm
require _nmt_oracle                // with_nmt_cpu_home — the bergamot arm runs on the CPU home
require dasllama/dasllama_config     // DlimConfiguration — the peek/round-trip mechanics arms
require dasllama/dasllama_styletts2  // stage_styletts2/load_styletts2/mint_styletts2 + the two lane tags — the kitten arm's carrier, its family data riding the image meta
require dasllama/dasllama_tts        // load_tts_model/caps/synthesize — the kitten arm's facade leg
require dasllama/dasllama_pocket     // stage_pocket/load_pocket/mint_pocket + the three lane tags - the pocket arm's carrier
require ?vulkan dasllama/dasllama_tower_tts   // tts_block_released_bytes_: the mapped block bytes a seat's upload let go
require ?das_metal dasllama/dasllama_tower_tts
require ?cuda dasllama/dasllama_tower_tts
require dasllama/dasllama_kqformat   // kq_schema_id: the recipe lane's formats as the leaves record them
require dasllama/dasllama_tts_blocks // TtsSpan — the staged blob's span table
require daslib/defer
require daslib/rtti   // this_context().last_exception: the facade's decline is read as text
require dasllama/dasllama_math   // pin_kernel_backend — the metal-flavor arm's donor contract
require ?das_metal dasllama/dasllama_metal_tower   // the mtower arms' stats
require ?das_metal dasllama/dasllama_metal_prefill  // metal_prefill_shutdown — the mtower re-arm leg
require ?das_metal dasllama/dasllama_metal_asr_dec  // metal_wdec_stats — the cross-KV gate
require ?das_metal dasllama/dasllama_metal_decode   // metal_decode_shutdown — same
require ?das_metal metal/das_metal_boost   // metal_create_system_default_device: the mlx-metal arms' device skip
require dasllama/dasllama_gpu_tier    // moe_gpu_bake_tag — the lane a cold load under an armed tier mints
require dasllama/dasllama_env   // parity_full_mode: the cells the full suite alone runs
require daslib/jobque_boost
require daslib/archive
require daslib/apply
require daslib/fio
require strings
require daslib/strings_boost   // split - the mint child's /usr/bin/time lines
require daslib/enum_trait   // the served-plane compare walks every KqFmt
require math
require dasllama/dasllama_audio_io
require _model_tier
require _child_run   // run_child / das_exe - the mx4-stream arm's mint child
require dasllama/dasllama_layout   // metal_kq_scale_land - a streamed job's scale rows in the Metal device form
require _model_form   // own_load: a load no block can hold
require _gguf_writer   // gguf_retyped_copy: the tied F16 table's carrier
require _metal_blob_twin   // planar_blob_hash / blob_hash - a blob plane against the CPU load's q8 planes, a turn each
require dasllama/dasllama_dflash   // DflashW - the drafter's plane record, stored as its bytes

// The prepared-model image (.dlim) rail. The mechanics arm exercises save/load on a synthetic
// carrier (no models, runs everywhere incl. CI): value round trip, dotted nested-carrier
// planes, string-array meta rail, every decline shape, and the unmap-remap cycle. The model
// arms compare a gguf-backed load against a mapped image load of the same file — token-exact
// for text models, element-exact planes for towers, transcript-exact for whisper. The
// voxtral-mini arm is the designated >2 GiB-plane coverage (its q8 image is 5.4 GB), so it
// re-saves the image from cold on every run by design. Drive through modules/dasLLAMA/tests/run.das
// (--suite image); model arms follow the suite's presence/tier gates. A model arm skips when its
// `--arm` token or its family is filtered out, when its carrier is absent from DASLLAMA_MODELS_DIR
// (a snapshot arm's: from the HF cache, `hf_snapshot_dir`) or is large-tier without
// DASLLAMA_PARITY_FULL=1, when interpreted (`jit_model_available`), with the image rail off
// (DASLLAMA_IMAGE=0), and without its clip (the ASR corpus clips under benchmarks/asr/corpus/,
// `asr_clip`); the Metal arms (gemma4uv-metal, mtower, the whisper cross-KV decoder, mlx-metal,
// mlx-metal-35b) skip on a build without das_metal, the mlx-metal pair also on a box with no Metal
// device, and mx4-stream's footprint leg off macOS. The f16 by-path cells (`*_f16_image_by_path`)
// also skip where no GPU home serving the family's f16 lane stands up (`f16_home_up`: every GPU home).
// The pocket arm's voice-clear cell skips on a file that carries one voice. The kitten and pocket arms' block-release cells
// skip where no GPU device stands up for the TTS seats. The mechanics arm's bake-target cell skips where the CPU backend a
// load selects carries no generated repack family.

// element-exact plane compare: -1 = length mismatch, else the number of differing elements
// the staged (owned array) side against the served (borrowed plane) side — the only comparison
// that can prove an image round-trips, now that a served carrier has no array form
def private count_mismatch(a : array<auto(TT)>; b : auto(PP)) : int64 {
    if (long_length(a) != length(b)) {
        return -1l
    }
    var bad = 0l
    for (i in range64(long_length(a))) {
        if (a[i] != b[i]) {
            bad++
        }
    }
    return bad
}

def private count_mismatch(a, b : array<auto(TT)>) : int64 {
    if (long_length(a) != long_length(b)) {
        return -1l
    }
    var bad = 0l
    for (x, y in a, b) {
        if (x != y) {
            bad++
        }
    }
    return bad
}

//! two served planes element-exact: -1 = length mismatch, else the number of differing elements
def private count_plane_mismatch(a, b : auto(PP)) : int64 {
    return -1l if (a.n != b.n)
    var bad = 0l
    unsafe {
        for (i in range64(a.n)) {
            if (*(a.p + i) != *(b.p + i)) {
                bad++
            }
        }
    }
    return bad
}

//! the flavor of the device block a model carries (`#tower-dev-block`): its own, else its nested tower's (qwen3a's core, whisper's
//! encoder)
def private flavor_of(m : auto(M)) : TowerDev {
    static_if (typeinfo safe_has_field < dev_backend > (m)) {
        return m.dev_backend
    } else {
        static_if (typeinfo safe_has_field < core > (m)) {
            return m.core.dev_backend
        } else {
            return m.enc.dev_backend
        }
    }
}

//! `dev_block_same` over the models' block carriers: each model where it carries the block, else its nested tower
def private dev_block_roundtrip(t : T?; tag : string; dev : TowerDev; img : string; cold, warm, fresh : auto(M)) {
    static_if (typeinfo safe_has_field < dev_backend > (cold)) {
        dev_block_same(t, tag, dev, img, cold, warm, fresh)
    } else {
        static_if (typeinfo safe_has_field < core > (cold)) {
            dev_block_same(t, tag, dev, img, cold.core, warm.core, fresh.core)
        } else {
            dev_block_same(t, tag, dev, img, cold.enc, warm.enc, fresh.enc)
        }
    }
}

//! A GPU flavor's image round trip (`#tower-dev-block`): the cold load (`cold`) minted the flavor's image and serves it, the warm
//! load (`warm`) maps it back, and both carry the device block an in-memory mint of the same flavor (`fresh`) builds - its plan
//! and every byte - all three under the flavor `dev`
def private dev_block_same(t : T?; tag : string; dev : TowerDev; img : string; cold, warm, fresh : auto(M)) {
    t |> success(dev != TowerDev.none, "{tag}: the box serves the lane on a GPU flavor")
    t |> equal(cold.dev_backend, dev, "{tag}: the cold load minted the {dev}-flavored image")
    t |> equal(warm.dev_backend, dev, "{tag}: the warm load is the {dev}-flavored image")
    t |> equal(fresh.dev_backend, dev, "{tag}: the in-memory mint is the {dev}-flavored model")
    t |> success(stat(img).is_valid, "{tag}: the cold load saved the flavor's image")
    if (length(fresh.dev) == 0l) {   // a 128-mel exact tower's Metal flavor: no conv pad, the device reads the CPU planes as stored
        to_log(LOG_WARNING, "test_model_image: {tag}: the {dev} flavor's device block is empty - its image duplicates the CPU one\n")
    }
    t |> equal(count_plane_mismatch(fresh.devplan, cold.devplan), 0l, "{tag}: the cold image's plan is the mint's")
    t |> equal(count_plane_mismatch(fresh.dev, cold.dev), 0l, "{tag}: the cold image's device bytes are the mint's")
    t |> equal(count_plane_mismatch(fresh.devplan, warm.devplan), 0l, "{tag}: the warm image's plan is the mint's")
    t |> equal(count_plane_mismatch(fresh.dev, warm.dev), 0l, "{tag}: the warm image's device bytes are the mint's")
}

//! the lane's GPU flavor round trip (`dev_block_roundtrip`): cold mint, warm map, in-memory mint; a loud skip where `flavored` is false or no device stands up
def private gpu_lane_roundtrip(t : T?; tag : string; fam : TowerFamily; path, lane : string; flavored : bool; load : block<() : auto(M)>; mint : block<(dev : TowerDev) : M>) {
    let dev = serving_tower_dev(fam)
    if (dev == TowerDev.none) {
        t |> skip("{tag}: the build has no GPU tower")
        return
    }
    if (!flavored) {
        t |> skip("{tag}: the {dev} chain flavors the family's other lane - this one runs whole on the CPU")
        return
    }
    if (!serving_tower_device_up(fam)) {
        t |> skip("{tag}: no GPU device stands up for the serving tower on this box")
        return
    }
    {
        let img = image_path_for(path, tower_dev_tag(lane, dev))
        remove(img)
        var inscope cold <- invoke(load)
        t |> equal(flavor_of(cold), dev, "{tag}: the cold load takes the {dev} flavor where its device stands up")
        return if (flavor_of(cold) != dev)
        var inscope warm <- invoke(load)
        var inscope fresh <- invoke(mint, dev)
        dev_block_roundtrip(t, tag, dev, img, cold, warm, fresh)
    }
}

//! family `fam`'s chains serve its exact image - the f16 one (`tower_dev_halfword`) - beside the q8 one, on every GPU home
def private exact_lane_flavored(fam : TowerFamily) : bool
    => (fam == TowerFamily.canary || fam == TowerFamily.parakeet || fam == TowerFamily.gemma4a || fam == TowerFamily.whisper
        || fam == TowerFamily.qwen3a)

//! family `fam`'s audio chains flavor the lane on its home: the q8 lane, and the exact one too under `exact_lane_flavored`
def private lane_flavored(fam : TowerFamily; q8 : bool) : bool => q8 || exact_lane_flavored(fam)

//! a whisper-class family's exact lane tag on `fam`'s home: `f16_tag` on a GPU home, `f32_tag` on the CPU
def private exact_lane_tag(fam : TowerFamily; f32_tag, f16_tag : string) : string
    => tower_dev_halfword(serving_tower_dev(fam)) ? f16_tag : f32_tag

// ===== the synthetic carrier (mechanics arm) =====

struct ImgProbeInner {
    image_map : void?    // the nested-carrier marker: planes join the outer image as "nested.blob"
    image_bytes : uint64
    k : int64
    blob : array<float>
}

def finalize(var t : ImgProbeInner) {
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            if (lock_count(field) != 0) {
                unsafe(_builtin_forget_temp_array(field))
            } else {
                delete field
            }
        }
    }
}

struct ImgProbe {
    tagv : int
    plane_f : array<float>
    labels : array<string>   // string-array rail: must ride the meta blob, never a raw plane
    n : int64
    nested : ImgProbeInner = ImgProbeInner()
    plane_b : array<int8>
    name : string
    image_map : void?
    image_bytes : uint64
}

def finalize(var t : ImgProbe) {
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            if (lock_count(field) != 0) {
                unsafe(_builtin_forget_temp_array(field))
            } else {
                delete field
            }
        } static_elif (typeinfo is_struct(field)) {
            delete field
        }
    }
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

def private serialize_image_meta(var arch : Archive; var t : ImgProbe) {
    arch |> serialize_raw(t.tagv)
    arch |> serialize_raw(t.n)
    arch |> serialize(t.name)
    serialize_strings(arch, t.labels)
    arch |> serialize_raw(t.nested.k)
}

[unused_argument(t)]
def private image_post_load(var t : ImgProbe) {}

def private make_probe() : ImgProbe {
    var p = ImgProbe(tagv = 7, n = 12345l, name = "probe")
    p.labels <- ["alpha", "", "omega"]
    p.plane_f |> resize(1000)
    for (i in range(1000)) {
        p.plane_f[i] = float(i) * 0.25
    }
    p.plane_b |> resize(4099)   // deliberately page-unaligned byte count
    for (i in range(4099)) {
        p.plane_b[i] = int8(i % 251 - 125)
    }
    p.nested.k = 99l
    p.nested.blob |> resize(2048)
    for (i in range(2048)) {
        p.nested.blob[i] = 1.0 / float(i + 1)
    }
    return <- p
}

def private read_u32_at(t : T?; path : string; at : int64) : uint {
    var v = 0u
    let f = fopen(path, "rb")
    if (f == null) {
        t |> failure("cannot open {path} for reading")
        return v
    }
    fseek(f, at, seek_set)
    var b : array<uint8>
    b |> resize(4)
    f |> fread(b)
    for (i in range(4)) {
        v |= uint(b[i]) << uint(i * 8)
    }
    delete b
    fclose(f)
    return v
}

def private patch_u32(t : T?; path : string; at : int64; v : uint) {
    let f = fopen(path, "r+b")
    if (f == null) {
        t |> failure("cannot reopen {path} for patching")
        return
    }
    fseek(f, at, seek_set)
    var b : array<uint8>
    b |> resize(4)
    for (i in range(4)) {
        b[i] = uint8((v >> uint(i * 8)) & 0xFFu)
    }
    f |> fwrite(b)
    delete b
    fclose(f)
}

//! the text of the panic the facade raises declining `path` (empty when it loads)
def private facade_decline_of(path : string) : string {
    own_load("asserts on the load itself - its refusal of a synthetic probe image")
    var why = ""
    with_cpu_home_() {   //! the probe is the CPU home's image: its decline is the CPU home's, whatever home the run asks for
        try {
            var m <- load_model_cached(path, QuantMode.q8)
            delete m
        } recover {
            why = this_context().last_exception |> rtrim
        }
    }
    return why
}

// the per-format plane table beside a 32-block format's top-level pair - the Model's shape
struct ImgTableProbe {
    @safe_when_uninitialized kq : KqPlanes[KQ_FMT_COUNT]
    q51q : array<uint8>
    q51s : array<uint8>
    iq4nl32q : array<uint8>
    iq4nl32s : array<uint8>
    mlx4q : array<uint8>
    mlx4s : array<uint8>
    mlx8bq : array<uint8>
    mlx8bs : array<uint8>
    mlx6bq : array<uint8>
    mlx6bs : array<uint8>
    q20q : array<uint8>
    q20s : array<uint8>
    q10q : array<uint8>
    q10s : array<uint8>
    image_map : void?
    image_bytes : uint64
}

def finalize(var t : ImgTableProbe) {
    apply(t) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo is_array(field)) {
            if (lock_count(field) != 0) {
                unsafe(_builtin_forget_temp_array(field))
            } else {
                delete field
            }
        } static_elif (typeinfo is_dim(field)) {
            for (el in field) {
                apply(el) $ [unused_argument(iname)] (iname : string; var ifield) {
                    static_if (typeinfo is_array(ifield)) {
                        if (lock_count(ifield) != 0) {
                            unsafe(_builtin_forget_temp_array(ifield))
                        } else {
                            delete ifield
                        }
                    }
                }
            }
        }
    }
    if (t.image_map != null) {
        image_backing_release(t.image_map, t.image_bytes)
        t.image_map = null
        t.image_bytes = 0ul
    }
}

[unused_argument(arch, t)]
def private serialize_image_meta(var arch : Archive; var t : ImgTableProbe) {}

[unused_argument(t)]
def private image_post_load(var t : ImgTableProbe) {}

def private fill_bytes(var a : array<uint8>; n : int; seed : int) {
    a |> resize(n)
    for (i in range(n)) {
        a[i] = uint8((i * 31 + seed) % 251)
    }
}

[test(description = "A synthetic image carrier round-trips the q51, iq4nl32, mlx, q20 and q10 planes byte-exact through their top-level section pairs while the same formats' table slots write no section, so no two sections share a name")]
def test_image_table_slot_names(t : T?) {
    t |> run("synthetic carrier: a 32-block format's table slot never writes - its planes are the top-level pair of the same section name") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_table.dlim")
        var p = ImgTableProbe()
        fill_bytes(p.kq[int(KqFmt.k4)].q, 4096, 1)
        fill_bytes(p.kq[int(KqFmt.k4)].s, 512, 2)
        fill_bytes(p.q51q, 2048, 3)
        fill_bytes(p.q51s, 256, 4)
        fill_bytes(p.kq[int(KqFmt.q51)].q, 777, 5)
        fill_bytes(p.iq4nl32q, 1024, 6)
        fill_bytes(p.iq4nl32s, 128, 7)
        fill_bytes(p.kq[int(KqFmt.iq4nl32)].q, 555, 8)
        fill_bytes(p.mlx4q, 512, 9)
        fill_bytes(p.mlx4s, 64, 10)
        fill_bytes(p.kq[int(KqFmt.mlx4)].q, 333, 11)
        fill_bytes(p.mlx8bq, 1024, 12)
        fill_bytes(p.mlx8bs, 64, 13)
        fill_bytes(p.mlx6bq, 768, 14)
        fill_bytes(p.mlx6bs, 64, 15)
        fill_bytes(p.kq[int(KqFmt.mlx6b)].q, 222, 16)
        fill_bytes(p.q20q, 512, 17)
        fill_bytes(p.q20s, 64, 18)
        fill_bytes(p.kq[int(KqFmt.q20)].q, 111, 19)
        fill_bytes(p.q10q, 256, 20)
        fill_bytes(p.q10s, 32, 21)
        fill_bytes(p.kq[int(KqFmt.q10)].q, 77, 22)
        t |> success(save_image(p, path, "img-table"), "save")
        var m = ImgTableProbe()
        t |> success(load_image(path, m, "img-table"), "the image maps back (no two sections share a name)")
        t |> equal(count_mismatch(m.q51q, p.q51q), 0l, "q51q element-exact from the top-level pair")
        t |> equal(count_mismatch(m.q51s, p.q51s), 0l, "q51s element-exact")
        t |> equal(count_mismatch(m.iq4nl32q, p.iq4nl32q), 0l, "iq4nl32q element-exact from the top-level pair")
        t |> equal(count_mismatch(m.iq4nl32s, p.iq4nl32s), 0l, "iq4nl32s element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.iq4nl32)].q), 0l, "the iq4nl32 slot rode no section")
        t |> equal(count_mismatch(m.kq[int(KqFmt.k4)].q, p.kq[int(KqFmt.k4)].q), 0l, "the k4 slot's q plane element-exact")
        t |> equal(count_mismatch(m.kq[int(KqFmt.k4)].s, p.kq[int(KqFmt.k4)].s), 0l, "the k4 slot's s plane element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.q51)].q), 0l, "the q51 slot rode no section")
        t |> equal(count_mismatch(m.mlx4q, p.mlx4q), 0l, "mlx4q element-exact from the top-level pair")
        t |> equal(count_mismatch(m.mlx4s, p.mlx4s), 0l, "mlx4s element-exact")
        t |> equal(count_mismatch(m.mlx8bq, p.mlx8bq), 0l, "mlx8bq element-exact from the top-level pair")
        t |> equal(count_mismatch(m.mlx8bs, p.mlx8bs), 0l, "mlx8bs element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.mlx4)].q), 0l, "the mlx4 slot rode no section")
        t |> equal(count_mismatch(m.mlx6bq, p.mlx6bq), 0l, "mlx6bq element-exact from the top-level pair")
        t |> equal(count_mismatch(m.mlx6bs, p.mlx6bs), 0l, "mlx6bs element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.mlx6b)].q), 0l, "the mlx6b slot rode no section")
        t |> equal(count_mismatch(m.q20q, p.q20q), 0l, "q20q element-exact from the top-level pair")
        t |> equal(count_mismatch(m.q20s, p.q20s), 0l, "q20s element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.q20)].q), 0l, "the q20 slot rode no section")
        t |> equal(count_mismatch(m.q10q, p.q10q), 0l, "q10q element-exact from the top-level pair")
        t |> equal(count_mismatch(m.q10s, p.q10s), 0l, "q10s element-exact")
        t |> equal(long_length(m.kq[int(KqFmt.q10)].q), 0l, "the q10 slot rode no section")
        delete m
        t |> success(remove(path), "probe image removed")
        delete p
    }
}

[test(description = "`serialize_image_meta` writes and reads back an nv4 site-scale entry and a three-expert per-expert scale vector with every value exact")]
def test_image_meta_carries_site_scales(t : T?) {
    t |> run("Model meta: an nv4 stack's per-expert scale vector rides the image beside the site table, both directions") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        var src = Model()
        src.site_scale[site_scale_key(KqFmt.nv4, 4096l)] = 0.25
        src.exps_scale[4096l] <- [0.5, 0.125, 2.0]
        var meta <- new MemSerializer()
        var warch = Archive(reading = false, stream = meta)
        serialize_image_meta(warch, src)
        var blob <- meta->extractData()
        unsafe { delete meta; }
        var rmeta <- new MemSerializer(blob)
        var rarch = Archive(reading = true, stream = rmeta)
        var dst = Model()
        serialize_image_meta(rarch, dst)
        t |> equal(site_scale(dst, KqFmt.nv4, 4096l), 0.25, "the site table's entry read back")
        t |> equal(length(dst.exps_scale), 1, "the per-expert vector table read back one stack")
        var got : array<float>
        dst.exps_scale |> get(4096l) $(v) {
            got := v
        }
        t |> equal(length(got), 3, "the stack's three expert scales")
        t |> equal(got[0], 0.5, "expert 0's scale")
        t |> equal(got[1], 0.125, "expert 1's scale")
        t |> equal(got[2], 2.0, "expert 2's scale")
        delete got
        unsafe { delete rmeta; }
        delete blob
        delete dst
        delete src
    }
}

[test(description = "A lane's identity - a config-free tower lane's and one the box's configuration keys - spells the float-row form under the float-rows pin and keeps its spelling under the halves pin, its tag still parsing, so the two forms of one baked model never share an identity")]
def test_config_free_lane_names_the_row_form(t : T?) {
    t |> run("a lane's identity names the row form the target serves") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        for (tag in ["parakeet-f32", "parakeet-f16", gigaam_image_tag(false), "parakeet-q8", POCKET_IMAGE_TAG]) {   // config-free lanes, then two the box's configuration keys
            var halves = ""
            var floats = ""
            with_rows_f32(false) {
                halves = image_identity(tag)
            }
            with_rows_f32(true) {
                floats = image_identity(tag)
            }
            t |> success(find(halves, "f32rows") < 0, "{tag}: a target that converts halves keeps the lane's identity ('{halves}')")
            t |> success(find(floats, " f32rows") >= 0, "{tag}: a target that serves float rows spells them ('{floats}')")
            t |> equal(dlim_identity_tag(floats), tag, "{tag}: the row form rides inside the last fixed field - the tag still parses")
        }
    }
}

[test(description = "A cross-box bake's target names the row form over this target's and over the pin: armed for a target that serves float rows `active_rows_f32` answers true under the halves pin, armed for one that converts halves it answers false under the floats pin, and with the override cleared the pin answers again")]
def test_bake_target_names_the_row_form(t : T?) {
    t |> run("an armed bake target's row form outranks the pin") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let seat = kernel_backend_seat()
        let armed = bake_cpu_override_active()
        var inscope target <- bake_cpu_override_config()
        clear_bake_backend_override()
        select_matmul_backend_for_load_()   // the backend a load would run on: a foreign target bakes only through its repack family
        if (!kernel_backend_needs_repack(active_kernel_backend())) {
            t |> skip("the CPU backend a load selects here ('{active_kernel_backend()}') carries no generated repack family: a foreign target has no bake route")
        } else {
            for (floats in fixed_array(true, false)) {
                var inscope cpu = DlimCpuConfig(backend = "a-box-this-build-has-no-backend-of", rows_f32 = floats)
                set_rows_f32(!floats)
                t |> success(pin_backend_for_bake(cpu), "a foreign target arms over the repack family")
                t |> equal(active_rows_f32(), floats, "armed for a target that {floats ? "serves float rows" : "converts halves"}, the pin the other way: the target's answer")
                clear_bake_backend_override()
                t |> equal(active_rows_f32(), !floats, "the override cleared: the pin answers again (the control)")
            }
            reset_rows_f32()
        }
        if (armed) {
            pin_backend_for_bake(target)
        }
        restore_kernel_backend(seat)
    }
}

[test(description = "`image_backing_mapped` answers true for a base nobody registered - a file mapping its carrier owns - and false for no backing, for an image chunk, and for memory a host lends until its last borrower lets it go")]
def test_image_backing_mapped_is_the_carriers_own_mapping(t : T?) {
    t |> run("only a mapping its carrier owns is a backing whose pages can be let go") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        t |> success(!image_backing_mapped(null), "no backing is no mapping")
        let chunk = image_chunk_alloc(4096ul, 64ul)
        t |> success(!image_backing_mapped(chunk), "an image chunk is the heap's")
        t |> success(image_chunk_free(chunk), "the chunk goes back")
        var inscope lent : array<uint8>
        lent |> resize(4096)
        let base = unsafe(addr<void?>(lent[0]))
        t |> success(image_backing_mapped(base), "a base nobody registered reads as a mapping (the control)")
        image_backing_borrow(base)
        t |> success(!image_backing_mapped(base), "memory a host lends is the host's")
        image_backing_release(base, 4096ul)
        t |> success(image_backing_mapped(base), "the last borrower gone, the base is unregistered again")
    }
}

[test(description = "Every exact-lane tower image tag (f32, f16 and vision towers) yields the same `image_identity` under every whole CPU backend, while the control parakeet-q8 lane's identity changes with the backend")]
def test_tower_exact_lanes_are_config_free(t : T?) {
    t |> run("a tower's exact lane keys one identity whatever CPU backend the process runs; its q8 lane follows the backend") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        var whole <- [for (n in kernel_backend_names()); n; where !kernel_backend_batch_only(n) && kernel_backend_available_(n)]
        if (length(whole) < 2) {
            t |> skip("this build registers one whole CPU backend - nothing to switch between")
            return
        }
        let seat = kernel_backend_seat()
        let exact <- ["whisper-f32", "parakeet-f32", gigaam_image_tag(false), gigaam_image_tag(false, false, true), nmt_image_tag(false), "canary-f32", "canary-f16", "parakeet-f16", "gemma4a-f32", "gemma4a-f16", "qwen3a-f32", "qwen3a-f16", "tower-f32", "tower-f16", "gemma4v", "gemma3v", "gemma4uv", "qwen3v", "qwen25v"]
        var first : table<string; string>
        for (n in whole) {
            pin_kernel_backend(n)
            for (tag in exact) {
                let id = image_identity(tag)
                if (!key_exists(first, tag)) {
                    first |> insert(tag, id)
                } else {
                    t |> equal(id, first?[tag] ?? "", "{tag}: the identity under '{n}' is the one under '{whole[0]}'")
                }
            }
        }
        pin_kernel_backend(whole[0])
        let q8_first = image_identity("parakeet-q8")
        pin_kernel_backend(whole[1])
        t |> success(image_identity("parakeet-q8") != q8_first, "the control: the q8 lane's identity names the backend that repacks it ('{whole[0]}' against '{whole[1]}')")
        restore_kernel_backend(seat)
        delete first
        delete whole
    }
}

[test(description = "A save failed by the write-fault seam publishes nothing and leaves no temp file, and the next good save deletes a backdated stale temp file while a fresh one, possibly a live writer's, survives")]
def test_image_tmp_does_not_outlive_a_save(t : T?) {
    t |> run("a failed write removes the save's temp file; a temp file a killed writer left goes at the next save, a fresh one stays") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_tmp_probe.dlim")
        remove(path)
        var p <- make_probe()
        let fault_found = get_image_write_fault()
        let hits_found = image_write_fault_hits()
        set_image_write_fault(1ul)
        let saved = save_image(p, path, "img-probe")
        set_image_write_fault(0ul)
        t |> equal(image_write_fault_hits(), hits_found + 1, "the seam failed this save, once")
        t |> success(!saved && !stat(path).is_valid, "a save whose write fails declines and publishes nothing")
        t |> equal(image_tmp_count(path), 0, "the failed save's temp file is gone")
        let stale = "{path}.123.tmp"
        let fresh = "{path}.456.tmp"
        for (planted in fixed_array(stale, fresh)) {
            fopen(planted, "wb") $(f) {
                fwrite(f, "x")
            }
        }
        var mtime_err : string
        t |> success(set_mtime(stale, mktime(2020, 1, 1, 0, 0, 0), mtime_err), "the stale temp file's mtime is set back")
        t |> success(save_image(p, path, "img-probe"), "control: with the seam off the same save lands")
        t |> success(!stat(stale).is_valid, "the next save removes the temp file a killed writer left")
        t |> success(stat(fresh).is_valid, "control: a temp file written a moment ago stays - it may have a live writer")
        remove(fresh)
        remove(path)
        set_image_write_fault(fault_found)
        delete p
    }
}

[test(description = "A panic inside `with_image_destination` reaches its caller with the destination put back: the scope's own destination is gone and the one an enclosing scope named stands again")]
def test_image_destination_put_back_on_panic(t : T?) {
    t |> run("a mint's destination does not outlive its scope's panic") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let outer = path_join(test_temp_dir(), "dasllama_dest_outer.dlim")
        let inner = path_join(test_temp_dir(), "dasllama_dest_inner.dlim")
        with_image_destination(outer) {
            var inside = ""
            let why = panic_text() $ {
                with_image_destination(inner) {
                    inside = g_image_destination
                    panic("a mint inside the scope fails")
                }
            }
            t |> equal(inside, inner, "control: inside its scope the inner destination is the sink")
            t |> success(find(why, "a mint inside the scope fails") >= 0, "the panic reaches the caller ('{why}')")
            t |> equal(g_image_destination, outer, "the enclosing scope's destination stands again after the panic")
        }
    }
}

//! `n` bytes of a fixed pattern at `path`, the byte at `poke` (when inside the file) flipped
def private write_source(t : T?; path : string; n : int; poke : int = -1) {
    var b <- [for (i in range(n)); uint8((i * 131 + (i >> 9)) & 255)]
    if (poke >= 0 && poke < n) {
        b[poke] = uint8(int(b[poke]) ^ 0x5A)
    }
    let f = fopen(path, "wb")
    t |> success(f != null && fwrite(f, b) == n, "the source at {base_name(path)} is written")
    if (f != null) {
        fclose(f)
    }
    delete b
}

//! whether the image at `img` maps onto a fresh probe carrier
def private probe_maps(img : string) : bool {
    var m = ImgProbe()
    let mapped = load_image(img, m, "img-probe")
    delete m
    return mapped
}

//! the verdict the inventory beside `source` gives the image file named `file`, "" where it lists none
def private listed_verdict(source, file : string) : string {
    var inv <- dlim_inventory_(source)
    var verdict = ""
    for (im in inv) {
        if (im.file == file) {
            verdict = im.verdict
        }
    }
    delete inv
    return verdict
}

let STAMP_SOURCE_BYTES = 3145733   //! past the sixteen windows, and off a word boundary: the last window ends on five loose bytes

[test(description = "An image maps while the source beside it is the one it was minted from, declines once a sampled byte or the size changes and reads STALE source, maps again when the source is restored, and loads unchecked with no source beside it; a byte between the windows is not seen; a save's GC leaves another lane's image of a replaced source and the explicit GC removes it; a split's shards, a lone shard and a directory's files are each the source, and only a lane-named image answers for one")]
def test_image_answers_for_its_source(t : T?) {
    t |> run("the file source: a change in the first, the last and the loose bytes declines, the restored file maps") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let source = path_join(test_temp_dir(), "dasllama_stamp_src.bin")
        let img = "{source}.img-probe.dlim"
        write_source(t, source, STAMP_SOURCE_BYTES)
        var p <- make_probe()
        t |> success(save_image(p, img, "img-probe"), "the image is minted beside its source")
        t |> success(probe_maps(img), "the image maps while its source stands as minted")
        t |> success(listed_verdict(source, base_name(img)) != "STALE source", "control: the inventory does not call it stale")
        for (poke in fixed_array(0, 40000, STAMP_SOURCE_BYTES - 30000, STAMP_SOURCE_BYTES - 1)) {
            write_source(t, source, STAMP_SOURCE_BYTES, poke)
            t |> success(!probe_maps(img), "a source whose byte {poke} changed declines its image")
            t |> equal(listed_verdict(source, base_name(img)), "STALE source", "and the inventory names why (byte {poke})")
        }
        write_source(t, source, STAMP_SOURCE_BYTES + 1)
        t |> success(!probe_maps(img), "a source one byte longer declines its image")
        write_source(t, source, STAMP_SOURCE_BYTES, 100000)
        t |> success(probe_maps(img), "a byte between two windows is not sampled: the image still maps")
        write_source(t, source, STAMP_SOURCE_BYTES)
        t |> success(probe_maps(img), "the source restored, the image maps again")
        // the image answers for no source: alone under a name that spells none, and beside nothing
        let alone = path_join(test_temp_dir(), "dasllama_stamp_alone.dlim")
        var why : string
        t |> success(copy_file(img, alone, true, why), "the image is copied to a name that spells no source: {why}")
        write_source(t, source, STAMP_SOURCE_BYTES, 0)
        t |> success(!probe_maps(img), "control: beside its changed source the image declines")
        t |> success(probe_maps(alone), "the copy, beside no source, maps")
        remove(source)
        t |> success(probe_maps(img), "with the source gone the image maps")
        // an image minted beside no source records none, and a file that appears there later is not its source
        remove(img)
        t |> success(save_image(p, img, "img-probe"), "the image is minted with no source beside it")
        write_source(t, source, STAMP_SOURCE_BYTES)
        t |> success(probe_maps(img), "an image that recorded no source maps beside a file that came later")
        // the cold build's tee to disk stamps as the file save does
        remove(img)
        var src <- make_probe()
        var cold = ImgProbe()
        t |> success(image_from_carrier(src, cold, img, "img-probe"), "the in-memory build tees its image beside the source")
        delete cold
        t |> success(probe_maps(img), "the teed image maps")
        write_source(t, source, STAMP_SOURCE_BYTES, 0)
        t |> success(!probe_maps(img), "and declines once its source changes")
        // the replaced source may come back: a save's GC leaves another lane's image of it, the explicit GC removes it,
        // and the image named by its own path says why it declines
        dlim_gc_stale(source, "img-other")
        t |> success(stat(img).is_valid, "another lane's save leaves the image of the replaced source")
        let refusal = panic_text() {
            refuse_moved_source(img)
        }
        t |> success(refusal |> find("was minted from another file than") >= 0 && refusal |> find(base_name(source)) >= 0,
            "the named image's refusal names the source beside it: {refusal}")
        let apart = panic_text() {
            refuse_moved_source(alone)
        }
        t |> equal(apart, "", "control: the copy beside no source is not refused for it")
        let cleaned = dlim_clean_(source, true)
        t |> success(cleaned.removed >= 1 && !stat(img).is_valid, "the explicit GC removes it ({cleaned.removed} removed)")
        remove(source)
        remove(alone)
        delete p
    }
    t |> run("a small source is stamped whole; a split GGUF's every shard and a directory's every file are the source") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        var p <- make_probe()
        let small = path_join(test_temp_dir(), "dasllama_stamp_small.bin")
        let small_img = "{small}.img-probe.dlim"
        write_source(t, small, 70001)
        t |> success(save_image(p, small_img, "img-probe"), "the image of a 70001-byte source")
        write_source(t, small, 70001, 35000)
        t |> success(!probe_maps(small_img), "any byte of a source no longer than the windows is read")
        write_source(t, small, 70001)
        t |> success(probe_maps(small_img), "control: the restored small source maps its image")
        remove(small)
        remove(small_img)
        let shard1 = path_join(test_temp_dir(), "dasllama_stamp-00001-of-00002.gguf")
        let shard2 = path_join(test_temp_dir(), "dasllama_stamp-00002-of-00002.gguf")
        let split_img = "{shard1}.img-probe.dlim"
        write_source(t, shard1, 5000)
        write_source(t, shard2, 6000)
        t |> success(save_image(p, split_img, "img-probe"), "the image of a two-shard source, named for the first")
        t |> success(probe_maps(split_img), "the split source's image maps")
        write_source(t, shard2, 6000, 17)
        t |> success(!probe_maps(split_img), "a change in the second shard declines the image")
        write_source(t, shard2, 6000)
        t |> success(probe_maps(split_img), "control: the second shard restored, the image maps")
        remove(shard1)
        remove(shard2)
        remove(split_img)
        // a split whose sibling shard is missing is stamped as the one file it is
        let lone = path_join(test_temp_dir(), "dasllama_stamp_lone-00001-of-00002.gguf")
        let lone_img = "{lone}.img-probe.dlim"
        write_source(t, lone, 5000)
        t |> success(save_image(p, lone_img, "img-probe") && probe_maps(lone_img), "the image of a shard whose sibling is missing maps")
        write_source(t, lone, 5000, 17)
        t |> success(!probe_maps(lone_img), "and declines once that shard changes")
        remove(lone)
        remove(lone_img)
        // a name answers for a source only as an image named for a lane, whatever file its stem points at
        let plain = path_join(test_temp_dir(), "dasllama_stamp_plain")
        write_source(t, plain, 100)
        t |> equal(image_source_beside("{plain}.dlim"), "", "an image named for no lane stands beside no source")
        t |> equal(image_source_beside("{plain}.lane.txt"), "", "a name that is no image answers for no source")
        t |> equal(image_source_beside("{plain}.lane.dlim"), plain, "control: the lane-named image answers for the file beside it")
        remove(plain)
        let folder = path_join(test_temp_dir(), "dasllama_stamp_dir")
        let folder_img = "{folder}.img-probe.dlim"
        mkdir(folder)
        write_source(t, path_join(folder, "a.bin"), 3000)
        write_source(t, path_join(folder, "b.bin"), 4000)
        t |> success(save_image(p, folder_img, "img-probe"), "the image of a directory source")
        t |> success(probe_maps(folder_img), "the directory's image maps")
        write_source(t, path_join(folder, "b.bin"), 4000, 9)
        t |> success(!probe_maps(folder_img), "a change in one of the directory's files declines the image")
        write_source(t, path_join(folder, "b.bin"), 4000)
        t |> success(probe_maps(folder_img), "control: the file restored, the image maps")
        write_source(t, path_join(folder, "inner.lane.dlim"), 10)
        t |> success(probe_maps(folder_img), "an image minted inside the directory is no file of the source: the directory's image still maps")
        write_source(t, path_join(folder, "c.bin"), 10)
        t |> success(!probe_maps(folder_img), "a file added to the directory declines the image")
        for (name in fixed_array("a.bin", "b.bin", "c.bin", "inner.lane.dlim")) {
            remove(path_join(folder, name))
        }
        rmdir(folder)
        remove(folder_img)
        delete p
    }
    t |> run("the verdict: a peek whose source moved reads STALE source, after the version and layout verdicts") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        var current <- dlim_current_identities()
        let moved = DlimPeek(valid = true, version = IMAGE_VERSION, identity = image_identity("img-probe"), source_moved = true)
        t |> equal(dlim_image_verdict(moved, current), "STALE source")
        let old = DlimPeek(valid = true, version = IMAGE_VERSION - 1, identity = image_identity("img-probe"), source_moved = true)
        t |> equal(dlim_image_verdict(old, current), "STALE v{IMAGE_VERSION - 1}", "an older version is named first")
        let stays = DlimPeek(valid = true, version = IMAGE_VERSION, identity = image_identity("img-probe"))
        t |> success(dlim_image_verdict(stays, current) != "STALE source", "control: a peek whose source stands is not stale")
        delete current
    }
}

[test(description = "An image whose lane folds a split head records that head: it maps while the head stands as minted, declines once the head is replaced under its name and reads STALE source, maps again with the head restored or gone; a headed lane's image that records no head declines to the load its head rides; a head pinned from another folder is recorded by its path, a same-named head beside the source is another head to the load, and a peek re-reads the pinned one where it was; a head beside its source is recorded by name, so an image copied with both answers for the head beside it; the in-memory build's tee records the head; an image whose lane folds no head, or that stands beside no source, answers for none")]
def test_image_answers_for_its_head(t : T?) {
    t |> run("the head beside its trunk: replaced under its name the image declines, restored or gone it maps") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let source = path_join(test_temp_dir(), "dasllama_head_trunk.gguf")
        let head = path_join(test_temp_dir(), "mtp-dasllama_head_trunk.gguf")
        write_source(t, source, 5000)
        var p <- make_probe()
        let pin = mtp_head_path_pin()
        let raised = panic_text() {
            with_mtp_head_path(head) {
                panic("a block that leaves by panic")
            }
        }
        let after = mtp_head_path_pin()
        t |> success(raised |> find("leaves by panic") >= 0 && after.set == pin.set && after.path == pin.path, "a block that panics leaves the head pin as it found it")
        with_mtp_head_path("") {
            let bare = image_path_for(source, "img-probe")
            t |> success(save_image(p, bare, "img-probe"), "the trunk alone mints its image")
            write_source(t, head, 7000)
            let img = image_path_for(source, "img-probe")
            t |> success(img != bare && img |> ends_with("-mtp-dasllama_head_trunk.dlim"), "control: the head takes its own lane ({base_name(img)})")
            t |> success(probe_maps(bare), "the trunk-alone lane folds no head and answers for none")
            t |> success(save_image(p, img, "img-probe"), "the headed image is minted")
            t |> success(probe_maps(img), "the image maps while its head stands as minted")
            t |> success(listed_verdict(source, base_name(img)) != "STALE source", "control: the inventory does not call it stale")
            write_source(t, head, 7000, 17)
            t |> success(!probe_maps(img), "a head replaced under its name declines the image")
            t |> equal(listed_verdict(source, base_name(img)), "STALE source", "and the inventory names it stale")
            let refusal = panic_text() {
                refuse_moved_source(img)
            }
            t |> success(refusal |> find("another split head") >= 0, "the named image's refusal names the head: {refusal}")
            remove(source)
            t |> success(probe_maps(img), "beside no source the image answers for no head")
            write_source(t, source, 5000)
            write_source(t, head, 7000)
            t |> success(probe_maps(img), "the head restored, the image maps again")
            remove(img)
            var src <- make_probe()
            var cold = ImgProbe()
            t |> success(image_from_carrier(src, cold, img, "img-probe"), "the in-memory build tees the headed image beside the source")
            delete cold
            t |> success(probe_maps(img), "the teed image records its head: it maps")
            remove(head)
            t |> success(probe_maps(img), "with the head gone the image maps")
            t |> success(save_image(p, img, "img-probe"), "the headed lane is minted again with no head beside the trunk")
            t |> success(probe_maps(img), "control: with no head to ride, the image that records none maps")
            write_source(t, head, 7000)
            t |> success(!probe_maps(img), "the load its head rides declines the image that records no head")
            remove(img)
            remove(bare)
        }
        remove(head)
        remove(source)
        delete p
    }
    t |> run("the head pinned from another folder: recorded by its path, and a same-named head beside the trunk is another head") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let source = path_join(test_temp_dir(), "dasllama_head_trunk.gguf")
        let near = path_join(test_temp_dir(), "mtp-dasllama_head_trunk.gguf")
        let folder = path_join(test_temp_dir(), "dasllama_head_far")
        let far = path_join(path_join(test_temp_dir(), "dasllama_head_far"), "mtp-dasllama_head_trunk.gguf")
        mkdir(folder)
        write_source(t, source, 5000)
        write_source(t, near, 7000)
        write_source(t, far, 7000, 99)
        var p <- make_probe()
        var img = ""
        with_mtp_head_path(far) {
            img = image_path_for(source, "img-probe")
            t |> success(save_image(p, img, "img-probe") && probe_maps(img), "the image minted under the pinned head maps under it")
        }
        with_mtp_head_path("") {
            t |> equal(image_path_for(source, "img-probe"), img, "control: the head beside the trunk takes the same lane")
            t |> success(!probe_maps(img), "the same-named head beside the trunk is not the head the image was minted with")
            t |> success(listed_verdict(source, base_name(img)) != "STALE source", "the inventory, with no pin, reads the pinned head where it was")
            write_source(t, far, 7000, 100)
            t |> equal(listed_verdict(source, base_name(img)), "STALE source", "and names the image stale once that file changes")
            patch_u32(t, img, 72l, 0x7fffffffu)
            t |> success(listed_verdict(source, base_name(img)) != "STALE source", "a path length past the page's room reads as no path recorded")
            t |> success(!probe_maps(img), "and the load still answers for the stamp")
        }
        for (f in fixed_array(img, near, far, source)) {
            remove(f)
        }
        rmdir(folder)
        delete p
    }
    t |> run("the head beside its trunk is recorded by name: moved together, the image answers for the head beside it") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let folder = path_join(test_temp_dir(), "dasllama_head_moved")
        let source = path_join(test_temp_dir(), "dasllama_head_trunk.gguf")
        let head = path_join(test_temp_dir(), "mtp-dasllama_head_trunk.gguf")
        let names = fixed_array(base_name(source), base_name(head))
        mkdir(folder)
        write_source(t, source, 5000)
        write_source(t, head, 7000)
        var p <- make_probe()
        with_mtp_head_path("") {
            let img = image_path_for(source, "img-probe")
            let moved = path_join(folder, base_name(img))
            t |> success(save_image(p, img, "img-probe"), "the headed image is minted")
            var why : string
            for (f in fixed_array(names[0], names[1], base_name(img))) {
                t |> success(copy_file(path_join(test_temp_dir(), f), path_join(folder, f), true, why), "{f} is copied: {why}")
            }
            write_source(t, head, 7000, 17)
            t |> equal(listed_verdict(source, base_name(img)), "STALE source", "control: where the head was replaced the image is stale")
            t |> success(listed_verdict(path_join(folder, names[0]), base_name(img)) != "STALE source", "the copy reads the head beside it, not the one it was minted beside")
            t |> success(probe_maps(moved), "and maps")
            for (f in fixed_array(img, moved, path_join(folder, names[0]), path_join(folder, names[1]))) {
                remove(f)
            }
        }
        remove(head)
        remove(source)
        rmdir(folder)
        delete p
    }
}

[test(description = "On a synthetic carrier the .dlim image round-trips planes and nested fields element-exact, declines wrong tag, version, meta, section-count, size and absent files, tees the cold in-memory build to disk, and spells lanes, rope suffixes and the no-head lane - its identity element, and no split head riding it")]
def test_image_mechanics(t : T?) {
    t |> run("synthetic carrier: round trip, nested planes, declines, unmap-remap") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_probe.dlim")
        var p <- make_probe()
        t |> success(save_image(p, path, "img-probe"), "save")
        t |> success(stat(path).is_valid, "file exists")
        t |> equal(stat(path).size % uint64(IMAGE_PAGE), 0ul, "file is a page multiple")

        var m = ImgProbe()
        let epoch0 = weights_epoch()
        t |> success(load_image(path, m, "img-probe"), "load")
        t |> equal(weights_epoch(), epoch0, "an image load moves no weights epoch: a map invalidates no other carrier's device state")
        t |> success(m.image_map != null, "image-backed")
        t |> equal(m.tagv, p.tagv)
        t |> equal(m.n, p.n)
        t |> equal(m.name, p.name)
        t |> equal(length(m.labels), 3)
        t |> equal(m.labels[0], "alpha")
        t |> equal(m.labels[1], "")
        t |> equal(m.labels[2], "omega")
        t |> equal(m.nested.k, 99l)
        t |> success(m.nested.image_map == null, "the OUTER struct owns the mapping")
        t |> equal(count_mismatch(m.plane_f, p.plane_f), 0l, "plane_f element-exact")
        t |> equal(count_mismatch(m.plane_b, p.plane_b), 0l, "plane_b element-exact")
        t |> equal(count_mismatch(m.nested.blob, p.nested.blob), 0l, "nested.blob element-exact")
        delete m   // forgets the borrowed planes + unmaps

        var m2 = ImgProbe()
        t |> success(load_image(path, m2, "img-probe"), "re-map after unmap")
        t |> equal(long_length(m2.nested.blob), 2048l)
        delete m2

        t |> success(save_image(p, path, "img-probe"), "re-save over an existing image")
        var m2b = ImgProbe()
        t |> success(load_image(path, m2b, "img-probe"), "re-saved image maps")
        delete m2b

        // the v7 meta head: peek reads version + identity + embedded config WITHOUT loading,
        // and the embedded config re-derives the exact identity the image was baked under
        let pk = image_peek(path)
        t |> success(pk.valid, "peek: header sane")
        t |> equal(pk.version, IMAGE_VERSION, "peek: version")
        t |> equal(pk.identity, image_identity("img-probe"), "peek: baked identity string")
        var pcfg = DlimConfiguration()
        t |> success(dlim_config_from_json(pk.config_json, pcfg), "peek: embedded config JSON parses")
        t |> equal(image_identity_of(pcfg, "img-probe"), pk.identity, "peek: config re-derives the identity")

        var m3 = ImgProbe()
        t |> success(!load_image(path, m3, "wrong-tag"), "identity mismatch declines")
        patch_u32(t, path, 4l, 0xDEADu)
        var m4 = ImgProbe()
        t |> success(!load_image(path, m4, "img-probe"), "version mismatch declines")
        patch_u32(t, path, 4l, uint(IMAGE_VERSION))
        var m5 = ImgProbe()
        t |> success(load_image(path, m5, "img-probe"), "restored version maps again")
        delete m5
        let mb = read_u32_at(t, path, 24l)
        patch_u32(t, path, 24l, mb - 4u)   // truncate the meta tail: the archive under-reads its last field
        var m5c = ImgProbe()
        t |> success(!load_image(path, m5c, "img-probe"), "truncated meta blob declines")
        patch_u32(t, path, 24l, 0u)   // an empty meta blob is malformed, not an OOB addr
        var m5d = ImgProbe()
        t |> success(!load_image(path, m5d, "img-probe"), "zero-size meta blob declines")
        patch_u32(t, path, 24l, mb)
        patch_u32(t, path, 12l, 7u)   // header now lies about the section count
        var m5b = ImgProbe()
        t |> success(!load_image(path, m5b, "img-probe"), "section-count-lying header declines")
        patch_u32(t, path, 12l, 3u)   // the probe's true count: plane_f, plane_b, nested.blob
        patch_u32(t, path, 32l, 0x1u)   // header now lies about the file size
        var m6 = ImgProbe()
        t |> success(!load_image(path, m6, "img-probe"), "size-lying header declines")
        t |> success(remove(path), "probe image removed")   // also makes the absent-decline below honest
        var m7 = ImgProbe()
        t |> success(!load_image(path, m7, "img-probe"), "absent file declines")
        delete p

        // an OWNED array that merely holds a lock has the same lock/magic signature as a
        // borrowed view — forget must refuse it loudly (silently "forgetting" leaks storage)
        var owned : array<float>
        owned |> resize(4)
        var caught = false
        for (x in owned) {
            feint("{x}")
            try {
                unsafe(_builtin_forget_temp_array(owned))
            } recover {
                caught = true
            }
            break
        }
        t |> success(caught, "forget on an owned locked array is a loud error")
        delete owned
    }
    t |> run("synthetic carrier: the facade's decline names the minted version when that is the reason") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_stale.dlim")
        var p <- make_probe()
        t |> success(save_image(p, path, "img-probe"), "save")
        delete p
        let foreign = facade_decline_of(path)
        t |> success(find(foreign, "is not a prepared image for this box/knobs") >= 0, "an image of this version under a foreign identity declines as a wrong-box image:\n{foreign}")
        t |> success(find(foreign, "was minted at IMAGE_VERSION") < 0, "and says nothing about a version that matches:\n{foreign}")
        patch_u32(t, path, 4l, 0xDEADu)
        let stale = facade_decline_of(path)
        t |> success(find(stale, "was minted at IMAGE_VERSION {int(0xDEADu)}") >= 0, "a stale image's decline names the version it was minted at:\n{stale}")
        t |> success(find(stale, "this build reads {IMAGE_VERSION}") >= 0, "and the version this build reads:\n{stale}")
        t |> success(remove(path), "stale image removed")
    }
    t |> run("synthetic carrier: the cold rail builds in memory, tees to disk, serves the chunk") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_chunk.dlim")
        var truth <- make_probe()   // the off-rail reference, untouched by the build
        var src <- make_probe()
        var cold = ImgProbe()
        let epoch0 = weights_epoch()
        t |> success(image_from_carrier(src, cold, path, "img-probe"), "cold build + adopt")
        t |> success(cold.image_map != null, "the cold load serves an image, not the carrier")
        t |> equal(weights_epoch(), epoch0, "nor does a chunk adopt")
        t |> success(long_length(src.plane_f) == 0l, "the build consumed the source planes")
        delete src
        t |> equal(cold.tagv, truth.tagv)
        t |> equal(cold.name, truth.name)
        t |> equal(length(cold.labels), 3)
        t |> equal(cold.nested.k, 99l)
        t |> equal(count_mismatch(cold.plane_f, truth.plane_f), 0l, "chunk plane_f element-exact")
        t |> equal(count_mismatch(cold.nested.blob, truth.nested.blob), 0l, "chunk nested.blob element-exact")

        // the tee: what landed on disk must be the very image being served
        t |> success(stat(path).is_valid, "the cold build wrote the .dlim")
        t |> equal(stat(path).size, cold.image_bytes, "the file is exactly the chunk")
        var warm = ImgProbe()
        t |> success(load_image(path, warm, "img-probe"), "the tee'd file maps")
        t |> equal(count_mismatch(warm.plane_f, cold.plane_f), 0l, "mapped vs chunk plane_f")
        t |> equal(count_mismatch(warm.nested.blob, cold.nested.blob), 0l, "mapped vs chunk nested.blob")
        delete warm
        delete cold   // frees the chunk (image_chunk_free), not an unmap
        remove(path)

        // no path = no file: the image still gets built and served, nothing lands on disk
        var src2 <- make_probe()
        var mem_only = ImgProbe()
        t |> success(image_from_carrier(src2, mem_only, "", "img-probe"), "build with no save target")
        t |> success(mem_only.image_map != null, "still image-backed")
        t |> equal(count_mismatch(mem_only.plane_f, truth.plane_f), 0l, "memory-only plane_f element-exact")
        delete src2
        delete mem_only
        delete truth
    }
    t |> run("DlimConfiguration JSON round-trips with the identity intact") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let dc = dlim_config_current("q8")
        let js = dlim_config_json(dc)
        t |> success(!empty(js), "config serializes")
        var back = DlimConfiguration()
        t |> success(dlim_config_from_json(js, back), "JSON parses back")
        t |> equal(image_identity_of(back), image_identity_of(dc), "identity survives the round trip")
        var junk = DlimConfiguration()
        t |> success(!dlim_config_from_json("not a config", junk), "garbage declines")
    }
    t |> run("lanes: the file name spells the lane, a legacy image is adopted, a save reaps its own lane only, a stale lane re-bakes in place") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let fake = path_join(test_temp_dir(), "dasllama_lane.gguf")
        let fk = fopen(fake, "wb")   // the inventory scans the siblings of an existing source file
        t |> success(fk != null, "the fake source exists")
        fclose(fk)
        t |> equal(dlim_file_lane("m.gguf.metal.dlim"), "metal", "the last dot-segment is the lane")
        t |> equal(dlim_file_lane("m.Q4_K_M.gguf.cpu-arm-i8mm-fp32.dlim"), "cpu-arm-i8mm-fp32", "the source's own dots stay out of the lane")
        t |> equal(dlim_file_lane("m.gguf.0xc09d7ce0fafeac5c.dlim"), "", "a hash-named legacy image has no lane")
        t |> equal(dlim_file_lane("no-such-model.gguf"), "", "a file that is no image has no lane")
        t |> equal(dlim_file_lane("m.dlim"), "", "an image with no lane segment has none")
        let prev_rope = rope_scaling_override()
        set_rope_scaling_override(RopeScalingOverride())   // the cells below spell lanes with the override off; the env may have seeded one
        t |> equal(image_lane_name("whisper-f32"), "whisper-f32", "a family tag is its own lane")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal", "the blob flavor's lane")
        t |> equal(image_lane_name("vulkan|m2n b8192 l4"), "vulkan", "the vulkan plan folds to one lane")
        t |> equal(image_lane_name("a b|c/d"), "a-b-c-d", "a lane keeps letters, digits, _ and - alone")
        t |> equal(image_lane_name("", "fp32"), "{image_lane_name()}-fp32", "an off-q8 quant suffixes the lane")
        t |> equal(image_lane_name(METAL_IMAGE_TAG, "q8", true), "metal-mtp", "a split head riding the load suffixes the lane")
        t |> equal(image_lane_name("vulkan", "q8", true, "D:/models/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf"), "vulkan-mtp-Qwen3-8-Flash-Next-shared-Q8_0", "... with the head file's stem folded in, its mtp- prefix dropped and its dots sanitized, so two heads take two lanes")
        let prev_serve = get_iq3s_serve_pin()
        set_iq3s_serve_pin("auto")
        let planar_auto = image_lane_name()
        set_iq3s_serve_pin("lut")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal-lut", "the IQ3_S serve pin suffixes the blob lane")
        t |> equal(image_lane_name(), "{planar_auto}-lut", "and the planar lane")
        set_iq3s_serve_pin("grid")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal-grid", "the grid pin too")
        set_iq3s_serve_pin("auto")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal", "auto reads the bare blob lane")
        set_iq3s_serve_pin(prev_serve)
        let dc = DlimConfiguration(metal_on = true)
        t |> equal(dlim_identity_tag(image_identity_of(dc, METAL_IMAGE_TAG)), METAL_IMAGE_TAG, "the blob identity's tag stays parseable")
        static_if (typeinfo builtin_module_exists(llvm)) {
            t |> equal(image_lane_name(), "cpu-{cpu_class_name(tune_native_target().klass)}", "the planar lane names the box's tune class")
        } else {
            t |> equal(image_lane_name(), "cpu-{get_architecture_name()}", "the planar lane names the architecture where dasLLVM is not built")
        }
        let eight = "v{IMAGE_VERSION}|q8|arm64-gen|s16|q8 mr8 b0 g4|kq 8/8/4/8|q51 mr4|nat 1101"
        t |> equal(dlim_identity_lane(eight), eight, "an identity short of DLIM_IDENTITY_FIELDS is its own lane, never cross-matched")
        // two images baked under the box-bound identity, then the tags registered config-free: the
        // same lanes, another identity - OTHER, never FOREIGN
        var p <- make_probe()
        let stray = "{fake}.0xfeedfacecafebeef.dlim"
        t |> success(save_image(p, stray, "img-lane"), "a legacy-named image of the lane's (quant, tag) off the hash path")
        let lane2 = "{fake}.img-lane-2.dlim"
        t |> success(save_image(p, lane2, "img-lane-2"), "a second lane's image")
        register_image_family_tag("img-lane", true)
        register_image_family_tag("img-lane-2", true)
        t |> equal(dlim_identity_tag(image_identity("img-lane")), "img-lane", "the identity writes DLIM_IDENTITY_FIELDS fields before the tag")
        // the image a pre-lane build minted: the identity hash names it, the lane adopts it
        let legacy = "{fake}.{hash(image_identity("img-lane", "q8"))}.dlim"
        t |> success(save_image(p, legacy, "img-lane"), "a legacy-named image at the identity-hash path")
        let path = image_path_for(fake, "img-lane")
        t |> equal(base_name(path), "{base_name(fake)}.img-lane.dlim", "the lane path")
        t |> success(!stat(legacy).is_valid && stat(path).is_valid, "the image at the identity-hash path is adopted into the lane")
        var inv <- dlim_inventory_(fake)
        t |> equal(length(inv), 3, "three images beside the source")
        for (im in inv) {
            t |> equal(im.verdict, im.path == path ? "CURRENT" : "OTHER", "{im.file}: the box-bound identity against the config-free one")
            t |> equal(im.lane, im.path == stray ? "" : (im.path == path ? "img-lane" : "img-lane-2"), "{im.file}: the lane the name spells")
        }
        delete inv
        // the lane's own save: the image at the lane path is rewritten; its GC reaps the legacy-named other of
        // its own (quant, tag) and leaves the other lane's OTHER alone
        t |> success(save_image(p, path, "img-lane"), "re-bake in place")
        dlim_gc_stale(fake, "img-lane")
        t |> success(!stat(stray).is_valid, "a legacy-named image of this lane's (quant, tag) under another identity goes with the save")
        t |> success(stat(lane2).is_valid, "another lane's OTHER image survives this lane's save")
        var m = ImgProbe()
        t |> success(load_image(path, m, "img-lane"), "the re-baked lane image maps")
        delete m
        // the explicit clean: a lane-named OTHER stays
        let r = dlim_clean_(fake, true)
        t |> equal(r.removed, 0, "the clean removes no lane-named image ({r.removed})")
        t |> success(stat(path).is_valid && stat(lane2).is_valid, "both lanes stay")
        // version-stale goes in any lane
        patch_u32(t, lane2, 4l, 0xDEADu)
        dlim_gc_stale(fake, "img-lane")
        t |> success(!stat(lane2).is_valid, "a version-stale image of another lane goes")
        delete p
        remove(path)
        remove(fake)
        set_rope_scaling_override(prev_rope)
    }
    t |> run("lanes: the rope-scaling override is a lane suffix and an identity element") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let prev = rope_scaling_override()
        set_rope_scaling_override(RopeScalingOverride())   // the plain spellings, whatever DASLLAMA_ROPE_SCALING seeded ({prev.kind})
        let plain_lane = image_lane_name()
        let plain_id = image_identity()
        set_rope_scaling_override(RopeScalingOverride(kind = "YARN", scale = 4.0, orig_ctx = 32768l))
        t |> equal(rope_scaling_override().kind, "yarn", "the kind reads lower-case")
        t |> equal(image_lane_name(), "{plain_lane}-yarn4", "the planar lane takes the yarn suffix")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal-yarn4", "so does the blob lane")
        register_image_family_tag("img-lane-free", true)
        t |> equal(image_lane_name("img-lane-free"), "img-lane-free", "a config-free family's lane takes none - its identity carries no override")
        t |> success(find(image_identity(), " rope yarn4/32768") >= 0, "the identity spells the factor and the original context ({image_identity()})")
        t |> equal(dlim_identity_tag(image_identity("img-lane")), "img-lane", "the element rides inside the last fixed field - the tag still parses")
        set_rope_scaling_override(RopeScalingOverride(kind = "yarn", scale = 4.0, orig_ctx = 32768l, beta_fast = 16.0, beta_slow = 2.0))
        t |> success(find(image_identity(), " rope yarn4/32768/16/2") >= 0, "set betas ride the identity ({image_identity()})")
        t |> equal(image_lane_name(), "{plain_lane}-yarn4", "and not the lane")
        set_rope_scaling_override(RopeScalingOverride(kind = "linear", scale = 2.5))
        t |> success(find(image_identity(), " rope linear2.5") >= 0, "a linear factor spells as it reads ({image_identity()})")
        t |> equal(image_lane_name(), "{plain_lane}-linear2-5", "the linear lane - the dot yields to the file name's segment reader")
        set_rope_scaling_override(RopeScalingOverride(kind = "none"))
        t |> equal(image_lane_name(), "{plain_lane}-norope", "dropping a file's scaling is its own lane")
        t |> success(find(image_identity(), " rope none") >= 0, "and its own identity ({image_identity()})")
        set_rope_scaling_override(RopeScalingOverride())
        t |> equal(image_identity(), plain_id, "the override off leaves the identity as it was")
        set_rope_scaling_override(prev)
    }
    t |> run("lanes: a load that takes no NextN head is its own lane and identity, and attaches no split head") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let pin = nextn_head__pin()
        let prev = rope_scaling_override()
        set_rope_scaling_override(RopeScalingOverride())
        set_nextn_head_(true)
        let plain_lane = image_lane_name()
        let plain_id = image_identity()
        let trunk = path_join(test_temp_dir(), "dasllama_nohead.gguf")
        let head = path_join(test_temp_dir(), "mtp-dasllama_nohead.gguf")
        for (f in [trunk, head]) {
            let fk = fopen(f, "wb")
            t |> success(fk != null, "the fake file {base_name(f)} exists")
            fclose(fk)
        }
        t |> equal(mtp_head_sidecar(trunk), head, "control: with the head taken the sibling head rides the load")
        set_nextn_head_(false)
        t |> equal(image_lane_name(), "{plain_lane}-nohead", "the planar lane takes the no-head suffix")
        t |> equal(image_lane_name(METAL_IMAGE_TAG), "metal-nohead", "so does the blob lane")
        t |> equal(image_lane_name("vulkan"), "vulkan-nohead", "and a discrete home's lane")
        register_image_family_tag("img-lane-free", true)
        t |> equal(image_lane_name("img-lane-free"), "img-lane-free", "a config-free family's lane takes none")
        t |> success(find(image_identity(), " nohead") >= 0, "the identity spells the ask ({image_identity()})")
        t |> equal(dlim_identity_tag(image_identity("img-lane")), "img-lane", "the element rides inside the last fixed field - the tag still parses")
        t |> equal(mtp_head_sidecar(trunk), "", "no split head rides a load that takes none")
        t |> success(!(image_path_for(trunk) |> ends_with("-mtp.dlim")) && image_path_for(trunk) |> ends_with("-nohead.dlim"), "the image path folds no head ({base_name(image_path_for(trunk))})")
        set_nextn_head_(true)
        t |> equal(image_identity(), plain_id, "the ask off leaves the identity as it was")
        remove(trunk)
        remove(head)
        set_rope_scaling_override(prev)
        restore_nextn_head_(pin)
    }
}

//! whether the load of `path` under `tag` panics - an image refused at its open
def private open_refused(path, tag : string) : bool {
    var refused = false
    try {
        var m = ImgProbe()
        load_image(path, m, tag)
        delete m
    } recover {
        refused = true
    }
    return refused
}

[test(description = "An image is opened by its own home alone: the synthetic carrier saved as the CPU's, Metal's, a discrete model lane's and a lane's Metal flavor is refused where another home is asked - a CPU image under Metal, a Metal image under the CPU, a discrete lane under the CPU, a Metal flavor under its CPU lane - and each maps under its own home's tag; `image_tag_home` names every tag's home")]
def test_image_opened_by_its_own_home(t : T?) {
    register_image_flavor_tag("img-probe-metal", "img-probe")
    t |> equal(image_tag_home(""), "CPU", "the model's CPU lane")
    t |> equal(image_tag_home("img-probe"), "CPU", "a lane's own tag")
    t |> equal(image_tag_home(METAL_IMAGE_TAG), "Metal", "the model's Metal lane")
    t |> equal(image_tag_home("vulkan|m0 b0"), "Vulkan", "a Vulkan model lane")
    t |> equal(image_tag_home("cuda|m0 b0"), "CUDA", "a CUDA model lane")
    t |> equal(image_tag_home("img-probe-metal"), "Metal", "a lane's Metal flavor")
    let path = path_join(test_temp_dir(), "dasllama_img_home.dlim")
    var p <- make_probe()
    for (baked, asked in fixed_array("img-probe", METAL_IMAGE_TAG, "vulkan|m0 b0", "img-probe-metal"),
            fixed_array(METAL_IMAGE_TAG, "", "", "img-probe")) {
        t |> success(save_image(p, path, baked), "the {image_tag_home(baked)} image '{baked}' saves")
        t |> success(open_refused(path, asked), "the {image_tag_home(baked)} image '{baked}' is refused where the {image_tag_home(asked)} home is asked")
        var own = ImgProbe()
        t |> success(load_image(path, own, baked), "the control: '{baked}' maps where its own home is asked")
        delete own
    }
    delete p
    remove(path)
}

// ===== real carriers: gguf load vs mapped image load =====

// first config field whose value differs between two loads ("" = none) — catches an arch
// configure clobbering serialized gguf overrides even when short gens can't (sliding_window
// only bites past the window)
def private config_diff_field(a, b : Config) : string {
    var names, vals : array<string>
    apply(a) $(name : string; field) {
        names |> push(name)
        vals |> push("{field}")
    }
    var bad = ""
    var i = 0
    apply(b) $ [unused_argument(name)] (name : string; field) {
        if (empty(bad) && "{field}" != vals[i]) {
            bad = "{names[i]}: gguf={vals[i]} image={field}"
        }
        i++
    }
    delete names
    delete vals
    return bad
}

def private text_image_roundtrip(t : T?; path : string; n_gen : int) {
    own_load("writes a `.dlim` image beside the file: cold mint, warm map, re-map")
    let img = image_path_for(path, moe_gpu_bake_tag())   // each lane is its mode's: an armed tier's cold load mints the vulkan lane
    remove(img)   // cold start: the first facade load must build + save
    // the truth is the load that writes no file - the CPU home's mint into memory, the GPU homes' own rails - so the
    // saved image's cold, warm and re-mapped loads answer to a model that never touched the disk
    var g <- load_model_(path, QuantMode.q8)
    var cfg_a := g.config   // kept past delete for the round-trip compare
    if (g.config.seq_len > 2048l) {
        g.config.seq_len = 2048l
    }
    var prompt <- encode(g, "Once upon a time")
    var ga <- greedy_gen(g, prompt, n_gen)
    delete g
    var a <- load_model(path, QuantMode.q8)
    t |> success(a.image_map != null, "cold load serves the image it built")
    t |> success(stat(img).is_valid, "cold load saved an image")
    if (a.config.seq_len > 2048l) {
        a.config.seq_len = 2048l
    }
    var gcold <- greedy_gen(a, prompt, n_gen)
    t |> success(!empty(ga) && count_mismatch(ga, gcold) == 0l, "gguf vs cold-built image tokens")
    delete gcold
    delete a
    var b <- load_model(path, QuantMode.q8)
    t |> success(b.image_map != null, "warm load is image-backed")
    let cfg_diff = config_diff_field(cfg_a, b.config)
    t |> success(empty(cfg_diff), "config round-trips exactly ({cfg_diff})")
    delete cfg_a
    // the image reader rebuilds the tokenizer's DERIVED tables (pair_merge / byte_id / bkey_id);
    // if either build_*_derived call were dropped, encode would silently emit fallback ids while
    // the forced-feed compares below stay green — so encode through the image-loaded model itself
    var pb <- encode(b, "Once upon a time")
    t |> success(long_length(pb) == long_length(prompt) && count_mismatch(prompt, pb) == 0l,
        "image-loaded tokenizer encodes byte-identically to the gguf-loaded one")
    delete pb
    if (b.config.seq_len > 2048l) {
        b.config.seq_len = 2048l
    }
    var gb <- greedy_gen(b, prompt, n_gen)
    t |> success(!empty(ga) && count_mismatch(ga, gb) == 0l, "gguf vs image tokens")
    delete b   // unmaps
    var c <- load_model(path, QuantMode.q8)   // the file survives an unmap — map again
    t |> success(c.image_map != null, "re-mapped after delete")
    if (c.config.seq_len > 2048l) {
        c.config.seq_len = 2048l
    }
    var gc <- greedy_gen(c, prompt, n_gen)
    t |> success(count_mismatch(ga, gc) == 0l, "re-mapped tokens")
    delete c
    delete ga
    delete gb
    delete gc
    delete prompt
}

[test(description = "SmolLM2-135M and the untied stories15M emit the GGUF load's greedy tokens exactly from cold-built, warm and re-mapped images, with config and tokenizer round-tripping byte-exact and the untied image dropping the f32 table")]
def test_model_image_roundtrip(t : T?) {
    own_load("asserts on the load itself - the staged planes the untied image lands on")
    t |> run("SmolLM2-135M q8: gguf load vs mapped image, token-for-token") @(t : T?) {
        if (!family_on(t, "llama") || !arm_on(t, "smol")) return
        let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        text_image_roundtrip(t, path, 24)
    }
    // the untied twin: a separate output.weight, so the image carries the classifier plane AND
    // the embedding's own linear q8 copy (emb_q8) with no fp32 table - the smol arm never sees that layout
    t |> run("stories15M q8 (untied): gguf load vs mapped image, token-for-token") @(t : T?) {
        if (!family_on(t, "llama") || !arm_on(t, "untied")) return
        let path = path_join(models_dir(), "stories15M-Q8_0.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        text_image_roundtrip(t, path, 24)
        var m <- load_model(path, QuantMode.q8)
        t |> success(m.emb_q8 && !m.cls_q8 && m.tok_emb_off < 0l, "the mapped image serves the untied q8 table with no fp32 copy")
        // the whole image less its device twin is smaller than the f32 table alone (27 MB against 37 MB on stories15M): an
        // image that still carried the table could not be, whatever else it packs
        let img_bytes = int64(stat(image_path_for(path, moe_gpu_bake_tag())).size) - long_length(m.vkblob)
        let table_f32 = m.config.vocab_size * m.config.dim * 4l
        t |> success(img_bytes < table_f32, "the image ({img_bytes >> 20l} MB past its twin) is smaller than the f32 table it no longer carries ({table_f32 >> 20l} MB)")
        delete m
    }
}

//! 0 where `m` serves an image chunk holding the file `img`'s bytes, else nonzero
def private chunk_vs_file(m : Model; img : string) : int {
    var file : array<uint8>
    fopen(img, "rb") $(f) {
        file |> reserve_resize(int64(stat(img).size))
        fread(f, file)
    }
    var diff = m.image_map == null || m.image_bytes < uint64(long_length(file)) ? 1 : 0
    if (diff == 0 && !empty(file)) {
        unsafe {
            diff = memcmp(m.image_map, addr(file[0]), long_length(file))
        }
    }
    delete file
    return diff
}

let private TINY_DIM = 256l
let private TINY_FF = 512l
let private TINY_VOCAB = 64l

//! a one-layer llama of Q8_0 weights - `TINY_DIM` wide, heads of 64, a `TINY_VOCAB`-token SentencePiece vocabulary, the table
//! tied - written to `path`: the smallest file a q8 load reads whole. False where the write failed
def private write_tiny_q8_llama(path : string) : bool {
    var inscope tensors <- tiny_model_tensors(TINY_DIM, TINY_FF, TINY_VOCAB, false)
    return write_tiny_gguf(path, "llama", TINY_DIM, TINY_FF, TINY_VOCAB, tensors)
}

//! the load of `path` under the mode found, its panic's text back where it fails; `blk` reads the model where it loads
def private q8_load_or_refusal(path : string; blk : block<(m : Model) : void>) : string {
    own_load("loads a synthetic file under each home's mode: the routing is the subject, no model form")
    var why = ""
    try {
        var m <- load_gguf(path, QuantMode.q8)
        invoke(blk, m)
        delete m
    } recover {
        why = this_context().last_exception |> rtrim
    }
    return why
}

[test(description = "A q8 load with no discrete tier armed is the streamed mint of the home asked: a synthetic one-layer llama's `load_gguf` on the CPU home serves the CPU home's in-memory image, and under the Metal mode it serves the Metal home's image or fails naming that home's gate")]
def test_q8_load_serves_the_home_image(t : T?) {
    if (moe_gpu_bake_tag() != "") {
        t |> skip("the CPU and Metal homes' loads: a discrete home is armed")
        return
    }
    let path = path_join(test_temp_dir(), "dasllama_tiny_q8_llama.gguf")
    t |> success(write_tiny_q8_llama(path), "the synthetic file is written")
    let prior_mode = get_metal_mode()
    let prior_backend = kernel_backend_seat()
    set_metal_mode(MetalMode.off)
    var cpu_served = false
    let cpu_why = q8_load_or_refusal(path) $(m) {
        cpu_served = m.image_map != null && !m.metal_blob
    }
    t |> success(cpu_served, "the CPU home's load serves its in-memory image ('{cpu_why}')")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (has_decode_override("metal")) {
            set_metal_mode(MetalMode.required)
            var metal_served = false
            let metal_why = q8_load_or_refusal(path) $(m) {
                metal_served = m.metal_blob
            }
            t |> success(metal_served || find(metal_why, "has no Metal image") >= 0,
                "under the Metal mode the load serves the Metal image or fails naming the Metal home's gate ('{metal_why}')")
        }
    }
    set_metal_mode(prior_mode)
    restore_kernel_backend(prior_backend)
    remove(path)
}

[test(description = "On the CPU home a q8 `load_gguf` and a q8 `load_model_` of SmolLM2 each serve an in-memory chunk byte-identical to the image a save of the streamed mint writes")]
def test_cpu_q8_load_is_the_image(t : T?) {
    own_load("compares the q8 loads' own image chunks with a saved mint of the same file")
    if (!family_on(t, "llama") || !arm_on(t, "smol")) return
    let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
    return if (!jit_model_available(t, path))
    if (!empty(asked_image_tag())) {
        t |> skip("the CPU home's mint only: a GPU home is armed")
        return
    }
    let img = path_join(test_temp_dir(), "dasllama_cpu_q8_load.dlim")
    var mt = Model()
    var jobs : array<FillJob>
    var saved = false
    load_gguf_streaming(path, QuantMode.q8, mt, jobs) $(gm : GGUFMeta; gb : array<uint8>) {
        saved = save_model_image_streaming(mt, gm, gb, jobs, img)
        return saved
    }
    delete jobs
    delete mt
    t |> success(saved, "the streamed mint saves its image")
    var g <- load_gguf(path, QuantMode.q8)
    t |> equal(chunk_vs_file(g, img), 0, "load_gguf's chunk holds the saved image's bytes")
    delete g
    var m <- load_model_(path, QuantMode.q8)
    t |> equal(chunk_vs_file(m, img), 0, "load_model_'s chunk holds the saved image's bytes")
    var ids <- encode(m, "Once upon a time")
    t |> success(long_length(ids) > 1l, "the served image's tokenizer encodes")
    delete ids
    delete m
    remove(img)
}

[test(description = "SmolLM2's CPU load with no image read or written serves an in-memory chunk byte-identical to the image a save of the same streamed mint writes, and its greedy ids and first-step logits equal the mapped image's")]
def test_cpu_memory_mint_is_the_image(t : T?) {
    own_load("compares the unsaved load's own image chunk with a saved mint of the same file")
    if (!family_on(t, "llama") || !arm_on(t, "smol")) return
    let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
    return if (!jit_model_available(t, path))
    if (!empty(asked_image_tag())) {
        t |> skip("the CPU home's mint only: a GPU home is armed")
        return
    }
    let img = path_join(test_temp_dir(), "dasllama_cpu_memory_mint.dlim")
    var mt = Model()
    var jobs : array<FillJob>
    var saved = false
    load_gguf_streaming(path, QuantMode.q8, mt, jobs) $(gm : GGUFMeta; gb : array<uint8>) {
        saved = save_model_image_streaming(mt, gm, gb, jobs, img)
        return saved
    }
    delete jobs
    delete mt
    t |> success(saved, "the streamed mint saves its image")
    var u <- load_model_uncached(path, QuantMode.q8)
    t |> success(u.image_map != null, "the unsaved load serves an image chunk")
    t |> equal(chunk_vs_file(u, img), 0, "the chunk holds the saved image's bytes")
    var w = Model()
    t |> success(load_model_image(img, w), "the saved image maps")
    u.config.seq_len = min(u.config.seq_len, 2048l)
    w.config.seq_len = min(w.config.seq_len, 2048l)
    var prompt <- encode(u, "Once upon a time")
    var gu <- greedy_gen(u, prompt, 16)
    var gw <- greedy_gen(w, prompt, 16)
    t |> success(!empty(gu) && count_mismatch(gu, gw) == 0l, "greedy ids equal")
    var lmax = 0.0
    with_dasllama_jobque() {
        var su = make_run_state(u.config)
        var sw = make_run_state(w.config)
        eval_(u, su, prompt)
        eval_(w, sw, prompt)
        for (a, b in su.logits, sw.logits) {
            lmax = max(lmax, nan_wide_diff(a, b))
        }
        delete su
        delete sw
    }
    t |> equal(lmax, 0.0, "first-step logits equal")
    delete prompt
    delete gu
    delete gw
    delete u
    delete w
    remove(img)
}

//! a tied table held in one layout: no fp32 rows beside a q8 classifier plane, the embed's rows the plane itself
def private tied_table_once(m : Model) : bool => m.config.shared_weights && m.cls_q8 && m.emb_q8 && m.tok_emb_off < 0l && m.emb_q8_off == m.wcls_off

//! `m`'s tied-table layout against the Q8_0 file's `q`: the same flags and the same offsets
def private same_table_layout(m, q : Model) : bool => (tied_table_once(m) && tied_table_once(q) && m.wcls_off == q.wcls_off
    && m.emb_q8_off == q.emb_q8_off && long_length(m.fblob) == long_length(q.fblob))

[test(description = "SmolLM2's tied Q8_0 file and its copy whose token table is retyped F16 load on the CPU home and on the Metal home with one q8 table the embed and the classifier read - no fp32 rows beside a q8 classifier plane - the F16 copy laid out exactly as the Q8_0 file")]
def test_tied_float_table_is_one_q8_table(t : T?) {
    own_load("asserts on the loads themselves: a retyped carrier written to scratch beside its source file")
    if (!family_on(t, "llama") || !arm_on(t, "smol")) return
    let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
    return if (!jit_model_available(t, path))
    if (!empty(asked_image_tag())) {
        t |> skip("the CPU and Metal homes' loads: a discrete home is armed")
        return
    }
    let f16 = path_join(test_temp_dir(), "dasllama_tied_f16_table.gguf")
    var inscope retype <- { "token_embd.weight" => GGML_TYPE_F16 }
    gguf_retyped_copy(path, f16, retype)
    var q <- load_model_(path, QuantMode.q8)
    var m <- load_model_(f16, QuantMode.q8)
    t |> success(tied_table_once(q), "the control: the Q8_0 file's tied table is one q8 table")
    t |> success(same_table_layout(m, q), "the F16 table is the q8 table a Q8_0 file gets (fp32 rows at {m.tok_emb_off}, cls_q8 {m.cls_q8})")
    delete m
    delete q
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior = get_metal_mode()
        set_metal_mode(MetalMode.required)
        var gq <- load_model_metal_memory(path)
        var gm <- load_model_metal_memory(f16)
        t |> success(gm.metal_blob && same_table_layout(gm, gq), "the Metal image holds the F16 table as the Q8_0 file's q8 table")
        delete gm
        delete gq
        set_metal_mode(prior)
    }
    remove(f16)
}

// ===== the metal (blob-only) flavor =====

// counting prompt: confident continuations — the decode-parity suite's CPU-vs-GPU token bar
def private counting_ids(tr : Model) : array<int64> =>
    <- encode(tr, "The numbers from one to ten are: one, two, three,")

// Teacher-forced max-logits-diff: both models step through the SAME token sequence and the per-step logits compare - the
// valid cross-home instrument for a 135M (greedy token equality is not: the model rides genuine near-ties that flip on ~0.02
// gaps, while real breakage moves logits 15+; measured cross-home noise here is ~0.75).

//! the CPU control's teacher-forced logits, in its own turn: `prompt` through `tc`, then each id of `teach` - one row a step,
//! the prompt's last position first
def private forced_logit_rows(tc : Model; prompt, teach : array<int64>) : array<array<float>> {
    var rows : array<array<float>>
    with_dasllama_jobque() {
        var sa = make_run_state(tc.config)
        eval_(tc, sa, prompt)
        rows |> push_clone(sa.logits)
        for (tok in teach) {
            var inscope one <- [tok]
            eval_(tc, sa, one)
            rows |> push_clone(sa.logits)
        }
        delete sa
    }
    return <- rows
}

//! the largest logit gap of the Metal model `tg` stepped through `prompt` and `teach` against the CPU control's rows `cpu` of the
//! same feed (`forced_logit_rows`)
def private forced_rows_maxd(cpu : array<array<float>>; tg : Model; prompt, teach : array<int64>; tag : string) : float {
    var maxd = 0.0
    var picks : array<int64>   // the GPU's greedy would-be choice per teach position — eyeball rail
    with_dasllama_jobque() {
        var sb = make_run_state(tg.config)
        eval_(tg, sb, prompt)
        for (a, b in cpu[0], sb.logits) {
            maxd = max(maxd, nan_wide_diff(a, b))
        }
        for (tok, i in teach, count(1)) {
            picks |> push(argmax_of(sb.logits))
            var inscope one <- [tok]
            eval_(tg, sb, one)
            for (a, b in cpu[i], sb.logits) {
                maxd = max(maxd, nan_wide_diff(a, b))
            }
        }
        delete sb
    }
    to_log(LOG_INFO, "{tag} eyeball - prompt: {eyeball_text(tg, prompt)}\n")
    to_log(LOG_INFO, "{tag} eyeball - CPU cont: {eyeball_text(tg, teach)} | GPU greedy-would-be: {eyeball_text(tg, picks)}\n")
    delete picks
    return maxd
}

[test(description = "SmolLM2 and the untied TinyLlama mint a blob-form Metal image whose GPU teacher-forced logits sit within 4.0 of a planar CPU control, mint and warm-mapped greedy ids match exactly, and CPU inference on a blob model panics")]
def test_metal_flavor_image(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the cold Metal mint, mapped warm")
    tst |> run("Llama-3.2-1B Q4_K_M: a K-quant file's cold metal mint saves its image and a warm load maps it") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "llama") || !arm_on(t, "metal") || !image_rail_on(t) || !jit_only(t))
            let path = path_join(models_dir(), "Llama-3.2-1B-Instruct-Q4_K_M.gguf")
            if (!model_available(t, path)) {
                return
            }
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            pin_kernel_backend("portable")
            // the k4 and k6 scale planes take their device forms on the way into the image, after the sizing pass read them
            let img_m = image_path_for(path, METAL_IMAGE_TAG)
            remove(img_m)
            set_metal_mode(MetalMode.required)
            var cold <- load_model(path, QuantMode.q8)
            t |> success(cold.metal_blob && cold.image_map != null, "the cold load serves the blob image it built")
            t |> success(stat(img_m).is_valid, "... and saved it")
            delete cold
            var warm <- load_model(path, QuantMode.q8)
            t |> success(warm.metal_blob && warm.image_map != null, "a warm load maps the saved image")
            delete warm
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
    tst |> run("SmolLM2 q8: metal flavor - blob mint + map + GPU serve + CPU tripwire") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "llama") || !arm_on(t, "metal") || !image_rail_on(t) || !jit_only(t))
            if (!has_decode_override("metal")) {
                t |> skip("metal overrides not registered")
                return
            }
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            if (!model_available(t, path)) {
                return
            }
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            clear_kernel_backend_pin()   //! the CPU control is the CPU home's own load, in its own turn: no backend pin
            set_metal_mode(MetalMode.off)
            var tc <- load_model(path, QuantMode.q8)
            t |> success(!tc.metal_blob, "CPU-mode load stays planar")
            var prompt <- counting_ids(tc)
            var g_cpu <- greedy_gen(tc, prompt, 16)
            // generate's echo is np-1 tokens (BOS dropped), so the continuation starts at np-1
            var teach <- [for (i in range64(long_length(prompt) - 1l, long_length(g_cpu))); g_cpu[i]]
            var cpu_rows <- forced_logit_rows(tc, prompt, teach)
            delete tc
            // cold metal mint: the blob flavor regenerates + saves under its own identity tag
            let img_m = image_path_for(path, METAL_IMAGE_TAG)
            remove(img_m)
            set_metal_mode(MetalMode.required)
            var tm <- load_model(path, QuantMode.q8)
            t |> success(tm.metal_blob, "metal-mode load is blob-form")
            t |> success(tm.image_map != null, "cold metal load serves the image it built")
            t |> success(stat(img_m).is_valid, "cold metal load saved the metal-flavor image")
            t |> success(empty(tm.qblob), "planar q8 planes are gone")
            var g_mint <- greedy_gen(tm, prompt, 16)   // a blob model CANNOT silently CPU-serve —
                                                    // completing at all proves the GPU served
            // teacher-forced parity vs the CPU control's rows - probe-measured noise ~0.75, breakage class 15+; 4.0 = ~4x SNR
            let maxd = forced_rows_maxd(cpu_rows, tm, prompt, teach, "SmolLM2 metal forced")
            t |> success(maxd < 4.0, "teacher-forced GPU logits within 4.0 of the CPU control (maxd {maxd})")
            delete teach
            delete cpu_rows
            delete tm
            // warm map + the direct-.dlim path form (both flavors' identities probed)
            var tw <- load_model(path, QuantMode.q8)
            t |> success(tw.image_map != null && tw.metal_blob, "warm metal load maps the blob image")
            var g_map <- greedy_gen(tw, prompt, 16)
            t |> success(count_mismatch(g_mint, g_map) == 0l, "mint vs mapped tokens")
            delete tw
            var td <- load_model(img_m, QuantMode.q8)
            t |> success(td.metal_blob, "direct .dlim load resolves the metal identity")
            var g_dir <- greedy_gen(td, prompt, 16)
            t |> success(count_mismatch(g_mint, g_dir) == 0l, "direct-path tokens")
            // the CPU tripwire: with the overrides off, any inference on a blob model panics
            set_metal_mode(MetalMode.off)
            var tripped = false
            try {
                var g_bad <- greedy_gen(td, prompt, 2)
                delete g_bad
            } recover {
                tripped = true
            }
            t |> success(tripped, "CPU inference on a blob model panics")
            delete td
            delete g_cpu
            delete g_mint
            delete g_map
            delete g_dir
            delete prompt
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
    // the untied twin on the blob flavor: TinyLlama carries its own output.weight, so the blob plane
    // holds the classifier AND the embedding's linear q8 copy (emb_q8 without cls_q8) - the layout
    // the SmolLM2 cell never reaches: the blob gate admits the copy, the transform carries it into
    // mblob, and embed_row reads it there
    tst |> run("TinyLlama-1.1B q8 (untied): metal flavor - blob mint + map + GPU serve on the emb_q8 table") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "llama") || !arm_on(t, "metal-untied") || !image_rail_on(t) || !jit_only(t))
            if (!has_decode_override("metal")) {
                t |> skip("metal overrides not registered")
                return
            }
            let path = path_join(models_dir(), "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
            if (!model_available(t, path)) {
                return
            }
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            clear_kernel_backend_pin()   //! the CPU control is the CPU home's own load, in its own turn: no backend pin
            set_metal_mode(MetalMode.off)
            var tc <- load_model(path, QuantMode.q8)
            t |> success(!tc.metal_blob && tc.emb_q8 && !tc.cls_q8, "CPU-mode load stays planar and serves the untied q8 table")
            let table_floats = tc.config.vocab_size * tc.config.dim
            var prompt <- counting_ids(tc)
            var g_cpu <- greedy_gen(tc, prompt, 16)
            var teach <- [for (i in range64(long_length(prompt) - 1l, long_length(g_cpu))); g_cpu[i]]
            var cpu_rows <- forced_logit_rows(tc, prompt, teach)
            delete tc
            let img_m = image_path_for(path, METAL_IMAGE_TAG)
            remove(img_m)
            set_metal_mode(MetalMode.required)
            var tm <- load_model(path, QuantMode.q8)
            t |> success(tm.metal_blob, "metal-mode load is blob-form - the layout gate admits the untied emb_q8 copy")
            t |> success(tm.image_map != null && stat(img_m).is_valid, "cold metal load saved and serves the metal-flavor image")
            t |> success(tm.emb_q8 && !tm.cls_q8 && tm.tok_emb_off < 0l && long_length(tm.fblob) < table_floats,
                "the blob flavor keeps the untied q8 table and no fp32 copy (fblob {long_length(tm.fblob)} floats against a {table_floats}-float table)")
            var g_mint <- greedy_gen(tm, prompt, 16)   // every token's embedding row read from the blob copy
            let maxd = forced_rows_maxd(cpu_rows, tm, prompt, teach, "TinyLlama metal forced")
            t |> success(maxd < 4.0, "teacher-forced GPU logits within 4.0 of the CPU control (maxd {maxd})")
            delete teach
            delete cpu_rows
            delete tm
            var tw <- load_model(path, QuantMode.q8)
            t |> success(tw.image_map != null && tw.metal_blob && tw.emb_q8 && !tw.cls_q8, "warm metal load maps the blob image with the untied q8 table")
            var g_map <- greedy_gen(tw, prompt, 16)
            t |> success(count_mismatch(g_mint, g_map) == 0l, "mint vs mapped tokens")
            delete tw
            delete g_cpu
            delete g_mint
            delete g_map
            delete prompt
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
}

[test(description = "A cold Metal mint of gemma-4 E2B clears the PLE go-live tripwire and serves a continuation, and the warm-mapped blob image emits the mint's greedy ids exactly")]
def test_gemma4e_flavor_image(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the cold Metal mint, mapped warm")
    tst |> run("E2B q8: the metal-flavor image serves the PLE table (mint + map, the go-live tripwire seam)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "gemma4e") || !arm_on(t, "gemma4e") || !image_rail_on(t) || !jit_only(t))
            if (!has_decode_override("metal")) {
                t |> skip("metal overrides not registered")
                return
            }
            let path = path_join(models_dir(), "gemma-4-E2B-it-Q8_0.gguf")
            if (!model_available(t, path)) {
                return
            }
            // cold metal mint: the freshly baked blob image must clear the PLE go-live tripwire
            // (ple_check_table once ran BEFORE the plane borrows and false-panicked on every
            // fresh mint) and then serve — a blob model cannot silently CPU-serve
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            pin_kernel_backend("portable")   // BEFORE image_path_for — the identity carries the pin
            set_metal_mode(MetalMode.required)
            let img_m = image_path_for(path, METAL_IMAGE_TAG)
            remove(img_m)
            var tm <- load_model(path, QuantMode.q8)
            tm.config.seq_len = min(tm.config.seq_len, 512l)
            t |> success(tm.metal_blob, "metal-mode load is blob-form")
            t |> success(stat(img_m).is_valid, "cold metal load saved the metal-flavor image")
            var prompt <- counting_ids(tm)
            var g_mint <- greedy_gen(tm, prompt, 8)
            t |> success(length(g_mint) > length(prompt), "mint-backed blob model serves a continuation")
            delete tm
            // warm map: the tripwire's after-borrows seam again, now off the mapped planes
            var tw <- load_model(path, QuantMode.q8)
            tw.config.seq_len = min(tw.config.seq_len, 512l)
            t |> success(tw.image_map != null && tw.metal_blob, "warm metal load maps the blob image")
            var g_map <- greedy_gen(tw, prompt, 8)
            log_gen_texts(tw, "E2B mint-vs-mapped", g_mint, g_map)
            t |> success(count_mismatch(g_mint, g_map) == 0l,
                "mapped-image tokens match the mint's ({count_mismatch(g_mint, g_map)} differ)")
            delete tw
            set_metal_mode(prior_mode)
            delete g_mint
            delete g_map
            delete prompt
            restore_kernel_backend(prior_backend)
        } else {
            feint("das_metal is not built on this platform - the metal-flavor image is Apple-only\n")
        }
    }
}

[test(description = "The blob plane a cold Metal image mint streams off SmolLM2's file holds, block for block, the scale halfword and the quants of the row-major CPU load's q8 planes")]
def test_metal_blob_blocks(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the Metal mint against the CPU load's planes")
    tst |> run("SmolLM2 q8: the minted blob plane's blocks are the CPU planes' scales and quants") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "llama") || !arm_on(t, "metal")) return
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            pin_kernel_backend("portable")
            var tr <- load_model_(path, QuantMode.q8)
            let want = planar_blob_hash(tr)
            delete tr   // the CPU turn: its planes' blob hash collected, the load gone before the Metal form loads
            let img_m = image_path_for(path, METAL_IMAGE_TAG)
            remove(img_m)
            set_metal_mode(MetalMode.required)
            var tm <- load_model(path, QuantMode.q8)
            t |> success(tm.image_map != null && tm.metal_blob, "the cold metal mint serves a blob image")
            let minted = blob_hash(tm.mblob)
            delete tm
            t |> equal(minted, want, "every blob block is the CPU planes' scale and quants (the blob's hash, the CPU turn's)")
            var mem <- load_model_metal_memory(path)
            t |> success(mem.metal_blob, "the in-memory mint serves the blob flavor")
            t |> equal(blob_hash(mem.mblob), minted, "... and its blob plane is the image's")
            delete mem
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
}

//! the text of the panic a load of `path` under `mode` raises (empty when it loads)
def private load_refusal_of(path : string; mode : QuantMode) : string => load_refusal_by(path, mode) $(p : string; q : QuantMode) : Model {
    own_load("asserts on the load itself - its refusal")
    return <- load_model_cached(p, q)
}

//! the panic `load` raises loading `path` under `mode`, "" where it loads
def private load_refusal_by(path : string; mode : QuantMode; load : block<(p : string; q : QuantMode) : Model>) : string {
    own_load("asserts on the load itself - its refusal")
    var why = ""
    try {
        var m <- invoke(load, path, mode)
        delete m
    } recover {
        why = this_context().last_exception |> rtrim
    }
    return why
}

[test(description = "Under the Metal mode a load the Metal home cannot serve fails naming its gate: a load asked outside the q8 mode names the mode through `load_model`, `load_model_` and `load_model_uncached` alike while the unsaved q8 load serves the blob image, a planar `.dlim` named directly names the planar image, a shape the drivers refuse names the width - a model file's off its plan, no tensor converted - and a weight plane off the bind alignment names the plane; the control: SmolLM2's q8 load passes both gates")]
def test_metal_load_refusals(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the planar image the Metal mode refuses")
    tst |> run("SmolLM2 q8: the Metal mode refuses what its home cannot serve, by name") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "llama") || !arm_on(t, "metal")) return
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            set_metal_mode(MetalMode.off)
            var tc <- load_model(path, QuantMode.q8)   //! the box's CPU home: the image every CPU run maps
            let img = image_path_for(path, "")
            t |> success(!tc.metal_blob && stat(img).is_valid, "the CPU-mode load stands on the planar image")
            delete tc
            pin_kernel_backend("portable")   //! the gates' load: row-major planes, nothing saved
            var tr <- load_model_(path, QuantMode.q8)   //! the gates' cells edit the model: its planes and tables its own, no mapping
            t |> equal(metal_model_unserved(tr), "", "the control: the drivers serve SmolLM2's shape")
            t |> equal(metal_blob_form_why(tr), "", "the control: its planes take the blob layout")
            let sw = tr.config.sliding_window
            tr.config.sliding_window = 64l
            let shape = metal_model_unserved(tr)
            t |> success(find(shape, "shape") >= 0 && find(shape, "sliding window of 64") >= 0, "a shape refusal names the width: '{shape}'")
            tr.config.sliding_window = sw
            let hs0 = tr.config.head_size
            tr.config.head_size = 160l   //! whole simdgroups and under 512, so the decode serves it: the window's flash has no stamp
            let heads = metal_model_unserved(tr)
            t |> success(find(heads, "prompt window") >= 0 && find(heads, "heads of 160") >= 0, "a head no window stamp serves is refused at the load: '{heads}'")
            tr.config.head_size = hs0
            let wq0 = tr.wq_offs[0]
            tr.wq_offs[0] = wq0 + 32l
            let layout = metal_blob_form_why(tr)
            t |> success(find(layout, "layer 0 attn_q") >= 0, "a layout refusal names the plane: '{layout}'")
            tr.wq_offs[0] = wq0
            delete tr
            set_metal_mode(MetalMode.required)
            let fp32 = load_refusal_of(path, QuantMode.fp32)
            t |> success(find(fp32, "QuantMode.fp32") >= 0, "a load outside the q8 mode names the mode: '{fp32}'")
            let eager = load_refusal_by(path, QuantMode.fp32) $(p : string; q : QuantMode) : Model {
                own_load("asserts on the load itself - its refusal")
    return <- load_model_(p, q)
            }
            t |> success(find(eager, "QuantMode.fp32") >= 0, "... through `load_model_` too: '{eager}'")
            let unsaved = load_refusal_by(path, QuantMode.fp32) $(p : string; q : QuantMode) : Model {
                own_load("asserts on the load itself - its refusal")
    return <- load_model_uncached(p, q)
            }
            t |> success(find(unsaved, "QuantMode.fp32") >= 0, "... and through `load_model_uncached`: '{unsaved}'")
            {
                var inscope u <- load_model_uncached(path, QuantMode.q8)
                t |> success(u.metal_blob, "the control: the unsaved q8 load serves the Metal home's blob image, minted in memory")
            }
            let planar = load_refusal_of(img, QuantMode.q8)
            t |> success(find(planar, "the CPU home's image") >= 0 && find(planar, "the Metal home was asked") >= 0, "a planar image named directly is refused at its open, naming both homes: '{planar}'")
            let narrow = path_join(models_dir(), "stories15M-Q8_0.gguf")   //! a head of 48: off the drivers' 32-wide grids
            if (model_available(t, narrow)) {
                let shape_load = load_refusal_of(narrow, QuantMode.q8)
                t |> success(find(shape_load, "shape") >= 0 && find(shape_load, "head 48") >= 0, "a shape the drivers refuse fails the load naming the width: '{shape_load}'")
                t |> equal(load_converted_tensors(), 0l, "the refusal comes off the plan: no tensor was converted")
            }
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
}

[test(description = "Under the Metal mode a session of a Metal-image model whose whole context's K/V mirror passes the device's largest buffer is refused at its creation, naming the device's bound and the rows it holds; the control: the model's own context creates a session")]
def test_metal_session_room_refusal(tst : T?) {
    own_load("edits the loaded model's context to a length no device buffer holds")
    tst |> run("SmolLM2 q8 on Metal: a context past the device's largest buffer fails the session's creation") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "llama") || !arm_on(t, "metal")) return
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            let prior_mode = get_metal_mode()
            set_metal_mode(MetalMode.required)
            var inscope m <- load_model(path, QuantMode.q8)
            t |> success(m.metal_blob, "the Metal mode serves the Metal image")
            {
                var inscope s <- create_session(m)
                t |> success(true, "the control: the model's own context creates a session")
            }
            let ctx = m.config.seq_len
            m.config.seq_len = 1l << 36l   //! no device buffer holds this many rows of any model
            var why = ""
            try {
                var inscope d <- create_device_session(m)   //! no host cache: past the check nothing sizes by the context
            } recover {
                why = this_context().last_exception |> rtrim
            }
            m.config.seq_len = ctx
            t |> success(find(why, "largest buffer") >= 0 && find(why, "rows of this model") >= 0, "the refusal names the bound and the rows: '{why}'")
            set_metal_mode(prior_mode)
        }
    }
}

//! the integer `/usr/bin/time -l` prints ahead of the field `field` in `out`, -1 where no line carries it
def private time_l_field(out, field : string) : int64 {
    for (line in split(out, "\n")) {
        if (find(line, field) >= 0) {
            return to_int64(strip(replace(line, field, "")), false)
        }
    }
    return -1l
}

//! every served plane of `a` against `b`'s, by name: the q8 pair, the fp32 rows, the lattice table and the top-level pairs
def private served_plane_mismatches(t : T?; a, b : Model) {
    t |> equal(count_mismatch(a.qblob, b.qblob), 0l, "qblob")
    t |> equal(count_mismatch(a.qscales, b.qscales), 0l, "qscales")
    t |> equal(count_mismatch(a.qscales16, b.qscales16), 0l, "qscales16")
    t |> equal(count_mismatch(a.fblob, b.fblob), 0l, "fblob")
    for (f in type<KqFmt>) {
        let fname = "{f}"
        var bad_q, bad_s, n_q = 0l
        kq_plane_pair(a, f) $(qa : array<uint8>; sa : array<uint8>) {
            kq_plane_pair(b, f) $(qb : array<uint8>; sb : array<uint8>) {
                bad_q = count_mismatch(qa, qb)
                bad_s = count_mismatch(sa, sb)
                n_q = long_length(qa)
            }
        }
        t |> equal(bad_q, 0l, "the {fname} quant plane ({n_q} bytes)")
        t |> equal(bad_s, 0l, "the {fname} scale plane")
    }
}

//! The last row's logits of `m` over `ids`
def private prompt_logits(m : Model; ids : array<int64>) : array<float> {
    var s = make_run_state(m.config)
    eval_(m, s, ids)
    var out := s.logits
    delete s
    return <- out
}

//! A cold planar mint of a per-32 file streams its planes in the layout the eager load repacks them to: every served plane of
//! the mapped image is the eager load's byte for byte, and the image's logits are the eager load's bit for bit
def private b32_streamed_mint(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the streamed mint against the eager load")
    let img = image_path_for(path, "")
    remove(img)
    with_cpu_home_() {   //! the planar image is the CPU home's, minted and served there whatever home the run asks for
        var tm <- load_model_cached(path, QuantMode.q8, [planar_only = true])
        t |> success(tm.image_map != null && stat(img).is_valid, "the cold load mints the planar image and maps it")
        var te <- load_model_(path, QuantMode.q8)
        served_plane_mismatches(t, te, tm)
        var ids <- encode(te, "The numbers from one to ten are: one, two, three,")
        var le <- prompt_logits(te, ids)
        var lm <- prompt_logits(tm, ids)
        t |> equal(count_mismatch(le, lm), 0l, "the mapped image's logits are the eager load's")
        delete lm
        delete le
        delete ids
        delete te
        delete tm
    }
    remove(img)
}

[test(description = "A cold streamed planar mint of the Qwen2.5-0.5B Q4_0, Q5_0 and IQ4_NL per-32 files maps every served plane byte-identical to the eager load's, and its prompt logits equal the eager load's bit for bit")]
def test_b32_streamed_mint(t : T?) {
    for (file in ["Qwen2.5-0.5B-Instruct-Q4_0-local.gguf", "Qwen2.5-0.5B-Instruct-Q5_0-pure-local.gguf", "Qwen2.5-0.5B-Instruct-IQ4_NL-pure-local.gguf"]) {
        t |> run("{file} q8: the streamed planar mint serves the eager load's planes and logits") @(t : T?) {
            if (!family_on(t, "qwen2") || !arm_on(t, "b32-stream")) return
            let path = path_join(models_dir(), file)
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            with_dasllama_jobque_() {
                b32_streamed_mint(t, path)
            }
        }
    }
}

[test(description = "The Llama-3.2-1B MLX 8-bit snapshot mints its planar .dlim beside the snapshot directory, every served affine plane byte-identical to the eager load's and its prompt logits bit-exact")]
def test_mlx_snapshot_mint(t : T?) {
    t |> run("the Llama-3.2-1B 8-bit snapshot directory: the planar image beside it serves the eager load's affine planes and logits") @(t : T?) {
        if (!family_on(t, "llama") || !arm_on(t, "mlx")) return
        let snap = hf_snapshot_dir("mlx-community/Llama-3.2-1B-Instruct-8bit")
        if (empty(snap)) {
            t |> skip("the 1B snapshot not present")
            return
        }
        return if (!image_rail_on(t) || !jit_only(t))
        with_dasllama_jobque_() {
            t |> success(ends_with(image_path_for(snap, ""), ".dlim") && dir_name(image_path_for(snap, "")) == dir_name(snap), "the lane file lands beside the snapshot directory")
            b32_streamed_mint(t, snap)
        }
    }
}

//! a snapshot's metal lane: a cold Metal-mode load mints `<snapshot>.metal.dlim` beside the directory, its affine planes verbatim
//! (the per-32 family rebakes no scale plane), and serves it; the mint and the warm map pick the same greedy ids, the teacher-forced
//! device logits sit within the spec's bar of the CPU's - the dense bar on the 1B 8-bit snapshot, the routed census bar on the
//! 35B-A3B (large tier: its routed stacks ride the member's routed forms out of the lane) - and the 1B's walk is the CPU rails'
//! token for token, where the 35B-A3B's flips at a near tie ("nine, ten" / "nine, and ten") and stands on the forced logits
[test(description = "An MLX snapshot's cold Metal mint lands a .metal.dlim beside the directory keeping the affine token table, its forced device logits within the dense 4.0 or routed 3.0 bar of the CPU, and mint and warm-map greedy ids match")]
def test_mlx_snapshot_metal_image(tst : T?) {
    for (spec in [(repo = "mlx-community/Llama-3.2-1B-Instruct-8bit", fam = "llama", arm = "mlx-metal", f = KqFmt.mlx8, bar = 4.0, large = false, walk = true),
                  (repo = "mlx-community/Qwen3.6-35B-A3B-4bit", fam = "qwen35moe", arm = "mlx-metal-35b", f = KqFmt.mlx4b, bar = 3.0, large = true, walk = false)]) {
        mlx_metal_lane(tst, spec.repo, spec.fam, spec.arm, spec.f, spec.bar, spec.large, spec.walk)
    }
}

[unused_argument(tst, repo, fam, arm, f, bar, large, exact_walk)]
def private mlx_metal_lane(tst : T?; repo, fam, arm : string; f : KqFmt; bar : float; large, exact_walk : bool) {
    own_load("writes a `.dlim` image beside the file: the metal lane, mapped back warm")
    tst |> run("{repo}: the metal lane mints beside it and serves the device steps") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, fam) || !arm_on(t, arm) || !image_rail_on(t) || !jit_only(t))
            var dev = metal_create_system_default_device()
            if (dev == null) {
                t |> skip("no Metal device on this box")
                return
            }
            metal_release(dev)
            if (!has_decode_override("metal")) {
                t |> failure("a das_metal build on a Metal box registers the metal decode override, and it is absent")
                return
            }
            let snap = hf_snapshot_dir(repo)
            if (empty(snap)) {
                t |> skip("{repo} not present")
                return
            }
            if (large && !parity_full_mode()) {
                t |> skip("{repo} is large-tier - set DASLLAMA_PARITY_FULL=1 to run")
                return
            }
            let prior_backend = kernel_backend_seat()
            let prior_mode = get_metal_mode()
            clear_kernel_backend_pin()   //! the CPU control is the CPU home's own load, in its own turn: no backend pin
            set_metal_mode(MetalMode.off)
            var tc <- load_model(snap, QuantMode.q8)
            t |> success(!tc.metal_blob, "CPU-mode load stays planar")
            var prompt <- counting_ids(tc)
            var g_cpu <- greedy_gen(tc, prompt, 16)
            var teach <- [for (i in range64(long_length(prompt) - 1l, long_length(g_cpu))); g_cpu[i]]
            var cpu_rows <- forced_logit_rows(tc, prompt, teach)
            delete tc
            let img_m = image_path_for(snap, METAL_IMAGE_TAG)
            t |> success(ends_with(img_m, ".metal.dlim") && dir_name(img_m) == dir_name(snap), "the metal lane lands beside the snapshot directory")
            remove(img_m)
            set_metal_mode(MetalMode.required)
            var tm <- load_model(snap, QuantMode.q8)
            t |> success(tm.metal_blob, "metal-mode load is blob-form")
            t |> success(tm.image_map != null, "cold metal load serves the image it built")
            t |> success(stat(img_m).is_valid, "cold metal load saved the metal-lane image")
            t |> equal(tm.emb_fmt, f, "the image keeps the affine token table")
            var g_mint <- greedy_gen(tm, prompt, 16)
            log_gen_texts(tm, "{arm} lane", g_cpu, g_mint)
            if (exact_walk) {
                t |> success(count_mismatch(g_cpu, g_mint) == 0l, "the minted lane's device steps pick the CPU rails' ids")
            }
            let maxd = forced_rows_maxd(cpu_rows, tm, prompt, teach, "{f} metal forced")
            t |> success(maxd < bar, "teacher-forced device logits within {bar} of the CPU control (maxd {maxd})")
            delete teach
            delete cpu_rows
            delete tm
            var tw <- load_model(snap, QuantMode.q8)
            t |> success(tw.image_map != null && tw.metal_blob, "warm metal load maps the lane")
            var g_map <- greedy_gen(tw, prompt, 16)
            t |> success(count_mismatch(g_mint, g_map) == 0l, "mint vs mapped tokens")
            delete tw
            delete g_cpu
            delete g_mint
            delete g_map
            delete prompt
            set_metal_mode(prior_mode)
            restore_kernel_backend(prior_backend)
        }
    }
}

//! A cold planar mint of a native-MXFP4 MoE file streams the expert planes: the minting process's peak physical footprint
//! (`/usr/bin/time -l`, the kernel's high-water mark) stays under the mxq + mxs bytes the image holds, and the mapped planes
//! are the eager load's byte for byte
def private mx4_streamed_mint(t : T?; path : string) {
    own_load("loads it through a bench or tool: a child process mints the planar image under `/usr/bin/time -l`")
    let img = image_path_for(path, "")
    if (get_platform_name() == "darwin") {
        let root = get_das_root()
        var out = ""
        let exe = "\"{das_exe()}\"{child_disable_flags()}"
        let mint = "\"{root}/modules/dasLLAMA/tests/_mx4_mint_root.das\""
        let code = run_child("/usr/bin/time -l {exe} -jit -dasroot \"{root}\" {mint} -- \"{path}\" 2>&1", out)
        let peak = time_l_field(out, "peak memory footprint")
        let marker = "MX4_MINT mapped=true mx4=true planes="
        let at = find(out, marker)
        let planes = at >= 0 ? to_int64(slice(out, at + length(marker), find(out, "\n", at)), false) : 0l
        to_log(LOG_INFO, "mx4-stream {base_name(path)}: the mint's peak footprint {peak >> 20l} MB against {planes >> 20l} MB of expert planes\n")
        t |> success(code == 0 && at >= 0, "the child minted the planar image and mapped it back, the expert stacks native-MXFP4 (exit {code})")
        //! a save the disk cannot hold is declined and the whole image is built in RAM (`image_from_model_streaming`), so the
        //! footprint below would read that chunk, not the stream: the file on disk is the streamed fill's first witness
        let saved = stat(img).is_valid
        t |> success(saved, "the child's mint landed {base_name(img)} on disk - a declined save (a full disk) builds the image in RAM instead")
        t |> success(!saved || (planes > 0l && peak > 0l && peak < planes),
            "the mint's peak footprint {peak >> 20l} MB sits under the {planes >> 20l} MB of expert planes it minted")
        if (at < 0 || peak <= 0l) {
            to_log(LOG_ERROR, "the mint child's output:\n{out}\n")
        }
    } else {
        t |> skip("the peak-footprint leg reads `/usr/bin/time -l`, a macOS form - the byte compare below still runs")
        remove(img)
    }
    var eager = (q = 0ul, s = 0ul, repacked = false)
    with_cpu_home_() {   //! the eager load's planes are the CPU home's: asked by name, whatever home the run asks for
        var te <- load_model_(path, QuantMode.q8)
        eager = (q = blob_hash(te.mxq), s = blob_hash(te.mxs), repacked = te.mx4_repacked)
        delete te   // the eager turn: its expert planes' hashes collected, the load gone before the image maps
    }
    var tm <- load_model_cached(path, QuantMode.q8, [planar_only = true])
    t |> success(tm.image_map != null && stat(img).is_valid, "the planar image maps")
    t |> equal(blob_hash(tm.mxq), eager.q, "the minted nibble plane is the eager load's (its hash, the eager turn's)")
    t |> equal(blob_hash(tm.mxs), eager.s, "the minted E8M0 plane is the eager load's")
    t |> success(blob_hash(tm.mxq, long_length(tm.mxq) - 1l) != eager.q, "control: the nibble plane short of one byte is not")
    t |> success(eager.repacked == tm.mx4_repacked, "both forms took the same repack ({tm.mx4_repacked})")
    delete tm
    remove(img)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        mx4_streamed_metal_mint(t, path)
    }
}

//! the metal flavor's cold mint of the same file streams too: its blob blocks are the row-major CPU load's scales and quants, its
//! native-MXFP4 planes that load's byte for byte - the CPU load in its own turn, compared by hash
def private mx4_streamed_metal_mint(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the Metal mint against the CPU load's planes")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (!has_decode_override("metal")) {
            t |> skip("no metal decode override registered - the metal flavor leg needs the Metal tier")
            return
        }
        let prior_backend = kernel_backend_seat()
        let prior_mode = get_metal_mode()
        pin_kernel_backend("portable")
        var tr <- load_model_(path, QuantMode.q8)
        let cpu = (blob = planar_blob_hash(tr), q = blob_hash(tr.mxq), s = blob_hash(tr.mxs))
        delete tr   // the CPU turn: its planes' hashes collected, the load gone before the Metal form loads
        let img_m = image_path_for(path, METAL_IMAGE_TAG)
        remove(img_m)
        set_metal_mode(MetalMode.required)
        var tm <- load_model(path, QuantMode.q8)
        t |> success(tm.image_map != null && tm.metal_blob && tm.experts_mx4, "the cold metal mint serves a blob image, the expert stacks native-MXFP4")
        t |> equal(blob_hash(tm.mblob), cpu.blob, "every streamed blob block is the CPU planes' scale and quants (the CPU turn's hash)")
        t |> equal(blob_hash(tm.mxq), cpu.q, "the streamed nibble plane is the CPU load's")
        t |> equal(blob_hash(tm.mxs), cpu.s, "the streamed E8M0 plane is the CPU load's")
        t |> success(blob_hash(tm.mblob, long_length(tm.mblob) - 1l) != cpu.blob, "control: the blob short of one byte is not")
        delete tm
        remove(img_m)
        set_metal_mode(prior_mode)
        restore_kernel_backend(prior_backend)
    }
}

[test(description = "A cold planar mint of the gemma-4-26B MXFP4_MOE and gpt-oss-20b files streams the native-MXFP4 expert planes: the minted nibble and E8M0 planes equal the eager load's, and on macOS the mint's peak footprint stays under the plane bytes")]
def test_mx4_streamed_mint(t : T?) {
    t |> run("gemma-4-26B-A4B MXFP4_MOE q8: the cold mint streams the native-MXFP4 expert planes") @(t : T?) {
        if (!family_on(t, "gemma4moe") || !arm_on(t, "mx4-stream")) return
        let path = path_join(models_dir(), "gemma-4-26B-A4B-it-MXFP4_MOE-local.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            mx4_streamed_mint(t, path)
        }
    }
    t |> run("gpt-oss-20b mxfp4 q8: the cold mint streams the native-MXFP4 expert planes") @(t : T?) {
        if (!family_on(t, "gptoss") || !arm_on(t, "mx4-stream")) return
        let path = path_join(models_dir(), "gpt-oss-20b-mxfp4.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            mx4_streamed_mint(t, path)
        }
    }
}

// elements of the served view that differ from the staging blob's span (the off-rail truth): a float plane or a q8
// lane's int8 quants
def private tts_span_mismatch(blob : array<auto(TT)>; span : TtsSpan; view : array<TT>) : int {
    return 1000000 if (long_length(view) != span.n)
    return mismatch_exact(view, blob, 0, int(span.off), int(span.n))
}

struct KittenRoundtrip {
    cold_backed : bool
    warm_backed : bool
    minted_backed : bool
    lane_q8 : bool
    quantized : bool
    mismatches : int
    voices : int
}

// the image rail on the kitten-nano GGUF, once per lane: a fresh staged read on that lane is
// the off-rail truth; the cold load (a bake or a map, both image-backed) must serve its bytes;
// the warm load maps; the in-memory mint serves without a file
def private kitten_image_roundtrip(path : string; q8 : bool) : KittenRoundtrip {
    own_load("asserts on the load itself - the image flavor and the staged planes it lands on")
    set_styletts2_q8(q8)
    defer() {
        reset_styletts2_q8()
    }
    var r = KittenRoundtrip()
    var inscope st <- stage_styletts2(path, q8)
    var inscope m <- load_styletts2(path)
    r.cold_backed = m.image_map != null
    r.lane_q8 = m.q8
    if (q8) {
        // the rows GEMMs' weights ride the int8 plane, their Q8_0 scales the float one
        r.quantized = !empty(m.albert.q.wq)
        r.mismatches += tts_span_mismatch(st.qblob, m.albert.q.wq_span, m.albert.q.wq)
        r.mismatches += tts_span_mismatch(st.blob, m.albert.q.wqs_span, m.albert.q.wqs)
    } else {
        r.mismatches += tts_span_mismatch(st.blob, m.albert.q.wt_span, m.albert.q.wt)
        r.mismatches += tts_span_mismatch(st.blob, m.decoder.resblocks[0].convs1[0].wk_span, m.decoder.resblocks[0].convs1[0].wk)
    }
    r.mismatches += tts_span_mismatch(st.blob, m.decoder.ups[0].wtr_span, m.decoder.ups[0].wtr)
    r.mismatches += tts_span_mismatch(st.blob, m.decoder.window.span, m.decoder.window.a)
    r.mismatches += tts_span_mismatch(st.blob, m.text_encoder.cnn[0].w_span, m.text_encoder.cnn[0].w)
    for (name in m.voice_names) {   // a voice pack is f32 on the f32 lane, Q8_0 quants and scales on the q8 one
        m.voices |> get(name) $(pack) {
            r.mismatches += tts_span_mismatch(st.blob, m.voice_spans?[name] ?? TtsSpan(), pack)
            r.voices += q8 ? 0 : 1
        }
        m.voices_q |> get(name) $(quants) {
            r.mismatches += tts_span_mismatch(st.qblob, m.voice_q_spans?[name] ?? TtsSpan(), quants)
            r.voices += q8 ? 1 : 0
        }
        m.voices_qs |> get(name) $(scales) {
            r.mismatches += tts_span_mismatch(st.blob, m.voice_qs_spans?[name] ?? TtsSpan(), scales)
        }
    }
    var inscope warm <- load_styletts2(path)
    r.warm_backed = warm.image_map != null
    var inscope st2 <- stage_styletts2(path, q8)
    var inscope minted = StyleTts2Model()
    mint_styletts2(st2, minted)
    r.minted_backed = minted.image_map != null
    r.mismatches += tts_span_mismatch(st.blob, minted.text_encoder.cnn[0].w_span, minted.text_encoder.cnn[0].w)
    return r
}

// the TTS area's image arm: the StyleTTS2 carrier through its own loader (load_styletts2),
// on both lanes, and the image loaded by its own path with the kitten family data riding its meta
[test(description = "On both the f32 and q8 lanes the kitten-nano image (cold, warm and in-memory mint) serves every sampled weight span and all 8 voices element-exact against the staged read, the image loaded by path carries the alias and speed-prior data, and a synthesis served off the mapped GPU image lets the device block's host pages go where an in-memory mint lets none, that image past its block under half the CPU image; the q8 GPU image loaded by its own path under a block layout another build registered refuses by name, and loads again with the layout put back"), arch(at = "../ARCHITECTURE_TTS.md#tts-image-rail")]
def test_kitten_image(t : T?) {
    with_cpu_home_() {
        kitten_image_cells(t)
    }
    kitten_flavor_cells(t)
    kitten_block_release_cells(t)
    kitten_block_layout_cells(t)
}

//! one synthesis of twelve tokens on `m`: whether the PL-BERT seat served, and the mapped block bytes the seats' uploads let go
[unused_argument(m)]   // a build with no GPU module serves nothing
def private block_released(m : StyleTts2Model) : tuple<served : bool; released : int64> {
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan)
            || typeinfo builtin_module_exists(cuda)) {
        var inscope sc = St2Scratch()
        var inscope ids <- [for (i in range(12)); 1 + i]
        var inscope style <- [for (_ in range64(m.style_dim)); 0.1]
        var inscope noise = TtsNoise()
        var tm = TtsTimings()
        let s0 = styletts2_gpu_stats("albert").served
        let r0 = tts_block_released_bytes_()
        styletts2_synthesize(m, ids, style, 1.0, noise, 7ul, null, tm, sc)
        return (served = styletts2_gpu_stats("albert").served > s0, released = tts_block_released_bytes_() - r0)
    } else {
        return (served = false, released = 0l)
    }
}

//! the codec seat over two latent frames of zeros on `m`: whether it served, and the mapped block bytes its upload let go
[unused_argument(m)]   // a build with no GPU module serves nothing
def private block_released(m : PocketModel) : tuple<served : bool; released : int64> {
    static_if (typeinfo builtin_module_exists(das_metal) || typeinfo builtin_module_exists(vulkan)
            || typeinfo builtin_module_exists(cuda)) {
        var inscope sc = PocketScratch()
        var inscope lat <- [for (_ in range64(2l * m.latent_dim)); 0.0]
        var inscope wave : array<float>
        let c0 = pocket_gpu_stats("codec").served
        let r0 = tts_block_released_bytes_()
        pocket_decode_latents(m, lat, 2l, sc, wave)
        return (served = pocket_gpu_stats("codec").served > c0, released = tts_block_released_bytes_() - r0)
    } else {
        return (served = false, released = 0l)
    }
}

//! a speech family's seats' uploads off the mapped GPU image (`load`) let the block's host pages go; off an in-memory mint of
//! the flavor (`mint`), whose block is the heap's, none; and that image past its block is under half the CPU image - the
//! weights the block replaced are not in it. `reset` returns the family to its unpinned lane, before and after
def private block_release_cell(t : T?; arm, path : string; reset : block<() : void>; load : block<() : auto(M)>; mint : block<(m : M) : M>) {
    return if (!family_on(t, arm) || !arm_on(t, arm) || !jit_model_available(t, path))
    if (serving_tower_dev(TowerFamily.tts) == TowerDev.none || !serving_tower_device_up(TowerFamily.tts)) {
        t |> skip("no GPU device stands up for the TTS seats on this box")
        return
    }
    return if (!image_rail_on(t))
    with_dasllama_jobque_() {
        {
            invoke(reset)
            var inscope mapped <- invoke(load)
            t |> success(mapped.image_map != null && mapped.dev_backend != TowerDev.none, "the load maps the GPU flavor's image")
            let dev_bytes = int64(mapped.image_bytes)
            let blk_bytes = length(mapped.dev)
            let mapped_leg = block_released(mapped)
            t |> success(mapped_leg.served, "the seats serve the mapped image")
            t |> success(mapped_leg.released > 0l, "their uploads let the block's mapped pages go ({mapped_leg.released} bytes)")
            var inscope minted <- invoke(mint, mapped)
            let minted_leg = block_released(minted)
            t |> success(minted_leg.served, "the seats serve the in-memory mint: its block uploads anew")
            t |> equal(minted_leg.released, 0l, "a block on the heap lets nothing go (the control)")
            with_cpu_home_() {
                var inscope plain <- invoke(load)
                let plain_leg = block_released(plain)
                t |> success(!plain_leg.served && plain_leg.released == 0l, "the CPU image serves no seat and lets nothing go (the served flag's control)")
                let cpu_bytes = int64(plain.image_bytes)
                to_log(LOG_INFO, "{arm}: the GPU image {dev_bytes} bytes, its block {blk_bytes}; the CPU image {cpu_bytes}\n")
                t |> success(blk_bytes > 0l && dev_bytes - blk_bytes < cpu_bytes / 2l,
                    "the GPU image keeps no host copy of the weights its block replaced ({dev_bytes} bytes, the block {blk_bytes} of them; the CPU image {cpu_bytes})")
            }
            invoke(reset)
        }
    }
}

//! a GPU flavor's image loaded by its own path under a block layout another build registered (`set_layout`, which answers
//! the layout it replaced): the load refuses by name, and the layout put back the same path loads - the control. `pin`
//! pins the lane `lane` names, `reset` returns the family to its unpinned lane
def private block_layout_cell(t : T?; arm, path, lane : string; pin, reset : block<() : void>; set_layout : block<(layout : uint64) : uint64>;
                              load : block<(from : string) : auto(M)>) {
    return if (!family_on(t, arm) || !arm_on(t, arm) || !jit_model_available(t, path))
    let dev = serving_tower_dev(TowerFamily.tts)
    if (dev == TowerDev.none || !serving_tower_device_up(TowerFamily.tts)) {
        t |> skip("no GPU device stands up for the TTS seats on this box")
        return
    }
    return if (!image_rail_on(t))
    with_dasllama_jobque_() {
        {
            invoke(pin)
            let img = image_path_for(path, tower_dev_tag(lane, dev))
            var baked = TowerDev.none
            {
                var inscope m <- invoke(load, path)
                baked = flavor_of(m)
            }
            t |> success(baked == dev && stat(img).is_valid, "the load bakes or maps the {dev} flavor's image beside the file ({baked}, {img})")
            if (baked == dev && stat(img).is_valid) {
                let was = invoke(set_layout, 0ul)
                invoke(set_layout, was ^ 1ul)
                var why = ""
                try {
                    var refused <- invoke(load, img)
                    delete refused
                } recover {
                    why = this_context().last_exception
                }
                invoke(set_layout, was)
                t |> success(find(why, "device block another build laid out") >= 0, "under another build's layout the image refuses by name: '{why}'")
                var inscope again <- invoke(load, img)
                t |> equal(flavor_of(again), dev, "the layout put back, the same path loads its {dev} block (the control)")
            }
            invoke(reset)
        }
    }
}

def private kitten_block_layout_cells(t : T?) {
    own_load("asserts on the load itself - its refusal of a foreign block layout")
    let path = path_join(models_dir(), "kitten-nano.gguf")
    t |> run("kitten-nano: a GPU flavor's image whose device block another build laid out refuses by name when loaded by its own path") @(t : T?) {
        block_layout_cell(t, "kitten", path, ST2_IMAGE_TAG_Q8, $ {
            reset_styletts2_recipe()
            set_styletts2_q8(true)
        }, $ {
            reset_styletts2_q8()
        }, $(layout : uint64) => set_styletts2_block_layout(layout), $(from : string) => load_styletts2(from))
    }
}

def private kitten_block_release_cells(t : T?) {
    own_load("asserts on the load itself - the image flavor it lands on: the mapped image's device block releasing its host pages")
    let path = path_join(models_dir(), "kitten-nano.gguf")
    t |> run("kitten-nano: seats that upload a mapped image's device block release the block's host pages") @(t : T?) {
        block_release_cell(t, "kitten", path, $ {
            reset_styletts2_q8()
            reset_styletts2_recipe()
        }, $ => load_styletts2(path)) $(mapped) {
            var inscope stg <- tower_dev_staged(mapped.dev_backend) $ { return <- stage_styletts2(path, mapped.q8) }
            var m = StyleTts2Model()
            mint_styletts2(stg, m)
            return <- m
        }
    }
}

//! the kitten-nano GPU flavor's image on both lanes: the cold load mints it, the warm load maps it, and both carry the device
//! block an in-memory mint of the flavor builds
def private kitten_flavor_cells(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    let path = path_join(models_dir(), "kitten-nano.gguf")
    t |> run("kitten-nano: the GPU flavor's image carries the device block an in-memory mint builds, on both lanes") @(t : T?) {
        return if (!family_on(t, "kitten") || !arm_on(t, "kitten") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            defer() {
                reset_styletts2_q8()
            }
            for (q8 in [false, true]) {
                set_styletts2_q8(q8)
                gpu_lane_roundtrip(t, "kitten-nano {q8 ? "q8" : "f32"} lane", TowerFamily.tts, path, q8 ? ST2_IMAGE_TAG_Q8 : ST2_IMAGE_TAG, true, $ => load_styletts2(path)) $(dev) {
                    var inscope stg <- tower_dev_staged(dev) $ { return <- stage_styletts2(path, q8) }
                    var m = StyleTts2Model()
                    mint_styletts2(stg, m)
                    return <- m
                }
            }
        }
    }
}

def private kitten_image_cells(t : T?) {
    own_load("asserts on the load itself - the lane it lands on")
    let path = path_join(models_dir(), "kitten-nano.gguf")
    t |> run("kitten-nano: the staged read, the mapped image and the in-memory mint agree on both lanes") @(t : T?) {
        return if (!family_on(t, "kitten") || !arm_on(t, "kitten") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            for (q8 in [false, true]) {
                let lane = q8 ? "q8" : "f32"
                let r = kitten_image_roundtrip(path, q8)
                t |> success(r.cold_backed, "{lane}: the cold load serves from an image")
                t |> success(r.warm_backed, "{lane}: the warm load maps the image")
                t |> success(r.minted_backed, "{lane}: the in-memory mint serves from a chunk")
                t |> equal(r.lane_q8, q8, "{lane}: the served model carries the lane it was minted on")
                t |> equal(r.voices, 8)
                t |> equal(r.mismatches, 0, "{lane}: served elements differing from the staged blob")
            }
            let r8 = kitten_image_roundtrip(path, true)
            t |> success(r8.quantized, "q8: the rows GEMMs' weights are Q8_0 quants")
        }
    }
    t |> run("kitten-nano: the recipe lane mints each weight group in its format, and the mapped image serves the staged planes whole") @(t : T?) {
        return if (!family_on(t, "kitten") || !arm_on(t, "kitten") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            var inscope st <- stage_styletts2_served(path, true, true)   // as the load stages it: under the flavor this box's seats take
            var inscope st8 <- stage_styletts2(path, true)
            defer() {
                reset_styletts2_recipe()
            }
            reset_styletts2_q8()
            set_styletts2_recipe("")
            let serves_recipe = styletts2_serves_recipe()
            let serves_q8 = styletts2_serves_q8()
            var inscope m <- load_styletts2(path)
            t |> success(serves_recipe && serves_q8, "set_styletts2_recipe asks the recipe lane, a q8 lane")
            t |> success(m.kq == serves_recipe && m.q8 == serves_q8 && m.image_map != null, "the load serves the lane asked, from an image")
            t |> success(m.decoder.decode[0].norm2.fc.q8 && empty(m.decoder.decode[0].norm2.fc.w), "a style projection takes Q8_0 in place of its f32 matrix")
            t |> equal(plane_mismatches(st.blob, m.blob) + plane_mismatches(st.qblob, m.qblob), 0l, "served elements differing from the staged planes")
            t |> success(m.albert.q.q8 && m.albert.q.kq_fmt == 0, "the front stays Q8_0")
            t |> equal(m.decoder.resblocks[0].convs1[0].kq_fmt, kq_schema_id(KqFmt.k4), "a generator res conv takes the decoder group's format")
            t |> equal(m.decoder.decode[0].conv2.kq_fmt, kq_schema_id(KqFmt.k4), "a decoder block's conv takes it too")
            t |> equal(m.text_encoder.cnn[0].kq_fmt, kq_schema_id(KqFmt.k4), "a text encoder conv, channel-major, takes its group's: Q4_K")
            t |> success(m.text_encoder.lstm.fwd.q8 && empty(m.text_encoder.lstm.fwd.w_hh), "an LSTM takes Q8_0 in place of its f32 matrices")
            t |> equal(m.decoder.ups[0].kq_fmt, kq_schema_id(KqFmt.k6), "an upsampler takes its group's: Q6_K over the lift matrix")
            t |> equal(m.decoder.ups[0].kq_k % 256l, 0l, "its row whole superblocks of the input width ({m.decoder.ups[0].kq_k} for {m.decoder.ups[0].cin})")
            t |> success(m.decoder.noise_convs[0].kq_fmt == 0 && !m.decoder.noise_convs[0].q8, "a noise conv stays f32")
            t |> success(m.decoder.conv_post.kq_fmt == 0 && !m.decoder.conv_post.q8, "conv_post stays f32")
            let recipe_bytes = 4l * long_length(st.blob) + long_length(st.qblob)
            let q8_bytes = 4l * long_length(st8.blob) + long_length(st8.qblob)
            t |> success(recipe_bytes < q8_bytes, "the recipe lane's planes are the smaller: {recipe_bytes >> 20l} MB against the q8 lane's {q8_bytes >> 20l} MB")
            let lanes <- [image_path_for(path, tower_dev_tag(ST2_IMAGE_TAG_KQ, styletts2_dev_flavor(true))), image_path_for(path, ST2_IMAGE_TAG_Q8), image_path_for(path, ST2_IMAGE_TAG)]
            t |> success(lanes[0] != lanes[1] && lanes[0] != lanes[2], "the recipe lane is its own prepared image: {lanes[0]}")
        }
    }
    t |> run("kitten-nano: a recipe pin moves the groups it names and no other, mints in memory, and refuses a name it does not know") @(t : T?) {
        return if (!family_on(t, "kitten") || !arm_on(t, "kitten") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            defer() {
                reset_styletts2_recipe()
            }
            reset_styletts2_q8()
            let pins = "decoder= q8, generator=k5,fc=f32,voice=f32"
            set_styletts2_recipe(pins)
            t |> equal(styletts2_recipe(), pins, "the getter answers the pin in force")
            let img = image_path_for(path, tower_dev_tag(ST2_IMAGE_TAG_KQ, styletts2_dev_flavor(true)))
            let stamp = stat(img).mtime
            var inscope m <- load_styletts2(path)
            t |> success(m.kq, "the pinned load is the recipe lane's")
            t |> equal(stat(img).mtime, stamp, "and writes no image")
            t |> success(m.decoder.decode[0].conv2.q8 && m.decoder.decode[0].conv2.kq_fmt == 0, "the decoder group took its pin: Q8_0")
            t |> equal(m.decoder.resblocks[0].convs1[0].kq_fmt, kq_schema_id(KqFmt.k5), "the generator group took its pin: Q5_K")
            t |> success(!m.decoder.decode[0].norm2.fc.q8 && !empty(m.decoder.decode[0].norm2.fc.w), "the style projections took theirs: f32")
            t |> success(m.albert.q.q8, "an unnamed group keeps the recipe's format")
            t |> success(length(m.voices) == 8 && empty(m.voices_q), "the voice packs took theirs: all eight f32, none as quants")
            for (bad in ["vocoder=q8", "decoder=q3", "decoder", "decoder=k4,", "generator=k5,decoder=q3"]) {
                var refused = false
                try {
                    set_styletts2_recipe(bad)
                } recover {
                    refused = true
                }
                t |> success(refused, "the pin '{bad}' is refused")
                t |> equal(styletts2_recipe(), pins, "and leaves the pin in force as it was")
            }
            set_styletts2_recipe("")
            var inscope back <- load_styletts2(path)
            t |> equal(back.decoder.decode[0].conv2.kq_fmt, kq_schema_id(KqFmt.k4), "with no group pinned the decoder group is the recipe's again")
            t |> success(length(back.voices_q) == 8 && empty(back.voices), "and the voice packs are Q8_0 quants again")
            reset_styletts2_recipe()
            let policy_recipe = styletts2_serves_recipe()
            var inscope policy <- load_styletts2(path)
            t |> success(!policy_recipe && policy.kq == policy_recipe && policy.q8 == styletts2_serves_q8(), "with the ask dropped a load serves the policy lane, Q8_0")
            t |> equal(policy.decoder.decode[0].conv2.kq_fmt, 0, "whose decoder convs carry no K-quant planes")
            var inscope row_q, row_f, row_other : array<float>
            styletts2_style(back, m.voice_names[0], 3, row_q)
            styletts2_style(m, m.voice_names[0], 3, row_f)
            styletts2_style(m, m.voice_names[0], 40, row_other)
            let peak = logits_maxabs(row_f)
            let off = logits_maxdiff(row_q, row_f)
            let control = logits_maxdiff(row_other, row_f)
            to_log(LOG_INFO, "kitten-nano voice {m.voice_names[0]} row 3: Q8_0 pack against the f32 pack off {off}, peak {peak}, row 40 against it {control}\n")
            t |> success(off > 0.0 && off < 0.01 * peak, "a Q8_0 pack's style row reads within a hundredth of the f32 row's peak, and is not the f32 row: off {off}, peak {peak}")
            t |> success(all_finite(row_other) && all_finite(row_f) && control > 0.01 * peak, "another row of the f32 pack lands outside that bound (the compare's control): {control}")
        }
    }
    t |> run("kitten-nano: the two lanes are two files") @(t : T?) {
        if (!family_on(t, "kitten") || !arm_on(t, "kitten")) return
        let f32_img = image_path_for(path, ST2_IMAGE_TAG)
        let q8_img = image_path_for(path, ST2_IMAGE_TAG_Q8)
        t |> success(f32_img != q8_img, "each lane is its own prepared image:\n  {f32_img}\n  {q8_img}")
    }
    t |> run("kitten-nano: the image loads by its own path, the family data riding its meta") @(t : T?) {
        return if (!family_on(t, "kitten") || !arm_on(t, "kitten") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            defer() {
                reset_styletts2_recipe()
                reset_styletts2_q8()
            }
            reset_styletts2_recipe()
            set_styletts2_q8(true)
            var inscope from_gguf <- load_styletts2(path)   // bakes the q8 sibling when it is not there yet
            let img = image_path_for(path, ST2_IMAGE_TAG_Q8)
            t |> success(stat(img).is_valid, "the q8 lane's image is on disk: {img}")
            set_styletts2_q8(false)   // the file's lane wins over the pin
            var inscope m <- load_styletts2(img)
            t |> equal(m.q8, from_gguf.q8, "the file's lane is the served lane")
            t |> equal(length(m.voice_names), 8)
            t |> equal(length(m.kitten.aliases), length(from_gguf.kitten.aliases), "the aliases rode the image ({length(m.kitten.aliases)})")
            t |> equal(length(m.kitten.speed_priors), length(from_gguf.kitten.speed_priors), "the speed priors rode the image ({length(m.kitten.speed_priors)})")
            t |> success(!empty(m.kitten.aliases) && !empty(m.kitten.speed_priors), "the gguf carries family data to compare")
            for (an, av in keys(m.kitten.aliases), values(m.kitten.aliases)) {
                t |> equal(from_gguf.kitten.aliases?[an] ?? "", av, "alias {an}")
            }
            if (stat(path_join(models_dir(), "tts_g2p.bin")).is_valid && stat(path_join(models_dir(), "tts_postag.bin")).is_valid) {
                var inscope tm <- load_tts_model(img)
                var inscope c <- caps(tm)
                var inscope a <- synthesize(tm, "The image spoke.", c.voices[length(c.voices) - 1], 1.0)
                t |> success(long_length(a.pcm) > 8000l, "the facade synthesized {long_length(a.pcm)} samples from the image")
            }
        }
    }
}

struct PocketRoundtrip {
    cold_backed : bool
    warm_backed : bool
    minted_backed : bool
    lane_q8 : bool
    asked_q8 : bool       // what the lane accessors answered before the load
    asked_native : bool
    kq_planes : bool
    mismatches : int64
    voices : int
    table_halfwords : int64   // the text table's halfwords the warm map serves, bound from the image's int8 plane
}

// a served plane against the staged array it was written from: every element, the alignment gaps included
def private plane_mismatches(staged : array<auto(ET)>; served) : int64 {
    return 1000000l if (long_length(staged) != served.n)
    var bad = 0l
    for (i in range64(served.n)) {
        if (staged[i] != unsafe(served.p[i])) {
            bad++
        }
    }
    return bad
}

// the image rail on a Pocket GGUF, once per lane: a fresh staged read on that lane is the off-rail truth, and the cold
// load (a bake or a map), the warm map and the in-memory mint each serve its two planes whole
def private pocket_image_roundtrip(path : string; q8, native : bool) : PocketRoundtrip {
    own_load("asserts on the load itself - the lane and the staged planes")
    defer() {
        reset_pocket_q8()
    }
    reset_pocket_q8()
    if (!native) {
        set_pocket_q8(q8)
    }
    var r = PocketRoundtrip(asked_q8 = pocket_serves_q8(), asked_native = pocket_serves_native())
    var inscope st <- stage_pocket_served(path, q8, native)
    var inscope m <- load_pocket(path)
    r.cold_backed = m.image_map != null
    r.lane_q8 = m.q8
    r.kq_planes = m.backbone.layers[0].in_proj.kq_fmt != 0
    r.mismatches = plane_mismatches(st.blob, m.blob) + plane_mismatches(st.qblob, m.qblob)
    r.mismatches += int64(tts_span_mismatch(st.blob, m.text_emb.span, m.text_emb.a))
    r.mismatches += int64(tts_span_mismatch(st.blob, m.mimi.dec_out.wk_span, m.mimi.dec_out.wk))
    for (name in m.voice_names) {
        m.voice_latents |> get(name) $(lat) {
            r.mismatches += int64(tts_span_mismatch(st.blob, m.voice_latent_spans?[name] ?? TtsSpan(), lat))
            r.voices++
        }
    }
    var inscope warm <- load_pocket(path)
    r.warm_backed = warm.image_map != null
    r.mismatches += plane_mismatches(st.blob, warm.blob) + plane_mismatches(st.qblob, warm.qblob)
    r.table_halfwords = long_length(warm.text_h) / 2l
    for (i in range64(long_length(warm.text_h))) {
        r.mismatches += int8(warm.text_h[i]) != st.qblob[warm.text_h_span.off + i] ? 1l : 0l
    }
    var inscope st2 <- stage_pocket_served(path, q8, native)
    var inscope minted = PocketModel()
    mint_pocket(st2, minted)
    r.minted_backed = minted.image_map != null
    r.mismatches += plane_mismatches(st.blob, minted.blob) + plane_mismatches(st.qblob, minted.qblob)
    return r
}

[test(description = "On its native, q8 and f32 lanes the pocket 18m-kq image (cold, warm and in-memory mint) serves both planes element-exact against the staged read; the image copied away from its GGUF loads by its own path on the lane it was baked on and speaks the GGUF load's samples; a roster voice cleared on an image-served model leaves the rest speaking; the q8 GPU image loaded by its own path under a block layout another build registered refuses by name, and loads again with the layout put back"), arch(at = "../ARCHITECTURE_POCKET.md#pocket-image")]
def test_pocket_image(t : T?) {
    with_cpu_home_() {
        pocket_image_cells(t)
    }
    pocket_flavor_cells(t)
    pocket_block_release_cells(t)
    pocket_block_layout_cells(t)
}

//! the pocket 18m-kq GPU flavor's image on its three lanes: the cold load mints it, the warm load maps it, and both carry the
//! device block an in-memory mint of the flavor builds
def private pocket_flavor_cells(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    let path = path_join(models_dir(), "pocket-tts-en-18m-kq.gguf")
    t |> run("pocket 18m-kq: the GPU flavor's image carries the device block an in-memory mint builds, on all three lanes") @(t : T?) {
        return if (!family_on(t, "pocket") || !arm_on(t, "pocket") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            defer() {
                reset_pocket_q8()
            }
            for (lane in [(q8 = true, native = true, tag = POCKET_IMAGE_TAG), (q8 = true, native = false, tag = POCKET_IMAGE_TAG_Q8), (q8 = false, native = false, tag = POCKET_IMAGE_TAG_F32)]) {
                reset_pocket_q8()
                if (!lane.native) {
                    set_pocket_q8(lane.q8)
                }
                gpu_lane_roundtrip(t, "pocket 18m-kq {lane.tag} lane", TowerFamily.tts, path, lane.tag, true, $ => load_pocket(path)) $(dev) {
                    var inscope stg <- tower_dev_staged(dev) $ { return <- stage_pocket_served(path, lane.q8, lane.native) }
                    var m = PocketModel()
                    mint_pocket(stg, m)
                    return <- m
                }
            }
        }
    }
}

def private pocket_block_layout_cells(t : T?) {
    own_load("asserts on the load itself - its refusal of a foreign block layout")
    let path = path_join(models_dir(), "pocket-tts-en-18m-kq.gguf")
    t |> run("pocket 18m-kq: a GPU flavor's image whose device block another build laid out refuses by name when loaded by its own path") @(t : T?) {
        block_layout_cell(t, "pocket", path, POCKET_IMAGE_TAG_Q8, $ {
            set_pocket_q8(true)
        }, $ {
            reset_pocket_q8()
        }, $(layout : uint64) => set_pocket_block_layout(layout), $(from : string) => load_pocket(from))
    }
}

def private pocket_block_release_cells(t : T?) {
    own_load("asserts on the load itself - the image flavor it lands on: the mapped image's device block releasing its host pages")
    let path = path_join(models_dir(), "pocket-tts-en-18m-kq.gguf")
    t |> run("pocket 18m-kq: a seat that uploads a mapped image's device block releases the block's host pages") @(t : T?) {
        block_release_cell(t, "pocket", path, $ {
            reset_pocket_q8()
        }, $ => load_pocket(path)) $(mapped) {
            var inscope stg <- tower_dev_staged(mapped.dev_backend) $ { return <- stage_pocket_served(path, true, true) }
            var m = PocketModel()
            mint_pocket(stg, m)
            return <- m
        }
    }
}

def private pocket_image_cells(t : T?) {
    own_load("changes the loaded model's config in a way it cannot restore: a roster voice cleared on an image-served model")
    let path = path_join(models_dir(), "pocket-tts-en-18m-kq.gguf")
    t |> run("pocket 18m-kq: the staged read, the mapped image and the in-memory mint agree on all three lanes") @(t : T?) {
        return if (!family_on(t, "pocket") || !arm_on(t, "pocket") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            for (lane in [(q8 = true, native = true, name = "native"), (q8 = true, native = false, name = "q8"), (q8 = false, native = false, name = "f32")]) {
                let r = pocket_image_roundtrip(path, lane.q8, lane.native)
                t |> success(r.cold_backed, "{lane.name}: the cold load serves from an image")
                t |> success(r.warm_backed, "{lane.name}: the warm load maps the image")
                t |> success(r.minted_backed, "{lane.name}: the in-memory mint serves from a chunk")
                if (!lane.native) {
                    t |> success(r.asked_q8 == lane.q8 && !r.asked_native, "{lane.name}: the pin asks the lane")
                }
                t |> equal(r.lane_q8, r.asked_q8, "{lane.name}: the served model carries the lane the accessors named")
                t |> equal(r.kq_planes, r.asked_native, "{lane.name}: the K-quant backbone serves its own planes on the native lane alone")
                t |> success(r.voices > 0, "{lane.name}: the roster's frames rode the image ({r.voices} voices)")
                t |> equal(r.mismatches, 0l, "{lane.name}: served elements differing from the staged planes")
            }
        }
    }
    t |> run("pocket 18m-q8: the native lane's image carries the F16 text table as the file's halfwords") @(t : T?) {
        let f16_path = path_join(models_dir(), "pocket-tts-en-18m-q8.gguf")   // the published q8 form stores the table F16
        return if (!family_on(t, "pocket") || !arm_on(t, "pocket") || !image_rail_on(t) || !jit_model_available(t, f16_path))
        with_dasllama_jobque_() {
            let r = pocket_image_roundtrip(f16_path, true, true)
            t |> success(r.cold_backed && r.warm_backed && r.minted_backed, "the cold load, the warm map and the in-memory mint each serve from an image")
            t |> success(r.table_halfwords > 0l && r.table_halfwords % 4001l == 0l, "the warm map binds the table's halfwords from the int8 plane ({r.table_halfwords})")
            t |> equal(r.mismatches, 0l, "served elements differing from the staged planes")
            let f = pocket_image_roundtrip(f16_path, false, false)
            t |> equal(f.table_halfwords, 0l, "pinned f32, the table rides the float plane")
            t |> equal(f.mismatches, 0l, "f32: served elements differing from the staged planes")
        }
    }
    t |> run("pocket 18m-kq: the three lanes are three files") @(t : T?) {
        if (!family_on(t, "pocket") || !arm_on(t, "pocket")) return
        let native_img = image_path_for(path, tower_dev_tag(POCKET_IMAGE_TAG, pocket_dev_flavor(true)))
        let q8_img = image_path_for(path, POCKET_IMAGE_TAG_Q8)
        let f32_img = image_path_for(path, POCKET_IMAGE_TAG_F32)
        t |> success(native_img != q8_img && q8_img != f32_img && native_img != f32_img, "each lane is its own prepared image:\n  {native_img}\n  {q8_img}\n  {f32_img}")
    }
    t |> run("pocket 18m-kq: the image loads by its own path with no GGUF beside it, and speaks the GGUF load's samples") @(t : T?) {
        return if (!family_on(t, "pocket") || !arm_on(t, "pocket") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            reset_tts_q8()
            let serves_q8 = pocket_serves_q8()
            let serves_native = pocket_serves_native()
            var inscope from_gguf <- load_tts_model(path)   // bakes the native sibling when it is not there yet
            var inscope c <- caps(from_gguf)
            var inscope want <- synthesize(from_gguf, "The image spoke.", c.voices[0], 1.0)
            let dir = path_join(test_temp_dir(), "pocket_image_alone")
            mkdir_rec(dir)
            let img = path_join(dir, "voice.dlim")
            var why = ""
            t |> success(copy_file(image_path_for(path, tower_dev_tag(POCKET_IMAGE_TAG, pocket_dev_flavor(true))), img, true, why), "the native lane's image copied away from its GGUF: {why}")
            t |> success(pocket_serves_file(img), "the image's head names the family")
            t |> success(!tts_needs_packs(img), "a Pocket image needs no packs")
            var inscope packs <- tts_pack_names(img)
            t |> equal(length(packs), 0, "and names none")
            set_pocket_q8(false)   // the file's lane wins over the pin
            defer() {
                reset_pocket_q8()
            }
            var inscope m <- load_tts_model(img)
            t |> success(m.pocket.q8 == serves_q8 && (m.pocket.backbone.layers[0].in_proj.kq_fmt != 0) == serves_native, "the file's lane - the unpinned policy's - is the served lane, over the f32 pin")
            var inscope ci <- caps(m)
            t |> equal(length(ci.voices), length(c.voices), "the roster rode the image ({length(ci.voices)} voices)")
            var inscope words <- pocket_chunks(m.pocket, "Three sentences. Ride the meta. As the tokenizer does.")
            var inscope words_gguf <- pocket_chunks(from_gguf.pocket, "Three sentences. Ride the meta. As the tokenizer does.")
            t |> equal(join(words, "|"), join(words_gguf, "|"), "the tokenizer rode the image")
            var inscope got <- synthesize(m, "The image spoke.", c.voices[0], 1.0)
            t |> success(long_length(got.pcm) > 8000l, "the image synthesized {long_length(got.pcm)} samples")
            t |> equal(long_length(got.pcm), long_length(want.pcm))
            t |> equal(mismatch_exact(got.pcm, want.pcm), 0, "samples differing from the GGUF load's")
            to_log(LOG_INFO, "pocket 18m-kq by path: 'The image spoke.' in {c.voices[0]}, {long_length(got.pcm)} samples, {mismatch_exact(got.pcm, want.pcm)} differing from the GGUF load's\n")
            remove(img)
        }
    }
    t |> run("pocket 18m-kq: a roster voice cleared on an image-served model frees no mapped plane") @(t : T?) {
        return if (!family_on(t, "pocket") || !arm_on(t, "pocket") || !image_rail_on(t) || !jit_model_available(t, path))
        with_dasllama_jobque_() {
            var inscope m <- load_tts_model(path)
            var inscope c <- caps(m)
            if (length(c.voices) < 2) {
                t |> skip("the file carries one voice")
                return
            }
            let gone = clone_string(c.voices[0])
            let spanned = key_exists(m.pocket.voice_spans, gone) || key_exists(m.pocket.voice_latent_spans, gone)
            pocket_voice_clear(m.pocket, gone)
            t |> success(!pocket_has_voice(m.pocket, gone), "the cleared voice left both tables")
            t |> success(spanned && !key_exists(m.pocket.voice_spans, gone) && !key_exists(m.pocket.voice_latent_spans, gone),
                "and its span in the image with them, which the image served it from")
            var inscope a <- synthesize(m, "Still here.", c.voices[1], 1.0)
            t |> success(long_length(a.pcm) > 4000l, "another voice still speaks ({long_length(a.pcm)} samples)")
        }
    }
}

[test(description = "The voxtral-mini q8 image, which crosses 2 GiB and so exercises 64-bit plane IO, emits the GGUF load's greedy tokens exactly from cold, warm and re-mapped loads with the config round-tripping exactly")]
def test_voxtral_mini_image(t : T?) {
    t |> run("voxtral-mini q8: the >2 GiB-plane image round trip") @(t : T?) {
        if (!family_on(t, "voxtral") || !arm_on(t, "voxtral")) return
        let path = path_join(models_dir(), "voxtral-mini-3b-q8_0.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        text_image_roundtrip(t, path, 12)
        // the arm exists for the 64-bit plane IO: the q8 image must actually cross 2 GiB
        t |> success(stat(image_path_for(path, moe_gpu_bake_tag())).size > 0x80000000ul, "image crosses 2 GiB")
    }
}

[test(description = "The gemma-4 E2B q8 image keeps every serialized config field (the arch configure's sliding-window fallbacks do not clobber them) and its cold, warm and re-mapped loads emit the GGUF load's greedy tokens exactly")]
def test_gemma4_image_roundtrip(t : T?) {
    t |> run("gemma-4-E2B q8: arch-configure fallbacks must not clobber mapped config") @(t : T?) {
        // gemma4's configure sets gguf-overridable fallbacks (sliding_window, swa_pattern);
        // re-running it on an image load stomped the serialized overrides (caught 2026-07-16:
        // token drift on the mapped E2B while every llama-arch carrier round-tripped clean)
        if (!family_on(t, "gemma4e") || !arm_on(t, "gemma4-text")) return
        let path = path_join(models_dir(), "gemma-4-E2B-it-Q8_0.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        text_image_roundtrip(t, path, 16)
    }
}

[test(description = "The ultravox-1b audio tower's CPU image serves fblob and geometry element-exact against the staged read, and on a GPU home each lane's cold and warm flavored image carries the in-memory mint's device plan and bytes exactly")]
def test_tower_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("ultravox-1b tower: mapped image planes are element-exact vs gguf") @(t : T?) {
        if (!family_on(t, "ultravox") || !arm_on(t, "tower")) return
        let path = path_join(models_dir(), "mmproj-ultravox-1b-f32.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        tower_cpu_roundtrip(t, path)
        for (q8 in [false, true]) {
            gpu_lane_roundtrip(t, "ultravox-1b {q8 ? "q8" : "exact"} lane", TowerFamily.whisper, path, q8 ? "tower-q8" : exact_lane_tag(TowerFamily.whisper, "tower-f32", "tower-f16"), lane_flavored(TowerFamily.whisper, q8), $ => load_audio_tower(path, q8)) $(dev) {
                var inscope stg <- tower_dev_staged(dev) $ { return <- stage_audio_tower(path, q8) }
                var m = AudioTower()
                mint_audio_tower(stg, m, q8, dev)
                return <- m
            }
        }
    }
}

//! the ultravox tower's exact-lane CPU image round trip, loaded with every GPU tower off (`#tower-dev-block`)
def private tower_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        let img = image_path_for(path, "tower-f32")
        remove(img)
        // the truth is the OFF-RAIL staged read: cold and warm are both image-backed now, so a
        // cold-vs-warm compare alone would only prove the file matches the chunk it came from
        var inscope a <- stage_audio_tower(path, false)
        var inscope cold <- load_audio_tower(path, false)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> equal(count_mismatch(a.fblob, cold.fblob), 0l, "cold-built fblob element-exact")
        var inscope b <- load_audio_tower(path, false)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> equal(b.d_model, a.e.d_model)
        t |> equal(b.n_layer, a.e.n_layer)
        t |> equal(b.n_ff, a.e.n_ff)
        t |> equal(b.n_ctx, a.e.n_ctx)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(b.stack_factor, a.e.stack_factor)
        t |> equal(b.mm1_out, a.e.mm1_out)
        t |> success(b.proj_kind == a.e.proj_kind, "proj_kind")
        t |> equal(b.layers_off, a.e.layers_off)
        t |> equal(b.layer_stride, a.e.layer_stride)
        t |> equal(count_mismatch(a.fblob, b.fblob), 0l, "fblob element-exact")
    }
}

def private whisper_transcribe_text(path : string; samples : array<float>; cached : bool = true) : tuple<text : string; mapped : bool> {
    own_load("asserts on the load itself - the image flavor it lands on: whether an image backs it")
    var inscope w = WhisperModel()
    if (cached) {
        w <- load_whisper_model(path)   // nolint:PERF030 — fresh default-constructed target, single move
    } else {
        // the control: a staged read minted straight into memory — no shared bytes, no shared file
        var inscope stg <- stage_whisper_model(path)
        mint_whisper_model(stg, w)
    }
    var text = ""
    with_dasllama_jobque() {
        var s <- create_session(w)
        transcribe(w, s, samples) $(seg) {
            text += seg.text
        }
        delete s
    }
    let mapped = w.image_map != null
    return (text = text, mapped = mapped)
}

[test(description = "Whisper tiny's f32, q8 and mixed images transcribe jfk identically to an in-memory mint, their streamed planes equal the staged read's element-exact, enc-q8/dec-f32 minting panics, and GPU-flavored lanes carry the mint's device bytes")]
def test_whisper_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("whisper tiny: gguf load vs mapped image, transcript-exact") @(t : T?) {
        if (!family_on(t, "whisper") || !arm_on(t, "whisper")) return
        let path = path_join(whisper_dir(), "ggml-tiny.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
        if (empty(samples)) {
            t |> skip("jfk.wav not present")
            return
        }
        whisper_cpu_roundtrip(t, path, samples)
        for (enc_q8 in [true, false]) {
            let lane = enc_q8 ? "whisper-q8" : exact_lane_tag(TowerFamily.whisper, "whisper-f32-q8", "whisper-f16-q8")
            gpu_lane_roundtrip(t, "whisper tiny {enc_q8 ? "q8" : "f32-enc q8-dec"} lane", TowerFamily.whisper, path, lane, lane_flavored(TowerFamily.whisper, enc_q8),
                    $ => load_whisper_model(path, enc_q8, true)) $(dev) {
                var inscope stg <- tower_dev_staged(dev) $ { return <- stage_whisper_model(path, enc_q8, true) }
                var m = WhisperModel()
                mint_whisper_model(stg, m, enc_q8, true, dev)
                return <- m
            }
        }
        delete samples
    }
}

//! a GPU home serving family `fam`'s f16 lane - every GPU home - else a loud skip naming why
def private f16_home_up(t : T?; fam : TowerFamily) : bool {
    if (!tower_dev_halfword(serving_tower_dev(fam)) || !serving_tower_device_up(fam)) {
        t |> skip("no GPU home serving {fam}'s f16 lane stands up on this box")
        return false
    }
    return true
}

//! family `fam`'s f16 image by path (`#tower-weight-lane`): `mint` leaves `img` on disk, `serve` maps and serves it; false is a loud
//! skip (the image rail off) or a failed mint
def private f16_image_by_path(t : T?; tag : string; fam : TowerFamily; img : string; mint : block<() : bool>; serve : block<() : void>) : bool {
    return false if (!image_rail_on(t))
    t |> success(invoke(mint), "{tag}: the exact-pinned load takes the {serving_tower_dev(fam)} flavor's f16 image")
    let minted_image = stat(img).is_valid
    t |> success(minted_image, "{tag}: the exact-pinned load left its f16 image at {img}")
    return false if (!minted_image)
    with_dasllama_jobque_() {
        invoke(serve)
    }
    return true
}

//! an ASR family's f16 image by path through the facade (`f16_image_by_path`), jfk transcribed in `lang` off the device chain
def private asr_f16_by_path(t : T?; tag : string; fam : TowerFamily; img, lang : string; mint : block<() : bool>; load : block<() : AsrModel>;
                            f16_of : block<(m : AsrModel) : bool>) {
    var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
    if (empty(samples)) {
        t |> skip("jfk.wav not present")
        return
    }
    let dev = serving_tower_dev(fam)
    var text = ""
    let served = f16_image_by_path(t, tag, fam, img, mint) {
        var inscope m <- invoke(load)
        t |> success(invoke(f16_of, m), "{tag}: the by-path load maps the {dev} flavor's f16 image")
        let e0 = gpu_tower_encodes(fam)
        var inscope s <- create_session(m, lang)
        transcribe(m, s, samples) $(seg) {
            text += seg.text
        }
        t |> success(gpu_tower_encodes(fam) > e0, "{tag}: the encoder rows came off the {dev} device chain")
        cpu_home_unrouted(t, tag, fam) {
            var inscope so <- create_session(m, lang)
            transcribe(m, so, samples) $ [unused_argument(seg)] (seg) {}
        }
    }
    delete samples
    return if (!served)
    jfk_words_floor(t, "{tag} by path", text)
}

//! whisper tiny's f16-encoder image (`whisper-f16-q8`), minted by a `set_asr_tower_fp32` load, through `load_asr_model` by path
[test(description = "`load_asr_model` on whisper tiny's f16-encoder .dlim path maps the GPU home's f16 image, runs the encoder on the device chain, and transcribes jfk above the word floor")]
def test_whisper_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("whisper tiny f16 image: the facade loads the discrete home's f16-encoder .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "whisper") || !arm_on(t, "whisper") || !image_rail_on(t) || !jit_only(t))
        let path = path_join(whisper_dir(), "ggml-tiny.bin")
        return if (!model_available(t, path) || !f16_home_up(t, TowerFamily.whisper))
        let dev = serving_tower_dev(TowerFamily.whisper)
        let img = image_path_for(path, tower_dev_tag("whisper-f16-q8", dev))
        asr_f16_by_path(t, "whisper tiny f16 image", TowerFamily.whisper, img, "", $ {
            set_asr_fp32(false)   // a leaked whole-model pin would put the decoder on f32 too
            set_asr_tower_fp32(true)
            var inscope minted <- load_asr_model(path)
            set_asr_tower_fp32(false)
            return minted.whisper.enc.gemm_f16 && minted.whisper.dq8 && minted.whisper.enc.dev_backend == dev
        }, $ {
            return <- load_asr_model(img)
        }) $(m) {
            return m.whisper.enc.gemm_f16 && m.whisper.dq8 && m.whisper.enc.dev_backend == dev
        }
    }
}

//! the whisper round trip's CPU images, every flavor of lane, loaded with every GPU tower and decoder off (`#tower-dev-block`)
def private whisper_cpu_roundtrip(t : T?; path : string; samples : array<float>) {
    own_load("writes a `.dlim` image beside the file: each lane's, and a mint it refuses")
    with_cpu_home_() {
        let img = image_path_for(path, "whisper-f32")
        remove(img)
        // off-rail truth: both cached loads are image-backed, so they cannot check each other
        let g = whisper_transcribe_text(path, samples, cached = false)
        let a = whisper_transcribe_text(path, samples)
        t |> success(a.mapped, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        let b = whisper_transcribe_text(path, samples)
        t |> success(b.mapped, "warm load is image-backed")
        // every served model is image-backed now; the control differs by SINK, not by form —
        // it is minted into memory and never touches the canonical .dlim
        to_log(LOG_INFO, "whisper image-roundtrip jfk eyeball: '{g.text}'\n")
        t |> success(g.mapped && !empty(g.text), "non-empty transcript from the in-memory mint")
        t |> success(g.text == a.text, "in-memory mint vs cold-built image transcript")
        t |> success(g.text == b.text, "in-memory mint vs mapped image transcript")
        // streamed == eager, plane for plane: the cold mint above STREAMED the big planes from
        // the source mapping; the staged read materializes them. Same bytes or the stream lied.
        var inscope stg <- stage_whisper_model(path)
        var inscope w32 <- load_whisper_model(path)
        t |> equal(count_mismatch(stg.dblob, w32.dblob), 0l, "streamed dblob element-exact vs staged")
        t |> equal(count_mismatch(stg.enc.fblob, w32.enc.fblob), 0l, "streamed enc.fblob element-exact vs staged")
        t |> equal(count_mismatch(stg.filters, w32.filters), 0l, "filters element-exact")
        // and the q8 flavor — quantize+repack per streamed job must match the eager whole-blob pass
        let img8 = image_path_for(path, "whisper-q8")
        remove(img8)
        var inscope stg8 <- stage_whisper_model(path, true)
        var inscope w8 <- load_whisper_model(path, true)
        t |> success(w8.image_map != null, "q8 cold load serves the image it streamed")
        t |> equal(count_mismatch(stg8.dqblob, w8.dqblob), 0l, "streamed dqblob element-exact vs staged")
        t |> equal(count_mismatch(stg8.dqscales, w8.dqscales), 0l, "streamed dqscales element-exact vs staged")
        t |> equal(count_mismatch(stg8.enc.qblob, w8.enc.qblob), 0l, "streamed enc.qblob element-exact vs staged")
        t |> equal(count_mismatch(stg8.enc.qscales, w8.enc.qscales), 0l, "streamed enc.qscales element-exact vs staged")
        t |> equal(count_mismatch(stg8.dblob, w8.dblob), 0l, "q8 flavor's fp32 dblob element-exact too")
        // and the MIXED flavor (f32 enc / q8 dec — the GPU-tower serving mode): the decoder
        // q-planes match the eager pass, the encoder stays unquantized, and the facade's
        // .dlim route reads the tag back
        let imgm = image_path_for(path, "whisper-f32-q8")
        remove(imgm)
        var inscope stgm <- stage_whisper_model(path, false, true)
        var inscope wm <- load_whisper_model(path, false, true)
        t |> success(wm.image_map != null, "mixed cold load serves the image it streamed")
        t |> success(!wm.enc.q8 && wm.dq8, "mixed flavor: f32 encoder, q8 decoder")
        t |> equal(count_mismatch(stgm.dqblob, wm.dqblob), 0l, "mixed streamed dqblob element-exact vs staged")
        t |> equal(count_mismatch(stgm.dqscales, wm.dqscales), 0l, "mixed streamed dqscales element-exact vs staged")
        t |> equal(count_mismatch(stgm.dblob, wm.dblob), 0l, "mixed streamed dblob element-exact vs staged")
        t |> equal(count_mismatch(stgm.enc.fblob, wm.enc.fblob), 0l, "mixed enc.fblob element-exact (full f32 layout)")
        with_cpu_home_() {   // the mixed lane's CPU image, asked on the home it serves
            var inscope am <- load_asr_model(imgm)
            t |> success(am.kind == AsrKind.whisper, "facade routes the mixed tag")
            t |> success(!am.whisper.enc.q8 && am.whisper.dq8, "facade .dlim route lands the mixed halves")
        }
        // the REJECTED half pair: enc-q8/dec-f32 stages but has no serving mode - the mint panics
        var inscope stgb <- stage_whisper_model(path, true, false)
        var inscope wb = WhisperModel()
        var tag_tripped = false
        try {
            mint_whisper_model(stgb, wb, true, false)
        } recover {
            tag_tripped = true
        }
        t |> success(tag_tripped, "enc-q8/dec-f32 mint panics (not a served combination)")
    }
}

//! whisper tiny's exact-encoder Metal image saved to scratch, then opened with the half tensor GEMM read as not compiled:
//! the open fails naming it before any encode; the same image opens with it compiled (the control)
def private whisper_half_dlim_open(t : T?) {
    own_load("asserts on the load itself - the open of a saved halfword image: its refusal and its control")
    static_if (typeinfo builtin_module_exists(das_metal)) {   // the half tensor GEMM seat is the Metal tower's
        let path = path_join(whisper_dir(), "ggml-tiny.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        let dlim = path_join(test_temp_dir(), "whisper_tiny_exact_metal.dlim")
        with_image_destination(dlim) {
            var inscope minted <- load_whisper_model(path, false, true)
            t |> equal(minted.enc.dev_backend, TowerDev.metal, "the exact encoder's mint is the Metal image")
        }
        let was = set_metal_tower_hmm_off_(true)
        var why = ""
        with_put_back($ {
            set_metal_tower_hmm_off_(was)
        }) {
            why = panic_text() $ {
                var inscope opened <- load_whisper_model(dlim, false, true)
            }
        }
        t |> success(find(why, "cannot load on the Metal home asked") >= 0 && find(why, "half tensor GEMM") >= 0,
            "the halfword image's open refuses by name, ahead of the first encode: '{why}'")
        var inscope opened <- load_whisper_model(dlim, false, true)
        t |> equal(opened.enc.dev_backend, TowerDev.metal, "with the half tensor GEMM compiled the same image opens on the Metal home (the control)")
        remove(dlim)
    }
}

//! a whisper model minted in memory on the GPU-tower serving lanes - the encoder on `enc_q8`, the q8 decoder - in the flavor `dev`
//! (`#tower-dev-block`)
def private whisper_lane_model(path : string; enc_q8 : bool; dev : TowerDev) : WhisperModel {
    own_load("asserts on the load itself - the image flavor it lands on: the in-memory mint of the flavor `dev`")
    var inscope stg <- tower_dev_staged(dev) $ { return <- stage_whisper_model(path, enc_q8, true) }
    var w = WhisperModel()
    mint_whisper_model(stg, w, enc_q8, true, dev)
    return <- w
}

//! `whisper_lane_model`'s jfk transcript
def private whisper_lane_text(path : string; samples : array<float>; enc_q8 : bool; dev : TowerDev) : string {
    var inscope w <- whisper_lane_model(path, enc_q8, dev)
    return wdec_transcribe(w, samples)
}

// The whisper-class tower blocks on the GPU (arm `mtower`): the lane whole on each side - the CPU image on the CPU, the
// Metal-flavored image on the device, encoder and decoder - transcript equality on the corpus clip + geometry-derived counter
// deltas, the CPU-home leg on the CPU image. The exact encoder's Metal image is its f16 one, the CPU image's the f32 planes.
// Numeric bars live in the kernels suite; the transcript is the backend-portable oracle (battery: stated claims).
[test(description = "Whisper tiny's exact (f16) and q8 encoders on the Metal tower transcribe jfk identically to the CPU with block, row and conv counter deltas from the geometry, a zeroed layer changing the text, and knob-off and re-arm legs holding; with the half tensor GEMM read as not compiled an exact-lane flavor pick and the open of the exact encoder's saved Metal image each fail naming it, where the pick takes the Metal flavor and the image opens with it (the controls). The q8 Metal image holds the stem's first conv once, in its padded piece, its f32 plane none; a mint whose bake leaves the piece out is refused at its open naming the piece")]
def test_whisper_metal_tower(tst : T?) {
    own_load("holds several models loaded at once: the CPU and Metal flavors side by side")
    tst |> run("the exact lane without the half tensor GEMM: the Metal flavor pick fails by name, never the CPU image") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            t |> equal(canary_dev_flavor(false), TowerDev.metal, "with the half tensor GEMM compiled the exact lane picks the Metal flavor (the control)")
            let was = set_metal_tower_hmm_off_(true)
            var why = ""
            with_put_back($ {
                set_metal_tower_hmm_off_(was)
            }) {
                why = panic_text() $ {
                    let lost = canary_dev_flavor(false)
                    to_log(LOG_INFO, "the pick answered {lost}\n")
                }
            }
            t |> success(find(why, "canary cannot load on the Metal home asked") >= 0 && find(why, "half tensor GEMM") >= 0
                && find(why, "never maps the CPU image") >= 0,
                "without it the pick refuses by name: '{why}'")
            whisper_half_dlim_open(t)
        } else {
            t |> skip("no das_metal on this build")
        }
    }
    tst |> run("the stem's first conv lives once, in the Metal image's piece: an image without the piece is refused at its open") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let path = path_join(whisper_dir(), "ggml-tiny.bin")
            return if (!jit_model_available(t, path))
            var inscope w <- whisper_lane_model(path, true, TowerDev.metal)
            let k1 = round_up(3l * w.enc.n_mel, 32l)
            t |> equal(w.enc.conv1_w_off, -1l, "the Metal image's f32 plane holds no first conv")
            t |> equal(tower_dev_find(w.enc.devplan, AUDIO_CONV1_PIECE).bytes, w.enc.d_model * k1 * 4l, "its piece holds the conv padded to the 32 lattice")
            t |> equal(audio_conv1_refusal(w.enc), "", "the whole image opens (the control)")
            let was = set_metal_conv1_piece_fault_(true)
            var why = ""
            with_put_back($ {
                set_metal_conv1_piece_fault_(was)
            }) {
                why = panic_text() $ {
                    var inscope lost <- whisper_lane_model(path, true, TowerDev.metal)
                    to_log(LOG_INFO, "the pieceless image opened, conv1_w_off {lost.enc.conv1_w_off}\n")
                }
            }
            t |> success(find(why, "'{AUDIO_CONV1_PIECE}' alone") >= 0 && find(why, "malformed image") >= 0,
                "the image the bake left the piece out of is refused at its open: '{why}'")
        } else {
            t |> skip("no das_metal on this build")
        }
    }
    tst |> run("whisper tiny exact encoder: the Metal tower blocks on the f16 image - transcript + counters + the CPU home") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "whisper") || !arm_on(t, "mtower")) return
            let path = path_join(whisper_dir(), "ggml-tiny.bin")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            let s0 = metal_tower_stats()
            let cpu = whisper_lane_text(path, samples, false, TowerDev.none)
            let s1 = metal_tower_stats()
            t |> equal(s1.encodes, s0.encodes, "the CPU-home leg never dispatches")
            t |> equal(s1.declines - s0.declines, 1l, "the CPU-home leg records the flavor decline")
            var inscope wg <- whisper_lane_model(path, false, TowerDev.metal)
            t |> success(wg.enc.gemm_f16 && wg.enc.dev_backend == TowerDev.metal, "the exact encoder's Metal image is its f16 one")
            let h0 = metal_tower_f16_encodes()
            let gpu = wdec_transcribe(wg, samples)
            let s2 = metal_tower_stats()
            let chunks = s2.encodes - s1.encodes
            t |> equal(metal_tower_f16_encodes() - h0, chunks, "every exact-lane encode rode the halfword plane")
            t |> equal(chunks, 1l, "jfk is one 30s chunk")
            t |> equal(s2.blocks - s1.blocks, 4l * chunks, "blocks delta = n_layer x chunks (tiny = 4)")
            t |> equal(s2.rows - s1.rows, 1500l * chunks, "rows delta = n_ctx x chunks")
            t |> equal(s2.convs - s1.convs, chunks, "tiny's 3 x 80 conv columns pad to 256: the conv front served on the device")
            to_log(LOG_INFO, "whisper tiny mtower CPU eyeball: '{cpu}'\n")
            to_log(LOG_INFO, "whisper tiny mtower GPU eyeball: '{gpu}'\n")
            t |> success(!empty(gpu), "non-empty transcript")
            t |> success(cpu == gpu, "transcript-exact CPU vs GPU")
            // the f16 image's halfword plane is the GEMMs' only weight plane: one layer of it zeroed changes the transcript
            var inscope wpz = WhisperModel()
            var inscope stgz <- tower_dev_staged(TowerDev.metal) $ { return <- stage_whisper_model(path, false, true) }
            t |> success(stgz.e.enc.gemm_f16 && long_length(stgz.enc.wblob) > 0l, "the Metal staging laid the exact encoder's GEMMs as halfwords")
            let zbase = stgz.e.enc.qlayers_off + 2l * stgz.e.enc.qlayer_stride
            for (i in range64(stgz.e.enc.qlayer_stride)) {
                stgz.enc.wblob[zbase + i] = uint16(0)
            }
            mint_whisper_model(stgz, wpz, false, true, TowerDev.metal)
            let z_text = wdec_transcribe(wpz, samples)
            t |> success(z_text != cpu, "a zeroed halfword layer CHANGES the GPU transcript (the halfword plane is read)")
            // the q8 SERVING DEFAULT serves on the tower: its block GEMMs read the q8 planes as a device blob
            var inscope w8 <- whisper_lane_model(path, true, TowerDev.none)
            var inscope w8d <- whisper_lane_model(path, true, TowerDev.metal)
            t |> success(w8.enc.q8 && w8d.enc.q8, "the q8 flavor is on the q8 rail")
            let q8_cpu = cpu_flavor_value() $ { return wdec_transcribe(w8, samples) }
            let sq0 = metal_tower_stats()
            let tq0 = metal_tower_f16_encodes()
            let dq0 = metal_tower_declines()?["quant_mode"] ?? 0l
            let q8_gpu = wdec_transcribe(w8d, samples)
            let sq1 = metal_tower_stats()
            to_log(LOG_INFO, "whisper tiny q8 mtower CPU eyeball: '{q8_cpu}'\n")
            to_log(LOG_INFO, "whisper tiny q8 mtower GPU eyeball: '{q8_gpu}'\n")
            t |> equal(sq1.encodes - sq0.encodes, 1l, "q8: one GPU chunk")
            t |> equal(sq1.blocks - sq0.blocks, 4l, "q8: blocks delta = n_layer (tiny = 4)")
            t |> equal((metal_tower_declines()?["quant_mode"] ?? 0l) - dq0, 0l, "q8: no quant_mode decline")
            t |> equal(metal_tower_f16_encodes(), tq0, "q8: the halfword plane stays out of it")
            t |> success(!empty(q8_gpu) && q8_gpu == q8_cpu, "q8: transcript-exact CPU vs GPU")
            // the control: a q8 tower with one layer's GEMM planes zeroed, through the device chain, reads another text
            var inscope wz8 = WhisperModel()
            var inscope stgz8 <- tower_dev_staged(TowerDev.metal) $ { return <- stage_whisper_model(path, true, true) }
            let zq = stgz8.e.enc.qlayers_off + 2l * stgz8.e.enc.qlayer_stride
            for (i in range64(stgz8.e.enc.qlayer_stride)) {
                stgz8.enc.qblob[zq + i] = int8(0)
            }
            mint_whisper_model(stgz8, wz8, true, true, TowerDev.metal)
            let sz0 = metal_tower_stats()
            let zq_text = wdec_transcribe(wz8, samples)
            t |> equal(metal_tower_stats().encodes - sz0.encodes, 1l, "q8 control: the zeroed tower served on the device")
            t |> success(zq_text != q8_gpu, "q8 control: a zeroed layer CHANGES the GPU transcript (the q8 blob is read)")
            // re-arm after the shutdown seats: the registry PSOs and the tower's own objects
            // release, and the next encode brings everything back up
            metal_tower_shutdown()
            metal_prefill_shutdown()
            metal_decode_shutdown()
            metal_wdec_shutdown()
            let sr0 = metal_tower_stats()
            let rearm = whisper_lane_text(path, samples, false, TowerDev.metal)
            t |> equal(metal_tower_stats().encodes - sr0.encodes, 1l, "post-shutdown encode re-arms and serves")
            t |> success(rearm == cpu, "post-shutdown transcript unchanged")
            delete samples
        }
    }
}

def private wdec_transcribe(w : WhisperModel; samples : array<float>) : string {
    var text = ""
    with_dasllama_jobque() {
        var s <- create_session(w)
        transcribe(w, s, samples) $(seg) {
            text += seg.text
        }
        delete s
    }
    return text
}

// The whisper ASR-decoder driver (arm `mtower`, decoder half): the q8 serving default's Metal-flavored bake of tiny, its
// cross-KV and every decode step on the device, transcript-exact against the CPU chain on the CPU image, window/step counter
// deltas, the flavor/quant_mode decline classes, required-mode contract, and the shutdown re-arm.
[test(description = "Whisper tiny q8's Metal decoder, its narrow step on the device, transcribes jfk identically to the CPU chain, counts its windows and steps, declines the CPU image and the f32 decoder by reason, and panics on the f32 decoder under required")]
def test_whisper_metal_cross_kv(tst : T?) {
    own_load("holds several models loaded at once: the CPU image and the Metal bake")
    tst |> run("whisper tiny q8: GPU cross-KV - transcript + counters + the CPU home + declines") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "whisper") || !arm_on(t, "mtower")) return
            let path = path_join(whisper_dir(), "ggml-tiny.bin")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            let mode0 = get_metal_mode()
            var inscope w8 <- whisper_lane_model(path, true, TowerDev.none)
            var inscope w8d <- whisper_lane_model(path, true, TowerDev.metal)
            t |> success(length(w8d.dqblob) == 0, "the Metal bake drops the dq planes: tiny's step is the device's")
            {
                var inscope dsd <- make_decoder_state(w8d)
                var inscope dsn <- make_decoder_state(w8)
                t |> success(empty(dsd.kcache) && empty(dsd.kx) && empty(dsd.h) && empty(dsd.xqi), "the device step's decoder state carries no CPU chain buffers")
                t |> success(!empty(dsn.kcache) && !empty(dsn.kx), "the CPU image's carries them")
                t |> success(length(dsd.logits) == length(dsn.logits) && length(dsd.win.data) == length(dsn.win.data), "the window driver's scratch on every flavor")
            }
            // GPU leg: the device-step image's cross-KV AND decode steps land on the driver
            let s0 = metal_wdec_stats()
            let gpu_text = wdec_transcribe(w8d, samples)
            let s1 = metal_wdec_stats()
            t |> equal(s1.windows - s0.windows, 1l, "jfk is one cross-KV window")
            t |> success(s1.steps - s0.steps >= 20l, "the decode batches served on the GPU")
            t |> success(s1.tokens - s0.tokens >= s1.steps - s0.steps, "token rows cover the steps")
            // CPU-home leg on the CPU image: the flavor decline counted, the CPU chain serves, transcript identical
            let cpu_text = wdec_transcribe(w8, samples)
            let s2 = metal_wdec_stats()
            t |> equal(s2.windows, s1.windows, "the CPU image never serves on the device")
            t |> equal(s2.steps, s1.steps, "the CPU image never steps on the device")
            t |> equal(s2.declines - s1.declines, 1l, "the CPU image records the flavor decline")
            t |> success(key_exists(metal_wdec_declines(), "flavor"), "the decline reason is flavor")
            to_log(LOG_INFO, "whisper tiny cross-kv CPU eyeball: '{cpu_text}'\n")
            to_log(LOG_INFO, "whisper tiny cross-kv GPU eyeball: '{gpu_text}'\n")
            t |> success(!empty(gpu_text), "non-empty transcript")
            t |> success(cpu_text == gpu_text, "transcript-exact CPU vs GPU cross-KV")
            // the f32 ORACLE RAIL declines (quant_mode) — the driver is q8-native
            var inscope wf = WhisperModel()
            var inscope stgf <- stage_whisper_model(path)
            mint_whisper_model(stgf, wf)
            let sf0 = metal_wdec_stats()
            let f32_text = wdec_transcribe(wf, samples)
            let sf1 = metal_wdec_stats()
            t |> equal(sf1.windows, sf0.windows, "f32 decoder never serves")
            t |> success(sf1.declines - sf0.declines >= 1l, "f32 decoder records a decline")
            t |> success(key_exists(metal_wdec_declines(), "quant_mode"), "the decline reason is quant_mode")
            t |> success(!empty(f32_text), "f32 oracle rail still transcribes (CPU serves)")
            // required-mode contract: the capability decline panics
            set_metal_mode(MetalMode.required)
            var tripped = false
            try {
                with_dasllama_jobque() {
                    var s9 <- create_session(wf)
                    transcribe(wf, s9, samples) $(seg) {
                        pass
                    }
                    delete s9
                }
            } recover {
                tripped = true
            }
            t |> success(tripped, "required mode: the f32-decoder decline panics")
            set_metal_mode(mode0)
            // re-arm after the shutdown seat: the weight blob re-uploads on the next window
            metal_wdec_shutdown()
            let sr0 = metal_wdec_stats()
            let rearm_text = wdec_transcribe(w8d, samples)
            t |> equal(metal_wdec_stats().windows - sr0.windows, 1l, "post-shutdown window re-arms and serves")
            t |> success(metal_wdec_stats().steps - sr0.steps >= 20l, "post-shutdown decode re-arms too")
            to_log(LOG_INFO, "whisper tiny cross-kv rearm eyeball: '{rearm_text}'\n")
            t |> success(rearm_text == gpu_text, "post-shutdown transcript unchanged")
            // the grouped-arm carrier: on an Apple box with a fresh manifest the natural backend
            // is grp-mr, so the un-repack's GROUPED arm ran above (negative-controlled: it can go
            // dead silently when this reads 1)
            t |> success(active_q8_layout_mr() > 1l, "grp-mr backend active - the grouped blob arm was exercised")
            delete samples
        } else {
            feint("das_metal is not built on this platform; the wdec gates need it\n")
        }
    }
}

//! a parakeet model on the exact lane (`q8` off) or the q8 one behind the ASR facade, minted in memory in the flavor `dev` (`#tower-dev-block`)
def private pk_asr_model(path : string; dev : TowerDev; q8 : bool = false) : AsrModel {
    own_load("asserts on the load itself - the image flavor it lands on: the in-memory mint of the flavor `dev`")
    var inscope stg <- tower_dev_staged(dev) $ { return <- stage_parakeet_model(path, q8) }
    var m = AsrModel(kind = AsrKind.parakeet)
    mint_parakeet_model(stg, m.pk, q8, dev)
    return <- m
}

[test(description = "Parakeet's exact-lane FastConformer encode on Metal tracks the CPU f32 rail under 5e-2 rel-l2 on every attention and halfword form (a x3 mel poison breaks the bar), with jfk token ids identical to the CPU's and counters matching n_layer")]
def test_parakeet_tower_metal(tst : T?) {
    tst |> run("parakeet tower: the Metal FastConformer block loop matches the CPU f32 rail on jfk") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "parakeet") || !arm_on(t, "mtower")) return
            let path = path_join(whisper_dir(), "ggml-parakeet-tdt-0.6b-v3-f32.bin")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            var cpu_toks, gpu_toks : array<int>
            var cpu_text = ""
            var gpu_text = ""
            var nlayer = 0l
            var enc_delta = 0l
            var blk_delta = 0l
            var off_encodes = 0l
            var off_declines = 0l
            var enc_rel_l2 = 0.0
            var poison_rel_l2 = 0.0
            var rows_gpu = 0l
            var twin_delta = 0l
            var twin_rel_l2 = 0.0
            var exact_flavor = TowerDev.none
            var front_delta = 0l
            var dev_delta = 0l
            var dev_off_delta = 0l
            var dev_rel_l2 = 0.0
            var dev_off_rel_l2 = 0.0
            var dev_text = ""
            with_dasllama_jobque_() {
                var inscope m <- pk_asr_model(path, TowerDev.none)
                var inscope md <- pk_asr_model(path, TowerDev.metal)
                t |> success(!m.pk.q8 && !md.pk.q8, "model is on the exact lane")
                t |> success(!m.pk.gemm_f16 && md.pk.gemm_f16, "the CPU image's GEMMs are the file's f32, the Metal image's its halfwords")
                nlayer = m.pk.n_layer
                // every lever a leg below depends on, set here and put back at the cell's end
                let crowns_prev = get_metal_tensor_crowns()
                let dev_prev = set_metal_fc_attn_dev(true)
                let d0 = metal_tower_stats()
                var inscope s <- create_session(m, "en")
                transcribe(m, s, samples) $(seg) {
                    cpu_toks |> push_from(seg.tokens)
                    cpu_text += seg.text
                }
                let d1 = metal_tower_stats()
                off_encodes = d1.encodes - d0.encodes
                off_declines = d1.declines - d0.declines
                let s0 = metal_tower_stats()
                var inscope s2 <- create_session(md, "en")
                transcribe(md, s2, samples) $(seg) {
                    gpu_toks |> push_from(seg.tokens)
                    gpu_text += seg.text
                }
                let s1 = metal_tower_stats()
                enc_delta = s1.encodes - s0.encodes
                blk_delta = s1.blocks - s0.blocks
                front_delta = s1.convs - s0.convs
                var inscope stc = ParakeetState()
                var inscope stg2 = ParakeetState()
                with_cpu_home_() {
                    parakeet_log_mel(samples, m.pk, stc)
                    parakeet_encode(m.pk, stc)
                }
                parakeet_log_mel(samples, md.pk, stg2)
                let e0 = metal_tower_stats().encodes
                parakeet_encode(md.pk, stg2)
                rows_gpu = metal_tower_stats().encodes - e0
                enc_rel_l2 = rel_l2(stg2.x, stc.x)
                // the control: the same clip with its mel scaled x3 through the GPU chain must red the bar
                for (i in range(length(stg2.mel.data))) {
                    stg2.mel.data[i] *= 3.0
                }
                parakeet_encode(md.pk, stg2)
                poison_rel_l2 = rel_l2(stg2.x, stc.x)
                // a pinned tensor crown puts the halfwords on the half tensor GEMM; no Metal image carries an f32 GEMM plane
                set_metal_tensor_crowns("mulmm_q8")
                metal_prefill_shutdown()
                var inscope mdt <- pk_asr_model(path, TowerDev.metal)
                parakeet_log_mel(samples, mdt.pk, stg2)
                let tw0 = metal_tower_f16_encodes()
                parakeet_encode(mdt.pk, stg2)
                twin_delta = metal_tower_f16_encodes() - tw0
                twin_rel_l2 = rel_l2(stg2.x, stc.x)
                exact_flavor = parakeet_dev_flavor(false)
                // the all-heads attention under the device pair's crown, then its lever off: the per-head loop serves
                set_metal_tensor_crowns("mulmm_q8,attn_dev")
                metal_prefill_shutdown()
                let dv0 = metal_tower_fc_dev_encodes()
                parakeet_encode(mdt.pk, stg2)
                dev_delta = metal_tower_fc_dev_encodes() - dv0
                dev_rel_l2 = rel_l2(stg2.x, stc.x)
                var inscope s3 <- create_session(mdt, "en")
                transcribe(mdt, s3, samples) $(seg) {
                    dev_text += seg.text
                }
                set_metal_fc_attn_dev(false)
                let dv1 = metal_tower_fc_dev_encodes()
                parakeet_encode(mdt.pk, stg2)
                dev_off_delta = metal_tower_fc_dev_encodes() - dv1
                dev_off_rel_l2 = rel_l2(stg2.x, stc.x)
                set_metal_fc_attn_dev(dev_prev)
                set_metal_tensor_crowns(crowns_prev)
                metal_prefill_shutdown()
            }
            t |> equal(dev_delta, 1l, "under the device pair's crown the attention ran over every head at once")
            t |> success(dev_rel_l2 < 5.0e-2, "the all-heads attention tracks the CPU rail (rel-l2 {dev_rel_l2})")
            t |> equal(dev_text, cpu_text, "the all-heads attention's transcript is the CPU's")
            t |> equal(dev_off_delta, 0l, "all-heads lever off: the route never engaged")
            t |> success(dev_off_rel_l2 < 5.0e-2, "all-heads lever off: the per-head loop tracks the CPU rail (rel-l2 {dev_off_rel_l2})")
            t |> success(dev_rel_l2 != dev_off_rel_l2, "the two attention forms round apart - the lever switched the route")
            to_log(LOG_INFO, "parakeet mtower encode rel-l2 by attention form: all heads {dev_rel_l2}, per head {dev_off_rel_l2}\n")
            t |> equal(front_delta, enc_delta, "every GPU encode ran the subsample front on the device ({front_delta} of {enc_delta})")
            t |> equal(twin_delta, 1l, "under a tensor crown the encode rode the halfword plane")
            t |> success(twin_rel_l2 < 5.0e-2, "the halfword plane tracks the CPU rail (rel-l2 {twin_rel_l2})")
            t |> equal(exact_flavor, TowerDev.metal, "the exact lane takes the Metal flavor: the halfwords ride the half tensor GEMM")
            to_log(LOG_INFO, "parakeet mtower encode rel-l2 on the halfword plane under the crown: {twin_rel_l2}\n")
            reset_parakeet_q8()
            t |> success(parakeet_serves_q8(), "the un-pinned lane is the policy's: q8 on every home")
            t |> equal(off_encodes, 0l, "the tower-off leg never dispatched")
            t |> success(off_declines >= 1l, "the CPU-home leg recorded its flavor decline ({off_declines})")
            t |> equal(rows_gpu, 1l, "the rows compare's GPU encode dispatched")
            t |> success(enc_delta >= 1l, "GPU leg dispatched ({enc_delta} encodes)")
            t |> equal(blk_delta, nlayer * enc_delta, "blocks delta = n_layer x encodes")
            // the canary cell's bar (f32 GEMMs both sides; the device GEMM tiles re-order accumulation), logged either way
            t |> success(enc_rel_l2 < 5.0e-2, "GPU encode tracks the CPU rail element-level (rel-l2 {enc_rel_l2})")
            t |> success(poison_rel_l2 >= 5.0e-2, "a poisoned GPU element reds the bar (rel-l2 {poison_rel_l2})")
            to_log(LOG_INFO, "parakeet mtower encode rel-l2: {enc_rel_l2}\n")
            to_log(LOG_INFO, "parakeet mtower CPU eyeball: {cpu_text}\n")
            to_log(LOG_INFO, "parakeet mtower GPU eyeball: {gpu_text}\n")
            t |> success(!empty(gpu_text), "non-empty transcript")
            // a legitimate near-tie flip means converting this cell to forced-feed, not loosening the compare
            t |> equal(length(gpu_toks), length(cpu_toks), "token count CPU vs GPU")
            for (a, b in cpu_toks, gpu_toks) {
                t |> equal(a, b, "token CPU vs GPU")
            }
            t |> equal(cpu_text, gpu_text, "transcript equality CPU vs GPU")
            delete samples
        } else {
            t |> skip("no Metal build - the parakeet FastConformer driver has no device to serve")
        }
    }
}

//! the q8 parakeet's Metal image serves off its q8 slab to the CPU q8 text; under required the CPU image fails on the Metal home
[test(description = "Parakeet's q8 lane on the Metal chain reads its q8 slab and emits the CPU q8 chain's jfk token ids exactly, while under required mode the CPU image's flavor decline panics")]
def test_parakeet_tower_q8_metal(tst : T?) {
    tst |> run("parakeet tower: the q8 lane serves on the Metal chain off its q8 slab, and the seat's required-mode contract") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!family_on(t, "parakeet") || !arm_on(t, "mtower")) return
            let path = path_join(whisper_dir(), "ggml-parakeet-tdt-0.6b-v3-f32.bin")
            return if (!image_rail_on(t) || !jit_model_available(t, path))
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            var cpu_text = ""
            var gpu_text = ""
            var inscope cpu_toks, gpu_toks : array<int>
            var enc_delta = 0l
            var off_delta = 0l
            var quant_delta = 0l
            var f16_delta = 0l
            with_dasllama_jobque_() {
                var inscope mc <- pk_asr_model(path, TowerDev.none, true)
                var inscope md <- pk_asr_model(path, TowerDev.metal, true)
                t |> success(mc.pk.q8 && md.pk.q8 && md.pk.dev_backend == TowerDev.metal, "the q8 lane's CPU image and its Metal image")
                with_cpu_home_() {
                    let c0 = metal_tower_stats()
                    var inscope sc <- create_session(mc, "en")
                    transcribe(mc, sc, samples) $(seg) {
                        cpu_toks |> push_from(seg.tokens)
                        cpu_text += seg.text
                    }
                    off_delta = metal_tower_stats().encodes - c0.encodes
                }
                let s0 = metal_tower_stats()
                let q0 = metal_tower_declines()?["quant_mode"] ?? 0l
                let f0 = metal_tower_f16_encodes()
                var inscope sd <- create_session(md, "en")
                transcribe(md, sd, samples) $(seg) {
                    gpu_toks |> push_from(seg.tokens)
                    gpu_text += seg.text
                }
                enc_delta = metal_tower_stats().encodes - s0.encodes
                quant_delta = (metal_tower_declines()?["quant_mode"] ?? 0l) - q0
                f16_delta = metal_tower_f16_encodes() - f0
            }
            to_log(LOG_INFO, "parakeet mtower q8 CPU eyeball: {cpu_text}\n")
            to_log(LOG_INFO, "parakeet mtower q8 GPU eyeball: {gpu_text}\n")
            t |> success(!empty(gpu_text), "transcript non-empty")
            t |> equal(gpu_text, cpu_text, "the q8 lane's Metal transcript is the CPU q8 chain's")
            t |> success(!empty(gpu_toks), "the Metal leg emitted token ids")
            t |> equal(count_mismatch(cpu_toks, gpu_toks), 0l, "the q8 lane's Metal token ids are the CPU q8 chain's, id for id ({length(gpu_toks)} against {length(cpu_toks)})")
            t |> success(enc_delta >= 1l, "the q8 lane encoded on the device ({enc_delta} encodes)")
            t |> equal(off_delta, 0l, "the CPU-home leg encoded nothing on the device (the route counter's control)")
            t |> equal(quant_delta, 0l, "the q8 lane declined nothing (`quant_mode`)")
            t |> equal(f16_delta, 0l, "the q8 lane read the q8 slab, not the halfword plane")
            let mode_was = get_metal_mode()
            set_metal_mode(MetalMode.required)
            var tripped = ""
            try {
                with_dasllama_jobque_() {
                    var inscope mc <- pk_asr_model(path, TowerDev.none, true)
                    var inscope s <- create_session(mc, "en")
                    transcribe(mc, s, samples)
                }
            } recover {
                tripped = this_context().last_exception |> rtrim
            }
            set_metal_mode(mode_was)
            t |> success(find(tripped, "metal mode `required`") >= 0 && find(tripped, "flavor") >= 0,
                "required mode: the CPU image declines `flavor` on the Metal home, and the decline panics ('{tripped}')")
            delete samples
        } else {
            t |> skip("no Metal build - the parakeet FastConformer driver has no device to serve")
        }
    }
}

def private parakeet_transcribe_text(path : string; samples : array<float>; cached : bool = true) : tuple<text : string; mapped : bool> {
    own_load("asserts on the load itself - the image flavor it lands on: whether an image backs it")
    var inscope m = AsrModel()
    if (cached) {
        m <- load_asr_model(path)   // nolint:PERF030 — fresh default-constructed target, single move
    } else {
        // the control: a staged read minted straight into memory, so it shares no bytes and no
        // file with the canonical image the other two arms load
        m.kind = AsrKind.parakeet
        let cached_lane_q8 = parakeet_serves_q8()   // the lane the cached loads take on this box
        let dev = parakeet_dev_flavor(cached_lane_q8)   //! the serving home's mint: a home serves its own image alone
        var inscope stg <- tower_dev_staged(dev) $ { return <- stage_parakeet_model(path, cached_lane_q8) }
        mint_parakeet_model(stg, m.pk, cached_lane_q8, dev)
    }
    var text = ""
    with_dasllama_jobque() {
        var s <- create_session(m, "en")
        text = transcribe(m, s, samples)
        delete s
    }
    let mapped = m.pk.image_map != null
    return (text = text, mapped = mapped)
}

[test(description = "Parakeet v3's cold-built and warm-mapped images on the policy lane transcribe jfk identically to an in-memory mint, and on a GPU home the exact and q8 lanes' flavored images carry the mint's device plan and bytes exactly")]
def test_parakeet_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: cold mint, warm map, GPU flavors")
    t |> run("parakeet v3: bin load vs mapped image, transcript-exact") @(t : T?) {
        if (!family_on(t, "parakeet") || !arm_on(t, "parakeet")) return
        let path = path_join(whisper_dir(), "ggml-parakeet-tdt-0.6b-v3-f32.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
        if (empty(samples)) {
            t |> skip("jfk.wav not present")
            return
        }
        reset_parakeet_q8()   // the cell reads the un-pinned policy's lane
        let policy_dev = parakeet_dev_flavor(parakeet_serves_q8())
        let lane = parakeet_image_tag(path, parakeet_serves_q8(), policy_dev)
        let img = image_path_for(path, tower_dev_tag(lane, policy_dev))
        remove(image_path_for(path, lane))
        remove(img)
        // off-rail truth: both cached loads are image-backed, so they cannot check each other
        let g = parakeet_transcribe_text(path, samples, cached = false)
        let a = parakeet_transcribe_text(path, samples)
        t |> success(a.mapped, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        let b = parakeet_transcribe_text(path, samples)
        t |> success(b.mapped, "warm load is image-backed")
        // every served model is image-backed now; the control differs by SINK, not by form —
        // it is minted into memory and never touches the canonical .dlim
        to_log(LOG_INFO, "parakeet image-roundtrip jfk eyeball: '{g.text}'\n")
        t |> success(g.mapped && !empty(g.text), "non-empty transcript from the in-memory mint")
        t |> success(g.text == a.text, "in-memory mint vs cold-built image transcript")
        t |> success(g.text == b.text, "in-memory mint vs mapped image transcript")
        delete samples
        gpu_lane_roundtrip(t, "parakeet exact lane", TowerFamily.parakeet, path, parakeet_image_tag(path, false, serving_tower_dev(TowerFamily.parakeet)),
                lane_flavored(TowerFamily.parakeet, false), $ => load_parakeet_model(path)) $(dev) {
            var inscope stg <- tower_dev_staged(dev) $ { return <- stage_parakeet_model(path) }
            var m = ParakeetModel()
            mint_parakeet_model(stg, m, false, dev)
            return <- m
        }
        gpu_lane_roundtrip(t, "parakeet q8 lane", TowerFamily.parakeet, path, "parakeet-q8", lane_flavored(TowerFamily.parakeet, true),
                $ => load_parakeet_model(path, true)) $(dev) {
            var inscope stg <- tower_dev_staged(dev) $ { return <- stage_parakeet_model(path, true) }
            var m = ParakeetModel()
            mint_parakeet_model(stg, m, true, dev)
            return <- m
        }
    }
}

[cold_path]
def private asr_text(m : AsrModel; samples : array<float>) : string {
    var inscope s <- create_session(m)
    return transcribe(m, s, samples)
}

//! the lane `tag`'s images on both flavors removed: the CPU image's and the serving tower's (`#tower-dev-block`)
def private ga_remove_lane_images(path, tag : string) {
    remove(image_path_for(path, tag))
    remove(image_path_for(path, tower_dev_tag(tag, serving_tower_dev(TowerFamily.gigaam))))
}

//! where the cold load served a GPU flavor, its device block against an in-memory mint of that flavor (`dev_block_same`)
def private ga_dev_block_leg(t : T?; tag, path : string; q8 : bool; img : string; cold, mapped : GigaamModel) {
    own_load("asserts on the load itself - the image flavor it lands on")
    return if (cold.dev_backend == TowerDev.none)
    var inscope stg <- tower_dev_staged(cold.dev_backend) $ { return <- stage_gigaam_model(path, q8) }
    var inscope fresh = GigaamModel()
    mint_gigaam_model(stg, fresh, q8, cold.dev_backend)
    dev_block_same(t, tag, cold.dev_backend, img, cold, mapped, fresh)
}

[test(description = "GigaAM v3's cold GGUF load bakes the image of the lane it serves, the .dlim routes back through `load_asr_model` with the same exec format and device block, and both transcribe ru_short identically to an in-memory mint")]
def test_gigaam_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: the lane image, mapped back")
    t |> run("gigaam v3: the GGUF's cold load bakes its image, the .dlim loads back through load_asr_model, transcript-exact") @(t : T?) {
        if (!family_on(t, "gigaam") || !arm_on(t, "gigaam")) return
        let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-f16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        let wav = asr_clip("ru_short.wav")
        if (!stat(wav).is_valid) {
            t |> skip("ru_short.wav not present")
            return
        }
        let samples <- load_audio_16k_mono(wav)
        with_dasllama_jobque_() {
            let q8 = gigaam_serves_q8()
            ga_remove_lane_images(path, gigaam_image_tag(q8))
            var inscope cold <- load_asr_model(path)
            var inscope truth = AsrModel(kind = AsrKind.gigaam)   //! an in-memory mint of the home the cold load serves
            var inscope stg <- tower_dev_staged(cold.ga.dev_backend) $ { return <- stage_gigaam_model(path, q8) }
            mint_gigaam_model(stg, truth.ga, q8, cold.ga.dev_backend)
            let want = asr_text(truth, samples)
            let img = image_path_for(path, tower_dev_tag(gigaam_image_tag(q8), cold.ga.dev_backend))
            t |> equal(cold.kind, AsrKind.gigaam, "the GGUF's architecture routes to gigaam")
            t |> equal(cold.ga.q8, q8, "the cold load takes the lane policy's form")
            t |> success(stat(img).is_valid, "the cold load baked the image of the flavor it serves")
            var inscope mapped <- load_asr_model(img)
            t |> equal(mapped.kind, AsrKind.gigaam, "the .dlim routes on its family tag")
            t |> equal(asr_exec_fmt(mapped), asr_exec_fmt(cold), "the mapped image serves the baked lane")
            ga_dev_block_leg(t, "gigaam", path, q8, img, cold.ga, mapped.ga)
            to_log(LOG_INFO, "gigaam image-roundtrip ru_short eyeball: '{want}'\n")
            t |> success(!empty(want), "the in-memory mint transcribes")
            t |> equal(asr_text(cold, samples), want, "the cold-built image's transcript")
            t |> equal(asr_text(mapped, samples), want, "the mapped image's transcript")
        }
    }
}

[test(description = "GigaAM v3 q4_k's cold load takes the k4 kq lane and bakes the gigaam-kq image, which maps back with the same repack layout and device block, and cold and mapped transcribe ru_short identically to an in-memory mint")]
def test_gigaam_kq_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: the kq lane image, mapped back")
    t |> run("gigaam v3 q4_k: the kq lane's cold load bakes the gigaam-kq image, the .dlim loads back through load_asr_model, transcript-exact") @(t : T?) {
        if (!family_on(t, "gigaam") || !arm_on(t, "gigaam")) return
        let path = path_join(models_dir(), "gigaam-v3-e2e-rnnt-q4_k.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        let wav = asr_clip("ru_short.wav")
        if (!stat(wav).is_valid) {
            t |> skip("ru_short.wav not present")
            return
        }
        let samples <- load_audio_16k_mono(wav)
        with_dasllama_jobque_() {
            ga_remove_lane_images(path, GIGAAM_KQ_TAG)
            reset_gigaam_q8()   // the cold load's lane is the carrier's: no family pin, no facade fp32 rail
            set_asr_fp32(false)
            set_asr_tower_fp32(false)
            var inscope cold <- load_asr_model(path)
            var inscope truth = AsrModel(kind = AsrKind.gigaam)   //! an in-memory mint of the home the cold load serves
            var inscope stg <- tower_dev_staged(cold.ga.dev_backend) $ { return <- stage_gigaam_model(path, false) }
            mint_gigaam_model(stg, truth.ga, false, cold.ga.dev_backend)
            t |> success(truth.ga.kq_lane, "the staged read takes the kq lane")
            let want = asr_text(truth, samples)
            let img = image_path_for(path, tower_dev_tag(GIGAAM_KQ_TAG, cold.ga.dev_backend))
            t |> success(cold.ga.kq_lane, "the cold load takes the kq lane")
            t |> equal(asr_exec_fmt(cold), "k4", "the lane names the carrier's one K-quant member")
            t |> success(stat(img).is_valid, "the cold load baked the kq image of the flavor it serves")
            var inscope mapped <- load_asr_model(img)
            t |> equal(mapped.kind, AsrKind.gigaam, "the .dlim routes on its family tag")
            t |> equal(asr_exec_fmt(mapped), "k4", "the mapped image serves the kq lane")
            t |> equal(mapped.ga.kq_repacked, cold.ga.kq_repacked, "the mapped planes carry the layout the mint repacked them to")
            ga_dev_block_leg(t, "gigaam kq", path, false, img, cold.ga, mapped.ga)
            let cold_text = asr_text(cold, samples)
            let mapped_text = asr_text(mapped, samples)
            to_log(LOG_INFO, "gigaam kq image-roundtrip ru_short: in memory '{want}', cold '{cold_text}', mapped '{mapped_text}'\n")
            t |> success(!empty(want), "the in-memory mint transcribes")
            t |> equal(cold_text, want, "the cold-built image's transcript")
            t |> equal(mapped_text, want, "the mapped image's transcript")
        }
    }
}

//! The in-memory mint, the cold-built image and the mapped image translate through one entry point (`nmt_translate`) on one
//! lane - the CPU chain, on the CPU home - so the three sides' logits are bit-identical and the lines
//! compare exactly.
[test(description = "On both the f32 and q8 lanes the bergamot ru-en tiny cold-built and mapped images translate three Russian lines on the CPU chain exactly as the in-memory mint does")]
def test_bergamot_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each lane's, mapped back")
    t |> run("bergamot ru-en tiny: the .bin's cold load bakes each lane's image, the .dlim loads back, translation-exact") @(t : T?) {
        if (!family_on(t, "bergamot") || !arm_on(t, "bergamot")) return
        let path = path_join(models_dir(), "bergamot/ru-en-tiny/model.ruen.intgemm.alphas.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        let lines <- ["Лечи меня, у меня мало здоровья!", "Где ближайшая аптека?", "Сегодня мы идём в горы."]   // nolint:STYLE039
        with_nmt_cpu_home() {
            with_dasllama_jobque_() {
                for (q8 in [false, true]) {
                    let img = image_path_for(path, nmt_image_tag(q8))
                    remove(img)
                    var inscope truth = NmtModel()
                    var inscope stg <- stage_nmt_model(path, q8)
                    mint_nmt_model(stg, truth)
                    var inscope want <- nmt_lines(truth, lines)
                    var inscope cold <- load_nmt_model(path, q8)
                    t |> success(stat(img).is_valid, "q8={q8}: the cold load baked the image")
                    t |> equal(cold.q8, q8, "q8={q8}: the cold load serves the asked lane")
                    var inscope mapped <- load_nmt_model(img, q8)
                    t |> equal(mapped.q8, q8, "q8={q8}: the mapped image serves the baked lane")
                    var inscope got_cold <- nmt_lines(cold, lines)
                    var inscope got_mapped <- nmt_lines(mapped, lines)
                    for (li, w, c, mp in count(), want, got_cold, got_mapped) {
                        to_log(LOG_INFO, "bergamot image q8={q8} line {li} in-memory: {w}\n")
                        to_log(LOG_INFO, "bergamot image q8={q8} line {li} cold-built: {c}\n")
                        to_log(LOG_INFO, "bergamot image q8={q8} line {li} mapped: {mp}\n")
                        t |> success(!empty(w), "q8={q8}: the in-memory mint translates")
                        t |> equal(c, w, "q8={q8}: the cold-built image's translation")
                        t |> equal(mp, w, "q8={q8}: the mapped image's translation")
                    }
                }
            }
        }
    }
}

//! qwen3a's f16 image (`qwen3a-f16`), minted by an exact-pinned tower load, through the facade's mmproj route by path
[test(description = "`load_asr_model` with qwen3a's f16 mmproj .dlim path maps the GPU home's halfword tower, encodes on the device chain, and transcribes jfk above the word floor")]
def test_qwen3a_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("qwen3a f16 image: the facade loads the discrete home's halfword mmproj .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "qwen3a") || !arm_on(t, "qwen3a") || !image_rail_on(t) || !jit_only(t))
        let dec_path = path_join(models_dir(), "Qwen3-ASR-0.6B-Q8_0.gguf")
        let mmp_path = path_join(models_dir(), "mmproj-Qwen3-ASR-0.6B-bf16.gguf")
        return if (!model_available(t, dec_path) || !model_available(t, mmp_path) || !f16_home_up(t, TowerFamily.qwen3a))
        let dev = serving_tower_dev(TowerFamily.qwen3a)
        let img = image_path_for(mmp_path, tower_dev_tag("qwen3a-f16", dev))
        asr_f16_by_path(t, "qwen3a f16 image", TowerFamily.qwen3a, img, "", $ {
            set_qwen3a_q8(false)
            var inscope minted <- load_qwen3a_tower(mmp_path)
            reset_qwen3a_q8()
            return minted.core.gemm_f16 && minted.cf16 && minted.core.dev_backend == dev
        }, $ {
            return <- load_asr_model(dec_path, img)
        }) $(m) {
            return m.q3t.core.gemm_f16 && m.q3t.cf16 && m.q3t.core.dev_backend == dev
        }
    }
}

//! ultravox-1b's f16 tower image by path through the audio embedder: the baked tag routes it, every chunk's soft tokens finite off the device chain
[test(description = "The audio embedder loading ultravox-1b's f16 tower .dlim by path serves it on the GPU home's device chain, emitting finite soft tokens of the projector's width")]
def test_tower_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("ultravox-1b f16 image: the audio embedder loads the discrete home's halfword .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "ultravox") || !arm_on(t, "tower") || !image_rail_on(t) || !jit_only(t))
        let path = path_join(models_dir(), "mmproj-ultravox-1b-f32.gguf")
        return if (!model_available(t, path) || !f16_home_up(t, TowerFamily.whisper))
        var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
        if (empty(samples)) {
            t |> skip("jfk.wav not present")
            return
        }
        let dev = serving_tower_dev(TowerFamily.whisper)
        let img = image_path_for(path, tower_dev_tag("tower-f16", dev))
        f16_image_by_path(t, "ultravox-1b f16 image", TowerFamily.whisper, img, $ {
            var inscope minted <- load_audio_tower(path, false)
            return minted.gemm_f16 && minted.dev_backend == dev
        }) {
            set_audio_tower_q8(false)   // the f16 lane is pin-only: the embedder's un-pinned load would take the policy's q8
            var inscope e <- load_audio_embedder(img)
            reset_audio_tower_q8()
            t |> success(e.kind == AudioKind.audio_tower && e.audio_tower.tower.gemm_f16 && e.audio_tower.tower.dev_backend == dev,
                "the by-path load maps the {dev} flavor's f16 tower image")
            var inscope s = AudioState()
            var out : array<float>
            let e0 = gpu_tower_encodes(TowerFamily.whisper)
            let n = encode_audio_(e, s, samples, out)
            let chunks = gpu_tower_encodes(TowerFamily.whisper) - e0
            t |> success(chunks >= 1l, "the soft tokens came off the {dev} device chain ({chunks} encodes)")
            t |> equal(long_length(out), n * audio_proj_dim(e), "{n} soft tokens of the projector's width")
            t |> success(n > 0l && all_finite(out), "every soft token finite")
            cpu_home_unrouted(t, "ultravox-1b f16 image", TowerFamily.whisper) {
                var inscope so = AudioState()
                var inscope oo : array<float>
                encode_audio_(e, so, samples, oo)
            }
            delete out
        }
        delete samples
    }
}

//! parakeet v3's f16 image (`parakeet-f16`), minted by an exact load on the GPU home, through `load_asr_model` by path
[test(description = "`load_asr_model` on parakeet v3's f16 .dlim path maps the GPU home's halfword image, encodes on the device chain, and transcribes jfk above the word floor")]
def test_parakeet_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("parakeet v3 f16 image: the facade loads the GPU home's halfword .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "parakeet") || !arm_on(t, "parakeet") || !image_rail_on(t) || !jit_only(t))
        let path = path_join(whisper_dir(), "ggml-parakeet-tdt-0.6b-v3-f32.bin")
        return if (!model_available(t, path) || !f16_home_up(t, TowerFamily.parakeet))
        let dev = serving_tower_dev(TowerFamily.parakeet)
        let img = image_path_for(path, tower_dev_tag("parakeet-f16", dev))
        asr_f16_by_path(t, "parakeet f16 image", TowerFamily.parakeet, img, "", $ {
            var inscope minted <- load_parakeet_model(path, false)
            return minted.gemm_f16 && minted.dev_backend == dev
        }, $ {
            return <- load_asr_model(img)
        }) $(m) {
            return m.pk.gemm_f16 && m.pk.dev_backend == dev
        }
    }
}

//! canary's f16 encoder image (`canary-f16`), minted by an exact load on the GPU home, through the facade's mmproj route by path
[test(description = "`load_asr_model` with canary's f16 encoder .dlim path maps the GPU home's halfword encoder, encodes on the device chain, and transcribes jfk above the word floor")]
def test_canary_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("canary f16 image: the facade loads the GPU home's halfword encoder .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "canary") || !arm_on(t, "canary") || !image_rail_on(t) || !jit_only(t))
        let dec_path = path_join(models_dir(), "canary-qwen-2.5b-decoder-f16.gguf")
        let enc_path = path_join(models_dir(), "canary-qwen-2.5b-encoder-f32.bin")
        return if (!model_available(t, dec_path) || !model_available(t, enc_path) || !f16_home_up(t, TowerFamily.canary))
        let dev = serving_tower_dev(TowerFamily.canary)
        let img = image_path_for(enc_path, tower_dev_tag("canary-f16", dev))
        asr_f16_by_path(t, "canary f16 image", TowerFamily.canary, img, "", $ {
            var inscope minted <- load_canary_encoder(enc_path, false)
            return minted.gemm_f16 && minted.dev_backend == dev
        }, $ {
            return <- load_asr_model(dec_path, img)
        }) $(m) {
            return m.cenc.gemm_f16 && m.cenc.dev_backend == dev
        }
    }
}

[test(description = "The qwen3a 0.6B tower's q8 and f32 CPU images serve every plane and geometry field element-exact against the staged read, and on a GPU home each lane's flavored image carries the in-memory mint's device plan and bytes")]
def test_qwen3a_tower_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("qwen3a 0.6B tower: mapped image planes are element-exact vs gguf") @(t : T?) {
        if (!family_on(t, "qwen3a") || !arm_on(t, "qwen3a")) return
        let path = path_join(models_dir(), "mmproj-Qwen3-ASR-0.6B-bf16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        qwen3a_cpu_roundtrip(t, path)
        for (q8 in [true, false]) {
            set_qwen3a_q8(q8)
            gpu_lane_roundtrip(t, "qwen3a {q8 ? "q8" : "exact"} lane", TowerFamily.qwen3a, path, q8 ? "qwen3a-q8" : exact_lane_tag(TowerFamily.qwen3a, "qwen3a-f32", "qwen3a-f16"), lane_flavored(TowerFamily.qwen3a, q8), $ => load_qwen3a_tower(path)) $(dev) {
                var inscope stg <- tower_dev_staged(dev) $ { return <- stage_qwen3a_tower(path) }
                var m = Qwen3aTower()
                mint_qwen3a_tower(stg, m, dev)
                return <- m
            }
            reset_qwen3a_q8()
        }
    }
}

//! the qwen3a round trip's CPU images, both lanes, loaded with every GPU tower off (`#tower-dev-block`)
def private qwen3a_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        set_qwen3a_q8(true)
        let img = image_path_for(path, "qwen3a-q8")
        remove(img)
        // off-rail truth: the staged read — both cached loads are image-backed and cannot
        // check each other
        var inscope a <- stage_qwen3a_tower(path)
        var inscope cold <- load_qwen3a_tower(path)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> success(cold.core.q8, "cold tower core is on the q8 rail")
        t |> equal(count_mismatch(a.cblob, cold.cblob), 0l, "cold-built cblob element-exact")
        var inscope b <- load_qwen3a_tower(path)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> success(b.core.q8, "warm tower core is on the q8 rail")
        t |> equal(b.core.d_model, a.e.core.d_model)
        t |> equal(b.core.n_layer, a.e.core.n_layer)
        t |> equal(b.core.n_ctx, a.e.core.n_ctx)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(b.n_ch, a.e.n_ch)
        t |> equal(count_mismatch(a.core.fblob, b.core.fblob), 0l, "core.fblob element-exact")
        t |> equal(count_mismatch(a.core.qblob, b.core.qblob), 0l, "core.qblob element-exact")
        t |> equal(count_mismatch(a.core.qscales, b.core.qscales), 0l, "core.qscales element-exact")
        t |> equal(count_mismatch(a.cblob, b.cblob), 0l, "cblob element-exact")
        t |> success(b.cq8, "warm tower cblob trio is on the q8 rail")
        t |> equal(count_mismatch(a.qcblob, b.qcblob), 0l, "qcblob element-exact")
        t |> equal(count_mismatch(a.qcscales, b.qcscales), 0l, "qcscales element-exact")
        // the f32 A/B rail still stages + serves (parity legs flip it; serving never does)
        set_qwen3a_q8(false)
        let img32 = image_path_for(path, "qwen3a-f32")
        remove(img32)
        var inscope a32 <- stage_qwen3a_tower(path)
        var inscope c32 <- load_qwen3a_tower(path)
        t |> success(!c32.core.q8, "f32 rail still serves")
        t |> equal(count_mismatch(a32.core.fblob, c32.core.fblob), 0l, "f32 core.fblob element-exact")
        t |> equal(long_length(a32.core.wblob), 0l, "the f32 lane carries no halfword twin - a GPU home's exact lane is the f16 image")
        reset_qwen3a_q8()
    }
}

[test(description = "The gemma-4 mixed BF16 mmproj's embedder image keeps the F32 patch embedder on the fp32 plane and exactly the projection on the bf16 plane, element-exact against the staged read, while an all-F32 mmproj mints no bf16 plane")]
def test_gemma4uv_embedder_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    t |> run("gemma4uv embedder: mapped image planes are element-exact vs mmproj, bf16 lane") @(t : T?) {
        if (!family_on(t, "gemma4v") || !arm_on(t, "gemma4uv")) return
        let path = path_join(models_dir(), "mmproj-gemma-4-12B-it-BF16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        let img = image_path_for(path, "gemma4uv")
        remove(img)
        // off-rail truth: the staged read — both cached loads are image-backed and cannot check
        // each other. A served embedder has no array-owning shape at all.
        var inscope a <- stage_gemma4uv_embedder(path)
        var inscope cold = Gemma4uvEmbedder()
        with_cpu_home_() {   // the CPU home's own image: the path the roundtrip names
            cold <- load_gemma4uv_embedder(path)
        }
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        // gemma-4's shipped "BF16" mmproj is MIXED: the patch embedder is F32 on disk, only the
        // projection is BF16. The plane choice follows each tensor, so exactly one rides wblob.
        t |> success(!cold.patch_bf16, "the F32 patch embedder stays on the fp32 plane")
        t |> success(cold.proj_bf16, "the BF16 projection rides the bf16 plane")
        t |> equal(count_mismatch(a.blob, cold.blob), 0l, "cold-built blob element-exact")
        var inscope b = Gemma4uvEmbedder()
        with_cpu_home_() {   // the CPU home's own image: the path the roundtrip names
            b <- load_gemma4uv_embedder(path)
        }
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> success(b.patch_bf16 == cold.patch_bf16 && b.proj_bf16 == cold.proj_bf16,
                     "warm load keeps both plane choices")
        t |> equal(b.n_embd, a.e.n_embd)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(b.patch, a.e.patch)
        t |> equal(b.patch_dim, a.e.patch_dim)
        t |> equal(b.pos_entries, a.e.pos_entries)
        t |> equal(b.patch_w, a.e.patch_w)
        t |> equal(b.proj_w, a.e.proj_w)
        t |> equal(b.pos_w, a.e.pos_w)
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "blob element-exact")
        t |> equal(count_mismatch(a.wblob, b.wblob), 0l, "wblob (the bf16 GEMM) element-exact")
        // the bf16 plane holds the file's OWN halfwords: exactly the projection, nothing rounded
        t |> equal(long_length(a.wblob), a.e.n_embd * a.e.proj_dim,
                   "the bf16 plane is exactly the projection ({length(a.wblob)} halfwords)")
        // an F32 mmproj is a DIFFERENT lane and a different image — rounding it down to bf16
        // would be a real precision loss, so the flavor follows the file
        let f32path = path_join(models_dir(), "mmproj-gemma-4-12B-it-F32.gguf")
        if (stat(f32path).is_valid) {
            let img32 = image_path_for(f32path, "gemma4uv")
            remove(img32)
            var inscope a32 <- stage_gemma4uv_embedder(f32path)
            var inscope c32 = Gemma4uvEmbedder()
            with_cpu_home_() {
                c32 <- load_gemma4uv_embedder(f32path)
            }
            t |> success(!c32.patch_bf16 && !c32.proj_bf16, "an all-F32 mmproj mints no bf16 plane")
            t |> equal(long_length(a32.wblob), 0l, "the all-fp32 source leaves wblob empty")
            t |> equal(count_mismatch(a32.blob, c32.blob), 0l, "f32 blob element-exact")
            t |> success(img32 != img, "a different source keys a different image")
        }
    }
}

[test(description = "The gemma4v tower's exact and q8 images serve every plane element-exact against the staged read, a named .dlim serves its baked lane whatever the pin, and the q8 GPU flavor's image carries the mint's device block")]
def test_gemma4v_tower_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("gemma4v tower: mapped image planes are element-exact vs mmproj, bf16 lane") @(t : T?) {
        if (!family_on(t, "gemma4v") || !arm_on(t, "gemma4v")) return
        let path = path_join(models_dir(), "mmproj-gemma-4-E2B-it-bf16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        gemma4v_cpu_roundtrip(t, path)
        // the q8 lane's GPU flavor, where the box's driver serves it
        let dev = serving_tower_dev(TowerFamily.vision)
        return if (dev == TowerDev.none)
        set_gemma4v_q8(true)
        let imgd = image_path_for(path, tower_dev_tag("gemma4v-q8", dev))
        remove(imgd)
        var inscope gc <- load_gemma4v_tower(path)
        if (gc.dev_backend == TowerDev.none) {
            reset_gemma4v_q8()
            t |> skip("gemma4v q8 lane: the {dev} driver does not serve it on this box - the lane runs whole on the CPU")
            return
        }
        var inscope gw <- load_gemma4v_tower(path)
        var inscope gs <- tower_dev_staged(dev) $ { return <- stage_gemma4v_tower(path) }
        var inscope gf = Gemma4vTower()
        mint_gemma4v_tower(gs, gf, dev)
        var inscope gp <- load_gemma4v_tower(imgd)
        reset_gemma4v_q8()
        dev_block_roundtrip(t, "gemma4v q8 lane", dev, imgd, gc, gw, gf)
        t |> success(gp.dev_backend == dev && !empty(gp.dev), "gemma4v q8 lane: the {dev} image loads by its path, its device block bound")
    }
}

//! the gemma4v round trip's CPU images, both lanes, loaded with every GPU tower off (`#tower-dev-block`)
def private gemma4v_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        let img = image_path_for(path, "gemma4v")
        remove(img)
        set_gemma4v_q8(false)   // the exact-plane lane first; the q8 serving lane is the second half
        var inscope a <- stage_gemma4v_tower(path)
        var inscope cold <- load_gemma4v_tower(path)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> success(!cold.patch_bf16 && cold.blk_bf16 && cold.proj_bf16, "plane split follows the file: f32 conv, bf16 GEMMs")
        t |> equal(count_mismatch(a.blob, cold.blob), 0l, "cold-built blob element-exact")
        var inscope b <- load_gemma4v_tower(path)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> equal(b.n_embd, a.t.n_embd)
        t |> equal(b.n_layer, a.t.n_layer)
        t |> equal(b.proj_dim, a.t.proj_dim)
        t |> equal(b.pos_entries, a.t.pos_entries)
        t |> equal(b.layer_f, a.t.layer_f)
        t |> equal(b.layer_f_stride, a.t.layer_f_stride)
        t |> equal(b.layer_w, a.t.layer_w)
        t |> equal(b.layer_w_stride, a.t.layer_w_stride)
        t |> equal(b.proj_clamp, a.t.proj_clamp)
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "blob (f32: conv, pos tables, norms, clamp table) element-exact")
        t |> equal(count_mismatch(a.wblob, b.wblob), 0l, "wblob (the bf16 GEMMs) element-exact")
        t |> equal(long_length(a.wblob), a.t.n_layer * a.t.layer_w_stride + a.t.n_embd * a.t.proj_dim,
                   "the bf16 plane is exactly the GEMM set ({length(a.wblob)} halfwords)")
        set_gemma4v_q8(true)
        let imgq = image_path_for(path, "gemma4v-q8")
        remove(imgq)
        var inscope aq <- stage_gemma4v_tower(path)
        var inscope cq <- load_gemma4v_tower(path)
        t |> success(cq.q8 && cq.image_map != null && stat(imgq).is_valid, "q8 lane: cold load built and serves its own image")
        t |> success(imgq != img, "the q8 lane keys a different image")
        t |> equal(count_mismatch(aq.blob, cq.blob), 0l, "q8 lane: blob element-exact")
        t |> equal(count_mismatch(aq.wblob, cq.wblob), 0l, "q8 lane: wblob (the projection) element-exact")
        t |> equal(count_mismatch(aq.qblob, cq.qblob), 0l, "q8 lane: qblob element-exact")
        t |> equal(count_mismatch(aq.qscales, cq.qscales), 0l, "q8 lane: qscales element-exact")
        t |> equal(long_length(aq.qblob), aq.t.n_layer * aq.t.layer_w_stride, "qblob is exactly the block GEMM set")
        t |> equal(long_length(aq.wblob), aq.t.n_embd * aq.t.proj_dim, "q8 lane: the bf16 plane is exactly the projection")
        reset_gemma4v_q8()
        // a .dlim named directly loads on its BAKED lane, whatever the pin, and the carrier sniffs it - each a CPU image, asked
        // on the CPU home
        with_cpu_home_() {
            set_gemma4v_q8(false)
            var inscope dq <- load_gemma4v_tower(imgq)
            t |> success(dq.q8 && dq.image_map != null, "the q8 .dlim serves its q8 lane under an exact pin")
            reset_gemma4v_q8()
            var inscope dcarrier <- load_vision_embedder(imgq)
            t |> equal(vision_family(dcarrier), "gemma4v", "the carrier routes the q8-tagged .dlim to gemma4v")
            t |> equal(vision_exec_fmt(dcarrier), "q8", "...and stamps its lane")
            var inscope dx <- load_gemma4v_tower(img)
            t |> success(!dx.q8, "the exact-plane .dlim serves its lane")
        }
    }
}

[test(description = "The gemma3v tower's exact and q8 images serve every plane element-exact against the staged read and route by baked lane, the q8 GPU flavor carries the mint's device block, and under the CPU home that image's open refuses by name")]
def test_gemma3v_tower_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's mint, and a refusal")
    t |> run("gemma3v tower: mapped image planes are element-exact vs mmproj, both lanes") @(t : T?) {
        if (!family_on(t, "gemma3v") || !arm_on(t, "gemma3v")) {
            return
        }
        let path = path_join(models_dir(), "mmproj-gemma-3-4b-it-F16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        gemma3v_cpu_roundtrip(t, path)
        // the q8 lane's GPU flavor, where the box's driver serves it
        let dev = serving_tower_dev(TowerFamily.vision)
        return if (dev == TowerDev.none)
        set_gemma3v_q8(true)
        let imgd = image_path_for(path, tower_dev_tag("gemma3v-q8", dev))
        remove(imgd)
        var inscope gc <- load_gemma3v_tower(path)
        if (gc.dev_backend == TowerDev.none) {
            reset_gemma3v_q8()
            t |> skip("gemma3v q8 lane: the {dev} driver does not serve it on this box - the lane runs whole on the CPU")
            return
        }
        var inscope gw <- load_gemma3v_tower(path)
        var inscope gs <- tower_dev_staged(dev) $ { return <- stage_gemma3v_tower(path) }
        var inscope gf = Gemma3vTower()
        mint_gemma3v_tower(gs, gf, dev)
        var inscope gp <- load_gemma3v_tower(imgd)
        reset_gemma3v_q8()
        dev_block_roundtrip(t, "gemma3v q8 lane", dev, imgd, gc, gw, gf)
        t |> success(gp.dev_backend == dev && !empty(gp.dev), "gemma3v q8 lane: the {dev} image loads by its path, its device block bound")
        {   // the same image under the CPU home: the open refuses, naming both homes and the remedy
            with_cpu_home_() {
                let why = panic_text() $ {
                    var inscope off <- load_gemma3v_tower(imgd)
                }
                t |> success(find(why, "home's image") >= 0 && find(why, "the CPU home was asked") >= 0 && find(why, "load the source") >= 0,
                    "gemma3v q8 lane: under the CPU home the {dev} image's open refuses by name: '{why}'")
            }
        }
    }
}

//! the gemma3v round trip's CPU images, both lanes, loaded with every GPU tower off (`#tower-dev-block`)
def private gemma3v_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        let img = image_path_for(path, "gemma3v")
        remove(img)
        set_gemma3v_q8(false)   // the exact-plane (f32-widened) lane first; the q8 serving lane follows
        var inscope a <- stage_gemma3v_tower(path)
        var inscope cold <- load_gemma3v_tower(path)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> equal(count_mismatch(a.blob, cold.blob), 0l, "cold-built blob element-exact")
        var inscope b <- load_gemma3v_tower(path)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> equal(b.n_embd, a.t.n_embd)
        t |> equal(b.n_layer, a.t.n_layer)
        t |> equal(b.proj_dim, a.t.proj_dim)
        t |> equal(b.ff_pad, a.t.ff_pad)
        t |> equal(b.image_px, a.t.image_px)
        t |> equal(b.layer_f, a.t.layer_f)
        t |> equal(b.layer_f_stride, a.t.layer_f_stride)
        t |> equal(b.layer_w, a.t.layer_w)
        t |> equal(b.layer_w_stride, a.t.layer_w_stride)
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "blob (all f32, incl. the ff_pad-padded GEMMs) element-exact")
        set_gemma3v_q8(true)
        let imgq = image_path_for(path, "gemma3v-q8")
        remove(imgq)
        var inscope aq <- stage_gemma3v_tower(path)
        var inscope cq <- load_gemma3v_tower(path)
        t |> success(cq.q8 && cq.image_map != null && stat(imgq).is_valid, "q8 lane: cold load built and serves its own image")
        t |> success(imgq != img, "the q8 lane keys a different image")
        t |> equal(count_mismatch(aq.blob, cq.blob), 0l, "q8 lane: blob element-exact")
        t |> equal(count_mismatch(aq.qblob, cq.qblob), 0l, "q8 lane: qblob element-exact")
        t |> equal(count_mismatch(aq.qscales, cq.qscales), 0l, "q8 lane: qscales element-exact")
        t |> equal(long_length(aq.qblob), aq.t.n_layer * aq.t.layer_w_stride, "qblob is exactly the padded block GEMM set")
        reset_gemma3v_q8()
        // a .dlim named directly loads on its BAKED lane, whatever the pin, and the carrier sniffs it - each a CPU image, asked
        // on the CPU home
        with_cpu_home_() {
            set_gemma3v_q8(false)
            var inscope dq <- load_gemma3v_tower(imgq)
            t |> success(dq.q8 && dq.image_map != null, "the q8 .dlim serves its q8 lane under an exact pin")
            reset_gemma3v_q8()
            var inscope dcarrier <- load_vision_embedder(imgq)
            t |> equal(vision_family(dcarrier), "gemma3v", "the carrier routes the q8-tagged .dlim to gemma3v")
            t |> equal(vision_exec_fmt(dcarrier), "q8", "...and stamps its lane")
            var inscope dx <- load_gemma3v_tower(img)
            t |> success(!dx.q8, "the exact-plane .dlim serves its lane")
        }
    }
}

[test(description = "Canary's exact-lane encoder image serves blob, filters, window and twiddles element-exact against the staged read, and on a GPU home its flavored image carries the in-memory mint's device plan and bytes")]
def test_canary_encoder_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("canary encoder: mapped image planes are element-exact vs bin") @(t : T?) {
        if (!family_on(t, "canary") || !arm_on(t, "canary")) return
        let path = path_join(models_dir(), "canary-qwen-2.5b-encoder-f32.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        canary_cpu_roundtrip(t, path)
        gpu_lane_roundtrip(t, "canary exact lane", TowerFamily.canary, path, canary_image_tag(path, false, serving_tower_dev(TowerFamily.canary)),
                lane_flavored(TowerFamily.canary, false), $ => load_canary_encoder(path)) $(dev) {
            var inscope stg <- tower_dev_staged(dev) $ { return <- stage_canary_encoder(path) }
            var m = CanaryEncoder()
            mint_canary_encoder(stg, m, dev)
            return <- m
        }
    }
}

//! the canary exact lane's CPU image round trip, loaded with every GPU tower off (`#tower-dev-block`)
def private canary_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        let img = image_path_for(path, "canary-f32")
        remove(img)
        // off-rail truth: both cached loads are image-backed, so they cannot check each other.
        // The staging carrier IS the off-rail read now — a served encoder has no array form.
        var inscope a <- stage_canary_encoder(path)
        var inscope cold <- load_canary_encoder(path)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> equal(count_mismatch(a.blob, cold.blob), 0l, "cold-built blob element-exact")
        var inscope b <- load_canary_encoder(path)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> equal(b.d_model, a.e.d_model)
        t |> equal(b.n_layer, a.e.n_layer)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(length(b.layers), long_length(a.layers))
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "blob element-exact")
        t |> equal(count_mismatch(a.filters, b.filters), 0l, "filters element-exact")
        t |> equal(count_mismatch(a.window, b.window), 0l, "window element-exact")
        t |> equal(count_mismatch(a.twiddles, b.twiddles), 0l, "twiddles element-exact")
    }
}

[test(description = "Canary's q8 encoder image serves qblob, qscales, the compact fp32 blob and filters element-exact against the staged transcode, an in-memory mint matches too, and on a GPU home the q8 flavored image carries the mint's device bytes")]
def test_canary_encoder_q8_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("canary encoder q8: mapped image planes are element-exact vs bin transcode") @(t : T?) {
        if (!family_on(t, "canary") || !arm_on(t, "canary")) return
        let path = path_join(models_dir(), "canary-qwen-2.5b-encoder-f32.bin")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        canary_q8_cpu_roundtrip(t, path)
        gpu_lane_roundtrip(t, "canary q8 lane", TowerFamily.canary, path, "canary-q8", lane_flavored(TowerFamily.canary, true), $ => load_canary_encoder(path, true)) $(dev) {
            var inscope stg <- tower_dev_staged(dev) $ { return <- stage_canary_encoder(path, true) }
            var m = CanaryEncoder()
            mint_canary_encoder(stg, m, dev)
            return <- m
        }
    }
}

//! the canary q8 lane's CPU image round trip, loaded with every GPU tower off (`#tower-dev-block`)
def private canary_q8_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        let img = image_path_for(path, "canary-q8")
        remove(img)
        // off-rail truth: the staging carrier re-runs the read-time transcode + repack under
        // the same backend pin, so its planes are the served image's ground truth
        var inscope a <- stage_canary_encoder(path, true)
        var inscope cold <- load_canary_encoder(path, true)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> success(cold.q8, "served encoder is on the q8 rail")
        t |> equal(count_mismatch(a.qblob, cold.qblob), 0l, "cold-built qblob element-exact")
        var inscope b <- load_canary_encoder(path, true)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> success(b.q8, "warm encoder is on the q8 rail")
        t |> equal(b.d_model, a.e.d_model)
        t |> equal(b.n_layer, a.e.n_layer)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(length(b.layers), long_length(a.layers))
        t |> equal(count_mismatch(a.qblob, b.qblob), 0l, "qblob element-exact")
        t |> equal(count_mismatch(a.qscales, b.qscales), 0l, "qscales element-exact")
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "compact fp32 blob element-exact")
        t |> equal(count_mismatch(a.filters, b.filters), 0l, "filters element-exact")
        // the off-rail control: a staged read minted straight into memory; the mint derives
        // its family tag from the staging's own precision
        var inscope stg <- stage_canary_encoder(path, true)
        var inscope minted = CanaryEncoder()
        mint_canary_encoder(stg, minted)
        t |> success(minted.q8, "minted encoder is on the staging's q8 rail")
        t |> equal(count_mismatch(a.qblob, minted.qblob), 0l, "minted qblob element-exact vs staged truth")
    }
}

[test(description = "The gemma4a E2B audio encoder's q8 and f32 images serve every plane and table element-exact against the staged transcode, and on a GPU home each lane's flavored image carries the in-memory mint's device plan and bytes")]
def test_gemma4a_encoder_image_roundtrip(t : T?) {
    own_load("writes a `.dlim` image beside the file: each GPU flavor's cold mint")
    t |> run("gemma4a encoder q8: mapped image planes are element-exact vs gguf transcode") @(t : T?) {
        if (!family_on(t, "gemma4a") || !arm_on(t, "gemma4a")) return
        let path = path_join(models_dir(), "mmproj-gemma-4-E2B-it-bf16.gguf")
        return if (!image_rail_on(t) || !jit_model_available(t, path))
        gemma4a_cpu_roundtrip(t, path)
        for (q8 in [true, false]) {
            set_gemma4a_q8(q8)
            let lane = gemma4a_lane_tag(q8, !q8 && tower_dev_halfword(serving_tower_dev(TowerFamily.gemma4a)))
            gpu_lane_roundtrip(t, "gemma4a {lane} lane", TowerFamily.gemma4a, path, lane, lane_flavored(TowerFamily.gemma4a, q8), $ => load_gemma4a_encoder(path)) $(dev) {
                var inscope stg <- tower_dev_staged(dev) $ { return <- stage_gemma4a_encoder(path) }
                var m = Gemma4aEncoder()
                mint_gemma4a_encoder(stg, m, "", dev)
                return <- m
            }
            reset_gemma4a_q8()
        }
    }
}

//! the gemma4a round trip's CPU images, both lanes, loaded with every GPU tower off (`#tower-dev-block`)
def private gemma4a_cpu_roundtrip(t : T?; path : string) {
    own_load("writes a `.dlim` image beside the file: the lane image against the staged read")
    with_cpu_home_() {
        set_gemma4a_q8(true)
        let img = image_path_for(path, "gemma4a-q8")
        remove(img)
        // off-rail truth: the staging carrier re-runs the read-time transcode + repack under
        // the same backend pin, so its planes are the served image's ground truth
        var inscope a <- stage_gemma4a_encoder(path)
        var inscope cold <- load_gemma4a_encoder(path)
        t |> success(cold.image_map != null, "cold load serves the image it built")
        t |> success(stat(img).is_valid, "cold load saved an image")
        t |> success(cold.q8, "served encoder is on the q8 rail")
        t |> equal(count_mismatch(a.qblob, cold.qblob), 0l, "cold-built qblob element-exact")
        var inscope b <- load_gemma4a_encoder(path)
        t |> success(b.image_map != null, "warm load is image-backed")
        t |> success(b.q8, "warm encoder is on the q8 rail")
        t |> equal(b.d_model, a.e.d_model)
        t |> equal(b.n_layer, a.e.n_layer)
        t |> equal(b.proj_dim, a.e.proj_dim)
        t |> equal(length(b.layers), long_length(a.layers))
        t |> equal(count_mismatch(a.qblob, b.qblob), 0l, "qblob element-exact")
        t |> equal(count_mismatch(a.qscales, b.qscales), 0l, "qscales element-exact")
        t |> equal(count_mismatch(a.blob, b.blob), 0l, "compact fp32 blob element-exact")
        t |> equal(count_mismatch(a.twiddles, b.twiddles), 0l, "twiddles element-exact")
        t |> equal(count_mismatch(a.filters, b.filters), 0l, "filters element-exact")
        t |> equal(count_mismatch(a.pos_emb, b.pos_emb), 0l, "pos_emb element-exact")
        t |> equal(count_mismatch(a.hann, b.hann), 0l, "hann element-exact")
        t |> equal(count_mismatch(a.ones, b.ones), 0l, "ones element-exact")
        // the f32 A/B rail still stages + serves (parity legs flip it; serving never does)
        set_gemma4a_q8(false)
        let img32 = image_path_for(path, "gemma4a-f32")
        remove(img32)
        var inscope a32 <- stage_gemma4a_encoder(path)
        var inscope c32 <- load_gemma4a_encoder(path)
        t |> success(!c32.q8, "f32 rail still serves")
        t |> equal(count_mismatch(a32.blob, c32.blob), 0l, "f32 blob element-exact")
        reset_gemma4a_q8()
    }
}

//! the discrete home's f16 E2B encoder image by path through the mmproj route: the baked tag routes it, jfk transcribed off the device chain
[test(description = "`load_asr_model` with the gemma4a E2B f16 encoder .dlim path maps the GPU home's halfword encoder, encodes on the device chain, and transcribes jfk above the word floor")]
def test_gemma4a_f16_image_by_path(t : T?) {
    own_load("writes a `.dlim` image beside the file: the f16 image, loaded by its path")
    t |> run("gemma4a f16 image: the facade loads the discrete home's halfword .dlim by path and serves it on the device") @(t : T?) {
        return if (!family_on(t, "gemma4a") || !arm_on(t, "gemma4a") || !image_rail_on(t) || !jit_only(t))
        let dec_path = path_join(models_dir(), "gemma-4-E2B-it-Q8_0.gguf")
        let mmp_path = path_join(models_dir(), "mmproj-gemma-4-E2B-it-bf16.gguf")
        return if (!model_available(t, dec_path) || !model_available(t, mmp_path) || !f16_home_up(t, TowerFamily.gemma4a))
        let dev = serving_tower_dev(TowerFamily.gemma4a)
        let img = image_path_for(mmp_path, tower_dev_tag("gemma4a-f16", dev))
        asr_f16_by_path(t, "gemma4a f16 image", TowerFamily.gemma4a, img, "en", $ {
            set_gemma4a_q8(false)
            var inscope minted <- load_gemma4a_encoder(mmp_path)
            reset_gemma4a_q8()
            return minted.gemm_f16 && minted.dev_backend == dev
        }, $ {
            return <- load_asr_model(dec_path, img)
        }) $(m) {
            return m.g4a.gemm_f16 && m.g4a.dev_backend == dev
        }
    }
}

[test(description = "The gemma4a E2B Conformer tower on Metal, projector tail included, encodes within 5e-3 rel-l2 of the CPU f32 rail and transcribes jfk to the CPU's words, its q8 lane matching the CPU q8 token ids exactly, and a half-silenced clip reads other words")]
def test_gemma4a_tower_metal(t : T?) {
    g4a_tower_metal_cell(t, "E2B", "gemma-4-E2B-it-Q8_0.gguf", "mmproj-gemma-4-E2B-it-bf16.gguf", 1536l)
}

//! E4B's audio embedder widens the encoder's 1536 to the decoder's 2560, where E2B's is square
[test(description = "The gemma4a E4B tower on Metal projects 1536 to the decoder's 2560 on the device, encodes within 5e-3 rel-l2 of the CPU rail, transcribes jfk to the CPU's words, and its q8 lane emits the CPU q8 token ids exactly")]
def test_gemma4a_tower_metal_e4b(t : T?) {
    g4a_tower_metal_cell(t, "E4B", "gemma-4-E4B-it-Q8_0.gguf", "mmproj-gemma-4-E4B-it-BF16.gguf", 2560l)
}

def private g4a_tower_metal_cell(tst : T?; tag, dec_file, mmp_file : string; want_proj : int64) {
    own_load("holds several models loaded at once: the decoder beside its CPU and Metal towers")
    tst |> run("gemma4a tower {tag}: the Metal Conformer chain, the projector tail on the device, matches the CPU f32 rail on jfk") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "gemma4a") || !arm_on(t, "mtower") || !image_rail_on(t) || !jit_only(t))
            let dec_path = path_join(models_dir(), dec_file)
            let mmp_path = path_join(models_dir(), mmp_file)
            if (!model_available(t, dec_path) || !model_available(t, mmp_path)) return
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            var cpu_text = ""
            var gpu_text = ""
            var half_text = ""
            var lang = ""
            var nlayer = 0l
            var enc_delta = 0l
            var blk_delta = 0l
            var enc_rel_l2 = 0.0
            var q8_cpu_text = ""
            var q8_gpu_text = ""
            var inscope q8_cpu_toks, q8_gpu_toks : array<int>
            var q8_enc_delta = 0l
            var q8_off_delta = 0l
            var q8_quant_delta = 0l
            with_dasllama_jobque_() {
                var dec <- load_model_(dec_path, QuantMode.q8)
                dec.config.seq_len = min(dec.config.seq_len, 8192l)
                set_gemma4a_q8(false)
                var inscope enc <- load_gemma4a_encoder(mmp_path)
                var inscope encc <- cpu_flavor_value() $ { return <- load_gemma4a_encoder(mmp_path) }
                t |> success(!enc.q8 && !encc.q8, "tower is on the exact lane")
                t |> success(enc.gemm_f16 && !encc.gemm_f16, "the Metal image's exact GEMMs are its halfwords, the CPU image's the file's f32")
                t |> equal(enc.dev_backend, TowerDev.metal, "the Metal-home load is the Metal-flavored image")
                t |> equal(encc.dev_backend, TowerDev.none, "the CPU-home load is the CPU image")
                t |> equal(enc.proj_dim, want_proj, "the embedder projects to the decoder's width")
                t |> equal(enc.proj_dim, dec.config.dim)
                t |> equal(gemma4a_mid_dim(enc), 1536l, "the encoder's own output width")
                nlayer = enc.n_layer
                var inscope s <- create_gemma4a_asr_session(dec)
                gemma4a_transcribe(dec, encc, s, samples, $(seg : TranscribeSegment) {
                    cpu_text += seg.text
                }, lang)
                let s0 = metal_tower_stats()
                var inscope s2 <- create_gemma4a_asr_session(dec)
                gemma4a_transcribe(dec, enc, s2, samples, $(seg : TranscribeSegment) {
                    gpu_text += seg.text
                }, lang)
                let s1 = metal_tower_stats()
                enc_delta = s1.encodes - s0.encodes
                blk_delta = s1.blocks - s0.blocks
                var inscope half := samples
                for (i in range64(long_length(half) / 2l, long_length(half))) {
                    half[i] = 0.0
                }
                var inscope s3 <- create_gemma4a_asr_session(dec)
                gemma4a_transcribe(dec, enc, s3, half, $(seg : TranscribeSegment) {
                    half_text += seg.text
                }, lang)
                var inscope stc = Gemma4aState()
                var inscope stg = Gemma4aState()
                var inscope rows_c, rows_g : array<float>
                with_cpu_home_() {
                    gemma4a_encode_all(encc, stc, samples, rows_c)
                }
                gemma4a_encode_all(enc, stg, samples, rows_g)   // the whole chunk on the device: the Metal image's one encode route
                enc_rel_l2 = rel_l2(rows_g, rows_c)
                t |> success(stg.out_ready && !stc.out_ready, "the device leg ran the projector tail, the CPU leg its own")
                // the q8 lane the same way: the Metal-home load the Metal image off its q8 slab, the CPU-home load the CPU q8 chain
                set_gemma4a_q8(true)
                var inscope encq <- load_gemma4a_encoder(mmp_path)
                with_cpu_home_() {
                    var inscope encqc <- load_gemma4a_encoder(mmp_path)
                    t |> success(encq.q8 && encqc.q8 && encq.dev_backend == TowerDev.metal && encqc.dev_backend == TowerDev.none,
                        "the q8 lane's Metal-home load is its Metal image, the CPU-home load its CPU image")
                    let qc0 = metal_tower_stats()
                    var inscope s4 <- create_gemma4a_asr_session(dec)
                    gemma4a_transcribe(dec, encqc, s4, samples, $(seg : TranscribeSegment) {
                        q8_cpu_toks |> push_from(seg.tokens)
                        q8_cpu_text += seg.text
                    }, lang)
                    q8_off_delta = metal_tower_stats().encodes - qc0.encodes
                }
                let q0 = metal_tower_stats()
                let qd0 = metal_tower_declines()?["quant_mode"] ?? 0l
                var inscope s5 <- create_gemma4a_asr_session(dec)
                gemma4a_transcribe(dec, encq, s5, samples, $(seg : TranscribeSegment) {
                    q8_gpu_toks |> push_from(seg.tokens)
                    q8_gpu_text += seg.text
                }, lang)
                q8_enc_delta = metal_tower_stats().encodes - q0.encodes
                q8_quant_delta = (metal_tower_declines()?["quant_mode"] ?? 0l) - qd0
                reset_gemma4a_q8()
                delete dec
            }
            t |> success(q8_enc_delta >= 1l, "q8 lane: the GPU leg dispatched ({q8_enc_delta} encodes)")
            t |> equal(q8_off_delta, 0l, "q8 lane: the CPU-home leg dispatched nothing (the route counter's control)")
            t |> equal(q8_quant_delta, 0l, "q8 lane: no quant_mode decline")
            to_log(LOG_INFO, "gemma4a mtower q8 CPU eyeball: {q8_cpu_text}\n")
            to_log(LOG_INFO, "gemma4a mtower q8 GPU eyeball: {q8_gpu_text}\n")
            t |> equal(join(transcript_words(q8_cpu_text), " "), join(transcript_words(q8_gpu_text), " "), "q8 lane: the Metal words are the CPU q8 chain's")
            t |> success(!empty(q8_gpu_toks), "q8 lane: the Metal leg emitted token ids")
            t |> equal(count_mismatch(q8_cpu_toks, q8_gpu_toks), 0l, "q8 lane: the Metal token ids are the CPU q8 chain's, id for id ({length(q8_gpu_toks)} against {length(q8_cpu_toks)})")
            t |> success(enc_delta >= 1l, "GPU leg dispatched ({enc_delta} encodes)")
            t |> equal(blk_delta, nlayer * enc_delta, "blocks delta = n_layer x encodes")
            t |> success(enc_rel_l2 < 5.0e-3, "GPU encode tracks the CPU rail element-level (rel-l2 {enc_rel_l2})")
            to_log(LOG_INFO, "gemma4a mtower CPU eyeball: {cpu_text}\n")
            to_log(LOG_INFO, "gemma4a mtower GPU eyeball: {gpu_text}\n")
            t |> success(!empty(gpu_text), "non-empty transcript")
            // the words, not the punctuation: a comma rides a near-tie token the two rails' rounding can split
            t |> equal(join(transcript_words(cpu_text), " "), join(transcript_words(gpu_text), " "), "transcript equality CPU vs GPU, punctuation aside")
            t |> success(join(transcript_words(half_text), " ") != join(transcript_words(cpu_text), " "), "control: the GPU route fed the clip with its second half silenced reads other words")
            delete samples
        } else {
            t |> skip("no Metal build - the gemma4a Conformer driver has no device to serve")
        }
    }
}

[test(description = "Canary's FastConformer encoder on Metal, mel and subsample front on the device, tracks the CPU f32 rail under 5e-2 rel-l2 (half-silenced frames break it), transcribes jfk identically, and its q8 lane emits the CPU q8 token ids exactly"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def test_canary_tower_metal(t : T?) {
    own_load("holds several models loaded at once: the decoder beside its CPU and Metal towers")
    t |> run("canary tower: the Metal FastConformer block loop matches the CPU f32 rail on jfk") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return if (!family_on(t, "canary") || !arm_on(t, "mtower") || !image_rail_on(t) || !jit_only(t))
            let dec_path = path_join(models_dir(), "canary-qwen-2.5b-decoder-q8_0.gguf")
            let mmp_path = path_join(models_dir(), "canary-qwen-2.5b-encoder-f32.bin")
            if (!model_available(t, dec_path) || !model_available(t, mmp_path)) return
            var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
            if (empty(samples)) {
                t |> skip("jfk.wav not present")
                return
            }
            var cpu_text = ""
            var gpu_text = ""
            var nlayer = 0l
            var enc_delta = 0l
            var blk_delta = 0l
            var enc_rel_l2 = 0.0
            var poison_rel_l2 = 0.0
            var rows_gpu = 0l
            var q8_cpu_text = ""
            var q8_gpu_text = ""
            var inscope q8_cpu_toks, q8_gpu_toks : array<int>
            var q8_enc_delta = 0l
            var q8_off_delta = 0l
            var q8_quant_delta = 0l
            with_dasllama_jobque_() {
                var dec <- load_model_(dec_path, QuantMode.q8)
                dec.config.seq_len = min(dec.config.seq_len, 8192l)
                set_canary_enc_q8(false)
                var inscope enc <- load_canary_encoder(mmp_path, false)
                var inscope encc <- cpu_flavor_value() $ { return <- load_canary_encoder(mmp_path, false) }
                t |> success(!enc.q8 && !encc.q8, "encoder is on the exact lane")
                t |> success(enc.gemm_f16 && !encc.gemm_f16, "the Metal image's exact GEMMs are its halfwords, the CPU image's the file's f32")
                t |> equal(enc.dev_backend, TowerDev.metal, "the Metal-home load is the Metal-flavored image")
                t |> equal(encc.dev_backend, TowerDev.none, "the CPU-home load is the CPU image")
                nlayer = enc.n_layer
                var inscope s <- create_canary_asr_session(dec, "en")
                var lang = ""
                canary_transcribe(dec, encc, s, samples, $(seg : TranscribeSegment) {
                    cpu_text += seg.text
                }, lang)
                let s0 = metal_tower_stats()
                var inscope s2 <- create_canary_asr_session(dec, "en")
                canary_transcribe(dec, enc, s2, samples, $(seg : TranscribeSegment) {
                    gpu_text += seg.text
                }, lang)
                let s1 = metal_tower_stats()
                enc_delta = s1.encodes - s0.encodes
                blk_delta = s1.blocks - s0.blocks
                var inscope stc = CanaryState()
                var inscope stg = CanaryState()
                with_cpu_home_() {
                    canary_log_mel(encc, samples, stc)
                    canary_encode(encc, stc)
                }
                canary_log_mel(enc, samples, stg)
                let e0 = metal_tower_stats()
                canary_encode(enc, stg)
                rows_gpu = metal_tower_stats().encodes - e0.encodes
                t |> equal(metal_tower_stats().convs - e0.convs, 1l, "the mel and the subsample front served on the device")
                enc_rel_l2 = rel_l2(stg.out, stc.out)
                // the control: the device front reads the windowed frames, so the clip with the first half of them
                // silenced, through the GPU chain, must red the bar (a scaled clip would not: the mel normalizes per feature)
                for (i in range(length(stg.xw) / 2)) {
                    stg.xw[i] = 0.0
                }
                canary_encode(enc, stg)
                poison_rel_l2 = rel_l2(stg.out, stc.out)
                // the q8 lane the same way: the Metal-home load the Metal image off its q8 slab, the CPU-home load the CPU q8 chain
                set_canary_enc_q8(true)
                var inscope encq <- load_canary_encoder(mmp_path, true)
                with_cpu_home_() {
                    var inscope encqc <- load_canary_encoder(mmp_path, true)
                    t |> success(encq.q8 && encqc.q8 && encq.dev_backend == TowerDev.metal && encqc.dev_backend == TowerDev.none,
                        "the q8 lane's Metal-home load is its Metal image, the CPU-home load its CPU image")
                    let qc0 = metal_tower_stats()
                    var inscope s3 <- create_canary_asr_session(dec, "en")
                    canary_transcribe(dec, encqc, s3, samples, $(seg : TranscribeSegment) {
                        q8_cpu_toks |> push_from(seg.tokens)
                        q8_cpu_text += seg.text
                    }, lang)
                    q8_off_delta = metal_tower_stats().encodes - qc0.encodes
                }
                let q0 = metal_tower_stats()
                let qd0 = metal_tower_declines()?["quant_mode"] ?? 0l
                var inscope s4 <- create_canary_asr_session(dec, "en")
                canary_transcribe(dec, encq, s4, samples, $(seg : TranscribeSegment) {
                    q8_gpu_toks |> push_from(seg.tokens)
                    q8_gpu_text += seg.text
                }, lang)
                q8_enc_delta = metal_tower_stats().encodes - q0.encodes
                q8_quant_delta = (metal_tower_declines()?["quant_mode"] ?? 0l) - qd0
                reset_canary_enc_q8()
                delete dec
            }
            t |> success(q8_enc_delta >= 1l, "q8 lane: the GPU leg dispatched ({q8_enc_delta} encodes)")
            t |> equal(q8_off_delta, 0l, "q8 lane: the CPU-home leg dispatched nothing (the route counter's control)")
            t |> equal(q8_quant_delta, 0l, "q8 lane: no quant_mode decline")
            to_log(LOG_INFO, "canary mtower q8 CPU eyeball: {q8_cpu_text}\n")
            to_log(LOG_INFO, "canary mtower q8 GPU eyeball: {q8_gpu_text}\n")
            t |> equal(q8_cpu_text, q8_gpu_text, "q8 lane: the Metal transcript is the CPU q8 chain's")
            t |> success(!empty(q8_gpu_toks), "q8 lane: the Metal leg emitted token ids")
            t |> equal(count_mismatch(q8_cpu_toks, q8_gpu_toks), 0l, "q8 lane: the Metal token ids are the CPU q8 chain's, id for id ({length(q8_gpu_toks)} against {length(q8_cpu_toks)})")
            t |> success(enc_delta >= 1l, "GPU leg dispatched ({enc_delta} encodes)")
            t |> equal(blk_delta, nlayer * enc_delta, "blocks delta = n_layer x encodes")
            t |> equal(rows_gpu, 1l, "the rows compare's GPU encode dispatched")
            t |> success(enc_rel_l2 < 5.0e-2, "GPU encode tracks the CPU rail element-level (rel-l2 {enc_rel_l2})")
            t |> success(poison_rel_l2 >= 5.0e-2, "a poisoned GPU element reds the bar (rel-l2 {poison_rel_l2})")
            to_log(LOG_INFO, "canary mtower encode rel-l2: {enc_rel_l2}\n")
            to_log(LOG_INFO, "canary mtower CPU eyeball: {cpu_text}\n")
            to_log(LOG_INFO, "canary mtower GPU eyeball: {gpu_text}\n")
            t |> success(!empty(gpu_text), "non-empty transcript")
            t |> equal(cpu_text, gpu_text, "transcript equality CPU vs GPU")
            delete samples
        } else {
            t |> skip("no Metal build - the canary FastConformer driver has no device to serve")
        }
    }
}

// The qwen3a tower on the GPU (arm `mtower`), each lane whole on each side: the CPU-home load's CPU image against the Metal-home
// load's Metal image - the exact lane's f16 image beside the CPU's f32 one, then the q8 lane, the serving default, on both -
// transcript equality, the blocks counter from the tower's own n_layer, the front and the projector counted on the device, the
// exact lane's window-0 encode element-level, the halfword counter on the exact lane alone.
[test(description = "On both the exact (f16) and q8 lanes the qwen3a tower on Metal, conv front and projector on the device, transcribes jfk identically to its CPU image, counts n_layer blocks per encode, and the exact lane's window-0 encode sits within 5e-3 rel-l2"), arch(at="../ARCHITECTURE_GPU_TOWER.md#tower-encode-chains")]
def test_qwen3a_metal_tower(tst : T?) {
    for (q8 in fixed_array(false, true)) {
        tst |> run("qwen3a {q8 ? "q8" : "exact"} lane: the Metal tower - transcript + counters") @(t : T?) {
            static_if (typeinfo builtin_module_exists(das_metal)) {
                return if (!family_on(t, "qwen3a") || !arm_on(t, "mtower") || !image_rail_on(t) || !jit_only(t))
                let dec_path = path_join(models_dir(), "Qwen3-ASR-0.6B-Q8_0.gguf")
                let mmp_path = path_join(models_dir(), "mmproj-Qwen3-ASR-0.6B-bf16.gguf")
                if (!model_available(t, dec_path) || !model_available(t, mmp_path)) return
                var samples <- load_audio_16k_mono(asr_clip("jfk.wav"))
                if (empty(samples)) {
                    t |> skip("jfk.wav not present")
                    return
                }
                q3a_metal_lane_cell(t, dec_path, mmp_path, samples, q8)
                delete samples
            }
        }
    }
}

//! one lane of `test_qwen3a_metal_tower`
[unused_argument(t, dec_path, mmp_path, samples, q8)]   // off-Apple the gated body is empty
def private q3a_metal_lane_cell(t : T?; dec_path, mmp_path : string; samples : array<float>; q8 : bool) {
    own_load("holds several models loaded at once: the decoder beside its CPU and Metal towers")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let tag = q8 ? "q8 lane" : "exact lane"
        var cpu_text = ""
        var gpu_text = ""
        var lang = ""
        var nlayer = 0l
        var enc_rel_l2 = 0.0
        var d = (enc = 0l, blk = 0l, conv = 0l, tail = 0l, f16 = 0l)
        with_dasllama_jobque_() {
            {
                var dec <- load_model_(dec_path, QuantMode.q8)
                dec.config.seq_len = min(dec.config.seq_len, 8192l)
                set_qwen3a_q8(q8)
                var inscope tw <- load_qwen3a_tower(mmp_path)
                var inscope twc <- cpu_flavor_value() $ { return <- load_qwen3a_tower(mmp_path) }
                reset_qwen3a_q8()
                t |> success(tw.core.q8 == q8 && tw.cq8 == q8 && twc.core.q8 == q8, "{tag}: both images on the lane")
                t |> success(tw.core.gemm_f16 == !q8 && tw.cf16 == !q8 && !twc.core.gemm_f16, "{tag}: the Metal image's exact lane is its f16 one, the CPU image's its f32 planes")
                t |> equal(tw.core.dev_backend, TowerDev.metal, "{tag}: the Metal-home load is the Metal-flavored image")
                t |> equal(twc.core.dev_backend, TowerDev.none, "{tag}: the CPU-home load is the CPU image")
                nlayer = tw.core.n_layer
                var inscope s <- create_qwen3a_asr_session(dec, twc, "auto", false)
                qwen3a_transcribe(dec, twc, s, "", samples, $(seg : TranscribeSegment) {
                    cpu_text += seg.text
                }, lang)
                let s0 = metal_tower_stats()
                let tl0 = metal_tower_tail_encodes()
                let f0 = metal_tower_f16_encodes()
                var inscope s2 <- create_qwen3a_asr_session(dec, tw, "auto", false)
                qwen3a_transcribe(dec, tw, s2, "", samples, $(seg : TranscribeSegment) {
                    gpu_text += seg.text
                }, lang)
                let s1 = metal_tower_stats()
                d = (enc = s1.encodes - s0.encodes, blk = s1.blocks - s0.blocks, conv = s1.convs - s0.convs, tail = metal_tower_tail_encodes() - tl0,
                    f16 = metal_tower_f16_encodes() - f0)
                if (!q8) {   // window-0 encode pair, tower off/on: the element instrument that SEES the conv bias (transcripts do not - negative-controlled)
                    var inscope mel <- log_mel_qwen3a(samples, tw.core.n_mel)
                    var inscope ecpu <- make_encoder_state(twc.core)
                    var inscope egpu <- make_encoder_state(tw.core)
                    var inscope c1 = Qwen3aConvState()
                    var inscope c2 = Qwen3aConvState()
                    with_cpu_home_() {
                        var inscope w1 <- qwen3a_mel_window(mel, 0l)
                        qwen3a_encode(twc, ecpu, c1, w1)
                    }
                    var inscope w2 <- qwen3a_mel_window(mel, 0l)
                    qwen3a_encode(tw, egpu, c2, w2)
                    enc_rel_l2 = rel_l2(egpu.out, ecpu.out)
                }
                delete dec
            }
        }
        t |> success(d.enc >= 1l, "{tag}: GPU leg dispatched ({d.enc} encodes)")
        t |> equal(d.blk, nlayer * d.enc, "{tag}: blocks delta = n_layer x encodes")
        t |> success(d.conv >= 1l, "{tag}: the conv2d frontend served on the GPU ({d.conv} convs)")
        t |> equal(d.tail, d.enc, "{tag}: the projector ran on the device behind every encode")
        if (q8) {
            t |> equal(d.f16, 0l, "{tag}: the q8 lane read the q8 slabs, not the halfword planes")
        } else {
            t |> equal(d.f16, d.enc, "{tag}: every encode rode the halfword plane")
            // 5e-3, not 1e-3: the tower's attention score slab is f16 (written half once,
            // read half twice) - measured 2.5e-3 on the jfk fixture; transcripts stay exact
            t |> success(enc_rel_l2 < 5.0e-3, "{tag}: GPU encode tracks the CPU rail element-level (rel-l2 {enc_rel_l2})")
        }
        to_log(LOG_INFO, "qwen3a mtower {tag} CPU eyeball: {cpu_text}\n")
        to_log(LOG_INFO, "qwen3a mtower {tag} GPU eyeball: {gpu_text}\n")
        t |> success(!empty(gpu_text), "{tag}: non-empty transcript")
        // a legitimate near-tie flip means converting this cell to forced-feed, not loosening the compare
        t |> equal(cpu_text, gpu_text, "{tag}: transcript equality CPU vs GPU")
    }
}

// The lane-GC regression gate: a GPU-flavor bake runs in its own pin context, so its identity
// is un-recomputable here — the verdict must say FOREIGN (kept), never OTHER (reaped). The
// 2026-08-02 bring-up lost every two-flavor model to exactly this: the metal save reaped the
// planar sibling, then --clean reaped the metal images.
def private probe_layout() : uint64 => 0xf00dcafeul

[test(description = "`dlim_image_verdict` calls a cross-context GPU or unregistered-family image FOREIGN (kept), own-lane knob drift OTHER, a drifted layout fingerprint STALE, and a config-free tag's identity is the default configuration's rather than the box's")]
def test_dlim_flavor_lanes(t : T?) {
    t |> run("flavor lanes: another bake context's image is never judged from here") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let planar = image_identity("", "q8")
        t |> equal(dlim_identity_lane(planar), "q8#", "planar lane is quant-only")
        t |> equal(dlim_identity_lane("{planar}|metal"), "q8#metal", "metal tag folds into the lane")
        let vk_tag = "vulkan|m2n b8192 l4 s1 r1100001101"
        t |> equal(dlim_identity_lane("{planar}|{vk_tag}"), "q8#{vk_tag}", "vulkan tags keep their inner pipes")
        var current <- dlim_current_identities()
        var p = DlimPeek(valid = true, version = IMAGE_VERSION, identity = planar)
        t |> equal(dlim_image_verdict(p, current), "CURRENT", "own planar identity")
        // a cross-context GPU identity: winners impossible on any box (mr9/kq9), so it can never
        // coincide with THIS process's own identity the way a realistic fixture once did
        p.identity = "v{IMAGE_VERSION}|q8|foreignbox|s16|q8 mr9 b7 g5|kq 9/9/9/9|q51 mr9|iq4nl32 mr9|nat 00000|metal"
        t |> equal(dlim_image_verdict(p, current), "FOREIGN", "cross-context metal image is FOREIGN, not OTHER")
        p.identity = "v{IMAGE_VERSION}|q8|foreignbox|s16|q8 mr9 b7 g5|kq 9/9/9/9|q51 mr9|iq4nl32 mr9|nat 00000|{vk_tag}"
        t |> equal(dlim_image_verdict(p, current), "FOREIGN", "cross-context vulkan image is FOREIGN")
        // a family tag whose module is not loaded in the judging process: unrecomputable, so
        // FOREIGN — the 2026-08-02 board's step-zero GC reaped every whisper/parakeet image
        // this way before the rule generalized
        p.identity = "v{IMAGE_VERSION}|q8|arm64-gen|s16|q8 mr8 b0 g4|kq 8/8/4/8|q51 mr4|iq4nl32 mr4|nat 11010|not-a-registered-family"
        t |> equal(dlim_image_verdict(p, current), "FOREIGN", "unregistered family tag is FOREIGN")
        // a REGISTERED family tag is judgeable — whisper's module is required by this suite
        p.identity = image_identity("whisper-q8")
        t |> equal(dlim_image_verdict(p, current), "CURRENT", "registered family tag, own identity")
        p.identity = replace(image_identity("whisper-q8"), "|s16|", "|s32|")
        t |> equal(dlim_image_verdict(p, current), "OTHER", "registered family tag, drifted knobs")
        // same LANE as this process, different knobs — provably stale here
        p.identity = replace(planar, "|s16|", "|s32|")
        t |> equal(dlim_image_verdict(p, current), "OTHER", "own-lane knob drift stays OTHER")
        p.version = IMAGE_VERSION - 1
        t |> equal(dlim_image_verdict(p, current), "STALE v{IMAGE_VERSION - 1}", "version staleness wins in any lane")
        p.valid = false
        t |> equal(dlim_image_verdict(p, current), "BROKEN", "invalid peek")
        delete current
    }
    t |> run("a registered layout fingerprint judges an image parse_image would refuse") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        // the family half of the header: a served-layout change that keeps the version bumps the
        // meta layout fingerprint, and a peek that cannot read it calls a dead image CURRENT
        register_image_family_tag("img-probe-layout", false, @@probe_layout)
        var current <- dlim_current_identities()
        var p = DlimPeek(valid = true, version = IMAGE_VERSION, identity = image_identity("img-probe-layout"),
            layout = 0xf00dcafeul)
        t |> equal(dlim_image_verdict(p, current), "CURRENT", "this build's layout fingerprint")
        p.layout = 0xdeadbeeful
        t |> equal(dlim_image_verdict(p, current), "STALE layout", "a drifted layout outranks the identity match")
        p.version = IMAGE_VERSION - 1
        t |> equal(dlim_image_verdict(p, current), "STALE v{IMAGE_VERSION - 1}", "the version still wins")
        // a family that registered no fingerprint is judged exactly as before
        let q = DlimPeek(valid = true, version = IMAGE_VERSION, identity = image_identity("whisper-q8"))
        t |> equal(dlim_image_verdict(q, current), "CURRENT", "an unregistered layout never reads STALE layout")
        delete current
    }
    t |> run("a config-free tag's identity is the default configuration's, a config-bound one the box's") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        register_image_family_tag("img-probe-free", true)
        register_image_family_tag("img-probe-bound")
        let default_cfg = DlimConfiguration(quant = "q8")
        let box_cfg = dlim_config_current("q8")
        t |> success(image_identity_of(default_cfg, "img-probe-free") != image_identity_of(box_cfg, "img-probe-free"),
            "this box's configuration differs from the default - the claim below is not vacuous")
        t |> equal(image_identity("img-probe-free"), image_identity_of(default_cfg, "img-probe-free"),
            "a config-free tag ignores dlim_config_current: one file per box, not one per tune state")
        t |> equal(image_identity("img-probe-bound"), image_identity_of(box_cfg, "img-probe-bound"),
            "a config-bound tag moves with dlim_config_current")
        t |> equal(dlim_identity_tag(image_identity("img-probe-free")), "img-probe-free", "the tag reads back off the identity")
    }
}

// Model-free: the k6 scale-plane GPU split at 27B scale — a ~1.8B-weight q6 region is a strip
// past the 64 MB max_unreserved_size guard, so the staging copy must reserve, not bare-resize.
[test(description = "A streamed job's scale rows landed at their superblock of a Metal-form plane equal the whole plane's form - the k4 strip, the k6 and k2 split - kept formats decline the landing, a 72 MB k6 strip past the unreserved-size guard splits into sub-scale and d strips in place, and k3/k6 lead with the 16-byte strip while other formats lead with d, a poison byte moving only its tail")]
def test_k6_scale_split_sizing(t : T?) {
    t |> run("two jobs' rows landed at their superblocks build the plane's whole Metal form; kept formats decline") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let nsb = 5l
        for (f in [KqFmt.k4, KqFmt.k6, KqFmt.k2]) {
            let ssb = kq_ssb(f)
            var inscope src <- split_scale_src(ssb, nsb)
            var inscope whole := src
            metal_kq_scale_form(f, whole)
            var inscope plane : array<uint8>
            plane |> resize(metal_kq_scale_form_bytes(f, nsb * ssb))
            unsafe {
                let ok0 = metal_kq_scale_land(f, addr<uint8 const?>(src[0]), 2l, 0l, plane)
                let ok1 = metal_kq_scale_land(f, addr<uint8 const?>(src[2l * ssb]), nsb - 2l, 2l, plane)
                t |> success(ok0 && ok1, "{f}: its Metal form moves, so the jobs land")
            }
            t |> equal(long_length(plane), long_length(whole), "{f}: the plane is sized at the whole form")
            var moved = 0l
            for (i in range64(min(long_length(plane), long_length(whole)))) {
                moved += plane[i] == whole[i] ? 0l : 1l
            }
            t |> equal(moved, 0l, "{f}: the landed jobs are the whole plane's form byte for byte")
        }
        var inscope kept : array<uint8>
        kept |> resize(64)
        for (f in [KqFmt.q40, KqFmt.iq4nl, KqFmt.nv4]) {
            t |> success(!metal_kq_scale_land(f, unsafe(addr<uint8 const?>(kept[0])), 1l, 0l, kept), "{f}: a kept plane declines the landing")
        }
    }
    t |> run("k6 scale split at 27B-scale strip clears max_unreserved_size") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let nsb = 4000000l   // x K6_SSB = 72 MB, past the 67,108,864 B guard
        var m = Model()
        let k6 = int(KqFmt.k6)
        m.kq[k6].s |> reserve_resize(nsb * K6_SSB)
        for (i in range64(K6_SSB)) {   // K6_SSB bytes into sb0 and the last sb — distinct values trace the split
            m.kq[k6].s[i] = uint8(100l + i)
            m.kq[k6].s[(nsb - 1l) * K6_SSB + i] = uint8(200l + i)
        }
        metal_kq_scale_form(KqFmt.k6, m.kq[k6].s)
        t |> equal(long_length(m.kq[k6].s), nsb * K6_SSB, "split form keeps the byte count")
        t |> equal(int(m.kq[k6].s[0]), 100, "sb0 sub-scales lead the strip")
        t |> equal(int(m.kq[k6].s[15l]), 115, "sb0 sub-scale 15 in place")
        t |> equal(int(m.kq[k6].s[(nsb - 1l) * 16l]), 200, "last sb's subs end the sub-strip")
        t |> equal(int(m.kq[k6].s[nsb * 16l]), 116, "sb0 d low byte opens the d strip")
        t |> equal(int(m.kq[k6].s[nsb * 16l + 1l]), 117, "sb0 d high byte")
        t |> equal(int(m.kq[k6].s[nsb * 16l + (nsb - 1l) * 2l]), 216, "last sb's d low byte closes the strip")
        delete m
    }
    t |> run("the split-scale arms: k3/k6 lead with the 16-byte strip, every other split format leads with the d") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let nsb = 3l
        for (f in [KqFmt.k6, KqFmt.k3, KqFmt.iq4xs, KqFmt.k2]) {
            let ssb = kq_ssb(f)
            let strip_first = f == KqFmt.k6 || f == KqFmt.k3
            let tail = f == KqFmt.k2 ? 4l : 2l              // k2 carries d AND dmin; every other split format d alone
            let strip_at = strip_first ? 0l : 4l            // the source offset the 16 sub-scale bytes start at
            let tail_at = strip_first ? 16l : 0l            // and the one the d bytes start at
            var inscope src <- split_scale_src(ssb, nsb)
            var inscope dst : array<uint8>
            kq_split_scale_plane(f, unsafe(addr<uint8 const?>(src[0])), nsb, dst)
            t |> equal(long_length(dst), nsb * (16l + tail), "{f}: the split plane is nsb x (16 + {tail})")
            for (sb in range64(nsb)) {
                t |> equal(int(dst[sb * 16l]), int(sb * 32l + strip_at), "{f}: sb{sb}'s strip opens at source byte {strip_at}")
                t |> equal(int(dst[sb * 16l + 15l]), int(sb * 32l + strip_at + 15l), "{f}: sb{sb}'s strip closes 16 bytes on")
                for (h in range64(tail)) {
                    t |> equal(int(dst[nsb * 16l + sb * tail + h]), int(sb * 32l + tail_at + h),
                        "{f}: sb{sb}'s tail byte {h} comes from source byte {tail_at + h}")
                }
            }
            // the poison is a value ADDED to sb1's FIRST tail byte - a byte this arm reads only
            // into the tail, and the other arm would read into the strip; it must move exactly
            // one tail byte and nothing in the strip
            var inscope poisoned <- split_scale_src(ssb, nsb)
            poisoned[ssb + tail_at] = uint8(int(poisoned[ssb + tail_at]) + 7)
            var inscope pdst : array<uint8>
            kq_split_scale_plane(f, unsafe(addr<uint8 const?>(poisoned[0])), nsb, pdst)
            t |> equal(int(pdst[nsb * 16l + tail]), int(dst[nsb * 16l + tail]) + 7, "{f}: the poison lands in sb1's tail")
            var strip_moved = 0l
            for (i in range64(nsb * 16l)) {
                if (pdst[i] != dst[i]) {
                    strip_moved++
                }
            }
            t |> equal(strip_moved, 0l, "{f}: and nowhere in the strip")
            delete src
            delete dst
            delete poisoned
            delete pdst
        }
    }
}

//! one scale plane's source superblocks, every byte naming its own (superblock, offset) pair
def private split_scale_src(ssb, nsb : int64) : array<uint8> {
    var @exact_size s : array<uint8>
    s |> reserve_resize(nsb * ssb)
    for (sb in range64(nsb)) {
        for (b in range64(ssb)) {
            s[sb * ssb + b] = uint8(sb * 32l + b)
        }
    }
    return <- s
}

// ===== the meta-layout fingerprint (header byte 48) =====

struct FpInner {
    x : int64
}

struct FpPair {
    a : int
    b : float
}

struct FpPairSwapped {
    b : float
    a : int
}

struct FpPairWide {
    a : int64
    b : float
}

struct FpPairPlus {
    a : int
    b : float
    c : int
}

struct FpNested {
    a : int
    inner : FpInner
}

struct FpRows {
    rows : array<FpInner>
}

struct FpRowsPlus {
    rows : array<FpPairPlus>
}

[test(description = "`layout_fingerprint` is deterministic per type and moves on field reorder, retype, add, nesting and array element shape, the Model closure fingerprints nonzero with its description written once, and a flipped fingerprint byte at header offset 48 declines the image load")]
def test_layout_fingerprint(t : T?) {
    t |> run("the fingerprint moves on any field-shape change and holds on none") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        var p1 = FpPair()
        var p2 = FpPair()
        t |> equal(layout_fingerprint(p1), layout_fingerprint(p2), "deterministic per type")
        var sw = FpPairSwapped()
        t |> success(layout_fingerprint(p1) != layout_fingerprint(sw), "field REORDER moves it")
        var wd = FpPairWide()
        t |> success(layout_fingerprint(p1) != layout_fingerprint(wd), "field RETYPE moves it")
        var pl = FpPairPlus()
        t |> success(layout_fingerprint(p1) != layout_fingerprint(pl), "field ADD moves it")
        var ns = FpNested()
        var iv = FpInner()
        t |> success(layout_fingerprint(ns) != layout_fingerprint(iv), "nesting reaches the print")
        var r1 = FpRows()
        var r2 = FpRowsPlus()
        t |> success(layout_fingerprint(r1) != layout_fingerprint(r2), "array ELEMENT shape reaches the print")
        var m = Model()
        let mfp = layout_fingerprint(m)
        to_log(LOG_INFO, "image fingerprint: Model meta closure = {mfp}\n")
        t |> success(mfp != 0ul, "the real Model closure fingerprints (no recursion trap)")
        let s0 = string_heap_bytes_allocated()
        t |> equal(layout_fingerprint(m), mfp, "deterministic on the real closure")
        let s1 = string_heap_bytes_allocated()
        t |> success(s1 <= s0 + 262144ul, "the description is written once, not copied per field ({s0} -> {s1} bytes)")
        delete m
    }
    t |> run("a corrupted fingerprint byte refuses the image at parse") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        let path = path_join(test_temp_dir(), "dasllama_img_fp.dlim")
        var p <- make_probe()
        t |> success(save_image(p, path, "img-probe"), "save")
        var f = fopen(path, "rb+")
        t |> success(f != null, "reopen for the poke")
        fseek(f, 48l, seek_set)
        var one : array<uint8>
        one |> push(uint8(0xA5))
        fwrite(f, one)
        fclose(f)
        var m = ImgProbe()
        t |> success(!load_image(path, m, "img-probe"), "a flipped fingerprint byte declines the load")
        delete m
        delete p
        remove(path)
    }
}

//! the drafter's plane record as it stood with its alignment gaps undeclared: the control the byte check must see
struct PadW {
    fmt : KqFmt
    off : int64
    scale : float
}

//! `v`'s fields copied into `dst` at their offsets from `base`, nested records field by field
def private put_fields(dst : uint8?; base : uint8?; var v : auto(VT)&) {
    apply(v) $ [unused_argument(name)] (name : string; var f) {
        static_if (typeinfo is_struct(f)) {
            put_fields(dst, base, f)
        } else {
            static_if (typeinfo is_dim(f)) {
                static_if (typeinfo is_struct(f[0])) {
                    for (e in f) {
                        put_fields(dst, base, e)
                    }
                } else {
                    put_bytes(dst, base, f)
                }
            } else {
                put_bytes(dst, base, f)
            }
        }
    }
}

//! `f`'s bytes copied into `dst` at its offset from `base`
def private put_bytes(dst : uint8?; base : uint8?; var f : auto(FT)&) {
    unsafe {
        let at = intptr(addr(f)) - intptr(base)
        memcpy(dst + at, addr(f), typeinfo sizeof(f))
    }
}

//! the bytes `rec`'s fields write over memory filled with `fill`: a byte no field covers keeps the fill
def private fieldwise_bytes(var rec : auto(TT); fill : uint8) : array<uint8> {
    var out : array<uint8>
    out |> resize(typeinfo sizeof(type<TT>))
    unsafe {
        memset8(addr(out[0]), fill, typeinfo sizeof(type<TT>))
        put_fields(addr(out[0]), addr<uint8?>(rec), rec)
    }
    return <- out
}

//! the bytes a plane write copies of `rec`
def private stored_bytes(var rec : auto(TT)) : array<uint8> {
    var out : array<uint8>
    out |> resize(typeinfo sizeof(type<TT>))
    unsafe {
        memcpy(addr(out[0]), addr(rec), typeinfo sizeof(type<TT>))
    }
    return <- out
}

def private bytes_differ(a, b : array<uint8>) : int => length([for (x, y in a, b); x; where x != y])

//! the stack below the caller written with `v`: what a record built next finds in its temporaries
def private stain_stack(v : uint8) : int {
    var junk : uint8[16384]
    for (i in range(16384)) {
        junk[i] = v
    }
    var sum = 0
    for (b in junk) {
        sum += int(b)
    }
    return sum
}

//! the drafter's plane records as its mint builds them, over a stack written with `v` first
def private dflash_records(v : uint8) : array<uint8> {
    let s = stain_stack(v)
    var ws <- [for (i in range(4)); DflashW(fmt = KqFmt.k4, off = int64(i + s % 2) * 4096l, scale = 0.25)]
    var out : array<uint8>
    out |> resize(length(ws) * typeinfo sizeof(type<DflashW>))
    unsafe {
        memcpy(addr(out[0]), addr(ws[0]), length(out))
    }
    delete ws
    return <- out
}

//! a gemma4a layer record as its mint builds one, a clamp set as the file's sidecar sets it
def private g4a_record() : G4aLayer {
    let lo = G4aLayer(q = 4096l, c_q = Clamp(imin = -2.0, imax = 2.0, omin = -3.0, omax = 3.0, active = true))
    return lo
}

//! every byte of `rec` is a field's: the fill under it never shows, and the stored bytes are the fields' alone
def private record_fully_declared(t : T?; var rec : auto(TT); what : string) {
    var a <- fieldwise_bytes(rec, 0xA5u8)
    var b <- fieldwise_bytes(rec, 0x5Au8)
    var s <- stored_bytes(rec)
    t |> equal(bytes_differ(a, b), 0, "{what}: every byte is a declared field's")
    t |> equal(bytes_differ(s, a), 0, "{what}: the stored record holds its fields' bytes, nothing a temporary held")
    delete a
    delete b
    delete s
}

[test(description = "A record an image stores as its bytes - the drafter's `DflashW` planes, the gemma4a `G4aLayer` plane and its `Clamp`s, the canary layer offsets, the Vulkan plan entries - declares every byte, so the same input mints the same bytes whatever memory held: written field by field over two fills and built after two stack fills, the bytes agree, and the drafter record's undeclared-gap shape shows its eleven gap bytes")]
def test_image_records_fully_declared(t : T?) {
    t |> run("every byte of an image plane record is a declared field") @(t : T?) {
        if (!arm_on(t, "mechanics")) {
            return
        }
        record_fully_declared(t, DflashW(fmt = KqFmt.nv4, off = 256l, scale = 0.5), "DflashW")
        record_fully_declared(t, Clamp(imin = -1.0, imax = 1.0, omin = -2.0, omax = 2.0, active = true), "Clamp")
        record_fully_declared(t, g4a_record(), "G4aLayer")
        record_fully_declared(t, CanaryLayerOffs(), "CanaryLayerOffs")
        record_fully_declared(t, VkPlanEntry(), "VkPlanEntry")
        var x <- dflash_records(0xA5u8)
        var y <- dflash_records(0x5Au8)
        t |> equal(bytes_differ(x, y), 0, "the drafter's records built after two different stack fills store the same bytes")
        delete x
        delete y
        var pw = PadW(fmt = KqFmt.nv4, off = 256l, scale = 0.5)
        var a <- fieldwise_bytes(pw, 0xA5u8)
        var b <- fieldwise_bytes(pw, 0x5Au8)
        t |> equal(bytes_differ(a, b), 11, "the control: the undeclared-gap shape leaves its 7 + 4 gap bytes to whatever memory held")
        delete a
        delete b
    }
}

[test(description = "The .dlim identity's kq segment has one interleave slot per lattice format in enum order, each format's interleave changing its own slot, and a nonzero pack-code version folds in as a vNpM prefix with nothing else moving")]
def test_dlim_identity_pack_version(t : T?) {
    t |> run("the interleave segment has one slot per lattice format, in enum order") <| @(t : T?) {
        var lattice = 0
        for (i in range(KQ_FMT_COUNT)) {
            if (kq_sb(i)) {
                lattice++
            }
        }
        var c = DlimConfiguration()
        let base = dlim_identity(c, IMAGE_VERSION, "", 0)
        let seg = base |> find("|kq ")
        t |> success(seg >= 0, "the identity carries its kq segment: {base}")
        let rest = slice(base, seg + 4)
        let segment = slice(rest, 0, rest |> find("|"))
        var slots = 1
        for (ch in segment) {
            if (ch == '/') {
                slots++
            }
        }
        t |> equal(slots, lattice, "one slot per lattice format: {segment}")
        c.cpu.kq_mr |> resize(KQ_FMT_COUNT)
        c.cpu.kq_mr[int(KqFmt.k4)] = 8l
        let k4 = dlim_identity(c, IMAGE_VERSION, "", 0)
        c.cpu.kq_mr[int(KqFmt.k4)] = 0l
        c.cpu.kq_mr[int(KqFmt.k6)] = 8l
        let k6 = dlim_identity(c, IMAGE_VERSION, "", 0)
        t |> success(k4 != base && k6 != base && k4 != k6, "the slot a format's interleave lands in is its own: {k4} vs {k6}")
    }
    t |> run("the pack-code version folds into the identity and nothing else moves") <| @(t : T?) {
        let c = DlimConfiguration()
        let base = dlim_identity(c, IMAGE_VERSION, "", 0)
        let packed = dlim_identity(c, IMAGE_VERSION, "", 7)
        t |> success(base != packed, "pack_version 7 changes the identity")
        t |> success(packed |> starts_with("v{IMAGE_VERSION}p7|"), "the pack version rides the schema version: {packed}")
        t |> success(base |> starts_with("v{IMAGE_VERSION}|"), "pack_version 0 is the pre-versioned spelling: {base}")
        t |> equal(image_identity_of(c), dlim_identity(c, IMAGE_VERSION, "", PACK_VERSION), "image_identity_of folds the layout's PACK_VERSION")
    }
}
