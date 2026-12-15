options gen2
options indenting = 4
options loop_unroll_cost = 0    // this fixture pins emitted loop text; unrolling would rewrite it
options _keep_kernel_classes = true    // the oracle cells run these classes on the CPU

// Shared fixture for the dasCUDA emitter suite (the tests/msl/_msl_common shape): the
// [cuda_kernel] classes whose emitted text the shape, compile-gate, census and oracle tests
// read, plus the declared census - the contract the fixture union must equal in both
// directions. [marker(no_coverage)] keeps daslib/coverage off the kernel bodies: they are
// compile-time CUDA source, not runtime code.

module _cuda_common shared public

require cuda/cuda_kernel public
require cuda/cuda_intrinsics public
require cuda/das_cuda_boost public
require math
require daslib/math_bits
require daslib/templates
require spirv/spirv_shader

class MulAB {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>

    [cuda_kernel(name="mul_ab_cuda", local_size_x = 64), marker(no_coverage)]
    def mul_ab {
        let i = gl_GlobalInvocationID.x
        c[i] = a[i] * b[i]
    }
}

// A private kernel class family beside its public twin: the compiler replaces a closed family's self-method invoke with
// a direct call of the method's function, and both forms lower to the same text.
class private CuPvBase {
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

class private CuPvKid : CuPvBase {
    [cuda_kernel(name="pvkid_cuda", local_size_x = 64), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
        put(zs, i, pick(i))
    }
}

class CuPbBase {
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

class CuPbKid : CuPbBase {
    [cuda_kernel(name="pbkid_cuda", local_size_x = 64), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
        put(zs, i, pick(i))
    }
}

struct AxpyArgs {
    nelem : uint
    scale : float
    zero : uint
}

let AXPY_ZERO_FLOOR = 0.0   //! a module `let` the kernel reads: the emitter folds it to its constant

//! the @kargs struct, a method the kernel calls, the bounds guard, a module constant
class Axpy {
    @ssbo @binding = 0 o : array<float>
    @ssbo @binding = 1 y : array<float>
    @kargs ka : AxpyArgs

    def axpy_body {
        let i = gl_GlobalInvocationID.x
        return if (i >= ka.nelem)
        let base = ka.zero != 0u ? AXPY_ZERO_FLOOR : o[i]
        o[i] = base + ka.scale * y[i]
    }

    [cuda_kernel(name="axpy_cuda", local_size_x = 256), marker(no_coverage)]
    def run {
        axpy_body()
    }
}

class UArith {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 b : array<uint>
    @ssbo @binding = 2 c : array<uint>
    @ssbo @binding = 3 d : array<uint>

    [cuda_kernel(name="uarith_cuda", local_size_x = 64), marker(no_coverage)]
    def uarith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i] | 1u
        c[i] = ((x + y) - (x * y)) + ((x / y) + (x % y))
        d[i] = ((x & y) | (x ^ y)) + ((~x) + ((x << 2u) >> 1u))
    }
}

class IArith {
    @ssbo @binding = 0 a : array<int>
    @ssbo @binding = 1 b : array<int>
    @ssbo @binding = 2 c : array<int>
    @ssbo @binding = 3 d : array<int>

    [cuda_kernel(name="iarith_cuda", local_size_x = 64), marker(no_coverage)]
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

    [cuda_kernel(name="farith_cuda", local_size_x = 64), marker(no_coverage)]
    def farith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i] + 1.5
        c[i] = ((((x + y) - (x * y)) + (x / y)) + (x % y)) + (-x)
    }
}

struct WideArgs {
    nelem : uint
    base : uint64   //! the base the kernel's 64-bit index starts at
}

struct WideRec {
    key : uint64
    delta : int64
}

let WIDE_MASK = 0x00ffffff00fffffful

def wide_mix(x : uint64; s : int64) : uint64 => (x ^ (x >> 29ul)) * 0x9e3779b97f4a7c15ul + uint64(s)

//! the args struct handed to a function: the kernel's own declaration serves the parameter
def wide_at(ka : WideArgs; i : uint) : uint64 => ka.base + uint64(i)

//! the 64-bit integer scalars: buffer elements, a struct's fields, a shared array, a constant table, locals, literals, a
//! function's parameters and result, the casts across the 32-bit line, the integer operators and a buffer's 64-bit index
class WideInt {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 m : array<uint64>
    @ssbo @binding = 2 d : array<int64>
    @ssbo @binding = 3 o : array<uint64>
    @ssbo @binding = 4 recs : array<WideRec>
    @ssbo @binding = 5 f : array<float>
    @kargs ka : WideArgs
    @workgroup sh : uint64[64]

    [cuda_kernel(name="wide_cuda", local_size_x = 64), marker(no_coverage)]
    def wide {
        let i = gl_GlobalInvocationID.x
        return if (i >= ka.nelem)
        let tab = fixed_array<uint64>(1ul, 0x100000000ul, 0xfffffffffffffffful, 3ul)
        let x = uint64(a[i]) * m[i & 3u] + tab[i & 3u]
        var y = wide_mix(x, int64(int(a[i])) - 5000000000l)
        y ^= (y << 7ul) | (y >> 57ul)
        y += x / (m[1] | 1ul) + x % 1000003ul
        y -= ~x & WIDE_MASK
        sh[gl_LocalInvocationID.x] = y ^ x
        barrier()
        let peer = sh[gl_LocalInvocationID.x] + 1ul
        var s = int64(int(a[i])) * 3000000000l - int64(peer >> 40ul)
        s = -s
        s = clamp(s, -9223372036854775807l - 1l, 4000000000000l)
        let lo = min(x, peer)
        let hi = max(x, peer)
        let at = wide_at(ka, i)
        o[at] = y + (hi - lo)
        d[int64(i)] = abs(s) + (x > peer ? 1l : 0l) + (s != 0l && lo <= hi ? int64(i) : 0l)
        recs[i].key = lo
        recs[i].delta = s
        f[i] = float(s >> 20l) + float(y >> 44ul) + float(uint(y) & 255u) + float(int(s) & 255)
    }
}

struct WideOpsArgs {
    nelem : uint
}

//! the 64-bit integer forms `WideInt` leaves: the signed divide, remainder, shifts, bit operators and ordered compares, the
//! signed min and max, the unsigned clamp and compares, every compound assignment, and the casts from a float, from the
//! narrow integers and back across the 32-bit line
class WideOps {
    @ssbo @binding = 0 a : array<uint>
    @ssbo @binding = 1 fin : array<float>
    @ssbo @binding = 2 b8 : array<uint8>
    @ssbo @binding = 3 so : array<int64>
    @ssbo @binding = 4 uo : array<uint64>
    @ssbo @binding = 5 no : array<uint>
    @kargs ka : WideOpsArgs

    [cuda_kernel(name="wide_ops_cuda", local_size_x = 64), marker(no_coverage)]
    def wide_ops {
        let i = gl_GlobalInvocationID.x
        return if (i >= ka.nelem)
        let s = int64(int(a[i])) * 1000003l + 77l
        let q = int64(i) + 3l
        var r = s / q + s % q
        r = (r & 17592186044415l) | (s ^ q)
        r = ~(r << 3l)
        let lo = min(s, r)
        let hi = max(s, r)
        var flags = 0l
        flags += s == r ? 1l : 0l
        flags += s < r ? 2l : 0l
        flags += s <= r ? 4l : 0l
        flags += s > r ? 8l : 0l
        flags += s >= r ? 16l : 0l
        var acc = hi
        acc -= lo
        acc *= 3l
        acc /= q
        acc %= 1000003l
        acc &= 16777215l
        acc |= 256l
        acc ^= flags
        acc <<= 2l
        acc >>= 1l
        so[i] = acc + flags + int64(fin[i]) + int64(b8[i & 7u])
        let u = uint64(int(a[i] & 0x7fffffffu))
        let v = uint64(a[i]) * 0x9e3779b97f4a7c15ul
        var ub = clamp(v, 1000ul, 0xffffffffff000000ul)
        var uf = 0ul
        uf += u == v ? 1ul : 0ul
        uf += u != v ? 2ul : 0ul
        uf += u < v ? 4ul : 0ul
        uf += u >= v ? 8ul : 0ul
        ub *= 3ul
        ub /= 7ul
        ub %= 0x100000001ul
        ub &= 0xffffffffff00ul
        ub |= uf
        ub <<= 3ul
        ub >>= 1ul
        uo[i] = ub + uint64(abs(fin[i])) + uint64(b8[i & 7u])
        no[i] = uint(s) ^ uint(uint8(v)) ^ uint(uint8(s))
    }
}

struct FarArgs {
    nelem : uint
    base : uint64    //! the first byte the kernel reaches, past a 4-byte hole das and CUDA both leave
    store : uint     //! 1: the pattern into the bytes from the base; 0: those bytes back, and the bytes a 32-bit index reaches
}

//! a buffer past 4 GiB under a 64-bit index: the bytes from a base no 32-bit index holds, beside the bytes the same
//! index reaches once it is narrowed to 32 bits
class FarIndex {
    @ssbo @binding = 0 big : array<uint8>
    @ssbo @binding = 1 got : array<uint>
    @ssbo @binding = 2 near : array<uint>
    @kargs ka : FarArgs

    [cuda_kernel(name="far_index_cuda", local_size_x = 64), marker(no_coverage)]
    def far_index {
        let i = gl_GlobalInvocationID.x
        return if (i >= ka.nelem)
        let at = ka.base + uint64(i)
        if (ka.store != 0u) {
            big[at] = uint8(i * 7u + 1u)
        } else {
            got[i] = uint(big[at])
            near[i] = uint(big[uint(at)])
        }
    }
}

//! `precise = true`: every scalar f32 add, subtract, multiply and divide, the compound forms included, through the
//! correctly rounded intrinsics - the stored bytes are the CPU's
class Precise {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>

    [cuda_kernel(name="precise_cuda", local_size_x = 64, precise = true), marker(no_coverage)]
    def precise {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i]
        var acc = (x * y) + (x - y)
        acc += x / y
        acc -= y
        acc *= x
        acc /= 1.5
        c[i] = acc
    }
}

//! `fastmath = false`: the text carries `__DAS_NO_FAST_MATH__` and compiles without `--use_fast_math`, so a quotient and a
//! square root round as the CPU's
class NoFastMath {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>
    @ssbo @binding = 3 d : array<float>

    [cuda_kernel(name="nofastmath_cuda", local_size_x = 64, fastmath = false), marker(no_coverage)]
    def nofastmath {
        let i = gl_GlobalInvocationID.x
        c[i] = a[i] / b[i]
        d[i] = sqrt(a[i])
    }
}

//! componentwise float4/int2 infix, vector-scalar broadcast, vector negate, das's scalar-bool
//! vector ==/!=, swizzles, the ctor, splat and convert forms
class VecArith {
    @ssbo @binding = 0 fa : array<float4>
    @ssbo @binding = 1 fb : array<float4>
    @ssbo @binding = 2 fc : array<float4>
    @ssbo @binding = 3 ia : array<int2>
    @ssbo @binding = 4 ic : array<int2>
    @ssbo @binding = 5 fl : array<float>
    @ssbo @binding = 6 f2 : array<float2>

    [cuda_kernel(name="vecarith_cuda", local_size_x = 64), marker(no_coverage)]
    def vecarith {
        let i = gl_GlobalInvocationID.x
        let x = fa[i]
        let y = fb[i]
        var v = ((x + y) - (x * y)) + (x / (y + float4(1.5)))
        v = v * 2.0 + (-x)
        v += float4(x.x, y.y, x.z, y.w) + float4(y.w)
        fc[i] = v
        let m = ia[i]
        let n = int2(3, 5)
        var w = ((m + n) - (m * n)) + (m / n)
        w = (w & n) | (w ^ n)
        w = w << 1
        w = -w
        let wv = w
        ic[i] = int2(float2(w)) + int2(wv.yx)
        fl[i] = (x == y ? 1.0 : 0.0) + (x != y ? 2.0 : 0.0) + x.w + x.xyz.z
        f2[i] = x.xy + y.zw
    }
}

