options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_core   // with_dasllama_jobque
require dasllama/dasllama_common   // FfnAct, gate_rows
require dasllama/dasllama_cpu_attn
require dasllama/dasllama_cpu_deltanet
require dasllama/dasllama_cpu_ffn
require dasllama/dasllama_kqformat
require _cpu_planes
require math

// The steps of a CPU driver's layers that are more than a multiply, over made-up weights, each against a plain loop. No model.

def private noise(n : int64; salt : uint; size : float = 1.0) : array<float> =>
    <- [for (i in range64(n)); size * (float(mix(uint(i) * 7u + salt) & 4095u) / 2048.0 - 1.0)]

def private at(a : array<float>; i : int64 = 0l) : float const? => unsafe(addr<float const?>(a[i]))

def private to(var a : array<float>; i : int64 = 0l) : float? => unsafe(addr(a[i]))

let private DIM = 1024l
let private HIDDEN = 2048l

let private KINDS_GATE <- [KqFmt.q8, KqFmt.k4, KqFmt.q8, KqFmt.k6, KqFmt.nv4, KqFmt.k5]
let private KINDS_UP <- [KqFmt.q8, KqFmt.k4, KqFmt.k4, KqFmt.q8, KqFmt.nv4, KqFmt.k6]
let private KINDS_DOWN <- [KqFmt.q8, KqFmt.k4, KqFmt.k6, KqFmt.q8, KqFmt.nv4, KqFmt.q8]

//! the block over the three planes: in one fork, and as its three multiplies with the activation between them
def private ffn_twice(t : T?; gate, up, down : CpuPlane; act : FfnAct; vec : bool; what : string) {
    var x <- cpu_rows(DIM, 1l, [gate, up])
    var hid <- cpu_rows(HIDDEN, 1l, [down])
    var inscope row <- noise(DIM, 5u)
    var inscope mid, want, got, onto : array<float>
    mid |> resize(2l * HIDDEN)
    want |> resize(DIM)
    got |> resize(DIM)
    feed_rows(x, at(row), 1l)
    cpu_mul(gate, x, to(mid))
    cpu_mul(up, x, to(mid, HIDDEN))
    gate_rows(to(mid), at(mid, HIDDEN), act, vec, HIDDEN, 0, 1)
    feed_rows(hid, at(mid), 1l)
    cpu_mul(down, hid, to(want))
    var room <- cpu_rows(HIDDEN, 1l, [down])
    var inscope stages : array<int3>
    stages |> resize(2)
    for (add in [true, false]) {
        mid |> nan_fill
        got |> nan_fill
        onto := row
        var f = gated_ffn(gate, up, down, act, to(mid), room)
        f.vec = vec
        one_fork_ffn_row(f, cpu_acts(x, gate.fmt), cpu_acts(x, up.fmt), to(got), add ? to(onto) : null, stages)
        same(t, got, want, what)
        for (r, w in row, want) {
            r += add ? w : 0.0
        }
        same(t, onto, row, "{what}, added to the row it came from: {add}")
        row := noise(DIM, 5u)
    }
}

