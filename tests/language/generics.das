options gen2
require UnitTest
require math
require dastest/testing_boost public
require daslib/contracts
require _typeinfo_macro_helper

let allow_broken = false

struct Foo {
    a : int
}

struct Bar : Foo {
    b : int
}

struct Far : Bar {
    c : int
}

def test(_a : Foo; _b : Foo) => "foo foo"
def test(_a : Foo; _b : Bar) => "foo bar"
def test(_a : Bar; _b : Foo) => "bar foo"

def test_distance(t : T?) {
    t |> equal(test(Foo(uninitialized), Foo(uninitialized)), "foo foo")
    t |> equal(test(Foo(uninitialized), Bar(uninitialized)), "foo bar")
    t |> equal(test(Bar(uninitialized), Foo(uninitialized)), "bar foo")
    t |> equal(test(Far(uninitialized), Bar(uninitialized)), "foo bar")
    static_if (allow_broken) {
        test(Bar(uninitialized), Bar(uninitialized))
    }
}

def gen_1(a : Foo; b) => "Foo *"
def gen_1(a; b) => "* *"

def gen_2(a : Foo; b) => "Foo *"
def gen_2(a : Bar; b) => "Bar *"

def gen_3(arr) => "*"
def gen_3(arr : auto[]) => "[*]"
def gen_3(arr : auto[3]) => "[3]"

def gen_4(arr) => "*"
def gen_4(arr : array<auto>) => "array<*>"

def gen_5(arr : array<auto?>) => "<*?>"
def gen_5(arr : array<auto>) => "<*>"

def gen_6(arr) => "*"
def gen_6(arr : table<auto; auto?>) => "<*:*?>"
def gen_6(arr : table<int; auto>) => "<int:*>"
def gen_6(arr : table<int; auto?>) => "<int:*?>"

def gen_7(arr : tuple<auto; auto?; int>) => "<*:*?:int>"
def gen_7(arr : tuple<auto; auto; auto>) => "<*:*:*>"

def gen_8(arr : auto) => "*"
def gen_8(arr : function<(arg : auto; arg2 : int) : auto?>) => "(*:int):?"
def gen_8(arr : function<(arg : auto; arg2 : int) : auto>) => "(*:int):*"

def pick_by_constness(var value : auto(TT)) => "var"
def pick_by_constness(value : auto(TT)) => "const"

def pick_for_const_struct(value : Foo) => pick_by_constness(value)

[test(description = "a const struct takes the const overload of a generic that also has a var overload")]
def test_const_struct_takes_the_const_generic(t : T?) {
    t |> equal(pick_for_const_struct(Foo(a = 1)), "const")
}

[test(description = "overload resolution picks the most specialized generic: smallest cast distance, concrete over auto, derived over base, fixed dim, container, pointer, table, tuple and function subtypes")]
def test_partial_specialization(t : T?) {
    t |> run("cast distance") @(t : T?) {
        test_distance(t)
    }
    t |> run("non-auto more specialized than auto") @(t : T?) {
        t |> equal(gen_1(Foo(uninitialized), Foo(uninitialized)), "Foo *")
    }
    t |> run("exact type more specialized than base") @(t : T?) {
        t |> equal(gen_2(Bar(uninitialized), Foo(uninitialized)), "Bar *")
    }
    t |> run("dim specialization") @(t : T?) {
        t |> equal(gen_3(fixed_array<int>(1, 2, 3, 4)), "[*]")
        t |> equal(gen_3(fixed_array<int>(1, 2, 3)), "[3]")
    }
    t |> run("container specialization") @(t : T?) {
        let ta : array<int>
        t |> equal(gen_4(ta), "array<*>")
    }
    t |> run("pointer subtype specialization") @(t : T?) {
        let tp : array<int?>
        t |> equal(gen_5(tp), "<*?>")
    }
    t |> run("table multi-subtype specialization") @(t : T?) {
        let tt : table<int; int?>
        t |> equal(gen_6(tt), "<int:*?>")
        let tf : table<float; int?>
        t |> equal(gen_6(tf), "<*:*?>")
    }
    t |> run("tuple subtype specialization") @(t : T?) {
        let tu : tuple<float; int?; int>
        t |> equal(gen_7(tu), "<*:*?:int>")
    }
    t |> run("function signature specialization") @(t : T?) {
        let fn : function<(arg : float; arg2 : int) : void?>
        t |> equal(gen_8(fn), "(*:int):?")
    }
}

