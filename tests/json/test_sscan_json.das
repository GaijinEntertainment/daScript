options gen2
options rtti
options no_unused_block_arguments = false
options no_unused_function_arguments = false

require dastest/testing_boost public
require daslib/rtti
require math
require strings

// ============================================================
//  shared types
// ============================================================

struct Inner {
    x : int
    y : float
}

struct Outer {
    inner : Inner
    name : string
}

struct WithPtr {
    inner : Inner?
    tag : string
}

struct WithArrays {
    ints : array<int>
    strings : array<string>
    inners : array<Inner>
    ptrs : array<Inner?>
}

struct WithRename {
    @rename _type : string
    @rename _from : string
    value : int
}

enum Color {
    red
    green
    blue
}

struct WithEnum {
    color : Color
}

struct RoundTrip {
    x : int
    y : float
    name : string
    flag : bool
    inner : Inner?
    items : array<int>
}

struct Level3 {
    value : int
}

struct Level2 {
    l3 : Level3?
}

struct Level1 {
    l2 : Level2?
    name : string
}

struct Message {
    id : int64
    text : string
    @rename _from : string
}

struct Updates {
    messages : array<Message?>
}

struct BasicTypes {
    b : bool
    i : int
    u : uint
    i64 : int64
    u64 : uint64
    f : float
    d : double
    s : string
    i8 : int8
    u8 : uint8
    i16 : int16
    u16 : uint16
}

// ============================================================
//  test: basic scalar types
// ============================================================

[test(description = "sscan_json reads every scalar type into a struct")]
def test_basic_scalars(t : T?) {
    t |> run("all scalar types") @(t : T?) {
        var v : BasicTypes
        let ok = sscan_json("\{\"b\":true,\"i\":-42,\"u\":100,\"i64\":9999999999,\"u64\":8888888888,\"f\":3.14,\"d\":2.718281828,\"s\":\"hello\",\"i8\":-1,\"u8\":255,\"i16\":-1000,\"u16\":65000\}", v)
        t |> success(ok)
        t |> equal(v.b, true)
        t |> equal(v.i, -42)
        t |> equal(v.u, 100u)
        t |> equal(v.i64, 9999999999l)
        t |> equal(v.u64, 8888888888ul)
        t |> success(v.f > 3.13 && v.f < 3.15, "float approx")
        t |> success(v.d > 2.71lf && v.d < 2.72lf, "double approx")
        t |> equal(v.s, "hello")
        t |> equal(v.i8, int8(-1))
        t |> equal(v.u8, 255u8)
        t |> equal(v.i16, int16(-1000))
        t |> equal(v.u16, uint16(65000))
    }
}

let private pos_inf = unsafe(reinterpret<double>(0x7FF0000000000000ul))
let private quiet_nan = unsafe(reinterpret<double>(0x7FF8000000000000ul))

struct NonFiniteReals {
    low : double
    high : float
    nan : double
    point : float2
    half : float16
}

[test(description = "non-finite reals round-trip through sprint_json and sscan_json, skip under unknown keys, and malformed tokens are refused")]
def test_non_finite_reals(t : T?) {
    t |> run("round-trip through sprint_json") @(t : T?) {
        let src = NonFiniteReals(low = -pos_inf, high = float(pos_inf),
            nan = quiet_nan, point = float2(-float(pos_inf), 1.5),
            half = float16(-float(pos_inf)))
        var dst : NonFiniteReals
        t |> success(sscan_json(sprint_json(src, false), dst))
        t |> equal(dst.low, -pos_inf)
        t |> equal(dst.high, float(pos_inf))
        t |> success(is_nan(dst.nan))
        t |> equal(dst.point.x, -float(pos_inf))
        t |> equal(dst.point.y, 1.5)
        t |> equal(float(dst.half), -float(pos_inf))
    }
    t |> run("unknown nested fields skip non-finite reals") @(t : T?) {
        var dst : Inner
        let text = ("\{\"a\":-Infinity,\"b\":NaN,\"c\":Infinity," +
            "\"nested\":[NaN,\{\"deep\":[Infinity,-Infinity,1.5]\}]," +
            "\"x\":3,\"y\":2.5\}")
        t |> success(sscan_json(text, dst))
        t |> equal(dst.x, 3)
        t |> equal(dst.y, 2.5)
    }
    t |> run("complete input") @(t : T?) {
        for (text in ["NaN", "Infinity", "-Infinity"]) {
            check_scan_complete(t, text, 0.0lf)
        }
    }
    t |> run("malformed tokens are refused") @(t : T?) {
        for (value in ["inf", "-inf", "nan", "-NaN", "+Infinity",
                "N", "Na", "I", "In", "Inf", "Infi", "Infin", "Infini",
                "Infinit", "-", "-I", "-In", "-Inf", "-Infi", "-Infin",
                "-Infini", "-Infinit", "NaNx", "Infinityx", "-Infinityx",
                "NaN0", "Infinity0", "-Infinity0", "NaN.", "Infinitye1"]) {
            var scalar : double
            t |> success(!sscan_json(value, scalar), value)
            var dst : NonFiniteReals
            t |> success(!sscan_json("\{\"low\":{value}\}", dst), value)
            var unknown : Inner
            t |> success(!sscan_json("\{\"other\":[{value}]\}", unknown),
                value)
        }
    }
}

def private check_scan_real_scalar(t : T?; witness : auto(TT)) {
    for ((text, expected) in [("Infinity", pos_inf),
            ("-Infinity", -pos_inf), ("NaN", quiet_nan),
            ("1.5", 1.5lf)]) {
        for (space in ["", " ", "\t", "\n", "\r"]) {
            var value : TT
            t |> success(sscan_json("{space}{text}{space}", value), text)
            t |> numericEqual(double(float(value)), expected)
        }
    }
}

