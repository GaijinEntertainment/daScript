options gen2
options no_unused_block_arguments = true
options no_unused_function_arguments = false

require dastest/testing_boost public
require math
require daslib/templates
require daslib/ast_boost
require daslib/fio
require daslib/strings_boost

struct ThreeInts {
    a : int
    b : int
    c : int
}

// typeinfo leaves this dimension unresolved in the first pass
let UNRESOLVED_DIM = typeinfo sizeof(type<ThreeInts>) / 4

struct WithArr {
    a : array<int>
}

variant HeapVariant {
    p : int
    w : WithArr
}

tuple HeapTuple {
    n : int
    a : array<int>
}

[test(description = "clone between two inferred variant locals copies the source's case and value")]
def test_clone_variant_between_inferred_locals(t : T?) {
    var src = HeapVariant(p = 1)
    var dst = HeapVariant(p = 2)
    dst := src
    t |> success(dst is p)
    t |> equal(dst as p, 1)
}

[test(description = "clone into an inferred variant local deep-copies a heap-owning case, so a later write to the source does not reach it")]
def test_clone_variant_deep_copies_heap_alternative(t : T?) {
    var src = HeapVariant(w = WithArr(a <- [1, 2, 3]))
    var dst = HeapVariant(p = 2)
    dst := src
    (src as w).a[0] = 100
    t |> success(dst is w)
    t |> equal(length((dst as w).a), 3)
    t |> equal((dst as w).a[0], 1)
}

[test(description = "clone from an inferred let variant into a var copies the heap-owning case")]
def test_clone_variant_from_inferred_let(t : T?) {
    let src = HeapVariant(w = WithArr(a <- [4, 5]))
    var dst = HeapVariant(p = 2)
    dst := src
    t |> success(dst is w)
    t |> equal((dst as w).a[1], 5)
}

[test(description = "clone between two inferred named-tuple locals deep-copies the array field")]
def test_clone_tuple_between_inferred_locals(t : T?) {
    var src = HeapTuple(n = 1, a <- [1, 2])
    var dst = HeapTuple(n = 2)
    dst := src
    src.a[0] = 100
    t |> equal(dst.n, 1)
    t |> equal(length(dst.a), 2)
    t |> equal(dst.a[0], 1)
}

def lambda_over_unresolved_dim(a : int[UNRESOLVED_DIM]) : int {
    let fn <- @(x : int[UNRESOLVED_DIM]) : int {
        return x[1] + length(x)
    }
    return invoke(fn, a)
}

[test(description = "a lambda whose argument is a fixed array with a dimension unresolved on the first infer pass compiles and indexes it")]
def test_lambda_with_unresolved_dim_argument(t : T?) {
    let x = fixed_array(10, 20, 30)
    t |> equal(lambda_over_unresolved_dim(x), 23)
}

def iaac_join(a : array<auto(numt)>) : numt {
    var tf : numt = numt(0)
    for (x in a) {
        tf += x
    }
    return tf
}

[unsafe_operation]
def iaac_findObject(objects : table<string; auto(TVal)>; guid : string) : TVal? {
    var foundObj : TVal?
    get(objects, guid) $(obj) {
        foundObj = unsafe(addr<TVal?>(obj))
    }
    return foundObj
}

[test(description = "an auto(T) alias bound from a container element works as a local's type, a constructor and a pointer result type")]
def test_infer_alias_and_alias_ctor(t : T?) {
    t |> run("generic join with auto alias") @(t : T?) {
        let a <- [1.0, 2.0, 3.0]
        t |> equal(iaac_join(a), 6.0)
    }
    t |> run("generic findObject with auto alias") @(t : T?) {
        let tab <- {"one" => 1, "two" => 2}
        unsafe {
            t |> equal(iaac_findObject(tab, "one") ?? 0, 1)
            t |> equal(iaac_findObject(tab, "two") ?? 0, 2)
        }
    }
}

def iaa_fold(a : array<auto(numt)>; var from : numt) : numt {
    for (x in a) {
        from += x
    }
    return from
}

