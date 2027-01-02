options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require UnitTest
require dastest/testing_boost public
require daslib/safe_addr

struct TestStruct {
    x : int = 10
    y : int = 20
}

[test(description = "new with named fields or with defaults builds the struct, and field reads and writes through the pointer auto-dereference it")]
def test_new_and_fields(t : T?) {
    t |> run("new with fields") @(t : T?) {
        var p = new TestStruct(x = 5, y = 7)
        t |> equal(p.x, 5)
        t |> equal(p.y, 7)
        unsafe {
            delete p
        }
    }
    t |> run("new default") @(t : T?) {
        var p = new TestStruct()
        t |> equal(p.x, 10)
        t |> equal(p.y, 20)
        unsafe {
            delete p
        }
    }
    t |> run("auto-deref field access") @(t : T?) {
        unsafe {
            var inscope p = new TestStruct(x = 42, y = 99)
            // p.x auto-dereferences the pointer — no -> needed
            t |> equal(p.x, 42)
            t |> equal(p.y, 99)
        }
    }
    t |> run("modify through pointer") @(t : T?) {
        unsafe {
            var inscope p = new TestStruct(x = 1, y = 2)
            p.x = 100
            p.y = 200
            t |> equal(p.x, 100)
            t |> equal(p.y, 200)
        }
    }
}

[test(description = "addr of a local or of a struct field yields a pointer whose * and deref read and write the original variable")]
def test_addr_and_deref(t : T?) {
    t |> run("addr and deref") @(t : T?) {
        var x = 42
        var p = unsafe(addr(x))
        t |> equal(*p, 42)
        t |> equal(deref(p), 42)
    }
    t |> run("modify through addr") @(t : T?) {
        var x = 10
        var p = unsafe(addr(x))
        *p = 99
        t |> equal(x, 99)
    }
    t |> run("addr of struct field") @(t : T?) {
        var s = TestStruct(x = 7, y = 8)
        var px = unsafe(addr(s.x))
        t |> equal(*px, 7)
        *px = 77
        t |> equal(s.x, 77)
    }
}

[test(description = "safe_addr of a local yields a temporary pointer that reads and writes the local")]
def test_safe_addr(t : T?) {
    t |> run("safe_addr local") @(t : T?) {
        var a = 55
        var pa = safe_addr(a)       // returns int?# (temporary pointer)
        t |> equal(*pa, 55)
    }
    t |> run("safe_addr modify") @(t : T?) {
        var b = 10
        var pb = safe_addr(b)
        *pb = 20
        t |> equal(b, 20)
    }
}

[test(description = "a default-initialized pointer equals null and the address of a local does not")]
def test_null_pointer(t : T?) {
    t |> run("null default") @(t : T?) {
        var p : int?
        t |> equal(p == null, true)
        t |> equal(p != null, false)
    }
    t |> run("non-null check") @(t : T?) {
        var x = 42
        var p = unsafe(addr(x))
        t |> equal(p != null, true)
        t |> equal(p == null, false)
    }
    t |> run("null deref requires unsafe") @(t : T?) {
        // Dereferencing null requires unsafe — we just verify null state
        var p : int?
        t |> equal(p == null, true)
    }
}

[test(description = "?. with ?? reads the field through a valid pointer and yields the fallback through a null pointer")]
def test_safe_navigation(t : T?) {
    t |> run("?. on valid pointer") @(t : T?) {
        unsafe {
            var inscope p = new TestStruct(x = 42, y = 99)
            t |> equal(p?.x ?? -1, 42)
            t |> equal(p?.y ?? -1, 99)
        }
    }
    t |> run("?. on null pointer") @(t : T?) {
        var p : TestStruct?
        t |> equal(p?.x ?? -1, -1)
        t |> equal(p?.y ?? -1, -1)
    }
    t |> run("?? null coalescing on int?") @(t : T?) {
        var x = 42
        var p = unsafe(addr(x))
        var q : int?
        if (p != null) {
            t |> equal(*p, 42)
        }
        t |> equal(q == null, true)
    }
}

[test(description = "indexing a pointer to an array element reads and writes the elements at each offset")]
def test_pointer_indexing(t : T?) {
    t |> run("index into array via pointer") @(t : T?) {
        var arr <- [10, 20, 30, 40, 50]
        unsafe {
            var p = addr(arr[0])
            t |> equal(p[0], 10)
            t |> equal(p[1], 20)
            t |> equal(p[2], 30)
            t |> equal(p[3], 40)
            t |> equal(p[4], 50)
        }
    }
    t |> run("write through pointer index") @(t : T?) {
        var arr <- [1, 2, 3]
        unsafe {
            var p = addr(arr[0])
            p[1] = 99
        }
        t |> equal(arr[1], 99)
    }
}

[test(description = "++ and += on a pointer advance it over array elements one element per step, and unsafe(...) around a single ++ or -- is enough to allow it")]
def test_pointer_arithmetic(t : T?) {
    t |> run("unsafe(...) around one ++ or --") @(t : T?) {
        var arr <- [10, 20, 30, 40, 50]
        var p = unsafe(addr(arr[0]))
        unsafe(p++)
        t |> equal(*p, 20)
        unsafe(++ p)
        t |> equal(*p, 30)
        unsafe(p--)
        t |> equal(*p, 20)
        unsafe(-- p)
        t |> equal(*p, 10)
    }
    t |> run("pointer increment") @(t : T?) {
        var arr <- [10, 20, 30, 40, 50]
        unsafe {
            var p = addr(arr[0])
            t |> equal(*p, 10)
            ++ p
            t |> equal(*p, 20)
            ++ p
            t |> equal(*p, 30)
        }
    }
    t |> run("pointer += N") @(t : T?) {
        var arr <- [10, 20, 30, 40, 50]
        unsafe {
            var p = addr(arr[0])
            p += 3
            t |> equal(*p, 40)
            p += 1
            t |> equal(*p, 50)
        }
    }
}

[test(description = "intptr is non-zero and stable for one pointer and differs between two, and for a function or a lambda it is the handle a void pointer reinterpret reads")]
def test_intptr(t : T?) {
    t |> run("intptr non-zero") @(t : T?) {
        var x = 42
        var p = unsafe(addr(x))
        let address = intptr(p)
        t |> equal(address != 0ul, true)
    }
    t |> run("intptr same pointer same value") @(t : T?) {
        var x = 42
        var p = unsafe(addr(x))
        t |> equal(intptr(p), intptr(p))
    }
    t |> run("intptr different pointers differ") @(t : T?) {
        var x = 1
        var y = 2
        unsafe {
            var px = addr(x)
            var py = addr(y)
            t |> equal(intptr(px) != intptr(py), true)
        }
    }
    t |> run("intptr of a function value is its handle, whatever spelling carries it") @(t : T?) {
        let typed_slot : function<(a : int) : int> = @@ip_twice
        t |> equal(intptr(typed_slot) != 0ul, true, "a function handle is not null")
        t |> equal(intptr(@@ip_twice), intptr(typed_slot),
                   "the direct and the typed spelling agree")
        unsafe {
            t |> equal(intptr(@@ip_twice), intptr(reinterpret<void?>(@@ip_twice)),
                       "the handle is the address the pointer overload reads")
        }
        t |> equal(intptr(@@ip_twice) != intptr(@@ip_thrice), true,
                   "two functions do not share a handle")
    }
    t |> run("intptr of a lambda value is its capture address") @(t : T?) {
        let lam <- @(a : int) : int { return a + 1 }
        let other_lam <- @(a : int) : int { return a + 2 }
        t |> equal(intptr(lam) != 0ul, true, "a lambda handle is not null")
        t |> equal(intptr(lam), intptr(unsafe(reinterpret<void?>(lam))),
                   "the handle is the capture pointer")
        t |> equal(intptr(lam) != intptr(other_lam), true, "two lambdas do not share a handle")
    }
}

def ip_twice(a : int) : int => a * 2

def ip_thrice(a : int) : int => a * 3

[test(description = "reinterpret of float 1.0 to int gives the IEEE-754 bits 0x3F800000, and reinterpret back restores 1.0")]
def test_reinterpret(t : T?) {
    t |> run("float to int roundtrip") @(t : T?) {
        unsafe {
            let f = 1.0
            let bits = reinterpret<int>(f)
            t |> equal(bits, int(0x3F800000))       // IEEE 754 for 1.0
            let back = reinterpret<float>(bits)
            t |> equal(back, 1.0)
        }
    }
}

[test(description = "an int pointer reinterpreted to void? and back still reads the original value")]
def test_void_pointer(t : T?) {
    t |> run("roundtrip through void?") @(t : T?) {
        var x = 42
        unsafe {
            var p = addr(x)
            var vp : void? = reinterpret<void?>(p)
            var p2 = reinterpret<int?>(vp)
            t |> equal(*p2, 42)
        }
    }
}

[test(description = "delete frees a pointer and sets it to null, and a var inscope pointer is freed at scope exit")]
def test_delete(t : T?) {
    t |> run("delete sets null") @(t : T?) {
        var p = new TestStruct(x = 1, y = 2)
        t |> equal(p != null, true)
        unsafe {
            delete p
        }
        t |> equal(p == null, true)
    }
    t |> run("var inscope auto-deletes") @(t : T?) {
        // var inscope p = new ... — p is deleted at scope exit
        // We just verify it works without crash
        unsafe {
            var inscope p = new TestStruct(x = 5, y = 6)
            t |> equal(p.x, 5)
        }
    }
    t |> run("delete and var inscope take a pointer to a const handled type") @(t : T?) {
        unsafe {
            var p : FancyClass const? = new FancyClass()
            delete p
            t |> equal(p == null, true)
            var inscope q : FancyClass const? = new FancyClass()
            t |> equal(q.value, 13)
        }
    }
}

def pa_test_signed(t : T?; dummy : auto(TT)) {
    unsafe {
        var zero = TT(0); zero--; zero++
        var one = TT(1); one--; one++
        var two = TT(2); two--; two++
        var three = TT(3); three--; three++
        var neg_one = TT(-1); neg_one--; neg_one++
        var a <- fixed_array<int>(0, 1, 2, 3)
        var pA = addr(a[1])
        t |> equal(*pA, 1)
        pA++
        t |> equal(*pA, 2)
        pA--
        t |> equal(*pA, 1)
        t |> equal(pA[zero], 1)
        t |> equal(pA[one], 2)
        t |> equal(pA[neg_one], 0)
        pA += two
        t |> equal(*pA, 3)
        pA -= three
        t |> equal(*pA, 0)
        t |> equal(*(pA + two), 2)
        pA += 2
        t |> equal(*(pA - one), 1)
    }
}

def pa_test_unsigned(t : T?; dummy : auto(TT)) {
    unsafe {
        var zero = TT(0); zero--; zero++
        var one = TT(1); one--; one++
        var two = TT(2); two--; two++
        var three = TT(3); three--; three++
        var a <- fixed_array<int>(0, 1, 2, 3)
        var pA = addr(a[1])
        t |> equal(*pA, 1)
        pA++
        t |> equal(*pA, 2)
        pA--
        t |> equal(*pA, 1)
        t |> equal(pA[zero], 1)
        t |> equal(pA[one], 2)
        pA += two
        t |> equal(*pA, 3)
        pA -= three
        t |> equal(*pA, 0)
        t |> equal(*(pA + two), 2)
        pA += 2
        t |> equal(*(pA - one), 1)
    }
}

