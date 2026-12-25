options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_deltanet shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_math   // sigmoid_f32, softplus, sig_gate, silu_f32
require dasllama/dasllama_math
require dasllama/dasllama_par
require math

//! Gated DeltaNet on the CPU, over the projections of its rows: q, k and v fused in one row of `dn_width` floats, the z gate, and one
//! beta and one g per head. A step's rows go through `dn_step`, each on its own stream's state; a prompt's window through `dn_conv_window`
//! and `dn_scan_window`, which advance one stream's state a chunk of rows at a time.

struct DnShape {
    key_heads : int64                   //!< q and k heads: they repeat over the value heads
    heads : int64
    ds : int64                          //!< a head's width, a multiple of 4: a window's convolution goes four channels at a time; the state is ds by ds
    back : int64                        //!< the rows the convolution looks back, the row itself apart
    eps : float
    sigmoid_z : bool                    //!< the z gate is a sigmoid, not SiLU
}

//! the floats of a fused q, k, v row, and of what the convolution puts out
def dn_width(d : DnShape) : int64 => (2l * d.key_heads + d.heads) * d.ds

//! a layer's floats that are no projection
struct DnWeights {
    conv : float const?                 //!< back + 1 a channel, the oldest first
    a : float const?                    //!< a head: -exp(A_log)
    dt : float const?                   //!< a head
    norm : float const?                 //!< ds, over what comes out of a head
}

//! one row of a step: its stream's state, and room of its own
struct DnRow {
    @do_not_delete hist : float?                       //!< `back` a channel, the oldest first
    @do_not_delete state : float?                      //!< heads * ds * ds
    @do_not_delete conv : float?                       //!< room: dn_width
    @do_not_delete sk : float?                         //!< room: heads * ds
}

//! places in a window whose state is kept: the state after `rows[i]` rows of it goes to the address `states[i]`
struct DnCaptures {
    n : int64
    rows : int64 const?
    states : uint64 const?
}

let DN_CHUNK = 64l                      //!< the rows `dn_scan_window` advances the state over at once

//! the floats of room a head of `dn_scan_window` works in
def dn_chunk_room(ds : int64) : int64 => 8l * DN_CHUNK * ds + 2l * DN_CHUNK * DN_CHUNK + 3l * DN_CHUNK

// Causal depthwise conv1d, one token step: per channel, dot the taps of history plus the current input
// against that channel's weights (oldest first), then shift the history. The accumulation order is fixed: it is the reference's.
def private dn_conv_step(var outp : float?; var st : float?; inp : float const?; w : float const?; channels, taps : int64) {
    unsafe {
        for (ch in range64(channels)) {
            let sb = ch * taps
            let wb = ch * (taps + 1l)
            var acc = 0.0
            for (k in range64(taps)) {
                acc += st[sb + k] * w[wb + k]
            }
            let cur = inp[ch]
            acc += cur * w[wb + taps]
            for (k in range64(taps - 1l)) {
                st[sb + k] = st[sb + k + 1l]
            }
            st[sb + taps - 1l] = cur
            outp[ch] = acc
        }
    }
}

// One delta-rule step for one v-head, autoregressive form: S decays by
// exp(g); sk = kᵀS; d = (v - sk)·β; S += k⊗d; o = qᵀS (q pre-scaled by 1/sqrt(ds)). The row order is the reference's.
def dn_delta_head(var st : float?; q, k, v : float const?; var o : float?; var skd : float?; g, beta : float; ds : int64) {
    unsafe {
        let decay = exp(g)
        for (j in range64(ds)) {
            skd[j] = 0.0
        }
        for (i in range64(ds)) {
            var row = st + i * ds
            let ki = k[i]
            for (j in range64(ds)) {
                let sv = row[j] * decay
                row[j] = sv
                skd[j] += ki * sv
            }
        }
        for (j in range64(ds)) {
            skd[j] = (v[j] - skd[j]) * beta
            o[j] = 0.0
        }
        for (i in range64(ds)) {
            var row = st + i * ds
            let ki = k[i]
            let qi = q[i]
            for (j in range64(ds)) {
                let sv = row[j] + ki * skd[j]
                row[j] = sv
                o[j] += qi * sv
            }
        }
    }
}