def on_armor_hit_fx_effect_es(visual_armor_hit_dot_effectName : string) {
    var tm : float3x4
    identity(tm)
    return UnitTest::start_effect(visual_armor_hit_dot_effectName, tm)
}

[test(description = "a module-qualified call to a bound generic resolves and returns its result, also from inside a function whose result type it infers")]
def test_fully_qualified_generic_name(t : T?) {
    t |> success(!on_armor_hit_fx_effect_es("test"))
    var tm : float3x4
    identity(tm)
    UnitTest::start_effect("test-test", tm)
}

def instantiated(x : auto) : int => 1

def user(x : auto) : int => instantiated(x)

def holds_void_pointer(x : auto) : bool => typeinfo is_void_pointer(x._0)

[test(description = "a generic over a tuple instantiates for a void? tuple after instances for other pointer tuples")]
def test_a_generic_over_a_tuple_instantiates_for_void_ptr_after_other_pointers(t : T?) {
    var a : int?
    var b : float?
    var c : void?
    t |> equal(user((a,)) + user((b,)) + user((c,)), 3)
}

[test(description = "a void? tuple gets its own generic instance, distinct from the int? tuple instance made before it")]
def test_a_void_ptr_tuple_gets_its_own_instance_after_one_other_pointer(t : T?) {
    var a : int?
    var c : void?
    t |> equal(holds_void_pointer((a,)), false)
    t |> equal(holds_void_pointer((c,)), true)
}

[test(description = "a variant or an iterator over void? gets its own generic instance beside the int? one")]
def test_a_variant_or_iterator_over_void_ptr_gets_its_own_instance(t : T?) {
    var va : variant<v : int?>
    let vc : variant<v : void?>
    t |> equal(user(va) + user(vc), 2)
    let ia : iterator<int?>
    let ic : iterator<void?>
    t |> equal(user(ia) + user(ic), 2)
}

[sideeffects]
def take3(t : float3) {
    feint("t={t}")
}

[export]
def indexFail(arr : Point3Array) {
    take3(arr[0])
    let t & = unsafe(arr[1])
    take3(t)
}

[export]
def swizzleFail(battleAreaPoints : Point3Array) {
    var pointStart : float2
    pointStart.x = battleAreaPoints[0].x
    feint("{pointStart}")
}

[export]
def arrayAliasFail(t : T?) {
    let foo : array<Point3> <- [float3(1, 2, 3), float3(2, 3, 4), float3(3, 4, 5)]
    temp_array_alias_example(foo) $(tfoo) {
        var f = float3(0)
        for (it in tfoo) {
            f += it
        }
        t |> equal(f, float3(6, 9, 12))
    }
}

[test(description = "a C++ type alias of float3 (Point3) behaves as float3 in typename, fields, properties, swizzles, arithmetic and aliased arrays")]
def test_type_alias(t : T?) {
    var a = UnitTest::getSamplePoint3()  // nolint:LINT003 - `let` would make typename "float3 const" and break the assert below
    t |> equal(typeinfo typename(a), "float3")
    t |> equal(UnitTest::doubleSamplePoint3(a), float3(0, 2, 4))
    // also swizzle
    var foo : TestObjectFoo
    t |> success(typeinfo is_dim(foo.fooArray) && typeinfo dim(foo.fooArray) == 3)
    foo.hit = UnitTest::getSamplePoint3()
    t |> success(foo.hit.x == 0.0 && foo.hit.y == 1.0 && foo.hit.z == 2.0)
    let qq = foo.hit
    t |> success(qq.x == 0.0 && qq.y == 1.0 && qq.z == 2.0)
    let qq1 = UnitTest::getSamplePoint3()
    t |> success(qq1.x == 0.0 && qq1.y == 1.0 && qq1.z == 2.0)
    let qq2 = foo.hitPos
    t |> success(qq2.x == 0.0 && qq2.y == 1.0 && qq2.z == 2.0)
    var qq3 = foo.hitPos  // nolint:LINT003 - the var twin of qq2 is the tested construct
    t |> success(qq3.x == 0.0 && qq3.y == 1.0 && qq3.z == 2.0)
    let qq4 = foo.hitPosRef * float3(1)
    t |> success(qq4.x == 0.0 && qq4.y == 1.0 && qq4.z == 2.0)
    var hitDir = normalize(-foo.hit |> UnitTest::doubleSamplePoint3())
    let nhd = normalize(-float3(0, 2, 4))
    t |> success(hitDir.x == nhd.x && hitDir.y == nhd.y && hitDir.z == nhd.z)
    hitDir = normalize(-foo.hit)
    let nhdh = normalize(-float3(0, 1, 2))
    t |> success(hitDir.x == nhdh.x && hitDir.y == nhdh.y && hitDir.z == nhdh.z)
    t |> equal(foo.wordFoo, "foo")

    testPoint3Array() $(arr) {
        t |> equal(arr |> length, 10)
        for (p in arr) {
            t |> success(p.x == 1.0 && p.y == 2.0 && p.z == 3.0)
        }
    }

    arrayAliasFail(t)
}

