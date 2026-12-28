options gen2
options rtti
options no_coverage
options disable_forward    // this file pins inliner shapes; forwarding would rewrite them

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _optimized_body_helper
require _inline_counter_helper
require _never_inline_module
require _inline_scope_helper
require _inline_unoptimized_scope_helper
require _inline_unsafe_helper
require _loop_unroll_off_helper
require _sort_macro_module
require daslib/cmp

// structural FIRED proof + behavioral safety net for [inline] splicing
// (src/ast/ast_inline.cpp): every direct call to an [inline] function is replaced
// with the callee body during the patch slot. leaf and pure-single-use arguments
// substitute textually; impure arguments bind call-site temps in call order; `var`
// by-value params become mutable local copies; while / elif / && / ?: positions
// lower first. the behavioral tests pin evaluation order and snapshot semantics.

var g_log : string = ""
var g_count = 0

def side(tag : string; v : int) : int {
    g_log += tag;
    return v;
}

struct SVec {
    x : int;
    y : int;
}

[inline]
def add(a, b : int) : int => a + b

[inline]
def clamp01f(x : float) : float =>
    x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x)  // nolint:PERF015 -- ternaries in the inline body are the point

[inline]
def rows_of(wide : bool) : int => wide ? 4 : 2

[inline]
def madd(a, b, c : int) : int {
    let t = a * b;
    return t + c;
}

[inline]
def bump(var x : int) : int {
    x++;
    return x;
}

[inline]
def add_g(a : int) : int {
    g_count += 10;
    return a + g_count;
}

[inline]
def vsum(v : SVec) : int => v.x + v.y

[inline]
def wsum(var v : SVec) : int {
    v.x++;
    return v.x + v.y;
}

[inline]
def read_after_write(a : int; var s : SVec) : int {
    s.x = 100;
    return a;
}

[inline]
def set_y(var s : SVec) {
    s.y = 99;
}

[inline]
def sum_range(n : int) : int {
    var s = 0;
    for (k in range(n)) {
        s += k;
    }
    return s;
}

[inline]
def chain_inner(x : int) : int => x + 1

[inline]
def chain_outer(x : int) : int => chain_inner(x) + 2

[inline]
def twice(x : auto) => x + x

[inline]
def guard_ladder(x : int) : int {
    if (x < 0) {
        return -1;
    }
    if (x == 0) {
        return 0;
    }
    return 1;
}

[inline]
def both_arms(x : int) : int {
    if (x > 0) {
        let a = x * 2;
        return a + 1;
    } else {
        let b = x * 3;
        return b - 1;
    }
}

[inline]
def find_first_gt(src : array<int>; k : int) : int {
    for (v in src) {
        if (v > k) {
            return v; // return under a loop: rides the generated flag
        }
    }
    return -1;
}

[inline]
def find_nested(m : array<array<int>>; k : int) : int {
    for (row in m) {
        for (v in row) {
            if (v == k) {
                return 1; // nested loops: the cascade breaks both
            }
        }
    }
    return 0;
}

[inline]
def first_row_with(m : array<array<int>>; k : int) : int {
    var row_index = 0;
    for (row in m) {
        for (v in row) {
            if (v == k) {
                return row_index;
            }
        }
        row_index++;
    }
    return -1;
}

[inline]
def first_row_with_while(m : array<array<int>>; k : int) : int {
    var row_index = 0;
    for (row in m) {
        var i = 0;
        while (i < length(row)) {
            if (row[i] == k) {
                return row_index;
            }
            i++;
        }
        row_index++;
    }
    return -1;
}

[inline]
def early_void(var s : SVec; x : int) {
    if (x < 0) {
        return ;
    }
    s.y = x;
}

[inline]
def move_under_loop(n : int) : array<int> {
    for (k in range(n)) {
        if (k == 3) {
            var inscope early <- [k, k]; // nolint:PERF009 -- named-local move-return is the shape under test
            return <- early;
        }
    }
    var full <- [n]; // nolint:PERF009 -- same: pins ExprMove from a typed local through the flag store
    return <- full;
}

[inline]
def loop_ret_finally(n : int) : int {
    var seen = 0;
    {
        for (k in range(n)) {
            if (k == 2) {
                return 100 + seen; // the block's finally must still run on this exit
            }
            seen++;
        }
    } finally {
        g_count = seen;
    }
    return seen;
}

def for_each_hlp(src : array<int>; blk : block<(v : int) : void>) {
    for (v in src) {
        invoke(blk, v);
    }
}

[inline]
def gathered_sum(src : array<int>; k : int) : int {
    // a block literal in the body: stays in-frame, clones with the splice
    var total = 0;
    src |> for_each_hlp() $(v) {
        if (v > k) {
            total += v;
        }
    }
    return total;
}

[export]
def target_basic(x, y : int) : int => add(x, y + 1)  // inlines to x + (y + 1), zero temps

[export]
def target_fold : float =>
    clamp01f(2.5)  // nolint:PERF015,LINT019 -- constant arg folds through the inlined body; the inliner splices clamp01f's nolinted ternary to this call site in optimized lint configs

[export]
def target_multi_stmt(x : int) : int {
    return madd(x, 4, 5);
}

[export]
def target_generic(x : int; f : float) : float =>
    float(twice(x)) + twice(f)  // one instance per type, both inlined

[export]
def target_while(x : int) : int {
    var i = 0;
    while (madd(i, 1, 0) < x) { // statement-needing callee in a while cond: lowered
        i++;
    }
    return i;
}

[export]
def target_lazy(q : int) : int {
    let c = (q > 0) && (madd(q, 1, 1) > 0); // && right side: lowered to if-form
    let s = q > 0 ? madd(q, 1, 0) : madd(q, 2, 0); // ?: arms: lowered to if-form
    return (c ? 1 : 0) + s;
}

[export]
def target_guard(x : int) : int {
    return guard_ladder(x); // canonicalization makes it terminal: splices flag-free
}

[export]
def target_both_arms(x : int) : int {
    return both_arms(x); // terminal returns in both arms: in-place stores, no flag
}

[export]
def target_loop_ret(src : array<int>; k : int) : int {
    return find_first_gt(src, k); // return under a loop: generated flag + break
}

[export]
def target_nested_loop_ret(m : array<array<int>>; k : int) : int {
    return first_row_with(m, k);
}

[export]
def target_nested_while_ret(m : array<array<int>>; k : int) : int {
    return first_row_with_while(m, k);
}

def has(s, sub : string) : bool => find(s, sub, 0) >= 0

def count_of(s, sub : string) : int => length(split(s, sub)) - 1

[export]
def target_fold_ternary_first(n : int) : int => rows_of(true) * n

[export]
def target_fold_ternary_second(n : int) : int => rows_of(false) * n

[test(description = "every direct call to an [inline] function is replaced by its body - expression, multi-statement, generic, multi-return and loop-return bodies alike - binding temps only where an argument needs one, and a ternary whose condition the call makes constant leaves its arm")]
def test_inline_fired(t : T?) {
    ast_gc_guard() {
        t |> run("expression body with leaf + pure args grafts in place") @(t : T?) {
            let b = body_of(t, "target_basic");
            t |> equal(count_of(b, "add("), 0);
            t |> success(!has(b, "__inl"), "no temps for leaf and pure single-use args: {b}");
        }
        t |> run("constant arg folds through the inlined body") @(t : T?) {
            let b = body_of(t, "target_fold");
            t |> equal(count_of(b, "clamp01f("), 0);
        }
        t |> run("a ternary whose condition the call makes constant leaves the arm") @(t : T?) {
            for (name, arm in ["target_fold_ternary_first", "target_fold_ternary_second"],
                    ["4", "2"]) {
                let b = body_of(t, name)
                t |> success(!has(b, "?") && has(b, arm), "{name}: {b}")
            }
        }
        t |> run("multi-statement body splices") @(t : T?) {
            let b = body_of(t, "target_multi_stmt");
            t |> equal(count_of(b, "madd("), 0);
        }
        t |> run("generic instances inline per instantiation") @(t : T?) {
            let b = body_of(t, "target_generic");
            t |> equal(count_of(b, "twice("), 0);
        }
        t |> run("while condition lowers, call inlines inside the loop") @(t : T?) {
            let b = body_of(t, "target_while");
            t |> equal(count_of(b, "madd("), 0);
        }
        t |> run("lazy operators lower, calls inline in the branches") @(t : T?) {
            let b = body_of(t, "target_lazy");
            t |> equal(count_of(b, "madd("), 0);
        }
        t |> run("guard ladder canonicalizes and splices with no flag") @(t : T?) {
            let b = body_of(t, "target_guard");
            t |> equal(count_of(b, "guard_ladder("), 0);
            t |> success(!has(b, "_ret"), "terminal returns need no flag: {b}");
        }
        t |> run("both-arms-return body splices with in-place stores") @(t : T?) {
            let b = body_of(t, "target_both_arms");
            t |> equal(count_of(b, "both_arms("), 0);
            t |> success(!has(b, "_ret"), "terminal returns need no flag: {b}");
        }
        t |> run("return under a loop splices through the generated flag") @(t : T?) {
            let b = body_of(t, "target_loop_ret");
            t |> equal(count_of(b, "find_first_gt("), 0);
            t |> success(has(b, "_ret"), "loop return rides the flag: {b}");
            t |> equal(count_of(b, "_ret )"), 1,
                "the flag is tested once, after the loop, never per iteration: {b}");
        }
        t |> run("return under nested loops retests the flag in the outer loop only") @(t : T?) {
            let b = body_of(t, "target_nested_loop_ret");
            t |> equal(count_of(b, "first_row_with("), 0);
            t |> equal(count_of(b, "_ret )"), 2,
                "one retest after the inner loop, one after the outer: {b}");
        }
        t |> run("return under a while inside a for retests the flag after the while") @(t : T?) {
            let b = body_of(t, "target_nested_while_ret");
            t |> equal(count_of(b, "first_row_with_while("), 0);
            t |> equal(count_of(b, "_ret )"), 2,
                "one retest after the inner loop, one after the outer: {b}");
        }
    }
}

[test(description = "inlined calls compute the same values as calls, evaluating impure arguments once in call order and keeping by-value, by-ref, global-snapshot and finally semantics")]
def test_inline_behavior(t : T?) {  // nolint:STYLE038 - flat list of independent test arms
    t |> run("values preserved") @(t : T?) {
        t |> equal(target_basic(5, 6), 12);
        t |> equal(target_fold(), 1.0);
        t |> equal(target_fold_ternary_first(3), 12)
        t |> equal(target_fold_ternary_second(3), 6)
        t |> equal(target_multi_stmt(3), 17);
        t |> equal(target_generic(21, 1.5), 45.0);
        t |> equal(target_while(5), 5);
        t |> equal(target_lazy(41), 42);
    }
    t |> run("body with a block literal splices") @(t : T?) {
        let arr <- [3, 9, 1, 7];
        t |> equal(gathered_sum(arr, 2), 19);
        t |> equal(gathered_sum(arr, 6), 16);
    }
    t |> run("impure args evaluate once, in call order") @(t : T?) {
        g_log = "";
        let r = add(side("a", 1), side("b", 2));
        t |> equal(r, 3);
        t |> equal(g_log, "ab");
    }
    t |> run("impure prefix stays ahead of arg temps") @(t : T?) {
        g_log = "";
        let r = side("p", 10) + add(side("q", 1), side("r", 2));
        t |> equal(r, 13);
        t |> equal(g_log, "pqr");
    }
    t |> run("var by-value param is a private mutable copy") @(t : T?) {
        var q = 41; // nolint:LINT003 -- mutable on purpose: prove the callee's copy never writes back
        t |> equal(bump(q), 42);
        t |> equal(q, 41);
    }
    t |> run("global arg keeps snapshot semantics against global writes") @(t : T?) {
        g_count = 0;
        t |> equal(add_g(g_count), 10);
    }
    t |> run("struct by-ref params alias like the call did") @(t : T?) {
        var v = SVec(x = 3, y = 4);
        t |> equal(vsum(v), 7);
        t |> equal(wsum(v), 8);
        t |> equal(v.x, 4);
    }
    t |> run("pure memory-reading arg binds a temp when the body writes it") @(t : T?) {
        var v = SVec(x = 7, y = 0);
        t |> equal(read_after_write(v.x, v), 7);
        t |> equal(v.x, 100);
    }
    t |> run("void inline as a statement") @(t : T?) {
        var v = SVec(x = 1, y = 2);
        set_y(v);
        t |> equal(v.y, 99);
    }
    t |> run("callee locals and loop vars rename around caller names") @(t : T?) {
        let s = 1000;
        let k = 2000;
        t |> equal(sum_range(4), 6);
        t |> equal(s, 1000);
        t |> equal(k, 2000);
    }
    t |> run("nested calls and inline chains") @(t : T?) {
        t |> equal(add(add(1, 2), add(3, 4)), 10);
        t |> equal(chain_outer(5), 8);
    }
    t |> run("statement-needing callee in if and elif conditions") @(t : T?) {
        var hits = 0;
        if (madd(1, 2, 3) == 5) {
            hits ++;
        }
        if (false) {
            hits += 100;
        } elif (madd(1, 1, 1) == 2) {
            hits ++;
        }
        t |> equal(hits, 2);
    }
    t |> run("call in an argument of a statement-needing callee in elif") @(t : T?) {
        var hits = 0;
        if (false) {
            hits += 100;
        } elif (hits == 0 && madd(1, twice(2), 1) == 5) {
            hits ++;
        } elif (madd(1, twice(3), 1) == 7) {
            hits += 100;
        }
        t |> equal(hits, 1);
    }
    t |> run("statement-needing callee in a for source") @(t : T?) {
        var total = 0;
        for (z in range(0, madd(1, 2, 1))) {
            total += z;
        }
        t |> equal(total, 3);
    }
    t |> run("multi-return values preserved") @(t : T?) {
        t |> equal(target_guard(-5), -1);
        t |> equal(target_guard(0), 0);
        t |> equal(target_guard(7), 1);
        t |> equal(target_both_arms(2), 5);
        t |> equal(target_both_arms(-1), -4);
    }
    t |> run("return under a loop exits at the right element") @(t : T?) {
        let arr <- [3, 9, 1, 7];
        t |> equal(target_loop_ret(arr, 5), 9);
        t |> equal(target_loop_ret(arr, 100), -1);
    }
    t |> run("return under nested loops breaks all the way out") @(t : T?) {
        var m : array<array<int>>;
        var r1 <- [1, 2];
        var r2 <- [3, 4];
        m |> emplace(r1);
        m |> emplace(r2);
        t |> equal(find_nested(m, 4), 1);
        t |> equal(find_nested(m, 9), 0);
        var rows_sharing_key : array<array<int>>;
        var first_row <- [1, 2];
        var second_row <- [2, 3];
        rows_sharing_key |> emplace(first_row);
        rows_sharing_key |> emplace(second_row);
        t |> equal(target_nested_loop_ret(rows_sharing_key, 2), 0,
            "the first row that holds the key, though the second holds it too");
        t |> equal(target_nested_loop_ret(rows_sharing_key, 3), 1);
        t |> equal(target_nested_loop_ret(rows_sharing_key, 9), -1);
        t |> equal(target_nested_while_ret(rows_sharing_key, 2), 0,
            "a while inside a for stops the outer loop too");
        t |> equal(target_nested_while_ret(rows_sharing_key, 3), 1);
        t |> equal(target_nested_while_ret(rows_sharing_key, 9), -1);
    }
    t |> run("void early return skips the write") @(t : T?) {
        var v = SVec(x = 0, y = 7);
        early_void(v, -1);
        t |> equal(v.y, 7);
        early_void(v, 5);
        t |> equal(v.y, 5);
    }
    t |> run("move return under a loop moves into the result") @(t : T?) {
        let a <- move_under_loop(5);
        t |> equal(length(a), 2);
        t |> equal(a[0], 3);
        let b <- move_under_loop(2);
        t |> equal(length(b), 1);
        t |> equal(b[0], 2);
    }
    t |> run("block finally runs on a flagged loop exit") @(t : T?) {
        g_count = -1;
        t |> equal(loop_ret_finally(5), 102);
        t |> equal(g_count, 2);
        g_count = -1;
        t |> equal(loop_ret_finally(1), 1);
        t |> equal(g_count, 1);
    }
    t |> run("user let keeps its metadata through lazy lowering") @(t : T?) {
        // the ?: lowering must hoist to a generated temp, not rewrite the user
        // declaration in place - an in-place rewrite would drop the aka
        let qq = 41;
        let picked aka chosen = qq > 0 ? madd(qq, 1, 0) : madd(qq, 2, 0);
        t |> equal(chosen, 41);
        t |> equal(picked, 41);
    }
}

