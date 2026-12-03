options gen2
options no_aot

require debugapi

//! The root of the wide-vector exe test: every line it prints comes
//! from code that uses wide vectors, so the exe and the interpreter
//! must print the same text.

struct WideBox {
    tag : int
    f8 : vfloat8
    tail : int
}

var g_wide_global : vfloat16

[never_inline]
def arithmetic(a, b : vfloat8) : vfloat8 => (a + b) * a - b / a

[never_inline]
def integer_arithmetic(a, b : vint16) : vint16 => (a + b) * a - b / a

[never_inline]
def negated(a : vuint8) : vuint8 => -a

[never_inline]
def lane_sum(a : vfloat16) : float {
    var s = 0.0
    for (i in range(16)) {
        s += a[i]
    }
    return s
}

[never_inline]
def splat_and_poke(x : float) : vfloat8 {
    var v = vfloat8(x)
    v[3] = 7.0
    return v
}

[never_inline]
def per_lane(x : int) : vint8 => vint8(x, x + 1, x + 2, x + 3, x + 4, x + 5, x + 6, x + 7)

[never_inline]
def halves(a : vfloat16) : vfloat8 => a.lo + a.hi

[never_inline]
def store_half(var a : vfloat16&; b : vfloat8) {
    a.hi = b
}

[never_inline]
def boxed(v : vfloat8) : WideBox => WideBox(tag = 1, f8 = v, tail = 2)

[never_inline]
def through_array(n : int) : vfloat8 {
    var arr <- [for (i in range(n)); vfloat8(float(i))]
    var acc = vfloat8(0.0)
    for (v in arr) {
        acc = acc + v
    }
    return acc
}

[never_inline]
def with_block(a : vfloat8; blk : block<(x : vfloat8; n : int) : vfloat8>) : vfloat8 =>
    invoke(blk, a, 2) + a

[never_inline]
def with_function(fn : function<(a, b : vfloat8) : vfloat8>; a, b : vfloat8) : vfloat8 =>
    invoke(fn, a, b)

[export, pinvoke]
def wide_by_name() : vint8 => vint8(1)

[export]
def main() {
    let a = splat_and_poke(2.0)
    let b = vfloat8(4.0)
    let same = a
    print("arithmetic {arithmetic(a, b)}\n")
    print("integer {integer_arithmetic(vint16(6), vint16(3))}\n")
    print("negated {negated(vuint8(1u))}\n")
    var f16 : vfloat16
    for (i in range(16)) {
        f16[i] = float(i)
    }
    print("lane_sum {lane_sum(f16)}\n")
    print("per_lane {per_lane(10)}\n")
    print("equal {a == same} {a == b}\n")
    print("halves {halves(f16)}\n")
    store_half(f16, a)
    print("store_half {f16}\n")
    print("swizzle {a.s7531}\n")
    let box = boxed(a)
    print("boxed {box.tag} {box.f8} {box.tail}\n")
    print("array {through_array(5)}\n")
    g_wide_global = f16
    print("global {g_wide_global}\n")
    let k = 10.0
    let blocked = with_block(a) $(x : vfloat8; n : int) : vfloat8 {
        return x * vfloat8(float(n)) + vfloat8(k)
    }
    print("block {blocked}\n")
    print("function {with_function(@@arithmetic, a, b)}\n")
    let lam <- @(v : vint8; n : int) : vint8 => v * vint8(n) + vint8(int(k))
    print("lambda {invoke(lam, per_lane(1), 3)}\n")
    var refused = false
    try {
        unsafe(invoke_in_context(this_context(), "wide_by_name"))
    } recover {
        refused = true
    }
    print("by-name call refused {refused}\n")
}
