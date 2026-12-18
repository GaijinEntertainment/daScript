options gen2
require dastest/testing_boost public
require daslib/json_boost
require daslib/templates
require daslib/apply
require daslib/strings_boost
require _every_value_type

def test_equ(t : T?; x : auto(TT)) {
    var jv = JV(x)
    // to_log(LOG_INFO, "{x}:{typeinfo(typename x)} serialized as {write_json(jv)}\n")
    // Generic driver: TT can be scalar or struct/table — keep from_JV uniform.
    t |> equal(x, from_JV(jv, decltype_noref(x)))  // nolint:STYLE020
    unsafe {
        delete jv
    }
}

[test(description = "scalar types round-trip through JSON")]
def basic_types(t : T?) {
    test_equ(t, 1)
    test_equ(t, 2u)
    test_equ(t, int8(1))
    test_equ(t, 2u8)
    test_equ(t, int16(1))
    test_equ(t, uint16(2))
    test_equ(t, 1234567890123456789l)
    test_equ(t, 0x1234567812345678ul)
    test_equ(t, 1.)
    test_equ(t, 2.lf)
    test_equ(t, bitfield(13))
}

[test(description = "vector types round-trip through JSON")]
def vector_types(t : T?) {
    test_equ(t, float2(1, 2))
    test_equ(t, float3(1, 2, 3))
    test_equ(t, float4(1, 2, 3, 4))
    test_equ(t, int2(1, 2))
    test_equ(t, int3(1, 2, 3))
    test_equ(t, int4(1, 2, 3, 4))
    test_equ(t, uint2(1, 2))
    test_equ(t, uint3(1, 2, 3))
    test_equ(t, uint4(1, 2, 3, 4))
}

def test_array_form(t : T?; jsonText : string; want : auto(VecT)) {
    var err : string
    var v = read_json(jsonText, err)
    t |> equal(empty(err), true, "read_json '{jsonText}' parses: {err}")
    t |> equal(from_JV(v, type<VecT>, default<VecT>), want, "from_JV<vec> '{jsonText}'")
    unsafe {
        delete v
    }
}

[test(description = "from_JV accepts the array form of a vector as well as the object form")]
def vector_array_form(t : T?) {
    //! from_JV<vecN> accepts the JSON array form '[x,y,z,w]' (what sprint_json /
    //! debug_json_value emit) in addition to the object form '{x,y,z,w}' (what
    //! JV(vec) emits). Both shapes round-trip to the same vector value.
    test_array_form(t, "[1, 2]", float2(1, 2))
    test_array_form(t, "[1, 2, 3]", float3(1, 2, 3))
    test_array_form(t, "[1, 2, 3, 4]", float4(1, 2, 3, 4))
    test_array_form(t, "[1, 2]", int2(1, 2))
    test_array_form(t, "[1, 2, 3]", int3(1, 2, 3))
    test_array_form(t, "[1, 2, 3, 4]", int4(1, 2, 3, 4))
    test_array_form(t, "[1, 2]", uint2(1, 2))
    test_array_form(t, "[1, 2, 3]", uint3(1, 2, 3))
    test_array_form(t, "[1, 2, 3, 4]", uint4(1, 2, 3, 4))
    // Short / empty arrays fall back to default field-by-field.
    test_array_form(t, "[]", float3(0, 0, 0))
    test_array_form(t, "[7]", float3(7, 0, 0))
    test_array_form(t, "[7, 8]", float3(7, 8, 0))
    // Object form still works after the array-form branch.
    var err : string
    var obj = read_json("\{\"x\":1, \"y\":2, \"z\":3\}", err)
    t |> equal(from_JV(obj, type<float3>, default<float3>), float3(1, 2, 3),
               "object form still accepted")
    unsafe {
        delete obj
    }
}

enum FooBar {
    foo
    bar
}

[test(description = "enums round-trip through JSON")]
def enum_types(t : T?) {
    test_equ(t, FooBar.foo)
    test_equ(t, FooBar.bar)
}

struct SFoo {
    a : int
    b : float
}

