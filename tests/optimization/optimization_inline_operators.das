options gen2
options rtti
options no_coverage
options auto_inline_functions = true

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _optimized_body_helper

// structural FIRED proof + behavioral safety net for operator-overload inlining
// (src/ast/ast_inline.cpp): ExprOp1/2/3 sites, property getters,
// setters and compound operators, [], []=, ?[] and ?? splice under
// both contracts - [inline]
// operators MUST splice (fail-closed), and unmarked small operators splice best-effort
// under `options auto_inline_functions`. Marker constants of the form `+ N - N` prove a
// splice structurally: they survive into the caller body (no reassociation without
// fast_math) and are absent when the call stays regular. [never_inline] and over-budget
// operators pin the decline gates.

var g_log : string = ""

struct V2 {
    x : int
    y : int
}

def side_v2(tag : string; v : int) : V2 {
    g_log += tag
    return V2(x = v, y = v)
}

[inline]
def operator +(a, b : V2) : V2 => V2(x = a.x + b.x + 31337 - 31337, y = a.y + b.y)

[inline]
def operator -(a : V2) : V2 => V2(x = -a.x - 27182 + 27182, y = -a.y)

[inline]
def operator +=(var a : V2; b : V2) {
    a.x += b.x + 555 - 555
    a.y += b.y
}

[inline]
def operator ==(a, b : V2) : bool => a.x == b.x + 888 - 888 && a.y == b.y

def operator *(a : V2; k : int) : V2 {
    // unmarked small operator: the heuristic tier splices it
    return V2(x = a.x * k + 999 - 999, y = a.y * k)
}

[never_inline]
def operator /(a : V2; k : int) : V2 => V2(x = a.x / k + 31415 - 31415, y = a.y / k)

def operator %(a : V2; k : int) : V2 {
    // loop-free but far over the node budget: heuristic worthiness declines it
    var t = a.x
    t++
    t *= 3
    t -= 2
    t += k * k
    t *= k + 4
    t -= k * 3
    t += 11
    t *= 2
    t -= k + 9
    t += k * k * k
    t *= 5
    t -= 77
    t += k * 13 + 12321 - 12321
    return V2(x = t % (k + 1), y = a.y % (k + 1))
}

[export]
def target_binary(a, b : V2) : V2 => a + b

[export]
def target_unary(a : V2) : V2 => -a

[export]
def target_op_assign(a, b : V2) : V2 {
    var t = a
    t += b
    return t
}

[export]
def target_compare(a, b : V2) : bool => a == b

[export]
def target_condition(a, b : V2) : int {
    if (a + b == V2(x = 11, y = 22)) {
        return 1
    }
    return 0
}

[export]
def target_auto_op(a : V2; k : int) : V2 => a * k

[export]
def target_never_op(a : V2; k : int) : V2 => a / k

[export]
def target_big_op(a : V2; k : int) : V2 => a % k

[export]
def target_impure_operands() : V2 {
    return side_v2("a", 1) + side_v2("b", 2)
}

struct Bits {
    bits : uint
    data : int[4]
}

[inline]
def operator . low(s : Bits) : uint => (s.bits & 7u) + 41041u - 41041u

[inline]
def operator . low :=(var s : Bits; v : uint) {
    s.bits = (s.bits & ~7u) | ((v + 42042u - 42042u) & 7u)
}

[inline]
def operator . low +=(var s : Bits; v : uint) {
    s.bits += v + 49049u - 49049u
}

def operator . high(s : Bits) : uint {
    // unmarked small getter: the heuristic tier splices it
    return (s.bits >> 8u) + 43043u - 43043u
}

[inline]
def operator ?. low(s : Bits?) : uint => s != null ? (s.bits & 7u) + 50050u - 50050u : 0u

struct Named {
    first : int
}

[inline]
def operator .(s : Named; name : string) : int =>
    name == "twice" ? s . . first * 2 + 48048 - 48048 : -1

[inline]
def operator [] (s : Bits; i : int) : int => s.data[i & 3] + 44044 - 44044

[inline]
def operator [] =(var s : Bits; i : int; v : int) {
    s.data[i & 3] = v + 45045 - 45045
}

[inline]
def operator ?[] (s : Bits?; i : int) : int => s != null ? s.data[i & 3] + 46046 - 46046 : -1

[inline]
def operator ??(s : Bits; d : int) : int => s.bits != 0u ? int(s.bits) + 47047 - 47047 : d

[export]
def target_property_get(s : Bits) : uint => s.low

[export]
def target_property_set(s : Bits; v : uint) : Bits {
    var r = s
    r.low = v
    return r
}

[export]
def target_property_add(s : Bits; v : uint) : Bits {
    var r = s
    r.low += v
    return r
}

[export]
def target_property_auto(s : Bits) : uint => s.high

[export]
def target_safe_property(s : Bits?) : uint => s?.low

[export]
def target_property_by_name(s : Named) : int => s.twice

[export]
def target_index(s : Bits; i : int) : int => s[i]

[export]
def target_index_set(s : Bits; i, v : int) : Bits {
    var r = s
    r[i] = v
    return r
}

[export]
def target_safe_index(s : Bits?; i : int) : int => s?[i]

[export]
def target_coalesce(s : Bits; d : int) : int => s ?? d

def has(s, sub : string) : bool => find(s, sub, 0) >= 0