[test(description = "a row through the feed-forward block in one fork is, bit for bit, the row through its three multiplies and the activation one after another, for planes of one format and of several and for every activation")]
def test_cpu_ffn(t : T?) {
    with_cpu_box() $(box) {
        if (!empty(box.slow) || get_dispatch_lanes() < 2) {
            t->skip("one fork takes the generated kernels and two lanes")
            return
        }
        for (fg, fu, fd in KINDS_GATE, KINDS_UP, KINDS_DOWN) {
            let gate <- cpu_made(box, fg, HIDDEN, DIM, 0.5)
            let up <- cpu_made(box, fu, HIDDEN, DIM)
            let down <- cpu_made(box, fd, DIM, HIDDEN, 0.75)
            t |> success(one_fork_ffn_ok(gate.w, up.w, down.w), "{fg} {fu} {fd} goes in one fork")
            ffn_twice(t, gate.w, up.w, down.w, FfnAct.silu, true, "{fg}, {fu}, {fd}")
            continue if (fg != KqFmt.q8 || fd != KqFmt.q8)
            for (act in [FfnAct.silu, FfnAct.gelu, FfnAct.swiglu_oai]) {
                for (vec in [true, false]) {
                    ffn_twice(t, gate.w, up.w, down.w, act, vec, "{act}, by fours: {vec}")
                }
            }
        }
        let odd <- cpu_made(box, KqFmt.k4, HIDDEN + 64l, DIM)
        var back <- cpu_made(box, KqFmt.q8, DIM, HIDDEN + 64l)
        t |> success(one_fork_ffn_ok(odd.w, odd.w, back.w), "parts of 32 rows")
        set_jobque_team_mode(false)
        t |> success(one_fork_ffn_takes(odd.w, odd.w, back.w) && !one_fork_ffn_ok(odd.w, odd.w, back.w), "not while the job threads take jobs one by one")
        set_jobque_team_mode(true)
        let fused = get_fused_decode()
        set_fused_decode(false)
        t |> success(!one_fork_ffn_ok(odd.w, odd.w, back.w), "not where the box's settings keep a step's multiplies apart")
        set_fused_decode(fused)
        back.w.fmt = KqFmt.k4
        t |> success(!one_fork_ffn_ok(odd.w, odd.w, back.w), "the down plane reads whole superblocks")
    }
}

let private NET = DnShape(key_heads = 2l, heads = 4l, ds = 32l, back = 3l, eps = 1.0e-6)

//! made-up weights of a layer, and the projections of `n` rows
struct private Net {
    conv : array<float>
    a : array<float>
    dt : array<float>
    norm : array<float>
    qkv : array<float>
    z : array<float>
    beta : array<float>
    g : array<float>
    n : int64
}

def private net(n : int64; salt : uint) : Net {
    let di = NET.heads * NET.ds
    var m = Net(n = n, conv <- noise(dn_width(NET) * 4l, 1u, 0.5), a <- [for (h in range64(NET.heads)); -0.02 * float(h + 1l)], dt <- noise(NET.heads, 2u),
        norm <- [for (v in noise(NET.ds, 3u, 0.3)); 1.0 + v], qkv <- noise(n * dn_width(NET), salt), z <- noise(n * di, salt + 1u, 2.0),
        beta <- noise(n * NET.heads, salt + 2u), g <- noise(n * NET.heads, salt + 3u))
    return <- m
}

def private weights(m : Net) : DnWeights => DnWeights(conv = at(m.conv), a = at(m.a), dt = at(m.dt), norm = at(m.norm))

struct private OneStream {
    hist : array<float>
    state : array<float>
    conv : array<float>
    sk : array<float>
}

def private stream() : OneStream {
    var s : OneStream
    s.hist |> resize(NET.back * dn_width(NET))
    s.state |> resize(NET.heads * NET.ds * NET.ds)
    s.conv |> resize(dn_width(NET))
    s.sk |> resize(NET.heads * NET.ds)
    return <- s
}

def private row_of(var s : OneStream) : DnRow => DnRow(hist = to(s.hist), state = to(s.state), conv = to(s.conv), sk = to(s.sk))

def private l2(a : array<float>; from, n : int64) : float {
    var sum = 0.0
    for (i in range64(n)) {
        sum += a[from + i] * a[from + i]
    }
    return sqrt(sum)
}

