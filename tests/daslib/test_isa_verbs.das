options gen2

require dastest/testing_boost public
require daslib/ast   // jit_driver
require daslib/x64_avx
require daslib/x64_amx
require daslib/aarch64_neon
require math

// The ISA verb modules (x64_avx, x64_amx, aarch64_neon) against
// scalar models: the instruction where a JIT row lowers the verb, the
// verb's own body on every other tier and target, so each test holds
// everywhere. The run_* helpers take no T? (dastest keeps such
// functions off the JIT) and count mismatches over random inputs;
// each [test] checks its helper is jitted before trusting it.

struct VerbLcg {
    state : uint
}

def verb_byte(var g : VerbLcg) : int {
    g.state = g.state * 1664525u + 1013904223u
    return int(g.state >> 24u)
}

//! `v` wrapped to a signed byte
def sx8(v : int) : int => ((v & 0xff) ^ 0x80) - 0x80

def rand_ubyte32(var g : VerbLcg) : ubyte32 {
    var r : ubyte32
    for (i in range(32)) {
        r[i] = uint8(verb_byte(g))
    }
    return r
}

def rand_byte32(var g : VerbLcg) : byte32 {
    var r : byte32
    for (i in range(32)) {
        r[i] = int8(sx8(verb_byte(g)))
    }
    return r
}

def rand_ubyte64(var g : VerbLcg) : ubyte64 {
    var r : ubyte64
    for (i in range(64)) {
        r[i] = uint8(verb_byte(g))
    }
    return r
}

let VERB_TRIALS = 64

//! each [test] bumps this before calling a helper: a pure call with
//! constant arguments folds away before the JIT sees it
var g_verb_salt = 0u

def model_maddubs_lane(u : ubyte32; s : byte32; j : int) : int {
    let sum = int(u[2 * j]) * int(s[2 * j]) + int(u[2 * j + 1]) * int(s[2 * j + 1])
    return clamp(sum, -32768, 32767)
}

def run_maddubs(salt : uint) : int {
    var g = VerbLcg(state = 0x9e3779b9u ^ salt)
    var bad = 0
    for (_trial in range(VERB_TRIALS)) {
        let u = rand_ubyte32(g)
        let s = rand_byte32(g)
        let r = maddubs(u, s)
        for (j in range(16)) {
            if (int(r[j]) != model_maddubs_lane(u, s, j)) {
                bad++
            }
        }
    }
    return bad
}

//! the two saturation edges and a mixed lane: 255 * 127 twice
//! saturates up, 255 * -128 twice down
def maddubs_edges() : int3 {
    var u : ubyte32
    var s : byte32
    for (i in range(32)) {
        u[i] = 255u8
        s[i] = int8(i < 2 ? 127 : (i < 4 ? -128 : i - 10))
    }
    u[4] = 3u8
    u[5] = 7u8
    let r = maddubs(u, s)
    return int3(int(r[0]), int(r[1]), int(r[2]))
}

def model_sign_apply_lane(x, w : int) : int {
    if (w == 0) return 0
    return w < 0 ? sx8(-x) : x
}

def run_sign_apply(salt : uint) : int {
    var g = VerbLcg(state = 0x2545f491u ^ salt)
    var bad = 0
    for (_trial in range(VERB_TRIALS)) {
        let x = rand_byte32(g)
        var w = rand_byte32(g)
        w[0] = int8(0)
        w[1] = int8(-1)
        let r = sign_apply(x, w)
        for (i in range(32)) {
            if (int(r[i]) != model_sign_apply_lane(int(x[i]), int(w[i]))) {
                bad++
            }
        }
    }
    return bad
}

//! bit k of byte i is bit `(at[i] + k) mod 64` of byte i's quadword
//! of `v`
def model_multishift_byte(at, v : ubyte64; i : int) : int {
    let q = i / 8
    let start = int(at[i]) & 63
    var r = 0
    for (k in range(8)) {
        let bit = (start + k) & 63
        let src = int(v[q * 8 + bit / 8])
        r |= ((src >> (bit & 7)) & 1) << k
    }
    return r
}

def run_multishift(salt : uint) : int {
    var g = VerbLcg(state = 0x7f4a7c15u ^ salt)
    var bad = 0
    for (_trial in range(VERB_TRIALS)) {
        let at = rand_ubyte64(g)
        let v = rand_ubyte64(g)
        let r = multishift(at, v)
        for (i in range(64)) {
            if (int(r[i]) != model_multishift_byte(at, v, i)) {
                bad++
            }
        }
    }
    return bad
}