def operator ==(a, b : SFoo | #) => a.a == b.a && a.b == b.b

struct NFoo {
    c : double
    s : SFoo
}

def operator ==(a, b : NFoo) => a.c == b.c && a.s == b.s

[test(description = "structs round-trip through JSON")]
def struct_types(t : T?) {
    test_equ(t, SFoo(a = 1, b = 2.))
    test_equ(t, NFoo(c = 1.lf, s = SFoo(a = 1, b = 2.)))
}

def operator ==(a, b : int[4]) {
    for (A, B in a, b) {
        return false if (A != B)
    }
    return true
}

def operator ==(a, b : SFoo[2] | #) {
    for (A, B in a, b) {
        return false if (!(A == B))
    }
    return true
}

[test(description = "fixed arrays round-trip through JSON")]
def dim_types(t : T?) {
    test_equ(t, fixed_array<int>(1, 2, 3, 4))
    test_equ(t, [SFoo(a=1, b=2.), SFoo(a=2, b=3.)])
}

def operator ==(a, b : array<int>) {
    for (A, B in a, b) {
        return false if (A != B)
    }
    return true
}

def operator ==(a, b : array<SFoo>) {
    for (A, B in a, b) {
        return false if (!(A == B))
    }
    return true
}

[test(description = "arrays round-trip through JSON")]
def array_types(t : T?) {
    test_equ(t, array<int>(1, 2, 3, 4))
    test_equ(t, [SFoo(a=1, b=2.), SFoo(a=2, b=3.)])
}

typedef TFoo = tuple<int; float; string>

def operator ==(a, b : TFoo | #) => a._0 == b._0 && a._1 == b._1 && a._2 == b._2

[test(description = "tuples round-trip through JSON")]
def tuple_types(t : T?) {
    test_equ(t, (1, 2.0, "3"))
}

def op_equ_tab(a, b : table<string; auto(TT)>) {
    return false if (a |> length != b |> length)
    for (k, v in keys(a), values(a)) {
        return false if (!(b |> key_exists(k)))
        var same = false
        b |> get(k) $(pv) {
            same = pv == v
        }
    }
    return true
}

def operator ==(a, b : table<string; int>) => op_equ_tab(a, b)

def operator ==(a, b : table<string; SFoo>) => op_equ_tab(a, b)

[test(description = "string-keyed tables round-trip through JSON")]
def string_table(t : T?) {
    test_equ(t, {"one" => 1, "two" => 2})
    test_equ(t, {"tab1" => SFoo(a = 1, b = 2.), "tab2" => SFoo(a = 2, b = 3.)})
}

variant VFoo {
    i : int
    f : float
}

def operator ==(a, b : VFoo) {
    if ((a is i) && (b is i)) {
        return (a as i) == (b as i)
    } elif ((a is f) && (b is f)) {
        return (a as f) == (b as f)
    } else {
        return false
    }
}

[test(description = "variants round-trip through JSON")]
def variant_types(t : T?) {
    test_equ(t, VFoo(i = 1))
    test_equ(t, VFoo(f = 1.))
}

struct MFoo {
    a : int
    b : float
    c : array<int>
}

def operator ==(a, b : MFoo) {
    return false if (a.c |> length != b.c |> length)
    for (ac, bc in a.c, b.c) {
        return false if (ac != bc)
    }
    return a.a == b.a && a.b == b.b
}

[test(description = "a struct with a move-only field round-trips through JSON")]
def moveable_struct_types(t : T?) {
    test_equ(t, MFoo(a = 1, b = 2., c <- array<int>(1, 2, 3)))
}

[test(description = "every workhorse and vector type converts through JV and back through from_JV, which also reads sprint_json's form, and sscan_json reads it back too; a vector is the object form up to 4 lanes and an array of its lanes past that; a float16 read from a non-number is the given default, 0 when none is given; the fixture has a field of every workhorse and vector type in the Type enum, and every other Type is on its list of non-value types")]
def test_every_value_type_json(t : T?) {
    let sample = every_value_type()
    let printed = sprint_json(sample, false)
    let js = JV(sample)
    apply(sample) $(name : string; field) {
        static_if (typeinfo is_vector(field)) {
            let lanes = js?[name]
            static_if (typeinfo vector_dim(field) <= 4) {
                t |> success(lanes is _object, "{name}: JV is the object form")
            } else {
                let dim = typeinfo vector_dim(field)
                let isLaneArray = lanes is _array && length(lanes as _array) == dim
                t |> success(isLaneArray, "{name}: JV is an array of its lanes")
            }
        }
    }
    t |> equal(sprint_json(from_JV(js, type<EveryValueType>), false), printed)
    var error : string
    let reread = from_JV(read_json(printed, error), type<EveryValueType>)
    t |> equal(sprint_json(reread, false), printed)
    var scanned : EveryValueType
    t |> equal(sscan_json(printed, scanned), true)
    t |> equal(sprint_json(scanned, false), printed)
    t |> equal(from_JV(JV("text"), type<float16>, 2.h), 2.h)
    t |> equal(from_JV(JV("text"), type<float16>), 0.h)
    t |> equal(join(value_types_missing(sample), ", "), "")
}