// cross-module splice of a body that already carries interior _inl0_* temps
// (src/ast/ast_inline.cpp): pins that the interior temps survive the splice through
// the rename join (never minting `__`) and that the site mints its own distinct ids.
// the cross-module counter BUMP itself has no distinguishing test - a one-site splice
// renames interior temps into the site's namespace either way

var g_cross_seed = 1

def impure() : int {
    g_cross_seed += 0
    return g_cross_seed
}

[never_inline]
def target_cross() : int {
    return cnt_outer(2 + impure())
}

[test(description = "a cross-module splice of a body carrying interior inline temps keeps their renamed ids, mints its own argument temp and never mints a double underscore")]
def test_counter_bump(t : T?) {
    g_cross_seed = 1
    ast_gc_guard() {
        t |> run("interior temps survive a cross-module splice, no `__` minted") @(t : T?) {
            let b = body_of(t, "target_cross")
            t |> success(has(b, "u_inl0_"), "interior temp lost its rename join: {b}")
            t |> success(has(b, "_arg_v"), "site arg temp missing: {b}")
            t |> success(!has(b, "__"), "GLSL-reserved `__` minted: {b}")
        }
    }
    t |> run("value") @(t : T?) {
        t |> equal(target_cross(), 8)
    }
}

// structural proof for `options never_inline` (src/ast/ast_inline.cpp); fixture
// module: _never_inline_module.das - the run labels below carry the claims

[inline]
def nvm_step(x : int) : int => x + 1

var g_seed = 1

[never_inline]  // structural anchors resist the heuristic tier (skills/internal/tests_in_repo.md)
def target_must() : int => nvm_add(g_seed, 2)

[never_inline]
def target_literal() : int {
    return nvm_apply(5 * g_seed) $(v : int) : int {
        return v * 2
    }
}

[never_inline]
def target_instance() : int => nvm_gen(6 + g_seed)

[never_inline]
def target_baseline() : int => nvm_step(3 + g_seed)

[never_inline]
def target_canon() : int {
    return nvm_guarded(6 + g_seed) $(v : int) : int {
        return v * 2
    }
}


[test(description = "calls into a never_inline module stay calls in every inline tier while the pass stays live elsewhere, and the module's neverInline flag is rtti-visible")]
def test_never_inline_module(t : T?) {
    g_seed = 1  // runtime taint, written here on purpose: pure targets with constant args fold + reap
    ast_gc_guard() {
        t |> run("[inline] callee from a never_inline module stays a call") @(t : T?) {
            let b = body_of(t, "target_must")
            t |> success(has(b, "nvm_add("), "call survives: {b}")
        }
        t |> run("block-literal tier declines a never_inline callee") @(t : T?) {
            let b = body_of(t, "target_literal")
            t |> success(has(b, "nvm_apply("), "call survives: {b}")
        }
        t |> run("generic instance neither inlines nor hosts splices") @(t : T?) {
            let b = body_of(t, "target_instance")
            t |> success(has(b, "nvm_gen"), "call survives: {b}")  // no paren: the instance call spells the mangled name
            let gb = instance_body_of(t, "nvm_gen")
            t |> success(has(gb, "nvm_step("), "instance body untouched: {gb}")
        }
        t |> run("baseline: the pass is live in this module") @(t : T?) {
            let b = body_of(t, "target_baseline")
            t |> success(!has(b, "nvm_step("), "[inline] splice fired: {b}")
        }
        t |> run("the pass skips the module's own bodies") @(t : T?) {
            let body = body_of_module(t, "_never_inline_module", "nvm_chain")
            t |> success(has(body, "nvm_add("), "internal [inline] call survives: {body}")
        }
        t |> run("flagged-origin instance skips return canonicalization") @(t : T?) {
            let gb = instance_body_of(t, "nvm_guarded")
            t |> success(!has(gb, "else"), "early-exit shape kept, no synthesized else: {gb}")
        }
        t |> run("the module bit is set and rtti-visible") @(t : T?) {
            t |> success(find_module(this_program(), "_never_inline_module").moduleFlags.neverInline, "neverInline flag")
        }
    }
    t |> run("targets still compute their values") @(t : T?) {
        t |> equal(target_must(), 3)
        t |> equal(target_literal(), 10)
        t |> equal(target_instance(), 8)
        t |> equal(target_baseline(), 5)
        t |> equal(target_canon(), 14)
    }
}

// structural FIRED proof + behavioral safety net for cross-module splices whose
// bodies use the callee module's private symbols (src/ast/ast_inline.cpp): the
// spliced body clone rides a generated `with (module <origin>)` wrapper, so its
// privates and require graph resolve exactly as at the callee's own compile.
// argument and prefix temps bind OUTSIDE the wrapper (the mirror rule): caller
// expressions keep resolving at the caller, proven by the g_shared collision test.

var g_shared = 555      // collides with _inline_scope_helper's g_shared on purpose

[export]
def target_scoped_add(a, b : int) : int {
    return scoped_add(a, b)
}

[export]
def target_scoped_pick(v : int) : int {
    return scoped_pick(v)
}

[export]
def target_mirror_rule() : int {
    return scoped_echo(g_shared)
}

[export]
def target_finished_callee(on : bool) : int => picked_steps(length(g_log), on)

[export]
def target_finished_plain_callee(on : bool) : int => picked_steps_of_int(length(g_log), on)

[export]
def target_block_literal(src : array<int>) : int => scoped_filter_sum(src) $(v) => v % 2 == 0

[export]
def target_inside_with(a, b : int) : int {
    var r : int
    with (module _inline_scope_helper) {
        // the enclosing scope IS the resolution context - the splice lands bare here
        r = scoped_add(a, b)
    }
    return r
}

[export]
def target_visible_dependency() : string {
    var root : string
    with (module _inline_scope_helper) {
        root = must_inline_visibility_root()
    }
    return root
}

[export]
def target_generated_dependency_scope() : string =>
    must_inline_visibility_root()

[export]
def target_unoptimized_scope() : int => scoped_unoptimized_value()

var private g_adapt_bias = 5

[inline]
def private adapt_value(v : int) : int => v + g_adapt_bias

[export]
def target_adapt_in_generic(a : int) : int => scoped_adapt(a)

[never_inline]
def private same_named(v : int) : int => v + 1

[export]
def target_same_names(v : int) : int {
    let cell = new ScopedCell(v = 1)
    let g_scoped_base = 3
    return cell.v + scoped_over_base(v) + g_scoped_base + scoped_same_named(v) + __::same_named(v)
}

[test(description = "an [inline] callee that uses its module's private symbols still splices, under a generated with (module) wrapper, and so does a call inside a user with (module) block; a call such a callee makes to a third module is spliced with it")]
def test_scope_wrapped_inline_fired(t : T?) {
    ast_gc_guard() {
        t |> run("[inline] callee with private use splices under with (module)") @(t : T?) {
            let b = body_of(t, "target_scoped_add")
            t |> success(!has(b, "scoped_add("), "call is gone: {b}")
            t |> success(has(b, "hidden_boost("), "private call spliced in: {b}")
        }
        t |> run("a call the callee makes to a third module is gone from its callers") @(t : T?) {
            for (name in ["target_finished_callee", "target_finished_plain_callee"]) {
                let b = body_of(t, name)
                t |> success(!has(b, "picked_steps"), "call is gone: {b}")
                t |> success(!has(b, "steps_of("), "and so is the one it made: {b}")
            }
        }
        t |> run("multi-return callee rides the same wrapped splice") @(t : T?) {
            let b = body_of(t, "target_scoped_pick")
            t |> success(!has(b, "scoped_pick("), "call is gone: {b}")
        }
        t |> run("call inside user with (module) splices bare") @(t : T?) {
            let b = body_of(t, "target_inside_with")
            t |> success(!has(b, "scoped_add("), "call is gone: {b}")
        }
        t |> run("caller scope resolves an unseen dependency") @(t : T?) {
            let b = body_of(t, "target_visible_dependency")
            t |> success(!has(b, "must_inline_visibility_root("),
                "call is gone: {b}")
        }
        t |> run("generated scope resolves an unseen dependency") @(t : T?) {
            let b = body_of(t, "target_generated_dependency_scope")
            t |> success(!has(b, "must_inline_visibility_root("),
                "call is gone: {b}")
        }
        t |> run("unoptimized callee keeps its inner scope") @(t : T?) {
            let b = body_of(t, "target_unoptimized_scope")
            t |> success(!has(b, "scoped_unoptimized_value("),
                "call is gone: {b}")
        }
    }
}

[test(description = "in a function that frees a local, a spliced body keeps the function and the global it was written with, whatever has the same name at the call site")]
def test_spliced_names_keep_their_meaning(t : T?) {
    t |> equal(target_adapt_in_generic(4), 1 + (4 + 5))
    t |> equal(target_same_names(4), 1 + (4 + 1000) + 3 + 4 * 100 + (4 + 1))
}

[test(description = "scope-wrapped splices read and write the callee module's private globals, while argument expressions keep resolving at the caller even against a same-named global")]
def test_scope_wrapped_inline_behavior(t : T?) {
    t |> run("private helper and private global values") @(t : T?) {
        t |> equal(target_scoped_add(1, 2), (1 + 7) + (2 + 7))
        t |> equal(target_scoped_pick(5), 5 + 7)
        t |> equal(target_scoped_pick(-5), -(5 + 7))
        t |> equal(target_inside_with(3, 4), (3 + 7) + (4 + 7))
        g_log = "abc"
        t |> equal(target_finished_callee(true), 3 + 3 * 3 + 7)
        t |> equal(target_finished_plain_callee(true), 3 + 3 * 3 + 7)
        t |> equal(target_finished_callee(false), 7)
        t |> success(!empty(target_visible_dependency()))
        t |> success(!empty(target_generated_dependency_scope()))
        t |> equal(target_unoptimized_scope(), 43)
    }
    t |> run("mirror rule: caller global wins over callee module's same-named global") @(t : T?) {
        // caller g_shared = 555 substitutes outside the wrap; body's own g_shared
        // read resolves to the helper's (100). wrong binding gives 100100 or 555555
        t |> equal(target_mirror_rule(), 555 * 1000 + 100)
    }
    t |> run("block-literal auto tier with private use in the body") @(t : T?) {
        // even numbers boosted by secret_bias: (2+7) + (4+7)
        t |> equal(target_block_literal([1, 2, 3, 4]), 9 + 11)
    }
    t |> run("private global write stays visible to the callee module") @(t : T?) {
        with (module _inline_scope_helper) {
            secret_bias = 20
        }
        t |> equal(target_scoped_add(1, 2), (1 + 20) + (2 + 20))
        with (module _inline_scope_helper) {
            secret_bias = 7
        }
    }
}

// unsafe callee bodies splice under a generated `unsafe { }` wrapper
// (src/ast/ast_inline.cpp): a compiled callee lost its wrappers to foldUnsafe, so a
// wrapper-less spliced body re-errors against the caller on re-infer. FIRED proof: the
// cross-module calls (and the [inline] MUST call) are gone, invokes inside the unsafe
// region devirtualize; behavioral: values identical. The negative pins the kept gate:
// [unsafe_deref]/[unsafe_operation] change runtime semantics when spliced (re-infer
// re-stamps deref null-check elision from the CALLER's flag), so they stay calls.

def local_unsafe_sum(src : array<int>; blk : block<(v : int) : int>) : int {
    // same-module callee: its own `unsafe { }` wrapper is still present at patch time
    var total = 0
    var p = unsafe(addr(total))
    for (v in src) {
        *p += invoke(blk, v)
    }
    return total
}

[export]
def target_block_unsafe(src : array<int>) : int => src |> sum_via_ptr() $(v) => v * v

[export]
def target_single_return_unsafe(src : array<int>) : int => src |> first_via_ptr() $(v) => v + 10

[export]
def target_expr_unsafe(src : array<int>) : int => src |> expr_unsafe_sum() $(v) => v * 3

