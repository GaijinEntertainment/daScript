// MOE REMAINDER RACE - the routed remainder tile (the tall pair's THR stamp) and its candidate forms, raw MSL. The
// driver (moe_rem_race.das) prepends the arm's defines:
//   FMT        1 = iq2xs (the gate/up planes), 2 = iq4nl32 (the down plane)
//   WIDE       one threadgroup an expert's remainder: W decoded once, ONE tensor op at the remainder's padded height
//              (8 / 16 for 1..16 live rows, else 32 / 64 / 96 / 128)
//   WSPLIT     one threadgroup an expert's remainder: W decoded once, the stamp's own ops (32-row tiles, the last at
//              8 / 16 / 32) each on the shared stage - the stamp's arithmetic, bit for bit
//   TBL_TG     iq2xs: the 1024-word grid table copied into threadgroup memory ahead of the walk
//   VEC        the stage's halves stored four at a time (half4) instead of one
//   DB         two W stages: chunk kb+2 decoded while the op runs on kb, one barrier a chunk (the dense db_shell's walk)
//   TALLG      (with TALL) a grid of TALLG tiles an expert, each threadgroup looping over every TALLG-th tile
//   TALL       the whole 128-row tiles (the TH128 stamp's rows) instead of the remainder
//   KO_STAGE / KO_TENSOR / NOP   knockouts: no decode, no op (and no store), nothing past the tile's exit test
//   FUSED      (rem_fused) gate and up in one threadgroup over the same rows, the up tile's gated store after both
#include <metal_stdlib>
using namespace metal;
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace mpp::tensor_ops;

#ifndef FMT
#define FMT 1
#endif
#ifndef TBL_AT
#if DB
#define TBL_AT 18432
#else
#define TBL_AT 12288
#endif
#endif
#ifndef TG
#define TG 128u
#endif

#if FMT == 1
constant uint tbl[1024] = { IQ2XS_TABLE };
#if TBL_TG
#define TBLSPACE threadgroup
#else
#define TBLSPACE constant
#endif

inline uint iq3s_signed(uint g, uint nib) {
    uint m1 = ((nib * 2113665u) & 16843009u);
    uint mask = (m1 * 255u);
    return ((g ^ mask) + m1);
}
inline float iq3s_sx(uint sw, uint t) {
    return float(((int(((sw >> (t * 8u)) & 255u)) ^ 128) - 128));
}
inline uint ksign7(uint v) {
    uint t = (v ^ (v >> 4u));
    t = (t ^ (t >> 2u));
    t = (t ^ (t >> 1u));
    return (v | ((t & 1u) << 7u));
}