def run_permute2(salt : uint) : int {
    var g = VerbLcg(state = 0x6a09e667u ^ salt)
    var bad = 0
    for (_trial in range(VERB_TRIALS)) {
        let lo = rand_ubyte64(g)
        let at = rand_ubyte64(g)
        let hi = rand_ubyte64(g)
        let r = permute2(lo, at, hi)
        for (i in range(64)) {
            let k = int(at[i])
            let want = int((k & 0x40) != 0 ? hi[k % 64] : lo[k % 64])
            if (int(r[i]) != want) {
                bad++
            }
        }
    }
    return bad
}

//! the bf16 of a float's bits: a zero or a denormal keeps only its
//! sign, an infinity stays, a NaN gets its quiet bit, anything else
//! rounds its high half to nearest, a tie to the even half
def model_bf16(u : uint) : uint {
    let hi = u >> 16u
    let lo = u & 0xFFFFu
    let exponent = (u >> 23u) & 0xFFu
    if (exponent == 0u) return hi & 0x8000u
    if (exponent == 0xFFu) return (u & 0x7FFFFFu) != 0u ? (hi | 0x40u) : hi
    if (lo > 0x8000u || (lo == 0x8000u && (hi & 1u) != 0u)) return hi + 1u
    return hi
}

//! dasAsm declines a function that uses a wide small-lane type, so
//! only the LLVM JIT compiles such a worker
def private llvm_jit_drives() : bool => jit_enabled() && jit_driver() == "just_in_time"

def run_to_bf16(salt : uint) : int {
    var g = VerbLcg(state = 0xbb67ae85u ^ salt)
    var bad = 0
    for (_trial in range(VERB_TRIALS)) {
        var v : vfloat16
        var bits : uint[16]
        for (i in range(16)) {
            bits[i] = ((uint(verb_byte(g)) << 24u) | (uint(verb_byte(g)) << 16u) |
                (uint(verb_byte(g)) << 8u) | uint(verb_byte(g)))
        }
        bits[0] = 0x3F808000u
        bits[1] = 0x3F818000u
        bits[2] = 0x00012345u
        bits[3] = 0x80000001u
        bits[4] = 0x7F800000u
        bits[5] = 0x7F800001u
        bits[6] = 0x7F7FFFFFu
        for (i in range(16)) {
            v[i] = unsafe(reinterpret<float>(bits[i]))
        }
        let r = to_bf16(v)
        for (i in range(16)) {
            if (uint(r[i]) != model_bf16(bits[i])) {
                bad++
            }
        }
    }
    return bad
}

[test(description = "x64_avx maddubs sums each pair of unsigned-by-signed byte products saturated to int16, on random bytes and at both saturation edges")]
def test_x64_maddubs(t : T?) {
    g_verb_salt++
    t |> success(!llvm_jit_drives() || is_jit_function(@@run_maddubs),
        "the helper is jitted, so its call sites reach the emitter")
    t |> equal(run_maddubs(g_verb_salt), 0,
        "every lane matches the scalar model over {VERB_TRIALS} random vectors")
    t |> equal(maddubs_edges(), int3(32767, -32768, 3 * -6 + 7 * -5))
}

[test(description = "x64_avx sign_apply negates a byte where the sign byte is negative, zeroes it where the sign byte is zero, and keeps it otherwise, -(-128) wrapping to -128")]
def test_x64_sign_apply(t : T?) {
    g_verb_salt++
    t |> success(!llvm_jit_drives() || is_jit_function(@@run_sign_apply),
        "the helper is jitted, so its call sites reach the emitter")
    t |> equal(run_sign_apply(g_verb_salt), 0,
        "every lane matches the scalar model over {VERB_TRIALS} random vectors")
}

[test(description = "x64_avx multishift takes each byte as the eight bits of its quadword from the byte's own bit offset, wrapping past bit 63")]
def test_x64_multishift(t : T?) {
    g_verb_salt++
    t |> success(!llvm_jit_drives() || is_jit_function(@@run_multishift),
        "the helper is jitted, so its call sites reach the emitter")
    t |> equal(run_multishift(g_verb_salt), 0,
        "every byte matches the bit-by-bit model over {VERB_TRIALS} random vectors")
}

