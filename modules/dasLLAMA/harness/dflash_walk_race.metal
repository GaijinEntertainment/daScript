#include <metal_stdlib>
using namespace metal;

// The raced forms of the DFlash2 selector's walk over Q8_0 codebooks (dflash_walk_race.das). The engine's walk
// (GkDflashWalk) steps the positions in series in one threadgroup: a position's scores need the pick before it. Here a
// position's scores are landed for EVERY predecessor the position can have - the anchor at position 0, the position
// before's candidates past it - so the positions run side by side, and a pick kernel walks the landed tables.
//   walk_lat: a threadgroup a position; its lanes stage the predecessors' rows times the selector row and the candidates'
//     rows in a device scratch, then a lane a (predecessor, candidate) pair sums its products in element order.
//   walk_split: a threadgroup a (position, predecessor), the engine's position body: the predecessor's row, the staged
//     products, a lane a candidate summing them.
//   walk_pick: the walk over the tables - each position's first best candidate under the pick before it, its confidence.
//   walk_chase: the walk over what the score kernels land past the tables - every (position, predecessor)'s first best
//     candidate and its confidence, a lane a predecessor - so the walk is seven loads in a row.
// A score is the engine's: the candidate's logit, then the products (a h) b added in element order, each product rounded
// before its add (the kernels compile with fast math off, which keeps a multiply and its add apart).

struct WalkArgs {
    uint rank;
    uint k;
    uint nd;
    uint pfmt;
    uint nfmt;
    uint pq0;
    uint nq0;
    float temp;
    uint tbase;
    uint rbase;
    uint cbase;
};

#define NONE 4294967295u

static inline float cb_q8(device const char* q, device const half* qh, uint rank, uint q0, uint row, uint i) {
    uint base = q0 + row * (rank / 32u) * 34u + (i / 32u) * 34u;
    uint b = uint(int(q[base + 2u + (i % 32u)])) & 255u;
    return float(int(b) - ((b >= 128u) ? 256 : 0)) * float(qh[base >> 1u]);
}

// position r's predecessor p: the anchor at position 0 (one predecessor), the position before's candidate p past it
static inline uint pred_of(device const uint* tok, device const uint* cid, constant WalkArgs& ka, uint r, uint p) {
    if (r == 0u) {
        return p == 0u ? tok[ka.tbase] : NONE;
    }
    return cid[(ka.rbase + r - 1u) * ka.k + p];
}

kernel void walk_lat(device const uint* tok [[buffer(0)]],
        device const float* hsel [[buffer(1)]],
        device const uint* cid [[buffer(2)]],
        device const float* cval [[buffer(3)]],
        device const char* pq [[buffer(4)]],
        device const half* pqh [[buffer(5)]],
        device const char* nq [[buffer(6)]],
        device const half* nqh [[buffer(7)]],
        device float* sc [[buffer(8)]],
        device float* S [[buffer(9)]],
        constant WalkArgs& ka [[buffer(10)]],
        device uint* bst [[buffer(11)]],
        device float* cnf [[buffer(12)]],
        uint3 lid3 [[thread_position_in_threadgroup]],
        uint3 wg [[threadgroup_position_in_grid]]) {
    threadgroup float st[1024];
    uint lid = lid3.x;
    uint r = wg.x;
    uint kr = ka.k * ka.rank;
    uint base = (ka.rbase + r) * 2u * kr;
    for (uint x = lid; x < kr; x += 256u) {
        uint j = x / ka.rank;
        uint e = x % ka.rank;
        uint pred = pred_of(tok, cid, ka, r, j);
        if (pred != NONE) {
            sc[base + x] = cb_q8(pq, pqh, ka.rank, ka.pq0, pred, e) * hsel[(ka.rbase + r) * ka.rank + e];
        }
        uint cand = cid[(ka.rbase + r) * ka.k + j];
        if (cand != NONE) {
            sc[base + kr + x] = cb_q8(nq, nqh, ka.rank, ka.nq0, cand, e);
        }
    }
    threadgroup_barrier(mem_flags::mem_device);
    for (uint pair = lid; pair < ka.k * ka.k; pair += 256u) {
        uint p = pair / ka.k;
        uint j = pair % ka.k;
        float s = -3.4e+38f;
        if (pred_of(tok, cid, ka, r, p) != NONE && cid[(ka.rbase + r) * ka.k + j] != NONE) {
            s = cval[(ka.rbase + r) * ka.k + j];
            for (uint e = 0u; e < ka.rank; ++e) {
                float pr = sc[base + p * ka.rank + e] * sc[base + kr + j * ka.rank + e];
                s = s + pr;
            }
        }
        S[((ka.rbase + r) * ka.k + p) * ka.k + j] = s;
        st[pair] = s;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint p = lid; p < ka.k; p += 256u) {
        uint row = (ka.rbase + r) * ka.k;
        uint best = 0u;
        float bests = -3e+38f;
        for (uint j = 0u; j < ka.k; ++j) {
            if (cid[row + j] != NONE && st[p * ka.k + j] > bests) {
                bests = st[p * ka.k + j];
                best = j;
            }
        }
        float z = 0.0f;
        for (uint jc = 0u; jc < ka.k; ++jc) {
            if (cid[row + jc] != NONE) {
                z += exp(max(st[p * ka.k + jc] - st[p * ka.k + best], -80.0f));
            }
        }
        bst[row + p] = best;
        cnf[row + p] = (z > 0.0f) ? (1.0f / z) : 0.0f;
    }
}