[type_function, unused_argument(a)]
def take(a : auto(TT); a1, a2 : int) => typeinfo sizeof(type<TT>) + a1 + a2

[test(description = "a [type_function] takes a type<T> argument and computes from its size")]
def test_type_function(t : T?) {
    let size = take(type<int>, 1, 2)
    t |> equal(7, size)
}

def foo(var a : int& | auto) {
    a = 42
}

def bar(var a : auto | int&) {
    a = 42
}

[test(description = "an option type picks its first matching alternative, so int& | auto binds by reference and auto | int& by value")]
def test_option_type(t : T?) {
    t |> run("preserve ref") @(t : T?) {
        var a : int
        bar(a)              // match foo(auto), not foo(int&)
        t |> equal(0, a)
        foo(a)              // match foo(int &), not foo(auto)
        t |> equal(42, a)
    }
}

def take_not(a) => 1

[!expect_dim(a)]
def take_not(a) => 2

[expect_any_tuple(a) || expect_any_variant(a)]
def take_or(a) => 1

def take_or(a) => 2

[expect_any_tuple(a) && expect_any_variant(b)]
def take_and(a, b) => 1

def take_and(a, b) => 2

[expect_any_tuple(a) ^^ expect_any_variant(b)]
def take_xor(a, b) => 1

def take_xor(a, b) => 2

variant CtFoo {
    i : int
    f : float
}

[test(description = "contract annotations combine with !, ||, && and ^^ to gate which generic overload a call picks")]
def test_logical_ops(t : T?) {
    t |> run("!") @(t : T?) {
        let a : int[3]
        t |> equal(1, take_not(a))
        t |> equal(2, take_not(13))
    }
    t |> run("||") @(t : T?) {
        t |> equal(2, take_or(13))
        t |> equal(1, take_or((1, "2", 3.)))
        t |> equal(1, take_or(CtFoo(i = 1)))
    }
    t |> run("&&") @(t : T?) {
        t |> equal(2, take_and(13, 13))
        t |> equal(2, take_and(13, CtFoo(i = 1)))
        t |> equal(2, take_and((1, "2", 3.), 13))
        t |> equal(1, take_and((1, "2", 3.), CtFoo(i = 1)))
    }
    t |> run("^^") @(t : T?) {
        t |> equal(2, take_xor(13, 13))
        t |> equal(1, take_xor(13, CtFoo(i = 1)))
        t |> equal(1, take_xor((1, "2", 3.), 13))
        t |> equal(2, take_xor((1, "2", 3.), CtFoo(i = 1)))
    }
}

[sideeffects]
def take_i(a : auto ==&) => false

[sideeffects]
def take_i(a : auto& ==&) => true

[sideeffects]
def tam(var a : auto(TT)& ==&) : array<TT -const -&> {
    var A : array<TT -const -&>
    A |> emplace(a)
    return <- A
}

[sideeffects]
def tam(var a : auto(TT) ==&) : array<TT -const -&> {
    var A : array<TT -const -&>
    A |> push(a + 1)
    return <- A
}

[test(description = "the ==& contract routes a reference argument and a value argument to different generic overloads")]
def test_builtin_contracts(t : T?) {
    t |> run("==&") @(t : T?) {
        var a = 1
        t |> equal(true, take_i(a))
        t |> equal(false, take_i(1))
        let A <- tam(1)
        t |> equal(1, length(A))
        t |> equal(2, A[0])
        let B <- tam(a)
        t |> equal(1, length(B))
        t |> equal(1, B[0])
        t |> equal(0, a)
    }
}

