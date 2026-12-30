options gen2
options bound_check_elision
options rtti
options no_coverage
require dastest/testing_boost public
require daslib/ast
require daslib/ast_boost
require daslib/rtti

// Bound-check elision sets ExprAt.noBoundCheck (surfaced as atFlags.no_bound_check) on accesses
// proven in range; ast_simulate then emits the unchecked node. The result is identical either way,
// so correctness alone can't prove the pass fired — we inspect the flag on the optimized AST.

class AtFlagCounter : AstVisitor {
    total : int = 0
    elided : int = 0
    def override visitExprAt(var expr : ExprAt?) : ExpressionPtr {
        total++
        if (expr.atFlags.no_bound_check) {
            elided++
        }
        return expr
    }
}

// (elided, total) ExprAt count in the named (already optimized) function
def count_at(nm : string) : int2 {
    var res = int2(0, 0)
    compiling_module() |> for_each_function(nm) $(func) {
        var v = new AtFlagCounter()
        make_visitor(*v) $(adapter) {
            visit(func.body, adapter)
        }
        res += int2(v.elided, v.total)
        unsafe { delete v }
    }
    return res
}

// ===== targets: every access is provably in range -> all elided =====

[export] def target_const_fixed : int {
    var a : int[4]
    a[0] = 0; a[1] = 1; a[2] = 4; a[3] = 9
    return a[0] + a[2] + a[3]
}

[export] def target_induction_fixed : int {
    var a : int[8]
    var s = 0
    for (i in range(8)) { a[i] = i }
    for (i in range(0, 8)) { s += a[i] }
    return s
}

let ELISION_GLOBAL_COUNT = 8

[export] def target_induction_global_count : int {
    var a : int[8]
    var s = 0
    for (i in range(ELISION_GLOBAL_COUNT)) { a[i] = i }
    for (i in urange(8u)) { s += a[i] }
    for (i in urange64(0ul, 8ul)) { s += a[i] }
    return s
}

[export] def target_vector_const : float {
    let v = float4(1.0, 2.0, 3.0, 4.0)
    return v[0] + v[3]
}

[export] def target_dyn_length(x : array<int>) : int {
    var s = 0
    for (i in range(length(x))) { s += x[i] }   // nolint:PERF018 -- indexed access is the point (elision target)
    return s
}

[export] def target_guard_then(var a : array<int>; x : uint) {
    if (x < uint(length(a))) { a[x] = int(x) * 10 }
}

[export] def target_guard_early(var a : array<int>; x : uint) {
    if (x >= uint(length(a))) { return }
    a[x] = int(x) * 10
}

var g_index = 1u

[never_inline]
def move_index {
    g_index = 9u
}

[export] def target_local_across_a_call(x : uint) : int {
    let a : int[5]
    if (x >= 5u) return -1
    move_index()
    return a[x]
}

[export, never_inline] def target_widening_cast(x : uint) : int {
    let a : int[5]
    if (uint64(x) < 5ul) return a[x]
    return -1
}

[export, never_inline] def target_local_array_across_a_call : int {
    var x : array<int>
    x |> resize(4)
    var s = 0
    for (i in range(length(x))) {   // nolint:PERF018 -- the index is the point
        move_index()
        s += x[i]
    }
    return s
}

// manual override: not provable, but [hint(unsafe_range_check)] forces the mark (as the JIT does)
[export, hint(unsafe_range_check)] def target_hint(a : array<int>; i : int) : int => a[i]

// ===== targets: NOT provable -> nothing elided =====

// const index but the array length is unknown (dynamic) -> can't prove 3 < length
[export] def target_const_dyn(x : array<int>) : int => x[3]

// unconstrained index into a dynamic array
[export] def target_unprovable(x : array<int>; k : int) : int => x[k]

// the loop's length bound is killed because the body mutates the array
[export] def target_mutated(var x : array<int>) {
    for (i in range(length(x))) {
        x[i] = i
        x |> erase(0)
    }
}

[sideeffects]
def range(_from : int8; to : int8) : range => range(0, int(to) + 100)

[export] def target_user_range : int {
    let a : int[8]
    var s = 0
    for (i in range(int8(0), int8(4))) { s += a[i] }
    return s
}

