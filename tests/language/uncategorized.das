options gen2

require UnitTest
require dastest/testing_boost public

[test(description = "testCallLine reports the source line of its own call site (0 under AOT)")]
def test_line_info(t : T?) {
    let line = testCallLine()
    t |> success(line == 8 || line == 0) // 0 with aot
}

struct AsFoo {
    a : int
}

struct AsBar {
    foo : AsFoo
}

struct AsCar {
    bar : AsBar
}

[test(description = "assume names an alias for a nested field path, and writing through the alias writes the original field")]
def test_assume(t : T?) {
    var car : AsCar
    car.bar.foo.a = 1
    assume cbf = car.bar.foo
    t |> equal(cbf.a, 1)
    assume cbfa = cbf.a
    t |> equal(cbfa, 1)
    cbfa ++
    t |> equal(car.bar.foo.a, 2)
}

struct MyStruct {
    a : int8
    @safe_when_uninitialized b : SomeDummyType   // { int; float }
}

[test(description = "a struct holding a bound dummy handled type gets that type's C++ size and alignment")]
def test_dummy(t : T?) {
    t |> equal(typeinfo sizeof(type<MyStruct>), 12)
    t |> equal(typeinfo alignof(type<MyStruct>), 4)
}

// no gc, no debugger: the program carries no frame positions and the intrinsic says so
[test(description = "frame_position returns 0 when the program carries neither gc nor debugger frame positions")]
def test_frame_position_nogc(t : T?) {
    t |> run("frame_position is 0 without positions") @(t : T?) {
        t |> equal(frame_position(), 0)
    }
}

[safe_when_uninitialized]
struct AAA {
    x : int = 1
    y : int = 1
}

[test(description = "trailing commas and line breaks parse in array, struct-initializer and table literals, nested empty blocks and lambda-holding tables")]
def test_trailing_delimiters(t : T?) {  // nolint:STYLE038 - flat list of independent test arms
    t |> run("int array literals") @(t : T?) {
        let i0 <- fixed_array(1, 2, 1)
        t |> equal(i0[0], 1)
        t |> equal(i0[1], 2)
        let i1 <- fixed_array<int>(1, 2, 1)
        t |> equal(i1[0], 1)
        let i2 <- fixed_array<int>(1, 2, 1)
        t |> equal(i2[2], 1)
        let i3 <- [1, 2]
        t |> equal(length(i3), 2)
        let i4 <- [1]
        t |> equal(length(i4), 1)
        let i5 <- [1]
        t |> equal(i5[0], 1)
        // nested indexing
        let x = i0[i1[i2[0]]]
        t |> equal(x, 1)
    }
    t |> run("structure initializer trailing commas") @(t : T?) {
        let a <- [
            AAA(x=1, y=2),
            AAA(x=3, y=4),
        ]
        t |> equal(a[0].x, 1)
        t |> equal(a[1].x, 3)
        let b <- [
            AAA(x=1, y=2),
            AAA(x=3, y=4),
        ]
        t |> equal(b[0].y, 2)
        t |> equal(b[1].y, 4)
        let ad <- [AAA(
            x = 1, y = 2), AAA(
            x = 3, y = 4)]
        t |> equal(ad[0].x, 1)
        t |> equal(ad[1].x, 3)
        let c <- AAA(
            x = 1,
            y = 2)
        t |> equal(c.x, 1)
        t |> equal(c.y, 2)
        let e <- [AAA(x=111, y=222), AAA(x=333, y=444)]
        t |> equal(e[1].y, 444)
        let f <- [AAA(x=111, y=222), AAA(x=333, y=444)]
        t |> equal(f[1].y, 444)
    }
    t |> run("table literal trailing commas") @(t : T?) {
        let t0 <- {
            1 => 111,
            2 => 222}
        t |> equal(t0?[1] ?? 0, 111)
        t |> equal(t0?[2] ?? 0, 222)
    }
    t |> run("block syntax") @(t : T?) {
        // various block forms should compile without errors
        ${}
        ${
        }
        ${; }
        ${ ${}; }
        ${ ${}; }
        ${ ${}; }
        ${ ${ ${}; }
        }
        ${feint(""); }
        {feint(""); }
    }
    t |> run("mixed blocks with lambdas") @(t : T?) {
        let a0 <- { 1 => @(a : string) { feint(a); } }
        t |> equal(length(a0), 1)
        let a2 <- { 1 => @(a : string) { let a3 <- { 1 => @(aa : string) { feint(aa); } }; } }
        t |> equal(length(a2), 1)
    }
    t |> run("copy move return") @(t : T?) {
        let tr = addBar_helper(newFoo_helper(), newFoo_helper())
        t |> equal(tr, 2)
        let z <- joinSeq_helper(makeSeq_helper(0, 4), makeSeq_helper(5, 9))
        t |> equal(length(z), 10)
        for (i in range(10)) {
            t |> equal(z[i], i)
        }
    }
}