//! β = σ(raw); g = a ⊙ softplus(raw + dt); the fused row's convolution; q leaves pre-scaled by 1/sqrt(ds)
def private dn_prelude(d : DnShape; w : DnWeights; var row : DnRow; qkv : float const?; var beta : float?; var g : float?) {
    let kd = d.key_heads * d.ds
    unsafe {
        for (h in range64(d.heads)) {
            beta[h] = sigmoid_f32(beta[h])
            g[h] = w.a[h] * softplus(g[h] + w.dt[h])
        }
        var conv = row.conv
        dn_conv_step(conv, row.hist, qkv, w.conv, dn_width(d), d.back)
        silu(conv, dn_width(d))
        l2_norm_rows(conv, d.key_heads, d.ds, d.eps)
        l2_norm_rows(conv + kd, d.key_heads, d.ds, d.eps)
        scale_inplace(conv, 1.0 / sqrt(float(d.ds)), kd)
    }
}

def private dn_head(d : DnShape; var row : DnRow; h : int64; var o : float?; g, beta : float) {
    let ds = d.ds
    let kd = d.key_heads * ds
    let kh = h % d.key_heads
    unsafe {
        let conv = reinterpret<float const?>(row.conv)
        dn_delta_head(row.state + h * ds * ds, conv + kh * ds, conv + kd + kh * ds, conv + 2l * kd + h * ds, o + h * ds, row.sk + h * ds, g, beta, ds)
    }
}

//! the gated out-norm: rmsnorm a head, then the z gate
def private dn_epilogue(d : DnShape; w : DnWeights; var z : float?; var o : float?) {
    let di = d.heads * d.ds
    unsafe {
        for (h in range64(d.heads)) {
            rmsnorm(o + h * d.ds, reinterpret<float const?>(o + h * d.ds), w.norm, d.ds, d.eps)
        }
        if (d.sigmoid_z) {
            sigmoid_gate(o, reinterpret<float const?>(z), di)
        } else {
            silu(z, di)
            mul_inplace(o, reinterpret<float const?>(z), di)
        }
    }
}

//! One token of `n` streams: row `i` of the projections on the state of `rows[i]`; `o` is `n` rows of what the out projection reads.
//! `z`, `beta` and `g` are written over
[arch(at="../ARCHITECTURE_CPU_KERNELS.md#dn-token-core-shared")]
def dn_step(d : DnShape; w : DnWeights; var rows : DnRow?; n : int64; qkv : float const?; var z, beta, g : float?; var o : float?) {
    let heads = d.heads
    let di = heads * d.ds
    unsafe {
        let dp = addr(d)
        let wp = addr(w)
        let row_lanes = min(int(n), get_dispatch_lanes())
        maybe_parallel_for(0, int(n), row_lanes) $(rb, re) {
            unsafe {
                for (ii in range(rb, re)) {
                    let i = int64(ii)
                    dn_prelude(*dp, *wp, rows[i], qkv + i * dn_width(*dp), beta + i * heads, g + i * heads)
                }
            }
        }
        let head_lanes = min(int(n * heads), lanes_for_work(2l * n * heads * d.ds * d.ds, g_gemv_lane_cap))
        maybe_parallel_for(0, int(n * heads), head_lanes) $(rb, re) {
            unsafe {
                for (at in range(rb, re)) {
                    let i = int64(at) / heads
                    let h = int64(at) % heads
                    dn_head(*dp, rows[i], h, o + i * di, g[i * heads + h], beta[i * heads + h])
                }
            }
        }
        maybe_parallel_for(0, int(n), row_lanes) $(rb, re) {
            unsafe {
                for (ii in range(rb, re)) {
                    let i = int64(ii)
                    dn_epilogue(*dp, *wp, z + i * di, o + i * di)
                }
            }
        }
    }
}

