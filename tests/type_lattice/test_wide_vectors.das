options gen2

require daslib/cmp
require dastest/testing_boost public
require daslib/ast   // jit_driver
require daslib/rtti
require daslib/debugger
require strings
require math
require daslib/math_bits
require daslib/sort_boost
require UnitTest
require _wide_fastcall_mod

struct WideHolder {
    tag : int
    f8 : vfloat8
    i16 : vint16
    tail : int
}

var g_wide_f16 : vfloat16
var g_wide_u8 : vuint8
var g_wide_pick = 0

def private lanes(text : string) : string => replace(text, ",", VEC_SEP)

def private fill_f(var v : auto&; base : float) {
    for (i in range(typeinfo sizeof(v) / 4)) {
        v[i] = base + float(i)
    }
}

def private holds_f(v : auto&; base : float) : bool {
    for (i in range(typeinfo sizeof(v) / 4)) {
        return false if (v[i] != base + float(i))
    }
    return true
}

def private fill_i(var v : auto&; base : int) {
    for (i in range(typeinfo sizeof(v) / 4)) {
        v[i] = base + i
    }
}

def private holds_i(v : auto&; base : int) : bool {
    for (i in range(typeinfo sizeof(v) / 4)) {
        return false if (v[i] != base + i)
    }
    return true
}

def private fill_u(var v : auto&; base : uint) {
    for (i in range(typeinfo sizeof(v) / 4)) {
        v[i] = base + uint(i)
    }
}

//! dasAsm declines a function that uses a wide small-lane type, so
//! only the LLVM JIT compiles such a worker
def private llvm_jit_drives() : bool => jit_enabled() && jit_driver() == "just_in_time"

def private holds_u(v : auto&; base : uint) : bool {
    for (i in range(typeinfo sizeof(v) / 4)) {
        return false if (v[i] != base + uint(i))
    }
    return true
}

[test(description = "A local of each of the six wide vector types starts as zeros, has 8 or 16 lanes of 4 bytes, and keeps what each lane was given.")]
def test_wide_local_lanes(t : T?) {
    t |> run("sizes") @(t : T?) {
        t |> equal(typeinfo sizeof(type<vfloat8>), 32)
        t |> equal(typeinfo sizeof(type<vint8>), 32)
        t |> equal(typeinfo sizeof(type<vuint8>), 32)
        t |> equal(typeinfo sizeof(type<vfloat16>), 64)
        t |> equal(typeinfo sizeof(type<vint16>), 64)
        t |> equal(typeinfo sizeof(type<vuint16>), 64)
    }
    t |> run("zero start") @(t : T?) {
        let f8 : vfloat8
        let i16 : vint16
        let u16 : vuint16
        for (i in range(8)) {
            t |> equal(f8[i], 0.0)
        }
        for (i in range(16)) {
            t |> equal(i16[i], 0)
            t |> equal(u16[i], 0u)
        }
    }
    t |> run("lane write and read") @(t : T?) {
        var f8 : vfloat8
        var f16 : vfloat16
        var i8 : vint8
        var i16 : vint16
        var u8 : vuint8
        var u16 : vuint16
        fill_f(f8, 1.5)
        fill_f(f16, -4.0)
        fill_i(i8, -3)
        fill_i(i16, 100)
        fill_u(u8, 0xfffffff0)
        fill_u(u16, 7u)
        t |> success(holds_f(f8, 1.5), "vfloat8")
        t |> success(holds_f(f16, -4.0), "vfloat16")
        t |> success(holds_i(i8, -3), "vint8")
        t |> success(holds_i(i16, 100), "vint16")
        t |> success(holds_u(u8, 0xfffffff0), "vuint8")
        t |> success(holds_u(u16, 7u), "vuint16")
        t |> equal(f8[7], 8.5)
        t |> equal(i16[15], 115)
        t |> equal(u8[7], 0xfffffff7)
        f8[7] = -1.0
        t |> equal(f8[7], -1.0)
        t |> equal(f8[6], 7.5)
    }
}

[test(description = "A wide vector copies whole: a let from a variable, an assignment and a choice between two variables each carry every lane, and the copy does not follow later writes to the source.")]
def test_wide_copy(t : T?) {
    t |> run("let from a variable") @(t : T?) {
        var a : vfloat16
        fill_f(a, 2.0)
        let b = a
        a[15] = 0.0
        t |> success(holds_f(b, 2.0), "the copy keeps its lanes")
    }
    t |> run("assignment") @(t : T?) {
        var a, b : vint8
        fill_i(a, 40)
        fill_i(b, -40)
        b = a
        a[0] = 0
        t |> success(holds_i(b, 40), "all eight lanes copied")
    }
    t |> run("choice between two variables") @(t : T?) {
        var a, b : vuint16
        fill_u(a, 10u)
        fill_u(b, 500u)
        for (pick in range(2)) {
            g_wide_pick = pick
            let c = g_wide_pick == 0 ? a : b
            t |> success(holds_u(c, pick == 0 ? 10u : 500u), "pick {pick}")
        }
    }
}

[test(description = "A wide vector is stored whole in a struct field, a fixed array, an array, a tuple, a table value and a global, next to its neighbours and without touching them.")]
def test_wide_storage(t : T?) {
    t |> run("struct field") @(t : T?) {
        var h : WideHolder
        var f8 : vfloat8
        var i16 : vint16
        fill_f(f8, 3.0)
        fill_i(i16, 1000)
        h.tag = 11
        h.tail = 22
        h.f8 = f8
        h.i16 = i16
        t |> equal(h.tag, 11)
        t |> equal(h.tail, 22)
        t |> success(holds_f(h.f8, 3.0), "float field")
        t |> success(holds_i(h.i16, 1000), "int field")
        h.i16[15] = -1
        t |> equal(h.tail, 22)
        t |> equal(h.i16[14], 1014)
    }
    t |> run("fixed array") @(t : T?) {
        var fa : vuint8[3]
        fill_u(fa[0], 1u)
        fill_u(fa[2], 300u)
        fa[1] = fa[2]
        t |> success(holds_u(fa[0], 1u), "first")
        t |> success(holds_u(fa[1], 300u), "copied")
        t |> success(holds_u(fa[2], 300u), "last")
    }
    t |> run("array") @(t : T?) {
        var arr : array<vfloat16>
        arr |> resize(4)
        var v : vfloat16
        fill_f(v, 9.0)
        arr[3] = v
        fill_f(arr[1], -9.0)
        t |> equal(arr[0][15], 0.0)
        t |> equal(arr[2][0], 0.0)
        t |> success(holds_f(arr[1], -9.0), "filled in place")
        t |> success(holds_f(arr[3], 9.0), "copied in")
    }
    t |> run("table value") @(t : T?) {
        var tab : table<int; vint8>
        var v : vint8
        fill_i(v, 70)
        tab[5] = v
        fill_i(v, 80)
        tab[6] = v
        t |> success(holds_i(tab[5], 70), "key 5")
        t |> success(holds_i(tab[6], 80), "key 6")
    }
    t |> run("global") @(t : T?) {
        fill_f(g_wide_f16, 0.25)
        fill_u(g_wide_u8, 90u)
        let copy = g_wide_f16
        g_wide_f16[0] = 100.0
        t |> success(holds_f(copy, 0.25), "the copy of the global")
        t |> success(holds_u(g_wide_u8, 90u), "the other global")
        t |> equal(g_wide_f16[0], 100.0)
    }
}

[test(description = "A wide vector read by value inside a struct, tuple or array literal lands whole in the literal, also when a choice or a null default picks it.")]
def test_wide_value_in_literal(t : T?) {
    t |> run("struct literal") @(t : T?) {
        var f8 : vfloat8
        var i16 : vint16
        fill_f(f8, 5.0)
        fill_i(i16, -16)
        let h = WideHolder(tag = 1, f8 = f8, i16 = i16, tail = 2)
        f8[0] = 0.0
        t |> equal(h.tag, 1)
        t |> equal(h.tail, 2)
        t |> success(holds_f(h.f8, 5.0), "float field")
        t |> success(holds_i(h.i16, -16), "int field")
    }
    t |> run("tuple and array literals") @(t : T?) {
        var a, b : vuint16
        fill_u(a, 1u)
        fill_u(b, 1000u)
        let tp = (7, a, 8)
        let lit = fixed_array(a, b)
        t |> equal(tp._0, 7)
        t |> equal(tp._2, 8)
        t |> success(holds_u(tp._1, 1u), "tuple element")
        t |> success(holds_u(lit[0], 1u), "first element")
        t |> success(holds_u(lit[1], 1000u), "second element")
    }
    t |> run("a choice inside a literal") @(t : T?) {
        var a, b : vfloat8
        fill_f(a, 1.0)
        fill_f(b, 2.0)
        for (pick in range(2)) {
            g_wide_pick = pick
            let byInt = WideHolder(f8 = g_wide_pick == 0 ? a : b)
            let byFloat = WideHolder(f8 = a[g_wide_pick] > 1.5 ? a : b)
            t |> success(holds_f(byInt.f8, pick == 0 ? 1.0 : 2.0), "int compare, pick {pick}")
            t |> success(holds_f(byFloat.f8, pick == 0 ? 2.0 : 1.0), "float compare, pick {pick}")
        }
    }
    t |> run("a null default inside a literal") @(t : T?) {
        var a, b : vfloat8
        fill_f(a, 1.0)
        fill_f(b, 2.0)
        let none : vfloat8? = null
        let some : vfloat8? = unsafe(addr(a))
        let fromDefault = WideHolder(f8 = none ?? b)
        let fromPointer = WideHolder(f8 = some ?? b)
        t |> success(holds_f(fromDefault.f8, 2.0), "the default is taken for a null pointer")
        t |> success(holds_f(fromPointer.f8, 1.0), "the pointee is taken otherwise")
    }
}

var g_wide_calls = 0

[never_inline]
def private mixed_framed(a : int; v : vfloat8; b : float; w : vint16; s : string; u : vuint8;
                         c : int) : bool {
    let scalars = a == 1 && b == 2.5 && s == "three" && c == 4
    return scalars && holds_f(v, 10.0) && holds_i(w, 20) && holds_u(u, 30u)
}

[never_inline]
def private mixed_fast(a : int; v : vfloat8; b : float; w : vint16; c : int) : float =>
    float(a) + v[7] + b + float(w[15]) + float(c)

[never_inline]
def private bump_copy(var v : vint8) : int {
    v[0] = 99
    return v[0] + v[7]
}

[never_inline]
def private wrap_holder(tag : int; v : vfloat8; tail : int) : WideHolder =>
    WideHolder(tag = tag, f8 = v, tail = tail)

[never_inline]
def private make_f8(base : float) : vfloat8 {
    var v : vfloat8
    fill_f(v, base)
    return v
}

[never_inline]
def private make_i8(base : int) : vint8 {
    g_wide_calls++
    var v : vint8
    fill_i(v, base)
    return v
}

[never_inline]
def private pick_fast(a, b : vfloat8; first : bool) : vfloat8 => first ? a : b

[never_inline]
def private same_fast(v : vint16) : vint16 => v

[never_inline]
def private take_all(var v : vint8&) : vint8 => <- v

[never_inline]
def private count_down(v : vint8; n : int) : vint8 {
    return v if (n == 0)
    var next = v
    next[0]++
    return count_down(next, n - 1)
}

[never_inline]
def private with_finally(base : int) : vint8 {
    var v : vint8
    fill_i(v, base)
    return v
} finally {
    let other = make_i8(-1000)
    g_wide_calls += other[0] == -1000 ? 0 : 1000
}

[never_inline]
def operator %(a, b : vint8) : vint8 {
    var r : vint8
    for (i in range(8)) {
        r[i] = a[i] % b[i]
    }
    return r
}

def private inlined_sum(v : vint8; n : int) : int => v[0] + v[7] + n

def private inlined_double(v : vint8) : vint8 {
    var r = v
    r[0] *= 2
    return r
}

[test(description = "A small callee with a wide argument or result that the optimizer inlines gives the same answer as the call.")]
def test_wide_inlined_callee(t : T?) {
    var v : vint8
    fill_i(v, 4)
    t |> equal(inlined_sum(v, 100), 4 + 11 + 100)
    let d = inlined_double(v)
    t |> equal(d[0], 8)
    t |> equal(d[7], 11)
    t |> equal(v[0], 4)
}

[test(description = "A wide vector passed by value takes two or four argument slots: every argument before, between and after it arrives intact in a framed and in a fast call, and the callee writes only its own copy.")]
def test_wide_call_arguments(t : T?) {
    var f8 : vfloat8
    var i16 : vint16
    var u8 : vuint8
    var i8 : vint8
    fill_f(f8, 10.0)
    fill_i(i16, 20)
    fill_u(u8, 30u)
    fill_i(i8, 1)
    t |> run("framed call, seven arguments") @(t : T?) {
        t |> success(mixed_framed(1, f8, 2.5, i16, "three", u8, 4), "all seven arrive")
    }
    t |> run("fast call, five arguments") @(t : T?) {
        t |> equal(mixed_fast(1, f8, 2.5, i16, 4), 1.0 + 17.0 + 2.5 + 35.0 + 4.0)
    }
    t |> run("the callee owns its copy") @(t : T?) {
        t |> equal(bump_copy(i8), 99 + 8)
        t |> success(holds_i(i8, 1), "the caller's value is unchanged")
    }
    t |> run("a struct result beside a wide argument") @(t : T?) {
        let h = wrap_holder(5, f8, 7)
        t |> equal(h.tag, 5)
        t |> success(holds_f(h.f8, 10.0), "the wide field")
        t |> equal(h.tail, 7)
    }
    t |> run("a call result as an argument") @(t : T?) {
        t |> success(mixed_framed(1, make_f8(10.0), 2.5, i16, "three", u8, 4), "nested call")
        t |> equal(bump_copy(make_i8(1)), 99 + 8)
    }
}

[test(description = "A function returns a wide vector by value from a framed and from a fast call: into a let, an assignment, a field, an argument and a dropped statement, through recursion, a move return, a finally block and a user operator.")]
def test_wide_call_result(t : T?) {
    t |> run("let, assignment and field") @(t : T?) {
        let fromLet = make_f8(3.0)
        var assigned = make_f8(1.0)
        t |> success(holds_f(assigned, 1.0), "first value")
        assigned = make_f8(4.0)
        let h = WideHolder(tag = 5, f8 = make_f8(6.0), tail = 7)
        t |> success(holds_f(fromLet, 3.0), "let")
        t |> success(holds_f(assigned, 4.0), "assignment")
        t |> success(holds_f(h.f8, 6.0), "field")
        t |> equal(h.tag, 5)
        t |> equal(h.tail, 7)
    }
    t |> run("fast call results") @(t : T?) {
        var a, b : vfloat8
        var w : vint16
        fill_f(a, 1.0)
        fill_f(b, 2.0)
        fill_i(w, 300)
        for (pick in range(2)) {
            g_wide_pick = pick
            let c = pick_fast(a, b, g_wide_pick == 0)
            t |> success(holds_f(c, pick == 0 ? 1.0 : 2.0), "pick {pick}")
        }
        let same = same_fast(w)
        t |> success(holds_i(same, 300), "a value passed straight through")
    }
    t |> run("a dropped result still runs the call") @(t : T?) {
        g_wide_calls = 0
        make_i8(0)
        make_i8(0)
        t |> equal(g_wide_calls, 2)
    }
    t |> run("recursion") @(t : T?) {
        var v : vint8
        fill_i(v, 0)
        let r = count_down(v, 50)
        t |> equal(r[0], 50)
        t |> equal(r[7], 7)
        t |> equal(v[0], 0)
    }
    t |> run("move return empties the source") @(t : T?) {
        var v : vint8
        fill_i(v, 60)
        let taken = take_all(v)
        t |> success(holds_i(taken, 60), "the result has the value")
        t |> equal(v[0], 0)
        t |> equal(v[7], 0)
    }
    t |> run("a finally block that makes another wide value") @(t : T?) {
        g_wide_calls = 0
        let r = with_finally(70)
        t |> success(holds_i(r, 70), "the result survives the finally block")
        t |> equal(g_wide_calls, 1)
    }
    t |> run("user operator") @(t : T?) {
        var a, b : vint8
        fill_i(a, 100)
        fill_i(b, 7)
        let r = a % b
        for (i in range(8)) {
            t |> equal(r[i], (100 + i) % (7 + i))
        }
    }
}

[never_inline]
def private apply_block(v : vint8; n : int;
                        blk : block<(a : vint8; k : int; b : vint16) : vint8>) : vint8 {
    var w : vint16
    fill_i(w, 500)
    return invoke(blk, v, n, w)
}

[never_inline]
def private apply_inner(n : int; blk : block<(z : int) : vint8>) : vint8 => invoke(blk, n)

[never_inline]
def private scalar_block(v : vfloat8;
                         blk : block<(tag : int; a : vfloat8; tail : int) : float>) : float =>
    invoke(blk, 3, v, 4)

[never_inline]
def private holder_block(v : vfloat8; blk : block<(a : vfloat8) : WideHolder>) : WideHolder =>
    invoke(blk, v)

[never_inline]
def private move_block(var v : vint8&; blk : block<(var a : vint8&) : vint8>) : vint8 =>
    invoke(blk, v)

[never_inline]
def private dropped_block(v : vint8; blk : block<(a : vint8) : vint8>) {
    invoke(blk, v)
}

[never_inline]
def private add_first(v : vint8; n : int) : vint8 {
    var r = v
    r[0] += n
    return r
}

[never_inline]
def private sum_ends(tag : int; v : vint8; tail : int) : int => tag + v[0] + v[7] + tail

[never_inline]
def private call_function(fn : function<(v : vint8; n : int) : vint8>;
                          v : vint8; n : int) : vint8 => invoke(fn, v, n)

[never_inline]
def private call_scalar_function(fn : function<(tag : int; v : vint8; tail : int) : int>;
                                 v : vint8) : int => invoke(fn, 1000, v, 2000)

[never_inline]
def private call_lambda(lam : lambda<(v : vint8; n : int) : vint8>; v : vint8; n : int) : vint8 =>
    invoke(lam, v, n)

class TierScaler {
    k : float
    [never_inline]
    def scale_jit(v : vfloat8) : vfloat8 => v * vfloat8(k)
    [never_inline, no_jit, no_aot]
    def scale_interp(v : vfloat8) : vfloat8 => v * vfloat8(k)
    [never_inline]
    def weigh_jit(v : vfloat8; n : int) : float => v[n] * k
    [never_inline, no_jit, no_aot]
    def weigh_interp(v : vfloat8; n : int) : float => v[n] * k
}

typedef TierScalerMethod = function<(var self : TierScaler; v : vfloat8) : vfloat8>

var g_tier_stored : vfloat8

[never_inline]
def private tier_store_compiled(v : vfloat8; k : float) {
    g_tier_stored = v * vfloat8(k)
}

[never_inline, no_jit, no_aot]
def private tier_store_interp(v : vfloat8; k : float) {
    g_tier_stored = v * vfloat8(k)
}

[never_inline]
def private tier_methods_compiled(var s : TierScaler?; v : vfloat8) : vfloat8 {
    let both = s->scale_jit(v) + s->scale_interp(v)
    return both * vfloat8(s->weigh_jit(v, 1) + s->weigh_interp(v, 2))
}

[never_inline, no_jit, no_aot]
def private tier_methods_interp(var s : TierScaler?; v : vfloat8) : vfloat8 {
    let both = s->scale_jit(v) + s->scale_interp(v)
    return both * vfloat8(s->weigh_jit(v, 1) + s->weigh_interp(v, 2))
}

[never_inline]
def private tier_store_twice_compiled(v : vfloat8) : vfloat8 {
    tier_store_interp(v, 2.0)
    let first = g_tier_stored
    tier_store_compiled(v, 3.0)
    return first + g_tier_stored
}

[never_inline, no_jit, no_aot]
def private tier_store_twice_interp(v : vfloat8) : vfloat8 {
    tier_store_interp(v, 2.0)
    let first = g_tier_stored
    tier_store_compiled(v, 3.0)
    return first + g_tier_stored
}