[test(description = "x64_avx permute2 picks each byte from the low table, or from the high one where bit 6 of its index is set, ignoring bit 7")]
def test_x64_permute2(t : T?) {
    g_verb_salt++
    t |> success(!llvm_jit_drives() || is_jit_function(@@run_permute2),
        "the helper is jitted, so its call sites reach the emitter")
    t |> equal(run_permute2(g_verb_salt), 0,
        "every byte matches the scalar model over {VERB_TRIALS} random vectors")
}

[test(description = "x64_avx to_bf16 rounds sixteen floats to the nearest bf16, a tie to even, keeps only the sign of a denormal, keeps an infinity and quiets a NaN")]
def test_x64_to_bf16(t : T?) {
    g_verb_salt++
    t |> success(!llvm_jit_drives() || is_jit_function(@@run_to_bf16),
        "the helper is jitted, so its call sites reach the emitter")
    t |> equal(run_to_bf16(g_verb_salt), 0,
        ("every lane matches the scalar model over {VERB_TRIALS} random bit " +
        "patterns and the edge cases"))
}

//! whether `tile` panicked
def tile_panics(tile : block) : bool {
    var panicked = false
    try {
        invoke(tile)
    } recover {
        panicked = true
    }
    return panicked
}

[test(description = "off a target with the matrix unit tile_permission answers false and every x64_amx tile verb panics")]
def test_x64_amx_off_target(t : T?) {
    if (get_architecture_name() == "x86_64" && (jit_enabled() || cpu_supports("amx-tile"))) {
        t |> skip(("an x86_64 JIT may carry the matrix unit, and LLVM AOT code does on a " +
            "CPU that has it; the off-target answer is checked on another arch, or on a " +
            "CPU without the unit"))
        return
    }
    t |> success(!tile_permission(), "no matrix unit: the permission request answers false")
    var cfg : uint8[64]
    var rows : uint8[1024]
    var cfgp = unsafe(addr<void?>(cfg))
    var rowsp = unsafe(addr<void?>(rows))
    t |> success(tile_panics() { tile_config(cfgp); }, "tile_config panics")
    t |> success(tile_panics() { tile_zero(0); }, "tile_zero panics")
    t |> success(tile_panics() { tile_load(1, rowsp, 64l); }, "tile_load panics")
    t |> success(tile_panics() { tile_store(1, rowsp, 64l); }, "tile_store panics")
    t |> success(tile_panics() { tile_dot_bf16(0, 1, 2); }, "tile_dot_bf16 panics")
}

def rand_ubyte16(var g : VerbLcg) : ubyte16 {
    var r : ubyte16
    for (i in range(16)) {
        r[i] = uint8(verb_byte(g))
    }
    return r
}

def rand_byte16(var g : VerbLcg) : byte16 {
    var r : byte16
    for (i in range(16)) {
        r[i] = int8(sx8(verb_byte(g)))
    }
    return r
}

//! `v` shifted by the signed count `c`: left where positive, right
//! where negative, zero from eight on either way
def model_ushl(v, c : int) : int {
    if (c >= 8 || c <= -8) return 0
    return c >= 0 ? (v << c) & 0xff : v >> -c
}

// mismatch count of ushl over VERB_TRIALS random bytes, every count
// from -128 to 127 among them
def run_ushl(salt : uint) : int {
    var g = VerbLcg(state = 0xbb67ae85u ^ salt)
    var bad = 0
    for (trial in range(VERB_TRIALS)) {
        let v = rand_ubyte16(g)
        var c : byte16
        for (i in range(16)) {
            c[i] = int8(sx8(trial + i * 16))
        }
        let r = ushl(v, c)
        for (i in range(16)) {
            if (int(r[i]) != model_ushl(int(v[i]), int(c[i]))) {
                bad++
            }
        }
    }
    return bad
}

[test(description = "the aarch64 ushl shifts each byte left by a positive count, right by a negative one, and to zero from eight on, over every count")]
def test_ushl(t : T?) {
    g_verb_salt++
    t |> run("ushl: hardware == scalar model") @(t : T?) {
        t |> success(!jit_enabled() || is_jit_function(@@run_ushl),
            "the helper is jitted, so its call sites reach the emitter")
        t |> equal(run_ushl(g_verb_salt), 0,
            "every lane matches over {VERB_TRIALS} random vectors and all 256 counts")
    }
}
