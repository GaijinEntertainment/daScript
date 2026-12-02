options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_tower   // the shared encoder-tower pieces under test
require dasllama/dasllama_math    // with_dasllama_jobque_
require dasllama/dasllama_rope    // build_rope_tabs_rows — the 2-axis rope's table source
require dasllama/dasllama_plane
require daslib/jobque_boost
require _attn_oracle
require _compares   // nan_wide_diff: the running largest differences' term
require daslib/f16_cvt   // the binary16 round-trip the geglu table property checks
require dasllama/dasllama_tower_image   // tower_bake_block, tower_block_current: a flavored mint's device block
require dasllama/dasllama_gpu_tier   // with_cpu_home_, gpu_want_auto: the one CPU-home scope
require dasllama/dasllama_env   // g_env_gpu: an exported DASLLAMA_GPU answers gpu_want_auto ahead of the want
require daslib/linq   // sequence_equal: the writers' bytes
require dasllama/dasllama_layout   // q8_region_append / q8_src_region_append: the Metal block stream's writers
require daslib/rtti   // this_context().last_exception: a refusal read as text
require strings
require math
require dasllama/dasllama_tower_chains_fc   // tower_cn_front_bake: the FastConformer front panel off the plane or the rows
require dasllama/dasllama_tower_chains_g4a   // tower_g4a_front16: gemma4a's two convs
require dasllama/dasllama_tower_chains_whisper   // tower_aud_stem16: the audio stem's first conv
require dasllama/dasllama_gemma4a   // Gemma4aEncoder
require dasllama/dasllama_audio   // AudioTower
require dasllama/dasllama_gigaam   // GigaamModel: tower_ga_front16's two convs
require dasllama/dasllama_qwen3a   // Qwen3aTower: tower_q3a_front16's three convs
require dasllama/dasllama_common   // GemmLane: the lane pins the audio pick reads

// Model-free unit tests for the encoder-tower helpers both the audio (gemma4a) and vision
// (gemma4v) towers build on: each pins the shape against an in-test reference so a tower-side
// red localizes to the tower, not to a helper.

def private near(a, b, tol : float) : bool => abs(a - b) <= tol

[test(description = "A default Clamp is inactive with +-FLT_MAX bounds, and `clamp_rows` equals scalar clamp on every element across the 1024-element chunk seam, both into a separate destination and in place")]
def test_clamp_rows(t : T?) {
    t |> run("default Clamp is the inactive identity") @(t : T?) {
        let c = Clamp()
        t |> success(!c.active, "inactive")
        t |> success(c.imin < -1e38 && c.imax > 1e38 && c.omin < -1e38 && c.omax > 1e38, "+-FLT_MAX bounds")
    }
    t |> run("clamps into a separate destination and in place, across the 1024-element chunk seam") @(t : T?) {
        let n = 1500
        var src : array<float>
        src |> resize(n)
        for (i in range(n)) {
            src[i] = float(i - 750) * 0.01   // -7.5 .. 7.49
        }
        var dst : array<float>
        dst |> resize(n)
        clamp_rows(dst, src, int64(n), -2.0, 3.0)
        var bad = 0
        for (i in range(n)) {
            let want = clamp(src[i], -2.0, 3.0)
            if (dst[i] != want) {
                bad++
            }
        }
        t |> equal(bad, 0, "every element clamped (both chunks)")
        t |> success(dst[0] == -2.0 && dst[n - 1] == 3.0 && dst[750] == 0.0, "bounds hit, interior passes")
        clamp_rows(src, src, int64(n), -1.0, 1.0)
        t |> success(src[0] == -1.0 && src[n - 1] == 1.0 && src[760] == src[760], "in place over the same array")
        t |> success(near(src[760], 0.1, 1e-6), "interior untouched in place")
    }
}

[test(description = "Every tower row helper (clamp, rms, weightless rms, geglu LUT, 2D rope) is a no-op on zero rows, and `avg_pool2d_rows` pools a grid smaller than its kernel to zero rows, writing nothing")]
def test_empty_inputs(t : T?) {
    t |> run("every row helper is a no-op on zero rows / zero elements") @(t : T?) {
        var a, b : array<float>
        var w <- [1.0]
        var wp = PlaneF()
        wp.p = unsafe(addr(w[0]))
        wp.n = 1l
        clamp_rows(a, b, 0l, -1.0, 1.0)
        rms_rows(a, b, wp, 0l, 4l, 0l, 1e-6)
        rms_rows_weightless(a, 4l, 0l, 1e-6)
        geglu_quick_lut_rows(a, b, b, 4l, 0l)
        rope_neox_2d_rows(a, 0l, 2l, 8l, b, b, b, b)
        t |> equal(int(avg_pool2d_rows(a, b, 2l, 2l, 4l, 3l)), 0, "a grid smaller than the kernel pools to zero rows")
        t |> success(empty(a), "nothing was grown or written")
        wp.p = null
    }
}

[test(description = "Weighted `rms_rows` per head-width row matches the formula within 1e-6 and its in-place form is bit-identical, and `rms_rows_weightless` leaves every row at unit mean square")]
def test_rms_rows(t : T?) {
    t |> run("weighted rms per row against the formula; heads = rows of head width") @(t : T?) {
        // two tokens of two 4-wide heads = four rows of 4 under the per-head form
        var x <- [1.0, 2.0, 3.0, 4.0, -1.0, 0.5, 2.0, -2.0, 3.0, 3.0, 3.0, 3.0, 0.0, 0.0, 1.0, 0.0]
        var w <- [2.0, 1.0, 0.5, -1.0]
        var wp = PlaneF()
        wp.p = unsafe(addr(w[0]))
        wp.n = 4l
        var out : array<float>
        out |> resize(16)
        rms_rows(out, x, wp, 0l, 4l, 4l, 1e-6)
        var maxdiff = 0.0
        for (r in range(4)) {
            var ss = 0.0
            for (i in range(4)) {
                ss += x[r * 4 + i] * x[r * 4 + i]
            }
            let scale = 1.0 / sqrt(ss / 4.0 + 1e-6)
            for (i in range(4)) {
                maxdiff = max(maxdiff, nan_wide_diff(out[r * 4 + i], w[i] * (x[r * 4 + i] * scale)))
            }
        }
        t |> success(maxdiff < 1e-6, "rms_rows maxdiff {maxdiff}")
        rms_rows(x, x, wp, 0l, 4l, 4l, 1e-6)
        var inplace_diff = 0.0
        for (i in range(16)) {
            inplace_diff = max(inplace_diff, nan_wide_diff(x[i], out[i]))
        }
        t |> success(inplace_diff == 0.0, "in-place form is bit-identical")
        wp.p = null
    }
    t |> run("weightless rms leaves every row at unit rms") @(t : T?) {
        var x <- [3.0, 4.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, -2.0, 2.0, -2.0, 2.0]
        rms_rows_weightless(x, 4l, 3l, 0.0)
        for (r in range(3)) {
            var ss = 0.0
            for (i in range(4)) {
                ss += x[r * 4 + i] * x[r * 4 + i]
            }
            t |> success(near(ss / 4.0, 1.0, 1e-6), "row {r} mean square {ss / 4.0}")
        }
        t |> success(near(x[0], 3.0 / 2.5, 1e-6) && near(x[1], 4.0 / 2.5, 1e-6), "row 0 = x / rms(x)")
    }
}

