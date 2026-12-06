#include <metal_stdlib>
using namespace metal;

// The QSA indexer's score forms raced by qsa_score_race.das. Every arm writes score[r * cap + b] for every (row, block) of
// rows x cap: the four heads' rectified dot products of row r's queries with block b's pooled key, summed, times wscale,
// where b < (pos0 + r + 1) / ratio; -1 elsewhere. The bindings are the engine stamp's (y 0, pool 2, score 3, the args 4);
// the forms are specialised to hs = 128 and nh = 4 (Flash-Next's indexer).

struct GkQsaArgs {
    uint dim;
    uint hs;
    uint nh;
    uint ratio;
    uint keep;
    uint rows;
    uint wbase;
    uint nbase;
    uint rbase;
    uint pbase;
    uint prow;
    uint cap;
    uint wtok;
    uint pos0;
    uint row0;
    uint treg;
    uint mir_units;
    uint rstride;
    uint pstride;
    uint kvlen;
    uint half_;
    float eps;
    float wscale;
    float mscale;
    uint lw;
};

#define HS 128u
#define NH 4u
#define QW (HS * NH)

inline uint seen_of(constant GkQsaArgs& pa, uint row) { return (pa.pos0 + row + 1u) / pa.ratio; }

// ---- thr1: a thread a (row, block); the four heads accumulated together over float4 query and half4 key loads from the buffers
kernel void qs_thr1(device const float* y [[buffer(0)]], device const half* pool [[buffer(2)]], device float* score [[buffer(3)]],
                    constant GkQsaArgs& pa [[buffer(4)]], uint2 gid [[thread_position_in_grid]]) {
    const uint b = gid.x;
    const uint row = gid.y;
    if (b >= pa.cap || row >= pa.rows) return;
    float s = -1.0f;
    if (b < seen_of(pa, row)) {
        device const float4* q = (device const float4*)(y + (pa.row0 + row) * pa.prow + pa.hs);
        device const half4* k = (device const half4*)(pool + pa.pbase + b * HS);
        float4 a0 = 0.0f, a1 = 0.0f, a2 = 0.0f, a3 = 0.0f;
        for (uint e = 0; e < HS / 4u; ++e) {
            const float4 kv = float4(k[e]);
            a0 = fma(q[e], kv, a0);
            a1 = fma(q[e + 32u], kv, a1);
            a2 = fma(q[e + 64u], kv, a2);
            a3 = fma(q[e + 96u], kv, a3);
        }
        s = max(a0.x + a0.y + a0.z + a0.w, 0.0f) + max(a1.x + a1.y + a1.z + a1.w, 0.0f)
          + max(a2.x + a2.y + a2.z + a2.w, 0.0f) + max(a3.x + a3.y + a3.z + a3.w, 0.0f);
        s *= pa.wscale;
    }
    score[row * pa.cap + b] = s;
}

