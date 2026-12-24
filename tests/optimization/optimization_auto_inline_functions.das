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
    // loop-free but far over the default 32-node budget: declines on cost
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

def gadd(a, b : auto) => a + b  // generic: instances stay out of the heuristic tier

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
    r.xs |> push("x{k}")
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

[export, hint(hot)]
def target_hint_caller(a : int) : int => small_mul(a, 3)

[export, jit]
def target_jit_caller(a : int) : int => small_mul(a, 3)

[unsafe_deref, hint(unsafe_range_check)]
def pair_read(p : int const?; i : int) : int => unsafe(p[i]) * 3

[unsafe_deref, hint(unsafe_range_check)]
def pair_read_generic(p : auto(TT) const?; i : int) : TT => unsafe(p[i]) * TT(5)

[unsafe_deref, hint(unsafe_range_check, alwaysinline)]
def pair_sum_always(p : int const?; n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += unsafe(p[i])
    }
    return s
}

[unsafe_deref, hint(unsafe_range_check)]
def pair_sum_plain(p : int const?; n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += unsafe(p[i])
    }
    return s
}

[unsafe_deref]
def pair_checks_range(p : int const?; i : int) : int => unsafe(p[i]) * 7

[unsafe_deref, hint(unsafe_range_check, hot)]
def pair_other_hint(p : int const?; i : int) : int => unsafe(p[i]) * 11

[unsafe_deref, hint(unsafe_range_check, alwaysinline)]
def pair_countdown(p : int const?; i : int) : int =>
    i == 0 ? unsafe(p[0]) : pair_countdown(p, i - 1)

[unsafe_deref, hint(unsafe_range_check, noalias = p)]
def pair_noalias(p : int const?; i : int) : int => unsafe(p[i]) * 17

[hint(unsafe_range_check)]
def pair_unmarked(p : int const?; i : int) : int => unsafe(p[i]) * 19

[jit, unsafe_deref, hint(unsafe_range_check)]
def pair_jit(p : int const?; i : int) : int => unsafe(p[i]) * 23

[sideeffects, unsafe_deref, hint(unsafe_range_check)]
def pair_sideeffects(p : int const?; i : int) : int => unsafe(p[i]) * 29

[unsafe_deref, hint(unsafe_range_check)]
def pair_countdown_generic(p : auto(TT) const?; i : int) : TT =>
    i == 0 ? unsafe(p[0]) : pair_countdown_generic(p, i - 1)

[export, unsafe_deref, hint(unsafe_range_check, noalias = p)]
def target_pair_splices(p : int const?; n : int) : int {
    let a = pair_read(p, 1)
    let b = pair_read_generic(p, 2)
    let c = pair_sum_always(p, n)
    let d = pair_noalias(p, 0)
    return a + b + c + d
}

[export, unsafe_deref, hint(unsafe_range_check)]
def target_pair_keeps(p : int const?; n : int) : int {
    let a = small_mul(n, 3)
    let b = pair_checks_range(p, 1)
    let c = pair_other_hint(p, 1)
    let d = pair_sum_plain(p, n)
    let e = pair_countdown(p, n)
    let f = pair_unmarked(p, 0)
    let g = pair_jit(p, 0)
    let h = pair_sideeffects(p, 0)
    let i = pair_countdown_generic(p, n)
    let j = pair_read_elsewhere(p, 0)
    return a + b + c + d + e + f + g + h + i + j
}

[export, unsafe_deref]
def target_pair_range_checked_caller(p : int const?) : int => pair_read(p, 1) + 1

[export, sideeffects, unsafe_deref, hint(unsafe_range_check)]
def target_pair_owned_caller(p : int const?) : int => pair_read(p, 1) + 2

[export, unsafe_deref, hint(unsafe_range_check)]
def target_pair_heavy_caller(p : int const?; n : int) : int {
    var buf : int[1200]
    buf[n] = pair_read(p, 1)
    return buf[n] + buf[n + 1]
}

[unsafe_deref]
def pair_divide(a, b : int) : int => a / b

[export, unsafe_deref, hint(unsafe_division_check)]
def target_pair_unchecked_division(a, b : int) : int => pair_divide(a, b) + 1

[export, unsafe_deref, hint(vec3_ldu)]
def target_pair_wide_vec3_load(a, b : int) : int => pair_divide(a, b) + 2

[export]
def target_pair_foreign_instance(p : int const?) : int => gpair_scale(p, 4)

[export]
def target_unmarked_caller_keeps(p : int const?; n : int) : int {
    let a = pair_read(p, 1)
    let b = pair_sum_always(p, n)
    return a + b
}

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

