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
require _kv_codec_oracles   // nolint:STYLE030,LINT019 — the codec oracles, read under the vulkan static_if, unused in the darwin world
require _compares
require dasllama/dasllama_common
require daslib/f16_cvt   // nolint:STYLE030,LINT019 — used only inside the vulkan static_if arms; the no-vulkan lane sees it unused
require daslib/algorithm   // nolint:STYLE030,LINT019 — the row sorts, read under the vulkan static_if, unused in the darwin world
require math   // nolint:STYLE030,LINT019 - used only inside the vulkan static_if arms (a build without the module drops them)

//! The Vulkan K/V mirror's quant codecs - q8_0, tq4 and nvfp4 - against the CPU cache's own codec (a Vulkan device, else the
//! cells skip): the stores' bytes against `kv_store_row`, every byte outside the stored rows left at its fill; the decode
//! attention's codec stamps and an indexer layer's pick-list stamps against the CPU attention over the rows `kv_load_row`
//! reads back, on every path the pass has; the f16 shadow pass against those rows rounded to half, bit for bit; tq4's
//! un-rotation against `tq4_unrotate_batch`.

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

//! One shadow arm: `SH_MIRROR_POS` positions of `kvd` in the mirror from the codec's `layer_base`, the pass over positions
//! [SH_POS0, SH_POS0 + SH_ROWS). K's first block of the first position read dequantizes past the half range under q8_0 and
//! tq4; an nvfp4 value is 6 x 448 at most, so no half of that codec reaches the clamp.
def private shadow_arm(t : T?; kv : KVDtype; kvd : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let tq4 = kv == KVDtype.tq4
        let nv4 = kv == KVDtype.nvfp4
        let tag = tq4 ? "kv_tq4_shadow" : (nv4 ? "kv_nv4_shadow" : "kv_q8_shadow")
        var kf <- row_fill(SH_MIRROR_POS * kvd, 37, 11, 0.071, 3.3)
        var vf <- row_fill(SH_MIRROR_POS * kvd, 29, 5, 0.043, 2.0, 89)
        for (i in range(32)) {
            kf[SH_POS0 * kvd + i] *= PAST_HALF_VALUES
        }
        var km <- codec_mirror_of_stored(kv, kf, SH_MIRROR_POS, kvd, layer_base(kv))   // the shadow reads blocks, whatever basis their rows are in
        var vm <- codec_mirror_of_stored(kv, vf, SH_MIRROR_POS, kvd, layer_base(kv))
        let halves = SH_MIRROR_POS * kvd
        with_cell_planes() $(var cp : CellPlanes) {
            let planes = fixed_array(cp |> in_plain(km.bytes), cp |> in_plain(vm.bytes),
                cp |> out_words(int64(halves) * 2l, HALF_NAN_PAIR), cp |> out_words(int64(halves) * 2l, HALF_NAN_PAIR))
            var s = tq4 ? cp |> cls_set(planes, @@set_kv_tq4_shadow_cls) : (nv4 ? cp |> cls_set(planes, @@set_kv_nv4_shadow_cls) : cp |> cls_set(planes, @@set_kv_q8_shadow_cls))
            var pa = KvQShadowArgs(kvd = uint(kvd), pos0 = uint(SH_POS0), rows = uint(SH_ROWS), layerbase = uint(layer_base(kv)))
            let wgs = int64((kvd / 32 * SH_ROWS + 255) / 256)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (tq4) {
                    enc_kv_tq4_shadow_cls(raw, h, s, pa, wgs)
                } elif (nv4) {
                    enc_kv_nv4_shadow_cls(raw, h, s, pa, wgs)
                } else {
                    enc_kv_q8_shadow_cls(raw, h, s, pa, wgs)
                }
            }
            var got_k <- cp |> plane_as(planes[2], type<uint16>, halves)
            var got_v <- cp |> plane_as(planes[3], type<uint16>, halves)
            var want_k, want_v : array<uint16>
            want_k |> resize(halves)
            want_v |> resize(halves)
            want_k |> fill(HALF_NAN)
            want_v |> fill(HALF_NAN)
            var clamped = 0
            for (i in range(SH_POS0 * kvd, (SH_POS0 + SH_ROWS) * kvd)) {
                want_k[i] = uint16(f32_to_f16(clamp(km.deq[i], -65504.0, 65504.0)))
                want_v[i] = uint16(f32_to_f16(clamp(vm.deq[i], -65504.0, 65504.0)))
                clamped += (uint(want_k[i]) & 0x7FFFu) == uint(HALF_MAX) ? 1 : 0
            }
            if (nv4) {
                t |> equal(clamped, 0, "{tag}: an nvfp4 value is 6 x 448 at most, inside the half range - no half reads the clamp")
            } else {
                t |> success(clamped > 0, "{tag}: the fixture's block past the half range reaches the clamp ({clamped} halves at 65504)")
            }
            check_exact(t, "{tag} K rows vs the CPU dequant as halves, clamped to the half range", got_k, want_k)
            check_exact(t, "{tag} V rows vs the CPU dequant as halves", got_v, want_v)
            delete got_k
            delete got_v
            delete want_k
            delete want_v
        }
        delete kf
        delete vf
        delete km
        delete vm
    }
}

[test(description = "The q8_0 and tq4 mirror f16 shadow passes equal the CPU dequant rounded to half and clamped at 65504 bit for bit, the rows outside the pass left at their NaN sentinel")]
def test_vkc_shadow(t0 : T?) {
    t0 |> run("a block-codec mirror's f16 shadow == the CPU dequant rounded to half and clamped, bit for bit, the rows outside the pass left alone") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !(ensure_kv_q8_shadow_cls() && ensure_kv_tq4_shadow_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            shadow_arm(t, KVDtype.q8_0, 96)
            shadow_arm(t, KVDtype.tq4, 128)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The nvfp4 mirror's f16 shadow pass equals the CPU dequant rounded to half bit for bit, no half at the clamp, over mirrors of three and two groups a row off an even layer base, the rows outside the pass left at their NaN sentinel")]
def test_vkc_nv4_shadow(t0 : T?) {
    t0 |> run("an nvfp4 mirror's f16 shadow == the CPU dequant as halves, bit for bit, the rows outside the pass left alone") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_kv_nv4_shadow_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            shadow_arm(t, KVDtype.nvfp4, 192)
            shadow_arm(t, KVDtype.nvfp4, 128)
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
