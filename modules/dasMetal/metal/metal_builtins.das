options gen2
options indenting = 4

// Metal-only builtin surface on top of the shared shader lingua franca (the spirv_builtins
// pattern: re-export the shared compute IDs + barrier(), add what only this backend speaks).
// All declarations are AST markers: the emitter lowers references/calls by NAME; the stub
// bodies exist so the same kernel method compiles and runs on the CPU. The simd stubs are
// IDENTITY functions — that is the degenerate-but-valid width-1 simdgroup semantics, so a CPU
// replay that sets gl_SubgroupSize = 1u and gl_SubgroupInvocationID = 0u stays exact.

module metal_builtins shared public

require daslib/shader_lingua_franca public
require daslib/math_bits   // uint_bits_to_float — the tensor-op CPU stubs decode bf16/f16 halfwords
require daslib/f16_cvt

// ===== compute builtins =====
// The subgroup IDs (gl_Subgroup* — KHR_shader_subgroup spellings) live in shader_lingua_franca
// (shared): dasSpirv speaks them too, and both emitters lower the same names.

// ===== loop shaping =====
// ===== simdgroup reductions + shuffles (Metal spellings — the Metal value-add) =====
// simd_sum(v): sum of v across the simdgroup's active lanes.
[unused_argument(v), sideeffects] def public simd_sum(v : auto(TT)) : TT => v

//! simd_max(v): maximum of v across the simdgroup's active lanes.
[unused_argument(v), sideeffects] def public simd_max(v : auto(TT)) : TT => v

// simd_shuffle(v, lane): v from the given absolute lane. Reading an inactive lane is undefined —
// keep shuffles in simdgroup-uniform control flow and select the edge cases on the VALUE after.
[unused_argument(lane), sideeffects] def public simd_shuffle(v : auto(TT); lane : uint) : TT => v

// simd_shuffle_up/_down(v, delta): v from lane - delta / lane + delta (NOT wrapping — the result
// is undefined for lanes whose source falls outside the simdgroup).
[unused_argument(delta), sideeffects] def public simd_shuffle_up(v : auto(TT); delta : uint) : TT =>
    v
[unused_argument(delta), sideeffects] def public simd_shuffle_down(v : auto(TT); delta : uint) : TT =>
    v

// simd_shuffle_xor(v, mask): v from lane ^ mask (the butterfly primitive; always in range).
[unused_argument(mask), sideeffects] def public simd_shuffle_xor(v : auto(TT); mask : uint) : TT =>
    v

// ===== simdgroup_matrix 8x8 tiles (Metal spellings; reference bodies = CPU semantics) =====
// The reference structs hold a row-major 8x8 tile; every op below is the FULL cooperative tile
// operation per call (on GPU all lanes of a simdgroup execute it together; the width-1 CPU replay
// does the whole tile each call — idempotent, so sequential replay stays a valid oracle for
// kernels whose sgmat calls sit in simdgroup-uniform flow). The emitter lowers by NAME; on GPU
// these are the opaque hardware tile types — reaching into `.data` inside a kernel fails closed.

struct public simdgroup_float8x8 {
    data : float[64]
}

struct public simdgroup_half8x8 {
    data : float16[64]
}

def public make_filled_simdgroup_float8x8(v : float) : simdgroup_float8x8 {
    var m : simdgroup_float8x8
    for (k in range(64)) {
        m.data[k] = v
    }
    return m
}

def public make_filled_simdgroup_half8x8(v : float16) : simdgroup_half8x8 {
    var m : simdgroup_half8x8
    for (k in range(64)) {
        m.data[k] = v
    }
    return m
}

// simdgroup_load(m, src, offset, stride): the 8x8 tile whose (r, c) element is
// src[offset + r*stride + c]. `src` is untyped so one spelling covers @ssbo array<T> (device)
// and @workgroup T[N] (threadgroup) sources; the element type must match the matrix.
def public simdgroup_load(var m : simdgroup_float8x8; src; offset : uint; stride : uint) {
    for (r in range(8)) {
        for (c in range(8)) {
            m.data[r * 8 + c] = unsafe(src[int(offset) + r * int(stride) + c])   // pointer-source instantiations index through a das pointer
        }
    }
}

