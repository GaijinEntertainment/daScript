options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_tower_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require daslib/apply
require dasllama/dasllama_gpu_tier public   // with_cpu_home_: the CPU home, re-exported to every tower load
require dasllama/dasllama_plane
require dasllama/dasllama_tower
require dasllama/dasllama_image
require dasllama/dasllama_env      // nolint:STYLE030 - `load_through_image` instances here: its body's names resolve in this module
require dasllama/dasllama_common
require dasllama/dasllama_kqformat   // kq_elems: the q8 block
require dasllama/dasllama_gguf   // gguf_header_read: a source's tensor types
require dasllama/dasllama_load   // kq_fmt_of: a disk type's member
require dasllama/dasllama_layout   // q8_gather_rows: the discrete homes' row-major gather
require dasllama/dasllama_math   // Q8RepackLayout: a CPU image's q8 gather layout
require daslib/math_boost   // round_up: a kq seat on its format's strides
require strings
require daslib/strings_boost
require daslib/fio                // nolint:STYLE030 - ... `stat` / `remove` on the image path

//! A GPU-flavored model reached a CPU path at `stage`: the device seat declined what the load handed it, and the CPU never runs
//! that image (`#tower-dev-block`)
def tower_cpu_refuse(m; who, stage : string) {
    if (m.dev_backend != TowerDev.none) {
        panic("{who}: the {stage} declined on the {m.dev_backend} device - a {m.dev_backend}-flavored image never runs on the CPU (where this box's {m.dev_backend} driver is off or absent, load the source model: it maps the box's own image)")
    }
}

//! The device flavor a load takes under a family's flavor record `f` (its `backend` and `serves`), `lane` what its `serves`
//! reads (the q8 flag, or the family's lane meta): the registered driver's where the asked home serves the lane; `none` - the
//! CPU image - only where no GPU home is asked (the CPU home pinned, no driver registered, a discrete home not asked): an asked
//! home's `serves` fails the load by name
def tower_dev_flavor(f; lane) : TowerDev {
    return TowerDev.none if (cpu_flavor_pinned() || f.backend == TowerDev.none || !invoke(f.serves, lane))
    return f.backend
}

//! The home a load of a prepared `.dlim` asks for under `f` (`ARCHITECTURE_IMAGE_GPU_PLANES.md#image-own-home`): the registered driver's,
//! the CPU where none registered or `with_cpu_home_` pins it - an image of any other home is refused at its open
def tower_dlim_dev(f) : TowerDev => cpu_flavor_pinned() ? TowerDev.none : f.backend

//! The device flavor a load of `path` takes under `f` on `lane`: a `.dlim`'s asked home (`tower_dlim_dev`), else `tower_dev_flavor`
def tower_load_dev(f; lane; path : string) : TowerDev => path |> ends_with(".dlim") ? tower_dlim_dev(f) : tower_dev_flavor(f, lane)