[test(description = "A class method and a call with no result carry wide vectors between compiled and interpreted code, whichever side compiled the caller and the callee.")]
def test_wide_methods_across_tiers(t : T?) {
    var v : vfloat8
    fill_f(v, 1.0)
    t |> run("class methods") @(t : T?) {
        var s = new TierScaler(k = 2.0)
        let fromCompiled = tier_methods_compiled(s, v)
        let fromInterp = tier_methods_interp(s, v)
        for (i in range(8)) {
            t |> equal(fromCompiled[i], 40.0 * v[i])
            t |> equal(fromInterp[i], 40.0 * v[i])
        }
        unsafe {
            delete s
        }
    }
    t |> run("a null method") @(t : T?) {
        var s = new TierScaler(k = 2.0)
        s.scale_interp = unsafe(reinterpret<TierScalerMethod>(null))
        var refused = false
        try {
            let r = tier_methods_compiled(s, v)
            g_wide_calls = int(r[0])
        } recover {
            refused = true
        }
        t |> success(refused, "a call through a null method panics")
        unsafe {
            delete s
        }
    }
    t |> run("calls with no result") @(t : T?) {
        let fromCompiled = tier_store_twice_compiled(v)
        let fromInterp = tier_store_twice_interp(v)
        for (i in range(8)) {
            t |> equal(fromCompiled[i], 5.0 * v[i])
            t |> equal(fromInterp[i], 5.0 * v[i])
        }
    }
}

class WideCounter {
    total : vint8
    tag : int
    def WideCounter(start : vint8; t : int) {
        total = start
        tag = t
    }
    def add(v : vint8; scale : int) : vint8 {
        for (i in range(8)) {
            total[i] += v[i] * scale
        }
        return total
    }
    def first(v : vint8; bias : int) : int => total[0] + v[0] + bias
}

[test(description = "A block takes wide vectors by value among other arguments and returns one: the block's own arguments, an outer block's arguments read from an inner block, a scalar result, a struct result, a move return and a dropped result.")]
def test_wide_block_invoke(t : T?) {
    var v : vint8
    var f8 : vfloat8
    fill_i(v, 10)
    fill_f(f8, 1.0)
    t |> run("arguments by slot and a wide result") @(t : T?) {
        let r = apply_block(v, 3) $(a : vint8; k : int; b : vint16) : vint8 {
            var res = a
            res[0] += k
            res[7] += b[15]
            return res
        }
        t |> equal(r[0], 13)
        t |> equal(r[1], 11)
        t |> equal(r[7], 17 + 515)
        t |> success(holds_i(v, 10), "the caller's value is unchanged")
    }
    t |> run("an outer block's arguments read from an inner block") @(t : T?) {
        let r = apply_block(v, 3) $(a : vint8; k : int; b : vint16) : vint8 {
            return apply_inner(k) $(z : int) : vint8 {
                var res = a
                res[0] += z + k
                res[7] += b[0]
                return res
            }
        }
        t |> equal(r[0], 16)
        t |> equal(r[7], 17 + 500)
    }
    t |> run("a scalar result") @(t : T?) {
        let s = scalar_block(f8) $(tag : int; a : vfloat8; tail : int) : float {
            return float(tag) + a[0] + a[7] + float(tail)
        }
        t |> equal(s, 3.0 + 1.0 + 8.0 + 4.0)
    }
    t |> run("a struct result") @(t : T?) {
        let h = holder_block(f8) $(a : vfloat8) : WideHolder {
            return WideHolder(tag = 5, f8 = a, tail = 7)
        }
        t |> equal(h.tag, 5)
        t |> success(holds_f(h.f8, 1.0), "the wide field")
        t |> equal(h.tail, 7)
    }
    t |> run("move return empties the source") @(t : T?) {
        var src : vint8
        fill_i(src, 40)
        let got = move_block(src) $(var a : vint8&) : vint8 {
            return <- a
        }
        t |> success(holds_i(got, 40), "the result has the value")
        t |> equal(src[0], 0)
        t |> equal(src[7], 0)
    }
    t |> run("a dropped result still runs the block") @(t : T?) {
        var seen = 0
        dropped_block(v) $(a : vint8) : vint8 {
            seen = a[7]
            return a
        }
        t |> equal(seen, 17)
    }
}

[test(description = "A function pointer, a lambda and a class method take and return wide vectors by value through invoke, and new passes one to a constructor.")]
def test_wide_function_invoke(t : T?) {
    var v : vint8
    fill_i(v, 10)
    t |> run("function pointer") @(t : T?) {
        let r = call_function(@@add_first, v, 5)
        t |> equal(r[0], 15)
        t |> equal(r[7], 17)
        t |> equal(call_scalar_function(@@sum_ends, v), 1000 + 10 + 17 + 2000)
    }
    t |> run("lambda with a capture") @(t : T?) {
        let bias = 100
        var captured : vint8
        fill_i(captured, 1000)
        var lam <- @(a : vint8; n : int) : vint8 {
            var res = a
            res[0] += n + bias
            res[7] += captured[7]
            return res
        }
        let r = call_lambda(lam, v, 2)
        t |> equal(r[0], 112)
        t |> equal(r[7], 17 + 1007)
        unsafe {
            delete lam
        }
    }
    t |> run("class method and constructor") @(t : T?) {
        var c = new WideCounter(v, 9)
        t |> success(holds_i(c.total, 10), "the constructor stored its argument")
        t |> equal(c.tag, 9)
        let r = c->add(v, 2)
        t |> equal(r[0], 30)
        t |> equal(r[7], 51)
        t |> equal(c.total[7], 51)
        t |> equal(c->first(v, 5), 30 + 10 + 5)
        unsafe {
            delete c
        }
    }
}

[test(description = "A wide vector is built from one scalar copied to every lane and from one scalar per lane, constant or computed.")]
def test_wide_constructors(t : T?) {
    t |> run("one scalar for every lane") @(t : T?) {
        let f8 = vfloat8(1.5)
        let i8 = vint8(-3)
        let u8 = vuint8(5u)
        let f16 = vfloat16(2.5)
        let i16 = vint16(4)
        let u16 = vuint16(0xffffffffu)
        for (i in range(8)) {
            t |> equal(f8[i], 1.5)
            t |> equal(i8[i], -3)
            t |> equal(u8[i], 5u)
        }
        for (i in range(16)) {
            t |> equal(f16[i], 2.5)
            t |> equal(i16[i], 4)
            t |> equal(u16[i], 0xffffffffu)
        }
    }
    t |> run("one scalar per lane") @(t : T?) {
        let f8 = vfloat8(0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0)
        let i8 = vint8(20, 21, 22, 23, 24, 25, 26, 27)
        let u8 = vuint8(1u, 2u, 3u, 4u, 5u, 6u, 7u, 8u)
        let f16 = vfloat16(10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 17.0,
                           18.0, 19.0, 20.0, 21.0, 22.0, 23.0, 24.0, 25.0)
        let i16 = vint16(-5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
        let u16 = vuint16(100u, 101u, 102u, 103u, 104u, 105u, 106u, 107u,
                          108u, 109u, 110u, 111u, 112u, 113u, 114u, 115u)
        t |> success(holds_f(f8, 0.0), "vfloat8")
        t |> success(holds_i(i8, 20), "vint8")
        t |> success(holds_u(u8, 1u), "vuint8")
        t |> success(holds_f(f16, 10.0), "vfloat16")
        t |> success(holds_i(i16, -5), "vint16")
        t |> success(holds_u(u16, 100u), "vuint16")
    }
    t |> run("computed scalars") @(t : T?) {
        g_wide_pick = 30
        let splat = vint8(g_wide_pick)
        let lanes = vint8(g_wide_pick, g_wide_pick + 1, g_wide_pick + 2, g_wide_pick + 3,
                          g_wide_pick + 4, g_wide_pick + 5, g_wide_pick + 6, g_wide_pick + 7)
        t |> equal(splat[0], 30)
        t |> equal(splat[7], 30)
        t |> success(holds_i(lanes, 30), "one computed scalar per lane")
    }
}

def private check_arithmetic(t : T?; a, b : auto(VT); exactQuotient : bool) {
    let sum = a + b
    let diff = a - b
    let prod = a * b
    let quot = a / b
    let neg = -a
    let mixed = (a + b) * a - (-b)
    for (i in range(typeinfo sizeof(a) / 4)) {
        t |> equal(sum[i], a[i] + b[i])
        t |> equal(diff[i], a[i] - b[i])
        t |> equal(prod[i], a[i] * b[i])
        if (exactQuotient) {
            t |> equal(quot[i], a[i] / b[i])
        } else {
            let off = double(quot[i]) - double(a[i] / b[i])
            t |> success(off > -1e-4lf && off < 1e-4lf, "quotient within a reciprocal step")
        }
        t |> equal(neg[i], -a[i])
        t |> equal(mixed[i], (a[i] + b[i]) * a[i] - (-b[i]))
    }
}

def private vint16_division_overflow_panics : bool {
    var panicked = false
    try {
        let q = (vint16(-2147483647) - vint16(1)) / vint16(g_wide_pick - 1)
        g_wide_calls = q[0]
    } recover {
        panicked = true
    }
    return panicked
}

[test(description = "A wide vector adds, subtracts, multiplies, divides and negates lane by lane for float, int and uint lanes at both widths; integer lanes wrap, an integer division by zero or an overflowing one panics, and a float division by zero does not.")]
def test_wide_arithmetic(t : T?) {
    t |> run("every type, lane by lane") @(t : T?) {
        var f8a, f8b : vfloat8
        var f16a, f16b : vfloat16
        var i8a, i8b : vint8
        var i16a, i16b : vint16
        var u8a, u8b : vuint8
        var u16a, u16b : vuint16
        fill_f(f8a, 10.0)
        fill_f(f8b, 1.0)
        fill_f(f16a, 100.0)
        fill_f(f16b, 2.0)
        fill_i(i8a, 50)
        fill_i(i8b, -9)
        fill_i(i16a, -40)
        fill_i(i16b, 3)
        fill_u(u8a, 60u)
        fill_u(u8b, 7u)
        fill_u(u16a, 5u)
        fill_u(u16b, 90u)
        check_arithmetic(t, f8a, f8b, !HOST_FAST_MATH)
        check_arithmetic(t, f16a, f16b, !HOST_FAST_MATH)
        check_arithmetic(t, i8a, i8b, true)
        check_arithmetic(t, i16a, i16b, true)
        check_arithmetic(t, u8a, u8b, true)
        check_arithmetic(t, u16a, u16b, true)
    }
    t |> run("integer lanes wrap") @(t : T?) {
        t |> success(vint8(2147483647) + vint8(1) == vint8(-2147483647) - vint8(1), "int")
        t |> success(vuint8(0xffffffffu) + vuint8(2u) == vuint8(1u), "uint")
        t |> success(vint16(65536) * vint16(65536) == vint16(0), "int product")
    }
    t |> run("a result as an argument, a field and a returned value") @(t : T?) {
        var a, b : vfloat8
        fill_f(a, 1.0)
        fill_f(b, 2.0)
        let h = wrap_holder(5, a + b, 7)
        let p = pick_fast(a + b, a - b, true)
        t |> success(h.f8 == a + b, "argument and field")
        t |> success(p == a + b, "returned value")
    }
    t |> run("division") @(t : T?) {
        g_wide_pick = 0
        var divisor = vint8(2)
        divisor[7] = g_wide_pick
        var udivisor = vuint16(2u)
        udivisor[15] = uint(g_wide_pick)
        var intZero = false
        try {
            let q = vint8(8) / divisor
            g_wide_calls = q[0]
        } recover {
            intZero = true
        }
        var uintZero = false
        try {
            let q = vuint16(8u) / udivisor
            g_wide_calls = int(q[0])
        } recover {
            uintZero = true
        }
        var overflow = false
        try {
            let q = (vint8(-2147483647) - vint8(1)) / vint8(g_wide_pick - 1)
            g_wide_calls = q[0]
        } recover {
            overflow = true
        }
        t |> success(intZero, "int division by zero")
        t |> success(uintZero, "uint division by zero")
        t |> success(overflow, "int division overflow")
        t |> success(vint16_division_overflow_panics(), "16-lane int division overflow")
        let inf = vfloat8(1.0) / vfloat8(float(g_wide_pick))
        t |> success(HOST_FAST_MATH || inf[0] > 1e30, "float division by zero is infinity")
    }
}

// the ten wide vectors of 8- and 16-bit lanes

var g_small_seed = 3

def private small_lane_bits(_t : type<auto(VT)>) : int =>
    typeinfo sizeof(type<VT>) * 8 / typeinfo vector_dim(type<VT>)

def private small_lane_signed(_t : type<auto(VT)>) : bool => int(VT(-1)[0]) < 0

def private wrap_small(v : int64; bits : int; signed_lane : bool) : int {
    let mask = (1l << int64(bits)) - 1l
    var w = v & mask
    if (signed_lane && w >= (1l << int64(bits - 1))) {
        w -= 1l << int64(bits)
    }
    return int(w)
}

def private small_from(_t : type<auto(VT)>; lane : block<(k : int) : int>) : VT {
    var v : VT
    for (k in range(typeinfo vector_dim(type<VT>))) {
        v[k] = VT(invoke(lane, k))[0]
    }
    return v
}

def private small_lanes_are(got : auto(VT); want : block<(k : int) : int>) : bool {
    for (k in range(typeinfo vector_dim(type<VT>))) {
        return false if (int(got[k]) != invoke(want, k))
    }
    return true
}

def private half_lanes_are(got : auto(VT); want : block<(k : int) : float>) : bool {
    for (k in range(typeinfo vector_dim(type<VT>))) {
        return false if (float(got[k]) != invoke(want, k))
    }
    return true
}

def private no_failures(t : T?; name : string; failed : array<string>) {
    t |> equal(length(failed), 0, "{name}: {failed}")
}

[never_inline]
def private small_roundtrip(v : auto(VT)) : VT => v

[never_inline]
def private small_bump_copy(var v : auto(VT); k : int) : int {
    v[k] = VT(g_small_seed)[0]
    return int(v[k])
}

struct SmallLaneHolder {
    tag : int8
    b32 : byte32
    mid : int8
    us16 : ushort16
    h32 : half32
    tail : int
}

def private small_storage_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let bits = small_lane_bits(type<VT>)
    let signed_lane = small_lane_signed(type<VT>)
    let n = typeinfo vector_dim(type<VT>)
    let lo = signed_lane ? -(1 << (bits - 1)) : 0
    let hi = signed_lane ? (1 << (bits - 1)) - 1 : (1 << bits) - 1
    let z : VT
    fail_unless(failed, "zero init", small_lanes_are(z) $(_k) => 0)
    fail_unless(failed, "default<>", small_lanes_are(default<VT>) $(_k) => 0)
    var v = small_from(type<VT>) $(k) => wrap_small(int64(k * 3 - 7), bits, signed_lane)
    v[0] = VT(lo)[0]
    v[n - 1] = VT(hi)[0]
    let want <- [for (k in range(n));
        k == 0 ? lo : (k == n - 1 ? hi : wrap_small(int64(k * 3 - 7), bits, signed_lane))]
    fail_unless(failed, "lane write keeps the edges and the neighbours",
        small_lanes_are(v) $(k) => want[k])
    v[1] = VT(hi)[0]
    fail_unless(failed, "a lane write touches one lane",
        int(v[0]) == lo && int(v[1]) == hi && int(v[2]) == want[2])
    v[1] = VT(want[1])[0]
    let copy = v
    v[3] = VT(hi)[0]
    fail_unless(failed, "a copy does not follow its source", small_lanes_are(copy) $(k) => want[k])
    v = copy
    fail_unless(failed, "assignment", small_lanes_are(v) $(k) => want[k])
    fail_unless(failed, "pass and return by value",
        small_lanes_are(small_roundtrip(v)) $(k) => want[k])
    let bumped = small_bump_copy(v, n - 1)
    fail_unless(failed, "a by-value argument is the callee's copy",
                bumped == wrap_small(int64(g_small_seed), bits, signed_lane) && int(v[n - 1]) == hi)
    var arr : array<VT -const>
    arr |> push(v)
    arr |> push(default<VT>)
    fail_unless(failed, "array element", small_lanes_are(arr[0]) $(k) => want[k])
    fail_unless(failed, "array neighbour", small_lanes_are(arr[1]) $(_k) => 0)
    var fixed : VT -const[2]
    fixed[1] = v
    fail_unless(failed, "fixed array element", small_lanes_are(fixed[1]) $(k) => want[k])
    fail_unless(failed, "fixed array neighbour", small_lanes_are(fixed[0]) $(_k) => 0)
    delete arr
    return <- failed
}

def private half_storage_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let n = typeinfo vector_dim(type<VT>)
    let z : VT
    fail_unless(failed, "zero init", half_lanes_are(z) $(_k) => 0.0)
    fail_unless(failed, "default<>", half_lanes_are(default<VT>) $(_k) => 0.0)
    var v : VT
    for (k in range(n)) {
        v[k] = float16(float(k) * 0.5 - 2.0)
    }
    v[n - 1] = 65504.0h
    v[0] = -65504.0h
    let copy = v
    v[1] = 7.0h
    fail_unless(failed, "lane write",
        float(v[1]) == 7.0 && float(v[0]) == -65504.0 && float(v[2]) == -1.0)
    fail_unless(failed, "a copy does not follow its source",
                half_lanes_are(copy) $(k) => k == 0 ? -65504.0 : (k == n - 1 ? 65504.0 :
                    float(k) * 0.5 - 2.0))
    fail_unless(failed, "pass and return by value",
        half_lanes_are(small_roundtrip(copy)) $(k) => float(copy[k]))
    var arr : array<VT -const>
    arr |> push(copy)
    arr |> push(default<VT>)
    fail_unless(failed, "array element", half_lanes_are(arr[0]) $(k) => float(copy[k]))
    fail_unless(failed, "array neighbour", half_lanes_are(arr[1]) $(_k) => 0.0)
    var fixed : VT -const[2]
    fixed[1] = copy
    fail_unless(failed, "fixed array element", half_lanes_are(fixed[1]) $(k) => float(copy[k]))
    fail_unless(failed, "fixed array neighbour", half_lanes_are(fixed[0]) $(_k) => 0.0)
    delete arr
    return <- failed
}

