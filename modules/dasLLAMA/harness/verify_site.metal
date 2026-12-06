#include <metal_stdlib>
using namespace metal;

// The verify site race's row-grid GEMV over the engine's mlx4b planes (16 code bytes a 32-block, element k at bits 4k of its
// four words; one BF16 halfword a block, a 64-group's scale at its even block and its bias at the odd one).
//
// The shape: a threadgroup is one x row (grid x) against RW weight rows a simdgroup (grid y walks the row tiles of up to
// three planes); a lane holds 16 values a step and its simdgroup walks all of K, so x is read once, straight from the
// buffer, and the row's norm rides that read - the squares summed as they load, the norm row multiplied in, the inverse
// applied to the finished sums. No threadgroup memory, no barrier, no seam dispatch.
struct LabArgs {
    uint K;
    uint R;         // x rows: the grid's x
    uint nseg;
    float eps;
    uint rows[3];
    uint ys[3];     // a plane's y row stride
    uint tg0[3];    // a plane's first threadgroup row
    uint add;       // sums land onto y
    uint norm;      // x normed under nw
};

static inline float lab_bf16(ushort h) { return as_type<float>(uint(h) << 16); }

template <int RW>
static inline void lab_rowgrid(const device uint* q0, const device ushort* s0, device float* y0,
                               const device uint* q1, const device ushort* s1, device float* y1,
                               const device uint* q2, const device ushort* s2, device float* y2,
                               const device float* x, constant LabArgs& p, const device float* nw,
                               uint2 tgp, uint sg, uint nsg, uint lane) {
    const uint t = tgp.x;
    uint seg = 0;
    if (p.nseg > 1 && tgp.y >= p.tg0[1]) seg = 1;
    if (p.nseg > 2 && tgp.y >= p.tg0[2]) seg = 2;
    const uint N = p.rows[seg];
    const uint row0 = ((tgp.y - p.tg0[seg]) * nsg + sg) * RW;
    if (row0 >= N) return;
    const device uint* Q = seg == 0 ? q0 : (seg == 1 ? q1 : q2);
    const device ushort* S = seg == 0 ? s0 : (seg == 1 ? s1 : s2);
    device float* Y = seg == 0 ? y0 : (seg == 1 ? y1 : y2);
    const uint K = p.K;
    const uint nb = K / 32;
    const device float4* xr = (const device float4*)(x + t * K);
    const device float4* nw4 = (const device float4*)nw;
    uint rows[RW];
    float acc[RW];
    for (int r = 0; r < RW; ++r) {
        rows[r] = min(row0 + uint(r), N - 1) * nb;
        acc[r] = 0.0f;
    }
    float ss = 0.0f;
    const float4 ps = float4(1.0f, 0.0625f, 0.00390625f, 0.000244140625f);
    for (uint hb = lane; hb < nb * 2; hb += 32) {   // a lane's half block a step: 16 values
        float4 xv[4];
        float xs = 0.0f;
        for (int i = 0; i < 4; ++i) {
            float4 v = xr[hb * 4 + i];
            if (p.norm != 0) {
                ss += dot(v, v);
                v *= nw4[hb * 4 + i];
            }
            xs += (v.x + v.y) + (v.z + v.w);
            xv[i] = v * ps * ((i & 1) != 0 ? 1.52587890625e-5f : 1.0f);
        }
        const uint blk = hb >> 1;
        for (int r = 0; r < RW; ++r) {
            const uint b = rows[r] + blk;
            const uint2 w = *(const device uint2*)(Q + b * 4 + (hb & 1) * 2);
            float d = 0.0f;
            for (int i = 0; i < 4; ++i) {
                const uint u = i < 2 ? w.x : w.y;
                const uint sh = (i & 1) * 16;
                d += dot(float4(float(u & (15u << sh)), float(u & (240u << sh)), float(u & (3840u << sh)), float(u & (61440u << sh))), xv[i]);
            }
            acc[r] += lab_bf16(S[b & ~1u]) * d + lab_bf16(S[b | 1u]) * xs;
        }
    }
    float inv = 1.0f;
    if (p.norm != 0) inv = metal::precise::rsqrt(simd_sum(ss) / float(K) + p.eps);
    for (int r = 0; r < RW; ++r) {
        const float v = simd_sum(acc[r]) * inv;
        const uint row = row0 + uint(r);
        if (lane == 0 && row < N) {
            device float* dst = Y + t * p.ys[seg] + row;
            *dst = p.add != 0 ? *dst + v : v;
        }
    }
}

#define LAB_ARGS                                                                                                        \
    const device uint* q0 [[buffer(0)]], const device ushort* s0 [[buffer(1)]], device float* y0 [[buffer(2)]],         \
    const device uint* q1 [[buffer(3)]], const device ushort* s1 [[buffer(4)]], device float* y1 [[buffer(5)]],         \
    const device uint* q2 [[buffer(6)]], const device ushort* s2 [[buffer(7)]], device float* y2 [[buffer(8)]],         \
    const device float* x [[buffer(9)]], constant LabArgs& p [[buffer(10)]], const device float* nw [[buffer(11)]],     \
    uint2 tgp [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]],                             \
    uint nsg [[simdgroups_per_threadgroup]], uint lane [[thread_index_in_simdgroup]]

// four weight rows a simdgroup, the threadgroup's size the dispatch's: 64 threads = 8 rows
kernel void lab_rowgrid_r4(LAB_ARGS) {
    lab_rowgrid<4>(q0, s0, y0, q1, s1, y1, q2, s2, y2, x, p, nw, tgp, sg, nsg, lane);
}

kernel void lab_rowgrid_r2(LAB_ARGS) {
    lab_rowgrid<2>(q0, s0, y0, q1, s1, y1, q2, s2, y2, x, p, nw, tgp, sg, nsg, lane);
}