def public simdgroup_load(var m : simdgroup_half8x8; src; offset : uint; stride : uint) {
    for (r in range(8)) {
        for (c in range(8)) {
            m.data[r * 8 + c] = unsafe(src[int(offset) + r * int(stride) + c])   // pointer-source instantiations index through a das pointer
        }
    }
}

// The transpose-flag overloads: with transpose == true the (r, c) element is
// src[offset + c*stride + r] — MSL's transpose_matrix argument. Lets a GEMM stage its B tile
// ROW-major (contiguous threadgroup writes) and transpose at the simdgroup load instead of
// paying strided staging stores.
def public simdgroup_load(var m : simdgroup_float8x8; src; offset : uint; stride : uint; transpose : bool) {
    for (r in range(8)) {
        for (c in range(8)) {
            m.data[r * 8 + c] = unsafe(src[int(offset) + (transpose ? c * int(stride) + r : r * int(stride) + c)])
        }
    }
}

def public simdgroup_load(var m : simdgroup_half8x8; src; offset : uint; stride : uint; transpose : bool) {
    for (r in range(8)) {
        for (c in range(8)) {
            m.data[r * 8 + c] = unsafe(src[int(offset) + (transpose ? c * int(stride) + r : r * int(stride) + c)])
        }
    }
}

// tg_store_half4(dst, idx, v): dst[idx..idx+3] = half4(v) as ONE aligned vector store into a
// float16 @workgroup array (idx % 4 == 0 — 8-byte alignment). The staging-loop sugar: four
// scalar threadgroup stores collapse to one instruction on the GPU; the reference body is the
// exact elementwise equivalent.
def public tg_store_half4(var dst; idx : uint; v : float4) {
    dst[int(idx)] = float16(v.x)
    dst[int(idx) + 1] = float16(v.y)
    dst[int(idx) + 2] = float16(v.z)
    dst[int(idx) + 3] = float16(v.w)
}

// tg_copy_half8(dst, idx, src, live): dst[idx..idx+7] = the eight
// device halves at src as ONE 16-byte word into a float16 @workgroup
// array, zeros where `live` is false (idx % 8 == 0, src 16-byte
// aligned). A staging copy's turn: the halves cross as bits, no
// conversion.
def public tg_copy_half8(var dst; idx : uint; src : float16 const?; live : bool) {
    for (j in range(8)) {
        dst[int(idx) + j] = live ? unsafe(src[j]) : float16(0.0)
    }
}

// tg_store_float4(dst, idx, v): the float twin — one aligned float4 vector store into a float
// @workgroup array (idx % 4 == 0 — 16-byte alignment).
def public tg_store_float4(var dst; idx : uint; v : float4) {
    dst[int(idx)] = v.x
    dst[int(idx) + 1] = v.y
    dst[int(idx) + 2] = v.z
    dst[int(idx) + 3] = v.w
}

// simdgroup_store(m, dst, offset, stride): the tile back out — @ssbo (device) or @workgroup
// (threadgroup) destinations, the latter writing the tile into a staged slab.
def public simdgroup_store(m : simdgroup_float8x8; var dst; offset : uint; stride : uint) {
    for (r in range(8)) {
        for (c in range(8)) {
            dst[int(offset) + r * int(stride) + c] = m.data[r * 8 + c]
        }
    }
}

def public simdgroup_store(m : simdgroup_half8x8; var dst; offset : uint; stride : uint) {
    for (r in range(8)) {
        for (c in range(8)) {
            dst[int(offset) + r * int(stride) + c] = m.data[r * 8 + c]
        }
    }
}

// sgmat_to_half(d, s): per-element f32 -> f16 narrowing of a simdgroup accumulator (RNE both
// tiers). simdgroup_store is same-type-only, so half stores of float accumulators route here.
def public sgmat_to_half(var d : simdgroup_half8x8; s : simdgroup_float8x8) {
    for (k in range(64)) {
        d.data[k] = float16(s.data[k])
    }
}

