options gen2
options rtti
options no_coverage
options auto_inline_functions = true

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require daslib/defer
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _inline_generic_helper
require _inline_constant_expression_helper
require _optimized_body_helper

// structural FIRED proof + behavioral safety net for heuristic auto inlining of plain
// calls (src/ast/ast_inline.cpp, `options auto_inline_functions`): a call to a small
// [inline]-shaped callee splices best-effort (silent declines, never errors) when the
// body is loop-free and within the auto_inline_cost node budget, and regardless of
// budget when the callee is private and referenced exactly once (the body moves, it
// cannot grow the program). The negative tests pin the decline gates: over-budget
// bodies, loops, [never_inline], recursion, multiple references, and @@-taken callees
// all stay regular calls.

var g_log : string = ""

def side(tag : string; v : int) : int {
    g_log += tag
    return v
}

def small_mul(a, b : int) : int => a * b

def small_stmts(a : int) : int {
    var t = a + 1
    t *= 2
    return t
}

def clamped01(x : float) : float {
    // guard-return ladder: return canonicalization folds this into a single ternary
    // return at patch time, which makes it a valid heuristic splice callee
    if (x < 0.0) {
        return 0.0
    }
    if (x > 1.0) {
        return 1.0
    }
    return x
}

def two_arm_pick(x : int) : int {
    // a multi-statement returning arm: canonicalization synthesizes the else but
    // cannot ternary-fold it, and the terminal returns store in place - no flag
    if (x > 0) {
        let a = x * 2
        return a + 1
    }
    return x - 1
}

def private find_gt_once(src : array<int>; k : int) : int {
    // private with exactly one reference: budget-exempt despite the loop, and the
    // return under the loop splices through the generated flag + break
    for (v in src) {
        if (v > k) {
            return v
        }
    }
    return -1
}

[never_inline]
def marked_off(a, b : int) : int => a + b

def big_pure(a : int) : int {
    // loop-free but far over the default node budget: declines on cost
    var t = a
    t++
    t *= 3
    t -= 2
    t += a * a
    t *= a + 4
    t -= a * 3
    t += 11
    t *= 2
    t -= a + 9
    t += a * a * a
    t *= 5
    t -= 77
    t += a * 13
    return t
}

def loopy_sum(a : int) : int {
    // small but carries a loop: heuristic worthiness declines it
    var s = 0
    for (i in range(a)) {
        s += i
    }
    return s
}

def private big_private_once(src : array<int>) : int {
    // over budget AND loopy, but private with exactly one reference: budget-exempt,
    // the body moves into the single call site
    var s = 0
    for (v in src) {
        s += v * v
    }
    s += 100
    return s
}

def private big_private_twice(a : int) : int {
    // same size, but referenced twice: no exemption, declines on cost at both sites
    var t = a
    t++
    t *= 3
    t -= 2
    t += a * a
    t *= a + 4
    t -= a * 3
    t += 11
    t *= 2
    t -= a + 9
    t += a * a * a
    t *= 5
    t -= 77
    t += a * 13
    return t
}

def private big_private_addr(a : int) : int {
    // referenced once as a plain call, but also @@-taken: two references, no
    // exemption, and over budget - stays a regular call (and stays alive)
    var t = a
    t++
    t *= 3
    t -= 2
    t += a * a
    t *= a + 4
    t -= a * 3
    t += 11
    t *= 2
    t -= a + 9
    t += a * a * a
    t *= 5
    t -= 77
    t += a * 13
    return t
}

def recur_inc(n : int) : int => n <= 0 ? 0 : recur_inc(n - 1) + 1

def gadd(a, b : auto) => a + b

struct Node {
    v : int
}

def make_node(v : int) : Node? => new Node(v = v)

def make_node_stmts(v : int) : Node? {
    var n = new Node(v = v)
    n.v++
    return n
}

def len_plus(xs : array<int>; k : int) : int => length(xs) + k

def private chain_inner(k : int) : tuple<ok : bool; xs : array<string>> {
    var r : tuple<ok : bool; xs : array<string>>
    r.ok = k > 0
    r.xs <- ["x{k}"]
    return <- r
}

def private chain_outer(k : int) : tuple<ok : bool; xs : array<string>> {
    // same-round chained splice: the trailing move-return's subexpr is the
    // previous splice's untyped result-temp read - the store must stay a move
    return <- chain_inner(k + 1)
}

def private mk_node(k : int) : Node? => new Node(v = k)

def private node_via_call(k : int) : Node? {
    // move-return of a COPYABLE (pointer) call result: the result-temp store
    // must demote to a copy (ExprMove from a copyable rvalue is 30941)
    return <- mk_node(k)
}

def ref_binder(var v : array<int>) : int {
    // body binds a local reference: the heuristic tier declines (a chained
    // splice could hand the binding a non-addressable substitution)
    var a & = unsafe(v[0])
    a++
    return a
}

[export]
def target_expr_body(a, b : int) : int => small_mul(a, b) + small_mul(b, a + 1)

[export]
def target_stmt_body(a : int) : int => small_stmts(a)

[export]
def target_canonicalized(x : float) : float => clamped01(x)

[export]
def target_two_arms(x : int) : int => two_arm_pick(x)

[export]
def target_private_loop_ret(src : array<int>; k : int) : int => find_gt_once(src, k)

[export]
def target_never_inline(a, b : int) : int => marked_off(a, b)

[export]
def target_over_budget(a : int) : int => big_pure(a)

[export]
def target_loopy(a : int) : int => loopy_sum(a)

[export]
def target_private_once(src : array<int>) : int => big_private_once(src)

[export]
def target_private_twice_1(a : int) : int => big_private_twice(a)

[export]
def target_private_twice_2(a : int) : int => big_private_twice(a + 1)

[export]
def target_private_addr(a : int) : int {
    let fp = @@big_private_addr
    return big_private_addr(a) + invoke(fp, a)
}

[export]
def target_recursive(n : int) : int => recur_inc(n)

[export]
def target_generic(a, b : int) : int => gadd(a, b)

[export]
def target_mixed_ternary_graft(f : bool; v : int) : int {
    // expression-body callee in a mixed-type ternary arm: the pure graft keeps
    // the ternary intact, so the per-arm null-to-pointer coercion survives
    var p = f ? make_node(v) : null
    let r = p != null ? p.v : -1
    unsafe {
        delete p
    }
    return r
}

[export]
def target_mixed_ternary_stmts(f : bool; v : int) : int {
    // STATEMENT-body callee in a mixed-type ternary arm: the lazy lowering must
    // decline - splitting the ternary into bare arm stores would lose the
    // per-arm null-to-pointer coercion
    var p = f ? make_node_stmts(v) : null
    let r = p != null ? p.v : -1
    unsafe {
        delete p
    }
    return r
}

[export]
def target_const_empty_array(k : int) : int {
    // const non-copyable rvalue argument (the empty array literal): the arg temp
    // must clone-initialize - a move from a constant is error 30940
    return len_plus([], k)
}

[export]
def target_move_chain(k : int) : int {
    var t <- chain_outer(k)
    let n = length(t.xs)
    delete t
    return n
}

[export]
def target_move_copyable(k : int) : int {
    var p = node_via_call(k)
    let r = p != null ? p.v : -1
    unsafe {
        delete p
    }
    return r
}

[export]
def target_ref_binder(a, b, c : int) : int {
    var v <- [a, b, c]
    let r = ref_binder(v)
    delete v
    return r
}

[export]
def target_impure_args(a, b : int) : int {
    // impure arguments must keep call-order evaluation through the splice
    return small_mul(side("a", a), side("b", b))
}

// ----- macro-code fence targets (default-on arc) -----

struct FinOwner {
    arr : array<int>
}

[export]
def target_generated_finalizer(n : int) : int {
    // `delete f` lowers to a plain call of the GENERATED private finalize(FinOwner) -
    // small, loop-free, called once: prime splice bait, fenced because generated
    // functions carry bespoke resolution and shape invariants
    var f : FinOwner
    f.arr |> push(n)
    let r = length(f.arr)
    delete f
    return r
}

[sideeffects]
def target_annotated_caller(a : int) : int {
    // a call-site-semantic annotation on the CALLER ([template] & co,
    // mark-only ones excepted) turns heuristic sites off inside it
    return small_mul(a, 3)
}

[nodiscard]
def shape_alone_nodiscard(a, b : int) : int => a * b + 1

[no_lint]
def shape_alone_no_lint(a, b : int) : int => a * b + 2

[marker(note)]
def shape_alone_marker(a, b : int) : int => a * b + 3

[tag_function(shape_alone_tag)]
def shape_alone_tagged(a, b : int) : int => a * b + 4

[arch(at="_arch_inline_doc.md#cited-callee")]
def shape_alone_arch(a, b : int) : int => a * b + 5

[sideeffects]
def kept_call_sideeffects(a, b : int) : int => a * b + 7

[export]
def target_shape_alone_callees(a, b : int) : int {
    let first = shape_alone_nodiscard(a, b) + shape_alone_no_lint(a, b) + shape_alone_marker(a, b)
    return first + shape_alone_tagged(a, b) + shape_alone_arch(a, b)
}

[export]
def target_sideeffects_callee(a, b : int) : int => kept_call_sideeffects(a, b)