//! a flavor that stages the exact pick as halfwords: every GPU home
[arch(at = "../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def tower_dev_halfword(dev : TowerDev) : bool => dev != TowerDev.none

var private g_tower_exact_f32 : table<string>

//! home `dev`'s `family` chain reads an exact lane's GEMMs as f32 (`ARCHITECTURE_IMAGE_GPU_PLANES.md#image-tower-twin-plane`): that
//! home's mint widens a halfword file's GEMMs once, into `blob` (`tower_exact_halves`)
def register_tower_exact_f32(dev : TowerDev; family : string) {
    g_tower_exact_f32 |> insert("{dev}:{family}")
}

//! whether a staging for home `dev` lays `family`'s exact-lane GEMMs as the file's halfwords: a GPU home's, unless its chain
//! reads them f32 (`register_tower_exact_f32`)
def tower_exact_halves(dev : TowerDev; family : string) : bool
    => tower_dev_halfword(dev) && !key_exists(g_tower_exact_f32, "{dev}:{family}")

//! the halfword lane of a pick on `q8` under flavor `dev`: the exact pick on a flavor that stages halfwords (`tower_dev_halfword`)
def tower_lane_f16(q8 : bool; dev : TowerDev) : bool => !q8 && tower_dev_halfword(dev)

var private g_tower_half_gate : function<(dev : TowerDev; family : string) : bool>

//! A home's halfword gate: whether its driver serves an exact lane's halfwords on `dev`, failing the load naming what is
//! missing where it does not - the open of a halfword `.dlim` asks it (`tower_dlim_half_open`)
def register_tower_half_gate(fn : function<(dev : TowerDev; family : string) : bool>) {
    g_tower_half_gate = fn
}

//! a halfword `.dlim` of `family` opened on `dev`: the home's halfword gate asked at the open, ahead of any encode
def tower_dlim_half_open(dev : TowerDev; family : string) {
    if (dev != TowerDev.none && g_tower_half_gate != null) {
        invoke(g_tower_half_gate, dev, family)
    }
}

//! the halfword lane of a load of `path` on `q8` under flavor `dev`: a `.dlim` by its baked tag, its home's halfword gate
//! asked (`tower_dlim_half_open`), a source file by its flavor
def tower_load_f16(path : string; q8 : bool; dev : TowerDev) : bool {
    return tower_lane_f16(q8, dev) if (!(path |> ends_with(".dlim")))
    let lane = image_tag_lane(image_family_tag(path))
    let f16 = !q8 && lane |> ends_with("-f16")
    if (f16) {
        tower_dlim_half_open(dev, lane)
    }
    return f16
}

//! the halfword lane of the running staging on `q8` (`with_tower_dev_staging`): the pick a staging makes where its caller hands it none
def tower_staging_f16(q8 : bool) : bool => tower_lane_f16(q8, tower_staging_dev())

//! a tower's GEMM lane as its tags and exec-fmt stamps spell it: `q8`, the exact pick's halfwords (`f16`), else the file's `f32`
def tower_lane_fmt(q8, f16 : bool) : string => q8 ? "q8" : (f16 ? "f16" : "f32")

//! a tower family's image tag of a lane: `<family>-<tower_lane_fmt>`
[arch(at = "../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def tower_lane_tag(family : string; q8, f16 : bool) : string => "{family}-{tower_lane_fmt(q8, f16)}"

//! the disk type of the first GGUF audio tensor (`a.*`, `mm.a.*`) stored neither as a float type (F32, F16, BF16) nor as Q8_0;
//! -1 for a source with none or a file that cannot be read as a GGUF
def tower_src_quant_type(path : string) : int {
    var quant = -1
    let read = gguf_header_read(path) $ [unused_argument(bytes)] (m; bytes) {
        for (ti in m.tensors) {
            let gt = ti.ggml_type
            let audio = (ti.name |> starts_with("a.")) || (ti.name |> starts_with("mm.a."))
            continue if (!audio || gt == GGML_TYPE_F32 || gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16 || gt == GGML_TYPE_Q8_0)
            quant = gt
            break
        }
    }
    return read ? quant : -1
}

//! a quantized disk type `gt` as the conversion line names it: the type and the `KqFmt` member `kq_fmt_of` maps it to, the type
//! alone where `kq_fmt_of` answers only its Q8_0 fallback - no member serves the type
def tower_src_quant_name(gt : int) : string {
    let member = kq_fmt_of(gt)
    return member != KqFmt.q8 ? "{ggml_type_name(gt)} (the {member} member)" : "{ggml_type_name(gt)} (a type no KqFmt member serves)"
}

//! The device flavor a load of the GGUF `path` takes under `f` on the `q8` lane (`tower_dev_flavor`), the source read once for
//! an audio tensor stored quantized but not as Q8_0: the load decodes it to f32 and re-encodes it into the lane's form on every
//! home, the CPU image's as much as a device's, and says so in one line
[arch(at = "../ARCHITECTURE_MEDIA.md#tower-weight-lane")]
def tower_dev_flavor_announced(f; q8 : bool; path, family : string) : TowerDev {
    let dev = tower_dev_flavor(f, q8)
    return dev if (path |> ends_with(".dlim"))
    let gt = tower_src_quant_type(path)
    if (gt >= 0) {
        to_log(LOG_INFO, "dasLLAMA {family}: the source stores an audio tensor as {tower_src_quant_name(gt)} - the load decodes it to f32 and re-encodes it into the {tower_lane_fmt(q8, tower_lane_f16(q8, dev))} lane\n")
    }
    return dev
}

//! panics where `dev` is not the flavor `f` registered: a mint asked for an image no driver of the family serves
def tower_flavor_registered(f; dev : TowerDev; who : string) {
    if (f.backend != dev) {
        panic("{who}: a {dev}-flavored mint asked, the family's registered flavor is {f.backend}")
    }
}

[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def tower_bake_block(f; var st; var spent : table<uint64>; who : string) {
    tower_flavor_registered(f, st.e.dev_backend, who)
    var inscope b : TowerDevBuild
    if (!invoke(f.bake, st.e, b)) {
        panic("dasLLAMA {who}: the {st.e.dev_backend} driver could not bake the model - its seats decline a model the load handed them")
    }
    for (a in b.spent) {
        spent |> insert(a)
    }
    tower_place_block(st, b)
}

//! `m`'s device block is the one the registered driver lays out (`layout`): a CPU image carries none
def tower_block_current(m; layout : uint64) : bool => m.dev_backend == TowerDev.none || m.dev_layout == layout

//! the model's flavor set where it carries the device block: on the model, else on the nested tower that does
def private tower_mark_dev(var e; dev : TowerDev) {
    static_if (typeinfo safe_has_field < dev_backend > (e)) {
        e.dev_backend = dev
    }
    static_if (!typeinfo safe_has_field < dev_backend > (e)) {
        apply(e) $ [unused_argument(name)] (name : string; var field) {
            static_if (typeinfo safe_has_field < dev_backend > (field)) {
                field.dev_backend = dev
            }
        }
    }
}

//! the device block into the staging's own arrays, else into its nested tower's byte group
def private tower_place_block(var gst; var b : TowerDevBuild) {
    static_if (typeinfo safe_has_field < devplan > (gst)) {
        gst.dev <- b.blob
        gst.devplan <- b.plan
    }
    static_if (!typeinfo safe_has_field < devplan > (gst)) {
        apply(gst) $ [unused_argument(name)] (name : string; var field) {
            static_if (typeinfo safe_has_field < image_planes > (field)) {
                static_if (typeinfo safe_has_field < devplan > (field)) {
                    field.dev <- b.blob
                    field.devplan <- b.plan
                }
            }
        }
    }
}

//! The discrete homes' device writer (`#tower-dev-block`): every region's row-major Q8_0 rows of the source form `src` into `wq`
//! (the quants) and `ws` (the halfword scales) at the region's own offsets - the layout the Vulkan and CUDA q8 GEMMs read
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(description = "this converts a tower's row-major Q8_0 source regions into the discrete homes' quant and halfword scale planes")]
def tower_dev_write_q8(q : PlaneI8; s16 : PlaneU16; regions : array<Q8Region>; var wq, ws : array<uint8>) {
    let q8e = kq_elems(KqFmt.q8)
    for (reg in regions) {
        let n = reg.n * reg.rows
        continue if (n == 0l)
        let s0 = reg.woff / q8e
        assert(reg.woff + n <= q.n && reg.woff + n <= long_length(wq) && (s0 + n / q8e) * 2l <= long_length(ws), "a q8 region lies past the source form or the device planes")
        unsafe {
            memcpy(addr(wq[reg.woff]), plane_at(q, reg.woff), n)
            memcpy(addr(ws[s0 * 2l]), plane_at(s16, s0), (n / q8e) * 2l)
        }
    }
}

//! ... of the source form's first GEMM set (`src.q` / `src.s16`)
[mint_only(description = "this converts a tower's row-major Q8_0 source regions into the discrete homes' quant and halfword scale planes")]
def tower_dev_write_q8(src : TowerSrc; regions : array<Q8Region>; var wq, ws : array<uint8>) {
    tower_dev_write_q8(src.q, src.s16, regions, wq, ws)
}

//! The regions of one GEMM set of the source form (`q` the quants, `s16` the halfword scales) written by the discrete homes' device
//! writer (`tower_dev_write_q8`) into the pieces `<prefix>.wq` / `<prefix>.ws`
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block"), mint_only(description = "this converts a tower GEMM set's source form into the discrete homes' device pieces")]
def tower_bake_q8(var b : TowerDevBuild; prefix : string; q : PlaneI8; s16 : PlaneU16; regions : array<Q8Region>) {
    var @exact_size wq : array<uint8>
    var @exact_size ws : array<uint8>
    wq |> reserve_resize(q.n)
    ws |> reserve_resize(s16.n * 2l)
    tower_dev_write_q8(q, s16, regions, wq, ws)
    tower_dev_put(b, "{prefix}.wq", wq)
    tower_dev_put(b, "{prefix}.ws", ws)
    delete wq
    delete ws
}

//! Register a lane's GPU-flavored image tags, one a driver, config-free: no CPU backend's property shapes their bytes
def register_tower_dev_tags(lane : string) {
    register_image_flavor_tag(tower_dev_tag(lane, TowerDev.metal), lane)
    register_image_flavor_tag(tower_dev_tag(lane, TowerDev.vulkan), lane)
    register_image_flavor_tag(tower_dev_tag(lane, TowerDev.cuda), lane)
}

//! `load_staged_image` taking a GPU flavor (`#tower-dev-block`): `dev` `none` loads the lane's CPU image; a driver's flavor
//! stages its GEMMs in their source form and mints the driver's image straight from the staging (`tower_mint_src`)
[unused_argument(carrier)]
def load_staged_image_src(path, lane, who, source : string; carrier : auto(T); dev : TowerDev;
                          bake : function<(m : T; src : TowerSrc; var b : TowerDevBuild) : bool>; consumed : array<string>; stage : block<() : auto(S)>) : T -const {
    return <- load_staged_image(path, lane, who, source, type<T>, stage) if (dev == TowerDev.none)
    let tag = tower_dev_tag(lane, dev)
    return <- load_through_image(path, tag, who, source, type<T>, $(img : string; var out : T) {
        var st <- tower_dev_staged(dev, stage)
        return tower_mint_src(st, out, img, lane, who, dev, bake, consumed)
    }, $ [unused_argument(t)] (t : T) => true, $ [unused_argument(t, src)] (t : T; src : string) {})
}

//! A source-form staging `st` (staged under `dev`) as the lane's `dev`-flavored image via `img` ("" = in memory, `#tower-dev-block`):
//! the `bake` over its planes and GEMMs (``qblob``/``qscales16``, a nested group's too, ``kq``/``ks``, ``dqblob``/``dqscales16`` or
//! ``qcblob``/``qcscales16``), written with the block less `consumed` bar `kept`; true where the FILE was written, `st` spent
[cold_path, arch(at = "../ARCHITECTURE_IMAGE_GPU_PLANES.md#tower-dev-block")]
def tower_mint_src(var st : auto(S); var out : auto(T); img, lane, who : string; dev : TowerDev;
                   bake : function<(m : T; src : TowerSrc; var b : TowerDevBuild) : bool>; consumed : array<string>) : bool {
    var inscope b : TowerDevBuild
    var baked = false
    {
        var inscope view = T()
        tower_served_view(st, view)
        var src = TowerSrc()
        static_if (typeinfo has_field<qscales16>(st)) {
            plane_view(src.q, st.qblob)
            plane_view(src.s16, st.qscales16)
        }
        static_if (typeinfo has_field<kq>(st)) {
            plane_view(src.kq, st.kq)
            plane_view(src.ks, st.ks)
        }
        tower_src_nested(st, src)
        static_if (typeinfo has_field<dqscales16>(st)) {
            plane_view(src.xq, st.dqblob)
            plane_view(src.xs16, st.dqscales16)
        }
        static_if (typeinfo has_field<qcscales16>(st)) {
            plane_view(src.xq, st.qcblob)
            plane_view(src.xs16, st.qcscales16)
        }
        static_if (typeinfo has_field<devrows>(st)) {
            plane_view(src.rows, st.devrows)
        }
        baked = invoke(bake, view, src, b)
    }
    if (!baked) {
        panic("{who}: the {dev} driver could not bake the model - its chain declined a model the load handed it")
    }
    var inscope dropped <- [for (c in consumed); c; where !has_value(b.kept, c)]
    dropped |> push_from(["qscales16", "devrows"])
    tower_drop_planes(st, dropped)
    tower_mark_staging_dev(st, dev)
    tower_place_block(st, b)
    let wrote = cache_via_image_staged(st, out, img, tower_dev_tag(lane, dev))
    delete st
    return wrote
}

//! A suite's off-rail mint of a source-form staging `st` into `out` (`#tower-dev-block`): the CPU image where `dev` is `none`, else
//! the flavor `f` registered - a `dev` no driver registered for the family panics, the suite asked for an image nothing serves
def tower_mint_flavor_src(var st : auto(S); var out : auto(T); lane, who : string; dev : TowerDev; f; consumed : array<string>) {
    if (dev == TowerDev.none) {
        cache_via_image_staged(st, out, "", lane)
        return
    }
    tower_flavor_registered(f, dev, who)
    tower_mint_src(st, out, "", lane, who, dev, f.bake, consumed)
}

//! the staging's meta - the field carrying an image mapping - copied into `v` with every plane of `v` bound over the staging's
//! same-named array, a nested tower's byte group's too: the model a source-form bake reads, borrowing the staging
def private tower_served_view(st : auto(S); var v : auto(T)) {
    apply(st) $ [unused_argument(sname)] (sname : string; sfield) {
        static_if (typeinfo safe_has_field < image_map > (sfield)) {
            v := sfield
        }
    }
    apply(st) $(sname : string; sfield) {
        static_if (typeinfo is_array(sfield)) {
            static_if (!typeinfo is_string(sfield[0])) {
                tower_view_named(v, sname, sfield)
            }
        } static_elif (typeinfo safe_has_field < image_planes > (sfield)) {
            apply(sfield) $(iname : string; ifield) {
                static_if (typeinfo is_array(ifield)) {
                    apply(v) $(mname : string; var mfield) {
                        static_if (typeinfo safe_has_field < image_map > (mfield)) {
                            if (mname == sname) {
                                tower_view_named(mfield, iname, ifield)
                            }
                        }
                    }
                }
            }
        }
    }
}

//! `src`'s `q` / `s16` bound over a nested tower's byte group's source form (`qblob` / `qscales16`: whisper's encoder, qwen3a's core)
def private tower_src_nested(st : auto(S); var src : TowerSrc) {
    apply(st) $ [unused_argument(sname)] (sname : string; sfield) {
        static_if (typeinfo safe_has_field < image_planes > (sfield)) {
            static_if (typeinfo safe_has_field < qscales16 > (sfield)) {
                plane_view(src.q, sfield.qblob)
                plane_view(src.s16, sfield.qscales16)
            }
        }
    }
}

//! the plane `name` of `m` bound over `arr` where its elements are `arr`'s
def private tower_view_named(var m; name : string; arr : array<auto(ET)>) {
    apply(m) $(mname : string; var mfield) {
        static_if (typeinfo safe_has_field < borrowed_plane > (mfield)) {
            if (mname == name && typeinfo sizeof(*mfield.p) == typeinfo sizeof(arr[0])) {
                plane_view(mfield, arr)
            }
        }
    }
}

//! every array of the staging named in `names` - a nested tower's byte group's as `<group>.<plane>` - emptied
def private tower_drop_planes(var st; names : array<string>) {
    apply(st) $(sname : string; var sfield) {
        static_if (typeinfo is_array(sfield)) {
            if (has_value(names, sname)) {
                delete sfield
            }
        } static_elif (typeinfo safe_has_field < image_planes > (sfield)) {
            apply(sfield) $(iname : string; var ifield) {
                static_if (typeinfo is_array(ifield)) {
                    if (has_value(names, "{sname}.{iname}")) {
                        delete ifield
                    }
                }
            }
        }
    }
}

//! the staging's meta field marked with the flavor `dev`
def private tower_mark_staging_dev(var st; dev : TowerDev) {
    apply(st) $ [unused_argument(name)] (name : string; var field) {
        static_if (typeinfo safe_has_field < image_map > (field)) {
            tower_mark_dev(field, dev)
        }
    }
}

let TOWER_KQ_MIXED = -1   //! a kq lane's `kq_fmt` where its K-quant seats mix

//! a float disk type: a tensor the kq lane holds no plane of its own for
def tower_float_type(gt : int) : bool => gt == GGML_TYPE_F32 || gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16

//! the seats' one K-quant member (a `KqFmt` slot), `q8` where every seat is Q8_0, TOWER_KQ_MIXED where the K-quant seats mix
def tower_kq_lane_fmt(seats : array<int64>) : int {
    var fmt = int(KqFmt.q8)
    for (s in range64(long_length(seats) / TOWER_SEAT_WORDS)) {
        let f = int(seats[s * TOWER_SEAT_WORDS])
        continue if (f == int(KqFmt.q8))
        if (fmt == int(KqFmt.q8)) {
            fmt = f
        } elif (fmt != f) {
            return TOWER_KQ_MIXED
        }
    }
    return fmt
}

//! a kq lane's name off its `kq_fmt`: its one K-quant member's disk type, `kq` where the members mix
def tower_kq_lane_name(kq_fmt : int) : string => kq_fmt != TOWER_KQ_MIXED ? "{kq_fmt_of_slot(kq_fmt)}" : "kq"

//! The format a kq-lane seat serves tensor `name` in on a `width`-wide row: a superblock K-quant format or Q8_0 as stored, and
//! with `floats_q8` the q8 slot for a float tensor the lane quantizes; any other type panics under `who`, `pin` the knob that dequantizes it
def tower_kq_seat_fmt(m : GGUFMeta; name : string; width : int64; floats_q8 : bool; who, pin : string) : KqFmt {
    let gt = gguf_tensor_type(m, name)
    return KqFmt.q8 if (floats_q8 && tower_float_type(gt))
    let f = kq_fmt_row_ok(kq_fmt_of(gt), width)   // the tag kq_tag reads, without its q8-rail demotion note: the lane refuses a demoted row
    let served = f == KqFmt.q8 ? gt == GGML_TYPE_Q8_0 : (kq_sb(f) && f != KqFmt.nv4)
    if (!served) {
        panic("{who}: '{name}' is {ggml_type_name(gt)} on a {width}-wide row (tagged {f}), which the kq lane has no seat for - the superblock formats and Q8_0 serve as their own planes; pin a lane ({pin}) to dequantize it")
    }
    return f
}

//! a kq lane's fill cursors: the Q8_0 planes' next element, the K-quant planes' next quant and scale bytes
struct TowerKqCursor {
    q8 : int64
    kq : int64
    ks : int64
}

//! the seat a GEMM of `n` elements in format `f` takes at `cur`, which moves past it: Q8_0 elements, or K-quant quant and scale
//! bytes on the format's own strides - a carrier mixing members leaves the cursors off the next one's
def tower_kq_seat_take(var cur : TowerKqCursor; f : KqFmt; n : int64) : TowerGemmSeat {
    if (f == KqFmt.q8) {
        let s = TowerGemmSeat(fmt = f, qoff = cur.q8, soff = cur.q8 / KQ_B32_ELEMS)
        cur.q8 += n
        return s
    }
    let nsb = n / kq_elems(f)
    cur.kq = round_up(cur.kq, kq_qsb(f))
    cur.ks = round_up(cur.ks, kq_sbytes(f, kq_sgroup(f)))
    let s = TowerGemmSeat(fmt = f, qoff = cur.kq, soff = cur.ks)
    cur.kq += nsb * kq_qsb(f)
    cur.ks += kq_sbytes(f, nsb)
    return s
}

//! A kq-lane seat's tensor into its planes: K-quant blocks transcoded into `kq` / `ks` (repacked where `rep_kq`), Q8_0 blocks
//! moved into `qblob` / `qscales`, a float tensor quantized there (both repacked where `rep_q8`)
[mint_only(description = "this converts a kq-lane seat's tensor into its K-quant or Q8_0 planes, repacked for the backend")]
def tower_kq_seat_fill(m : GGUFMeta; b : array<uint8> | #; name : string; s : TowerGemmSeat; width, n : int64; rep_q8, rep_kq : bool;
                       var qblob : array<int8>; var qscales : array<float>; var kq, ks : array<uint8>; @scratch var wscratch : array<float>; who : string) {
    if (s.fmt != KqFmt.q8) {
        gguf_transcode_kq_at(m, b, name, s.fmt, kq, ks, s.qoff, s.soff, n)
        if (rep_kq) {
            unsafe {
                repack_kq_weight_at(kq_schema_id(s.fmt), addr(kq[s.qoff]), addr(ks[s.soff]), width, n / width)
            }
        }
        return
    }
    tower_read_gemm_q8_laid(m, b, name, qblob, qscales, wscratch, s.qoff, width, n, rep_q8, who)
}

//! A kq-lane seat's tensor into a GPU flavor's source form (`TowerSrc`): K-quant blocks transcoded in disk order into `kq` /
//! `ks`, a Q8_0 or float tensor into `q` / `s16` (`tower_read_gemm_q8`)
def tower_kq_seat_src(m : GGUFMeta; b : array<uint8> | #; name : string; s : TowerGemmSeat; n : int64; var q : array<int8>; var s16 : array<uint16>;
                      var kq, ks : array<uint8>; @scratch var wscratch, sscratch : array<float>; who : string) {
    if (s.fmt != KqFmt.q8) {
        gguf_transcode_kq_at(m, b, name, s.fmt, kq, ks, s.qoff, s.soff, n)
    } else {
        tower_read_gemm_q8(m, b, name, q, s16, wscratch, sscratch, s.qoff, n, who)
    }
}

//! The kq lane's members by name from the format slots a chain holds: the K-quant members in slot order, `q8` last where
//! Q8_0 seats ride beside them, `+`-joined - a decline's words.
[cold_path]
def tower_kq_members_of(kq_fmts : uint; has_q8 : bool) : string {
    var names <- [for (fmt in range(KQ_FMT_COUNT)); "{kq_fmt_of_slot(fmt)}"; where(kq_fmts & (1u << uint(fmt))) != 0u]
    if (has_q8) {
        names |> push("q8")
    }
    return join(names, "+")
}