//! one q8_0 32-block of two weight rows against two token rows:
//! float4(q0 . x0, q0 . x1, q1 . x0, q1 . x1), unscaled
[unused_argument(lane), arch(at="../ARCHITECTURE.md#sgmma-q8-blk2")]
def public sgmma_q8_blk2(wq; q0, q1 : uint; x; x0, x1 : uint; lane : uint) : float4 {
    var r = float4(0.0)
    for (k in range(32)) {
        let a = float(wq[int(q0) + k])
        let b = float(wq[int(q1) + k])
        let u = x[int(x0) + k]
        let v = x[int(x1) + k]
        r += float4(a * u, a * v, b * u, b * v)
    }
    return r
}

// simdgroup_multiply_accumulate(d, a, b, c): d = a*b + c. d may alias c (each element is read
// before its slot is written). The mixed overload is the GEMM workhorse: f16 operand tiles into
// f32 accumulators — an f16 product is exact in f32, matching the hardware's widened MAC.
def public simdgroup_multiply_accumulate(var d : simdgroup_float8x8; a, b, c : simdgroup_float8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = c.data[r * 8 + cc]
            for (k in range(8)) {
                acc += a.data[r * 8 + k] * b.data[k * 8 + cc]
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

def public simdgroup_multiply_accumulate(var d : simdgroup_half8x8; a, b, c : simdgroup_half8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = c.data[r * 8 + cc]
            for (k in range(8)) {
                acc += a.data[r * 8 + k] * b.data[k * 8 + cc]
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

def public simdgroup_multiply_accumulate(var d : simdgroup_float8x8; a, b : simdgroup_half8x8; c : simdgroup_float8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = c.data[r * 8 + cc]
            for (k in range(8)) {
                acc += float(a.data[r * 8 + k]) * float(b.data[k * 8 + cc])
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

// the f32-B/f16-A operand mix (llama.cpp's quant mul_mm shape: float activation tiles against
// half dequantized-weight tiles) — MSL accepts mixed operand element types on Apple silicon
def public simdgroup_multiply_accumulate(var d : simdgroup_float8x8; a : simdgroup_float8x8; b : simdgroup_half8x8; c : simdgroup_float8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = c.data[r * 8 + cc]
            for (k in range(8)) {
                acc += a.data[r * 8 + k] * float(b.data[k * 8 + cc])
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

def public simdgroup_multiply_accumulate(var d : simdgroup_float8x8; a : simdgroup_half8x8; b : simdgroup_float8x8; c : simdgroup_float8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = c.data[r * 8 + cc]
            for (k in range(8)) {
                acc += float(a.data[r * 8 + k]) * b.data[k * 8 + cc]
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

// simdgroup_multiply(d, a, b): d = a*b.
def public simdgroup_multiply(var d : simdgroup_float8x8; a, b : simdgroup_float8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = 0.0
            for (k in range(8)) {
                acc += a.data[r * 8 + k] * b.data[k * 8 + cc]
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

def public simdgroup_multiply(var d : simdgroup_half8x8; a, b : simdgroup_half8x8) {
    for (r in range(8)) {
        for (cc in range(8)) {
            var acc = 0.0h
            for (k in range(8)) {
                acc += a.data[r * 8 + k] * b.data[k * 8 + cc]
            }
            d.data[r * 8 + cc] = acc
        }
    }
}

// ===== Metal-4 tensor ops (MTLTensor / mpp::tensor_ops::matmul2d) =====
// Statement-form cooperative GEMM markers: on the GPU the MSL emitter replaces each call with
// tensor_inline views + a matmul2d op (see msl_emit); the bodies below are the CPU-replay
// reference. All threads must reach the call convergently (cooperative op); the stubs compute
// the full tile once (thread 0) since replay threads run independently.
// Layout contract (NT, the engine's panels): A = activations, m rows x kk, row stride lda;
// W = weights, n output cols x kk, row stride ldw; C = m x n, row stride ldc, OVERWRITTEN.
// m/n/sgs (tile rows, tile cols, cooperating simdgroups) must be call-site constants.

//! f32 activations x bf16 weights -> f32 tile (raw bf16 halfwords in `w`). The float16-A
//! overload streams a converted half panel — the emitter picks the operand type by the
//! activation pointer's pointee, same contract as tmm2d_q8u_f32.
[unused_argument(sgs), sideeffects]
def public tmm2d_f32_bf16_f32(m, n, sgs : uint; a : auto(TA) const?; lda : uint; w : uint16 const?; ldw : uint; var c : float?; ldc : uint; kk : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var acc = 0.0
                for (k in range(int(kk))) {
                    acc += float(a[r * int(lda) + k]) * uint_bits_to_float(uint(w[j * int(ldw) + k]) << 16u)
                }
                c[r * int(ldc) + j] = acc
            }
        }
    }
}

//! f32/f16 activations x DEVICE f16 weights -> f32 tile: the all-device form (no threadgroup
//! staging, no barriers — the tg-staged operand tax does not apply). W is a pre-dequantized
//! half panel (n cols x kk, row stride ldw). The float16-A overload streams a half panel;
//! the emitter picks the operand type by the activation pointer's pointee.
[unused_argument(sgs), sideeffects]
def public tmm2d_f16w_f32(m, n, sgs : uint; a : auto(TA) const?; lda : uint; w : float16 const?; ldw : uint; var c : float?; ldc : uint; kk : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var acc = 0.0
                for (k in range(int(kk))) {
                    acc += float(a[r * int(lda) + k]) * float(w[j * int(ldw) + k])
                }
                c[r * int(ldc) + j] = acc
            }
        }
    }
}

//! Q8xQ8 tile with the per-32-block scale fold (exact int32 accumulate per block, then
//! facc += float(iacc) * as[r][b] * ws[j][b] — the dot_q8q8 contract). Scale row strides in
//! ELEMENTS (blocks): as at a + r*lda_s, ws at w + j*ldw_s.
[unused_argument(sgs), sideeffects]
def public tmm2d_q8_f32(m, n, sgs : uint; aq : int8 const?; lda : uint; asf : float const?; lda_s : uint; wq : int8 const?; ldw : uint; wsf : float const?; ldw_s : uint; var c : float?; ldc : uint; kk : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        let nb = int(kk) / 32
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var facc = 0.0
                for (b in range(nb)) {
                    var iacc = 0
                    for (k in range(32)) {
                        iacc += int(aq[r * int(lda) + b * 32 + k]) * int(wq[j * int(ldw) + b * 32 + k])
                    }
                    facc += float(iacc) * asf[r * int(lda_s) + b] * wsf[j * int(ldw_s) + b]
                }
                c[r * int(ldc) + j] = facc
            }
        }
    }
}

//! The wscale_f16 twin of tmm2d_q8_f32: weight scales are raw binary16 halfwords.
[unused_argument(sgs), sideeffects]
def public tmm2d_q8_f16s(m, n, sgs : uint; aq : int8 const?; lda : uint; asf : float const?; lda_s : uint; wq : int8 const?; ldw : uint; wsf : uint16 const?; ldw_s : uint; var c : float?; ldc : uint; kk : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        let nb = int(kk) / 32
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var facc = 0.0
                for (b in range(nb)) {
                    var iacc = 0
                    for (k in range(32)) {
                        iacc += int(aq[r * int(lda) + b * 32 + k]) * int(wq[j * int(ldw) + b * 32 + k])
                    }
                    facc += float(iacc) * asf[r * int(lda_s) + b] * f16_to_f32(uint(wsf[j * int(ldw_s) + b]))
                }
                c[r * int(ldc) + j] = facc
            }
        }
    }
}

