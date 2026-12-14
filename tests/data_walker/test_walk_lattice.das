options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require _dw_common

// Tests for DapiDataWalker — 16/8-bit type lattice leaves
//
// Covers: Float16, Half2/3/4/8/16/32, Short2/3/4/8/16/32,
//         UShort2/3/4/8/16/32, Byte2/3/4/8/16/32/64,
//         UByte2/3/4/8/16/32/64 dispatch to das-side walkers,
//         lattice fields inside structs, fixed/dynamic arrays of lattice
//         elements, and mutation through the by-ref leaf callbacks




// ============================================================
// Local data types
// ============================================================

struct LatticeStruct {
    h : float16
    hv : half4
    sv : short2
    bv : byte4
    ubv : ubyte16
}

struct WideLatticeStruct {
    tag : int
    b64 : byte64
    us16 : ushort16
    h32 : half32
    tail : int
}


// ============================================================
// Local walker classes
// ============================================================

// Overwrites lattice leaves through the by-ref callback
class LatticeMutator : DapiDataWalker {
    def override Half2(var value : half2&) : void {
        value = half2(9., 9.)
    }
    def override Byte4(var value : byte4&) : void {
        value = byte4(1, 2, 3, 4)
    }
    def override Byte64(var value : byte64&) : void {
        value[63] = int8(-7)
    }
    def override Half16(var value : half16&) : void {
        value[0] = 2.5h
    }
}


// ============================================================
// Standalone leaf dispatch
// ============================================================

