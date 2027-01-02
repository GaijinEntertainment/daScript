options gen2
options force_inscope_pod   // the collect banner rides the inscope-pod policy, not container init
options persistent_heap   // heap_bytes_allocated only tracks individual frees on the persistent heap
options no_coverage
require UnitTest
require dastest/testing_boost public

// The banner's contract under the isPodDelete gate: erase/clear/shrink/pop release exactly
// the heap a dropped element OWNS through builtin_collect_local - and nothing else.
// Proof per operation is the heap delta; the carve-outs assert the opposite: user finalizers
// never run implicitly, pointees are never touched, and delete remains the full teardown.

// banner-eligible: generated finalizer, owns heap
struct Bag {
    xs : array<int>
}

// carved out: has a USER finalizer - the banner must never call it
var g_finalized = 0

struct Probe {
    xs : array<int>
}

def finalize(var p : Probe) {
    g_finalized++
    delete p.xs
}

// banner-eligible through a fixed array (pins the isPodDelete tFixedArray recursion)
struct FixedHeap {
    a : array<int>[2]
}

struct Holder {
    v : int
}

def private make_bags(n : int) : array<Bag> {
    var arr : array<Bag>
    arr |> resize(n)
    for (i in range(n)) {
        arr[i].xs |> reserve(1024)
        arr[i].xs |> push(i * 10)
    }
    return <- arr
}

def private make_probes(n : int) : array<Probe> {
    var arr : array<Probe>
    arr |> resize(n)
    for (i in range(n)) {
        arr[i].xs |> reserve(1024)
        arr[i].xs |> push(i * 10)
    }
    return <- arr
}

[test(description = "erase, erase_range, clear, shrinking resize, pop and erase_if release exactly the heap the dropped elements own, through nested and fixed-array containers too")]
def test_banner_releases_owned_heap(t : T?) {
    t |> run("erase") @(t : T?) {
        var inscope arr <- make_bags(3)
        let before = heap_bytes_allocated()
        arr |> erase(0)
        let after = heap_bytes_allocated()
        t |> success(after < before, "the removed element's buffer came back")
        t |> equal(length(arr), 2)
        t |> equal(arr[0].xs[0], 10)
        t |> equal(arr[1].xs[0], 20)
    }
    t |> run("erase_range") @(t : T?) {
        var inscope arr <- make_bags(4)
        let before = heap_bytes_allocated()
        arr |> erase(1, 2)
        let after = heap_bytes_allocated()
        t |> success(after < before, "both removed buffers came back")
        t |> equal(length(arr), 2)
        t |> equal(arr[1].xs[0], 30)
    }
    t |> run("clear") @(t : T?) {
        var inscope arr <- make_bags(2)
        let before = heap_bytes_allocated()
        arr |> clear()
        let after = heap_bytes_allocated()
        t |> success(after < before, "every element's buffer came back")
        t |> equal(length(arr), 0)
    }
    t |> run("shrinking resize") @(t : T?) {
        var inscope arr <- make_bags(3)
        let before = heap_bytes_allocated()
        arr |> resize(1)
        let after = heap_bytes_allocated()
        t |> success(after < before, "the dropped tail's buffers came back")
        t |> equal(arr[0].xs[0], 0)
    }
    t |> run("pop") @(t : T?) {
        var inscope arr <- make_bags(2)
        let before = heap_bytes_allocated()
        arr |> pop()
        let after = heap_bytes_allocated()
        t |> success(after < before, "the popped element's buffer came back")
    }
    t |> run("erase_if") @(t : T?) {
        var inscope arr <- make_bags(4)
        let before = heap_bytes_allocated()
        arr |> erase_if() $(b : Bag) {
            return b.xs[0] >= 20
        }
        let after = heap_bytes_allocated()
        t |> success(after < before, "the matched run's buffers came back")
        t |> equal(length(arr), 2)
    }
    t |> run("plain nested containers") @(t : T?) {
        var inscope arr : array<array<int>>
        arr |> resize(2)
        arr[0] |> reserve(1024)
        arr[0] |> push(1)
        arr[1] |> reserve(1024)
        arr[1] |> push(2)
        let before = heap_bytes_allocated()
        arr |> clear()
        let after = heap_bytes_allocated()
        t |> success(after < before, "clear released the inner buffers")
    }
    t |> run("heap through a fixed array") @(t : T?) {
        var inscope arr : array<FixedHeap>
        arr |> resize(2)
        arr[0].a[0] |> reserve(1024)
        arr[0].a[0] |> push(1)
        arr[0].a[1] |> reserve(1024)
        arr[0].a[1] |> push(2)
        let before = heap_bytes_allocated()
        arr |> erase(0)
        let after = heap_bytes_allocated()
        t |> success(after < before, "both fixed-slot buffers came back")
    }
}