//! mutable and zero-init locals, every compound assignment, pre/post increment, every comparison per
//! class, logical ops, if/elif/else chains, while, the ternary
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

    [cuda_kernel(name="control_cuda", local_size_x = 64), marker(no_coverage)]
    def control {   // nolint:STYLE037,STYLE038 - one kernel per construct family: every branch and loop shape in one text the shape test reads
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
        let snap = acc++
        let dnap = acc--
        zed += acc + snap + dnap
        out1[i] = hot ? zed : zed + 7u
        var m = p[i]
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
        var k = 0
        while (k < 3 && !(m > 100)) {
            iacc += k
            k++
            m++
        }
        out2[i] = iacc
        var fv = f[i]
        let gv = g[i]
        var facc = 0.0
        if (fv > gv) {
            facc += 1.0   // nolint:PERF013 - the compound add-assign on a float is the construct under test
        }
        if (fv < gv) {
            facc += 2.0
        }
        if (fv >= gv) {
            facc += 4.0
        }
        if (fv <= gv) {
            facc += 8.0
        }
        if (fv == gv) {
            facc += 16.0
        }
        if (fv != gv) {
            facc += 32.0
        }
        fv += 1.0   // nolint:PERF013 - the compound add-assign on a float is the construct under test
        fv -= 0.5
        fv *= 2.0
        fv /= 4.0
        fv %= 3.0
        for (j in range(3)) {
            facc += float(j)
            if (j == 1) {
                continue
            }
            if (j == 2) {
                break
            }
        }
        for (j in range(1, int(x & 3u) + 2)) {   // nolint:LINT002 - the hoisted-bound loop; the shape test names j
            facc += 0.5
        }
        for [unroll] (j in range(2)) {
            facc += float(j) * 0.25
        }
        out3[i] = facc + fv
    }
}

//! the math whitelist on float, the int twins, the lane-wise float4 forms, the bitcasts
class MathCalls {
    @ssbo @binding = 0 a : array<float>
    @ssbo @binding = 1 b : array<float>
    @ssbo @binding = 2 c : array<float>
    @ssbo @binding = 3 ia : array<int>
    @ssbo @binding = 4 ic : array<int>
    @ssbo @binding = 5 va : array<float4>
    @ssbo @binding = 6 vc : array<float4>
    @ssbo @binding = 7 ua : array<uint>
    @ssbo @binding = 8 uc : array<uint>

    [cuda_kernel(name="mathcalls_cuda", local_size_x = 64), marker(no_coverage)]
    def mathcalls {
        let i = gl_GlobalInvocationID.x
        let x = abs(a[i]) + 1.0
        let y = b[i]
        var r = exp(x) + log(x) + exp2(x) + log2(x) + sqrt(x) + rsqrt(x) + sin(x) + cos(x) + tanh(x)
        r += saturate(y) + round(y) + floor(y) + ceil(y) + atan(y) + atan2(y, x) + pow(x, 2.0) + fmod(y, 1.5)
        r += min(x, y) + max(x, y) + clamp(y, 0.0, 1.0) + mad(x, y, 1.0)
        c[i] = r
        let m = ia[i]
        ic[i] = abs(m) + min(m, 3) + max(m, -3) + clamp(m, -2, 2)
        let v = va[i]
        vc[i] = exp(v) + sqrt(abs(v)) + min(v, float4(1.0)) + clamp(v, float4(0.0), float4(1.0)) + mad(v, v, v)
        // sign off, exponent at most 127: a finite non-negative float,
        // so its uint cast is defined on the CPU reference as on the GPU
        let fin = int_bits_to_float(ia[i] & 0x3FFFFFFF)
        uc[i] = (float_bits_to_uint(a[i]) + uint(fin) + ua[i]
            + float_bits_to_uint(uint_bits_to_float(ua[i])))
    }
}

struct ReduceArgs {
    n : uint
}

//! @workgroup memory, barrier(), the subgroup set, the subgroup and block IDs
class Reduce {
    @ssbo @binding = 0 x : array<float>
    @ssbo @binding = 1 o : array<float>
    @ssbo @binding = 2 oi : array<int>
    @workgroup part : float[8]
    @workgroup flag : uint
    @kargs ka : ReduceArgs

    def lane_value : float {
        let i = gl_GlobalInvocationID.x
        return i < ka.n ? x[i] * 2.0 : 0.0
    }

    def stash(v : float) {
        part[gl_SubgroupID] = v
    }

    [cuda_kernel(name="reduce_cuda", local_size_x = 256), marker(no_coverage)]
    def reduce {
        let v = lane_value()
        let s = subgroupAdd(v)
        let mx = subgroupMax(v)
        let mn = subgroupMin(v)
        let first = subgroupBroadcastFirst(v)
        let bc = subgroupBroadcast(v, 3u)
        let sh = subgroupShuffle(v, gl_SubgroupInvocationID ^ 1u)
        let shx = subgroupShuffleXor(v, 16u)
        let cl = subgroupClusteredAdd(v, 4u)
        let any = subgroupAny(v > 0.0)
        let all = subgroupAll(v >= 0.0)
        if (subgroupElect()) {
            stash(s + mx + mn + first + bc + sh + shx + cl + (any ? 1.0 : 0.0) + (all ? 2.0 : 0.0))
        }
        if (gl_LocalInvocationIndex == 0u) {
            flag = gl_NumSubgroups + gl_SubgroupSize
        }
        barrier()
        if (gl_LocalInvocationID.x == 0u) {
            var tot = 0.0
            for (w in range(8)) {
                tot += part[w]
            }
            o[gl_WorkGroupID.x] = tot + float(gl_WorkGroupSize.x) + float(gl_NumWorkGroups.x)
            oi[gl_WorkGroupID.x] = int(flag)
        }
        memoryBarrierShared()
        memoryBarrierBuffer()
    }
}

struct DivergeArgs {
    n : uint   //! the live lanes of every warp: the rest skip the guarded block
}

//! a lane-pair shuffle, the first broadcast and the elect inside a guard the upper lanes of every warp skip - each reads
//! the lanes executing the call (the active mask), never the whole warp
class Diverge {
    @ssbo @binding = 0 x : array<float>
    @ssbo @binding = 1 o : array<float>
    @kargs ka : DivergeArgs

    [cuda_kernel(name="diverge_cuda", local_size_x = 64), marker(no_coverage)]
    def run {
        let lane = gl_SubgroupInvocationID
        let i = gl_GlobalInvocationID.x
        if (lane < ka.n) {
            let v = x[i]
            let pair = v + subgroupShuffleXor(v, 1u)
            let first = subgroupBroadcastFirst(v)
            let lead = subgroupElect() ? 100.0 : 0.0
            o[i] = pair + first + lead
        }
    }
}

//! float16 buffers through the prelude's half: load, arithmetic, compare, store, the half4 vector
class HalfArith {
    @ssbo @binding = 0 a : array<float16>
    @ssbo @binding = 1 b : array<float16>
    @ssbo @binding = 2 c : array<float16>
    @ssbo @binding = 3 f : array<float>
    @ssbo @binding = 4 va : array<half4>
    @ssbo @binding = 5 vf : array<float4>

    [cuda_kernel(name="halfarith_cuda", local_size_x = 64), marker(no_coverage)]
    def halfarith {
        let i = gl_GlobalInvocationID.x
        let x = a[i]
        let y = b[i]
        var h = (x + y) * y - x / float16(2.0)
        h += float16(0.5)
        h = -h
        c[i] = x > y ? h : y
        f[i] = float(h) + float(x < y ? float16(1.0) : float16(0.0))
        let v = float4(va[i])
        vf[i] = v * 2.0
        va[i] = half4(v + float4(1.0))
    }
}

//! free functions: buffer, shared (written and read-only), ref, pointer (mutable and const pointee) and value parameters,
//! a value return, the builtin reach, a generic twin pair
def ufx_scale(d : float) : float => d * 3.0 + 1.0

def ufx_lane : uint => gl_GlobalInvocationID.x

def ufx_splat(var yo : array<float>; i : uint; v : float) {
    yo[i] = v
}

def ufx_bump(var acc : float&; by : float) {
    acc += by
}

def ufx_pick(src : array<auto(TT)>; i : uint) : float => float(src[i])

def ufx_part(var sm : float[64]; k : uint; v : float) {
    sm[k] = v
}

def ufx_read(sm : float[64]; k : uint) : float => sm[k]

def ufx_at(var p : float?; v : float) {
    *p += v
}

def ufx_peek(p : float const?) : float => *p

class UserFns {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 hs : array<float16>
    @ssbo @binding = 2 yo : array<float>
    @workgroup sm : float[64]

    [cuda_kernel(name="userfns_cuda", local_size_x = 64), marker(no_coverage)]
    def userfns {
        let i = ufx_lane()
        var acc = ufx_scale(xs[i])
        ufx_bump(acc, ufx_pick(xs, i) + ufx_pick(hs, i))
        ufx_part(sm, gl_LocalInvocationID.x, acc)
        barrier()
        ufx_splat(yo, i, ufx_read(sm, gl_LocalInvocationID.x ^ 1u))
        ufx_at(unsafe(addr(yo[i])), ufx_peek(unsafe(addr(xs[i]))))
    }
}

//! atomics on uint, int and float memory
class Atomics {
    @ssbo @binding = 0 cnt : array<uint>
    @ssbo @binding = 1 sum : array<float>
    @ssbo @binding = 2 ext : array<int>

    [cuda_kernel(name="atomics_cuda", local_size_x = 64), marker(no_coverage)]
    def atomics {
        let i = gl_GlobalInvocationID.x
        atomicAdd(cnt[0], 1u)
        let old = atomicAdd(sum[0], 1.5)
        atomicMax(ext[0], int(i))
        atomicMin(ext[1], int(i))
        atomicOr(cnt[1], 1u << (i & 31u))
        atomicAnd(cnt[2], ~(1u << (i & 31u)))
        atomicXor(cnt[3], 1u)
        atomicExchange(cnt[4], i)
        atomicCompSwap(cnt[5], 0u, i)
        if (old < 0.0) {
            cnt[6] = 1u
        }
    }
}

//! a second `tab` of other values: the kernel's own takes a suffixed table name
def ctab_pick(k : uint) : float {
    let tab = fixed_array<float>(2.0, 4.0, 6.0, 8.0)
    return tab[k & 3u]
}

//! a let fixed-array of literals hoists to a __constant__ table; a var fixed array stays a local
class ConstTab {
    @ssbo @binding = 0 idx : array<uint>
    @ssbo @binding = 1 o : array<float>

    [cuda_kernel(name="consttab_cuda", local_size_x = 64), marker(no_coverage)]
    def consttab {
        let i = gl_GlobalInvocationID.x
        let tab = fixed_array<float>(0.5, 1.5, 2.5, 3.5)
        let itab = fixed_array<int>(1, 2, 3, 4, 5, 6, 7, 8, 9)
        var scratch : float[4]
        scratch[idx[i] & 3u] = tab[idx[i] & 3u]
        o[i] = scratch[0] + scratch[1] + scratch[2] + scratch[3] + float(itab[idx[i] % 9u]) + ctab_pick(idx[i])
    }
}

//! the 8/16-bit integer lattice: buffer elements, widening, the saturating narrows, the packed dots
class Lattice {
    @ssbo @binding = 0 bs : array<int8>
    @ssbo @binding = 1 us : array<uint16>
    @ssbo @binding = 2 b4 : array<byte4>
    @ssbo @binding = 3 u2 : array<ubyte2>
    @ssbo @binding = 4 ob : array<int8>
    @ssbo @binding = 5 o4 : array<byte4>
    @ssbo @binding = 6 s2 : array<ushort2>
    @ssbo @binding = 7 pk : array<uint>
    @ssbo @binding = 8 od : array<int>

    [cuda_kernel(name="lattice_cuda", local_size_x = 64), marker(no_coverage)]
    def lattice {
        let i = gl_GlobalInvocationID.x
        let w = int(bs[i]) * 3 + int(us[i])
        ob[i] = int8(w & 127)
        let w4 = int4(b4[i])
        o4[i] = byte4_sat((w4 * 40) + w4)
        let uw = uint2(u2[i])
        s2[i] = ushort2_sat(uw * 1000u)
        od[i] = sdot4(pk[i], pk[i] ^ 0x01020304u) + usdot4(pk[i], pk[i])
    }
}

//! pointer locals over members and pointer arithmetic
class Ptrs {
    @ssbo @binding = 0 src : array<float>
    @ssbo @binding = 1 dst : array<float>