[test(description = "the half, short and byte families of leaf types dispatch to the das-side walker callbacks")]
def test_walk_lattice_leaves(t : T?) { // nolint:STYLE038 - flat list of independent walker arms
    t |> run("half family") @(t : T?) {
        var walker = new LogWalker()
        var f16 = float16(1.5)
        var h2 = half2(1., 2.)
        var h3 = half3(1., 2., 3.)
        var h4 = half4(1., 2., 3., 4.)
        var h8 = half8(1., 2., 3., 4., 5., 6., 7., 8.)
        var expected = ""
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(f16), typeinfo rtti_typeinfo(f16))
                adapter |> walk_data(addr(h2), typeinfo rtti_typeinfo(h2))
                adapter |> walk_data(addr(h3), typeinfo rtti_typeinfo(h3))
                adapter |> walk_data(addr(h4), typeinfo rtti_typeinfo(h4))
                adapter |> walk_data(addr(h8), typeinfo rtti_typeinfo(h8))
            }
        }
        expected += "Float16:{f16}\n"
        expected += "Half2:{h2}\n"
        expected += "Half3:{h3}\n"
        expected += "Half4:{h4}\n"
        expected += "Half8:{h8}\n"
        t |> equal(walker.log, expected)
        unsafe { delete walker; }
    }
    t |> run("short family") @(t : T?) {
        var walker = new LogWalker()
        var s2 = short2(-1, 2)
        var s3 = short3(-1, 2, -3)
        var s4 = short4(-1, 2, -3, 4)
        var s8 = short8(-1, 2, -3, 4, -5, 6, -7, 8)
        var u2 = ushort2(1, 2)
        var u3 = ushort3(1, 2, 3)
        var u4 = ushort4(1, 2, 3, 4)
        var u8 = ushort8(1, 2, 3, 4, 5, 6, 7, 8)
        var expected = ""
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(s2), typeinfo rtti_typeinfo(s2))
                adapter |> walk_data(addr(s3), typeinfo rtti_typeinfo(s3))
                adapter |> walk_data(addr(s4), typeinfo rtti_typeinfo(s4))
                adapter |> walk_data(addr(s8), typeinfo rtti_typeinfo(s8))
                adapter |> walk_data(addr(u2), typeinfo rtti_typeinfo(u2))
                adapter |> walk_data(addr(u3), typeinfo rtti_typeinfo(u3))
                adapter |> walk_data(addr(u4), typeinfo rtti_typeinfo(u4))
                adapter |> walk_data(addr(u8), typeinfo rtti_typeinfo(u8))
            }
        }
        expected += "Short2:{s2}\n"
        expected += "Short3:{s3}\n"
        expected += "Short4:{s4}\n"
        expected += "Short8:{s8}\n"
        expected += "UShort2:{u2}\n"
        expected += "UShort3:{u3}\n"
        expected += "UShort4:{u4}\n"
        expected += "UShort8:{u8}\n"
        t |> equal(walker.log, expected)
        unsafe { delete walker; }
    }
    t |> run("byte family") @(t : T?) {
        var walker = new LogWalker()
        var b2 = byte2(-1, 2)
        var b3 = byte3(-1, 2, -3)
        var b4 = byte4(-1, 2, -3, 4)
        var b8 = byte8(-1, 2, -3, 4, -5, 6, -7, 8)
        var b16 = byte16(-1, 2, -3, 4, -5, 6, -7, 8, -9, 10, -11, 12, -13, 14, -15, 16)
        var ub2 = ubyte2(1, 2)
        var ub3 = ubyte3(1, 2, 3)
        var ub4 = ubyte4(1, 2, 3, 4)
        var ub8 = ubyte8(1, 2, 3, 4, 5, 6, 7, 8)
        var ub16 = ubyte16(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16)
        var expected = ""
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(b2), typeinfo rtti_typeinfo(b2))
                adapter |> walk_data(addr(b3), typeinfo rtti_typeinfo(b3))
                adapter |> walk_data(addr(b4), typeinfo rtti_typeinfo(b4))
                adapter |> walk_data(addr(b8), typeinfo rtti_typeinfo(b8))
                adapter |> walk_data(addr(b16), typeinfo rtti_typeinfo(b16))
                adapter |> walk_data(addr(ub2), typeinfo rtti_typeinfo(ub2))
                adapter |> walk_data(addr(ub3), typeinfo rtti_typeinfo(ub3))
                adapter |> walk_data(addr(ub4), typeinfo rtti_typeinfo(ub4))
                adapter |> walk_data(addr(ub8), typeinfo rtti_typeinfo(ub8))
                adapter |> walk_data(addr(ub16), typeinfo rtti_typeinfo(ub16))
            }
        }
        expected += "Byte2:{b2}\n"
        expected += "Byte3:{b3}\n"
        expected += "Byte4:{b4}\n"
        expected += "Byte8:{b8}\n"
        expected += "Byte16:{b16}\n"
        expected += "UByte2:{ub2}\n"
        expected += "UByte3:{ub3}\n"
        expected += "UByte4:{ub4}\n"
        expected += "UByte8:{ub8}\n"
        expected += "UByte16:{ub16}\n"
        t |> equal(walker.log, expected)
        unsafe { delete walker; }
    }
    t |> run("wide small-lane family") @(t : T?) {
        var walker = new LogWalker()
        var b32 = byte32(-3)
        var b64 = byte64(4)
        var ub32 = ubyte32(250u)
        var ub64 = ubyte64(6u)
        var s16 = short16(-300)
        var s32 = short32(8)
        var us16 = ushort16(65000u)
        var us32 = ushort32(10u)
        var h16 = half16(1.5)
        var h32 = half32(-2.0)
        b32[31] = int8(127)
        us32[0] = uint16(1)
        var expected = ""
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(b32), typeinfo rtti_typeinfo(b32))
                adapter |> walk_data(addr(b64), typeinfo rtti_typeinfo(b64))
                adapter |> walk_data(addr(ub32), typeinfo rtti_typeinfo(ub32))
                adapter |> walk_data(addr(ub64), typeinfo rtti_typeinfo(ub64))
                adapter |> walk_data(addr(s16), typeinfo rtti_typeinfo(s16))
                adapter |> walk_data(addr(s32), typeinfo rtti_typeinfo(s32))
                adapter |> walk_data(addr(us16), typeinfo rtti_typeinfo(us16))
                adapter |> walk_data(addr(us32), typeinfo rtti_typeinfo(us32))
                adapter |> walk_data(addr(h16), typeinfo rtti_typeinfo(h16))
                adapter |> walk_data(addr(h32), typeinfo rtti_typeinfo(h32))
            }
        }
        expected += "Byte32:{b32}\n"
        expected += "Byte64:{b64}\n"
        expected += "UByte32:{ub32}\n"
        expected += "UByte64:{ub64}\n"
        expected += "Short16:{s16}\n"
        expected += "Short32:{s32}\n"
        expected += "UShort16:{us16}\n"
        expected += "UShort32:{us32}\n"
        expected += "Half16:{h16}\n"
        expected += "Half32:{h32}\n"
        t |> equal(walker.log, expected)
        unsafe { delete walker; }
    }
}


