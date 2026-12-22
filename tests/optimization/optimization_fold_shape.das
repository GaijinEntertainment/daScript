options gen2
options rtti
options no_coverage // shape pins: injected coverage calls legitimately block the folds
// shape pins: splices rewrite the very call shapes the folds are
// probed on
options auto_inline_functions = false

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require daslib/defer
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _optimized_body_helper

// structural FIRED proof for the ConstFolding algebraic identities:
// inspects the post-optimize AST of the target functions below and
// asserts the rewrite actually happened. the behavioral half (value
// preservation, purity gates) lives in optimization.das — a silently
// disabled fold passes there but fails here.

[export]
def target_mul_one(x : int) : int => x * 1

[export]
def target_add_zero(f : float) : float => f + 0.0

[export]
def target_mul_zero(x : int) : int => x * 0

[export]
def target_compare_flip(x : int) : bool => !(x < 5)

[export]
def target_cast(x : int) : int => int(x)  // nolint:PERF020 -- deliberate: the fold under test

[export]
def target_not_not(b : bool) : bool => !!b

[export]
def target_tern_bool(x : int) : bool => x > 3 ? true : false

[export]
def target_dead_while(x : int) : int {
    var acc = x
    while (false) {
        acc ++
    }
    return acc
}

[export]
def target_dead_for(x : int) : int {
    var acc = x
    for (_i in range(3, 3)) {
        acc ++
    }
    return acc
}

[export]
def target_splat(v : float3; s : float) : float3 => v * float3(s)

[export]
def target_splat_swap(v : float3; s : float) : float3 => float3(s) * v

[export]
def target_div_one(f : float) : float => f / 1.0

[export]
def target_shift_zero(u : uint) : uint => u << 0u

[export]
def target_xor_self(u : uint) : uint => u ^ u  // nolint:LINT007 -- deliberate: the fold under test

[export]
def target_and_false(b : bool) : bool => b && false

[export]
def target_reassoc(f : float) : float => (f + 1.0) + 2.0

// ===== Expression::sameAs powered folds (same-shape operands beyond
// bare vars) =====

struct SamePair {
    a : int
    b : int
}

var g_side = 0

def bump_side() : int {
    g_side ++
    return g_side
}

[export]
def target_xor_self_field(s : SamePair) : int =>
    s.a ^ s.a  // nolint:LINT007 -- deliberate: the fold under test

[export]
def target_sub_self_swizzle(v : int2) : int =>
    v.x - v.x  // nolint:LINT007 -- deliberate: the fold under test

[export]
def target_and_self_at(arr : int[4]; i : int) : int =>
    arr[i] & arr[i]  // nolint:LINT007 -- deliberate: the fold under test

[export]
def target_tern_same_arms(c : bool; s : SamePair) : int =>
    c ? s.b : s.b  // nolint:LINT008 -- deliberate: the fold under test

[export]
def target_sub_self_impure() : int =>
    bump_side() - bump_side()  // nolint:LINT007 -- deliberate: impure operands must NOT fold

[export]
def target_sub_self_float(f : float) : float =>
    f - f  // nolint:LINT007 -- deliberate: stays without fast_math (inf/NaN)

// ===== CondFolding: if/else-return => ternary =====

[export]
def target_elif_chain(x : int) : int {
    if (x > 10) {
        return 3
    } elif (x > 5) {
        return 2
    } elif (x > 0) {
        return 1
    } else {
        return 0
    }
}

[export]
def target_void_return_pure(b : bool) {
    if (b) { // nolint:LINT009 -- deliberate: equivalent void arms are the fold under test
        return
    } else {
        return
    }
}

[export]
def target_void_return_impure() {
    if (bump_side() > 0) { // nolint:LINT009 -- deliberate: equivalent void arms are the fold under test
        return
    } else {
        return
    }
}

[export]
def target_defer_in_arm(c : bool) : int {
    if (c) {
        defer() {
            g_side++
        }
        return 1
    } else {
        return 2
    }
}

def has(s, sub : string) : bool => find(s, sub, 0) >= 0