[test(description = "Each of the ten wide vectors of 8- and 16-bit lanes is 32 or 64 bytes aligned to 16, starts as zeros and as default<>, keeps each lane at its own place with the lane's minimum and maximum, copies whole, passes and returns by value, and is an array and fixed-array element beside its neighbours; byte32, ushort16 and half32 fields keep their lanes beside their struct neighbours.")]
def test_wide_small_lane_storage(t : T?) {
    t |> run("sizes and alignment") @(t : T?) {
        t |> equal(typeinfo sizeof(type<byte32>), 32)
        t |> equal(typeinfo sizeof(type<byte64>), 64)
        t |> equal(typeinfo sizeof(type<ubyte32>), 32)
        t |> equal(typeinfo sizeof(type<ubyte64>), 64)
        t |> equal(typeinfo sizeof(type<short16>), 32)
        t |> equal(typeinfo sizeof(type<short32>), 64)
        t |> equal(typeinfo sizeof(type<ushort16>), 32)
        t |> equal(typeinfo sizeof(type<ushort32>), 64)
        t |> equal(typeinfo sizeof(type<half16>), 32)
        t |> equal(typeinfo sizeof(type<half32>), 64)
        t |> equal(typeinfo alignof(type<byte32>), 16)
        t |> equal(typeinfo alignof(type<byte64>), 16)
        t |> equal(typeinfo alignof(type<ubyte32>), 16)
        t |> equal(typeinfo alignof(type<ubyte64>), 16)
        t |> equal(typeinfo alignof(type<short16>), 16)
        t |> equal(typeinfo alignof(type<short32>), 16)
        t |> equal(typeinfo alignof(type<ushort16>), 16)
        t |> equal(typeinfo alignof(type<ushort32>), 16)
        t |> equal(typeinfo alignof(type<half16>), 16)
        t |> equal(typeinfo alignof(type<half32>), 16)
    }
    t |> run("integer lanes") @(t : T?) {
        no_failures(t, "byte32", small_storage_failures(type<byte32>))
        no_failures(t, "byte64", small_storage_failures(type<byte64>))
        no_failures(t, "ubyte32", small_storage_failures(type<ubyte32>))
        no_failures(t, "ubyte64", small_storage_failures(type<ubyte64>))
        no_failures(t, "short16", small_storage_failures(type<short16>))
        no_failures(t, "short32", small_storage_failures(type<short32>))
        no_failures(t, "ushort16", small_storage_failures(type<ushort16>))
        no_failures(t, "ushort32", small_storage_failures(type<ushort32>))
    }
    t |> run("half lanes") @(t : T?) {
        no_failures(t, "half16", half_storage_failures(type<half16>))
        no_failures(t, "half32", half_storage_failures(type<half32>))
    }
    t |> run("a lane's stride is the lane size") @(t : T?) {
        var s = short16(0)
        s[1] = int16(0x1234)
        let bytes = unsafe(reinterpret<ubyte32>(s))
        t |> success(small_lanes_are(bytes) $(k) => k == 2 ? 52 : (k == 3 ? 18 : 0),
            "short16 lane 1 is bytes 2 and 3")
        var h = half16(0.0)
        h[15] = 1.0h
        let hbits = unsafe(reinterpret<ushort16>(h))
        t |> success(small_lanes_are(hbits) $(k) => k == 15 ? 15360 : 0,
            "half16 lane 15 is the last two bytes")
    }
    t |> run("struct field") @(t : T?) {
        var w = SmallLaneHolder(tag = int8(-1), b32 = byte32(-2), mid = int8(-3),
                                us16 = ushort16(65535u), h32 = half32(0.25), tail = 7)
        w.b32[31] = int8(127)
        w.us16[0] = uint16(1)
        t |> equal(int(w.tag), -1)
        t |> equal(int(w.mid), -3)
        t |> equal(w.tail, 7)
        t |> success(small_lanes_are(w.b32) $(k) => k == 31 ? 127 : -2, "byte32 field")
        t |> success(small_lanes_are(w.us16) $(k) => k == 0 ? 1 : 65535, "ushort16 field")
        t |> success(half_lanes_are(w.h32) $(_k) => 0.25, "half32 field")
    }
}


def private temp_lane_failures(_t : type<auto(VT)>) : array<string> {
    var failed : array<string>
    let bits = small_lane_bits(type<VT>)
    let signed_lane = small_lane_signed(type<VT>)
    let n = typeinfo vector_dim(type<VT>)
    let v = small_from(type<VT>) $(k) => wrap_small(int64(k * 5 + 3), bits, signed_lane)
    for (k in range(n)) {
        let got = int(small_roundtrip(v)[k])
        let want = wrap_small(int64(k * 5 + 3), bits, signed_lane)
        if (got != want) {
            failed |> push("lane {k} of a temporary reads {got}, not {want}")
        }
    }
    return <- failed
}

[test(description = "A lane read or a swizzle of a wide small-lane vector that is a temporary - a call's result - reads the lane it names, at every lane of each integer type")]
def test_wide_small_lane_temporaries(t : T?) {
    t |> run("every lane of a call's result") @(t : T?) {
        no_failures(t, "byte32", temp_lane_failures(type<byte32>))
        no_failures(t, "byte64", temp_lane_failures(type<byte64>))
        no_failures(t, "ubyte32", temp_lane_failures(type<ubyte32>))
        no_failures(t, "ubyte64", temp_lane_failures(type<ubyte64>))
        no_failures(t, "short16", temp_lane_failures(type<short16>))
        no_failures(t, "short32", temp_lane_failures(type<short32>))
        no_failures(t, "ushort16", temp_lane_failures(type<ushort16>))
        no_failures(t, "ushort32", temp_lane_failures(type<ushort32>))
    }
    t |> run("a half lane of a call's result") @(t : T?) {
        var h = half32(0.0)
        for (k in range(32)) {
            h[k] = float16(float(k) * 0.5 - 3.0)
        }
        var bad = 0
        for (k in range(32)) {
            if (float(small_roundtrip(h)[k]) != float(k) * 0.5 - 3.0) {
                bad++
            }
        }
        t |> equal(bad, 0, "every half32 lane of a temporary")
    }
    t |> run("a swizzle of a call's result picks the named lanes") @(t : T?) {
        let s = small_from(type<short16>) $(k) => k * 7 - 20
        let four = small_roundtrip(s).s9810
        t |> success(int(four[0]) == 43 && int(four[1]) == 36 && int(four[2]) == -13
                     && int(four[3]) == -20, "short16 lanes 9 8 1 0: {four}")
        let b = small_from(type<byte32>) $(k) => k * 3 - 40
        let eight = small_roundtrip(b).s90817263
        let lanes = fixed_array(9, 0, 8, 1, 7, 2, 6, 3)
        var bad = 0
        for (k in range(8)) {
            if (int(eight[k]) != lanes[k] * 3 - 40) {
                bad++
            }
        }
        t |> equal(bad, 0, "byte32 lanes 9 0 8 1 7 2 6 3: {eight}")
    }
}

[never_inline]
def private short_swizzle_to_wide_failures(s8 : short8; s16 : short16; u16 : ushort16;
                                           h8 : half8; s32 : short32) : array<string> {
    var failed : array<string>
    fail_unless(failed, "short8 twice",
        small_lanes_are(s8.s0123456701234567, $(k) => int(s8[k & 7])))
    fail_unless(failed, "two lanes spread over the halves",
        small_lanes_are(s16.s0000000011111111, $(k) => int(s16[k / 8])))
    fail_unless(failed, "16 lanes reversed",
        small_lanes_are(s16.sfedcba9876543210, $(k) => int(s16[15 - k])))
    fail_unless(failed, "ushort16 reversed",
        small_lanes_are(u16.sfedcba9876543210, $(k) => int(u16[15 - k])))
    fail_unless(failed, "half8 to 16 lanes",
        half_lanes_are(h8.s0011223344556677, $(k) => float(h8[k / 2])))
    fail_unless(failed, "16 of 32 lanes out of order",
        small_lanes_are(s32.sf0e1d2c3b4a59687,
            $(k) => int(s32[(k & 1) == 0 ? 15 - k / 2 : k / 2])))
    fail_unless(failed, "a short16 call result reversed",
        small_lanes_are(small_roundtrip(s16).sfedcba9876543210, $(k) => int(s16[15 - k])))
    fail_unless(failed, "a short8 call result, reversed then in order",
        small_lanes_are(small_roundtrip(s8).s7654321001234567,
            $(k) => int(s8[k < 8 ? 7 - k : k - 8])))
    let into : short16 = s8.s0011223344556677
    fail_unless(failed, "assigned to a variable", small_lanes_are(into, $(k) => int(s8[k / 2])))
    let w16 = s16
    fail_unless(failed, "all 16 lanes of a variable in order",
        small_lanes_are(w16.s0123456789abcdef, $(k) => int(s16[k])))
    var w32 = s32
    fail_unless(failed, "the first 16 lanes of a 32-lane variable",
        small_lanes_are(w32.s0123456789abcdef, $(k) => int(s32[k])))
    w32.s0123456789abcdef = s16
    fail_unless(failed, "16 lanes stored at lane 0",
        small_lanes_are(w32, $(k) => int(k < 16 ? s16[k] : s32[k])))
    return <- failed
}

[test(description = "A swizzle that yields 16 lanes of 16 bits is the 16-lane vector of that lane type: from an 8-lane vector, from a 16- or 32-lane one in any lane order, from a call result, and the first 16 lanes of a 32-lane variable are a place to store.")]
def test_short_swizzle_to_wide(t : T?) {
    let s8 = small_from(type<short8>) $(k) => k * 11 - 30
    let s16 = small_from(type<short16>) $(k) => k * 7 - 20
    let u16 = small_from(type<ushort16>) $(k) => 65000 + k
    let s32 = small_from(type<short32>) $(k) => 1000 - k * 3
    var h8 = half8(0.0)
    for (k in range(8)) {
        h8[k] = float16(float(k) * 0.5 - 1.0)
    }
    no_failures(t, "16 lanes of 16 bits", short_swizzle_to_wide_failures(s8, s16, u16, h8, s32))
    if (jit_enabled()) {
        t |> success(is_jit_function(@@short_swizzle_to_wide_failures),
                     "short_swizzle_to_wide_failures is compiled")
    }
}

[test(description = "A wide vector of 8- or 16-bit lanes prints its lanes joined by commas through the string builder and sprint, in lane order, with the lane minimum and maximum written as numbers.")]
def test_wide_small_lane_print(t : T?) {
    var b32 = byte32(1)
    b32[0] = int8(-128)
    b32[31] = int8(127)
    let b32_text = "-128" + repeat(VEC_SEP + "1", 30) + VEC_SEP + "127"
    t |> equal("{b32}", b32_text)
    t |> equal(sprint(b32, print_flags.singleLine), "byte32 = {b32_text}")
    var ub64 = ubyte64(0u)
    ub64[63] = 255u8
    t |> equal("{ub64}", repeat("0" + VEC_SEP, 63) + "255")
    let s16 = short16(-32768)
    t |> equal("{s16}", "-32768" + repeat(VEC_SEP + "-32768", 15))
    t |> equal("{short32(7)}", "7" + repeat(VEC_SEP + "7", 31))
    t |> equal("{ushort16(65535u)}", "65535" + repeat(VEC_SEP + "65535", 15))
    t |> equal("{ushort32(2u)}", "2" + repeat(VEC_SEP + "2", 31))
    t |> equal("{byte64(-1)}", "-1" + repeat(VEC_SEP + "-1", 63))
    t |> equal("{ubyte32(9u)}", "9" + repeat(VEC_SEP + "9", 31))
    t |> equal("{half16(1.5)}", "1.5" + repeat(VEC_SEP + "1.5", 15))
    t |> equal("{half32(-0.25)}", "-0.25" + repeat(VEC_SEP + "-0.25", 31))
}

def private wide_small_constructor_failures(seed : int) : array<string> {
    var failed : array<string>
    fail_unless(failed, "byte32() is zeros", small_lanes_are(byte32()) $(_k) => 0)
    fail_unless(failed, "ushort32() is zeros", small_lanes_are(ushort32()) $(_k) => 0)
    fail_unless(failed, "half16() is zeros", half_lanes_are(half16()) $(_k) => 0.0)
    fail_unless(failed, "half32() is zeros", half_lanes_are(half32()) $(_k) => 0.0)
    fail_unless(failed, "byte32 from int truncates",
        small_lanes_are(byte32(seed + 297)) $(_k) => 44)
    fail_unless(failed, "byte64 from uint truncates",
        small_lanes_are(byte64(uint(seed) + 0xffffff7du)) $(_k) => -128)
    fail_unless(failed, "ubyte32 from int truncates",
        small_lanes_are(ubyte32(seed - 4)) $(_k) => 255)
    fail_unless(failed, "ubyte64 from uint truncates",
        small_lanes_are(ubyte64(uint(seed) + 0x1fdu)) $(_k) => 0)
    fail_unless(failed, "short16 from int truncates",
        small_lanes_are(short16(seed + 65533)) $(_k) => 0)
    fail_unless(failed, "short32 from uint truncates",
        small_lanes_are(short32(uint(seed) + 0x7ffcu)) $(_k) => 32767)
    fail_unless(failed, "ushort16 from int truncates",
        small_lanes_are(ushort16(-seed)) $(_k) => 65533)
    fail_unless(failed, "ushort32 from uint truncates",
        small_lanes_are(ushort32(uint(seed) + 0x1fffcu)) $(_k) => 65535)
    fail_unless(failed, "half16 from float", half_lanes_are(half16(float(seed) * 0.5)) $(_k) => 1.5)
    fail_unless(failed, "half32 from double",
        half_lanes_are(half32(double(seed) * 0.25lf)) $(_k) => 0.75)
    fail_unless(failed, "half16 from float rounds",
        half_lanes_are(half16(1.0 + float(seed) / 4096.0)) $(_k) => 1.0 + 1.0 / 1024.0)
    fail_unless(failed, "byte32 from int8", small_lanes_are(byte32(int8(-seed))) $(_k) => -3)
    fail_unless(failed, "byte64 from int8", small_lanes_are(byte64(int8(seed * 40))) $(_k) => 120)
    fail_unless(failed, "ubyte32 from uint8",
        small_lanes_are(ubyte32(uint8(seed * 80))) $(_k) => 240)
    fail_unless(failed, "ubyte64 from uint8", small_lanes_are(ubyte64(uint8(seed))) $(_k) => 3)
    fail_unless(failed, "short16 from int16",
        small_lanes_are(short16(int16(-seed * 10000))) $(_k) => -30000)
    fail_unless(failed, "short32 from int16", small_lanes_are(short32(int16(seed))) $(_k) => 3)
    fail_unless(failed, "ushort16 from uint16",
        small_lanes_are(ushort16(uint16(seed * 20000))) $(_k) => 60000)
    fail_unless(failed, "ushort32 from uint16", small_lanes_are(ushort32(uint16(seed))) $(_k) => 3)
    fail_unless(failed, "half16 from float16",
        half_lanes_are(half16(float16(float(seed) * 0.5))) $(_k) => 1.5)
    fail_unless(failed, "half32 from float16",
        half_lanes_are(half32(float16(-float(seed)))) $(_k) => -3.0)
    var b32 = byte32(seed)
    b32[31] = int8(-5)
    fail_unless(failed, "byte32 from itself", small_lanes_are(byte32(b32)) $(k) => k == 31 ? -5 : 3)
    let lo16 = byte16(1, -2, 3, -4, 5, -6, 7, -8, 9, -10, 11, -12, 13, -14, 15, -128)
    let hi16 = byte16(127, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, seed)
    let j32 = byte32(lo16, hi16)
    fail_unless(failed, "byte32 joins two byte16",
                small_lanes_are(j32) $(k) => int(k < 16 ? lo16[k] : hi16[k - 16]))
    let j64 = byte64(j32, b32)
    fail_unless(failed, "byte64 joins two byte32",
                small_lanes_are(j64) $(k) => int(k < 32 ? j32[k] : b32[k - 32]))
    let ulo = ubyte16(uint(seed))
    let uj32 = ubyte32(ulo, ubyte16(255u))
    fail_unless(failed, "ubyte32 joins two ubyte16", small_lanes_are(uj32) $(k) => k < 16 ? 3 : 255)
    fail_unless(failed, "ubyte64 joins two ubyte32",
                small_lanes_are(ubyte64(ubyte32(0u), uj32)) $(k) => k < 32 ? 0 : (k < 48 ? 3 : 255))
    let s8 = short8(-32768, 2, 3, 4, 5, 6, 7, 32767)
    let sj16 = short16(s8, short8(seed))
    fail_unless(failed, "short16 joins two short8",
        small_lanes_are(sj16) $(k) => k < 8 ? int(s8[k]) : 3)
    fail_unless(failed, "short32 joins two short16",
                small_lanes_are(short32(short16(-1), sj16)) $(k) => k < 16 ? -1 : int(sj16[k - 16]))
    let us8 = ushort8(uint(seed), 65535u, 1u, 2u, 3u, 4u, 5u, 6u)
    let usj16 = ushort16(ushort8(0u), us8)
    fail_unless(failed, "ushort16 joins two ushort8",
        small_lanes_are(usj16) $(k) => k < 8 ? 0 : int(us8[k - 8]))
    fail_unless(failed, "ushort32 joins two ushort16",
                small_lanes_are(ushort32(usj16, usj16)) $(k) => int(usj16[k % 16]))
    let h8 = half8(float4(1.0, 2.0, 3.0, 4.0), float4(5.0, 6.0, 7.0, float(seed)))
    let hj16 = half16(h8, half8(float4(-1.0), float4(-2.0)))
    fail_unless(failed, "half16 joins two half8",
                half_lanes_are(hj16) $(k) => k < 8 ? float(k + 1) - (k == 7 ? 5.0 : 0.0) :
                    (k < 12 ? -1.0 : -2.0))
    fail_unless(failed, "half32 joins two half16",
        half_lanes_are(half32(half16(0.5), hj16)) $(k) => k < 16 ? 0.5 : float(hj16[k - 16]))
    return <- failed
}

[test(description = "A wide vector of 8- or 16-bit lanes is built as zeros, from itself, from one int or uint truncated into every lane (a float or a double for the half lanes, rounded to fp16), from one value of its own lane type copied to every lane, and from two halves laid end to end in the order given; under the JIT the worker is compiled.")]
def test_wide_small_lane_constructors(t : T?) {
    let failed <- wide_small_constructor_failures(g_small_seed)
    t |> equal(length(failed), 0, "{failed}")
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@wide_small_constructor_failures),
            "wide_small_constructor_failures is compiled")
    }
}

