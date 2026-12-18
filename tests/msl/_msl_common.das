options gen2
options indenting = 4
options loop_unroll_cost = 0    // this fixture pins emitted loop text; unrolling would rewrite it

// Shared fixture for the dasMetal MSL test suite (mirrors tests/spirv/_spirv_common.das): the
// [metal_kernel] fixture classes whose emitted text the shape, golden, and census tests read,
// plus the declared census — the gate-B contract the fixture union must equal in both directions.
// [marker(no_coverage)] keeps daslib/coverage from instrumenting the kernel bodies: they are
// compile-time MSL source, not runtime code, and injected coverage nodes are not lowerable.

module _msl_common shared public

require metal/msl_shader public
require math
require daslib/templates

class MulAB {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>

    [metal_kernel(name="mul_ab_msl"), marker(no_coverage)]
    def mul_ab {
        let i = gl_GlobalInvocationID.x
        c[i] = a[i] * b[i]
    }
}

// Phase-2 arithmetic: one class per scalar class so every opcode flavor is asserted per type
class UArith {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 b : array<uint>
    @ssbo @binding = 2 c : array<uint>
    @ssbo @binding = 3 d : array<uint>

    [metal_kernel(name="uarith_msl"), marker(no_coverage)]
    def uarith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i] | 1u
        c[i] = ((x + y) - (x * y)) + ((x / y) + (x % y))
        d[i] = ((x & y) | (x ^ y)) + ((~x) + ((x << 2u) >> 1u))
    }
}

// the 64-bit integer scalars: the widening and narrowing casts, the
// wrapping product, a literal past int64's range, the signed twin
class WideArith {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 m : array<uint64>
    @ssbo @binding = 2 c : array<uint>
    @ssbo @binding = 3 d : array<int64>

    [metal_kernel(name="widearith_msl"), marker(no_coverage)]
    def widearith {
        let i = gl_GlobalInvocationID.x
        var mixed = uint64(a[i]) * m[0] ^ uint64(a[i] + 1u) * m[1]
        mixed ^= (uint64(a[i] + 2u) * m[2]) >> 3ul
        mixed += 0xfedcba9876543210ul
        c[i] = uint(mixed % 20000003ul)
        let s = int64(int(a[i])) - 5000000000l
        d[i] = s < -4999999990l ? -s : s - 1l
    }
}

// ... and their other homes: a @uniform member, threadgroup memory,
// the most negative literal
class WideForms {
    @ssbo @binding = 0 d : array<int64>
    @uniform @binding = 1 k : uint64
    @workgroup w : int64[4]

    [metal_kernel(name="wideforms_msl"), marker(no_coverage)]
    def wideforms {
        let i = gl_GlobalInvocationID.x
        w[i & 3u] = int64(k >> 1ul)
        barrier()
        d[i] = w[i & 3u] == -9223372036854775807l - 1l ? 0l : w[i & 3u]
    }
}

class IArith {
    @ssbo @binding = 0 a : array<int>
    @ssbo @binding = 1 b : array<int>
    @ssbo @binding = 2 c : array<int>
    @ssbo @binding = 3 d : array<int>

    [metal_kernel(name="iarith_msl"), marker(no_coverage)]
    def iarith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i] | 1
        c[i] = (((x + y) - (x * y)) + ((x / y) + (x % y))) + (-x)
        d[i] = ((x & y) | (x ^ y)) + ((~x) + ((x << 2) >> 1))
    }
}

class FArith {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>

    [metal_kernel(name="farith_msl"), marker(no_coverage)]
    def farith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i] + 1.5
        c[i] = ((((x + y) - (x * y)) + (x / y)) + (x % y)) + (-x)
    }
}

// Phase-2 vector arithmetic: componentwise float4/int2 infix, vector<op>scalar broadcast, vector
// negate, and das's scalar-bool vector ==/!= (lowered via all()/any())
class VecArith {
    @ssbo @binding = 0 fa : array<float4>
    @ssbo @binding = 1 fb : array<float4>
    @ssbo @binding = 2 fc : array<float4>
    @ssbo @binding = 3 ia : array<int2>
    @ssbo @binding = 4 ib : array<int2>
    @ssbo @binding = 5 flags : array<int>

    [metal_kernel(name="vecarith_msl"), marker(no_coverage)]
    def vecarith {
        let i = gl_GlobalInvocationID.x
        let u = fa[i]
        let v = fb[i] * 0.5
        fc[i] = (((u + v) - (u * v)) + (u / v)) + ((u * 2.0) + (-u))
        let p = ia[i]
        let q = ib[i]
        flags[i] = (p == q) ? 1 : ((((p + q) - (p * q)) != q) ? 2 : 3)
    }
}

// Phase-2 control flow: mutable + zero-init locals, compound assignment (arithmetic + bitwise),
// ++/--, every comparison flavor per scalar class, logical &&/||/!, if/elif/else, ternary
class Control {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 b : array<uint>
    @ssbo @binding = 2 p : array<int>
    @ssbo @binding = 3 q : array<int>
    @ssbo @binding = 4 f : array<float>
    @ssbo @binding = 5 g : array<float>
    @ssbo @binding = 6 out1 : array<uint>
    @ssbo @binding = 7 out2 : array<int>
    @ssbo @binding = 8 out3 : array<float>

    [metal_kernel(name="control_msl"), marker(no_coverage)]
    def control {   // nolint:STYLE037,STYLE038 — conformance fixture; flat one-statement-per-opcode enumeration is the design
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i]
        var acc = 0u
        var zed : uint
        var hot = false
        if (x > y && x != 0u) {
            acc += x
            hot = true
        } elif (x < y || y >= 8u) {
            acc -= x
        } else {
            acc *= 3u
        }
        if (x <= y) {
            acc /= 2u
            acc %= 101u
        }
        if (x == y) {
            acc |= 1u
            acc &= 255u
            acc ^= 129u
            acc <<= 1u
            acc >>= 1u
        }
        acc++
        ++acc
        acc--
        --acc
        let snap = acc++     // value-level postfix survives as postfix (statement-level arrives prefix)
        let dnap = acc--
        zed += (acc + snap) + dnap
        out1[i] = hot ? zed : (zed + 7u)
        // const-cond selects (the stamped @template_constant shape) fold to the taken side
        out1[i] += true ? zed : 12345u
        out1[i] += false ? 54321u : (zed + 1u)
        let m = p[i]
        let w = q[i]
        var iacc = 0
        if (m > w) {
            iacc += 9
        }
        if (m < w) {
            iacc += 2
        }
        if (m >= w) {
            iacc += 3
        }
        if (m <= w) {
            iacc += 4
        }
        if (m == w) {
            iacc += 5
        }
        if (m != w) {
            iacc += 6
        }
        out2[i] = (!(m > w)) ? iacc : (-iacc)
        let s = f[i]
        let z = g[i]
        var facc = 1.0
        if (s > z) {
            facc += 2.0
        }
        if (s < z) {
            facc += 4.0
        }
        if (s >= z) {
            facc *= 2.0
        }
        if (s <= z) {
            facc += 8.0
        }
        if (s == z) {
            facc += 16.0
        }
        if (s != z) {
            facc += 32.0
        }
        out3[i] = facc
    }
}

// Phase-2 loops + the non-exact-grid bounds guard: @uniform scalar, early return, while with
// break/continue, constant range-for, dynamic-end range-for (das evaluates range endpoints once —
// the emitter hoists the end into a loop-scoped local, proven here by mutating `s` in the body),
// and a urange loop over the uniform
class Loops {
    @ssbo @binding = 0 src : array<int>
    @ssbo @binding = 1 dst : array<int>
    @uniform @binding = 2 n : uint
    @ssbo @binding = 3 udst : array<uint>

    [metal_kernel(name="loops_msl"), marker(no_coverage)]
    def loops {
        let i = gl_GlobalInvocationID.x
        if (i >= n) {
            return
        }
        var s = 0
        var j = 0
        while (j < 100) {
            j++
            if (j == 3) {
                continue
            }
            if (j >= 7) {
                break
            }
            s += j
        }
        for (k in range(4)) {
            s += k * src[i]
        }
        for (_k in range(0, s)) {
            s++
        }
        dst[i] = s
        var usum = 0u
        for (ku in urange(n)) {
            usum += ku
        }
        udst[i] = usum
    }
}