[test(description = "`geglu_quick_lut_rows` stays within the f16 envelope (2e-3 relative plus 1e-4) of exact gelu_quick(gate) times up, and like the ggml-cpu f16 table maps an input and its f16 rounding to the same f16 output")]
def test_geglu_quick_lut_rows(t : T?) {
    t |> run("gelu_quick(gate)*up through ggml-cpu's f16 table") @(t : T?) {
        var gate <- [0.0, 1.0, -1.0, 2.5, -3.0, 0.1, 7.0, -0.25]
        var up <- [1.0, 2.0, 3.0, -1.0, 0.5, 4.0, 1.0, 2.0]
        var h : array<float>
        h |> resize(8)
        geglu_quick_lut_rows(h, gate, up, 4l, 2l)
        var maxrel = 0.0
        for (i in range(8)) {
            let g = gate[i]
            let exact = g * (1.0 / (1.0 + exp(-1.702 * g))) * up[i]
            // two binary16 round-trips: ≤ 2 × 2^-11 relative, plus the f16-rounded input's slope term
            let tol = abs(exact) * 2e-3 + 1e-4
            maxrel = max(maxrel, nan_wide_diff(h[i], exact) - tol)
        }
        t |> success(maxrel <= 0.0, "within the f16 envelope of the exact form (worst excess {maxrel})")
        t |> success(h[0] == 0.0, "gelu_quick(0) = 0")
        // the table property: an input and its binary16 rounding produce the SAME output — the
        // exact formula would not (0.1 is not representable in f16)
        var gate2 <- [0.1, f16_to_f32(f32_to_f16(0.1))]
        var up2 <- [1.0, 1.0]
        var h2 : array<float>
        h2 |> resize(2)
        geglu_quick_lut_rows(h2, gate2, up2, 2l, 1l)
        t |> success(h2[0] == h2[1], "f16 input rounding is applied ({h2[0]} vs {h2[1]})")
        t |> success(f16_to_f32(f32_to_f16(h2[0])) == h2[0], "output is an f16 value")
    }
}

[test(description = "`im2col_rgb_patches` cuts an interleaved RGB canvas into row-major patches laid out channel, then ky, then kx, checked by exact pixel values that encode their own coordinates")]
def test_im2col_rgb_patches(t : T?) {
    t |> run("[C][KH][KW] rows over row-major patches of an interleaved canvas") @(t : T?) {
        // 4x2 canvas, p = 2 -> 2 patches side by side; pixel value encodes (x, y, c)
        let w = 4l
        let h = 2l
        var planes : array<float>
        planes |> resize(w * h * 3l)
        for (y in range(2)) {
            for (x in range(4)) {
                for (c in range(3)) {
                    planes[(y * 4 + x) * 3 + c] = float(x * 100 + y * 10 + c)
                }
            }
        }
        var x0 : array<float>
        let npos = im2col_rgb_patches(planes, w, h, 2l, x0)
        t |> equal(int(npos), 2, "two patches")
        t |> equal(length(x0), 2 * 12, "rows of 3*p^2 = 12")
        // row offset = c*p*p + ky*p + kx; pixel value = x*100 + y*10 + c
        t |> success(x0[12 + 2 * 4 + 1 * 2 + 0] == 212.0, "patch 1 c2 ky1 kx0 = pixel (2,1,2)")
        t |> success(x0[0 * 4 + 0 * 2 + 1] == 100.0, "patch 0 c0 ky0 kx1 = pixel (1,0,0)")
        t |> success(x0[1 * 4 + 1 * 2 + 1] == 111.0, "patch 0 c1 ky1 kx1 = pixel (1,1,1)")
    }
}

[test(description = "`rope_neox_2d_rows` rotates each head's first half by pos_x and second half by pos_y as NeoX pairs with theta 100, within 1e-5 of a hand rotation, leaving a position-0 half unchanged")]
def test_rope_neox_2d_rows(t : T?) {
    t |> run("first half rotates by pos_x, second half by pos_y (NEOX pairs, theta 100)") @(t : T?) {
        let npos = 2l
        let n_head = 2l
        let hs = 8l   // half = 4 per axis, pairs (j, j+2) within each half
        let d = n_head * hs
        var pos_x <- [1l, 3l]
        var pos_y <- [2l, 0l]
        var cx, sx, cy, sy, no_ff : array<float>
        build_rope_tabs_rows(cx, sx, 100.0, 1.0, 1.0, no_ff, false, pos_x, npos, hs / 2l)
        build_rope_tabs_rows(cy, sy, 100.0, 1.0, 1.0, no_ff, false, pos_y, npos, hs / 2l)
        var v : array<float>
        v |> resize(npos * d)
        for (i in range(int(npos * d))) {
            v[i] = float(i % 7) - 3.0
        }
        let ref := v
        rope_neox_2d_rows(v, npos, n_head, hs, cx, sx, cy, sy)
        var maxdiff = 0.0
        for (r in range64(npos)) {
            for (hh in range64(n_head)) {
                let base = int(r * d + hh * hs)
                for (axis in range(2)) {
                    let pos = axis == 0 ? pos_x[r] : pos_y[r]
                    let off = base + axis * 4
                    for (j in range(2)) {
                        let freq = 1.0 / pow(100.0, float(2 * j) / 4.0)
                        let ang = float(pos) * freq
                        let v0 = ref[off + j]
                        let v1 = ref[off + j + 2]
                        let want0 = v0 * cos(ang) - v1 * sin(ang)
                        let want1 = v0 * sin(ang) + v1 * cos(ang)
                        maxdiff = max(maxdiff, nan_wide_diff(v[off + j], want0))
                        maxdiff = max(maxdiff, nan_wide_diff(v[off + j + 2], want1))
                    }
                }
            }
        }
        t |> success(maxdiff < 1e-5, "2-axis NEOX maxdiff {maxdiff}")
        t |> success(v[int(d + 4)] == ref[int(d + 4)] && v[int(d + 12)] == ref[int(d + 12)], "row 1 y-halves identity at pos 0")
        t |> success(v[int(d)] != ref[int(d)], "row 1 x-half rotated at pos 3")
    }
}