[test(description = "an auto(T) alias bound by one argument types a later argument and the result")]
def test_infer_alias_argument(t : T?) {
    t |> run("fold with auto alias argument") @(t : T?) {
        let a <- [1.0, 2.0, 3.0]
        t |> equal(iaa_fold(a, 13.0), 19.0)
    }
}

def irc_logT(x : auto(numT)&) : string => typeinfo typename(type<numT>)

def irc_logTNoRef(x : auto(numT) -&) : string => typeinfo typename(type<numT>)

def irc_logTNoRefNoConst(x : auto(numT) -const -&) : string => typeinfo typename(type<numT>)

def irc_aliasLogT(x : auto(numT)&; y : numT) : string => typeinfo typename(type<numT>)

def irc_aliasLogTNoRef(x : auto(numT); y : numT -&) : string {
    let _z : auto(passT) = y
    return typeinfo typename(type<passT>)
}

def irc_aliasLogTNoRefNoConst(x : auto(numT); y : numT -const -&) : string {
    var _z : auto(passT) = y
    return typeinfo typename(type<passT>)
}

[test(description = "the -& and -const contracts strip reference and constness from an inferred auto(T), on the argument and through an alias")]
def test_infer_remove_ref_const(t : T?) {
    t |> run("auto ref inference") @(t : T?) {
        let x : auto const = 1
        t |> equal(irc_logT(x), "int const&")
        t |> equal(irc_logTNoRef(x), "int const")
        t |> equal(irc_logTNoRefNoConst(x), "int")
    }
    t |> run("alias ref inference") @(t : T?) {
        let x : auto const = 1
        t |> equal(irc_aliasLogT(x, x), "int const&")
        t |> equal(irc_aliasLogTNoRef(x, x), "int const")
        t |> equal(irc_aliasLogTNoRefNoConst(x, x), "int")
    }
}

def armr_abs(i : int) : int => abs(i)

def armr_foo(var bar : array<int>) : array<int> {
    var b & = unsafe(bar)
    b |> reserve(length(b) + 10)
    for (x in range(10)) {
        push(b, x)
    }
    return <- b
}

[test(description = "a local reference to an array argument grows the caller's array, and returning it by move empties the caller's variable")]
def test_auto_ref_and_move_ret(t : T?) {
    t |> run("auto ref and move return") @(t : T?) {
        var a <- [for (x in range(10)); 10 - x]
        var tf <- armr_foo(a)
        t |> equal(length(a), 0)
        t |> equal(length(tf), 20)
        for (x, y in range(-10, 10), tf) {
            t |> equal(armr_abs(x), y)
        }
    }
}

struct AiFoo {
    bar : int
}

let intnum = 5
let floatnum = 5.5
let stringval = "hello, world"

let some_a = "test"
let some_b <- [some_a]

def ai_foo(b : block<(a : int) : int>) => invoke(b, 3)

def foobar(b : block<(a : int; b : float) : string>) => invoke(b, 1, 2.0) + "bar"

def madd(a, b, c) => a * b + c

def take_arr(a : int[]) {
    var summ = 0
    for (x in a) {
        summ += x
    }
    return summ
}

def random_pick(source : string[]; var seed : int4&) : string => "pick_1"

def random_pick(source : tuple<string; float>[]; var seed : int4&) : string => "pick_2"

[sideeffects]
def qq(a : auto(T1); b : block<(a1 : T1; a2 : T2) : bool>; c : auto(T2)) {
    pass
}

def fn3 => 3
def fn2 => fn3() + 1
def fn1 => fn2() + 2