[test(description = "algebraic identity folds rewrite the post-optimize AST - x*1, x+0, x*0, double negation, same-type casts, dead loops, splat collapse, x^x - while reassociation stays off without fast_math")]
def test_identity_folds_fired(t : T?) {
    ast_gc_guard() {
        t |> run("x*1 leaves no multiply") @(t : T?) {
            let b = body_of(t, "target_mul_one")
            t |> success(!has(b, "*"), "no `*` survives: {b}")
            t |> success(has(b, "return x"), "operand returned directly: {b}")
        }
        t |> run("x+0.0 leaves no add") @(t : T?) {
            let b = body_of(t, "target_add_zero")
            t |> success(!has(b, "+"), "no `+` survives: {b}")
        }
        t |> run("x*0 becomes the zero constant") @(t : T?) {
            let b = body_of(t, "target_mul_zero")
            t |> success(!has(b, "*"), "no `*` survives: {b}")
            t |> success(has(b, "return 0"), "constant zero returned: {b}")
        }
        t |> run("!(a<b) becomes the flipped compare") @(t : T?) {
            let b = body_of(t, "target_compare_flip")
            t |> success(!has(b, "!"), "no `!` survives: {b}")
            t |> success(has(b, ">="), "flipped compare present: {b}")
        }
        t |> run("same-type cast is erased") @(t : T?) {
            let b = body_of(t, "target_cast")
            t |> success(!has(b, "int("), "no cast call survives: {b}")
        }
        t |> run("!!x is erased") @(t : T?) {
            let b = body_of(t, "target_not_not")
            t |> success(!has(b, "!"), "no `!` survives: {b}")
        }
        t |> run("c ? true : false becomes c") @(t : T?) {
            let b = body_of(t, "target_tern_bool")
            t |> success(!has(b, "?"), "no ternary survives: {b}")
        }
        t |> run("while(false) is removed") @(t : T?) {
            let b = body_of(t, "target_dead_while")
            t |> success(!has(b, "while"), "no while survives: {b}")
        }
        t |> run("for over const empty range is removed") @(t : T?) {
            let b = body_of(t, "target_dead_for")
            t |> success(!has(b, "for"), "no for survives: {b}")
        }
        t |> run("v*float3(s) collapses the splat") @(t : T?) {
            let b = body_of(t, "target_splat")
            t |> success(!has(b, "float3("), "no splat ctor survives: {b}")
            t |> success(has(b, "v * s"), "vec*scalar form present: {b}")
        }
        t |> run("float3(s)*v collapses the splat (the swap arm, both operands pure)") @(t : T?) {
            let b = body_of(t, "target_splat_swap")
            t |> success(!has(b, "float3("), "no splat ctor survives: {b}")
            t |> success(has(b, "v * s"), "swapped to vec*scalar: {b}")
        }
        t |> run("x/1.0 leaves no divide") @(t : T?) {
            let b = body_of(t, "target_div_one")
            t |> success(!has(b, "/"), "no `/` survives: {b}")
        }
        t |> run("x<<0 leaves no shift") @(t : T?) {
            let b = body_of(t, "target_shift_zero")
            t |> success(!has(b, "<<"), "no `<<` survives: {b}")
        }
        t |> run("x^x becomes the zero constant") @(t : T?) {
            let b = body_of(t, "target_xor_self")
            t |> success(!has(b, "^"), "no `^` survives: {b}")
        }
        t |> run("x && false becomes false") @(t : T?) {
            let b = body_of(t, "target_and_false")
            t |> success(!has(b, "&&"), "no `&&` survives: {b}")
            t |> success(has(b, "return false"), "constant false returned: {b}")
        }
        t |> run("reassociation stays OFF without fast_math") @(t : T?) {
            let b = body_of(t, "target_reassoc")
            t |> success(has(b, "1f") && has(b, "2f"), "chain not regrouped: {b}")
        }
    }
}