// Phase-3 threadgroup memory + barriers: @workgroup members (fixed array + scalar) lower to
// threadgroup declarations at the top of the kernel body; barrier() and memoryBarrierShared()
// both lower to threadgroup_barrier(mem_flags::mem_threadgroup) — MSL has no execution-free
// threadgroup fence; and the five workgroup-grid builtins lower to attributed parameters
class Reduce {
    @ssbo @binding = 0 src : array<uint>
    @ssbo @binding = 1 dst : array<uint>
    @workgroup tile : uint[64]
    @workgroup total : uint

    [metal_kernel(name="reduce_msl"), marker(no_coverage)]
    def reduce {
        let gid = gl_GlobalInvocationID.x
        let lid = gl_LocalInvocationID.x
        tile[lid] = src[gid]
        barrier()
        var s = gl_WorkGroupSize.x / 2u
        while (s > 0u) {
            if (lid < s) {
                tile[lid] += tile[lid + s]
            }
            barrier()
            s /= 2u
        }
        if (gl_LocalInvocationIndex == 0u) {
            total = tile[0] + (gl_NumWorkGroups.x * 0u)
        }
        memoryBarrierShared()   // uniform control flow — a threadgroup_barrier under a lane test is MSL UB
        if (gl_LocalInvocationIndex == 0u) {
            dst[gl_WorkGroupID.x] = total
        }
    }
}

// Phase-3 simdgroup intrinsics: the four simdgroup builtins and all sixteen simd_* overloads
// (sum and the four shuffles, each for float/int/uint; max, float only)
class Simd {
    @ssbo @binding = 0 fa : array<float>
    @ssbo @binding = 1 ia : array<int>
    @ssbo @binding = 2 ua : array<uint>
    @ssbo @binding = 3 fo : array<float>
    @ssbo @binding = 4 io : array<int>
    @ssbo @binding = 5 uo : array<uint>
    @ssbo @binding = 6 meta : array<uint>

    [metal_kernel(name="simd_msl"), marker(no_coverage)]
    def simd_all {
        let i = gl_GlobalInvocationID.x
        let lane = gl_SubgroupInvocationID
        fo[i] = ((simd_sum(fa[i]) + simd_shuffle(fa[i], lane)) +
            (simd_shuffle_up(fa[i], 1u) + simd_shuffle_down(fa[i], 1u))) + simd_shuffle_xor(fa[i], 1u)
        io[i] = ((simd_sum(ia[i]) + simd_shuffle(ia[i], lane)) +
            (simd_shuffle_up(ia[i], 1u) + simd_shuffle_down(ia[i], 1u))) + simd_shuffle_xor(ia[i], 1u)
        uo[i] = ((simd_sum(ua[i]) + simd_shuffle(ua[i], lane)) +
            (simd_shuffle_up(ua[i], 1u) + simd_shuffle_down(ua[i], 1u))) + simd_shuffle_xor(ua[i], 1u)
        fo[i] = fo[i] + simd_max(fa[i])
        simdgroup_barrier()
        meta[i] = (lane + gl_SubgroupSize) + (gl_NumSubgroups + gl_SubgroupID)
    }
}

// Phase-4 fp16 arithmetic: closed half-vector/scalar-float16 operators, the f16 broadcast,
// half literals (h suffix), lattice zero-init, lane ctor, swizzle, and das's scalar-bool
// vector ==/!= on half vectors
class HalfArith {
    @ssbo @binding = 0 ha : array<half4>
    @ssbo @binding = 1 hb : array<half4>
    @ssbo @binding = 2 hc : array<half4>
    @ssbo @binding = 3 hs : array<float16>
    @ssbo @binding = 4 hd : array<half2>
    @ssbo @binding = 5 hflags : array<int>

    [metal_kernel(name="halfarith_msl"), marker(no_coverage)]
    def halfarith {
        let i = gl_GlobalInvocationID.x
        let a = ha[i]
        let b = hb[i] * 0.5h
        var acc : half4
        let s = hs[i]
        acc = ((a + b) - (a * b)) + ((a / b) + (-a))
        hc[i] = acc
        let t = (s * 2.0h) + 0.25h
        hd[i] = half2(t, s)
        hflags[i] = (a == b) ? 1 : ((a.wzyx != b) ? 2 : ((s < t) ? 3 : 4))
    }
}

// Phase-4 int-lattice storage + converts: widen to 32-bit, widen within the lattice, truncating
// and saturating narrows, scalar 8/16-bit converts — das's storage-only int families compute in
// 32-bit and narrow back, exactly MSL's own conversion-ctor semantics
class LatticeConvert {
    @ssbo @binding = 0 bi : array<byte4>
    @ssbo @binding = 1 io : array<int4>
    @ssbo @binding = 2 bo : array<byte4>
    @ssbo @binding = 3 bs : array<byte4>
    @ssbo @binding = 4 st : array<short4>
    @ssbo @binding = 5 ui : array<ubyte2>
    @ssbo @binding = 6 uso : array<ushort2>
    @ssbo @binding = 7 uo : array<uint2>
    @ssbo @binding = 8 usat : array<ushort2>
    @ssbo @binding = 9 hi : array<half2>
    @ssbo @binding = 10 fo : array<float2>
    @ssbo @binding = 11 ho : array<half2>
    @ssbo @binding = 12 so : array<int>

    [metal_kernel(name="latconv_msl"), marker(no_coverage)]
    def latconv {
        let i = gl_GlobalInvocationID.x
        let w = int4(bi[i])
        io[i] = (w * w) + w
        bo[i] = byte4((w * 3) - int4(100))
        bs[i] = byte4_sat((w * 40) + w)
        st[i] = short4(bi[i])
        let uw = uint2(ui[i])
        uso[i] = ushort2(ui[i])
        uo[i] = ((uw * 3u) + uw) + uint2(7u, 9u)
        usat[i] = ushort2_sat(uw * 1000u)
        let f = float2(hi[i])
        fo[i] = f * 2.0
        ho[i] = half2(f + float2(0.25, 0.5))
        let sc = int16(w.x)
        so[i] = int(sc) + int(bi[i].s0)
    }
}

// Phase-4 packed 3-lane elements: das packs vectors tightly (float3 = 12B, half3 = 6B,
// byte3 = 3B) and unified memory makes the das array the buffer, so 3-lane buffer/uniform
// elements lower to MSL packed_T3 — loads wrap back into the plain type, stores assign whole
// elements
class PackedVec3 {
    @ssbo @binding = 0 pf : array<float3>
    @ssbo @binding = 1 pfo : array<float3>
    @ssbo @binding = 2 ph : array<half3>
    @ssbo @binding = 3 pho : array<half3>
    @ssbo @binding = 4 pb : array<byte3>
    @ssbo @binding = 5 pio : array<int3>
    @uniform @binding = 6 scale : float16
    @uniform @binding = 7 off : float3

    [metal_kernel(name="packed3_msl"), marker(no_coverage)]
    def packed3 {
        let i = gl_GlobalInvocationID.x
        let v = pf[i]
        pfo[i] = (v * 2.0) + off
        let h = ph[i]
        pho[i] = (h + h) * half3(scale)
        pio[i] = int3(pb[i]) * 3
    }
}

// Phase-5 simdgroup_matrix: the reference-body 8x8 tile family — zero-init + filled locals,
// device loads at runtime offset/stride, multiply and multiply-accumulate at f32 and f16,
// stores back out
class SgMatTile {
    @ssbo @binding = 0 fa : array<float>
    @ssbo @binding = 1 fb : array<float>
    @ssbo @binding = 2 fc : array<float>
    @ssbo @binding = 3 fd : array<float>
    @ssbo @binding = 4 ha : array<float16>
    @ssbo @binding = 5 hb : array<float16>
    @ssbo @binding = 6 hc : array<float16>
    @uniform @binding = 7 base : uint