//! the stamp's stage16, verbatim: 16 W elements of chunk kb into the tile
inline void stage16(device const half* kdh, device const uint4* ksc, device const uint* kqu, uint work, uint kb, uint nb, uint nsb,
                    uint kdim, threadgroup half* twb, TBLSPACE const uint* tb) {
    uint j = (work >> 2u);
    uint sub = (work & 3u);
    uint jsl = (kb + (sub >> 1u));
    uint sb = (jsl / 8u);
    uint js = (jsl % 8u);
    uint kh = ((sub & 1u) * 16u);
    uint ile = (sub & 1u);
    uint blk = (((nb + j) * nsb) + sb);
    uint4 sv = ksc[blk];
    uint si2 = ((js * 2u) + ile);
    uint scw = ((si2 < 8u) ? ((si2 < 4u) ? sv.x : sv.y) : ((si2 < 12u) ? sv.z : sv.w));
    float dsc = (float(kdh[blk]) * float(((scw >> ((si2 & 3u) * 8u)) & 255u)));
    uint qw2 = kqu[(((blk * 16u) + (js * 2u)) + ile)];
    uint tb0 = ((j * 72u) + ((sub >> 1u) * 32u)) + kh;
    #pragma clang loop unroll(full)
    for (int k = 0; k < 4; ++k) {
        uint w16 = ((qw2 >> ((uint(k) / 2u) * 16u)) & 65535u);
        uint idx2 = (((w16 & 511u) * 2u) + (uint(k) % 2u));
        uint sgb2 = ksign7((w16 >> 9u));
        uint nib = (((uint(k) % 2u) == 0u) ? (sgb2 & 15u) : (sgb2 >> 4u));
        uint sw = iq3s_signed(tb[idx2], nib);
#if VEC
        *((threadgroup half4*)(twb + tb0 + uint(k) * 4u)) = half4(half(dsc * iq3s_sx(sw, 0u)), half(dsc * iq3s_sx(sw, 1u)),
                                                                  half(dsc * iq3s_sx(sw, 2u)), half(dsc * iq3s_sx(sw, 3u)));
#else
        #pragma clang loop unroll(full)
        for (int c = 0; c < 4; ++c) {
            twb[((tb0 + (uint(k) * 4u)) + uint(c))] = half((dsc * iq3s_sx(sw, uint(c))));
        }
#endif
    }
}
#define TBARG , TBLSPACE const uint* tb
#define TBPASS , tb
#else
inline float iq4_lut(uint q) {
    return float(((int(((((q < 8u) ? ((q < 4u) ? 3215825025u : 4142587343u) : ((q < 12u) ? 639175937u : 1901675829u)) >> ((q & 3u) * 8u)) & 255u)) ^ 128) - 128));
}
//! the per-32 stamp's stage16, verbatim (iq4nl32: one f16 d a 32-block, four quant words)
inline void stage16(device const half* kdh, device const uint4* ksc, device const uint* kqu, uint work, uint kb, uint nb, uint nsb,
                    uint kdim, threadgroup half* twb) {
    uint j = (work >> 2u);
    uint sub = (work & 3u);
    uint kh = ((sub & 1u) * 16u);
    uint blk = ((((nb + j) * (kdim / 32u)) + kb) + (sub >> 1u));
    uint nsh = ((sub & 1u) * 4u);
    device const uint * qp = kqu + ((blk * 4u));
    uint tb0 = ((j * 72u) + ((sub >> 1u) * 32u)) + kh;
    float d = float(kdh[blk]);
#if VEC
    #pragma clang loop unroll(full)
    for (int w = 0; w < 4; ++w) {
        uint u = qp[w];
        *((threadgroup half4*)(twb + tb0 + uint(w) * 4u)) = half4(half(d * iq4_lut((u >> nsh) & 15u)), half(d * iq4_lut((u >> (8u + nsh)) & 15u)),
                                                                   half(d * iq4_lut((u >> (16u + nsh)) & 15u)), half(d * iq4_lut((u >> (24u + nsh)) & 15u)));
    }
#else
    #pragma clang loop unroll(full)
    for (int t = 0; t < 16; ++t) {
        uint u = qp[(t / 4)];
        uint q = ((u >> ((uint((t % 4)) * 8u) + nsh)) & 15u);
        twb[(tb0 + uint(t))] = half((d * iq4_lut(q)));
    }
#endif
}
#define TBARG
#define TBPASS
#endif

using TT = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;
using TA = tensor<device half, dextents<int32_t, 2>, tensor_inline>;
using TC = tensor<device float, dextents<int32_t, 2>, tensor_inline>;

template <int H>
using OpH = matmul2d<matmul2d_descriptor(H, 64, 64, false, true, true, matmul2d_descriptor::mode::multiply_accumulate), execution_simdgroups<4>>;

//! the stage of chunk kb: 256 work items of 16 elements
inline void stage_chunk(device const half* kdh, device const uint4* ksc, device const uint* kqu, uint lid, uint kb, uint nb, uint nsb,
                        uint kdim, threadgroup half* twb TBARG) {
#if !KO_STAGE
    for (uint w = lid; w < 256u; w += TG) {
        stage16(kdh, ksc, kqu, w, kb, nb, nsb, kdim, twb TBPASS);
    }
#endif
}