[test(description = "auto infers globals, fixed arrays, dims, pointers, containers, block argument and return types, function results, generics, tuples and dim-typed overloads")]
def test_auto_infer(t : T?) {
    t |> run("global infer") @(t : T?) {
        t |> equal(length(some_b), 1)
    }
    t |> run("fixed array copy and const") @(t : T?) {
        let a : int[10]
        let b = a
        let _c : auto const = b
        t |> equal(length(a), 10)
    }
    t |> run("array size deduction") @(t : T?) {
        t |> equal(take_arr(fixed_array<int>(1, 2, 3, 4)), 10)
    }
    t |> run("pointer auto-infer") @(t : T?) {
        var pFoo : AiFoo? = new AiFoo
        var pFooI : auto? = pFoo
        pFooI.bar = 1
        pFoo = pFooI
        t |> equal(pFoo.bar, 1)
    }
    t |> run("container auto-infer") @(t : T?) {
        var TT_A : array<int>
        let _TT_iA : array<auto> <- TT_A
        var TT_T : table<string; int>
        let _TT_iT : table<auto; auto> <- TT_T
        let _TT_ikT : table<auto; int> <- TT_T
        let _TT_ivT : table<string; auto> <- TT_T
    }
    t |> run("block return type infer") @(t : T?) {
        let f1 = ai_foo() $(arg : int) {
            return arg + 1
        }
        t |> equal(f1, 4)
    }
    t |> run("block argument default infer") @(t : T?) {
        let f2 = ai_foo() $(arg = 5) {
            return arg + 2
        }
        t |> equal(f2, 5)
    }
    t |> run("block full forward infer") @(t : T?) {
        let f3 = ai_foo() $(arg) {
            return arg + 3
        }
        t |> equal(f3, 6)
    }
    t |> run("block two arguments infer") @(t : T?) {
        let blah = foobar() $(ia, fb) {
            t |> equal(ia, 1)
            t |> equal(fb, 2.0)
            return "foo"
        }
        t |> equal(blah, "foobar")
    }
    t |> run("function return type infer") @(t : T?) {
        t |> equal(fn1(), 6)
    }
    t |> run("generic type deduction") @(t : T?) {
        t |> equal(madd(1, 2, 3), 5)
        t |> equal(madd(1.0, 2.0, 3.0), 5.0)
    }
    t |> run("tuple auto-infer") @(t : T?) {
        let ZZT = ("two", 2)                // nolint:LINT002 - read by typeinfo below
        t |> equal(typeinfo is_dim(ZZT), false)
        let ZZA = fixed_array(("two", 2))   // nolint:LINT002 - read by typeinfo below
        t |> equal(typeinfo is_dim(ZZA), true)
        t |> equal(typeinfo dim(ZZA), 1)
    }
    t |> run("overload by dim type") @(t : T?) {
        let s1 : string[2]
        let s2 : tuple<string; float>[3]
        var seed : int4
        t |> equal(random_pick(s1, seed), "pick_1")
        t |> equal(random_pick(s2, seed), "pick_2")
    }
    t |> run("block generic with alias") @(t : T?) {
        qq(1, $[unused_argument(XX, YY)] (XX, YY) => true, 2.0)
    }
}

// fuzzer-reached shapes: a regression here is a compiler crash or a
// spurious error, not a wrong value. A template structure's typedef
// holds a block in the dim of its own alias; template type
// expressions are never inferred, so the block reaches every
// post-infer visitor untyped and outside any function.
struct template r {
    def v => 0
    typedef r = r<iterator<a>[ @ {0 = (0, C())}]>
}

// a computed goto inside a captured block: its label lives in the
// enclosing function, which the block's own label table does not
// carry
def label_target : int => 6

[export]
def computed_goto_in_a_captured_block {
    invoke($ {
        goto label_target()
    })
    label 6:
    pass
}

// a type macro allocated with new, in the dim of an option result
// type that also holds an auto: the macro type carries no alias name,
// so an alias lookup must not match the whole result type
def new_of_type_macro_in_option_result : auto(v) | int[(new<$T>())] => 1

// a typedef over an option type sets an alias on the option, which
// the TypeDecl serializer must write
typedef option_with_an_alias = int | float

// a result type whose nested element is larger than INT_MAX: the
// debug-info walk must not ask it for a size; AOT skips it, as MSVC
// refuses any object past 0x7fffffff bytes
[export, no_aot]
def result_larger_than_int_max => new array<int[2000000000]>()