    [metal_kernel(name="sgmat_msl"), marker(no_coverage)]
    def sgmat_tile {
        var ma, mb : simdgroup_float8x8
        simdgroup_load(ma, fa, base, 8u)
        simdgroup_load(mb, fb, base, 8u)
        var mm = make_filled_simdgroup_float8x8(0.0)
        simdgroup_multiply(mm, ma, mb)
        simdgroup_store(mm, fc, base, 8u)
        var acc = make_filled_simdgroup_float8x8(1.0)
        simdgroup_multiply_accumulate(acc, ma, mb, acc)
        simdgroup_store(acc, fd, base, 8u)
        var hx, hy : simdgroup_half8x8
        simdgroup_load(hx, ha, 0u, 8u)
        simdgroup_load(hy, hb, 0u, 8u)
        var hm = make_filled_simdgroup_half8x8(0.5h)
        simdgroup_multiply(hm, hx, hy)
        var hacc : simdgroup_half8x8
        simdgroup_multiply_accumulate(hacc, hx, hy, hm)
        simdgroup_store(hacc, hc, 0u, 8u)
    }
}

// Phase-5 tiled-GEMM shape: one C tile per threadgroup — cooperative threadgroup staging of f16
// tiles + barrier + the MIXED mac (f32 accumulators, f16 operands, the offload kernel's combo)
// walking K in 8-steps; M = N = 8, K = kdim
class SgMatTiled {
    @ssbo @binding = 0 xa : array<float16>
    @ssbo @binding = 1 wb : array<float16>
    @ssbo @binding = 2 yo : array<float>
    @uniform @binding = 3 kdim : uint
    @workgroup ta : float16[64]
    @workgroup tb : float16[64]

    [metal_kernel(name="sgmat_tiled_msl"), marker(no_coverage)]
    def sgmat_tiled {
        let lid = gl_LocalInvocationID.x
        var acc : simdgroup_float8x8
        var kk = 0u
        while (kk < kdim) {
            ta[lid] = xa[(lid / 8u) * kdim + (kk + (lid % 8u))]
            ta[lid + 32u] = xa[((lid + 32u) / 8u) * kdim + (kk + ((lid + 32u) % 8u))]
            tb[lid] = wb[(kk * 8u) + lid]
            tb[lid + 32u] = wb[(kk * 8u) + (lid + 32u)]
            barrier()
            var ma, mb : simdgroup_half8x8
            simdgroup_load(ma, ta, 0u, 8u)
            simdgroup_load(mb, tb, 0u, 8u)
            simdgroup_multiply_accumulate(acc, ma, mb, acc)
            barrier()
            kk += 8u
        }
        simdgroup_store(acc, yo, 0u, 8u)
    }
}

// Phase-7 rolled-GEMM shape: simdgroup-matrix ARRAYS + [unroll_full] loops + a fixed-array
// staging local — the register-pressure-safe form (loops stay rolled through the Metal
// frontend; the GPU backend unrolls with budget awareness). C(16x8) = A(16xK) x B(Kx8),
// f32 accumulators over f16 operands, one simdgroup (32 threads).
class SgMatRolled {
    @ssbo @binding = 0 xa : array<float16>
    @ssbo @binding = 1 wb : array<float16>
    @ssbo @binding = 2 yo : array<float>
    @uniform @binding = 3 kdim : uint
    @workgroup ta : float16[128]        // A slab: 2 row-tiles of 8x8
    @workgroup tb : float16[64]         // B slab: one 8x8 tile

    [metal_kernel(name="sgmat_rolled_msl"), marker(no_coverage)]
    def sgmat_rolled {
        let lid = gl_LocalInvocationID.x
        var mc : simdgroup_float8x8[2]
        var ma : simdgroup_half8x8[2]
        var va : float16[4]
        var kk = 0u
        while (kk < kdim) {
            // this thread's 4 A elements are contiguous in xa — read through a das device pointer
            let flat0 = lid * 4u
            let xcur = unsafe(addr(xa[((flat0 / 64u) * 8u + (flat0 % 64u) / 8u) * kdim + kk + (flat0 % 8u)]))
            for [unroll_full] (i in range(4)) {
                va[i] = unsafe(xcur[i])
            }
            for [unroll_full] (i in range(4)) {
                ta[lid * 4u + uint(i)] = va[i]
            }
            tb[lid] = wb[(kk + lid / 8u) * 8u + (lid % 8u)]
            tb[lid + 32u] = wb[(kk + (lid + 32u) / 8u) * 8u + ((lid + 32u) % 8u)]
            barrier()
            var mbb : simdgroup_half8x8
            simdgroup_load(mbb, tb, 0u, 8u)
            var acur = unsafe(addr(ta[0]))
            for [unroll_full] (i in range(2)) {
                simdgroup_load(ma[i], acur, 0u, 8u)
                simdgroup_multiply_accumulate(mc[i], ma[i], mbb, mc[i])
                acur = unsafe(acur + 64)
            }
            barrier()
            kk += 8u
        }
        for [unroll_full] (i in range(2)) {
            simdgroup_store(mc[i], yo, uint(i) * 64u, 8u)
        }
    }
}

// Phase-5 threadgroup simdgroup_store: a tile writes back into an @workgroup slab (the staged
// GEMM epilogue, where the result is re-read by the whole threadgroup) — both matrix classes.
class SgMatStoreTg {
    @ssbo @binding = 0 xa : array<float16>
    @ssbo @binding = 1 yo : array<float>
    @ssbo @binding = 2 yoh : array<float16>
    @workgroup th : float16[64]         // half tile landing slab
    @workgroup tf : float[64]           // f32 tile landing slab

    [metal_kernel(name="sgmat_store_tg_msl"), marker(no_coverage)]
    def sgmat_store_tg {
        var mh : simdgroup_half8x8
        simdgroup_load(mh, xa, 0u, 8u)
        simdgroup_store(mh, th, 0u, 8u)
        let mf = make_filled_simdgroup_float8x8(1.0)
        simdgroup_store(mf, tf, 0u, 8u)
        barrier()
        let lid = gl_LocalInvocationID.x
        yoh[lid] = th[lid]
        yo[lid] = tf[lid]
    }
}

// Phase-6 math builtins: the value-call whitelist with 1:1 MSL spellings — float scalar +
// vector classes throughout (abs also signed int; min/max any numeric class)
class MathCalls {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>
    @ssbo @binding = 3 va : array<float4>
    @ssbo @binding = 4 vb : array<float4>
    @ssbo @binding = 5 vc : array<float4>
    @ssbo @binding = 6 ia : array<int>
    @ssbo @binding = 7 ib : array<int>
    @ssbo @binding = 8 ic : array<int>
    @ssbo @binding = 9 ua : array<uint>
    @ssbo @binding = 10 ub : array<uint>
    @ssbo @binding = 11 uc : array<uint>
    @ssbo @binding = 12 qa : array<int8>
    @ssbo @binding = 13 qc : array<int8>

    [metal_kernel(name="mathcalls_msl"), marker(no_coverage)]
    def mathcalls {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i]
        c[i] = (((exp(min(x, 4.0)) + sqrt(abs(x))) + (rsqrt(abs(y) + 1.0) + tanh(x))) +
            ((sin(x) + cos(y)) + (saturate(x) + max(x, y))))
        c[i] += float(qa[i])
        c[i] += log(abs(x) + 1.0)
        let u = va[i]
        let v = vb[i]
        vc[i] = (((exp(min(u, float4(4.0))) + sqrt(abs(u))) + (rsqrt(abs(v) + float4(1.0)) + tanh(u))) +
            ((sin(u) + cos(v)) + (saturate(u) + max(u, v))))
        vc[i] = vc[i] + round(v)
        ic[i] = min(abs(ia[i]), ib[i]) + max(ia[i], ib[i])
        uc[i] = min(ua[i], ub[i]) + max(ua[i], ub[i])
        qc[i] = int8(round(b[i] * 12.5))
        c[i] += (floor(x) + ceil(y)) + (atan(x) + atan2(y, x)) + (pow(abs(x) + 1.0, y) + fmod(x, 3.0))
        c[i] += clamp(x, -1.0, 1.0) + mad(x, y, 0.5)
        vc[i] = vc[i] + (floor(u) + ceil(v)) + clamp(u, float4(-1.0), float4(1.0)) + mad(u, v, float4(0.5))
        ic[i] += clamp(ia[i], -8, 8)
    }
}

// shader_lingua_franca's packed-word views: a word's two halves
// widened to floats, an integer's bytes as its lanes on each of the
// four overloads
class UnpackWords {
    @ssbo @binding = 0 w : array<uint>
    @ssbo @binding = 1 o : array<float>
    @ssbo @binding = 2 oi : array<int>