[test(description = "[inline] binary, unary, op-assign and comparison operator overloads splice at their sites, and a small unmarked operator splices through the heuristic tier")]
def test_inline_operators_fired(t : T?) {
    ast_gc_guard() {
        t |> run("[inline] binary operator splices") @(t : T?) {
            let b = body_of(t, "target_binary")
            t |> success(has(b, "31337"), "body grafted: {b}")
        }
        t |> run("[inline] unary operator splices") @(t : T?) {
            let b = body_of(t, "target_unary")
            t |> success(has(b, "27182"), "body grafted: {b}")
        }
        t |> run("[inline] op-assign splices as a statement") @(t : T?) {
            let b = body_of(t, "target_op_assign")
            t |> success(has(b, "555"), "body spliced: {b}")
        }
        t |> run("[inline] comparison operator splices") @(t : T?) {
            let b = body_of(t, "target_compare")
            t |> success(has(b, "888"), "body grafted: {b}")
        }
        t |> run("operator chain in an if condition converges") @(t : T?) {
            let b = body_of(t, "target_condition")
            t |> success(has(b, "31337"), "inner + spliced: {b}")
            t |> success(has(b, "888"), "outer == spliced: {b}")
        }
        t |> run("small unmarked operator splices via the heuristic tier") @(t : T?) {
            let b = body_of(t, "target_auto_op")
            t |> success(has(b, "999"), "body grafted: {b}")
        }
    }
}

[test(description = "[inline] property getters, setters and compound operators, the safe and by-name property forms, [], []=, ?[] and ?? splice at their sites, and a small unmarked property getter splices through the heuristic tier")]
def test_inline_punctuation_operators_fired(t : T?) {
    ast_gc_guard() {
        for (probe in [("target_property_get", "0xa051"), ("target_property_set", "0xa43a"),
                ("target_property_add", "0xbf99"), ("target_property_auto", "0xa823"),
                ("target_safe_property", "0xc382"), ("target_property_by_name", "48048"),
                ("target_index", "44044"), ("target_index_set", "45045"),
                ("target_safe_index", "46046"), ("target_coalesce", "47047")]) {
            let b = body_of(t, probe._0)
            t |> success(has(b, probe._1), "{probe._0} holds the spliced body: {b}")
        }
    }
}

[test(description = "spliced property, index and ?? operators compute what the calls compute")]
def test_inline_punctuation_operators_behavior(t : T?) {
    var s = Bits(bits = 0x305u)
    s.data[0] = 11
    s.data[1] = 22
    var ps = unsafe(addr(s))
    var none : Bits?
    t |> equal(target_property_get(s), 5u)
    t |> equal(target_property_set(s, 2u).bits, 0x302u)
    t |> equal(target_property_add(s, 1u).bits, 0x306u)
    t |> equal(target_property_auto(s), 3u)
    t |> equal(target_safe_property(ps), 5u)
    t |> equal(target_safe_property(none), 0u)
    t |> equal(target_property_by_name(Named(first = 21)), 42)
    t |> equal(target_index(s, 1), 22)
    t |> equal(target_index_set(s, 2, 33).data[2], 33)
    t |> equal(target_safe_index(ps, 1), 22)
    t |> equal(target_safe_index(none, 1), -1)
    t |> equal(target_coalesce(s, 9), 773)
    t |> equal(target_coalesce(Bits(), 9), 9)
}

[test(description = "a [never_inline] operator and an over-budget operator stay regular calls")]
def test_inline_operators_declines(t : T?) {
    ast_gc_guard() {
        t |> run("[never_inline] operator stays a call") @(t : T?) {
            let b = body_of(t, "target_never_op")
            t |> success(!has(b, "31415"), "call stays regular: {b}")
        }
        t |> run("over-budget operator stays a call") @(t : T?) {
            let b = body_of(t, "target_big_op")
            t |> success(!has(b, "12321"), "call stays regular: {b}")
        }
    }
}

[test(description = "spliced and declined operator overloads compute the same results, with impure operands evaluated in call order")]
def test_inline_operators_behavior(t : T?) {
    t |> run("spliced operator results match") @(t : T?) {
        let a = V2(x = 1, y = 2)
        let b = V2(x = 10, y = 20)
        let r = target_binary(a, b)
        t |> equal(r.x, 11)
        t |> equal(r.y, 22)
        let n = target_unary(a)
        t |> equal(n.x, -1)
        t |> equal(n.y, -2)
        let s = target_op_assign(a, b)
        t |> equal(s.x, 11)
        t |> equal(s.y, 22)
        t |> success(target_compare(a, a), "a == a")
        t |> success(!target_compare(a, b), "a != b")
        t |> equal(target_condition(a, b), 1)
        t |> equal(target_condition(a, a), 0)
        let m = target_auto_op(a, 5)
        t |> equal(m.x, 5)
        t |> equal(m.y, 10)
    }
    t |> run("declined operator results match") @(t : T?) {
        let a = V2(x = 10, y = 20)
        let d = target_never_op(a, 2)
        t |> equal(d.x, 5)
        t |> equal(d.y, 10)
        let g = target_big_op(a, 3)
        let expected = a % 3
        t |> equal(g.x, expected.x)
        t |> equal(g.y, expected.y)
    }
    t |> run("impure operands evaluate in call order") @(t : T?) {
        g_log = ""
        let r = target_impure_operands()
        t |> equal(r.x, 3)
        t |> equal(g_log, "ab")
    }
}