//! the layer a row, a head and a sum at a time, from the first row: S = e^g S + k (v - k S e^g) beta, o = q S
def private plain_net(m : Net; sigmoid_z : bool) : array<float> {
    let ds = NET.ds
    let kd = NET.key_heads * ds
    let cd = dn_width(NET)
    let di = NET.heads * ds
    var s, c, out : array<float>
    s |> resize(NET.heads * ds * ds)
    c |> resize(cd)
    out |> resize(m.n * di)
    for (r in range64(m.n)) {
        for (ch in range64(cd)) {
            var sum = 0.0
            for (k in range64(4l)) {
                sum += r - 3l + k >= 0l ? m.qkv[(r - 3l + k) * cd + ch] * m.conv[ch * 4l + k] : 0.0
            }
            c[ch] = sum / (1.0 + exp(-sum))
        }
        for (h in range64(NET.heads)) {
            let q = (h % 2l) * ds
            let nq = l2(c, q, ds) * sqrt(float(ds))
            let nk = l2(c, kd + q, ds)
            let decay = exp(m.a[h] * log(1.0 + exp(m.g[r * NET.heads + h] + m.dt[h])))
            let beta = 1.0 / (1.0 + exp(-m.beta[r * NET.heads + h]))
            var inscope o <- [for (_ in range64(ds)); 0.0]
            for (j in range64(ds)) {
                var sk = 0.0
                for (i in range64(ds)) {
                    sk += c[kd + q + i] / nk * s[(h * ds + i) * ds + j] * decay
                }
                let delta = (c[2l * kd + h * ds + j] - sk) * beta
                for (i in range64(ds)) {
                    let v = s[(h * ds + i) * ds + j] * decay + c[kd + q + i] / nk * delta
                    s[(h * ds + i) * ds + j] = v
                    o[j] += c[q + i] / nq * v
                }
            }
            let rms = sqrt(l2(o, 0l, ds) * l2(o, 0l, ds) / float(ds) + NET.eps)
            for (j in range64(ds)) {
                let z = m.z[(r * NET.heads + h) * ds + j]
                out[(r * NET.heads + h) * ds + j] = o[j] / rms * m.norm[j] * (sigmoid_z ? 1.0 : z) / (1.0 + exp(-z))
            }
        }
    }
    return <- out
}

//! rows `r0` to `r1` of the net as a window over the stream; `caps` keeps states on the way
def private window(d : DnShape; m : Net; var s : OneStream; r0, r1 : int64; var out : array<float>; caps : DnCaptures = DnCaptures()) {
    let cd = dn_width(NET)
    let di = NET.heads * NET.ds
    let n = r1 - r0
    var inscope conv, taps, room : array<float>
    conv |> resize(n * cd)
    taps |> resize(4l * cd)
    room |> resize(NET.heads * dn_chunk_room(NET.ds))
    dn_conv_window(d, weights(m), at(m.qkv, r0 * cd), at(s.hist), n, to(taps), to(conv), true)
    dn_conv_hist_at(to(s.hist), at(m.qkv, r0 * cd), at(s.hist), n, cd, NET.back)
    dn_scan_window(d, weights(m), to(s.state), at(conv), at(m.z, r0 * di), at(m.beta, r0 * NET.heads), at(m.g, r0 * NET.heads), n, to(room), to(out, r0 * di), true, caps)
}

[test(description = "a prompt through the deltanet a row at a time, in one window and in three, the last of two rows, gives what a plain loop does, and the same state; a state kept on the way is that of the rows up to there")]
def test_cpu_deltanet(t : T?) {
    with_dasllama_jobque() {
        for (sigmoid_z in [false, true]) {
            var d = NET
            d.sigmoid_z = sigmoid_z
            prompt_through(t, d)
        }
    }
}

