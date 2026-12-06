#include <metal_stdlib>
#include <metal_tensor>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace metal;
using namespace mpp::tensor_ops;

// The step attention race's all-queries tile: a threadgroup is one key piece of one K/V head, and every query of that head -
// up to eight rows of eight q heads - scores against a 32-key tile of K and V that the threadgroup staged ONCE in threadgroup
// memory. The matrix unit's tile is 16 rows, so a tile of queries is two rows' eight heads and a PAIR of simdgroups takes it,
// each holding half of the head's 256 dims in registers (Q as halves, the weighted V sums as floats): Q K^T over its half
// against the K tile as a memory tensor, the pair's two halves of the scores added through the K tile's memory once every
// score is taken, the online softmax in registers, P V over its half against the V tile. A piece writes the tile stamp's
// record (the head's two parts of 128 sums, the piece's max and its sum), so the shipped combine joins them.
//
// The register tensors' lane layout is this box's (rows8_tensor_probe): a lane holds rows m0 and m0 + 8 of the tile -
// one q head of the pair's two rows - and of a 16 x 32 tensor the keys 4 kq .. 4 kq + 3 and 16 + 4 kq .. 16 + 4 kq + 3,
// element order 4 of row m0, the same 4 of row m0 + 8, then the second quad of each; a row's four lanes differ in lane
// bits 0 and 3.
struct TileArgs {   // = SqAttnTileArgs
    uint lay, layr, kstride, nheads, kv_mul, hs;
    float scale;
    uint qstride, keys, rows, qhs, gated;
};

#ifndef CUT
#define CUT 0
#endif
// the race's stage knockouts: 1 = the staging alone, 2 = ... and the scores' product, 6 = ... and the pair's exchange, 3 = ...
// and the softmax, 4 = all but the sums' rescale, 5 = all but the sums' product, 0 = all

constant constexpr float kNeg = -3.0e38f;

#ifndef PCAP
#define PCAP 128u
#endif
static inline uint tile_pieces(uint keys) { return clamp((keys + 63u) / 64u, 1u, uint(PCAP)); }   // the race's piece cap (128 = the shipped plane's)

#ifdef IDX32
typedef uint lab_addr;     // every address term in 32 bits: what a route entry counted in elements reaches
#else
typedef size_t lab_addr;   // 64-bit address terms
#endif

#ifdef BASE64
// the slice's pointer formed once in 64 bits, the walk inside it in 32
#define LAB_KV(P, B, KEY, C) ((P + B) + ((KEY) * kstr + (C)))
#else
#define LAB_KV(P, B, KEY, C) (P + (B + lab_addr(KEY) * kstr + (C)))
#endif