[export]
def target_local_unsafe(src : array<int>) : int => src |> local_unsafe_sum() $(v) => v - 1

[export]
def target_unsafe_deref(src : array<int>) : int => src |> deref_first() $(v) => v + 1

[export]
def target_must_unsafe(x : int) : int {
    return scaled_bits(x, 7)
}

[export]
def target_devirt_unsafe_literal(x : int) : int {
    // caller-origin literal with expression-form unsafe: the devirt splice keeps the
    // caller's own unsafe accounting (userSaidItsSafe survives non-callee splices)
    let blk <- $(v : int) : int {
        return unsafe(reinterpret<int>(uint(v))) + 1
    }
    return invoke(blk, x)
}

[test(description = "callees with block-form, expression-form or same-module unsafe bodies splice under a generated unsafe wrapper and devirtualize their invokes, while an [unsafe_deref] callee stays a call")]
def test_inline_unsafe_fired(t : T?) {
    ast_gc_guard() {
        t |> run("cross-module block-form unsafe body splices") @(t : T?) {
            let b = body_of(t, "target_block_unsafe")
            t |> success(!has(b, "sum_via_ptr("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("invoke inside the unsafe region devirtualizes") @(t : T?) {
            let b = body_of(t, "target_single_return_unsafe")
            t |> success(!has(b, "first_via_ptr("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("expression-form unsafe body splices") @(t : T?) {
            let b = body_of(t, "target_expr_unsafe")
            t |> success(!has(b, "expr_unsafe_sum("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("same-module unsafe body splices") @(t : T?) {
            let b = body_of(t, "target_local_unsafe")
            t |> success(!has(b, "local_unsafe_sum("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("[unsafe_deref] callee stays a call") @(t : T?) {
            let b = body_of(t, "target_unsafe_deref")
            t |> success(has(b, "deref_first("), "call stays regular: {b}")
        }
        t |> run("[inline] MUST callee with unsafe body splices") @(t : T?) {
            let b = body_of(t, "target_must_unsafe")
            t |> success(!has(b, "scaled_bits("), "call is gone: {b}")
        }
        t |> run("caller-origin unsafe literal devirtualizes") @(t : T?) {
            let b = body_of(t, "target_devirt_unsafe_literal")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
    }
}

[test(description = "functions whose inlined callees carry unsafe bodies compute the same values as the calls did")]
def test_inline_unsafe_behavior(t : T?) {
    t |> run("values preserved") @(t : T?) {
        let src <- [1, 2, 3, 4]
        t |> equal(target_block_unsafe(src), 30)
        t |> equal(target_single_return_unsafe(src), 11)
        t |> equal(target_expr_unsafe(src), 30)
        t |> equal(target_local_unsafe(src), 6)
        t |> equal(target_unsafe_deref(src), 2)
        t |> equal(target_must_unsafe(6), 42)
        t |> equal(target_devirt_unsafe_literal(41), 42)
    }
}

struct HostPair {
    a : int
    b : int
}

variant HostTag {
    i : int
    f : float
}

struct HostNode {
    arr : int[4]
    n : int
    v : float3
}

var g_host = HostNode(n = 2, v = float3(5.0, 6.0, 7.0))

[inline]
def private same_node(var o : HostNode?) : HostNode? => o

[inline]
def private n_of(o : HostNode?) : int => o.n

[inline]
def private tag_of(o : HostNode?) : HostTag => HostTag(i = o.n)

[export]
def target_under_addr(var p : HostNode?) : int? => unsafe(addr(same_node(p).n))

[export]
def target_under_deref(var p : HostNode?) : int => (*same_node(p)).n

[export]
def target_under_swizzle(var p : HostNode?) : float => same_node(p).v.x

[export]
def target_under_as(var p : HostNode?) : int => tag_of(p) as i

[export]
def target_under_is(var p : HostNode?) : bool => tag_of(p) is i

[export]
def target_under_safe_as(var p : HostNode?) : int => (tag_of(p) ?as i) ?? -1

[export]
def target_in_variant_literal(var p : HostNode?) : int {
    let q = HostTag(i = n_of(p))
    return q as i
}

[export]
def target_in_struct_literal(var p : HostNode?) : int {
    let q = HostPair(a = n_of(p), b = 1)
    return q.a + q.b
}

[export]
def target_in_fixed_array(var p : HostNode?) : int {
    let q = fixed_array(n_of(p), 1)
    return q[0] + q[1]
}

[export]
def target_in_array_literal(var p : HostNode?) : int {
    let q <- [n_of(p), 1]
    return q[0] + q[1]
}

[export]
def target_in_tuple(var p : HostNode?) : int {
    let q = (n_of(p), 1)
    return q._0 + q._1
}

[export]
def target_in_new(var p : HostNode?) : HostPair? => new HostPair(a = n_of(p))

[export]
def target_in_verify(var p : HostNode?) : int {
    verify(n_of(p) == 2)
    return 1
}

[test(description = "an [inline] call splices when it sits under addr, a dereference, a swizzle, as, ?as or is, inside a struct, variant, array or tuple literal, under new, or in a verify")]
def test_inline_fired_under_every_host(t : T?) {
    ast_gc_guard() {
        let hosts = fixed_array("target_under_addr", "target_under_deref", "target_under_swizzle",
            "target_under_as", "target_under_safe_as", "target_under_is",
            "target_in_struct_literal", "target_in_variant_literal", "target_in_fixed_array",
            "target_in_array_literal", "target_in_tuple", "target_in_new", "target_in_verify")
        for (host in hosts) {
            let b = body_of(t, host)
            t |> success(!has(b, "same_node(") && !has(b, "n_of(") && !has(b, "tag_of("),
                "{host} keeps no call: {b}")
        }
    }
}

[test(description = "an [inline] call spliced under addr, a dereference, a swizzle, as, ?as, is, a literal, new or verify computes what the call computed")]
def test_inline_behavior_under_every_host(t : T?) {
    var p = unsafe(addr(g_host))
    t |> equal(*target_under_addr(p), 2)
    t |> equal(target_under_deref(p), 2)
    t |> equal(target_under_swizzle(p), 5.0)
    t |> equal(target_under_as(p), 2)
    t |> success(target_under_is(p))
    t |> equal(target_in_struct_literal(p), 3)
    t |> equal(target_in_fixed_array(p), 3)
    t |> equal(target_in_array_literal(p), 3)
    t |> equal(target_in_tuple(p), 3)
    let made = target_in_new(p)
    t |> equal(made.a, 2)
    t |> equal(target_in_verify(p), 1)
    t |> equal(target_in_variant_literal(p), 2)
    t |> equal(target_under_safe_as(p), 2)
}

struct Tagged {
    value : double
    tag : uint8
}

struct Slot {
    val : Tagged
}

var g_slots : Slot[4]

//! the `var` pointer parameters of the helpers below are only read,
//! on purpose: a read-only `var` parameter is the shape under test
[inline]
def private raw_tag(var o : Tagged?) => o.tag // nolint:LINT014 see above

[inline]
def private tag_is(var o : Tagged?; tag : int) => int(raw_tag(o)) == tag // nolint:LINT014 see above

[inline]
def private is_float_tag(var o : Tagged?) => tag_is(o, 19) // nolint:LINT014 see above

[inline]
def private next_slot(var o : Slot?) : Slot? {
    o = unsafe(o + 1)
    return o
}

[inline]
def private slot_holder(var o : Slot?) : Slot ?? => unsafe(addr(o))

[inline]
def private plus_one(var x : int) : int => x + 1

[inline]
def private squared(var x : int) : int => x * x

[inline]
def private peek_block(p : int?; i : int) : int {
    unsafe {
        return p[i]
    }
}

[inline]
def private peek_expr(p : int?; i : int) : int => unsafe(p[i])

[inline]
def private peek_twice(p : int?; i : int) : int {
    unsafe {
        return p[i] + p[i]
    }
}

[inline]
def private tag_or_zero(var o : Tagged?) => o?.tag ?? 0u8 // nolint:LINT014 see above

[inline]
def private tag_at(var o : Tagged?; i : int) => unsafe(o[i]).tag // nolint:LINT014 see above

[inline]
def private tag_behind(var o : Tagged?) => (*o).tag // nolint:LINT014 see above

var g_finally_runs = 0

[inline]
def private plus_one_under_finally(x : int) : int {
    {
        return x + 1
    } finally {
        g_finally_runs++
    }
}

[export]
def target_var_chain(var v : Tagged?) : bool => is_float_tag(v)

[export]
def target_var_safe_field(var v : Tagged?) : uint8 => tag_or_zero(v)

[export]
def target_var_index(var v : Tagged?) : uint8 => tag_at(v, 0)

[export]
def target_var_deref(var v : Tagged?) : uint8 => tag_behind(v)

[export]
def target_return_under_finally(seed : int) : int => plus_one_under_finally(seed) * 2

[export]
def target_var_reassigned(var base : Slot?) : Slot? {
    return next_slot(base)
}

[export]
def target_var_addressed(var base : Slot?) : bool {
    return slot_holder(base) != null
}

[export]
def target_var_from_var(seed : int) : int {
    var n = seed
    n += 3
    return plus_one(n)
}

[export]
def target_var_from_let(seed : int) : int {
    let n = seed + 3
    return plus_one(n)
}

[export]
def target_var_expression_once(seed : int) : int => plus_one(seed * 2)

[export]
def target_var_expression_twice(seed : int) : int {
    return squared(seed * 2)
}

[export]
def target_unsafe_block_graft(p : int?; i : int) : int => peek_block(p, i) + 1

[export]
def target_unsafe_expr_graft(p : int?; i : int) : int => peek_expr(p, i) + 1

[export]
def target_unsafe_graft_with_temp(p : int?; i : int) : int {
    return peek_twice(p, i + 1) + 1
}

[test(description = "a by-value var parameter the body only reads binds no copy - through a chain of three callees, through ?., an index or a dereference, from a var local, from an expression read once - and keeps its copy when the body reassigns it, takes its address, reads the argument twice, or the argument is a const local")]
def test_inline_read_only_var_parameter(t : T?) {
    ast_gc_guard() {
        t |> run("a pointer read through three levels is one expression") @(t : T?) {
            let b = body_of(t, "target_var_chain")
            t |> success(!has(b, "_inl"), "no temp at any level: {b}")
            t |> success(!has(b, "raw_tag(") && !has(b, "tag_is(") && !has(b, "is_float_tag("),
                "no call left: {b}")
        }
        t |> run("a pointer read through ?., an index or a dereference binds no copy") @(t : T?) {
            let targets = fixed_array("target_var_safe_field", "target_var_index",
                "target_var_deref")
            for (target in targets) {
                let b = body_of(t, target)
                t |> success(!has(b, "_arg_o"), "{target} reads the pointer as a value: {b}")
            }
        }
        t |> run("a reassigned parameter keeps its own copy") @(t : T?) {
            let b = body_of(t, "target_var_reassigned")
            t |> success(has(b, "_arg_o"), "the body writes the parameter: {b}")
        }
        t |> run("a parameter whose address is taken keeps its own copy") @(t : T?) {
            let b = body_of(t, "target_var_addressed")
            t |> success(has(b, "_arg_o"), "the body addresses the parameter: {b}")
        }
        t |> run("a var local substitutes") @(t : T?) {
            let b = body_of(t, "target_var_from_var")
            t |> success(!has(b, "_inl"), "no temp: {b}")
        }
        t |> run("a const local binds a copy, the parameter is not const") @(t : T?) {
            let b = body_of(t, "target_var_from_let")
            t |> success(has(b, "_arg_x"), "the constness differs: {b}")
        }
        t |> run("an expression read once substitutes") @(t : T?) {
            let b = body_of(t, "target_var_expression_once")
            t |> success(!has(b, "_inl"), "no temp: {b}")
        }
        t |> run("an expression read twice binds one mutable local") @(t : T?) {
            let b = body_of(t, "target_var_expression_twice")
            t |> equal(count_of(b, "var _inl"), 1, "evaluated once: {b}")
        }
    }
}

[test(description = "a callee whose unsafe body is one return grafts as an expression, in block form and in expression form, with no result local, and an argument it reads twice binds its temp in front of the statement")]
def test_inline_unsafe_body_grafts(t : T?) {
    ast_gc_guard() {
        t |> run("block form") @(t : T?) {
            let b = body_of(t, "target_unsafe_block_graft")
            t |> success(!has(b, "peek_block(") && !has(b, "_res"), "one expression: {b}")
        }
        t |> run("expression form") @(t : T?) {
            let b = body_of(t, "target_unsafe_expr_graft")
            t |> success(!has(b, "peek_expr(") && !has(b, "_res"), "one expression: {b}")
        }
        t |> run("with an argument temp") @(t : T?) {
            let b = body_of(t, "target_unsafe_graft_with_temp")
            t |> success(!has(b, "peek_twice(") && !has(b, "_res"), "no result local: {b}")
            t |> equal(count_of(b, "let _inl"), 1, "the index is evaluated once: {b}")
        }
    }
}

[test(description = "calls spliced without a parameter copy, and unsafe bodies grafted as expressions, compute what the calls computed, and a one-return body under finally still runs its finally")]
def test_inline_var_parameter_and_unsafe_graft_behavior(t : T?) {
    g_slots[0].val.tag = 19u8
    g_slots[1].val.tag = 3u8
    var numbers = fixed_array(10, 20, 30)
    unsafe {
        var base = addr(g_slots[0])
        t |> success(target_var_chain(addr(g_slots[0].val)))
        t |> success(!target_var_chain(addr(g_slots[1].val)))
        t |> success(target_var_reassigned(base) == addr(g_slots[1]), "the next slot")
        t |> success(base == addr(g_slots[0]), "the caller's pointer did not move")
        t |> success(target_var_addressed(base))
        t |> equal(target_var_from_var(1), 5)
        t |> equal(target_var_from_let(1), 5)
        t |> equal(target_var_expression_once(4), 9)
        t |> equal(target_var_expression_twice(3), 36)
        t |> equal(target_unsafe_block_graft(addr(numbers[0]), 1), 21)
        t |> equal(target_unsafe_expr_graft(addr(numbers[0]), 2), 31)
        t |> equal(target_unsafe_graft_with_temp(addr(numbers[0]), 1), 61)
        t |> equal(target_var_safe_field(addr(g_slots[0].val)), 19u8)
        t |> equal(target_var_index(addr(g_slots[1].val)), 3u8)
        t |> equal(target_var_deref(addr(g_slots[0].val)), 19u8)
    }
    g_finally_runs = 0
    t |> equal(target_return_under_finally(3), 8)
    t |> equal(g_finally_runs, 1, "a one-return body under finally keeps its finally")
}

def bump_by_reference(var x : int&) : int {
    x += 100
    return x
}

var g_bumped = 0

[inline]
def private sum_of_var(var a : int; b : int) : int => a + b

[inline]
def private sum_of_const(a : int; b : int) : int => a + b

[export]
def target_var_then_writer(seed : int) : int {
    var n = seed
    return sum_of_var(n, bump_by_reference(n))
}

[export]
def target_expression_then_writer(seed : int) : int {
    var n = seed
    return sum_of_const(-n, bump_by_reference(n))
}

[export]
def target_writer_then_expression(seed : int) : int {
    var n = seed
    return sum_of_const(bump_by_reference(n), -n)
}

[export]
def target_const_parameter_from_var(seed : int) : int {
    var n = seed
    n += 3
    return sum_of_const(n, 1)
}

[export]
def target_const_parameter_then_effect(seed : int) : int {
    var n = seed
    n += 3
    return sum_of_const(n, bump_by_reference(g_bumped))
}

[export]
def target_const_parameter_then_writer(seed : int) : int {
    var n = seed
    return sum_of_const(n, bump_by_reference(n))
}

[test(description = "an argument that reads a variable keeps the value it had at its place in the call when a later argument writes that variable, and sees the write of an earlier one")]
def test_inline_argument_before_a_writing_sibling(t : T?) {
    t |> equal(target_var_then_writer(1), 102, "the variable was read before the write")
    t |> equal(target_expression_then_writer(1), 100, "the expression was read before the write")
    t |> equal(target_writer_then_expression(1), 0, "the write came first")
    t |> equal(target_const_parameter_then_writer(1), 102, "the variable was read before the write")
}

[test(description = "a var local given to a non-var parameter binds no copy, and binds one when a later argument has effects")]
def test_inline_var_argument_for_a_const_parameter(t : T?) {
    ast_gc_guard() {
        t |> run("no later effect: the variable substitutes") @(t : T?) {
            let b = body_of(t, "target_const_parameter_from_var")
            t |> success(!has(b, "_inl"), "no temp: {b}")
        }
        t |> run("a later argument with effects: the variable binds a local") @(t : T?) {
            let b = body_of(t, "target_const_parameter_then_effect")
            t |> success(has(b, "_arg_a"), "read at its place in call order: {b}")
        }
    }
    g_bumped = 0
    t |> equal(target_const_parameter_from_var(1), 5)
    t |> equal(target_const_parameter_then_effect(1), 104)
}

var g_scale = 3

var g_steps = fixed_array(10, 20, 30)

[inline]
def private product_of(a : int; b : int) : int => a * b

[inline]
def private product_after_rescale(a : int; b : int) : int {
    g_scale = 100
    return a * b
}

[export]
def target_two_global_reads(index : int) : int => product_of(g_scale, g_steps[index])

[export]
def target_local_then_global_read(seed : int) : int {
    var n = seed
    n += 3
    return product_of(n, g_scale)
}

[export]
def target_global_read_then_writer() : int {
    return product_of(g_scale, bump_by_reference(g_scale))
}

[export]
def target_global_read_for_writing_callee() : int {
    return product_after_rescale(g_scale, 2)
}

[test(description = "an argument that reads a global substitutes when the callee writes nothing and no later argument has an effect, and binds a local when either can write the global")]
def test_inline_global_read_argument(t : T?) {
    ast_gc_guard() {
        t |> run("a global and a global element: both substitute") @(t : T?) {
            let b = body_of(t, "target_two_global_reads")
            t |> success(!has(b, "_inl"), "no temp: {b}")
        }
        t |> run("a written local before a global read: both substitute") @(t : T?) {
            let b = body_of(t, "target_local_then_global_read")
            t |> success(!has(b, "_inl"), "no temp: {b}")
        }
        t |> run("a later argument writes the global: the read binds a local") @(t : T?) {
            let b = body_of(t, "target_global_read_then_writer")
            t |> success(has(b, "_arg_a"), "read at its place in call order: {b}")
        }
        t |> run("the callee writes the global: the read binds a local") @(t : T?) {
            let b = body_of(t, "target_global_read_for_writing_callee")
            t |> success(has(b, "_arg_a"), "read before the body runs: {b}")
        }
    }
    g_scale = 3
    t |> equal(target_two_global_reads(1), 60)
    t |> equal(target_local_then_global_read(1), 12)
    t |> equal(target_global_read_then_writer(), 309, "the global was read before the write")
    g_scale = 3
    t |> equal(target_global_read_for_writing_callee(), 6, "read before the callee wrote it")
    t |> equal(g_scale, 100)
}

var g_unroll = 1

def unroll_bump() : int {
    g_unroll ++
    return g_unroll
}

[export]
def target_unroll_range() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export]
def target_unroll_literal() : int {
    var s = g_unroll
    for (x in [10, 20, 30, 40]) {
        s += x
    }
    return s
}

[export]
def target_unroll_fixed_array(a : int[4]) : int {
    var s = g_unroll
    for (x in a) {
        s += x
    }
    return s
}

[export]
def target_unroll_writes_fixed_array(var a : int[3]) {
    for (x in a) {
        x += g_unroll
    }
}

[export]
def target_unroll_no_pass() : int {
    var s = g_unroll
    for (i in range(0)) {
        s += i
    }
    return s
}

[export]
def target_unroll_one_pass() : int {
    var s = g_unroll
    for (i in range(1)) {
        s += i
        s *= 3
        s--
        s += g_unroll
        s *= 5
        s -= 2
        s += g_unroll
        s *= 7
        s -= 3
    }
    return s
}

[export]
def target_unroll_two_statements() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
        s *= 2
    }
    return s
}

[export]
def target_unroll_nested() : int {
    var s = g_unroll
    for (i in range(2)) {
        for (j in range(2)) {
            s += i * 10 + j
        }
    }
    return s
}

[export]
def target_unroll_urange() : int {
    var s = g_unroll
    for (i in urange(0u, 4u)) {
        s += int(i)
    }
    return s
}

[export]
def target_unroll_range64() : int {
    var s = g_unroll
    for (i in range64(0l, 4l)) {
        s += int(i)
    }
    return s
}

[export]
def target_unroll_urange64() : int {
    var s = g_unroll
    for (i in urange64(0ul, 4ul)) {
        s += int(i)
    }
    return s
}

[export]
def target_unroll_annotation() : int {
    var s = g_unroll
    for [unroll] (i in range(9)) {
        s += i
    }
    return s
}

[inline]
def sum_steps(v, n : int) : int {
    var s = v
    for (i in range(n)) {
        s += i
    }
    return s
}

[inline]
def sum_rows(v : int; wide : bool) : int {
    let rows = wide ? 4 : 2
    var s = v
    for (i in range(rows)) {
        s += i
    }
    return s
}

[inline]
def sum_rows_bool_let(v : int; wide : bool) : int {
    let both = wide
    var s = v
    for (i in range(both ? 4 : 2)) {
        s += i
    }
    return s
}

[inline]
def sum_grown(v, n : int) : int {
    var rows = n
    rows += g_unroll
    var s = v
    for (i in range(rows)) {
        s += i
    }
    return s
}

[export]
def target_unroll_spliced_count() : int => sum_steps(g_unroll, 4)

[export]
def target_unroll_spliced_int_let() : int => sum_rows(g_unroll, true)

[export]
def target_unroll_spliced_bool_let() : int => sum_rows_bool_let(g_unroll, true)

[export]
def target_unroll_keep_spliced_over_budget() : int => sum_steps(g_unroll, 9)

[export]
def target_unroll_keep_spliced_written_local() : int => sum_grown(g_unroll, 3)

[export]
def target_unroll_keep_over_budget() : int {
    var s = g_unroll
    for (i in range(5)) {
        s += i
        s *= 2
    }
    return s
}

[export]
def target_unroll_keep_one_statement_over_budget() : int {
    var s = g_unroll
    for (i in range(9)) {
        s += i
    }
    return s
}

[export]
def target_unroll_keep_disabled() : int {
    var s = g_unroll
    for [unroll_disable] (i in range(4)) {
        s += i
    }
    return s
}

[export]
def target_unroll_keep_break() : int {
    var s = g_unroll
    for (i in range(2)) {
        break if (s > 100)
        s += i
    }
    return s
}

[export]
def target_unroll_keep_unknown_count(n : int) : int {
    var s = g_unroll
    for (i in range(n)) {
        s += i
    }
    return s
}

[export]
def target_unroll_keep_finally() : int {
    var s = g_unroll
    for (i in range(3)) {
        s += i
    } finally {
        s *= 2
    }
    return s
}

[export, never_inline]
def reference_loop_with_finally() : int {
    var s = g_unroll
    for (i in range(3)) {
        s += i
    } finally {
        s *= 2
    }
    return s
}

[export]
def target_unroll_keep_two_sources() : int {
    var s = g_unroll
    for (i, x in range(3), [10, 20, 30]) {
        s += i * x
    }
    return s
}

[export]
def target_unroll_keep_written_variable() : int {
    var s = g_unroll
    for (x in [1, 2, 3]) {
        x *= 2
        s += x
    }
    return s
}

[never_inline]
def unroll_peek(a : int&) : int => a + g_unroll

[export]
def target_unroll_keep_reference_argument() : int {
    var s = g_unroll
    for (x in [1, 2, 3]) {
        s += unroll_peek(x)
    }
    return s
}

[export, hint(hot)]
def target_unroll_in_hint_function() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export, nodiscard]
def target_unroll_in_nodiscard_function() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export, jit]
def target_unroll_in_jit_function() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export, never_inline]
def target_unroll_in_never_inline_function() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export, inline]
def target_unroll_in_inline_function() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[export, sideeffects]
def target_unroll_keep_annotated() : int {
    var s = g_unroll
    for (i in range(4)) {
        s += i
    }
    return s
}

[inline]
def sum_all(a : array<int>) : int {
    var s = 0
    for (x in a) {
        s += x
    }
    return s
}

[inline]
def sum_and_length(a : array<int>) : int {
    var s = length(a)
    for (x in a) {
        s += x
    }
    return s
}

[inline]
def sum_twice(a : array<int>; n : int) : int {
    var s = 0
    for (_ in range(n)) {
        for (x in a) {
            s += x
        }
    }
    return s
}

[inline]
def write_then_sum(var n : int&; a : array<int>) : int {
    n = 100
    var s = 0
    for (x in a) {
        s += x
    }
    return s
}

[inline]
def first_plus_one(a : array<int>) : int => a[0] + 1

[export]
def target_literal_source_keep_callee_write() : int {
    var k = g_unroll
    return write_then_sum(k, [k, 2])
}

[export]
def target_literal_argument_indexed() : int {
    return first_plus_one([g_unroll, 2])
}

[export]
def target_literal_source() : int {
    return sum_all([g_unroll, 2, 3, 4])
}

[export]
def target_literal_source_constants() : int {
    return sum_all([1, 2, 3, 4]) + g_unroll
}

[export]
def target_literal_source_keep_two_reads() : int {
    return sum_and_length([g_unroll, 2, 3, 4])
}

[export]
def target_literal_source_keep_under_loop(n : int) : int {
    return sum_twice([g_unroll, 2, 3, 4], n)
}

[export]
def target_literal_source_keep_effect() : int {
    return sum_all([unroll_bump(), 2, 3, 4])
}

[inline]
def scaled_sum(a, b : int) : int {
    var s = a * 2
    s += b
    return s + g_unroll
}

[inline]
def scaled_sum_early(a, b : int) : int {
    if (a < 0) return 0
    var s = a * 2
    s += b
    return s + g_unroll
}

[inline]
def scaled_sum_unsafe(a, b : int) : int {
    var s = a * 2
    var p = unsafe(addr(s))
    *p += b
    return s + g_unroll
}

[export]
def target_trailing_return(x : int) : int {
    return scaled_sum(x, 3) * 5
}

[export]
def target_trailing_return_keep_early(x : int) : int {
    return scaled_sum_early(x, 3) * 5
}

[export]
def target_trailing_return_keep_unsafe(x : int) : int {
    return scaled_sum_unsafe(x, 3) * 5
}

def has_loop(body : string) : bool => has(body, "for (") || has(body, "for [")

[test(description = "a for loop over a constant range, an array literal of constants or a fixed array becomes one copy of its body a pass while passes times body statements fits loop_unroll_cost; a loop of one pass or under [unroll] always does, a loop of no passes goes away, a function that carries [hint], [jit], [nodiscard], [inline] or [never_inline] unrolls like a plain one")]
def test_loop_unroll_fired(t : T?) {
    ast_gc_guard() {
        t |> run("four passes of one statement over a constant range") @(t : T?) {
            let b = body_of(t, "target_unroll_range")
            t |> success(!has_loop(b), "unrolled: {b}")
            t |> equal(count_of(b, "s +="), 4, "one copy a pass: {b}")
        }
        t |> run("an array literal of constants") @(t : T?) {
            let b = body_of(t, "target_unroll_literal")
            t |> success(!has_loop(b), "unrolled: {b}")
            t |> success(has(b, "40"), "the last element is its own pass: {b}")
        }
        t |> run("a fixed array reads its elements by index") @(t : T?) {
            let b = body_of(t, "target_unroll_fixed_array")
            t |> success(!has_loop(b) && has(b, "a[3]"), "unrolled: {b}")
        }
        t |> run("a body that writes the elements of a fixed array") @(t : T?) {
            let b = body_of(t, "target_unroll_writes_fixed_array")
            t |> success(!has_loop(b) && has(b, "a[2]"), "unrolled: {b}")
        }
        t |> run("a loop of no passes goes away") @(t : T?) {
            let b = body_of(t, "target_unroll_no_pass")
            t |> success(!has_loop(b) && !has(b, "s +="), "no loop and no body: {b}")
        }
        t |> run("a loop of one pass unrolls whatever its body costs") @(t : T?) {
            let b = body_of(t, "target_unroll_one_pass")
            t |> success(!has_loop(b), "unrolled: {b}")
        }
        t |> run("four passes of two statements is the budget of 8") @(t : T?) {
            let b = body_of(t, "target_unroll_two_statements")
            t |> success(!has_loop(b), "unrolled: {b}")
            t |> equal(count_of(b, "s *="), 4, "one copy a pass: {b}")
        }
        t |> run("an inner loop unrolls first, then the loop that holds it") @(t : T?) {
            let b = body_of(t, "target_unroll_nested")
            t |> success(!has_loop(b), "both unrolled: {b}")
            t |> equal(count_of(b, "s +="), 4, "two by two passes: {b}")
        }
        t |> run("urange, range64 and urange64 sources") @(t : T?) {
            for (name in ["target_unroll_urange", "target_unroll_range64",
                    "target_unroll_urange64"]) {
                let b = body_of(t, name)
                t |> success(!has_loop(b), "{name} unrolled: {b}")
                t |> equal(count_of(b, "s +="), 4, "{name}, one copy a pass: {b}")
            }
        }
        t |> run("[hint], [jit], [nodiscard], [inline] and [never_inline] keep no loop") @(t : T?) {
            for (name in ["target_unroll_in_hint_function", "target_unroll_in_jit_function",
                    "target_unroll_in_nodiscard_function", "target_unroll_in_inline_function",
                    "target_unroll_in_never_inline_function"]) {
                let b = body_of(t, name)
                t |> success(!has_loop(b), "{name} unrolled: {b}")
            }
        }
        t |> run("[unroll] lifts the budget") @(t : T?) {
            let b = body_of(t, "target_unroll_annotation")
            t |> success(!has_loop(b), "unrolled: {b}")
            t |> equal(count_of(b, "s +="), 9, "one copy a pass: {b}")
        }
    }
}

[test(description = "a loop stays a loop when passes times statements is over the budget, under [unroll_disable], with a break or a finally in its body, with two sources, with a pass count not known at compile time, when the body writes a constant value or passes it by reference, in a function that carries [sideeffects], in a module with loop_unroll_cost = 0, and in a module compiled with optimize = false")]
def test_loop_unroll_keeps(t : T?) {
    ast_gc_guard() {
        t |> run("five passes of two statements is over the budget") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_over_budget")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("nine passes of one statement is over the budget") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_one_statement_over_budget")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("[unroll_disable] keeps the loop") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_disabled")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a body with a break") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_break")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a pass count the compiler does not know") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_unknown_count")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a pass count a splice makes constant, over the budget") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_spliced_over_budget")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a pass count in a local the spliced body writes") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_spliced_written_local")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a body with a finally") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_finally")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("two sources") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_two_sources")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a body that writes the loop variable of a literal") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_written_variable")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a body that passes the loop variable of a literal by reference") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_reference_argument")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a function that carries an annotation") @(t : T?) {
            let b = body_of(t, "target_unroll_keep_annotated")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a module with loop_unroll_cost = 0") @(t : T?) {
            let b = body_of_module(t, "_loop_unroll_off_helper", "unroll_off_sum")
            t |> success(has_loop(b), "kept: {b}")
        }
        t |> run("a module compiled with optimize = false") @(t : T?) {
            let b = body_of_module(t, "_inline_unoptimized_scope_helper", "unoptimized_loop_sum")
            t |> success(has_loop(b), "kept: {b}")
        }
    }
}