[test(description = "`rel_pos_table` grows to ww x d and lands every element within 4e-6 of an fp64 Transformer-XL sin/cos table with the zero-offset row exactly (0, 1), while a one-frame-shifted table misses the bar as control")]
def test_rel_pos_table(t : T?) {
    t |> run("Transformer-XL rel-position table against an fp64 reference; the zero row exact; a poisoned expectation misses") @(t : T?) {
        let d = 64l
        let tt = 37l
        let ww = 2l * tt - 1l
        var pos_emb <- [1.0, 2.0, 3.0]
        rel_pos_table(pos_emb, d, tt, ww)
        t |> equal(length(pos_emb), int(ww * d), "grown to ww x d")
        var want : array<double>
        want |> resize(ww * d)
        for (w in range64(ww)) {
            for (k in range64(d / 2l)) {
                let theta = double(tt - 1l - w) / pow(10000.0lf, double(2l * k) / double(d))
                want[w * d + 2l * k] = sin(theta)
                want[w * d + 2l * k + 1l] = cos(theta)
            }
        }
        let bar = 4e-6lf   //! the f32 angle's rounding at |rel| < 37 plus one f32 sin/cos ulp
        t |> equal(rel_pos_off(pos_emb, want, bar), 0, "every element within {bar} of the fp64 reference")
        let zero = (tt - 1l) * d
        var zero_ok = true
        for (k in range64(d / 2l)) {
            zero_ok = zero_ok && pos_emb[zero + 2l * k] == 0.0 && pos_emb[zero + 2l * k + 1l] == 1.0
        }
        t |> success(zero_ok, "row tt - 1 is relative position 0: (0, 1) pairs")
        var shifted : array<float>
        rel_pos_table(shifted, d, tt + 1l, ww)
        let off = rel_pos_off(shifted, want, bar)
        t |> success(off > 0, "the control: the table of one frame more lands {off} elements outside the bar")
    }
}

//! the elements of `got` not within `bar` of `want`, a NaN among them
def private rel_pos_off(got : array<float>; want : array<double>; bar : double) : int {
    var off = 0
    for (g, w in got, want) {
        off += abs(double(g) - w) <= bar ? 0 : 1
    }
    return off
}

[test(description = "`avg_pool2d_rows` with a 3x3 stride-3 kernel over a 7x3 token-major grid yields two windows with the expected per-channel means, dropping the ragged column")]
def test_avg_pool2d_rows(t : T?) {
    t |> run("3x3 stride-3 mean over a token-major grid, ragged edge dropped") @(t : T?) {
        // 7x3 grid (one ragged column), d = 2: channel 0 = gx, channel 1 = gy
        let gw = 7l
        let gh = 3l
        var x : array<float>
        x |> resize(gw * gh * 2l)
        for (gy in range(3)) {
            for (gx in range(7)) {
                x[(gy * 7 + gx) * 2] = float(gx)
                x[(gy * 7 + gx) * 2 + 1] = float(gy)
            }
        }
        var out : array<float>
        let n = avg_pool2d_rows(out, x, gw, gh, 2l, 3l)
        t |> equal(int(n), 2, "two windows (column 6 dropped)")
        t |> success(near(out[0], 1.0, 1e-6) && near(out[1], 1.0, 1e-6), "window 0 mean (gx 0..2, gy 0..2) = (1, 1): ({out[0]}, {out[1]})")
        t |> success(near(out[2], 4.0, 1e-6) && near(out[3], 1.0, 1e-6), "window 1 mean (gx 3..5) = (4, 1): ({out[2]}, {out[3]})")
    }
}

//! naive on purpose (no blocking, no packing); every key in range (cnt = tt) makes the causal row oracle attend bidirectionally
def private attention_ref(qq, kk, vv : array<float>; tt, d, n_head : int64; scale : float) : array<float> {
    let (nt, dim, nh) = (int(tt), int(d), int(n_head))   // the oracle indexes in 32 bits; the fixture is a few dozen floats
    let hs = dim / nh
    var out : array<float>
    out |> resize(tt * d)
    for (h in range(nh)) {
        for (p in range(nt)) {
            let row = p * dim + h * hs
            attn_row_oracle(qq, row, kk, 0, vv, 0, dim, h, hs, 1, nt, scale, out, row)
        }
    }
    return <- out
}