kernel void attn_all_256(const device half* kc [[buffer(0)]], const device half* vc [[buffer(1)]], const device float* q [[buffer(2)]],
                         device float* part [[buffer(3)]], const device uint4* rt [[buffer(4)]], constant TileArgs& ka [[buffer(5)]],
                         const device half* qh [[buffer(6)]],
                         uint2 tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]],
                         uint lane [[thread_index_in_simdgroup]]) {
    constexpr int D = 256, DH = 128, BK = 32, G = 8;
    threadgroup half kvt[2 * BK * D];   // the K tile, then the V tile; the pairs' score exchange takes the K tile's place
    const uint piece = tg.x, kvh = tg.y;
#ifdef WHOLE
    const uint pi = sg, d0 = 0u;   // a tile a simdgroup: the whole head's sums in its registers, 128 threads a threadgroup
    constexpr int DO = D, NTH = 128;
#else
    const uint pi = sg >> 1, d0 = (sg & 1u) * DH;
    constexpr int DO = DH, NTH = 256;
#endif
    const uint m0 = ((lane >> 1) & 3u) + 4u * ((lane >> 4) & 1u);   // the lane's q head under the K/V head
    const uint kq = (lane & 1u) + 2u * ((lane >> 3) & 1u);          // ... and its key quad
    uint cntmax = 0;
    for (uint r = 0; r < ka.rows; ++r) cntmax = max(cntmax, rt[r].w);
    // the lane's two queries: head m0 of rows 2 pi and 2 pi + 1
    uint trow[2], cnt[2];
    bool live[2];
    _Pragma("clang loop unroll(full)")
    for (int i = 0; i < 2; ++i) {
        trow[i] = 2u * pi + uint(i);
        live[i] = trow[i] < ka.rows;
        cnt[i] = live[i] ? rt[trow[i]].w : 0u;
    }
    const uint4 r0 = rt[0];
#ifdef PLANAR
    // the race's planar planes: a K/V head's rows contiguous, the head's plane `r0.z` rows past the one before
    const lab_addr kb0 = lab_addr(r0.x) * 16u + lab_addr(kvh) * r0.z * D;
    const lab_addr vb0 = lab_addr(r0.y) * 16u + lab_addr(kvh) * r0.z * D;
    const uint kstr = uint(D);
#else
    const lab_addr kb0 = lab_addr(r0.x) * 16u + lab_addr(ka.lay) * r0.z + ka.layr + kvh * D;
    const lab_addr vb0 = lab_addr(r0.y) * 16u + lab_addr(ka.lay) * r0.z + ka.layr + kvh * D;
    const uint kstr = ka.kstride;
#endif
    const uint h0 = kvh * ka.kv_mul;
    const uint qhs = ka.qhs != 0u ? ka.qhs : uint(D);

    constexpr auto ds = matmul2d_descriptor(16, BK, D, false, true, false, matmul2d_descriptor::mode::multiply);
    matmul2d<ds, execution_simdgroup> ops;
    constexpr auto dout = matmul2d_descriptor(16, DO, BK, false, false, false, matmul2d_descriptor::mode::multiply_accumulate);
    matmul2d<dout, execution_simdgroup> opo;
    auto tKV = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>(kvt, dextents<int32_t, 2>(D, 2 * BK));
    auto tK = tKV.template slice<D, BK>(0, 0);
    // Q as a half table in tile order under the scale and log2(e) (the scores are base-2 exponents): the tile's 16 queries,
    // rows 2 pi and 2 pi + 1 by the K/V head's eight q heads, each a whole head of 256
    auto tQ = tensor<device half, dextents<int32_t, 2>, tensor_inline>((device half*)qh + ((kvh * 4u + pi) * 16u) * D, dextents<int32_t, 2>(D, 16));
    auto tV = tKV.template slice<DO, BK>(int(d0), BK);

    auto S = ops.template get_destination_cooperative_tensor<decltype(tQ), decltype(tK), float>();
#ifdef FRAG
    // the sums' product in 16 x 32 x 16 fragments, every operand in registers (two register operands need a 32 among the
    // shape): the weights of 16 keys, a V fragment of those keys by 32 dims loaded from the V tile, the sums' fragment of 32
    // dims (a lane: rows m0 and m0 + 8 by its quad of the first 16 columns, then of the second 16)
    constexpr auto df = matmul2d_descriptor(16, 32, 16, false, false, false, matmul2d_descriptor::mode::multiply_accumulate);
    matmul2d<df, execution_simdgroup> opf;
    auto Pf = opf.template get_left_input_cooperative_tensor<half, half, float>();
    auto Vf = opf.template get_right_input_cooperative_tensor<half, half, float>();
    // the sums stay in plain registers, four runs of 32 dims (DO = 128); one destination tensor serves every product
    auto Of = opf.template get_destination_cooperative_tensor<decltype(Pf), decltype(Vf), float>();
    float o0[16], o1[16], o2[16], o3[16];
    _Pragma("clang loop unroll(full)")
    for (int e = 0; e < 16; ++e) {
        o0[e] = 0.0f;
        o1[e] = 0.0f;
        o2[e] = 0.0f;
        o3[e] = 0.0f;
    }
#else
    auto P = opo.template get_left_input_cooperative_tensor<half, half, float>();
    auto O = opo.template get_destination_cooperative_tensor<decltype(P), decltype(tV), float>();
    for (uint i = 0; i < O.get_capacity(); ++i) O[i] = 0.0f;
#endif

    float m[2] = {kNeg, kNeg}, l[2] = {0.0f, 0.0f};
    const uint np = tile_pieces(ka.keys);
    const uint nb = (ka.keys + 63u) / 64u;
    const uint bpp = max(1u, (nb + np - 1u) / np);
    const uint start = piece * bpp * 64u;
    const uint stop = min((piece + 1u) * bpp * 64u, cntmax);
    const uint tid = sg * 32u + lane;
    for (uint k0 = start; k0 < stop; k0 += BK) {
        // the tiles, once for every query of the head: 32 rows of 256 halves of K and of V, 8 halves a thread a turn
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint i = tid; i < BK * (D / 8); i += uint(NTH)) {
            const uint r = i / (D / 8), c = i % (D / 8) * 8u, key = k0 + r;
            const bool ok = key < cntmax;
            const uint4 kx = ok ? *(const device uint4*)LAB_KV(kc, kb0, key, c) : uint4(0u);
            const uint4 vx = ok ? *(const device uint4*)LAB_KV(vc, vb0, key, c) : uint4(0u);
            *(threadgroup uint4*)(kvt + r * D + c) = kx;
            *(threadgroup uint4*)(kvt + (BK + r) * D + c) = vx;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
#if CUT == 1
        continue;
#endif
        ops.run(tQ, tK, S);   // each simdgroup of a pair takes the whole head's scores: no exchange between them
#if CUT == 2
        if (S[0] == 12345.0f) part[0] = 1.0f;
        continue;
#endif
        float corr[2] = {1.0f, 1.0f};
        _Pragma("clang loop unroll(full)")
        for (int i = 0; i < 2; ++i) {   // the lane's row i: elements 4 i .. 4 i + 3 (keys 4 kq ..) and 8 + 4 i .. (keys 16 + 4 kq ..)
            float mx = kNeg;
            _Pragma("clang loop unroll(full)")
            for (int f = 0; f < 2; ++f) {
                _Pragma("clang loop unroll(full)")
                for (int j = 0; j < 4; ++j) {
                    const int e = 8 * f + 4 * i + j;
                    const uint key = k0 + 16u * uint(f) + 4u * kq + uint(j);
                    const float v = key < cnt[i] ? S[e] : kNeg;
                    S[e] = v;
                    mx = max(mx, v);
                }
            }
            mx = max(mx, simd_shuffle_xor(mx, ushort(1)));
            mx = max(mx, simd_shuffle_xor(mx, ushort(8)));
#ifdef LAZY
            // a lagging reference exponent: the piece's first scores set it, and it moves - the sums rescaled - only once a
            // step's max passes it by 2^12, which a half weight still holds; the record's (sums, exponent, total) stay one
            float mn = m[i];
            corr[i] = 1.0f;
            if (m[i] <= -1.0e38f) {
                mn = mx;
            } else if (mx > m[i] + 12.0f) {
                mn = mx;
                corr[i] = metal::fast::exp2(m[i] - mn);
            }
            m[i] = mn;
#else
            const float mn = max(m[i], mx);
            corr[i] = mn == m[i] ? 1.0f : metal::fast::exp2(m[i] - mn);
            m[i] = mn;
#endif
            float ps = 0.0f;
            _Pragma("clang loop unroll(full)")
            for (int f = 0; f < 2; ++f) {
                _Pragma("clang loop unroll(full)")
                for (int j = 0; j < 4; ++j) {
                    const int e = 8 * f + 4 * i + j;
                    const float wt = S[e] <= -1.0e38f ? 0.0f : metal::fast::exp2(S[e] - mn);
#ifdef FRAG
                    S[e] = wt;   // the scores' tensor holds the weights from here
#else
                    P[e] = half(wt);
#endif
                    ps += wt;
                }
            }
            ps += simd_shuffle_xor(ps, ushort(1));
            ps += simd_shuffle_xor(ps, ushort(8));
            l[i] = l[i] * corr[i] + ps;
        }
#if CUT == 3
        continue;
#endif
#ifdef FRAG
        if (!simd_all(corr[0] == 1.0f && corr[1] == 1.0f)) {
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) {
                const float cr = corr[(e >> 2) & 1];
                o0[e] *= cr;
                o1[e] *= cr;
                o2[e] *= cr;
                o3[e] *= cr;
            }
        }
#define LAB_VFRAG(ID)                                                                                                   \
        _Pragma("clang loop unroll(full)")                                                                              \
        for (int c = 0; c < 2; ++c) {                                                                                   \
            _Pragma("clang loop unroll(full)")                                                                          \
            for (int i = 0; i < 2; ++i) {                                                                               \
                const half4 x = *(const threadgroup half4*)(kvt + (BK + 16 * f + m0 + 8 * i) * D + d0 + ID * 32 + 16 * c + 4 * kq); \
                Vf[8 * c + 4 * i] = x.x;                                                                                \
                Vf[8 * c + 4 * i + 1] = x.y;                                                                            \
                Vf[8 * c + 4 * i + 2] = x.z;                                                                            \
                Vf[8 * c + 4 * i + 3] = x.w;                                                                            \
            }                                                                                                           \
        }
        _Pragma("clang loop unroll(full)")
        for (int f = 0; f < 2; ++f) {
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 8; ++e) Pf[e] = half(S[8 * f + e]);
#if CUT == 7      // the products alone: one V fragment a step, no further load
            LAB_VFRAG(0)
            opf.run(Pf, Vf, Of);
            opf.run(Pf, Vf, Of);
            opf.run(Pf, Vf, Of);
            opf.run(Pf, Vf, Of);
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) o0[e] += Of[e];
#elif CUT == 8    // the V loads alone, consumed into the sums
            LAB_VFRAG(0)
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) o0[e] += float(Vf[e]) * float(Pf[e & 7]);
            LAB_VFRAG(1)
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) o1[e] += float(Vf[e]) * float(Pf[e & 7]);
            LAB_VFRAG(2)
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) o2[e] += float(Vf[e]) * float(Pf[e & 7]);
            LAB_VFRAG(3)
            _Pragma("clang loop unroll(full)")
            for (int e = 0; e < 16; ++e) o3[e] += float(Vf[e]) * float(Pf[e & 7]);