[test(description = "fuzzer-found shapes - a block in a template typedef's dim, a computed goto in a captured block, a type macro in an option result's dim, an aliased option typedef, a result type over INT_MAX - compile and run")]
def test_type_inference_fuzz(t : T?) {
    t |> equal(new_of_type_macro_in_option_result(), 1)
}

class EltClass {
    n : int
    def take(xs : array<int>) {
        n = length(xs)
    }
    def take_table(tt : table<string; int>) {
        n = length(tt)
    }
    def take_block(b : block<(x : int) : int>) {
        n = invoke(b, 20)
    }
    def via_bare() {
        take([])
    }
    def via_self() {
        self->take_table({})  // nolint:STYLE028 - the explicit receiver is the shape under test
    }
    def via_block() {
        take_block($(x) { return x + 1 })
    }
}

struct EltStruct {
    n : int
    def take(xs : array<int>) {
        n = length(xs)
    }
}

struct EltHolder {
    arr : array<int>
    pair : tuple<array<int>; string>
}

def elt_array() : array<int> {  // nolint:STYLE042 - shape under test
    return []
}

def elt_pair() : tuple<array<int>; string> {  // nolint:STYLE042 - shape under test
    return ([], "ok")
}

typedef EltPairT = tuple<array<int>; int>

[test(description = "an empty array, table or untyped block literal takes its type from a method parameter, an invoke parameter, a function or block return type, a move or copy target, a struct field and a named tuple's element")]
def test_literal_takes_target_type(t : T?) {
    t |> run("class method") @(t : T?) {
        var c = new EltClass()
        c->via_bare()
        t |> equal(c.n, 0)
        c.n = 7
        c->via_self()
        t |> equal(c.n, 0)
        c->via_block()
        t |> equal(c.n, 21)
        unsafe {
            delete c
        }
    }
    t |> run("struct method") @(t : T?) {
        var s = EltStruct(n = 5)
        s->take([])
        t |> equal(s.n, 0)
    }
    t |> run("lambda and function pointer") @(t : T?) {
        let fn = @(xs : array<int>) : int { return length(xs) }
        t |> equal(fn |> invoke([]), 0)
        let fp = @@(xs : array<int>) : int { return length(xs) }
        t |> equal(fp |> invoke([]), 0)
        let fb = @@(b : block<(x : int) : int>) : int { return invoke(b, 1) }
        t |> equal(fb |> invoke($(x) { return x + 41 }), 42)
    }
    t |> run("return") @(t : T?) {
        t |> equal(length(elt_array()), 0)
        let p <- elt_pair()
        t |> equal(length(p._0), 0)
        t |> equal(p._1, "ok")
        let fromBlock <- invoke($() : array<int> { return [] })
        t |> equal(length(fromBlock), 0)
    }
    t |> run("move and copy") @(t : T?) {
        var a : array<int>
        a |> push(1)
        a <- []  // nolint:PERF030 - shape under test
        t |> equal(length(a), 0)
        var l : lambda<(x : int) : int>
        l <- @(x) { return x * 2 }  // nolint:PERF030,STYLE011 - shape under test
        t |> equal(l |> invoke(4), 8)
        var f : function<(x : int) : int>
        f = @@(x) { return x + 1 }  // nolint:STYLE011 - shape under test
        t |> equal(f |> invoke(1), 2)
    }
    t |> run("struct field and tuple element") @(t : T?) {
        let h = EltHolder(arr = [], pair = ([], "pair"))
        t |> equal(length(h.arr), 0)
        t |> equal(length(h.pair._0), 0)
        t |> equal(h.pair._1, "pair")
        let named <- EltPairT([], 5)
        t |> equal(length(named._0), 0)
        t |> equal(named._1, 5)
    }
}