//! Interleaved-q8_0 W blocks x RAW f32 activations (the production MulMm dataflow). `wsh` is the
//! blob's f16-scale view at the tile's first block (row j chunk b scale at (j*ldwb+b)*17); `wqb`
//! the byte view pre-offset to that block's quants (+2 done by the caller). `ldwb` = W row stride
//! in BLOCKS (kk/32 for a full row; larger under split-K). W scale folded between f32 chunks.
[unused_argument(sgs), sideeffects]
def public tmm2d_q8b_f32(m, n, sgs : uint; wsh : float16 const?; wqb : int8 const?; a : float const?; lda : uint; var c : float?; ldc : uint; kk : uint; ldwb : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        let nb = int(kk) / 32
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var facc = 0.0
                for (b in range(nb)) {
                    let blk = j * int(ldwb) + b
                    var ch = 0.0
                    for (k in range(32)) {
                        ch += a[r * int(lda) + b * 32 + k] * float(wqb[blk * 34 + k])
                    }
                    facc += ch * float(wsh[blk * 17])
                }
                c[r * int(ldc) + j] = facc
            }
        }
    }
}

//! Interleaved-q8_0 W x RAW f32 activations, upstream-geometry walk: the emitter dequantizes
//! the W tile into `wt` (an n*bk @workgroup float16 scratch, scale folded AT STAGING) per staged-K
//! chunk, streams activations straight from device memory, and holds ONE multiply_accumulate
//! cooperative C across the whole K loop. Same blob views and arg meanings as tmm2d_q8b_f32;
//! `tid` is the caller's gl_LocalInvocationIndex (the staging stride). The CPU replay mirrors
//! the f16 rounding of the staged dequant so conformance stays exact on f16-exact fixtures.
//! `bk` (call-site constant 32/64/128) is the resident staging footprint: 64 needs an
//! n*72-half `wt`, 128 (64-deep double-buffered) an n*144-half `wt`.
[unused_argument(sgs, wt, tid, bk), sideeffects]
def public tmm2d_q8u_f32(m, n, sgs : uint; wt; wsh : float16 const?; wqb : int8 const?; a : auto(TA) const?; lda : uint; var c : float?; ldc : uint; kk : uint; ldwb : uint; tid : uint; bk : uint = 32u) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        let nb = int(kk) / 32
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var facc = 0.0
                for (b in range(nb)) {
                    let blk = j * int(ldwb) + b
                    let ws = float(wsh[blk * 17])
                    var ch = 0.0
                    for (k in range(32)) {
                        ch += float(a[r * int(lda) + b * 32 + k]) * float(float16(float(wqb[blk * 34 + k]) * ws))
                    }
                    facc += ch
                }
                c[r * int(ldc) + j] = facc
            }
        }
    }
}


