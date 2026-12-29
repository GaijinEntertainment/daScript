options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require ?vulkan vulkan
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan dasllama/dasllama_vulkan_classes
require ?vulkan _vkd_oracles
require ?vulkan _vk_codec_attn
require dasllama/dasllama_gpu_kernels_discrete   // FA_LAZY_M, FA_MAX_BIAS: `lazy_moves` reads them in every build
require _kv_codec_oracles   // nolint:STYLE030,LINT019 — the codec oracles, read under the vulkan static_if, unused in the darwin world
require _compares
require dasllama/dasllama_common
require daslib/f16_cvt   // nolint:STYLE030,LINT019 — used only inside the vulkan static_if arms; the no-vulkan lane sees it unused
require daslib/algorithm   // nolint:STYLE030,LINT019 — the row sorts, read under the vulkan static_if, unused in the darwin world
require math   // nolint:STYLE030,LINT019 - used only inside the vulkan static_if arms (a build without the module drops them)

//! The Vulkan K/V mirror's quant codecs - q8_0, tq4 and nvfp4 - against the CPU cache's own codec (a Vulkan device, else the
//! cells skip): the stores' bytes against `kv_store_row`, every byte outside the stored rows left at its fill; the decode
//! attention's codec stamps and an indexer layer's pick-list stamps against the CPU attention over the rows `kv_load_row`
//! reads back, on every path the pass has; the prompt's flash tiles (the cm2 flash features, or KHR cooperative matrices at
//! subgroup 32, else those cells skip) and its chunked attention (the workgroup memory its tiles take, else that cell skips)
//! against that CPU attention; tq4's un-rotation against
//! `tq4_unrotate_batch`.

//! a q8_0 store cell's compares: the mirror bytes the CPU cache's codec over `sr`'s rows, a block scale past the half range clamped
def private q8_store_checks(t : T?; tag : string; sr : StoreRows; mir_bytes : int; got_k, got_v : array<uint8>) {
    var want_k <- codec_want(KVDtype.q8_0, sr.k, sr.blocks, mir_bytes, KS_KVD)
    var want_v <- codec_want(KVDtype.q8_0, sr.v, sr.blocks, mir_bytes, KS_KVD)
    t |> equal(clamp_inf_scales(want_k, KVDtype.q8_0), 1, "{tag}: the K fixture's one block past the half range reaches the scale clamp")
    t |> equal(clamp_inf_scales(want_v, KVDtype.q8_0), 1, "{tag}: the V fixture's one block past the half range reaches the scale clamp")
    check_exact(t, "{tag}, K vs the CPU cache's bytes (a scale past the half range clamped)", got_k, want_k)
    check_exact(t, "{tag}, V vs the CPU cache's bytes (a scale past the half range clamped)", got_v, want_v)
    t |> equal(int(int8(got_k[sr.blocks[0] * block_bytes(KVDtype.q8_0) + 2 + 5])), -127, "{tag}: the block's negative maximum quantizes to -127")
    delete want_k
    delete want_v
}

//! one store arm of codec `kv` (q8_0 or nvfp4): the token stamp (rows at their token blocks' positions, two regions) or the
//! window stamp (rows from `pos0`), every mirror byte against the CPU cache's codec
def private codec_store_arm(t : T?; kv : KVDtype; window : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nv4 = kv == KVDtype.nvfp4
        let kvd = nv4 ? NV4_KS_KVD : KS_KVD
        let pos0 = 4
        var st <- nv4 ? nv4_ks_staged() : ks_staged()
        var sr <- store_rows(kv, kvd, st, window, pos0)
        let wgs = int64((kvd * KS_ROWS + 255) / 256)   // a lane an element, the driver's own count
        let tag = "kv_{nv4 ? "nv4" : "q8"}_store{window ? "_b rows from pos0" : " rows at their token positions"}"
        let mir_bytes = mirror_bytes(kv, 2 * KS_POS_PER_REGION * kvd / 32)
        with_cell_planes() $(var cp : CellPlanes) {
            let planes = fixed_array(cp |> in_(sr.k), cp |> in_(sr.v), cp |> out_words(int64(mir_bytes), MIRROR_FILL),
                cp |> out_words(int64(mir_bytes), MIRROR_FILL), cp |> in_plain(sr.toks))
            let pw = fixed_array(planes[0], planes[1], planes[2], planes[3])
            var s = (window ? (nv4 ? cp |> cls_set(pw, @@set_kv_nv4_store_b_cls) : cp |> cls_set(pw, @@set_kv_q8_store_b_cls))
                : (nv4 ? cp |> cls_set(planes, @@set_kv_nv4_store_cls) : cp |> cls_set(planes, @@set_kv_q8_store_cls)))
            var pa = KvQStoreArgs(kvd = uint(kvd), rows = uint(KS_ROWS), layerbase = uint(layer_base(kv)), pos0 = uint(pos0))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (nv4 && window) {
                    enc_kv_nv4_store_b_cls(raw, h, s, pa, wgs)
                } elif (nv4) {
                    enc_kv_nv4_store_cls(raw, h, s, pa, wgs)
                } elif (window) {
                    enc_kv_q8_store_b_cls(raw, h, s, pa, wgs)
                } else {
                    enc_kv_q8_store_cls(raw, h, s, pa, wgs)
                }
            }
            var got_k <- cp |> plane_as(planes[2], type<uint8>, mir_bytes)
            var got_v <- cp |> plane_as(planes[3], type<uint8>, mir_bytes)
            if (nv4) {
                nv4_store_checks(t, tag, sr, mir_bytes, got_k, got_v)
            } else {
                q8_store_checks(t, tag, sr, mir_bytes, got_k, got_v)
            }
            delete got_k
            delete got_v
        }
        delete sr
    }
}