[test(description = "sscan_json reads NaN, Infinity and -Infinity into float, double, containers and vector keys")]
def test_scan_non_finite_scalars(t : T?) {
    check_scan_real_scalar(t, 0.0lf)
    check_scan_real_scalar(t, 0.0)
    var integers : array<int>
    t |> success(!sscan_json("[Infinity]", integers))
    var values : array<array<double>>
    t |> strictEqual(sscan_json("[[NaN,Infinity],[-Infinity,1.5]]", values),
        true)
    t |> numericEqual(values[0][0], quiet_nan)
    t |> equal(values[0][1], pos_inf)
    t |> equal(values[1][0], -pos_inf)
    t |> equal(values[1][1], 1.5lf)
    var keyed : table<float2; int>
    t |> success(sscan_json("\{\"[Infinity,-Infinity]\":7\}", keyed))
    t |> equal(keyed?[float2(float(pos_inf), -float(pos_inf))] ?? 0, 7)
}

// ============================================================
//  test: nested struct
// ============================================================

[test(description = "sscan_json reads a nested struct by value")]
def test_nested_struct(t : T?) {
    t |> run("by value") @(t : T?) {
        var v : Outer
        let ok = sscan_json("\{\"inner\":\{\"x\":10,\"y\":2.5\},\"name\":\"outer\"\}", v)
        t |> success(ok)
        t |> equal(v.inner.x, 10)
        t |> success(v.inner.y > 2.4 && v.inner.y < 2.6, "nested y")
        t |> equal(v.name, "outer")
    }
}

// ============================================================
//  test: struct pointer
// ============================================================

[test(description = "sscan_json fills a non-null struct pointer and leaves a null one null")]
def test_struct_pointer(t : T?) {
    t |> run("non-null pointer") @(t : T?) {
        var v : WithPtr
        let ok = sscan_json("\{\"inner\":\{\"x\":7,\"y\":1.0\},\"tag\":\"ptr\"\}", v)
        t |> success(ok)
        t |> success(v.inner != null, "ptr not null")
        t |> equal(v.inner.x, 7)
        t |> equal(v.tag, "ptr")
    }
    t |> run("null pointer") @(t : T?) {
        var v : WithPtr
        let ok = sscan_json("\{\"inner\":null,\"tag\":\"nil\"\}", v)
        t |> success(ok)
        t |> success(v.inner == null, "ptr is null")
        t |> equal(v.tag, "nil")
    }
}

// ============================================================
//  test: arrays
// ============================================================

[test(description = "sscan_json fills arrays, empties them and clears them on a re-scan")]
def test_arrays(t : T?) {
    t |> run("mixed arrays") @(t : T?) {
        var v : WithArrays
        let ok = sscan_json("\{\"ints\":[1,2,3],\"strings\":[\"a\",\"b\"],\"inners\":[\{\"x\":1,\"y\":1.0\},\{\"x\":2,\"y\":2.0\}],\"ptrs\":[\{\"x\":10,\"y\":10.0\},null,\{\"x\":30,\"y\":30.0\}]\}", v)
        t |> success(ok)
        t |> equal(length(v.ints), 3)
        t |> equal(v.ints[0], 1)
        t |> equal(v.ints[2], 3)
        t |> equal(length(v.strings), 2)
        t |> equal(v.strings[0], "a")
        t |> equal(length(v.inners), 2)
        t |> equal(v.inners[1].x, 2)
        t |> equal(length(v.ptrs), 3)
        t |> success(v.ptrs[0] != null, "ptrs[0] not null")
        t |> success(v.ptrs[1] == null, "ptrs[1] null")
        t |> success(v.ptrs[2] != null, "ptrs[2] not null")
        t |> equal(v.ptrs[0].x, 10)
        t |> equal(v.ptrs[2].x, 30)
    }
    t |> run("empty arrays") @(t : T?) {
        var v : WithArrays
        let ok = sscan_json("\{\"ints\":[],\"strings\":[],\"inners\":[],\"ptrs\":[]\}", v)
        t |> success(ok)
        t |> equal(length(v.ints), 0)
    }
    t |> run("array clear on re-scan") @(t : T?) {
        var v <- WithArrays(ints <- [99, 98])
        let ok = sscan_json("\{\"ints\":[1,2,3],\"strings\":[],\"inners\":[],\"ptrs\":[]\}", v)
        t |> success(ok)
        t |> equal(length(v.ints), 3)
        t |> equal(v.ints[0], 1)
    }
}

// ============================================================
//  test: @rename
// ============================================================

[test(description = "sscan_json reads a renamed field by its key with the leading underscore stripped")]
def test_rename(t : T?) {
    t |> run("rename strips underscore") @(t : T?) {
        var v : WithRename
        let ok = sscan_json("\{\"type\":\"message\",\"from\":\"user\",\"value\":42\}", v)
        t |> success(ok)
        t |> equal(v._type, "message")
        t |> equal(v._from, "user")
        t |> equal(v.value, 42)
    }
}

// ============================================================
//  test: unknown keys, missing fields, empty object
// ============================================================

[test(description = "sscan_json ignores unknown keys, keeps defaults for missing fields, accepts an empty object and returns false on bad JSON")]
def test_edge_cases(t : T?) {
    t |> run("unknown keys ignored") @(t : T?) {
        var v : Inner
        let ok = sscan_json("\{\"x\":5,\"unknown\":\"ignored\",\"y\":1.5,\"extra\":\{\"nested\":true\}\}", v)
        t |> success(ok)
        t |> equal(v.x, 5)
        t |> success(v.y > 1.4 && v.y < 1.6, "y approx")
    }
    t |> run("missing fields stay default") @(t : T?) {
        var v : Inner
        let ok = sscan_json("\{\"x\":99\}", v)
        t |> success(ok)
        t |> equal(v.x, 99)
        t |> success(v.y == 0.0, "y default")
    }
    t |> run("empty object") @(t : T?) {
        var v : Inner
        let ok = sscan_json("\{\}", v)
        t |> success(ok)
        t |> equal(v.x, 0)
    }
    t |> run("bad JSON returns false") @(t : T?) {
        var v : Inner
        t |> success(!sscan_json("not json", v), "bad json 1")
        t |> success(!sscan_json("\{broken", v), "bad json 2")
        t |> success(!sscan_json("", v), "bad json 3")
    }
}

def private check_scan_complete(t : T?; text : string;
                                witness : auto(TT)) {
    var value : TT
    for (space in ["", " \t\r\n"]) {
        t |> success(sscan_json("{space}{text}{space}", value), text)
    }
    for (suffix in ["x", ",", ",,,,,", "]", "}", " 0", " true"]) {
        t |> success(!sscan_json("{text}{suffix}", value),
            "{text}{suffix}")
    }
}

