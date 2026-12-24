options gen2

require dastest/testing_boost public
require daslib/ast   // jit_driver
require UnitTest
require math

// hand-written (NOT generated): the idot family — exact integer dot products and the byte
// table shuffle, the first compute ops on the 8-bit lattice. Values are hand-computed so
// every tier (interp, JIT native/generic, AOT verbatim-extern) must reproduce them bit-exact.
// Compute lives in plain helpers (T? params keep a function off the JIT — the lambdas only assert).

def private mk_a() : byte16 => byte16(1, -2, 3, -4, 5, -6, 7, -8, 9, -10, 11, -12, 13, -14, 15, -16)
def private mk_b() : byte16 => byte16(2, 3, -4, 5, -6, 7, 8, -9, 10, 11, -12, 13, -14, 15, 16, -17)
// full-range unsigned lanes (255, 128) prove zero-extension of a
def private mk_ua() : ubyte16 => ubyte16(255u, 2u, 3u, 4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u, 128u)

def private idot4_ss_pure() : int4 => idot4(mk_a(), mk_b())
def private idot4_ss_acc() : int4 => idot4(int4(100, 200, 300, 400), mk_a(), mk_b())
def private idot4_us_pure() : int4 => idot4(mk_ua(), mk_b())
def private idot4_us_acc() : int4 => idot4(int4(1, 2, 3, 4), mk_ua(), mk_b())
def private idot_ss() : int => idot(mk_a(), mk_b())
def private idot_us() : int => idot(mk_ua(), mk_b())

def private splat_b16(v : int) : byte16 => byte16(v)

def private splat_ub16(v : uint) : ubyte16 => ubyte16(v)

def private idot4_extreme_ss() : int4 => idot4(splat_b16(-128), splat_b16(127))
def private idot_extreme_ss() : int => idot(splat_b16(-128), splat_b16(127))
def private idot4_extreme_us() : int4 => idot4(splat_ub16(255u), splat_b16(-128))
def private idot_extreme_us() : int => idot(splat_ub16(255u), splat_b16(-128))

//! sixteen bytes known only at run time; over salts 0 .. 255 each
//! lane takes every signed byte value
def private salted_b16(salt : int) : byte16 {
    var v : byte16
    for (i in range(16)) {
        v[i] = int8(((i * 37 + salt) & 255) - 128)
    }
    return v
}

//! the first pair of salts whose `idot` is not the scalar sum of
//! products, for a signed or an unsigned first operand; -1, -1 when
//! none
def private idot_first_mismatch() : int2 {
    for (salt in range(256)) {
        let a = salted_b16(salt)
        let ua = ubyte16(a)
        for (salt_b in range(256)) {
            let b = salted_b16(salt_b)
            var ss, us : int
            for (i in range(16)) {
                ss += int(a[i]) * int(b[i])
                us += int(ua[i]) * int(b[i])
            }
            return int2(salt, salt_b) if (idot(a, b) != ss || idot(ua, b) != us)
        }
    }
    return int2(-1)
}

def private mk_lut() : byte16 => byte16(10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, -10, -20, -30, -40)

def private shuffle_masked() : byte16 {
    // indices 31 and 16 exercise the &15 mask (tbl-with-mask / pshufb-positive semantic)
    return shuffle(mk_lut(), ubyte16(15u, 14u, 13u, 12u, 0u, 1u, 2u, 3u, 31u, 16u, 5u, 5u, 5u, 5u, 7u, 8u))
}

//! dasAsm declines a function that uses a wide small-lane type, so
//! only the LLVM JIT compiles such a worker
def private llvm_jit_drives() : bool => jit_enabled() && jit_driver() == "just_in_time"

def private shuffle_identity() : byte16 =>
    shuffle(mk_lut(), ubyte16(0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u))

[test(description = "idot4, idot and the byte table shuffle give the hand-computed results with exact lanes on every tier, and idot of a signed and of an unsigned first operand is the scalar sum of products over every pair of byte values")]
def test_lattice_idot(t : T?) {
    t |> run("idot4 signed x signed") @(t : T?) {
        t |> success(idot4_ss_pure() == int4(-36, 56, -308, 120), "pure form")
        t |> success(idot4_ss_acc() == int4(64, 256, -8, 520), "accumulate form")
    }
    t |> run("idot4 unsigned x signed") @(t : T?) {
        let r = idot4_us_pure()
        t |> equal(r.x, 524)
        t |> equal(r.w, -1908)
        t |> success(idot4_us_acc() == r + int4(1, 2, 3, 4), "accumulate form")
    }
    t |> run("idot full reduce") @(t : T?) {
        t |> equal(idot_ss(), -168)
        let m = idot4_us_pure()
        t |> equal(idot_us(), m.x + m.y + m.z + m.w)
    }
    t |> run("idot over run-time bytes is the scalar sum of products") @(t : T?) {
        t |> equal(idot_first_mismatch(), int2(-1), "the first salts idot gets wrong")
    }
    t |> run("idot extremes do not overflow lanes") @(t : T?) {
        // most negative product set: (-128 * 127) * 16 = -260096 — far inside int32, must be exact
        t |> success(idot4_extreme_ss() == int4(-65024, -65024, -65024, -65024), "sxs lane sums")
        t |> equal(idot_extreme_ss(), -260096)
        t |> success(idot4_extreme_us() == int4(-130560, -130560, -130560, -130560), "uxs lane sums")
        t |> equal(idot_extreme_us(), -522240)
    }
    t |> run("shuffle byte table") @(t : T?) {
        t |> success(shuffle_masked() == byte16(-40, -30, -20, -10, 10, 20, 30, 40, -40, 10, 60, 60, 60, 60, 80, 90), "masked select")
        t |> success(shuffle_identity() == mk_lut(), "identity round-trip")
    }
}

// hand-written (NOT generated): value-reinterpret consuming a lattice-returning extern
// DIRECTLY (no local hop) makes the interpreter read the call node through a typed eval
// slot (evalUInt/evalUInt64) — the interop dispatch must round-trip the vec4f slot for
// lattice results there. Regression for the W7 GPU-parity-gate catch: with a local hop
// or const-folded arguments the shape never executes, which is how it slipped the
// original lattice conformance suite.

// runtime-opaque zeros: seeded from argv length so no optimizer pass can fold the
// lattice ctor calls below (a plain never-written `var` global gets const-promoted)
var runtime_fzero = 0.0
var runtime_izero = 0

[init]
def seed_runtime_zeros {
    let args <- get_command_line_arguments()
    // float mul-by-zero can't fold (NaN rules), int mul-by-zero folds — route through float
    runtime_fzero = float(length(args)) * 0.0
    runtime_izero = int(runtime_fzero)
}

def pack_bits(v : float2) : uint => unsafe(reinterpret<uint>(half2(v)))