[test(description = "pointer ++, --, +=, -=, + and - and indexing step by whole elements for int, int64, uint and uint64 offsets alike, negative signed offsets included")]
def test_ptr_arithmetic(t : T?) {
    t |> run("signed int pointer arithmetic") @(t : T?) {
        pa_test_signed(t, type<int>)
    }
    t |> run("signed int64 pointer arithmetic") @(t : T?) {
        pa_test_signed(t, type<int64>)
    }
    t |> run("unsigned uint pointer arithmetic") @(t : T?) {
        pa_test_unsigned(t, type<uint>)
    }
    t |> run("unsigned uint64 pointer arithmetic") @(t : T?) {
        pa_test_unsigned(t, type<uint64>)
    }
}

def pa_test_minus_on_a_temporary(t : T?; dummy : auto(TT)) {
    var one = TT(1); one--; one++
    var three = TT(3); three--; three++
    var a <- fixed_array<int>(0, 1, 2, 3)
    unsafe {
        t |> equal(*(addr(a[3]) - three), 0)
        t |> equal(*((addr(a[0]) + three) - one), 2)
    }
}

[test(description = "ptr - n takes a pointer that is not a variable - an addr() result or a ptr + n sum - for int, int64, uint and uint64 offsets, as ptr + n does")]
def test_ptr_minus_on_a_temporary(t : T?) {
    pa_test_minus_on_a_temporary(t, type<int>)
    pa_test_minus_on_a_temporary(t, type<int64>)
    pa_test_minus_on_a_temporary(t, type<uint>)
    pa_test_minus_on_a_temporary(t, type<uint64>)
}

def pi_fn_with_default_null_ptr(var a : int? implicit = default<int?>) {
    var b : int
    a ?? b = 2
}

[test(description = "a pointer to a fixed array element derefs and indexes every element, and a null default pointer argument takes the ?? fallback without a crash")]
def test_ptr_index(t : T?) {
    t |> run("pointer deref and index") @(t : T?) {
        let tf = fixed_array<int>(1, 2, 3, 4, 5)
        unsafe {
            let pt = addr(tf[0])
            t |> equal(deref(pt), 1)
            t |> equal(pt[0], 1)
            t |> equal(pt[1], 2)
            t |> equal(pt[2], 3)
            t |> equal(pt[3], 4)
            t |> equal(pt[4], 5)
        }
    }
    t |> run("default null pointer argument") @(t : T?) {
        pi_fn_with_default_null_ptr()
        t |> success(true)
    }
}

struct SpaFoo {
    a, b : int
}

[test(description = "?[] on an int pointer writes and reads the element at the offset when the pointer is non-null and takes the ?? fallback when it is null")]
def test_ptr_safe_at_int(t : T?) {
    t |> run("int pointer safe at - non null") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        var dummy = 0
        unsafe(p?[0]) ?? dummy = 1
        t |> equal(ar[0], 1)
        t |> equal(dummy, 0)
    }
    t |> run("int pointer safe at - offset") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        var dummy = 0
        unsafe(p?[2]) ?? dummy = 42
        t |> equal(ar[2], 42)
        t |> equal(dummy, 0)
    }
    t |> run("int pointer safe at - null") @(t : T?) {
        var p : int?
        var dummy = 0
        unsafe(p?[0]) ?? dummy = 99
        t |> equal(dummy, 99)
    }
    t |> run("int pointer safe at - null with offset") @(t : T?) {
        var p : int?
        var dummy = 0
        unsafe(p?[5]) ?? dummy = 77
        t |> equal(dummy, 77)
    }
    t |> run("int pointer safe at - read value") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        let val = unsafe(p?[1]) ?? 0
        t |> equal(val, 20)
    }
    t |> run("int pointer safe at - read null") @(t : T?) {
        var p : int?
        let val = unsafe(p?[0]) ?? 42
        t |> equal(val, 42)
    }
}

[test(description = "?[] on a pointer with a uint index reads the element when non-null and the ?? fallback when null")]
def test_ptr_safe_at_uint_index(t : T?) {
    t |> run("pointer safe at uint index - non null") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        let val = unsafe(p?[1u]) ?? 0
        t |> equal(val, 20)
    }
    t |> run("pointer safe at uint index - null") @(t : T?) {
        var p : int?
        let val = unsafe(p?[0u]) ?? 42
        t |> equal(val, 42)
    }
}

[test(description = "?[] on a pointer with an int64 index reads the element when non-null and the ?? fallback when null")]
def test_ptr_safe_at_int64_index(t : T?) {
    t |> run("pointer safe at int64 index - non null") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        let val = unsafe(p?[2l]) ?? 0
        t |> equal(val, 30)
    }
    t |> run("pointer safe at int64 index - null") @(t : T?) {
        var p : int?
        let val = unsafe(p?[0l]) ?? 42
        t |> equal(val, 42)
    }
}

[test(description = "?[] on a pointer with a uint64 index reads the element when non-null and the ?? fallback when null")]
def test_ptr_safe_at_uint64_index(t : T?) {
    t |> run("pointer safe at uint64 index - non null") @(t : T?) {
        var ar = fixed_array(10, 20, 30)
        var p : int? = unsafe(addr(ar[0]))
        let val = unsafe(p?[1ul]) ?? 0
        t |> equal(val, 20)
    }
    t |> run("pointer safe at uint64 index - null") @(t : T?) {
        var p : int?
        let val = unsafe(p?[0ul]) ?? 42
        t |> equal(val, 42)
    }
}

[test(description = "?[] on a struct pointer returns the whole element when non-null and the fallback struct when null")]
def test_ptr_safe_at_struct(t : T?) {
    t |> run("struct pointer safe at - non null") @(t : T?) {
        var ar = fixed_array(SpaFoo(a = 1, b = 2), SpaFoo(a = 3, b = 4))
        var p : SpaFoo? = unsafe(addr(ar[0]))
        let dummy = SpaFoo()
        let val = unsafe(p?[1]) ?? dummy
        t |> equal(val.a, 3)
        t |> equal(val.b, 4)
    }
    t |> run("struct pointer safe at - null") @(t : T?) {
        var p : SpaFoo?
        let dummy = SpaFoo(a = 99, b = 88)
        let val = unsafe(p?[0]) ?? dummy
        t |> equal(val.a, 99)
        t |> equal(val.b, 88)
    }
}

[test(description = "?[] on a pointer to pointers returns the stored pointer when non-null and the null fallback when null")]
def test_ptr_safe_at_ptr_to_ptr(t : T?) {
    t |> run("pointer to pointer safe at - non null") @(t : T?) {
        var a = 10
        var b = 20
        var ptrs = fixed_array(unsafe(addr(a)), unsafe(addr(b)))
        var pp : int ?? = unsafe(addr(ptrs[0]))
        var dummy : int?
        let val = unsafe(pp?[1]) ?? dummy
        t |> success(val != null)
        t |> equal(deref(val), 20)
    }
    t |> run("pointer to pointer safe at - null") @(t : T?) {
        var pp : int ??
        var dummy : int?
        let val = unsafe(pp?[0]) ?? dummy
        t |> success(val == null)
    }
}

[test(description = "deref of a pointer returned by a bound C++ function prints its pointee inside string interpolation")]
def test_deref_ptr_fun(t : T?) {
    feint("{deref(getPtr())}")
    t |> equal("{deref(getPtr())}", "0")
}

[test(description = "addr<float?> of a float3 reinterprets its address, so indexing the result reads the components")]
def test_addr_cast_basic(t : T?) {
    var v = float3(1., 2., 3.)
    unsafe {
        t |> equal(addr<float?>(v)[1], 2.0)
    }
}

[test(description = "one expression-form unsafe covers both the addr and the reinterpret of addr<uint8?>, and a write through the result lands in the buffer")]
def test_addr_cast_single_unsafe(t : T?) {
    var buf : array<uint8>
    buf |> resize(4)
    var p = unsafe(addr<uint8?>(buf[0]))
    *(unsafe(p + 2)) = uint8(0xAB)
    t |> equal(uint(buf[2]), 0xABu)
}

[test(description = "addr<int?> of an int is a plain addr whose writes reach the variable")]
def test_addr_cast_exact_type(t : T?) {
    // exact-type addr<T?> folds to plain addr(x); unsafe still required
    // (see cant_addr_cast_unsafe)
    var i = 42
    var pi = unsafe(addr<int?>(i))
    *pi = 43
    t |> equal(i, 43)
}

[test(description = "a postfix index after addr<T?>(x) applies to the cast pointer, not to x")]
def test_addr_cast_self_delimiting(t : T?) {
    var v = float3(1., 2., 3.)
    unsafe {
        let q = addr<float?>(v)[2]
        t |> equal(q, 3.0)
    }
}

// A callee that writes its output pointer ONLY through a helper call
// that receives the pointer OFFSET (`cpy2(d + k*2, ...)`) inside a
// loop is inferred [modify_argument]: the offset desugars to
// `i_das_ptr_add(d, ...)`, a firstArgReturnType builtin whose result
// aliases the base pointer's pointee, and the side-effect analyzer
// recurses through it - else the call is dead-code-eliminated.

def cpy2(var d : float?; s : float const?; n : int64) {
    for (j in range64(n)) { unsafe { d[j] = s[j] + 100.0 } }
}

def pk(var d : float?; s : float const?) {
    unsafe { for (k in range64(2l)) { cpy2(d + k * 2l, s + k * 2l, 2l) } }
}

def pk_direct(var d : float?; s : float const?) {
    unsafe { for (k in range64(4l)) { d[k] = s[k] + 100.0 } }
}

def pk_unoffset(var d : float?; s : float const?) {
    cpy2(d, s, 4l)
}

def fill(var a : float[4]; base : float) {
    for (i in range(4)) { a[i] = base + float(i) }
}

[test(description = "a callee writing its output pointer only through a helper called with an offset pointer keeps the write, exactly like a direct write or an unoffset helper call")]
def test_offset_pointer_write_through_helper(t : T?) {
    t |> run("offset-pointer helper write") @(t : T?) {
        var a : float[4]; fill(a, -9.0)
        var b : float[4]; fill(b, 0.0)
        unsafe { pk(addr(a[0]), addr(b[0])) }
        t |> equal(a[0], 100.0)
        t |> equal(a[1], 101.0)
        t |> equal(a[2], 102.0)
        t |> equal(a[3], 103.0)
    }
    t |> run("direct write control") @(t : T?) {
        var a : float[4]; fill(a, -9.0)
        var b : float[4]; fill(b, 0.0)
        unsafe { pk_direct(addr(a[0]), addr(b[0])) }
        t |> equal(a[0], 100.0)
        t |> equal(a[3], 103.0)
    }
    t |> run("unoffset helper control") @(t : T?) {
        var a : float[4]; fill(a, -9.0)
        var b : float[4]; fill(b, 0.0)
        unsafe { pk_unoffset(addr(a[0]), addr(b[0])) }
        t |> equal(a[0], 100.0)
        t |> equal(a[3], 103.0)
    }
}

def offset(p : uint8?; n : int; zero : auto(TT)) : TT =>
    unsafe(reinterpret<TT>(unsafe(p + n))) - unsafe(reinterpret<TT>(p))