[test(description = "`attention_bidir` matches a naive per-row attention oracle within 1e-5 at scales 0.5 and 1.0, so the scale is applied, and grows its hp scratch to at least 4 x tt x d")]
def test_attention_bidir(t : T?) {
    t |> run("matches the naive reference at two scales; the scale is applied") @(t : T?) {
        let tt = 5l
        let d = 8l
        let n_head = 2l
        var qq, kk, vv : array<float>
        qq |> resize(tt * d)
        kk |> resize(tt * d)
        vv |> resize(tt * d)
        for (i in range(int(tt * d))) {
            qq[i] = float((i * 7) % 11) * 0.3 - 1.5
            kk[i] = float((i * 5) % 13) * 0.25 - 1.5
            vv[i] = float((i * 3) % 17) * 0.1 - 0.8
        }
        var out : array<float>
        out |> resize(tt * d)
        var hp, att : array<float>
        with_dasllama_jobque_() {
            for (scale in [0.5, 1.0]) {
                attention_bidir(out, qq, kk, vv, hp, att, tt, d, n_head, scale)
                var inscope ref <- attention_ref(qq, kk, vv, tt, d, n_head, scale)
                var maxdiff = 0.0
                for (i in range(int(tt * d))) {
                    maxdiff = max(maxdiff, nan_wide_diff(out[i], ref[i]))
                }
                t |> success(maxdiff < 1e-5, "scale {scale}: maxdiff {maxdiff} vs the naive reference")
            }
        }
        t |> success(length(hp) >= int(4l * tt * d), "hp scratch grown by the core")
    }
}

//! a fixture tower's model, staging and flavor record: the fields `tower_bake_block` and `tower_block_current` read
struct private FxTower {
    dev_backend : TowerDev
    dev_layout : uint64
}

struct private FxStaging {
    e : FxTower
    @exact_size dev : array<uint8>
    @exact_size devplan : array<int64>
}

struct private FxFlavor {
    backend : TowerDev
    bake : function<(m : FxTower; var b : TowerDevBuild) : bool>
}

let private FX_SPENT = fixed_array(0x1100ul, 0x2200ul)   //! the weight arrays the fixture bake names as replaced

[unused_argument(m)]
def private fx_bake(m : FxTower; var b : TowerDevBuild) : bool {
    tower_dev_put(b, "fx.rows", [1.0, 2.0, 3.0])
    b.spent |> push_from(FX_SPENT)
    return true
}

[unused_argument(m, b)]
def private fx_bake_declines(m : FxTower; var b : TowerDevBuild) : bool => false

[test(description = "`tower_bake_block` places the registered driver's block in the staging and names every weight array the bake spent, and panics naming the family and the driver where the bake declines the model; `tower_block_current` holds a CPU image under any layout and a device block under its own layout alone")]
def test_tower_bake_block(t : T?) {
    t |> run("the block lands in the staging, the spent arrays in the caller's set") @(t : T?) {
        var inscope st = FxStaging(e = FxTower(dev_backend = TowerDev.vulkan))
        var inscope spent : table<uint64>
        tower_bake_block(FxFlavor(backend = TowerDev.vulkan, bake = @@fx_bake), st, spent, "fx")
        t |> equal(length(spent), length(FX_SPENT), "every spent array is named once")
        for (a in FX_SPENT) {
            t |> success(key_exists(spent, a), "the bake's spent array {a} reaches the staging's walk")
        }
        t |> equal(long_length(st.devplan), TOWER_DEV_PIECE_WORDS, "the plan names the one piece")
        t |> equal(length(st.dev), 3 * typeinfo sizeof(type<float>), "the staging holds the piece's bytes")
    }
    t |> run("a bake that declines the model is a panic naming the family and the driver") @(t : T?) {
        var why = "no panic"
        var inscope st = FxStaging(e = FxTower(dev_backend = TowerDev.vulkan))
        var inscope spent : table<uint64>
        try {
            tower_bake_block(FxFlavor(backend = TowerDev.vulkan, bake = @@fx_bake_declines), st, spent, "fx")
        } recover {
            why = this_context().last_exception |> rtrim
        }
        t |> success(find(why, "dasLLAMA fx: the vulkan driver could not bake the model") >= 0, "the refusal: '{why}'")
        t |> success(empty(spent) && empty(st.devplan), "nothing is spent and no block is placed")
    }
    t |> run("a device block is current under the layout it was laid out in") @(t : T?) {
        t |> success(tower_block_current(FxTower(dev_backend = TowerDev.none, dev_layout = 7ul), 9ul), "a CPU image carries no block: current under any layout")
        t |> success(tower_block_current(FxTower(dev_backend = TowerDev.vulkan, dev_layout = 9ul), 9ul), "a device block under its own layout")
        t |> success(!tower_block_current(FxTower(dev_backend = TowerDev.vulkan, dev_layout = 7ul), 9ul), "a device block another layout laid out is not")
    }
}

[test(description = "`tower_dev_piece` answers a piece the block carries and fails naming the home, the family and the piece where the block carries none - a malformed image, never an upload of nothing")]
def test_tower_dev_piece(t : T?) {
    t |> run("a carried piece answers its place; a missing one fails by name") @(t : T?) {
        var inscope b : TowerDevBuild
        tower_dev_put(b, "fx.rows", [1.0, 2.0, 3.0])
        let p = tower_dev_piece(b, TowerDev.vulkan, "fx", "fx.rows")
        t |> success(p.off >= 0l && p.bytes == 12l, "the control: the carried piece answers its offset and its 12 bytes")
        let why = panic_text() $ {
            t |> success(tower_dev_piece(b, TowerDev.vulkan, "fx", "fx.wq").off < 0l, "unreached: the missing piece panics")
        }
        t |> success(find(why, "dasLLAMA vulkan tower: the fx vulkan image carries no `fx.wq` piece") >= 0, "the missing piece fails naming it: '{why}'")
    }
}

//! the panic text `tower_flavor_fails` raises for family "fx" on `dev` naming `why`; "no panic" where it returns
def private flavor_fails_text(dev : TowerDev; why : string) : string {
    var text = "no panic"
    try {
        text = tower_flavor_fails(dev, "fx", why) ? "returned true" : "returned false"
    } recover {
        text = this_context().last_exception |> rtrim
    }
    return text
}

[test(description = "A flavor pick the asked home cannot serve fails the load naming the family, the home and the reason; a second refusal on another home names its own home and reason (the control: the text is the call's, not a constant)")]
def test_tower_flavor_fails(t : T?) {
    t |> run("tower_flavor_fails panics naming the family, the home asked and the reason") @(t : T?) {
        let why = flavor_fails_text(TowerDev.metal, "the fixture's pipelines did not stand up")
        t |> success(find(why, "fx cannot load on the Metal home asked - the fixture's pipelines did not stand up") >= 0, "the refusal: '{why}'")
        t |> success(find(why, "never maps the CPU image") >= 0, "and says the CPU image is not served in its place: '{why}'")
        let other = flavor_fails_text(TowerDev.cuda, "the q8 lane's tiles did not build")
        t |> success(find(other, "fx cannot load on the CUDA home asked - the q8 lane's tiles did not build") >= 0, "the control: '{other}'")
    }
}