[test(description = "sscan_json accepts one value with surrounding whitespace and fails on trailing input")]
def test_scan_complete_input(t : T?) {
    check_scan_complete(t, "1.5", 0.0lf)
    check_scan_complete(t, "42", 0)
    check_scan_complete(t, "true", false)
    check_scan_complete(t, "\"hello\"", "")
    check_scan_complete(t, "\{\"x\":123,\"y\":2.5\}", Inner())
    var inscope values : array<int>
    t |> success(sscan_json(" \t[1,2]\r\n", values))
    t |> equal(values, [1, 2])
    t |> success(!sscan_json("[1,2]aaaaa", values))
    for (text in ["", " ", "[", "\{"]) {
        var value : double
        t |> success(!sscan_json(text, value), text)
    }
}

// ============================================================
//  test: enums
// ============================================================

[test(description = "sscan_json reads an enum from its name or its integer")]
def test_enums(t : T?) {
    t |> run("enum as string") @(t : T?) {
        var v : WithEnum
        let ok = sscan_json("\{\"color\":\"green\"\}", v)
        t |> success(ok)
        t |> equal(v.color, Color.green)
    }
    t |> run("enum as int") @(t : T?) {
        var v : WithEnum
        let ok = sscan_json("\{\"color\":2\}", v)
        t |> success(ok)
        t |> equal(v.color, Color.blue)
    }
}

// ============================================================
//  test: deeply nested pointers
// ============================================================

[test(description = "sscan_json reads three levels of nested structs")]
def test_deep_nesting(t : T?) {
    t |> run("3 levels deep") @(t : T?) {
        var v : Level1
        let ok = sscan_json("\{\"l2\":\{\"l3\":\{\"value\":777\}\},\"name\":\"deep\"\}", v)
        t |> success(ok)
        t |> equal(v.name, "deep")
        t |> success(v.l2 != null, "l2 not null")
        t |> success(v.l2.l3 != null, "l3 not null")
        t |> equal(v.l2.l3.value, 777)
    }
}

// ============================================================
//  test: array of struct pointers (telegram-style)
// ============================================================

[test(description = "sscan_json fills an array of struct pointers from message-style JSON")]
def test_array_of_struct_ptrs(t : T?) {
    t |> run("telegram-style messages") @(t : T?) {
        var v : Updates
        let ok = sscan_json("\{\"messages\":[\{\"id\":1,\"text\":\"hi\",\"from\":\"alice\"\},\{\"id\":2,\"text\":\"bye\",\"from\":\"bob\"\}]\}", v)
        t |> success(ok)
        t |> equal(length(v.messages), 2)
        t |> equal(v.messages[0].id, 1l)
        t |> equal(v.messages[0].text, "hi")
        t |> equal(v.messages[0]._from, "alice")
        t |> equal(v.messages[1].id, 2l)
    }
}

// ============================================================
//  test: string escapes
// ============================================================

[test(description = "sscan_json decodes newline and tab escapes in strings")]
def test_string_escapes(t : T?) {
    t |> run("newline and tab") @(t : T?) {
        var v : Outer
        let ok = sscan_json("\{\"inner\":\{\"x\":0,\"y\":0.0\},\"name\":\"hello\\nworld\\t!\"\}", v)
        t |> success(ok)
        t |> equal(v.name, "hello\nworld\t!")
    }
}

// ============================================================
//  test: number coercion
// ============================================================

[test(description = "sscan_json coerces between float and int and reads negative numbers")]
def test_number_coercion(t : T?) {
    t |> run("float-to-int and int-to-float") @(t : T?) {
        var v : Inner
        let ok = sscan_json("\{\"x\":42.0,\"y\":3\}", v)
        t |> success(ok)
        t |> equal(v.x, 42)
        t |> success(v.y > 2.9 && v.y < 3.1, "y coerced")
    }
    t |> run("negative numbers") @(t : T?) {
        var v : Inner
        let ok = sscan_json("\{\"x\":-100,\"y\":-2.5\}", v)
        t |> success(ok)
        t |> equal(v.x, -100)
        t |> success(v.y < -2.4 && v.y > -2.6, "neg y")
    }
}

// ============================================================
//  test: round-trip sprint_json -> sscan_json
// ============================================================

[test(description = "sprint_json output scans back into an equal value")]
def test_round_trip(t : T?) {
    t |> run("sprint then sscan") @(t : T?) {
        var src <- RoundTrip(x = 42, y = 3.14, name = "test", flag = true,
            inner = new Inner(x = 7, y = 8.5), items <- [10, 20, 30])
        let json = sprint_json(src, false)
        var dst : RoundTrip
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.x, 42)
        t |> success(dst.y > 3.13 && dst.y < 3.15, "rt y")
        t |> equal(dst.name, "test")
        t |> equal(dst.flag, true)
        t |> success(dst.inner != null, "rt inner")
        t |> equal(dst.inner.x, 7)
        t |> equal(length(dst.items), 3)
        t |> equal(dst.items[1], 20)
    }
}

// ============================================================
//  test: tuples
// ============================================================

[test(description = "sscan_json reads tuples including a two-int tuple")]
def test_tuples(t : T?) {
    t |> run("tuple round-trip") @(t : T?) {
        let src = (42, 3.14, "hello")
        let json = sprint_json(src, false)
        var dst : tuple<int; float; string>
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst._0, 42)
        t |> success(dst._1 > 3.13 && dst._1 < 3.15, "tuple float")
        t |> equal(dst._2, "hello")
    }
    t |> run("tuple of two ints") @(t : T?) {
        var dst : tuple<int; int>
        let ok = sscan_json("\{\"_0\":10,\"_1\":20\}", dst)
        t |> success(ok)
        t |> equal(dst._0, 10)
        t |> equal(dst._1, 20)
    }
}

// ============================================================
//  test: variants
// ============================================================

variant TestPayload {
    code : int
    msg : string
}