#else
#define LAB_PV(ID, OV)                                                                                                  \
            LAB_VFRAG(ID)                                                                                               \
            _Pragma("clang loop unroll(full)")                                                                          \
            for (int e = 0; e < 16; ++e) Of[e] = OV[e];                                                                 \
            opf.run(Pf, Vf, Of);                                                                                        \
            _Pragma("clang loop unroll(full)")                                                                          \
            for (int e = 0; e < 16; ++e) OV[e] = Of[e];
            LAB_PV(0, o0)
            LAB_PV(1, o1)
            LAB_PV(2, o2)
            LAB_PV(3, o3)
#endif
        }
#else
#if CUT != 4
        if (!simd_all(corr[0] == 1.0f && corr[1] == 1.0f)) {
            for (uint e = 0; e < O.get_capacity(); ++e) O[e] *= corr[(e >> 2) & 1u];
        }
#endif
#if CUT != 5
        opo.run(P, tV, O);
#endif
#endif
    }
    // the piece's record a query: the head's part of 128 sums this simdgroup holds, the max and the sum
    const uint parts = uint(D) / 128u;
#ifdef FRAG
    _Pragma("clang loop unroll(full)")
    for (int id = 0; id < DO / 32; ++id) {
        _Pragma("clang loop unroll(full)")
        for (int e = 0; e < 16; ++e) {
            const int i = (e >> 2) & 1;
            if (live[i]) {
                const uint rec = ((trow[i] * ka.nheads + h0 + m0) * parts) * np + piece;
                const uint d = d0 + uint(id) * 32u + uint(e >> 3) * 16u + 4u * kq + uint(e & 3);
                part[(rec + (d / 128u) * np) * 132u + d % 128u] = id == 0 ? o0[e] : (id == 1 ? o1[e] : (id == 2 ? o2[e] : o3[e]));
            }
        }
    }