// ---- thrq: a thread a block over TR rows: the block's key held in registers, the TR rows' queries staged once a threadgroup
// in threadgroup memory (float4, read as a broadcast). TGS threads a threadgroup, a block each
#ifndef TR
#define TR 8u
#endif
#ifndef TGS
#define TGS 256u
#endif
kernel void qs_thrq(device const float* y [[buffer(0)]], device const half* pool [[buffer(2)]], device float* score [[buffer(3)]],
                    constant GkQsaArgs& pa [[buffer(4)]], uint2 tg [[threadgroup_position_in_grid]],
                    uint tid [[thread_index_in_threadgroup]]) {
    threadgroup float4 qs[TR * QW / 4u];
    const uint r0 = tg.y * TR;
    for (uint i = tid; i < TR * QW / 4u; i += TGS) {
        const uint r = i / (QW / 4u);
        const uint e = i % (QW / 4u);
        float4 v = 0.0f;
        if (r0 + r < pa.rows) v = ((device const float4*)(y + (pa.row0 + r0 + r) * pa.prow + pa.hs))[e];
        qs[i] = v;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint b = tg.x * TGS + tid;
    if (b >= pa.cap) return;
    const uint rn = min(TR, pa.rows - r0);
    const uint seenmax = seen_of(pa, r0 + rn - 1u);
    half4 k[HS / 4u];
    if (b < seenmax) {
        device const half4* kp = (device const half4*)(pool + pa.pbase + b * HS);
        for (uint e = 0; e < HS / 4u; ++e) k[e] = kp[e];
    }
    for (uint r = 0; r < rn; ++r) {
        const uint row = r0 + r;
        float s = -1.0f;
        if (b < seen_of(pa, row)) {
            s = 0.0f;
            for (uint h = 0; h < NH; ++h) {
                float4 acc = 0.0f;
                threadgroup const float4* q = qs + r * (QW / 4u) + h * (HS / 4u);
                for (uint e = 0; e < HS / 4u; ++e) acc = fma(q[e], float4(k[e]), acc);
                s += max(acc.x + acc.y + acc.z + acc.w, 0.0f);
            }
            s *= pa.wscale;
        }
        score[row * pa.cap + b] = s;
    }
}

// ---- mma: simdgroup matrices. A threadgroup of SG simdgroups owns QI*8 rows and SG*NB*8 blocks; the rows' queries are staged
// once in threadgroup memory (as half under QHALF, else float), each simdgroup takes NB 8-block tiles and loads its keys'
// tiles transposed straight from the plane, the four heads' products accumulated side by side (4*QI*NB 8x8 accumulators), the
// rectified sum taken on the accumulators' own elements at the end. A tile wholly past the threadgroup's last row's seen
// blocks computes nothing and writes -1; a partial tile reads the keys of up to seven blocks past it (masked on the write)
#ifndef NB
#define NB 4u
#endif
#ifndef QI
#define QI 1u
#endif
#ifndef SG
#define SG 4u
#endif
#ifdef QHALF
typedef half qt;
typedef simdgroup_half8x8 qmat;
#else
typedef float qt;
typedef simdgroup_float8x8 qmat;
#endif
kernel void qs_mma(device const float* y [[buffer(0)]], device const half* pool [[buffer(2)]], device float* score [[buffer(3)]],
                   constant GkQsaArgs& pa [[buffer(4)]], uint2 tg [[threadgroup_position_in_grid]],
                   uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]],
                   uint lane [[thread_index_in_simdgroup]]) {
    threadgroup qt qs[QI * 8u * QW];
    const uint r0 = tg.y * QI * 8u;
    for (uint i = tid; i < QI * 8u * QW / 4u; i += SG * 32u) {
        const uint r = i / (QW / 4u);
        const uint e = i % (QW / 4u);
        float4 v = 0.0f;
        if (r0 + r < pa.rows) v = ((device const float4*)(y + (pa.row0 + r0 + r) * pa.prow + pa.hs))[e];
        ((threadgroup vec<qt, 4>*)qs)[i] = vec<qt, 4>(v);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint rn = min(QI * 8u, pa.rows - r0);
    const uint seenmax = seen_of(pa, r0 + rn - 1u);
    const uint b0 = (tg.x * SG + sg) * NB * 8u;
    const uint qid = lane / 4u;
    const uint fm = (qid & 4u) + ((lane / 2u) % 4u);
    const uint fn = (qid & 2u) * 2u + (lane % 2u) * 2u;
    if (b0 >= seenmax) {
        for (uint i = 0; i < QI; ++i) {
            const uint row = r0 + i * 8u + fm;
            if (row >= pa.rows) continue;
            for (uint j = 0; j < NB; ++j) {
                for (uint e = 0; e < 2u; ++e) {
                    const uint b = b0 + j * 8u + fn + e;
                    if (b < pa.cap) score[row * pa.cap + b] = -1.0f;
                }
            }
        }
        return;
    }
    simdgroup_float8x8 acc[NH][QI][NB];
    for (uint h = 0; h < NH; ++h)
        for (uint i = 0; i < QI; ++i)
            for (uint j = 0; j < NB; ++j) acc[h][i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    device const half* kb = pool + pa.pbase + b0 * HS;
    for (uint d = 0; d < HS; d += 8u) {
        simdgroup_half8x8 kt[NB];
        for (uint j = 0; j < NB; ++j) simdgroup_load(kt[j], kb + j * 8u * HS + d, HS, ulong2(0, 0), true);
        for (uint h = 0; h < NH; ++h) {
            for (uint i = 0; i < QI; ++i) {
                qmat qa;
                simdgroup_load(qa, qs + i * 8u * QW + h * HS + d, QW);
                for (uint j = 0; j < NB; ++j) simdgroup_multiply_accumulate(acc[h][i][j], qa, kt[j], acc[h][i][j]);
            }
        }
    }
    for (uint i = 0; i < QI; ++i) {
        const uint row = r0 + i * 8u + fm;
        if (row >= pa.rows) continue;
        const uint seen = seen_of(pa, row);
        for (uint j = 0; j < NB; ++j) {
            for (uint e = 0; e < 2u; ++e) {
                const uint b = b0 + j * 8u + fn + e;
                float s = 0.0f;
                for (uint h = 0; h < NH; ++h) s += max(acc[h][i][j].thread_elements()[e], 0.0f);
                if (b < pa.cap) score[row * pa.cap + b] = b < seen ? s * pa.wscale : -1.0f;
            }
        }
    }
}

// ---- qhalf: the pre-pass narrowing the rows' query heads to halves, rows x QW, row-major from 0
kernel void qs_qhalf(device const float* y [[buffer(0)]], device half* qh [[buffer(1)]], constant GkQsaArgs& pa [[buffer(4)]],
                     uint gid [[thread_position_in_grid]]) {
    const uint r = gid / (QW / 4u);
    const uint e = gid % (QW / 4u);
    if (r >= pa.rows) return;
    ((device half4*)qh)[gid] = half4(((device const float4*)(y + (pa.row0 + r) * pa.prow + pa.hs))[e]);
}

// ---- mmd: as mma with the queries read straight from a half plane the pre-pass wrote (qh, binding 1: rows x QW, rows padded
// to whole 8-row tiles with zeros), no threadgroup memory at all; a simdgroup is a threadgroup's whole work
kernel void qs_mmd(device const half* qh [[buffer(1)]], device const half* pool [[buffer(2)]], device float* score [[buffer(3)]],
                   constant GkQsaArgs& pa [[buffer(4)]], uint2 tg [[threadgroup_position_in_grid]],
                   uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    const uint r0 = tg.y * QI * 8u;
    const uint rn = min(QI * 8u, pa.rows - r0);
    const uint seenmax = seen_of(pa, r0 + rn - 1u);
    const uint b0 = (tg.x * SG + sg) * NB * 8u;
    const uint qid = lane / 4u;
    const uint fm = (qid & 4u) + ((lane / 2u) % 4u);
    const uint fn = (qid & 2u) * 2u + (lane % 2u) * 2u;
    if (b0 >= seenmax) {
        for (uint i = 0; i < QI; ++i) {
            const uint row = r0 + i * 8u + fm;
            if (row >= pa.rows) continue;
            for (uint j = 0; j < NB; ++j) {
                for (uint e = 0; e < 2u; ++e) {
                    const uint b = b0 + j * 8u + fn + e;
                    if (b < pa.cap) score[row * pa.cap + b] = -1.0f;
                }
            }
        }
        return;
    }
    simdgroup_float8x8 acc[NH][QI][NB];
    for (uint h = 0; h < NH; ++h)
        for (uint i = 0; i < QI; ++i)
            for (uint j = 0; j < NB; ++j) acc[h][i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    device const half* kb = pool + pa.pbase + b0 * HS;
    device const half* qb = qh + r0 * QW;
    for (uint d = 0; d < HS; d += 8u) {
        simdgroup_half8x8 kt[NB];
        for (uint j = 0; j < NB; ++j) simdgroup_load(kt[j], kb + j * 8u * HS + d, HS, ulong2(0, 0), true);
        for (uint h = 0; h < NH; ++h) {
            for (uint i = 0; i < QI; ++i) {
                simdgroup_half8x8 qa;
                simdgroup_load(qa, qb + i * 8u * QW + h * HS + d, QW);
                for (uint j = 0; j < NB; ++j) simdgroup_multiply_accumulate(acc[h][i][j], qa, kt[j], acc[h][i][j]);
            }
        }
    }
    for (uint i = 0; i < QI; ++i) {
        const uint row = r0 + i * 8u + fm;
        if (row >= pa.rows) continue;
        const uint seen = seen_of(pa, row);
        for (uint j = 0; j < NB; ++j) {
            for (uint e = 0; e < 2u; ++e) {
                const uint b = b0 + j * 8u + fn + e;
                float s = 0.0f;
                for (uint h = 0; h < NH; ++h) s += max(acc[h][i][j].thread_elements()[e], 0.0f);
                if (b < pa.cap) score[row * pa.cap + b] = b < seen ? s * pa.wscale : -1.0f;
            }
        }
    }
}

// ---- mt: the Metal 4 matrix unit (mpp matmul2d, a simdgroup an op). D[block][row*4 + head] = K[blocks x 128] . Q^T, the
// keys a left device tensor straight off the plane (its extent the tile's last row's seen blocks, so the op reads no key
// past them), the queries the pre-pass's half plane as the right one (rows x 4 heads, 128 deep). A simdgroup owns MM blocks
// x NN / 4 rows; its rectified products go to threadgroup memory and each lane sums a (row, block)'s four heads from there
#ifdef MT
#include <metal_tensor>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace mpp::tensor_ops;
#ifndef MM
#define MM 32u
#endif
#ifndef NN
#define NN 32u
#endif
kernel void qs_mt(device const half* qh [[buffer(1)]], device const half* pool [[buffer(2)]], device float* score [[buffer(3)]],
                  constant GkQsaArgs& pa [[buffer(4)]], uint2 tg [[threadgroup_position_in_grid]],
                  uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup float red[SG * MM * NN];
    const uint rpt = NN / NH;
    const uint r0 = tg.y * rpt;
    const uint rn = min(rpt, pa.rows - r0);
    const uint seenmax = seen_of(pa, r0 + rn - 1u);
    const uint b0 = (tg.x * SG + sg) * MM;
    if (b0 >= seenmax) {
        for (uint o = lane; o < MM * rn; o += 32u) {
            const uint b = b0 + o % MM;
            if (b < pa.cap) score[(r0 + o / MM) * pa.cap + b] = -1.0f;
        }
        return;
    }
    constexpr auto desc = matmul2d_descriptor(MM, NN, HS, false, true, false, matmul2d_descriptor::mode::multiply);
    matmul2d<desc, execution_simdgroup> op;
    auto tK = tensor<device half, dextents<int32_t, 2>, tensor_inline>((device half*)(pool + pa.pbase), dextents<int32_t, 2>(HS, seenmax));
    auto tQ = tensor<device half, dextents<int32_t, 2>, tensor_inline>((device half*)qh, dextents<int32_t, 2>(HS, pa.rows * NH));
    auto L = tK.template slice<HS, MM>(0, b0);
    auto R = tQ.template slice<HS, NN>(0, r0 * NH);
    auto d = op.template get_destination_cooperative_tensor<decltype(L), decltype(R), float>();
    op.run(L, R, d);
    threadgroup float* rd = red + sg * MM * NN;
    for (uint i = 0; i < d.get_capacity(); ++i) {
        if (d.is_valid_element(i)) {
            auto mi = d.get_multidimensional_index(i);
#ifdef MI_SWAP
            rd[mi[0] * NN + mi[1]] = max(d[i], 0.0f);
#else
            rd[mi[1] * NN + mi[0]] = max(d[i], 0.0f);
#endif
        }
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    for (uint o = lane; o < MM * rn; o += 32u) {
        const uint bi = o % MM;
        const uint ri = o / MM;
        const uint row = r0 + ri;
        const uint b = b0 + bi;
        if (b >= pa.cap) continue;
        threadgroup const float* e = rd + bi * NN + ri * NH;
        const float s = e[0] + e[1] + e[2] + e[3];
        score[row * pa.cap + b] = b < seen_of(pa, row) ? s * pa.wscale : -1.0f;
    }
}
#endif
