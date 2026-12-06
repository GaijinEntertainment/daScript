options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The single row's deltanet step stamps `bench_metal_dn_step_race.das` races - not a benchmark. A module of its own: a
// class template in a JIT'd main program links a second function table beside the engine's.
module _lab_dn_kernels shared public

require math
require daslib/typemacro_boost
require metal/msl_shader
require dasllama/dasllama_gpu_math
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels   // DnArgs
require dasllama/dasllama_metal_lens

//! The conv front as a pass of its own, a threadgroup a 128-channel head chunk: conv + SiLU, the q and k chunks' L2 norm in
//! `MetalDnStepFused`'s sum order, the normed row into `cv`, and the channel's history rolled in place - each channel is one
//! thread's, so no second pass advances it. A head of 128 states, one row a group.
class LabDnConvRoll {
    @ssbo @binding = 0 @role = "read" x : array<float>       //!< [rows x cd] the projected qkv row
    @ssbo @binding = 1 hist : array<float>                   //!< the pool: the group's channel-major history
    @ssbo @binding = 2 @role = "weight" w : array<float>     //!< [cd x dconv] conv taps
    @ssbo @binding = 3 @role = "write" cv : array<float>     //!< [rows x cd] the conv row, q and k normed
    @ssbo @binding = 4 @role = "read" grp : array<uint>
    @uniform @binding = 5 ka : DnArgs
    @workgroup part : float[4]

    [metal_kernel(max_threads=128)]
    def lab_dn_conv_roll {
        let lid = gl_LocalInvocationID.x
        let ch = gl_WorkGroupID.x * 128u + lid
        let taps = ka.dconv - 1u
        let row0 = grp[0]
        let hb = grp[4] + ka.cslice + ch * taps
        let xv = x[row0 * ka.cd + ch]
        var hv : float[8]
        var acc = 0.0
        var j = 0u
        while (j < taps) {
            hv[j] = hist[hb + j]
            acc += w[ch * ka.dconv + j] * hv[j]
            j++
        }
        acc += w[ch * ka.dconv + taps] * xv
        let y = silu_f32(acc)
        let normed = ch < 2u * ka.kd
        var v = normed ? y * y : 0.0
        v += simd_shuffle_xor(v, 16u)
        v += simd_shuffle_xor(v, 8u)
        v += simd_shuffle_xor(v, 4u)
        v += simd_shuffle_xor(v, 2u)
        v += simd_shuffle_xor(v, 1u)
        if ((lid & 31u) == 0u) {
            part[lid >> 5u] = v
        }
        barrier()
        var tot = 0.0
        for [unroll_full] (b in range(4)) {
            tot += part[b]
        }
        let qsc = ch < ka.kd ? ka.qscale : 1.0
        let sc = normed ? (1.0 / max(sqrt(tot), ka.eps)) * qsc : 1.0
        cv[row0 * ka.cd + ch] = y * sc
        j = 0u
        while (j + 1u < taps) {
            hist[hb + j] = hv[j + 1u]
            j++
        }
        hist[hb + taps - 1u] = xv
    }
}

//! The single row's delta rule and gated out-norm, a threadgroup a value head of 128 states. Two choices a stamp:
//!   FUSED - the conv runs in the same dispatch into a threadgroup stash (`MetalDnStepFused`'s front); off, the rule reads
//!           the conv row `LabDnConvRoll` wrote;
//!   V4    - the lane map. Off: `MetalDnStepFused`'s - 512 threads, a thread a state column's 32 rows, read a float at a
//!           time a row stride apart. On: 1024 threads, a thread 4 rows of 4 adjacent columns, read as 4 float4; the 32
//!           lanes of a simdgroup hold the 128 rows of its 4 columns, and the sums fold in the other map's order.
[ |> template_struct_instance]
class template LabDnRuleT {
    @template_constant FUSED : bool = false
    @template_constant V4 : bool = false
    @template_constant SUM : bool = false    //!< V4's lane sums through `simd_sum`, whose order is the device's
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "read" hist : array<float>
    @ssbo @binding = 2 @role = "weight" w : array<float>
    @ssbo @binding = 3 st : array<float>                      //!< the pool: the group's state layer [nvh x ds x ds]
    @ssbo @binding = 4 @role = "read" braw : array<float>
    @ssbo @binding = 5 @role = "read" graw : array<float>
    @ssbo @binding = 6 @role = "weight" aa : array<float>
    @ssbo @binding = 7 @role = "weight" dtb : array<float>
    @ssbo @binding = 8 @role = "write" o : array<float>
    @ssbo @binding = 9 @role = "alias" stm : array<float>
    @ssbo @binding = 10 @role = "read" grp : array<uint>
    @uniform @binding = 11 ka : DnArgs
    @ssbo @binding = 12 @role = "alias" capb : array<float>
    @ssbo @binding = 13 @role = "read" z : array<float>
    @ssbo @binding = 14 @role = "weight" wn : array<float>
    @ssbo @binding = 15 @role = "read" cv : array<float>      //!< [rows x cd] the conv row (FUSED off)
    @ssbo @binding = 16 @role = "alias" st4 : array<float4>   //!< the state pool again, four floats an element (V4)
    @ssbo @binding = 17 @role = "alias" stm4 : array<float4>
    @ssbo @binding = 18 @role = "alias" capb4 : array<float4>
    @workgroup qs : float[128]
    @workgroup ks : float[128]
    @workgroup vs : float[128]
    @workgroup oh : float[128]
    @workgroup part : float[32]