def offset_via_variable(p : uint8?; n : int) : uint64 {
    let q : uint8? = unsafe(p + n)
    return unsafe(reinterpret<uint64>(q)) - unsafe(reinterpret<uint64>(p))
}

[test(description = "reinterpret to a pointer of an extern call's uint64 result agrees whether applied directly or through a local")]
def test_reinterpret_of_an_extern_uint64_result(t : T?) {
    let bits = heap_bytes_allocated()
    let via_local = unsafe(reinterpret<int?>(bits))
    let direct = unsafe(reinterpret<int?>(heap_bytes_allocated()))
    t |> equal(via_local == null, direct == null, "the direct and the two-step reinterpret agree")
}

[test(description = "reinterpreting two pointers to integers and subtracting gives their byte offset, inline in a generic and through a local alike")]
def test_reinterpret_of_an_extern_pointer_result(t : T?) {
    var data : uint8[64]
    let p = unsafe(addr(data[0]))
    if (typeinfo sizeof(p) == 8) {
        t |> equal(offset_via_variable(p, 4), 4ul)
        t |> equal(offset(p, 4, 0ul), 4ul)
    }
    t |> equal(offset(p, 4, 0u), 4u)
}

var g_reinterpret_far_arm = false
var g_reinterpret_text = "pointers"

def offset_two_casts(p : uint8?; n : int; zero : auto(TT)) : TT {
    unsafe {
        return reinterpret<TT>(reinterpret<void?>(p + n)) - reinterpret<TT>(p)
    }
}

def offset_three_casts(p : uint8?; n : int; zero : auto(TT)) : TT {
    unsafe {
        return reinterpret<TT>(reinterpret<void?>(reinterpret<float?>(p + n))) - reinterpret<TT>(p)
    }
}

def offset_ternary(p : uint8?; n : int; zero : auto(TT)) : TT {
    unsafe {
        let q = reinterpret<TT>(g_reinterpret_far_arm ? p + 2 * n : p + n)
        return q - reinterpret<TT>(p)
    }
}

[test(description = "a reinterpret of a pointer sum to an integer reads the same value through a second and a third pointer cast as through a local")]
def test_reinterpret_through_a_cast_chain(t : T?) {
    var data : uint8[64]
    let p = unsafe(addr(data[0]))
    if (typeinfo sizeof(p) == 8) {
        t |> equal(offset_two_casts(p, 4, 0ul), 4ul)
        t |> equal(offset_three_casts(p, 4, 0ul), 4ul)
    }
    t |> equal(offset_two_casts(p, 4, 0u), 4u)
    t |> equal(offset_three_casts(p, 4, 0u), 4u)
}

[test(description = "a reinterpret of a ternary whose arms are pointer sums reads the arm that was taken")]
def test_reinterpret_through_a_ternary(t : T?) {
    var data : uint8[64]
    let p = unsafe(addr(data[0]))
    g_reinterpret_far_arm = false
    t |> equal(offset_ternary(p, 4, 0u), 4u)
    g_reinterpret_far_arm = true
    t |> equal(offset_ternary(p, 4, 0u), 8u)
    g_reinterpret_far_arm = false
}

[test(description = "a reinterpret of a ?? whose default is an extern call reads the default when the pointer is null and the pointee when it is not")]
def test_reinterpret_through_a_null_coalescing_default(t : T?) {
    let want = hash(g_reinterpret_text)
    var held = want + 1ul
    let missing : uint64?
    let present = unsafe(addr(held))
    let via_local = unsafe(reinterpret<int?>(want))
    let from_default = unsafe(reinterpret<int?>(missing ?? hash(g_reinterpret_text)))
    let from_pointee = unsafe(reinterpret<int?>(present ?? hash(g_reinterpret_text)))
    t |> equal(from_default, via_local, "the default arm")
    t |> equal(from_pointee, unsafe(reinterpret<int?>(held)), "the pointee arm")
}

[test(description = "a reinterpret of a function address to a 32-bit integer, through a pointer cast, reads the low half of the address")]
def test_reinterpret_of_a_function_address(t : T?) {
    let whole = intptr(@@ip_twice)
    let low = unsafe(reinterpret<uint>(unsafe(reinterpret<void?>(@@ip_twice))))
    t |> equal(uint64(low), whole & 0xfffffffful)
    t |> success(low != 0u)
}

[never_inline]
def hash_of_text(text : string) : uint64 => hash(text)

[never_inline]
def hash_through_a_call() : uint64 => hash_of_text(g_reinterpret_text)

[test(description = "a reinterpret of a call to a function whose one statement returns an extern call, or a call of such a function, reads the same bits as through a local")]
def test_reinterpret_of_a_function_that_returns_an_extern(t : T?) {
    let via_local = hash_of_text(g_reinterpret_text)
    let direct = unsafe(reinterpret<double>(hash_of_text(g_reinterpret_text)))
    t |> equal(unsafe(reinterpret<uint64>(direct)), via_local)
    let nested = unsafe(reinterpret<double>(hash_through_a_call()))
    t |> equal(unsafe(reinterpret<uint64>(nested)), via_local)
}

[never_inline]
def hash_by_ternary(n : int) : uint64 => n > 0 ? hash_by_ternary(n - 1) : hash(g_reinterpret_text)

var g_reinterpret_nowhere : uint64?

[never_inline]
def hash_by_default(n : int) : uint64 =>
    n > 0 ? g_reinterpret_nowhere ?? hash_by_default(n - 1) : hash(g_reinterpret_text)

[never_inline]
def hash_by_cast(n : int) : double =>
    unsafe(reinterpret<double>(n > 0
        ? unsafe(reinterpret<uint64>(hash_by_cast(n - 1))) : hash(g_reinterpret_text)))

[test(description = "a reinterpret of a call to a recursive one-statement function compiles and reads the same bits as through a local, with the recursion in an arm of a ternary, in the default of a ?? and under a reinterpret")]
def test_reinterpret_of_a_recursive_function(t : T?) {
    let via_local = hash(g_reinterpret_text)
    let by_ternary = unsafe(reinterpret<double>(hash_by_ternary(3)))
    t |> equal(unsafe(reinterpret<uint64>(by_ternary)), via_local, "?:")
    let by_default = unsafe(reinterpret<double>(hash_by_default(3)))
    t |> equal(unsafe(reinterpret<uint64>(by_default)), via_local, "??")
    let by_cast = unsafe(reinterpret<uint64>(hash_by_cast(3)))
    t |> equal(by_cast, via_local, "reinterpret")
}

var g_reinterpret_whole = 40l
var g_reinterpret_real = 1.0lf

def sum_bits_through_double(a, b : int64) : uint64 {
    unsafe {
        return reinterpret<uint64>(reinterpret<double>(a + b))
    }
}

def sum_bits_through_uint64(a, b : double) : int64 {
    unsafe {
        return reinterpret<int64>(reinterpret<uint64>(a + b))
    }
}

[test(description = "a reinterpret over a reinterpret that itself reads another slot of an operator's result keeps the bits, int64 through double and double through uint64")]
def test_reinterpret_through_a_reinterpret_of_another_slot(t : T?) {
    t |> equal(sum_bits_through_double(g_reinterpret_whole, 2l), 42ul)
    t |> equal(sum_bits_through_uint64(g_reinterpret_real, 1.0lf), 4611686018427387904l)
}

struct NullHolder {
    slots : int? [2]
}

var g_null_pair : int? [2] = fixed_array(null, null)

def null_pair() : int? [2] => fixed_array(null, null)

[test(description = "a fixed array and an array literal of nulls take the pointer type of what they initialize: a local, a global, a struct field, an assignment, a move, a return and a tuple element")]
def test_null_literal_takes_the_destination_pointer_type(t : T?) {
    t |> run("fixed array") @(t : T?) {
        var local : int? [2] = fixed_array(null, null)
        t |> success(local[0] == null && local[1] == null)
        t |> success(g_null_pair[0] == null && g_null_pair[1] == null)
        var x = 1
        var later : int? [2]
        later[0] = unsafe(addr(x))
        later = fixed_array(null, null)
        t |> success(later[0] == null)
        let returned = null_pair()
        t |> success(returned[1] == null)
        var holder = NullHolder(slots = fixed_array(null, null))
        t |> success(holder.slots[0] == null)
    }
    t |> run("array") @(t : T?) {
        let list : array<int?> <- [null, null]
        t |> equal(length(list), 2)
        t |> success(list[0] == null && list[1] == null)
        var again : array<int?>
        again |> push(null)
        unsafe {
            delete again
        }
        again <- [null, null, null]
        t |> equal(length(again), 3)
    }
    t |> run("tuple element") @(t : T?) {
        var pair : tuple<int? [2]; int> = (fixed_array(null, null), 7)
        t |> success(pair._0[0] == null && pair._0[1] == null)
        t |> equal(pair._1, 7)
    }
}

[test(description = "a container literal that starts with null takes its element type from the first element that is not null, a null table value takes the value type of the other pairs, and a literal of nulls alone stays void?")]
def test_null_first_literal_takes_the_first_typed_element(t : T?) {
    var x = 5
    var px = unsafe(addr(x))
    t |> run("fixed array") @(t : T?) {
        var first_null = fixed_array(null, px)
        t |> equal(typeinfo typename(first_null), "int?[2]")
        t |> success(first_null[0] == null)
        t |> equal(*first_null[1], 5)
        var typed : int? [3] = fixed_array(null, null, px)
        t |> equal(*typed[2], 5)
        t |> equal(typeinfo typename(fixed_array(null, null)), "void?[2]")
    }
    t |> run("array") @(t : T?) {
        let list <- [null, null, px]
        t |> equal(typeinfo typename(list), "array<int?> const")
        t |> equal(length(list), 3)
        t |> equal(*list[2], 5)
    }
    t |> run("table") @(t : T?) {
        let null_first <- { 1 => null, 2 => px }
        t |> equal(typeinfo typename(null_first), "table<int;int?> const")
        t |> equal(length(null_first), 2)
        let null_last <- { 1 => px, 2 => null }
        t |> equal(length(null_last), 2)
        t |> success((null_last?[2] ?? px) == null)
    }
}

struct NullGridHolder {
    grid : int? [2][2]
}

def null_grid() : int? [2][2] => fixed_array(fixed_array(null, null), fixed_array(null, null))

[test(description = "a nested fixed array or array literal of nulls takes the pointer type of what it initializes at every level: a local, a struct field and a return value")]
def test_nested_null_literal_takes_the_destination_pointer_type(t : T?) {
    var x = 5
    var px = unsafe(addr(x))
    var matrix : int? [2][2] = fixed_array(fixed_array(null, null), fixed_array(null, null))
    t |> equal(typeinfo typename(matrix), "int?[2][2]")
    matrix[1][0] = px
    t |> equal(*matrix[1][0], 5)
    t |> success(matrix[0][1] == null)
    var rows : array<array<int?>> <- [[null, null], [null]]
    t |> equal(typeinfo typename(rows), "array<array<int?>>")
    rows[1][0] = px
    t |> equal(*rows[1][0], 5)
    t |> equal(length(rows[0]), 2)
    var mixed : array<int? [2]> <- [fixed_array(null, null), fixed_array(null, null)]
    t |> equal(typeinfo typename(mixed), "array<int?[2]>")
    mixed[0][1] = px
    t |> equal(*mixed[0][1], 5)
    var holder = NullGridHolder(
        grid = fixed_array(fixed_array(null, null), fixed_array(null, null)))
    t |> success(holder.grid[1][1] == null)
    holder.grid = null_grid()
    holder.grid[0][0] = px
    t |> equal(*holder.grid[0][0], 5)
}