[test(description = "a range counts for the loop unroll when only the constant argument of a spliced call makes it constant, itself or through a let of the callee")]
def test_loop_unroll_spliced_count(t : T?) {
    ast_gc_guard() {
        for (name in ["target_unroll_spliced_count", "target_unroll_spliced_int_let",
                "target_unroll_spliced_bool_let"]) {
            let b = body_of(t, name)
            t |> success(!has_loop(b), "{name} unrolled: {b}")
            t |> equal(count_of(b, "s +="), 4, "{name}, one copy a pass: {b}")
        }
    }
}

[test(description = "unrolled loops and the loops that stayed compute what the loops computed, an unrolled loop over a fixed array writes its elements, and a parameter with a default value keeps what the caller passed")]
def test_loop_unroll_behavior(t : T?) {
    g_unroll = 1
    t |> equal(target_unroll_range(), 7)
    t |> equal(target_unroll_literal(), 101)
    for (value in [target_unroll_spliced_count(), target_unroll_spliced_int_let(),
            target_unroll_spliced_bool_let(),
            target_unroll_keep_spliced_written_local()]) {
        t |> equal(value, 7)
    }
    t |> equal(target_unroll_keep_spliced_over_budget(), 37)
    t |> equal(target_fold_keep_defaulted_parameter(), 2 + 21)
    t |> equal(target_unroll_fixed_array(fixed_array(1, 2, 3, 4)), 11)
    var cells = fixed_array(10, 20, 30)
    target_unroll_writes_fixed_array(cells)
    t |> equal(cells[0] + cells[1] + cells[2], 63)
    t |> equal(target_unroll_no_pass(), 1)
    t |> equal(target_unroll_one_pass(), 95)
    t |> equal(target_unroll_two_statements(), 38)
    t |> equal(target_unroll_nested(), 23)
    t |> equal(target_unroll_annotation(), 37)
    t |> equal(target_unroll_urange(), 7)
    t |> equal(target_unroll_range64(), 7)
    t |> equal(target_unroll_urange64(), 7)
    t |> equal(target_unroll_keep_finally(), reference_loop_with_finally(),
        "the finally still runs")
    t |> equal(target_unroll_keep_two_sources(), 81)
    t |> equal(target_unroll_keep_written_variable(), 13)
    t |> equal(target_unroll_keep_over_budget(), 84)
    t |> equal(target_unroll_keep_one_statement_over_budget(), 37)
    t |> equal(target_unroll_keep_disabled(), 7)
    t |> equal(target_unroll_keep_break(), 2)
    t |> equal(target_unroll_keep_unknown_count(5), 11)
    t |> equal(target_unroll_keep_reference_argument(), 10)
    t |> equal(target_unroll_keep_annotated(), 7)
    t |> equal(target_unroll_in_hint_function(), 7)
    t |> equal(target_unroll_in_jit_function(), 7)
    t |> equal(target_unroll_in_inline_function(), 7)
    t |> equal(target_unroll_in_never_inline_function(), 7)
    t |> equal(target_unroll_in_nodiscard_function(), 7)
    t |> equal(unroll_off_sum(), 7)
    t |> equal(unoptimized_loop_sum(), 7)
}