[test(description = "sscan_json reads int and string variant alternatives")]
def test_variants(t : T?) {
    t |> run("variant int round-trip") @(t : T?) {
        let src = TestPayload(code = 99)
        let json = sprint_json(src, false)
        var dst : TestPayload
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> success(dst is code, "variant is code")
        t |> equal(dst as code, 99)
    }
    t |> run("variant string round-trip") @(t : T?) {
        let src = TestPayload(msg = "hi")
        let json = sprint_json(src, false)
        var dst : TestPayload
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> success(dst is msg, "variant is msg")
        t |> equal(dst as msg, "hi")
    }
}

// ============================================================
//  test: tables
// ============================================================

[test(description = "sscan_json reads string-keyed, int-keyed and empty tables")]
def test_tables(t : T?) {
    t |> run("string-keyed table round-trip") @(t : T?) {
        let src <- { "a" => 1, "b" => 2, "c" => 3 }
        let json = sprint_json(src, false)
        var dst : table<string; int>
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst?["a"] ?? -1, 1)
        t |> equal(dst?["b"] ?? -1, 2)
        t |> equal(dst?["c"] ?? -1, 3)
    }
    t |> run("empty table") @(t : T?) {
        var dst : table<string; int>
        let ok = sscan_json("\{\}", dst)
        t |> success(ok)
        t |> equal(length(dst), 0)
    }
    t |> run("int-keyed table round-trip") @(t : T?) {
        let src <- { 10 => "ten", 20 => "twenty" }
        let json = sprint_json(src, false)
        var dst : table<int; string>
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst?[10] ?? "", "ten")
        t |> equal(dst?[20] ?? "", "twenty")
    }
}

// ============================================================
//  test: vector types (int2/3/4, float2/3/4, uint2/3/4)
//  NOTE: sscan_json modifies ref types; vector/range/bitfield are value types,
//  so we test them as struct fields (which is the normal JSON use case).
// ============================================================

struct WithVectors {
    i2 : int2
    i3 : int3
    i4 : int4
    f2 : float2
    f3 : float3
    f4 : float4
    u2 : uint2
}

[test(description = "vector fields in a struct round-trip through sprint_json and sscan_json")]
def test_vector_types(t : T?) {
    t |> run("vectors in struct round-trip") @(t : T?) {
        let src = WithVectors(i2 = int2(10, 20), i3 = int3(1, 2, 3), i4 = int4(1, 2, 3, 4),
            f2 = float2(1.5, 2.5), f3 = float3(1.0, 2.0, 3.0), f4 = float4(1.0, 2.0, 3.0, 4.0),
            u2 = uint2(100u, 200u))
        let json = sprint_json(src, false)
        var dst : WithVectors
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.i2.x, 10)
        t |> equal(dst.i2.y, 20)
        t |> equal(dst.i3.x, 1)
        t |> equal(dst.i3.y, 2)
        t |> equal(dst.i3.z, 3)
        t |> equal(dst.i4.x, 1)
        t |> equal(dst.i4.w, 4)
        t |> success(dst.f2.x > 1.4 && dst.f2.x < 1.6, "f2 x")
        t |> success(dst.f2.y > 2.4 && dst.f2.y < 2.6, "f2 y")
        t |> success(dst.f3.z > 2.9 && dst.f3.z < 3.1, "f3 z")
        t |> success(dst.f4.w > 3.9 && dst.f4.w < 4.1, "f4 w")
        t |> equal(dst.u2.x, 100u)
        t |> equal(dst.u2.y, 200u)
    }
}

//! halves ride in fields: a direct half breaks the LLVM-AOT link
struct NonFiniteVectors {
    f2 : float2
    f3 : float3
    f4 : float4
    h2 : half2
    h3 : half3
    h4 : half4
    h8 : half8
}

[test(description = "sscan_json reads non-finite real and half vectors in object and array form and sprint_json writes them back")]
def test_scan_non_finite_vectors(t : T?) {
    let pair = "\{\"x\":Infinity,\"y\":-Infinity\}"
    let triple = "\{\"x\":Infinity,\"y\":-Infinity,\"z\":NaN\}"
    let quad = "\{\"x\":Infinity,\"y\":-Infinity,\"z\":NaN,\"w\":1.5\}"
    let wide = "[Infinity,-Infinity,NaN,1.5,0,NaN,-Infinity,Infinity]"
    let objects = ("\{\"f2\":{pair},\"f3\":{triple},\"f4\":{quad}," +
        "\"h2\":{pair},\"h3\":{triple},\"h4\":{quad},\"h8\":{wide}\}")
    let pair_array = "[Infinity,-Infinity]"
    let triple_array = "[Infinity,-Infinity,NaN]"
    let quad_array = "[Infinity,-Infinity,NaN,1.5]"
    let arrays = ("\{\"f2\":{pair_array},\"f3\":{triple_array}," +
        "\"f4\":{quad_array},\"h2\":{pair_array},\"h3\":{triple_array}," +
        "\"h4\":{quad_array},\"h8\":{wide}\}")
    for (text in [objects, arrays]) {
        var value : NonFiniteVectors
        t |> success(sscan_json(text, value), text)
        t |> equal(sprint_json(value, false), objects)
    }
}

// ============================================================
//  test: range types (as struct fields)
// ============================================================

struct WithRanges {
    r : range
    ur : urange
    r64 : range64
    ur64 : urange64
}

[test(description = "range fields in a struct round-trip through sprint_json and sscan_json")]
def test_range_types(t : T?) {
    t |> run("ranges in struct round-trip") @(t : T?) {
        let src = WithRanges(r = range(10, 20), ur = urange(5u, 15u),
            r64 = range64(100l, 200l), ur64 = urange64(50ul, 150ul))
        let json = sprint_json(src, false)
        var dst : WithRanges
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.r.x, 10)
        t |> equal(dst.r.y, 20)
        t |> equal(dst.ur.x, 5u)
        t |> equal(dst.ur.y, 15u)
        t |> equal(dst.r64.x, 100l)
        t |> equal(dst.r64.y, 200l)
        t |> equal(dst.ur64.x, 50ul)
        t |> equal(dst.ur64.y, 150ul)
    }
}

// ============================================================
//  test: bitfields (as struct field)
// ============================================================

bitfield TestBits {
    flagA
    flagB
    flagC
}

struct WithBitfield {
    bits : TestBits
    name : string
}