//! the up site's gated store over `nr` rows from row0 (the stamp's gate_rows)
inline void gate_rows(device float* y, device const float* gact, device half* hout, uint row0, uint nBase, uint nr, uint ndim, uint lid) {
    for (uint i = lid; i < nr * 16u; i += TG) {
        uint at = (((row0 + (i / 16u)) * ndim) + nBase) + ((i & 15u) * 4u);
        #pragma clang loop unroll(full)
        for (int k = 0; k < 4; ++k) {
            float g = gact[at + k];
            hout[at + uint(k)] = half(((g / (exp((-g)) + 1.0f)) * y[at + k]));
        }
    }
}

template <int H, typename Acc>
inline void store_tile(thread Acc& acc, device float* y,
                       device const float* gact, device half* hout, uint gu, uint row0, uint nBase, uint ndim, uint lid) {
    auto C = TC(y + row0 * ndim + nBase, dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(ndim)});
    acc.store(C);
    if (gu != 0u) {
        threadgroup_barrier(mem_flags::mem_device);
        gate_rows(y, gact, hout, row0, nBase, H, ndim, lid);
    }
}

//! one op of H rows over the whole K: the stamp's walk
template <int H>
inline void walk(device const half* kdh, device const uint4* ksc, device const uint* kqu, device const half* xf, device float* y,
                 uint kdim, uint ndim, uint e, uint nBase, uint row0, uint lid, threadgroup half* twb TBARG,
                 device const float* gact, device half* hout, uint gu) {
    OpH<H> op;
    auto acc = op.template get_destination_cooperative_tensor<TA, TT, float>();
    uint nkb = kdim / 32u;
    uint nsb = kdim / 256u;
#if DB
    stage_chunk(kdh, ksc, kqu, lid, 0u, e * ndim + nBase, nsb, kdim, twb TBPASS);
    for (uint kb = 0u; kb < nkb; kb += 2u) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint ph = (kb / 2u) & 1u;
        if (kb + 2u < nkb) {
            stage_chunk(kdh, ksc, kqu, lid, kb + 2u, e * ndim + nBase, nsb, kdim, twb + (ph ^ 1u) * 4608u TBPASS);
        }
#if !KO_TENSOR
        auto A = TA((device half*)(xf + row0 * kdim + kb * 32u), dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(kdim)});
        auto B = TT(twb + ph * 4608u, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
        op.run(A, B, acc);
#endif
    }
#else
    for (uint kb = 0u; kb < nkb; kb += 2u) {
        stage_chunk(kdh, ksc, kqu, lid, kb, e * ndim + nBase, nsb, kdim, twb TBPASS);
        threadgroup_barrier(mem_flags::mem_threadgroup);
#if !KO_TENSOR
        auto A = TA((device half*)(xf + row0 * kdim + kb * 32u), dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(kdim)});
        auto B = TT(twb, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
        op.run(A, B, acc);
#endif
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
#endif
#if !KO_TENSOR
    store_tile<H, decltype(acc)>(acc, y, gact, hout, gu, row0, nBase, ndim, lid);
#endif
}