def private prompt_through(t : T?; d : DnShape) {
    let N = 150l
    let di = NET.heads * NET.ds
    var m <- net(N, 11u)
    var inscope want <- plain_net(m, d.sigmoid_z)
    var steps <- stream()
    var got : array<float>
    got |> resize(N * di)
    var whole_out := got
    var cut_out := got
    var whole <- stream()
    let kept <- stream()
    let keep_at = fixed_array(90l)
    unsafe {
        let where_ = fixed_array(intptr(addr(kept.state[0])))
        window(d, m, whole, 0l, N, whole_out, DnCaptures(n = 1l, rows = addr(keep_at[0]), states = addr(where_[0])))
    }
    var cut <- stream()
    window(d, m, cut, 0l, 90l, cut_out)
    near(t, kept.state, cut.state, NET.ds * NET.ds, 1.0e-5, "a head's state after 90 rows")
    window(d, m, cut, 90l, N - 2l, cut_out)
    window(d, m, cut, N - 2l, N, cut_out)
    for (r in range64(N)) {
        var row = row_of(steps)
        dn_step(d, weights(m), unsafe(addr(row)), 1l, at(m.qkv, r * dn_width(NET)), to(m.z, r * di), to(m.beta, r * NET.heads), to(m.g, r * NET.heads), to(got, r * di))
    }
    near(t, got, want, di, 1.0e-3, "steps")
    near(t, whole_out, want, di, 1.0e-3, "a window")
    near(t, cut_out, want, di, 1.0e-3, "three windows")
    near(t, whole.state, steps.state, NET.ds * NET.ds, 1.0e-4, "a head's state after the window")
    near(t, cut.state, steps.state, NET.ds * NET.ds, 1.0e-4, "a head's state after the three")
    same(t, whole.hist, steps.hist, "the last three rows, as the convolution keeps them")
    same(t, cut.hist, steps.hist, "... and after the window of two")
}

[test(description = "a step of several streams gives each, bit for bit, what it gets alone, on a state of its own")]
def test_cpu_deltanet_streams(t : T?) {
    with_dasllama_jobque() {
        let di = NET.heads * NET.ds
        var alone, together : array<OneStream>
        for (_ in range(3)) {
            alone |> emplace(stream())
            together |> emplace(stream())
        }
        for (turn in range(5)) {
            var one <- net(3l, uint(turn) * 31u)
            var all <- net(3l, uint(turn) * 31u)
            var inscope a, b : array<float>
            a |> resize(3l * di)
            b |> resize(3l * di)
            var inscope rows <- [for (s in together); row_of(s)]
            dn_step(NET, weights(all), unsafe(addr(rows[0])), 3l, at(all.qkv), to(all.z), to(all.beta), to(all.g), to(b))
            for (s, i in alone, range64(3l)) {
                var row = row_of(s)
                dn_step(NET, weights(one), unsafe(addr(row)), 1l, at(one.qkv, i * dn_width(NET)), to(one.z, i * di), to(one.beta, i * NET.heads), to(one.g, i * NET.heads), to(a, i * di))
            }
            same(t, b, a, "step {turn}")
        }
        for (a, b in alone, together) {
            same(t, b.state, a.state, "a stream's state")
            same(t, b.hist, a.hist, "a stream's last rows")
        }
    }
}

//! each row over the keys up to its own, or with `all` over every one
def private plain_attention(a : CpuAttn; q, k, v : array<float>; rows : int64; all : bool = false) : array<float> {
    var out : array<float>
    out |> resize(rows * a.heads * a.width)
    for (r in range64(rows)) {
        let keys = all ? rows : r + 1l
        for (h in range64(a.heads)) {
            let kv = h * a.kv_heads / a.heads
            var inscope weights <- [for (_ in range64(keys)); 0.0]
            var total = 0.0
            for (p in range64(keys)) {
                for (i in range64(a.width)) {
                    weights[p] += q[(r * a.heads + h) * a.width + i] * k[(p * a.kv_heads + kv) * a.width + i]
                }
                weights[p] = exp(weights[p] * a.scale)
                total += weights[p]
            }
            for (p in range64(keys)) {
                for (i in range64(a.width)) {
                    out[(r * a.heads + h) * a.width + i] += weights[p] / total * v[(p * a.kv_heads + kv) * a.width + i]
                }
            }
        }
    }
    return <- out
}

let private ROWS = 200l
let private CTX = 256l
let private CUT = 180l                  //!< the first window's rows

struct private Kept {
    k : array<uint8>
    v : array<uint8>
}