#else
    for (uint e = 0; e < O.get_capacity(); ++e) {
        const auto mi = O.get_multidimensional_index(e);   // (dim of the half, row of the tile)
        const uint i = uint(mi[1]) / uint(G), h = uint(mi[1]) % uint(G);
        if (live[i]) {
            const uint rec = ((trow[i] * ka.nheads + h0 + h) * parts) * np + piece;
            const uint d = d0 + uint(mi[0]);
            part[(rec + (d / 128u) * np) * 132u + d % 128u] = O[e];
        }
    }
#endif
    if (kq == 0u) {
        _Pragma("clang loop unroll(full)")
        for (int i = 0; i < 2; ++i) {
            if (live[i]) {
                const uint rec = ((trow[i] * ka.nheads + h0 + m0) * parts) * np + piece;
#ifdef WHOLE
                for (uint p = 0; p < parts; ++p) {
                    part[(rec + p * np) * 132u + 128u] = m[i] <= -1.0e38f ? m[i] : m[i] * M_LN2_F;
                    part[(rec + p * np) * 132u + 129u] = l[i];
                }
#else
                part[(rec + (d0 / 128u) * np) * 132u + 128u] = m[i] <= -1.0e38f ? m[i] : m[i] * M_LN2_F;   // the record's max is a natural log
                part[(rec + (d0 / 128u) * np) * 132u + 129u] = l[i];
#endif
            }
        }
    }
}