//! NF whole 32-row ops and one last op of HL rows over one shared stage: the stamp's ops, W decoded once
template <int NF, int HL>
inline void walk_split(device const half* kdh, device const uint4* ksc, device const uint* kqu, device const half* xf, device float* y,
                       uint kdim, uint ndim, uint e, uint nBase, uint row0, uint lid, threadgroup half* twb TBARG,
                       device const float* gact, device half* hout, uint gu) {
    OpH<32> op32;
    OpH<HL> opl;
    auto a0 = op32.template get_destination_cooperative_tensor<TA, TT, float>();
    auto a1 = op32.template get_destination_cooperative_tensor<TA, TT, float>();
    auto a2 = op32.template get_destination_cooperative_tensor<TA, TT, float>();
    auto al = opl.template get_destination_cooperative_tensor<TA, TT, float>();
    uint nkb = kdim / 32u;
    uint nsb = kdim / 256u;
#if DB
    stage_chunk(kdh, ksc, kqu, lid, 0u, e * ndim + nBase, nsb, kdim, twb TBPASS);
#endif
    for (uint kb = 0u; kb < nkb; kb += 2u) {
#if DB
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint ph = (kb / 2u) & 1u;
        if (kb + 2u < nkb) {
            stage_chunk(kdh, ksc, kqu, lid, kb + 2u, e * ndim + nBase, nsb, kdim, twb + (ph ^ 1u) * 4608u TBPASS);
        }
        auto B = TT(twb + ph * 4608u, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
#else
        stage_chunk(kdh, ksc, kqu, lid, kb, e * ndim + nBase, nsb, kdim, twb TBPASS);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        auto B = TT(twb, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
#endif
        if constexpr (NF > 0) {
            auto A0 = TA((device half*)(xf + row0 * kdim + kb * 32u), dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(kdim)});
#if !KO_TENSOR
            op32.run(A0, B, a0);
#endif
        }
        if constexpr (NF > 1) {
            auto A1 = TA((device half*)(xf + (row0 + 32u) * kdim + kb * 32u), dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(kdim)});
#if !KO_TENSOR
            op32.run(A1, B, a1);
#endif
        }
        if constexpr (NF > 2) {
            auto A2 = TA((device half*)(xf + (row0 + 64u) * kdim + kb * 32u), dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(kdim)});
#if !KO_TENSOR
            op32.run(A2, B, a2);
#endif
        }
        auto AL = TA((device half*)(xf + (row0 + 32u * NF) * kdim + kb * 32u), dextents<int32_t, 2>(64, HL), array<int32_t, 2>{1, int(kdim)});
#if !KO_TENSOR
        opl.run(AL, B, al);
#endif
#if !DB
        threadgroup_barrier(mem_flags::mem_threadgroup);
#endif
    }
#if KO_TENSOR
    return;
#endif
    if constexpr (NF > 0) {
        auto C0 = TC(y + row0 * ndim + nBase, dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(ndim)});
        a0.store(C0);
    }
    if constexpr (NF > 1) {
        auto C1 = TC(y + (row0 + 32u) * ndim + nBase, dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(ndim)});
        a1.store(C1);
    }
    if constexpr (NF > 2) {
        auto C2 = TC(y + (row0 + 64u) * ndim + nBase, dextents<int32_t, 2>(64, 32), array<int32_t, 2>{1, int(ndim)});
        a2.store(C2);
    }
    auto CL = TC(y + (row0 + 32u * NF) * ndim + nBase, dextents<int32_t, 2>(64, HL), array<int32_t, 2>{1, int(ndim)});
    al.store(CL);
    if (gu != 0u) {
        threadgroup_barrier(mem_flags::mem_device);
        gate_rows(y, gact, hout, row0, nBase, 32u * NF + HL, ndim, lid);
    }
}

#define WALK_ARGS kdh, ksc, kqu, xf, y, kdim, ndim, e, nBase, row0, lid, twb TBPASS, gact, hout, gu