def private kept(a : CpuAttn) : Kept {
    var s : Kept
    s.k |> resize(cpu_kv_bytes(a, a.keys, CTX))
    s.v |> resize(cpu_kv_bytes(a, a.values, CTX))
    return <- s
}

def private put(a : CpuAttn; var s : Kept; from, rows : int64; keys, values : array<float>; room : CpuAttnRoom) {
    let wide = a.kv_heads * a.width
    var inscope k := keys           // tq4 turns what it is given
    var inscope v := values
    put_kv(a, unsafe(addr(s.k[0])), unsafe(addr(s.v[0])), from, rows, to(k, from * wide), to(v, from * wide), room)
}

def private rows_at(a : array<float>; wide : int64; rows : array<int64>) : array<float> => <- [for (i in range64(wide * long_length(rows))); a[rows[i / wide] * wide + i % wide]]

def private attention_of(t : T?; a : CpuAttn; bar : float; threads : bool) {
    let wide = a.heads * a.width
    let what = "{a.keys} keys, {a.values} values, on threads: {threads}"
    let apart = bar > 0.1 ? 6.0 : 10.0      // rows of 4 bits are an eighth out by themselves
    var inscope q <- noise(ROWS * wide, 21u)
    var inscope keys <- noise(ROWS * a.kv_heads * a.width, 22u)
    var inscope values <- noise(ROWS * a.kv_heads * a.width, 23u)
    var inscope want <- plain_attention(a, q, keys, values, ROWS)
    var room <- cpu_attn_room(a, 2l, CTX)
    var first <- kept(a)
    var second <- kept(a)
    var inscope got : array<float>
    got |> resize(ROWS * wide)
    var inscope asked := q
    with_threads(threads) {
        put(a, first, 0l, CUT, keys, values, room)
        attend_window(a, at_bytes(first.k), at_bytes(first.v), 0l, CUT, to(asked), room, to(got))
        put(a, first, CUT, ROWS - CUT, keys, values, room)
        attend_window(a, at_bytes(first.k), at_bytes(first.v), CUT, ROWS - CUT, to(asked, CUT * wide), room, to(got, CUT * wide))
        put(a, second, 0l, 71l, keys, values, room)       // the second stream has the first rows alone
    }
    near(t, got, want, wide, bar, "{what}: two windows", apart)
    unsafe {
        let streams = fixed_array(CpuAttnRow(k = addr(first.k[0]), v = addr(first.v[0]), at = ROWS - 1l), CpuAttnRow(k = addr(second.k[0]), v = addr(second.v[0]), at = 70l))
        var inscope two <- rows_at(q, wide, [ROWS - 1l, 70l])
        var inscope both <- rows_at(want, wide, [ROWS - 1l, 70l])
        var inscope y : array<float>
        y |> resize(2l * wide)
        attend_step(a, addr(streams[0]), 2l, to(two), room, to(y))
        near(t, y, both, wide, bar, "{what}: a step", apart)
        panics(t, "three rows into room for two") {
            attend_step(a, addr(streams[0]), 3l, to(two), room, to(y))
        }
        panics(t, "a window past the context") {
            attend_window(a, at_bytes(first.k), at_bytes(first.v), CUT, CTX, to(asked), room, to(got))
        }
    }
}

def private at_bytes(a : array<uint8>) : uint8 const? => unsafe(addr<uint8 const?>(a[0]))

[test(description = "a prompt's rows and a step's attend to the keys up to their own place as a plain loop does, whatever the keys and the values are kept in, on the job threads and off them, more heads than key heads")]
def test_cpu_attention(t : T?) {
    with_dasllama_jobque() {
        for (kdt, vdt, bar in [KVDtype.f32, KVDtype.f16, KVDtype.q8_0, KVDtype.q8_0, KVDtype.tq4, KVDtype.tq4, KVDtype.f16, KVDtype.nvfp4],
            [KVDtype.f32, KVDtype.f16, KVDtype.q8_0, KVDtype.f16, KVDtype.tq4, KVDtype.f16, KVDtype.tq4, KVDtype.nvfp4], [1.0e-4, 1.0e-3, 3.0e-2, 3.0e-2, 0.16, 0.06, 0.16, 0.16]) {
            let a = CpuAttn(heads = 4l, kv_heads = 2l, width = 64l, scale = 0.125, keys = kdt, values = vdt)
            t |> success(cpu_attn_serves(a), "{kdt}, {vdt}")
            attention_of(t, a, bar, true)
            attention_of(t, a, bar, false)
        }
    }
}