[export, nodiscard]
def target_shape_alone_caller(a : int) : int => small_mul(a, 3)

[export, inline]
def target_inline_caller(a : int) : int => small_mul(a, 4)

[export, never_inline]
def target_never_inline_caller(a : int) : int => small_mul(a, 5)

[export, try_inline]
def target_try_inline_caller(a : int) : int => small_mul(a, 6)

[hint(unsafe_range_check)]
def hinted_read(p : int const?; i : int) : int => unsafe(p[i]) * 3

[hint(unsafe_range_check, alwaysinline)]
def hinted_read_generic(p : auto(TT) const?; i : int) : TT => unsafe(p[i]) * TT(5)

[hint(noalias = p, alwaysinline)]
def advised_read(p : int const?; i : int) : int => unsafe(p[i]) * 7

[hint(unsafe_range_check = false)]
def hint_off_read(p : int const?; i : int) : int => unsafe(p[i]) * 11

[hint(unsafe_range_check, hot)]
def hot_read(p : int const?; i : int) : int => unsafe(p[i]) * 13

[hint(noinline)]
def noinline_read(p : int const?; i : int) : int => unsafe(p[i]) * 17

[export, hint(unsafe_range_check, noalias = p)]
def target_hints_match(p : int const?) : int => hinted_read(p, 1) + hinted_read_generic(p, 2)

[export, hint(unsafe_range_check)]
def target_hints_differ(p : int const?) : int =>
    advised_read(p, 0) + hint_off_read(p, 1) + hot_read(p, 2)

[export]
def target_unhinted_caller(p : int const?) : int => advised_read(p, 0) + hint_off_read(p, 1)

[export]
def target_unhinted_caller_keeps(p : int const?) : int => hinted_read(p, 1) + noinline_read(p, 2)

[export, hint(noinline)]
def target_noinline_caller(p : int const?) : int => noinline_read(p, 1)

def twice(blk : block<(i : int) : void>) {
    invoke(blk, 0)
    invoke(blk, 1)
}

[hint(unsafe_range_check)]
def hinted_twice(blk : block<(i : int) : void>) {
    invoke(blk, 1)
    invoke(blk, 2)
}

[export, hint(unsafe_range_check)]
def target_hinted_block_caller(p : int const?) : int {
    var sum = 0
    twice() $(i) {
        sum += unsafe(p[i])
    }
    hinted_twice() $(i) {
        sum += unsafe(p[i]) * 10
    }
    return sum
}

[hint(unsafe_range_check = false)]
def checked_item(xs : array<int>; i : int; blk : block<(x : int) : void>) {
    invoke(blk, xs[i])
}

def plain_item(xs : array<int>; i : int; blk : block<(x : int) : void>) {
    invoke(blk, xs[i])
}

[export, hint(unsafe_range_check)]
def target_checked_walker(xs : array<int>; i : int) : int {
    var sum = 0
    checked_item(xs, i) $(x) {
        sum += x
    }
    plain_item(xs, i) $(x) {
        sum += x
    }
    return sum
}

def quotient(a, b : int; blk : block<(x : int) : void>) {
    invoke(blk, a / b)
}

[export, hint(unsafe_division_check)]
def target_division_walker(a, b : int) : int {
    var sum = 0
    quotient(a, b) $(x) {
        sum += x
    }
    return sum
}

def halves(a : int; blk : block<(x : int) : void>) {
    invoke(blk, a / 2 + a % 8)
}

[export, hint(unsafe_division_check)]
def target_literal_division_walker(a : int) : int {
    var sum = 0
    halves(a) $(x) {
        sum += x
    }
    return sum
}

def doubled_point(p : float3 const&; blk : block<(x : float3) : void>) {
    invoke(blk, p + p)
}

[export, hint(vec3_ldu)]
def target_wide_walker(p : float3 const&) : float3 {
    var sum = float3(0.)
    doubled_point(p) $(x) {
        sum += x
    }
    return sum
}

[hint(vec3_ldu = false)]
def exact_point(p : float3 const&) : float3 => p * 2.

[export]
def target_exact_read(p : float3 const&) : float3 => exact_point(p)

[export, hint(vec3_ldu = false)]
def target_same_exact_read(p : float3 const&) : float3 => exact_point(p)

[export, hint(hot)]
def target_hot_block_caller(p : int const?) : int {
    var sum = 0
    twice() $(i) {
        sum += unsafe(p[i])
    }
    return sum
}

[export]
def target_unhinted_block_caller(p : int const?) : int {
    var sum = 0
    hinted_twice() $(i) {
        sum += unsafe(p[i])
    }
    return sum
}

[export]
def target_foreign_instance(a : int) : int => gscale_steps(a, 3)

var private g_step_bias = 5

def private biased_step(v : int) : int => v + g_step_bias

[export]
def target_program_step(a : int) : int => gbiased_steps(a)

var g_kept_names : array<string>

def keep_name(name : string) : int {
    g_kept_names |> push(name)
    return length(name) + length(name)
}

[never_inline]
def collect_now {
    unsafe(heap_collect(true, false))
}

[export]
def target_collecting_caller(day : int) : int {
    collect_now()
    return keep_name("day {day}")
}

[export]
def target_collecting_block_caller() : int {
    collect_now()
    var sum = 0
    twice() $(i) {
        sum += i + 1
    }
    return sum
}

var g_rows_done = 0
var g_rows_made = 0

struct HeldRow {
    cells : int[100]
}

def held_row(v : int) : int {
    var row : HeldRow
    row.cells[v & 63] = v
    return row.cells[v & 63] + 1
}

def held_square(v : int) : int {
    let next = v + g_rows_done
    return next * next
}

[export]
def target_rows(v : int) : int {
    var sum = held_row(v) + held_row(v) + held_row(v) + held_row(v)
    sum += held_row(v) + held_row(v) + held_row(v) + held_row(v)
    sum += held_row(v) + held_row(v) + held_row(v) + held_row(v)
    return sum
}

[export]
def target_square_beside_finally(v : int) : int {
    return held_square(v) + 1
} finally {
    g_rows_done++
}

def with_next(v : int; blk : block<(next : int) : void>) {
    invoke(blk, v + 1)
}

def held_strip(v : int) : int {
    var strip : int[20]
    strip[v & 15] = v
    return strip[v & 15] + 1
}

def held_flag(v : int) : bool {
    let next = v + g_rows_made
    return next * next > 50
}

[never_inline]
def made_row(v : int) : HeldRow {
    g_rows_made++
    var row : HeldRow
    row.cells[1] = v
    return row
}

[never_inline]
def second_cell(row : HeldRow; square : int) : int => row.cells[1] + square

[export]
def target_square_after_a_row(v : int) : int {
    return second_cell(made_row(v), held_square(v))
} finally {
    g_rows_done++
}

[export]
def target_lookups_beside_finally(tab : table<string; int>; v : int) : int {
    var sum = 0
    get(tab, "k{v}") $(cell) { sum += cell; }
    get(tab, "k{v + 1}") $(cell) { sum += cell; }
    get(tab, "k{v + 2}") $(cell) { sum += cell; }
    get(tab, "k{v + 3}") $(cell) { sum += cell; }
    get(tab, "k{v + 4}") $(cell) { sum += cell; }
    return sum
} finally {
    g_rows_done++
}

def with_both(v : int; blk : block<(next : int) : void>) {
    invoke(blk, v)
    invoke(blk, v + 1)
}

[export]
def target_row_block_invoked_twice(v : int) : int {
    var sum = 0
    with_both(v) $(next) {
        var row : HeldRow
        row.cells[next & 63] = next
        sum += row.cells[next & 63]
    }
    return sum
} finally {
    g_rows_done++
}

[export]
def target_small_block_invoked_twice(v : int) : int {
    var sum = 0
    with_both(v) $(next) { sum += next; }
    return sum
} finally {
    g_rows_done++
}

[export]
def target_strip_after_a_block_call(v : int) : int {
    var sum = 0
    with_next(v) $(next) { sum += next; }
    return sum + held_strip(v)
} finally {
    g_rows_done++
}

[export]
def target_conditions_beside_finally(v : int) : bool {
    let a = v > 1 && held_flag(v)
    let b = v > 2 && held_flag(v + 1)
    let c = v > 3 && held_flag(v + 2)
    let d = v > 4 && held_flag(v + 3)
    let e = v > 5 && held_flag(v + 4)
    let f = v > 6 && held_flag(v + 5)
    return (a || b) || (c && d) || (e || f)
} finally {
    g_rows_done++
}

[export]
def target_rows_beside_finally(v : int) : int {
    var sum = held_row(v) + held_row(v) + held_row(v) + held_row(v)
    sum += held_row(v) + held_row(v) + held_row(v) + held_row(v)
    sum += held_row(v) + held_row(v) + held_row(v) + held_row(v)
    return sum
} finally {
    g_rows_done++
}

[export]
def target_array_literal(a : int) : array<int> => <- [a, a * 2, a + 1]

[export, jit]
def target_jit_caller(a : int) : int => small_mul(a, 3)

def deferred_inc(a : int) : int {
    // top-level defer = function-level finally: the splicer pops the trailing return
    // out of the top block, which would reorder against the finalList
    defer() {
        g_log += "D"
    }
    return a + 1
}