def private auto_chain_01(x : int) => auto_chain_02(x) + 1
def private auto_chain_02(x : int) => auto_chain_03(x) + 1
def private auto_chain_03(x : int) => auto_chain_04(x) + 1
def private auto_chain_04(x : int) => auto_chain_05(x) + 1
def private auto_chain_05(x : int) => auto_chain_06(x) + 1
def private auto_chain_06(x : int) => auto_chain_07(x) + 1
def private auto_chain_07(x : int) => auto_chain_08(x) + 1
def private auto_chain_08(x : int) => auto_chain_09(x) + 1
def private auto_chain_09(x : int) => auto_chain_10(x) + 1
def private auto_chain_10(x : int) => auto_chain_11(x) + 1
def private auto_chain_11(x : int) => auto_chain_12(x) + 1
def private auto_chain_12(x : int) => auto_chain_13(x) + 1
def private auto_chain_13(x : int) => auto_chain_14(x) + 1
def private auto_chain_14(x : int) => auto_chain_15(x) + 1
def private auto_chain_15(x : int) => auto_chain_16(x) + 1
def private auto_chain_16(x : int) => auto_chain_17(x) + 1
def private auto_chain_17(x : int) => auto_chain_18(x) + 1
def private auto_chain_18(x : int) => auto_chain_19(x) + 1
def private auto_chain_19(x : int) => auto_chain_20(x) + 1
def private auto_chain_20(x : int) => auto_chain_21(x) + 1
def private auto_chain_21(x : int) => auto_chain_22(x) + 1
def private auto_chain_22(x : int) => auto_chain_23(x) + 1
def private auto_chain_23(x : int) => auto_chain_24(x) + 1
def private auto_chain_24(x : int) => auto_chain_25(x) + 1
def private auto_chain_25(x : int) => auto_chain_26(x) + 1
def private auto_chain_26(x : int) => auto_chain_27(x) + 1
def private auto_chain_27(x : int) => auto_chain_28(x) + 1
def private auto_chain_28(x : int) => auto_chain_29(x) + 1
def private auto_chain_29(x : int) => auto_chain_30(x) + 1
def private auto_chain_30(x : int) => auto_chain_31(x) + 1
def private auto_chain_31(x : int) => auto_chain_32(x) + 1
def private auto_chain_32(x : int) => auto_chain_33(x) + 1
def private auto_chain_33(x : int) => auto_chain_34(x) + 1
def private auto_chain_34(x : int) => auto_chain_35(x) + 1
def private auto_chain_35(x : int) => auto_chain_36(x) + 1
def private auto_chain_36(x : int) => auto_chain_37(x) + 1
def private auto_chain_37(x : int) => auto_chain_38(x) + 1
def private auto_chain_38(x : int) => auto_chain_39(x) + 1
def private auto_chain_39(x : int) => auto_chain_40(x) + 1
def private auto_chain_40(x : int) => auto_chain_41(x) + 1
def private auto_chain_41(x : int) => auto_chain_42(x) + 1
def private auto_chain_42(x : int) => auto_chain_43(x) + 1
def private auto_chain_43(x : int) => auto_chain_44(x) + 1
def private auto_chain_44(x : int) => auto_chain_45(x) + 1
def private auto_chain_45(x : int) => auto_chain_46(x) + 1
def private auto_chain_46(x : int) => auto_chain_47(x) + 1
def private auto_chain_47(x : int) => auto_chain_48(x) + 1
def private auto_chain_48(x : int) => auto_chain_49(x) + 1
def private auto_chain_49(x : int) => auto_chain_50(x) + 1
def private auto_chain_50(x : int) => auto_chain_51(x) + 1
def private auto_chain_51(x : int) => auto_chain_52(x) + 1
def private auto_chain_52(x : int) => auto_chain_53(x) + 1
def private auto_chain_53(x : int) => auto_chain_54(x) + 1
def private auto_chain_54(x : int) => auto_chain_55(x) + 1
def private auto_chain_55(x : int) => auto_chain_56(x) + 1
def private auto_chain_56(x : int) => auto_chain_57(x) + 1
def private auto_chain_57(x : int) => auto_chain_58(x) + 1
def private auto_chain_58(x : int) => auto_chain_59(x) + 1
def private auto_chain_59(x : int) => auto_chain_60(x) + 1
def private auto_chain_60(x : int) => x