[test(description = "a bitfield in a struct round-trips through sprint_json and sscan_json")]
def test_bitfields(t : T?) {
    t |> run("bitfield in struct round-trip") @(t : T?) {
        let src = WithBitfield(bits = TestBits.flagA | TestBits.flagC, name = "test")
        let json = sprint_json(src, false)
        var dst : WithBitfield
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.bits, src.bits)
        t |> equal(dst.name, "test")
    }
}

// ============================================================
//  test: void pointer (null)
// ============================================================

[test(description = "a void pointer field accepts null")]
def test_void_pointer(t : T?) {
    t |> run("void pointer accepts null") @(t : T?) {
        var dst : void?
        let ok = sscan_json("null", dst)
        t |> success(ok)
        t |> success(dst == null, "void ptr null")
    }
}

// ============================================================
//  test: struct with table field round-trip
// ============================================================

struct WithTable {
    name : string
    data : table<string; int>
}

[test(description = "a struct holding a table scans its entries")]
def test_struct_with_table(t : T?) {
    t |> run("struct containing table") @(t : T?) {
        var src : WithTable
        src.name = "test"
        src.data |> insert("x", 1)
        src.data |> insert("y", 2)
        let json = sprint_json(src, false)
        var dst : WithTable
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.name, "test")
        t |> equal(dst.data?["x"] ?? -1, 1)
        t |> equal(dst.data?["y"] ?? -1, 2)
    }
}

// ============================================================
//  test: table key types (all types from JIT_TABLE_FUNCTION)
// ============================================================

// Structs to hold table fields (tables are ref types, so struct wrapping is fine)
struct WithBoolTable { data : table<bool; string>; }
struct WithInt8Table { data : table<int8; string>; }
struct WithUInt8Table { data : table<uint8; string>; }
struct WithInt16Table { data : table<int16; string>; }
struct WithFloatTable { data : table<float; string>; }
struct WithDoubleTable { data : table<double; string>; }
struct WithUInt64Table { data : table<uint64; string>; }
struct WithInt2Table { data : table<int2; string>; }
struct WithFloat2Table { data : table<float2; string>; }

[test(description = "tables keyed by each scalar and vector type scan")]
def test_table_key_types(t : T?) { // nolint:STYLE038 one flat arm per JIT_TABLE_FUNCTION key type
    t |> run("bool-keyed table") @(t : T?) {
        var src : WithBoolTable
        src.data <- { true => "yes", false => "no" }
        let json = sprint_json(src, false)
        var dst : WithBoolTable
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[true] ?? "", "yes")
        t |> equal(dst.data?[false] ?? "", "no")
    }
    t |> run("int8-keyed table") @(t : T?) {
        var src : WithInt8Table
        src.data <- { int8(1) => "one", int8(-1) => "neg" }
        let json = sprint_json(src, false)
        var dst : WithInt8Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[int8(1)] ?? "", "one")
        t |> equal(dst.data?[int8(-1)] ?? "", "neg")
    }
    t |> run("uint8-keyed table") @(t : T?) {
        var src : WithUInt8Table
        src.data <- { 0u8 => "zero", 255u8 => "max" }
        let json = sprint_json(src, false)
        var dst : WithUInt8Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[0u8] ?? "", "zero")
        t |> equal(dst.data?[255u8] ?? "", "max")
    }
    t |> run("int16-keyed table") @(t : T?) {
        var src : WithInt16Table
        src.data <- { int16(1000) => "thousand" }
        let json = sprint_json(src, false)
        var dst : WithInt16Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[int16(1000)] ?? "", "thousand")
    }
    t |> run("float-keyed table") @(t : T?) {
        var src : WithFloatTable
        src.data <- { 1.5f => "one-half", 2.0f => "two" }
        let json = sprint_json(src, false)
        var dst : WithFloatTable
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[1.5f] ?? "", "one-half")
        t |> equal(dst.data?[2.0f] ?? "", "two")
    }
    t |> run("double-keyed table") @(t : T?) {
        var src : WithDoubleTable
        src.data <- { 3.14lf => "pi" }
        let json = sprint_json(src, false)
        var dst : WithDoubleTable
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[3.14lf] ?? "", "pi")
    }
    t |> run("uint64-keyed table") @(t : T?) {
        var src : WithUInt64Table
        src.data <- { 100ul => "hundred" }
        let json = sprint_json(src, false)
        var dst : WithUInt64Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[100ul] ?? "", "hundred")
    }
    t |> run("int2-keyed table") @(t : T?) {
        var src : WithInt2Table
        src.data <- { int2(1, 2) => "onetwo" }
        let json = sprint_json(src, false)
        var dst : WithInt2Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[int2(1, 2)] ?? "", "onetwo")
    }
    t |> run("float2-keyed table") @(t : T?) {
        var src : WithFloat2Table
        src.data <- { float2(1.0, 2.0) => "coords" }
        let json = sprint_json(src, false)
        var dst : WithFloat2Table
        let ok = sscan_json(json, dst)
        t |> success(ok)
        t |> equal(dst.data?[float2(1.0, 2.0)] ?? "", "coords")
    }
}

// ============================================================
//  test: 16/8-bit lattice vectors — array form fills every lane;
//  object form (x/y/z/w names) is 4-lane-max, rejected past that
// ============================================================

struct WithLatticeVecs {
    h2 : half2
    h8 : half8
    s8 : short8
    b16 : byte16
}

[test(description = "the array form fills all lanes of a wide vector and the object form is rejected past four lanes")]
def test_lattice_vectors(t : T?) {
    t |> run("array form fills all lanes; object form ok at <= 4 lanes") @(t : T?) {
        var v : WithLatticeVecs
        let ok = sscan_json("\{\"h2\":\{\"x\":1.5,\"y\":2.5\},\"h8\":[1,2,3,4,5,6,7,8],\"s8\":[10,20,30,40,50,60,70,80],\"b16\":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16]\}", v)
        t |> success(ok)
        t |> success(v.h2.x == 1.5h && v.h2.y == 2.5h, "half2 object form")
        t |> success(v.h8.s0 == 1.0h && v.h8.s7 == 8.0h, "half8 first/last lane")
        t |> success(int(v.s8.s0) == 10 && int(v.s8.s7) == 80, "short8 first/last lane")
        t |> success(int(v.b16.s0) == 1 && int(v.b16.sf) == 16, "byte16 first/last lane")
    }
    t |> run("object form rejected for 8/16-lane vectors") @(t : T?) {
        var v1 : WithLatticeVecs
        t |> success(!sscan_json("\{\"h8\":\{\"x\":1\}\}", v1), "half8 object form rejected")
        var v2 : WithLatticeVecs
        t |> success(!sscan_json("\{\"s8\":\{\"x\":1\}\}", v2), "short8 object form rejected")
        var v3 : WithLatticeVecs
        t |> success(!sscan_json("\{\"b16\":\{\"x\":1\}\}", v3), "byte16 object form rejected")
    }
}