def private small_int_failures(_t : type<auto(VT)>; seed : int) : array<string> {
    var failed : array<string>
    let bits = small_lane_bits(type<VT>)
    let signed_lane = small_lane_signed(type<VT>)
    let lo = signed_lane ? -(1 << (bits - 1)) : 0
    let hi = signed_lane ? (1 << (bits - 1)) - 1 : (1 << bits) - 1
    let n = typeinfo vector_dim(type<VT>)
    let av <- [for (k in range(n));
               k == 0 ? lo : (k == 1 ? hi : (k == 2 ? 0 :
                   wrap_small(int64((k * 37 + seed) * (k % 2 == 0 ? -1 : 1)),
                       bits, signed_lane)))]
    let bv <- [for (k in range(n));
               k == 0 ? 1 : (k == 1 ? 1 : (k == 2 ? wrap_small(-1l, bits, signed_lane) :
                   wrap_small(int64(k * 53 - 29 * seed), bits, signed_lane)))]
    let a = small_from(type<VT>) $(k) => av[k]
    let b = small_from(type<VT>) $(k) => bv[k]
    fail_unless(failed, "+",
        small_lanes_are(a + b) $(k) => wrap_small(int64(av[k]) + int64(bv[k]), bits, signed_lane))
    fail_unless(failed, "-",
        small_lanes_are(a - b) $(k) => wrap_small(int64(av[k]) - int64(bv[k]), bits, signed_lane))
    fail_unless(failed, "*",
        small_lanes_are(a * b) $(k) => wrap_small(int64(av[k]) * int64(bv[k]), bits, signed_lane))
    fail_unless(failed, "unary -",
        small_lanes_are(-a) $(k) => wrap_small(-int64(av[k]), bits, signed_lane))
    fail_unless(failed, "&",
        small_lanes_are(a & b) $(k) => wrap_small(int64(av[k] & bv[k]), bits, signed_lane))
    fail_unless(failed, "|",
        small_lanes_are(a | b) $(k) => wrap_small(int64(av[k] | bv[k]), bits, signed_lane))
    fail_unless(failed, "^",
        small_lanes_are(a ^ b) $(k) => wrap_small(int64(av[k] ^ bv[k]), bits, signed_lane))
    for (count in [0, 1, bits - 1, bits, bits + 3, seed]) {
        let s = count & (bits - 1)
        fail_unless(failed, "<< {count}",
            small_lanes_are(a << count) $(k) => wrap_small(int64(av[k]) << int64(s),
                bits, signed_lane))
        fail_unless(failed, ">> {count}", small_lanes_are(a >> count) $(k) => av[k] >> s)
        var c = a
        c <<= count
        fail_unless(failed, "<<= {count}",
            small_lanes_are(c) $(k) => wrap_small(int64(av[k]) << int64(s), bits, signed_lane))
        c = a
        c >>= count
        fail_unless(failed, ">>= {count}", small_lanes_are(c) $(k) => av[k] >> s)
    }
    var c = a
    c += b
    fail_unless(failed, "+=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k]) + int64(bv[k]), bits, signed_lane))
    c = a
    c -= b
    fail_unless(failed, "-=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k]) - int64(bv[k]), bits, signed_lane))
    c = a
    c *= b
    fail_unless(failed, "*=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k]) * int64(bv[k]), bits, signed_lane))
    c = a
    c &= b
    fail_unless(failed, "&=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k] & bv[k]), bits, signed_lane))
    c = a
    c |= b
    fail_unless(failed, "|=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k] | bv[k]), bits, signed_lane))
    c = a
    c ^= b
    fail_unless(failed, "^=",
        small_lanes_are(c) $(k) => wrap_small(int64(av[k] ^ bv[k]), bits, signed_lane))
    fail_unless(failed, "max + 1 wraps to min", small_lanes_are(VT(hi) + VT(1)) $(_k) => lo)
    fail_unless(failed, "min - 1 wraps to max", small_lanes_are(VT(lo) - VT(1)) $(_k) => hi)
    fail_unless(failed, "-min is min", small_lanes_are(-VT(lo)) $(_k) => lo)
    return <- failed
}

[test(description = "The eight integer wide vectors of 8- and 16-bit lanes add, subtract, multiply, negate, and, or and xor lane by lane and shift by a scalar count masked to the lane width (signed lanes shift right arithmetically, unsigned logically), each with its compound form; every lane wraps to its width, at the minimum and the maximum too.")]
def test_wide_small_lane_arithmetic(t : T?) {
    let seed = g_small_seed
    no_failures(t, "byte32", small_int_failures(type<byte32>, seed))
    no_failures(t, "byte64", small_int_failures(type<byte64>, seed))
    no_failures(t, "ubyte32", small_int_failures(type<ubyte32>, seed))
    no_failures(t, "ubyte64", small_int_failures(type<ubyte64>, seed))
    no_failures(t, "short16", small_int_failures(type<short16>, seed))
    no_failures(t, "short32", small_int_failures(type<short32>, seed))
    no_failures(t, "ushort16", small_int_failures(type<ushort16>, seed))
    no_failures(t, "ushort32", small_int_failures(type<ushort32>, seed))
}

def private sign_cast_failures(seed : int) : array<string> {
    var failed : array<string>
    let b32 = small_from(type<byte32>) $(k) => wrap_small(int64(k * 9 - 128 + seed), 8, true)
    fail_unless(failed, "ubyte32(byte32)",
        small_lanes_are(ubyte32(b32)) $(k) => wrap_small(int64(k * 9 - 128 + seed), 8, false))
    fail_unless(failed, "byte32(ubyte32)",
        small_lanes_are(byte32(ubyte32(b32))) $(k) => int(b32[k]))
    let ub64 = small_from(type<ubyte64>) $(k) => (k * 5 + seed) & 255
    fail_unless(failed, "byte64(ubyte64)",
        small_lanes_are(byte64(ub64)) $(k) => wrap_small(int64((k * 5 + seed) & 255), 8, true))
    fail_unless(failed, "ubyte64(byte64)",
        small_lanes_are(ubyte64(byte64(ub64))) $(k) => int(ub64[k]))
    let s16 = small_from(type<short16>) $(k) => wrap_small(int64(k * 4099 - 32768 + seed), 16, true)
    fail_unless(failed, "ushort16(short16)",
        small_lanes_are(ushort16(s16)) $(k) => wrap_small(int64(k * 4099 - 32768 + seed),
            16, false))
    fail_unless(failed, "short16(ushort16)",
        small_lanes_are(short16(ushort16(s16))) $(k) => int(s16[k]))
    let us32 = small_from(type<ushort32>) $(k) => (k * 2111 + seed) & 65535
    fail_unless(failed, "short32(ushort32)",
        small_lanes_are(short32(us32)) $(k) => wrap_small(int64((k * 2111 + seed) & 65535),
            16, true))
    fail_unless(failed, "ushort32(short32)",
        small_lanes_are(ushort32(short32(us32))) $(k) => int(us32[k]))
    return <- failed
}

[test(description = "The constructor of the other signedness at the same width keeps every lane's bits on the 32- and 64-lane byte and short vectors, and casting back gives the source; under the JIT the worker is compiled.")]
def test_wide_small_lane_sign_casts(t : T?) {
    let failed <- sign_cast_failures(g_small_seed)
    t |> equal(length(failed), 0, "{failed}")
    if (llvm_jit_drives()) {
        t |> success(is_jit_function(@@sign_cast_failures), "sign_cast_failures is compiled")
    }
}

[test(description = "A lane is read by index straight from a wide value that has no storage: a call result and an arithmetic result, 8-bit and 16-bit lanes included, with the index checked against the lane count.")]
def test_wide_lane_of_a_value(t : T?) {
    var a : vint16
    fill_i(a, 100)
    g_wide_pick = 7
    t |> equal(make_f8(3.0)[7], 10.0)
    t |> equal(make_i8(40)[g_wide_pick], 47)
    t |> equal((a + a)[15], 230)
    t |> equal((vuint8(9u) * vuint8(3u))[0], 27u)
    var failed = false
    try {
        g_wide_pick = 8
        g_wide_calls = make_i8(40)[g_wide_pick]
    } recover {
        failed = true
    }
    t |> success(failed, "index 8 of 8 lanes panics")
    g_wide_pick = 31
    t |> equal(int((byte32(g_wide_pick) + byte32(1))[g_wide_pick]), 32)
    t |> equal(int((short16(g_wide_pick) + short16(1))[g_wide_pick - 16]), 32)
    var small_failed = false
    try {
        g_wide_pick = 32
        g_wide_calls = int((byte32(g_wide_pick) + byte32(1))[g_wide_pick])
    } recover {
        small_failed = true
    }
    t |> success(small_failed, "index 32 of 32 byte lanes panics")
}

[test(description = "Two wide vectors are equal when every lane is equal, and not equal when one lane differs, as a value and as a condition.")]
def test_wide_equality(t : T?) {
    var a, b : vint16
    var fa, fb : vfloat8
    fill_i(a, 1)
    fill_i(b, 1)
    fill_f(fa, 1.0)
    fill_f(fb, 1.0)
    t |> equal(a == b, true)
    t |> equal(a != b, false)
    t |> equal(fa == fb, true)
    b[15] = 0
    fb[0] = -1.0
    t |> equal(a == b, false)
    t |> equal(a != b, true)
    t |> equal(fa != fb, true)
    t |> equal(make_f8(1.0) == fa, true)
    t |> equal(make_f8(2.0) != fa, true)
    let picked = a == b ? 1 : 2
    t |> equal(picked, 2)
}

[export]
def wide_result_by_name() : vint8 {
    g_wide_calls = 77
    return vint8(5)
}

[export]
def plain_argument_by_name(scale : float) : void {
    g_wide_calls = int(scale)
}

var g_plain_argument_name = "plain_argument_by_name"

var g_wide_function_name = "wide_result_by_name"

[export]
def wide_argument_by_name(scale : float; v : vfloat8) : void {
    g_wide_calls = int(scale + v[0])
}

var g_wide_argument_name = "wide_argument_by_name"

[test(description = "an invoke by name runs a function with a wide argument or result, and panics on a layout it does not match"), no_jit]
def test_wide_signature_by_name(t : T?) {
    g_wide_calls = -1
    var resultCalls = -1
    var argumentCalls = -1
    try {
        invoke(g_wide_function_name)
        resultCalls = g_wide_calls
    } recover {
        resultCalls = -2
    }
    try {
        invoke(g_wide_argument_name, 1.0, vfloat8(41.0))
        argumentCalls = g_wide_calls
    } recover {
        argumentCalls = -2
    }
    t |> equal(resultCalls, 77, "a wide result is dropped")
    t |> equal(argumentCalls, 42, "a wide argument")
    g_wide_calls = -1
    var refused = 0
    try {
        invoke(g_wide_argument_name, 1.0, float4(1.0))
    } recover {
        refused++
    }
    t |> equal(refused, 1, "a 4-lane value for an 8-lane argument")
    try {
        invoke(g_plain_argument_name, vfloat8(3.0))
    } recover {
        refused++
    }
    t |> equal(refused, 2, "a wide value for a float argument")
    try {
        invoke(g_wide_argument_name, 1.0)
    } recover {
        refused++
    }
    t |> equal(refused, 3, "a missing wide argument")
    try {
        invoke(g_wide_argument_name, 1.0, vfloat16(1.0))
    } recover {
        refused++
    }
    t |> equal(refused, 4, "16 lanes for an 8-lane argument")
    t |> equal(g_wide_calls, -1, "no refused call ran")
}

[never_inline]
def private witness_size(w : auto(TT)) : int {
    g_wide_calls++
    return typeinfo sizeof(w)
}

[never_inline]
def private default_result() : vint8 {
    g_wide_calls++
    return default<vint8>
}

[test(description = "type<> of a wide type passes as a by-value argument of a real call, and default<> of one is a zero value as a result, an argument and an operand.")]
def test_wide_witness_and_default(t : T?) {
    t |> equal(witness_size(type<vint8>), 32)
    t |> equal(witness_size(type<vint16>), 64)
    t |> success(default_result() == vint8(0), "default as a result")
    t |> equal(bump_copy(default<vint8>), 99)
    t |> success(vint8(5) + default<vint8> == vint8(5), "default as an operand")
}

[never_inline]
def private is_null_wide(p : vint8?) : bool => p == null

[test(description = "reinterpret reads the first lanes of a wide variable as a narrower vector and turns a wide value into another wide type of the same size, and a function that only handles a pointer to a wide vector runs.")]
def test_wide_reinterpret_and_pointer(t : T?) {
    var v : vfloat8
    fill_f(v, 1.0)
    let lo = unsafe(reinterpret<float4>(v))
    t |> equal(lo, float4(1.0, 2.0, 3.0, 4.0))
    let bits = unsafe(reinterpret<vuint8>(vfloat8(1.0) + vfloat8(1.0)))
    t |> equal(bits[0], 0x40000000u)
    t |> equal(bits[7], 0x40000000u)
    var lanes : vint8
    var none : vint8?
    t |> equal(is_null_wide(unsafe(addr(lanes))), false)
    t |> equal(is_null_wide(none), true)
}

typedef IntLanes8 = vint8

[test(description = "An alias of a wide type is a constructor for it, like the type's own name.")]
def test_wide_alias_constructor(t : T?) {
    let splat = IntLanes8(7)
    let lanes = IntLanes8(1, 2, 3, 4, 5, 6, 7, 8)
    t |> success(splat == vint8(7), "one scalar")
    t |> success(holds_i(lanes, 1), "one scalar per lane")
}

[test(description = "vfloat4, vint4 and vuint4 are other names for float4, int4 and uint4.")]
def test_wide_four_lane_aliases(t : T?) {
    let f : vfloat4 = vfloat4(1.0, 2.0, 3.0, 4.0)
    let i : vint4 = vint4(1, 2, 3, 4)
    let u : vuint4 = vuint4(1u, 2u, 3u, 4u)
    t |> equal(f, float4(1.0, 2.0, 3.0, 4.0))
    t |> equal(i, int4(1, 2, 3, 4))
    t |> equal(u, uint4(1u, 2u, 3u, 4u))
    t |> equal(f + f, float4(2.0, 4.0, 6.0, 8.0))
}

[test(description = "A swizzle of a wide vector picks lanes in any order, from a variable and from a value that has no storage, and a sequential swizzle of a variable is a place to store.")]
def test_wide_swizzle(t : T?) {
    var a : vfloat8
    var b : vint16
    fill_f(a, 3.0)
    fill_i(b, 100)
    t |> run("of a variable") @(t : T?) {
        t |> equal(a.x, 3.0)
        t |> equal(a.s7, 10.0)
        t |> equal(a.lo, float4(3.0, 4.0, 5.0, 6.0))
        t |> equal(a.hi, float4(7.0, 8.0, 9.0, 10.0))
        t |> equal(a.s76, float2(10.0, 9.0))
        t |> equal(a.s7531, float4(10.0, 8.0, 6.0, 4.0))
        t |> equal(b.sf, 115)
        t |> equal(b.sfe0, int3(115, 114, 100))
    }
    t |> run("of a value") @(t : T?) {
        t |> equal(make_f8(3.0).s7, 10.0)
        t |> equal(make_f8(3.0).hi, float4(7.0, 8.0, 9.0, 10.0))
        t |> equal((a + a).s70, float2(20.0, 6.0))
        t |> equal((b + b).sf, 230)
    }
    t |> run("stored into") @(t : T?) {
        var w = a
        w.s7 = 99.0
        w.lo = float4(1.0, 2.0, 3.0, 4.0)
        t |> equal(w[0], 1.0)
        t |> equal(w[3], 4.0)
        t |> equal(w[4], 7.0)
        t |> equal(w[7], 99.0)
    }
}

def private sum_ends_f8(v : vfloat8) : float => v[0] + v[7]

[test(description = "The .lo and .hi of a 16-lane wide vector are 8-lane wide vectors: read from a variable and from a value that has no storage, passed by value and by reference, and stored into on a variable without touching the other half.")]
def test_wide_half_swizzle(t : T?) {
    var a : vfloat16
    var b : vint16
    var u : vuint16
    fill_f(a, 3.0)
    fill_i(b, 100)
    fill_u(u, 7u)
    t |> run("of a variable") @(t : T?) {
        let lo : vfloat8 = a.lo
        let hi : vfloat8 = a.hi
        t |> success(holds_f(lo, 3.0))
        t |> success(holds_f(hi, 11.0))
        t |> success(holds_i(b.lo, 100))
        t |> success(holds_i(b.hi, 108))
        t |> success(holds_u(u.hi, 15u))
        t |> equal(a.s89abcdef == hi, true)
        t |> equal(a.hi.lo, float4(11.0, 12.0, 13.0, 14.0))
        t |> equal(sum_ends_f8(a.hi), 29.0)
        t |> equal("{b.hi}", "{lanes("108,109,110,111,112,113,114,115")}")
    }
    t |> run("of a value") @(t : T?) {
        let lo = (a + a).lo
        let hi = same_fast(b).hi
        t |> equal(lo == make_f8(3.0) + make_f8(3.0), true)
        t |> success(holds_i(hi, 108))
        t |> equal((u + u).hi[7], 44u)
        t |> equal((a + a).hi.s7, 36.0)
        t |> equal(sum_ends_f8((a + a).lo), 26.0)
    }
    t |> run("stored into") @(t : T?) {
        var w = a
        w.hi = make_f8(50.0)
        t |> success(holds_f(w.lo, 3.0))
        t |> success(holds_f(w.hi, 50.0))
        w.lo = w.hi
        t |> success(holds_f(w.lo, 50.0))
        fill_f(w.hi, 70.0)
        t |> equal(w[8], 70.0)
        t |> equal(w[15], 77.0)
        t |> equal(w[7], 57.0)
        w.lo = (a + a).hi
        t |> equal(w[0], 22.0)
        t |> equal(w[7], 36.0)
        t |> equal(w[8], 70.0)
    }
}

[test(description = "A whole wide vector prints as its lanes joined by commas through a string builder and sprint, comes back unchanged from debug, hashes equal only when every lane is equal, and survives a binary save and load, from a variable and from a value that has no storage.")]
def test_wide_as_any_value(t : T?) {
    var a : vint8
    fill_i(a, 1)
    let f = vfloat8(1.5)
    t |> run("string builder") @(t : T?) {
        t |> equal("{a}", "1{VEC_SEP}2{VEC_SEP}3{VEC_SEP}4{VEC_SEP}5{VEC_SEP}6{VEC_SEP}7{VEC_SEP}8")
        t |> equal("{f}", "{lanes("1.5,1.5,1.5,1.5,1.5,1.5,1.5,1.5")}")
        t |> equal("[{a + a}] {a[0]}", "[{lanes("2,4,6,8,10,12,14,16")}] 1")
        t |> equal("{a[7]} [{make_i8(10)}]", "8 [{lanes("10,11,12,13,14,15,16,17")}]")
    }
    t |> run("sprint") @(t : T?) {
        t |> equal(sprint(a, print_flags.singleLine), "vint8 = {lanes("1,2,3,4,5,6,7,8")}")
        t |> equal(sprint(a + a, print_flags.singleLine), "vint8 = {lanes("2,4,6,8,10,12,14,16")}")
    }
    t |> run("debug hands its argument on") @(t : T?) {
        let d = debug(make_i8(3))
        t |> success(holds_i(d, 3), "the value comes back")
    }
    t |> run("hash") @(t : T?) {
        var same, other : vint8
        fill_i(same, 1)
        fill_i(other, 2)
        t |> equal(hash(a), hash(same))
        t |> success(hash(a) != hash(other), "one lane apart")
        t |> success(hash(a + a) != hash(a), "of a value")
    }
    t |> run("binary save and load") @(t : T?) {
        var h = WideHolder(tag = 5, tail = 7)
        var copy : WideHolder
        fill_f(h.f8, 1.0)
        fill_i(h.i16, 10)
        binary_save(h) $(data) {
            binary_load(copy, data)
        }
        t |> equal(copy.tag, 5)
        t |> success(holds_f(copy.f8, 1.0), "f8")
        t |> success(holds_i(copy.i16, 10), "i16")
        t |> equal(copy.tail, 7)
    }
}

class WideLogWalker : DapiDataWalker {
    log : string
    def override Int(var value : int&) : void {
        log += "Int:{value}\n"
    }
    def override VFloat8(var value : vfloat8&) : void {
        log += "VFloat8:{value}\n"
    }
    def override VFloat16(var value : vfloat16&) : void {
        log += "VFloat16:{value}\n"
    }
    def override VInt8(var value : vint8&) : void {
        log += "VInt8:{value}\n"
        value[0] = -1
    }
    def override VInt16(var value : vint16&) : void {
        log += "VInt16:{value}\n"
    }
    def override VUInt8(var value : vuint8&) : void {
        log += "VUInt8:{value}\n"
    }
    def override VUInt16(var value : vuint16&) : void {
        log += "VUInt16:{value}\n"
    }
}

[test(description = "A das data walker gets each of the six wide types as its own leaf, by reference, alone and as a struct field between other fields.")]
def test_wide_data_walker(t : T?) {
    t |> run("the six leaves") @(t : T?) {
        var walker = new WideLogWalker()
        var f8 = vfloat8(1.0)
        var f16 = vfloat16(2.0)
        var i8 = vint8(3)
        var i16 = vint16(4)
        var u8 = vuint8(5u)
        var u16 = vuint16(6u)
        let floats = "VFloat8:{f8}\nVFloat16:{f16}\n"
        let ints = "VInt8:{i8}\nVInt16:{i16}\n"
        let expected = "{floats}{ints}VUInt8:{u8}\nVUInt16:{u16}\n"
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(f8), typeinfo rtti_typeinfo(f8))
                adapter |> walk_data(addr(f16), typeinfo rtti_typeinfo(f16))
                adapter |> walk_data(addr(i8), typeinfo rtti_typeinfo(i8))
                adapter |> walk_data(addr(i16), typeinfo rtti_typeinfo(i16))
                adapter |> walk_data(addr(u8), typeinfo rtti_typeinfo(u8))
                adapter |> walk_data(addr(u16), typeinfo rtti_typeinfo(u16))
            }
        }
        t |> equal(walker.log, expected)
        t |> equal(i8[0], -1)
        t |> equal(i8[7], 3)
        unsafe {
            delete walker
        }
    }
    t |> run("struct fields") @(t : T?) {
        var walker = new WideLogWalker()
        var h = WideHolder(tag = 5, tail = 7)
        fill_f(h.f8, 1.0)
        fill_i(h.i16, 10)
        let expected = "Int:5\nVFloat8:{h.f8}\nVInt16:{h.i16}\nInt:7\n"
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(h)), typeinfo rtti_typeinfo(h))
        }
        t |> equal(walker.log, expected)
        unsafe {
            delete walker
        }
    }
}

def private wide_sequence(n : int) : iterator<vint8> {
    return <- generator<vint8> {
        for (i in range(n)) {
            yield vint8(i)
        }
        return false
    }
}