[test(description = "folds on structurally identical pure operands - fields, swizzles, index reads, ternary arms - fire, while impure operands and float f - f without fast_math do not fold")]
def test_same_as_folds_fired(t : T?) {
    ast_gc_guard() {
        t |> run("s.a ^ s.a becomes the zero constant") @(t : T?) {
            let b = body_of(t, "target_xor_self_field")
            t |> success(!has(b, "^"), "no `^` survives: {b}")
            t |> success(has(b, "return 0"), "constant zero returned: {b}")
        }
        t |> run("v.x - v.x becomes the zero constant") @(t : T?) {
            let b = body_of(t, "target_sub_self_swizzle")
            t |> success(!has(b, "-"), "no `-` survives: {b}")
            t |> success(has(b, "return 0"), "constant zero returned: {b}")
        }
        t |> run("arr[i] & arr[i] keeps a single read") @(t : T?) {
            let b = body_of(t, "target_and_self_at")
            t |> success(!has(b, "&"), "no `&` survives: {b}")
            t |> success(has(b, "arr[i]"), "single indexed read kept: {b}")
        }
        t |> run("c ? s.b : s.b collapses to the arm") @(t : T?) {
            let b = body_of(t, "target_tern_same_arms")
            t |> success(!has(b, "?"), "no ternary survives: {b}")
            t |> success(has(b, "s.b"), "arm kept: {b}")
        }
        t |> run("impure same-shape operands do NOT fold") @(t : T?) {
            let b = body_of(t, "target_sub_self_impure")
            t |> success(has(b, "bump_side"), "calls kept: {b}")
            t |> success(has(b, "-"), "subtract kept: {b}")
        }
        t |> run("f - f stays OFF without fast_math") @(t : T?) {
            let b = body_of(t, "target_sub_self_float")
            t |> success(has(b, "f - f"), "float self-sub not folded: {b}")
        }
    }
}

[test(description = "if/else-return chains fold into ternaries and void arms with a pure condition fold away, while an impure condition or a finally section blocks the fold")]
def test_cond_folds_fired(t : T?) {
    ast_gc_guard() {
        t |> run("elif chain of returns collapses fully") @(t : T?) {
            // regression: the inner fold leaves a naked ExprReturn as if_false,
            // which the outer level used to reject (rtti_isBlock) — jamming after
            // one level
            let b = body_of(t, "target_elif_chain")
            t |> success(!has(b, "if"), "no `if` survives: {b}")
            t |> success(has(b, "?"), "ternary chain present: {b}")
        }
        t |> run("void arms with pure cond fold away") @(t : T?) {
            let b = body_of(t, "target_void_return_pure")
            t |> success(!has(b, "if"), "no `if` survives: {b}")
        }
        t |> run("void arms with impure cond keep the call") @(t : T?) {
            // regression: this used to fold to a bare return, dropping the call
            let b = body_of(t, "target_void_return_impure")
            t |> success(has(b, "bump_side"), "condition side effect kept: {b}")
        }
        t |> run("arm with a finally section does not fold") @(t : T?) {
            // regression: `if (c) { return 1 } finally { ... } else { return 2 }`
            // — the shape defer() leaves — used to fold to a ternary, dropping
            // the finally
            let b = body_of(t, "target_defer_in_arm")
            t |> success(has(b, "finally"), "finally section kept: {b}")
        }
    }
}

[test(description = "same-shape folds preserve values, and impure same-shape operands still evaluate exactly twice")]
def test_same_as_folds_behavior(t : T?) {
    t |> run("values preserved") @(t : T?) {
        t |> equal(target_xor_self_field(SamePair(a = 77, b = 5)), 0)
        t |> equal(target_sub_self_swizzle(int2(9, 4)), 0)
        t |> equal(target_and_self_at(fixed_array(3, 5, 7, 9), 2), 7)
        t |> equal(target_tern_same_arms(true, SamePair(a = 1, b = 42)), 42)
        t |> equal(target_tern_same_arms(false, SamePair(a = 1, b = 42)), 42)
    }
    t |> run("impure operands evaluate exactly twice") @(t : T?) {
        g_side = 0
        t |> equal(target_sub_self_impure(), -1)
        t |> equal(g_side, 2)
    }
}

def fold_shape_addr_target(a, b : int) : int => a + b

[export]
def target_addr_cast : uint64 => unsafe(reinterpret<uint64>(@@fold_shape_addr_target))

[export]
def target_addr_caller : uint64 => target_addr_cast() + 1ul

[export]
def target_addr_taken : bool => @@fold_shape_addr_target != null

[export]
def target_addr_taken_caller : bool => target_addr_taken()

[export]
def target_string_cast : uint64 => unsafe(reinterpret<uint64>("fold_shape"))

[export]
def target_string_cast_caller : uint64 => target_string_cast() + 1ul

[export]
def target_pointer_cast : uint64 {
    var slot = 1
    return unsafe(reinterpret<uint64>(unsafe(addr(slot))))
}

[export]
def target_pointer_cast_caller : uint64 => target_pointer_cast() + 1ul