// ============================================================
//  sscan_json_at — addr+TypeInfo entry point
//
//  Mutates the value at `addr` from the parsed JSON, given the TypeInfo
//  baked from the call site (typically via `typeinfo rtti_typeinfo(value)`).
// ============================================================

struct private Pair {
    a : int
    b : float
}

[test(description = "sscan_json_at reads an int through a raw address")]
def test_sscan_json_at_int(t : T?) {
    var x : int = 0
    let ok = sscan_json_at("123", unsafe(addr(x)), typeinfo rtti_typeinfo(x))
    t |> equal(ok, true)
    t |> equal(x, 123)
}

[test(description = "sscan_json_at reads an int64 beyond 32 bits")]
def test_sscan_json_at_int64(t : T?) {
    var x : int64 = 0l
    let ok = sscan_json_at("9999999999", unsafe(addr(x)), typeinfo rtti_typeinfo(x))
    t |> equal(ok, true)
    t |> equal(x, 9999999999l)
}

[test(description = "sscan_json_at reads a bool")]
def test_sscan_json_at_bool(t : T?) {
    var x : bool = false
    let ok = sscan_json_at("true", unsafe(addr(x)), typeinfo rtti_typeinfo(x))
    t |> equal(ok, true)
    t |> equal(x, true)
}

[test(description = "sscan_json_at reads a string")]
def test_sscan_json_at_string(t : T?) {
    var s : string
    let ok = sscan_json_at("\"world\"", unsafe(addr(s)), typeinfo rtti_typeinfo(s))
    t |> equal(ok, true)
    t |> equal(s, "world")
}

[test(description = "sscan_json_at fills a struct from an object")]
def test_sscan_json_at_struct(t : T?) {
    var p = Pair(a = 0, b = 0.0)
    let ok = sscan_json_at("\{\"a\":42,\"b\":1.5\}", unsafe(addr(p)), typeinfo rtti_typeinfo(p))
    t |> equal(ok, true)
    t |> equal(p.a, 42)
    t |> equal(p.b, 1.5)
}

[test(description = "sscan_json_at fills an array")]
def test_sscan_json_at_array(t : T?) {
    var arr : array<int>
    let ok = sscan_json_at("[10, 20, 30]", unsafe(addr(arr)), typeinfo rtti_typeinfo(arr))
    t |> equal(ok, true)
    t |> equal(length(arr), 3)
    t |> equal(arr[0], 10)
    t |> equal(arr[1], 20)
    t |> equal(arr[2], 30)
}

[test(description = "sscan_json_at fills a table")]
def test_sscan_json_at_table(t : T?) {
    var tab : table<string; int>
    let ok = sscan_json_at("\{\"x\":1,\"y\":2\}", unsafe(addr(tab)), typeinfo rtti_typeinfo(tab))
    t |> equal(ok, true)
    t |> equal(length(tab), 2)
    t |> equal(tab["x"], 1)
    t |> equal(tab["y"], 2)
}

[test(description = "sprint_json_at then sscan_json_at reproduces a struct")]
def test_sscan_json_at_round_trip(t : T?) {
    var p = Pair(a = 7, b = 3.5)
    let json = sprint_json_at(unsafe(addr(p)), typeinfo rtti_typeinfo(p), false)
    var q = Pair(a = 0, b = 0.0)
    let ok = sscan_json_at(json, unsafe(addr(q)), typeinfo rtti_typeinfo(q))
    t |> equal(ok, true)
    t |> equal(q.a, p.a)
    t |> equal(q.b, p.b)
}

[test(description = "sscan_json_at on an empty string returns false and leaves the target unchanged")]
def test_sscan_json_at_empty_json(t : T?) {
    // Empty JSON string: builtin returns false (no parse), addr unchanged.
    var x : int = 99
    t |> equal(sscan_json_at("", unsafe(addr(x)), typeinfo rtti_typeinfo(x)), false)
    t |> equal(x, 99)
}

struct ScanDestination {
    value : int
}

def private scan_scalar(text : string; var value : float&) : bool =>
    sscan_json(text, value)

def private scan_struct(text : string; var value : ScanDestination) : bool =>
    sscan_json(text, value)

def private scan_array(text : string; var value : array<int>) : bool =>
    sscan_json(text, value)

def private scan_table(text : string; var value : table<string; int>) : bool =>
    sscan_json(text, value)

def private scan_fixed_array(text : string; var value : int[2]) : bool =>
    sscan_json(text, value)

def private with_destination(var value : ScanDestination;
                             body : block<(var item : ScanDestination)>
                             ) {
    body |> invoke(value)
}

[test(description = "sscan_json reads into scalar destinations and overwrites their values")]
def test_scalar_scan_destinations(t : T?) {
    var number = 17
    t |> success(sscan_json("42", number))
    t |> equal(number, 42)
    var flag = false
    t |> success(sscan_json("true", flag))
    t |> equal(flag, true)
    var text = "before"
    t |> success(sscan_json("\"after\"", text))
    t |> equal(text, "after")
    var amount = 3.5
    t |> success(sscan_json("null", amount))
    t |> equal(amount, 3.5)
    t |> success(sscan_json([json = "2.5", value = amount]))
    t |> equal(amount, 2.5)
}

