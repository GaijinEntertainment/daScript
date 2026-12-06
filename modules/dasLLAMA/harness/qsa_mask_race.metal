// qsa_mask_race.metal - the lab side of harness/qsa_mask_race.das.
//
// Under LAB_FLASH this file is spliced into the engine's own one-pass flash source (`metal_attn_flash_msl`, after its
// AttnArgs struct): the helpers a masked flash calls. The harness patches the flash at named sites and nothing else
// (`flash_src`): the kernel's signature (three more bindings), the mask caches ahead of the key loop, the key test of the
// score loop (a pick bit or a bias), and, for the skip form, the step's start (steps no row of the tile picked are passed).
// Without LAB_FLASH it is the bias plane's build (the discrete homes' `QsaBiasT` contract: 0 where a key attends,
// -1e30 where its block is one the row sees whole and the row's mask drops).
// A block is four cells here (Flash-Next's ratio): the helpers shift by 2 where the engine would read `ratio`.

#include <metal_stdlib>
using namespace metal;

#ifdef LAB_FLASH

struct LabMask {
    uint mw;      // a row's mask words (cap / 32)
    uint kvlen;   // the bias plane's keys a row
    uint ratio;   // the cells a block (4)
    uint qoff;    // the dispatch's first row's position: row t of the mask and of the bias plane is position qoff + t
};

// Which of the lane's four keys `k0 .. k0 + 3` the row at position `lim` keeps, a bit a key: a block the row sees whole
// by its mask bit, the unfinished block always (the causal test bounds it). The row's mask word is cached across the
// eight steps a word covers (`cw`, `cwi`); a lane's four keys span two blocks only on the tile's last, unaligned step.
inline uint lab_lane_keep(device const uint* qmask, constant LabMask& lm, uint lim, uint k0, thread uint& cw, thread uint& cwi) {
    uint row = lim - lm.qoff;
    uint seen = (lim + 1u) >> 2u;
    uint ba = k0 >> 2u;
    uint bb = (k0 + 3u) >> 2u;
    uint wi = ba >> 5u;
    if (wi != cwi) {
        cwi = wi;
        cw = qmask[row * lm.mw + wi];
    }
    bool ka = ba >= seen || ((cw >> (ba & 31u)) & 1u) != 0u;
    bool kb = ka;
    if (bb != ba) {
        kb = bb >= seen || ((qmask[row * lm.mw + (bb >> 5u)] >> (bb & 31u)) & 1u) != 0u;
    }
    uint lo = (1u << ((bb << 2u) - k0)) - 1u;   // the keys in block ba when the lane straddles two
    return bb != ba ? ((ka ? lo : 0u) | (kb ? (15u & ~lo) : 0u)) : (ka ? 15u : 0u);
}

// the bias the row at position `lim` adds to key `key`'s score
inline float lab_bias(device const float* qbias, constant LabMask& lm, uint lim, uint key) {
    return qbias[(lim - lm.qoff) * lm.kvlen + key];
}

// The first step from `nb` on that the 32-row tile at `tile0` reads: a whole step (it ends at or before the tile's last
// key `tgl`) below every row's unfinished block whose four blocks no row's mask keeps is passed. A simdgroup's 32 lanes are
// the tile's 32 rows, OR-ed a mask word at a time (`tw`, word `twi`: eight steps), so every simdgroup of the threadgroup
// reaches the same step - the skip is uniform and the step's barriers stay paired.
inline uint lab_next(device const uint* qmask, constant LabMask& lm, uint tile0, uint qrows, uint nb, uint tgl, uint lane,
        thread uint& tw, thread uint& twi) {
    uint below = ((lm.qoff + tile0 + 1u) >> 2u) << 2u;   // the tile's first row's seen cells: no row's unfinished block starts under it
    uint r = min(tile0 + lane, qrows - 1u);
    while (nb + 16u <= below && nb + 15u <= tgl) {
        uint wi = nb >> 7u;
        if (wi != twi) {
            twi = wi;
            tw = simd_or(qmask[r * lm.mw + wi]);
        }
        if (((tw >> ((nb >> 2u) & 31u)) & 15u) != 0u) {
            break;
        }
        nb += 16u;
    }
    return nb;
}

#else

struct LabBias {
    uint rows;    // the chunk's rows
    uint kvlen;   // the plane's keys a row
    uint ratio;
    uint pos0;    // the chunk's first row's position
    uint mw;      // a mask row's words
    uint mrow0;   // the chunk's first row in the mask plane
};

kernel void lab_bias_build(device const uint* mask [[buffer(0)]],
        device float* bias [[buffer(1)]],
        constant LabBias& lb [[buffer(2)]],
        uint e [[thread_position_in_grid]]) {
    uint row = e / lb.kvlen;
    if (row < lb.rows) {
        uint blk = (e - row * lb.kvlen) / lb.ratio;
        uint seen = (lb.pos0 + row + 1u) / lb.ratio;
        bool kept = ((mask[(lb.mrow0 + row) * lb.mw + (blk >> 5u)] >> (blk & 31u)) & 1u) != 0u;
        bias[e] = blk < seen && !kept ? -1.0e30f : 0.0f;
    }
}

#endif