    [cuda_kernel(name="ptrs_cuda", local_size_x = 64), marker(no_coverage)]
    def ptrs {
        let i = gl_GlobalInvocationID.x
        var p = unsafe(addr(src[i * 2u]))
        var q = unsafe(addr(dst[i]))
        let a = *p
        p = unsafe(p + 1)
        *q = a + *p
    }
}

//! two members viewing one binding through their own element types: every view read-only, the
//! owner written, the alias written - and a method reaching an aliased view; the float2 view reads
//! from element 128 up, the upper half of the buffer the float view writes below (a kernel reads no module global)
class Alias {
    @ssbo @binding = 0 wq : array<uint>
    @ssbo @binding = 0 wq4 : array<uint4>
    @ssbo @binding = 1 o : array<float>
    @ssbo @binding = 1 o2 : array<float2>
    @ssbo @binding = 2 p : array<uint>
    @ssbo @binding = 2 p4 : array<uint4>

    def pair_sum(i : uint) : float {
        let v = wq4[i / 4u]
        let t = o2[128u + i / 2u]
        return float(v.x + v.y + v.z + v.w) + t.x + t.y
    }

    [cuda_kernel(name="alias_cuda", local_size_x = 64), marker(no_coverage)]
    def alias {
        let i = gl_GlobalInvocationID.x
        o[i] = pair_sum(i) + float(wq[i])
        p4[i] = uint4(p[4u * i], p[4u * i + 1u], p[4u * i + 2u], p[4u * i + 3u]) + uint4(1u, 2u, 3u, 4u)
    }
}

struct Blk {
    qs : int16[8]
    sc : float
}

struct Meta {
    pos : uint
    cnt : uint
    blk : Blk
}

struct TagA {
    unused : int
}

[template(fmt), unused_argument(fmt)]
def tf_scale(fmt : TagA; x : uint) : uint => x * 3u

//! struct buffer elements (a fixed-array field, a nested struct), a struct local, a lane of a
//! vector by index read and written, a loop kept rolled, a [template] instance called by its base name
class Blocks {
    @ssbo @binding = 0 blk : array<Blk>
    @ssbo @binding = 1 meta : array<Meta>
    @ssbo @binding = 2 w4 : array<uint4>
    @ssbo @binding = 3 o : array<float>

    [cuda_kernel(name="blocks_cuda", local_size_x = 64), marker(no_coverage)]
    def blocks {
        let i = gl_GlobalInvocationID.x
        let b = blk[i]
        var acc = 0.0
        for [dont_unroll] (k in range(8)) {
            acc += float(b.qs[k])
        }
        let m = meta[i].blk
        let lane = w4[i][int(meta[i].pos & 3u)]
        var v = w4[i]
        v[int(meta[i].cnt & 3u)] = tf_scale(type<TagA>, lane)
        o[i] = acc * blk[i].sc + m.sc + float(meta[i].cnt) + float(v.x + v.y + v.z + v.w)
    }
}

//! the pack family: packHalf2x16 / unpackHalf2x16, unpack8 at both widths and signs, pack32
class Packs {
    @ssbo @binding = 0 f : array<float2>
    @ssbo @binding = 1 u : array<uint>
    @ssbo @binding = 2 o : array<float2>
    @ssbo @binding = 3 ob : array<int>
    @ssbo @binding = 4 ou : array<uint>

    [cuda_kernel(name="packs_cuda", local_size_x = 64), marker(no_coverage)]
    def packs {
        let i = gl_GlobalInvocationID.x
        let h = packHalf2x16(f[i])
        o[i] = unpackHalf2x16(h)
        let b4 = unpack8(int(u[i]))
        let ub4 = unpack8(u[i])
        let b2 = unpack8(int16(u[i] & 0xFFFFu))
        let ub2 = unpack8(uint16(u[i] >> 16u))
        ob[i] = pack32(b4) + int(b2.x) + int(b2.y)
        ou[i] = pack32(ub4) + uint(ub2.x) + uint(ub2.y)
    }
}

//! the KHR 16x16 tiles: the f16 loads in both layouts, the s8 pair in both, the three accumulators, the
//! f16 -> f32 convert, the stores in both layouts and the f16 store into pair staging
class Coop {
    @ssbo @binding = 0 a : array<float16>    //! A 16x16 row-major: (r, k) at r * 16 + k
    @ssbo @binding = 1 b : array<float16>    //! B 16x16 column-major: (k, n) at n * 16 + k
    @ssbo @binding = 2 o : array<float>      //! four 16x16 f32 tiles
    @ssbo @binding = 3 a8 : array<int8>      //! A 16x32 row-major
    @ssbo @binding = 4 b8 : array<int8>      //! B 32x16 column-major: (k, n) at n * 32 + k
    @ssbo @binding = 5 o32 : array<int>      //! two 16x16 s32 tiles
    @ssbo @binding = 6 a8t : array<int8>     //! A transposed: (c, r) at c * 16 + r - the column-major A read
    @ssbo @binding = 7 b8r : array<int8>     //! B row-major: (k, n) at k * 16 + n
    @workgroup sh : uint[128]                //! a 16x16 f16 tile as pairs, row stride 8

    [cuda_kernel(name="coop_cuda", local_size_x = 32), marker(no_coverage)]
    def coop {
        var ar, ac : coopmatA_f16_16x16
        var br, bc : coopmatB_f16_16x16
        coopmatLoad(ar, a, 0u, 16, 0)
        coopmatLoad(ac, a, 0u, 16, 1)
        coopmatLoad(bc, b, 0u, 16, 1)
        coopmatLoad(br, b, 0u, 16, 0)
        var c0 : coopmatAcc_f32_16x16
        c0 = coopmatMulAdd(ar, bc, c0)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(c0, o, 0, 16, 0)
        var c1 : coopmatAcc_f32_16x16
        c1 = coopmatMulAdd(ac, br, c1)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(c1, o, 256, 16, 1)
        var c2 : coopmatAcc_f16_16x16
        c2 = coopmatMulAdd(ar, bc, c2)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        var c2f : coopmatAcc_f32_16x16
        coopmatConvert(c2f, c2)
        coopmatStore(c2f, o, 512, 16, 0)
        coopmatStore(c2, sh, 0, 8, 0)
        var c0h : coopmatAcc_f16_16x16
        coopmatConvert(c0h, c0)
        coopmatStore(c0h, sh, 0, 8, 0)
        var a8t_ : coopmatA_s8_16x32
        var b8t_ : coopmatB_s8_32x16
        coopmatLoad(a8t_, a8, 0u, 32, 0)
        coopmatLoad(b8t_, b8, 0u, 32, 1)
        var s0 : coopmatAcc_s32_16x16
        s0 = coopmatMulAdd(a8t_, b8t_, s0)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(s0, o32, 0, 16, 0)
        var a8c : coopmatA_s8_16x32
        var b8r_ : coopmatB_s8_32x16
        coopmatLoad(a8c, a8t, 0u, 16, 1)
        coopmatLoad(b8r_, b8r, 0u, 16, 0)
        var s1 : coopmatAcc_s32_16x16
        s1 = coopmatMulAdd(a8c, b8r_, s1)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(s1, o32, 256, 16, 1)
        barrier()
        let lane = gl_SubgroupInvocationID
        for (j in range(4)) {
            let u = lane * 4u + uint(j)
            let v = unpackHalf2x16(sh[u])
            o[768u + 2u * u] = v.x
            o[768u + 2u * u + 1u] = v.y
        }
    }
}

[spirv_combine]
def cm2_max(a, b : float) : float => max(a, b)

[spirv_combine]
def cm2_add(a, b : float) : float => a + b

//! v + r - c x bias: the row and column reach the callback
[spirv_per_element]
def cm2_bias(r, c : uint; v : float; bias : float) : float => v + float(r) - float(c) * bias

//! the larger of the element and its coopmat extra's
[spirv_per_element, unused_argument(r, c)]
def cm2_pick(r, c : uint; v, o : float) : float => max(v, o)

//! the workgroup-scope tiles over four warps: a 64x64 f16 GEMM through the transposed B view, the
//! per-element, copy, scale, clamp, add, sub, Hadamard and reduce forms, the f16 accumulator, the
//! accumulator width converts both ways, the accumulator-to-A convert feeding a second product, a
//! filled B tile, the pad-clamped store
class Cm2 {
    @ssbo @binding = 0 a : array<float16>    //! A 64x64 row-major: (r, k) at r * 64 + k
    @ssbo @binding = 1 bt : array<float16>   //! B transposed: (n, k) at n * 64 + k
    @ssbo @binding = 2 c : array<float>      //! the worked product, rows 60..63 left as uploaded (the pad layout)
    @ssbo @binding = 3 o2 : array<float16>   //! the f16-accumulated product
    @ssbo @binding = 4 red : array<float>    //! [0, 4096) row max of c, [4096, 8192) its column sum, broadcast
    @ssbo @binding = 5 e : array<float>      //! P B, P the worked product as an f16 A tile
    @ssbo @binding = 6 rs : array<float>     //! P x ones: the row sums of P broadcast
    @ssbo @binding = 7 t : array<float>      //! ((c + cc) - cc) x itself
    @ssbo @binding = 8 narrowed : array<float16>   //! the worked product narrowed to an f16 accumulator
    @ssbo @binding = 9 widened : array<float>      //! the f16-accumulated product widened to an f32 accumulator