//! the panic text `tower_foreign_image` raises for family "fx", the CUDA home asked over a Metal image; "no panic" where it returns
def private foreign_image_text(on : bool) : string {
    var text = "no panic"
    try {
        text = tower_foreign_image(TowerDev.cuda, "fx", TowerDev.metal, on) ? "returned true" : "returned false"
    } recover {
        text = this_context().last_exception |> rtrim
    }
    return text
}

[test(description = "An image another home holds, handed to a seat of the home asked, fails the encode naming both homes and the source model where that home is on; with it off the check answers false and the CPU home serves as asked (the control)")]
def test_tower_foreign_image(t : T?) {
    let why = foreign_image_text(true)
    t |> success(find(why, "dasLLAMA cuda tower: fx: the CUDA home was asked and this is the Metal home's image") >= 0, "the refusal names both homes: '{why}'")
    t |> success(find(why, "served by its own home alone") >= 0 && find(why, "load the source model on the CUDA home") >= 0, "and points at the source model: '{why}'")
    t |> equal(foreign_image_text(false), "returned false", "the home off: no refusal")
}

struct private FxPickFlavor {
    backend : TowerDev
    serves : function<(q8 : bool) : bool>
}

[unused_argument(q8)]
def private fx_serves_every_lane(q8 : bool) : bool => true

//! the panic text `with_cpu_home_` raises again past its scope for a block that panics "fx inside"
def private cpu_home_panic_text() : string {
    var text = "no panic"
    try {
        with_cpu_home_() {
            panic("fx inside")
        }
    } recover {
        text = this_context().last_exception |> rtrim
    }
    return text
}

[test(description = "`with_cpu_home_` is the one CPU-home scope: inside it the LLM tier's want and a tower family's flavor pick both answer the CPU home, and a panic inside puts the scope back before it is raised again with its own text (the control: outside the scope both answer the GPU home asked)")]
def test_cpu_home_scope(t : T?) {
    let asked = g_env_gpu.gpu ?? true   //! an exported DASLLAMA_GPU answers ahead of the want
    set_gpu_tier_want_(GpuTierWant(auto_tier = true))
    let f = FxPickFlavor(backend = TowerDev.metal, serves = @@fx_serves_every_lane)
    t |> equal(tower_dev_flavor(f, true), TowerDev.metal, "outside the scope the pick is the registered driver's flavor")
    t |> equal(gpu_want_auto(), asked, "outside the scope the LLM tier's want is the home's ask")
    with_cpu_home_() {
        t |> equal(tower_dev_flavor(f, true), TowerDev.none, "inside the scope the pick is the CPU image")
        t |> success(!gpu_want_auto(), "inside the scope an LLM load asks for no GPU home")
    }
    let why = cpu_home_panic_text()
    t |> success(find(why, "fx inside") >= 0, "the panic is raised again past the scope with its own text: '{why}'")
    t |> success(!cpu_flavor_pinned(), "a panic inside put the CPU home back")
    t |> equal(gpu_want_auto(), asked, "a panic inside put the LLM tier's want back")
    t |> equal(tower_dev_flavor(f, true), TowerDev.metal, "a panic inside put the flavor pick back")
    set_gpu_tier_want_(GpuTierWant())
}

//! a synthetic GEMM source form: `n` row-major quants and their halfword scales, two regions with a gap and a tail beside them
struct private FxSrcForm {
    @exact_size q : array<int8>
    @exact_size s16 : array<uint16>
    @exact_size s32 : array<float>
    regions : array<Q8Region>
}

def private fx_src_form() : FxSrcForm {
    var f : FxSrcForm
    let n = 512l
    f.q |> reserve_resize(n)
    for (v, i in f.q, count()) {
        v = int8((i * 37 + 11) % 255 - 127)
    }
    f.s16 |> reserve_resize(n / 32l)
    f.s32 |> reserve_resize(n / 32l)
    for (h, s, i in f.s16, f.s32, count()) {
        h = uint16(f32_to_f16(0.0125 * float(i + 1)))
        s = f16_to_f32(uint(h))
    }
    f.regions <- [Q8Region(woff = 0l, n = 64l, rows = 3l), Q8Region(woff = 256l, n = 32l, rows = 4l)]
    return <- f
}

//! the discrete homes' device planes of `f` built by hand: each region's row-major quants at its own offset in `wq`, each block's
//! f32 scale narrowed to its halfword at the block's own slot in `ws`
def private fx_dev_reference(f : FxSrcForm; var wq, ws : array<uint8>) {
    for (rg in f.regions) {
        let n = rg.n * rg.rows
        for (i in range64(n)) {
            wq[rg.woff + i] = uint8(f.q[rg.woff + i])
        }
        for (b in range64(rg.woff / 32l, (rg.woff + n) / 32l)) {
            let h = f32_to_f16(clamp(f.s32[b], -65504.0, 65504.0))
            ws[b * 2l] = uint8(h & 0xffu)
            ws[b * 2l + 1l] = uint8(h >> 8u)
        }
    }
}

