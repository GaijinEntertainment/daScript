options gen2
options indenting = 4
options no_aot   // the stand-ins run only inside a fixture's CPU replay; under AOT the stub's semantic hash of the ones a replay reaches differs from the runtime's (LEDGER.md), so the replay calls them interpreted

// The CUDA-only tier of the kernel vocabulary: the primitives a hand-shaped kernel needs that the
// shared GLSL/SPIR-V surface (`cuda_builtins`) has no twin for - a body that calls one is a CUDA-only
// kernel by construction. Every declaration is an AST marker `cuda_emit` lowers by NAME, spelled as
// PTX/CUDA spells it; the CPU bodies emulate the pure lane functions (so a CPU reference can run
// them) and stand in as width-1 identities or no-ops for the rest.

module cuda_intrinsics shared public

require spirv/spirv_builtins public
require daslib/fp4_cvt

[sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public cp_async_16(var dst : uint4?; src : uint4?) : void {
    //! the CPU form copies the 16 bytes in place: the oracle run fills its staging arrays as the device does
    *dst = *src
}
[sideeffects] def public cp_async_commit() : void {}
//! cp.async.wait_group `pending`: a constant - the groups still allowed in flight
[unused_argument(pending), sideeffects] def public cp_async_wait(pending : int) : void {}

[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatA_f16_16x16; p : uint4?) : void {}
[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatB_f16_16x16; p : uint4?) : void {}
[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatA_s8_16x32; p : uint4?) : void {}
[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatB_s8_32x16; p : uint4?) : void {}

//! word `i` (0..3) of the lane's s8 fragment set from a register - the word `ldmatrix` loads there. Lane (g = lane >> 2,
//! t = lane & 3) of an A fragment holds rows g and g + 8 at k 4t..4t+3 and 16+4t..: words (g, k lo), (g + 8, k lo), (g, k hi),
//! (g + 8, k hi); of a B fragment columns g and g + 8: words (g, k lo), (g, k hi), (g + 8, k lo), (g + 8, k hi)
[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatA_s8_16x32; i : int; w : uint) : void {}
[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatB_s8_32x16; i : int; w : uint) : void {}

//! word `i` (0..3) of the lane's f16 fragment set from a register, a pair of halves as `packHalf2x16` packs one: the s8
//! fragments' lane map over halves - lane (g, t) of an A fragment holds rows g and g + 8 at k 2t, 2t + 1 and 8 + 2t, 9 + 2t,
//! of a B fragment columns g and g + 8 at the same k
[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatA_f16_16x16; i : int; w : uint) : void {}
[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatB_f16_16x16; i : int; w : uint) : void {}

[unused_argument(s, a, b, half), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_k16_acc(var s : coopmatAcc_s32_16x16; a : coopmatA_s8_16x32; b : coopmatB_s8_32x16; half : int) : void {}

[unused_argument(f, s, rs, cs), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_scale_acc(var f : coopmatAcc_f32_16x16; s : coopmatAcc_s32_16x16; rs : float2; cs : float4) : void {}

//! the FP4 tensor rung (sm_120a): an e2m1 A fragment of 16 rows x 64 k - four words a lane, k 8t..8t+7 and 32+8t.. of rows g
//! and g + 8, the s8 fragment's lane map over nibbles
struct coopmatA_e2m1_16x64 {}
//! its B fragment of 64 k x 16 n as two n-halves of two words
struct coopmatB_e2m1_64x16 {}

[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatA_e2m1_16x64; p : uint4?) : void {}
[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix(var m : coopmatB_e2m1_64x16; p : uint4?) : void {}

[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatA_e2m1_16x64; i : int; w : uint) : void {}
[unused_argument(m, i, w), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_frag_set(var m : coopmatB_e2m1_64x16; i : int; w : uint) : void {}

[unused_argument(f, a, b, scale_a, scale_b0, scale_b1), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_block_scaled(var f : coopmatAcc_f32_16x16; a : coopmatA_e2m1_16x64; b : coopmatB_e2m1_64x16; scale_a, scale_b0, scale_b1 : uint) : void {}

[unused_argument(f, a, b, scale_a, scale_b0, scale_b1), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_block_scaled_mx(var f : coopmatAcc_f32_16x16; a : coopmatA_e2m1_16x64; b : coopmatB_e2m1_64x16; scale_a, scale_b0, scale_b1 : uint) : void {}

[unused_argument(f, cs), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_scale_cols(var f : coopmatAcc_f32_16x16; cs : float4) : void {}

[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix_trans(var m : coopmatA_f16_16x16; p : uint4?) : void {}
[unused_argument(m, p), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public ldmatrix_trans(var m : coopmatB_f16_16x16; p : uint4?) : void {}

[unused_argument(f, k), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_get(f : coopmatAcc_f32_16x16; k : int) : float => 0.0
[unused_argument(f, k, v), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_set(var f : coopmatAcc_f32_16x16; k : int; v : float) : void {}
[unused_argument(f, k), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_get(f : coopmatAcc_f16_16x16; k : int) : float => 0.0
[unused_argument(f, lo, hi), sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_scale_rows(var f : coopmatAcc_f16_16x16; lo, hi : uint) : void {}

[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_row(lane : uint; k : int) : uint => (lane >> 2u) + ((k & 2) != 0 ? 8u : 0u)
[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public mma_acc_col(lane : uint; k : int) : uint => uint(k >> 2) * 8u + (lane & 3u) * 2u + uint(k & 1)

[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public cvt_e2m1x2(lo, hi : float) : uint => f32_to_e2m1(lo) | (f32_to_e2m1(hi) << 4u)

[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public cvt_e2m1x2_f16x2(b : uint) : uint => e2m1_to_f16(b & 15u) | (e2m1_to_f16((b >> 4u) & 15u) << 16u)

[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public cvt_ue4m3(x : float) : uint => f32_to_ue4m3(x)

[arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public cvt_e4m3x2_f16x2(p : uint) : uint => e4m3_to_f16(p & 255u) | (e4m3_to_f16((p >> 8u) & 255u) << 16u)

//! bar.sync id, count: a named barrier over `count` threads (a multiple of the warp)
[unused_argument(id, count), sideeffects] def public bar_sync(id, count : uint) : void {}

//! __byte_perm: result byte i is byte `sel` nibble i of the eight bytes {b, a} (0-7), the nibble's high bit ignored as the CUDA intrinsic ignores it
def public byte_perm(a, b, sel : uint) : uint {
    var r = 0u
    for (i in range(4)) {
        let n = (sel >> uint(i * 4)) & 7u
        let byte = n < 4u ? (a >> (n * 8u)) & 0xffu : (b >> ((n - 4u) * 8u)) & 0xffu
        r |= byte << uint(i * 8)
    }
    return r
}

//! the SM's cycle counter, low 32 bits (a kernel's locals are 32-bit): differences inside one kernel
[sideeffects] def public clock32() : uint => uint(ref_time_ticks())

[sideeffects, arch(at = "../ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers")]
def public volatile_load(x : uint) : uint => x

[unused_argument(fmt), sideeffects] def public cuda_asm(fmt : string) : void {}
[unused_argument(fmt, a0), sideeffects] def public cuda_asm(fmt : string; a0 : uint) : void {}
[unused_argument(fmt, a0, a1), sideeffects] def public cuda_asm(fmt : string; a0, a1 : uint) : void {}
[unused_argument(fmt, a0, a1, a2), sideeffects] def public cuda_asm(fmt : string; a0, a1, a2 : uint) : void {}
[unused_argument(fmt), sideeffects] def public cuda_asm_value(fmt : string) : uint => 0u
[unused_argument(fmt, a0), sideeffects] def public cuda_asm_value(fmt : string; a0 : uint) : uint => 0u
[unused_argument(fmt, a0, a1), sideeffects] def public cuda_asm_value(fmt : string; a0, a1 : uint) : uint => 0u
[unused_argument(fmt, a0, a1, a2), sideeffects] def public cuda_asm_value(fmt : string; a0, a1, a2 : uint) : uint => 0u