var g_late_cell = 7

def null_cells(cells : int? [2]) : int => (cells[0] == null ? 1 : 0) + (cells[1] == null ? 1 : 0)

[test(description = "a literal of one null is void? with nothing to name its type and takes a declared pointer type, and a null-first literal waits for an element that is typed in a later pass")]
def test_single_null_and_late_typed_element(t : T?) {
    var x = 5
    var px = unsafe(addr(x))
    t |> equal(typeinfo typename(fixed_array(null)), "void?[1]")
    var one : int? [1] = fixed_array(null)
    t |> equal(typeinfo typename(one), "int?[1]")
    t |> success(one[0] == null)
    one[0] = px
    t |> equal(*one[0], 5)
    let only <- [null]
    t |> equal(typeinfo typename(only), "array<void?> const")
    t |> equal(length(only), 1)
    var late = fixed_array(null, late_cell())
    t |> equal(typeinfo typename(late), "int?[2]")
    t |> success(late[0] == null)
    t |> equal(*late[1], 7)
    late[0] = px
    t |> equal(*late[0], 5)
}

def late_cell() => unsafe(addr(g_late_cell))

[test(description = "a literal of nulls for a void? destination stays void?, and as a call argument fixed_array<int?>(null, null) names the pointer type")]
def test_null_literal_void_destination_and_argument(t : T?) {
    var x = 5
    var raw : void? [2] = fixed_array(null, null)
    t |> equal(typeinfo typename(raw), "void?[2]")
    raw[0] = unsafe(addr(x))
    t |> success(raw[0] != null && raw[1] == null)
    t |> equal(null_cells(fixed_array<int?>(null, null)), 2)
}

class IdClass {
    def test_method() {
        pass
    }
}

[test(description = "a class pointer copied out of an array, by inferred type or by explicit pointer type, stays callable with ->")]
def test_ignore_deref(t : T?) {
    t |> run("deref pointer from array by value") @(t : T?) {
        var arr <- [new IdClass(), new IdClass()]
        var a = arr[0]
        a->test_method()
        t |> success(true)
    }
    t |> run("explicit pointer type from array") @(t : T?) {
        var arr <- [new IdClass(), new IdClass()]
        var b : IdClass? = arr[0]
        b->test_method()
        t |> success(true)
    }
}

def inside_scope_test(t : T?) {
    unsafe {
        var sptr <- new TestObjectSmart
        t |> equal(getTotalTestObjectSmart(), 1)
        return get_ptr(sptr)
    }
}

def scope_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    // we loose one in there, return regular pointer, and cast it to
    // smart_ptr again
    let lostPtr = inside_scope_test(t)
    t |> equal(getTotalTestObjectSmart(), 1)
    unsafe {
        var sptr : smart_ptr<TestObjectSmart> <- reinterpret< smart_ptr<TestObjectSmart> >(lostPtr)
        delete sptr
    }
    t |> equal(getTotalTestObjectSmart(), 0)
}

def inside_move_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope t1 <- new TestObjectSmart
    var inscope t2 <- t1                            // unsafe operation
    t |> equal(smart_ptr_use_count(t1), 0u)
    t |> equal(smart_ptr_use_count(t2), 1u)
    t |> equal(getTotalTestObjectSmart(), 1)
    return <- t2
}

def move_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    {
        var inscope sptr <- inside_move_test(t)
        t |> equal(getTotalTestObjectSmart(), 1)
    }
    t |> equal(getTotalTestObjectSmart(), 0)
}

def ref_count_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope sptr <- new TestObjectSmart         // ref_count = 1
    t |> equal(getTotalTestObjectSmart(), 1)
    t |> equal(smart_ptr_use_count(sptr), 1u)
    var ptr = get_ptr(sptr)
    var pptr : TestObjectSmart?
    pptr = get_ptr(sptr)                    // nolint:STYLE011 - assignment (not init) from get_ptr is the tested construct
    t |> equal(sptr, ptr)
    t |> equal(get_const_ptr(sptr), ptr)
    var inscope qptr : smart_ptr<TestObjectSmart>
    qptr := get_ptr(sptr)                   // ref_count = 2
    t |> equal(smart_ptr_use_count(sptr), 2u)
    t |> equal(qptr, ptr)
    t |> equal(get_const_ptr(qptr), ptr)
    t |> equal(qptr, sptr)
    var inscope fptr := qptr                        // ref_count = 3
    t |> equal(smart_ptr_use_count(sptr), 3u)
    t |> success(fptr != null)
    t |> equal(get_const_ptr(fptr), sptr)
    t |> equal(fptr, qptr)
    t |> equal(fptr, sptr)
    t |> equal(smart_ptr_use_count(sptr), 3u)
    t |> equal(getTotalTestObjectSmart(), 1)
    delete sptr                             // ref_count = 2
    t |> equal(getTotalTestObjectSmart(), 1)
    t |> equal(smart_ptr_use_count(sptr), 0u)
    t |> equal(smart_ptr_use_count(qptr), 2u)
    delete qptr                             // ref_count = 1
    t |> equal(getTotalTestObjectSmart(), 1)
    t |> equal(smart_ptr_use_count(qptr), 0u)
    t |> equal(smart_ptr_use_count(fptr), 1u)
    delete fptr                             // physical delete
    t |> equal(getTotalTestObjectSmart(), 0)
    t |> equal(smart_ptr_use_count(fptr), 0u)
}

def access_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope ptr <- new TestObjectSmart
    t |> equal(ptr.fooData, 1234)     //  .
    var val = ptr ?. fooData ?? 1     // ?? rvalue
    t |> equal(val, 1234)
    ptr ?. fooData ?? val = 13        // ?? lvalue
    t |> equal(ptr.fooData, 13)
    delete ptr
    val = ptr ?. fooData ?? 2
    t |> equal(val, 2)
    unsafe {
        ptr <- new TestObjectSmart
        ptr.first <- new TestObjectSmart
    }
    t |> equal(ptr.first.fooData, 1234)
    t |> equal(ptr ?. first ?. fooData ?? 13, 1234)
    delete ptr.first
    delete ptr
    t |> equal(getTotalTestObjectSmart(), 0)
}

def fn_test(t : T?) {
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope ptr <- makeTestObjectSmart()
    t |> equal(countTestObjectSmart(ptr), 1u)
    t |> equal(getTotalTestObjectSmart(), 1)
    delete ptr
    t |> equal(getTotalTestObjectSmart(), 0)
}

[test(description = "smart_ptr use counts rise on := and fall on delete with the object freed at zero, a move transfers ownership, a raw pointer reinterpreted back to smart_ptr frees the object, and ?. with ?? reads and writes through it")]
def test_smart_ptr(t : T?) {
    ref_count_test(t)
    move_test(t)
    scope_test(t)
    access_test(t)
    fn_test(t)
}

typedef TestObjectSmartPtr = smart_ptr<TestObjectSmart>

[export]
def mks() => <- default<TestObjectSmartPtr>

[test(description = "the default value of a smart_ptr type, returned by move, holds a null pointer")]
def test_mksmart_zero(t : T?) {
    var inscope p <- mks()
    t |> equal(get_ptr(p), null)
}

[test(description = "memset8, memset16, memset32, memset64 and memset128 fill exactly the counted elements from the start address and leave the rest zero")]
def test_memset(t : T?) {
    t |> run("memset8") @(t : T?) {
        var a : uint8[10]
        unsafe {
            memset8(addr(a[2]), 0x55u8, 3)
        }
        for (i in 0..10) {
            t |> equal((i >= 2 && i < 5) ? 0x55u8 : 0u8, a[i])
        }
    }
    t |> run("memset16") @(t : T?) {
        var a : uint16[10]
        unsafe {
            memset16(addr(a[2]), uint16(0x55), 3)
        }
        for (i in 0..10) {
            t |> equal((i >= 2 && i < 5) ? uint16(0x55) : uint16(0), a[i])
        }
    }
    t |> run("memset32") @(t : T?) {
        var a : uint[10]
        unsafe {
            memset32(addr(a[2]), 0x55, 3)
        }
        for (i in 0..10) {
            t |> equal((i >= 2 && i < 5) ? 0x55 : 0x00, a[i])
        }
    }
    t |> run("memset64") @(t : T?) {
        var a : uint64[10]
        unsafe {
            memset64(addr(a[2]), uint64(0x55), 3)
        }
        for (i in 0..10) {
            t |> equal((i >= 2 && i < 5) ? uint64(0x55) : 0ul, a[i])
        }
    }
    t |> run("memset128") @(t : T?) {
        var a : uint4[10]
        unsafe {
            memset128(addr(a[2]), uint4(0x12, 0x34, 0x56, 0x78), 3)
        }
        for (i in 0..10) {
            t |> equal((i >= 2 && i < 5) ? uint4(0x12, 0x34, 0x56, 0x78) : uint4(0), a[i])
        }
    }
}

[test(description = "memmove copies an overlapping range in both directions with an int, uint, int64 or uint64 size, and copies between distinct buffers")]
def test_memmove(t : T?) {
    t |> run("memmove overlapping ranges, every size spelling") @(t : T?) {
        // shifting a[0..6] right by 2 overlaps itself: memmove keeps the
        // source bytes, unlike memcpy
        var a : uint8[10]
        for (i in 0..10) {
            a[i] = uint8(i)
        }
        unsafe {
            memmove(addr(a[2]), addr(a[0]), 6)
        }
        for (i in 0..10) {
            t |> equal(uint8(i >= 2 && i < 8 ? i - 2 : i), a[i])
        }
        unsafe {
            memmove(addr(a[0]), addr(a[2]), 6u)
        }
        for (i in 0..6) {
            t |> equal(uint8(i), a[i])
        }
        unsafe {
            memmove(addr(a[2]), addr(a[0]), 6l)
        }
        t |> equal(0u8, a[2])
        t |> equal(5u8, a[7])
        unsafe {
            memmove(addr(a[0]), addr(a[2]), 6ul)
        }
        for (i in 0..6) {
            t |> equal(uint8(i), a[i])
        }
    }
    t |> run("memmove between distinct buffers") @(t : T?) {
        var src, dst : int[4]
        for (i in 0..4) {
            src[i] = i * 11
        }
        unsafe {
            memmove(addr(dst[0]), addr(src[0]), 4 * 4)
        }
        for (i in 0..4) {
            t |> equal(i * 11, dst[i])
        }
    }
}

[test(description = "memzero clears a scalar and every element of a fixed array")]
def test_memzero(t : T?) {
    t |> run("memzero float") @(t : T?) {
        var x = 1.0f
        memzero(x)
        t |> equal(x, 0.0f)
    }
    t |> run("memzero fixed_array") @(t : T?) {
        var tf = fixed_array<int>(1, 2)
        memzero(tf)
        t |> equal(tf[0], 0)
        t |> equal(tf[1], 0)
    }
}

// A write through a const-stripped (reinterpret to mutable) `float
// const?` parameter is a side effect of every caller that forwards
// the pointer - through `float const?` pass-throughs or let aliases -
// so no caller is judged pure and dead-code-eliminated.