struct FooCMR {
    bar : int
}

def newFoo_helper() {
    var f : FooCMR
    f.bar = 1
    return f
}

def addBar_helper(a, b : FooCMR) => a.bar + b.bar

def makeSeq_helper(var base : int; max : int) {
    var a : array<int>
    resize(a, max + 1 - base)
    for (el in a) {
        el = base++
    }
    return <- a
}

def joinSeq_helper(l : array<int>; r : array<int>) {
    var a : array<int>
    reserve(a, length(l) + length(r))
    a |> push_from(l, r)
    return <- a
}

struct WidenedTexel {
    pad : int
    color : uint8
    depth : int8
    height : uint16
    slope : int16
}

def widened_color_of(texel : WidenedTexel) : int => int(texel.color)

def widened_depth_of(texel : WidenedTexel) : uint => uint(texel.depth)

[test(description = "a small int read from a loop variable, a field of a loop variable, a reference local, a local and an argument field widens the same way under an int and a uint cast")]
def test_widened_small_int_reads(t : T?) {
    var bytes <- [250u8, 1u8, 2u8]
    var chars <- [int8(-2), int8(1), int8(2)]
    var int_sum = 0
    var uint_sum = 0u
    for (c in bytes) {
        int_sum += int(c)
        uint_sum += uint(c)
    }
    t |> equal(int_sum, 253)
    t |> equal(uint_sum, 253u)
    int_sum = 0
    uint_sum = 0u
    for (c in chars) {
        int_sum += int(c)
        uint_sum += uint(c)
    }
    t |> equal(int_sum, 1)
    t |> equal(uint_sum, 1u)
    var texels <- [WidenedTexel(color = 201u8, depth = int8(-3), height = uint16(65001),
        slope = int16(-400))]
    for (texel in texels) {
        t |> equal(int(texel.color), 201)
        t |> equal(uint(texel.depth), 0xfffffffd)
        t |> equal(int(texel.height), 65001)
        t |> equal(int(texel.slope), -400)
        t |> equal(uint(texel.slope), 0xfffffe70)
    }
    unsafe {
        let texel & = texels[0]
        t |> equal(int(texel.depth), -3)
        t |> equal(uint(texel.height), 65001u)
    }
    let local_texel = WidenedTexel(color = 202u8, depth = int8(-4))
    t |> equal(int(local_texel.color), 202)
    t |> equal(int(local_texel.depth), -4)
    t |> equal(widened_color_of(local_texel), 202)
    t |> equal(widened_depth_of(local_texel), 0xfffffffc)
    var small = 255u8
    small = uint8(int(small) - 1)
    t |> equal(int(small), 254)
}

struct WidenedHolder {
    bytes : array<uint8>
}