// ===== staged-tile cooperative GEMM protocol (begin / step / store) =====
// For kernels that DEQUANT-stage weight/activation tiles into @workgroup float16 (mx4 LUT,
// k-quant sub-scales): stage a FLAT row-major [rows][kk] tile pair per K-chunk, then step.
// `acc` is an m*n float @workgroup (or local) scratch — the CPU-replay accumulator; on GPU the
// emitter keys a persistent cooperative tensor to the acc VARIABLE and never touches the array.
// The op is built in multiply_accumulate mode, so each step's run() accumulates into that
// persistent tensor directly (default-mode run() overwrites — that mode is not used here).

def private tmm2d_zero_acc(var acc; m, n : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    for (i in range(int(m * n))) {
        acc[i] = 0.0
    }
}

//! acc[r][j] (+)= sum_k a[r*lda + k] * b[j*ldb + k] (b[k*ldb + j] when natural_b), k < kk; overwrites unless accumulate.
def private tmm2d_acc_step(var acc; a; lda : uint; b; ldb : uint; natural_b, accumulate : bool; m, n, kk : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    let bk = natural_b ? int(ldb) : 1
    let bj = natural_b ? 1 : int(ldb)
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                var facc = 0.0
                for (k in range(int(kk))) {
                    facc += float(a[r * int(lda) + k]) * float(b[j * bj + k * bk])
                }
                if (accumulate) {
                    acc[r * int(n) + j] += facc
                } else {
                    acc[r * int(n) + j] = facc
                }
            }
        }
    }
}