[test(description = "a scan destination forwarded through a wrapper function is filled the same way")]
def test_forwarded_scan_destinations(t : T?) {
    var scalar = 0.0
    t |> success(scan_scalar("1.5", scalar))
    t |> equal(scalar, 1.5)
    var value : ScanDestination
    t |> success(scan_struct("\{\"value\":7\}", value))
    t |> equal(value.value, 7)
    var items : array<int>
    t |> success(scan_array("[3,4]", items))
    t |> equal(items, [3, 4])
    var mapping : table<string; int>
    t |> success(scan_table("\{\"value\":7\}", mapping))
    t |> equal(mapping?["value"] ?? 0, 7)
    var fixed : int[2]
    t |> success(scan_fixed_array("[3,4]", fixed))
    t |> equal(fixed[0], 3)
    t |> equal(fixed[1], 4)
    with_destination(value) $(var item) {
        t |> success(sscan_json("\{\"value\":9\}", item))
    }
    t |> equal(value.value, 9)
}

[test(description = "sscan_json fills pointer and fixed-array destinations")]
def test_pointer_and_fixed_scan_destinations(t : T?) {
    var value : ScanDestination?
    t |> strictEqual(sscan_json("\{\"value\":7\}", value), true)
    t |> strictEqual(value != null, true)
    t |> equal(value.value, 7)
    var points : float[2]
    t |> success(sscan_json("[1.5,2.5]", points))
    t |> equal(points[0], 1.5)
    t |> equal(points[1], 2.5)
    var scalar = 0.0
    let address = unsafe(addr(scalar))
    t |> success(sscan_json_at("1.5", address,
        typeinfo rtti_typeinfo(scalar)))
    t |> equal(scalar, 1.5)
}

struct StorageDestination {
    value : int
}

struct DerivedDestination : StorageDestination {
    extra : int
}

def private scan_selected(text : string; choose_first : bool;
                          var first, second : auto(T)) : bool =>
    sscan_json(text, choose_first ? first : second)

def private scan_cast(text : string; var value : DerivedDestination) : bool =>
    sscan_json(text, cast<StorageDestination>(value))

def private scan_fallback(text : string; var value : StorageDestination?;
                          var fallback : StorageDestination) : bool =>
    sscan_json(text, value ?? fallback)

[test(description = "a destination chosen at run time between two storages is the one filled")]
def test_selected_scan_storage(t : T?) {
    var first, second : StorageDestination
    t |> success(scan_selected("\{\"value\":7\}", true, first, second))
    t |> equal(first.value, 7)
    t |> equal(second.value, 0)
    t |> success(scan_selected("\{\"value\":9\}", false, first, second))
    t |> equal(first.value, 7)
    t |> equal(second.value, 9)
    var items, other_items : array<int>
    t |> success(scan_selected("[3,4]", false, items, other_items))
    t |> equal(length(items), 0)
    t |> equal(other_items, [3, 4])
    var mapping, other_mapping : table<string; int>
    t |> success(scan_selected("\{\"value\":7\}", true,
        mapping, other_mapping))
    t |> equal(mapping?["value"] ?? 0, 7)
    t |> equal(length(other_mapping), 0)
    var fixed, other_fixed : int[2]
    t |> success(scan_selected("[3,4]", true, fixed, other_fixed))
    t |> equal(fixed[0], 3)
    t |> equal(fixed[1], 4)
    t |> equal(other_fixed[0], 0)
}

[test(description = "scanning through a base-type view of a derived value fills its base fields and keeps the extras")]
def test_cast_scan_storage(t : T?) {
    var value = DerivedDestination(extra = 11)
    t |> success(scan_cast("\{\"value\":7\}", value))
    t |> equal(value.value, 7)
    t |> equal(value.extra, 11)
}

[test(description = "scanning into a pointer falls back to the supplied storage when the pointer is null")]
def test_fallback_scan_storage(t : T?) {
    var fallback : StorageDestination
    var pointer : StorageDestination?
    t |> success(scan_fallback("\{\"value\":7\}", pointer, fallback))
    t |> equal(fallback.value, 7)
    var value : StorageDestination
    t |> success(scan_fallback("\{\"value\":9\}", unsafe(addr(value)),
        fallback))
    t |> equal(value.value, 9)
    t |> equal(fallback.value, 7)
}

struct private WideNumbers {
    u : uint64
    pair : urange64
    items : array<uint64>
}

[test(description = "a uint64 above the int64 range is written and read as itself")]
def test_uint64_full_range(t : T?) {
    let top = 18446744073709551615ul
    let source = WideNumbers(u = top, pair = urange64(1ul, top),
        items <- [top, 9223372036854775808ul])
    let text = sprint_json(source, false)
    t |> success(find(text, "-") < 0, text)
    var restored : WideNumbers
    t |> success(sscan_json(text, restored))
    t |> equal(restored.u, top)
    t |> equal(restored.pair.y, top)
    t |> equal(restored.items[0], top)
    t |> equal(restored.items[1], 9223372036854775808ul)
}

struct private SignedNumber {
    i : int64
}

[test(description = "a number with a fraction or an exponent goes into a 64-bit integer that holds it, and the scan fails past the top of a uint64, and outside the int64 range for an int64")]
def test_float_spelling_into_64_bits(t : T?) {
    var unsigned_target : WideNumbers
    t |> success(sscan_json("\{\"u\":1e19\}", unsigned_target))
    t |> equal(unsigned_target.u, 10000000000000000000ul)
    for (json in ["\{\"u\":18446744073709551615.0\}", "\{\"u\":1e100\}"]) {
        t |> success(!sscan_json(json, unsigned_target), json)
    }
    var signed_target : SignedNumber
    t |> success(sscan_json("\{\"i\":-9223372036854775808.0\}", signed_target))
    t |> equal(signed_target.i, LONG_MIN)
    for (json in ["\{\"i\":9223372036854775808.0\}", "\{\"i\":1e19\}", "\{\"i\":-1e19\}"]) {
        t |> success(!sscan_json(json, signed_target), json)
    }
}

[test(description = "an integer past 64 bits fails the scan instead of reading as the nearest 64-bit value, and a negative number still goes into a uint64 with its bits kept")]
def test_integer_spelling_past_64_bits(t : T?) {
    var unsigned_target : WideNumbers
    t |> success(sscan_json("\{\"u\":18446744073709551615\}", unsigned_target))
    t |> equal(unsigned_target.u, 18446744073709551615ul)
    t |> success(sscan_json("\{\"u\":-16\}", unsigned_target))
    t |> equal(unsigned_target.u, 18446744073709551600ul)
    for (json in ["\{\"u\":18446744073709551616\}", "\{\"u\":30000000000000000000\}",
                  "\{\"u\":-9223372036854775809\}"]) {
        t |> success(!sscan_json(json, unsigned_target), json)
    }
    var signed_target : SignedNumber
    t |> success(sscan_json("\{\"i\":-9223372036854775808\}", signed_target))
    t |> equal(signed_target.i, LONG_MIN)
    for (json in ["\{\"i\":9223372036854775808\}", "\{\"i\":-9223372036854775809\}"]) {
        t |> success(!sscan_json(json, signed_target), json)
    }
}