[test(description = "heuristic auto inlining declines [never_inline], over-budget, looping, recursive, twice-referenced, @@-taken, generic-instance and reference-binding callees, leaving them calls")]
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
        t |> run("generic instance stays a call") @(t : T?) {
            let b = body_of(t, "target_generic")
            t |> success(has(b, "gadd"), "call stays regular: {b}")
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
            // pattern regression for the cross-origin instance fence (a splice
            // re-infers the whole instance under this module's visibility). the
            // miniature can't reproduce the sqlite_boost name-late-binding failure
            // (calls here are already bound by re-infer time) - the authoritative
            // coverage is the dasSQLITE suite; this pins the shape compiling+running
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

def private splices(t : T?; target, callee : string) {
    let body = body_of(t, target)
    t |> success(!has(body, "{callee}("), "{callee} spliced into {target}: {body}")
}

def private keeps(t : T?; target, callee : string) {
    let body = body_of(t, target)
    t |> success(has(body, "{callee}("), "{callee} kept in {target}: {body}")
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

[test(description = "a caller that carries [hint] or [jit] keeps its heuristic sites as calls")]
def test_hint_and_jit_callers_keep_heuristic_sites(t : T?) {
    ast_gc_guard() {
        for (name in ["target_hint_caller", "target_jit_caller"]) {
            let b = body_of(t, name)
            t |> success(has(b, "small_mul("), "{name} keeps the call: {b}")
        }
    }
    t |> equal(target_hint_caller(5), 15)
    t |> equal(target_jit_caller(5), 15)
}

[test(description = "a call from an [unsafe_deref] function to an [unsafe_deref] helper splices, a generic helper included, and hint(alwaysinline) on the helper lifts the budget; the call stays when either side lacks the mark or carries an annotation a macro owns, when the two differ on unsafe_range_check, when the caller carries unsafe_division_check or vec3_ldu or over 4096 bytes of locals, and when the helper carries [jit] or another hint, a loop without alwaysinline, or recursion, or sits in another module; a caller that is an instance of another module's generic takes the splice")]
def test_unsafe_deref_pair_splices(t : T?) {
    ast_gc_guard() {
        t |> run("both sides carry the mark") @(t : T?) {
            let b = body_of(t, "target_pair_splices")
            for (name in ["pair_read(", "pair_read_generic", "pair_sum_always(", "pair_noalias("]) {
                t |> success(!has(b, name), "{name} spliced: {b}")
            }
        }
        t |> run("a pair the rule does not cover") @(t : T?) {
            let b = body_of(t, "target_pair_keeps")
            let calls = ["small_mul(", "pair_checks_range(", "pair_other_hint(", "pair_sum_plain(",
                "pair_countdown(", "pair_unmarked(", "pair_jit(", "pair_sideeffects(",
                "pair_countdown_generic", "pair_read_elsewhere("]
            for (name in calls) {
                t |> success(has(b, name), "{name} stays a call: {b}")
            }
            for (name in ["target_pair_range_checked_caller", "target_pair_owned_caller",
                    "target_pair_heavy_caller"]) {
                let caller = body_of(t, name)
                t |> success(has(caller, "pair_read("), "{name} keeps its call: {caller}")
            }
        }
        t |> run("a caller that is an instance of another module's generic") @(t : T?) {
            let b = instance_body_of(t, "gpair_scale")
            t |> success(!has(b, "gpair_step"), "gpair_step spliced: {b}")
        }
        t |> run("a caller whose hint drops a check of the helper or widens its loads") @(t : T?) {
            for (name in ["target_pair_unchecked_division", "target_pair_wide_vec3_load"]) {
                let b = body_of(t, name)
                t |> success(has(b, "pair_divide("), "{name} keeps the call: {b}")
            }
        }
        t |> run("a caller without the mark") @(t : T?) {
            let b = body_of(t, "target_unmarked_caller_keeps")
            for (name in ["pair_read(", "pair_sum_always("]) {
                t |> success(has(b, name), "{name} stays a call: {b}")
            }
        }
    }
    let cells = fixed_array(2, 3, 5, 7)
    let p = unsafe(addr(cells[0]))
    t |> equal(target_pair_unchecked_division(12, 4), 4)
    t |> equal(target_pair_wide_vec3_load(12, 4), 5)
    t |> equal(target_pair_foreign_instance(p), 24)
    t |> equal(target_pair_splices(p, 4), 3 * 3 + 5 * 5 + 17 + 2 * 17)
    t |> equal(target_pair_keeps(p, 3), 9 + 21 + 33 + 10 + 2 + 2 * (19 + 23 + 29 + 1 + 13))
    t |> equal(target_pair_range_checked_caller(p), 10)
    t |> equal(target_pair_owned_caller(p), 11)
    t |> equal(target_pair_heavy_caller(p, 5), 9)
    t |> equal(target_unmarked_caller_keeps(p, 4), 9 + 17)
}

[test(description = "a callee or a caller whose only annotations are [nodiscard], [no_lint], [marker], [tag_function] or [arch] splices like a plain one, and a [sideeffects] callee stays a call")]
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
    }
    t |> equal(target_shape_alone_callees(2, 3), 7 + 8 + 9 + 10 + 11)
    t |> equal(target_sideeffects_callee(2, 3), 13)
    t |> equal(target_shape_alone_caller(5), 15)
}

def private lines_with(text, mark : string) : array<string> =>
    <- [for (ln in split(text, "\n")); ln; where find(ln, mark) >= 0]

def private over_budget_lines(log, name : string) : array<string> =>
    <- lines_with(log, "AUTO-INLINE OVER BUDGET {name} at ")

[test(timeout = 1200, description = "under log_optimization the heuristic inliner writes a line for each function it finds over its budget at a call or an operator site, naming the limit it breaks - nodes, a loop or bytes of locals - once however many calls it has, and none for a callee that fits, is called from a fenced caller or is private and referenced once; a line for each splice, [deprecated] and [unused_argument] callees included; and a line for a [sideeffects] callee it declines")]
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
    let declined <- lines_with(log, ": kept_call: annotated function [sideeffects]")
    t |> success(!empty(declined), "a decline line: {log}")
    for (line in declined) {
        t |> success(starts_with(line, "AUTO-INLINE DECLINED at "), line)
    }
}