typedef SizeProbe0 = tuple<int; int>
typedef SizeProbe1 = tuple<SizeProbe0; SizeProbe0>
typedef SizeProbe2 = tuple<SizeProbe1; SizeProbe1>
typedef SizeProbe3 = tuple<SizeProbe2; SizeProbe2>
typedef SizeProbe4 = tuple<SizeProbe3; SizeProbe3>
typedef SizeProbe5 = tuple<SizeProbe4; SizeProbe4>
typedef SizeProbe6 = tuple<SizeProbe5; SizeProbe5>
typedef SizeProbe7 = tuple<SizeProbe6; SizeProbe6>
typedef SizeProbe8 = tuple<SizeProbe7; SizeProbe7>
typedef SizeProbe9 = tuple<SizeProbe8; SizeProbe8>
typedef SizeProbe10 = tuple<SizeProbe9; SizeProbe9>

def size_of_argument(a) : int => typeinfo sizeof(a)

[test(description = "a generic is instanced with an argument type of exactly 4096 type nodes, the instance size limit")]
def test_generic_instance_at_the_size_limit(t : T?) {
    let probe : tuple<SizeProbe10>
    t |> equal(size_of_argument(probe), 8192)
}

let PICK_DIM = 3

let PICK_SAMPLE = 1.0

def pick_named_dim(_a : int[PICK_DIM]; _b : auto) : int => 1

def pick_named_dim(_a : auto; _b : auto) : int => 2

def pick_typedecl(_a : typedecl(PICK_SAMPLE)) : int => 1

def pick_typedecl(_a : auto) : int => 2

[test(description = "a generic whose argument is a fixed array with a named dimension, or a typedecl of a constant, is chosen over a generic that takes any type")]
def test_generic_argument_type_expression(t : T?) {
    let three : int[3]
    let four : int[4]
    t |> equal(pick_named_dim(three, 0), 1)
    t |> equal(pick_named_dim(four, 0), 2)
    t |> equal(pick_typedecl(2.0), 1)
    t |> equal(pick_typedecl(2), 2)
}

[test(description = "a call ahead of an overload whose signature names a later typedef or a named dimension waits for that signature, and does not take the generic that takes any type")]
def test_call_ahead_of_unresolved_overload(t : T?) {
    let three : int[3]
    t |> equal(pick_late_alias(2.0), 1)
    t |> equal(pick_late_alias(2), 2)
    t |> equal(pick_late_dim(three), 1)
    t |> equal(pick_late_generic_alias(2.0, 0), 1)
    t |> equal(pick_late_generic_alias(2, 0), 2)
}

def pick_late_alias(_a : LatePickFloat) : int => 1

def pick_late_alias(_a : auto) : int => 2

def pick_late_dim(_a : int[PICK_DIM]) : int => 1

def pick_late_dim(_a : auto) : int => 2

def pick_late_generic_alias(_a : LatePickFloat; _b : auto) : int => 1

def pick_late_generic_alias(_a : auto; _b : auto) : int => 2

typedef LatePickFloat = float

[test(description = "a call ahead of a generic whose argument names a typedef that takes a second pass to resolve waits for that typedef, and does not take the generic that takes any type")]
def test_call_ahead_of_second_pass_typedef_generic(t : T?) {
    t |> equal(pick_second_pass_alias(2.0, 0), 1)
    t |> equal(pick_second_pass_alias(2, 0), 2)
}

def pick_second_pass_alias(_a : SecondPassPickAlias; _b : auto) : int => 1

def pick_second_pass_alias(_a : auto; _b : auto) : int => 2

typedef SecondPassPickAlias = typedecl(second_pass_pick_sample())

def second_pass_pick_sample() => 1.0

struct PickNotAKey {
    a : array<int>
}

[test(description = "a generic argument that mixes the generic's own type variable with a typedef that takes a second pass waits for that typedef, and one whose resolved typedef makes no valid type is a plain mismatch that leaves the other overload callable")]
def test_generic_argument_alias_mix(t : T?) {
    t |> equal(pick_mixed_alias((2.0, 1), 1), 1)
    t |> equal(pick_mixed_alias(2, 1), 2)
    t |> equal(pick_bad_key_alias(5, 0), 2)
}

def pick_mixed_alias(_a : tuple<SecondPassPickAlias; TT>; _b : auto(TT)) : int => 1