kernel void walk_split(device const uint* tok [[buffer(0)]],
        device const float* hsel [[buffer(1)]],
        device const uint* cid [[buffer(2)]],
        device const float* cval [[buffer(3)]],
        device const char* pq [[buffer(4)]],
        device const half* pqh [[buffer(5)]],
        device const char* nq [[buffer(6)]],
        device const half* nqh [[buffer(7)]],
        device float* sc [[buffer(8)]],
        device float* S [[buffer(9)]],
        constant WalkArgs& ka [[buffer(10)]],
        device uint* bst [[buffer(11)]],
        device float* cnf [[buffer(12)]],
        uint3 lid3 [[thread_position_in_threadgroup]],
        uint3 wg [[threadgroup_position_in_grid]]) {
    threadgroup float arow[1024];
    threadgroup float prod[4096];
    threadgroup float scs[32];
    uint lid = lid3.x;
    uint p = wg.x;
    uint r = wg.y;
    uint pred = pred_of(tok, cid, ka, r, p);
    uint out = ((ka.rbase + r) * ka.k + p) * ka.k;
    if (pred == NONE) {
        if (lid < ka.k) {
            S[out + lid] = -3.4e+38f;
        }
        if (lid == 0u) {
            bst[(ka.rbase + r) * ka.k + p] = 0u;
            cnf[(ka.rbase + r) * ka.k + p] = 0.0f;
        }
        return;
    }
    for (uint i = lid; i < ka.rank; i += 256u) {
        arow[i] = cb_q8(pq, pqh, ka.rank, ka.pq0, pred, i);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint x = lid; x < ka.k * ka.rank; x += 256u) {
        uint j = x / ka.rank;
        uint e = x % ka.rank;
        uint cand = cid[(ka.rbase + r) * ka.k + j];
        if (cand != NONE) {
            float ah = arow[e] * hsel[(ka.rbase + r) * ka.rank + e];
            prod[x] = ah * cb_q8(nq, nqh, ka.rank, ka.nq0, cand, e);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (lid < ka.k) {
        float s = -3.4e+38f;
        if (cid[(ka.rbase + r) * ka.k + lid] != NONE) {
            s = cval[(ka.rbase + r) * ka.k + lid];
            for (uint e = 0u; e < ka.rank; ++e) {
                s = s + prod[lid * ka.rank + e];
            }
        }
        S[out + lid] = s;
        scs[lid] = s;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (lid == 0u) {
        uint row = (ka.rbase + r) * ka.k;
        uint best = 0u;
        float bests = -3e+38f;
        for (uint j = 0u; j < ka.k; ++j) {
            if (cid[row + j] != NONE && scs[j] > bests) {
                bests = scs[j];
                best = j;
            }
        }
        float z = 0.0f;
        for (uint jc = 0u; jc < ka.k; ++jc) {
            if (cid[row + jc] != NONE) {
                z += exp(max(scs[jc] - scs[best], -80.0f));
            }
        }
        bst[row + p] = best;
        cnf[row + p] = (z > 0.0f) ? (1.0f / z) : 0.0f;
    }
}

kernel void walk_pick(device const uint* tok [[buffer(0)]],
        device const uint* cid [[buffer(1)]],
        device const float* S [[buffer(2)]],
        device uint* ids [[buffer(3)]],
        constant WalkArgs& ka [[buffer(4)]],
        uint3 lid3 [[thread_position_in_threadgroup]]) {
    if (lid3.x != 0u) {
        return;
    }
    uint at = ka.rbase + ka.rbase / max(1u, ka.nd);
    ids[at] = tok[ka.tbase];
    uint p = 0u;
    for (uint r = 0u; r < ka.nd; ++r) {
        uint row = (ka.rbase + r) * ka.k;
        uint best = 0u;
        float bests = -3e+38f;
        for (uint j = 0u; j < ka.k; ++j) {
            if (cid[row + j] != NONE && S[(row + p) * ka.k + j] > bests) {
                bests = S[(row + p) * ka.k + j];
                best = j;
            }
        }
        float z = 0.0f;
        for (uint jc = 0u; jc < ka.k; ++jc) {
            if (cid[row + jc] != NONE) {
                z += exp(max(S[(row + p) * ka.k + jc] - S[(row + p) * ka.k + best], -80.0f));
            }
        }
        ids[ka.cbase + r] = as_type<uint>((z > 0.0f) ? (1.0f / z) : 0.0f);
        ids[at + r + 1u] = cid[row + best];
        p = best;
    }
}

kernel void walk_chase(device const uint* tok [[buffer(0)]],
        device const uint* cid [[buffer(1)]],
        device const uint* bst [[buffer(2)]],
        device const float* cnf [[buffer(3)]],
        device uint* ids [[buffer(4)]],
        constant WalkArgs& ka [[buffer(5)]],
        uint3 lid3 [[thread_position_in_threadgroup]]) {
    if (lid3.x != 0u) {
        return;
    }
    uint at = ka.rbase + ka.rbase / max(1u, ka.nd);
    ids[at] = tok[ka.tbase];
    uint p = 0u;
    for (uint r = 0u; r < ka.nd; ++r) {
        uint row = (ka.rbase + r) * ka.k;
        uint best = bst[row + p];
        ids[ka.cbase + r] = as_type<uint>(cnf[row + p]);
        ids[at + r + 1u] = cid[row + best];
        p = best;
    }
}