[test(description = "a small int read that stays on a plain node, an array reached through a pointer field, still widens under an int and a uint cast")]
def test_widened_small_int_plain_read(t : T?) {
    var holder = new WidenedHolder()
    holder.bytes |> resize(4)
    for (i in range(4)) {
        holder.bytes[i] = uint8(250 + i)
    }
    var int_sum = 0
    var uint_sum = 0u
    for (i in range(4)) {
        int_sum += int(holder.bytes[i])
        uint_sum += uint(holder.bytes[3 - i])
    }
    t |> equal(int_sum, 1006)
    t |> equal(uint_sum, 1006u)
    unsafe {
        delete holder
    }
}

struct DebugPair {
    a : int
    b : float
}

[test(description = "debug yields its argument: a scalar, a string and a struct each read back the value that went in")]
def test_debug_yields_its_argument(t : T?) {
    var n = 5
    let scalar = debug(n, "scalar=")
    t |> equal(scalar, 5)
    let text = debug("abc")
    t |> equal(text, "abc")
    let pair = debug(DebugPair(a = 7, b = 2.5))
    t |> equal(pair.a, 7)
    t |> equal(pair.b, 2.5)
}

var g_fold_probe = 0

[never_inline]
def ten_over(x : int) : int => 10 / x

def unbounded_fast(n : int) : int => n < 0 ? 0 : unbounded_fast(n + 1)

[never_inline]
def folds_unbounded_fast : int => unbounded_fast(1)

[test(description = "with no max_fast_call_depth, a constant call to an unbounded fastcall recursion compiles, and a pure constant call that panics compiles and panics at run time")]
def test_folding_cap_stays_in_folding(t : T?) {
    t |> success(@@folds_unbounded_fast != null)
    g_fold_probe = 0
    let why = panic_text() $ {
        g_fold_probe = ten_over(0)
    }
    t |> success(why != "", "10 / 0 must panic at run time")
}

struct SwapPod {
    a : int
    b : float
}

[test(description = "swap exchanges two ints, two pointers, two pod structs and two elements of a fixed array, and exchanges two arrays without copying their data")]
def test_swap_pod_and_owner(t : T?) {
    var a = 1
    var b = 2
    swap(a, b)
    t |> equal(a, 2)
    t |> equal(b, 1)
    var pa = unsafe(addr(a))
    var pb = unsafe(addr(b))
    swap(pa, pb)
    t |> equal(*pa, 1)
    t |> equal(*pb, 2)
    var p = SwapPod(a = 1, b = 2.0)
    var q = SwapPod(a = 3, b = 4.0)
    swap(p, q)
    t |> equal(p.a, 3)
    t |> equal(p.b, 4.0)
    t |> equal(q.a, 1)
    t |> equal(q.b, 2.0)
    var dim = fixed_array(1, 2, 3)
    swap(dim[0], dim[2])
    t |> equal(dim[0], 3)
    t |> equal(dim[2], 1)
    var u <- [1, 2, 3]
    var v <- [4]
    let data = unsafe(addr(u[0]))
    swap(u, v)
    t |> equal(length(u), 1)
    t |> equal(length(v), 3)
    t |> success(unsafe(addr(v[0])) == data, "the array's data moved with it")
}

struct LateInner {
    x : typedecl(late_value)
}

struct LateOuter {
    a : LateInner
    b : int
}

var late_value = 42

[test(description = "fields after a nested typedecl field resolved from a later global do not overlap it")]
def test_nested_typedecl_field_layout(t : T?) {
    var obj : LateOuter
    obj.a.x = 12
    obj.b = 34
    t |> equal(obj.a.x, 12)
    t |> equal(obj.b, 34)
}

[test(description = "a one-line block inside a string interpolation compiles")]
def test_block_inside_an_interpolation(t : T?) {
    t |> equal("{invoke($ { return 1 })}", "1")
    t |> equal("<{invoke($ { let a = 2; return a * 2 }):03d}>", "<004>")
}