[test(description = "a call whose result is built from a function address is not folded into a constant")]
def test_function_address_is_not_folded(t : T?) {
    t |> success(body_of(t, "target_addr_caller") |> find("target_addr_cast") >= 0,
        "the address cast stays a call")
    t |> success(body_of(t, "target_addr_taken_caller") |> find("target_addr_taken") >= 0,
        "a function that takes an address stays a call")
}

[test(description = "a call whose result is a string or a pointer reinterpreted as an integer is not folded into a constant")]
def test_address_cast_is_not_folded(t : T?) {
    t |> success(body_of(t, "target_string_cast_caller") |> find("target_string_cast") >= 0,
        "the string's address stays a call")
    t |> success(body_of(t, "target_pointer_cast_caller") |> find("target_pointer_cast") >= 0,
        "the pointer's address stays a call")
}

let K_PICKED : int = 7

[export]
def target_reference_reads_global() : int {
    let x & = K_PICKED
    let p = unsafe(addr(x))
    return *p + x
}

[export]
def target_reference_is_global() : bool {
    let x & = K_PICKED
    return unsafe(addr(x)) == unsafe(addr(K_PICKED))
}

[test(description = "a reference local bound to a const global has the global's address, and a read through that address finds the value")]
def test_reference_to_const_global_is_not_folded(t : T?) {
    t |> equal(target_reference_reads_global(), 14)
    t |> success(target_reference_is_global(), "the reference is the global itself")
}

def walk_down(n : int) {
    var i = n
    while (i > 0) {
        i--
    }
}

def sum_up(n : int) {
    var s = 0
    for (i in range(n)) {
        s += i
    }
}

[export]
def target_unended_call(n : int) {
    walk_down(n)
    sum_up(n)
}

[test(description = "an unused call to a function with a while loop is kept, and one to a function with a for over a range is dropped")]
def test_unused_call_that_may_not_end(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_unended_call")
        t |> success(has(b, "walk_down"), "the while call survives: {b}")
        t |> success(!has(b, "sum_up"), "the range for call is dropped: {b}")
    }
}

[export]
def target_goto_walk(n : int) : int {
    var i = n
    label 0:
    if (i > 0) {
        i--
        goto label 0
    }
    return i
}

[export]
def target_table_walk(t : table<int; int>) : int {
    var total = 0
    for (k, v in keys(t), values(t)) {
        total += k + v
    }
    return total
}

[export]
def target_iterator_walk(var it : iterator<int>) : int {
    var total = 0
    for (x in it) {
        total += x
    }
    return total
}

[export]
def target_array_walk(a : array<int>; b : int[4]) : int {
    var total = 0
    for (x, y in a, b) {
        total += x + y
    }
    return total
}

[export]
def target_removed_while(n : int) : int {
    var i = n
    while (false) {
        i++
    }
    return i
}

def may_not_end(nm : string) : bool {
    var res = false
    compiling_module() |> for_each_function(nm) $(func) {
        res = func.sideEffectFlags.mayNotEnd
    }
    return res
}

[test(description = "a function is marked as one that may not end by a while, a goto or a for over an iterator, and not by a for over a range, an array, a fixed array or the keys and values of a table, nor by a while the optimizer removed")]
def test_may_not_end_mark(t : T?) {
    ast_gc_guard() {
        t |> success(may_not_end("walk_down"), "a while")
        t |> success(may_not_end("target_goto_walk"), "a goto")
        t |> success(may_not_end("target_iterator_walk"), "a for over an iterator")
        t |> success(!may_not_end("sum_up"), "a for over a range")
        t |> success(!may_not_end("target_array_walk"), "a for over an array and a fixed array")
        t |> success(!may_not_end("target_table_walk"), "a for over keys and values")
        t |> success(!may_not_end("target_removed_while"), "a while the optimizer removed")
    }
}

def stuck_unless_zero(n : int) : int {
    var i = n
    while (i != 0) {
        i = i | 1
    }
    return i
}

def goto_unless_zero(n : int) : int {
    var i = n
    label 0:
    if (i != 0) {
        i = i | 1
        goto label 0
    }
    return i
}

def count_to(n : int) : int {
    var total = 0
    for (i in count()) {
        if (i >= n) {
            break
        }
        total += i
    }
    return total
}

var g_never = 0