def leaf(p : float const?; n : int) { // nolint:LINT031 - the const-stripped write is under test
    unsafe {
        var w = reinterpret<float?>(p)
        for (i in range(n)) { w[i] = 7.0 }
    }
}

def passthrough(p : float const?; n : int) {
    leaf(p, n)
}

def passthrough2(p : float const?; n : int) {
    passthrough(p, n)
}

def leaf_mut(var p : float?; n : int) {
    for (i in range(n)) { unsafe(p[i]) = 7.0 }
}
def passthrough_mut(var p : float?; n : int) {
    leaf_mut(p, n)
}

def passthrough_alias(p : float const?; n : int) {
    let q = p
    leaf(q, n)
}

def passthrough_alias2(p : float const?; n : int) {
    let q1 = p
    let q2 = q1
    leaf(q2, n)
}

def writer_via_copy(var p : float?; n : int) {
    var w = p
    for (i in range(n)) { unsafe(w[i]) = 7.0 }
}

def fill_zero(var a : float[4]) {
    for (i in range(4)) { a[i] = 0.0 }
}

[test(description = "a write through a const-stripped pointer parameter stays a side effect when the pointer reaches it through one or two const pass-throughs or let aliases, so every forwarding call keeps the write")]
def test_const_strip_write_through_passthrough(t : T?) {
    t |> run("direct leaf write") @(t : T?) {
        var a : float[4]
        fill_zero(a)
        leaf(unsafe(addr(a[0])), 4)
        t |> equal(a[0], 7.0)
    }
    t |> run("write forwarded through const? pass-through") @(t : T?) {
        var b : float[4]
        fill_zero(b)
        passthrough(unsafe(addr(b[0])), 4)
        t |> equal(b[0], 7.0)
    }
    t |> run("write forwarded through two const? hops") @(t : T?) {
        var c : float[4]
        fill_zero(c)
        passthrough2(unsafe(addr(c[0])), 4)
        t |> equal(c[0], 7.0)
    }
    t |> run("mutable-param pass-through control") @(t : T?) {
        var d : float[4]
        fill_zero(d)
        passthrough_mut(unsafe(addr(d[0])), 4)
        t |> equal(d[0], 7.0)
    }
    t |> run("write through let-alias of const? param") @(t : T?) {
        var e : float[4]
        fill_zero(e)
        passthrough_alias(unsafe(addr(e[0])), 4)
        t |> equal(e[0], 7.0)
    }
    t |> run("write through chained let-aliases") @(t : T?) {
        var g : float[4]
        fill_zero(g)
        passthrough_alias2(unsafe(addr(g[0])), 4)
        t |> equal(g[0], 7.0)
    }
    t |> run("write through var-copy of mutable param") @(t : T?) {
        var h : float[4]
        fill_zero(h)
        writer_via_copy(unsafe(addr(h[0])), 4)
        t |> equal(h[0], 7.0)
    }
}

struct TypedPointee {
    x : int
}

def typed_pointer_field(p : TypedPointee?) : int => p != null ? p.x : -1

def null_or_typed_result(want_null : bool; p : TypedPointee?) {
    if (want_null) {
        return null
    }
    return p
}

var void_pointer_retarget_site : int = 7

def retarget_through_void_ref(var p : void?&) {
    p = unsafe(addr<void?>(void_pointer_retarget_site))
}

def is_set_through_const_void_ref(p : void?&) : bool => p != null

[test(description = "a ternary with null on either side of a typed pointer, or with the typed pointer first and a void? value second, has the typed pointer's type")]
def test_ternary_of_null_and_typed_pointer_is_typed(t : T?) {
    var q = new TypedPointee(x = 5)
    let v : void? = q
    let yes = q != null
    t |> equal(typed_pointer_field(yes ? null : q), -1)
    t |> equal(typed_pointer_field(yes ? q : null), 5)
    t |> equal(typed_pointer_field(yes ? q : v), 5)
    unsafe {
        delete q
    }
}

[test(description = "a function or a block that returns null on one path and a typed pointer on another infers the typed pointer as its result")]
def test_null_return_takes_the_typed_return_type(t : T?) {
    var q = new TypedPointee(x = 5)
    t |> equal(typed_pointer_field(null_or_typed_result(false, q)), 5)
    t |> equal(typed_pointer_field(null_or_typed_result(true, q)), -1)
    let from_block = $(want_null : bool) {
        if (want_null) {
            return null
        }
        return q
    }
    t |> equal(typed_pointer_field(invoke(from_block, false)), 5)
    t |> equal(typed_pointer_field(invoke(from_block, true)), -1)
    unsafe {
        delete q
    }
}

[test(description = "a typed pointer variable binds to a var void?& parameter inside unsafe, where the callee's write reaches it, and to a const void?& parameter anywhere")]
def test_typed_pointer_binds_to_void_ref(t : T?) {
    var q : int?
    t |> success(!is_set_through_const_void_ref(q))
    unsafe(retarget_through_void_ref(q))
    t |> equal(*q, 7)
    t |> success(is_set_through_const_void_ref(q))
}

struct IndexedHolder {
    data : int?
}

var g_indexed_ints : int?


def indexed_sum_argument(p : int?; count : int) {
    var sum = 0
    for (i in range(count)) {
        sum += unsafe(p[i])
    }
    return sum
}

def indexed_pick_argument(p : int?; index : int) : int => unsafe(p[index])

def indexed_third_argument(p : int?) : int => unsafe(p[2])

def indexed_from_end_argument(p : int?; index : int) : int => unsafe(p[15 - index])

def indexed_pick_local(source : int?; index : int) {
    let p = source
    return unsafe(p[index])
}

def indexed_pick_global(index : int) : int => unsafe(g_indexed_ints[index])

def indexed_pick_field(holder : IndexedHolder?; index : int) : int => unsafe(holder.data[index])

def indexed_bump(var value : int&) {
    value += 1000
}

[test(description = "an indexed read through a local pointer gives the element for a local, an expression, a constant, an argument and a negative index")]
def test_indexed_read_local_pointer(t : T?) {
    var arr <- [for (i in range(16)); i * 3]
    let p = unsafe(addr(arr[0]))
    var forward = 0
    var backward = 0
    for (i in range(16)) {
        forward += unsafe(p[i])
        backward += unsafe(p[15 - i]) * (i + 1)
    }
    t |> equal(forward, 360)
    t |> equal(backward, 2040)
    t |> equal(unsafe(p[5]), 15)
    t |> equal(indexed_pick_local(p, 7), 21)
    let middle = unsafe(addr(arr[8]))
    let back = -3
    t |> equal(unsafe(middle[-3]), 15)
    t |> equal(unsafe(middle[back]), 15)
}

[test(description = "an indexed read through a pointer argument gives the element for a local, an expression, a constant and an argument index")]
def test_indexed_read_argument_pointer(t : T?) {
    var arr <- [for (i in range(16)); i * 3]
    let p = unsafe(addr(arr[0]))
    t |> equal(indexed_sum_argument(p, 16), 360)
    t |> equal(indexed_from_end_argument(p, 1), 42)
    t |> equal(indexed_third_argument(p), 6)
    t |> equal(indexed_pick_argument(p, 9), 27)
}

[test(description = "an indexed read through a global pointer gives the element for a local, an expression, a constant and an argument index")]
def test_indexed_read_global_pointer(t : T?) {
    var arr <- [for (i in range(16)); i * 3]
    g_indexed_ints = unsafe(addr(arr[0]))
    var forward = 0
    var backward = 0
    for (i in range(16)) {
        forward += unsafe(g_indexed_ints[i])
        backward += unsafe(g_indexed_ints[15 - i]) * (i + 1)
    }
    t |> equal(forward, 360)
    t |> equal(backward, 2040)
    t |> equal(unsafe(g_indexed_ints[4]), 12)
    t |> equal(indexed_pick_global(11), 33)
    g_indexed_ints = null
}

[test(description = "an indexed read through a pointer taken from a field gives the element for a local, a constant and an argument index")]
def test_indexed_read_field_pointer(t : T?) {
    var arr <- [for (i in range(16)); i * 3]
    var holder = new IndexedHolder(data = unsafe(addr(arr[0])))
    var forward = 0
    for (i in range(16)) {
        forward += unsafe(holder.data[i])
    }
    t |> equal(forward, 360)
    t |> equal(unsafe(holder.data[6]), 18)
    t |> equal(indexed_pick_field(holder, 10), 30)
    unsafe {
        delete holder
    }
}

[test(description = "an indexed read through a pointer with a uint index gives the element for a local, a constant and an expression index")]
def test_indexed_read_uint_index(t : T?) {
    var arr <- [for (i in range(16)); i * 3]
    let p = unsafe(addr(arr[0]))
    var forward = 0
    var backward = 0
    for (i in urange(16u)) {
        forward += unsafe(p[i])
        backward += unsafe(p[15u - i])
    }
    t |> equal(forward, 360)
    t |> equal(backward, 360)
    t |> equal(unsafe(p[5u]), 15)
}

[test(description = "an indexed read through a pointer widens uint8 and uint16 elements with zeros and int8 and int16 elements with the sign, into both int and uint")]
def test_indexed_read_small_int_elements(t : T?) {
    var bytes <- [200u8, 7u8]
    var chars <- [int8(-5), int8(100)]
    var words <- [uint16(60000), uint16(9)]
    var shorts <- [int16(-300), int16(300)]
    let pb = unsafe(addr(bytes[0]))
    let pc = unsafe(addr(chars[0]))
    let pw = unsafe(addr(words[0]))
    let ps = unsafe(addr(shorts[0]))
    var index = 0
    t |> equal(int(unsafe(pb[index])), 200)
    t |> equal(uint(unsafe(pb[index])), 200u)
    t |> equal(int(unsafe(pc[index])), -5)
    t |> equal(uint(unsafe(pc[index])), 0xfffffffb)
    t |> equal(int(unsafe(pw[index])), 60000)
    t |> equal(uint(unsafe(pw[index])), 60000u)
    t |> equal(int(unsafe(ps[index])), -300)
    t |> equal(uint(unsafe(ps[index])), 0xfffffed4)
    index = 1
    t |> equal(unsafe(pb[index]), 7u8)
    t |> equal(unsafe(pc[index]), int8(100))
    t |> equal(unsafe(pw[index]), uint16(9))
    t |> equal(unsafe(ps[index]), int16(300))
}