[test(description = "an array literal given to a parameter the body reads once, as a loop source, becomes that loop's source with no array local, and unrolls when its elements are constants; a parameter read twice or under another loop, an element with an effect, and an element the callee writes first bind the array")]
def test_inline_literal_loop_source(t : T?) {
    ast_gc_guard() {
        t |> run("the literal is the loop source") @(t : T?) {
            let b = body_of(t, "target_literal_source")
            t |> success(!has(b, "_arg_a") && has_loop(b), "no array local: {b}")
        }
        t |> run("a literal of constants unrolls") @(t : T?) {
            let b = body_of(t, "target_literal_source_constants")
            t |> success(!has(b, "_arg_a") && !has_loop(b), "no array local and no loop: {b}")
        }
        t |> run("a parameter read twice binds the array") @(t : T?) {
            let b = body_of(t, "target_literal_source_keep_two_reads")
            t |> success(has(b, "_arg_a"), "array local: {b}")
        }
        t |> run("a loop source under another loop binds the array") @(t : T?) {
            let b = body_of(t, "target_literal_source_keep_under_loop")
            t |> success(has(b, "_arg_a"), "array local: {b}")
        }
        t |> run("an element with an effect binds the array") @(t : T?) {
            let b = body_of(t, "target_literal_source_keep_effect")
            t |> success(has(b, "_arg_a"), "array local: {b}")
        }
        t |> run("an element the callee writes before the loop binds the array") @(t : T?) {
            let b = body_of(t, "target_literal_source_keep_callee_write")
            t |> success(has(b, "_arg_a"), "array local: {b}")
        }
    }
    g_unroll = 1
    t |> equal(target_literal_source_keep_callee_write(), 3,
        "the literal read k before the callee wrote it")
    t |> equal(target_literal_argument_indexed(), 2,
        "a parameter read once by index keeps its array")
    t |> equal(target_literal_source(), 10)
    t |> equal(target_literal_source_constants(), 11)
    t |> equal(target_literal_source_keep_two_reads(), 14)
    t |> equal(target_literal_source_keep_under_loop(2), 20)
    t |> equal(target_literal_source_keep_effect(), 11)
    t |> equal(g_unroll, 2, "the element's effect ran once")
}

[test(description = "a callee body of several statements that ends in its one return splices with no result local: its statements go in front and the returned expression replaces the call; a body with an early return or an unsafe block keeps its result local")]
def test_inline_trailing_return(t : T?) {
    ast_gc_guard() {
        t |> run("the returned expression replaces the call") @(t : T?) {
            let b = body_of(t, "target_trailing_return")
            t |> success(!has(b, "scaled_sum(") && !has(b, "_res:"), "no result local: {b}")
        }
        t |> run("an early return keeps the result local") @(t : T?) {
            let b = body_of(t, "target_trailing_return_keep_early")
            t |> success(!has(b, "scaled_sum_early(") && has(b, "_res:"), "result local: {b}")
        }
        t |> run("an unsafe body keeps the result local") @(t : T?) {
            let b = body_of(t, "target_trailing_return_keep_unsafe")
            t |> success(!has(b, "scaled_sum_unsafe(") && has(b, "_res:"), "result local: {b}")
        }
    }
    g_unroll = 1
    t |> equal(target_trailing_return(4), 60)
    t |> equal(target_trailing_return_keep_early(4), 60)
    t |> equal(target_trailing_return_keep_early(-4), 0)
    t |> equal(target_trailing_return_keep_unsafe(4), 60)
}

[export]
def target_forward_off_keeps_local(a : int) : int {
    let tripled = a * 3 + g_unroll
    return tripled + 1
}

[test(description = "under options disable_forward a pure local read once in the next statement stays a local")]
def test_disable_forward_keeps_a_read_once_local(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_forward_off_keeps_local")
        t |> success(has(b, "tripled"), "kept: {b}")
    }
    g_unroll = 1
    t |> equal(target_forward_off_keeps_local(2), 8)
}

def address_anchor(a : int) : int => a + 1

[export]
def target_intptr_pointer(p : int?) : uint64 => intptr(p)

[export]
def target_intptr_function() : uint64 => intptr(@@address_anchor)

[test(description = "intptr of a pointer and of a function is spliced at its call site, in a module other than the one that declares it, and still gives the address")]
def test_intptr_is_spliced(t : T?) {
    ast_gc_guard() {
        let pointer_body = body_of(t, "target_intptr_pointer")
        t |> equal(count_of(pointer_body, "intptr"), 0, "no call left: {pointer_body}")
        let function_body = body_of(t, "target_intptr_function")
        t |> equal(count_of(function_body, "intptr"), 0, "no call left: {function_body}")
    }
    var cells : int[2]
    let first = unsafe(addr(cells[0]))
    let second = unsafe(addr(cells[1]))
    t |> equal(target_intptr_pointer(second) - target_intptr_pointer(first), 4ul)
    t |> success(target_intptr_function() != 0ul)
}

struct AddressHolder {
    cell : int?
}

[export]
def target_intptr_field_under_safe_index(holder : AddressHolder; seen : table<uint64; int>) : int =>
    seen?[intptr(holder.cell)] ?? -1

[test(description = "intptr of a field read is spliced under a safe index and ?? with no temporary - its body reads the parameter first, so nothing of the callee runs before the field is read")]
def test_intptr_of_a_field_is_spliced_under_safe_index(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_intptr_field_under_safe_index")
        t |> equal(count_of(b, "intptr"), 0, "no call left: {b}")
        t |> equal(count_of(b, "_arg_"), 0, "no temporary: {b}")
    }
    var cells : int[2]
    let known = AddressHolder(cell = unsafe(addr(cells[0])))
    let unknown = AddressHolder(cell = unsafe(addr(cells[1])))
    let seen <- { intptr(known.cell) => 7 }
    t |> equal(target_intptr_field_under_safe_index(known, seen), 7)
    t |> equal(target_intptr_field_under_safe_index(unknown, seen), -1)
}

var g_address_cell : int?
var g_address_holder : AddressHolder

[export]
def target_intptr_global_under_safe_index(seen : table<uint64; int>) : int =>
    seen?[intptr(g_address_cell)] ?? -1

[export]
def target_intptr_global_field_under_safe_index(seen : table<uint64; int>) : int =>
    seen?[intptr(g_address_holder.cell)] ?? -1

[test(description = "intptr of a global variable, and of a field of one, is spliced under a safe index and ?? - the read of the global is the first thing the spliced body evaluates")]
def test_intptr_of_a_global_is_spliced_under_safe_index(t : T?) {
    ast_gc_guard() {
        let variable_body = body_of(t, "target_intptr_global_under_safe_index")
        t |> equal(count_of(variable_body, "intptr"), 0, "no call left: {variable_body}")
        let field_body = body_of(t, "target_intptr_global_field_under_safe_index")
        t |> equal(count_of(field_body, "intptr"), 0, "no call left: {field_body}")
    }
    var cells : int[2]
    g_address_cell = unsafe(addr(cells[0]))
    g_address_holder.cell = unsafe(addr(cells[1]))
    let seen <- { intptr(g_address_cell) => 3, intptr(g_address_holder.cell) => 4 }
    t |> equal(target_intptr_global_under_safe_index(seen), 3)
    t |> equal(target_intptr_global_field_under_safe_index(seen), 4)
    g_address_cell = null
    g_address_holder.cell = null
    t |> equal(target_intptr_global_under_safe_index(seen), -1)
    t |> equal(target_intptr_global_field_under_safe_index(seen), -1)
}

[inline]
def address_gap(p, q : void?) => intptr(q) - intptr(p)

[export]
def target_address_gap(low, high : AddressHolder) : uint64 => address_gap(low.cell, high.cell)

struct AddressBits {
    bits : uint64
}

[inline]
def address_bits(p : void?) : AddressBits => AddressBits(bits = intptr(p))