[export]
def target_unfinished_fold() : int => g_never != 0 ? stuck_unless_zero(1) : stuck_unless_zero(0) + 7

[export]
def target_goto_fold() : int => g_never != 0 ? goto_unless_zero(1) : goto_unless_zero(0) + 7

[export]
def target_iterator_fold() : int => count_to(3)

[test(description = "a fold that does not end is left for run time whether its loop is a while or a goto, a fold that ends still folds, and a for over an iterator is never folded")]
def test_fold_loop_budget(t : T?) {
    ast_gc_guard() {
        t |> run("a while past the loop budget keeps its call, one that ends folds") @(t : T?) {
            g_never = 0
            let b = body_of(t, "target_unfinished_fold")
            t |> success(has(b, "stuck_unless_zero(1)"), "the endless call survives: {b}")
            t |> success(!has(b, "stuck_unless_zero(0)"), "the ending call folded: {b}")
            t |> equal(target_unfinished_fold(), 7)
        }
        t |> run("a goto past the loop budget keeps its call, one that ends folds") @(t : T?) {
            g_never = 0
            let b = body_of(t, "target_goto_fold")
            t |> success(has(b, "goto_unless_zero(1)"), "the endless call survives: {b}")
            t |> success(!has(b, "goto_unless_zero(0)"), "the ending call folded: {b}")
            t |> equal(target_goto_fold(), 7)
        }
        t |> run("a for over an iterator is left for run time") @(t : T?) {
            let b = body_of(t, "target_iterator_fold")
            t |> success(has(b, "count_to(3)"), "the call survives: {b}")
            t |> equal(target_iterator_fold(), 3)
        }
    }
}

let K_OTHER : int = 11

[export]
def target_ternary_let(c : bool) : int {
    let x = c ? K_PICKED : K_OTHER
    return x
}

[export]
def target_ternary_nested(c, d : bool) : int {
    let x = c ? K_PICKED : (d ? K_OTHER : K_PICKED)
    return x
}

[export]
def target_ternary_mixed(c : bool; n : int) : int {
    var q = n
    q++
    let x = c ? K_PICKED : q
    q++
    return x + q
}

[export]
def target_ternary_copy(var p : int?; c : bool) {
    *p = c ? K_PICKED : K_OTHER
}

[test(description = "a const global read as an arm of a ternary folds to its value when the ternary initializes a local or, with const globals in every arm, is the right of a copy")]
def test_const_global_ternary_arms_fold(t : T?) {
    ast_gc_guard() {
        let targets = fixed_array(
            "target_ternary_let",
            "target_ternary_nested",
            "target_ternary_mixed",
            "target_ternary_copy"
        )
        for (nm in targets) {
            t |> run(nm) @(t : T?) {
                let b = body_of(t, nm)
                t |> success(!has(b, "K_PICKED") && !has(b, "K_OTHER"),
                    "no arm reads a const global: {b}")
            }
        }
    }
    for (c in [true, false]) {
        let picked = c ? 7 : 11
        var a = 0
        target_ternary_copy(unsafe(addr(a)), c)
        t |> equal(a, picked)
        t |> equal(target_ternary_let(c), picked)
        t |> equal(target_ternary_nested(c, true), picked)
    }
    t |> equal(target_ternary_nested(false, false), 7)
    t |> equal(target_ternary_mixed(true, 4), 13)
    t |> equal(target_ternary_mixed(false, 4), 11)
}

[export]
def target_ternary_reference(c : bool) : bool {
    unsafe {
        let x & = c ? K_PICKED : K_OTHER
        return addr(x) == (c ? addr(K_PICKED) : addr(K_OTHER))
    }
}

[export]
def target_ternary_move(c : bool; var a, b : int?&) : int? {
    var x <- c ? a : b
    return x
}

[test(description = "a ternary bound to a reference local or moved into a local selects storage: the reference has the picked global's address, and the move clears the picked source alone")]
def test_ternary_selects_storage(t : T?) {
    for (c in [true, false]) {
        t |> success(target_ternary_reference(c), "the reference is the picked global")
        var v = 1
        var w = 2
        var a = unsafe(addr(v))
        var b = unsafe(addr(w))
        t |> equal(*target_ternary_move(c, a, b), c ? 1 : 2)
        t |> equal(a == null, c)
        t |> equal(b == null, !c)
    }
}