[export]
def target_fn_finally(a : int) : int => deferred_inc(a)

[export]
def target_cross_origin_generic(a, k : int) : int => gscale(a, k)

[export]
def target_locked_name_dispatch(a : int) : int {
    var out = 0
    with_picked(a) $(v : int) {
        out = v
    }
    return out
}

// ----- writable by-ref argument lvalue shapes -----
// a cast/reinterpret of a var parameter is an lvalue the argument's type flags don't mark
// as one - these pin that it binds a reference, never a by-value copy (rootsInVar in
// ast_inline.cpp); the rest pin which shapes count as a fresh value (isProvenRvalue)

struct WrPlain {
    n : int = 1
}

struct WrKid : WrPlain {
    extra : int = 0
}

struct WrTwin {
    m : int = 5
}

struct WrBox {
    inner : WrPlain = WrPlain()
}

struct WrOwner {
    txt : string = "hello"
    tbl : table<string; int>
}

struct WrPair {
    a : int = 0
    b : int = 0
}

variant WrEither {
    num : int
    plain : WrPlain
}

def poke_n(var s : WrPlain) {
    s.n = 42
}

def poke_txt(var o : WrOwner) {
    o.txt = "poked"
}

def poke_pair(var p : WrPair) {
    p.a = 42
}

def poke_either(var e : WrEither) {
    e := WrEither(num = 42)
}

def poke_dim(var d : int[3]) {
    d[0] = 42
}

def poke_tuple(var tp : tuple<int; int>) {
    tp._0 = 42
}

[never_inline]
def make_wr_plain : WrPlain => WrPlain()

[never_inline]
def make_wr_kid : WrKid => WrKid()

[export]
def target_cast_param(var s : WrPlain) {
    poke_n(cast<WrPlain>(s))
}

[export]
def target_upcast_param(var k : WrKid) {
    poke_n(cast<WrPlain>(k))
}

[export]
def target_reinterpret_param(var w : WrTwin) {
    poke_n(unsafe(reinterpret<WrPlain>(w)))
}

[export]
def target_cast_field(var b : WrBox) {
    // control: a field is already flagged ref, so this rides the pre-existing lvalue arm
    poke_n(cast<WrPlain>(b.inner))
}

[export]
def target_ternary_pick(c : bool; var a : WrPlain; var b : WrPlain) {
    poke_n(c ? a : b)
}

[export]
def target_cast_param_noncopyable(var o : WrOwner) {
    // a non-copyable argument turns a by-value temp into a MOVE init: the caller's
    // value is zeroed outright, not merely left unwritten
    poke_txt(cast<WrOwner>(o))
}

[export]
def target_rvalue_arg {
    // writes land in the dying temp either way, so materializing is semantics-preserving.
    // make_wr_plain is [never_inline] so the argument stays a call node, not a spliced var read
    poke_n(make_wr_plain())
}

[export]
def target_make_struct_arg {
    poke_n(WrPlain(n = 2))
}

[export]
def target_make_variant_arg {
    poke_either(WrEither(num = 7))
}

[export]
def target_make_array_arg {
    poke_dim(fixed_array<int>(1, 2, 3))
}

[export]
def target_make_tuple_arg {
    poke_tuple((1, 2))
}

[export]
def target_invoke_arg(blk : block<(x : int) : WrPair>) {
    poke_pair(invoke(blk, 3))
}

[export]
def target_upcast_of_rvalue {
    // a same-type cast is elided by infer, so an UPCAST is the shape that reaches the
    // classifier still wrapped: the fresh value is under the cast, not the cast itself
    poke_n(cast<WrPlain>(make_wr_kid()))
}

[export]
def target_invisible_dependency() : string {
    var root : string
    with_auto_inline_visibility_mid() $(value) {
        root = value
    }
    return root
}

[export]
def target_invisible_global() : int {
    var value : int
    with_auto_inline_visibility_value_mid() $(result) {
        value = result
    }
    return value
}

[export]
def target_invisible_private_global() : int {
    var value : int
    with_auto_inline_visibility_private_mid() $(result) {
        value = result
    }
    return value
}

def has(s, sub : string) : bool => find(s, sub, 0) >= 0

[test(description = "under auto_inline_functions small loop-free callees, and private callees referenced once regardless of budget, splice at their call sites")]
def test_auto_inline_functions_fired(t : T?) {
    ast_gc_guard() {
        t |> run("small expression-body callee splices at every site") @(t : T?) {
            let b = body_of(t, "target_expr_body")
            t |> success(!has(b, "small_mul("), "calls are gone: {b}")
        }
        t |> run("small statement-body callee splices") @(t : T?) {
            let b = body_of(t, "target_stmt_body")
            t |> success(!has(b, "small_stmts("), "call is gone: {b}")
        }
        t |> run("guard-return callee canonicalizes and splices") @(t : T?) {
            let b = body_of(t, "target_canonicalized")
            t |> success(!has(b, "clamped01("), "call is gone: {b}")
        }
        t |> run("multi-statement both-arms-return callee splices flag-free") @(t : T?) {
            let b = body_of(t, "target_two_arms")
            t |> success(!has(b, "two_arm_pick("), "call is gone: {b}")
            t |> success(!has(b, "_ret"), "terminal returns need no flag: {b}")
        }
        t |> run("private called-once loop-return callee splices through the flag") @(t : T?) {
            let b = body_of(t, "target_private_loop_ret")
            t |> success(!has(b, "find_gt_once("), "call is gone: {b}")
            t |> success(has(b, "_ret"), "loop return rides the flag: {b}")
        }
        t |> run("private called-once callee splices regardless of budget") @(t : T?) {
            let b = body_of(t, "target_private_once")
            t |> success(!has(b, "big_private_once("), "call is gone: {b}")
        }
        t |> run("const empty-array argument splices via clone-init") @(t : T?) {
            let b = body_of(t, "target_const_empty_array")
            t |> success(!has(b, "len_plus("), "call is gone: {b}")
        }
        t |> run("expression-body callee grafts into a mixed-type ternary") @(t : T?) {
            let b = body_of(t, "target_mixed_ternary_graft")
            t |> success(!has(b, "make_node("), "call is gone: {b}")
        }
        t |> run("chained move-return splices keep the move") @(t : T?) {
            let b = body_of(t, "target_move_chain")
            t |> success(!has(b, "chain_outer("), "outer call is gone: {b}")
            t |> success(!has(b, "chain_inner("), "inner call is gone: {b}")
        }
        t |> run("copyable move-return call splices via a copy store") @(t : T?) {
            let b = body_of(t, "target_move_copyable")
            t |> success(!has(b, "node_via_call("), "call is gone: {b}")
        }
        t |> run("callee naming an unseen dependency splices") @(t : T?) {
            let b = body_of(t, "target_invisible_dependency")
            t |> success(!has(b, "with_auto_inline_visibility_mid("),
                "call is gone: {b}")
            t |> success(!has(b, "with_auto_inline_visibility_root("),
                "inner call is gone: {b}")
            t |> success(has(b, "auto_inline_visibility_root("),
                "hidden function stays bound: {b}")
        }
        t |> run("callee naming an unseen global splices") @(t : T?) {
            let b = body_of(t, "target_invisible_global")
            t |> success(!has(b, "with_auto_inline_visibility_value_mid("),
                "call is gone: {b}")
            t |> success(!has(b, "with_auto_inline_visibility_value("),
                "inner call is gone: {b}")
            t |> success(has(b, "auto_inline_visibility_value"),
                "hidden global stays bound: {b}")
        }
        t |> run("callee naming an unseen private global splices") @(t : T?) {
            let b = body_of(t, "target_invisible_private_global")
            t |> success(!has(b, "with_auto_inline_visibility_private_mid("),
                "call is gone: {b}")
            t |> success(!has(b, "with_auto_inline_visibility_private("),
                "inner call is gone: {b}")
            t |> success(has(b, "auto_inline_visibility_private_value"),
                "hidden private global stays bound: {b}")
        }
    }
}

[test(description = "heuristic auto inlining declines [never_inline], over-budget, looping, recursive, twice-referenced, @@-taken and reference-binding callees, leaving them calls")]
def test_auto_inline_functions_declines(t : T?) {
    ast_gc_guard() {
        t |> run("[never_inline] callee stays a call") @(t : T?) {
            let b = body_of(t, "target_never_inline")
            t |> success(has(b, "marked_off("), "call stays regular: {b}")
        }
        t |> run("over-budget callee stays a call") @(t : T?) {
            let b = body_of(t, "target_over_budget")
            t |> success(has(b, "big_pure("), "call stays regular: {b}")
        }
        t |> run("loopy callee stays a call") @(t : T?) {
            let b = body_of(t, "target_loopy")
            t |> success(has(b, "loopy_sum("), "call stays regular: {b}")
        }
        t |> run("private called-twice callee stays a call") @(t : T?) {
            let b1 = body_of(t, "target_private_twice_1")
            let b2 = body_of(t, "target_private_twice_2")
            t |> success(has(b1, "big_private_twice("), "first site stays regular: {b1}")
            t |> success(has(b2, "big_private_twice("), "second site stays regular: {b2}")
        }
        t |> run("@@-taken private callee is not exempt") @(t : T?) {
            let b = body_of(t, "target_private_addr")
            t |> success(has(b, "big_private_addr("), "call stays regular: {b}")
        }
        t |> run("recursive callee stays a call") @(t : T?) {
            let b = body_of(t, "target_recursive")
            t |> success(has(b, "recur_inc("), "call stays regular: {b}")
        }
        t |> run("reference-binding callee stays a call") @(t : T?) {
            let b = body_of(t, "target_ref_binder")
            t |> success(has(b, "ref_binder("), "call stays regular: {b}")
        }
        t |> run("statement-body callee in a mixed-type ternary stays a call") @(t : T?) {
            let b = body_of(t, "target_mixed_ternary_stmts")
            t |> success(has(b, "make_node_stmts("), "call stays regular: {b}")
        }
    }
}