[test(description = "a picture's rows attend to every key as a plain loop does, for heads of whole blocks and not, on the job threads and off them, into a place of its own and over its queries")]
def test_cpu_attention_over_all(t : T?) {
    with_dasllama_jobque() {
        for (kv_heads, width in [4l, 2l, 4l], [72l, 64l, 40l]) {
            let a = CpuAttn(heads = 4l, kv_heads = kv_heads, width = width, scale = 0.125, keys = KVDtype.f32, values = KVDtype.f32)
            let wide = a.heads * a.width
            var inscope q <- noise(ROWS * wide, 31u)
            var inscope keys <- noise(ROWS * kv_heads * width, 32u)
            var inscope values <- noise(ROWS * kv_heads * width, 33u)
            var inscope want <- plain_attention(a, q, keys, values, ROWS, true)
            var inscope k <- [for (_ in range64(packed_floats(a, ROWS))); FLT_MAX]      // what no row is packed into must not count
            var inscope v := k
            for (i in range64(ROWS)) {
                pack_row(a, to(k), to(v), i, ROWS, at(keys, i * kv_heads * width), at(values, i * kv_heads * width))
            }
            var room <- cpu_attn_room(a, 0l, 0l)
            for (threads in [true, false]) {
                var inscope got : array<float>
                got |> resize(ROWS * wide)
                with_threads(threads) {
                    attend_all(a, to(k), to(v), ROWS, at(q), room, to(got))
                }
                near(t, got, want, wide, 1.0e-4, "{kv_heads} key heads of {width}, on threads: {threads}")
                var inscope over := q
                with_threads(threads) {
                    attend_all(a, to(k), to(v), ROWS, at(over), room, to(over))
                }
                near(t, over, want, wide, 1.0e-4, "over its queries")
            }
        }
    }
}

[test(description = "keys and values in no format yet are not served, nor heads that a format's whole blocks do not fit, and room made before the job threads are up is refused once they are")]
def test_cpu_attention_refuses(t : T?) {
    var a = CpuAttn(heads = 4l, kv_heads = 2l, width = 48l, scale = 0.125, keys = KVDtype.f16, values = KVDtype.f16)
    t |> success(cpu_attn_serves(a), "half floats, whatever the width")
    var early <- cpu_attn_room(a, 1l, CTX)
    with_dasllama_jobque() {
        if (get_dispatch_slot_bound() > 1) {
            var s <- kept(a)
            var inscope q <- noise(a.heads * a.width, 1u)
            var inscope y := q
            panics(t, "room for one lane") {
                attend_window(a, at_bytes(s.k), at_bytes(s.v), 0l, 1l, to(q), early, to(y))
            }
        }
    }
    a.values = KVDtype.q8_0
    t |> success(!cpu_attn_serves(a), "8 bits go by blocks of 32")
    a.width = 64l
    t |> success(cpu_attn_serves(a))
    a.width = 96l
    a.keys = KVDtype.tq4
    t |> success(!cpu_attn_serves(a), "tq4 turns heads of a power of two")
    a.keys = KVDtype.nvfp4
    t |> success(!cpu_attn_serves(a), "nvfp4 goes by groups of 64")
    a.keys = KVDtype.automatic
    t |> success(!cpu_attn_serves(a), "an ask is no format")
    panics(t, "room for such keys") {
        var room <- cpu_attn_room(a, 1l, CTX)
        delete room
    }
}