    [metal_kernel(name="unpackwords_msl"), marker(no_coverage)]
    def unpackwords {
        let i = gl_GlobalInvocationID.x
        let h = unpackHalf2x16(w[i])
        o[i] = h.x + h.y
        let b = int4(unpack8(int(w[i])))
        let ub = uint4(unpack8(w[i]))
        let sb = int2(unpack8(int16(w[i])))
        let usb = uint2(unpack8(uint16(w[i])))
        oi[i] = ((b.x + b.y) + (b.z + b.w) + int((ub.x + ub.y) + (ub.z + ub.w)) + (sb.x + sb.y)
            + int(usb.x + usb.y))
    }
}

// ===== Phase 0: user-function lowering (free functions lower 1:1 as MSL functions) =====

let UFX_SKY_FLOOR = 0.5   //! a module `let` the kernel reads, folded to its constant

def private ufx_sky(d : float) : float => 0.5 * d + UFX_SKY_FLOOR

def private ufx_shade(d : float; bounce : int) : float {
    var acc = ufx_sky(d)     // nested user call
    for (_i in range(bounce)) {
        acc *= 0.5
    }
    return acc
}

def private ufx_lane : uint => gl_GlobalInvocationID.x   // hidden-builtin threading

def private ufx_splat(var yo : array<float>; i : uint; v : float) {   // write-through param
    yo[i] = v
}

def private ufx_twice(src : array<auto(TT)>; i : uint) : TT {   // generic: 2 MSL instances
    return src[i] + src[i]
}

def private ufx_sum_tg(part : float[32]; n : uint) : float {   // threadgroup-pointer param
    var s = 0.0
    var k = 0u
    while (k < n) {
        s += part[k]
        k++
    }
    return s
}

// a WRITABLE threadgroup slab param that also rendezvouses inside the helper — the shape a
// staged kernel (dasLLAMA's attention softmax) hands its @workgroup scratch to
def private ufx_scale_tg(var part : float[32]; k : float; lid, n : uint) {
    var i = lid
    while (i < n) {
        part[i] *= k
        i += n
    }
    barrier()
}

def private ufx_accum(var acc : float&; v : float) {   // thread-ref param
    acc += v
}

// Pointer parameters. das `T?` names no address space, so the parameter declares it — unmarked
// is `device`, `@threadgroup` opts in — and every call site is checked against the provenance
// of the pointer it hands over. The pointee's const is the MSL const, exactly as for a buffer.
def private ufx_ptr_walk(var p : float const?; n : uint) : float {
    var s = 0.0
    var k = 0u
    while (k < n) {
        s += unsafe(p[0])
        p = unsafe(p + 1)   // the advancing-pointer shape the split-K attention kernels stream
        k++
    }
    return s
}

def private ufx_ptr_fwd(var p : float const?; n : uint) : float => ufx_ptr_walk(p, n)   // space propagates

def private ufx_ptr_store(var o : float?; i : uint; v : float) {
    unsafe(o[i]) = v
}

def private ufx_ptr_tg(@threadgroup p : float const?; n : uint) : float {
    var s = 0.0
    var k = 0u
    while (k < n) {
        s += unsafe(p[k])
        k++
    }
    return s
}

class UserFns {
    @ssbo @binding = 0 src : array<float>
    @ssbo @binding = 1 srch : array<float16>
    @ssbo @binding = 2 yo : array<float>
    @ssbo @binding = 3 yoh : array<float16>
    @ssbo @binding = 4 yp : array<float>
    @workgroup part : float[32]

    [metal_kernel(name="userfns_msl", max_threads=1024), marker(no_coverage)]
    def userfns {
        let i = ufx_lane()
        let lid = gl_LocalInvocationID.x
        part[lid] = ufx_twice(src, i)
        yoh[i] = ufx_twice(srch, i)
        barrier()
        ufx_scale_tg(part, 0.5, lid, gl_WorkGroupSize.x)   // writes the slab, barriers inside
        var acc = 0.0
        ufx_accum(acc, ufx_shade(src[i], 3))
        if (lid == 0u) {
            acc += ufx_sum_tg(part, gl_WorkGroupSize.x)
            acc += ufx_ptr_tg(unsafe(addr(part[0])), gl_WorkGroupSize.x)
        }
        var sp = unsafe(addr(src[0]))
        acc += ufx_ptr_walk(sp, 2u) + ufx_ptr_fwd(unsafe(sp + i), 2u)
        ufx_ptr_store(unsafe(addr(yp[0])), i, acc)
        ufx_splat(yo, i, acc)
    }
}

// Shape stays compile-time (dasLLAMA REVIEW "shape is compile-time"): the per-type overload does the indexing
// ITSELF, so the stride is a literal inside each instance and never crosses a call boundary as a
// value. The array argument is the codec discriminator, not data — hence the unused annotation.
[unused_argument(sel)]
def private ufx_pick(sel : array<int8>; xs : array<float>; blk : uint) : float => xs[blk * 34u]

[unused_argument(sel)]
def private ufx_pick(sel : array<uint8>; xs : array<float>; blk : uint) : float => xs[blk * 18u]

// The 64-bit address forms: a member stepped by a 64-bit and by
// a 32-bit count, a tile of each type stored at a 64-bit offset
class FarStep {
    @ssbo @binding = 0 fa : array<float>
    @ssbo @binding = 1 fw : array<uint64>
    @ssbo @binding = 2 fu : array<uint>
    @ssbo @binding = 3 fc : array<float>
    @ssbo @binding = 4 hc : array<float16>

    [metal_kernel(name="farstep_msl"), marker(no_coverage)]
    def farstep {
        let i = gl_GlobalInvocationID.x
        arena_step(fa, fw[i])
        arena_step(fc, fu[i])
        var mf = make_filled_simdgroup_float8x8(1.0)
        var mh = make_filled_simdgroup_half8x8(0.5h)
        simdgroup_store(mf, fc, fw[i], 8u)
        simdgroup_store(mh, hc, fw[i] + 64ul, 8u)
        fc[i] = fa[i]
    }
}

class UkStride {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 sa : array<int8>
    @ssbo @binding = 2 sb : array<uint8>
    @ssbo @binding = 3 ys : array<float>

    [metal_kernel(name="ukstride_msl"), marker(no_coverage)]
    def ukstride {
        let i = gl_GlobalInvocationID.x
        ys[i] = ufx_pick(sa, xs, i) + ufx_pick(sb, xs, i)
    }
}

struct TagA {
    unused : int
}

[template(fmt), unused_argument(fmt)]
def tf_scale(fmt : TagA; x : uint) : uint => x * 3u

//! a [template] instance called by its base name,
//! never its hashed one
class TmplCall {
    @ssbo @binding = 0 o : array<uint>

    [metal_kernel(name="tmpl_call_msl"), marker(no_coverage)]
    def tmpl_call {
        let i = gl_GlobalInvocationID.x
        o[i] = tf_scale(type<TagA>, i)
    }
}

// ===== hoisted constant tables =====
// A `let` fixed-array local with all-literal elements lowers to a program-scope `constant`
// array - the codebook/grid shape quant kernels stage from; reads index it by the local's name.

// a helper's own table already carries a generated-looking name: the rename below must probe past it
def private ctb_pick0(i : uint) : uint {
    let tbl_c0 = fixed_array<uint>(0x100u, 0x200u, 0x300u, 0x400u, 0x500u, 0x600u, 0x700u, 0x800u)
    return tbl_c0[i & 7u]
}

def private ctb_pick(i : uint) : uint {
    let tbl = fixed_array<uint>(0x11u, 0x22u, 0x33u, 0x44u, 0x55u, 0x66u, 0x77u, 0x88u)
    return tbl[i & 7u]
}

// the same local name with different content: the hoist renames the second table (tbl_c<n>)
def private ctb_pick2(i : uint) : uint {
    let tbl = fixed_array<uint>(0x1u, 0x2u, 0x4u, 0x8u, 0x10u, 0x20u, 0x40u, 0x80u)
    return tbl[i & 7u]
}

class ConstTab {
    @ssbo @binding = 0 src : array<uint>
    @ssbo @binding = 1 dst : array<uint>
    @ssbo @binding = 2 fdst : array<float>

