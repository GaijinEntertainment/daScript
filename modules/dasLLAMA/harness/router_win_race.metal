#include <metal_stdlib>
using namespace metal;

// The prefill window's router-shaped GEMV sites raced by router_win_race.das. Every arm writes y[m * ldy + n] for the
// window's rows m and the site's outputs n < nsplit, and g[m * (ne - nsplit) + n - nsplit] past nsplit (the shared-expert
// gate's row riding the router's 513-row plane); the bindings: w 0, x 1, y 2, g 3, the args 5.

struct RwArgs {
    uint rows;     // the window's rows (x rows, y rows)
    uint dim;      // the row width (K)
    uint ne;       // the outputs a row (the weight rows read)
    uint ldy;      // y's row stride
    uint nsplit;   // outputs past it go to g
    uint ldx;      // x's row stride (elements)
};

inline void put_out(device float* y, device float* g, constant RwArgs& a, uint m, uint n, float v) {
    if (n < a.nsplit) {
        y[m * a.ldy + n] = v;
    } else {
        g[m * (a.ne - a.nsplit) + (n - a.nsplit)] = v;
    }
}

#ifndef MT
#define MT 64
#endif
#ifndef NT
#define NT 64
#endif
#ifndef SG
#define SG 4
#endif
#ifndef RELAX
#define RELAX true
#endif
#ifdef XHALF
typedef half xt;
#else
typedef float xt;
#endif
#ifdef WF32
typedef float wt;
#else
typedef half wt;
#endif

// ---- mt: the Metal 4 matrix unit (mpp matmul2d over SG simdgroups): a threadgroup owns MT rows x NT outputs, A = the x rows
// (half under XHALF, else the f32 rows as they stand), W = the weight rows (half, or f32 under WF32); the tile's extents
// clipped to the window's rows and the site's outputs, so no read or write leaves them. EPI 1 stores element by element
// through put_out (the gate split), EPI 0 stores the cooperative tensor whole (nsplit must be ne)
#ifdef MTK
#include <metal_tensor>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace mpp::tensor_ops;
kernel void rw_mt(device const wt* w [[buffer(0)]], device const xt* x [[buffer(1)]], device float* y [[buffer(2)]],
                  device float* g [[buffer(3)]], constant RwArgs& a [[buffer(5)]], uint2 tg [[threadgroup_position_in_grid]]) {
    const int m0 = int(tg.x) * MT;
    const int n0 = int(tg.y) * NT;
    const int mr = min(MT, int(a.rows) - m0);
    const int nr = min(NT, int(a.ne) - n0);
    auto A = tensor<device xt, dextents<int32_t, 2>, tensor_inline>((device xt*)(x + m0 * int(a.ldx)), dextents<int32_t, 2>(int(a.dim), mr),
                                                                    metal::array<int32_t, 2>{1, int(a.ldx)});
    auto W = tensor<device wt, dextents<int32_t, 2>, tensor_inline>((device wt*)(w + n0 * int(a.dim)), dextents<int32_t, 2>(int(a.dim), nr),
                                                                    metal::array<int32_t, 2>{1, int(a.dim)});
    constexpr auto d = matmul2d_descriptor(MT, NT, static_cast<int>(dynamic_extent), false, true, RELAX);
    matmul2d<d, execution_simdgroups<SG>> op;
    auto cT = op.get_destination_cooperative_tensor<decltype(A), decltype(W), float>();
    op.run(A, W, cT);
#if EPI
    for (uint16_t i = 0; i < cT.get_capacity(); ++i) {
        if (!cT.is_valid_element(i)) continue;
        auto ix = cT.get_multidimensional_index(i);
        if (ix[0] >= nr || ix[1] >= mr) continue;
        put_out(y, g, a, uint(m0 + ix[1]), uint(n0 + ix[0]), cT[i]);
    }
#else
    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(y + m0 * int(a.ldy) + n0, dextents<int32_t, 2>(nr, mr),
                                                                       metal::array<int32_t, 2>{1, int(a.ldy)});
    cT.store(C);
#endif
}
#endif