    //! `MetalDnStepFused.conv_into_stash`: the conv + SiLU + L2 of channel `ch` into the stash
    def conv_into_stash(lid, b, e, ch : uint; live : bool) {
        let taps = ka.dconv - 1u
        let hb = grp[4] + ka.cslice
        var acc = 0.0
        var j = 0u
        while (j < taps) {
            acc += w[ch * ka.dconv + j] * hist[hb + ch * taps + j]
            j++
        }
        acc += w[ch * ka.dconv + taps] * x[grp[0] * ka.cd + ch]
        let y = silu_f32(acc)
        let normed = live && b < 2u
        var v = normed ? y * y : 0.0
        v += simd_shuffle_xor(v, 16u)
        v += simd_shuffle_xor(v, 8u)
        v += simd_shuffle_xor(v, 4u)
        v += simd_shuffle_xor(v, 2u)
        v += simd_shuffle_xor(v, 1u)
        let blk = lid >> 5u
        if ((lid & 31u) == 0u) {
            part[blk] = v
        }
        barrier()
        let wb = (blk / 4u) * 4u
        var tot = 0.0
        for [unroll_full] (ww in range(4)) {
            tot += part[wb + uint(ww)]
        }
        let qsc = b == 0u ? ka.qscale : 1.0
        let sc = normed ? (1.0 / max(sqrt(tot), ka.eps)) * qsc : 1.0
        let yv = y * sc
        if (live) {
            if (b == 0u) {
                qs[e] = yv
            } elif (b == 1u) {
                ks[e] = yv
            } else {
                vs[e] = yv
            }
        }
        barrier()
    }

    def q_at(kh, e : uint) : float => FUSED ? qs[e] : cv[grp[0] * ka.cd + kh * ka.ds + e]

    def k_at(kh, e : uint) : float => FUSED ? ks[e] : cv[grp[0] * ka.cd + ka.kd + kh * ka.ds + e]

    def v_at(h, e : uint) : float => FUSED ? vs[e] : cv[grp[0] * ka.cd + 2u * ka.kd + h * ka.ds + e]