[test(description = "generated finalizers, callers annotated to fence the pass and function-level finally callees stay calls, and a cross-origin generic instance still compiles and runs")]
def test_auto_inline_macro_fences(t : T?) {
    ast_gc_guard() {
        t |> run("generated callee (struct finalizer) stays a call") @(t : T?) {
            let b = body_of(t, "target_generated_finalizer")
            t |> success(has(b, "finalize("), "finalizer call stays regular: {b}")
        }
        t |> run("annotated caller keeps its heuristic sites as calls") @(t : T?) {
            let b = body_of(t, "target_annotated_caller")
            t |> success(has(b, "small_mul("), "call stays regular: {b}")
        }
        t |> run("function-level finally callee stays a call") @(t : T?) {
            let b = body_of(t, "target_fn_finally")
            t |> success(has(b, "deferred_inc("), "call stays regular: {b}")
        }
        t |> run("cross-origin generic instance pattern compiles and runs") @(t : T?) {
            t |> equal(target_cross_origin_generic(4, 5), (4 + 1 + 3) * 5)
        }
    }
}

[test(description = "auto-inlined and declined calls compute the same results, impure arguments evaluate in call order, and move returns keep their values")]
def test_auto_inline_functions_behavior(t : T?) {
    t |> run("spliced results match") @(t : T?) {
        t |> equal(target_expr_body(3, 4), 3 * 4 + 4 * 4)
        t |> equal(target_stmt_body(5), (5 + 1) * 2)
        t |> equal(target_canonicalized(-1.5), 0.0)
        t |> equal(target_canonicalized(0.25), 0.25)
        t |> equal(target_canonicalized(7.0), 1.0)
        t |> equal(target_private_once([1, 2, 3]), 1 + 4 + 9 + 100)
        t |> equal(target_two_arms(2), 5)
        t |> equal(target_two_arms(-1), -2)
        t |> equal(target_private_loop_ret([3, 9, 1, 7], 5), 9)
        t |> equal(target_private_loop_ret([3, 9, 1, 7], 100), -1)
        t |> success(!empty(target_invisible_dependency()))
        t |> equal(target_invisible_global(), 42)
        t |> equal(target_invisible_private_global(), 43)
    }
    t |> run("declined results match") @(t : T?) {
        t |> equal(target_never_inline(2, 3), 5)
        t |> equal(target_over_budget(2), big_pure(2))
        t |> equal(target_loopy(5), 10)
        t |> equal(target_private_twice_1(1), target_private_twice_2(0))
        t |> equal(target_recursive(4), 4)
        t |> equal(target_generic(20, 22), 42)
    }
    t |> run("impure arguments evaluate in call order") @(t : T?) {
        g_log = ""
        let r = target_impure_args(6, 7)
        t |> equal(r, 42)
        t |> equal(g_log, "ab")
    }
    t |> run("mixed-type ternary results match") @(t : T?) {
        t |> equal(target_mixed_ternary_graft(true, 7), 7)
        t |> equal(target_mixed_ternary_graft(false, 7), -1)
        t |> equal(target_mixed_ternary_stmts(true, 7), 8)
        t |> equal(target_mixed_ternary_stmts(false, 7), -1)
    }
    t |> run("fence results match") @(t : T?) {
        t |> equal(target_generated_finalizer(9), 1)
        t |> equal(target_annotated_caller(5), 15)
        g_log = ""
        t |> equal(target_fn_finally(4), 5)
        t |> equal(g_log, "D")
        t |> equal(target_cross_origin_generic(4, 5), 40)
        t |> equal(target_locked_name_dispatch(4), 5)
    }
    t |> run("const empty-array argument results match") @(t : T?) {
        t |> equal(target_const_empty_array(5), 5)
    }
    t |> run("move-return results match") @(t : T?) {
        t |> equal(target_move_chain(1), 1)
        t |> equal(target_move_copyable(7), 7)
        t |> equal(target_ref_binder(10, 20, 30), 11)
    }
}

var g_slot : int
var g_cells : int[4]
var g_wides : Wide[4]
let g_source = fixed_array(10, 11, 12, 13)

struct Wide {
    a : int
    b : int
    c : int
    d : int
}

struct Box {
    a : int
    arr : array<int>
}

struct Row {
    w : Wide[4]
}

var g_boxes : Box[4]
var g_box_src : Box[4]
var g_rows : Row[2]
var g_scale : float

def private reset_slots {
    g_slot = 0
    g_scale = 1.0
    for (j in range(4)) {
        g_cells[j] = 0
        g_wides[j] = Wide()
        delete g_boxes[j]
        g_box_src[j].a = 10 + j
    }
    for (row in g_rows) {
        for (j in range(4)) {
            row.w[j] = Wide()
        }
    }
}

def private set_slot_value : int {
    g_slot = 3
    return 5
}

def private set_slot_wide : Wide {
    g_slot = 3
    return Wide(a = 5)
}

def private set_slot_index : int {
    g_slot = 7
    return 2
}

def private set_scale_index : int {
    g_scale = 7.0
    return 2
}

def private set_slot_wide_from(w : Wide) : Wide {
    g_slot = 3
    return Wide(a = w.a + 5)
}

def private set_slot_wide_from_row(w : Wide) : Wide {
    g_slot = 3
    return Wide(a = w.a + 5)
}

[never_alias_cmres, never_inline]
def private pinned_from(w : Wide) : Wide => Wide(a = w.a + int(g_scale))

[alias_cmres, never_inline]
def private scaled_wide : Wide => Wide(a = int(g_scale))

def private slot_reader : int => g_slot + 1

def private wide_reader : Wide => Wide(a = int(g_scale) + g_wides[1].a)

def private check_calls(t : T?; caller : string; spliced, kept : array<string>) {
    let b = body_of(t, caller)
    for (name in spliced) {
        t |> success(!has(b, name), "{name} spliced into {caller}: {b}")
    }
    for (name in kept) {
        t |> success(has(b, name), "{name} stays a call in {caller}: {b}")
    }
}

def private splices(t : T?; target, callee : string) {
    check_calls(t, target, ["{callee}("], [])
}

def private keeps(t : T?; target, callee : string) {
    check_calls(t, target, [], ["{callee}("])
}

[export]
def target_value_side_call {
    g_cells[g_slot] = set_slot_value()
}

[export]
def target_wide_value_side_call {
    g_wides[g_slot] = set_slot_wide()
}

[export]
def target_destination_side_call {
    g_cells[set_slot_index()] = g_slot + 1
}

[export]
def target_value_read_through_call {
    g_cells[g_slot] = g_source[set_slot_value() - 4]
}

[export]
def target_literal_built_in_destination {
    g_wides[set_scale_index()] = Wide(a = int(g_scale))
}

[export]
def target_call_result_aliases_destination {
    g_wides[g_slot] = set_slot_wide_from(g_wides[1])
}

[export]
def target_invoke_result_aliases_destination {
    let reader = @@wide_reader
    g_wides[set_scale_index()] = invoke(reader)
}

[export]
def target_move_value_side_call {
    g_boxes[g_slot] <- g_box_src[set_slot_value() - 4]
}

[export]
def target_literal_reads_destination {
    g_wides[set_scale_index()] = Wide(a = int(g_scale) + g_wides[1].a)
}

[export]
def target_never_alias_call {
    g_wides[set_scale_index()] = pinned_from(g_wides[1])
}

[export]
def target_alias_call {
    g_wides[set_scale_index()] = scaled_wide()
}

[export]
def target_value_invoke {
    let reader = @@slot_reader
    g_cells[set_slot_index()] = invoke(reader)
}

[export]
def target_loop_source_alias {
    for (row in g_rows) {
        row.w[g_slot] = set_slot_wide_from_row(g_rows[0].w[1])
    }
}

[export]
def target_compound_value_call {
    g_cells[g_slot] += set_slot_value()
}