[export]
def target_address_bits(holder : AddressHolder) : uint64 => address_bits(holder.cell).bits

[test(description = "a body with two operands at the top, or a structure literal there, has no parameter it is known to read first - a field argument of a callee that turns an address into an integer still binds a local")]
def test_no_first_read_keeps_the_argument_local(t : T?) {
    ast_gc_guard() {
        let gap_body = body_of(t, "target_address_gap")
        t |> success(has(gap_body, "_arg_p"), "p bound: {gap_body}")
        t |> success(has(gap_body, "_arg_q"), "q bound: {gap_body}")
        let bits_body = body_of(t, "target_address_bits")
        t |> success(has(bits_body, "_arg_p"), "p bound: {bits_body}")
    }
    var cells : int[2]
    let low = AddressHolder(cell = unsafe(addr(cells[0])))
    let high = AddressHolder(cell = unsafe(addr(cells[1])))
    t |> equal(target_address_gap(low, high), 4ul)
    t |> equal(target_address_bits(high) - target_address_bits(low), 4ul)
}

var g_cell_calls = 0

[never_inline]
def counted_cell(var cells : int[2]&; index : int) : int? {
    g_cell_calls++
    return unsafe(addr(cells[index]))
}

[export]
def target_intptr_call_under_safe_index(seen : table<uint64; int>; var cells : int[2]&;
                                        index : int) : int =>
    seen?[intptr(counted_cell(cells, index))] ?? -1

[export]
def target_intptr_call_in_loop(seen : table<uint64; int>; var cells : int[2]&) : array<int> =>
    <- [for (index in range(2)); seen?[intptr(counted_cell(cells, index))] ?? -1]

[test(description = "intptr of a call result is spliced under a safe index and ??, in a function body and in an array comprehension, and the call runs once a site")]
def test_intptr_of_a_call_result_is_spliced_under_safe_index(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_intptr_call_under_safe_index")
        t |> equal(count_of(b, "intptr"), 0, "no call left: {b}")
        t |> equal(count_of(b, "_arg_"), 0, "no temporary: {b}")
        let comprehension = body_of(t, "target_intptr_call_in_loop")
        t |> equal(count_of(comprehension, "intptr"), 0, "no call left: {comprehension}")
    }
    var cells : int[2]
    let seen <- { intptr(unsafe(addr(cells[1]))) => 7 }
    g_cell_calls = 0
    t |> equal(target_intptr_call_under_safe_index(seen, cells, 1), 7)
    t |> equal(target_intptr_call_under_safe_index(seen, cells, 0), -1)
    t |> equal(g_cell_calls, 2)
    let all <- target_intptr_call_in_loop(seen, cells)
    t |> equal(all[0], -1)
    t |> equal(all[1], 7)
    t |> equal(g_cell_calls, 4)
}

[export]
def target_sort_literal(var a : array<int>) {
    sort(a) <| cmp_by(-_)
}

[export]
def target_sort_strings(var a : array<string>) {
    sort(a) <| cmp_by(-_)
}

[export]
def target_sort_fixed_array(var a : int[8]) {
    sort(a) <| cmp_by(-_)
}

[export, no_jit]
def target_sort_no_jit(var a : array<int>) {
    sort(a) <| cmp_by(-_)
}

[export]
def target_sort_noinline(var a : array<int>) {
    sort_noinline(a) <| cmp_by(-_)
}

[export]
def target_sort_block_argument(var a : array<int>; cmp : block<(x, y : int) : bool>) {
    sort(a, cmp)
}

struct SortOwner {
    key : int
    items : array<int>
}

[export]
def target_sort_non_pod(var a : array<SortOwner>) {
    sort(a) <| cmp_by(_.key)
}

struct SortNamed {
    key : int
    name : string
}

[export]
def target_sort_copyable_non_pod(var a : array<SortNamed>) {
    sort(a) <| cmp_by(_.key)
}

[export]
def target_sort_rows(var a : array<int[2]>) {
    sort(a) <| cmp_by(_[0])
}

[test(description = "in a function the JIT compiles, sort with a block literal over ints, strings or a fixed array is replaced by the das sort spliced into the caller, while a [no_jit] function, sort_noinline, a compare block passed as an argument, an element that is not pod or is a fixed array, and a module that registers a macro keep the call to the runtime's sort; with no JIT every one of them keeps it")]
def test_sort_inline_under_jit(t : T?) {
    let jit = jit_enabled()
    for (nm in ["target_sort_literal", "target_sort_strings", "target_sort_fixed_array"]) {
        t |> equal(find(body_of(t, nm), "__builtin_sort_") < 0, jit,
            "{nm}: the runtime's sort is called only with no JIT")
    }
    t |> equal(find(body_of(t, "target_sort_literal"), "ctz(") >= 0, jit,
        "the block partition of the das sort is in the body only under the JIT")
    let runtime_sorted = fixed_array("target_sort_no_jit", "target_sort_noinline",
        "target_sort_block_argument", "target_sort_non_pod",
        "target_sort_copyable_non_pod", "target_sort_rows")
    for (nm in runtime_sorted) {
        t |> success(find(body_of(t, nm), "__builtin_sort_") >= 0, "{nm} calls the runtime's sort")
    }
    let macro_body = body_of_module(t, "_sort_macro_module", "sort_in_macro_module")
    t |> success(find(macro_body, "__builtin_sort_") >= 0,
        "a module that registers a macro calls the runtime's sort")
    var a <- [3, 1, 2]
    sort_in_macro_module(a)
    t |> equal(a[0], 3)
    t |> equal(a[2], 1)
}

[inline]
def limited(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(a)) {
        if (n < 0) {
            return -1
        }
    }
    return n * 10
}

[inline]
def limited_by_local(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(a)) {
        let low = n - g_unroll
        if (low < 0) {
            return low
        }
    }
    return n * 10
}

[inline]
def limited_with_else(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(a)) {
        if (n < 0) {
            return -1
        } else {
            g_count += n
        }
    }
    return n * 10
}

[inline]
def limited_after_effect(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(a)) {
        g_count += n
        if (n < 0) {
            return -1
        }
    }
    return n * 10
}

[export]
def target_static_guard(n : int) : int => limited(1, n)

[export]
def target_static_guard_after_effect(n : int) : int => limited_after_effect(1, n)

[export]
def target_static_guard_with_local(n : int) : int => limited_by_local(1, n)

[export]
def target_static_guard_with_else(n : int) : int => limited_with_else(1, n)

[inline]
def limited_with_finally(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(type<TT>)) {
        g_count += 1
        if (n < 0) return -1
    } finally {
        g_count += 100
    }
    return n * 10
}

[export]
def target_static_guard_with_finally(n : int) : int => limited_with_finally(1, n)

[inline]
def limited_empty_arms(a : auto(TT); n : int) : int {
    static_if (typeinfo is_numeric(type<TT>)) {
        if (n < -100) {
        }
    }
    static_if (typeinfo is_string(type<TT>)) {
        g_count += 1
    } else {
    }
    if (n < 0) return -1
    return n * 10
}

[export]
def target_static_guard_empty_arms(n : int) : int => limited_empty_arms(1, n)

[test(description = "a guard return that ends the block a static_if leaves splices with no flag, beside a block that is empty too; a block that declares a local, has a finally or whose if has an else keeps the flag; every one returns and writes what the call did")]
def test_guard_return_in_static_if(t : T?) {
    ast_gc_guard() {
        for (name in ["target_static_guard", "target_static_guard_after_effect",
                "target_static_guard_empty_arms"]) {
            let b = body_of(t, name)
            t |> success(!has(b, "limited"), "call is gone: {b}")
            t |> success(!has(b, "_ret"), "no flag: {b}")
        }
        for (name in ["target_static_guard_with_local", "target_static_guard_with_else",
                "target_static_guard_with_finally"]) {
            let b = body_of(t, name)
            t |> success(!has(b, "limited"), "call is gone: {b}")
            t |> success(has(b, "_ret"), "the return rides the flag: {b}")
        }
    }
    g_unroll = 1
    g_count = 0
    t |> equal(target_static_guard(-5), -1)
    t |> equal(target_static_guard(5), 50)
    t |> equal(target_static_guard_with_local(0), -1)
    t |> equal(target_static_guard_with_local(5), 50)
    t |> equal(g_count, 0)
    t |> equal(target_static_guard_after_effect(-5), -1)
    t |> equal(target_static_guard_after_effect(7), 70)
    t |> equal(g_count, 2)
    t |> equal(target_static_guard_with_else(-5), -1)
    t |> equal(target_static_guard_with_else(6), 60)
    t |> equal(g_count, 8)
    t |> equal(target_static_guard_with_finally(-5), -1)
    t |> equal(g_count, 109)
    t |> equal(target_static_guard_with_finally(6), 60)
    t |> equal(g_count, 210)
    t |> equal(target_static_guard_empty_arms(-5), -1)
    t |> equal(target_static_guard_empty_arms(6), 60)
}

[try_inline]
def try_total(n : int) : int {
    var total = g_unroll
    for (i in range(n)) {
        total += i * i
    }
    return total
}

[try_inline]
def try_scaled(a : auto(TT); n : int) : TT {
    var total = a
    for (i in range(n)) {
        total += TT(i)
    }
    return total
}

[try_inline]
def try_factorial(n : int) : int => n < 2 ? 1 : n * try_factorial(n - 1)

[try_inline, hint(noinline)]
def try_kept_by_hint(n : int) : int => n + g_unroll

[try_inline]
def try_unsafe(n : int) : int {
    var m = n
    var p = unsafe(addr(m))
    (*p)++
    return m
}

[try_inline, unsafe_operation]
def try_operation(n : int) : int => n + g_unroll

[try_inline]
def try_read(p : int const?) : int => *p

[try_inline, unsafe_deref]
def try_unchecked(p : int const?) : int => *p

[try_inline, unsafe_deref]
def try_no_access(n : int) : int {
    var total = n
    for (i in range(n)) {
        total += i
    }
    return total
}

[try_inline]
def try_ranged(a : array<int>; i : int) : int => a[i]

[try_inline, hint(unsafe_range_check)]
def try_unranged(a : array<int>; i : int) : int => a[i]

struct TryCell {
    value : int
}

[try_inline, unsafe_deref]
def try_field(p : TryCell const?) : int => p.value

[try_inline]
def try_divide(a, b : int) : int => a / b

[try_inline, hint(unsafe_division_check)]
def try_divide_unchecked(a, b : int) : int => a / b

[try_inline]
def try_remainder(a, b : int64) : int64 {
    var r = a
    r %= b
    return r
}

[try_inline]
def try_divide_by_literals(n : int) : int => n / 4 + n % 3

[try_inline]
def try_divide_by_minus_one(n : int) : int => n / -1

[try_inline]
def try_divide_floats(a, b : float) : float => a / b

[export, hint(unsafe_division_check)]
def target_try_division_free(n : int; x : float) : int =>
    try_divide_by_literals(n) + try_total(n) + int(try_divide_floats(x, 2.))

[export, hint(unsafe_division_check)]
def target_try_same_division_hint(a, b : int) : int => try_divide_unchecked(a, b)

[export, hint(unsafe_division_check)]
def target_try_keep_divide(a, b : int) : int => try_divide(a, b)

[export, hint(unsafe_division_check)]
def target_try_keep_remainder(a, b : int64) : int64 => try_remainder(a, b)

[export, hint(unsafe_division_check)]
def target_try_keep_minus_one(n : int) : int => try_divide_by_minus_one(n)

[export]
def target_try_keep_division_hint(a, b : int) : int => try_divide_unchecked(a, b)

[try_inline]
def try_exact(p : float3 const&) : float3 => p * 2.

[try_inline, hint(vec3_ldu = false)]
def try_exact_said(p : float3 const&) : float3 => p * 2.

[try_inline, hint(vec3_ldu)]
def try_wide(p : float3 const&) : float3 => p * 2.

[try_inline]
def try_by_value(a, b : float3) : float3 {
    var sum = a
    sum += b
    return sum.zyx
}

[try_inline]
def try_sum_points(ps : array<float3>) : float3 {
    var sum = float3(0.)
    for (p in ps) {
        sum += p
    }
    return sum
}

[try_inline]
def try_point_or_zero(p : TryPoint const?) : float3 => p?.at ?? float3(0.)

var g_try_point = float3(1., 2., 3.)

[try_inline]
def try_global_point() : float3 => g_try_point * 2.

[export, hint(vec3_ldu)]
def target_try_same_wide(p : float3 const&) : float3 => try_wide(p) + try_by_value(p, p)

[export, hint(vec3_ldu)]
def target_try_keep_exact(p : float3 const&) : float3 => try_exact(p) + try_exact_said(p)

[export, hint(vec3_ldu)]
def target_try_keep_exact_reads(ps : array<float3>; p : TryPoint?) : float3 =>
    try_sum_points(ps) + try_point_or_zero(p) + try_global_point()

[export, hint(vec3_ldu)]
def target_try_keep_other_module_reads(p : TryPoint; s : TryShape; ps : array<float3>;
                                       q : float4) : float3 {
    let first = try_point_field(p) + try_point_element(ps)
    return first + try_point_variant(s) + try_point_swizzle(q)
}

[export]
def target_try_keep_exact_said(p : float3 const&) : float3 => try_exact_said(p)

[export]
def target_try_loop(n : int) : int => try_total(n)

[export, sideeffects]
def target_try_in_annotated_caller(n : int) : int => try_total(n)

var g_try_address : function<(n : int) : int>

[export]
def target_try_address(n : int) : int {
    g_try_address = @@try_total
    return try_total(n)
}

[export]
def target_try_generic(n : int) : int => try_scaled(n, n)

[export]
def target_try_other_module(n : int) : int => try_biased_total(n)

[export]
def target_try_same_checks(p : int?; b : array<int>) : int => try_read(p) + try_ranged(b, 0)

[export, unsafe_deref]
def target_try_same_unsafe_deref(p : int?; q : TryCell?) : int => try_unchecked(p) + try_field(q)

[export, hint(unsafe_range_check)]
def target_try_same_range_hint(b : array<int>) : int => try_unranged(b, 0)

[export]
def target_try_no_access(n : int) : int => try_no_access(n)

[try_inline]
def try_guarded_total(n : int) : int {
    if (n < 0) return -1
    var total = g_unroll
    for (i in range(n)) {
        total += i
    }
    return total
}