    //! `MetalDnStepFused.scan_into_stash`'s lane map: lane `lane` of simdgroup `sg` holds column `j`'s rows `r x 32 ..`
    def rule_strided(sg, lane, h, kh : uint) {
        let ds = ka.ds
        let row0 = grp[0]
        let sb = grp[2] + ka.sslice
        let smb = grp[3] + ka.sslice
        let j = sg * 8u + lane / 4u
        let r = lane & 3u
        let s0 = h * ds * ds + (r * 32u) * ds + j
        var ls : float[32]
        for [unroll_full] (e in range(32)) {
            ls[e] = st[sb + s0 + uint(e) * ds]
        }
        let dec = dn_decay(aa[h], graw[ka.goff + row0 * ka.bstr + h] + dtb[h])
        let beta = sigmoid_f32(braw[row0 * ka.bstr + h])
        var part8 : float[8]
        for [unroll_full] (pb in range(8)) {
            var acc = 0.0
            for [unroll_full] (c in range(4)) {
                ls[pb * 4 + c] *= dec
                acc += k_at(kh, r * 32u + uint(pb * 4 + c)) * ls[pb * 4 + c]
            }
            part8[pb] = acc
        }
        var sk = ((part8[0] + part8[1]) + (part8[2] + part8[3])) + ((part8[4] + part8[5]) + (part8[6] + part8[7]))
        sk += simd_shuffle_xor(sk, 1u)
        sk += simd_shuffle_xor(sk, 2u)
        let d = (v_at(h, j) - sk) * beta
        for [unroll_full] (pb in range(8)) {
            var acc = 0.0
            for [unroll_full] (c in range(4)) {
                ls[pb * 4 + c] += k_at(kh, r * 32u + uint(pb * 4 + c)) * d
                acc += q_at(kh, r * 32u + uint(pb * 4 + c)) * ls[pb * 4 + c]
            }
            part8[pb] = acc
        }
        var yy = ((part8[0] + part8[1]) + (part8[2] + part8[3])) + ((part8[4] + part8[5]) + (part8[6] + part8[7]))
        yy += simd_shuffle_xor(yy, 1u)
        yy += simd_shuffle_xor(yy, 2u)
        if (r == 0u) {
            oh[j] = yy
        }
        var ci = 0u
        while (ci < grp[6]) {
            let cw = grp[7] + ci * 3u
            if (grp[cw] == 1u) {
                let capbase = grp[cw + 1u] + ka.sslice + s0
                for [unroll_full] (e in range(32)) {
                    capb[capbase + uint(e) * ds] = ls[e]
                }
            }
            ci++
        }
        for [unroll_full] (e in range(32)) {
            if (ka.split != 0u) {
                stm[smb + s0 + uint(e) * ds] = ls[e]
            } else {
                st[sb + s0 + uint(e) * ds] = ls[e]
            }
        }
        barrier()
    }

    //! the contiguous map: simdgroup `sg` holds columns `sg x 4 ..`, lane `lane` rows `(lane >> 3) x 32 + (lane & 7) x 4 ..`; a
    //! sum folds over the lanes a column at a time (the emitter's lane shuffles take scalars) in the strided map's order - a
    //! run's 8 four-row blocks pairwise, then the 4 runs - or, under SUM, through `simd_sum`
    def rule_float4(sg, lane, h, kh : uint) {   // nolint:STYLE038 — one kernel stage, its lane sums and stores coupled
        let ds = ka.ds
        let ds4 = ds / 4u
        let row0 = grp[0]
        let rw = (lane >> 3u) * 32u + (lane & 7u) * 4u
        let s0 = (h * ds * ds + rw * ds) / 4u + sg
        let sb4 = (grp[2] + ka.sslice) / 4u
        let smb4 = (grp[3] + ka.sslice) / 4u
        var ls : float4[4]
        var kk, qq : float[4]
        for [unroll_full] (c in range(4)) {
            ls[c] = st4[sb4 + s0 + uint(c) * ds4]
            kk[c] = k_at(kh, rw + uint(c))
            qq[c] = q_at(kh, rw + uint(c))
        }
        let dec = dn_decay(aa[h], graw[ka.goff + row0 * ka.bstr + h] + dtb[h])
        let beta = sigmoid_f32(braw[row0 * ka.bstr + h])
        var acc = float4(0.0)
        for [unroll_full] (c in range(4)) {
            ls[c] *= dec
            acc += kk[c] * ls[c]
        }
        var skf : float[4]
        for [unroll_full] (c in range(4)) {
            var s = acc[c]
            static_if (SUM) {
                s = simd_sum(s)
            } else {
                s += simd_shuffle_xor(s, 1u)
                s += simd_shuffle_xor(s, 2u)
                s += simd_shuffle_xor(s, 4u)
                s += simd_shuffle_xor(s, 8u)
                s += simd_shuffle_xor(s, 16u)
            }
            skf[c] = s
        }
        let sk = float4(skf[0], skf[1], skf[2], skf[3])
        let vv = float4(v_at(h, sg * 4u), v_at(h, sg * 4u + 1u), v_at(h, sg * 4u + 2u), v_at(h, sg * 4u + 3u))
        let d = (vv - sk) * beta
        acc = float4(0.0)
        for [unroll_full] (c in range(4)) {
            ls[c] += kk[c] * d
            acc += qq[c] * ls[c]
        }
        var yyf : float[4]
        for [unroll_full] (c in range(4)) {
            var s = acc[c]
            static_if (SUM) {
                s = simd_sum(s)
            } else {
                s += simd_shuffle_xor(s, 1u)
                s += simd_shuffle_xor(s, 2u)
                s += simd_shuffle_xor(s, 4u)
                s += simd_shuffle_xor(s, 8u)
                s += simd_shuffle_xor(s, 16u)
            }
            yyf[c] = s
        }
        let yy = float4(yyf[0], yyf[1], yyf[2], yyf[3])
        if (lane == 0u) {
            oh[sg * 4u] = yy.x
            oh[sg * 4u + 1u] = yy.y
            oh[sg * 4u + 2u] = yy.z
            oh[sg * 4u + 3u] = yy.w
        }
        var ci = 0u
        while (ci < grp[6]) {
            let cw = grp[7] + ci * 3u
            if (grp[cw] == 1u) {
                let capbase = (grp[cw + 1u] + ka.sslice) / 4u + s0
                for [unroll_full] (c in range(4)) {
                    capb4[capbase + uint(c) * ds4] = ls[c]
                }
            }
            ci++
        }
        for [unroll_full] (c in range(4)) {
            if (ka.split != 0u) {
                stm4[smb4 + s0 + uint(c) * ds4] = ls[c]
            } else {
                st4[sb4 + s0 + uint(c) * ds4] = ls[c]
            }
        }
        barrier()
    }