[test(description = "reinterpret of a lattice constructor call composes with the constructor in both directions at 32 and 64 bits")]
def test_lattice_reinterpret_composition(t : T?) {
    // every composition binds a `let` local: the typed local-set (Set_TT<uint>) is the
    // consumer that reads the extern call through evalUInt — argument-position use goes
    // through the safe vec4f path and would not regress
    t |> run("32-bit: reinterpret<uint> straight off the ctor call") @(t : T?) {
        let v = float2(1.5 + runtime_fzero, 2.0 + runtime_fzero)
        let got_half2 = unsafe(reinterpret<uint>(half2(v)))
        t |> equal(0x40003e00, got_half2)
        let got_fn = pack_bits(v)
        t |> equal(0x40003e00, got_fn)
        let got_short2 = unsafe(reinterpret<uint>(short2(int2(1000 + runtime_izero, -2000))))
        t |> equal(0xf83003e8, got_short2)
        let got_byte4 = unsafe(reinterpret<uint>(byte4(int4(1 + runtime_izero, 2, 3, -4))))
        t |> equal(0xfc030201, got_byte4)
    }
    t |> run("64-bit: reinterpret<uint64> straight off the ctor call") @(t : T?) {
        let got_half4 = unsafe(reinterpret<uint64>(half4(float4(1.5 + runtime_fzero, 0., 0., 2.0))))
        t |> equal(0x4000000000003e00ul, got_half4)
        let got_short4 = unsafe(reinterpret<uint64>(short4(int4(1000 + runtime_izero, -2000, 3000, -4000))))
        t |> equal(0xf0600bb8f83003e8ul, got_short4)
    }
    t |> run("reverse direction: lattice from reinterpreted runtime scalar") @(t : T?) {
        let bits = 0x40003e00 + uint(runtime_izero)
        let up = float2(unsafe(reinterpret<half2>(bits)))
        t |> equal(float2(1.5, 2.0), up)
    }
}

// hand-written (NOT generated): user-defined operators involving lattice types must
// resolve to the user function on every tier — under JIT they route to the function
// path, never the native lattice op lowering (which only knows the builtin signatures)

def operator ==(a : short4; b : int4) : bool => int4(a) == b

def operator +(a : half4; b : float) : half4 => a + half4(float16(b))

def use_eq(a : short4; b : int4) : bool => a == b

def use_add(a : half4; b : float) : half4 => a + b

[test(description = "user-defined operators on lattice types resolve to the user function instead of the builtin lowering")]
def test_lattice_user_operators(t : T?) {
    t |> run("mixed equality routes to the user operator") @(t : T?) {
        t |> success(use_eq(short4(1, 2, 3, 4), int4(1, 2, 3, 4)), "equal")
        t |> success(!use_eq(short4(1, 2, 3, 4), int4(1, 2, 3, 5)), "not equal")
    }
    t |> run("mixed add routes to the user operator") @(t : T?) {
        let r = use_add(half4(1h, 2h, 3h, 4h), 0.5)
        t |> success(r == half4(1.5h, 2.5h, 3.5h, 4.5h), "sum")
    }
}

struct private LatticeRecord {
    tag : int
    f : float16
    h : half4
    s : short8
    b : byte16
    u : ubyte3
    tail : int
}

def private make_record(seed : int) : LatticeRecord {
    return LatticeRecord(tag = 1, f = float16(float(seed)), h = half4(float(seed), 2., 3., 4.),
                         s = short8(seed), b = byte16(seed), u = ubyte3(uint(seed)), tail = 2)
}

def private same_record(a, b : LatticeRecord) : bool {
    let scalars = a.tag == b.tag && a.f == b.f && a.tail == b.tail
    return scalars && a.h == b.h && a.s == b.s && a.b == b.b && a.u == b.u
}

[test(description = "the hash and the binary serializer cover a struct's float16 and 16-bit and 8-bit vector fields: a change in any one of them changes the hash, and a save and load brings every field back")]
def test_lattice_hash_and_binary(t : T?) {
    let base = make_record(3)
    t |> run("hash") @(t : T?) {
        var other = make_record(3)
        t |> equal(hash(base), hash(other))
        other.f = float16(4.)
        t |> success(hash(base) != hash(other), "float16")
        other = make_record(3)
        other.h = half4(3., 2., 3., 5.)
        t |> success(hash(base) != hash(other), "half4")
        other = make_record(3)
        other.s = short8(4)
        t |> success(hash(base) != hash(other), "short8")
        other = make_record(3)
        other.b = byte16(4)
        t |> success(hash(base) != hash(other), "byte16")
        other = make_record(3)
        other.u = ubyte3(4u)
        t |> success(hash(base) != hash(other), "ubyte3")
    }
    t |> run("binary save and load") @(t : T?) {
        var copy : LatticeRecord
        binary_save(base) $(data) {
            binary_load(copy, data)
        }
        t |> success(same_record(base, copy), "every field comes back")
    }
}

struct private AllLattice {
    f : float16
    h2 : half2
    h3 : half3
    h4 : half4
    h8 : half8
    s2 : short2
    s3 : short3
    s4 : short4
    s8 : short8
    us2 : ushort2
    us3 : ushort3
    us4 : ushort4
    us8 : ushort8
    b2 : byte2
    b3 : byte3
    b4 : byte4
    b8 : byte8
    b16 : byte16
    ub2 : ubyte2
    ub3 : ubyte3
    ub4 : ubyte4
    ub8 : ubyte8
    ub16 : ubyte16
    b32 : byte32
    b64 : byte64
    ub32 : ubyte32
    ub64 : ubyte64
    s16 : short16
    s32 : short32
    us16 : ushort16
    us32 : ushort32
    h16 : half16
    h32 : half32
}

def private make_all_lattice(seed : int) : AllLattice {
    return AllLattice(f = float16(float(seed)), h2 = half2(seed), h3 = half3(seed),
                      h4 = half4(seed), h8 = half8(seed), s2 = short2(seed), s3 = short3(seed),
                      s4 = short4(seed), s8 = short8(seed), us2 = ushort2(seed),
                      us3 = ushort3(seed), us4 = ushort4(seed), us8 = ushort8(seed),
                      b2 = byte2(seed), b3 = byte3(seed), b4 = byte4(seed), b8 = byte8(seed),
                      b16 = byte16(seed), ub2 = ubyte2(seed), ub3 = ubyte3(seed),
                      ub4 = ubyte4(seed), ub8 = ubyte8(seed), ub16 = ubyte16(seed),
                      b32 = byte32(seed), b64 = byte64(seed), ub32 = ubyte32(seed),
                      ub64 = ubyte64(seed), s16 = short16(seed), s32 = short32(seed),
                      us16 = ushort16(seed), us32 = ushort32(seed), h16 = half16(float(seed)),
                      h32 = half32(float(seed)))
}

def private lanes_same(a, b : auto(VT)) : bool {
    for (i in range(typeinfo vector_dim(type<VT>))) {
        return false if (a[i] != b[i])
    }
    return true
}

def private same_wide_lattice(a, b : AllLattice) : bool {
    let bytes = (lanes_same(a.b32, b.b32) && lanes_same(a.b64, b.b64) && lanes_same(a.ub32, b.ub32)
                 && lanes_same(a.ub64, b.ub64))
    let shorts = (lanes_same(a.s16, b.s16) && lanes_same(a.s32, b.s32) && lanes_same(a.us16, b.us16)
                  && lanes_same(a.us32, b.us32))
    return bytes && shorts && lanes_same(a.h16, b.h16) && lanes_same(a.h32, b.h32)
}

def private last_lane_hash_differs(v : auto(VT); lane : auto(ET)) : bool {
    var w = v
    w[typeinfo vector_dim(type<VT>) - 1] = lane
    return hash(v) != hash(w)
}

def private same_all_lattice(a, b : AllLattice) : bool {
    let halves = a.f == b.f && a.h2 == b.h2 && a.h3 == b.h3 && a.h4 == b.h4 && a.h8 == b.h8
    let shorts = a.s2 == b.s2 && a.s3 == b.s3 && a.s4 == b.s4 && a.s8 == b.s8
    let ushorts = a.us2 == b.us2 && a.us3 == b.us3 && a.us4 == b.us4 && a.us8 == b.us8
    let bytes = a.b2 == b.b2 && a.b3 == b.b3 && a.b4 == b.b4 && a.b8 == b.b8 && a.b16 == b.b16
    let ubytes = a.ub2 == b.ub2 && a.ub3 == b.ub3 && a.ub4 == b.ub4 && a.ub8 == b.ub8
    return (halves && shorts && ushorts && bytes && ubytes && a.ub16 == b.ub16
        && same_wide_lattice(a, b))
}