//! begin: zero the accumulator. m/n/sgs/kk must be call-site constants (kk = chunk K width).
[unused_argument(sgs, kk), sideeffects]
def public tmm2d_tg_begin(var acc; m, n, sgs, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! step: acc[r][j] += ta[r][k] * tb[j][k] over one staged chunk — ta flat [m][kk] f16,
//! tb flat [n][kk] f16, both row-major. Call between the same barriers the staging uses.
[sideeffects]
def public tmm2d_tg_step(var acc; ta; tb; m, n, kk : uint) {
    tmm2d_acc_step(acc, ta, kk, tb, kk, false, true, m, n, kk)
}

//! One whole tile matmul into THREADGROUP float scratch (fused attention's score tile):
//! so[r][j] = sum_k ta[r*kk+k] * tb[j*kk+k], overwrite — ta flat [m][kk] f16, tb [n][kk] f16.
[unused_argument(sgs), sideeffects]
def public tmm2d_tile_tg(ta; tb; var so; m, n, sgs, kk : uint) {
    tmm2d_acc_step(so, ta, kk, tb, kk, false, false, m, n, kk)
}

//! Per-row scale of the held accumulator: acc[r][j] *= f[r] — the online-softmax rescale and
//! the final 1/sum share this primitive.
[sideeffects]
def public tmm2d_tg_rowscale(var acc; f; m, n : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    for (r in range(int(m))) {
        for (j in range(int(n))) {
            acc[r * int(n) + j] *= float(unsafe(f[r]))   // nolint:STYLE024,LINT019 — f is a tile array or a device pointer; the pointer index needs it
        }
    }
}

//! begin, deva flavor: the accumulator's LEFT operand is a device stream (activations read
//! straight from device memory), only the right tile is threadgroup-staged f16. `a` is a TYPE
//! WITNESS: the GPU destination tensor's layout is parameterized by the A element type, so the
//! begin must see the same pointer the steps will stream — float or float16 picks the operand
//! type (a float A operand keeps matmul2d off the native half x half path).
[unused_argument(a, sgs, kk), sideeffects]
def public tmm2d_tg_begin_deva(var acc; a : auto(TA) const?; m, n, sgs, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}


//! step, deva flavor: acc[r][j] += a[r*lda + k] * tb[j][k] over one K-chunk — `a` points at
//! the chunk's first activation (device f32 or f16, row stride lda), tb flat [n][ldb] f16
//! staged, where ldb mirrors the emitter: 72-half padded rows for a kk=64 tile, kk otherwise.
[sideeffects]
def public tmm2d_tg_step_deva(var acc; a : auto(TA) const?; lda : uint; tb; m, n, kk : uint) {
    let ldb = kk == 64u ? 72u : kk
    tmm2d_acc_step(acc, a, lda, tb, ldb, false, true, m, n, kk)
}


//! begin, nt flavor: the step's B tile is staged NATURAL [kk][n] (transpose_right=false on
//! the GPU op) — V-style operands land with coalesced row copies, no transpose gather.
[unused_argument(sgs, kk), sideeffects]
def public tmm2d_tg_begin_nt(var acc; m, n, sgs, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! step, nt flavor: acc[r][j] += ta[r][k] * tb[k][j] — ta flat [m][kk] f16, tb flat [kk][n] f16.
[sideeffects]
def public tmm2d_tg_step_nt(var acc; ta; tb; m, n, kk : uint) {
    tmm2d_acc_step(acc, ta, kk, tb, n, true, true, m, n, kk)
}

//! begin, deva+nt flavor: A streams from device f32, the step's B tile staged NATURAL [kk][n].
[unused_argument(sgs, kk), sideeffects]
def public tmm2d_tg_begin_devant(var acc; m, n, sgs, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! step, deva+nt flavor: acc[r][j] += a[r*lda + k] * tb[k][n] — a device f32 at the chunk's
//! first element (row stride lda), tb flat [kk][n] f16.
[sideeffects]
def public tmm2d_tg_step_devant(var acc; a : float const?; lda : uint; tb; m, n, kk : uint) {
    tmm2d_acc_step(acc, a, lda, tb, n, true, true, m, n, kk)
}

//! begin, devab flavor: BOTH operands are device float16 streams - nothing is staged, and the
//! reduction width is the step's own run-time `kk`.
[unused_argument(sgs), sideeffects]
def public tmm2d_tg_begin_devab(var acc; m, n, sgs : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! step, devab flavor: acc[r][j] += a[r*lda + k] * b[j*ldb + k] for k < kk - B in the weight
//! layout, one row an output column.
[sideeffects]
def public tmm2d_tg_step_devab(var acc; a : float16 const?; lda : uint; b : float16 const?; ldb : uint; m, n, kk : uint) {
    tmm2d_acc_step(acc, a, lda, b, ldb, false, true, m, n, kk)
}

//! begin, devab+nt flavor: both operands device float16, the step's B in its NATURAL layout.
[unused_argument(sgs), sideeffects]
def public tmm2d_tg_begin_devabnt(var acc; m, n, sgs : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! step, devab+nt flavor: acc[r][j] += a[r*lda + k] * b[k*ldb + j] for k < kk - B one row a
//! reduction step.
[sideeffects]
def public tmm2d_tg_step_devabnt(var acc; a : float16 const?; lda : uint; b : float16 const?; ldb : uint; m, n, kk : uint) {
    tmm2d_acc_step(acc, a, lda, b, ldb, true, true, m, n, kk)
}

//! begin, rx flavor: lanes fill the LEFT operand (`tmm2d_rx_left`)
//! against the device half table `xt`, `n` rows `kdim` long, read
//! `kk` deep a run - GPU-only
[unused_argument(xt, kdim, kk), sideeffects]
def public tmm2d_rx_begin(var acc; xt : float16 const?; kdim : uint; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! begin, rx flavor over int8 LEFT elements filled four a word
//! (`tmm2d_rx_left4`): an exact small-integer code, its scale the
//! caller's to apply
[unused_argument(xt, kdim, kk), sideeffects]
def public tmm2d_rx_begin_i8(var acc; xt : float16 const?; kdim : uint; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! begin, rxp flavor: an rx product of half left elements whose right
//! operand each run names by pointer (`tmm2d_rxp_run`), the plane's
//! rows read in the weight layout - `n` rows, each `kk` deep -
//! GPU-only
[sideeffects]
def public tmm2d_rxp_begin(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! ... the right operand in its natural layout: `kk` rows, each `n`
//! wide
[sideeffects]
def public tmm2d_rxp_begin_nt(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! begin, rxp flavor over a right operand in THREADGROUP memory - a
//! tile the threadgroup staged - in the weight layout
[sideeffects]
def public tmm2d_rxp_begin_tg(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! ... in its natural layout
[sideeffects]
def public tmm2d_rxp_begin_tg_nt(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! a run of an rxp product against the halves at `b` (device, or
//! threadgroup memory under a `_tg` begin), a row `ldb` halves from
//! the next; the product overwrites
[unused_argument(acc, b, ldb), sideeffects]
def public tmm2d_rxp_run(var acc; b : auto(TB) const?; ldb : uint) {}

[unused_argument(acc, i, v), sideeffects]
def public tmm2d_rx_left(var acc; i : uint; v : float16) {}

//! begin, dt flavor: a product whose LEFT operand is a device half
//! table - `m` rows, each `kk` deep - and whose right operand is a
//! tile in threadgroup memory in the weight layout - `n` rows, each
//! `kk` deep; a run names both by pointer and overwrites the product,
//! the lanes reading it back by `tmm2d_rx_dest` -
//! GPU-only
[sideeffects]
def public tmm2d_dt_begin(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! a run of a dt product: the left rows at `a`, a row `lda` halves
//! from the next, against the tile at `b`, a row `ldb`
[unused_argument(acc, a, lda, b, ldb), sideeffects]
def public tmm2d_dt_run(var acc; a : float16 const?; lda : uint; b : float16 const?; ldb : uint) {}

//! begin, rr flavor: a product of two operands the lanes fill from
//! registers - the left by `tmm2d_rx_left`, the right in its natural
//! layout (`kk` rows, each `n` wide) by `tmm2d_rr_right4` -
//! accumulated onto a destination the lanes load
//! (`tmm2d_rr_dest_put`) and read back (`tmm2d_rx_dest`); one of `m`,
//! `n`, `kk` is 32 - GPU-only
[sideeffects]
def public tmm2d_rr_begin(var acc; m, n, kk : uint) {
    tmm2d_zero_acc(acc, m, n)
}

//! the four right elements `i0` .. `i0 + 3` of an rr product: the
//! four halves at `p` in threadgroup memory, one word
[unused_argument(acc, i0, p), sideeffects]
def public tmm2d_rr_right4(var acc; i0 : uint; p : float16 const?) {}

//! the destination element `i` of an rr product, ahead of a run that
//! accumulates onto it
[unused_argument(acc, i, v), sideeffects]
def public tmm2d_rr_dest_put(var acc; i : uint; v : float) {}

[unused_argument(acc), sideeffects]
def public tmm2d_rr_run(var acc) {}

//! the bytes one step of `arena_step` moves a buffer
let public ARENA_STEP_BYTES = 32ul

//! the buffer member `buf` moved `units` steps of `ARENA_STEP_BYTES`
//! on for this thread, the product taken in 64 bits: every later
//! index of `buf`, a helper's included, counts from there. A 32-bit
//! entry reaches 2^32 steps where a 32-bit element index reaches 2^32
//! elements - GPU-only, the twin is inert
[unused_argument(buf, units), sideeffects]
def public arena_step(buf; units : uint) {}

//! the four int8 left elements `i0` .. `i0 + 3` of a
//! `tmm2d_rx_begin_i8` product from the bytes of `u`, lowest first
[unused_argument(acc, i0, u), sideeffects]
def public tmm2d_rx_left4(var acc; i0 : uint; u : uint) {}

//! the two left elements `i0` and `i1` from one packed word: its low
//! half's bits and its high half's
[unused_argument(acc, i0, i1, u), sideeffects]
def public tmm2d_rx_left2(var acc; i0, i1 : uint; u : uint) {}

[unused_argument(acc, koff), sideeffects]
def public tmm2d_rx_run(var acc; koff : uint) {}

[unused_argument(acc, i)]
def public tmm2d_rx_dest(acc; i : uint) : float => 0.0

[unused_argument(acc, i)]
def public tmm2d_rx_dest_valid(acc; i : uint) : bool => false

[unused_argument(acc)]
def public tmm2d_rx_left_count(acc) : uint => 0u

[unused_argument(acc)]
def public tmm2d_rx_dest_count(acc) : uint => 0u

//! the half whose bits are the low sixteen of `u` - a lane building
//! half operands from packed integer fields
def public ushort_bits_to_half(u : uint) : float16 {
    var bits = uint16(u & 0xFFFFu)
    unsafe {
        return addr<float16?>(bits)[0]
    }
}

//! store with per-output-column bias: C[r][j] = acc[r][j] + bias[j] (overwrite, row stride ldc).
[sideeffects]
def public tmm2d_tg_store_bias(acc; var c : float?; bias : float const?; m, n, ldc : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                c[r * int(ldc) + j] = acc[r * int(n) + j] + bias[j]
            }
        }
    }
}

//! store: C[r][j] = acc[r][j] (overwrite, row stride ldc).
[sideeffects]
def public tmm2d_tg_store(acc; var c : float?; m, n, ldc : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                c[r * int(ldc) + j] = acc[r * int(n) + j]
            }
        }
    }
}

//! store, half destination: C[r][j] = float16(acc[r][j]) (overwrite, row stride ldc).
[sideeffects]
def public tmm2d_tg_store_half(acc; var c : float16?; m, n, ldc : uint) {
    if (gl_LocalInvocationID.x != 0u) {
        return
    }
    unsafe {
        for (r in range(int(m))) {
            for (j in range(int(n))) {
                c[r * int(ldc) + j] = float16(acc[r * int(n) + j])
            }
        }
    }
}