// ---- thr: a thread an output row over R window rows staged once a threadgroup in threadgroup memory as halves (the stamp's
// rounding of x), the weight row read as half4 straight from the plane; TGS outputs a threadgroup. DIM is compile-time
#ifndef R
#define R 8
#endif
#ifndef TGS
#define TGS 256
#endif
#ifndef DIM
#define DIM 2560
#endif
kernel void rw_thr(device const half* w [[buffer(0)]], device const float* x [[buffer(1)]], device float* y [[buffer(2)]],
                   device float* g [[buffer(3)]], constant RwArgs& a [[buffer(5)]], uint2 tg [[threadgroup_position_in_grid]],
                   uint tid [[thread_index_in_threadgroup]]) {
    threadgroup half4 xs[R * DIM / 4];
    const uint r0 = tg.x * R;
    const uint rn = min(uint(R), a.rows - r0);
    for (uint i = tid; i < R * DIM / 4; i += TGS) {
        const uint r = i / (DIM / 4);
        const uint k = i % (DIM / 4);
        float4 v = 0.0f;
        if (r < rn) v = ((device const float4*)(x + (r0 + r) * a.ldx))[k];
        xs[i] = half4(clamp(v, -65504.0f, 65504.0f));
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint e = tg.y * TGS + tid;
    if (e >= a.ne) return;
    device const half4* wr = (device const half4*)(w + e * DIM);
    float acc[R];
    for (uint r = 0; r < R; ++r) acc[r] = 0.0f;
    for (uint k = 0; k < DIM / 4; ++k) {
        const float4 wv = float4(wr[k]);
        for (uint r = 0; r < R; ++r) acc[r] += dot(wv, float4(xs[r * (DIM / 4) + k]));
    }
    for (uint r = 0; r < rn; ++r) put_out(y, g, a, r0 + r, e, acc[r]);
}

// ---- sv: the small-output f32 sites (NE outputs, f32 rows and f32 x): a simdgroup owns CB window rows, every lane a float4 of
// each, the NE weight rows read once for the CB rows, the sums reduced over the simdgroup at the end; SGS simdgroups a threadgroup
#ifndef NE
#define NE 4
#endif
#ifndef CB
#define CB 1
#endif
#ifndef SGS
#define SGS 4
#endif
kernel void rw_sv(device const float4* w [[buffer(0)]], device const float* x [[buffer(1)]], device float* y [[buffer(2)]],
                  constant RwArgs& a [[buffer(5)]], uint tg [[threadgroup_position_in_grid]],
                  uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    const uint c0 = (tg * SGS + sg) * CB;
    if (c0 >= a.rows) return;
    const uint nw = a.dim / 4u;
    float acc[CB][NE];
    for (uint c = 0; c < CB; ++c)
        for (uint e = 0; e < NE; ++e) acc[c][e] = 0.0f;
    device const float4* xr[CB];
    for (uint c = 0; c < CB; ++c) xr[c] = (device const float4*)(x + min(c0 + c, a.rows - 1u) * a.ldx);
    for (uint i = lane; i < nw; i += 32u) {
        float4 xv[CB];
        for (uint c = 0; c < CB; ++c) xv[c] = xr[c][i];
        for (uint e = 0; e < NE; ++e) {
            const float4 wv = w[e * nw + i];
            for (uint c = 0; c < CB; ++c) acc[c][e] += dot(wv, xv[c]);
        }
    }
    for (uint c = 0; c < CB; ++c) {
        if (c0 + c >= a.rows) break;
        for (uint e = 0; e < NE; ++e) {
            const float s = simd_sum(acc[c][e]);
            if (lane == e % 32u) y[(c0 + c) * a.ldy + e] = s;
        }
    }
}