def pick_mixed_alias(_a : auto; _b : auto) : int => 2

def pick_bad_key_alias(_a : table<PickBadKeyAlias; int>; _b : auto) : int => 1

def pick_bad_key_alias(_a : auto; _b : auto) : int => 2

typedef PickBadKeyAlias = PickNotAKey

let PICK_TYPEDECL_INT = 1

def pick_typedecl_pair(_a : typedecl(PICK_SAMPLE)) : int => 1

def pick_typedecl_pair(_a : typedecl(PICK_TYPEDECL_INT)) : int => 2

def pick_own_alias(_a : auto(PickOwnAlias); _b : PickOwnAlias) : string =>
    typeinfo typename(type<PickOwnAlias>)

[test(description = "two generics that differ only in the expression of a typedecl argument both declare and each takes its own type, and a generic's own type variable is not replaced by a module typedef of the same name")]
def test_generic_typedecl_pair_and_own_alias(t : T?) {
    t |> equal(pick_typedecl_pair(2.0), 1)
    t |> equal(pick_typedecl_pair(2), 2)
    t |> equal(pick_own_alias(1.0, 2.0), "float const")
}

typedef PickOwnAlias = int

def pick_before_resolved() : int => pick_same_pass(2.0)

def pick_same_pass(_a : SamePassFloat) : int => 1

def pick_same_pass(_a : auto) : int => 2

def pick_after_resolved() : int => pick_same_pass(2.0)

typedef SamePassFloat = float

[test(description = "a call that waited on an unresolved signature leaves no cached mismatch behind: a later call with the same argument types, visited after the signature resolved in the same pass, takes the resolved overload")]
def test_pending_lookup_is_not_cached(t : T?) {
    t |> equal(pick_before_resolved(), 1)
    t |> equal(pick_after_resolved(), 1)
}

[test(description = "a call ahead of a generic whose typedecl argument takes a second pass, and a global initializer that calls a generic with a named dimension, both take that generic and not the one that takes any type")]
def test_second_pass_typedecl_and_global_init(t : T?) {
    t |> equal(pick_second_pass_typedecl(2.0, 0), 1)
    t |> equal(pick_second_pass_typedecl(2, 0), 2)
    t |> equal(g_pick_named_dim, 1)
}

let g_pick_named_dim = pick_named_dim(pick_three(), 0)

def pick_three() {
    var a : int[3]
    return <- a
}

def pick_second_pass_typedecl(_a : typedecl(second_pass_pick_sample()); _b : auto) : int => 1

def pick_second_pass_typedecl(_a : auto; _b : auto) : int => 2

def nested_option(x : array<int | auto> | table<int; auto>) => typeinfo is_table(x)

[test(description = "an option type inside another option type matches the argument")]
def test_nested_option(t : T?) {
    let floats <- [1.0]
    let ints <- [1]
    let names <- { 1 => "one" }
    t |> success(!nested_option(floats))
    t |> success(!nested_option(ints))
    t |> success(nested_option(names))
}

def pointer_or_int(x : auto(TT); y : TT? | int) => y == null

def pair_or_triple(x : auto(TT); y : tuple<TT; TT> | tuple<int; int; int>) =>
    typeinfo sizeof(y) / typeinfo sizeof(x)

[test(description = "an option that uses another argument's type matches null and a tuple of another size")]
def test_option_with_bound_alias(t : T?) {
    t |> success(pointer_or_int("", null))
    t |> equal(pair_or_triple(1, (1, 2)), 2)
    t |> equal(pair_or_triple(1, (1, 2, 3)), 3)
}

def bound_later(x : tuple<TT; auto(TT)>) => typeinfo sizeof(type<TT>)

def bound_by_next_argument(x : array<TT>; y : auto(TT)) => typeinfo sizeof(type<TT>)

[test(description = "an alias read before the auto that binds it takes the type of that auto")]
def test_alias_read_before_its_binding(t : T?) {
    t |> equal(bound_later((1l, 2l)), 8)
    t |> equal(bound_by_next_argument([1l], 2l), 8)
}

enum private ThreeValues {
    one
    two
    three
}

[test(description = "a generic uses a typeinfo macro its own module requires when the caller does not require it")]
def test_typeinfo_macro_of_the_generic_module(t : T?) {
    t |> equal(count_of_values(ThreeValues.one), 3)
}