[test(description = "a call chain of functions with inferred results, each declared before its callee and deeper than the infer pass limit, compiles")]
def test_auto_result_chain_declared_caller_first(t : T?) {
    t |> equal(auto_chain_01(1), 60)
}

[template(a)]
def private make_empty_of(n : int; a : auto(TT)) : array<TT -const -#> {
    var res : array<TT -const -#>
    res |> resize(n)
    return <- res
}

def private empty_of_later_count() {
    let n = later_count()
    let arr <- make_empty_of(n, type<uint8>)
    return length(arr)
}

def private later_count() => 3

[test(description = "a caller revisited once a later function's result is inferred calls a template generic whose instance is not inferred yet, and still gets its element type")]
def test_revisited_caller_calls_template_generic(t : T?) {
    t |> equal(empty_of_later_count(), 3)
}

struct private TemplateTag {
    a : int
}

[template(tag), unused_argument(tag)]
def private is_positive_with_tag(x : int; tag : auto(TT)) : bool {
    concept_assert(!typeinfo is_pointer(tag), "the tag is not a pointer")
    return x > 0
}

var private g_later_void_calls = 0

def private is_positive_after_later_void(x : int) {
    later_void()
    return is_positive_with_tag(x, type<TemplateTag>)
}

def private later_void() {
    g_later_void_calls ++
}

struct private LateTemplateTag {
    a : int
}

def private is_later_count_positive_with_tag() {
    let n = later_count()
    return is_positive_with_tag(n, type<LateTemplateTag>)
}

[test(description = "a call to a template generic whose instance is made before its caller is revisited compiles with a typeinfo of the erased argument in the body, and returns the body's result")]
def test_revisited_caller_calls_template_generic_with_declared_result(t : T?) {
    g_later_void_calls = 0
    t |> equal(is_positive_after_later_void(1), true)
    t |> equal(is_positive_after_later_void(-1), false)
    t |> equal(g_later_void_calls, 2)
}

[test(description = "a call to a template generic whose instance is made while its caller is revisited compiles with a typeinfo of the erased argument in the body, and returns the body's result")]
def test_revisited_caller_makes_template_instance(t : T?) {
    t |> equal(is_later_count_positive_with_tag(), true)
}

def private compile_source(name, source : string;
                           blk : block<(ok : bool; program : ProgramPtr; issues : das_string)>) {
    let path = path_join(get_das_root(), "tests/language/{name}")
    var inscope access <- make_file_access("")
    set_file_source(access, path, source)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            let group = unsafe(addr(mg))
            compile_file(path, access, group, cop) $(ok; program; issues) {
                invoke(blk, ok, program, issues)
            }
        }
    }
}

[test(description = "the size-0 error of a fixed_array literal points at the literal, and no error points at no source line")]
def test_size_0_literal_error_location(t : T?) {
    let source = [
        "options gen2",
        "struct NoFields \{\}",
        "def take(_a) \{ pass; \}",
        "[export]",
        "def main \{",
        "    take(fixed_array(NoFields(), NoFields()))",
        "\}",
        ""
    ] |> join("\n")
    compile_source("_size_0.das", source) $[unused_argument(program)] (ok; program; issues) {
        t |> success(!ok, "a fixed array of a struct with no fields is refused")
        let text = string(issues)
        t |> success(find(text, "_size_0.das:6:9") >= 0, text)
        t |> success(find(text, "c++ binding") < 0, text)
    }
}

def private declared_result_caller_source() : string {
    return [
        "options gen2",
        "options auto_inline_functions = false",
        "options force_inscope_pod = true",
        "require daslib/templates",
        "",
        "[template(tag), unused_argument(tag)]",
        "def tagged(x : int; tag : auto(TT)) : bool \{",
        "    return x > 0",
        "\}",
        "",
        "def caller(x : int) : bool \{",
        "    later()",
        "    return tagged(x, type<int>)",
        "\}",
        "",
        "def later() \{",
        "    print(\"later\")",
        "\}",
        "",
        "[export]",
        "def main(x : int) : bool \{",
        "    return caller(x)",
        "\}",
        ""
    ] |> join("\n")
}