[test(description = "array and table erase, clear, shrink and pop never call a user finalizer, while delete still runs the full teardown")]
def test_user_finalizers_never_run_implicitly(t : T?) {
    t |> run("erase, clear, shrink, pop leave the finalizer cold") @(t : T?) {
        var arr <- make_probes(4)
        g_finalized = 0
        let before = heap_bytes_allocated()
        arr |> erase(0)
        arr |> pop()
        arr |> resize(1)
        arr |> clear()
        let after = heap_bytes_allocated()
        t |> equal(g_finalized, 0)
        t |> equal(int(before), int(after))
        delete arr
    }
    t |> run("delete remains the full teardown") @(t : T?) {
        var inscope one <- make_probes(1)
        g_finalized = 0
        delete one
        t |> equal(g_finalized, 1)
    }
    t |> run("table erase and clear leave the finalizer cold too") @(t : T?) {
        var tab : table<string; Probe>
        unsafe {
            tab["a"].xs |> push(1)
            tab["b"].xs |> push(2)
        }
        g_finalized = 0
        tab |> erase("a")
        tab |> clear()
        t |> equal(g_finalized, 0)
        delete tab
    }
}

[test(description = "table erase and clear release the heap owned by the dropped values, and erasing a missing key releases nothing")]
def test_table_banner(t : T?) {
    t |> run("erase releases the dropped value's heap") @(t : T?) {
        var inscope tab : table<string; Bag>
        tab["a"].xs |> reserve(1024)
        tab["a"].xs |> push(1)
        tab["b"].xs |> push(2)
        let before = heap_bytes_allocated()
        tab |> erase("a")
        let after = heap_bytes_allocated()
        t |> success(after < before, "the dropped value's buffer came back")
        t |> equal(tab["b"].xs[0], 2)
    }
    t |> run("clear releases every value") @(t : T?) {
        var inscope tab : table<string; Bag>
        tab["a"].xs |> reserve(1024)
        tab["a"].xs |> push(1)
        tab["b"].xs |> reserve(1024)
        tab["b"].xs |> push(2)
        let before = heap_bytes_allocated()
        tab |> clear()
        let after = heap_bytes_allocated()
        t |> success(after < before, "every value's buffer came back")
        t |> equal(length(tab), 0)
    }
    t |> run("erase of a missing key releases nothing") @(t : T?) {
        var inscope tab : table<string; Bag>
        tab["a"].xs |> push(1)
        let before = heap_bytes_allocated()
        let erased = tab |> erase("zzz")
        let after = heap_bytes_allocated()
        t |> success(!erased, "missing key reports false")
        t |> equal(int(before), int(after))
    }
}

[test(description = "erase and clear on arrays and tables of borrowed pointers leave the pointees alive")]
def test_pointer_carveout(t : T?) {
    t |> run("borrowed array pointers survive erase and clear") @(t : T?) {
        var p1 = new Holder(v = 41)
        var p2 = new Holder(v = 42)
        var arr <- [p1, p2]
        arr |> erase(0)
        t |> equal(p1.v, 41)
        arr |> clear()
        t |> equal(p2.v, 42)
        // still ours to free - a double-free here would panic if erase/clear owned them
        unsafe {
            delete p1
        }
        unsafe {
            delete p2
        }
        unsafe {
            delete arr    // already cleared - buffer only, the borrowed-pointer idiom
        }
    }
    t |> run("borrowed table value pointers survive erase and clear") @(t : T?) {
        var q1 = new Holder(v = 51)
        var q2 = new Holder(v = 52)
        var tab <- {"a" => q1, "b" => q2}
        tab |> erase("a")
        t |> equal(q1.v, 51)
        tab |> clear()
        t |> equal(q2.v, 52)
        unsafe {
            delete q1
        }
        unsafe {
            delete q2
        }
        unsafe {
            delete tab    // already cleared - buffer only
        }
    }
}