[test(description = "an assignment whose value or destination holds a spliced call evaluates its two sides in the order the call would: the value first, unless the value is built straight into the destination")]
def test_assignment_side_order_survives_splice(t : T?) {
    ast_gc_guard() {
        t |> run("the call in the value moves the destination's index") @(t : T?) {
            splices(t, "target_value_side_call", "set_slot_value")
            reset_slots()
            target_value_side_call()
            t |> equal(g_cells[0], 0)
            t |> equal(g_cells[3], 5)
        }
        t |> run("a call result built in the destination binds the destination first") @(t : T?) {
            splices(t, "target_wide_value_side_call", "set_slot_wide")
            reset_slots()
            target_wide_value_side_call()
            t |> equal(g_wides[0].a, 5)
            t |> equal(g_wides[3].a, 0)
        }
        t |> run("the value is computed before the call in the destination runs") @(t : T?) {
            splices(t, "target_destination_side_call", "set_slot_index")
            reset_slots()
            target_destination_side_call()
            t |> equal(g_cells[2], 1)
        }
        t |> run("a value read through an index the call writes") @(t : T?) {
            splices(t, "target_value_read_through_call", "set_slot_value")
            reset_slots()
            target_value_read_through_call()
            t |> equal(g_cells[0], 0)
            t |> equal(g_cells[3], 11)
        }
        t |> run("a literal built in the destination binds it first") @(t : T?) {
            splices(t, "target_literal_built_in_destination", "set_scale_index")
            reset_slots()
            g_scale = 1.0
            target_literal_built_in_destination()
            t |> equal(g_wides[2].a, 7)
        }
        t |> run("a call result that reads the destination is built in a temporary") @(t : T?) {
            splices(t, "target_call_result_aliases_destination", "set_slot_wide_from")
            reset_slots()
            target_call_result_aliases_destination()
            t |> equal(g_wides[0].a, 0)
            t |> equal(g_wides[3].a, 5)
        }
        t |> run("an invoke that can read the destination is built in a temporary") @(t : T?) {
            splices(t, "target_invoke_result_aliases_destination", "set_scale_index")
            keeps(t, "target_invoke_result_aliases_destination", "invoke")
            reset_slots()
            g_scale = 1.0
            target_invoke_result_aliases_destination()
            t |> equal(g_wides[2].a, 1)
        }
    }
}

[test(description = "the assignment-order rule under a spliced call covers moves, the cmres annotations, a value-returning invoke, a loop-variable destination and a compound assignment")]
def test_assignment_side_order_forms_survive_splice(t : T?) {
    ast_gc_guard() {
        t |> run("a move evaluates its value first") @(t : T?) {
            splices(t, "target_move_value_side_call", "set_slot_value")
            reset_slots()
            target_move_value_side_call()
            t |> equal(g_boxes[0].a, 0)
            t |> equal(g_boxes[3].a, 11)
        }
        t |> run("a literal that reads its destination evaluates first") @(t : T?) {
            splices(t, "target_literal_reads_destination", "set_scale_index")
            reset_slots()
            target_literal_reads_destination()
            t |> equal(g_wides[2].a, 1)
        }
        t |> run("a [never_alias_cmres] call binds the destination first") @(t : T?) {
            splices(t, "target_never_alias_call", "set_scale_index")
            keeps(t, "target_never_alias_call", "pinned_from")
            reset_slots()
            target_never_alias_call()
            t |> equal(g_wides[2].a, 7)
        }
        t |> run("an [alias_cmres] call is built in a temporary, value first") @(t : T?) {
            splices(t, "target_alias_call", "set_scale_index")
            keeps(t, "target_alias_call", "scaled_wide")
            reset_slots()
            target_alias_call()
            t |> equal(g_wides[2].a, 1)
        }
        t |> run("an invoke that returns a value evaluates it first") @(t : T?) {
            splices(t, "target_value_invoke", "set_slot_index")
            keeps(t, "target_value_invoke", "invoke")
            reset_slots()
            target_value_invoke()
            t |> equal(g_cells[2], 1)
        }
        t |> run("a destination named through a loop variable aliases its loop source") @(t : T?) {
            splices(t, "target_loop_source_alias", "set_slot_wide_from_row")
            reset_slots()
            target_loop_source_alias()
            t |> equal(g_rows[0].w[0].a, 0)
            t |> equal(g_rows[0].w[3].a, 5)
        }
        t |> run("a compound assignment evaluates its destination first") @(t : T?) {
            splices(t, "target_compound_value_call", "set_slot_value")
            reset_slots()
            target_compound_value_call()
            t |> equal(g_cells[0], 5)
            t |> equal(g_cells[3], 0)
        }
    }
}

[test(description = "an auto-inlined var parameter binds a reference to a cast, upcast or reinterpret of the argument, and materializes rvalue arguments into a temp before splicing")]
def test_auto_inline_writable_ref_args(t : T?) {
    ast_gc_guard() {
        // the binding's `&` is the load-bearing half: a by-value temp splices the call away
        // just the same, and then drops every write the body makes into it
        t |> run("cast of a parameter binds a reference") @(t : T?) {
            let b = body_of(t, "target_cast_param")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
            t |> success(has(b, "WrPlain&"), "argument binds by reference: {b}")
        }
        t |> run("upcast of a parameter binds a reference") @(t : T?) {
            let b = body_of(t, "target_upcast_param")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
            t |> success(has(b, "WrPlain&"), "argument binds by reference: {b}")
        }
        t |> run("reinterpret of a parameter binds a reference") @(t : T?) {
            let b = body_of(t, "target_reinterpret_param")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
            t |> success(has(b, "WrPlain&"), "argument binds by reference: {b}")
        }
        t |> run("cast of a non-copyable parameter binds a reference") @(t : T?) {
            let b = body_of(t, "target_cast_param_noncopyable")
            t |> success(!has(b, "poke_txt("), "call is gone: {b}")
            t |> success(has(b, "WrOwner&"), "argument binds by reference: {b}")
        }
        t |> run("cast of a field rides the pre-existing lvalue arm") @(t : T?) {
            let b = body_of(t, "target_cast_field")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
            t |> success(has(b, "WrPlain&"), "argument binds by reference: {b}")
        }
        t |> run("a ternary of two lvalues into a var param stays a call") @(t : T?) {
            let b = body_of(t, "target_ternary_pick")
            t |> success(has(b, "poke_n("), "call stays regular: {b}")
        }
        t |> run("a value-returning call into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_rvalue_arg")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
        }
        t |> run("an invoke into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_invoke_arg")
            t |> success(!has(b, "poke_pair("), "call is gone: {b}")
        }
        t |> run("a make-struct into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_make_struct_arg")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
        }
        t |> run("a make-variant into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_make_variant_arg")
            t |> success(!has(b, "poke_either("), "call is gone: {b}")
        }
        t |> run("a make-array into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_make_array_arg")
            t |> success(!has(b, "poke_dim("), "call is gone: {b}")
        }
        t |> run("a make-tuple into a var param materializes and splices") @(t : T?) {
            let b = body_of(t, "target_make_tuple_arg")
            t |> success(!has(b, "poke_tuple("), "call is gone: {b}")
        }
        t |> run("an upcast of a value-returning call is still a proven rvalue") @(t : T?) {
            let b = body_of(t, "target_upcast_of_rvalue")
            t |> success(!has(b, "poke_n("), "call is gone: {b}")
        }
    }
}

def length_plus_first(a : array<int>) : int => length(a) + (!empty(a) ? a[0] : 0)

def length_into(a : array<int>; blk : block<(count : int) : void>) {
    invoke(blk, length(a))
}

def target_lookup_or_default() : int4 {
    var rows : table<string; array<int>>
    rows["x"] <- [10, 20, 30]
    let first = length_plus_first(rows?["x"] ?? default<array<int>>)
    let again = length_plus_first(rows?["x"] ?? default<array<int>>)
    let missing = length_plus_first(rows?["y"] ?? default<array<int>>)
    return int4(first, again, missing, length(rows["x"]))
}

def grow_and_measure_one(first : bool; var a, b : array<int>) : int {
    a |> push(9)
    b |> push(9)
    return length_plus_first(first ? a : b)
}

def target_pick_array() : int3 {
    var a <- [1, 2]
    var b <- [5, 6, 7]
    let first = grow_and_measure_one(true, a, b)
    let again = grow_and_measure_one(true, a, b)
    return int3(first, again, length(a))
}

def numbers_from(first, count : int) : array<int> => [for (i in range(count)); first + i]

[export]
def target_pick_fresh(first : bool) : int =>
    length_plus_first(first ? numbers_from(10, 2) : numbers_from(20, 3))

[never_inline]
def itself(var a : array<int>&) : array<int>& {
    unsafe {
        return a
    }
}

def length_plus_first_of_kept_or_new(shape : int; first : bool; var a : array<int>) : int {
    if (shape == 0) return length_plus_first(first ? a : numbers_from(20, 3))
    if (shape == 1) return length_plus_first(!first ? numbers_from(20, 3) : a)
    return length_plus_first(!first ? numbers_from(20, 3) : itself(a))
}

def target_pick_kept_or_new(shape : int) : int3 {
    var a <- [1, 2]
    let first = length_plus_first_of_kept_or_new(shape, true, a)
    let again = length_plus_first_of_kept_or_new(shape, true, a)
    return int3(first, again, length(a))
}

struct WrKeeper {
    xs : array<int>
}

struct WrKeeperKid : WrKeeper {
    extra : int = 0
}

def make_keeper_kid(count : int) : WrKeeperKid => WrKeeperKid(xs <- numbers_from(5, count))

[export]
def target_pick_fresh_cast(which : int) : int {
    return kept_length(which == 0
        ? cast<WrKeeper>(make_keeper_kid(1))
        : which == 1 ? cast<WrKeeper>(make_keeper_kid(2)) : cast<WrKeeper>(make_keeper_kid(3)))
}