[test(description = "The block codec the stamps are built at stays its users' while one of them reads rows in it: another user is taken in the same codec and refused in another, till the first lets go")]
def test_vkc_codec_users(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let before = vkd_kv_codec()
        let (q8, nv4) = (fa_codec_of(KVDtype.q8_0), fa_codec_of(KVDtype.nvfp4))
        t |> success(vkd_take_kv_codec(11ul, q8), "the first user")
        t |> success(vkd_take_kv_codec(12ul, q8), "another in the same codec")
        t |> success(!vkd_take_kv_codec(12ul, nv4), "another in another codec")
        t |> equal(vkd_kv_codec(), q8)
        vkd_drop_kv_codec(11ul)
        t |> success(vkd_take_kv_codec(12ul, nv4), "with the first gone")
        t |> equal(vkd_kv_codec(), nv4)
        vkd_drop_kv_codec(12ul)
        vkd_set_kv_codec(before)
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "The q8_0 K/V store writes the CPU cache codec bytes bit for bit at token rows over two regions and at window rows off an odd layer base, other bytes left at fill, a past-half-range scale clamped")]
def test_vkc_q8_store(t0 : T?) {
    t0 |> run("the q8_0 K/V store == the CPU cache's bytes, at token rows and at window rows; a block scale past the half range clamped") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !(ensure_kv_q8_store_cls() && ensure_kv_q8_store_b_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            codec_store_arm(t, KVDtype.q8_0, false)
            codec_store_arm(t, KVDtype.q8_0, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The nvfp4 K/V store writes the CPU cache codec bytes bit for bit at token rows over two regions and at window rows off an even layer base past zero - a sub-block past the scale range saturated at 0x7E, an all-zero sub-block at the scale floor, a negative maximum at nibble -6 - and every byte outside the stored rows left at its fill")]
def test_vkc_nv4_store(t0 : T?) {
    t0 |> run("the nvfp4 K/V store == the CPU cache's bytes, at token rows and at window rows") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !(ensure_kv_nv4_store_cls() && ensure_kv_nv4_store_b_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            codec_store_arm(t, KVDtype.nvfp4, false)
            codec_store_arm(t, KVDtype.nvfp4, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private TQ_ROWS = 2
let private TQ_POS_PER_REGION = 9

//! One tq4 store arm at head width `hs`: `nqh` q heads rotated in place, `nkh` K and V heads rotated and quantized - at their
//! token rows (two regions), or under `window` from `pos0`. K's first head of row 1 and V's last sit past the half range.
def private tq_store_arm(t : T?; hs, nqh, nkh : int; window : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let qd = max(nqh, 1) * hs   // a dispatch with no q head still binds a q plane, and one with no K head the staged planes
        let kvd = max(nkh, 1) * hs
        let nblk = kvd / 32
        let pos0 = 3
        let tag = "kv_tq4_store{window ? "_b" : ""} hs {hs}, {nqh} q heads, {nkh} k/v heads"
        var signs <- tq4_sign_row()
        var q <- row_fill(TQ_ROWS * qd, 41, 3, 0.05, 1.8, 73)
        var kf <- row_fill(TQ_ROWS * kvd, 37, 11, 0.071, 3.3)
        var vf <- row_fill(TQ_ROWS * kvd, 29, 5, 0.043, 2.0, 89)
        for (i in range(32)) {
            vf[32 + i] = 0.0   // an all-zero block: the quantizer's zero-scale edge
        }
        for (i in range(hs)) {
            kf[kvd + i] *= PAST_HALF_RANGE
            vf[2 * kvd - hs + i] *= PAST_HALF_RANGE
        }
        var toks : array<TokMeta>
        toks |> resize(TQ_ROWS)
        toks[0].pos = 4u
        toks[1].pos = 2u
        toks[1].mirbase = uint(TQ_POS_PER_REGION * nblk)
        let mir_bytes = mirror_bytes(KVDtype.tq4, 2 * TQ_POS_PER_REGION * nblk)
        var blocks <- [for (r in range(TQ_ROWS)); ODD_LAYERBASE + (window ? (pos0 + r) * nblk : int(toks[r].mirbase) + int(toks[r].pos) * nblk)]
        var want_q <- nqh > 0 ? tq4_rotated(q, TQ_ROWS, qd, hs, signs) : clone_to_move(q)
        var kr <- tq4_rotated(kf, TQ_ROWS, kvd, hs, signs)
        var vr <- tq4_rotated(vf, TQ_ROWS, kvd, hs, signs)
        var stored <- [for (b in blocks); b; where nkh > 0]   // the blocks a K head lands at: none on a dispatch that stores no row
        var want_k <- codec_want(KVDtype.tq4, kr, stored, mir_bytes, kvd)
        var want_v <- codec_want(KVDtype.tq4, vr, stored, mir_bytes, kvd)
        t |> success(nkh == 0 || clamp_inf_scales(want_k, KVDtype.tq4) > 0, "{tag}: the K fixture's head past the half range reaches the scale clamp")
        t |> success(nkh == 0 || clamp_inf_scales(want_v, KVDtype.tq4) > 0, "{tag}: the V fixture's head past the half range reaches the scale clamp")
        delete stored
        with_cell_planes() $(var cp : CellPlanes) {
            let qp = cp |> io_(q)
            let kp = cp |> in_(kf)
            let vp = cp |> in_(vf)
            let km = cp |> out_words(int64(mir_bytes), MIRROR_FILL)
            let vm = cp |> out_words(int64(mir_bytes), MIRROR_FILL)
            let sp = cp |> in_(signs)
            let tp = cp |> in_plain(toks)
            var s = (window ? cp |> cls_set(fixed_array(qp, kp, vp, km, vm, sp), @@set_kv_tq4_store_b_cls)
                : cp |> cls_set(fixed_array(qp, kp, vp, km, vm, sp, tp), @@set_kv_tq4_store_cls))
            var pa = KvTqStoreArgs(kvd = uint(kvd), hs = uint(hs), layerbase = uint(ODD_LAYERBASE), pos0 = uint(pos0),
                nqh = uint(nqh), nkh = uint(nkh), qrow = uint(qd), qstride = uint(hs), inv_sqrt_hs = 1.0 / sqrt(float(hs)))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (window) {
                    enc_kv_tq4_store_b_cls(raw, h, s, pa, int64(TQ_ROWS * (nqh + 2 * nkh)))
                } else {
                    enc_kv_tq4_store_cls(raw, h, s, pa, int64(TQ_ROWS * (nqh + 2 * nkh)))
                }
            }
            var got_q <- cp |> plane_run(qp)
            var got_k <- cp |> plane_as(km, type<uint8>, mir_bytes)
            var got_v <- cp |> plane_as(vm, type<uint8>, mir_bytes)
            check_rows(t, "{tag}: the q rows{nqh > 0 ? " rotated in place vs the CPU rotation" : " left alone"}", got_q, want_q, BAR_EXACT, qd, hs)
            if (nqh > 0) {
                t |> success(check_count(got_q, q, BAR_EXACT) > 0, "{tag} control: the rotation moves the q rows off their input")
            }
            check_exact(t, "{tag}: the K rows vs the CPU rotation and cache bytes (a scale past the half range clamped)", got_k, want_k)
            check_exact(t, "{tag}: the V rows vs the CPU rotation and cache bytes (a scale past the half range clamped)", got_v, want_v)
            delete got_q
            delete got_k
            delete got_v
        }
        delete signs
        delete q
        delete kf
        delete vf
        delete toks
        delete blocks
        delete want_q
        delete kr
        delete vr
        delete want_k
        delete want_v
    }
}

[test(description = "The tq4 K/V store rotates q in place and stores K and V bit for bit as the CPU rotation and tq4 codec at heads of 32 to 512, token and window rows, and a shared-KV dispatch that stores nothing")]
def test_vkc_tq4_store(t0 : T?) {
    t0 |> run("the tq4 K/V store == the CPU rotation and the CPU cache's bytes, the q rows rotated in place, at token rows and at window rows") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !(ensure_kv_tq4_store_cls() && ensure_kv_tq4_store_b_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            tq_store_arm(t, 64, 4, 2)
            tq_store_arm(t, 128, 2, 1)
            tq_store_arm(t, 512, 1, 1)   // the wide head: a thread's second element
            tq_store_arm(t, 32, 3, 3)    // one block a head
            tq_store_arm(t, 64, 4, 0)    // a shared-KV layer: q rotates, nothing stores
            tq_store_arm(t, 64, 4, 2, true)
            tq_store_arm(t, 64, 0, 2, true)   // the NextN head's prompt warm: no q head to rotate
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The decode attention q8_0 codec stamps match the CPU attention over the dequantized mirror rows within 1e-4 relative on every path of the pass, the oracle over the unquantized rows missing")]
def test_vkc_q8_da_attn(t0 : T?) {
    t0 |> run("the decode attention's q8_0 stamps == the CPU attention over the dequantized mirror rows, on every path of the pass") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !kv_codec_cls_ensure(KVDtype.q8_0)) {
                t |> skip("no Vulkan device")
                return
            }
            codec_attn_arms(t, KVDtype.q8_0)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The decode attention tq4 codec stamps match the CPU attention over the dequantized rotated rows within 1e-4 relative on every path of the pass, the oracle over the unrotated query missing")]
def test_vkc_tq4_da_attn(t0 : T?) {
    t0 |> run("the decode attention's tq4 stamps == the CPU attention over the dequantized rotated rows, on every path of the pass") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !kv_codec_cls_ensure(KVDtype.tq4)) {
                t |> skip("no Vulkan device")
                return
            }
            codec_attn_arms(t, KVDtype.tq4)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The decode attention nvfp4 codec stamps (four- and two-head slabs, split rows, the sink stamp, heads of 64 to 512) match the CPU attention over the dequantized mirror rows under the float query within 1e-4 relative on every path of the pass, the oracle over the unquantized rows and the one under the query rounded through the codec missing")]
def test_vkc_nv4_da_attn(t0 : T?) {
    t0 |> run("the decode attention's nvfp4 stamps == the CPU attention over the dequantized mirror rows under the float query, on every path of the pass") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !kv_codec_cls_ensure(KVDtype.nvfp4)) {
                t |> skip("no Vulkan device")
                return
            }
            codec_attn_arms(t, KVDtype.nvfp4)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The indexer layer's pick-list stamps over the q8_0, tq4 and nvfp4 mirrors match the CPU attention over the listed blocks within 1e-4 relative - every block listed the codec's plain stamp bit for bit, sparse and few-block lists whole and in pieces, rows of their own lists, unfinished blocks of one and three keys - tq4's rows un-rotated after it as the driver runs them; the oracle over every key, over each row's first keys in order, without the unfinished block, over the unquantized rows or the unrotated query, and the runs with a row's token-block count moved by one all miss")]
def test_vkc_da_attn_qsa(t0 : T?) {
    t0 |> run("a block-codec mirror's pick-list stamp == the CPU attention over the blocks the rows' lists name plus the unfinished block") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let codecs = fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)
            var built = vk_moe_init()
            for (kv in codecs) {
                built = built && kv_codec_cls_ensure(kv) && da_attn_qsa_ensure(kv)
            }
            if (!built) {
                t |> skip("no Vulkan device")
                return
            }
            for (kv in codecs) {
                codec_qsa_arms(t, kv)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! A block-codec flash stamp's arm: 4 query heads of `hs` over two K/V heads, 77 rows behind 64 keys
struct private FlashArm {
    hs : int
    window : int = 0
    ring : int = 0
    cap : float = 0.0
    gated : bool = false
    sink : bool = false
    wide : bool = false
    loud : bool = false        //! q and K wide enough that a score passes the running max by more than a half float's weights hold
    past_half : bool = false   //! one K value a head past the half range
}

let private FL_HEADS = 4
let private FL_KV_MUL = 2
let private FL_ROWS = 77
let private FL_W0 = 64

let private FL_TAIL = 128 - FL_ROWS   //! the widest tile's rows past the pass's: the out planes carry them under the sentinel
let private FL_PAST_KEY = 3          //! the key whose value a past-half arm lifts

//! the times a KHR block tile's running max moves after its first step over the fixture: the tile's own walk - `bc` keys a step over
//! a tile of `tile` rows, the start step off the workgroup's index, back on every other workgroup - with the lazy rule
def private lazy_moves(q, k : array<float>; hs, kvd : int; scale : float) : int {
    let bc = hs == 512 ? 16 : 32
    let tile = hs == 512 ? 32 : 64
    var moves = 0
    for (r in range(FL_ROWS)) {
        let qt = r / tile
        let kend = FL_W0 + min((qt + 1) * tile, FL_ROWS)
        let steps = (kend + bc - 1) / bc
        for (hh in range(FL_HEADS)) {
            var at = min(steps - 1, int(fract(float(qt * FL_HEADS + hh) * 0.618034) * float(steps)))
            let back = ((hh ^ qt) & 1) != 0
            var m = -3.0e38
            for (_ in range(steps)) {
                var top = -3.0e38
                for (j in range(at * bc, min((at + 1) * bc, FL_W0 + r + 1))) {
                    var dot = 0.0
                    for (i in range(hs)) {
                        dot += q[(r * FL_HEADS + hh) * hs + i] * k[j * kvd + (hh / FL_KV_MUL) * hs + i]
                    }
                    top = max(top, dot * scale)
                }
                moves += m > -1.0e37 && top > m + FA_LAZY_M ? 1 : 0
                m = m < -1.0e37 || top > m + FA_LAZY_M ? max(m, top + FA_MAX_BIAS) : m
                at = back ? (at == 0 ? steps - 1 : at - 1) : (at + 1) % steps
            }
        }
    }
    return moves
}

//! sets every row's and head's q at the past-half element to 0.25 of alternating sign, so `past_half_margin` holds by construction
def private saturate_past_q(var q : array<float>; qhs : int) {
    for (r in range(FL_ROWS)) {
        for (hh in range(FL_HEADS)) {
            q[(r * FL_HEADS + hh) * qhs + 5] = ((r + hh) & 1) == 0 ? 0.25 : -0.25
        }
    }
}

//! how far the past-half key's score passes every other score of a row, both ways, once the device has landed its K value an eighth
//! under the half range's edge and the CPU at the edge: past 30 its softmax weight is 1 or 0 on both sides, so the eighth cannot
//! move an output past the bar
def private past_half_margin(q, k : array<float>; hs, qhs, kvd : int; scale : float) : float {
    var margin = 3.0e38
    for (r in range(FL_ROWS)) {
        for (hh in range(FL_HEADS)) {
            let qo = (r * FL_HEADS + hh) * qhs
            let ko = (hh / FL_KV_MUL) * hs
            var far = 0.0
            for (j in range(FL_W0 + r + 1)) {
                var dot = 0.0
                for (i in range(hs)) {
                    dot += j == FL_PAST_KEY && i == 5 ? 0.0 : q[qo + i] * k[j * kvd + ko + i]
                }
                far = max(far, abs(dot) * scale)
            }
            margin = min(margin, abs(q[qo + 5]) * 65504.0 * 0.875 * scale - 2.0 * far)
        }
    }
    return margin
}

def private flash_arm_tag(khr : bool; kv : KVDtype; arm : FlashArm) : string {
    let form = "{arm.gated ? " gated" : ""}{arm.wide ? " wide" : ""}{arm.sink ? " sink" : ""}{arm.cap != 0.0 ? " cap" : ""}{arm.loud ? " loud" : ""}{arm.past_half ? " past half" : ""}"
    return "{khr ? "fa_khr" : "fa_cm2"} {kv} hs {arm.hs}{form} window {arm.window} ring {arm.ring}"
}

//! the K and V rows of a cell: what the codec holds of them (`k_mirror`, `v_mirror`, a layer base in, a ring laid), and the
//! rows the CPU reads back (`k_rows`, `v_rows`), a K value past the half range at its edge, where the device's capped block scale lands it within an eighth
struct private ArmRows {
    k_mirror : array<uint8>
    v_mirror : array<uint8>
    k_rows : array<float>
    v_rows : array<float>
    clamped : int
}

def private arm_rows(kv : KVDtype; kvd, kpos, ring : int; loud : bool; past_hs : int = 0) : ArmRows {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let kpad = kpos + FA_MIRROR_SLACK_ROWS
        var kf <- row_fill(kpos * kvd, 17, 0, loud ? 0.15 : 0.03, loud ? 7.0 : 1.4, 97)
        var vf <- row_fill(kpos * kvd, 53, 0, 0.04, 1.7, 89)
        if (past_hs != 0) {
            for (kvh in range(kvd / past_hs)) {
                kf[FL_PAST_KEY * kvd + kvh * past_hs + 5] = 9.0e4
            }
        }
        kf |> resize(kpad * kvd)
        vf |> resize(kpad * kvd)
        for (i in range(kpos * kvd, kpad * kvd)) {
            kf[i] = 2000.0
            vf[i] = 2000.0
        }
        var km <- codec_mirror_of_stored(kv, ring_laid_rows(kf, 1, kpad, kpos, kvd, ring, 0, 2000.0), kpad, kvd, layer_base(kv))
        var vm <- codec_mirror_of_stored(kv, ring_laid_rows(vf, 1, kpad, kpos, kvd, ring, 0, 2000.0), kpad, kvd, layer_base(kv))
        if (ring == 0) {   // a ring's rows past it keep the 2000.0 fill, so its control reads finite rows
            nan_past_rows(km.bytes, kv, layer_base(kv), kpos, kvd)
            nan_past_rows(vm.bytes, kv, layer_base(kv), kpos, kvd)
        }
        var kd <- codec_mirror_of_stored(kv, kf, kpad, kvd, 0)
        var vd <- codec_mirror_of_stored(kv, vf, kpad, kvd, 0)
        let clamped = length([for (v in kd.deq); v; where abs(v) > 65504.0])
        for (v in kd.deq) {
            v = clamp(v, -65504.0, 65504.0)
        }
        delete kf
        delete vf
        return <- ArmRows(k_mirror <- km.bytes, v_mirror <- vm.bytes, k_rows <- kd.deq, v_rows <- vd.deq, clamped = clamped)
    } else {
        return <- ArmRows()
    }
}

//! the flash stamp over codec `kv`'s mirror, f32 and f16 out, against the CPU attention over the rows `kv_load_row` reads back; an
//! unringed mirror's rows past the keys are NaN
def private flash_arm(t : T?; khr : bool; kv : KVDtype; arm : FlashArm) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let hs = arm.hs
        let tag = flash_arm_tag(khr, kv, arm)
        let capped = arm.cap != 0.0
        let loud = capped || arm.loud
        let qhs = arm.gated ? 2 * hs : hs
        let qrow = FL_HEADS * qhs
        let qd = FL_HEADS * hs
        let kvd = FL_HEADS / FL_KV_MUL * hs
        let scale = hs == 256 ? 0.0625 : 0.125
        var qh <- row_fill(FL_ROWS * qrow, 41, 0, loud ? 0.25 : 0.05, loud ? 9.0 : 1.8, 73)
        if (arm.past_half) {
            saturate_past_q(qh, qhs)
        }
        let m <- arm_rows(kv, kvd, FL_W0 + FL_ROWS, arm.ring, loud, arm.past_half ? hs : 0)
        t |> equal(m.clamped > 0, arm.past_half, "{tag}: the fixture's K rows pass the half range where the arm says so ({m.clamped} values)")
        if (arm.past_half) {
            let margin = past_half_margin(qh, m.k_rows, hs, qhs, kvd, scale)
            t |> success(margin > 30.0, "{tag}: the past-half key's score passes every other by more than 30 in every row ({margin})")
        }
        if (arm.loud && khr) {
            let moves = lazy_moves(qh, m.k_rows, hs, kvd, scale)
            t |> success(moves > 0, "{tag}: the running max moves after a row's first step ({moves} times)")
        }
        let sinkh <- [for (hh in range(FL_HEADS)); 0.45 * float(hh) - 0.3]
        let nosink : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> in_(qh)
            let pk = cp |> in_plain(m.k_mirror)
            let pv = cp |> in_plain(m.v_mirror)
            let py = cp |> out_(FL_ROWS * qd, 0, FL_TAIL * qd)
            let py16 = cp |> out_words(int64((FL_ROWS + FL_TAIL) * qd) * 2l, NAN_HALF_PAIR)
            let psink = cp |> in_(sinkh)
            var s = fa_cell_set(cp, khr, arm.sink, fixed_array(pq, pk, pv, py), psink)
            var s16 = fa_cell_set(cp, khr, arm.sink, fixed_array(pq, pk, pv, py16), psink)
            var pc = FaArgs(rows = uint(FL_ROWS), w0 = uint(FL_W0), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(FL_KV_MUL), kvbase = uint(layer_base(kv)),
                scale = scale, cap = arm.cap, window = uint(arm.window), ring = uint(arm.ring), qstride = uint(qrow), qhs = uint(qhs))
            let wgs = fa_stamp_wgs(khr, int64(FL_HEADS), int64(FL_ROWS), arm.wide, int64(hs))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                fa_stamp_enc(khr, int64(hs), arm.gated, capped, arm.sink, false, raw, h, s, pc, wgs, false, arm.wide, true)
                fa_stamp_enc(khr, int64(hs), arm.gated, capped, arm.sink, true, raw, h, s16, pc, wgs, false, arm.wide, true)
            }
            let got <- cp |> plane_run(py)
            let got16 <- [for (v in cp |> plane_as(py16, type<float16>, FL_ROWS * qd)); float(v)]
            let want <- fa_oracle(qh, m.k_rows, m.v_rows, FL_ROWS, FL_W0, FL_HEADS, hs, FL_KV_MUL, kvd, scale, arm.window, arm.gated, arm.sink ? sinkh : nosink, arm.cap)
            check_rows(t, "{tag} vs the CPU attention over the dequantized rows", got, want, BAR_APPROX, qd, hs)
            check_rows(t, "{tag} f16 out vs the f32 stamp", got16, got, BAR_APPROX, qd, hs)
            let moved = words_moved(cp |> plane_whole(py), 0, FL_ROWS * qd)
            let moved16 = words_moved(cp |> plane_whole(py16), 0, FL_ROWS * qd / 2, NAN_HALF_PAIR)
            t |> equal(moved.n + moved16.n, 0, "{tag}: the last tile's rows past the pass keep their sentinel ({moved.n} f32 words moved, the first at {moved.first}; {moved16.n} f16 pairs, the first at {moved16.first})")
            var off = pc   // the control: a ring read a position a row, any other mirror with every row a key early
            if (arm.ring != 0) {
                off.ring = 0u
            } else {
                off.w0 = uint(FL_W0 - 1)
            }
            cp |> plane_refill(py)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                fa_stamp_enc(khr, int64(hs), arm.gated, capped, arm.sink, false, raw, h, s, off, wgs, false, arm.wide, true)
            }
            check_exceeds(t, "{tag} control: {arm.ring != 0 ? "the mirror read with no ring" : "every row a key early"}", cp |> plane_run(py), want, BAR_APPROX)
        }
    }
}

let private FLASH_ARMS = fixed_array(
    FlashArm(hs = 64), FlashArm(hs = 64, sink = true), FlashArm(hs = 64, window = 40, sink = true), FlashArm(hs = 64, loud = true),
    FlashArm(hs = 128), FlashArm(hs = 128, window = 40), FlashArm(hs = 128, window = 40, ring = 128), FlashArm(hs = 128, loud = true),
    FlashArm(hs = 256), FlashArm(hs = 256, gated = true), FlashArm(hs = 256, cap = 50.0), FlashArm(hs = 256, window = 40, ring = 128),
    FlashArm(hs = 256, loud = true), FlashArm(hs = 256, past_half = true),
    FlashArm(hs = 512), FlashArm(hs = 512, window = 40, ring = 128), FlashArm(hs = 512, loud = true))

def private flash_arms(t : T?; khr : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        for (kv in fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)) {
            with_kv_codec(kv) {
                for (arm in FLASH_ARMS) {
                    continue if (arm.past_half && kv == KVDtype.nvfp4)   // its scale byte tops out under the half range
                    for (f16 in fixed_array(false, true)) {
                        verify(fa_stamp_ensure(khr, int64(arm.hs), arm.gated, arm.cap != 0.0, arm.sink, f16, false, false, true), "a block-codec flash stamp declined on a flash-capable device")
                    }
                    flash_arm(t, khr, kv, arm)
                }
            }
        }
    }
}