[test(description = "dropping pointer-carrying composite elements skips the release, so their pointees are untouched")]
def test_composite_carveout(t : T?) {
    t |> run("pointer-carrying composites skip the banner") @(t : T?) {
        // the linq-planner shape: tuple-of-pointers elements alias live data
        var w1 = new Holder(v = 61)
        var w2 = new Holder(v = 62)
        var arr : array<tuple<Holder?; Holder?>>
        arr |> push((w1, w2))
        arr |> erase(0)
        t |> equal(w1.v, 61)
        t |> equal(w2.v, 62)
        unsafe {
            delete w1
        }
        unsafe {
            delete w2
        }
        unsafe {
            delete arr
        }
    }
}

typedef FieldOperatorPair = tuple<pair_items : array<int>; pair_number : int>

var field_operator_target : array<int>

def operator . _0(_pair : FieldOperatorPair) : array<int>& {
    unsafe {
        return field_operator_target
    }
}

[test(description = "the clone and the delete of a tuple use its elements, not an operator . of the same name")]
def test_tuple_clone_and_delete_skip_field_operator(t : T?) {
    field_operator_target <- [7, 8]
    var first : FieldOperatorPair
    first.pair_items |> push(1)
    var second : FieldOperatorPair
    second := first
    t |> equal(length(second.pair_items), 1)
    delete second
    delete first
    t |> equal(length(field_operator_target), 2)
    delete field_operator_target
}

struct ConstOwningField {
    items : array<int> const
}

[test(description = "delete of a struct frees its const array field, filled by an initializer or by a clone")]
def test_delete_frees_const_owning_field(t : T?) {
    var before = heap_bytes_allocated()
    for (_i in range(100)) {
        var b = new ConstOwningField(items <- [1, 2, 3])
        unsafe {
            delete b
        }
    }
    t |> equal(heap_bytes_allocated(), before, "an initializer")
    var a = ConstOwningField(items <- [1, 2, 3])
    before = heap_bytes_allocated()
    for (_i in range(100)) {
        var c = new ConstOwningField
        *c := a
        t |> equal(length(c.items), 3)
        unsafe {
            delete c
        }
    }
    t |> equal(heap_bytes_allocated(), before, "a clone")
}

struct Pointee {
    items : array<int>
}

[test(description = "delete of a tuple with a pointer to const element compiles and keeps the pointee")]
def test_delete_of_tuple_keeps_const_pointee(t : T?) {
    var pointee = new Pointee(items <- [1, 2, 3])
    let view : Pointee const? = pointee
    var pair = new tuple<link : Pointee const?; number : int>(link = view, number = 1)
    unsafe {
        delete pair
    }
    t |> equal(length(pointee.items), 3)
    unsafe {
        delete pointee
    }
}

struct ConstSmartToConstField {
    link : smart_ptr<TestObjectSmart const> const
}

variant SmartToConstArm {
    link : smart_ptr<TestObjectSmart const>
    number : int
}

[test(description = "delete releases a smart pointer to const: a const struct field filled by a move or by a clone, a variant element and a tuple element")]
def test_delete_releases_smart_pointer_to_const(t : T?) {
    var inscope made <- makeTestObjectSmart()
    var inscope first <- ConstSmartToConstField(link <- made)
    var inscope second : ConstSmartToConstField
    second := first
    t |> equal(smart_ptr_use_count(first.link), 2u)
    delete second
    t |> equal(smart_ptr_use_count(first.link), 1u)
    delete first
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope arm_made <- makeTestObjectSmart()
    var inscope arm <- SmartToConstArm(link <- arm_made)
    delete arm
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope pair_made <- makeTestObjectSmart()
    var inscope pair : tuple<link : smart_ptr<TestObjectSmart const>; number : int>
    unsafe {
        pair.link <- pair_made
    }
    delete pair
    t |> equal(getTotalTestObjectSmart(), 0)
}

struct ConstSmartField {
    link : smart_ptr<TestObjectSmart> const
    items : array<int>
}