enum private KeyColor {
    red
    green
}

[test(description = "a table with enumeration keys writes the names once quoted and reads both names and numbers")]
def test_enumeration_table_keys(t : T?) {
    let source <- { KeyColor.green => 7 }
    let text = sprint_json(source, false)
    t |> equal(text, "\{\"green\":7\}")
    for (json in [text, "\{\"1\":7\}"]) {
        var inscope restored : table<KeyColor; int>
        t |> success(sscan_json(json, restored), json)
        t |> equal(restored?[KeyColor.green] ?? 0, 7, json)
        t |> equal(length(restored), 1, json)
    }
}

[test(description = "an integer table key follows the rules of an integer value: a key past 64 bits or not a number fails the scan, and a key too wide for its type is cut")]
def test_integer_table_key_range(t : T?) {
    var inscope unsigned_keys : table<uint64; int>
    t |> success(sscan_json("\{\"18446744073709551615\":1\}", unsigned_keys))
    t |> equal(unsigned_keys?[18446744073709551615ul] ?? 0, 1)
    for (json in ["\{\"18446744073709551616\":1\}", "\{\"12abc\":1\}",
                  "\{\"\":1\}", "\{\"blue\":1\}"]) {
        var inscope refused : table<uint64; int>
        t |> success(!sscan_json(json, refused), json)
    }
    var inscope signed_keys : table<int64; int>
    t |> success(sscan_json("\{\"-9223372036854775808\":1\}", signed_keys))
    t |> equal(signed_keys?[LONG_MIN] ?? 0, 1)
    for (json in ["\{\"9223372036854775808\":1\}", "\{\"-9223372036854775809\":1\}",
                  "\{\"12abc\":1\}"]) {
        var inscope refused : table<int64; int>
        t |> success(!sscan_json(json, refused), json)
    }
    var inscope narrow_keys : table<int8; int>
    t |> success(sscan_json("\{\"300\":1\}", narrow_keys))
    t |> equal(narrow_keys?[int8(44)] ?? 0, 1)
}

enum private WideKeyColor : uint64 {
    low
    top = 0x8000000000000000ul
}

bitfield private WideKeyBits : uint64 {
    first
    second
}

[test(description = "an enumeration table key that is not a name of the enumeration and does not start like a name is read as a number: text after the number, a plus sign, an empty key and a number past the 64-bit range of the enumeration fail the scan, and a name the enumeration does not have reads as its zero value")]
def test_enumeration_table_key_range(t : T?) {
    for (json in ["\{\"18446744073709551616\":1\}", "\{\"12abc\":1\}", "\{\"+1\":1\}",
                  "\{\"-9223372036854775809\":1\}", "\{\"9223372036854775808\":1\}",
                  "\{\"\":1\}"]) {
        var inscope refused : table<KeyColor; int>
        t |> success(!sscan_json(json, refused), json)
    }
    var inscope spaced : table<KeyColor; int>
    t |> success(sscan_json("\{\" 1\":1\}", spaced))
    t |> equal(spaced?[KeyColor.green] ?? 0, 1)
    var inscope unknown_name : table<KeyColor; int>
    t |> success(sscan_json("\{\"blue\":1\}", unknown_name))
    t |> equal(unknown_name?[KeyColor.red] ?? 0, 1)
}

[test(description = "a table key of a uint64 enumeration or a 64-bit bitfield takes a number above the signed 64-bit range")]
def test_unsigned_64_bit_table_keys(t : T?) {
    var inscope colors : table<WideKeyColor; int>
    t |> success(sscan_json("\{\"9223372036854775808\":1\}", colors))
    t |> equal(colors?[WideKeyColor.top] ?? 0, 1)
    var inscope bits : table<WideKeyBits; int>
    t |> success(sscan_json("\{\"9223372036854775808\":1\}", bits))
    t |> equal(length(bits), 1)
}

struct private ExponentTarget {
    x : double
    i : int
}

[test(description = "an exponent with no digits fails the scan as a real value, an integer value, a table key and a value under an unknown key; a complete exponent and a dot with no digits after it are read")]
def test_exponent_with_no_digits(t : T?) {
    for (number in ["12e", "12e+", "1.5E-"]) {
        var target : ExponentTarget
        t |> success(!sscan_json("\{\"x\":{number}\}", target), "a real value {number}")
        t |> success(!sscan_json("\{\"i\":{number}\}", target), "an integer value {number}")
        t |> success(!sscan_json("\{\"other\":{number}\}", target), "an unknown key {number}")
        var inscope keys : table<int; int>
        t |> success(!sscan_json("\{\"{number}\":1\}", keys), "a table key {number}")
    }
    var complete : ExponentTarget
    t |> success(sscan_json("\{\"x\":12e2,\"i\":12.\}", complete))
    t |> equal(complete.x, 1200.0lf)
    t |> equal(complete.i, 12)
    var inscope complete_keys : table<int; int>
    t |> success(sscan_json("\{\"12e2\":1\}", complete_keys))
    t |> equal(complete_keys?[1200] ?? 0, 1)
}

struct private OptionalArrays {
    @optional positions : int[3]
    @optional flags : bool[2]
    @optional names : string[2]
    id : int
}

[test(description = "an optional fixed array is left out only when every element is empty")]
def test_optional_fixed_array(t : T?) {
    let source = OptionalArrays(positions = fixed_array(0, 5, 6),
        flags = fixed_array(false, true), id = 1)
    var restored : OptionalArrays
    let text = sprint_json(source, false)
    t |> success(sscan_json(text, restored), text)
    t |> equal(restored.positions[1], 5)
    t |> equal(restored.positions[2], 6)
    t |> success(restored.flags[1])
    t |> equal(sprint_json(OptionalArrays(id = 1), false), "\{\"id\":1\}")
}