// ============================================================
// Lattice fields inside a struct
// ============================================================

[test(description = "lattice-typed fields inside a struct are visited, the 32- and 64-lane ones and the fields after them too")]
def test_walk_lattice_struct(t : T?) {
    t |> run("struct with lattice fields") @(t : T?) {
        var walker = new LogWalker()
        var s = LatticeStruct(
            h = float16(1.5),
            hv = half4(1., 2., 3., 4.),
            sv = short2(-1, 2),
            bv = byte4(-1, 2, -3, 4),
            ubv = ubyte16(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(s)), typeinfo rtti_typeinfo(s))
        }
        t |> equal(find(walker.log, "beforeStruct:LatticeStruct") != -1, true)
        t |> equal(find(walker.log, "Float16:{s.h}") != -1, true)
        t |> equal(find(walker.log, "Half4:{s.hv}") != -1, true)
        t |> equal(find(walker.log, "Short2:{s.sv}") != -1, true)
        t |> equal(find(walker.log, "Byte4:{s.bv}") != -1, true)
        t |> equal(find(walker.log, "UByte16:{s.ubv}") != -1, true)
        t |> equal(find(walker.log, "afterStruct:LatticeStruct") != -1, true)
        unsafe { delete walker; }
    }
    t |> run("struct with wide small-lane fields") @(t : T?) {
        var walker = new LogWalker()
        var s = WideLatticeStruct(tag = 5, b64 = byte64(-1), us16 = ushort16(2u), h32 = half32(0.5),
                                  tail = 7)
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(s)), typeinfo rtti_typeinfo(s))
        }
        t |> equal(find(walker.log, "Int:5") != -1, true)
        t |> equal(find(walker.log, "Byte64:{s.b64}") != -1, true)
        t |> equal(find(walker.log, "UShort16:{s.us16}") != -1, true)
        t |> equal(find(walker.log, "Half32:{s.h32}") != -1, true)
        t |> equal(find(walker.log, "Int:7") != -1, true)
        unsafe { delete walker; }
    }
}


// ============================================================
// Arrays of lattice elements
// ============================================================

[test(description = "fixed and dynamic arrays of lattice elements are visited element by element")]
def test_walk_lattice_arrays(t : T?) {
    t |> run("fixed array of half4") @(t : T?) {
        var walker = new LogWalker()
        var a : half4[2]
        a[0] = half4(1., 2., 3., 4.)
        a[1] = half4(5., 6., 7., 8.)
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(a)), typeinfo rtti_typeinfo(a))
        }
        t |> equal(find(walker.log, "beforeDim") != -1, true)
        t |> equal(find(walker.log, "Half4:{a[0]}") != -1, true)
        t |> equal(find(walker.log, "Half4:{a[1]}") != -1, true)
        t |> equal(find(walker.log, "afterDim") != -1, true)
        unsafe { delete walker; }
    }
    t |> run("dynamic array of byte4") @(t : T?) {
        var walker = new LogWalker()
        var arr = [byte4(1, 2, 3, 4), byte4(5, 6, 7, 8)]
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(arr)), typeinfo rtti_typeinfo(arr))
        }
        t |> equal(find(walker.log, "beforeArray") != -1, true)
        t |> equal(find(walker.log, "Byte4:{arr[0]}") != -1, true)
        t |> equal(find(walker.log, "Byte4:{arr[1]}") != -1, true)
        t |> equal(find(walker.log, "afterArray") != -1, true)
        delete arr
        unsafe { delete walker; }
    }
}


// ============================================================
// Mutation through by-ref leaves
// ============================================================

