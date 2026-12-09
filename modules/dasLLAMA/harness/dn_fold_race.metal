// dn_fold_race.metal - the lab side of harness/dn_fold_race.das: a recurrent layer's verify rows with no shadow state and no
// replay. A round tapes each row's input row, key row, delta row and decay; the next round's head folds the rows the walk
// kept into the history window and the state (st = st dec + k d, no dot product: d is the tape's), stores the state once
// and runs its own rows from registers.
//
// fold_rows: the engine's fused rows step (`MetalDnRowsFused`: conv, delta rule and gate one dispatch, a threadgroup of
//   4 ds lanes a value head, a lane holding 32 rows of one state column) with the fold at its head.
// vr_prep, vr_step, vr_gate: the same round as three dispatches over a state stored a value row contiguous (the
//   transpose of the engine's): a simdgroup holds four value rows, a lane four keys of each, so the state loads and
//   stores are whole float4 runs and the rule's two dots are one simd_sum each.
//
// FOLDF picks how the fold's update rounds: 0 the compiler's, 1 fma(k, d, st dec), 2 fma(st, dec, k d).

#include <metal_stdlib>
using namespace metal;

#ifndef FOLDF
#define FOLDF 0
#endif
#ifndef CONVF
#define CONVF 0
#endif
#ifndef NSG
#define NSG 4
#endif
#define TAPS 3u

struct FoldArgs {
    uint cd;
    uint kd;
    uint di;
    uint ds;
    uint nvh;
    uint nkh;
    uint rows;    // this round's verify rows
    uint npend;   // the previous round's rows the walk kept, folded at the head
    uint sbase;   // the layer's state, floats into the pool
    uint hprev;   // the layer's history as the previous round stored it, floats into the pool
    uint hnew;    // where this round stores it
    uint tprev;   // the layer's slot of the previous round's tape, floats
    uint tnew;    // its slot of this round's
    uint trows;   // the rows a tape slot's planes are laid out for: [x trows cd | k trows kd | d trows di | dec trows nvh]
    uint zsig;
    float eps;
    float qscale;
    uint taps;
    uint salt;    // where the rows step stores the state its lanes hold after the rows, floats into the pool; 0 = nowhere
};

static inline float dn_decay(float a, float g) { return exp(a * ((g > 20.0f) ? g : log(exp(g) + 1.0f))); }
static inline float dn_zgate(float z, bool sig) { return sig ? (1.0f / (exp(-z) + 1.0f)) : (z / (exp(-z) + 1.0f)); }
static inline float sigmoid_f32(float v) { return 1.0f / (exp(-v) + 1.0f); }
static inline float silu_f32(float v) { return v / (exp(-v) + 1.0f); }

static inline float fold1(float st, float dec, float k, float d) {
#if FOLDF == 1
    return fma(k, d, st * dec);
#elif FOLDF == 2
    return fma(st, dec, k * d);
#else
    float s = st * dec;
    s += k * d;
    return s;
#endif
}

static inline uint tape_k(constant FoldArgs& ka) { return ka.trows * ka.cd; }
static inline uint tape_d(constant FoldArgs& ka) { return ka.trows * (ka.cd + ka.kd); }
static inline uint tape_dec(constant FoldArgs& ka) { return ka.trows * (ka.cd + ka.kd + ka.di); }