[test(description = "Over a GEMM's source form - row-major quants and their halfword scales - the discrete homes' writer `tower_dev_write_q8` lays each region's quants and halfword scales at the region's own offsets (a hand-built reference), and the Metal writer `q8_src_region_append` each region at the next 16-byte-aligned offset as the file's 34-byte Q8_0 blocks - the halfword scale, then the 32 quants - a gap and a tail beside the regions left zero")]
def test_tower_src_form_writers(t : T?) {
    var inscope f <- fx_src_form()
    var src = TowerSrc()
    plane_view(src.q, f.q)
    plane_view(src.s16, f.s16)
    {   // the discrete homes' device planes
        var @exact_size wq_old, ws_old, wq_new, ws_new : array<uint8>
        wq_old |> reserve_resize(long_length(f.q))
        wq_new |> reserve_resize(long_length(f.q))
        ws_old |> reserve_resize(long_length(f.s16) * 2l)
        ws_new |> reserve_resize(long_length(f.s16) * 2l)
        fx_dev_reference(f, wq_old, ws_old)
        tower_dev_write_q8(src, f.regions, wq_new, ws_new)
        t |> success(sequence_equal(wq_old, wq_new), "the quants")
        t |> success(sequence_equal(ws_old, ws_new), "the halfword scales")
        t |> equal(int(wq_new[200]), 0, "a gap between the regions stays zero")
        delete wq_old
        delete ws_old
        delete wq_new
        delete ws_new
    }
    {   // the Metal block stream
        var @exact_size new_s : array<uint8>
        let bytes = (320l / 32l) * 34l + 32l
        new_s |> reserve_resize(bytes)
        var nc = 0ul
        var want = 0l
        var bad = 0
        for (rg in f.regions) {
            want = (want + 15l) & ~15l
            let nb = q8_src_region_append(src.q, src.s16, rg.woff, rg.n, rg.rows, new_s, nc)
            t |> equal(int64(nb), want, "the region's byte offset")
            for (bi in range64(rg.n * rg.rows / 32l)) {
                let at = want + bi * 34l
                let s0 = rg.woff / 32l + bi
                bad += (int(new_s[at]) | (int(new_s[at + 1l]) << 8)) == int(f.s16[s0]) ? 0 : 1
                for (j in range64(32l)) {
                    bad += int8(new_s[at + 2l + j]) == f.q[rg.woff + bi * 32l + j] ? 0 : 1
                }
            }
            want += rg.n * rg.rows / 32l * 34l
        }
        t |> equal(int64(nc), want, "the cursor past the regions")
        t |> equal(bad, 0, "every block is its halfword scale, then its 32 quants")
        t |> equal(int(new_s[bytes - 1l]), 0, "the tail past the regions stays zero")
        delete new_s
    }
}

[test(description = "A staging's Q8_0 scales become the source form's halfwords under a GPU flavor's staging alone - `tower_stage_scales_src` narrows each as the f32-scale gather does and empties the f32 plane, the CPU flavor's staging keeps both as they are - and the discrete bake `tower_bake_q8` over that source form lays the `.wq` / `.ws` pieces of each region's quants and narrowed scales at the region's own offsets (a hand-built reference)")]
def test_tower_stage_scales_src(t : T?) {
    var inscope f <- fx_src_form()
    var @exact_size cpu_s : array<float>
    var @exact_size cpu_h : array<uint16>
    cpu_s := f.s32
    with_tower_dev_staging(TowerDev.none) {
        tower_stage_scales_src(cpu_s, cpu_h)
    }
    t |> success(sequence_equal(cpu_s, f.s32) && empty(cpu_h), "the CPU flavor's staging keeps the f32 scales and writes no halfwords")
    var @exact_size gpu_s : array<float>
    var @exact_size gpu_h : array<uint16>
    gpu_s := f.s32
    with_tower_dev_staging(TowerDev.vulkan) {
        tower_stage_scales_src(gpu_s, gpu_h)
    }
    t |> success(empty(gpu_s), "a GPU staging empties the f32 plane")
    t |> success(sequence_equal(gpu_h, [for (s in f.s32); uint16(f32_to_f16(clamp(s, -65504.0, 65504.0)))]), "each scale narrowed as the f32 bake narrows it")
    var qp = PlaneI8()
    var hp = PlaneU16()
    plane_view(qp, f.q)
    plane_view(hp, gpu_h)
    var @exact_size wq, ws : array<uint8>
    wq |> reserve_resize(long_length(f.q))
    ws |> reserve_resize(long_length(f.s32) * 2l)
    fx_dev_reference(f, wq, ws)
    var inscope nb : TowerDevBuild
    tower_bake_q8(nb, "fx", qp, hp, f.regions)
    let pq = tower_dev_find(nb, "fx.wq")
    let ps = tower_dev_find(nb, "fx.ws")
    t |> success(pq.bytes == long_length(wq) && ps.bytes == long_length(ws), "the bake's pieces are the planes' sizes")
    t |> success(sequence_equal([for (i in range64(pq.bytes)); nb.blob[pq.off + i]], wq), "the .wq piece is the reference's quants")
    t |> success(sequence_equal([for (i in range64(ps.bytes)); nb.blob[ps.off + i]], ws), "the .ws piece is the reference's halfword scales")
    delete wq
    delete ws
    delete cpu_s
    delete cpu_h
    delete gpu_s
    delete gpu_h
}

[test(description = "Every tower staging selects the load's CPU backend, a GPU flavor's too: under a Metal staging `tower_repack_backend` repacks none and leaves the backend a load selects active whatever ran before it, so a stage-time CPU product reads no process history; the CPU staging's answer is the select's own")]
def test_tower_staging_selects_the_backend(t : T?) {
    with_dasllama_jobque_() {
        let cpu = select_matmul_backend_for_load_()
        let best = active_kernel_backend()
        t |> equal(tower_repack_backend(), cpu, "a CPU staging repacks exactly where the load's backend reads an interleave")
        if (best == "portable") {
            t |> skip("the load's backend on this box is the portable one: no other backend to have run before")
            return
        }
        select_kernel_backend("portable")
        t |> equal(active_kernel_backend(), "portable", "the earlier load's backend is active before the staging")
        with_tower_dev_staging(TowerDev.metal) {
            t |> success(!tower_repack_backend(), "a GPU staging repacks none")
        }
        t |> equal(active_kernel_backend(), best, "the staging left the load's backend active, not the earlier one")
        select_matmul_backend_for_load_()
    }
}

//! the panic text `blk` raises, "no panic" where it returns
def private front_rows_refusal(blk : block<() : void>) : string {
    var text = "no panic"
    try {
        invoke(blk)
    } recover {
        text = this_context().last_exception |> rtrim
    }
    return text
}

//! `a` and `b` hold the same elements in the same order
def private same_rows(a, b : array<auto(T)>) : bool {
    return false if (length(a) != length(b))
    for (x, y in a, b) {
        return false if (x != y)
    }
    return true
}

//! `n` floats from `pre` in a plane that holds `pre` others ahead of them, and the same `n` floats alone: the rows' twin
struct private FrontRowsFx {
    @exact_size plane : array<float>
    @exact_size rows : array<float>
}