//! The convolution of a window's `npos` fused rows over the history before them, activated, normed and scaled as the scan reads it.
//! `conv_by_tap` is room for the convolution's weights turned tap-major, (back + 1) * dn_width floats. The history stays as it was: `dn_conv_hist_at` moves it
def dn_conv_window(d : DnShape; w : DnWeights; qkv, hist : float const?; npos : int64; var conv_by_tap : float?; var conv : float?; par : bool) {
    let cd = dn_width(d)
    let kd = d.key_heads * d.ds
    let nkh = d.key_heads
    let ds = d.ds
    let eps = d.eps
    let taps = d.back
    let dconv = taps + 1l
    let qscale = 1.0 / sqrt(float(ds))
    unsafe {
        for (ch in range64(cd)) {
            for (k in range64(dconv)) {
                conv_by_tap[k * cd + ch] = w.conv[ch * dconv + k]
            }
        }
    }
    let wtap = unsafe(reinterpret<float const?>(conv_by_tap))
    maybe_parallel_for(par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
        unsafe {
            for (pp in range(rb, re)) {
                let p = int64(pp)
                var orow = conv + p * cd
                if (p >= taps) {   // every tap in the window: dconv row fmas over float4 channel blocks
                    let irow = qkv + (p - taps) * cd
                    var ch = 0l
                    while (ch < cd) {
                        var acc = float4(0.0, 0.0, 0.0, 0.0)
                        for (k in range64(dconv)) {
                            acc += *addr < float4 const? >(irow[k * cd + ch]) * *addr < float4 const? >(wtap[k * cd + ch])
                        }
                        *addr < float4? >(orow[ch]) = acc
                        ch += 4l
                    }
                } else {           // it reaches back before the window: those taps are the history's
                    for (ch in range64(cd)) {
                        var acc = 0.0
                        for (k in range64(dconv)) {
                            let sp = p - taps + k
                            acc += (sp >= 0l ? qkv[sp * cd + ch] : hist[ch * taps + p + k]) * wtap[k * cd + ch]
                        }
                        orow[ch] = acc
                    }
                }
                silu(orow, cd)
                l2_norm_rows(orow, nkh, ds, eps)
                l2_norm_rows(orow + kd, nkh, ds, eps)
                scale_inplace(orow, qscale, kd)
            }
        }
    }
}

//! the conv history (channel-major) after the window's first `r` input rows into `dst`: the taps rows before row `r`, `hist0`
//! under the ones before the window; `dst` may be `hist0` itself, since ascending `k` reads a tap at or past the one it writes
def dn_conv_hist_at(var dst : float?; inp0, hist0 : float const?; r, cd, taps : int64) {
    for (k in range64(taps)) {
        let sp = r - taps + k
        unsafe {
            if (sp >= 0l) {
                for (ch in range64(cd)) {
                    dst[ch * taps + k] = inp0[sp * cd + ch]
                }
            } else {
                for (ch in range64(cd)) {
                    dst[ch * taps + k] = hist0[ch * taps + r + k]
                }
            }
        }
    }
}