def kept_length(k : WrKeeper) : int => length(k.xs) * 10 + length(k.xs)

def target_lookup_under_block() : int2 {
    var rows : table<string; array<int>>
    rows["x"] <- [10, 20, 30]
    var seen = 0
    length_into(rows?["x"] ?? default<array<int>>) $(count) {
        seen += count
    }
    return int2(seen, length(rows["x"]))
}

[test(description = "writes through an auto-inlined var parameter reach the caller's variable, and a non-copyable argument is aliased rather than moved out")]
def test_auto_inline_writable_ref_args_behavior(t : T?) {
    t |> run("writes through the param reach the caller") @(t : T?) {
        var p = WrPlain()
        target_cast_param(p)
        t |> equal(p.n, 42, "cast of a parameter aliases")
        var k = WrKid()
        target_upcast_param(k)
        t |> equal(k.n, 42, "upcast of a parameter aliases")
        var w = WrTwin()
        target_reinterpret_param(w)
        t |> equal(w.m, 42, "reinterpret of a parameter aliases")
        var bx = WrBox()
        target_cast_field(bx)
        t |> equal(bx.inner.n, 42, "cast of a field aliases")
        var a = WrPlain()
        var b = WrPlain()
        target_ternary_pick(true, a, b)
        t |> equal(a.n, 42, "picked arm is written")
        t |> equal(b.n, 1, "unpicked arm is untouched")
        target_rvalue_arg()
        target_make_struct_arg()
        target_make_variant_arg()
        target_make_array_arg()
        target_make_tuple_arg()
        target_invoke_arg($(x : int) {
            return WrPair(a = x, b = x)
        })
        target_upcast_of_rvalue()
    }
    t |> run("non-copyable argument is aliased, not moved out") @(t : T?) {
        var o = WrOwner()
        o.tbl["k"] = 7
        target_cast_param_noncopyable(o)
        t |> equal(o.txt, "poked", "write reaches the caller")
        t |> equal(length(o.tbl), 1, "owned table survives the call")
        t |> equal(o.tbl?["k"] ?? 0, 7, "table contents survive the call")
        delete o
    }
}

[test(description = "an argument that cannot be copied and may be storage the caller keeps is not moved out by a splice, and a ternary over new values still splices")]
def test_auto_inline_keeps_caller_storage(t : T?) {
    t |> run("an array picked by ?? or by a ternary stays with its owner") @(t : T?) {
        t |> equal(target_lookup_or_default(), int4(13, 13, 0, 3), "two reads, a default")
        t |> equal(target_pick_array(), int3(4, 5, 4), "two reads, the array")
        for (shape in range(3)) {
            t |> equal(target_pick_kept_or_new(shape), int3(3, 3, 2), "a new arm, shape {shape}")
        }
        t |> equal(target_lookup_under_block(), int2(3, 3), "a callee that takes a block")
    }
    t |> run("a ternary over two new arrays splices") @(t : T?) {
        ast_gc_guard() {
            let b = body_of(t, "target_pick_fresh")
            t |> success(!has(b, "length_plus_first("), "call is gone: {b}")
        }
        t |> equal(int2(target_pick_fresh(true), target_pick_fresh(false)), int2(12, 23))
    }
    t |> run("a ternary over new values under a cast splices") @(t : T?) {
        ast_gc_guard() {
            let b = body_of(t, "target_pick_fresh_cast")
            t |> success(!has(b, "kept_length("), "call is gone: {b}")
        }
        for (which in range(3)) {
            t |> equal(target_pick_fresh_cast(which), (which + 1) * 11)
        }
    }
}

def apply_twice(blk : block<(v : int) : int>) : int => invoke(blk, 1) + invoke(blk, 2)

[export]
def target_pick_block(first : bool; a, b : block<(v : int) : int>) : int =>
    apply_twice(first ? a : b)

[export]
def target_block_variable(n : int) : int {
    var add_n <- $(v : int) : int => v + n  // nolint:LINT003 -- not const on purpose
    return apply_twice(add_n)
}

[test(description = "a splice makes no block local out of anything but a block literal: a block variable is used in place, and a ternary over two blocks keeps the call")]
def test_auto_inline_block_arguments(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_block_variable")
        t |> success(!has(b, "apply_twice(") && !has(b, "_arg_blk"), "used in place: {b}")
    }
    t |> equal(target_block_variable(10), 23)
    ast_gc_guard() {
        let b = body_of(t, "target_pick_block")
        t |> success(has(b, "apply_twice("), "the call stays: {b}")
    }
    for (first, expected in fixed_array(true, false), fixed_array(23, 203)) {
        let got = target_pick_block(first, $(v : int) => v + 10, $(v : int) => v + 100)
        t |> equal(got, expected)
    }
}

var g_loop_seed = 1

[export]
def target_foreign_generic_loop() : int => gloop_sum(g_loop_seed)

[test(description = "a loop of known passes in an instance of another module's generic stays a loop")]
def test_foreign_generic_instance_keeps_its_loop(t : T?) {
    ast_gc_guard() {
        let b = instance_body_of(t, "gloop_sum")
        t |> success(has(b, "for ("), "kept: {b}")
    }
    g_loop_seed = 1
    t |> equal(target_foreign_generic_loop(), 7)
}

[test(description = "a caller that carries [jit] keeps its heuristic sites as calls")]
def test_jit_caller_keeps_heuristic_sites(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_jit_caller")
        t |> success(has(b, "small_mul("), "the call stays: {b}")
    }
    t |> equal(target_jit_caller(5), 15)
}

[test(description = "a plain call splices when the hints that change code are the same on both sides, alwaysinline, noalias and a flag turned off left out of the comparison; it stays a call when they differ, and when the callee carries hint(noinline); a call that passes a block needs the callee's hints on the caller, and unsafe_range_check on both sides or on none")]
def test_hints_across_a_splice(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_hints_match", ["hinted_read"], [])
        t |> check_calls("target_hints_differ", [], ["advised_read(", "hint_off_read(", "hot_read"])
        t |> check_calls("target_unhinted_caller", ["advised_read(", "hint_off_read("], [])
        t |> check_calls("target_unhinted_caller_keeps", [], ["hinted_read(", "noinline_read("])
        t |> check_calls("target_noinline_caller", [], ["noinline_read("])
    }
    let data = fixed_array(2, 3, 4)
    let p = unsafe(addr(data[0]))
    t |> run("a call that passes a block compares the callee's hints and range checks") @(t : T?) {
        ast_gc_guard() {
            t |> check_calls("target_hinted_block_caller", ["hinted_twice("], ["twice("])
            t |> check_calls("target_unhinted_block_caller", [], ["hinted_twice("])
            t |> check_calls("target_checked_walker", [], ["checked_item(", "plain_item("])
            t |> check_calls("target_hot_block_caller", ["twice("], [])
        }
        t |> equal(target_hinted_block_caller(p), 2 + 3 + (3 + 4) * 10)
        t |> equal(target_unhinted_block_caller(p), 3 + 4)
        t |> equal(target_checked_walker([2, 3, 4], 1), 3 + 3)
        t |> equal(target_hot_block_caller(p), 2 + 3)
    }
    t |> equal(target_hints_match(p), 3 * 3 + 4 * 5)
    t |> equal(target_hints_differ(p), 2 * 7 + 3 * 11 + 4 * 13)
    t |> equal(target_unhinted_caller(p), 2 * 7 + 3 * 11)
    t |> equal(target_unhinted_caller_keeps(p), 3 * 3 + 4 * 17)
    t |> equal(target_noinline_caller(p), 3 * 17)
}

[test(description = "a call that passes a block to a function with a checked division stays a call under hint(unsafe_division_check), and the division still panics; it splices when each divisor is a literal")]
def test_division_check_across_a_splice(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_division_walker", [], ["quotient("])
        t |> check_calls("target_literal_division_walker", ["halves("], [])
    }
    t |> equal(target_division_walker(42, 6), 7)
    t |> equal(target_literal_division_walker(21), 10 + 5)
    for (a, b in fixed_array(INT_MIN, 1), fixed_array(-1, 0)) {
        var panicked = false
        try {
            feint("{target_division_walker(a, b)}")
        } recover {
            panicked = true
        }
        t |> success(panicked, "{a} / {b} still panics")
    }
}

[test(description = "a function that reads a float3 through a reference splices when hint(vec3_ldu) says the same on both sides, and stays a call when one side has it on or off and the other does not say")]
def test_vec3_read_across_a_splice(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_wide_walker", [], ["doubled_point("])
        t |> check_calls("target_exact_read", [], ["exact_point("])
        t |> check_calls("target_same_exact_read", ["exact_point("], [])
    }
    let p = float3(1., 2., 3.)
    t |> equal(target_wide_walker(p), float3(2., 4., 6.))
    t |> equal(target_exact_read(p), float3(2., 4., 6.))
    t |> equal(target_same_exact_read(p), float3(2., 4., 6.))
}