def private front_rows_fx(pre, n : int64) : FrontRowsFx {
    var inscope plane <- [for (i in range64(pre + n)); 0.25 * float(i) - 3.0]
    var inscope rows <- [for (i in range64(n)); plane[pre + i]]
    return <- FrontRowsFx(plane <- plane, rows <- rows)
}

[test(description = "A discrete staging's front convs ride its rows alone (the f32 plane skips them, the offset -1), and each bake stages the f16 slab off the rows bit for bit as off the plane - the FastConformer panel, gemma4a's two convs, the audio stem's first conv; rows of another length fail the bake by name (the controls: each slab off the plane)")]
def test_tower_front_rows_bakes(t : T?) {
    t |> run("the FastConformer front panel, row-major and tap-major") @(t : T?) {
        let nch = 4l
        var inscope fx <- front_rows_fx(5l, nch * 9l)
        var pp = PlaneF()
        var pr = PlaneF()
        plane_view(pp, fx.plane)
        plane_view(pr, fx.rows)
        for (tap in [false, true]) {
            var b0, b1 : TowerDevBuild
            tower_cn_front_bake(TowerFc(nch = nch, c0_w = 5l, blob = pp, tap_major = tap), PlaneF(), b0, "cu")
            tower_cn_front_bake(TowerFc(nch = nch, c0_w = -1l, blob = pp, tap_major = tap), pr, b1, "cu")
            t |> success(long_length(b0.blob) > 0l && same_rows(b0.blob, b1.blob) && same_rows(b0.plan, b1.plan),
                "tap-major {tap}: the piece off the rows is the piece off the plane ({long_length(b1.blob)} bytes)")
            delete b0
            delete b1
        }
        var pshort = PlaneF()
        plane_view(pshort, fx.plane)
        pshort.n = nch * 9l - 1l
        let why = front_rows_refusal() $ {
            var b : TowerDevBuild
            tower_cn_front_bake(TowerFc(nch = nch, c0_w = -1l, blob = pp), pshort, b, "cu")
        }
        t |> success(find(why, "the front's first conv rides the staging's rows, and they hold {nch * 9l - 1l} floats") >= 0, "short rows fail the bake: '{why}'")
    }
    t |> run("gemma4a's two subsample convs") @(t : T?) {
        let c0 = 2l
        let c1 = 3l
        let n = c0 * 9l + c1 * c0 * 9l
        var inscope fx <- front_rows_fx(7l, n)
        var pp = PlaneF()
        var pr = PlaneF()
        plane_view(pp, fx.plane)
        plane_view(pr, fx.rows)
        var inscope plain <- tower_g4a_front16(Gemma4aEncoder(sub_ch0 = c0, sub_ch1 = c1, c0_w = 7l, c1_w = 7l + c0 * 9l, blob = pp), PlaneF())
        var inscope off_rows <- tower_g4a_front16(Gemma4aEncoder(sub_ch0 = c0, sub_ch1 = c1, c0_w = -1l, c1_w = -1l, blob = pp), pr)
        t |> success(!empty(plain) && same_rows(plain, off_rows), "the slab off the rows is the slab off the plane ({length(off_rows)} halfwords)")
        let why = front_rows_refusal() $ {
            var inscope x <- tower_g4a_front16(Gemma4aEncoder(sub_ch0 = c0, sub_ch1 = c1, c0_w = -1l, c1_w = -1l, blob = pp), pp)
        }
        t |> success(find(why, "the subsample convs ride the staging's rows, and they hold {7l + n} floats, not the convs' {n}") >= 0, "rows of another length fail the bake: '{why}'")
    }
    t |> run("the audio stem's first conv") @(t : T?) {
        let d = 3l
        let nm = 5l
        var inscope fx <- front_rows_fx(4l, d * 3l * nm)
        var pp = PlaneF()
        var pr = PlaneF()
        plane_view(pp, fx.plane)
        plane_view(pr, fx.rows)
        var inscope plain <- tower_aud_stem16(AudioTower(n_mel = nm, d_model = d, conv1_w_off = 4l, fblob = pp))
        var inscope off_rows <- tower_aud_stem16(AudioTower(n_mel = nm, d_model = d, conv1_w_off = -1l, fblob = pp), pr)
        t |> success(!empty(plain) && same_rows(plain, off_rows), "the slab off the rows is the slab off the plane ({length(off_rows)} halfwords)")
        let why = front_rows_refusal() $ {
            var inscope x <- tower_aud_stem16(AudioTower(n_mel = nm, d_model = d, conv1_w_off = -1l, fblob = pp))
        }
        t |> success(find(why, "the stem's first conv rides the staging's rows, and they hold 0 floats") >= 0, "a bake with no rows fails by name: '{why}'")
    }
    t |> run("a discrete image with the stem's conv in its f16 slab alone opens only with the slab") @(t : T?) {
        let why = audio_conv1_refusal(AudioTower(conv1_w_off = -1l, dev_backend = TowerDev.cuda))
        t |> success(find(why, "the CUDA image holds the stem's first conv in its device piece 'cu.aud.front16' alone") >= 0, "an image with no slab is refused at its open: '{why}'")
        t |> equal(audio_conv1_refusal(AudioTower(conv1_w_off = 0l, dev_backend = TowerDev.cuda)), "", "the control: an image that kept the conv in its plane opens")
    }
}