[test(description = "float16 and each of the 32 small-lane vector types has its own row in the hash walker and in the binary serializer: two values of one type that differ hash differently, also when a 32- or 64-lane value differs only in its last lane, and a save and load brings every field of a struct back")]
def test_lattice_every_type_hash_and_binary(t : T?) {
    t |> run("hash") @(t : T?) {
        t |> success(hash(float16(3.)) != hash(float16(4.)), "float16")
        t |> success(hash(half2(3)) != hash(half2(4)), "half2")
        t |> success(hash(half3(3)) != hash(half3(4)), "half3")
        t |> success(hash(half4(3)) != hash(half4(4)), "half4")
        t |> success(hash(half8(3)) != hash(half8(4)), "half8")
        t |> success(hash(short2(3)) != hash(short2(4)), "short2")
        t |> success(hash(short3(3)) != hash(short3(4)), "short3")
        t |> success(hash(short4(3)) != hash(short4(4)), "short4")
        t |> success(hash(short8(3)) != hash(short8(4)), "short8")
        t |> success(hash(ushort2(3)) != hash(ushort2(4)), "ushort2")
        t |> success(hash(ushort3(3)) != hash(ushort3(4)), "ushort3")
        t |> success(hash(ushort4(3)) != hash(ushort4(4)), "ushort4")
        t |> success(hash(ushort8(3)) != hash(ushort8(4)), "ushort8")
        t |> success(hash(byte2(3)) != hash(byte2(4)), "byte2")
        t |> success(hash(byte3(3)) != hash(byte3(4)), "byte3")
        t |> success(hash(byte4(3)) != hash(byte4(4)), "byte4")
        t |> success(hash(byte8(3)) != hash(byte8(4)), "byte8")
        t |> success(hash(byte16(3)) != hash(byte16(4)), "byte16")
        t |> success(hash(ubyte2(3)) != hash(ubyte2(4)), "ubyte2")
        t |> success(hash(ubyte3(3)) != hash(ubyte3(4)), "ubyte3")
        t |> success(hash(ubyte4(3)) != hash(ubyte4(4)), "ubyte4")
        t |> success(hash(ubyte8(3)) != hash(ubyte8(4)), "ubyte8")
        t |> success(hash(ubyte16(3)) != hash(ubyte16(4)), "ubyte16")
        t |> success(hash(byte32(3)) != hash(byte32(4)), "byte32")
        t |> success(hash(byte64(3)) != hash(byte64(4)), "byte64")
        t |> success(hash(ubyte32(3)) != hash(ubyte32(4)), "ubyte32")
        t |> success(hash(ubyte64(3)) != hash(ubyte64(4)), "ubyte64")
        t |> success(hash(short16(3)) != hash(short16(4)), "short16")
        t |> success(hash(short32(3)) != hash(short32(4)), "short32")
        t |> success(hash(ushort16(3)) != hash(ushort16(4)), "ushort16")
        t |> success(hash(ushort32(3)) != hash(ushort32(4)), "ushort32")
        t |> success(hash(half16(3.0)) != hash(half16(4.0)), "half16")
        t |> success(hash(half32(3.0)) != hash(half32(4.0)), "half32")
        t |> equal(hash(byte64(3)), hash(byte64(3)))
        t |> success(last_lane_hash_differs(byte32(3), int8(4)), "byte32 last lane")
        t |> success(last_lane_hash_differs(byte64(3), int8(4)), "byte64 last lane")
        t |> success(last_lane_hash_differs(ubyte32(3), 4u8), "ubyte32 last lane")
        t |> success(last_lane_hash_differs(ubyte64(3), 4u8), "ubyte64 last lane")
        t |> success(last_lane_hash_differs(short16(3), int16(4)), "short16 last lane")
        t |> success(last_lane_hash_differs(short32(3), int16(4)), "short32 last lane")
        t |> success(last_lane_hash_differs(ushort16(3), uint16(4)), "ushort16 last lane")
        t |> success(last_lane_hash_differs(ushort32(3), uint16(4)), "ushort32 last lane")
        t |> success(last_lane_hash_differs(half16(3.0), 4.0h), "half16 last lane")
        t |> success(last_lane_hash_differs(half32(3.0), 4.0h), "half32 last lane")
    }
    t |> run("binary save and load") @(t : T?) {
        let base = make_all_lattice(3)
        var copy : AllLattice
        binary_save(base) $(data) {
            binary_load(copy, data)
        }
        t |> success(same_all_lattice(base, copy), "every field comes back")
        t |> equal(same_all_lattice(base, make_all_lattice(4)), false)
    }
}

var g_small_lane_seed = 1

[never_inline]
def private extern_small_add(a : short8; step : byte3) : short8 => test_small_lane_add(a, step)

[never_inline]
def private extern_small_swap(v : byte2) : byte2 => test_small_lane_swap(v)

[never_inline]
def private extern_small_reverse(v : ubyte16) : ubyte16 => test_small_lane_reverse(v)

[test(description = "A C++ function bound with addExtern takes and returns small-lane vectors of 2, 3, 8 and 16 lanes by value, and under the JIT a function that calls one is compiled.")]
def test_lattice_extern_by_value(t : T?) {
    let seed = g_small_lane_seed
    t |> success(extern_small_add(short8(seed * 1000), byte3(seed, 2, 3)) == short8(1006))
    t |> success(extern_small_swap(byte2(seed * 7, -9)) == byte2(-9, 7))
    let first = uint(seed)
    let row = ubyte16(first, 2u, 3u, 4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u, 250u)
    let back = ubyte16(250u, 15u, 14u, 13u, 12u, 11u, 10u, 9u, 8u, 7u, 6u, 5u, 4u, 3u, 2u, 1u)
    t |> success(extern_small_reverse(row) == back)
    if (jit_enabled()) {
        t |> success(is_jit_function(@@extern_small_add), "extern_small_add is compiled")
        t |> success(is_jit_function(@@extern_small_swap), "extern_small_swap is compiled")
        t |> success(is_jit_function(@@extern_small_reverse), "extern_small_reverse is compiled")
    }
}

[never_inline]
def private extern_half_negate(h : float16) : float16 => test_half_negate(h)

[test(description = "A scalar float16 crosses a bound C++ function by value in every tier, and under the JIT the function that calls it is compiled.")]
def test_lattice_scalar_half_extern(t : T?) {
    let h = float16(float(g_small_lane_seed) * 1.5)
    t |> success(extern_half_negate(h) == float16(-1.5))
    if (jit_enabled()) {
        t |> success(is_jit_function(@@extern_half_negate), "extern_half_negate is compiled")
    }
}

// the lane verbs: per-lane shifts, avg, sub_sat, abs, converts,
// idot2, wide idot4 and shuffle, compares and select. Expected lanes
// are computed here from scalar arithmetic.

var g_verb_seed = 3

def private verb_failures_none(t : T?; name : string; failed : array<string>) {
    t |> equal(length(failed), 0, "{name}: {failed}")
}

def private fail_if_not(var failed : array<string>; name : string; ok : bool) {
    failed |> push(name) if (!ok)
}

def private lane_bits_of(_t : type<auto(VT)>) : int =>
    typeinfo sizeof(type<VT>) * 8 / typeinfo vector_dim(type<VT>)