[test(description = "A string writer writes a whole wide vector as its lanes joined by commas and the json printer writes it as an array of its lanes, and a for loop gets every wide value of a generator, an array and a fixed array.")]
def test_wide_writers_and_loops(t : T?) {
    let a = vint8(1, 2, 3, 4, 5, 6, 7, 8)
    t |> run("string writer") @(t : T?) {
        let text = build_string() $(var writer) {
            writer |> write(a)
            writer |> write("|")
            writer |> write(a + a)
        }
        t |> equal(text, "{lanes("1,2,3,4,5,6,7,8")}|{lanes("2,4,6,8,10,12,14,16")}")
    }
    t |> run("json") @(t : T?) {
        t |> equal(sprint_json(a, false), "[1,2,3,4,5,6,7,8]")
        t |> equal(sprint_json(vfloat8(1.5), false), "[1.5,1.5,1.5,1.5,1.5,1.5,1.5,1.5]")
        t |> equal(sprint_json(a + a, false), "[2,4,6,8,10,12,14,16]")
    }
    t |> run("generator") @(t : T?) {
        var total = 0
        for (v in wide_sequence(4)) {
            total += v[0] + v[7]
        }
        t |> equal(total, 12)
    }
    t |> run("array and fixed array") @(t : T?) {
        var values : array<vint8> <- [vint8(1), vint8(2)]
        var sum = vint8(0)
        for (v in values) {
            sum = sum + v
        }
        t |> success(sum == vint8(3), "array")
        var fixed : vint8[3]
        for (v, i in fixed, range(3)) {
            v = vint8(i + 10)
        }
        t |> equal(fixed[0][0], 10)
        t |> equal(fixed[2][7], 12)
    }
}

[never_inline]
def private invoke_no_arguments(blk : block<() : vint8>) : vint8 => invoke(blk)

[never_inline]
def private holder_from(v : vfloat8) : WideHolder => WideHolder(tag = 5, f8 = v, tail = 7)

[never_inline]
def private call_holder_function(fn : function<(v : vfloat8) : WideHolder>;
                                 v : vfloat8) : WideHolder => invoke(fn, v)

[never_inline]
def private after_wide(v : vfloat8; var total : int&; p : int?; w : vint16;
                       var last : float&) : int {
    total += int(v[7]) + w[15]
    last = v[0]
    return *p
}

[test(description = "A block with no arguments returns a wide vector; a function pointer returns a struct beside a wide argument; a pointer to a fast call of another module returns a wide vector; a null function pointer and a null lambda panic; a reference and a pointer argument after a wide one arrive from their own slots; a repeated wide subexpression gives the same lanes each time.")]
def test_wide_invoke_corners(t : T?) {
    var v : vint8
    var f8 : vfloat8
    var i16 : vint16
    fill_i(v, 10)
    fill_f(f8, 10.0)
    fill_i(i16, 20)
    t |> run("block with no arguments") @(t : T?) {
        g_wide_pick = 6
        let r = invoke_no_arguments() $() : vint8 {
            return vint8(g_wide_pick)
        }
        t |> success(r == vint8(6), "the result comes back")
    }
    t |> run("function pointer with a struct result") @(t : T?) {
        let h = call_holder_function(@@holder_from, f8)
        t |> equal(h.tag, 5)
        t |> success(holds_f(h.f8, 10.0), "the wide field")
        t |> equal(h.tail, 7)
    }
    t |> run("pointer to a fast call") @(t : T?) {
        let r = call_function(@@fast_bump, v, 5)
        t |> equal(r[0], 15)
        t |> equal(r[7], 22)
    }
    t |> run("null targets") @(t : T?) {
        let nullFunction : function<(v : vint8; n : int) : vint8>
        let nullLambda : lambda<(v : vint8; n : int) : vint8>
        var functionRefused = false
        try {
            let r = call_function(nullFunction, v, 1)
            g_wide_calls = r[0]
        } recover {
            functionRefused = true
        }
        var lambdaRefused = false
        try {
            let r = call_lambda(nullLambda, v, 1)
            g_wide_calls = r[0]
        } recover {
            lambdaRefused = true
        }
        t |> success(functionRefused, "null function pointer")
        t |> success(lambdaRefused, "null lambda")
    }
    t |> run("reference and pointer arguments after a wide one") @(t : T?) {
        var total = 1
        var number = 42
        var last = 0.0
        t |> equal(after_wide(f8, total, unsafe(addr(number)), i16, last), 42)
        t |> equal(total, 1 + 17 + 35)
        t |> equal(last, 10.0)
    }
    t |> run("repeated subexpression") @(t : T?) {
        var w : vint8
        fill_i(w, 1)
        t |> equal((v + w)[0] + (v + w)[7], 11 + 25)
        t |> success((v + w) * (v + w) == (v + w) * (v + w), "both sides agree")
    }
}

struct WideAll {
    f8 : vfloat8
    f16 : vfloat16
    i8 : vint8
    i16 : vint16
    u8 : vuint8
    u16 : vuint16
}

def private make_wide_all(seed : int) : WideAll {
    return WideAll(f8 = vfloat8(float(seed)), f16 = vfloat16(float(seed)), i8 = vint8(seed),
                   i16 = vint16(seed), u8 = vuint8(uint(seed)), u16 = vuint16(uint(seed)))
}

[test(description = "Each of the six wide types has its own row in every walker: a change in a field of any one of them changes a struct's hash, a binary save and load brings all six back, each prints its lanes through the string builder and the json printer, and each scans back from json.")]
def test_wide_walker_rows(t : T?) {
    let base = make_wide_all(3)
    t |> run("hash") @(t : T?) {
        var other = make_wide_all(3)
        t |> equal(hash(base), hash(other))
        other.f8 = vfloat8(4.0)
        t |> success(hash(base) != hash(other), "vfloat8")
        other = make_wide_all(3)
        other.f16 = vfloat16(4.0)
        t |> success(hash(base) != hash(other), "vfloat16")
        other = make_wide_all(3)
        other.i8 = vint8(4)
        t |> success(hash(base) != hash(other), "vint8")
        other = make_wide_all(3)
        other.i16 = vint16(4)
        t |> success(hash(base) != hash(other), "vint16")
        other = make_wide_all(3)
        other.u8 = vuint8(4u)
        t |> success(hash(base) != hash(other), "vuint8")
        other = make_wide_all(3)
        other.u16 = vuint16(4u)
        t |> success(hash(base) != hash(other), "vuint16")
    }
    t |> run("binary save and load") @(t : T?) {
        var copy : WideAll
        binary_save(base) $(data) {
            binary_load(copy, data)
        }
        t |> success(copy.f8 == base.f8 && copy.f16 == base.f16, "float lanes")
        t |> success(copy.i8 == base.i8 && copy.i16 == base.i16, "int lanes")
        t |> success(copy.u8 == base.u8 && copy.u16 == base.u16, "uint lanes")
    }
    t |> run("string builder") @(t : T?) {
        let halves = "{lanes("0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5")}"
        let twos = "{lanes("-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2")}"
        t |> equal("{vfloat16(0.5)}", halves)
        t |> equal("{vint16(-2)}", twos)
        t |> equal("{vuint8(7u)}", "{lanes("7,7,7,7,7,7,7,7")}")
        t |> equal("{vuint16(9u)}", "{lanes("9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9")}")
    }
    t |> run("json print and scan") @(t : T?) {
        let halves = "0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5,0.5"
        let twos = "-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2,-2"
        t |> equal(sprint_json(vfloat16(0.5), false), "[{halves}]")
        t |> equal(sprint_json(vint16(-2), false), "[{twos}]")
        t |> equal(sprint_json(vuint8(7u), false), "[7,7,7,7,7,7,7,7]")
        t |> equal(sprint_json(vuint16(9u), false), "[9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9]")
        var f8 : vfloat8
        var f16 : vfloat16
        var i8 : vint8
        var i16 : vint16
        var u8 : vuint8
        var u16 : vuint16
        t |> equal(sscan_json(sprint_json(base.f8, false), f8), true)
        t |> equal(sscan_json(sprint_json(base.f16, false), f16), true)
        t |> equal(sscan_json(sprint_json(base.i8, false), i8), true)
        t |> equal(sscan_json(sprint_json(base.i16, false), i16), true)
        t |> equal(sscan_json(sprint_json(base.u8, false), u8), true)
        t |> equal(sscan_json(sprint_json(base.u16, false), u16), true)
        t |> success(f8 == base.f8 && f16 == base.f16, "float lanes")
        t |> success(i8 == base.i8 && i16 == base.i16, "int lanes")
        t |> success(u8 == base.u8 && u16 == base.u16, "uint lanes")
    }
}

[export, pinvoke]
def agent_wide_result(var hit : int?) : vint8 {
    *hit = 77
    return vint8(1)
}

[export, pinvoke]
def agent_wide_arguments(v : vfloat8; scale : float; w : vint16; var res : float?) : void {
    *res = v[7] * scale + float(w[15])
}

def setup_wide_agent(_ctx : Context) {
    install_new_debug_agent(new DapiDebugAgent(), "wide_vectors_test")
}

[test(description = "invoke_in_context passes wide arguments, calls a function with a wide result, and panics on another width")]
def test_wide_pinvoke(t : T?) {
    fork_debug_agent_context(@@setup_wide_agent)
    var hit = 0
    var res = 0.
    var panicked = false
    try {
        unsafe {
            invoke_in_context(get_debug_agent_context("wide_vectors_test"), "agent_wide_result",
                addr(hit))
            invoke_in_context(get_debug_agent_context("wide_vectors_test"), "agent_wide_arguments",
                vfloat8(2.), 10., vint16(5), addr(res))
        }
    } recover {
        panicked = true
    }
    t |> success(!panicked, "the matching calls run")
    t |> equal(hit, 77, "a wide result is dropped")
    t |> equal(res, 25., "wide arguments")
    var refused = 0
    res = -1.
    try {
        unsafe {
            invoke_in_context(get_debug_agent_context("wide_vectors_test"), "agent_wide_arguments",
                float4(2.), 10., vint16(5), addr(res))
        }
    } recover {
        refused++
    }
    try {
        unsafe {
            invoke_in_context(get_debug_agent_context("wide_vectors_test"), "agent_wide_arguments",
                vfloat8(2.), 10., vint8(5), addr(res))
        }
    } recover {
        refused++
    }
    t |> equal(refused, 2, "another width is refused")
    t |> equal(res, -1., "no refused call ran")
}

struct TierResults {
    fast : vfloat8
    mixed : vint16
    scalar : float
}

[never_inline]
def private tier_fast_compiled(a, b : vfloat8) : vfloat8 => a * b + a

[never_inline, no_jit, no_aot]
def private tier_fast_interp(a, b : vfloat8) : vfloat8 => a * b + a

[never_inline]
def private tier_mixed_compiled(tag : int; v : vfloat8; scale : float; w : vint16; s : string;
                                u : vuint8; tail : int) : vint16 {
    var r = w
    for (i in range(16)) {
        r[i] = r[i] + tag + tail + int(v[i & 7] * scale) + int(u[i & 7]) + length(s)
    }
    return r
}

[never_inline, no_jit, no_aot]
def private tier_mixed_interp(tag : int; v : vfloat8; scale : float; w : vint16; s : string;
                              u : vuint8; tail : int) : vint16 {
    var r = w
    for (i in range(16)) {
        r[i] = r[i] + tag + tail + int(v[i & 7] * scale) + int(u[i & 7]) + length(s)
    }
    return r
}

[never_inline]
def private tier_scalar_compiled(a : vfloat8; n : int; b : vfloat16) : float => a[n] + b[15 - n]

[never_inline, no_jit, no_aot]
def private tier_scalar_interp(a : vfloat8; n : int; b : vfloat16) : float => a[n] + b[15 - n]

//! no `@@` names a tier_direct function: a function whose address
//! is taken is not a fast call
[never_inline]
def private tier_direct_compiled(a, b : vfloat8) : vfloat8 => a * b + a

[never_inline, no_jit, no_aot]
def private tier_direct_interp(a, b : vfloat8) : vfloat8 => a * b + a

[never_inline, no_jit, no_aot]
def private tier_splat_interp(n : int) : vint8 => vint8(n)

[never_inline]
def private tier_splat_twice_compiled(n : int) : vint8 =>
    tier_splat_interp(n) + tier_splat_interp(n + 1)

[never_inline]
def private tier_direct_calls_interp_compiled(a, b : vfloat8) : vfloat8 {
    let once = tier_direct_interp(a, b)
    let twice = tier_direct_interp(once, b)
    return once + twice
}

[never_inline, no_jit, no_aot]
def private tier_direct_calls_compiled_interp(a, b : vfloat8) : vfloat8 {
    let once = tier_direct_compiled(a, b)
    let twice = tier_direct_compiled(once, b)
    return once + twice
}

def private check_tier_direct(t : T?; r : vfloat8) {
    for (i in range(8)) {
        let a = 1.0 + float(i)
        let b = 0.5 + float(i)
        let once = a * b + a
        t |> equal(r[i], once + (once * b + once))
    }
}

[never_inline]
def private tier_calls_interp_compiled(a, b : vfloat8; w : vint16; u : vuint8;
                                       f16 : vfloat16) : TierResults =>
    TierResults(fast = tier_fast_interp(a, b),
                mixed = tier_mixed_interp(3, a, 2.0, w, "four", u, 7),
                scalar = tier_scalar_interp(a, 2, f16))

[never_inline, no_jit, no_aot]
def private tier_calls_compiled_interp(a, b : vfloat8; w : vint16; u : vuint8;
                                       f16 : vfloat16) : TierResults =>
    TierResults(fast = tier_fast_compiled(a, b),
                mixed = tier_mixed_compiled(3, a, 2.0, w, "four", u, 7),
                scalar = tier_scalar_compiled(a, 2, f16))

def private check_tier_results(t : T?; r : TierResults) {
    for (i in range(8)) {
        let a = 1.0 + float(i)
        t |> equal(r.fast[i], a * (0.5 + float(i)) + a)
    }
    for (i in range(16)) {
        let k = i & 7
        t |> equal(r.mixed[i], 100 + i + 3 + 7 + int((1.0 + float(k)) * 2.0) + 5 + k + 4)
    }
    t |> equal(r.scalar, 3.0 + 23.0)
}

[test(description = "A call that crosses between compiled (JIT or AOT) and interpreted code carries wide vectors by value among other arguments and brings a wide result back, in both directions, through a fast call and a framed call.")]
def test_wide_calls_across_tiers(t : T?) {
    var a, b : vfloat8
    var w : vint16
    var u : vuint8
    var f16 : vfloat16
    fill_f(a, 1.0)
    fill_f(b, 0.5)
    fill_i(w, 100)
    fill_u(u, 5u)
    fill_f(f16, 10.0)
    if (jit_enabled()) {
        t |> success(is_jit_function(@@tier_fast_compiled), "tier_fast_compiled is compiled")
        t |> success(is_jit_function(@@tier_mixed_compiled), "tier_mixed_compiled is compiled")
        t |> success(is_jit_function(@@tier_scalar_compiled), "tier_scalar_compiled is compiled")
        t |> success(is_jit_function(@@tier_calls_interp_compiled),
            "tier_calls_interp_compiled is compiled")
        t |> success(!is_jit_function(@@tier_fast_interp), "tier_fast_interp is not")
        t |> success(!is_jit_function(@@tier_mixed_interp), "tier_mixed_interp is not")
        t |> success(!is_jit_function(@@tier_scalar_interp), "tier_scalar_interp is not")
        t |> success(!is_jit_function(@@tier_calls_compiled_interp),
            "tier_calls_compiled_interp is not")
    }
    t |> run("compiled code calls interpreted code") @(t : T?) {
        check_tier_results(t, tier_calls_interp_compiled(a, b, w, u, f16))
    }
    t |> run("interpreted code calls compiled code") @(t : T?) {
        check_tier_results(t, tier_calls_compiled_interp(a, b, w, u, f16))
    }
    t |> run("compiled code keeps the results of interpreted fast calls in locals") @(t : T?) {
        check_tier_direct(t, tier_direct_calls_interp_compiled(a, b))
    }
    t |> run("interpreted code keeps the results of compiled fast calls in locals") @(t : T?) {
        check_tier_direct(t, tier_direct_calls_compiled_interp(a, b))
    }
    t |> run("compiled code fast-calls interpreted code with only a wide result") @(t : T?) {
        t |> success(tier_splat_twice_compiled(3) == vint8(7), "both results arrive")
    }
}

typedef TierBinary = function<(a, b : vfloat8) : vfloat8>

[never_inline]
def private tier_invoke_function_compiled(fn : TierBinary; a, b : vfloat8) : vfloat8 =>
    invoke(fn, a, b)

[never_inline, no_jit, no_aot]
def private tier_invoke_function_interp(fn : TierBinary; a, b : vfloat8) : vfloat8 =>
    invoke(fn, a, b)

[never_inline]
def private tier_invoke_lambda_compiled(lam : lambda<(a : vint8; n : int) : vint8>;
                                        a : vint8) : vint8 =>
    invoke(lam, a, 3)

[never_inline, no_jit, no_aot]
def private tier_invoke_lambda_interp(lam : lambda<(a : vint8; n : int) : vint8>;
                                      a : vint8) : vint8 =>
    invoke(lam, a, 3)

[never_inline]
def private tier_move_compiled(var v : vint8&) : vint8 => <- v

[never_inline, no_jit, no_aot]
def private tier_move_interp(var v : vint8&) : vint8 => <- v

[test(description = "A function pointer and a lambda invoked from compiled (JIT or AOT) and from interpreted code take and return wide vectors whichever side compiled the callee, and a move return of a wide variable crosses the same way.")]
def test_wide_invokes_across_tiers(t : T?) {
    var a, b, expected : vfloat8
    fill_f(a, 1.0)
    fill_f(b, 0.5)
    for (i in range(8)) {
        expected[i] = a[i] * b[i] + a[i]
    }
    t |> run("function pointer") @(t : T?) {
        let compiledToCompiled = tier_invoke_function_compiled(@@tier_fast_compiled, a, b)
        let compiledToInterp = tier_invoke_function_compiled(@@tier_fast_interp, a, b)
        let interpToCompiled = tier_invoke_function_interp(@@tier_fast_compiled, a, b)
        let interpToInterp = tier_invoke_function_interp(@@tier_fast_interp, a, b)
        t |> success(compiledToCompiled == expected, "compiled invokes compiled")
        t |> success(compiledToInterp == expected, "compiled invokes interpreted")
        t |> success(interpToCompiled == expected, "interpreted invokes compiled")
        t |> success(interpToInterp == expected, "interpreted invokes interpreted")
    }
    t |> run("lambda") @(t : T?) {
        let k = 4
        let lam <- @(v : vint8; n : int) : vint8 => v * vint8(n) + vint8(k)
        var v : vint8
        fill_i(v, 1)
        let fromCompiled = tier_invoke_lambda_compiled(lam, v) - v - v
        let fromInterp = tier_invoke_lambda_interp(lam, v) - v - v
        t |> success(holds_i(fromCompiled, 5), "invoked from compiled code")
        t |> success(holds_i(fromInterp, 5), "invoked from interpreted code")
    }
    t |> run("move return") @(t : T?) {
        var m1, m2 : vint8
        fill_i(m1, 1)
        fill_i(m2, 1)
        let fromCompiled = tier_move_compiled(m1)
        let fromInterp = tier_move_interp(m2)
        t |> success(holds_i(fromCompiled, 1) && m1 == vint8(0), "from compiled code")
        t |> success(holds_i(fromInterp, 1) && m2 == vint8(0), "from interpreted code")
    }
}

[never_inline]
def private tier_takes_block_compiled(a : vfloat8;
                                      blk : block<(x : vfloat8; n : int) : vfloat8>) : vfloat8 =>
    invoke(blk, a, 2) + a

[never_inline, no_jit, no_aot]
def private tier_takes_block_interp(a : vfloat8;
                                    blk : block<(x : vfloat8; n : int) : vfloat8>) : vfloat8 =>
    invoke(blk, a, 2) + a

[never_inline]
def private tier_block_to_interp_compiled(a : vfloat8; k : float) : vfloat8 {
    return tier_takes_block_interp(a) $(x : vfloat8; n : int) : vfloat8 {
        return x * vfloat8(float(n)) + vfloat8(k)
    }
}