var g_items : array<int>

[never_inline]
def drop_items {
    g_items |> clear()
}

[export, never_inline] def target_sign_changing_cast(u : uint) : int {
    let a : int[5]
    if (int(u) < 5) return a[u]
    return -1
}

[sideeffects]
def range(_from : int64; to : int) : range => range(0, to + 100)

[export] def target_user_range_to_a_length(x : array<int>) : int {
    var s = 0
    for (i in range(0l, length(x))) { s += x[i] }
    return s
}

struct Item {
    v : int
}

[sideeffects, never_inline]
def length(var _a : array<Item>) : int => 100

[export, never_inline] def target_user_length(var x : array<Item>) : int {
    var s = 0
    for (i in range(length(x))) { s += x[i].v }   // nolint:PERF018 -- the program's own length
    return s
}

[export, never_inline] def target_narrowing_cast(x : uint64) : int {
    let a : int[5]
    if (uint(x) < 5u) return a[x]
    return -1
}

[export, never_inline] def target_local_array_popped_in_the_loop : int {
    var x : array<int>
    x |> resize(4)
    var s = 0
    for (i in range(length(x))) {   // nolint:PERF018 -- the index is the point
        s += x[i]
        x |> pop()
    }
    return s
}

[export, never_inline] def target_local_array_cleared_under_the_guard(i : uint) : int {
    var x : array<int>
    x |> resize(4)
    if (i < uint(length(x))) {
        x |> clear()
        return x[i]
    }
    return -1
}

[export, never_inline] def target_global_array_changed_after_the_read : int {
    var s = 0
    for (i in range(length(g_items))) {   // nolint:PERF018 -- the index is the point
        s += g_items[i]
        drop_items()
    }
    return s
}

[export, never_inline] def target_argument_a_call_may_change(x : array<int>; i : uint) : int {
    if (i >= uint(length(x))) return -1
    drop_items()
    return x[i]
}

[export] def target_global_changed_by_a_call : int {
    let a : int[5]
    if (g_index >= 5u) return -1
    move_index()
    return a[g_index]
}

[export] def target_global_array_changed_by_a_call : int {
    var s = 0
    for (i in range(length(g_items))) {   // nolint:PERF018 -- the index is the point
        drop_items()
        s += g_items[i]
    }
    return s
}

[never_inline]
def run_it(step : block<() : void>) {
    invoke(step)
}

[export, never_inline] def target_captured_by_a_block : int {
    let a : int[5]
    var i = g_index
    var seen = -1
    let step <- $ { i = 9u; }
    if (i < 5u) {
        run_it(step)
        seen = a[i]
    }
    return seen
}

[export] def target_changed_by_a_block_argument(i : uint &; step : block<() : void>) : int {
    let a : int[5]
    if (i >= 5u) return -1
    invoke(step)
    return a[i]
}

[unsafe_operation, never_inline]
def same_variable(var x : uint&) : uint& {
    unsafe {
        return x
    }
}

[export, never_inline] def target_changed_through_a_reference : int {
    let a : int[5]
    var i = g_index
    var seen = -1
    var r & = unsafe(same_variable(i))
    if (i < 5u) {
        r = 9u
        seen = a[i]
    }
    return seen
}

[export, never_inline] def target_changed_through_a_pointer(first : bool) : int {
    let a : int[5]
    var i = g_index
    var other = g_index
    var seen = -1
    var p = first ? unsafe(addr(i)) : unsafe(addr(other))
    if (i < 5u) {
        *p = 9u
        seen = a[i]
    }
    return seen
}

[export] def target_two_reference_arguments(i : uint &; var j : uint &) : int {
    let a : int[5]
    if (i >= 5u) return -1
    j = 9u
    return a[i]
}

[export] def target_changed_by_an_iterator(var steps : iterator<int>) : int {
    let a : int[5]
    var s = 0
    if (g_index >= 5u) return -1
    for (_ in steps) { s += a[g_index] }
    return s
}

[export] def target_changed_by_the_last_step(var steps : iterator<int>) : int {
    let a : int[5]
    if (g_index >= 5u) return -1
    for (step in steps) {
        return step
    }
    return a[g_index]
}