def private lane_signed_of(_t : type<auto(VT)>) : bool => int64(VT(-1)[0]) < 0l

def private wrap64(v : int64; bits : int; signed_lane : bool) : int64 {
    let mask = (1l << int64(bits)) - 1l
    var w = v & mask
    if (signed_lane && w >= (1l << int64(bits - 1))) {
        w -= 1l << int64(bits)
    }
    return w
}

def private lane_min(bits : int; signed_lane : bool) : int64 =>
    signed_lane ? -(1l << int64(bits - 1)) : 0l

def private lane_max(bits : int; signed_lane : bool) : int64 =>
    signed_lane ? (1l << int64(bits - 1)) - 1l : (1l << int64(bits)) - 1l

// a vector whose lane k is lane(k) truncated to the lane type
def private int_lanes(_t : type<auto(VT)>; lane : block<(k : int) : int64>) : VT {
    var v : VT -const
    for (k in range(typeinfo vector_dim(type<VT>))) {
        v[k] = VT(int(invoke(lane, k) & 4294967295l))[0]
    }
    return v
}

def private float_lanes(_t : type<auto(VT)>; lane : block<(k : int) : float>) : VT {
    var v : VT -const
    for (k in range(typeinfo vector_dim(type<VT>))) {
        v[k] = VT(invoke(lane, k))[0]
    }
    return v
}

def private int_lanes_are(got : auto(VT); want : block<(k : int) : int64>) : bool {
    for (k in range(typeinfo vector_dim(type<VT>))) {
        return false if (int64(got[k]) != invoke(want, k))
    }
    return true
}

def private lane_shift_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let signed_lane = lane_signed_of(type<VT>)
    let values = fixed_array<int64>(1l, -1l, 2147483648l, 2147483647l, 12345l, -98765l, 3l,
        1073741825l)
    let counts = fixed_array<int64>(0l, 31l, 32l, 33l, -1l, 1l, 7l, 16l)
    let v = int_lanes(type<VT>) $(k) => values[(k + g_verb_seed) % 8]
    let c = int_lanes(type<VT>) $(k) => counts[k % 8]
    let shl = v << c
    let shr = v >> c
    for (k in range(typeinfo vector_dim(type<VT>))) {
        let s = int(counts[k % 8]) & 31
        let x = wrap64(values[(k + g_verb_seed) % 8], 32, signed_lane)
        fail_if_not(failed, "<< lane {k}", int64(shl[k]) == wrap64(x << int64(s), 32, signed_lane))
        fail_if_not(failed, ">> lane {k}", int64(shr[k]) == x >> int64(s))
    }
    return <- failed
}

[test(description = "int2 .. uint4 and vint8 .. vuint16 shift each lane by the matching lane of a count vector masked to 31: a count of 32 shifts by 0 and of -1 by 31, signed lanes shift right arithmetically and unsigned logically, and << drops the bits shifted out.")]
def test_lattice_lane_shifts(t : T?) {
    verb_failures_none(t, "int2", lane_shift_failures(type<int2>))
    verb_failures_none(t, "int3", lane_shift_failures(type<int3>))
    verb_failures_none(t, "int4", lane_shift_failures(type<int4>))
    verb_failures_none(t, "uint2", lane_shift_failures(type<uint2>))
    verb_failures_none(t, "uint3", lane_shift_failures(type<uint3>))
    verb_failures_none(t, "uint4", lane_shift_failures(type<uint4>))
    verb_failures_none(t, "vint8", lane_shift_failures(type<vint8>))
    verb_failures_none(t, "vint16", lane_shift_failures(type<vint16>))
    verb_failures_none(t, "vuint8", lane_shift_failures(type<vuint8>))
    verb_failures_none(t, "vuint16", lane_shift_failures(type<vuint16>))
}

def private unsigned_verb_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let hi = lane_max(lane_bits_of(type<VT>), false)
    let av = fixed_array<int64>(hi, hi, 0l, hi - 1l, 1l, 128l, 7l, 0l, 200l)
    let bv = fixed_array<int64>(hi, 0l, hi, hi, 2l, 127l, 7l, 0l, 100l)
    let a = int_lanes(type<VT>) $(k) => av[(k + g_verb_seed) % 9]
    let b = int_lanes(type<VT>) $(k) => bv[(k + g_verb_seed) % 9]
    fail_if_not(failed, "avg rounds up",
        int_lanes_are(avg(a, b)) $(k) => (av[(k + g_verb_seed) % 9] +
            bv[(k + g_verb_seed) % 9] + 1l) >> 1l)
    fail_if_not(failed, "sub_sat clamps at zero",
        int_lanes_are(sub_sat(a, b)) $(k) => max(av[(k + g_verb_seed) % 9] -
            bv[(k + g_verb_seed) % 9], 0l))
    return <- failed
}

[test(description = "avg of two unsigned 8- or 16-bit lane vectors is (a + b + 1) >> 1 without overflow at the lane maximum, and sub_sat is a - b clamped at zero, on ubyte2 .. ubyte64 and ushort2 .. ushort32.")]
def test_lattice_avg_and_sub_sat(t : T?) {
    verb_failures_none(t, "ubyte2", unsigned_verb_failures(type<ubyte2>))
    verb_failures_none(t, "ubyte3", unsigned_verb_failures(type<ubyte3>))
    verb_failures_none(t, "ubyte4", unsigned_verb_failures(type<ubyte4>))
    verb_failures_none(t, "ubyte8", unsigned_verb_failures(type<ubyte8>))
    verb_failures_none(t, "ubyte16", unsigned_verb_failures(type<ubyte16>))
    verb_failures_none(t, "ubyte32", unsigned_verb_failures(type<ubyte32>))
    verb_failures_none(t, "ubyte64", unsigned_verb_failures(type<ubyte64>))
    verb_failures_none(t, "ushort2", unsigned_verb_failures(type<ushort2>))
    verb_failures_none(t, "ushort3", unsigned_verb_failures(type<ushort3>))
    verb_failures_none(t, "ushort4", unsigned_verb_failures(type<ushort4>))
    verb_failures_none(t, "ushort8", unsigned_verb_failures(type<ushort8>))
    verb_failures_none(t, "ushort16", unsigned_verb_failures(type<ushort16>))
    verb_failures_none(t, "ushort32", unsigned_verb_failures(type<ushort32>))
}

def private abs_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let bits = lane_bits_of(type<VT>)
    let lo = lane_min(bits, true)
    let hi = lane_max(bits, true)
    let values = fixed_array<int64>(lo, lo + 1l, -1l, 0l, hi, 5l, -77l)
    let a = int_lanes(type<VT>) $(k) => values[(k + g_verb_seed) % 7]
    fail_if_not(failed, "abs",
        int_lanes_are(abs(a)) $(k) => wrap64(abs(values[(k + g_verb_seed) % 7]), bits, true))
    return <- failed
}

[test(description = "abs of byte2 .. byte64 and short2 .. short32 is the magnitude of each lane, and the lane minimum stays the minimum because abs wraps like negation.")]
def test_lattice_abs(t : T?) {
    verb_failures_none(t, "byte2", abs_failures(type<byte2>))
    verb_failures_none(t, "byte3", abs_failures(type<byte3>))
    verb_failures_none(t, "byte4", abs_failures(type<byte4>))
    verb_failures_none(t, "byte8", abs_failures(type<byte8>))
    verb_failures_none(t, "byte16", abs_failures(type<byte16>))
    verb_failures_none(t, "byte32", abs_failures(type<byte32>))
    verb_failures_none(t, "byte64", abs_failures(type<byte64>))
    verb_failures_none(t, "short2", abs_failures(type<short2>))
    verb_failures_none(t, "short3", abs_failures(type<short3>))
    verb_failures_none(t, "short4", abs_failures(type<short4>))
    verb_failures_none(t, "short8", abs_failures(type<short8>))
    verb_failures_none(t, "short16", abs_failures(type<short16>))
    verb_failures_none(t, "short32", abs_failures(type<short32>))
}