// One v-head's chunked delta rule over the whole prefill window (NOT bit-identical to the
// recurrent form — chunk FP reassociation).
// Solves (I + A) d = V_beta - (K_beta ⊙ e^{gcum}) S per chunk; state S advances once per chunk.
def private dn_chunked_head(conv : float const?; qoff, koff, voff, cd : int64; // nolint:STYLE037,STYLE038 — the chunked DeltaNet head is one barrier-coupled recurrence; splitting it would spill the chunk state
                            bp, gp : float const?; bg_stride : int64;
                            zp : float const?; var op : float?; o_stride : int64;
                            var stp : float?; var ws : float?; wnorm : float const?;
                            aa, dtb, eps : float; vec, zsig : bool; npos, ds : int64;
                            caps : DnCaptures; hoff : int64) {
    let CS = DN_CHUNK
    unsafe {
        var qc = ws                         // CS x ds: q rows, scaled to q ⊙ e^{gcum} after the KQ GEMM
        var kcT = ws + CS * ds              // ds x cl: raw k, transposed (the B side of A/KQ GEMMs)
        var kb = ws + 2l * CS * ds          // CS x ds: k ⊙ beta, scaled to -(k_beta ⊙ e^{gcum}) after A
        var vb = ws + 3l * CS * ds          // CS x ds: v ⊙ beta
        var w = ws + 4l * CS * ds           // CS x ds: -T @ (k_beta ⊙ e^{gcum})
        var vnew = ws + 5l * CS * ds        // CS x ds: the in-chunk delta vectors d
        var och = ws + 6l * CS * ds         // CS x ds: this chunk's outputs
        var kgT = ws + 7l * CS * ds         // ds x cl: (k ⊙ e^{g_last - gcum})^T for the state update
        var tm = ws + 8l * CS * ds          // cl x cl: A, solved in place into T (unit diag)
        var kq = ws + 8l * CS * ds + CS * CS   // cl x cl: Q K^T ⊙ decay (diagonal kept)
        var gcum = ws + 8l * CS * ds + 2l * CS * CS   // CS: in-chunk cumsum of log-decay
        var egc = gcum + CS                 // CS: e^{gcum}
        var kgc = gcum + 2l * CS            // CS: e^{g_last - gcum}
        var c0 = 0l
        while (c0 < npos) {
            var cl = min(CS, npos - c0)
            for (ci in range64(caps.n)) {
                let cr = caps.rows[ci]
                if (cr > c0 && cr - c0 < cl) {
                    cl = cr - c0
                }
            }
            var gacc = 0.0
            for (i in range64(cl)) {
                let crow = conv + (c0 + i) * cd
                let bv = sigmoid_f32(bp[(c0 + i) * bg_stride])
                gacc += aa * softplus(gp[(c0 + i) * bg_stride] + dtb)
                gcum[i] = gacc
                egc[i] = exp(gacc)
                for (j in range64(ds)) {
                    let kv = crow[koff + j]
                    qc[i * ds + j] = crow[qoff + j]
                    kcT[j * cl + i] = kv
                    kb[i * ds + j] = kv * bv
                    vb[i * ds + j] = crow[voff + j] * bv
                }
            }
            // A = (k_beta k^T) ⊙ decay, strictly lower, negated for the in-place solve; KQ keeps its diagonal
            for (i in range64(cl * cl)) {
                tm[i] = 0.0
                kq[i] = 0.0
            }
            gemm_f32(tm, kb, kcT, cl, ds, cl)
            gemm_f32(kq, qc, kcT, cl, ds, cl)
            for (i in range64(cl)) {
                let gi = gcum[i]
                var j = 0l
                if (vec) {   // the exponents are <= 0, so exp4 needs its low clamp alone
                    let gi4 = float4(gi, gi, gi, gi)
                    while (j + 4l <= i) {
                        let d = exp4(max(gi4 - float4(gcum[j], gcum[j + 1l], gcum[j + 2l], gcum[j + 3l]), EXP4_LO))
                        tm[i * cl + j] = -tm[i * cl + j] * d.x
                        tm[i * cl + j + 1l] = -tm[i * cl + j + 1l] * d.y
                        tm[i * cl + j + 2l] = -tm[i * cl + j + 2l] * d.z
                        tm[i * cl + j + 3l] = -tm[i * cl + j + 3l] * d.w
                        kq[i * cl + j] *= d.x
                        kq[i * cl + j + 1l] *= d.y
                        kq[i * cl + j + 2l] *= d.z
                        kq[i * cl + j + 3l] *= d.w
                        j += 4l
                    }
                }
                while (j < i) {
                    let d = exp(gi - gcum[j])
                    tm[i * cl + j] = -tm[i * cl + j] * d
                    kq[i * cl + j] *= d
                    j++
                }
                tm[i * cl + i] = 0.0
                for (ju in range64(i + 1l, cl)) {   // upper: tm zeroed, kq zeroed (diagonal kept)
                    tm[i * cl + ju] = 0.0
                    kq[i * cl + ju] = 0.0
                }
            }
            // forward substitution in place: T[i][j] = -A[i][j] - sum_t A[i][t] T[t][j]
            for (i in range64(cl)) {
                for (tt in range64(i)) {
                    let coef = tm[i * cl + tt]
                    for (j in range64(tt)) {
                        tm[i * cl + j] += coef * tm[tt * cl + j]
                    }
                }
                tm[i * cl + i] = 1.0
            }
            // d = T v_beta - (T (k_beta ⊙ e^{gcum})) S — kb scaled in place, minus folded into w
            for (i in range64(cl)) {
                scale_inplace(kb + i * ds, -egc[i], ds)
            }
            for (i in range64(cl * ds)) {
                w[i] = 0.0
                vnew[i] = 0.0
            }
            gemm_f32(w, tm, kb, cl, cl, ds)
            gemm_f32(vnew, tm, vb, cl, cl, ds)
            gemm_f32(vnew, w, stp, cl, ds, ds)
            // o = (q ⊙ e^{gcum}) S + KQ d (qc scaled in place after its raw-q GEMM above)
            for (i in range64(cl)) {
                scale_inplace(qc + i * ds, egc[i], ds)
            }
            for (i in range64(cl * ds)) {
                och[i] = 0.0
            }
            gemm_f32(och, qc, stp, cl, ds, ds)
            gemm_f32(och, kq, vnew, cl, cl, ds)
            for (i in range64(cl)) {
                rmsnorm(och + i * ds, reinterpret<float const?>(och + i * ds), wnorm, ds, eps)
                var orow = op + (c0 + i) * o_stride
                let zrow = zp + (c0 + i) * o_stride
                if (zsig) {
                    for (j in range64(ds)) {
                        orow[j] = sig_gate(och[i * ds + j], zrow[j])
                    }
                } elif (vec) {
                    silu_mul4(orow, och + i * ds, zrow, ds)
                } else {
                    for (j in range64(ds)) {
                        orow[j] = och[i * ds + j] * silu_f32(zrow[j])
                    }
                }
            }
            // state advance, once per chunk: S = e^{g_last} S + (k ⊙ e^{g_last - gcum})^T d
            let glast = gcum[cl - 1l]
            scale_inplace(stp, exp(glast), ds * ds)
            for (i in range64(cl)) {
                kgc[i] = exp(glast - gcum[i])
            }
            for (j in range64(ds)) {
                var kr = kgT + j * cl
                let ks = kcT + j * cl
                for (i in range64(cl)) {
                    kr[i] = ks[i] * kgc[i]
                }
            }
            gemm_f32(stp, kgT, vnew, ds, cl, ds)
            c0 += cl
            for (ci in range64(caps.n)) {
                if (caps.rows[ci] == c0) {
                    copy_floats(reinterpret<float?>(caps.states[ci]) + hoff, reinterpret<float const?>(stp), ds * ds)
                }
            }
        }
    }
}