[never_inline, no_jit, no_aot]
def private tier_block_to_compiled_interp(a : vfloat8; k : float) : vfloat8 {
    return tier_takes_block_compiled(a) $(x : vfloat8; n : int) : vfloat8 {
        return x * vfloat8(float(n)) + vfloat8(k)
    }
}

[never_inline]
def private tier_block_to_compiled_compiled(a : vfloat8; k : float) : vfloat8 {
    return tier_takes_block_compiled(a) $(x : vfloat8; n : int) : vfloat8 {
        return x * vfloat8(float(n)) + vfloat8(k)
    }
}

typedef TierScalarBlock = block<(x : vfloat8; n : int) : float>
typedef TierVoidBlock = block<(x : vfloat8; n : int) : void>
typedef TierTwoWideBlock = block<(x : vfloat8; y : vint16; n : int) : vfloat8>

[never_inline]
def private tier_scalar_block_compiled(a : vfloat8; blk : TierScalarBlock) : float =>
    invoke(blk, a, 2)

[never_inline, no_jit, no_aot]
def private tier_scalar_block_interp(a : vfloat8; blk : TierScalarBlock) : float =>
    invoke(blk, a, 2)

[never_inline]
def private tier_void_block_compiled(a : vfloat8; blk : TierVoidBlock) {
    invoke(blk, a, 2)
}

[never_inline, no_jit, no_aot]
def private tier_void_block_interp(a : vfloat8; blk : TierVoidBlock) {
    invoke(blk, a, 2)
}

[never_inline, no_jit, no_aot]
def private tier_scalar_block_to_compiled_interp(a : vfloat8) : float {
    return tier_scalar_block_compiled(a) $(x : vfloat8; n : int) : float {
        return x[7] * float(n)
    }
}

[never_inline]
def private tier_scalar_block_to_interp_compiled(a : vfloat8) : float {
    return tier_scalar_block_interp(a) $(x : vfloat8; n : int) : float {
        return x[7] * float(n)
    }
}

[never_inline, no_jit, no_aot]
def private tier_void_block_to_compiled_interp(a : vfloat8) : float {
    var seen = 0.0
    tier_void_block_compiled(a) $(x : vfloat8; n : int) {
        seen = x[7] * float(n)
    }
    return seen
}

[never_inline]
def private tier_void_block_to_interp_compiled(a : vfloat8) : float {
    var seen = 0.0
    tier_void_block_interp(a) $(x : vfloat8; n : int) {
        seen = x[7] * float(n)
    }
    return seen
}

[never_inline, no_jit, no_aot]
def private tier_two_wide_block_interp(a : vfloat8; w : vint16; blk : TierTwoWideBlock) : vfloat8 =>
    invoke(blk, a, w, 3)

[never_inline]
def private tier_two_wide_block_compiled(a : vfloat8; w : vint16) : vfloat8 {
    return tier_two_wide_block_interp(a, w) $(x : vfloat8; y : vint16; n : int) : vfloat8 {
        return x + vfloat8(float(y[15] + n))
    }
}

[never_inline, no_jit, no_aot]
def private tier_sum_sequence_interp(n : int) : vint8 {
    var acc = vint8(0)
    for (v in wide_sequence(n)) {
        acc = acc + v
    }
    return acc
}

[test(description = "A block with wide arguments is invoked across compiled (JIT or AOT) and interpreted code in both directions, with a wide result, a scalar result and no result, and interpreted code reads the wide values a compiled generator yields.")]
def test_wide_blocks_across_tiers(t : T?) {
    var a : vfloat8
    fill_f(a, 1.0)
    let compiledToInterp = tier_block_to_interp_compiled(a, 10.0) - a - a
    let interpToCompiled = tier_block_to_compiled_interp(a, 10.0) - a - a
    let compiledToCompiled = tier_block_to_compiled_compiled(a, 10.0) - a - a
    t |> success(holds_f(compiledToInterp, 11.0), "a compiled block invoked by interpreted code")
    t |> success(holds_f(interpToCompiled, 11.0), "an interpreted block invoked by compiled code")
    t |> success(holds_f(compiledToCompiled, 11.0), "a compiled block invoked by compiled code")
    t |> success(tier_sum_sequence_interp(5) == vint8(10),
                 "a compiled generator read by interpreted code")
    t |> equal(tier_scalar_block_to_compiled_interp(a), 16.0)
    t |> equal(tier_scalar_block_to_interp_compiled(a), 16.0)
    t |> equal(tier_void_block_to_compiled_interp(a), 16.0)
    t |> equal(tier_void_block_to_interp_compiled(a), 16.0)
    var w : vint16
    fill_i(w, 100)
    let two = tier_two_wide_block_compiled(a, w)
    for (i in range(8)) {
        t |> equal(two[i], float(i) + 119.0)
    }
}

[test(description = "Under the JIT the wide-vector workers this test names - fast and framed arguments, results, returns, invokes, defaults and blocks - are compiled, not left to the interpreter.")]
def test_wide_workers_are_compiled(t : T?) {
    if (!jit_enabled()) {
        t |> skip("the JIT is off")
        return
    }
    t |> success(is_jit_function(@@mixed_framed), "mixed_framed is compiled")
    t |> success(is_jit_function(@@mixed_fast), "mixed_fast is compiled")
    t |> success(is_jit_function(@@make_f8), "make_f8 is compiled")
    t |> success(is_jit_function(@@pick_fast), "pick_fast is compiled")
    t |> success(is_jit_function(@@same_fast), "same_fast is compiled")
    t |> success(is_jit_function(@@take_all), "take_all is compiled")
    t |> success(is_jit_function(@@with_finally), "with_finally is compiled")
    t |> success(is_jit_function(@@count_down), "count_down is compiled")
    t |> success(is_jit_function(@@apply_block), "apply_block is compiled")
    t |> success(is_jit_function(@@call_function), "call_function is compiled")
    t |> success(is_jit_function(@@call_lambda), "call_lambda is compiled")
    t |> success(is_jit_function(@@wrap_holder), "wrap_holder is compiled")
    t |> success(is_jit_function(@@default_result), "default_result is compiled")
    t |> success(is_jit_function(@@tier_takes_block_compiled),
        "tier_takes_block_compiled is compiled")
    t |> success(is_jit_function(@@tier_block_to_interp_compiled),
                 "tier_block_to_interp_compiled is compiled")
    t |> success(is_jit_function(@@extern_scale), "extern_scale is compiled")
    t |> success(is_jit_function(@@extern_sum), "extern_sum is compiled")
    t |> success(is_jit_function(@@extern_mix), "extern_mix is compiled")
    t |> success(is_jit_function(@@extern_store), "extern_store is compiled")
    t |> success(is_jit_function(@@extern_nested), "extern_nested is compiled")
    t |> success(is_jit_function(@@wide_join_failures), "wide_join_failures is compiled")
    t |> success(is_jit_function(@@wide_scalar_constructor_failures),
                 "wide_scalar_constructor_failures is compiled")
    t |> success(is_jit_function(@@wide_small_lane_failures),
                 "wide_small_lane_failures is compiled")
    t |> success(is_jit_function(
        @@ < (seed : vfloat8) : array<string> > wide_float_math_failures),
        "wide_float_math_failures of vfloat8 is compiled")
    t |> success(is_jit_function(
        @@ < (seed : vfloat16) : array<string> > wide_float_math_failures),
        "wide_float_math_failures of vfloat16 is compiled")
    t |> success(is_jit_function(
        @@ < (seed : vfloat8) : array<string> > wide_float_reduction_failures),
        "wide_float_reduction_failures of vfloat8 is compiled")
    t |> success(is_jit_function(
        @@ < (seed : vfloat16) : array<string> > wide_float_reduction_failures),
        "wide_float_reduction_failures of vfloat16 is compiled")
    t |> success(is_jit_function(
        @@ < (a, b : vint8; c, d : int) : array<string> > wide_integer_math_failures),
        "wide_integer_math_failures of vint8 is compiled")
    t |> success(is_jit_function(
        @@ < (a, b : vint16; c, d : int) : array<string> > wide_integer_math_failures),
        "wide_integer_math_failures of vint16 is compiled")
    t |> success(is_jit_function(
        @@ < (a, b : vuint8; c, d : uint) : array<string> > wide_integer_math_failures),
        "wide_integer_math_failures of vuint8 is compiled")
    t |> success(is_jit_function(
        @@ < (a, b : vuint16; c, d : uint) : array<string> > wide_integer_math_failures),
        "wide_integer_math_failures of vuint16 is compiled")
    t |> success(is_jit_function(
        @@ < (f : vfloat8; i : vint8; u : vuint8) : array<string> > wide_conversion_failures),
        "wide_conversion_failures of vfloat8 is compiled")
    t |> success(is_jit_function(
        @@ < (f : vfloat16; i : vint16; u : vuint16) : array<string> > wide_conversion_failures),
        "wide_conversion_failures of vfloat16 is compiled")
}

def private lanes_near(got : auto; tolerance : float; want : block<(k : int) : float>) : bool {
    for (k in range(typeinfo sizeof(got) / 4)) {
        let w = invoke(want, k)
        return false if (!(abs(got[k] - w) <= tolerance * max(1.0, abs(w))))
    }
    return true
}

def private lanes_are(got : auto; want : block<(k : int) : int64>) : bool {
    for (k in range(typeinfo sizeof(got) / 4)) {
        return false if (int64(got[k]) != invoke(want, k))
    }
    return true
}

def private fail_unless(var failed : array<string>; name : string; ok : bool) {
    if (!ok) {
        failed |> push(name)
    }
}

let WIDE_MATH_TOLERANCE = 0.002
let WIDE_ESTIMATE_TOLERANCE = 0.05

[never_inline]
def private wide_float_math_failures(seed : auto(WT)) : array<string> {
    var failed : array<string>
    var pos, unit, span : WT
    for (k in range(typeinfo sizeof(seed) / 4)) {
        pos[k] = seed[k] + 0.3 + float(k) * 0.45
        unit[k] = seed[k] - 0.9 + float(k) * 0.11
        span[k] = seed[k] - 3.3 + float(k) * 0.83
    }
    let lo = unit - WT(1.0)
    let hi = unit + WT(1.0)
    let tol = WIDE_MATH_TOLERANCE
    let est = WIDE_ESTIMATE_TOLERANCE
    fail_unless(failed, "sin", lanes_near(sin(span), tol, $(k) => sin(span[k])))
    fail_unless(failed, "cos", lanes_near(cos(span), tol, $(k) => cos(span[k])))
    fail_unless(failed, "tan", lanes_near(tan(unit), tol, $(k) => tan(unit[k])))
    fail_unless(failed, "exp", lanes_near(exp(span), tol, $(k) => exp(span[k])))
    fail_unless(failed, "log", lanes_near(log(pos), tol, $(k) => log(pos[k])))
    fail_unless(failed, "exp2", lanes_near(exp2(span), tol, $(k) => exp2(span[k])))
    fail_unless(failed, "log2", lanes_near(log2(pos), tol, $(k) => log2(pos[k])))
    fail_unless(failed, "rcp", lanes_near(rcp(pos), tol, $(k) => rcp(pos[k])))
    fail_unless(failed, "rcp_est", lanes_near(rcp_est(pos), est, $(k) => rcp(pos[k])))
    fail_unless(failed, "pow", lanes_near(pow(pos, unit), tol, $(k) => pow(pos[k], unit[k])))
    fail_unless(failed, "pow_est",
        lanes_near(pow_est(pos, unit), est, $(k) => pow(pos[k], unit[k])))
    fail_unless(failed, "lerp",
        lanes_near(lerp(span, pos, unit), tol, $(k) => lerp(span[k], pos[k], unit[k])))
    fail_unless(failed, "lerp scalar",
        lanes_near(lerp(span, pos, 0.25), tol, $(k) => lerp(span[k], pos[k], 0.25)))
    fail_unless(failed, "floor", lanes_near(floor(span), tol, $(k) => floor(span[k])))
    fail_unless(failed, "ceil", lanes_near(ceil(span), tol, $(k) => ceil(span[k])))
    fail_unless(failed, "fract", lanes_near(fract(span), tol, $(k) => fract(span[k])))
    fail_unless(failed, "round", lanes_near(round(span), tol, $(k) => round(span[k])))
    fail_unless(failed, "trunc", lanes_near(trunc(span), tol, $(k) => trunc(span[k])))
    fail_unless(failed, "sqrt", lanes_near(sqrt(pos), tol, $(k) => sqrt(pos[k])))
    fail_unless(failed, "rsqrt", lanes_near(rsqrt(pos), tol, $(k) => rsqrt(pos[k])))
    fail_unless(failed, "rsqrt_est", lanes_near(rsqrt_est(pos), est, $(k) => rsqrt(pos[k])))
    fail_unless(failed, "saturate", lanes_near(saturate(span), tol, $(k) => saturate(span[k])))
    fail_unless(failed, "step", lanes_near(step(unit, span), tol, $(k) => step(unit[k], span[k])))
    fail_unless(failed, "smoothstep",
        lanes_near(smoothstep(lo, hi, span), tol, $(k) => smoothstep(lo[k], hi[k], span[k])))
    fail_unless(failed, "radians", lanes_near(radians(span), tol, $(k) => radians(span[k])))
    fail_unless(failed, "degrees", lanes_near(degrees(span), tol, $(k) => degrees(span[k])))
    fail_unless(failed, "asin", lanes_near(asin(unit), tol, $(k) => asin(unit[k])))
    fail_unless(failed, "acos", lanes_near(acos(unit), tol, $(k) => acos(unit[k])))
    fail_unless(failed, "safe_asin", lanes_near(safe_asin(span), tol, $(k) => safe_asin(span[k])))
    fail_unless(failed, "safe_acos", lanes_near(safe_acos(span), tol, $(k) => safe_acos(span[k])))
    fail_unless(failed, "atan", lanes_near(atan(span), tol, $(k) => atan(span[k])))
    fail_unless(failed, "atan_est", lanes_near(atan_est(span), est, $(k) => atan(span[k])))
    fail_unless(failed, "atan2", lanes_near(atan2(span, pos), tol, $(k) => atan2(span[k], pos[k])))
    fail_unless(failed, "atan2_est",
        lanes_near(atan2_est(span, pos), est, $(k) => atan2(span[k], pos[k])))
    fail_unless(failed, "sinh", lanes_near(sinh(span), tol, $(k) => sinh(span[k])))
    fail_unless(failed, "cosh", lanes_near(cosh(span), tol, $(k) => cosh(span[k])))
    fail_unless(failed, "tanh", lanes_near(tanh(span), tol, $(k) => tanh(span[k])))
    fail_unless(failed, "asinh", lanes_near(asinh(span), tol, $(k) => asinh(span[k])))
    fail_unless(failed, "acosh", lanes_near(acosh(pos + WT(1.0)), tol, $(k) => acosh(pos[k] + 1.0)))
    fail_unless(failed, "atanh", lanes_near(atanh(unit), tol, $(k) => atanh(unit[k])))
    fail_unless(failed, "log10", lanes_near(log10(pos), tol, $(k) => log10(pos[k])))
    fail_unless(failed, "log1p", lanes_near(log1p(pos), tol, $(k) => log1p(pos[k])))
    fail_unless(failed, "expm1", lanes_near(expm1(span), tol, $(k) => expm1(span[k])))
    fail_unless(failed, "cbrt", lanes_near(cbrt(pos), tol, $(k) => cbrt(pos[k])))
    fail_unless(failed, "hypot", lanes_near(hypot(span, pos), tol, $(k) => hypot(span[k], pos[k])))
    fail_unless(failed, "fmod", lanes_near(fmod(span, pos), tol, $(k) => fmod(span[k], pos[k])))
    fail_unless(failed, "remainder",
        lanes_near(remainder(span, pos), tol, $(k) => remainder(span[k], pos[k])))
    fail_unless(failed, "min", lanes_near(min(span, pos), tol, $(k) => min(span[k], pos[k])))
    fail_unless(failed, "max", lanes_near(max(span, pos), tol, $(k) => max(span[k], pos[k])))
    fail_unless(failed, "clamp",
        lanes_near(clamp(span, lo, hi), tol, $(k) => clamp(span[k], lo[k], hi[k])))
    fail_unless(failed, "abs", lanes_near(abs(span), tol, $(k) => abs(span[k])))
    fail_unless(failed, "sign", lanes_near(sign(span), tol, $(k) => sign(span[k])))
    fail_unless(failed, "mad",
        lanes_near(mad(span, pos, unit), tol, $(k) => span[k] * pos[k] + unit[k]))
    fail_unless(failed, "mad scalar",
        lanes_near(mad(span, 2.5, unit), tol, $(k) => span[k] * 2.5 + unit[k]))
    return <- failed
}

[never_inline]
def private wide_float_reduction_failures(seed : auto(WT)) : array<string> {
    var failed : array<string>
    var a, b : WT
    var dotSum, sum, lenSq, distSq = 0.0
    var lowest = FLT_MAX
    var highest = -FLT_MAX
    for (k in range(typeinfo sizeof(seed) / 4)) {
        a[k] = seed[k] + 1.5 - float(k) * 0.4
        b[k] = seed[k] + 0.25 + float(k) * 0.3
        dotSum += a[k] * b[k]
        sum += a[k]
        lenSq += a[k] * a[k]
        distSq += (a[k] - b[k]) * (a[k] - b[k])
        lowest = min(lowest, a[k])
        highest = max(highest, a[k])
    }
    let tol = WIDE_MATH_TOLERANCE
    let len = sqrt(lenSq)
    let dist = sqrt(distSq)
    fail_unless(failed, "dot", abs(dot(a, b) - dotSum) <= tol * abs(dotSum))
    fail_unless(failed, "hadd", abs(hadd(a) - sum) <= tol * abs(sum))
    fail_unless(failed, "hmin", hmin(a) == lowest)
    fail_unless(failed, "hmax", hmax(a) == highest)
    fail_unless(failed, "length", abs(length(a) - len) <= tol * len)
    fail_unless(failed, "length_sq", abs(length_sq(a) - lenSq) <= tol * lenSq)
    fail_unless(failed, "inv_length", abs(inv_length(a) * len - 1.0) <= tol)
    fail_unless(failed, "inv_length_sq", abs(inv_length_sq(a) * lenSq - 1.0) <= tol)
    fail_unless(failed, "distance", abs(distance(a, b) - dist) <= tol * dist)
    fail_unless(failed, "distance_sq", abs(distance_sq(a, b) - distSq) <= tol * distSq)
    fail_unless(failed, "inv_distance", abs(inv_distance(a, b) * dist - 1.0) <= tol)
    fail_unless(failed, "inv_distance_sq", abs(inv_distance_sq(a, b) * distSq - 1.0) <= tol)
    fail_unless(failed, "normalize", lanes_near(normalize(a), tol, $(k) => a[k] / len))
    fail_unless(failed, "fast_normalize", lanes_near(fast_normalize(a), tol, $(k) => a[k] / len))
    fail_unless(failed, "normalize of zero", normalize(WT(0.0)) == WT(0.0))
    return <- failed
}

[never_inline]
def private wide_integer_math_failures(a, b : auto(WT); two, three : auto(ET)) : array<string> {
    var failed : array<string>
    let lo = min(a, b)
    let hi = max(a, b)
    fail_unless(failed, "min", lanes_are(min(a, b), $(k) => int64(min(a[k], b[k]))))
    fail_unless(failed, "max", lanes_are(max(a, b), $(k) => int64(max(a[k], b[k]))))
    fail_unless(failed, "clamp",
        lanes_are(clamp(WT(three), lo, hi), $(k) => int64(clamp(three, lo[k], hi[k]))))
    fail_unless(failed, "abs", lanes_are(abs(a), $(k) => int64(abs(a[k]))))
    fail_unless(failed, "sign", lanes_are(sign(a), $(k) => int64(sign(a[k]))))
    fail_unless(failed, "mad", lanes_are(mad(a, b, lo), $(k) => int64(a[k] * b[k] + lo[k])))
    fail_unless(failed, "mad scalar",
        lanes_are(mad(a, three, b), $(k) => int64(a[k] * three + b[k])))
    fail_unless(failed, "and", lanes_are(a & b, $(k) => int64(a[k] & b[k])))
    fail_unless(failed, "or", lanes_are(a | b, $(k) => int64(a[k] | b[k])))
    fail_unless(failed, "xor", lanes_are(a ^ b, $(k) => int64(a[k] ^ b[k])))
    fail_unless(failed, "shift left", lanes_are(a << 3, $(k) => int64(a[k] << three)))
    fail_unless(failed, "shift right", lanes_are(a >> 2, $(k) => int64(a[k] >> two)))
    return <- failed
}