[test(description = "an indexed read through a pointer gives bool, int64, uint64, uint, float, double and vector elements unchanged")]
def test_indexed_read_element_types(t : T?) {
    var flags <- [false, true]
    var longs <- [1l, -9000000000l]
    var ulongs <- [1ul, 18000000000000000000ul]
    var uints <- [1u, 4000000000u]
    var floats <- [0.5, 1.5]
    var doubles <- [0.25lf, 2.25lf]
    var points <- [float3(1.0, 2.0, 3.0), float3(4.0, 5.0, 6.0)]
    var pairs <- [int2(1, 2), int2(3, 4)]
    var quads <- [uint4(1u, 2u, 3u, 4u), uint4(5u, 6u, 7u, 8u)]
    let index = 1
    let pflags = unsafe(addr(flags[0]))
    let plongs = unsafe(addr(longs[0]))
    let pulongs = unsafe(addr(ulongs[0]))
    let puints = unsafe(addr(uints[0]))
    let pfloats = unsafe(addr(floats[0]))
    let pdoubles = unsafe(addr(doubles[0]))
    t |> equal(unsafe(pflags[index]), true)
    t |> equal(unsafe(plongs[index]), -9000000000l)
    t |> equal(unsafe(pulongs[index]), 18000000000000000000ul)
    t |> equal(unsafe(puints[index]), 4000000000u)
    t |> equal(unsafe(pfloats[index]), 1.5)
    t |> equal(unsafe(pdoubles[index]), 2.25lf)
    let ppoints = unsafe(addr(points[0]))
    let ppairs = unsafe(addr(pairs[0]))
    let pquads = unsafe(addr(quads[0]))
    t |> equal(unsafe(ppoints[index]), float3(4.0, 5.0, 6.0))
    t |> equal(unsafe(ppairs[index]), int2(3, 4))
    t |> equal(unsafe(pquads[index]), uint4(5u, 6u, 7u, 8u))
}

[test(description = "an indexed pointer element passed by reference is the element itself")]
def test_indexed_reference(t : T?) {
    var arr <- [for (i in range(4)); i]
    var p = unsafe(addr(arr[0]))
    let index = 2
    unsafe {
        indexed_bump(p[index])
        indexed_bump(p[3])
    }
    t |> equal(arr[2], 1002)
    t |> equal(arr[3], 1003)
    t |> equal(arr[1], 1)
}

def indexed_fill_argument(var p : int?; count : int) {
    for (i in range(count)) {
        unsafe(p[i]) = i + 100
    }
}

def indexed_store_argument(var p : int?; index, value : int) {
    unsafe(p[index]) = value + 1
}

def deref_store_argument(var p : int?; value : int) {
    *p = value + 1
}

[test(description = "an indexed store through a pointer writes the element for a local, an argument, a global and a field pointer, with a local, an expression, a constant and an argument index")]
def test_indexed_store_sources(t : T?) {
    var arr : array<int>
    arr |> resize(8)
    var p = unsafe(addr(arr[0]))
    for (i in range(8)) {
        unsafe(p[i]) = i + 1
    }
    t |> equal(arr[7], 8)
    for (i in range(8)) {
        unsafe(p[7 - i]) = i + 10
    }
    t |> equal(arr[0], 17)
    let seed = 40
    unsafe(p[3]) = seed + 2
    t |> equal(arr[3], 42)
    indexed_fill_argument(p, 8)
    t |> equal(arr[5], 105)
    indexed_store_argument(p, 6, 76)
    t |> equal(arr[6], 77)
    g_indexed_ints = p
    for (i in range(8)) {
        unsafe(g_indexed_ints[i]) = i + 200
    }
    g_indexed_ints = null
    t |> equal(arr[4], 204)
    var holder = new IndexedHolder(data = p)
    for (i in range(8)) {
        unsafe(holder.data[i]) = i + 300
    }
    t |> equal(arr[2], 302)
    unsafe {
        delete holder
    }
    for (i in urange(8u)) {
        unsafe(p[i]) = int(i) + 400
    }
    t |> equal(arr[1], 401)
}

[test(description = "a store through a dereferenced local or argument pointer writes the pointee, and a null pointer raises instead of writing")]
def test_deref_store(t : T?) {
    var arr <- [1, 2]
    var p = unsafe(addr(arr[0]))
    let seed = 50
    *p = seed + 5
    t |> equal(arr[0], 55)
    deref_store_argument(unsafe(addr(arr[1])), 60)
    t |> equal(arr[1], 61)
    var missing : int?
    var raised = false
    try {
        *missing = seed + 1
    } recover {
        raised = true
    }
    t |> success(raised, "a store through a null local pointer raises")
    raised = false
    try {
        deref_store_argument(missing, 1)
    } recover {
        raised = true
    }
    t |> success(raised, "a store through a null pointer argument raises")
}

[test(description = "a store of an int narrowed to a small int through a pointer keeps only the low bits, indexed and dereferenced")]
def test_pointer_store_narrows(t : T?) {
    var bytes : array<uint8>
    var chars : array<int8>
    var words : array<uint16>
    var shorts : array<int16>
    bytes |> resize(4)
    chars |> resize(4)
    words |> resize(4)
    shorts |> resize(4)
    var pb = unsafe(addr(bytes[0]))
    var pc = unsafe(addr(chars[0]))
    var pw = unsafe(addr(words[0]))
    var ps = unsafe(addr(shorts[0]))
    let big = 70000
    let wide = 4000000000u
    for (i in range(4)) {
        unsafe {
            pb[i] = uint8(big + i)
            pc[i] = int8(200 + i)
            pw[i] = uint16(big + i)
            ps[i] = int16(wide)
        }
    }
    t |> equal(bytes[1], 113u8)
    t |> equal(chars[1], int8(-55))
    t |> equal(words[1], uint16(4465))
    t |> equal(shorts[1], int16(10240))
    *pb = uint8(big)
    *pw = uint16(wide)
    t |> equal(bytes[0], 112u8)
    t |> equal(words[0], uint16(10240))
    t |> equal(bytes[2], 114u8)
}

[test(description = "an indexed store through a pointer writes bool, int64, uint64, uint, float and double values unchanged")]
def test_indexed_store_element_types(t : T?) {
    var flags <- [false, false]
    var longs <- [0l, 0l]
    var ulongs <- [0ul, 0ul]
    var uints <- [0u, 0u]
    var floats <- [0.0, 0.0]
    var doubles <- [0.0lf, 0.0lf]
    var pflags = unsafe(addr(flags[0]))
    var plongs = unsafe(addr(longs[0]))
    var pulongs = unsafe(addr(ulongs[0]))
    var puints = unsafe(addr(uints[0]))
    var pfloats = unsafe(addr(floats[0]))
    var pdoubles = unsafe(addr(doubles[0]))
    let index = 1
    let seed = 3
    unsafe {
        pflags[index] = seed > 2
        plongs[index] = int64(seed) - 9000000000l
        pulongs[index] = uint64(seed) + 18000000000000000000ul
        puints[index] = uint(seed) + 4000000000u
        pfloats[index] = float(seed) * 0.5
        pdoubles[index] = double(seed) * 0.25lf
    }
    t |> equal(flags[1], true)
    t |> equal(longs[1], -8999999997l)
    t |> equal(ulongs[1], 18000000000000000003ul)
    t |> equal(uints[1], 4000000003u)
    t |> equal(floats[1], 1.5)
    t |> equal(doubles[1], 0.75lf)
    t |> equal(flags[0], false)
    t |> equal(longs[0], 0l)
}

[test(description = "an indexed read through a pointer gives uint2, int3, uint3, int4, float2 and float4 elements unchanged")]
def test_indexed_read_vector_elements(t : T?) {
    var upairs <- [uint2(1u, 2u), uint2(3u, 4u)]
    var triples <- [int3(1, 2, 3), int3(-4, 5, -6)]
    var utriples <- [uint3(1u, 2u, 3u), uint3(4u, 5u, 6u)]
    var quads <- [int4(1, 2, 3, 4), int4(-5, 6, -7, 8)]
    var fpairs <- [float2(1.0, 2.0), float2(3.5, 4.5)]
    var fquads <- [float4(1.0, 2.0, 3.0, 4.0), float4(5.5, 6.5, 7.5, 8.5)]
    let pupairs = unsafe(addr(upairs[0]))
    let ptriples = unsafe(addr(triples[0]))
    let putriples = unsafe(addr(utriples[0]))
    let pquads = unsafe(addr(quads[0]))
    let pfpairs = unsafe(addr(fpairs[0]))
    let pfquads = unsafe(addr(fquads[0]))
    for (index in range(1, 2)) {
        t |> equal(unsafe(pupairs[index]), uint2(3u, 4u))
        t |> equal(unsafe(ptriples[index]), int3(-4, 5, -6))
        t |> equal(unsafe(putriples[index]), uint3(4u, 5u, 6u))
        t |> equal(unsafe(pquads[index]), int4(-5, 6, -7, 8))
        t |> equal(unsafe(pfpairs[index]), float2(3.5, 4.5))
        t |> equal(unsafe(pfquads[index]), float4(5.5, 6.5, 7.5, 8.5))
    }
}

[test(description = "an indexed read through a pointer with a uint index gives small int, int64, float, double, bool and vector elements, forward and backward")]
def test_indexed_read_uint_index_element_types(t : T?) {
    var bytes <- [200u8, 7u8, 255u8, 1u8]
    var chars <- [int8(-5), int8(100), int8(-128), int8(1)]
    var words <- [uint16(60000), uint16(9), uint16(65535), uint16(1)]
    var shorts <- [int16(-300), int16(300), int16(-32768), int16(1)]
    var longs <- [1l, -9000000000l, 3l, 4l]
    var floats <- [0.5, 1.5, 2.5, 3.5]
    var doubles <- [0.25lf, 2.25lf, 4.25lf, 6.25lf]
    var flags <- [false, true, true, false]
    var points <- [float3(1.0, 2.0, 3.0), float3(4.0, 5.0, 6.0), float3(7.0, 8.0, 9.0),
        float3(10.0, 11.0, 12.0)]
    let pbytes = unsafe(addr(bytes[0]))
    let pchars = unsafe(addr(chars[0]))
    let pwords = unsafe(addr(words[0]))
    let pshorts = unsafe(addr(shorts[0]))
    let plongs = unsafe(addr(longs[0]))
    let pfloats = unsafe(addr(floats[0]))
    let pdoubles = unsafe(addr(doubles[0]))
    let pflags = unsafe(addr(flags[0]))
    let ppoints = unsafe(addr(points[0]))
    var small_sum = 0
    var weighted = 0
    var long_sum = 0l
    var float_sum = 0.0
    var double_sum = 0.0lf
    var set_flags = 0
    var point_sum = float3(0.0)
    for (i in urange(4u)) {
        small_sum += int(unsafe(pbytes[i])) + int(unsafe(pchars[i]))
        small_sum += int(unsafe(pwords[i])) + int(unsafe(pshorts[i]))
        weighted += (int(unsafe(pbytes[3u - i])) + int(unsafe(pchars[3u - i]))) * int(i + 1u)
        long_sum += unsafe(plongs[i])
        float_sum += unsafe(pfloats[3u - i])
        double_sum += unsafe(pdoubles[i])
        if (unsafe(pflags[i])) {
            set_flags += int(i) + 1
        }
        point_sum += unsafe(ppoints[i])
    }
    t |> equal(small_sum, 93209)
    t |> equal(weighted, 1357)
    t |> equal(long_sum, -8999999992l)
    t |> equal(float_sum, 8.0)
    t |> equal(double_sum, 13.0lf)
    t |> equal(set_flags, 5)
    t |> equal(point_sum, float3(22.0, 26.0, 30.0))
}

[test(description = "a small int read through a pointer with a 64-bit index widens under an int and a uint cast")]
def test_indexed_read_small_int_wide_index(t : T?) {
    var chars <- [int8(-5), int8(100), int8(-128), int8(1), int8(-1), int8(-1), int8(-1), int8(-1)]
    var words <- [uint16(60000), uint16(9), uint16(65535), uint16(1), uint16(65535), uint16(65535)]
    let pchars = unsafe(addr(chars[0]))
    let pwords = unsafe(addr(words[0]))
    var int_sum = 0
    var uint_sum = 0u
    for (i in range64(4l)) {
        int_sum += int(unsafe(pchars[i]))
        uint_sum += uint(unsafe(pwords[i]))
    }
    t |> equal(int_sum, -32)
    t |> equal(uint_sum, 125545u)
}