kernel void rem_k(device const half* kdh [[buffer(0)]],
                  device const uint4* ksc [[buffer(1)]],
                  device const uint* kqu [[buffer(2)]],
                  device const half* xf [[buffer(3)]],
                  device float* y [[buffer(4)]],
                  constant uint& kdim [[buffer(5)]],
                  constant uint& ndim [[buffer(6)]],
                  device const uint* cnt [[buffer(7)]],
                  device const uint* basep [[buffer(8)]],
                  device const float* gact [[buffer(9)]],
                  device half* hout [[buffer(10)]],
                  constant uint& gu [[buffer(11)]],
                  uint3 lid3 [[thread_position_in_threadgroup]],
                  uint3 tgp [[threadgroup_position_in_grid]],
                  threadgroup char* shmem [[threadgroup(0)]]) {
    threadgroup half* twb = (threadgroup half*)shmem;
    const uint lid = lid3.x;
    const uint e = tgp.z;
    const uint erows = cnt[e];
    const uint rbase = basep[e];
    const uint m0 = erows / 128u * 128u;
    const uint lim = (erows + 31u) / 32u * 32u;
    const uint nBase = tgp.y * 64u;
#if TALL
    const uint mBase = tgp.x * 128u;
    if (mBase >= m0) {
        return;
    }
#elif WIDE || WSPLIT
    const uint mBase = m0;
    if (tgp.x != 0u || mBase >= lim) {
        return;
    }
#else
    const uint mBase = tgp.x * 32u + m0;
    if (mBase >= lim) {
        return;
    }
#endif
#if NOP
    return;
#endif
#if FMT == 1
#if TBL_TG
    threadgroup uint* tb = (threadgroup uint*)(shmem + TBL_AT);
    for (uint i = lid; i < 1024u; i += TG) {
        tb[i] = tbl[i];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
#else
    constant uint* tb = tbl;
#endif
#endif
#if TALL && TALLG
    for (uint mt = mBase; mt < m0; mt += TALLG * 128u) {
        const uint row0 = rbase + mt;
        walk<128>(WALK_ARGS);
    }
    return;
#endif
    const uint row0 = rbase + mBase;
#if TALL
    walk<128>(WALK_ARGS);
#elif WIDE
    const uint rem = erows - m0;
    const uint hp = lim - m0;
    if (rem <= 8u) {
        walk<8>(WALK_ARGS);
    } else if (rem <= 16u) {
        walk<16>(WALK_ARGS);
    } else if (hp == 32u) {
        walk<32>(WALK_ARGS);
    } else if (hp == 64u) {
        walk<64>(WALK_ARGS);
    } else if (hp == 96u) {
        walk<96>(WALK_ARGS);
    } else {
        walk<128>(WALK_ARGS);
    }
#elif WSPLIT
    const uint rem = erows - m0;
    const uint nf = (rem - 1u) / 32u;
    const uint last = rem - nf * 32u;
    if (nf == 0u) {
        if (last <= 8u) {
            walk_split<0, 8>(WALK_ARGS);
        } else if (last <= 16u) {
            walk_split<0, 16>(WALK_ARGS);
        } else {
            walk_split<0, 32>(WALK_ARGS);
        }
    } else if (nf == 1u) {
        if (last <= 8u) {
            walk_split<1, 8>(WALK_ARGS);
        } else if (last <= 16u) {
            walk_split<1, 16>(WALK_ARGS);
        } else {
            walk_split<1, 32>(WALK_ARGS);
        }
    } else if (nf == 2u) {
        if (last <= 8u) {
            walk_split<2, 8>(WALK_ARGS);
        } else if (last <= 16u) {
            walk_split<2, 16>(WALK_ARGS);
        } else {
            walk_split<2, 32>(WALK_ARGS);
        }
    } else {
        if (last <= 8u) {
            walk_split<3, 8>(WALK_ARGS);
        } else if (last <= 16u) {
            walk_split<3, 16>(WALK_ARGS);
        } else {
            walk_split<3, 32>(WALK_ARGS);
        }
    }
#else
    const uint live = min(erows - mBase, 32u);
    if (live <= 8u) {
        walk<8>(WALK_ARGS);
    } else if (live <= 16u) {
        walk<16>(WALK_ARGS);
    } else {
        walk<32>(WALK_ARGS);
    }
#endif
}

#if FMT == 1
//! gate and up over one tile's rows: both planes staged a chunk, both ops on the same X rows, the gate tile stored
//! into gact, the up tile into y, then the gated store
template <int H>
inline void walk_fused(device const half* kdh, device const uint4* ksc, device const uint* kqu,
                       device const half* kdh2, device const uint4* ksc2, device const uint* kqu2,
                       device const half* xf, device float* y, device float* gy,
                       uint kdim, uint ndim, uint e, uint nBase, uint row0, uint lid, threadgroup half* twb, threadgroup half* twb2 TBARG,
                       device half* hout, uint gu) {
    OpH<H> op;
    auto ag = op.template get_destination_cooperative_tensor<TA, TT, float>();
    auto au = op.template get_destination_cooperative_tensor<TA, TT, float>();
    uint nkb = kdim / 32u;
    uint nsb = kdim / 256u;
    for (uint kb = 0u; kb < nkb; kb += 2u) {
        stage_chunk(kdh, ksc, kqu, lid, kb, e * ndim + nBase, nsb, kdim, twb TBPASS);
        stage_chunk(kdh2, ksc2, kqu2, lid, kb, e * ndim + nBase, nsb, kdim, twb2 TBPASS);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        auto A = TA((device half*)(xf + row0 * kdim + kb * 32u), dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(kdim)});
        auto B1 = TT(twb, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
        auto B2 = TT(twb2, dextents<int32_t, 2>(64, 64), array<int32_t, 2>{1, 72});
        op.run(A, B1, ag);
        op.run(A, B2, au);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    auto CG = TC(gy + row0 * ndim + nBase, dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(ndim)});
    auto CU = TC(y + row0 * ndim + nBase, dextents<int32_t, 2>(64, H), array<int32_t, 2>{1, int(ndim)});
    ag.store(CG);
    au.store(CU);
    if (gu != 0u) {
        threadgroup_barrier(mem_flags::mem_device);
        gate_rows(y, gy, hout, row0, nBase, H, ndim, lid);
    }
}

#define FUSED_ARGS kdh, ksc, kqu, kdh2, ksc2, kqu2, xf, y, gy, kdim, ndim, e, nBase, row0, lid, twb, twb2 TBPASS, hout, gu

kernel void rem_fused(device const half* kdh [[buffer(0)]],
                      device const uint4* ksc [[buffer(1)]],
                      device const uint* kqu [[buffer(2)]],
                      device const half* xf [[buffer(3)]],
                      device float* y [[buffer(4)]],
                      constant uint& kdim [[buffer(5)]],
                      constant uint& ndim [[buffer(6)]],
                      device const uint* cnt [[buffer(7)]],
                      device const uint* basep [[buffer(8)]],
                      device float* gy [[buffer(9)]],
                      device half* hout [[buffer(10)]],
                      constant uint& gu [[buffer(11)]],
                      device const half* kdh2 [[buffer(12)]],
                      device const uint4* ksc2 [[buffer(13)]],
                      device const uint* kqu2 [[buffer(14)]],
                      uint3 lid3 [[thread_position_in_threadgroup]],
                      uint3 tgp [[threadgroup_position_in_grid]],
                      threadgroup char* shmem [[threadgroup(0)]]) {
    threadgroup half* twb = (threadgroup half*)shmem;
    threadgroup half* twb2 = (threadgroup half*)(shmem + 12288);
    const uint lid = lid3.x;
    const uint e = tgp.z;
    const uint erows = cnt[e];
    const uint rbase = basep[e];
    const uint m0 = erows / 128u * 128u;
    const uint lim = (erows + 31u) / 32u * 32u;
    const uint nBase = tgp.y * 64u;
#if WIDE
    const uint mBase = m0;
    if (tgp.x != 0u || mBase >= lim) {
        return;
    }
#else
    const uint mBase = tgp.x * 32u + m0;
    if (mBase >= lim) {
        return;
    }
#endif
#if TBL_TG
    threadgroup uint* tb = (threadgroup uint*)(shmem + 24576);
    for (uint i = lid; i < 1024u; i += TG) {
        tb[i] = tbl[i];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
#else
    constant uint* tb = tbl;
#endif
    const uint row0 = rbase + mBase;
#if WIDE
    const uint rem = erows - m0;
    const uint hp = lim - m0;
    if (rem <= 8u) {
        walk_fused<8>(FUSED_ARGS);
    } else if (rem <= 16u) {
        walk_fused<16>(FUSED_ARGS);
    } else if (hp == 32u) {
        walk_fused<32>(FUSED_ARGS);
    } else if (hp == 64u) {
        walk_fused<64>(FUSED_ARGS);
    } else if (hp == 96u) {
        walk_fused<96>(FUSED_ARGS);
    } else {
        walk_fused<128>(FUSED_ARGS);
    }
#else
    const uint live = min(erows - mBase, 32u);
    if (live <= 8u) {
        walk_fused<8>(FUSED_ARGS);
    } else if (live <= 16u) {
        walk_fused<16>(FUSED_ARGS);
    } else {
        walk_fused<32>(FUSED_ARGS);
    }
#endif
}
#endif
