#include <metal_stdlib>
using namespace metal;

// The routed block's down as ROW TILES, the lab's form (moe_pair_race.das, the affine mode's `dnr_rows` arms). A tile is one
// expert and the one or two (token row, pick slot) pairs that chose it; a threadgroup is RT weight rows of that expert's down
// plane, a THREAD a weight row: it walks the row's whole K (the experts' width, short) in registers against the tile's two
// staged h rows, so the row's codes are read and unpacked once for both, and no lane reduces across the simdgroup.
// The harness prefixes NFE (the down's K), DIM (its rows), EPLANE (an expert's 32-blocks) and RT (rows a threadgroup).
// Planes: 16 code bytes a 32-block (four words, a code a nibble, low first), BF16 halfwords - a 64-group's scale at its even
// block, its bias at the odd one. h is [slot rows][NFE], y [slot rows][DIM], a slot row = token row x picks + slot.

static inline float bf16(ushort v) { return as_type<float>(uint(v) << 16); }

kernel void dn_rows(const device uint* wq [[buffer(0)]], const device ushort* ws [[buffer(1)]], const device float* h [[buffer(2)]],
                    device float* y [[buffer(3)]], const device uint4* tiles [[buffer(4)]],
                    uint2 tg [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]]) {
    threadgroup float4 xs[2 * (NFE / 4)];
    threadgroup float xsum[2 * (NFE / 64)];
    const uint4 t = tiles[tg.y];
    if (t.x == 0xFFFFFFFFu) return;   // a tile past the plan's last: a fixed grid's empty one
    const bool two = t.z != 0xFFFFFFFFu;
    for (uint i = tid; i < uint(NFE / 4); i += uint(RT)) {
        xs[i] = *(const device float4*)(h + size_t(t.y) * NFE + 4u * i);
        xs[NFE / 4 + i] = two ? *(const device float4*)(h + size_t(t.z) * NFE + 4u * i) : float4(0.0f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid < uint(2 * (NFE / 64))) {
        const uint base = (tid / uint(NFE / 64)) * uint(NFE / 4) + (tid % uint(NFE / 64)) * 16u;
        float4 s = float4(0.0f);
        _Pragma("clang loop unroll(full)")
        for (int i = 0; i < 16; ++i) s += xs[base + uint(i)];
        xsum[tid] = (s.x + s.y) + (s.z + s.w);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint row = tg.x * uint(RT) + tid;
    if (row >= uint(DIM)) return;
    const size_t blk0 = size_t(t.x) * EPLANE + size_t(row) * (NFE / 32);
    float acc_a = 0.0f, acc_b = 0.0f;
    for (uint g = 0; g < uint(NFE / 64); ++g) {
        const size_t blk = blk0 + 2u * g;
        const float scale = bf16(ws[blk]), bias = bf16(ws[blk + 1]);
        float4 qa = float4(0.0f), qb = float4(0.0f);
        _Pragma("clang loop unroll(full)")
        for (int w = 0; w < 8; ++w) {
            const uint u = wq[blk * 4 + size_t(w)];
            const float4 c0 = float4(uint4(u, u >> 4, u >> 8, u >> 12) & 15u);
            const float4 c1 = float4(uint4(u >> 16, u >> 20, u >> 24, u >> 28) & 15u);
            const uint xi = g * 16u + uint(w) * 2u;
            qa = fma(c0, xs[xi], qa);
            qa = fma(c1, xs[xi + 1u], qa);
            qb = fma(c0, xs[NFE / 4 + xi], qb);
            qb = fma(c1, xs[NFE / 4 + xi + 1u], qb);
        }
        acc_a = fma(scale, (qa.x + qa.y) + (qa.z + qa.w), fma(bias, xsum[g], acc_a));
        acc_b = fma(scale, (qb.x + qb.y) + (qb.z + qb.w), fma(bias, xsum[NFE / 64 + g], acc_b));
    }
    y[size_t(t.y) * DIM + row] = acc_a;
    if (two) y[size_t(t.z) * DIM + row] = acc_b;
}