variant ConstSmartArm {
    link : smart_ptr<TestObjectSmart> const
    number : int
}

[test(description = "delete releases a const smart pointer field of a struct, filled by a move or by a clone, and a const smart pointer element of a variant")]
def test_delete_releases_const_smart_pointer(t : T?) {
    var inscope made <- makeTestObjectSmart()
    var inscope first <- ConstSmartField(link <- made)
    var inscope second : ConstSmartField
    second := first
    t |> equal(smart_ptr_use_count(first.link), 2u)
    delete second
    t |> equal(smart_ptr_use_count(first.link), 1u)
    delete first
    t |> equal(getTotalTestObjectSmart(), 0)
    var inscope arm_made <- makeTestObjectSmart()
    var inscope arm <- ConstSmartArm(link <- arm_made)
    delete arm
    t |> equal(getTotalTestObjectSmart(), 0)
}

struct ConstLinkField {
    link : Pointee? const
}

[test(description = "delete of a struct frees the pointee of its const pointer to a mutable struct")]
def test_delete_frees_const_pointer_pointee(t : T?) {
    let before = heap_bytes_allocated()
    for (_i in range(100)) {
        var holder = new ConstLinkField(link = new Pointee(items <- [1, 2, 3]))
        unsafe {
            delete holder
        }
    }
    t |> equal(heap_bytes_allocated(), before)
}

variant ConstOwningVariant {
    items : array<int> const
    link : Pointee? const
    views : array<Pointee const?> const
    number : int
}

[test(description = "delete of a variant frees a const element that owns memory or points to a mutable struct, and keeps the pointees of a const array of pointers to const")]
def test_delete_frees_const_owning_variant_element(t : T?) {
    let before = heap_bytes_allocated()
    for (_i in range(100)) {
        var v = new ConstOwningVariant(items <- [1, 2, 3])
        var w = new ConstOwningVariant(link = new Pointee(items <- [1, 2, 3]))
        unsafe {
            delete v
            delete w
        }
    }
    t |> equal(heap_bytes_allocated(), before)
    var pointee = new Pointee(items <- [1, 2, 3])
    let view : Pointee const? = pointee
    var views = new ConstOwningVariant(views <- [view])
    unsafe {
        delete views
    }
    t |> equal(length(pointee.items), 3)
    unsafe {
        delete pointee
    }
}

struct ConstViews {
    list : array<Pointee const?> const
    fixed : Pointee const? const[2]
    lookup : table<int; Pointee const?> const
    nested : array<array<Pointee const?>> const
}

[test(description = "delete of a struct with const containers of pointers to const compiles, frees the containers and keeps the pointees")]
def test_delete_of_const_views_keeps_pointees(t : T?) {
    var pointee = new Pointee(items <- [1, 2, 3])
    let view : Pointee const? = pointee
    let before = heap_bytes_allocated()
    var views = new ConstViews(list <- [view], lookup <- { 1 => view }, nested <- [[view]])
    unsafe {
        delete views
    }
    t |> equal(heap_bytes_allocated(), before)
    t |> equal(length(pointee.items), 3)
    unsafe {
        delete pointee
    }
}

struct ConstValueHolder {
    fixed : Pointee const[2]
}

[test(description = "delete frees what const values own: the elements of an array, of a table and of a fixed array field, and an element of a tuple")]
def test_delete_frees_const_values(t : T?) {
    let before = heap_bytes_allocated()
    var values : array<Pointee const>
    var lookup : table<int; Pointee const>
    var holder = new ConstValueHolder
    var pair : tuple<items : array<int> const; number : int>
    unsafe {
        reinterpret<array<Pointee>&>(values) |> emplace(Pointee(items <- [1, 2, 3]))
        reinterpret<table<int; Pointee>&>(lookup) |> emplace(1, Pointee(items <- [1, 2, 3]))
        reinterpret<Pointee[2]&>(holder.fixed)[0].items <- [1, 2, 3]
        reinterpret<tuple<items : array<int>; number : int>&>(pair).items <- [1, 2, 3]
    }
    delete values
    delete lookup
    delete pair
    unsafe {
        delete holder
    }
    t |> equal(heap_bytes_allocated(), before)
}