[test(description = "a pointer store keeps a widening cast and a cast from float on its value; only a narrowing cast from int or uint folds into a small-int store")]
def test_pointer_store_keeps_other_casts(t : T?) {
    var longs <- [0l, 0l, 0l]
    var doubles <- [0.0lf, 0.0lf, 0.0lf]
    var bytes : array<uint8>
    bytes |> resize(3)
    var plongs = unsafe(addr(longs[0]))
    var pdoubles = unsafe(addr(doubles[0]))
    var pbytes = unsafe(addr(bytes[0]))
    for (i in range(3)) {
        unsafe(plongs[i]) = int64(i - 5)
        unsafe(pdoubles[i]) = double(i + 2)
        unsafe(pbytes[i]) = uint8(float(i) + 200.5)
    }
    t |> equal(longs[1], -4l)
    t |> equal(doubles[2], 4.0lf)
    t |> equal(bytes[1], 201u8)
}

struct FieldHolder {
    i : int
    u : uint
    l : int64
    ul : uint64
    f : float
    d : double
    b : bool
    s : string
    v : float3
    iv : int2
    next : FieldHolder?
}

struct PointerInField {
    pad : int
    held : FieldHolder?
}

[unsafe_deref]
def unchecked_int_argument(p : FieldHolder?) : int => p.i

[unsafe_deref]
def unchecked_int_reference(p : FieldHolder?&) : int => p.i

[unsafe_deref]
def unchecked_int_local(p : FieldHolder?) : int {
    var q = p
    q = q.next
    return q.i
}

[unsafe_deref]
def unchecked_int_local_reference(var p : FieldHolder?) : int {
    let q & = unsafe(p)
    return q.i
}

[unsafe_deref]
def unchecked_int_struct_field(owner : PointerInField) : int => owner.held.i

[unsafe_deref]
def unchecked_uint(p : FieldHolder?) : uint => p.u

[unsafe_deref]
def unchecked_int64(p : FieldHolder?) : int64 => p.l

[unsafe_deref]
def unchecked_uint64(p : FieldHolder?) : uint64 => p.ul

[unsafe_deref]
def unchecked_float(p : FieldHolder?) : float => p.f

[unsafe_deref]
def unchecked_double(p : FieldHolder?) : double => p.d

[unsafe_deref]
def unchecked_bool(p : FieldHolder?) : bool => p.b

[unsafe_deref]
def unchecked_string(p : FieldHolder?) : string => p.s

[unsafe_deref]
def unchecked_float3(p : FieldHolder?) : float3 => p.v

[unsafe_deref]
def unchecked_int2(p : FieldHolder?) : int2 => p.iv

[unsafe_deref]
def unchecked_next(var p : FieldHolder?) : FieldHolder? => p.next

[unsafe_deref]
def unchecked_bump_argument(var p : FieldHolder?) {
    indexed_bump(p.i)
}

[unsafe_deref]
def unchecked_bump_reference(var p : FieldHolder?&) {
    indexed_bump(p.i)
}

[unsafe_deref]
def unchecked_bump_local(var p : FieldHolder?) {
    var q = p.next
    indexed_bump(q.i)
}

[unsafe_deref]
def unchecked_store_argument(var p : FieldHolder?; value : int) {
    p.i = value
}

[test(description = "an unchecked field read gives the field wherever the pointer is held")]
def test_unchecked_field_read_sources(t : T?) {
    var second = FieldHolder(i = 22)
    var first = FieldHolder(i = 11)
    first.next = unsafe(addr(second))
    var p = unsafe(addr(first))
    let owner = PointerInField(pad = 5, held = p)
    t |> equal(unchecked_int_argument(p), 11)
    t |> equal(unchecked_int_reference(p), 11)
    t |> equal(unchecked_int_local(p), 22)
    t |> equal(unchecked_int_local_reference(p), 11)
    t |> equal(unchecked_int_struct_field(owner), 11)
}

[test(description = "an unchecked field read gives scalar, string, pointer and vector fields")]
def test_unchecked_field_read_types(t : T?) {
    var other = FieldHolder(i = 7)
    var holder = FieldHolder(i = -3, u = 4000000000u, l = -5000000000l, ul = 0xfedcba9876543210ul,
        f = 1.5, d = 2.25lf, b = true, s = "field", v = float3(1., 2., 3.), iv = int2(-4, 5))
    holder.next = unsafe(addr(other))
    var p = unsafe(addr(holder))
    t |> equal(unchecked_int_argument(p), -3)
    t |> equal(unchecked_uint(p), 4000000000u)
    t |> equal(unchecked_int64(p), -5000000000l)
    t |> equal(unchecked_uint64(p), 0xfedcba9876543210ul)
    t |> equal(unchecked_float(p), 1.5)
    t |> equal(unchecked_double(p), 2.25lf)
    t |> equal(unchecked_bool(p), true)
    t |> equal(unchecked_string(p), "field")
    t |> equal(unchecked_float3(p), float3(1., 2., 3.))
    t |> equal(unchecked_int2(p), int2(-4, 5))
    t |> equal(unchecked_next(p) == unsafe(addr(other)), true)
    t |> equal(unchecked_int_argument(unchecked_next(p)), 7)
}

[unsafe_deref]
def unchecked_fields_reference(p : FieldHolder?&) =>
    (u = p.u, l = p.l, ul = p.ul, f = p.f, d = p.d, b = p.b, s = p.s, v = p.v, iv = p.iv)

[unsafe_deref]
def unchecked_int2_struct_field(owner : PointerInField) : int2 => owner.held.iv

[test(description = "an unchecked field read through a pointer behind a reference, or held in a struct field, gives scalar, string and vector fields")]
def test_unchecked_field_read_reference_types(t : T?) {
    var holder = FieldHolder(i = -3, u = 4000000000u, l = -5000000000l, ul = 0xfedcba9876543210ul,
        f = 1.5, d = 2.25lf, b = true, s = "field", v = float3(1., 2., 3.), iv = int2(-4, 5))
    var p = unsafe(addr(holder))
    let got = unchecked_fields_reference(p)
    t |> equal(got.u, 4000000000u)
    t |> equal(got.l, -5000000000l)
    t |> equal(got.ul, 0xfedcba9876543210ul)
    t |> equal(got.f, 1.5)
    t |> equal(got.d, 2.25lf)
    t |> equal(got.b, true)
    t |> equal(got.s, "field")
    t |> equal(got.v, float3(1., 2., 3.))
    t |> equal(got.iv, int2(-4, 5))
    let owner = PointerInField(pad = 5, held = p)
    t |> equal(unchecked_int2_struct_field(owner), int2(-4, 5))
}

[test(description = "an unchecked field passed by reference is the field, and a store writes it")]
def test_unchecked_field_reference(t : T?) {
    var second = FieldHolder(i = 20)
    var first = FieldHolder(i = 10)
    first.next = unsafe(addr(second))
    var p = unsafe(addr(first))
    unchecked_bump_argument(p)
    t |> equal(first.i, 1010)
    unchecked_bump_reference(p)
    t |> equal(first.i, 2010)
    unchecked_bump_local(p)
    t |> equal(second.i, 1020)
    unchecked_store_argument(p, 77)
    t |> equal(first.i, 77)
    t |> equal(second.i, 1020)
}

[unsafe_deref]
def unchecked_less_fields(a, b : FieldHolder?) : bool => a.i < b.i

[unsafe_deref]
def unchecked_less_argument(a : FieldHolder?; value : int) : bool => a.i < value

[unsafe_deref]
def unchecked_less_local(a : FieldHolder?; value : int) : bool {
    let q = a.next
    return q.i < value
}

[unsafe_deref]
def unchecked_add_assign(var p : FieldHolder?; value : int) {
    p.i += value
}

[unsafe_deref]
def unchecked_sum_local(p : FieldHolder?) : int {
    var q = p
    var total = 0
    while (q != null) {
        total += q.i
        q = q.next
    }
    return total
}

[test(description = "a compare, an add-assign and a loop sum over an unchecked field read and update the field's current value")]
def test_unchecked_field_operand(t : T?) {
    var third = FieldHolder(i = 30)
    var second = FieldHolder(i = 20)
    var first = FieldHolder(i = 10)
    second.next = unsafe(addr(third))
    first.next = unsafe(addr(second))
    var p = unsafe(addr(first))
    var q = unsafe(addr(second))
    t |> equal(unchecked_less_fields(p, q), true)
    t |> equal(unchecked_less_fields(q, p), false)
    t |> equal(unchecked_less_argument(p, 11), true)
    t |> equal(unchecked_less_argument(p, 10), false)
    t |> equal(unchecked_less_local(p, 21), true)
    t |> equal(unchecked_less_local(p, 20), false)
    t |> equal(unchecked_sum_local(p), 60)
    unchecked_add_assign(p, 5)
    t |> equal(first.i, 15)
    t |> equal(unchecked_sum_local(p), 65)
}

[never_inline]
def checked_deref(p : int?) : int => *p

//! `no_aot`, as every function here that reaches null: in C++
//! that is undefined, and the sanitizer build stops on it
[never_inline, no_aot, hint(unsafe_range_check)]
def hinted_field_is_null(p : FieldHolder?) : bool => unsafe(addr(p.i)) == null

[never_inline, no_aot, hint(unsafe_range_check)]
def hinted_element_is_null(p : int?) : bool {
    unsafe {
        return addr(p[0]) == null
    }
}

[never_inline, hint(unsafe_range_check = false)]
def hint_off_deref(p : int?) : int => *p

[never_inline, hint(unsafe_range_check = false)]
def hint_off_element(a : int[4]; i : int) : int => a[i]

def private raises(blk : block) : bool {
    var raised = false
    try {
        invoke(blk)
    } recover {
        raised = true
    }
    return raised
}

[test(description = "hint(unsafe_range_check = false) keeps the bounds check of an element read")]
def test_range_hint_off(t : T?) {
    let four = fixed_array(1, 2, 3, 4)
    t |> equal(hint_off_element(four, 3), 4)
    var reached = 0
    t |> success(raises() { reached += hint_off_element(four, 3 + four[1]); },
        "= false: a bad index panics")
}

[test(description = "hint(unsafe_range_check) drops the null check of a field and of an element behind a pointer; with no hint, and under = false, a null pointer panics")]
def test_range_hint_null_check(t : T?) {
    var reached = 0
    t |> success(raises() { reached += checked_deref(null); },
        "no hint: null panics")
    t |> success(!raises() { reached += hinted_field_is_null(null) ? 1 : 0; },
        "hinted: a field of null is reached")
    t |> success(!raises() { reached += hinted_element_is_null(null) ? 1 : 0; },
        "hinted: an element of null is reached")
    t |> success(raises() { reached += hint_off_deref(null); },
        "= false: null panics")
}

[inline]
def spliced_field_is_null(p : FieldHolder?) : bool => unsafe(addr(p.i)) == null

[inline]
def spliced_deref_is_null(p : int?) : bool => unsafe(addr(*p)) == null