[export]
def target_try_guard_return(n : int) : int => try_guarded_total(n)

[try_inline]
def try_block_over_budget(n : int; blk : block<(v : int) : int>) : int {
    return (invoke(blk, n) + n * 3 + n / 3 + n % 3 + (n << 1) + (n >> 1) + n * 5 + n / 5
        + n % 5 + (n << 2) + (n >> 2) + n * 7 + n / 7 + n % 7 + (n << 3) + (n >> 3)
        + n * 9 + n / 9 + n % 9 + (n << 4) + (n >> 4) + n * 11 + n / 11 + n % 11)
}

[export]
def target_try_block_over_budget(n : int) : int => try_block_over_budget(n) $(v) => v + g_unroll

def total_from_default(v : int; n : int = 4) : int {
    return sum_steps(v, 2) + sum_to(n)
}

[never_inline]
def sum_to(n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += i
    }
    return s
}

[export]
def target_fold_keep_defaulted_parameter() : int => total_from_default(1, 7)

[export, unsafe_deref]
def target_try_no_access_in_unsafe_deref(n : int) : int => try_total(n)

[export]
def target_try_keep_recursive(n : int) : int => try_factorial(n)

[export]
def target_try_keep_noinline(n : int) : int => try_kept_by_hint(n)

[export]
def target_try_unsafe_body(n : int) : int => try_unsafe(n)

[export]
def target_try_keep_operation(n : int) : int => unsafe(try_operation(n))

[export]
def target_try_keep_dispatch(n : int) : int => try_dispatched(n)

[export]
def target_try_keep_unsafe_deref(p : int?; q : TryCell?) : int => try_unchecked(p) + try_field(q)

[export, unsafe_deref]
def target_try_keep_checked_deref(p : int?) : int => try_read(p)

[try_inline, unsafe_deref]
def try_read_at_unsafe(b : array<int>) : int => b[1]

[export, hint(unsafe_range_check)]
def target_try_keep_range_check(b : array<int>) : int => try_read_at_unsafe(b)

[export]
def target_try_keep_range_hint(b : array<int>) : int => try_unranged(b, 0)

[export, hint(unsafe_range_check)]
def target_try_keep_checked(b : array<int>) : int => try_ranged(b, 0)

[test(description = "a call of a [try_inline] function splices with no budget - over a loop, from another module, as the instance of a generic, with an unsafe expression in its body, with a guard return beside the loop, taking a block literal, into a caller that carries [sideeffects], beside an @@ of the function - and stays a call, with no error, when the function is recursive, has hint(noinline), is an [unsafe_operation] or dispatches with _:: from another module")]
def test_try_inline(t : T?) {
    ast_gc_guard() {
        for (name, callee in ["target_try_loop", "target_try_generic", "target_try_other_module",
                "target_try_in_annotated_caller"],
                ["try_total", "try_scaled", "try_biased_total", "try_total"]) {
            let b = body_of(t, name)
            t |> success(!has(b, callee), "{callee} spliced: {b}")
            t |> success(has_loop(b), "with its loop: {b}")
        }
        let guarded = body_of(t, "target_try_guard_return")
        t |> success(!has(guarded, "try_guarded_total(") && !has(guarded, "_ret"),
            "no flag: {guarded}")
        let passed = body_of(t, "target_try_block_over_budget")
        t |> success(!has(passed, "try_block_over_budget("), "takes a block: {passed}")
        let addressed = body_of(t, "target_try_address")
        t |> success(has(addressed, "@@") && !has(addressed, "try_total(n)"),
            "beside @@: {addressed}")
        let unsafe_body = body_of(t, "target_try_unsafe_body")
        t |> success(!has(unsafe_body, "try_unsafe("), "spliced: {unsafe_body}")
        for (name, callee in ["target_try_keep_recursive", "target_try_keep_noinline",
                "target_try_keep_operation", "target_try_keep_dispatch"],
                ["try_factorial(", "try_kept_by_hint(", "try_operation(", "try_dispatched("]) {
            let b = body_of(t, name)
            t |> success(has(b, callee), "{callee} stays a call: {b}")
        }
    }
    g_unroll = 1
    t |> equal(target_try_loop(4), 1 + 14)
    t |> equal(target_try_in_annotated_caller(4), 1 + 14)
    t |> equal(target_try_address(4), 1 + 14)
    t |> equal(invoke(g_try_address, 4), 1 + 14)
    t |> equal(target_try_generic(4), 4 + 6)
    t |> equal(target_try_other_module(4), 7 + 14)
    t |> equal(target_try_keep_recursive(5), 120)
    t |> equal(target_try_keep_noinline(5), 6)
    t |> equal(target_try_unsafe_body(5), 6)
    t |> equal(target_try_keep_operation(5), 6)
    t |> equal(target_try_keep_dispatch(5), 5 + 7 + 1)
    t |> equal(target_try_guard_return(-3), -1)
    t |> equal(target_try_guard_return(4), 1 + 6)
    t |> equal(target_try_block_over_budget(0), 1)
}

[test(description = "a [try_inline] function that indexes, or reads through a pointer, splices into a caller with the same [unsafe_deref] and the same hint(unsafe_range_check), a pointer to a mutable value passed for one to a constant included, and stays a call in a caller that differs, so no access gains or loses a check; one with no such access splices either way")]
def test_try_inline_keeps_checks(t : T?) {
    ast_gc_guard() {
        for (name in ["target_try_same_checks", "target_try_same_unsafe_deref",
                "target_try_same_range_hint", "target_try_no_access",
                "target_try_no_access_in_unsafe_deref"]) {
            let b = body_of(t, name)
            t |> success(!has(b, "try_"), "{name}, every call spliced: {b}")
        }
        let unchecked = body_of(t, "target_try_keep_unsafe_deref")
        t |> success(has(unchecked, "try_unchecked("), "a dereference: {unchecked}")
        t |> success(has(unchecked, "try_field("), "a field through a pointer: {unchecked}")
        let checked = body_of(t, "target_try_keep_checked_deref")
        t |> success(has(checked, "try_read("), "the caller drops the check: {checked}")
        let bounded = body_of(t, "target_try_keep_range_check")
        t |> success(has(bounded, "try_read_at_unsafe("),
            "only the caller drops range checks: {bounded}")
        let unranged = body_of(t, "target_try_keep_range_hint")
        t |> success(has(unranged, "try_unranged("), "the callee has the hint: {unranged}")
        let ranged = body_of(t, "target_try_keep_checked")
        t |> success(has(ranged, "try_ranged("), "the caller has the hint: {ranged}")
    }
    let b <- [40, 2]
    var two = 2
    var cell = TryCell(value = 5)
    unsafe {
        let p = addr(two)
        let q = addr(cell)
        t |> equal(target_try_same_checks(p, b), 42)
        t |> equal(target_try_same_unsafe_deref(p, q), 7)
        t |> equal(target_try_keep_unsafe_deref(p, q), 7)
        t |> equal(target_try_keep_checked_deref(p), 2)
        t |> equal(target_try_keep_range_check([1, 2]), 2)
    }
    t |> equal(target_try_same_range_hint(b), 40)
    t |> equal(target_try_no_access(4), 10)
    t |> equal(target_try_no_access_in_unsafe_deref(4), g_unroll + 14)
    t |> equal(target_try_keep_range_hint(b), 40)
    t |> equal(target_try_keep_checked(b), 40)
}

def private check_kept(t : T?; caller : string; calls : array<string>) {
    let b = body_of(t, caller)
    for (name in calls) {
        t |> success(has(b, "{name}("), "{name} stays a call in {caller}: {b}")
    }
}

[test(description = "a [try_inline] function with a checked division stays a call when hint(unsafe_division_check) is on one side only, and the division still panics; it splices when both sides have the hint, when each divisor is a literal other than 0 and -1, and when it divides floats")]
def test_try_inline_keeps_division_checks(t : T?) {
    ast_gc_guard() {
        for (name in ["target_try_division_free", "target_try_same_division_hint"]) {
            let b = body_of(t, name)
            t |> success(!has(b, "try_"), "{name}, every call spliced: {b}")
        }
        t |> check_kept("target_try_keep_divide", ["try_divide"])
        t |> check_kept("target_try_keep_remainder", ["try_remainder"])
        t |> check_kept("target_try_keep_minus_one", ["try_divide_by_minus_one"])
        t |> check_kept("target_try_keep_division_hint", ["try_divide_unchecked"])
    }
    t |> equal(target_try_division_free(4, 6.), 1 + 1 + g_unroll + 14 + 3)
    t |> equal(target_try_same_division_hint(42, 6), 7)
    t |> equal(target_try_keep_remainder(42l, 5l), 2l)
    t |> equal(target_try_keep_minus_one(5), -5)
    t |> equal(target_try_keep_division_hint(42, 6), 7)
    for (a, b in fixed_array(INT_MIN, 1), fixed_array(-1, 0)) {
        var panicked = false
        try {
            feint("{target_try_keep_divide(a, b)}")
        } recover {
            panicked = true
        }
        t |> success(panicked, "{a} / {b} still panics")
    }
}

[test(description = "a [try_inline] function that reads a float3 from memory - through a reference, in a loop over an array, through a pointer, from a global, and in another module as a field, an element, a variant and a swizzle - stays a call when hint(vec3_ldu) is on, off or absent on one side and not on the other; it splices when both say the same")]
def test_try_inline_keeps_vec3_reads(t : T?) {
    ast_gc_guard() {
        let b = body_of(t, "target_try_same_wide")
        t |> success(!has(b, "try_"), "every call spliced: {b}")
        t |> check_kept("target_try_keep_exact", ["try_exact", "try_exact_said"])
        t |> check_kept("target_try_keep_exact_reads", ["try_sum_points", "try_point_or_zero",
            "try_global_point"])
        t |> check_kept("target_try_keep_other_module_reads", ["try_point_field",
            "try_point_element", "try_point_variant", "try_point_swizzle"])
        t |> check_kept("target_try_keep_exact_said", ["try_exact_said"])
    }
    let p = float3(1., 2., 3.)
    var point = TryPoint(at = p)
    t |> equal(target_try_same_wide(p), float3(2., 4., 6.) + float3(6., 4., 2.))
    t |> equal(target_try_keep_exact(p), float3(4., 8., 12.))
    t |> equal(target_try_keep_exact_said(p), float3(2., 4., 6.))
    t |> equal(target_try_keep_exact_reads([p, p], unsafe(addr(point))), p * 5.)
    let shape = TryShape(at = p)
    let wide = float4(1., 2., 3., 4.)
    t |> equal(target_try_keep_other_module_reads(point, shape, [p], wide), p * 4. + float3(28.))
}

[test(description = "with the optimizer off an [inline] call splices, and the ternary it leaves on a constant condition stays")]
def test_no_fold_after_splice_unoptimized(t : T?) {
    let source = build_string() $(w) {
        w |> write("options gen2\noptions optimize = false\n")
        w |> write("[inline]\ndef rows_for(wide : bool) : int => wide ? 4 : 2\n")
        w |> write("[export]\ndef target(n : int) : int => n * rows_for(true)\n")
        w |> write("[export]\ndef main \{\n    print(\"\{target(1)\}\\n\")\n\}\n")
    }
    let as_written = compiled_body_of(t, "splice_unoptimized", source, "target")
    t |> success(!has(as_written, "rows_for(") && has(as_written, "?"), "not folded: {as_written}")
}

def private returned_literal_is_whole(t : T?; name, result, literal : string) : bool {
    let source = build_string() $(w) {
        w |> write("options gen2\n[inline]\ndef pair_of(v : int) : {result} => {literal}\n")
        w |> write("[export]\ndef target(v : int) : {result} => pair_of(v)\n")
    }
    var whole = false
    with_compiled_function(t, name, source, "target") $(func) {
        let blk = func.body ?as ExprBlock
        return if (blk == null || empty(blk.list))
        let ret = blk.list[0] ?as ExprReturn
        return if (ret == null)
        let pair = ret.subexpr ?as ExprMakeTuple
        let row = ret.subexpr ?as ExprMakeArray
        whole = (pair != null
            ? pair.makeFlags.initAllFields
            : row != null && row.makeFlags.initAllFields)
    }
    return whole
}

[test(description = "a tuple or array literal that sets every element keeps initAllFields when an [inline] call that returns it is spliced")]
def test_spliced_literal_stays_whole(t : T?) {
    t |> success(returned_literal_is_whole(t, "whole_tuple", "tuple<int; int>", "(v, v + 1)"))
    t |> success(returned_literal_is_whole(t, "whole_array", "int[2]", "fixed_array(v, v + 1)"))
}

def private unroll_source(settings, hints : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{settings}[export]\ndef target(v : int) : int \{\n")
        w |> write("    var total = v\n    for [{hints}] (i in range(12)) \{\n")
        w |> write("        total += i * v\n    \}\n    return total\n\}\n")
        w |> write("[export]\ndef main \{\n    print(\"\{target(2)\}\\n\")\n\}\n")
    }
}

[test(description = "a loop past the unroll budget with [unroll_full] unrolls under options loop_unroll_full; it stays without the option, with unroll = false or unroll_disable beside the hint, and with loop_unroll_cost at 0")]
def test_loop_unroll_full_option(t : T?) {
    let on = "options loop_unroll_full\n"
    let unrolled = compiled_body_of(t, "full_on", unroll_source(on, "unroll_full"), "target")
    t |> success(!has_loop(unrolled), "unrolled: {unrolled}")
    t |> equal(count_of(unrolled, "total +="), 12, "one copy a pass: {unrolled}")
    let keeping_options = ["", on, on, "{on}options loop_unroll_cost = 0\n"]
    let hints = ["unroll_full", "unroll_full, unroll = false", "unroll_full, unroll_disable",
        "unroll_full"]
    for (i, settings, hint in count(), keeping_options, hints) {
        let kept = compiled_body_of(t, "full_off_{i}", unroll_source(settings, hint), "target")
        t |> success(has_loop(kept), "[{hint}] stays under '{settings}': {kept}")
    }
}

