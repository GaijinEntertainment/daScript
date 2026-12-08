options gen2
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_math
require dasllama/dasllama_rope   // the angle/table generation under test
require math

[test(description = "`rope` is the identity at position 0, preserves each pair's norm, rotates a unit pair by exactly pos radians at head size 2, and makes q.k depend only on the position offset")]
def test_rope(t : T?) {
    // Position 0 -> angle 0 -> identity (cos 0 = 1, sin 0 = 0): nothing moves.
    t |> run("pos 0 is identity") @(t : T?) {
        var vec <- [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
        rope(vec, 0l, 4l, 6l)
        let orig <- [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
        for (i in range(6)) {
            t |> success(abs(vec[i] - orig[i]) < 1e-6)
        }
    }
    // A rotation preserves the length of each pair: v0^2 + v1^2 is unchanged.
    t |> run("preserves pair norm") @(t : T?) {
        var vec <- [1.0, 2.0, 3.0, 4.0]
        rope(vec, 7l, 4l, 4l)
        t |> success(abs((vec[0] * vec[0] + vec[1] * vec[1]) - 5.0) < 1e-4)   // 1^2+2^2
        t |> success(abs((vec[2] * vec[2] + vec[3] * vec[3]) - 25.0) < 1e-4)  // 3^2+4^2
    }
    // head_size 2 -> freq 1, so the single pair rotates by exactly `pos` radians.
    // [1,0] at pos 1 -> [cos 1, sin 1].
    t |> run("known rotation") @(t : T?) {
        var vec <- [1.0, 0.0]
        rope(vec, 1l, 2l, 2l)
        t |> success(abs(vec[0] - 0.5403023) < 1e-5)
        t |> success(abs(vec[1] - 0.8414710) < 1e-5)
    }
    // The defining property: Q.K depends only on the position OFFSET. Rotating a by m
    // and b by n, then dotting, equals rotating by 0 and (n-m). Here 5-3 == 2-0 == 2.
    t |> run("relative position invariance") @(t : T?) {
        var a1 <- [1.0, 2.0, 3.0, 4.0]
        var b1 <- [4.0, 3.0, 2.0, 1.0]
        rope(a1, 3l, 4l, 4l)
        rope(b1, 5l, 4l, 4l)
        var dot1 = 0.0
        for (i in range(4)) {
            dot1 += a1[i] * b1[i]
        }
        var a2 <- [1.0, 2.0, 3.0, 4.0]
        var b2 <- [4.0, 3.0, 2.0, 1.0]
        rope(a2, 0l, 4l, 4l)
        rope(b2, 2l, 4l, 4l)
        var dot2 = 0.0
        for (i in range(4)) {
            dot2 += a2[i] * b2[i]
        }
        t |> success(abs(dot1 - dot2) < 1e-3)
    }
}

// ===== dasllama_rope: the angle/table generation =====

def private ff_none() : array<float> {
    var e : array<float>
    return <- e
}

[test(description = "At position 0 both the two-table and packed rope builders write a cos row of exactly mscale and a sin row of exactly 0")]
def test_rope_gen_pos0(t : T?) {
    t |> run("pos 0: cos row = mscale exactly, sin row = 0, both layouts") @(t : T?) {
        var ct, st : array<float>
        var ff <- ff_none()
        build_rope_tabs(ct, st, 10000.0, 1.0, 1.5, ff, true, 0l, 1l, 8l)
        var packed : array<float>
        packed |> resize(8)
        build_rope_row_packed(packed, 0l, 0l, 8l, 10000.0, 1.0, 1.5, ff)
        for (j in range(4)) {
            t |> equal(ct[j], 1.5)
            t |> equal(st[j], 0.0)
            t |> equal(packed[j], 1.5)
            t |> equal(packed[4 + j], 0.0)
        }
        delete ct
        delete st
        delete packed
        delete ff
    }
}

[test(description = "`build_rope_tabs` with an all-ones rope_freqs factor array produces cos and sin tables bit-identical to the build with no factors")]
def test_rope_gen_ff_ones(t : T?) {
    t |> run("all-ones rope_freqs is bit-identical to no rope_freqs") @(t : T?) {
        var ones : array<float>
        ones |> resize(8)
        for (c in ones) {
            c = 1.0
        }
        var none <- ff_none()
        var c1, s1, c2, s2 : array<float>
        build_rope_tabs(c1, s1, 10000.0, 0.7, 1.0, ones, true, 5l, 3l, 16l)
        build_rope_tabs(c2, s2, 10000.0, 0.7, 1.0, none, true, 5l, 3l, 16l)
        var same = true
        for (ca, cb, sa, sb in c1, c2, s1, s2) {
            same &&= ca == cb && sa == sb
        }
        t |> success(same, "ff of ones must divide away exactly")
        delete ones
        delete none
        delete c1
        delete s1
        delete c2
        delete s2
    }
}

//! a float's rank on the ulp line: the raw bits for a non-negative value, mirrored for a negative one, so
//! -0.0 and +0.0 share rank 0 and a difference across the sign bit counts the values it spans
def private ulp_rank(x : float) : int64 {
    let bits = unsafe(reinterpret<int>(x))
    return bits >= 0 ? int64(bits) : -2147483648l - int64(bits)
}

def private ulps_apart(a, b : float) : int64 => abs(ulp_rank(a) - ulp_rank(b))

//! the two layouts agree to the ulp, not the bit: under -jit the packed row's single loop vectorizes
//! onto the aarch64 polynomial sin/cos rail while the tabs' nested loop stays on scalar libm, and the
//! two disagree in the last bit on a few elements; the multiplication orders still coincide at fscale=1
[test(description = "At fscale=1 the packed rope row and the two-table row agree within 1 ulp on every cos and sin, a 2-ulp poison lands outside that bar, and the ulp metric treats the two zeros as one value")]
def test_rope_gen_cross_layout(t : T?) {
    t |> run("packed row and two-tab row agree within 1 ulp at fscale=1 (the orders coincide there)") @(t : T?) {
        var ct, st : array<float>
        var ff <- ff_none()
        let pos = 37l
        let hs = 32l
        build_rope_tabs(ct, st, 10000.0, 1.0, 1.0, ff, true, pos, 1l, hs)
        var packed : array<float>
        packed |> resize(int(hs))
        build_rope_row_packed(packed, 0l, pos, hs, 10000.0, 1.0, 1.0, ff)
        var worst = 0l
        for (j in range(int(hs / 2l))) {
            worst = max(worst, ulps_apart(packed[j], ct[j]))
            worst = max(worst, ulps_apart(packed[int(hs / 2l) + j], st[j]))
        }
        t |> success(worst <= 1l, "layouts agree within 1 ulp at fscale=1 (worst {worst} ulp)")
        //! the bar's control: a cos value 2 ulps off its table twin lands outside it
        let poisoned = unsafe(reinterpret<float>(unsafe(reinterpret<int>(ct[3])) + 2))
        t |> success(ulps_apart(poisoned, ct[3]) > 1l, "a 2-ulp poison lands outside the bar")
        t |> equal(ulps_apart(-0.0, 0.0), 0l, "the two zeros are one value on the ulp line")
        t |> equal(ulps_apart(-1e-45, 1e-45), 2l, "a difference across the sign bit counts the values it spans")
        delete ct
        delete st
        delete packed
        delete ff
    }
}

[test(description = "`build_rope_tabs_rows` at position list [p] is bit-identical to `build_rope_tabs` starting at p for one position, with a non-trivial factor array")]
def test_rope_gen_rows_twin(t : T?) {
    t |> run("rows([p]) is bit-identical to tabs(start=p, npos=1)") @(t : T?) {
        var ff : array<float>
        ff |> resize(8)
        for (i in range(8)) {
            ff[i] = 1.0 + 0.25 * float(i)
        }
        var c1, s1, c2, s2 : array<float>
        var pos <- [1234l]
        build_rope_tabs_rows(c1, s1, 500000.0, 0.5, 0.8, ff, true, pos, 1l, 16l)
        build_rope_tabs(c2, s2, 500000.0, 0.5, 0.8, ff, true, 1234l, 1l, 16l)
        var same = true
        for (ca, cb, sa, sb in c1, c2, s1, s2) {
            same &&= ca == cb && sa == sb
        }
        t |> success(same, "the rows twin must match the table at the same position")
        delete ff
        delete c1
        delete s1
        delete c2
        delete s2
        delete pos
    }
}

def private imrope_axis_ref(j, sx, sy, sz, sw : int) : int {
    let sector = j % (sx + sy + sz + sw)
    if (sector % 3 == 1 && sector < 3 * sy) {
        return 1
    } elif (sector % 3 == 2 && sector < 3 * sz) {
        return 2
    } elif (sector % 3 == 0 && sector < 3 * sx) {
        return 0
    }
    return 3
}

[test(description = "The IMROPE table builder fed equal positions on all four axes produces tables bit-identical to the plain rows builder")]
def test_rope_gen_imrope_collapse(t : T?) {
    let qsec = int4(24, 20, 20, 0)
    // Text rows: all four sections carry the same position, so every dim reads it and the
    // table must be BIT-identical to the plain rows builder — the collapse that lets text
    // decoding stay on the untouched path.
    t |> run("all-equal positions collapse bit-exactly to the rows builder") @(t : T?) {
        var ff : array<float>
        var p4 <- [int4(7, 7, 7, 7), int4(1234, 1234, 1234, 1234), int4(0, 0, 0, 0)]
        var pl <- [7l, 1234l, 0l]
        var c1, s1, c2, s2 : array<float>
        build_rope_tabs_imrope(c1, s1, 1000000.0, 1.0, 1.0, ff, false, p4, qsec, 3l, 128l)
        build_rope_tabs_rows(c2, s2, 1000000.0, 1.0, 1.0, ff, false, pl, 3l, 128l)
        var same = true
        for (ca, cb, sa, sb in c1, c2, s1, s2) {
            same &&= ca == cb && sa == sb
        }
        t |> success(same, "the (p,p,p,p) collapse must be bit-exact")
        delete p4
        delete pl
        delete c1
        delete s1
        delete c2
        delete s2
    }
}

//! whether every half-dim of the one-row table `ct`/`st` built for `p` reads the axis `axis_of` assigns it
def private row_reads_axes(ct, st : array<float>; p : int4; theta : float; head_size : int; axis_of : block<(j : int) : int>) : bool {
    for (j in range(head_size / 2)) {
        let axis = invoke(axis_of, j)
        let freq = 1.0 / pow(theta, float(2 * j) / float(head_size))
        let angle = float(p[axis]) * freq
        // 1e-5, not bit-equal: under -jit the builder's cos and this recomputed one live in
        // different compilation units and drift by ulps; a wrong AXIS moves angles by O(1)
        return false if (!(abs(ct[j] - cos(angle)) < 1e-5 && abs(st[j] - sin(angle)) < 1e-5))
    }
    return true
}

[test(description = "On an image row with sections 24/20/20/0, every IMROPE half-dim reads the axis a per-element ggml-order sector walk assigns, within 1e-5, and the tail dims 61 and 62 are the identity")]
def test_rope_gen_imrope_reference(t : T?) {
    let qsec = int4(24, 20, 20, 0)
    // The sector walk, re-derived per element in a different loop order: every dim of
    // an image-shaped row must read the axis its section assigns it, including
    // the [24,20,20,0] tail (60->t, 61->e, 62->e, 63->t).
    t |> run("image row matches a per-element ggml-order reference") @(t : T?) {
        var ff : array<float>
        var p4 <- [int4(100, 103, 117, 0)]
        var ct, st : array<float>
        build_rope_tabs_imrope(ct, st, 1000000.0, 1.0, 1.0, ff, false, p4, qsec, 1l, 128l)
        t |> success(row_reads_axes(ct, st, p4[0], 1000000.0, 128, $(j) => imrope_axis_ref(j, 24, 20, 20, 0)), "every half-dim must read its IMROPE axis")
        t |> equal(imrope_axis_ref(60, 24, 20, 20, 0), 0)
        t |> equal(imrope_axis_ref(61, 24, 20, 20, 0), 3)
        t |> equal(imrope_axis_ref(62, 24, 20, 20, 0), 3)
        t |> equal(imrope_axis_ref(63, 24, 20, 20, 0), 0)
        t |> equal(ct[61], 1.0)
        t |> equal(st[61], 0.0)
        t |> equal(ct[62], 1.0)
        t |> equal(st[62], 0.0)
        delete p4
        delete ct
        delete st
    }
}

[test(description = "On an image row with qwen4exp's sections 11/11/10/0 over its 64 rotary dims at theta 1e7, the IMROPE table reads h on half-dims 1, 4 .. 31, w on 2, 5 .. 29 and t on the rest - the slices the original model lays over the temporal angles - within 1e-5, and the contiguous MROPE table of the same row does not")]
def test_rope_gen_imrope_partial_rotary(t : T?) {
    let qsec = int4(11, 11, 10, 0)
    t |> run("the partial-rotary image row follows the original model's h and w slices") @(t : T?) {
        var ff : array<float>
        var p4 <- [int4(17, 24, 36, 0)]
        var ct, st, cm, sm : array<float>
        build_rope_tabs_imrope(ct, st, 10000000.0, 1.0, 1.0, ff, false, p4, qsec, 1l, 64l)
        t |> success(row_reads_axes(ct, st, p4[0], 10000000.0, 64, $(j) => imrope_axis_ref(j, 11, 11, 10, 0)), "every half-dim must read its IMROPE axis")
        var sliced = true
        for (j in range(32)) {
            let want = j % 3 == 1 ? 1 : (j % 3 == 2 && j < 30 ? 2 : 0)
            sliced &&= imrope_axis_ref(j, 11, 11, 10, 0) == want
        }
        t |> success(sliced, "the sector walk is the original's slices: h = 1, 4 .. 31, w = 2, 5 .. 29, t the rest")
        build_rope_tabs_mrope(cm, sm, 10000000.0, 1.0, 1.0, ff, false, p4, qsec, 1l, 64l)
        t |> success(!row_reads_axes(cm, sm, p4[0], 10000000.0, 64, $(j) => imrope_axis_ref(j, 11, 11, 10, 0)), "control: the contiguous table of the same row does not read the interleaved axes")
        delete p4
        delete ct
        delete st
        delete cm
        delete sm
    }
}

[test(description = "Changing only the h position of an IMROPE row moves exactly the half-dims the sector walk assigns to h and no others")]
def test_rope_gen_imrope_shape(t : T?) {
    let qsec = int4(24, 20, 20, 0)
    // Perturbing ONE axis moves exactly that axis's dims: h (the grid row) owns the
    // j%3==1 half-dims below 60 and nothing else.
    t |> run("an h perturbation touches exactly the h dims") @(t : T?) {
        var ff : array<float>
        var pa <- [int4(50, 52, 57, 0)]
        var pb <- [int4(50, 53, 57, 0)]
        var ca, sa, cb, sb : array<float>
        build_rope_tabs_imrope(ca, sa, 1000000.0, 1.0, 1.0, ff, false, pa, qsec, 1l, 128l)
        build_rope_tabs_imrope(cb, sb, 1000000.0, 1.0, 1.0, ff, false, pb, qsec, 1l, 128l)
        var shape_ok = true
        for (j in range(64)) {
            let moved = ca[j] != cb[j] || sa[j] != sb[j]
            let is_h = imrope_axis_ref(j, 24, 20, 20, 0) == 1
            if (is_h) {
                shape_ok &&= moved
            } else {
                shape_ok &&= !moved
            }
        }
        t |> success(shape_ok, "only the h-axis dims may move when h moves")
        delete pa
        delete pb
        delete ca
        delete sa
        delete cb
        delete sb
    }
}

// the NON-interleaved walk: sections read as contiguous ranges
def private mrope_axis_ref(j, sx, sy, sz : int) : int {
    if (j >= sx + sy + sz) {
        return 3
    } elif (j >= sx + sy) {
        return 2
    } elif (j >= sx) {
        return 1
    }
    return 0
}

[test(description = "The non-interleaved MROPE builder collapses bit-exactly to the rows builder on equal positions, reads each axis over its contiguous section within 1e-5, and differs from IMROPE on an image row")]
def test_rope_gen_mrope_noninterleaved(t : T?) {
    let qsec = int4(16, 24, 24, 0)   // the qwen2vl decoder's sections
    t |> run("the contiguous-section walk: collapse, reference, and the imrope divergence") @(t : T?) {
        var ff : array<float>
        // text rows collapse bit-exactly to the rows builder, like the interleaved form
        var p4 <- [int4(7, 7, 7, 7), int4(1234, 1234, 1234, 1234)]
        var pl <- [7l, 1234l]
        var c1, s1, c2, s2 : array<float>
        build_rope_tabs_mrope(c1, s1, 1000000.0, 1.0, 1.0, ff, false, p4, qsec, 2l, 128l)
        build_rope_tabs_rows(c2, s2, 1000000.0, 1.0, 1.0, ff, false, pl, 2l, 128l)
        var same = true
        for (ca, cb, sa, sb in c1, c2, s1, s2) {
            same &&= ca == cb && sa == sb
        }
        t |> success(same, "the (p,p,p,p) collapse must be bit-exact")
        // an image-shaped row reads each axis over its CONTIGUOUS range, frequencies continuous
        var pi4 <- [int4(100, 103, 117, 0)]
        var ct, st : array<float>
        build_rope_tabs_mrope(ct, st, 1000000.0, 1.0, 1.0, ff, false, pi4, qsec, 1l, 128l)
        t |> success(row_reads_axes(ct, st, pi4[0], 1000000.0, 128, $(j) => mrope_axis_ref(j, 16, 24, 24)), "every half-dim must read its contiguous-section axis")
        // the two walks must genuinely differ on grid rows (same sections both ways)
        var ci, si : array<float>
        build_rope_tabs_imrope(ci, si, 1000000.0, 1.0, 1.0, ff, false, pi4, qsec, 1l, 128l)
        var differs = false
        for (j in range(64)) {
            differs ||= ct[j] != ci[j] || st[j] != si[j]
        }
        t |> success(differs, "interleaved and contiguous walks differ on an image row")
        delete p4
        delete pl
        delete pi4
        delete c1
        delete s1
        delete c2
        delete s2
        delete ct
        delete st
        delete ci
        delete si
    }
}

[test(description = "`mrope_span_positions` maps the head sequentially, the image span to (pos0, row, col, 0) and resumes the tail at pos0 plus the grid's long side, and panics when the span count mismatches the grid")]
def test_mrope_span_positions(t : T?) {
    // the decoder walk: head sequential, span (pos0, pos0+i/nx, pos0+i%nx, 0), tail from
    // pos0 + max(nx, ny) — the grid's long side, not its row count
    t |> run("the quantum map follows the mtmd walk") @(t : T?) {
        var map : array<int4>
        mrope_span_positions(map, 10l, 12l, 3l, 9l, 3l, 2l)
        t |> equal(map[0], int4(10, 10, 10, 10))
        t |> equal(map[2], int4(12, 12, 12, 12))
        t |> equal(map[3], int4(13, 13, 13, 0))
        t |> equal(map[4], int4(13, 13, 14, 0))
        t |> equal(map[5], int4(13, 13, 15, 0))
        t |> equal(map[6], int4(13, 14, 13, 0))
        t |> equal(map[8], int4(13, 14, 15, 0))
        // tail resumes at pos0 + max(3, 2) = 16, NOT pos0 + 6 rows
        t |> equal(map[9], int4(16, 16, 16, 16))
        t |> equal(map[11], int4(18, 18, 18, 18))
        delete map
    }
    t |> run("a grid that does not match the span row count panics") @(t : T?) {
        var tripped = false
        try {
            var map : array<int4>
            mrope_span_positions(map, 0l, 8l, 2l, 6l, 3l, 2l)
            delete map
        } recover {
            tripped = true
        }
        t |> success(tripped, "4 span rows vs a 3x2 grid must refuse")
    }
}

[test(description = "The qwen3vl vision rope table lays the h ladder then a restarted w ladder per row within 1e-5 of a per-element reference, and position (0,0) is exactly the identity row")]
def test_rope_gen_vision(t : T?) {
    // The qwen3vl ViT table: hs/2 slots per row — the h ladder then the w ladder restarted,
    // freq divisor hs/2 (VISION mode: sections hs/4 x4, each axis independent).
    t |> run("vision table matches the per-element ladder reference") @(t : T?) {
        var p2 <- [int2(3, 11), int2(0, 0)]
        var ct, st : array<float>
        build_rope_tabs_vision(ct, st, 10000.0, p2, 2l, 72l)
        var same = true
        for (j in range(36)) {
            let jj = j % 18
            let freq = 1.0 / pow(10000.0, float(2 * jj) / 36.0)
            let a0 = float(j < 18 ? 3 : 11) * freq
            // 1e-5, not bit-equal: cross-compilation-unit cos drifts by ulps under -jit
            same &&= abs(ct[j] - cos(a0)) < 1e-5 && abs(st[j] - sin(a0)) < 1e-5
            same &&= ct[36 + j] == 1.0 && st[36 + j] == 0.0
        }
        t |> success(same, "h slots then a restarted w ladder; (0,0) is the identity row")
        delete p2
        delete ct
        delete st
    }
}

[test(description = "mscale is a pure post-scale: rope tables built with mscale 2 equal exactly twice those built with mscale 1")]
def test_rope_gen_mscale(t : T?) {
    t |> run("mscale is a pure post-scale: mscale=2 row == 2 x mscale=1 row") @(t : T?) {
        var ff <- ff_none()
        var c1, s1, c2, s2 : array<float>
        build_rope_tabs(c1, s1, 10000.0, 1.3, 1.0, ff, true, 9l, 2l, 8l)
        build_rope_tabs(c2, s2, 10000.0, 1.3, 2.0, ff, true, 9l, 2l, 8l)
        var same = true
        for (ca, cb, sa, sb in c1, c2, s1, s2) {
            same &&= cb == 2.0 * ca && sb == 2.0 * sa
        }
        t |> success(same, "x2 by mscale must be exact")
        delete ff
        delete c1
        delete s1
        delete c2
        delete s2
    }
}

[test(description = "`rope_factor_tensor` picks the long LongRoPE set only past the original context, the short set at or under it or with no original, a lone set at any context, rope_freqs alone, and none otherwise")]
def test_rope_factor_tensor(t : T?) {
    t |> run("the factor tensor follows the file's tensors and its context") @(t : T?) {
        // Phi-3.5: two LongRoPE sets, the long one past the original
        // 4096, the short one within it
        let short_set = "rope_factors_short.weight"
        let long_set = "rope_factors_long.weight"
        t |> equal(long_set, rope_factor_tensor(true, true, false, 131072l, 4096l),
                   "a 128k file past its 4096 original")
        t |> equal(short_set, rope_factor_tensor(true, true, false, 4096l, 4096l),
                   "at the original context")
        t |> equal(short_set, rope_factor_tensor(true, true, false, 2048l, 4096l), "under it")
        t |> equal(short_set, rope_factor_tensor(true, true, false, 131072l, 0l),
                   "a file that names no original context keeps the short set")
        // one set alone serves at any context
        t |> equal(short_set, rope_factor_tensor(true, false, false, 131072l, 4096l),
                   "the short set alone")
        t |> equal(long_set, rope_factor_tensor(false, true, false, 4096l, 4096l),
                   "the long set alone")
        // Llama-3.1's one rope_freqs, and a file with no factors
        t |> equal("rope_freqs.weight", rope_factor_tensor(false, false, true, 131072l, 8192l),
                   "a lone rope_freqs")
        t |> equal("", rope_factor_tensor(false, false, false, 131072l, 8192l), "none")
    }
}