// lane k of got is lane k of src truncated to got's lane type
def private truncates(got : auto(DT); src : auto(ST)) : bool {
    let bits = lane_bits_of(type<DT>)
    let signed_lane = lane_signed_of(type<DT>)
    return int_lanes_are(got) $(k) => wrap64(int64(src[k]), bits, signed_lane)
}

// lane k of got is lane k of src clamped to got's lane range
def private saturates(got : auto(DT); src : auto(ST)) : bool {
    let bits = lane_bits_of(type<DT>)
    let signed_lane = lane_signed_of(type<DT>)
    return int_lanes_are(got) $(k) => clamp(int64(src[k]), lane_min(bits, signed_lane),
        lane_max(bits, signed_lane))
}

def private convert_source(_t : type<auto(VT)>) : VT {
    let bits = lane_bits_of(type<VT>)
    let signed_lane = lane_signed_of(type<VT>)
    let lo = lane_min(bits, signed_lane)
    let hi = lane_max(bits, signed_lane)
    let values = fixed_array<int64>(lo, hi, 0l, -1l, 127l, 128l, -129l, 255l, 256l, 32767l,
                                    32768l, -32769l, 65535l, 65536l, int64(g_verb_seed), -200l)
    return int_lanes(type<VT>) $(k) => values[k % 16]
}

def private convert_failures() : array<string> {
    var failed : array<string>
    let b16 = convert_source(type<byte16>)
    let ub16 = convert_source(type<ubyte16>)
    let b32 = convert_source(type<byte32>)
    let ub32 = convert_source(type<ubyte32>)
    let s16 = convert_source(type<short16>)
    let us16 = convert_source(type<ushort16>)
    let s32 = convert_source(type<short32>)
    let us32 = convert_source(type<ushort32>)
    let us8 = convert_source(type<ushort8>)
    let i16 = convert_source(type<vint16>)
    let u16 = convert_source(type<vuint16>)
    fail_if_not(failed, "short16(byte16)", truncates(short16(b16), b16))
    fail_if_not(failed, "ushort16(ubyte16)", truncates(ushort16(ub16), ub16))
    fail_if_not(failed, "short32(byte32)", truncates(short32(b32), b32))
    fail_if_not(failed, "ushort32(ubyte32)", truncates(ushort32(ub32), ub32))
    fail_if_not(failed, "vint16(short16)", truncates(vint16(s16), s16))
    fail_if_not(failed, "vint16(ushort16)", truncates(vint16(us16), us16))
    fail_if_not(failed, "vint16(ubyte16)", truncates(vint16(ub16), ub16))
    fail_if_not(failed, "vuint16(ushort16)", truncates(vuint16(us16), us16))
    fail_if_not(failed, "vint8(ushort8)", truncates(vint8(us8), us8))
    fail_if_not(failed, "byte16(short16)", truncates(byte16(s16), s16))
    fail_if_not(failed, "ubyte16(ushort16)", truncates(ubyte16(us16), us16))
    fail_if_not(failed, "byte32(short32)", truncates(byte32(s32), s32))
    fail_if_not(failed, "ubyte32(ushort32)", truncates(ubyte32(us32), us32))
    fail_if_not(failed, "short16(vint16)", truncates(short16(i16), i16))
    fail_if_not(failed, "ushort16(vuint16)", truncates(ushort16(u16), u16))
    fail_if_not(failed, "byte16_sat(short16)", saturates(byte16_sat(s16), s16))
    fail_if_not(failed, "ubyte16_sat(ushort16)", saturates(ubyte16_sat(us16), us16))
    fail_if_not(failed, "byte32_sat(short32)", saturates(byte32_sat(s32), s32))
    fail_if_not(failed, "ubyte32_sat(ushort32)", saturates(ubyte32_sat(us32), us32))
    fail_if_not(failed, "short16_sat(vint16)", saturates(short16_sat(i16), i16))
    fail_if_not(failed, "ushort16_sat(vuint16)", saturates(ushort16_sat(u16), u16))
    return <- failed
}

[test(description = "The lane-count-preserving converts of the 16-lane and 32-lane small vectors widen exactly (byte to short, ubyte to ushort, short, ushort and ubyte to vint16, ushort to vuint16, ushort8 to vint8), narrow by keeping the low bits (short to byte, ushort to ubyte, vint16 to short16, vuint16 to ushort16), and the _sat narrows clamp each lane to the target range, at the lane minimum and maximum and just past them; under the JIT the worker is compiled.")]
def test_lattice_wide_small_lane_converts(t : T?) {
    verb_failures_none(t, "converts", convert_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@convert_failures), "convert_failures is compiled")
    }
}

def private half_convert_failures() : array<string> {
    var failed : array<string>
    let tiny = float(g_verb_seed) * 1e-9
    let values = fixed_array(1.0, -2.5, 0.0, 65504.0, 65520.0, -65520.0, 1.0 + 1.0 / 4096.0,
                             1.0 + 3.0 / 4096.0, tiny, 0.1, -0.1, 6.1035156e-5, 3.0,
                             1000.25, -7.0, 0.5)
    var f16 : vfloat16
    for (k in range(16)) {
        f16[k] = values[k]
    }
    let h16 = half16(f16)
    for (k in range(16)) {
        let want = float16(values[k])
        let same = float(h16[k]) == float(want)
        fail_if_not(failed, "half16(vfloat16) lane {k} rounds as float16 does", same)
    }
    let back = vfloat16(h16)
    for (k in range(16)) {
        fail_if_not(failed, "vfloat16(half16) lane {k} is exact", back[k] == float(h16[k]))
    }
    return <- failed
}

[test(description = "half16(vfloat16) rounds each lane to fp16 exactly as the scalar float16 conversion does - ties to even, overflow to infinity, a tiny value to zero - and vfloat16(half16) widens every lane back exactly; under the JIT the worker is compiled.")]
def test_lattice_half16_converts(t : T?) {
    verb_failures_none(t, "half16", half_convert_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@half_convert_failures), "half_convert_failures is compiled")
    }
}

def private idot2_ok(got : auto(RT); acc : RT; a, b : auto(VT)) : bool {
    for (i in range(typeinfo vector_dim(type<RT>))) {
        let sum = (int64(acc[i]) + int64(a[i * 2]) * int64(b[i * 2]) +
            int64(a[i * 2 + 1]) * int64(b[i * 2 + 1]))
        return false if (int64(got[i]) != wrap64(sum, 32, true))
    }
    return true
}

// the first operand, or the second when second is set; lanes 0 and
// 1 of one pair are both -32768 in each, so that pair's sum is 2^31
// and wraps
def private idot2_operand(_t : type<auto(VT)>; second : bool) : VT {
    let av = fixed_array<int64>(-32768l, -32768l, 32767l, -1l, 1000l, -2000l, 3l, 0l, 12345l)
    let bv = fixed_array<int64>(-32768l, -32768l, 32767l, 1l, -999l, 7l, 3l, 5l, -321l)
    return int_lanes(type<VT>) $(k) => (second ? bv[(k + g_verb_seed) % 9] :
        av[(k + g_verb_seed) % 9])
}