[test(description = "Every math function a float4 has works on vfloat8 and vfloat16 lane by lane: each lane of the wide result is the scalar function of that lane.")]
def test_wide_float_math(t : T?) {
    let failed8 <- wide_float_math_failures(vfloat8(0.0))
    t |> equal(length(failed8), 0, "vfloat8: {failed8}")
    let failed16 <- wide_float_math_failures(vfloat16(0.0))
    t |> equal(length(failed16), 0, "vfloat16: {failed16}")
}

[test(description = "The reductions of a float4 - dot, hadd, hmin, hmax, the length and distance family, normalize - take every lane of a vfloat8 and a vfloat16, and normalize of zero is zero.")]
def test_wide_float_reductions(t : T?) {
    let failed8 <- wide_float_reduction_failures(vfloat8(0.0))
    t |> equal(length(failed8), 0, "vfloat8: {failed8}")
    let failed16 <- wide_float_reduction_failures(vfloat16(0.0))
    t |> equal(length(failed16), 0, "vfloat16: {failed16}")
}

[test(description = "min, max, clamp, abs, sign, mad and the bit operators & | ^ << >> work lane by lane on vint8, vint16, vuint8 and vuint16; >> keeps the sign of a signed lane and shifts in zeros on an unsigned one.")]
def test_wide_integer_math(t : T?) {
    var i8a, i8b : vint8
    var i16a, i16b : vint16
    var u8a, u8b : vuint8
    var u16a, u16b : vuint16
    for (k in range(16)) {
        i16a[k] = k * 37 - 300
        i16b[k] = 90 - k * 11
        u16a[k] = uint(k) * 0x11111111u + 5u
        u16b[k] = 0xf0f0f0f0u >> uint(k)
    }
    for (k in range(8)) {
        i8a[k] = i16a[k + 3]
        i8b[k] = i16b[k + 3]
        u8a[k] = u16a[k + 5]
        u8b[k] = u16b[k + 5]
    }
    let failedI8 <- wide_integer_math_failures(i8a, i8b, 2, 3)
    t |> equal(length(failedI8), 0, "vint8: {failedI8}")
    let failedI16 <- wide_integer_math_failures(i16a, i16b, 2, 3)
    t |> equal(length(failedI16), 0, "vint16: {failedI16}")
    let failedU8 <- wide_integer_math_failures(u8a, u8b, 2u, 3u)
    t |> equal(length(failedU8), 0, "vuint8: {failedU8}")
    let failedU16 <- wide_integer_math_failures(u16a, u16b, 2u, 3u)
    t |> equal(length(failedU16), 0, "vuint16: {failedU16}")
}

[never_inline]
def private wide_join_failures(lo, hi : float4; ilo, ihi : int4; ulo, uhi : uint4) : array<string> {
    var failed : array<string>
    let f8 = vfloat8(lo, hi)
    fail_unless(failed, "vfloat8 of two float4",
        lanes_near(f8, 0.0, $(k) => k < 4 ? lo[k] : hi[k - 4]))
    let f16 = vfloat16(f8, vfloat8(hi, lo))
    fail_unless(failed, "vfloat16 of two vfloat8",
        lanes_near(f16, 0.0, $(k) => (k < 4 || k >= 12) ? lo[k & 3] : hi[k & 3]))
    let q16 = vfloat16(lo, hi, hi, lo)
    fail_unless(failed, "vfloat16 of four float4", q16 == f16)
    let i8 = vint8(ilo, ihi)
    fail_unless(failed, "vint8 of two int4",
        lanes_are(i8, $(k) => int64(k < 4 ? ilo[k] : ihi[k - 4])))
    let i16 = vint16(ilo, ihi, ihi, ilo)
    fail_unless(failed, "vint16 of two vint8", vint16(i8, vint8(ihi, ilo)) == i16)
    fail_unless(failed, "vint16 of four int4",
        lanes_are(i16, $(k) => int64((k < 4 || k >= 12) ? ilo[k & 3] : ihi[k & 3])))
    let u8 = vuint8(ulo, uhi)
    fail_unless(failed, "vuint8 of two uint4",
        lanes_are(u8, $(k) => int64(k < 4 ? ulo[k] : uhi[k - 4])))
    let u16 = vuint16(ulo, uhi, uhi, ulo)
    fail_unless(failed, "vuint16 of two vuint8", vuint16(u8, vuint8(uhi, ulo)) == u16)
    fail_unless(failed, "vuint16 of four uint4",
        lanes_are(u16, $(k) => int64((k < 4 || k >= 12) ? ulo[k & 3] : uhi[k & 3])))
    return <- failed
}