[[max_total_threads_per_threadgroup(512)]] kernel void fold_rows(device const float* x [[buffer(0)]],
        device float* pool [[buffer(1)]],
        device const float* w [[buffer(2)]],
        device const float* braw [[buffer(3)]],
        device const float* graw [[buffer(4)]],
        device const float* aa [[buffer(5)]],
        device const float* dtb [[buffer(6)]],
        device float* o [[buffer(7)]],
        device const float* z [[buffer(8)]],
        device const float* wn [[buffer(9)]],
        constant FoldArgs& ka [[buffer(10)]],
        device const float* tp [[buffer(11)]],
        device float* tn [[buffer(12)]],
        uint3 lidv [[thread_position_in_threadgroup]],
        uint3 wg [[threadgroup_position_in_grid]]) {
    threadgroup float qs[128];
    threadgroup float ks[128];
    threadgroup float vs[128];
    threadgroup float oh[128];
    threadgroup float part[16];
    uint ds = ka.ds;
    uint h = wg.x;
    uint kh = h % ka.nkh;
    uint lid = lidv.x;
    uint b = lid / ds;
    uint e = lid % ds;
    bool live = b < 3u;
    uint ch = (b == 0u) ? (kh * ds + e) : ((b == 1u) ? (ka.kd + kh * ds + e) : ((b == 2u) ? (ka.kd * 2u + h * ds + e) : 0u));
    bool store = (b == 2u) || (h < ka.nkh);   // a q or k slice is its key head's: the first value head on it stores
    uint lane = lid & 31u;
    uint j = (lid / 32u) * 8u + lane / 4u;
    uint r = lane & 3u;
    uint s0 = ka.sbase + h * ds * ds + (r * 32u) * ds + j;
    float ls[32] = {};
    #pragma clang loop unroll(full)
    for (int i = 0; i < 32; ++i) {
        ls[i] = pool[s0 + uint(i) * ds];
    }
    float h0 = 0.0f, h1 = 0.0f, h2 = 0.0f;
    if (live) {
        h0 = pool[ka.hprev + ch * TAPS];
        h1 = pool[ka.hprev + ch * TAPS + 1u];
        h2 = pool[ka.hprev + ch * TAPS + 2u];
    }
    for (uint t = 0u; t < ka.npend; ++t) {
        float dec = tp[ka.tprev + tape_dec(ka) + t * ka.nvh + h];
        float d = tp[ka.tprev + tape_d(ka) + (t * ka.nvh + h) * ds + j];
        device const float* kp = tp + (ka.tprev + tape_k(ka) + t * ka.kd + kh * ds + r * 32u);
        #pragma clang loop unroll(full)
        for (int i = 0; i < 32; ++i) {
            ls[i] = fold1(ls[i], dec, kp[i], d);
        }
        if (live) {
            h0 = h1;
            h1 = h2;
            h2 = tp[ka.tprev + t * ka.cd + ch];
        }
    }
    if (ka.npend > 0u) {
        #pragma clang loop unroll(full)
        for (int i = 0; i < 32; ++i) {
            pool[s0 + uint(i) * ds] = ls[i];
        }
    }
    if (live && store) {
        pool[ka.hnew + ch * TAPS] = h0;
        pool[ka.hnew + ch * TAPS + 1u] = h1;
        pool[ka.hnew + ch * TAPS + 2u] = h2;
    }
    for (uint p = 0u; p < ka.rows; ++p) {
        float xin = x[p * ka.cd + ch];
        float acc = 0.0f;
#if CONVF == 1
        acc += w[ch * 4u] * h0;
        acc += w[ch * 4u + 1u] * h1;
        acc += w[ch * 4u + 2u] * h2;
        acc += w[ch * 4u + 3u] * xin;
#else
        for (uint tj = 0u; tj < ka.taps; ++tj) {   // the engine's loop: a tap count the compiler does not know
            acc += w[ch * (ka.taps + 1u) + tj] * (tj == 0u ? h0 : (tj == 1u ? h1 : h2));
        }
        acc += w[ch * (ka.taps + 1u) + ka.taps] * xin;
#endif
        h0 = h1;
        h1 = h2;
        h2 = xin;
        float y = silu_f32(acc);
        bool normed = live && (b < 2u);
        float v = normed ? (y * y) : 0.0f;
        v += simd_shuffle_xor(v, 16u);
        v += simd_shuffle_xor(v, 8u);
        v += simd_shuffle_xor(v, 4u);
        v += simd_shuffle_xor(v, 2u);
        v += simd_shuffle_xor(v, 1u);
        uint blk = lid >> 5u;
        if ((lid & 31u) == 0u) {
            part[blk] = v;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bph = ds / 32u;
        uint wb = (blk / bph) * bph;
        float tot = 0.0f;
        for (uint ww = 0u; ww < bph; ++ww) {
            tot += part[wb + ww];
        }
        float qsc = (b == 0u) ? ka.qscale : 1.0f;
        float sc = normed ? ((1.0f / max(sqrt(tot), ka.eps)) * qsc) : 1.0f;
        float yv = y * sc;
        if (live) {
            if (b == 0u) {
                qs[e] = yv;
            } else if (b == 1u) {
                ks[e] = yv;
            } else {
                vs[e] = yv;
            }
            if (store) {
                tn[ka.tnew + p * ka.cd + ch] = xin;
                if (b == 1u) {
                    tn[ka.tnew + tape_k(ka) + p * ka.kd + kh * ds + e] = yv;
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        float dec = dn_decay(aa[h], graw[p * ka.nvh + h] + dtb[h]);
        float beta = sigmoid_f32(braw[p * ka.nvh + h]);
        threadgroup float* kp = ks + (r * 32u);
        threadgroup float* qp = qs + (r * 32u);
        float part8[8] = {};
        #pragma clang loop unroll(full)
        for (int pb = 0; pb < 8; ++pb) {
            float a8 = 0.0f;
            #pragma clang loop unroll(full)
            for (int c = 0; c < 4; ++c) {
                ls[pb * 4 + c] *= dec;
                a8 += kp[pb * 4 + c] * ls[pb * 4 + c];
            }
            part8[pb] = a8;
        }
        float sk = ((part8[0] + part8[1]) + (part8[2] + part8[3])) + ((part8[4] + part8[5]) + (part8[6] + part8[7]));
        sk += simd_shuffle_xor(sk, 1u);
        sk += simd_shuffle_xor(sk, 2u);
        float d = (vs[j] - sk) * beta;
        #pragma clang loop unroll(full)
        for (int pb = 0; pb < 8; ++pb) {
            float a8 = 0.0f;
            #pragma clang loop unroll(full)
            for (int c = 0; c < 4; ++c) {
#if FOLDF == 1
                ls[pb * 4 + c] = fma(kp[pb * 4 + c], d, ls[pb * 4 + c]);
#else
                ls[pb * 4 + c] += kp[pb * 4 + c] * d;
#endif
                a8 += qp[pb * 4 + c] * ls[pb * 4 + c];
            }
            part8[pb] = a8;
        }
        float yy = ((part8[0] + part8[1]) + (part8[2] + part8[3])) + ((part8[4] + part8[5]) + (part8[6] + part8[7]));
        yy += simd_shuffle_xor(yy, 1u);
        yy += simd_shuffle_xor(yy, 2u);
        if (r == 0u) {
            oh[j] = yy;
            tn[ka.tnew + tape_d(ka) + (p * ka.nvh + h) * ds + j] = d;
        }
        if (lid == 0u) {
            tn[ka.tnew + tape_dec(ka) + p * ka.nvh + h] = dec;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (lid < 32u) {
            uint ob = p * ka.di + h * ds;
            float v4[4] = {};
            float ss = 0.0f;
            #pragma clang loop unroll(full)
            for (int c = 0; c < 4; ++c) {
                v4[c] = oh[lid + uint(c) * 32u];
                ss += v4[c] * v4[c];
            }
            float inv = rsqrt(simd_sum(ss) / float(ds) + ka.eps);
            #pragma clang loop unroll(full)
            for (int c = 0; c < 4; ++c) {
                uint eo = lid + uint(c) * 32u;
                o[ob + eo] = ((v4[c] * inv) * wn[eo]) * dn_zgate(z[ob + eo], ka.zsig != 0u);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (ka.salt != 0u) {
        #pragma clang loop unroll(full)
        for (int i = 0; i < 32; ++i) {
            pool[ka.salt + (s0 - ka.sbase) + uint(i) * ds] = ls[i];
        }
    }
}

// A channel's history window folded and stored, its conv rows normed a head: q rows into `qo`, k rows straight onto the
// tape, v rows into `vo`; the first threadgroup's first nvh lanes land each row's decay on the tape and its beta in `bo`.
// grid (cd / 128), a threadgroup 128 lanes: one head's slice of q, k or v. Eight rows at most.
kernel void vr_prep(device const float* x [[buffer(0)]],
        device float* pool [[buffer(1)]],
        device const float* w [[buffer(2)]],
        device const float* braw [[buffer(3)]],
        device const float* graw [[buffer(4)]],
        device const float* aa [[buffer(5)]],
        device const float* dtb [[buffer(6)]],
        constant FoldArgs& ka [[buffer(7)]],
        device const float* tp [[buffer(8)]],
        device float* tn [[buffer(9)]],
        device float* qo [[buffer(10)]],
        device float* vo [[buffer(11)]],
        device float* bo [[buffer(12)]],
        uint3 wg [[threadgroup_position_in_grid]],
        uint3 lidv [[thread_position_in_threadgroup]],
        uint sg [[simdgroup_index_in_threadgroup]],
        uint lane [[thread_index_in_simdgroup]]) {
    threadgroup float scratch[8][4];
    uint tid = lidv.x;
    uint c = wg.x * 128u + tid;
    bool is_q = c < ka.kd;
    bool is_k = c >= ka.kd && c < 2u * ka.kd;
    float h0 = pool[ka.hprev + c * TAPS];
    float h1 = pool[ka.hprev + c * TAPS + 1u];
    float h2 = pool[ka.hprev + c * TAPS + 2u];
    for (uint t = 0u; t < ka.npend; ++t) {
        h0 = h1;
        h1 = h2;
        h2 = tp[ka.tprev + t * ka.cd + c];
    }
    pool[ka.hnew + c * TAPS] = h0;
    pool[ka.hnew + c * TAPS + 1u] = h1;
    pool[ka.hnew + c * TAPS + 2u] = h2;
    float w0 = w[c * 4u], w1 = w[c * 4u + 1u], w2 = w[c * 4u + 2u], w3 = w[c * 4u + 3u];
    float y[8] = {};
    for (uint t = 0u; t < ka.rows; ++t) {
        float xin = x[t * ka.cd + c];
        tn[ka.tnew + t * ka.cd + c] = xin;
        y[t] = silu_f32(w0 * h0 + w1 * h1 + w2 * h2 + w3 * xin);
        h0 = h1;
        h1 = h2;
        h2 = xin;
    }
    if (is_q || is_k) {
        for (uint t = 0u; t < ka.rows; ++t) {
            float s = simd_sum(y[t] * y[t]);
            if (lane == 0u) {
                scratch[t][sg] = s;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint t = 0u; t < ka.rows; ++t) {
            float tot = simd_sum(lane < 4u ? scratch[t][lane] : 0.0f);
            float yv = y[t] * (1.0f / max(sqrt(tot), ka.eps));
            if (is_q) {
                qo[t * ka.kd + c] = yv * ka.qscale;
            } else {
                tn[ka.tnew + tape_k(ka) + t * ka.kd + (c - ka.kd)] = yv;
            }
        }
    } else {
        for (uint t = 0u; t < ka.rows; ++t) {
            vo[t * ka.di + (c - 2u * ka.kd)] = y[t];
        }
    }
    if (wg.x == 0u && tid < ka.nvh) {
        for (uint t = 0u; t < ka.rows; ++t) {
            tn[ka.tnew + tape_dec(ka) + t * ka.nvh + tid] = dn_decay(aa[tid], graw[t * ka.nvh + tid] + dtb[tid]);
            bo[t * ka.nvh + tid] = sigmoid_f32(braw[t * ka.nvh + tid]);
        }
    }
}

// The delta rule over a state stored [head][value row][key]: a simdgroup's four value rows, a lane four keys of each. The
// head folds the previous round's kept rows and stores; the rows run from registers and store nothing but their delta
// rows (the tape's) and their raw outputs. grid (nvh, ds / (4 NSG)), a threadgroup NSG simdgroups.
kernel void vr_step(device const float* qo [[buffer(0)]],
        device float* pool [[buffer(1)]],
        device const float* vo [[buffer(2)]],
        device const float* bo [[buffer(3)]],
        constant FoldArgs& ka [[buffer(4)]],
        device const float* tp [[buffer(5)]],
        device float* tn [[buffer(6)]],
        device float* raw [[buffer(7)]],
        uint3 wg [[threadgroup_position_in_grid]],
        uint sg [[simdgroup_index_in_threadgroup]],
        uint lane [[thread_index_in_simdgroup]]) {
    uint ds = ka.ds;
    uint h = wg.x;
    uint kh = h % ka.nkh;
    uint row0 = (wg.y * NSG + sg) * 4u;
    device float* S = pool + (ka.sbase + h * ds * ds);
    float4 st[4];
    for (int r = 0; r < 4; ++r) {
        st[r] = *(device float4*)(S + (row0 + uint(r)) * ds + lane * 4u);
    }
    for (uint t = 0u; t < ka.npend; ++t) {
        float4 kk = *(device const float4*)(tp + (ka.tprev + tape_k(ka) + t * ka.kd + kh * ds + lane * 4u));
        float gg = tp[ka.tprev + tape_dec(ka) + t * ka.nvh + h];
        float4 dd = *(device const float4*)(tp + (ka.tprev + tape_d(ka) + (t * ka.nvh + h) * ds + row0));
        for (int r = 0; r < 4; ++r) {
            st[r] = fma(kk, float4(dd[r]), st[r] * gg);
        }
    }
    if (ka.npend > 0u) {
        for (int r = 0; r < 4; ++r) {
            *(device float4*)(S + (row0 + uint(r)) * ds + lane * 4u) = st[r];
        }
    }
    for (uint t = 0u; t < ka.rows; ++t) {
        float4 q4 = *(device const float4*)(qo + (t * ka.kd + kh * ds + lane * 4u));
        float4 k4 = *(device const float4*)(tn + (ka.tnew + tape_k(ka) + t * ka.kd + kh * ds + lane * 4u));
        float gg = tn[ka.tnew + tape_dec(ka) + t * ka.nvh + h];
        float be = bo[t * ka.nvh + h];
        float4 v4 = *(device const float4*)(vo + (t * ka.di + h * ds + row0));
        float oo[4], dl[4];
        for (int r = 0; r < 4; ++r) {
            st[r] *= gg;
            float kv = simd_sum(dot(st[r], k4));
            dl[r] = (v4[r] - kv) * be;
            st[r] = fma(k4, float4(dl[r]), st[r]);
            oo[r] = simd_sum(dot(st[r], q4));
        }
        if (lane == 0u) {
            *(device float4*)(tn + (ka.tnew + tape_d(ka) + (t * ka.nvh + h) * ds + row0)) = float4(dl[0], dl[1], dl[2], dl[3]);
            *(device float4*)(raw + ((t * ka.nvh + h) * ds + row0)) = float4(oo[0], oo[1], oo[2], oo[3]);
        }
    }
}

// A row's raw outputs of one head normed and gated into its o row. grid (nvh, rows), a threadgroup one simdgroup.
kernel void vr_gate(device const float* raw [[buffer(0)]],
        device const float* z [[buffer(1)]],
        device const float* wn [[buffer(2)]],
        device float* o [[buffer(3)]],
        constant FoldArgs& ka [[buffer(4)]],
        uint3 wg [[threadgroup_position_in_grid]],
        uint lane [[thread_index_in_simdgroup]]) {
    uint h = wg.x;
    uint p = wg.y;
    float4 v = *(device const float4*)(raw + ((p * ka.nvh + h) * ka.ds + lane * 4u));
    float inv = rsqrt(simd_sum(dot(v, v)) / float(ka.ds) + ka.eps);
    uint ob = p * ka.di + h * ka.ds + lane * 4u;
    float4 wv = *(device const float4*)(wn + lane * 4u);
    float4 zv = *(device const float4*)(z + ob);
    float4 g = float4(dn_zgate(zv[0], ka.zsig != 0u), dn_zgate(zv[1], ka.zsig != 0u), dn_zgate(zv[2], ka.zsig != 0u), dn_zgate(zv[3], ka.zsig != 0u));
    *(device float4*)(o + ob) = ((v * inv) * wv) * g;
}