//! The delta rule over a window's `npos` convolved rows, a head a lane, a chunk of rows at a time: `state` moves to the window's end and
//! `o` holds the rows the out projection reads. `room` is `dn_chunk_room` floats a head; `vec` takes the activations four at a time
def dn_scan_window(d : DnShape; w : DnWeights; var state : float?; conv, z, beta, g : float const?; npos : int64; var room : float?; var o : float?;
                   vec : bool; caps : DnCaptures = DnCaptures()) {
    let heads = d.heads
    unsafe {
        let dp = addr(d)
        let wp = addr(w)
        let cp = addr(caps)
        maybe_parallel_for(0, int(heads), min(int(heads), get_dispatch_lanes())) $(rb, re) {
            unsafe {
                let ds = dp.ds
                let kd = dp.key_heads * ds
                for (hh in range(rb, re)) {
                    let h = int64(hh)
                    let kh = h % dp.key_heads
                    dn_chunked_head(conv, kh * ds, kd + kh * ds, 2l * kd + h * ds, dn_width(*dp),
                        beta + h, g + h, heads, z + h * ds, o + h * ds, heads * ds,
                        state + h * ds * ds, room + h * dn_chunk_room(ds), wp.norm,
                        wp.a[h], wp.dt[h], dp.eps, vec, dp.sigmoid_z, npos, ds, *cp, h * ds * ds)
                }
            }
        }
    }
}