[test(description = "by-ref lattice leaf callbacks overwrite half2, byte4, byte64 and half16 values in place, and a wide leaf's write touches only the lane it names")]
def test_walk_lattice_mutation(t : T?) {
    t |> run("mutate half2 and byte4") @(t : T?) {
        var walker = new LatticeMutator()
        var h = half2(1., 2.)
        var b = byte4(9, 9, 9, 9)
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(h), typeinfo rtti_typeinfo(h))
                adapter |> walk_data(addr(b), typeinfo rtti_typeinfo(b))
            }
        }
        t |> equal(h == half2(9., 9.), true)
        t |> equal(b == byte4(1, 2, 3, 4), true)
        unsafe { delete walker; }
    }
    t |> run("mutate byte64 and half16") @(t : T?) {
        var walker = new LatticeMutator()
        var b = byte64(9)
        var h = half16(1.0)
        make_data_walker(walker) $(adapter) {
            unsafe {
                adapter |> walk_data(addr(b), typeinfo rtti_typeinfo(b))
                adapter |> walk_data(addr(h), typeinfo rtti_typeinfo(h))
            }
        }
        for (i in range(63)) {
            t |> equal(int(b[i]), 9)
        }
        t |> equal(int(b[63]), -7)
        t |> equal(float(h[0]), 2.5)
        for (i in range(1, 16)) {
            t |> equal(float(h[i]), 1.0)
        }
        unsafe { delete walker; }
    }
}

// Tests for DapiDataWalker — in-place mutation via walker callbacks
//
// Covers: mutate scalars, mutate struct fields, mutate array elements,
//         mutate strings in nested structs and arrays




// ============================================================
// Local walker classes for mutation tests
// ============================================================

// Doubles every int and float encountered
class Doubler : DapiDataWalker {
    def override Int(var value : int&) : void {
        value *= 2
    }
    def override Float(var value : float&) : void {
        value *= 2.0
    }
}

// Converts all strings to upper case
class StringUpperWalker : DapiDataWalker {
    def override String(var value : string&) : void {
        value = to_upper(value)
    }
}


// ============================================================
// Tests
// ============================================================

[test(description = "walker callbacks mutate ints and floats in place in scalars, struct fields and array elements")]
def test_mutation(t : T?) {
    t |> run("mutate scalar int") @(t : T?) {
        var walker = new Doubler()
        var x = 21
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(x)), typeinfo rtti_typeinfo(x))
        }
        t |> equal(x, 42)
        unsafe { delete walker; }
    }
    t |> run("mutate struct fields") @(t : T?) {
        var walker = new Doubler()
        var s = SimpleStruct(x = 5, y = 1.5)
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(s)), typeinfo rtti_typeinfo(s))
        }
        t |> equal(s.x, 10)
        t |> equal(s.y, 3.0)
        unsafe { delete walker; }
    }
    t |> run("mutate array elements") @(t : T?) {
        var walker = new Doubler()
        var arr = [1, 2, 3]
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(arr)), typeinfo rtti_typeinfo(arr))
        }
        t |> equal(arr[0], 2)
        t |> equal(arr[1], 4)
        t |> equal(arr[2], 6)
        unsafe { delete walker; }
    }
}


[test(description = "walker callbacks mutate strings nested in a struct and in an array")]
def test_mutate_nested(t : T?) {
    t |> run("mutate strings in struct") @(t : T?) {
        var walker = new StringUpperWalker()
        var s = NestedStruct(inner = SimpleStruct(x = 1, y = 2.0), tag = "hello")
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(s)), typeinfo rtti_typeinfo(s))
        }
        t |> equal(s.tag, "HELLO")
        unsafe { delete walker; }
    }
    t |> run("mutate strings in array") @(t : T?) {
        var walker = new StringUpperWalker()
        var arr = ["abc", "def"]
        make_data_walker(walker) $(adapter) {
            adapter |> walk_data(unsafe(addr(arr)), typeinfo rtti_typeinfo(arr))
        }
        t |> equal(arr[0], "ABC")
        t |> equal(arr[1], "DEF")
        unsafe { delete walker; }
    }
}