[never_inline]
def private wide_scalar_constructor_failures(i : int; u : uint; f : float;
                                             d : double) : array<string> {
    var failed : array<string>
    fail_unless(failed, "vfloat8()", vfloat8() == vfloat8(0.0))
    fail_unless(failed, "vfloat16()", vfloat16() == vfloat16(0.0))
    fail_unless(failed, "vint8()", vint8() == vint8(0))
    fail_unless(failed, "vint16()", vint16() == vint16(0))
    fail_unless(failed, "vuint8()", vuint8() == vuint8(0u))
    fail_unless(failed, "vuint16()", vuint16() == vuint16(0u))
    fail_unless(failed, "vfloat8 copy", vfloat8(vfloat8(f)) == vfloat8(f))
    fail_unless(failed, "vfloat16 copy", vfloat16(vfloat16(f)) == vfloat16(f))
    fail_unless(failed, "vint8 copy", vint8(vint8(i)) == vint8(i))
    fail_unless(failed, "vint16 copy", vint16(vint16(i)) == vint16(i))
    fail_unless(failed, "vuint8 copy", vuint8(vuint8(u)) == vuint8(u))
    fail_unless(failed, "vuint16 copy", vuint16(vuint16(u)) == vuint16(u))
    fail_unless(failed, "vfloat8 of int", vfloat8(i) == vfloat8(float(i)))
    fail_unless(failed, "vfloat8 of uint", vfloat8(u) == vfloat8(float(u)))
    fail_unless(failed, "vfloat8 of double", vfloat8(d) == vfloat8(float(d)))
    fail_unless(failed, "vfloat16 of int", vfloat16(i) == vfloat16(float(i)))
    fail_unless(failed, "vfloat16 of uint", vfloat16(u) == vfloat16(float(u)))
    fail_unless(failed, "vfloat16 of double", vfloat16(d) == vfloat16(float(d)))
    fail_unless(failed, "vint8 of float", vint8(f) == vint8(int(f)))
    fail_unless(failed, "vint8 of uint", vint8(u) == vint8(int(u)))
    fail_unless(failed, "vint8 of double", vint8(d) == vint8(int(d)))
    fail_unless(failed, "vint16 of float", vint16(f) == vint16(int(f)))
    fail_unless(failed, "vint16 of uint", vint16(u) == vint16(int(u)))
    fail_unless(failed, "vint16 of double", vint16(d) == vint16(int(d)))
    fail_unless(failed, "vuint8 of float", vuint8(f) == vuint8(uint(f)))
    fail_unless(failed, "vuint8 of int", vuint8(i) == vuint8(uint(i)))
    fail_unless(failed, "vuint8 of double", vuint8(d) == vuint8(uint(d)))
    fail_unless(failed, "vuint16 of float", vuint16(f) == vuint16(uint(f)))
    fail_unless(failed, "vuint16 of int", vuint16(i) == vuint16(uint(i)))
    fail_unless(failed, "vuint16 of double", vuint16(d) == vuint16(uint(d)))
    let f8 = vfloat8(i, u, f, d, 5, 6u, 7.0, 8lf)
    fail_unless(failed, "vfloat8 of mixed scalars",
        f8 == vfloat8(float(i), float(u), f, float(d), 5.0, 6.0, 7.0, 8.0))
    fail_unless(failed, "vint8 of mixed scalars",
        vint8(i, u, f, d, 5, 6u, 7.9, 8lf) == vint8(i, int(u), int(f), int(d), 5, 6, 7, 8))
    fail_unless(failed, "vuint8 of mixed scalars",
        vuint8(i, u, f, d, 5, 6u, 7.9, 8lf) == vuint8(uint(i), u, uint(f), uint(d), 5u, 6u, 7u, 8u))
    let f16 = vfloat16(i, u, f, d, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16u)
    fail_unless(failed, "vfloat16 of mixed scalars",
        f16 == vfloat16(float(i), float(u), f, float(d),
        5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0))
    let i16 = vint16(i, u, f, d, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16.9)
    fail_unless(failed, "vint16 of mixed scalars", i16 == vint16(i, int(u), int(f), int(d),
        5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    let u16 = vuint16(i, u, f, d, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16.9)
    fail_unless(failed, "vuint16 of mixed scalars", u16 == vuint16(uint(i), u, uint(f), uint(d),
        5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u, 16u))
    return <- failed
}

[never_inline]
def private wide_conversion_failures(f : auto(WF); i : auto(WI);
                                     u : auto(WU)) : array<string> {
    var failed : array<string>
    fail_unless(failed, "float of int", lanes_near(WF(i), 0.0, $(k) => float(i[k])))
    fail_unless(failed, "float of uint", lanes_near(WF(u), 0.0, $(k) => float(u[k])))
    fail_unless(failed, "int of float", lanes_are(WI(f), $(k) => int64(int(f[k]))))
    fail_unless(failed, "uint of float", lanes_are(WU(abs(f)), $(k) => int64(uint(abs(f[k])))))
    let big = abs(f) + WF(3.0e9)
    fail_unless(failed, "uint of float past 2^31", lanes_are(WU(big), $(k) => int64(uint(big[k]))))
    fail_unless(failed, "int of uint", lanes_are(WI(u), $(k) => int64(int(u[k]))))
    fail_unless(failed, "uint of int", lanes_are(WU(i), $(k) => int64(uint(i[k]))))
    fail_unless(failed, "floori", lanes_are(floori(f), $(k) => int64(floori(f[k]))))
    fail_unless(failed, "ceili", lanes_are(ceili(f), $(k) => int64(ceili(f[k]))))
    fail_unless(failed, "roundi", lanes_are(roundi(f), $(k) => int64(roundi(f[k]))))
    fail_unless(failed, "trunci", lanes_are(trunci(f), $(k) => int64(trunci(f[k]))))
    fail_unless(failed, "int_bits_to_float", float_bits_to_int(int_bits_to_float(i)) == i)
    fail_unless(failed, "uint_bits_to_float", float_bits_to_uint(uint_bits_to_float(u)) == u)
    fail_unless(failed, "float_bits_to_int",
        lanes_are(float_bits_to_int(f), $(k) => int64(float_bits_to_int(f[k]))))
    fail_unless(failed, "float_bits_to_uint",
        lanes_are(float_bits_to_uint(f), $(k) => int64(float_bits_to_uint(f[k]))))
    return <- failed
}

[never_inline]
def private wide_small_lane_failures(i8 : vint8; i16 : vint16; u8 : vuint8; u16 : vuint16;
                                     f8 : vfloat8) : array<string> {
    var failed : array<string>
    fail_unless(failed, "short8 of vint8",
        lanes_are(vint8(short8(i8)), $(k) => int64(int16(i8[k]))))
    fail_unless(failed, "byte8 of vint8", lanes_are(vint8(byte8(i8)), $(k) => int64(int8(i8[k]))))
    fail_unless(failed, "byte16 of vint16",
        lanes_are(vint16(byte16(i16)), $(k) => int64(int8(i16[k]))))
    fail_unless(failed, "ushort8 of vuint8",
        lanes_are(vuint8(ushort8(u8)), $(k) => int64(uint16(u8[k]))))
    fail_unless(failed, "ubyte8 of vuint8",
        lanes_are(vuint8(ubyte8(u8)), $(k) => int64(uint8(u8[k]))))
    fail_unless(failed, "ubyte16 of vuint16",
        lanes_are(vuint16(ubyte16(u16)), $(k) => int64(uint8(u16[k]))))
    fail_unless(failed, "short8_sat",
        lanes_are(vint8(short8_sat(i8)), $(k) => int64(clamp(i8[k], -32768, 32767))))
    fail_unless(failed, "byte8_sat",
        lanes_are(vint8(byte8_sat(i8)), $(k) => int64(clamp(i8[k], -128, 127))))
    fail_unless(failed, "byte16_sat",
        lanes_are(vint16(byte16_sat(i16)), $(k) => int64(clamp(i16[k], -128, 127))))
    fail_unless(failed, "ushort8_sat",
        lanes_are(vuint8(ushort8_sat(u8)), $(k) => int64(min(u8[k], 65535u))))
    fail_unless(failed, "ubyte8_sat",
        lanes_are(vuint8(ubyte8_sat(u8)), $(k) => int64(min(u8[k], 255u))))
    fail_unless(failed, "ubyte16_sat",
        lanes_are(vuint16(ubyte16_sat(u16)), $(k) => int64(min(u16[k], 255u))))
    fail_unless(failed, "half8 of vfloat8", lanes_near(vfloat8(half8(f8)), 0.0, $(k) => f8[k]))
    return <- failed
}

[test(description = "A wide vector is built from its halves and quarters: two float4 make a vfloat8, two vfloat8 or four float4 make a vfloat16, and the same holds for the int and uint families, in the order given.")]
def test_wide_join_constructors(t : T?) {
    let failed <- wide_join_failures(float4(1, 2, 3, 4), float4(5, 6, 7, 8),
        int4(-1, -2, -3, -4), int4(5, 6, 7, 8),
        uint4(1u, 2u, 3u, 0xfffffff0u), uint4(5u, 6u, 7u, 8u))
    t |> equal(length(failed), 0, "{failed}")
}

[test(description = "A wide vector is built from nothing (zeros), from itself, from one scalar of another numeric type, and from one scalar per lane of any numeric types; each scalar converts as the scalar cast does.")]
def test_wide_scalar_constructors(t : T?) {
    let failed <- wide_scalar_constructor_failures(-7, 9u, 3.75, 11.25lf)
    t |> equal(length(failed), 0, "{failed}")
}

[test(description = "A wide vector converts to the wide vector of another lane type lane by lane as the scalar cast does, floori / ceili / roundi / trunci round each lane, and the bit casts keep every bit.")]
def test_wide_lane_conversions(t : T?) {
    var f16 : vfloat16
    var i16 : vint16
    var u16 : vuint16
    var f8 : vfloat8
    var i8 : vint8
    var u8 : vuint8
    for (k in range(16)) {
        f16[k] = float(k) * 1.31 - 7.7
        i16[k] = k * 1000003 - 6000000
        u16[k] = uint(k) * 0x10000001u + 3u
    }
    for (k in range(8)) {
        f8[k] = f16[k + 4]
        i8[k] = i16[k + 4]
        u8[k] = u16[k + 8]
    }
    let failed8 <- wide_conversion_failures(f8, i8, u8)
    t |> equal(length(failed8), 0, "8 lanes: {failed8}")
    let failed16 <- wide_conversion_failures(f16, i16, u16)
    t |> equal(length(failed16), 0, "16 lanes: {failed16}")
}

[test(description = "A wide vector widens from and narrows to the small-lane vectors of the same lane count: the plain narrow keeps the low bits, the _sat narrow clamps to the lane range, and half8 round-trips a vfloat8 of exact halves.")]
def test_wide_small_lane_conversions(t : T?) {
    var i16 : vint16
    var u16 : vuint16
    var i8 : vint8
    var u8 : vuint8
    var f8 : vfloat8
    for (k in range(16)) {
        i16[k] = (k - 8) * 37
        u16[k] = uint(k) * 41u
    }
    for (k in range(8)) {
        i8[k] = (k - 4) * 12345
        u8[k] = uint(k) * 23456u
        f8[k] = float(k) * 0.5 - 1.75
    }
    let failed <- wide_small_lane_failures(i8, i16, u8, u16, f8)
    t |> equal(length(failed), 0, "{failed}")
}

[never_inline]
def private extern_scale(v : vfloat8; k : float) : vfloat8 => test_wide_scale(v, k)

[never_inline]
def private extern_sum(v : vfloat16) : float => test_wide_sum(v)

[never_inline]
def private extern_mix(tag : int; a : vint16; b : vuint8; c : vfloat8; tail : int) : vint16 =>
    test_wide_mix(tag, a, b, c, tail)

[never_inline]
def private extern_store(v : vint8) : vint8 {
    var res : vint8
    test_wide_store(v, res)
    return res
}

[never_inline]
def private extern_nested(v : vfloat8) : float =>
    test_wide_sum(vfloat16(test_wide_scale(test_wide_scale(v, 2.0), 0.5),
        test_wide_scale(make_f8(1.0), 3.0)))

[never_inline, no_jit, no_aot]
def private extern_nested_interp(v : vfloat8) : float =>
    test_wide_sum(vfloat16(test_wide_scale(test_wide_scale(v, 2.0), 0.5),
        test_wide_scale(make_f8(1.0), 3.0)))

[test(description = "A C++ function bound with addExtern takes wide vectors by value among scalar and by-reference arguments and returns one by value: every lane and every neighbour argument arrives, a wide result feeds the next call, and interpreted code calls it with a compiled function's result.")]
def test_wide_extern_by_value(t : T?) {
    var a : vfloat8
    fill_f(a, 1.0)
    let scaled = extern_scale(a, 2.0)
    for (k in range(8)) {
        t |> equal(scaled[k], float(k + 1) * 2.0)
    }
    var f16 = vfloat16(1.5)
    f16[15] = 4.0
    t |> equal(extern_sum(f16), 26.5)
    var w : vint16
    fill_i(w, 100)
    let mixed = extern_mix(3, w, vuint8(5u), a, 7)
    for (k in range(16)) {
        t |> equal(mixed[k], 100 + k + 3 + 7 + 5 + ((k & 7) + 1))
    }
    t |> success(extern_store(vint8(41)) == vint8(42), "a wide value beside a wide reference")
    t |> equal(extern_nested(a), 36.0 + 108.0)
    t |> equal(extern_nested_interp(a), 36.0 + 108.0)
}

[never_inline, no_aot]
def private tier_exp_compiled(v : vfloat8) : vfloat8 => exp(v)

[never_inline, no_jit, no_aot]
def private tier_exp_interp(v : vfloat8) : vfloat8 => exp(v)

[test(description = "A math function on a wide vector is the same C++ function under the JIT and in the interpreter: both give the same bits.")]
def test_wide_math_same_bits_across_tiers(t : T?) {
    var v : vfloat8
    for (k in range(8)) {
        v[k] = 0.25 + float(k) * 0.5
    }
    t |> success(tier_exp_compiled(v) == tier_exp_interp(v))
    if (jit_enabled()) {
        t |> success(is_jit_function(@@tier_exp_compiled), "tier_exp_compiled is compiled")
    }
}

[never_inline]
def private in_order_off_lane(v : vfloat16) : float4 {
    let w = v
    return w.s5678
}

[test(description = "An in-order swizzle of a wide variable reads its lanes from any first lane: four lanes from lane 5 of a 16-lane variable.")]
def test_wide_in_order_swizzle_off_lane(t : T?) {
    var v : vfloat16
    fill_f(v, 1.0)
    t |> equal(in_order_off_lane(v), float4(6.0, 7.0, 8.0, 9.0))
    if (jit_enabled()) {
        t |> success(is_jit_function(@@in_order_off_lane), "in_order_off_lane is compiled")
    }
}

[never_inline]
def private wide_float_form_failures(v : auto(WT); s : float) : array<string> {
    var failed : array<string>
    let tol = WIDE_MATH_TOLERANCE
    fail_unless(failed, "v * s", lanes_near(v * s, tol, $(k) => v[k] * s))
    fail_unless(failed, "s * v", lanes_near(s * v, tol, $(k) => s * v[k]))
    fail_unless(failed, "v / s", lanes_near(v / s, tol, $(k) => v[k] / s))
    fail_unless(failed, "s / v", lanes_near(s / v, tol, $(k) => s / v[k]))
    fail_unless(failed, "unary plus", +v == v)
    var a = v
    a += v
    fail_unless(failed, "+=", lanes_near(a, tol, $(k) => v[k] + v[k]))
    a -= WT(s)
    fail_unless(failed, "-=", lanes_near(a, tol, $(k) => v[k] + v[k] - s))
    a = v
    a *= v
    fail_unless(failed, "*=", lanes_near(a, tol, $(k) => v[k] * v[k]))
    a /= v
    fail_unless(failed, "/=", lanes_near(a, tol, $(k) => v[k]))
    a *= s
    fail_unless(failed, "*= s", lanes_near(a, tol, $(k) => v[k] * s))
    a /= s
    fail_unless(failed, "/= s", lanes_near(a, tol, $(k) => v[k]))
    let c := v
    fail_unless(failed, "clone", c == v)
    return <- failed
}

[never_inline]
def private wide_integer_form_failures(v : auto(WT); s, two, three : auto(ET)) : array<string> {
    var failed : array<string>
    fail_unless(failed, "v * s", lanes_are(v * s, $(k) => int64(v[k] * s)))
    fail_unless(failed, "s * v", lanes_are(s * v, $(k) => int64(s * v[k])))
    fail_unless(failed, "v / s", lanes_are(v / s, $(k) => int64(v[k] / s)))
    fail_unless(failed, "s / v", lanes_are(s / v, $(k) => int64(s / v[k])))
    fail_unless(failed, "unary plus", +v == v)
    var a = v
    a += v
    fail_unless(failed, "+=", lanes_are(a, $(k) => int64(v[k] + v[k])))
    a -= WT(s)
    fail_unless(failed, "-=", lanes_are(a, $(k) => int64(v[k] + v[k] - s)))
    a = v
    a *= v
    fail_unless(failed, "*=", lanes_are(a, $(k) => int64(v[k] * v[k])))
    a /= v
    fail_unless(failed, "/=", lanes_are(a, $(k) => int64(v[k] * v[k] / v[k])))
    a = v
    a *= s
    fail_unless(failed, "*= s", lanes_are(a, $(k) => int64(v[k] * s)))
    a /= s
    fail_unless(failed, "/= s", lanes_are(a, $(k) => int64(v[k] * s / s)))
    a = v
    a &= WT(s)
    fail_unless(failed, "&=", lanes_are(a, $(k) => int64(v[k] & s)))
    a |= WT(three)
    fail_unless(failed, "|=", lanes_are(a, $(k) => int64((v[k] & s) | three)))
    a ^= v
    fail_unless(failed, "^=", lanes_are(a, $(k) => int64(((v[k] & s) | three) ^ v[k])))
    a = v
    a <<= 3
    fail_unless(failed, "<<=", lanes_are(a, $(k) => int64(v[k] << three)))
    a >>= 2
    fail_unless(failed, ">>=", lanes_are(a, $(k) => int64((v[k] << three) >> two)))
    let c := v
    fail_unless(failed, "clone", c == v)
    return <- failed
}

[never_inline]
def private wide_swizzle_failures(v8 : vfloat8; v16 : vint16; f4 : float4;
                                  u4 : uint4) : array<string> {
    var failed : array<string>
    fail_unless(failed, "8 lanes reversed", lanes_near(v8.s76543210, 0.0, $(k) => v8[7 - k]))
    fail_unless(failed, "float4 twice", lanes_near(f4.s01230123, 0.0, $(k) => f4[k & 3]))
    fail_unless(failed, "float4 to 16 lanes",
        lanes_near(f4.s0123321001233210, 0.0, $(k) => (k & 4) == 0 ? f4[k & 3] : f4[3 - (k & 3)]))
    fail_unless(failed, "8 lanes off the half", lanes_are(v16.s456789ab, $(k) => int64(v16[k + 4])))
    fail_unless(failed, "16 lanes reversed",
        lanes_are(v16.sfedcba9876543210, $(k) => int64(v16[15 - k])))
    fail_unless(failed, "8 lanes to 16", lanes_near(v8.s0011223344556677, 0.0, $(k) => v8[k / 2]))
    fail_unless(failed, "uint4 to 8 lanes", lanes_are(u4.s33221100, $(k) => int64(u4[3 - k / 2])))
    fail_unless(failed, "a call result reversed",
        lanes_near(make_f8(10.0).s76543210, 0.0, $(k) => 17.0 - float(k)))
    var w16 = v16
    fail_unless(failed, "in order from lane 1", lanes_are(w16.s12345678, $(k) => int64(v16[k + 1])))
    fail_unless(failed, "in order from lane 7", lanes_are(w16.s789abcde, $(k) => int64(v16[k + 7])))
    fail_unless(failed, "all 16 lanes in order", w16.s0123456789abcdef == v16)
    let w8 = v8
    fail_unless(failed, "all 8 lanes in order", w8.s01234567 == v8)
    w16.s456789ab = vint8(-1)
    fail_unless(failed, "8 lanes stored at lane 4",
        lanes_are(w16, $(k) => (k >= 4 && k < 12) ? -1l : int64(v16[k])))
    let p3 = float3(f4.x, f4.y, f4.z)
    fail_unless(failed, "a C++ alias vector to 8 lanes",
        lanes_near(doubleSamplePoint3(p3).s01201201, 0.0, $(k) => p3[k % 3] * 2.0))
    return <- failed
}

[test(description = "A wide vector and a scalar of its lane type multiply and divide in both orders, unary plus yields the vector, and every compound assignment - += -= *= /=, by a vector and by a scalar, &= |= ^= <<= >>= on integer lanes - changes the wide variable lane by lane; under the JIT the workers are compiled.")]
def test_wide_scalar_and_compound_forms(t : T?) {
    var f8 : vfloat8
    var f16 : vfloat16
    var i8 : vint8
    var i16 : vint16
    var u8 : vuint8
    var u16 : vuint16
    for (k in range(16)) {
        f16[k] = float(k) * 0.75 + 1.5
        i16[k] = k * 37 - 311
        u16[k] = uint(k) * 0x01010101u + 7u
    }
    for (k in range(8)) {
        f8[k] = f16[k + 5]
        i8[k] = i16[k + 5]
        u8[k] = u16[k + 5]
    }
    let failedF8 <- wide_float_form_failures(f8, 2.5)
    t |> equal(length(failedF8), 0, "vfloat8: {failedF8}")
    let failedF16 <- wide_float_form_failures(f16, 2.5)
    t |> equal(length(failedF16), 0, "vfloat16: {failedF16}")
    let failedI8 <- wide_integer_form_failures(i8, 5, 2, 3)
    t |> equal(length(failedI8), 0, "vint8: {failedI8}")
    let failedI16 <- wide_integer_form_failures(i16, 5, 2, 3)
    t |> equal(length(failedI16), 0, "vint16: {failedI16}")
    let failedU8 <- wide_integer_form_failures(u8, 5u, 2u, 3u)
    t |> equal(length(failedU8), 0, "vuint8: {failedU8}")
    let failedU16 <- wide_integer_form_failures(u16, 5u, 2u, 3u)
    t |> equal(length(failedU16), 0, "vuint16: {failedU16}")
    if (jit_enabled()) {
        t |> success(is_jit_function(
            @@ < (v : vfloat8; s : float) : array<string> > wide_float_form_failures),
            "wide_float_form_failures of vfloat8 is compiled")
        t |> success(is_jit_function(
            @@ < (v : vint16; s, two, three : int) : array<string> > wide_integer_form_failures),
            "wide_integer_form_failures of vint16 is compiled")
        t |> success(is_jit_function(
            @@ < (v : vuint8; s, two, three : uint) : array<string> > wide_integer_form_failures),
            "wide_integer_form_failures of vuint8 is compiled")
        t |> success(is_jit_function(
            @@ < (v : vfloat16; s : float) : array<string> > wide_float_form_failures),
            "wide_float_form_failures of vfloat16 is compiled")
        t |> success(is_jit_function(
            @@ < (v : vint8; s, two, three : int) : array<string> > wide_integer_form_failures),
            "wide_integer_form_failures of vint8 is compiled")
        t |> success(is_jit_function(
            @@ < (v : vuint16; s, two, three : uint) : array<string> > wide_integer_form_failures),
            "wide_integer_form_failures of vuint16 is compiled")
    }
}

[never_inline]
def private divide_by_scalar(v : vint8; s : int) : vint8 => v / s

[never_inline]
def private divide_scalar_by(s : int; v : vint8) : vint8 => s / v

[never_inline]
def private divide_in_place(v, d : vint8) : vint8 {
    var r = v
    r /= d
    return r
}

[never_inline]
def private divide_in_place_by_scalar(v : vint8; s : int) : vint8 {
    var r = v
    r /= s
    return r
}

[test(description = "An integer wide division by a zero scalar, of a scalar by a wide vector with a zero lane, a compound /= by a zero lane or a zero scalar, and INT_MIN / -1 by a scalar each panic with the message the vector by vector division gives, in compiled code too, and also when the quotient is not used.")]
def test_wide_scalar_division_panics(t : T?) {
    g_wide_pick = 0
    let zero = g_wide_pick
    let byScalar = panic_text() $ {
        g_wide_calls = divide_by_scalar(vint8(8), zero)[0]
    }
    t |> success(find(byScalar, "division by zero") >= 0, "v / 0: {byScalar}")
    let byLane = panic_text() $ {
        g_wide_calls = divide_scalar_by(8, vint8(zero))[0]
    }
    t |> success(find(byLane, "division by zero") >= 0, "s / a zero lane: {byLane}")
    let setByLane = panic_text() $ {
        g_wide_calls = divide_in_place(vint8(8), vint8(zero))[0]
    }
    t |> success(find(setByLane, "division by zero") >= 0, "v /= a zero lane: {setByLane}")
    let setByScalar = panic_text() $ {
        g_wide_calls = divide_in_place_by_scalar(vint8(8), zero)[0]
    }
    t |> success(find(setByScalar, "division by zero") >= 0, "v /= 0: {setByScalar}")
    let overflow = panic_text() $ {
        g_wide_calls = divide_by_scalar(vint8(-2147483647) - vint8(1), zero - 1)[0]
    }
    t |> success(find(overflow, "division overflow") >= 0, "INT_MIN / -1: {overflow}")
    let unused = panic_text() $ {
        var _unused = vint8(8) / zero
    }
    t |> success(find(unused, "division by zero") >= 0, "an unused v / 0: {unused}")
    let unusedLane = panic_text() $ {
        var _unused = 8 / vint8(zero)
    }
    t |> success(find(unusedLane, "division by zero") >= 0, "an unused s / v: {unusedLane}")
    if (jit_enabled()) {
        t |> success(is_jit_function(@@divide_by_scalar), "divide_by_scalar is compiled")
        t |> success(is_jit_function(@@divide_scalar_by), "divide_scalar_by is compiled")
        t |> success(is_jit_function(@@divide_in_place), "divide_in_place is compiled")
        t |> success(is_jit_function(@@divide_in_place_by_scalar),
                     "divide_in_place_by_scalar is compiled")
    }
}

[test(description = "A swizzle that yields 8 or 16 lanes of 32 bits is a wide vector, from a wide source in any lane order, from a float4 or a uint4, from a call result, and from a vector a C++ alias type returns.")]
def test_wide_swizzle_to_wide(t : T?) {
    var v8 : vfloat8
    var v16 : vint16
    fill_f(v8, 1.0)
    fill_i(v16, 100)
    let failed <- wide_swizzle_failures(v8, v16, float4(1, 2, 3, 4),
        uint4(5u, 6u, 7u, 0xfffffff8u))
    t |> equal(length(failed), 0, "{failed}")
    if (jit_enabled()) {
        t |> success(is_jit_function(@@wide_swizzle_failures), "wide_swizzle_failures is compiled")
    }
}

def first_lanes(a : array<vfloat8>) : array<int> => <- [for (v in a); int(v[0])]

def unsorted_wide() : array<vfloat8> =>
    <- [vfloat8(5.), vfloat8(2.), vfloat8(9.), vfloat8(1.), vfloat8(7.), vfloat8(3.)]

[test(description = "sort, stable_sort, partial_sort, nth_element and the heap calls take a comparator over wide vectors")]
def test_wide_sort_with_comparator(t : T?) {
    var sorted <- unsorted_wide()
    sort(sorted) <| cmp_by(_[0])
    t |> equal("{first_lanes(sorted)}", "{[1, 2, 3, 5, 7, 9]}")
    var stable <- unsorted_wide()
    stable_sort(stable) <| cmp_by(-_[7])
    t |> equal("{first_lanes(stable)}", "{[9, 7, 5, 3, 2, 1]}")
    var byDifference <- unsorted_wide()
    sort(byDifference) $(x, y : vfloat8) : bool {
        let d = x - y
        return d[3] < 0.
    }
    t |> equal("{first_lanes(byDifference)}", "{[1, 2, 3, 5, 7, 9]}")
    var partial <- unsorted_wide()
    partial_sort(partial, 3) <| cmp_by(_[0])
    t |> success(partial[0][0] == 1. && partial[1][0] == 2. && partial[2][0] == 3., "partial_sort")
    var nth <- unsorted_wide()
    nth_element(nth, 2) <| cmp_by(_[0])
    t |> equal(nth[2][0], 3.)
    var heap <- unsorted_wide()
    make_heap(heap) <| cmp_by(_[0])
    t |> equal(heap[0][0], 9.)
    heap |> push(vfloat8(11.))
    push_heap(heap) <| cmp_by(_[0])
    t |> equal(heap[0][0], 11.)
    pop_heap(heap) <| cmp_by(_[0])
    t |> success(heap[length(heap) - 1][0] == 11. && heap[0][0] == 9., "pop_heap")
    var d = fixed_array(vint16(4), vint16(-1), vint16(3))
    sort(d) <| cmp_by(_[15])
    t |> success(d[0][0] == -1 && d[1][0] == 3 && d[2][0] == 4, "a fixed array")
    stable_sort(d) <| cmp_by(-_[15])
    t |> success(d[0][0] == 4 && d[1][0] == 3 && d[2][0] == -1, "a fixed array, stable")
}

def wide_key(i : int) : vfloat8 {
    var k = vfloat8(float(i))
    k[7] = float(-i)
    return k
}

def wide_table_key_failures() : array<string> {
    var failed : array<string>
    var tab <- {for (i in range(40)); wide_key(i) => int8(i)}
    var total = 0
    for (i in range(40)) {
        total += int(tab?[wide_key(i)] ?? int8(-100))
    }
    failed |> push("insert and find") if (length(tab) != 40 || total != 780)
    failed |> push("key_exists") if (!key_exists(tab, wide_key(3)) || key_exists(tab, vfloat8(3.)))
    tab |> erase(wide_key(3))
    failed |> push("erase") if (length(tab) != 39 || key_exists(tab, wide_key(3)))
    tab[wide_key(3)] = int8(3)
    tab[wide_key(3)] = int8(4)
    failed |> push("indexed write") if (length(tab) != 40 || int(tab?[wide_key(3)] ?? int8(0)) != 4)
    tab |> erase(wide_key(3))
    var keySum = 0.
    for (k, v in keys(tab), values(tab)) {
        keySum += k[0] - k[7] + float(v)
    }
    failed |> push("keys and values {keySum}") if (keySum != 2331.)
    let ids <- {for (k in [vint16(-5), vint16(-5), vint16(7)]); k}
    if (length(ids) != 2 || !key_exists(ids, vint16(-5)) || key_exists(ids, vint16(8))) {
        failed |> push("a set")
    }
    var flags <- { vuint8(1u) => true, vuint8(2u) => false }
    var seen = false
    flags |> get(vuint8(1u)) $(v) {
        seen = v
    }
    failed |> push("get") if (!seen)
    let names <- { vint8(1) => "one", vint8(2) => "two" }
    if ((names?[vint8(2)] ?? "") != "two" || (names?[vint8(3)] ?? "none") != "none") {
        failed |> push("a table literal")
    }
    var nanKey = vfloat8(0.)
    nanKey[3] = sqrt(-1.)
    var nans : table<vfloat8; int>
    nans[nanKey] = 5
    if ((nans?[nanKey] ?? -1) != 5 || length(nans) != 1) {
        failed |> push("a NaN lane compares by its bits")
    }
    let wide16 <- {for (i in range(20)); vuint16(uint(i)) => vfloat16(float(i))}
    var lanes = 0.
    for (i in range(20)) {
        lanes += (wide16?[vuint16(uint(i))] ?? vfloat16(-1000.))[15]
    }
    failed |> push("a 64-byte key and value") if (lanes != 190.)
    return <- failed
}

[test(description = "a wide vector is a table key: insert, find, erase, iteration, a set, a literal, JSON")]
def test_wide_table_keys(t : T?) {
    let failed <- wide_table_key_failures()
    t |> equal(length(failed), 0, "{failed}")
    if (jit_enabled()) {
        t |> success(is_jit_function(@@wide_table_key_failures),
            "wide_table_key_failures is compiled")
    }
    let tab <- { vint8(3) => 30, vint8(-4) => 40 }
    let text = sprint_json(tab, false)
    var back : table<vint8; int>
    t |> success(sscan_json(text, back), text)
    t |> equal(length(back), 2)
    t |> equal(back?[vint8(-4)] ?? 0, 40)
}

let WIDE_SUM = vfloat8(1.) + vfloat8(2.)
let WIDE_SPLAT = vfloat8(3.)
let WIDE_LANES = vint8(1, 2, 3, 4, 5, 6, 7, 8)

let DOUBLED_1 = WIDE_SPLAT + WIDE_SPLAT
let DOUBLED_2 = DOUBLED_1 + DOUBLED_1
let DOUBLED_3 = DOUBLED_2 + DOUBLED_2
let DOUBLED_4 = DOUBLED_3 + DOUBLED_3
let DOUBLED_5 = DOUBLED_4 + DOUBLED_4
let DOUBLED_6 = DOUBLED_5 + DOUBLED_5
let DOUBLED_7 = DOUBLED_6 + DOUBLED_6
let DOUBLED_8 = DOUBLED_7 + DOUBLED_7
let DOUBLED_9 = DOUBLED_8 + DOUBLED_8
let DOUBLED_10 = DOUBLED_9 + DOUBLED_9

def folded_wide_branch() : int {
    static_if (vint8(3) != vint8(4)) {
        return 1
    } else {
        return 2
    }
}

def first_lane_of_splat(k : float) : float => vfloat8(k).x

[test(description = "a compare and a swizzle of wide constants fold: static_assert and static_if read them")]
def test_wide_constant_folding(t : T?) {
    static_assert(vint8(2) == vint8(2), "a wide compare")
    static_assert(WIDE_LANES == vint8(1, 2, 3, 4, 5, 6, 7, 8), "a constant global compares")
    static_assert(WIDE_SUM == WIDE_SPLAT, "two constant globals compare")
    static_assert(vfloat8(3.).x == 3., "a lane of a constructor")
    static_assert((vfloat8(1.) + vfloat8(2.)).w == 3., "a lane of a sum")
    static_assert(WIDE_SUM.x == 3., "a lane of a constant global")
    static_assert(WIDE_LANES.xy == int2(1, 2), "two lanes of a constant global")
    static_assert(WIDE_LANES.s7 == 8, "a lane above the fourth")
    static_assert(dot(vfloat8(1.), vfloat8(2.)) == 16., "a reduction")
    t |> equal(folded_wide_branch(), 1)
    let k = 3.
    t |> equal(first_lane_of_splat(k), 3., "a folded swizzle of a constructor keeps its lanes")
    t |> equal(WIDE_LANES.zw, int2(3, 4))
    static_assert(DOUBLED_3.x == 24., "a short chain of constants folds")
    t |> equal(DOUBLED_10.x, 3072., "a chain too long to fold is computed at run time")
}