def private idot2_failures() : array<string> {
    var failed : array<string>
    let a8 = idot2_operand(type<short8>, false)
    let b8 = idot2_operand(type<short8>, true)
    let acc4 = int4(2147483647, -2147483647 - 1, g_verb_seed, -5)
    fail_if_not(failed, "idot2 short8", idot2_ok(idot2(a8, b8), int4(0), a8, b8))
    fail_if_not(failed, "idot2 acc short8", idot2_ok(idot2(acc4, a8, b8), acc4, a8, b8))
    let a16 = idot2_operand(type<short16>, false)
    let b16 = idot2_operand(type<short16>, true)
    let acc8 = int_lanes(type<vint8>) $(k) => k == 0 ? 2147483647l : int64(k * 1000 - g_verb_seed)
    fail_if_not(failed, "idot2 short16", idot2_ok(idot2(a16, b16), vint8(0), a16, b16))
    fail_if_not(failed, "idot2 acc short16", idot2_ok(idot2(acc8, a16, b16), acc8, a16, b16))
    let a32 = idot2_operand(type<short32>, false)
    let b32 = idot2_operand(type<short32>, true)
    let acc16 = int_lanes(type<vint16>) $(k) => k == 15 ? -2147483648l : int64(k * 77 + g_verb_seed)
    fail_if_not(failed, "idot2 short32", idot2_ok(idot2(a32, b32), vint16(0), a32, b32))
    fail_if_not(failed, "idot2 acc short32", idot2_ok(idot2(acc16, a32, b32), acc16, a32, b32))
    return <- failed
}

[test(description = "idot2 dots short8, short16 and short32 operands in lane pairs into int4, vint8 and vint16 - lane i is a[2i] * b[2i] + a[2i+1] * b[2i+1] - with and without an accumulator, and a pair sum or an accumulation that leaves the int range wraps; under the JIT the worker is compiled.")]
def test_lattice_idot2(t : T?) {
    verb_failures_none(t, "idot2", idot2_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@idot2_failures), "idot2_failures is compiled")
    }
}

def private idot4_ok(got : auto(RT); acc : RT; a : auto(AT); b : auto(BT)) : bool {
    for (i in range(typeinfo vector_dim(type<RT>))) {
        var sum = int64(acc[i])
        for (j in range(4)) {
            sum += int64(a[i * 4 + j]) * int64(b[i * 4 + j])
        }
        return false if (int64(got[i]) != wrap64(sum, 32, true))
    }
    return true
}

def private wide_idot4_failures() : array<string> {
    var failed : array<string>
    let sv = fixed_array<int64>(-128l, 127l, -1l, 0l, 5l, -77l, 100l)
    let uv = fixed_array<int64>(255l, 128l, 0l, 1l, 200l, 17l)
    let a32 = int_lanes(type<byte32>) $(k) => sv[(k + g_verb_seed) % 7]
    let u32 = int_lanes(type<ubyte32>) $(k) => uv[(k + g_verb_seed) % 6]
    let b32 = int_lanes(type<byte32>) $(k) => sv[(k * 3) % 7]
    let acc8 = int_lanes(type<vint8>) $(k) => k == 0 ? 2147483647l : int64(k * 10 - g_verb_seed)
    fail_if_not(failed, "idot4 byte32", idot4_ok(idot4(a32, b32), vint8(0), a32, b32))
    fail_if_not(failed, "idot4 acc byte32", idot4_ok(idot4(acc8, a32, b32), acc8, a32, b32))
    fail_if_not(failed, "idot4 ubyte32", idot4_ok(idot4(u32, b32), vint8(0), u32, b32))
    fail_if_not(failed, "idot4 acc ubyte32", idot4_ok(idot4(acc8, u32, b32), acc8, u32, b32))
    let a64 = int_lanes(type<byte64>) $(k) => sv[(k + g_verb_seed) % 7]
    let u64 = int_lanes(type<ubyte64>) $(k) => uv[(k + g_verb_seed) % 6]
    let b64 = int_lanes(type<byte64>) $(k) => sv[(k * 5) % 7]
    let acc16 = int_lanes(type<vint16>) $(k) => k == 15 ? -2147483648l : int64(k * 3 + g_verb_seed)
    fail_if_not(failed, "idot4 byte64", idot4_ok(idot4(a64, b64), vint16(0), a64, b64))
    fail_if_not(failed, "idot4 acc byte64", idot4_ok(idot4(acc16, a64, b64), acc16, a64, b64))
    fail_if_not(failed, "idot4 ubyte64", idot4_ok(idot4(u64, b64), vint16(0), u64, b64))
    fail_if_not(failed, "idot4 acc ubyte64", idot4_ok(idot4(acc16, u64, b64), acc16, u64, b64))
    return <- failed
}

[test(description = "idot4 on byte32 and byte64, with a signed or an unsigned (zero-extended) first operand, dots each group of four lanes into a vint8 or vint16 lane, with and without an accumulator, wrapping when the sum leaves the int range; under the JIT the worker is compiled.")]
def test_lattice_wide_idot4(t : T?) {
    verb_failures_none(t, "idot4", wide_idot4_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@wide_idot4_failures), "wide_idot4_failures is compiled")
    }
}

def private wide_shuffle_ok(got : auto(LT); lut : LT; idx : auto(IT)) : bool {
    for (i in range(typeinfo vector_dim(type<LT>))) {
        return false if (int(got[i]) != int(lut[(i & ~15) + (int(idx[i]) & 15)]))
    }
    return true
}

def private wide_shuffle_failures() : array<string> {
    var failed : array<string>
    let lut32 = int_lanes(type<byte32>) $(k) => int64(k * 7 - 100)
    let idx32 = int_lanes(type<ubyte32>) $(k) => int64((k * 11 + g_verb_seed) & 255)
    fail_if_not(failed, "shuffle byte32", wide_shuffle_ok(shuffle(lut32, idx32), lut32, idx32))
    let lut64 = int_lanes(type<byte64>) $(k) => int64(k * 5 - 128)
    let idx64 = int_lanes(type<ubyte64>) $(k) => k == 0 ? 255l : (k == 1 ? 16l :
        int64((k * 13 + g_verb_seed) & 255))
    fail_if_not(failed, "shuffle byte64", wide_shuffle_ok(shuffle(lut64, idx64), lut64, idx64))
    return <- failed
}

[test(description = "shuffle on byte32 and byte64 with a ubyte32 or ubyte64 index looks up inside each 16-byte block: lane i reads the table at its block's start plus idx[i] & 15, so an index of 16 or 255 stays inside the block; under the JIT the worker is compiled.")]
def test_lattice_wide_shuffle(t : T?) {
    verb_failures_none(t, "shuffle", wide_shuffle_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@wide_shuffle_failures), "wide_shuffle_failures is compiled")
    }
}