[test(description = "A discrete staging's multi-conv fronts ride its rows alone - GigaAM's two convs, qwen3a's three conv weights with their biases kept in the plane - and each bake stages the f16 slab off the rows bit for bit as off the plane; rows of another length, or none, fail the bake by name (the controls: each slab off the plane)")]
def test_tower_front_rows_bakes_stacks(t : T?) {
    t |> run("GigaAM's two front convs") @(t : T?) {
        let nch = 2l
        let k = 3l
        let nm = 5l
        let d = 3l
        let n0 = nch * k * nm
        let n = n0 + d * k * nch
        var inscope fx <- front_rows_fx(6l, n)
        var pp = PlaneF()
        var pr = PlaneF()
        plane_view(pp, fx.plane)
        plane_view(pr, fx.rows)
        var inscope plain <- tower_ga_front16(GigaamModel(n_sub_ch = nch, subs_kernel = k, n_mel = nm, d_model = d, c0_w = 6l, c2_w = 6l + n0, blob = pp), PlaneF())
        var inscope off_rows <- tower_ga_front16(GigaamModel(n_sub_ch = nch, subs_kernel = k, n_mel = nm, d_model = d, c0_w = -1l, c2_w = -1l, blob = pp), pr)
        t |> success(!empty(plain) && same_rows(plain, off_rows), "the slab off the rows is the slab off the plane ({length(off_rows)} halfwords)")
        let why = front_rows_refusal() $ {
            var inscope x <- tower_ga_front16(GigaamModel(n_sub_ch = nch, subs_kernel = k, n_mel = nm, d_model = d, c0_w = -1l, c2_w = -1l, blob = pp), pp)
        }
        t |> success(find(why, "the front convs ride the staging's rows, and they hold {6l + n} floats, not the convs' {n}") >= 0, "rows of another length fail the bake: '{why}'")
    }
    t |> run("qwen3a's three conv weights, the biases kept in the plane") @(t : T?) {
        let nch = 2l
        let n1 = nch * 9l
        let n2 = nch * nch * 9l
        let w1 = 3l
        let w2 = w1 + n1 + nch
        let w3 = w2 + n2 + nch
        var inscope plane <- [for (i in range64(w3 + n2 + nch)); 0.125 * float(i) - 2.0]
        var inscope rows : array<float>
        for (at, n in fixed_array(w1, w2, w3), fixed_array(n1, n2, n2)) {
            rows |> push_from([for (i in range64(n)); plane[at + i]])
        }
        var pp = PlaneF()
        var pr = PlaneF()
        plane_view(pp, plane)
        plane_view(pr, rows)
        let core = AudioTower(n_mel = 8l)
        var inscope plain <- tower_q3a_front16(Qwen3aTower(n_ch = nch, core = core, c1_w_off = w1, c2_w_off = w2, c3_w_off = w3, cblob = pp))
        var inscope off_rows <- tower_q3a_front16(Qwen3aTower(n_ch = nch, core = core, c1_w_off = -1l, c2_w_off = -1l, c3_w_off = -1l, cblob = pp), pr)
        t |> success(!empty(plain) && same_rows(plain, off_rows), "the slab off the rows is the slab off the plane ({length(off_rows)} halfwords)")
        let why = front_rows_refusal() $ {
            var inscope x <- tower_q3a_front16(Qwen3aTower(n_ch = nch, core = core, c1_w_off = -1l, c2_w_off = -1l, c3_w_off = -1l, cblob = pp))
        }
        t |> success(find(why, "the front convs ride the staging's rows, and they hold 0 floats") >= 0, "a bake with no rows fails by name: '{why}'")
    }
}

[test(description = "make_encoder_state on a GPU-flavored audio tower sizes the rows its seats land - x, xb and out - and none of the CPU chain's scratch; the same tower's CPU image sizes that scratch too")]
def test_encoder_state_gpu_image(t : T?) {
    var tw = AudioTower(n_mel = 80l, d_model = 64l, n_head = 2l, n_layer = 1l, n_ff = 256l, n_ctx = 1500l,
        proj_dim = 32l, q8 = true, dev_backend = TowerDev.metal)
    let rows = audio_tokens_per_chunk(tw)
    var inscope g <- make_encoder_state(tw)
    t |> equal(long_length(g.x), tw.n_ctx * tw.d_model, "the GPU image's state holds the residual rows")
    t |> equal(long_length(g.xb), tw.n_ctx * tw.d_model, "the GPU image's state holds the normed rows")
    t |> equal(long_length(g.out), rows * tw.proj_dim, "the GPU image's state holds the soft tokens")
    for (n in [long_length(g.x1), long_length(g.x2), long_length(g.qq), long_length(g.hp), long_length(g.att), long_length(g.h),
               long_length(g.pooled), long_length(g.xqi), long_length(g.xsi)]) {
        t |> equal(n, 0l, "the GPU image's state holds none of the CPU chain's scratch")
    }
    tw.dev_backend = TowerDev.none
    var inscope c <- make_encoder_state(tw)
    t |> equal(long_length(c.h), tw.n_ctx * tw.n_ff, "the CPU image's state holds the FFN hidden")
    t |> success(!empty(c.xqi) && !empty(c.att) && !empty(c.x1), "the CPU image's state holds the requant image, the scores and the conv stem")
}

[test(description = "The audio lane pick with a probing policy reads a pinned lane without probing - an exact pin never asks the home's q8 lane - and probes only where nothing names the lane; `audio_tower_serves_q8` under an exact pin answers the exact lane")]
def test_audio_lane_pin_before_probe(t : T?) {
    var probes = 0
    let exact = audio_lane_serves_q8(GemmLane.exact) $ {
        probes++
        return true
    }
    t |> success(!exact && probes == 0, "an exact pin answers the exact lane and never probes the q8 lane ({probes} probes)")
    let q8 = audio_lane_serves_q8(GemmLane.q8) $ {
        probes++
        return false
    }
    t |> success(q8 && probes == 0, "a q8 pin answers q8 with no probe ({probes} probes)")
    let policy = audio_lane_serves_q8(GemmLane.unset) $ {
        probes++
        return true
    }
    t |> success(policy && probes == 1, "unpinned, the probe is the policy, read once ({probes} probes)")
    set_audio_tower_q8(false)
    t |> success(!audio_tower_serves_q8(), "the standalone tower under an exact pin takes the exact lane")
    reset_audio_tower_q8()
}

[test(description = "GigaAM's lane pick reads its pin before the exact-lane probe: under a q8 pin `gigaam_serves_q8` answers q8 and under an exact pin the exact lane, whatever the home's exact seat would answer")]
def test_gigaam_lane_pin_before_probe(t : T?) {
    set_gigaam_q8(true)
    t |> success(gigaam_serves_q8(), "a q8 pin takes the q8 lane")
    set_gigaam_q8(false)
    t |> success(!gigaam_serves_q8(), "an exact pin takes the exact lane")
    reset_gigaam_q8()
}