    [metal_kernel(name="consttab_msl"), marker(no_coverage)]
    def consttab {
        let i = gl_GlobalInvocationID.x
        let sgn = fixed_array<float>(1.0, 0.5)
        dst[i] = src[i] + ctb_pick0(i) + ctb_pick(i) + ctb_pick2(i)
        fdst[i] = sgn[i & 1u] * 2.0
    }
}

// ===== @uniform structs (the kargs form) =====
// A kernel with a dozen scalars costs a dozen binds; one struct costs one. Fields are 4-byte
// scalars and 64-bit integers, each aligned to its size, so the das
// layout IS the MSL layout and the host writes its struct straight
// through setBytes.

struct UkArgs {
    n : uint
    gain : float
    bias : int
    ofs : uint64   //! past the three 4-byte fields: das and MSL both put it at 16
}

class UkKern {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @uniform @binding = 2 ka : UkArgs

    [metal_kernel(name="ukargs_msl"), marker(no_coverage)]
    def ukargs {
        let i = gl_GlobalInvocationID.x
        if (i >= ka.n) {
            return
        }
        ys[i] = xs[i] * ka.gain + float(ka.bias) + float(ka.ofs >> 32ul) + float(uint(ka.ofs))
    }
}

// ===== Phase 0: class methods + inheritance (FLATTENED — bodies splice at call sites) =====

class UfxBase {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @uniform @binding = 2 gain : float

    def stage(v : float) : float => v * gain
    def pick(i : uint) : float => xs[i]
    def combo(i : uint) : float => stage(pick(i))   // base skeleton calling the overridable stage
}

class UfxKid : UfxBase {
    @ssbo @binding = 3 zs : array<float>
    @workgroup tmp : float[16]
    cur : float const?      // plain member = STATE: carried-pointer rider (the Q8 walk shape)
    boost : float = 0.25    // scalar state with a constant initializer

    def override pick(i : uint) : float => xs[i] + zs[i]   // what combo must actually call

    def store(i : uint; v : float) {   // member write through a method body
        ys[i] = v
    }

    def seed(i : uint) {    // the stage_init shape: bind the carried pointer once
        cur = unsafe(addr(xs[i]))
    }

    def advance {           // per-iteration advance — state lives ACROSS splices
        cur = unsafe(cur + 1)
        boost += 0.5
    }

    def peek : float => unsafe(cur[0]) * boost

    [metal_kernel(name="ufxcls_msl"), marker(no_coverage)]
    def ufxcls {
        let i = gl_GlobalInvocationID.x
        let lid = gl_LocalInvocationID.x
        tmp[lid] = combo(i)
        barrier()
        seed(i)
        advance()
        store(i, (tmp[lid] + ufx_sky(xs[i])) + peek())
    }
}

// A private kernel class family beside its public twin: the compiler
// replaces a closed family's self-method invoke with a direct call of
// the method's function, and both forms splice to the same text.
class private PvBase {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @ssbo @binding = 2 zs : array<float>

    def pick(i : uint) : float => xs[i] * 2.0
    def store(i : uint; v : float) {
        ys[i] = v
    }
    def put(var dst : array<float>; i : uint; v : float) {
        dst[i] = v
    }
}

class private PvKid : PvBase {
    [metal_kernel(name="pvkid_msl"), marker(no_coverage)]
    def pvkid {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
        put(zs, i, pick(i))
    }
}

class PbBase {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @ssbo @binding = 2 zs : array<float>

    def pick(i : uint) : float => xs[i] * 2.0
    def store(i : uint; v : float) {
        ys[i] = v
    }
    def put(var dst : array<float>; i : uint; v : float) {
        dst[i] = v
    }
}

class PbKid : PbBase {
    [metal_kernel(name="pbkid_msl"), marker(no_coverage)]
    def pbkid {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
        put(zs, i, pick(i))
    }
}

// The remaining state-member kinds: a fixed-ARRAY state member (a kernel-entry thread-local
// array — the per-thread scratch a rider carries across splices) and a MUTABLE-pointee pointer
// rider. Taking a writable pointer into a buffer IS the write declaration (no deref tracking),
// so `out_` lowers non-const from the binding alone.
class StateArr {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 out_ : array<float>
    hist : float[4]
    wcur : float?

    def load(i : uint) {
        for (k in range(4)) {
            hist[k] = xs[i + uint(k)]
        }
    }

    def bind_out(i : uint) {
        wcur = unsafe(addr(out_[i]))
    }

    def flush {
        unsafe(wcur[0]) = ((hist[0] + hist[1]) + hist[2]) + hist[3]
    }

    [metal_kernel(name="statearr_msl"), marker(no_coverage)]
    def statearr {
        let i = gl_GlobalInvocationID.x
        load(i)
        bind_out(i)
        flush()
    }
}

// The DERIVED companion-name form: no `name=` on [metal_kernel], so the globals are
// <Class>_<method>_msl and the MSL entry point is the qualified <Class>_<method> — which is what
// keeps a stamped class's twins distinguishable in a GPU capture. Every other fixture here
// passes name=, so this is the only one covering the derived path.
class DerivedName {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>

    [metal_kernel, marker(no_coverage)]
    def dkern {
        let i = gl_GlobalInvocationID.x
        ys[i] = xs[i] * 2.0
    }
}

// ===== Metal-4 tensor ops (mpp::tensor_ops::matmul2d) =====
// Two lowering shapes share one class. The all-device forms (tmm2d_f16w_f32, tmm2d_q8u_f32)
// each become ONE generated preamble helper named by kind/m/n/sgs — and, for the q8u family,
// by the staged K-chunk depth bk, so the 32-deep helper's name is a strict PREFIX of the
// 64-deep one. The staged protocol (begin / step / rowscale / store) keys a persistent
// cooperative tensor to the acc local, whose declaration is suppressed on the GPU.
// A FLOAT A operand keeps matmul2d off the native half x half path, so every float-A kernel
// below carries the deliberate `float_a_ok=true` license and every half-A twin needs none.
// Shape throughout: m = 8 rows, n = 16 cols, sgs = 2 simdgroups, K = 64 walked in 32-wide chunks.
class TmmTensor {
    @ssbo @binding = 0 xa : array<float>        // A: 8 x 64 f32 activations
    @ssbo @binding = 1 xah : array<float16>     // A: the f16 twin
    @ssbo @binding = 2 wh : array<float16>      // W: 16 x 64 pre-dequantized device-half panel
    @ssbo @binding = 3 bsh : array<float16>     // interleaved q8_0 blob, half-scale view
    @ssbo @binding = 4 bqb : array<int8>        // the SAME blob, byte view (quants pre-offset +2)
    @ssbo @binding = 5 bs : array<float>        // per-output-column bias
    @ssbo @binding = 6 oc : array<float>        // C: 8 x 16
    @ssbo @binding = 7 och : array<float16>     // C: the f16 twin
    @workgroup tga : float16[256]               // A chunk, flat [8][32]
    @workgroup tgb : float16[512]               // B chunk, transposed [16][32]
    @workgroup tgc : float16[512]               // B chunk, NATURAL [32][16] (the nt flavors)
    @workgroup tqu : float16[512]               // q8u staged W tile, bk = 32
    @workgroup tq64 : float16[1152]             // q8u staged W tile, bk = 64 (72-half padded rows)
    @workgroup tq128 : float16[2304]            // q8u staged W tile, bk = 128 (two ping-pong n*72 halves)
    @workgroup tso : float[128]                 // tile_tg destination scratch
    @workgroup trow : float[8]                  // rowscale factors, one per tile row