[sideeffects]
def private zip_failures() : array<string> {
    var failed : array<string>
    var a, b : byte16
    var ua, ub : ubyte16
    for (i in range(16)) {
        a[i] = int8(i * 7 - 50)
        b[i] = int8(100 - i * 9)
        ua[i] = uint8(i * 13 + 128)
        ub[i] = uint8(250 - i * 11)
    }
    let lo = zip_low(a, b)
    let hi = zip_high(a, b)
    let ev = unzip_even(a, b)
    let od = unzip_odd(a, b)
    let ulo = zip_low(ua, ub)
    let uhi = zip_high(ua, ub)
    let uev = unzip_even(ua, ub)
    let uod = unzip_odd(ua, ub)
    for (i in range(16)) {
        let half = i / 2
        let from_b = (i & 1) != 0
        let at = (2 * i) % 16
        if (lo[i] != (from_b ? b[half] : a[half]) || ulo[i] != (from_b ? ub[half] : ua[half])) {
            failed |> push("zip_low lane {i}")
        }
        if (hi[i] != (from_b ? b[8 + half] : a[8 + half])
            || uhi[i] != (from_b ? ub[8 + half] : ua[8 + half])) {
            failed |> push("zip_high lane {i}")
        }
        if (ev[i] != (i < 8 ? a[at] : b[at]) || uev[i] != (i < 8 ? ua[at] : ub[at])) {
            failed |> push("unzip_even lane {i}")
        }
        if (od[i] != (i < 8 ? a[at + 1] : b[at + 1])
            || uod[i] != (i < 8 ? ua[at + 1] : ub[at + 1])) {
            failed |> push("unzip_odd lane {i}")
        }
    }
    return <- failed
}

[test(description = "zip_low and zip_high interleave the low and the high eight bytes of two 16-byte vectors, and unzip_even and unzip_odd take their even and odd bytes, on signed and unsigned bytes alike")]
def test_lattice_zip_unzip(t : T?) {
    verb_failures_none(t, "zip", zip_failures())
    if (jit_enabled()) {
        t |> success(is_jit_function(@@zip_failures), "zip_failures is compiled")
    }
}

// m is a compare mask: each lane all ones where holds(k), zero
// elsewhere
def private mask_is(m : auto(MT); holds : block<(k : int) : bool>) : bool {
    for (k in range(typeinfo vector_dim(type<MT>))) {
        let want = invoke(holds, k) ? MT(-1)[0] : MT(0)[0]
        return false if (lane_value(m[k]) != lane_value(want))
    }
    return true
}

def private lane_value(x : int8) : int64 => int64(x)
def private lane_value(x : uint8) : int64 => int64(x)
def private lane_value(x : int16) : int64 => int64(x)
def private lane_value(x : uint16) : int64 => int64(x)
def private lane_value(x : int) : int64 => int64(x)
def private lane_value(x : uint) : int64 => int64(x)
def private lane_value(x : float) : float => x
def private lane_value(x : float16) : float => float(x)

def private compare_failures(a, b : auto(VT)) : array<string> {
    var failed : array<string>
    fail_if_not(failed, "cmp_eq",
        mask_is(cmp_eq(a, b)) $(k) => lane_value(a[k]) == lane_value(b[k]))
    fail_if_not(failed, "cmp_ne",
        mask_is(cmp_ne(a, b)) $(k) => lane_value(a[k]) != lane_value(b[k]))
    fail_if_not(failed, "cmp_lt", mask_is(cmp_lt(a, b)) $(k) => lane_value(a[k]) < lane_value(b[k]))
    fail_if_not(failed, "cmp_le",
        mask_is(cmp_le(a, b)) $(k) => lane_value(a[k]) <= lane_value(b[k]))
    fail_if_not(failed, "cmp_gt", mask_is(cmp_gt(a, b)) $(k) => lane_value(a[k]) > lane_value(b[k]))
    fail_if_not(failed, "cmp_ge",
        mask_is(cmp_ge(a, b)) $(k) => lane_value(a[k]) >= lane_value(b[k]))
    let top = select(cmp_gt(a, b), a, b)
    let bottom = select(cmp_lt(a, b), a, b)
    for (k in range(typeinfo vector_dim(type<VT>))) {
        let x = lane_value(a[k])
        let y = lane_value(b[k])
        let hiPick = x > y ? x : y   // nolint:PERF015 - select's NaN-lane pick, max differs
        let loPick = x < y ? x : y   // nolint:PERF015 - select's NaN-lane pick, min differs
        let hiGot = lane_value(top[k])
        let loGot = lane_value(bottom[k])
        fail_if_not(failed, "select max lane {k}",
            hiPick == hiPick ? hiGot == hiPick : hiGot != hiGot)
        fail_if_not(failed, "select min lane {k}",
            loPick == loPick ? loGot == loPick : loGot != loGot)
    }
    return <- failed
}

def private int_compare_failures(_t : type<auto(VT)>) : array<string> {
    let bits = lane_bits_of(type<VT>)
    let signed_lane = lane_signed_of(type<VT>)
    let lo = lane_min(bits, signed_lane)
    let hi = lane_max(bits, signed_lane)
    let av = fixed_array<int64>(lo, hi, 0l, wrap64(-1l, bits, signed_lane), 1l, hi, 5l, lo, 100l)
    let bv = fixed_array<int64>(hi, lo, 0l, 1l, wrap64(-1l, bits, signed_lane), hi, 6l, lo + 1l,
        99l)
    let a = int_lanes(type<VT>) $(k) => av[(k + g_verb_seed) % 9]
    let b = int_lanes(type<VT>) $(k) => bv[(k + g_verb_seed) % 9]
    return <- compare_failures(a, b)
}

def private float_compare_failures(_t : type<auto(VT)>) : array<string> {
    let unordered = HOST_FAST_MATH ? 7.0 : sqrt(float(-g_verb_seed))
    let av = fixed_array(1.0, 2.0, 3.0, -0.0, unordered, 1.0, -0.5, 65504.0, unordered)
    let bv = fixed_array(2.0, 1.0, 3.0, 0.0, 1.0, unordered, -0.25, -65504.0, unordered)
    let a = float_lanes(type<VT>) $(k) => av[(k + g_verb_seed) % 9]
    let b = float_lanes(type<VT>) $(k) => bv[(k + g_verb_seed) % 9]
    return <- compare_failures(a, b)
}

def private select_bits_failures() : array<string> {
    var failed : array<string>
    let m = int_lanes(type<ubyte64>) $(k) => int64((k * 37 + g_verb_seed) & 255)
    let a = int_lanes(type<ubyte64>) $(k) => int64((k * 91) & 255)
    let b = int_lanes(type<ubyte64>) $(k) => int64((k * 53 + 7) & 255)
    fail_if_not(failed, "select ubyte64 bits",
        int_lanes_are(select(m, a, b)) $(k) => (int64(m[k]) & int64(a[k])) |
            (~int64(m[k]) & int64(b[k]) & 255l))
    let mi = int_lanes(type<vint8>) $(k) => int64(k * 16843009 + g_verb_seed)
    let ai = int_lanes(type<vint8>) $(k) => int64(-k * 12345)
    let bi = int_lanes(type<vint8>) $(k) => int64(k * 777777)
    fail_if_not(failed, "select vint8 bits",
        int_lanes_are(select(mi, ai, bi)) $(k) => int64((mi[k] & ai[k]) | (~mi[k] & bi[k])))
    let mh = int_lanes(type<short16>) $(k) => k % 2 == 0 ? -1l : 0l
    let ah = half16(1.5)
    let bh = half16(-2.0)
    let sh = select(mh, ah, bh)
    for (k in range(16)) {
        fail_if_not(failed, "select half16 lane {k}", float(sh[k]) == (k % 2 == 0 ? 1.5 : -2.0))
    }
    return <- failed
}