[test(description = "an instance of a generic splices into a function of its own module, into a function of another module, and into an instance of another module's generic; a plain function of the program splices into such an instance too")]
def test_generic_instances_splice(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_generic", ["gadd"], [])
        t |> check_calls("target_cross_origin_generic", ["gscale"], ["tiny_scale_helper("])
        let scale_body = instance_body_of(t, "gscale_steps")
        t |> success(!has(scale_body, "gstep"), "spliced: {scale_body}")
        let biased_body = instance_body_of(t, "gbiased_steps")
        t |> success(!has(biased_body, "biased_step("), "spliced: {biased_body}")
    }
    t |> equal(target_foreign_instance(4), 3 + (4 + 2) * (0 + 1 + 2))
    t |> equal(target_program_step(4), (4 + 5) * 2 + 1)
}

[test(description = "a function that reaches heap_collect through a call keeps its plain calls and splices one that passes a block")]
def test_collecting_caller_keeps_calls(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_collecting_caller", [], ["keep_name("])
        t |> check_calls("target_collecting_block_caller", ["twice("], ["collect_now("])
    }
}

[test(description = "twelve calls of a function with 400 bytes of locals splice; in a function with a finally, where no local gives its slot to another, they stay calls, a function with one small local splices, it stays a call where the statement first computes a value of 400 bytes, five table lookups that pass a block splice, a call that passes a block earns nothing for the next one, and a condition past the limit is not rewritten")]
def test_splices_beside_a_finally_fit_the_frame(t : T?) {
    ast_gc_guard() {
        t |> splices("target_rows", "held_row")
        t |> keeps("target_rows_beside_finally", "held_row")
        t |> splices("target_square_beside_finally", "held_square")
        t |> keeps("target_square_after_a_row", "held_square")
        t |> splices("target_lookups_beside_finally", "get")
        t |> check_calls("target_strip_after_a_block_call", ["with_next("], ["held_strip("])
        t |> check_calls("target_row_block_invoked_twice", ["with_both("], ["invoke("])
        t |> splices("target_small_block_invoked_twice", "invoke")
        let conditions = body_of(t, "target_conditions_beside_finally")
        t |> success(has(conditions, "&& held_flag("), "a condition past the limit keeps its form")
    }
    t |> equal(target_rows(5), 12 * 6)
    t |> equal(target_square_beside_finally(5), 5 * 5 + 1)
    t |> equal(target_rows_beside_finally(5), 12 * 6)
    t |> equal(g_rows_done, 2)
    t |> equal(target_square_after_a_row(5), 5 + 7 * 7)
    t |> equal(int2(g_rows_done, g_rows_made), int2(3, 1))
    t |> equal(target_lookups_beside_finally({"k5" => 1, "k7" => 2, "k9" => 4}, 5), 7)
    t |> equal(target_strip_after_a_block_call(5), 6 + 6)
    t |> equal(target_row_block_invoked_twice(5), 5 + 6)
    t |> equal(target_small_block_invoked_twice(5), 5 + 6)
    t |> equal(target_conditions_beside_finally(5), true)
    t |> equal(target_conditions_beside_finally(3), false)
}

[test(description = "an array literal built on the heap keeps its to_array_move call, and the array holds the literal's elements")]
def test_heap_literal_keeps_its_call(t : T?) {
    ast_gc_guard() {
        t |> check_calls("target_array_literal", [], ["to_array_move"])
    }
    let got <- target_array_literal(5)
    t |> equal(length(got), 3)
    t |> equal(int3(got[0], got[1], got[2]), int3(5, 10, 6))
}

[test(description = "a callee or a caller whose only annotations are [nodiscard], [no_lint], [marker], [tag_function] or [arch] splices like a plain one, a caller with [inline] or [never_inline] takes plain calls too, and a [sideeffects] callee stays a call")]
def test_auto_inline_shape_alone_annotations(t : T?) {
    ast_gc_guard() {
        t |> run("annotated callees splice") @(t : T?) {
            let b = body_of(t, "target_shape_alone_callees")
            let calls = ["shape_alone_nodiscard(", "shape_alone_no_lint(", "shape_alone_marker(",
                "shape_alone_tagged(", "shape_alone_arch("]
            for (name in calls) {
                t |> success(!has(b, name), "{name} spliced: {b}")
            }
        }
        t |> run("[sideeffects] callee stays a call") @(t : T?) {
            let b = body_of(t, "target_sideeffects_callee")
            t |> success(has(b, "kept_call_sideeffects("), "call stays regular: {b}")
        }
        t |> run("annotated caller takes its sites") @(t : T?) {
            let b = body_of(t, "target_shape_alone_caller")
            t |> success(!has(b, "small_mul("), "spliced: {b}")
        }
        t |> run("[inline] or [never_inline] on the caller speaks about its own calls") @(t : T?) {
            for (name in ["target_inline_caller", "target_never_inline_caller"]) {
                let b = body_of(t, name)
                t |> success(!has(b, "small_mul("), "{name} spliced: {b}")
            }
        }
    }
    t |> equal(target_shape_alone_callees(2, 3), 7 + 8 + 9 + 10 + 11)
    t |> equal(target_sideeffects_callee(2, 3), 13)
    t |> equal(target_shape_alone_caller(5), 15)
    t |> equal(target_inline_caller(5) + target_never_inline_caller(5), 20 + 25)
}

def private lines_with(text, mark : string) : array<string> =>
    <- [for (ln in split(text, "\n")); ln; where find(ln, mark) >= 0]

def private over_budget_lines(log, name : string) : array<string> =>
    <- lines_with(log, "AUTO-INLINE OVER BUDGET {name} at ")

[test(timeout = 1200, description = "under log_optimization the heuristic inliner writes a line for each function it finds over its budget at a call or an operator site, naming the limit it breaks - nodes, a loop or bytes of locals - once however many calls it has, and none for a callee that fits, is called from a fenced caller or is private and referenced once; a line for each splice, [deprecated] and [unused_argument] callees included; and a line for a callee it declines over [sideeffects] or over a hint only one side carries, naming that side")]
def test_auto_inline_log(t : T?) {
    let compiled = compile_issues(
        "{get_das_root()}/tests/optimization/_over_budget_log_fixture.das")
    t |> success(compiled.ok, "the fixture did not compile: {compiled.issues}")
    let log = compiled.issues
    let node_lines <- over_budget_lines(log, "over_nodes")
    let loop_lines <- over_budget_lines(log, "over_loop")
    let locals_lines <- over_budget_lines(log, "over_locals")
    let all_present = !empty(node_lines) && !empty(loop_lines) && !empty(locals_lines)
    t |> success(all_present, "a line for each over-budget callee: {log}")
    return if (!all_present)
    t |> success(find(node_lines[0], "_over_budget_log_fixture.das:11:4: ") >= 0, node_lines[0])
    t |> success(ends_with(node_lines[0], " nodes, budget 64 (auto_inline_cost)"), node_lines[0])
    t |> success(ends_with(loop_lines[0], ": has a loop"), loop_lines[0])
    t |> success(ends_with(locals_lines[0], ": 800 bytes of locals, limit 512"), locals_lines[0])
    t |> equal(length(node_lines), length(loop_lines), "two calls, one line a round")
    t |> success(!empty(over_budget_lines(log, "+")), "an operator site has a line: {log}")
    for (name in ["fits", "over_in_fenced_caller", "over_once"]) {
        t |> success(empty(over_budget_lines(log, name)), "{name} has no line: {log}")
    }
    for (name in ["fits", "old_fits", "spare_fits", "over_loop_of_known_passes"]) {
        t |> success(find(log, "AUTO-INLINE {name} into main at ") >= 0, "{name} spliced: {log}")
    }
    for (callee, side in fixed_array("hinted_callee", "fits"), fixed_array("callee", "caller")) {
        let reason = ": {callee}: hint(hot) is on the {side} only"
        t |> success(!empty(lines_with(log, reason)), "{reason}: {log}")
    }
    let declined <- lines_with(log, ": kept_call: annotated function [sideeffects]")
    t |> success(!empty(declined), "a decline line: {log}")
    for (line in declined) {
        t |> success(starts_with(line, "AUTO-INLINE DECLINED at "), line)
    }
}

[test(description = "a plain call splices into a function that carries [try_inline]")]
def test_plain_call_in_try_inline_caller(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_try_inline_caller")
        t |> success(!has(b, "small_mul("), "spliced: {b}")
    }
    t |> equal(target_try_inline_caller(5), 30)
}

[test(description = "under log_optimization each [try_inline] call that stays has a line with the reason - which of [unsafe_deref], hint(unsafe_range_check), hint(unsafe_division_check), hint(vec3_ldu) and the aliasing hints is on one side only and on which, a caller that can collect the heap, a callee of a never_inline module - with auto_inline_functions and loop_unroll_cost off too; a hint that asks for speed on one side stops no splice")]
def test_try_inline_log(t : T?) {
    let compiled = compile_issues(
        "{get_das_root()}/tests/optimization/_try_inline_log_fixture.das")
    t |> success(compiled.ok, "the fixture did not compile: {compiled.issues}")
    let log = compiled.issues
    for (reason in ["deref_in_callee: [unsafe_deref] is on the callee only",
            "deref_in_caller: [unsafe_deref] is on the caller only",
            "range_in_callee: hint(unsafe_range_check) is on the callee only",
            "range_in_caller: hint(unsafe_range_check) is on the caller only",
            "division_in_callee: hint(unsafe_division_check) is on the callee only",
            "division_in_caller: hint(unsafe_division_check) is on the caller only",
            "wide_in_caller: hint(vec3_ldu) is on the caller only",
            "exact_in_callee: hint(vec3_ldu = false) is on the callee only",
            "alias_in_callee: hint(no_strict_aliasing) is on the callee only",
            "alias_in_caller: hint(strict_aliasing) is on the caller only",
            "beside_collection: the caller can collect the heap"]) {
        var inscope declined <- lines_with(log, ": {reason}")
        t |> success(!empty(declined), "{reason}: {log}")
        for (line in declined) {
            t |> success(starts_with(line, "AUTO-INLINE DECLINED at "), line)
        }
    }
    t |> success(!empty(lines_with(log, "declined in_never_inline_module - ")),
        "a never_inline module: {log}")
    t |> success(!empty(lines_with(log, "AUTO-INLINE hot_callee into plain_caller ")),
        "spliced: {log}")
}