    [cuda_kernel(name="cm2_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2 {
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tlp : tensorLayout2DPad
        tensorLayoutCreate(tlp)
        tensorLayoutSetDimension(tlp, 60u, 64u)
        tensorLayoutSetStride(tlp, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var tvn : tensorView2D
        tensorViewCreate(tvn)
        var at : coopmatWgA_f16_64x64
        var btile : coopmatWgB_f16_64x64
        coopmatLoadTensor(at, a, 0u, tl, 0u, 64u, 0u, 64u)
        coopmatLoadTensor(btile, bt, 0u, tl, 0u, 64u, 0u, 64u, tv)
        var acc : coopmatWgAcc_f32_64x64
        acc = coopmatMulAdd(at, btile, acc)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        var acc16 : coopmatWgAcc_f16_64x64
        acc16 = coopmatMulAdd(at, btile, acc16)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStoreTensor(acc16, o2, 0u, tl, 0u, 64u, 0u, 64u)
        var wide : coopmatWgAcc_f32_64x64
        coopmatConvert(wide, acc16)
        coopmatStoreTensor(wide, widened, 0u, tl, 0u, 64u, 0u, 64u)
        coopmatPerElement(acc, acc, @@cm2_bias, 1.0)
        var cc : coopmatWgAcc_f32_64x64
        coopmatCopy(cc, acc)
        coopmatScale(cc, 2.0)
        coopmatPerElement(acc, acc, @@cm2_pick, cc)
        coopmatClamp(acc, -100.0, 100.0)
        var narrow : coopmatWgAcc_f16_64x64
        coopmatConvert(narrow, acc)
        coopmatStoreTensor(narrow, narrowed, 0u, tl, 0u, 64u, 0u, 64u)
        var tt : coopmatWgAcc_f32_64x64
        coopmatAdd(tt, acc, cc)
        coopmatSub(tt, tt, cc)
        coopmatMulElem(tt, tt, tt)
        coopmatStoreTensor(tt, t, 0u, tl, 0u, 64u, 0u, 64u)
        var rm : coopmatWgAcc_f32_64x64
        coopmatReduce(rm, acc, COOPMAT_REDUCE_ROW, @@cm2_max)
        coopmatStoreTensor(rm, red, 0u, tl, 0u, 64u, 0u, 64u)
        var cs : coopmatWgAcc_f32_64x64
        coopmatReduce(cs, acc, COOPMAT_REDUCE_COLUMN, @@cm2_add)
        coopmatStoreTensor(cs, red, 4096u, tl, 0u, 64u, 0u, 64u)
        var pa : coopmatWgA_f16_64x64
        coopmatConvert(pa, acc)
        var ev : coopmatWgAcc_f32_64x64
        ev = coopmatMulAdd(pa, btile, ev)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        var bk : coopmatWgB_f16_64x64
        coopmatLoadTensor(bk, a, 0u, tl, 0u, 64u, 0u, 64u, tvn)   // A's rows as B's k rows: the [k][n] store a plain view reads, the product through the transposing ldmatrix
        ev = coopmatMulAdd(pa, bk, ev)
        coopmatStoreTensor(ev, e, 0u, tl, 0u, 64u, 0u, 64u)
        var one : coopmatWgB_f16_64x64
        coopmatFill(one, 1.0)
        var rsum : coopmatWgAcc_f32_64x64
        rsum = coopmatMulAdd(pa, one, rsum)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStoreTensor(rsum, rs, 0u, tl, 0u, 64u, 0u, 64u)
        coopmatStoreTensor(acc, c, 0u, tlp, 0u, 64u, 0u, 64u)
    }
}

//! the flash tile's operand forms over four warps: an accumulator converted into an A tile ahead of the key loop (the
//! register A tile), f16 B tiles a tensor load fills a window a step inside it under both views (the prefetched f16 tiles),
//! the row reduce that makes the accumulators row-owned, and the f16 accumulator's scale and its packed add, sub and Hadamard
class Cm2Flash {
    @ssbo @binding = 0 q : array<float>      //! Q 64x64 row-major f32: (r, k) at r * 64 + k
    @ssbo @binding = 1 kh : array<float16>   //! K 256 keys x 64: (key, k) at key * 64 + k
    @ssbo @binding = 2 vh : array<float16>   //! V 256 keys x 64: (key, n) at key * 64 + n
    @ssbo @binding = 3 o : array<float>      //! (Q K^T) V over the 256 keys, 64x64 f32
    @ssbo @binding = 4 s16 : array<float16>  //! ((s / 2 + s / 2) - s / 2) x (s / 2) over the last window's scores, as an f16 accumulator
    @ssbo @binding = 5 rmax : array<float>   //! the last window's row max, broadcast over its 64x64

    [cuda_kernel(name="cm2flash_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2flash {
        var tlq : tensorLayout2DPad
        tensorLayoutCreate(tlq)
        tensorLayoutSetDimension(tlq, 64u, 64u)
        tensorLayoutSetStride(tlq, 64u, 1u)
        var tlk : tensorLayout2DPad
        tensorLayoutCreate(tlk)
        tensorLayoutSetDimension(tlk, 256u, 64u)
        tensorLayoutSetStride(tlk, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var qacc : coopmatWgAcc_f32_64x64
        coopmatLoadTensor(qacc, q, 0u, tlq, 0u, 64u, 0u, 64u)
        var qf : coopmatWgA_f16_64x64
        coopmatConvert(qf, qacc)
        var acc, s : coopmatWgAcc_f32_64x64
        var j = 0u
        while [dont_unroll] (j < 256u) {
            var kt : coopmatWgB_f16_64x64
            coopmatLoadTensor(kt, kh, 0u, tlk, j, 64u, 0u, 64u, tv)
            var sj : coopmatWgAcc_f32_64x64
            sj = coopmatMulAdd(qf, kt, sj)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
            coopmatCopy(s, sj)
            var pf : coopmatWgA_f16_64x64
            coopmatConvert(pf, sj)
            var vt : coopmatWgB_f16_64x64
            coopmatLoadTensor(vt, vh, 0u, tlk, j, 64u, 0u, 64u)
            acc = coopmatMulAdd(pf, vt, acc)
            j += 64u
        }
        var rm : coopmatWgAcc_f32_64x64
        coopmatReduce(rm, s, COOPMAT_REDUCE_ROW, @@cm2_max)
        coopmatStoreTensor(rm, rmax, 0u, tlq, 0u, 64u, 0u, 64u)
        var h : coopmatWgAcc_f16_64x64
        coopmatConvert(h, s)
        coopmatScale(h, 0.5)
        var t : coopmatWgAcc_f16_64x64
        coopmatAdd(t, h, h)
        coopmatSub(t, t, h)
        coopmatMulElem(t, t, h)
        coopmatStoreTensor(t, s16, 0u, tlq, 0u, 64u, 0u, 64u)
        coopmatStoreTensor(acc, o, 0u, tlq, 0u, 64u, 0u, 64u)
    }
}

struct FlashArgs {
    key_cols : uint   //! the key planes' column extent: 64 fills every 16-byte chunk, 60 leaves the prefetch's vector copy out
}

//! the flash tile's prefetched tiles in the other body order - both windows loaded ahead of both products, so V's load
//! leaves no group in flight (its product is the trip's last commit) - over a key extent the arguments set
class Cm2FlashLoadsFirst {
    @ssbo @binding = 0 q : array<float>      //! Q 64x64 row-major f32
    @ssbo @binding = 1 kh : array<float16>   //! K 256 keys x 64 at stride 64, `kw` columns of it in the layout
    @ssbo @binding = 2 vh : array<float16>   //! V the same
    @ssbo @binding = 3 o : array<float>      //! (Q K^T) V over the 256 keys, 64x64 f32
    @kargs ka : FlashArgs

    [cuda_kernel(name="cm2flash_loads_first_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2flash_loads_first {
        var tlq : tensorLayout2DPad
        tensorLayoutCreate(tlq)
        tensorLayoutSetDimension(tlq, 64u, 64u)
        tensorLayoutSetStride(tlq, 64u, 1u)
        var tlk : tensorLayout2DPad
        tensorLayoutCreate(tlk)
        tensorLayoutSetDimension(tlk, 256u, ka.key_cols)
        tensorLayoutSetStride(tlk, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var qacc : coopmatWgAcc_f32_64x64
        coopmatLoadTensor(qacc, q, 0u, tlq, 0u, 64u, 0u, 64u)
        var qf : coopmatWgA_f16_64x64
        coopmatConvert(qf, qacc)
        var acc : coopmatWgAcc_f32_64x64
        var j = 0u
        while [dont_unroll] (j < 256u) {
            var kt : coopmatWgB_f16_64x64
            coopmatLoadTensor(kt, kh, 0u, tlk, j, 64u, 0u, 64u, tv)
            var vt : coopmatWgB_f16_64x64
            coopmatLoadTensor(vt, vh, 0u, tlk, j, 64u, 0u, 64u)
            var sj : coopmatWgAcc_f32_64x64
            sj = coopmatMulAdd(qf, kt, sj)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
            var pf : coopmatWgA_f16_64x64
            coopmatConvert(pf, sj)
            acc = coopmatMulAdd(pf, vt, acc)
            j += 64u
        }
        coopmatStoreTensor(acc, o, 0u, tlq, 0u, 64u, 0u, 64u)
    }
}

//! the same 64x64 tiles over eight warps: more warps than fragment rows, so the accumulators stay column-owned - the row
//! reduce through its shared scratch and the accumulator-to-A convert under block barriers (the four-warp twin above runs
//! both warp-locally); its `bs` tile is a global view, so every A and shared B tile of this kernel stores k permuted
class Cm2W8 {
    @ssbo @binding = 0 a : array<float16>    //! A 64x64 row-major: (r, k) at r * 64 + k
    @ssbo @binding = 1 bt : array<float16>   //! B transposed: (n, k) at n * 64 + k
    @ssbo @binding = 2 red : array<float>    //! the row max of the product, broadcast
    @ssbo @binding = 3 e : array<float>      //! P B, P the product as an f16 A tile
    @ssbo @binding = 4 e2 : array<float>     //! A (A + 0.5 + 0.25 + B): [k][n] tile, the fills, the global view

    [cuda_kernel(name="cm2w8_cuda", local_size_x = 256, min_blocks = 2), marker(no_coverage)]
    def cm2w8 {
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var at : coopmatWgA_f16_64x64
        var btile : coopmatWgB_f16_64x64
        coopmatLoadTensor(at, a, 0u, tl, 0u, 64u, 0u, 64u)
        coopmatLoadTensor(btile, bt, 0u, tl, 0u, 64u, 0u, 64u, tv)
        var acc : coopmatWgAcc_f32_64x64
        acc = coopmatMulAdd(at, btile, acc)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        var rm : coopmatWgAcc_f32_64x64
        coopmatReduce(rm, acc, COOPMAT_REDUCE_ROW, @@cm2_max)
        coopmatStoreTensor(rm, red, 0u, tl, 0u, 64u, 0u, 64u)
        var pa : coopmatWgA_f16_64x64
        coopmatConvert(pa, acc)
        var ev : coopmatWgAcc_f32_64x64
        ev = coopmatMulAdd(pa, btile, ev)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStoreTensor(ev, e, 0u, tl, 0u, 64u, 0u, 64u)
        var bk : coopmatWgB_f16_64x64
        coopmatLoadTensor(bk, a, 0u, tl, 0u, 64u, 0u, 64u)   // A's rows as B's k rows: the [k][n] source a plain view reads
        var ev2 : coopmatWgAcc_f32_64x64
        ev2 = coopmatMulAdd(at, bk, ev2)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatFill(bk, 0.5)   // a shared fill off 1.0 stays a fill (the ones tile of the four-warp twin is the row sum)
        ev2 = coopmatMulAdd(at, bk, ev2)
        coopmatFill(btile, 0.25)   // the fill keeps the [n][k] tile shared
        ev2 = coopmatMulAdd(at, btile, ev2)
        var bs : coopmatWgB_f16_64x64
        coopmatLoadTensor(bs, bt, 0u, tl, 0u, 64u, 0u, 64u, tv)   // loaded under the transposed view and multiplied alone: a global view
        ev2 = coopmatMulAdd(at, bs, ev2)
        coopmatStoreTensor(ev2, e2, 0u, tl, 0u, 64u, 0u, 64u)
    }
}

struct DecBlk {
    q : int16[4]
}

//! the decode-in-load form: a block of four quants along k, scaled by the row's scale through a method
//! that reads a member buffer - the callback takes the block, its coordinate and the coordinate in it
class Cm2Dec {
    @ssbo @binding = 0 wq : array<DecBlk>    //! 64 rows x 16 blocks
    @ssbo @binding = 1 sc : array<float16>   //! a scale per row
    @ssbo @binding = 2 bt : array<float16>   //! B transposed, as Cm2's
    @ssbo @binding = 3 c : array<float>
    @workgroup wg_base : uint                //! the scale rows' base: a shared scalar the method reaches

    [spirv_decode]
    def decode(blk : DecBlk; bc, cib : uint2) : float16 => sc[wg_base + bc.x] * float16(float(int(blk.q[int(cib.y)])))

    [cuda_kernel(name="cm2dec_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2dec {
        if (gl_LocalInvocationID.x == 0u) {
            wg_base = 0u
        }
        barrier()
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 4u)
        tensorLayoutSetDimension(fla, 64u, 64u)
        tensorLayoutSetStride(fla, 16u, 1u)
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tlp : tensorLayout2DPad   // B's last four rows (n 60..63) sit past the bound: the view's clamped gather reads them as zero
        tensorLayoutCreate(tlp)
        tensorLayoutSetDimension(tlp, 60u, 64u)
        tensorLayoutSetStride(tlp, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var at : coopmatWgA_f16_64x64
        coopmatLoadTensorDecode(at, wq, 0u, fla, 0u, 64u, 0u, 64u, self.decode, true)
        var btile : coopmatWgB_f16_64x64
        coopmatLoadTensor(btile, bt, 0u, tlp, 0u, 64u, 0u, 64u, tv)
        var acc : coopmatWgAcc_f32_64x64
        acc = coopmatMulAdd(at, btile, acc)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStoreTensor(acc, c, 0u, tl, 0u, 64u, 0u, 64u)
    }
}

//! the product's left 32 columns over two k windows of 32: the decode-in-load inside a k loop, the view B tile reloaded
//! a window at a time
class Cm2DecK {
    @ssbo @binding = 0 wq : array<DecBlk>    //! 64 rows x 16 blocks
    @ssbo @binding = 1 sc : array<float16>   //! a scale per row
    @ssbo @binding = 2 bt : array<float16>   //! B transposed, as Cm2's
    @ssbo @binding = 3 c : array<float>
    @workgroup wg_base : uint

    [spirv_decode]
    def decode(blk : DecBlk; bc, cib : uint2) : float16 => sc[wg_base + bc.x] * float16(float(int(blk.q[int(cib.y)])))

    [cuda_kernel(name="cm2deck_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2deck {
        if (gl_LocalInvocationID.x == 0u) {
            wg_base = 0u
        }
        barrier()
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 4u)
        tensorLayoutSetDimension(fla, 64u, 64u)
        tensorLayoutSetStride(fla, 16u, 1u)
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var at : coopmatWgA_f16_64x32
        var btile : coopmatWgB_f16_32x32
        var acc : coopmatWgAcc_f32_64x32
        var k = 0u
        while (k < 64u) {
            coopmatLoadTensorDecode(at, wq, 0u, fla, 0u, 64u, k, 32u, self.decode)
            coopmatLoadTensor(btile, bt, 0u, tl, 0u, 32u, k, 32u, tv)
            acc = coopmatMulAdd(at, btile, acc)
            k += 32u
        }
        coopmatStoreTensor(acc, c, 0u, tl, 0u, 64u, 0u, 32u)   // the product's 32 columns into the 64-wide plane's left half
    }
}

struct RawBlk {
    q : int8[32]
}

//! the decode-in-load's pipelined form: a block of 32 bytes, one an element, two k windows of 32 over the 64-wide product -
//! the first window copies and decodes synchronously, the second finds its tile decoded past the first product; the
//! four-wide twin decodes a run four elements a call
class Cm2Raw {
    @ssbo @binding = 0 wq : array<RawBlk>    //! 64 rows x 2 blocks
    @ssbo @binding = 1 sc : array<float16>   //! a scale per row
    @ssbo @binding = 2 bt : array<float16>   //! B transposed, as Cm2's
    @ssbo @binding = 3 c : array<float>
    @workgroup wg_base : uint

    [spirv_decode]
    def decode(blk : RawBlk; bc, cib : uint2) : float16 => sc[wg_base + bc.x] * float16(float(int(blk.q[int(cib.y)])))

    [spirv_decode]
    def decode4(blk : RawBlk; bc, cib : uint2) : half4 {
        let s = float(sc[wg_base + bc.x])
        let k = int(cib.y)
        return half4(float4(s * float(int(blk.q[k])), s * float(int(blk.q[k + 1])), s * float(int(blk.q[k + 2])), s * float(int(blk.q[k + 3]))))
    }

    [cuda_kernel(name="cm2raw_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2raw {
        if (gl_LocalInvocationID.x == 0u) {
            wg_base = 0u
        }
        barrier()
        var fla : tensorLayout2D
        tensorLayoutCreate(fla)
        tensorLayoutSetBlockSize(fla, 1u, 32u)
        tensorLayoutSetDimension(fla, 64u, 64u)
        tensorLayoutSetStride(fla, 2u, 1u)
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var at : coopmatWgA_f16_64x32
        var btile : coopmatWgB_f16_32x32
        var acc : coopmatWgAcc_f32_64x32
        var k = 0u
        while (k < 64u) {
            coopmatLoadTensorDecode(at, wq, 0u, fla, 0u, 64u, k, 32u, self.decode, self.decode4)
            coopmatLoadTensor(btile, bt, 0u, tl, 0u, 32u, k, 32u, tv)
            acc = coopmatMulAdd(at, btile, acc)
            k += 32u
        }
        coopmatStoreTensor(acc, c, 0u, tl, 0u, 64u, 0u, 32u)
    }
}

//! the int8 workgroup tiles: an A tile of s8 rows and a transposed s8 B tile off int8 planes, the s32 product scaled per row
//! and column off the shared scale arrays into the f32 accumulator (coopmatScaleAcc), over two k windows with scales of
//! their own - the block-scaled int8 GEMM's step
class Cm2I8 {
    @ssbo @binding = 0 a8 : array<int8>     //! A 64x64 row-major s8
    @ssbo @binding = 1 b8 : array<int8>     //! B transposed: (n, k) at n * 64 + k
    @ssbo @binding = 2 rs : array<float>    //! two windows x 64 row scales
    @ssbo @binding = 3 cs : array<float>    //! two windows x 64 column scales
    @ssbo @binding = 4 c : array<float>
    @workgroup srs : float[128]
    @workgroup scs : float[128]

    [cuda_kernel(name="cm2i8_cuda", local_size_x = 128), marker(no_coverage)]
    def cm2i8 {
        let tid = gl_LocalInvocationID.x
        srs[tid] = rs[tid]
        scs[tid] = cs[tid]
        barrier()
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var facc : coopmatWgAcc_f32_64x64
        var k = 0u
        while (k < 64u) {
            var at : coopmatWgA_s8_64x32
            var bt : coopmatWgB_s8_32x64
            coopmatLoadTensor(at, a8, 0u, tl, 0u, 64u, k, 32u)
            coopmatLoadTensor(bt, b8, 0u, tl, 0u, 64u, k, 32u, tv)
            var sacc : coopmatWgAcc_s32_64x64
            sacc = coopmatMulAdd(at, bt, sacc)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
            coopmatScaleAcc(facc, sacc, srs, (k / 32u) * 64u, scs, (k / 32u) * 64u)
            k += 32u
        }
        coopmatStoreTensor(facc, c, 0u, tl, 0u, 64u, 0u, 64u)
    }
}

//! the CUDA-only tier over one warp: a 16x32 s8 A tile and a [n][k] 16x32 s8 B tile copied into shared memory by
//! cp.async (one through a pointer local over the shared array), their fragments through ldmatrix, the int8 product
//! scaled by the row and column scales into an f32 accumulator, the same product off fragments set word by word
//! through mma_frag_set, byte_perm, a named barrier under clock32, the
//! inline-PTX floor both ways, the f16 product through each transposing fragment load, and the accumulator's lane elements
class Intrin {
    @ssbo @binding = 0 a8 : array<uint4>     //! A 16x32 s8 row-major: row r at uint4 2r, 2r + 1
    @ssbo @binding = 1 b8 : array<uint4>     //! B as [n][k]: column n at uint4 2n, 2n + 1
    @ssbo @binding = 2 row_scales : array<float>
    @ssbo @binding = 3 col_scales : array<float>
    @ssbo @binding = 4 o : array<float>      //! two 16x16 landings: the scaled s8 product through ldmatrix, then through mma_frag_set
    @ssbo @binding = 5 misc : array<uint>    //! 32 byte_perm results, 32 clock monotonic flags, 32 asm results, 32 register-vector lane reads
    @ssbo @binding = 6 a16 : array<uint4>    //! a 16x16 f16 tile, row r at uint4 2r, 2r + 1: A as [m][k], or A^T read as [k][m]
    @ssbo @binding = 7 b16 : array<uint4>    //! a 16x16 f16 tile: B as [k][n], or read as [n][k]
    @ssbo @binding = 8 o16 : array<float>    //! four 16x16 landings: A x B (B through the transposing load), A^T x B^T (A through it), the scaled s8 product read back element by element, an accumulator set to its element indices
    @workgroup sa : uint4[32]
    @workgroup sb : uint4[32]
    @workgroup sa16 : uint4[32]
    @workgroup sb16 : uint4[32]

    [cuda_kernel(name="intrin_cuda", local_size_x = 32), marker(no_coverage)]
    def intrin {
        let lane = gl_SubgroupInvocationID
        var ps = unsafe(addr(sa[lane]))
        cp_async_16(ps, unsafe(addr(a8[lane])))
        cp_async_16(unsafe(addr(sb[lane])), unsafe(addr(b8[lane])))
        cp_async_commit()
        cp_async_wait(0)
        barrier()
        let mt = lane >> 3u
        let r = lane & 7u
        var fa : coopmatA_s8_16x32
        var fb : coopmatB_s8_32x16
        ldmatrix(fa, unsafe(addr(sa[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))   // (rows lo, k lo), (rows hi, k lo), (rows lo, k hi), (rows hi, k hi)
        ldmatrix(fb, unsafe(addr(sb[(r + 8u * (mt >> 1u)) * 2u + (mt & 1u)])))   // (n lo, k lo), (n lo, k hi), (n hi, k lo), (n hi, k hi)
        var s : coopmatAcc_s32_16x16
        s = coopmatMulAdd(fa, fb, s)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        let g = lane >> 2u
        let t = lane & 3u
        let rsc = float2(row_scales[g], row_scales[g + 8u])
        let csc = float4(col_scales[2u * t], col_scales[2u * t + 1u], col_scales[2u * t + 8u], col_scales[2u * t + 9u])
        var f : coopmatAcc_f32_16x16
        mma_scale_acc(f, s, rsc, csc)
        coopmatStore(f, o, 0, 16, 0)
        let ti = int(t)
        let rlo = sa[2u * g]          // A row g at k lo; its word t holds k 4t..4t+3
        let rlo_hi = sa[2u * g + 1u]
        let rhi = sa[2u * g + 16u]    // A row g + 8
        let rhi_hi = sa[2u * g + 17u]
        let clo = sb[2u * g]          // B column g at k lo, [n][k] as A's rows
        let clo_hi = sb[2u * g + 1u]
        let chi = sb[2u * g + 16u]
        let chi_hi = sb[2u * g + 17u]
        var ga : coopmatA_s8_16x32
        mma_frag_set(ga, 0, rlo[ti])      // (rows g, k lo), (rows g + 8, k lo), (rows g, k hi), (rows g + 8, k hi)
        mma_frag_set(ga, 1, rhi[ti])
        mma_frag_set(ga, 2, rlo_hi[ti])
        mma_frag_set(ga, 3, rhi_hi[ti])
        var gb : coopmatB_s8_32x16
        mma_frag_set(gb, 0, clo[ti])      // (cols g, k lo), (cols g, k hi), (cols g + 8, k lo), (cols g + 8, k hi)
        mma_frag_set(gb, 1, clo_hi[ti])
        mma_frag_set(gb, 2, chi[ti])
        mma_frag_set(gb, 3, chi_hi[ti])
        var gs : coopmatAcc_s32_16x16
        gs = coopmatMulAdd(ga, gb, gs)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        var gf : coopmatAcc_f32_16x16
        mma_scale_acc(gf, gs, rsc, csc)
        coopmatStore(gf, o, 256, 16, 0)
        misc[lane] = byte_perm(0x03020100u + lane, 0x8f0e0d0cu, 0x7654u + lane + (lane & 1u) * 0x8000u)
        let t0 = clock32()
        bar_sync(1u, 32u)
        let t1 = clock32()
        misc[32u + lane] = t1 - t0 < 0x80000000u ? 1u : 0u   // the counter moved forward (modulo its wrap)
        cuda_asm("membar.cta;")
        misc[64u + lane] = cuda_asm_value("add.u32 %0, %1, %2;", lane, 5u)
        let tv = uint4(lane * 4u, lane * 4u + 1u, lane * 4u + 2u, lane * 4u + 3u)   // a register vector read by a runtime lane: the select chain, not the store form
        misc[96u + lane] = tv[int(lane & 3u)]
        sa16[lane] = a16[lane]
        sb16[lane] = b16[lane]
        barrier()
        var ha : coopmatA_f16_16x16
        var hb : coopmatB_f16_16x16
        ldmatrix(ha, unsafe(addr(sa16[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))
        ldmatrix_trans(hb, unsafe(addr(sb16[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))
        var hf : coopmatAcc_f32_16x16
        hf = coopmatMulAdd(ha, hb, hf)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(hf, o16, 0, 16, 0)
        ldmatrix_trans(ha, unsafe(addr(sa16[(r + 8u * (mt >> 1u)) * 2u + (mt & 1u)])))
        ldmatrix(hb, unsafe(addr(sb16[(r + 8u * (mt >> 1u)) * 2u + (mt & 1u)])))
        var hg : coopmatAcc_f32_16x16
        hg = coopmatMulAdd(ha, hb, hg)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        coopmatStore(hg, o16, 256, 16, 0)
        for [unroll] (k in range(8)) {
            o16[512u + mma_acc_row(lane, k) * 16u + mma_acc_col(lane, k)] = mma_acc_get(f, k)
            mma_acc_set(hf, k, float(k))
        }
        coopmatStore(hf, o16, 768, 16, 0)
        f16_rows_scaled(lane, r, mt)
    }

    [spirv_inline]
    def f16_rows_scaled(lane, r, mt : uint) {
        var ha : coopmatA_f16_16x16
        var hb : coopmatB_f16_16x16
        ldmatrix(ha, unsafe(addr(sa16[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))
        ldmatrix_trans(hb, unsafe(addr(sb16[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))
        var hh : coopmatAcc_f16_16x16
        hh = coopmatMulAdd(ha, hb, hh)   // nolint:STYLE011 - MulAdd seeds from its own zero-filled tile
        mma_acc_scale_rows(hh, packHalf2x16(float2(0.5)), packHalf2x16(float2(2.0)))
        for [unroll] (k in range(8)) {
            o16[1024u + mma_acc_row(lane, k) * 16u + mma_acc_col(lane, k)] = mma_acc_get(hh, k)
        }
    }
}

//! the k-half s8 products and a wait on a word another party stores
class IntrinK16 {
    @ssbo @binding = 0 @readonly flag : array<uint>
    @ssbo @binding = 1 o : array<float>

    [cuda_kernel(name="intrin_k16_cuda", local_size_x = 32), marker(no_coverage)]
    def intrin_k16 {
        var n = 0u
        while (volatile_load(flag[0]) == 0u && n < 64u) {
            n++
        }
        let fa : coopmatA_s8_16x32
        let fb : coopmatB_s8_32x16
        var s : coopmatAcc_s32_16x16
        mma_k16_acc(s, fa, fb, 0)
        mma_k16_acc(s, fa, fb, 1)
        var f : coopmatAcc_f32_16x16
        mma_scale_acc(f, s, float2(1.0), float4(float(n)))
        coopmatStore(f, o, 0, 16, 0)
    }
}

//! the `IntrinFp4` fixture's section offsets: `xin` holds 128 e2m1 inputs, 64 UE4M3 inputs, then the product's sixteen column factors; `cvt_out` 64 e2m1 pair bytes, 64 UE4M3 codes, then the 256 words of the e2m1 pair's halves
let FP4_XIN_UE4M3 = 128u
let FP4_XIN_COL_FACTORS = 192u
let FP4_CV_UE4M3 = 64u
let FP4_CV_F16X2 = 128u   //! the e2m1 pair's halves, a word a byte value: all 256 of them, eight a lane
let FP4_CV_E4M3 = 384u    //! the e4m3 pair's halves, a word a byte value `b` paired with `255 - b`: every code in both bytes
let FP8_CV_E4M3 = 64u     //! the `IntrinFp8` fixture's e4m3 pair words in `cvt_out`, past its 64 UE4M3 codes
let FP4_O_F16 = 512u      //! the f16 product's 16x16 landing in `o`: fragments set from converted e4m3 pairs

//! element (`i`, `k`)'s e4m3 code in the f16 product's tiles: a magnitude in [0.5, 2), the sign alternating, so sixteen products sum exactly in a float
def fp8_tile_code(i, k, mul, add : uint) : uint => (0x30u + ((i * mul + k * add) & 15u)) | (((i + k) & 1u) << 7u)

//! the tile's codes at `k` and `k + 1` as the pair `cvt_e4m3x2_f16x2` reads
def fp8_tile_pair(i, k, mul, add : uint) : uint => fp8_tile_code(i, k, mul, add) | (fp8_tile_code(i, k + 1u, mul, add) << 8u)

let FP4_MX_WORDS = 16u   //! the scale-word planes' second region: a row's or column's UE8M0 pair for the k64, byte i the k32 block i

//! the FP4 tensor rung over one warp: a 16x64 e2m1 A tile and a [n][k] 16x64 e2m1 B tile through cp.async and ldmatrix, the
//! block-scaled product under a UE4M3 scale word a row and a column (the k16 strips' four codes), the same product off
//! fragments set word by word through mma_frag_set, and the two conversions over a sweep the CPU bodies answer
class IntrinFp4 {
    @ssbo @binding = 0 a4 : array<uint4>      //! A 16x64 e2m1 row-major: row r at uint4 2r, 2r + 1, nibble k of the row's 32 bytes element k
    @ssbo @binding = 1 b4 : array<uint4>      //! B as [n][k]: column n at uint4 2n, 2n + 1
    @ssbo @binding = 2 a_scale_words : array<uint>   //! a row's four UE4M3 scale codes, byte i the k16 strip i
    @ssbo @binding = 3 b_scale_words : array<uint>   //! a column's
    @ssbo @binding = 4 o : array<float>       //! three 16x16 landings: the product through ldmatrix, through mma_frag_set, then the f16 product at `FP4_O_F16`
    @ssbo @binding = 5 xin : array<float>     //! the conversion sweep's inputs and the column factors, at the `FP4_XIN_*` offsets
    @ssbo @binding = 6 cvt_out : array<uint>  //! the conversions' codes, the UE4M3 ones from `FP4_CV_UE4M3`, the pair's halves from `FP4_CV_F16X2`
    @ssbo @binding = 7 o_mx : array<float>    //! the 16x16 product under the UE8M0 form: the scale words past `FP4_MX_WORDS` hold a row's two k32 codes
    @ssbo @binding = 8 marks : array<uint8>   //! a byte a lane: a uint8 literal's store
    @workgroup sa : uint4[32]
    @workgroup sb : uint4[32]

    [cuda_kernel(name="intrin_fp4_cuda", local_size_x = 32), marker(no_coverage)]
    def intrin_fp4 {
        let lane = gl_SubgroupInvocationID
        cp_async_16(unsafe(addr(sa[lane])), unsafe(addr(a4[lane])))
        cp_async_16(unsafe(addr(sb[lane])), unsafe(addr(b4[lane])))
        cp_async_commit()
        cp_async_wait(0)
        barrier()
        let mt = lane >> 3u
        let r = lane & 7u
        var fa : coopmatA_e2m1_16x64
        var fb : coopmatB_e2m1_64x16
        ldmatrix(fa, unsafe(addr(sa[(r + 8u * (mt & 1u)) * 2u + (mt >> 1u)])))
        ldmatrix(fb, unsafe(addr(sb[(r + 8u * (mt >> 1u)) * 2u + (mt & 1u)])))
        let g = lane >> 2u
        var f : coopmatAcc_f32_16x16
        mma_block_scaled(f, fa, fb, a_scale_words[g + 8u * (lane & 1u)], b_scale_words[g], b_scale_words[8u + g])
        let t = lane & 3u
        let cols = float4(xin[FP4_XIN_COL_FACTORS + 2u * t], xin[FP4_XIN_COL_FACTORS + 1u + 2u * t], xin[FP4_XIN_COL_FACTORS + 8u + 2u * t], xin[FP4_XIN_COL_FACTORS + 9u + 2u * t])
        mma_scale_cols(f, cols)
        coopmatStore(f, o, 0, 16, 0)
        let ti = int(t)
        let rlo = sa[2u * g]          // A row g at k lo; its word t holds elements 8t..8t+7
        let rlo_hi = sa[2u * g + 1u]
        let rhi = sa[2u * g + 16u]    // A row g + 8
        let rhi_hi = sa[2u * g + 17u]
        let clo = sb[2u * g]          // B column g at k lo, [n][k] as A's rows
        let clo_hi = sb[2u * g + 1u]
        let chi = sb[2u * g + 16u]
        let chi_hi = sb[2u * g + 17u]
        var ga : coopmatA_e2m1_16x64
        mma_frag_set(ga, 0, rlo[ti])
        mma_frag_set(ga, 1, rhi[ti])
        mma_frag_set(ga, 2, rlo_hi[ti])
        mma_frag_set(ga, 3, rhi_hi[ti])
        var gb : coopmatB_e2m1_64x16
        mma_frag_set(gb, 0, clo[ti])
        mma_frag_set(gb, 1, clo_hi[ti])
        mma_frag_set(gb, 2, chi[ti])
        mma_frag_set(gb, 3, chi_hi[ti])
        var gf : coopmatAcc_f32_16x16
        mma_block_scaled(gf, ga, gb, a_scale_words[g + 8u * (lane & 1u)], b_scale_words[g], b_scale_words[8u + g])
        mma_scale_cols(gf, cols)
        coopmatStore(gf, o, 256, 16, 0)
        var fm : coopmatAcc_f32_16x16
        mma_block_scaled_mx(fm, fa, fb, a_scale_words[FP4_MX_WORDS + g + 8u * (lane & 1u)], b_scale_words[FP4_MX_WORDS + g], b_scale_words[FP4_MX_WORDS + 8u + g])
        coopmatStore(fm, o_mx, 0, 16, 0)
        cvt_out[lane] = cvt_e2m1x2(xin[2u * lane], xin[2u * lane + 1u])
        cvt_out[32u + lane] = cvt_e2m1x2(xin[64u + 2u * lane], xin[64u + 2u * lane + 1u])
        cvt_out[FP4_CV_UE4M3 + lane] = cvt_ue4m3(xin[FP4_XIN_UE4M3 + lane])
        cvt_out[FP4_CV_UE4M3 + 32u + lane] = cvt_ue4m3(xin[FP4_XIN_UE4M3 + 32u + lane])
        for [unroll] (k in range(8)) {
            cvt_out[FP4_CV_F16X2 + lane * 8u + uint(k)] = cvt_e2m1x2_f16x2(lane * 8u + uint(k))
        }
        for [unroll] (k in range(8)) {
            let code = lane * 8u + uint(k)
            cvt_out[FP4_CV_E4M3 + code] = cvt_e4m3x2_f16x2(code | ((255u - code) << 8u))
        }
        let hg = lane >> 2u
        let ht = lane & 3u
        var ha : coopmatA_f16_16x16
        mma_frag_set(ha, 0, cvt_e4m3x2_f16x2(fp8_tile_pair(hg, 2u * ht, 5u, 3u)))
        mma_frag_set(ha, 1, cvt_e4m3x2_f16x2(fp8_tile_pair(hg + 8u, 2u * ht, 5u, 3u)))
        mma_frag_set(ha, 2, cvt_e4m3x2_f16x2(fp8_tile_pair(hg, 8u + 2u * ht, 5u, 3u)))
        mma_frag_set(ha, 3, cvt_e4m3x2_f16x2(fp8_tile_pair(hg + 8u, 8u + 2u * ht, 5u, 3u)))
        var hb : coopmatB_f16_16x16
        mma_frag_set(hb, 0, cvt_e4m3x2_f16x2(fp8_tile_pair(hg, 2u * ht, 7u, 5u)))
        mma_frag_set(hb, 1, cvt_e4m3x2_f16x2(fp8_tile_pair(hg, 8u + 2u * ht, 7u, 5u)))
        mma_frag_set(hb, 2, cvt_e4m3x2_f16x2(fp8_tile_pair(hg + 8u, 2u * ht, 7u, 5u)))
        mma_frag_set(hb, 3, cvt_e4m3x2_f16x2(fp8_tile_pair(hg + 8u, 8u + 2u * ht, 7u, 5u)))
        let hzero : coopmatAcc_f32_16x16
        let hf = coopmatMulAdd(ha, hb, hzero)
        coopmatStore(hf, o, int(FP4_O_F16), 16, 0)
        marks[lane] = 0x5Au8
    }
}

//! the FP8 converts alone, on every card: the UE4M3 codes of the `IntrinFp4` sweep's inputs, then the halves of every e4m3 code in both bytes
class IntrinFp8 {
    @ssbo @binding = 0 xin : array<float>     //! the `IntrinFp4` sweep's inputs, the UE4M3 ones from `FP4_XIN_UE4M3`
    @ssbo @binding = 1 cvt_out : array<uint>  //! 64 UE4M3 codes, then from `FP8_CV_E4M3` the 256 pair words `IntrinFp4` lands at `FP4_CV_E4M3`

    [cuda_kernel(name="intrin_fp8_cuda", local_size_x = 32), marker(no_coverage)]
    def intrin_fp8 {
        let lane = gl_SubgroupInvocationID
        cvt_out[lane] = cvt_ue4m3(xin[FP4_XIN_UE4M3 + lane])
        cvt_out[32u + lane] = cvt_ue4m3(xin[FP4_XIN_UE4M3 + 32u + lane])
        for [unroll] (k in range(8)) {
            let code = lane * 8u + uint(k)
            cvt_out[FP8_CV_E4M3 + code] = cvt_e4m3x2_f16x2(code | ((255u - code) << 8u))
        }
    }
}

//! the float exchange the kernel vocabulary does not declare: the emitter lowers every atomic by name
def private atomicExchange(var mem : float&; value : float) : float {
    let old = mem
    mem = value
    return old
}

def pin_peek(p : float const?) : float => *p

//! the entry override, a float exchange, the unroll count hint, a constant urange loop, a member written only through a
//! swizzle, a member read only through a helper's const-pointee parameter
class Pins {
    @ssbo @binding = 0 f : array<float>
    @ssbo @binding = 1 v4 : array<float4>
    @ssbo @binding = 2 src : array<float>

    [cuda_kernel(name="pins_cuda", entry="pins_entry", local_size_x = 64), marker(no_coverage)]
    def pins {
        let i = gl_GlobalInvocationID.x
        let old = atomicExchange(f[i], 2.5)
        var acc = old + pin_peek(unsafe(addr(src[i])))
        for [unroll_count=5] (j in range(int(i & 15u))) {
            acc += float(j)
        }
        for (k in urange(2u, 9u)) {
            acc += float(k)
        }
        v4[i].x = acc
    }
}

//! the gate's contract: every kind the emitter records, one line per construct kind
def public declared_cuda_census : table<string> {   // nolint:STYLE038 - one flat literal per construct kind; the census contract IS this list
    return <- {
        "call.pack32.char4.int",
        "call.pack32.uchar4.uint",
        "call.packHalf2x16",
        "call.unpack8.int.char4",
        "call.unpack8.short.char2",
        "call.unpack8.uint.uchar4",
        "call.unpack8.ushort.uchar2",
        "call.unpackHalf2x16",
        "call.coopmatAdd.wg.f32",
        "call.coopmatAdd.wg.f16x2",
        "call.coopmatClamp.wg.f32",
        "call.coopmatConvert.wg.f16.f32",
        "call.coopmatConvert.wg.f32.A",
        "call.coopmatConvert.wg.f32.A.reg",
        "call.coopmatConvert.wg.f32.A.warp",
        "call.coopmatConvert.wg.f32.f16",
        "call.coopmatCopy.wg",
        "call.coopmatFill.wg.ones",
        "call.coopmatFill.wg.shared",
        "call.coopmatLoadTensor.A.f16.half",
        "call.coopmatLoadTensor.A.f16.half.kp",
        "call.coopmatLoadTensor.A.s8.char.raw",
        "call.coopmatLoadTensor.B.s8.char.t.raw",
        "call.coopmatLoadTensor.B.f16.half.gv.t",
        "call.coopmatLoadTensor.B.f16.half.kn",
        "call.coopmatLoadTensor.B.f16.half.kn.kp",
        "call.coopmatLoadTensor.B.f16.half.t",
        "call.coopmatLoadTensor.B.f16.half.t.kp",
        "call.coopmatLoadTensor.B.f16.half.t.prefetch",
        "call.coopmatLoadTensor.B.f16.half.kn.prefetch",
        "call.coopmatLoadTensor.C.f32.float",
        "call.coopmatLoadTensorDecode.A",
        "call.coopmatLoadTensorDecode.A.raw",
        "call.coopmatLoadTensorDecode.v4",
        "call.coopmatMulAdd.wg.f16.f16",
        "call.coopmatMulAdd.wg.f16.f32",
        "call.coopmatMulAdd.wg.f16.f32.areg",
        "call.coopmatMulAdd.wg.rowsum",
        "call.coopmatMulAdd.wg.s8.s32",
        "call.coopmatMulElem.wg.f32",
        "call.coopmatMulElem.wg.f16x2",
        "call.coopmatPerElement.wg.f32",
        "call.coopmatReduce.wg.col.f32",
        "call.coopmatReduce.wg.row.f32",
        "call.coopmatReduce.wg.row.f32.warp",
        "call.coopmatScale.wg.f32",
        "call.coopmatScale.wg.f16",
        "call.coopmatScaleAcc.wg",
        "call.coopmatStoreTensor.C.f16.half",
        "call.coopmatStoreTensor.C.f32.float",
        "call.coopmatSub.wg.f32",
        "call.coopmatSub.wg.f16x2",
        "call.tensorLayoutCreate",
        "call.tensorLayoutCreate.pad",
        "call.tensorLayoutSetBlockSize",
        "call.tensorLayoutSetDimension",
        "call.tensorLayoutSetStride",
        "call.tensorViewCreate",
        "call.tensorViewCreate.t",
        "cvt.f32.f16",
        "cvt.i16.i32",
        "prelude.cm2",
        "stmt.var.wg_ones",
        "stmt.var.wg_areg",
        "stmt.var.wg_shared",
        "stmt.var.wg_shared.dbl",
        "stmt.var.wg_shared.prefetch",
        "stmt.var.wg_shared.ring",
        "stmt.var.wg_shared.reuse",
        "stmt.var.wg_view",
        "ufn.param.hidden_shared_scalar",
        "call.coopmatConvert.f16.f32",
        "call.coopmatConvert.f32.f16",
        "call.coopmatLoad.A.f16.col",
        "call.coopmatLoad.A.f16.row",
        "call.coopmatLoad.A.s8.col",
        "call.coopmatLoad.A.s8.row",
        "call.coopmatLoad.B.f16.col",
        "call.coopmatLoad.B.f16.row",
        "call.coopmatLoad.B.s8.col",
        "call.coopmatLoad.B.s8.row",
        "call.coopmatMulAdd.f16.f16",
        "call.coopmatMulAdd.f16.f32",
        "call.coopmatMulAdd.s8.s32",
        "call.coopmatStore.C.f16.row",
        "call.coopmatStore.C.f32.col",
        "call.coopmatStore.C.f32.row",
        "call.coopmatStore.C.s32.col",
        "call.coopmatStore.C.s32.row",
        "prelude.coopmat",
        "ctor.u32v",
        "cvt.i16.f32",
        "cvt.i32.u32",
        "cvt.u32.u16",
        "cvt.u32.i16",
        "cvt.u8.u32",
        "decl.elem_struct",
        "expr.field.struct",
        "expr.index.vector",
        "expr.index.vector.mem",
        "expr.index.vector.store",
        "param.buffer_alias",
        "param.buffer_alias_const",
        "param.buffer_alias_const_aliased",
        "param.buffer_const_aliased",
        "ufn.param.hidden_buffer_const_aliased",
        "call.atomicAdd.f32",
        "call.atomicAdd.u32",
        "call.atomicAnd.u32",
        "call.atomicCompSwap.u32",
        "call.atomicExchange.f32",
        "call.atomicExchange.u32",
        "call.atomicMax.i32",
        "call.atomicMin.i32",
        "call.atomicOr.u32",
        "call.atomicXor.u32",
        "call.barrier",
        "call.bar_sync",
        "call.byte_perm",
        "call.clock32",
        "call.cp_async_16",
        "call.cp_async_commit",
        "call.cp_async_wait",
        "call.cuda_asm.0",
        "call.cuda_asm_value.2",
        "call.ldmatrix.A.s8",
        "call.ldmatrix.B.s8",
        "call.mma_frag_set.A.s8",
        "call.mma_frag_set.B.s8",
        "call.mma_frag_set.A.e2m1",
        "call.mma_frag_set.B.e2m1",
        "call.mma_frag_set.A.f16",
        "call.mma_frag_set.B.f16",
        "call.ldmatrix.A.f16",
        "call.ldmatrix.B.f16",
        "call.ldmatrix_trans.A.f16",
        "call.ldmatrix_trans.B.f16",
        "call.mma_acc_get",
        "call.mma_acc_set",
        "call.mma_acc_scale_rows",
        "call.mma_acc_row",
        "call.mma_acc_col",
        "call.mma_scale_acc",
        "call.mma_k16_acc",
        "call.volatile_load",
        "call.ldmatrix.A.e2m1",
        "call.ldmatrix.B.e2m1",
        "call.mma_block_scaled",
        "call.mma_block_scaled_mx",
        "call.mma_scale_cols",
        "call.cvt_e2m1x2",
        "call.cvt_e2m1x2_f16x2",
        "call.cvt_ue4m3",
        "call.cvt_e4m3x2_f16x2",
        "expr.addr.global",
        "expr.addr.shared",
        "stmt.call_intrinsic",
        "call.bitcast.f32.u32",
        "call.bitcast.i32.f32",
        "call.bitcast.u32.f32",
        "call.math.abs.f32",
        "call.math.abs.f32v",
        "call.math.abs.i32",
        "call.math.atan.f32",
        "call.math.atan2.f32",
        "call.math.ceil.f32",
        "call.math.clamp.f32",
        "call.math.clamp.f32v",
        "call.math.clamp.i32",
        "call.math.cos.f32",
        "call.math.exp.f32",
        "call.math.exp.f32v",
        "call.math.exp2.f32",
        "call.math.floor.f32",
        "call.math.fmod.f32",
        "call.math.log.f32",
        "call.math.log2.f32",
        "call.math.mad.f32",
        "call.math.mad.f32v",
        "call.math.max.f32",
        "call.math.max.i32",
        "call.math.min.f32",
        "call.math.min.f32v",
        "call.math.min.i32",
        "call.math.pow.f32",
        "call.math.round.f32",
        "call.math.rsqrt.f32",
        "call.math.saturate.f32",
        "call.math.sin.f32",
        "call.math.sqrt.f32",
        "call.math.sqrt.f32v",
        "call.math.tanh.f32",
        "call.memory_barrier_buffer",
        "call.memory_barrier_shared",
        "call.method",
        "call.sdot4",
        "call.subgroupAdd.f32",
        "call.subgroupAll",
        "call.subgroupAny",
        "call.subgroupBroadcast.f32",
        "call.subgroupBroadcastFirst.f32",
        "call.subgroupClusteredAdd.f32",
        "call.subgroupElect",
        "call.subgroupMax.f32",
        "call.subgroupMin.f32",
        "call.subgroupShuffle.f32",
        "call.subgroupShuffleXor.f32",
        "call.usdot4",
        "call.user",
        "const.bool",
        "const.f32v",
        "const.float",
        "const.float16",
        "const.i32v",
        "const.int",
        "const.u32v",
        "const.uint",
        "const.uint8",
        "ctor.f32",
        "ctor.f32v",
        "ctor.splat.f32v",
        "cvt.f16.f32",
        "cvt.f16v.f32v",
        "cvt.f32.u32",
        "cvt.f32v.f16v",
        "cvt.f32v.i32v",
        "cvt.i32.f32",
        "cvt.i32.i8",
        "cvt.i32v.f32v",
        "ctor.i32v",
        "cvt.i8.i32",
        "cvt.i8v.i32v",
        "cvt.u16.i32",
        "cvt.u32.f32",
        "cvt.u32.i32",
        "cvt.u8v.u32v",
        "cvt_sat.i32v.i8v",
        "cvt_sat.u32v.u16v",
        "decl.kargs_struct",
        "decl.method",
        "decl.ptr.global",
        "decl.ptr.shared",
        "decl.shared",
        "decl.shared_array",
        "decl.user_fn",
        "expr.builtin.gl_GlobalInvocationID",
        "expr.builtin.gl_LocalInvocationID",
        "expr.builtin.gl_LocalInvocationIndex",
        "expr.builtin.gl_NumSubgroups",
        "expr.builtin.gl_NumWorkGroups",
        "expr.builtin.gl_SubgroupID",
        "expr.builtin.gl_SubgroupInvocationID",
        "expr.builtin.gl_SubgroupSize",
        "expr.builtin.gl_WorkGroupID",
        "expr.builtin.gl_WorkGroupSize",
        "expr.deref",
        "expr.index",
        "expr.member",
        "expr.member.kargs",
        "expr.swizzle",
        "expr.swizzle.multi",
        "expr.var",
        "expr.global_const",
        "kernel_sig",
        "kernel_sig.launch_bounds",
        "kernel_sig.launch_bounds.min_blocks",
        "op.add.f16",
        "op.add.f32",
        "op.add.f32.rn",
        "op.add.f32v",
        "op.add.i32",
        "op.add.i32v",
        "op.add.u32",
        "op.add.u32v",
        "op.add_assign.f16",
        "op.add_assign.f32",
        "op.add_assign.f32.rn",
        "op.add_assign.f32v",
        "op.add_assign.i32",
        "op.add_assign.u32",
        "op.band.i32",
        "op.band.i32v",
        "op.band.u32",
        "op.band_assign.u32",
        "op.bnot.i32",
        "op.bnot.u32",
        "op.bor.i32",
        "op.bor.i32v",
        "op.bor.u32",
        "op.bor_assign.u32",
        "op.bxor.i32",
        "op.bxor.i32v",
        "op.bxor.u32",
        "op.bxor_assign.u32",
        "op.div.f16",
        "op.div.f32",
        "op.div.f32.rn",
        "op.div.f32v",
        "op.div.i32",
        "op.div.i32v",
        "op.div.u32",
        "op.div_assign.f32",
        "op.div_assign.f32.rn",
        "op.div_assign.u32",
        "op.eq.f32",
        "op.eq.f32v",
        "op.eq.i32",
        "op.eq.u32",
        "op.ge.f32",
        "op.ge.i32",
        "op.ge.u32",
        "op.gt.f16",
        "op.gt.f32",
        "op.gt.i32",
        "op.gt.u32",
        "op.land",
        "op.le.f32",
        "op.le.i32",
        "op.le.u32",
        "op.lnot",
        "op.lor",
        "op.lt.f16",
        "op.lt.f32",
        "op.lt.i32",
        "op.lt.u32",
        "op.mod.f32",
        "op.mod.i32",
        "op.mod.u32",
        "op.mod_assign.f32",
        "op.mod_assign.u32",
        "op.mul.f16",
        "op.mul.f32",
        "op.mul.f32.rn",
        "op.mul.f32v",
        "op.mul.i32",
        "op.mul.i32v",
        "op.mul.u32",
        "op.mul.u32v",
        "op.mul_assign.f32",
        "op.mul_assign.f32.rn",
        "op.mul_assign.u32",
        "op.ne.f32",
        "op.ne.f32v",
        "op.ne.i32",
        "op.ne.u32",
        "op.neg.f16",
        "op.neg.f32",
        "op.neg.f32v",
        "op.neg.i32",
        "op.neg.i32v",
        "op.postdec",
        "op.postinc",
        "op.predec",
        "op.preinc",
        "op.ptr_add",
        "op.select",
        "op.shl.i32",
        "op.shl.i32v",
        "op.shl.u32",
        "op.shl_assign.u32",
        "op.shr.i32",
        "op.shr.u32",
        "op.shr_assign.u32",
        "op.sub.f16",
        "op.sub.f32",
        "op.sub.f32.rn",
        "op.sub.f32v",
        "op.sub.i32",
        "op.sub.i32v",
        "op.sub.u32",
        "op.sub_assign.f32",
        "op.sub_assign.f32.rn",
        "op.sub_assign.u32",
        "param.buffer",
        "param.buffer_const",
        "param.builtin.gl_GlobalInvocationID",
        "param.builtin.gl_LocalInvocationID",
        "param.builtin.gl_LocalInvocationIndex",
        "param.builtin.gl_NumSubgroups",
        "param.builtin.gl_NumWorkGroups",
        "param.builtin.gl_SubgroupID",
        "param.builtin.gl_SubgroupInvocationID",
        "param.builtin.gl_SubgroupSize",
        "param.builtin.gl_WorkGroupID",
        "param.builtin.gl_WorkGroupSize",
        "param.kargs",
        "preamble",
        "prelude.half",
        "decl.elem_struct.kargs",
        "call.math.abs.i64",
        "call.math.clamp.i64",
        "call.math.clamp.u64",
        "call.math.max.i64",
        "call.math.max.u64",
        "call.math.min.i64",
        "call.math.min.u64",
        "const.int64",
        "const.int64.min",
        "const.uint64",
        "cvt.f32.i64",
        "cvt.f32.u64",
        "cvt.i32.i64",
        "cvt.i32.u64",
        "cvt.i64.f32",
        "cvt.i64.i32",
        "cvt.i64.u32",
        "cvt.i64.u64",
        "cvt.i64.u8",
        "cvt.u32.i64",
        "cvt.u32.u64",
        "cvt.u32.u8",
        "cvt.u64.f32",
        "cvt.u64.i64",
        "cvt.u64.u32",
        "cvt.u64.u8",
        "cvt.u8.i64",
        "cvt.u8.u64",
        "op.add.i64",
        "op.add.u64",
        "op.add_assign.i64",
        "op.add_assign.u64",
        "op.band.i64",
        "op.band.u64",
        "op.band_assign.i64",
        "op.band_assign.u64",
        "op.bnot.i64",
        "op.bnot.u64",
        "op.bor.i64",
        "op.bor.u64",
        "op.bor_assign.i64",
        "op.bor_assign.u64",
        "op.bxor.i64",
        "op.bxor.u64",
        "op.bxor_assign.i64",
        "op.bxor_assign.u64",
        "op.div.i64",
        "op.div.u64",
        "op.div_assign.i64",
        "op.div_assign.u64",
        "op.eq.i64",
        "op.eq.u64",
        "op.ge.i64",
        "op.ge.u64",
        "op.gt.i64",
        "op.gt.u64",
        "op.le.i64",
        "op.le.u64",
        "op.lt.i64",
        "op.lt.u64",
        "op.mod.i64",
        "op.mod.u64",
        "op.mod_assign.i64",
        "op.mod_assign.u64",
        "op.mul.i64",
        "op.mul.u64",
        "op.mul_assign.i64",
        "op.mul_assign.u64",
        "op.ne.i64",
        "op.ne.u64",
        "op.neg.i64",
        "op.shl.i64",
        "op.shl.u64",
        "op.shl_assign.i64",
        "op.shl_assign.u64",
        "op.shr.i64",
        "op.shr.u64",
        "op.shr_assign.i64",
        "op.shr_assign.u64",
        "op.sub.i64",
        "op.sub.u64",
        "op.sub_assign.i64",
        "op.sub_assign.u64",
        "prelude.wide_int",
        "prelude.no_fast_math",
        "stmt.assign",
        "stmt.break",
        "stmt.call_atomic",
        "stmt.call_method",
        "stmt.call_user",
        "stmt.continue",
        "stmt.elif",
        "stmt.else",
        "stmt.for",
        "stmt.for.unroll",
        "stmt.if",
        "stmt.let",
        "stmt.let.const_table",
        "stmt.let.const_table.renamed",
        "stmt.pdl_wait",
        "stmt.return",
        "stmt.return_value",
        "stmt.var",
        "stmt.var.array",
        "stmt.var.zero",
        "stmt.while",
        "ufn.param.buffer",
        "ufn.param.buffer_const",
        "ufn.param.hidden_buffer",
        "ufn.param.hidden_buffer_const",
        "ufn.param.hidden_builtin",
        "ufn.param.hidden_kargs",
        "ufn.param.hidden_shared",
        "ufn.param.ptr",
        "ufn.param.ptr_const",
        "ufn.param.ref",
        "ufn.param.shared",
        "ufn.param.shared_const",
        "ufn.param.struct_cref",
        "ufn.param.value"
    }
}

def public all_cuda_censuses : array<string> {
    return <- [mul_ab_cuda_census, axpy_cuda_census, uarith_cuda_census, iarith_cuda_census, farith_cuda_census,
        precise_cuda_census, nofastmath_cuda_census, vecarith_cuda_census, control_cuda_census, mathcalls_cuda_census, reduce_cuda_census, halfarith_cuda_census,
        userfns_cuda_census, atomics_cuda_census, consttab_cuda_census, lattice_cuda_census, ptrs_cuda_census,
        alias_cuda_census, blocks_cuda_census, packs_cuda_census, coop_cuda_census, cm2_cuda_census, cm2flash_cuda_census, cm2flash_loads_first_cuda_census, cm2w8_cuda_census,
        cm2dec_cuda_census, cm2deck_cuda_census, cm2raw_cuda_census, cm2i8_cuda_census, intrin_cuda_census, intrin_fp4_cuda_census, intrin_fp8_cuda_census,
        intrin_k16_cuda_census, diverge_cuda_census, pins_cuda_census, pvkid_cuda_census, pbkid_cuda_census, wide_cuda_census,
        far_index_cuda_census, wide_ops_cuda_census]
}

//! `min_cc`: the lowest compute capability whose NVRTC target compiles the text, 0 for every card
def public all_cuda_texts : array<tuple<name : string; text : string; entry : string; min_cc : int>> {
    return <- [(name = "mul_ab", text = mul_ab_cuda, entry = mul_ab_cuda_entry, min_cc = 0),
        (name = "axpy", text = axpy_cuda, entry = axpy_cuda_entry, min_cc = 0),
        (name = "pvkid", text = pvkid_cuda, entry = pvkid_cuda_entry, min_cc = 0),
        (name = "pbkid", text = pbkid_cuda, entry = pbkid_cuda_entry, min_cc = 0),
        (name = "uarith", text = uarith_cuda, entry = uarith_cuda_entry, min_cc = 0),
        (name = "iarith", text = iarith_cuda, entry = iarith_cuda_entry, min_cc = 0),
        (name = "farith", text = farith_cuda, entry = farith_cuda_entry, min_cc = 0),
        (name = "wide", text = wide_cuda, entry = wide_cuda_entry, min_cc = 0),
        (name = "far_index", text = far_index_cuda, entry = far_index_cuda_entry, min_cc = 0),
        (name = "wide_ops", text = wide_ops_cuda, entry = wide_ops_cuda_entry, min_cc = 0),
        (name = "precise", text = precise_cuda, entry = precise_cuda_entry, min_cc = 0),
        (name = "nofastmath", text = nofastmath_cuda, entry = nofastmath_cuda_entry, min_cc = 0),
        (name = "vecarith", text = vecarith_cuda, entry = vecarith_cuda_entry, min_cc = 0),
        (name = "control", text = control_cuda, entry = control_cuda_entry, min_cc = 0),
        (name = "mathcalls", text = mathcalls_cuda, entry = mathcalls_cuda_entry, min_cc = 0),
        (name = "reduce", text = reduce_cuda, entry = reduce_cuda_entry, min_cc = 0),
        (name = "halfarith", text = halfarith_cuda, entry = halfarith_cuda_entry, min_cc = 0),
        (name = "userfns", text = userfns_cuda, entry = userfns_cuda_entry, min_cc = 0),
        (name = "atomics", text = atomics_cuda, entry = atomics_cuda_entry, min_cc = 0),
        (name = "consttab", text = consttab_cuda, entry = consttab_cuda_entry, min_cc = 0),
        (name = "lattice", text = lattice_cuda, entry = lattice_cuda_entry, min_cc = 0),
        (name = "ptrs", text = ptrs_cuda, entry = ptrs_cuda_entry, min_cc = 0),
        (name = "alias", text = alias_cuda, entry = alias_cuda_entry, min_cc = 0),
        (name = "blocks", text = blocks_cuda, entry = blocks_cuda_entry, min_cc = 0),
        (name = "packs", text = packs_cuda, entry = packs_cuda_entry, min_cc = 80),
        (name = "coop", text = coop_cuda, entry = coop_cuda_entry, min_cc = 80),
        (name = "cm2", text = cm2_cuda, entry = cm2_cuda_entry, min_cc = 80),
        (name = "cm2flash", text = cm2flash_cuda, entry = cm2flash_cuda_entry, min_cc = 80),
        (name = "cm2flash_loads_first", text = cm2flash_loads_first_cuda, entry = cm2flash_loads_first_cuda_entry, min_cc = 80),
        (name = "cm2w8", text = cm2w8_cuda, entry = cm2w8_cuda_entry, min_cc = 80),
        (name = "cm2dec", text = cm2dec_cuda, entry = cm2dec_cuda_entry, min_cc = 80),
        (name = "cm2deck", text = cm2deck_cuda, entry = cm2deck_cuda_entry, min_cc = 80),
        (name = "cm2raw", text = cm2raw_cuda, entry = cm2raw_cuda_entry, min_cc = 80),
        (name = "cm2i8", text = cm2i8_cuda, entry = cm2i8_cuda_entry, min_cc = 80),
        (name = "intrin", text = intrin_cuda, entry = intrin_cuda_entry, min_cc = 80),
        (name = "intrin_fp4", text = intrin_fp4_cuda, entry = intrin_fp4_cuda_entry, min_cc = 120),
        (name = "intrin_fp8", text = intrin_fp8_cuda, entry = intrin_fp8_cuda_entry, min_cc = 0),
        (name = "intrin_k16", text = intrin_k16_cuda, entry = intrin_k16_cuda_entry, min_cc = 80),
        (name = "diverge", text = diverge_cuda, entry = diverge_cuda_entry, min_cc = 0),
        (name = "pins", text = pins_cuda, entry = pins_cuda_entry, min_cc = 0)]
}