    //! `MetalDnStepFused.gate_from_stash`
    def gate_from_stash(lane, h : uint) {
        let ds = ka.ds
        let ob = grp[0] * ka.di + h * ds
        var v4 : float[4]
        var ss = 0.0
        for [unroll_full] (c in range(4)) {
            let e = lane + uint(c) * 32u
            v4[c] = oh[e]
            ss += v4[c] * v4[c]
        }
        let inv = rms_inv(simd_sum(ss) / float(ds) + ka.eps, true)
        for [unroll_full] (c in range(4)) {
            let e = lane + uint(c) * 32u
            o[ob + e] = ((v4[c] * inv) * wn[e]) * dn_zgate(z[ob + e], ka.zsig != 0u)
        }
    }

    def step_body {
        let ds = ka.ds
        let h = gl_WorkGroupID.x
        let kh = h % ka.nkh
        let lid = gl_LocalInvocationID.x
        static_if (FUSED) {
            let b = lid / ds
            let e = lid % ds
            let live = b < 3u
            let ch = b == 0u ? kh * ds + e : (b == 1u ? ka.kd + kh * ds + e : (b == 2u ? 2u * ka.kd + h * ds + e : 0u))
            conv_into_stash(lid, b, e, ch, live)
        }
        static_if (V4) {
            rule_float4(lid / 32u, lid & 31u, h, kh)
        } else {
            rule_strided(lid / 32u, lid & 31u, h, kh)
        }
        if (lid < 32u) {
            gate_from_stash(lid, h)
        }
    }
}

//! the engine's fused step again, as this template stamps it: the harness's sanity arm
class LabDnStepS : LabDnRuleT {
    override FUSED = true

    [metal_kernel(max_threads=512)]
    def lab_dn_step {
        step_body()
    }
}

//! the fused step on the contiguous lane map
class LabDnStepV : LabDnRuleT {
    override FUSED = true
    override V4 = true

    [metal_kernel(max_threads=1024)]
    def lab_dn_step {
        step_body()
    }
}

//! the rule and gate over `LabDnConvRoll`'s row, the engine's lane map
class LabDnRuleS : LabDnRuleT {
    [metal_kernel(max_threads=512)]
    def lab_dn_step {
        step_body()
    }
}

//! the rule and gate over `LabDnConvRoll`'s row, the contiguous lane map
class LabDnRuleV : LabDnRuleT {
    override V4 = true

    [metal_kernel(max_threads=1024)]
    def lab_dn_step {
        step_body()
    }
}

//! the rule and gate over `LabDnConvRoll`'s row, the contiguous lane map summed by `simd_sum`
class LabDnRuleVS : LabDnRuleT {
    override V4 = true
    override SUM = true

    [metal_kernel(max_threads=1024)]
    def lab_dn_step {
        step_body()
    }
}