[never_inline, no_aot, hint(unsafe_range_check)]
def hinted_splices_field(p : FieldHolder?) : bool => spliced_field_is_null(p)

[never_inline, no_aot, hint(unsafe_range_check)]
def hinted_splices_deref(p : int?) : bool => spliced_deref_is_null(p)

[never_inline, no_aot, unsafe_deref]
def unchecked_splices_deref(p : int?) : bool => spliced_deref_is_null(p)

[never_inline, no_aot, hint(unsafe_range_check)]
def hinted_block_splices_deref(p : int?) : bool {
    var reached = false
    invoke() {
        reached = spliced_deref_is_null(p)
    }
    return reached
}

[never_inline]
def checked_splices_deref(p : int?) : bool => spliced_deref_is_null(p)

[test(description = "the body of an [inline] callee takes the null checks of its caller: dropped under hint(unsafe_range_check) and [unsafe_deref], in a block of that caller too, and kept in a plain caller")]
def test_spliced_null_check(t : T?) {
    var reached = 0
    t |> success(!raises() { reached += hinted_splices_field(null) ? 1 : 0; },
        "hinted caller: a field of null is reached")
    t |> success(!raises() { reached += hinted_splices_deref(null) ? 1 : 0; },
        "hinted caller: null is dereferenced")
    t |> success(!raises() { reached += unchecked_splices_deref(null) ? 1 : 0; },
        "[unsafe_deref] caller: null is dereferenced")
    t |> success(!raises() { reached += hinted_block_splices_deref(null) ? 1 : 0; },
        "a block of a hinted caller: null is dereferenced")
    t |> equal(reached, 4)
    t |> success(raises() { reached += checked_splices_deref(null) ? 1 : 0; },
        "plain caller: null panics")
}

struct AddressPair {
    x : uint64
    y : uint64
}

[never_inline]
def argument_address(a : uint64) : int64 {
    unsafe {
        return int64(reinterpret<uint64>(addr(a)))
    }
}

[never_inline]
def argument_address_intptr(a : uint64) : int64 {
    unsafe {
        return int64(intptr(addr(a)))
    }
}

[never_inline]
def argument_address_widths(a : uint64) : int {
    unsafe {
        let whole = reinterpret<uint64>(addr(a))
        let low = uint(whole & 0xfffffffful)
        let as_int64 = reinterpret<int64>(addr(a))
        let as_uint = reinterpret<uint>(addr(a))
        let as_int = reinterpret<int>(addr(a))
        let as_float = reinterpret<float>(addr(a))
        let as_double = reinterpret<double>(addr(a))
        var agree = 0
        agree += uint64(as_int64) == whole ? 1 : 0
        agree += as_uint == low ? 2 : 0
        agree += uint(as_int) == low ? 4 : 0
        agree += reinterpret<uint>(as_float) == low ? 8 : 0
        agree += reinterpret<uint64>(as_double) == whole ? 16 : 0
        return agree
    }
}

[never_inline]
def argument_field_gap(s : AddressPair) : int64 {
    unsafe {
        return int64(reinterpret<uint64>(addr(s.y))) - int64(reinterpret<uint64>(addr(s.x)))
    }
}

[never_inline]
def invoke_with_value(blk : block<(a : uint64) : int64>) : int64 => invoke(blk, 0x1111ul)

[test(description = "an integer cast of the address of an argument, of a field of a struct argument, and of a block argument is the address, not the value stored there, and a reinterpret of it to a narrower integer, a float or a double holds the address's bits")]
def test_argument_address_cast(t : T?) {
    t |> success(argument_address(0x1111ul) != 4369l)
    t |> success(argument_address_intptr(0x1111ul) != 4369l)
    t |> equal(argument_address_widths(0x1111ul), 31)
    t |> equal(argument_field_gap(AddressPair(x = 1ul, y = 2ul)), 8l)
    let own = invoke_with_value() $(a : uint64) : int64 {
        unsafe {
            return int64(reinterpret<uint64>(addr(a)))
        }
    }
    t |> success(own != 4369l)
    let outer = invoke_with_value() $(a : uint64) : int64 {
        return invoke_with_value() $(_b : uint64) : int64 {
            unsafe {
                return int64(reinterpret<uint64>(addr(a)))
            }
        }
    }
    t |> success(outer != 4369l)
}

def private byte_ramp() : array<uint8> => <- [for (i in range(96)); uint8(i)]

[test(description = "vload reads a wide vector, a narrow small-lane vector and a scalar from bytes at an unaligned pointer, in little-endian lane order, and vstore writes them back there without touching a byte outside the value")]
def test_vload_vstore_unaligned(t : T?) {
    var bytes <- byte_ramp()
    unsafe {
        let ub = vload(addr(bytes[3]), type<ubyte32>)
        for (k in range(32)) {
            t |> equal(int(ub[k]), 3 + k)
        }
        let s = vload(addr(bytes[1]), type<short16>)
        for (k in range(16)) {
            t |> equal(int(s[k]), (1 + 2 * k) | ((2 + 2 * k) << 8))
        }
        let w = vload(addr(bytes[5]), type<vint8>)
        for (k in range(8)) {
            let b0 = 5 + 4 * k
            t |> equal(w[k], b0 | ((b0 + 1) << 8) | ((b0 + 2) << 16) | ((b0 + 3) << 24))
        }
        let n = vload(addr(bytes[7]), type<byte4>)
        t |> success(n == byte4(7, 8, 9, 10), "byte4")
        t |> equal(vload(addr(bytes[9]), type<int>), 9 | (10 << 8) | (11 << 16) | (12 << 24))
        vstore(addr(bytes[9]), half16(1.5))
        let h = vload(addr(bytes[9]), type<half16>)
        for (k in range(16)) {
            t |> equal(float(h[k]), 1.5)
        }
        t |> equal(int(bytes[8]), 8)
        t |> equal(int(bytes[41]), 41)
        vstore(addr(bytes[43]), vfloat8(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, -8.0))
        let f = vload(addr(bytes[43]), type<vfloat8>)
        t |> success(f == vfloat8(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, -8.0), "vfloat8 round trip")
        t |> equal(int(bytes[42]), 42)
        t |> equal(int(bytes[75]), 75)
        vstore(addr(bytes[77]), -2.5)
        t |> equal(vload(addr(bytes[77]), type<float>), -2.5)
        t |> equal(int(bytes[76]), 76)
        t |> equal(int(bytes[81]), 81)
    }
}

[sideeffects]
def private sum_with_prefetch(var buf : array<int>) : int {
    var s = 0
    for (i in range(length(buf))) {
        let ahead = i + 16 < length(buf) ? i + 16 : length(buf) - 1
        prefetch(unsafe(addr<void?>(buf[ahead])))
        s += buf[i]
    }
    return s
}

[test(description = "prefetch is a hint: a loop that prefetches ahead of each read sums its buffer unchanged, and a null pointer is safe to pass")]
def test_prefetch_is_a_hint(t : T?) {
    var buf <- [for (i in range(1000)); i * 3 + 7]
    t |> equal(sum_with_prefetch(buf), 3 * 999 * 1000 / 2 + 7000)
    t |> equal(buf[999], 2997 + 7, "the buffer is unchanged")
    prefetch(null)
}

struct HashedBox {
    value : int
}

[sideeffects, never_inline]
def hash_of_writable(var p : HashedBox?) => hash(p)

[sideeffects, never_inline]
def hash_of_constant(p : HashedBox?) => hash(p)

[test(description = "hash of a pointer the caller may write through is the hash of what it points at, and hash of a constant one is the hash of the address")]
def test_hash_of_pointers(t : T?) {
    var box = new HashedBox(value = 5)
    t |> equal(hash_of_writable(box), hash(5))
    t |> equal(hash_of_constant(box), hash(intptr(box)))
    unsafe {
        delete box
    }
}

struct PointedAt {
    value : int
}

struct PointsAt {
    target : PointedAt?
}

[never_inline]
def keep_address(var h : PointsAt; var n : PointedAt) {
    h.target = unsafe(addr(n))
}

[never_inline]
def keep_address_of_alias(var h : PointsAt; var n : PointedAt) {
    var alias & = unsafe(n)
    h.target = unsafe(addr(alias))
}

[never_inline]
def keep_address_below(var h : PointsAt; var n : PointedAt; depth : int) {
    if (depth > 0) {
        keep_address_below(h, n, depth - 1)
    } else {
        keep_address(h, n)
    }
}

[never_inline]
def make_pointed_at(value : int) => PointedAt(value = value)

[never_inline]
def read_address_kept(value : int) : int2 {
    var h : PointsAt
    var kept = make_pointed_at(value)
    keep_address(h, kept)
    var later = make_pointed_at(value * 100)
    later.value ++
    return int2(h.target.value, later.value)
}

[never_inline]
def read_address_kept_of_alias(value : int) : int2 {
    var h : PointsAt
    var kept = make_pointed_at(value)
    keep_address_of_alias(h, kept)
    var later = make_pointed_at(value * 100)
    later.value ++
    return int2(h.target.value, later.value)
}

[never_inline]
def read_address_kept_below(value : int) : int2 {
    var h : PointsAt
    var kept = make_pointed_at(value)
    keep_address_below(h, kept, 2)
    var later = make_pointed_at(value * 100)
    later.value ++
    return int2(h.target.value, later.value)
}

[never_inline]
def keep_address_of_element(var h : PointsAt; var rows : PointedAt[2][2]) {
    for (row in rows) {
        for (n in row) {
            keep_address(h, n)
        }
    }
}

[never_inline]
def make_rows(value : int) : PointedAt[2][2] {
    var rows : PointedAt[2][2]
    for (row in rows) {
        for (n in row) {
            n.value = value
        }
    }
    return rows
}

[never_inline]
def read_address_kept_of_element(value : int) : int2 {
    var h : PointsAt
    var kept <- make_rows(value)
    keep_address_of_element(h, kept)
    let later <- make_rows(value * 100 + 1)
    return int2(h.target.value, later[1][1].value)
}

[never_inline]
def read_address_of_own_element(value : int) : int2 {
    var target : PointedAt?
    var kept <- make_rows(value)
    for (row in kept) {
        for (n in row) {
            target = unsafe(addr(n))
        }
    }
    let later <- make_rows(value * 100 + 1)
    return int2(target.value, later[1][1].value)
}

[never_inline]
def read_through_a_kept_block(value : int) : int2 {
    let kept = make_pointed_at(value)
    let read <- $() : int => kept.value
    var later = make_pointed_at(value * 100)
    later.value ++
    return int2(invoke(read), later.value)
}

[test(description = "a local whose address outlives the statement that took it is not overwritten by a later local: a function took it directly, through a reference, further down or through a loop variable, the function's own loop took it, or a block kept in a local reads it")]
def test_address_kept_by_a_callee(t : T?) {
    t |> equal(read_address_kept(7), int2(7, 701), "directly")
    t |> equal(read_address_kept_of_alias(7), int2(7, 701), "through a reference")
    t |> equal(read_address_kept_below(7), int2(7, 701), "further down")
    t |> equal(read_address_kept_of_element(7), int2(7, 701), "through a loop variable")
    t |> equal(read_address_of_own_element(7), int2(7, 701), "in a loop of its own")
    t |> equal(read_through_a_kept_block(7), int2(7, 701), "in a block")
}