def private try_source(settings : string) : string {
    return build_string() $(w) {
        w |> write("options gen2\n{settings}var g_from = 1\n")
        w |> write("[try_inline]\ndef try_sum(n : int) : int \{\n    var total = g_from\n")
        w |> write("    for (i in range(n)) \{\n        total += i\n    \}\n")
        w |> write("    return total\n\}\n[export]\ndef target(n : int) : int => try_sum(n)\n")
        w |> write("[export]\ndef main \{\n    g_from ++\n")
        w |> write("    print(\"\{target(g_from)\}\\n\")\n\}\n")
    }
}

[test(description = "[try_inline] splices with auto_inline_functions off, and leaves the call with disable_auto_inline or never_inline on")]
def test_try_inline_options(t : T?) {
    let splicing_options = ["", "options auto_inline_functions = false\n"]
    for (i, settings in count(), splicing_options) {
        let b = compiled_body_of(t, "try_on_{i}", try_source(settings), "target")
        t |> success(!has(b, "try_sum("), "spliced under '{settings}': {b}")
    }
    let keeping_options = ["options disable_auto_inline\n", "options never_inline\n"]
    for (i, settings in count(), keeping_options) {
        let b = compiled_body_of(t, "try_off_{i}", try_source(settings), "target")
        t |> success(has(b, "try_sum("), "a call under '{settings}': {b}")
    }
}

var g_snapshot_cells = fixed_array(1, 2, 3)

[inline]
def bump_first_cell(x : int) : int {
    g_snapshot_cells[0] += 100
    return x
}

[inline]
def set_first(first : int; var cells : int[3]) : int {
    cells[0] = 50
    return first
}

[test(description = "a by-value argument that is a loop variable keeps the value it had at the call when the inlined callee writes the array it refers to, a global array or one passed by reference")]
def test_loop_variable_argument_is_a_snapshot(t : T?) {
    g_snapshot_cells = fixed_array(1, 2, 3)
    var seen : array<int>
    seen |> reserve(3)
    for (cell in g_snapshot_cells) {
        seen |> push(bump_first_cell(cell))
    }
    t |> equal(seen[0], 1)
    t |> equal(seen[1], 2)
    t |> equal(seen[2], 3)
    var local_cells = fixed_array(7, 8, 9)
    var total = 0
    for (cell in local_cells) {
        total = total * 10 + set_first(cell, local_cells)
    }
    t |> equal(total, 789)
}

[inline]
def size_of_table(tab : table<int; int>) : int {
    let size = length(tab)
    return size
}

[test(description = "a table index that inserts its key runs before an inlined call to its right that reads the table")]
def test_table_insert_before_an_inlined_read(t : T?) {
    var tab <- { 1 => 10 }
    let sum = unsafe(tab[2]) * 100 + size_of_table(tab)
    t |> equal(sum, 2)
}

[inline]
def value_after_size(value : int; tab : table<int; int>) : int => length(tab) * 10 + value

var private g_sizes : table<int; int>

[inline]
def value_after_global_size(value : int) : int => length(g_sizes) * 10 + value

[test(description = "a table index argument inserts its key before the inlined body reads the table")]
def test_table_insert_argument_before_an_inlined_read(t : T?) {
    var tab <- { 1 => 1 }
    let sum = unsafe(value_after_size(tab[5], tab))
    t |> equal(sum, 20)
    g_sizes |> clear()
    let global = unsafe(value_after_global_size(g_sizes[5]))
    t |> equal(global, 10)
}

var g_step = 1
[try_inline]
def next_step(tag : string) : int {
    g_log += tag
    g_step ++
    return g_step
}

[test(description = "a [try_inline] call in a ternary, && or || arm runs after everything written to its left in the statement, function calls and global reads alike")]
def test_conditional_arm_keeps_statement_order(t : T?) {
    let yes = side("", 1) > 0
    g_log = ""
    g_step = 1
    let sum = side("a", 10) + (yes ? next_step("b") : 0)
    t |> equal(sum, 12)
    t |> equal(g_log, "ab")
    g_step = 1
    let scaled = g_step * 10 + (yes ? next_step("c") : 0)
    t |> equal(scaled, 12)
    g_step = 1
    let same = (g_step > 1) == (yes && next_step("d") > 1)
    t |> success(!same)
    g_step = 1
    let either = (g_step > 1) == (!yes || next_step("e") > 1)
    t |> success(!either)
    g_log = ""
    let nested = side("f", 1) + (yes ? side("g", 2) + (yes ? next_step("h") : 0) : 0)
    t |> success(nested > 3)
    t |> equal(g_log, "fgh")
}

[inline]
def advance_by_ten(var pos : int&) : int {
    pos += 10
    return pos
}

var private g_place = 1

[inline]
def advance_global() : int {
    g_place += 10
    return g_place
}

[test(description = "a statement reads a variable before an inlined call of the same statement writes it")]
def test_read_before_an_inlined_write(t : T?) {
    var a = 1
    let sum = a + advance_by_ten(a)
    t |> equal(sum, 12)
    var b = 1
    let scaled = b * 100 + advance_by_ten(b)
    t |> equal(scaled, 111)
    g_place = 1
    let global = g_place * 100 + advance_global()
    t |> equal(global, 111)
    var c = 1
    let less = c < advance_by_ten(c)
    t |> success(less)
}

[inline]
def advance_pointee(var p : int?) : int {
    *p += 10
    return *p
}

struct OrderCell {
    x : int
    y : int
}

[try_inline]
def advance_cell(var cell : OrderCell) : int {
    cell.x += 10
    return cell.x
}

[test(description = "a statement reads a variable before an inlined call of the same statement writes it through a pointer, a reference local, an array element or a captured block variable")]
def test_read_before_an_inlined_write_through_an_alias(t : T?) {
    var a = 1
    var pa = unsafe(addr(a))
    let through_pointer = a * 100 + advance_pointee(pa)
    t |> equal(through_pointer, 111)
    var cell = OrderCell(x = 1)
    var px = unsafe(addr(cell.x))
    let through_field = cell.x * 100 + advance_pointee(px)
    t |> equal(through_field, 111)
    var other = OrderCell(x = 1)
    var same & = unsafe(other)
    let through_reference = other.x * 100 + advance_cell(same)
    t |> equal(through_reference, 111)
    var cells <- [1]
    var first & = unsafe(cells[0])
    let through_element = cells[0] * 100 + advance_pointee(unsafe(addr(first)))
    t |> equal(through_element, 111)
    var b = 1
    let grow = $() : int {
        b += 10
        return b
    }
    let through_block = b * 100 + invoke(grow)
    t |> equal(through_block, 111)
}

[try_inline]
def tripled(x : int) : int {
    var res = 0
    for (_ in range(3)) {
        res += x
    }
    return res
}

[never_inline]
def advance_by_ten_call(var pos : int&) : int {
    pos += 10
    return pos
}

[test(description = "a read stays in front of a call that is not inlined and writes it, when an effect-free [try_inline] call follows both, alone or in a ternary arm")]
def test_read_before_a_moved_call(t : T?) {
    let yes = side("", 1) > 0
    var a = 1
    let sum = a * 100 + (advance_by_ten_call(a) + tripled(1))
    t |> equal(sum, 114)
    a = 1
    let with_arm = a * 100 + (advance_by_ten_call(a) + (yes ? tripled(1) : 0))
    t |> equal(with_arm, 114)
}

struct OrderPair {
    cell : OrderCell
    after : int
}

struct OrderItems {
    items : array<int>
    after : int
}

[try_inline]
def clear_items(var items : array<int>) : int {
    let had = length(items)
    items |> clear()
    return had
}

[test(description = "a literal copies or moves a struct or an array out of a variable, a dereference or an array element before a [try_inline] call in a later element writes it, alone or in a ternary arm")]
def test_literal_element_before_an_inlined_write(t : T?) {
    var cell = OrderCell(x = 1, y = 2)
    let pair = OrderPair(cell = cell, after = advance_cell(cell))
    t |> equal(pair.cell.x, 1)
    t |> equal(pair.after, 11)
    cell.x = 1
    let two = (cell, advance_cell(cell))
    t |> equal(two._0.x, 1)
    cell.x = 1
    let moved = OrderPair(cell <- cell, after = advance_cell(cell))
    t |> equal(moved.cell.x, 1)
    t |> equal(moved.after, 10)
    t |> equal(cell.y, 0)
    var items <- [1, 2, 3]
    let taken <- OrderItems(items <- items, after = clear_items(items))
    t |> equal(length(taken.items), 3)
    t |> equal(taken.after, 0)
    let yes = side("", 1) > 0
    cell.x = 1
    let in_arm = OrderPair(cell = cell, after = yes ? advance_cell(cell) : 0)
    t |> equal(in_arm.cell.x, 1)
    t |> equal(in_arm.after, 11)
    var pc = unsafe(addr(cell))
    cell.x = 1
    let pointee = OrderPair(cell = *pc, after = advance_cell(cell))
    t |> equal(pointee.cell.x, 1)
    var cells <- [OrderCell(x = 1)]
    let element = OrderPair(cell = cells[0], after = advance_cell(cells[0]))
    t |> equal(element.cell.x, 1)
    t |> equal(element.after, 11)
}

struct OrderNamed {
    cell : OrderCell
    name : string
}

struct OrderNested {
    cell : OrderCell
    pair : OrderPair
}

struct OrderFull {
    cell : OrderCell
    items : array<int>
    after : int
}

variant OrderShape {
    cell : OrderCell
    size : int
}

[inline]
def not_negative(x : int) : int {
    if (x < 0) {
        return 0
    }
    return x
}

[test(description = "a literal that copies a struct takes an [inline] call that writes nothing in a later element, directly, in a string, in a nested literal, after an array literal, before a moved array and before a call with an effect in its own element")]
def test_literal_element_before_a_quiet_inlined_call(t : T?) {
    let cells <- [OrderCell(x = 3, y = 1), OrderCell(x = -4, y = 2)]
    var total = 0
    for (cell in cells) {
        let pair = OrderPair(cell = cell, after = not_negative(cell.x))
        let two = (cell, not_negative(cell.x))
        let shaped = (OrderShape(cell = cell), cell, not_negative(cell.x))
        let named = OrderNamed(cell = cell, name = "n{not_negative(cell.x)}")
        let nested = OrderNested(cell = cell,
            pair = OrderPair(cell = cell, after = not_negative(cell.x)))
        total += pair.cell.x + pair.after + two._0.x + two._1 + shaped._1.x + shaped._2
        total += nested.cell.x + nested.pair.cell.x + nested.pair.after
        let full <- OrderFull(cell = cell, items <- [1, 2], after = not_negative(cell.x))
        total += full.cell.x + full.after + length(full.items)
        var tail <- [1, 2]
        let last <- OrderFull(cell = cell, after = not_negative(cell.x), items <- tail)
        total += last.cell.x + last.after + length(last.items)
        let mixed = OrderPair(cell = cell, after = not_negative(cell.x) + side("", 1))
        total += mixed.cell.x + mixed.after
        total += named.cell.x
        t |> equal(named.name, cell.x < 0 ? "n0" : "n3")
    }
    t |> equal(total, 22)
}

struct OrderStamped {
    id : int = next_step("s")
    cell : OrderCell
    after : int
}

[try_inline]
def step_times(x : int) : int {
    let step = g_step
    return step * x
}

[try_inline]
def count_items(items : array<int>) : int {
    let count = length(items)
    return count
}

[test(description = "a call that writes nothing still runs after a literal moved a variable out or ran a field initializer to its left")]
def test_quiet_call_after_a_literal_writes(t : T?) {
    var items <- [1, 2, 3]
    items |> push(4)
    let taken <- OrderItems(items <- items, after = count_items(items))
    t |> equal(length(taken.items), 4)
    t |> equal(taken.after, 0)
    var more <- [1, 2, 3]
    more |> push(4)
    let pair <- (items <- more, after = count_items(more))
    t |> equal(length(pair.items), 4)
    t |> equal(pair.after, 0)
    let cells <- [OrderCell(x = 3)]
    g_step = 1
    for (cell in cells) {
        let stamped = OrderStamped(cell = cell, after = step_times(cell.x))
        t |> equal(stamped.cell.x, 3)
        t |> equal(stamped.id, 2)
        t |> equal(stamped.after, 6)
    }
}

[test(description = "an assignment finds its element with the index it had before an inlined call on the right side changes the index")]
def test_destination_before_an_inlined_write(t : T?) {
    var cells = fixed_array(1, 2, 3)
    var at = 0
    cells[at] += move_index(at)
    t |> equal(cells[0], 2)
    t |> equal(cells[1], 2)
}

[inline]
def move_index(var at : int&) : int {
    at ++
    return at
}

[never_inline]
def no_items() : array<int> {
    var none : array<int>
    return <- none
}

[never_inline]
def size_and(items : array<int>; n : int) : int => length(items) * 100 + n

var g_borrowed : array<int>?

[test(description = "an array picked by ?? is still the caller's after a call to its right is inlined, with the pointer in a local and in a global")]
def test_borrowed_array_before_an_inlined_call(t : T?) {
    var list <- [1, 2, 3]
    let p = unsafe(addr(list))
    var a = 1
    t |> equal(size_and(p ?? no_items(), advance_by_ten(a)), 311)
    t |> equal(length(list), 3)
    g_borrowed = unsafe(addr(list))
    g_step = 1
    t |> equal(size_and(g_borrowed ?? no_items(), next_step("b")), 302)
    t |> equal(length(list), 3)
}

[inline]
def step_then_add(x : int) : int => next_step("s") + x

[test(description = "a division that panics to the left of an inlined call, or in its argument, stops the statement before the call has an effect")]
def test_panic_before_an_inlined_effect(t : T?) {
    let zero = side("", 0)
    g_step = 1
    var res = 0
    try {
        res = 10 / zero + next_step("p")
    } recover {
        res = -1
    }
    t |> equal(res, -1)
    t |> equal(g_step, 1)
    try {
        res = step_then_add(10 / zero)
    } recover {
        res = -2
    }
    t |> equal(res, -2)
    t |> equal(g_step, 1)
}

class OrderScale {
    scale : int
    def packed(a, b : int) : int => (a * 100 + b) * scale
}

[test(description = "a method call compiles and gets both values when an argument after a plain call is inlined")]
def test_method_with_an_inlined_argument(t : T?) {
    var scale = new OrderScale(scale = 2)
    var a = 1
    let packed = scale->packed(side("", 1), advance_by_ten(a))
    t |> equal(packed, 222)
    unsafe {
        delete scale
    }
}