[test(description = "cmp_eq, cmp_ne, cmp_lt, cmp_le, cmp_gt and cmp_ge compare two vectors lane by lane into a mask that is all ones where the compare holds - an integer vector's mask is its own type (signed lanes compare signed, unsigned lanes unsigned), a float or vfloat mask is the int vector of its lane count, a half mask is the short vector - a NaN lane is unequal to everything and unordered; select takes each bit from a where the mask bit is set, so select of a compare picks the lane-wise maximum and minimum; checked on every lane kind and on widths 2, 3, 4, 8, 16, 32 and 64; under the JIT the worker is compiled.")]
def test_lattice_compare_and_select(t : T?) {
    let fm : int2 = cmp_lt(float2(1.0), float2(2.0))
    let vfm : vint16 = cmp_lt(vfloat16(1.0), vfloat16(2.0))
    let hm : short8 = cmp_lt(half8(1.0), half8(2.0))
    let hwm : short32 = cmp_lt(half32(1.0), half32(2.0))
    let bm : ubyte64 = cmp_lt(ubyte64(1u), ubyte64(2u))
    t |> equal(fm[1] + vfm[15] + int(hm[7]) + int(hwm[31]), -4)
    t |> equal(int(bm[63]), 255)
    verb_failures_none(t, "float2", float_compare_failures(type<float2>))
    verb_failures_none(t, "float3", float_compare_failures(type<float3>))
    verb_failures_none(t, "float4", float_compare_failures(type<float4>))
    verb_failures_none(t, "vfloat8", float_compare_failures(type<vfloat8>))
    verb_failures_none(t, "vfloat16", float_compare_failures(type<vfloat16>))
    verb_failures_none(t, "half2", float_compare_failures(type<half2>))
    verb_failures_none(t, "half4", float_compare_failures(type<half4>))
    verb_failures_none(t, "half8", float_compare_failures(type<half8>))
    verb_failures_none(t, "half16", float_compare_failures(type<half16>))
    verb_failures_none(t, "half32", float_compare_failures(type<half32>))
    verb_failures_none(t, "int2", int_compare_failures(type<int2>))
    verb_failures_none(t, "int3", int_compare_failures(type<int3>))
    verb_failures_none(t, "uint4", int_compare_failures(type<uint4>))
    verb_failures_none(t, "vint8", int_compare_failures(type<vint8>))
    verb_failures_none(t, "vint16", int_compare_failures(type<vint16>))
    verb_failures_none(t, "vuint8", int_compare_failures(type<vuint8>))
    verb_failures_none(t, "vuint16", int_compare_failures(type<vuint16>))
    verb_failures_none(t, "short3", int_compare_failures(type<short3>))
    verb_failures_none(t, "short16", int_compare_failures(type<short16>))
    verb_failures_none(t, "short32", int_compare_failures(type<short32>))
    verb_failures_none(t, "ushort2", int_compare_failures(type<ushort2>))
    verb_failures_none(t, "ushort8", int_compare_failures(type<ushort8>))
    verb_failures_none(t, "ushort32", int_compare_failures(type<ushort32>))
    verb_failures_none(t, "byte4", int_compare_failures(type<byte4>))
    verb_failures_none(t, "byte16", int_compare_failures(type<byte16>))
    verb_failures_none(t, "byte64", int_compare_failures(type<byte64>))
    verb_failures_none(t, "ubyte3", int_compare_failures(type<ubyte3>))
    verb_failures_none(t, "ubyte8", int_compare_failures(type<ubyte8>))
    verb_failures_none(t, "ubyte32", int_compare_failures(type<ubyte32>))
    verb_failures_none(t, "select bits", select_bits_failures())
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@select_bits_failures), "select_bits_failures is compiled")
    }
}

// The 8-bit verbs' operands, 16 pairs a vector: pair p is lane value
// p >> 8 against p & 255, read signed or unsigned by the lane type.
// `seed` rotates the start (no call folds pre-JIT); all 65,536 run.

def private exhaustive_avg_sub_sat_misses(seed : int) : int {
    var bad = 0
    for (blk in range(4096)) {
        var a, b : ubyte16
        for (k in range(16)) {
            let p = (blk * 16 + k + seed) & 0xFFFF
            a[k] = uint8(p >> 8)
            b[k] = uint8(p & 255)
        }
        let av = avg(a, b)
        let sv = sub_sat(a, b)
        for (k in range(16)) {
            let x = int(a[k])
            let y = int(b[k])
            bad++ if (int(av[k]) != (x + y + 1) >> 1)
            bad++ if (int(sv[k]) != max(x - y, 0))
        }
    }
    return bad
}

def private exhaustive_abs_misses(seed : int) : int {
    var bad = 0
    for (blk in range(16)) {
        var a : byte16
        for (k in range(16)) {
            a[k] = int8((((blk * 16 + k + seed) & 255) ^ 0x80) - 0x80)
        }
        let r = abs(a)
        for (k in range(16)) {
            let x = int(a[k])
            let want = x == -128 ? -128 : abs(x)
            bad++ if (int(r[k]) != want)
        }
    }
    return bad
}

def private exhaustive_compare_misses(_t : type<auto(VT)>; seed : int) : int {
    let signed_lane = lane_signed_of(type<VT>)
    let ones = signed_lane ? -1 : 255
    var bad = 0
    for (blk in range(4096)) {
        var a, b : VT -const
        for (k in range(16)) {
            let p = (blk * 16 + k + seed) & 0xFFFF
            a[k] = VT(p >> 8)[0]
            b[k] = VT(p & 255)[0]
        }
        let eq = cmp_eq(a, b)
        let lt = cmp_lt(a, b)
        for (k in range(16)) {
            let p = (blk * 16 + k + seed) & 0xFFFF
            let x = signed_lane ? ((p >> 8) ^ 0x80) - 0x80 : p >> 8
            let y = signed_lane ? ((p & 255) ^ 0x80) - 0x80 : p & 255
            bad++ if (int(eq[k]) != (x == y ? ones : 0))
            bad++ if (int(lt[k]) != (x < y ? ones : 0))
        }
    }
    return bad
}

def private exhaustive_byte16_compare_misses(seed : int) : int =>
    exhaustive_compare_misses(type<byte16>, seed)
def private exhaustive_ubyte16_compare_misses(seed : int) : int =>
    exhaustive_compare_misses(type<ubyte16>, seed)

[test(description = "avg and sub_sat of ubyte16 match (a + b + 1) >> 1 and max(a - b, 0) for every one of the 65,536 operand pairs; under the JIT the worker is compiled.")]
def test_lattice_exhaustive_avg_and_sub_sat(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@exhaustive_avg_sub_sat_misses),
        "the worker is compiled")
    t |> equal(exhaustive_avg_sub_sat_misses(g_verb_seed), 0, "lanes that miss the scalar answer")
}

[test(description = "abs of byte16 is each lane's magnitude for every one of the 256 lane values, -128 staying -128; under the JIT the worker is compiled.")]
def test_lattice_exhaustive_abs(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@exhaustive_abs_misses),
        "the worker is compiled")
    t |> equal(exhaustive_abs_misses(g_verb_seed), 0, "lanes that miss the scalar answer")
}

[test(description = "cmp_eq and cmp_lt of byte16 (signed) and ubyte16 (unsigned) give an all-ones lane exactly where the scalar compare holds, for every one of the 65,536 operand pairs; under the JIT the workers are compiled.")]
def test_lattice_exhaustive_compare(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@exhaustive_byte16_compare_misses),
        "the byte16 worker is compiled")
    t |> success(!jit_enabled() || is_jit_function(@@exhaustive_ubyte16_compare_misses),
        "the ubyte16 worker is compiled")
    t |> equal(exhaustive_byte16_compare_misses(g_verb_seed), 0,
        "byte16 lanes that miss the scalar answer")
    t |> equal(exhaustive_ubyte16_compare_misses(g_verb_seed), 0,
        "ubyte16 lanes that miss the scalar answer")
}