[never_inline]
def drop_and_count : range {
    drop_items()
    return range(5)
}

[never_inline]
def pop_and_count(var x : array<int>) : range {
    x |> pop()
    return range(5)
}

[export] def target_global_array_changed_by_a_later_source : int {
    var s = 0
    for (i, j in range(length(g_items)), drop_and_count()) { s += g_items[i] * j }
    return s
}

[export] def target_array_changed_by_a_later_source(var x : array<int>) : int {
    var s = 0
    for (_, i, j in range(5), range(length(x)), pop_and_count(x)) { s += x[i] * j }
    return s
}

[export] def target_array_changed_by_an_earlier_source(var x : array<int>) : int {
    var s = 0
    for (j, i in pop_and_count(x), range(length(x))) { s += x[i] * j }
    return s
}

[never_inline]
def move_past_the_end(var x : uint&) : bool {
    x = 9u
    return true
}

[export] def target_changed_in_the_same_statement : int {
    let a : int[5]
    var i = g_index
    var seen = -1
    if (i < 5u) {
        seen = move_past_the_end(i) ? a[i] : -1
    }
    return seen
}

[test(description = "bound-check elision marks every index access proven in range - constant, induction, length-bounded, guarded, hinted - as unchecked, and none it cannot prove - by a program's own range, by a cast that changes the value, or after code that may change the index or the array")]
def test_elision_fired(t : T?) {
    ast_gc_guard() {
        // all-elided cases: elided == total, and there is at least one access
        for (nm in ["target_const_fixed", "target_induction_fixed", "target_vector_const",
                    "target_induction_global_count", "target_dyn_length", "target_guard_then",
                    "target_guard_early", "target_hint", "target_local_across_a_call",
                    "target_local_array_across_a_call", "target_widening_cast",
                    "target_array_changed_by_an_earlier_source"]) {
            t |> run("all accesses elided: {nm}") <| @(t : T?) {
                let r = count_at(nm)
                t |> success(r.y > 0, "{nm} has accesses ({r.y})")
                t |> equal(r.x, r.y)
            }
        }
        // not-provable cases: no access elided
        for (nm in ["target_const_dyn", "target_unprovable", "target_mutated", "target_user_range",
                    "target_user_range_to_a_length", "target_user_length",
                    "target_narrowing_cast", "target_local_array_popped_in_the_loop",
                    "target_local_array_cleared_under_the_guard",
                    "target_global_array_changed_after_the_read",
                    "target_argument_a_call_may_change", "target_sign_changing_cast",
                    "target_global_changed_by_a_call",
                    "target_global_array_changed_by_a_call", "target_captured_by_a_block",
                    "target_changed_by_a_block_argument",
                    "target_changed_through_a_reference", "target_changed_through_a_pointer",
                    "target_two_reference_arguments", "target_changed_by_an_iterator",
                    "target_changed_by_the_last_step",
                    "target_global_array_changed_by_a_later_source",
                    "target_array_changed_by_a_later_source",
                    "target_changed_in_the_same_statement"]) {
            t |> run("no access elided: {nm}") <| @(t : T?) {
                let r = count_at(nm)
                t |> success(r.y > 0, "{nm} has accesses ({r.y})")
                t |> equal(r.x, 0)
            }
        }
    }
}

// behavioral safety net: the elided path must compute the same values as the checked path
[test(description = "functions with elided bound checks compute the same values as the checked path, and a guarded out-of-range index writes nothing")]
def test_elision_behavior(t : T?) {
    t |> equal(target_const_fixed(), 0 + 4 + 9)
    t |> equal(target_induction_fixed(), 28)
    t |> equal(target_induction_global_count(), 56)
    t |> equal(target_vector_const(), 5.0)
    var d : array<int>
    d |> resize(5)
    for (i in range(5)) { d[i] = i * 2 }
    t |> equal(target_dyn_length(d), 0 + 2 + 4 + 6 + 8)
    var g : array<int>
    g |> resize(4)
    target_guard_then(g, 3u)
    target_guard_then(g, 100u)   // out of range: guarded, no write, no crash
    t |> equal(g[3], 30)
}