def private moved_once(n : int) : int {
    var total = n
    for (i in range(n)) {
        total += i
    }
    return total
}

[inline, hint(hot)]
def private forwards_to_moved(n : int) : int => moved_once(n) + 1

[export]
def target_copied_call_first(n : int) : int => forwards_to_moved(n) * 2

[export]
def target_copied_call_second(n : int) : int => forwards_to_moved(n) * 3

[test(description = "a private function over the budget, called from one place, stays a call when the body that calls it is spliced into two callers: the copies made two references of the one")]
def test_copied_call_keeps_the_budget(t : T?) {
    ast_gc_guard() {
        for (name in ["target_copied_call_first", "target_copied_call_second"]) {
            let b = body_of(t, name)
            t |> success(!has(b, "forwards_to_moved("), "the caller of it is spliced: {b}")
            t |> success(has(b, "moved_once("), "the call it held is a call: {b}")
        }
    }
    t |> equal(target_copied_call_first(4), 22)
    t |> equal(target_copied_call_second(4), 33)
}

[test(description = "an instance of a generic whose every call was spliced is gone from its module, one that only a spliced instance called with it, and one that carries [export], that the initializer of a field (of a [no_default_initializer] struct too), an argument's default value or an address refers to, or that a kept instance calls, stays")]
def test_unreferenced_instances(t : T?) {
    for (name in ["gone_step", "gone_with_its_caller", "gone_chain", "gone_with_a_gone_body"]) {
        t |> equal(count_in_module("_inline_generic_helper", "`{name}`"), 0, "{name} is dropped")
    }
    for (name in ["kept_by_field", "kept_by_plain_field", "kept_by_default", "kept_by_address",
            "kept_by_kept_caller", "kept_by_export"]) {
        t |> equal(count_in_module("_inline_generic_helper", "`{name}`"), 1, "{name} stays")
    }
    t |> equal(all_gone_steps(5), (5 + 2) * 3 + 5 * 4)
    t |> equal(all_gone_chain(5), 5)
    t |> equal(all_exported_steps(5), 6)
    t |> equal(InstanceKeeper().value, 5 * 6)
    t |> equal(with_kept_default(), 4 * 7)
    t |> equal(invoke(address_of_kept(), 3), 3 * 8 + 1)
}

def private instance_source(settings : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{settings}var g_from = 1\n")
        w |> write("def private gone_here(a : auto(TT)) : TT => a + TT(g_from)\n")
        w |> write("[export]\ndef main \{\n    g_from ++\n")
        w |> write("    print(\"\{gone_here(g_from)\}\\n\")\n\}\n")
    }
}

def private contract_source(body : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n[run]\ndef private doubled(n : int) : int => n * 2\n")
        w |> write("var g_from = 1\n")
        w |> write("def private gone_here(a : auto(TT)) : int \{\n{body}\}\n")
        w |> write("[unused_argument(a)]\ndef private kind_of(a : auto(TT)) : string => \"kind\"\n")
        w |> write("[export]\ndef main \{\n    print(kind_of(gone_here(1)))\n\}\n")
    }
}

[test(description = "an instance whose only call went away with an argument nothing reads still fails the compile when its concept_assert is false or its [run] call cannot run, and is gone when its assert holds")]
def test_unreferenced_instance_contracts(t : T?) {
    let bodies = ["    concept_assert(typeinfo is_string(a), \"needs a string\")\n    return 0\n",
        "    return doubled(int(a) + g_from)\n",
        "    static_assert(typeinfo is_numeric(a), \"needs a number\")\n    return 0\n"]
    let expected = ["needs a string", "function did not run at compilation time", ""]
    for (body, message in bodies, expected) {
        using() $(var cop : CodeOfPolicies) {
            compile("contracts", contract_source(body), cop) $(ok; program; issues) {
                t |> equal(ok, empty(message), "{body}: {issues}")
                let said = empty(message) || has(string(issues), message)
                t |> success(said, "says '{message}': {issues}")
                if (ok) {
                    let left = count_named(get_this_module(program), "`gone_here`")
                    t |> equal(left, 0, "dropped once its assert holds")
                }
            }
        }
    }
}

[test(description = "with remove_unused_symbols off an instance the inliner spliced away stays in the program")]
def test_unreferenced_instances_option(t : T?) {
    for (settings, count in ["", "options remove_unused_symbols = false\n"], [0, 1]) {
        using() $(var cop : CodeOfPolicies) {
            compile("instances", instance_source(settings), cop) $(ok; program; issues) {
                t |> success(ok, "compiles: {issues}")
                let left = count_named(get_this_module(program), "`gone_here`")
                t |> equal(left, count, "'{settings}'")
            }
        }
    }
}

def private nested_beside_finally_source(settings : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{settings}[try_inline]\ndef mixed(a : int) : int \{\n")
        w |> write("    var x = a * 3\n    x ^= x >> 2\n    return x * a\n\}\n")
        w |> write("[export]\ndef heavy(a : int) : int \{\n    var cells : int[2000]\n")
        w |> write("    cells[a & 1023] = a\n    var r = mixed(mixed(a))\n")
        w |> write("    return r + cells[a & 511]\n\} finally \{\n    print(\"left\")\n\}\n")
    }
}

[test(description = "a caller with a frame too big for the automatic tier takes the same [try_inline] calls beside a finally whether log_optimization is on or off: both of two nested calls splice")]
def test_log_changes_no_splice(t : T?) {
    for (settings in ["", "options log_optimization\n"]) {
        let b = compiled_body_of(t, "nested", nested_beside_finally_source(settings), "heavy")
        t |> success(!has(b, "mixed("), "'{settings}' leaves a call: {b}")
    }
}

let private FLOAT_MODES = fixed_array("plain", "strict", "fast")

def private float_mode_options(mode : string) : string =>
    mode == "plain" ? "" : "options {mode}_math\n"

def private float_mode_library(mode : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{float_mode_options(mode)}module {mode}_library public\n")
        w |> write("[inline]\ndef {mode}_must(x : float) : float => x * 3.0 + 1.0\n")
        w |> write("[try_inline]\ndef {mode}_tried(x : float) : float => x * 5.0 + 1.0\n")
        w |> write("def {mode}_generic(x : auto(TT)) : TT => x * TT(7.0) + TT(1.0)\n")
    }
}

//! the body of `target` in a program of the mode `caller` that calls
//! into a library of each mode
def private float_mode_target(t : T?; caller : string;
                              policy : FloatMode = FloatMode.unspecified) : string {
    let libraries <- {for (mode in FLOAT_MODES); "{mode}_library" => float_mode_library(mode)}
    let main_source = build_string() $(w) {
        w |> write("options gen2\n{float_mode_options(caller)}")
        for (mode in FLOAT_MODES) {
            w |> write("require {mode}_library\n")
        }
        w |> write("[export]\ndef target(var r : array<float>; x : float) \{\n")
        for (mode in FLOAT_MODES) {
            w |> write("    r |> push({mode}_must(x))\n    r |> push({mode}_tried(x))\n")
            w |> write("    r |> push({mode}_generic(x))\n")
        }
        w |> write("\}\n")
    }
    var body = ""
    with_compiled(t, main_source, libraries, policy) $(program, _log) {
        for_each_function(get_this_module(program), "target") $(func) {
            body = "{describe(func.body)}"
        }
    }
    t |> success(!empty(body), "the body of target is found")
    return body
}

[test(description = "an [inline] function, a [try_inline] one and the instance of a small generic splice into a caller of another module when their module sets neither strict_math nor fast_math, or the option of the caller's module; else all three stay calls")]
def test_no_splice_across_float_modes(t : T?) {
    for (caller in FLOAT_MODES) {
        let body = float_mode_target(t, caller)
        for (callee in FLOAT_MODES) {
            let splices = callee == "plain" || callee == caller
            for (kind in ["must", "tried", "generic"]) {
                t |> equal(!has(body, "{callee}_{kind}"), splices,
                    "{callee}_{kind} in a {caller} caller: {body}")
            }
        }
    }
}

[test(description = "under the policy strict_math every module of the program is strict, fast_math modules included, so every call splices")]
def test_strict_policy_makes_one_float_mode(t : T?) {
    let body = float_mode_target(t, "plain", FloatMode.strict)
    for (callee in FLOAT_MODES) {
        for (kind in ["must", "tried", "generic"]) {
            t |> success(!has(body, "{callee}_{kind}"), "{callee}_{kind} is spliced: {body}")
        }
    }
}
