options gen2

require dastest/testing_boost public
require UnitTest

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

def private mk_lut() : byte16 => byte16(10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, -10, -20, -30, -40)

def private shuffle_masked() : byte16 {
    // indices 31 and 16 exercise the &15 mask (tbl-with-mask / pshufb-positive semantic)
    return shuffle(mk_lut(), ubyte16(15u, 14u, 13u, 12u, 0u, 1u, 2u, 3u, 31u, 16u, 5u, 5u, 5u, 5u, 7u, 8u))
}

def private shuffle_identity() : byte16 =>
    shuffle(mk_lut(), ubyte16(0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u))

[test(description = "idot4, idot and the byte table shuffle give the hand-computed results with exact lanes on every tier")]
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
}

def private make_all_lattice(seed : int) : AllLattice {
    return AllLattice(f = float16(float(seed)), h2 = half2(seed), h3 = half3(seed),
                      h4 = half4(seed), h8 = half8(seed), s2 = short2(seed), s3 = short3(seed),
                      s4 = short4(seed), s8 = short8(seed), us2 = ushort2(seed),
                      us3 = ushort3(seed), us4 = ushort4(seed), us8 = ushort8(seed),
                      b2 = byte2(seed), b3 = byte3(seed), b4 = byte4(seed), b8 = byte8(seed),
                      b16 = byte16(seed), ub2 = ubyte2(seed), ub3 = ubyte3(seed),
                      ub4 = ubyte4(seed), ub8 = ubyte8(seed), ub16 = ubyte16(seed))
}

def private same_all_lattice(a, b : AllLattice) : bool {
    let halves = a.f == b.f && a.h2 == b.h2 && a.h3 == b.h3 && a.h4 == b.h4 && a.h8 == b.h8
    let shorts = a.s2 == b.s2 && a.s3 == b.s3 && a.s4 == b.s4 && a.s8 == b.s8
    let ushorts = a.us2 == b.us2 && a.us3 == b.us3 && a.us4 == b.us4 && a.us8 == b.us8
    let bytes = a.b2 == b.b2 && a.b3 == b.b3 && a.b4 == b.b4 && a.b8 == b.b8 && a.b16 == b.b16
    let ubytes = a.ub2 == b.ub2 && a.ub3 == b.ub3 && a.ub4 == b.ub4 && a.ub8 == b.ub8
    return halves && shorts && ushorts && bytes && ubytes && a.ub16 == b.ub16
}

[test(description = "float16 and each of the 22 small vector types has its own row in the hash walker and in the binary serializer: two values of one type that differ hash differently, and a save and load brings every field of a struct back")]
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

[never_inline, no_aot]
def private extern_half_negate(h : float16) : float16 => test_half_negate(h)

[test(description = "A scalar float16 crosses a bound C++ function by value in every tier; under the JIT the function that calls it stays in the interpreter, because the wrapper has no form for a scalar float16.")]
def test_lattice_scalar_half_extern(t : T?) {
    let h = float16(float(g_small_lane_seed) * 1.5)
    t |> success(extern_half_negate(h) == float16(-1.5))
    if (jit_enabled()) {
        t |> success(!is_jit_function(@@extern_half_negate), "extern_half_negate is not compiled")
    }
}