[test(description = "The cm2 flash stamps over q8_0, tq4 and nvfp4 mirrors at heads of 64 to 512 - plain, gated, capped, with sinks, windowed, over a ring, and the 128-row stamps - match the CPU attention over the dequantized rows within 2e-3, f16 out too, the running max moved between steps and a K value past the half range with them, an unringed mirror's rows past the keys NaN; every row a key early and a ring read flat miss")]
def test_vkc_flash_cm2(t0 : T?) {
    t0 |> run("the cm2 flash stamps read a block codec's mirror in place") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !g_gpu.has_coopmat2_fa) {
                t |> skip("no Vulkan device with the cm2 flash-attention trio")
                return
            }
            flash_arms(t, false)
            for (kv in fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)) {
                with_kv_codec(kv) {
                    for (gated in fixed_array(false, true)) {
                        verify(fa_stamp_wide_ensure(gated, true, true), "a wide block-codec flash stamp declined on a flash-capable device")
                        flash_arm(t, false, kv, FlashArm(hs = 256, gated = gated, wide = true))
                    }
                    if (kv != KVDtype.nvfp4) {   // no nvfp4 mirror holds a head off its 64-element group
                        verify(fa_stamp_ensure(false, 96l, false, false, false, false, false, false, true) && fa_stamp_ensure(false, 96l, false, false, false, true, false, false, true), "the head-96 block-codec stamps declined")
                        flash_arm(t, false, kv, FlashArm(hs = 96))
                        flash_arm(t, false, kv, FlashArm(hs = 96, window = 40))
                    }
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The KHR flash stamps over q8_0, tq4 and nvfp4 mirrors at heads of 64, 128, 256 and 512 - plain, gated, capped, with sinks, windowed and over a ring - match the CPU attention over the dequantized rows within 2e-3, f16 out too, the running max moved between steps and a K value past the half range with them, an unringed mirror's rows past the keys NaN; every row a key early and a ring read flat miss")]
def test_vkc_flash_khr(t0 : T?) {
    t0 |> run("the KHR flash stamps read a block codec's mirror in place") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !khr_kq_tile_on()) {
                t |> skip("no Vulkan device with KHR cooperative matrices at subgroup 32")
                return
            }
            flash_arms(t, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the chunked prefill attention over codec `kv`'s mirror against the CPU attention over the dequantized rows, an unringed mirror's
//! rows past the keys NaN: 4 query heads of `hs` over two K/V heads, 77 rows behind 64 keys and two lead rows
def private chunked_arm(t : T?; kv : KVDtype; hs, window, ring : int; gated, past_half : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let lead = 2
        let wide = hs > 256
        let tag = "da_attn_{wide ? "bw" : "b"}_blk {kv} hs {hs}{gated ? " gated" : ""}{past_half ? " past half" : ""} window {window} ring {ring}"
        let qhs = gated ? 2 * hs : hs
        let qrow = FL_HEADS * qhs
        let qd = FL_HEADS * hs
        let kvd = FL_HEADS / FL_KV_MUL * hs
        let scale = hs >= 256 ? 0.0625 : 0.125
        var qh <- row_fill(FL_ROWS * qrow, 41, 0, 0.05, 1.8, 73)
        if (past_half) {
            saturate_past_q(qh, qhs)
        }
        let qfull <- [for (i in range((lead + FL_ROWS) * qrow)); i < lead * qrow ? 2000.0 : qh[i - lead * qrow]]
        let m <- arm_rows(kv, kvd, FL_W0 + FL_ROWS, ring, false, past_half ? hs : 0)
        t |> equal(m.clamped > 0, past_half, "{tag}: the fixture's K rows pass the half range where the arm says so ({m.clamped} values)")
        if (past_half) {
            let margin = past_half_margin(qh, m.k_rows, hs, qhs, kvd, scale)
            t |> success(margin > 30.0, "{tag}: the past-half key's score passes every other by more than 30 in every row ({margin})")
        }
        let nosink : array<float>
        let want <- fa_oracle(qh, m.k_rows, m.v_rows, FL_ROWS, FL_W0, FL_HEADS, hs, FL_KV_MUL, kvd, scale, window, gated, nosink)
        with_cell_planes() $(var cp : CellPlanes) {
            let tile = wide ? 4 : 8
            let p = fixed_array(cp |> in_(qfull), cp |> in_plain(m.k_mirror), cp |> in_plain(m.v_mirror), cp |> out_(FL_ROWS * qd, lead * qd, tile * qd))
            var s = da_attn_b_stamp_set(false, wide, false, gather_planes(cp.dev, p), gather_planes(cp.bytes, p), gather_planes(cp.hazard_bit, p), true)
            var pc = DaAttnBArgs(npos = uint(FL_ROWS), nh = uint(FL_HEADS), kvd = uint(kvd), hs = uint(hs), kv_mul = uint(FL_KV_MUL), kbase = uint(layer_base(kv)),
                vbase = uint(layer_base(kv)), w0 = uint(FL_W0), scale = scale, qhs = uint(qhs), gated = gated ? 1u : 0u, window = uint(window), row0 = uint(lead), ring = uint(ring))
            let wgs = at_attn_tile_wgs(int64(FL_HEADS), int64(FL_ROWS), int64(tile))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                da_attn_b_stamp_enc(false, wide, false, raw, h, s, pc, wgs, true)
            }
            check_rows(t, "{tag} vs the CPU attention over the dequantized rows", cp |> plane_run(p[3]), want, BAR_APPROX, qd, hs)
            let moved = words_moved(cp |> plane_whole(p[3]), lead * qd, (lead + FL_ROWS) * qd)
            t |> equal(moved.n, 0, "{tag}: the lead rows and the rows past the pass keep their sentinel ({moved.n} words moved, the first at {moved.first})")
            var off = pc
            off.w0 = uint(FL_W0 - 1)
            cp |> plane_refill(p[3])
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                da_attn_b_stamp_enc(false, wide, false, raw, h, s, off, wgs, true)
            }
            check_exceeds(t, "{tag} control: every row a key early", cp |> plane_run(p[3]), want, BAR_APPROX)
        }
    }
}