    [metal_kernel(name="tmmhw_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_hw {
        let ap = unsafe(addr(xa[0]))
        let wp = unsafe(addr(wh[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f16w_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmmhwh_msl"), marker(no_coverage)]
    def tmm_hwh {
        let ap = unsafe(addr(xah[0]))
        let wp = unsafe(addr(wh[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_f16w_f32(8u, 16u, 2u, ap, 64u, wp, 64u, cp, 16u, 64u)
    }

    [metal_kernel(name="tmmq8u_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_q8u {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xa[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tqu, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex)
    }

    [metal_kernel(name="tmmq8uh_msl"), marker(no_coverage)]
    def tmm_q8uh {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tqu, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex)
    }

    // the bk = 64 twin: same kind/m/n/sgs, a distinct `_k64` helper over an n*64 staging tile
    [metal_kernel(name="tmmq8uh64_msl"), marker(no_coverage)]
    def tmm_q8uh64 {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tq64, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex, 64u)
    }

    // the bk = 128 twin: 64-deep chunks double-buffered across two ping-pong halves of an
    // n*144-half staging tile, so a `_k128` helper over tq128
    [metal_kernel(name="tmmq8uh128_msl"), marker(no_coverage)]
    def tmm_q8uh128 {
        let sp = unsafe(addr(bsh[0]))
        let wp = unsafe(addr(bqb[2]))
        let ap = unsafe(addr(xah[0]))
        var cp = unsafe(addr(oc[0]))
        tmm2d_q8u_f32(8u, 16u, 2u, tq128, sp, wp, ap, 64u, cp, 16u, 64u, 2u, gl_LocalInvocationIndex, 128u)
    }

    // deva: A streams from device memory, only B is staged. The begin's second argument is the A
    // TYPE WITNESS — the destination tensor's layout follows it, so begin and every step must
    // stream the same element type.
    [metal_kernel(name="tmmdeva_msl"), marker(no_coverage)]
    def tmm_deva {
        var acc : float[128]
        var cp = unsafe(addr(och[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xah[0])), 8u, 16u, 2u, 32u)
        let lid = gl_LocalInvocationID.x
        if (lid < 8u) {
            trow[lid] = 0.5
        }
        var kb = 0u
        while (kb < 2u) {
            var i = lid
            while (i < 512u) {
                tgb[i] = wh[(i / 32u) * 64u + kb * 32u + i % 32u]
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_deva(acc, unsafe(addr(xah[kb * 32u])), 64u, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_rowscale(acc, trow, 8u, 16u)
        tmm2d_tg_store_half(acc, cp, 8u, 16u, 16u)
    }

    // the device rendezvous after a cooperative store: the tile's own
    // rows read back by the threadgroup's other lanes
    [metal_kernel(name="tmmdevbar_msl"), marker(no_coverage)]
    def tmm_devbar {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xah[0])), 8u, 16u, 2u, 32u)
        let lid = gl_LocalInvocationID.x
        var kb = 0u
        while (kb < 2u) {
            var i = lid
            while (i < 512u) {
                tgb[i] = wh[(i / 32u) * 64u + kb * 32u + i % 32u]
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_deva(acc, unsafe(addr(xah[kb * 32u])), 64u, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
        memoryBarrierBuffer()
        if (lid < 128u) {
            oc[lid] = oc[lid] + oc[(lid + 1u) & 127u]
        }
    }

    // the licensed float-A deva twin: same protocol, a f32 witness types the operand tensor
    [metal_kernel(name="tmmdevaf_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_devaf {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        let bp = unsafe(addr(bs[0]))
        tmm2d_tg_begin_deva(acc, unsafe(addr(xa[0])), 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgb[i] = wh[(i / 32u) * 64u + kb * 32u + i % 32u]
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_deva(acc, unsafe(addr(xa[kb * 32u])), 64u, tgb, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store_bias(acc, cp, bp, 8u, 16u, 16u)
    }

    // nt: the B tile is staged in its NATURAL [kk][n] order (transpose_right = false). The
    // fused-attention shape rides here too — tile_tg lands a whole score tile in THREADGROUP
    // float scratch (computed and consumed without touching device memory) before the held
    // accumulator walks K.
    [metal_kernel(name="tmmnt_msl"), marker(no_coverage)]
    def tmm_nt {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        let bp = unsafe(addr(bs[0]))
        var i = gl_LocalInvocationID.x
        while (i < 256u) {
            tga[i] = xah[i]
            i += gl_WorkGroupSize.x
        }
        i = gl_LocalInvocationID.x
        while (i < 512u) {
            tgb[i] = wh[i]
            i += gl_WorkGroupSize.x
        }
        barrier()
        tmm2d_tile_tg(tga, tgb, tso, 8u, 16u, 2u, 32u)
        barrier()
        tmm2d_tg_begin_nt(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            i = gl_LocalInvocationID.x
            while (i < 256u) {
                tga[i] = xah[(i / 32u) * 64u + kb * 32u + i % 32u]
                i += gl_WorkGroupSize.x
            }
            i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgc[i] = wh[(i % 16u) * 64u + kb * 32u + i / 16u]
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_nt(acc, tga, tgc, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store_bias(acc, cp, bp, 8u, 16u, 16u)
    }

    // devant: A streams from device f32 (the license is unconditional here) and B is natural
    [metal_kernel(name="tmmdevant_msl", float_a_ok=true), marker(no_coverage)]
    def tmm_devant {
        var acc : float[128]
        var cp = unsafe(addr(och[0]))
        tmm2d_tg_begin_devant(acc, 8u, 16u, 2u, 32u)
        var kb = 0u
        while (kb < 2u) {
            var i = gl_LocalInvocationID.x
            while (i < 512u) {
                tgc[i] = wh[(i % 16u) * 64u + kb * 32u + i / 16u]
                i += gl_WorkGroupSize.x
            }
            barrier()
            tmm2d_tg_step_devant(acc, unsafe(addr(xa[kb * 32u])), 64u, tgc, 8u, 16u, 32u)
            barrier()
            kb++
        }
        tmm2d_tg_store_half(acc, cp, 8u, 16u, 16u)
    }

    [metal_kernel(name="tmmdevab_msl"), marker(no_coverage)]
    def tmm_devab {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_devab(acc, 8u, 16u, 2u)
        tmm2d_tg_step_devab(acc, unsafe(addr(xah[0])), 64u, unsafe(addr(wh[0])), 64u, 8u, 16u, 48u)
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    // the rx flavor: a register-filled left operand of 16 x 32 against
    // the 8-row half table, two runs over K = 64
    [metal_kernel(name="tmmrx_msl"), marker(no_coverage)]
    def tmm_rx {
        var acc : float[128]
        tmm2d_rx_begin(acc, unsafe(addr(xah[0])), 64u, 16u, 8u, 32u)
        var i = 0u
        while (i < tmm2d_rx_left_count(acc)) {
            tmm2d_rx_left(acc, i, ushort_bits_to_half(0x3C00u))
            i++
        }
        tmm2d_rx_left2(acc, 0u, 2u, 0x3C003C00u)
        tmm2d_rx_run(acc, 0u)
        tmm2d_rx_run(acc, 32u)
        i = 0u
        while (i < tmm2d_rx_dest_count(acc)) {
            if (tmm2d_rx_dest_valid(acc, i)) {
                oc[gl_LocalInvocationID.x * 8u + i] = tmm2d_rx_dest(acc, i)
            }
            i++
        }
    }

    // the rx flavor over int8 left elements: four codes a word against
    // the 8-row half table, one 16-deep run
    [metal_kernel(name="tmmrx8_msl"), marker(no_coverage)]
    def tmm_rx8 {
        var acc : float[128]
        tmm2d_rx_begin_i8(acc, unsafe(addr(xah[0])), 64u, 16u, 8u, 16u)
        tmm2d_rx_left4(acc, 0u, 0xFF020180u)
        tmm2d_rx_left4(acc, 4u, 0x7F00FE01u)
        tmm2d_rx_run(acc, 16u)
        var i = 0u
        while (i < tmm2d_rx_dest_count(acc)) {
            if (tmm2d_rx_dest_valid(acc, i)) {
                oc[gl_LocalInvocationID.x * 8u + i] = tmm2d_rx_dest(acc, i)
            }
            i++
        }
    }

    [metal_kernel(name="tmmdevabnt_msl"), marker(no_coverage)]
    def tmm_devabnt {
        var acc : float[128]
        var cp = unsafe(addr(oc[0]))
        tmm2d_tg_begin_devabnt(acc, 8u, 16u, 2u)
        tmm2d_tg_step_devabnt(acc, unsafe(addr(xah[0])), 64u, unsafe(addr(wh[0])), 20u, 8u, 16u, 48u)
        tmm2d_tg_store(acc, cp, 8u, 16u, 16u)
    }

    // sgmat_to_half: simdgroup_store is same-type-only, so a half store of an f32 accumulator
    // narrows through the public thread_elements() view first
    [metal_kernel(name="sgmathalf_msl"), marker(no_coverage)]
    def sgmat_half {
        var ma, mb : simdgroup_half8x8
        simdgroup_load(ma, xah, 0u, 8u)
        simdgroup_load(mb, wh, 0u, 8u)
        var acc : simdgroup_float8x8
        simdgroup_multiply_accumulate(acc, ma, mb, acc)
        var hout : simdgroup_half8x8
        sgmat_to_half(hout, acc)
        simdgroup_store(hout, och, 0u, 8u)
    }

    [metal_kernel(name="sgmmaq8_msl"), marker(no_coverage)]
    def sgmma_q8 {
        let lane = gl_SubgroupInvocationID
        let p = sgmma_q8_blk2(bqb, 2u, 36u, xa, 0u, 64u, lane)
        oc[lane * 4u] = p.x + p.y + p.z + p.w
    }
}

//! Gate B: exactly the construct kinds the fixture set must emit — the census meta-test
//! asserts equality with the observed union in both directions.
def public declared_msl_census : table<string> {   // nolint:STYLE038 — one flat literal per construct kind; the gate-B contract IS this list
    return <- {
        // signature + parameters
        "preamble",
        "kernel_sig",
        "kernel.max_threads",
        "param.buffer",
        "param.buffer_const",
        "param.uniform",
        "param.buffer_packed",
        "param.buffer_const_packed",
        "param.uniform_packed",
        "param.builtin.thread_position_in_grid",
        "param.builtin.thread_position_in_threadgroup",
        "param.builtin.threadgroup_position_in_grid",
        "param.builtin.threadgroups_per_grid",
        "param.builtin.threads_per_threadgroup",
        "param.builtin.thread_index_in_threadgroup",
        "param.builtin.thread_index_in_simdgroup",
        "param.builtin.threads_per_simdgroup",
        "param.builtin.simdgroups_per_threadgroup",
        "param.builtin.simdgroup_index_in_threadgroup",
        // threadgroup memory + synchronization
        "decl.shmem_ptr",
        "decl.shmem_ptr_array",
        "param.shmem",
        "call.barrier",
        "call.memory_barrier_shared",
        "call.memory_barrier_buffer",
        "call.simdgroup_barrier",
        "call.arena_step",
        // atomics
        "call.atomic_add.dev.i32",
        "call.atomic_add.dev.u32",
        "call.atomic_add.tg.i32",
        "call.atomic_add.tg.u32",
        // simdgroup intrinsics
        "call.simd_sum.f32",
        "call.simd_sum.i32",
        "call.simd_sum.u32",
        "call.simd_max.f32",
        "call.simd_shuffle.f32",
        "call.simd_shuffle.i32",
        "call.simd_shuffle.u32",
        "call.simd_shuffle_up.f32",
        "call.simd_shuffle_up.i32",
        "call.simd_shuffle_up.u32",
        "call.simd_shuffle_down.f32",
        "call.simd_shuffle_down.i32",
        "call.simd_shuffle_down.u32",
        "call.simd_shuffle_xor.f32",
        "call.simd_shuffle_xor.i32",
        "call.simd_shuffle_xor.u32",
        // values
        "expr.global_const",
        "expr.builtin.thread_position_in_grid",
        "expr.builtin.thread_position_in_threadgroup",
        "expr.builtin.threadgroup_position_in_grid",
        "expr.builtin.threadgroups_per_grid",
        "expr.builtin.threads_per_threadgroup",
        "expr.builtin.thread_index_in_threadgroup",
        "expr.builtin.thread_index_in_simdgroup",
        "expr.builtin.threads_per_simdgroup",
        "expr.builtin.simdgroups_per_threadgroup",
        "expr.builtin.simdgroup_index_in_threadgroup",
        "expr.var",
        "expr.member",
        "expr.member.packed",
        "expr.index",
        "expr.index.packed",
        "expr.swizzle",
        "store.packed",
        "const.int",
        "const.uint",
        "const.float",
        "const.float16",
        "const.bool",
        "const.i32v",
        "const.u32v",
        "const.f32v",
        // uint scalar arithmetic + bitwise
        "op.add.u32",
        "op.sub.u32",
        "op.mul.u32",
        "op.div.u32",
        "op.mod.u32",
        "op.band.u32",
        "op.bor.u32",
        "op.bxor.u32",
        "op.bnot.u32",
        "op.shl.u32",
        "op.shr.u32",
        // the 64-bit integers: literals, the casts, the hash's ops
        "const.int64",
        "const.int64.min",
        "const.uint64",
        "const.uint64.hex",
        "cvt.i32.i64",
        "cvt.u32.u64",
        "cvt.u64.u32",
        "cvt.u64.i64",
        "cvt.u64.f32",
        "op.eq.i64",
        "op.add.u64",
        "op.mul.u64",
        "op.mod.u64",
        "op.bxor.u64",
        "op.shr.u64",
        "op.bxor_assign.u64",
        "op.add_assign.u64",
        "op.sub.i64",
        "op.neg.i64",
        "op.lt.i64",
        // int scalar arithmetic + bitwise
        "op.add.i32",
        "op.sub.i32",
        "op.mul.i32",
        "op.div.i32",
        "op.mod.i32",
        "op.band.i32",
        "op.bor.i32",
        "op.bxor.i32",
        "op.bnot.i32",
        "op.shl.i32",
        "op.shr.i32",
        "op.neg.i32",
        // float scalar arithmetic
        "op.add.f32",
        "op.sub.f32",
        "op.mul.f32",
        "op.div.f32",
        "op.mod.f32",
        "op.neg.f32",
        // vector arithmetic
        "op.add.f32v",
        "op.sub.f32v",
        "op.mul.f32v",
        "op.div.f32v",
        "op.neg.f32v",
        "op.add.i32v",
        "op.sub.i32v",
        "op.mul.i32v",
        "op.eq.i32v",
        "op.ne.i32v",
        "op.add.u32v",
        "op.mul.u32v",
        // fp16 closed arithmetic (scalar float16 + half vectors)
        "op.add.f16",
        "op.mul.f16",
        "op.lt.f16",
        "op.add.f16v",
        "op.sub.f16v",
        "op.mul.f16v",
        "op.div.f16v",
        "op.neg.f16v",
        "op.eq.f16v",
        "op.ne.f16v",
        // ctors + lattice converts (widen / truncating narrow / clamp-based saturating narrow)
        "ctor.f16v",
        "ctor.splat.f16v",
        "cvt.f16v.f32v",
        "cvt.f32v.f16v",
        "cvt.i8v.i32v",
        "cvt.i8v.i16v",
        "cvt.i32v.i8v",
        "cvt.u8v.u32v",
        "cvt.u8v.u16v",
        "cvt.i32.i16",
        "cvt.i16.i32",
        "cvt.i8.i32",
        "cvt.i32.f32",
        "cvt.u32.f32",
        "cvt.i32.u32",
        "cvt.u32.i32",
        "cvt.u32.i16",
        "cvt.u32.u16",
        "cvt_sat.i32v.i8v",
        "cvt_sat.u32v.u16v",
        // comparisons
        "op.eq.u32",
        "op.ne.u32",
        "op.lt.u32",
        "op.le.u32",
        "op.gt.u32",
        "op.ge.u32",
        "op.eq.i32",
        "op.ne.i32",
        "op.lt.i32",
        "op.le.i32",
        "op.gt.i32",
        "op.ge.i32",
        "op.eq.f32",
        "op.ne.f32",
        "op.lt.f32",
        "op.le.f32",
        "op.gt.f32",
        "op.ge.f32",
        // logical + ternary + increment/decrement
        "op.land",
        "op.lor",
        "op.lnot",
        "op.select",
        "op.preinc",
        "op.postinc",
        "op.predec",
        "op.postdec",
        // compound assignment
        "op.add_assign.u32",
        "op.sub_assign.u32",
        "op.mul_assign.u32",
        "op.div_assign.u32",
        "op.mod_assign.u32",
        "op.band_assign.u32",
        "op.bor_assign.u32",
        "op.bxor_assign.u32",
        "op.shl_assign.u32",
        "op.shr_assign.u32",
        "op.add_assign.i32",
        "op.add_assign.f32",
        "op.mul_assign.f32",
        // simdgroup_matrix (Phase 5): locals, fills, loads (device + threadgroup), stores,
        // multiply, multiply-accumulate (all-f32, all-f16, and the mixed f32-acc/f16-operand combo)
        "stmt.var.sgmat",
        "stmt.var.sgmat.zero",
        "stmt.var.sgmat_array.f32",
        "stmt.var.sgmat_array.f16",
        "stmt.var.array",
        "stmt.for.unroll",
        "decl.uniform_struct",
        "expr.member.ustruct",
        "decl.ptr.tg",
        "decl.ptr.dev",
        "expr.addr.tg",
        "expr.addr.dev",
        "op.ptr_add",
        "call.sgmat_load_ptr.f16",
        "call.sgmat_fill.f32",
        "call.sgmat_fill.f16",
        "call.sgmat_load.f32",
        "call.sgmat_load.f16",
        "call.sgmat_load_tg.f16",
        "call.sgmat_store.f32",
        "call.sgmat_store.f16",
        "call.sgmat_store_tg.f32",
        "call.sgmat_store_tg.f16",
        "call.sgmat_mul.f32",
        "call.sgmat_mul.f16",
        "call.sgmat_mac.f32",
        "call.sgmat_mac.f16",
        "call.sgmat_mac.mixed",
        "call.sgmat_to_half",
        "call.sgmma_q8_blk2",
        // Metal-4 tensor ops: the all-device helper forms + the staged begin/step/store protocol
        // (deva = device A stream, nt = natural B tile, devant = both)
        "call.tmm2d_f16w_f32",
        "call.tmm2d_q8u_f32",
        "call.tmm2d_q8u_f32.k64",
        "call.tmm2d_q8u_f32.k128",
        "call.tmm2d_tg_begin_deva",
        "call.tmm2d_tg_step_deva",
        "call.tmm2d_tg_begin_nt",
        "call.tmm2d_tg_step_nt",
        "call.tmm2d_tg_begin_devant",
        "call.tmm2d_tg_step_devant",
        "call.tmm2d_tg_begin_devab",
        "call.tmm2d_tg_step_devab",
        "call.tmm2d_tg_begin_devabnt",
        "call.tmm2d_tg_step_devabnt",
        // the rx flavor: a register-filled left operand, a device half table
        // sliced per run, lane-owned reads
        "call.tmm2d_rx_begin",
        "call.tmm2d_rx_left",
        "call.tmm2d_rx_left2",
        "call.tmm2d_rx_begin_i8",
        "call.tmm2d_rx_left4",
        "call.tmm2d_rx_run",
        "call.tmm2d_rx_dest",
        "call.tmm2d_rx_dest_valid",
        "call.tmm2d_rx_left_count",
        "call.tmm2d_rx_dest_count",
        "call.ushort_bits_to_half",
        "call.unpackHalf2x16",
        "call.unpack8.char4",
        "call.unpack8.uchar4",
        "call.unpack8.char2",
        "call.unpack8.uchar2",
        "call.tmm2d_tile_tg",
        "call.tmm2d_tg_rowscale",
        "call.tmm2d_tg_store",
        "call.tmm2d_tg_store_half",
        "call.tmm2d_tg_store_bias",
        // math builtins (Phase 6): 1:1 MSL spellings — float scalar + vector classes
        // (abs also signed int; min/max any numeric class)
        "call.math.exp.f32",
        "call.math.log.f32",
        "call.math.sqrt.f32",
        "call.math.rsqrt.f32",
        "call.math.sin.f32",
        "call.math.cos.f32",
        "call.math.tanh.f32",
        "call.math.abs.f32",
        "call.math.saturate.f32",
        "call.math.min.f32",
        "call.math.max.f32",
        "call.math.exp.f32v",
        "call.math.sqrt.f32v",
        "call.math.rsqrt.f32v",
        "call.math.sin.f32v",
        "call.math.cos.f32v",
        "call.math.tanh.f32v",
        "call.math.abs.f32v",
        "call.math.saturate.f32v",
        "call.math.min.f32v",
        "call.math.max.f32v",
        "call.math.abs.i32",
        "call.math.min.i32",
        "call.math.max.i32",
        "call.math.min.u32",
        "call.math.max.u32",
        "call.math.round.f32",
        "call.math.round.f32v",
        "call.math.floor.f32",
        "call.math.ceil.f32",
        "call.math.atan.f32",
        "call.math.atan2.f32",
        "call.math.pow.f32",
        "call.math.fmod.f32",
        "call.math.clamp.f32",
        "call.math.mad.f32",
        "call.math.floor.f32v",
        "call.math.ceil.f32v",
        "call.math.clamp.f32v",
        "call.math.mad.f32v",
        "call.math.clamp.i32",
        "cvt.f32.i8",
        "cvt.i8.f32",
        // statements
        "stmt.let",
        "stmt.let.const_table",
        "stmt.let.const_table.renamed",
        "stmt.var",
        "stmt.var.zero",
        "stmt.assign",
        "stmt.if",
        "stmt.elif",
        "stmt.else",
        "stmt.while",
        "stmt.for",
        "stmt.break",
        "stmt.continue",
        "stmt.return",
        // Phase 0: user-function lowering
        "decl.user_fn",
        "call.user",
        "stmt.call_user",
        "stmt.return_value",
        "ufn.param.buffer",
        "ufn.param.buffer_const",
        "ufn.param.tg",
        "ufn.param.tg_const",
        "ufn.param.ptr.device",
        "ufn.param.ptr.device_const",
        "ufn.param.ptr.threadgroup_const",
        "ufn.param.ref",
        "ufn.param.value",
        "ufn.param.hidden_builtin",
        // Phase 0: class methods + inheritance (flattened — bodies splice at call sites,
        // plain members are kernel-entry thread-locals)
        "splice.method",
        "splice.method.value",
        "splice.param.hoist",
        "decl.state",
        "decl.state.arr",
        "decl.state.ptr"
    }
}

//! the atomic add on a @workgroup histogram (uint and int) and on an
//! @ssbo counter (int and uint): the four lowerings
class AtomicHist {
    @ssbo @binding = 0 keys : array<uint>
    @ssbo @binding = 1 bins : array<uint>
    @ssbo @binding = 2 total : array<int>
    @ssbo @binding = 3 ibins : array<int>
    @ssbo @binding = 4 utotal : array<uint>
    @ssbo @binding = 5 olds : array<int>
    @workgroup hist : uint[64]
    @workgroup ihist : int[64]

    [metal_kernel(name="atomic_hist_msl"), marker(no_coverage)]
    def atomic_hist {
        let i = gl_GlobalInvocationID.x
        let lid = gl_LocalInvocationID.x
        hist[lid] = 0u
        ihist[lid] = 0
        barrier()
        let _o = atomicAdd(hist[keys[i] & 63u], 1u)
        let _p = atomicAdd(ihist[keys[i] & 63u], 1)
        barrier()
        bins[i] = hist[lid]
        ibins[i] = ihist[lid]
        olds[i] = atomicAdd(total[0], 1)
        let _u = atomicAdd(utotal[0], 1u)
    }
}

//! Every fixture kernel's census companion, for the census meta-test's union.
def public all_msl_censuses : array<string> {
    return <- [mul_ab_msl_census, atomic_hist_msl_census, uarith_msl_census,
        widearith_msl_census, wideforms_msl_census, iarith_msl_census,
        farith_msl_census,
        vecarith_msl_census, control_msl_census, loops_msl_census, reduce_msl_census, simd_msl_census,
        halfarith_msl_census, latconv_msl_census, packed3_msl_census, sgmat_msl_census,
        sgmat_tiled_msl_census, sgmat_rolled_msl_census, mathcalls_msl_census,
        unpackwords_msl_census, userfns_msl_census,
        ufxcls_msl_census, ukargs_msl_census, ukstride_msl_census, farstep_msl_census,
        tmpl_call_msl_census,
        consttab_msl_census,
        statearr_msl_census, pvkid_msl_census, pbkid_msl_census,
        tmmhw_msl_census, tmmhwh_msl_census, tmmq8u_msl_census, tmmq8uh_msl_census,
        tmmq8uh64_msl_census, tmmq8uh128_msl_census, tmmdeva_msl_census, tmmdevbar_msl_census,
        tmmdevaf_msl_census, tmmnt_msl_census, tmmdevant_msl_census, tmmdevab_msl_census,
        tmmdevabnt_msl_census, tmmrx_msl_census, tmmrx8_msl_census, sgmathalf_msl_census,
        sgmmaq8_msl_census,
        sgmat_store_tg_msl_census,
        DerivedName_dkern_msl_census]
}