[test(description = "under force_inscope_pod a revisited caller with a declared result ends up calling the copy of a template instance without the erased argument, and the instance itself is not left in the program")]
def test_revisited_caller_with_declared_result_drops_template_instance(t : T?) {
    let source = declared_result_caller_source()
    compile_source("_template_revisit_fixture.das", source) $(ok; program; issues) {
        t |> success(ok, "the fixture compiles: {issues}")
        return if (!ok)
        var copies = 0
        var instances = 0
        program |> get_this_module |> for_each_function("") $(fn) {
            let name = string(fn.name)
            if (name |> starts_with("`template`")) {
                copies ++
            } elif (name |> starts_with("`tagged`")) {
                instances ++
            }
        }
        t |> equal(copies, 1)
        t |> equal(instances, 0)
    }
}

def private addr_cycle_source() : string {
    return [
        "options gen2",
        "",
        "let N = M + 1",
        "let M = 2",
        "",
        "def f(a : int[N]) : int \{",
        "    let _g = @@g",
        "    return length(a)",
        "\}",
        "",
        "def g(a : int[N]) : int \{",
        "    let _f = @@f",
        "    return length(a) + 1",
        "\}",
        ""
    ] |> join("\n")
}

[test(description = "two functions that take each other's address while the dimension of their argument is still unresolved compile")]
def test_address_cycle_with_pending_dimension(t : T?) {
    let source = addr_cycle_source()
    compile_source("_addr_cycle_fixture.das", source) $ [unused_argument(_p)] (ok; _p; issues) {
        t |> success(ok, "the fixture compiles: {issues}")
    }
}

def private addr_auto_f(x : int) {
    let _g = @@addr_auto_g
    return x + 1
}

def private addr_auto_g(x : int) {
    let _f = @@addr_auto_f
    return x + 2
}

def private addr_auto_self(x : int) {
    let _self = @@addr_auto_self
    return x + 3
}

[test(description = "functions with inferred results that take each other's address, or their own, compile")]
def test_address_cycle_with_inferred_results(t : T?) {
    t |> equal(addr_auto_f(1), 2)
    t |> equal(addr_auto_g(1), 3)
    t |> equal(addr_auto_self(1), 4)
}

let LOCAL_TYPEDEF_SIZE = 3

[test(description = "a local typedef with a constant expression as its dimension constructs a value")]
def test_local_typedef_dimension(t : T?) {
    typedef Sized = int[LOCAL_TYPEDEF_SIZE]
    typedef Summed = int[1 + 1]
    let made = Sized()
    let summed = Summed()
    t |> equal(length(made), 3)
    t |> equal(length(summed), 2)
    let declared : Sized
    t |> equal(length(declared), 3)
}

[test(description = "a local typedef with a constant expression as its dimension may be declared twice")]
def test_local_typedef_dimension_twice(t : T?) {
    typedef Twice = int[LOCAL_TYPEDEF_SIZE]
    typedef Twice = int[LOCAL_TYPEDEF_SIZE]
    let twice : Twice
    t |> equal(length(twice), 3)
}

[test(description = "a local typedef that names another local typedef constructs a value")]
def test_local_typedef_of_a_typedef(t : T?) {
    typedef Number = int
    typedef Sized = int[LOCAL_TYPEDEF_SIZE]
    typedef Pair = tuple<int; Number>
    typedef Nested = tuple<Pair; Sized>
    typedef Either = variant<number : Number; pair : Pair>
    let nested = Nested(Pair(1, 2), fixed_array(3, 4, 5))
    t |> equal(nested._0._1, 2)
    t |> equal(nested._1[2], 5)
    let either = Either(pair = Pair(6, 7))
    t |> success(either is pair)
    t |> equal((either as pair)._1, 7)
}