[test(description = "The chunked prefill attention over q8_0, tq4 and nvfp4 mirrors (da_attn_b_blk_cls at heads of 64 to 256, da_attn_bw_blk_cls at 512) - plain, gated, windowed, over a ring and with a K value past the half range - matches the CPU attention over the dequantized rows within 2e-3, an unringed mirror's rows past the keys NaN, every row a key early the control")]
def test_vkc_chunked(t0 : T?) {
    t0 |> run("the chunked attention reads a block codec's mirror in place") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_da_attn_b_cls() || !ensure_da_attn_bw_cls()) {
                t |> skip("no Vulkan device with the chunked attention's workgroup memory")
                return
            }
            for (kv in fixed_array(KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)) {
                with_kv_codec(kv) {
                    verify(da_attn_b_stamp_ensure(false, false, false, true) && da_attn_b_stamp_ensure(false, true, false, true), "a block-codec chunked stamp declined where the f32 one builds")
                    for (hs in fixed_array(64, 128, 256, 512)) {
                        chunked_arm(t, kv, hs, 0, 0, hs == 256, false)
                        chunked_arm(t, kv, hs, 40, 128, false, false)
                    }
                    if (kv != KVDtype.nvfp4) {
                        chunked_arm(t, kv, 128, 0, 0, false, true)
                    }
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private UR_ROWS = 3

//! one un-rotation arm: `nh` heads `hs` wide over `UR_ROWS` rows, gated by the q plane's gate halves when `gated`
def private ur_arm(t : T?; hs, nh : int; gated : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let tag = "kv_tq4_unrot hs {hs}, {nh} heads{gated ? ", gated" : ""}"
        let orow = nh * hs
        let qstride = gated ? 2 * hs : hs
        let qrow = nh * qstride
        var signs <- tq4_sign_row()
        var y <- row_fill(UR_ROWS * orow, 31, 7, 0.06, 2.4, 83)
        var q <- row_fill(UR_ROWS * qrow, 43, 5, 0.05, 2.0, 79)
        var want := y
        tq4_unrotate_batch(want, int64(UR_ROWS), int64(orow), int64(hs), unsafe(addr<float const?>(signs[0])))
        var ungated := want
        if (gated) {
            for (r in range(UR_ROWS)) {
                for (hh in range(nh)) {
                    for (i in range(hs)) {
                        want[r * orow + hh * hs + i] /= 1.0 + exp(-q[r * qrow + hh * qstride + hs + i])
                    }
                }
            }
        }
        with_cell_planes() $(var cp : CellPlanes) {
            let yp = cp |> io_(y)
            let qp = cp |> in_(q)
            let sp = cp |> in_(signs)
            var s = cp |> cls_set(fixed_array(yp, qp, sp), @@set_kv_tq4_unrot_cls)
            var pa = KvTqUnrotArgs(hs = uint(hs), nh = uint(nh), orow = uint(orow), qrow = uint(qrow), qstride = uint(qstride),
                inv_sqrt_hs = 1.0 / sqrt(float(hs)))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_kv_tq4_unrot_cls(raw, h, s, pa, int64(UR_ROWS * nh))
            }
            var got <- cp |> plane_run(yp)
            check_rows(t, "{tag} vs the CPU un-rotation{gated ? " under the gate" : ""}", got, want, gated ? BAR_APPROX : BAR_EXACT, orow, hs)
            t |> success(check_count(got, y, BAR_APPROX) > 0, "{tag} control: the un-rotation moves the rows off their input")
            if (gated) {
                t |> success(check_count(got, ungated, BAR_APPROX) > 0, "{tag} control: the rows before the gate land outside the bar")
            }
            delete got
        }
        delete signs
        delete y
        delete q
        delete want
        delete ungated
    }
}

[test(description = "The tq4 un-rotation kernel equals tq4_unrotate_batch bit for bit at heads of 32, 64 and 512, and under the sigmoid head gate at 128 within 2e-3, the ungated rows missing as control")]
def test_vkc_tq4_unrot(t0 : T?) {
    t0 |> run("the tq4 un-rotation == the CPU un-rotation, bit for bit, and under the head gate") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_kv_tq4_unrot_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            ur_arm(t, 64, 4, false)
            ur_arm(t, 512, 1, false)
            ur_arm(t, 128, 2, true)
            ur_arm(t, 32, 3, false)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}
