options gen2
options rtti
options no_coverage

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost public
require strings
require daslib/strings_boost
require UnitTest
require _optimized_body_helper

// structural FIRED proof + behavioral safety net for automatic block inlining and
// invoke-of-literal devirtualization (src/ast/ast_inline.cpp): a direct call passing a
// block LITERAL argument splices the callee body (best-effort MAY contract - silent
// declines, never errors), and an invoke whose block resolves to a same-function
// literal splices the block body in place. The negative tests pin the decline gates:
// forwarded (non-literal) blocks and recursion stay regular calls.

var g_log : string = ""
var g_probe_pool : array<int>
var g_creatures : array<int>

def side(tag : string; v : int) : int {
    g_log += tag
    return v
}

def for_each_val(src : array<int>; blk : block<(v : int) : void>) {
    for (v in src) {
        invoke(blk, v)
    }
}

def transform_sum(src : array<int>; blk : block<(v : int) : int>) : int {
    var total = 0
    for (v in src) {
        total += invoke(blk, v)
    }
    return total
}

def chain_sum(src : array<int>; k : int; blk : block<(v : int) : int>) : int {
    // forwards the block down: the inner call inlines through on a later wave
    return transform_sum(src, blk) + k
}

def multi_exit(src : array<int>; blk : block<(v : int) : int>) : int {
    // early guard + loop tail: canonicalization synthesizes the else arm, both
    // returns are then terminal, and the splice stores them in place - no flag
    if (empty(src)) {
        return -1
    }
    var total = 0
    for (v in src) {
        total += invoke(blk, v)
    }
    return total
}

def guarded_first(src : array<int>; blk : block<(v : int) : int>) : int {
    // if/else-return pair: return canonicalization folds this to a single ternary
    // return at patch time, which makes it a valid splice callee
    if (empty(src)) {
        return -1
    }
    return invoke(blk, src[0])
}

def recursive_taker(n : int; blk : block<(v : int) : int>) : int {
    if (n <= 0) {
        return invoke(blk, 0)
    }
    return recursive_taker(n - 1, blk) + 1
}

def iter_sum(var src : iterator<int>; blk : block<(v : int) : int>) : int {
    // by-value-element iterator param: a generator argument is the same flavor
    var total = 0
    var v : int
    while (next(src, v)) {
        total += invoke(blk, v)
    }
    return total
}

def iter_sum_cref(var src : iterator<int const&>; blk : block<(v : int) : int>) : int {
    // element-const iterator param: an each() argument is element-mutable - a legal
    // call (variance), but the substitution would hand the optimizer a const view
    // of mutable storage (a soundness boundary, not registry debt), so the site declines
    var total = 0
    var v : int
    while (next(src, v)) {
        total += invoke(blk, v)
    }
    return total
}

struct LoHi {
    lo : int
    hi : int
}

def make_lohi(k : int; blk : block<(v : int) : int>) : LoHi {
    // struct (refType) result, copy return: splices through the manufactured
    // uninitialized result temp
    let v = invoke(blk, k)
    return LoHi(lo = v, hi = v * 10)
}

def doubled_of(src : array<int>; blk : block<(v : int) : int>) : array<int> {
    // array result, move return: the trailing `return <-` becomes a move into the temp.
    // deliberately a push loop, not a comprehension - the invoke must sit in a loop body
    var r : array<int>
    r |> reserve(length(src))
    for (v in src) {
        r |> push(invoke(blk, v))
    }
    return <- r
}

def clone_taker(n : int; blk : block<(data : array<uint8>) : void>) {
    // const block param + non-const local arg: the devirt substitution must keep the
    // param's const view (bind a const ref), or the literal's `pixels := m` - already
    // resolved to a ==const-flavored clone instance - re-types and hard-fails 30341
    var arr : array<uint8>
    arr |> resize(n)
    invoke(blk, arr)
    delete arr
}

typedef OptInt = tuple<_has : bool; _v : int>
typedef ResOptInt = tuple<_ok : bool; _v2 : OptInt; _err : string>

def inner_probe(k : int; blk : block<(v : int) : int>) : ResOptInt {
    var res : ResOptInt
    res._ok = invoke(blk, k) > 0
    res._v2._has = res._ok
    res._v2._v = k * 3
    res._err = "e"
    return <- res
}

def outer_probe(k : int; blk : block<(v : int) : int>) : OptInt {
    // the LITERAL interior call splices first, planting manufactured __inl0_* locals
    // in this body; splicing IT next must not let the rename map capture the new
    // site's synthesized result store (the interior temp has a DIFFERENT type here -
    // a captured store was error 30941 "can only move compatible type")
    var r <- inner_probe(k, $(x) => invoke(blk, x) + 1)
    if (!r._ok) {
        panic("unexpected")
    }
    return <- r._v2
}

def inner_same(k : int; blk : block<(v : int) : int>) : OptInt {
    var res : OptInt
    res._has = true
    res._v = invoke(blk, k) * 3
    return <- res
}

def outer_same(k : int; blk : block<(v : int) : int>) : OptInt {
    // same shape with MATCHING result types: a captured store compiled silently and
    // read the outer temp uninitialized - the behavioral check pins the values
    var r <- inner_same(k, $(x) => invoke(blk, x) + 1)
    if (!r._has) {
        panic("unexpected")
    }
    return <- r
}

[export]
def target_auto(src : array<int>) : int => src |> transform_sum() $(v) => v * v

[export]
def target_void_auto(src : array<int>) : int {
    var sum = 0
    src |> for_each_val() $(v) {
        sum += v
    }
    return sum
}

[export]
def target_chain(src : array<int>) : int => src |> chain_sum(100) $(v) => v + 1

[export]
def target_multi_exit(src : array<int>) : int => src |> multi_exit() $(v) => v * 3

[export]
def target_canonicalized(src : array<int>) : int => src |> guarded_first() $(v) => v * 3

[export]
def target_struct_result(k : int) : int {
    let p = make_lohi(k) $(v) => v + 1
    return p.lo + p.hi
}

[export]
def target_array_result(src : array<int>) : int {
    var doubled <- src |> doubled_of() $(v) => v * 2
    var sum = 0
    for (v in doubled) {
        sum += v
    }
    delete doubled
    return sum
}

[export]
def target_recursive(src : array<int>) : int => recursive_taker(length(src)) $(v) => v + 7

[export]
def target_impure_args(a, b : int) : int {
    // call-order evaluation of impure arguments must survive the splice
    return transform_sum([side("a", a), side("b", b)]) $(v) => v * 2
}

[export]
def target_flavor_match(n : int) : int {
    var gen <- generator<int> {
        for (i in range(n)) {
            yield i
        }
        return false
    }
    return iter_sum(gen) $(v) => v + 1
}

[export]
def target_flavor_mismatch(src : array<int>) : int => iter_sum_cref(unsafe(each(src))) $(v) => v + 1

[export]
def target_clone_from_param(n : int) : int {
    var pixels : array<uint8>
    clone_taker(n) $(m) {
        pixels := m
    }
    let l = length(pixels)
    delete pixels
    return l
}

[export]
def target_nested_res(k : int) : int {
    let o <- outer_probe(k) $(v) => v + 1
    return o._has ? o._v : -1
}

[export]
def target_nested_same(k : int) : int {
    let o <- outer_same(k) $(v) => v + 1
    return o._has ? o._v : -1
}

// a MUTABLE for-iterator reaching a const param through two splice levels: substituting
// it verbatim re-flavors every read in the body, and the ==const-locked locked_note it
// calls stops matching its own instance - 30341 at a call the author never wrote
[export]
def target_const_widened_arg() : float {
    var counted : array<int>
    clear(g_probe_pool)
    clear(g_creatures)
    push(g_creatures, 1)
    push(g_creatures, 2)
    var total = 0.0
    for (creatureNode in g_creatures) {
        total += locked_forward(creatureNode, counted)
    }
    return total + float(length(counted))
}

// a sink locked to the CONST flavor: only one instance can ever exist, so a
// substitution that widens the argument's constness has no overload to fall back to
def private locked_note(var counted : array<int>; value : int const ==const) {
    push(counted, value)
}

def private counted_has(var counted : array<int>; v : int) : bool {
    var found = false
    for (c in counted) {
        if (c == v) {
            found = true
        }
    }
    return found
}

def probe_comp(v : int; blk : block<(var comp : auto(TT)? ==const) : void>) : bool {
    push(g_probe_pool, v)
    var c : int? = unsafe(addr(g_probe_pool[length(g_probe_pool) - 1]))
    if (c == null) {
        return false
    }
    invoke(blk, unsafe(reinterpret<TT?>(c)))
    return true
}

// const by-value param: the body's locked_note call is TYPED against the const view
def private locked_once(node : int; var counted : array<int>) : float {
    var m = 0.0
    if (node > 0 && !counted_has(counted, node)) {
        probe_comp(node) $(var comp : int?) {
            m = float(*comp)
            locked_note(counted, node)
        }
    }
    return m
}

def private locked_forward(node : int; var counted : array<int>) : float {
    var m = 0.0
    if (!counted_has(counted, node) && node > 0) {
        m = locked_once(node, counted)
    }
    return m
}

def has(s, sub : string) : bool => find(s, sub, 0) >= 0

[test(description = "a call passing a block literal to a block-taking function splices the callee and devirtualizes the invoke, across multi-exit, struct-result and array-result shapes, and declines recursive callees and element-flavor changes")]
def test_auto_inline_fired(t : T?) {
    ast_gc_guard() {
        t |> run("block-literal call splices and devirtualizes") @(t : T?) {
            let b = body_of(t, "target_auto")
            t |> success(!has(b, "transform_sum("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("void block-literal call splices") @(t : T?) {
            let b = body_of(t, "target_void_auto")
            t |> success(!has(b, "for_each_val("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("forwarded block inlines through on later waves") @(t : T?) {
            let b = body_of(t, "target_chain")
            t |> success(!has(b, "chain_sum("), "outer call is gone: {b}")
            t |> success(!has(b, "transform_sum("), "forwarded call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("multi-exit callee splices with in-place stores") @(t : T?) {
            let b = body_of(t, "target_multi_exit")
            t |> success(!has(b, "multi_exit("), "call is gone: {b}")
            t |> success(!has(b, "_ret"), "terminal returns need no flag: {b}")
        }
        t |> run("if/else-return callee canonicalizes and splices") @(t : T?) {
            let b = body_of(t, "target_canonicalized")
            t |> success(!has(b, "guarded_first("), "call is gone: {b}")
        }
        t |> run("struct-result callee splices through the result temp") @(t : T?) {
            let b = body_of(t, "target_struct_result")
            t |> success(!has(b, "make_lohi("), "call is gone: {b}")
        }
        t |> run("array-result callee splices, move return preserved") @(t : T?) {
            let b = body_of(t, "target_array_result")
            t |> success(!has(b, "doubled_of("), "call is gone: {b}")
            t |> success(!has(b, "invoke("), "invoke devirtualized: {b}")
        }
        t |> run("recursive callee declines") @(t : T?) {
            let b = body_of(t, "target_recursive")
            t |> success(has(b, "recursive_taker("), "call stays regular: {b}")
        }
        t |> run("matching element flavor splices") @(t : T?) {
            let b = body_of(t, "target_flavor_match")
            t |> success(!has(b, "iter_sum("), "call is gone: {b}")
        }
        t |> run("element flavor change declines") @(t : T?) {
            let b = body_of(t, "target_flavor_mismatch")
            t |> success(has(b, "iter_sum_cref("), "call stays regular: {b}")
        }
        t |> run("const-view-preserving substitution keeps := splice-safe") @(t : T?) {
            let b = body_of(t, "target_clone_from_param")
            t |> success(!has(b, "clone_taker("), "call is gone: {b}")
        }
        t |> run("const-widened by-value argument binds a temp, not a substitution") @(t : T?) {
            let b = body_of(t, "target_const_widened_arg")
            t |> success(!has(b, "locked_forward("), "outer call is gone: {b}")
            t |> success(!has(b, "locked_once("), "interior call is gone: {b}")
            // the mutable iterator must NOT reach the spliced body verbatim - it binds
            // a const temp, which is what keeps the locked instance matching
            t |> success(!has(b, "locked_note(counted,creatureNode)"),
                "mutable iterator did not substitute verbatim: {b}")
        }
        t |> run("callee with interior splice splices again without capture") @(t : T?) {
            let b = body_of(t, "target_nested_res")
            t |> success(!has(b, "outer_probe("), "outer call is gone: {b}")
            t |> success(!has(b, "inner_probe("), "interior call is gone: {b}")
            let b2 = body_of(t, "target_nested_same")
            t |> success(!has(b2, "outer_same("), "outer call is gone: {b2}")
            t |> success(!has(b2, "inner_same("), "interior call is gone: {b2}")
        }
    }
}

[test(description = "auto-inlined block-literal calls compute the same values as the calls and evaluate impure arguments once, in call order")]
def test_auto_inline_behavior(t : T?) {
    t |> run("iterator argument borrowing a temporary keeps call-scoped storage alive") @(t : T?) {
        // devirt/auto splices decline composed iterator arguments: an arg temp would
        // shrink the borrowed temporary's lifetime to the temp's own statement and
        // the spliced body would iterate freed memory (latent in v1's devirt too)
        let r <- invoke($(var it : iterator<int&>) : array<int> {
            var buf : array<int>  // nolint:STYLE027 - the loop body shape is what auto-inline is tested on
            for (x in it) {
                buf |> push(x * 2)
            }
            return <- buf
        }, unsafe(each([5, 3, 8, 1])))
        t |> equal(4, length(r))
        t |> equal(10, r[0])
        t |> equal(2, r[3])
    }
    t |> run("values preserved") @(t : T?) {
        let src <- [1, 2, 3, 4]
        t |> equal(target_auto(src), 30)
        t |> equal(target_void_auto(src), 10)
        t |> equal(target_chain(src), 114)
        t |> equal(target_multi_exit(src), 30)
        t |> equal(target_canonicalized(src), 3)
        t |> equal(target_struct_result(4), 55)
        t |> equal(target_array_result(src), 20)
        let none : array<int>
        t |> equal(target_multi_exit(none), -1)
        t |> equal(target_canonicalized(none), -1)
        t |> equal(target_array_result(none), 0)
        t |> equal(target_recursive(src), 11)
        t |> equal(target_flavor_match(4), 10)
        t |> equal(target_flavor_mismatch(src), 14)
        t |> equal(target_nested_res(5), 15)
        t |> equal(target_nested_same(4), 18)
        t |> equal(target_clone_from_param(4), 4)
        t |> equal(target_const_widened_arg(), 5.0)
    }
    t |> run("impure arguments evaluate once in call order") @(t : T?) {
        g_log = ""
        t |> equal(target_impure_args(3, 4), 14)
        t |> equal(g_log, "ab")
    }
}

[never_inline]  // keep the probe anchor itself out of the heuristic tier
def target_never_inline_block() : int {
    return transform_sum([1, 2, 3]) $ [never_inline] (v : int) : int {
        return v * 10
    }
}

[export, sideeffects]
def target_swap_library(var a, b : int) : int {
    swap(a, b)
    return a * 10 + b
}

[test(description = "the library's swap is spliced where it is called: the call is gone from the caller's body, and the two values change places")]
def test_library_swap_splices(t : T?) {
    ast_gc_guard() {
        t |> run("swap of two whole numbers") @(t : T?) {
            let b = body_of(t, "target_swap_library")
            t |> success(!has(b, "`swap`"), "the call is gone: {b}")
            t |> equal(target_swap_library(3, 4), 43)
        }
    }
}

[test(description = "a [never_inline] block literal keeps its invoke even though the block-taking callee still inlines")]
def test_never_inline_block(t : T?) {
    ast_gc_guard() {
        t |> run("[never_inline] block declines invoke-block inlining") @(t : T?) {
            let b = body_of(t, "target_never_inline_block")
            t |> success(!has(b, "transform_sum("), "the function still inlines: {b}")
            t |> success(has(b, "invoke("), "the block stays an invoke: {b}")
        }
    }
    t |> run("values preserved") @(t : T?) {
        t |> equal(target_never_inline_block(), 60)
    }
}

[never_inline]
def target_annotated_block() : int {
    return transform_sum([1, 2, 3]) $ [block_ann_data] (v : int) : int {
        return v * 10
    }
}

[test(description = "a block literal carrying any annotation keeps its invoke, so the annotation's call-site semantics are not spliced away")]
def test_annotated_block_declines_inline(t : T?) {
    ast_gc_guard() {
        t |> run("[block_ann_data] block declines invoke-block inlining") @(t : T?) {
            let b = body_of(t, "target_annotated_block")
            t |> success(!has(b, "transform_sum("), "the function still inlines: {b}")
            t |> success(has(b, "invoke("), "the annotated block stays an invoke: {b}")
            t |> success(has(b, "block_ann_data"), "the annotation survives on the block: {b}")
        }
    }
    t |> run("values preserved") @(t : T?) {
        t |> equal(target_annotated_block(), 60)
    }
}

struct LocalCell {
    tag : int
    value : int64
}

def local_value(var c : LocalCell) : int64& {
    unsafe {
        return *addr<int64?>(c.value)
    }
}

def picked_value(var c : LocalCell; _bump : int) : int64& {
    unsafe {
        return *addr<int64?>(c.value)
    }
}

def asserted_value(var c : LocalCell) : int64& {
    static_assert(typeinfo sizeof(type<LocalCell>) >= 8, "the cell holds an int64")
    unsafe {
        return *addr<int64?>(c.value)
    }
}

[inline, counted]
def counted_value(var c : LocalCell) : int64& {
    unsafe {
        return *addr<int64?>(c.value)
    }
}

[never_inline]
def bump_counter(var n : int&) : int {
    n++
    return n
}

[export]
def target_forward_local(var c : LocalCell; k : int64) : int64 {
    local_value(c) = k
    local_value(c) += 2l
    return local_value(c)
}

struct CellHolder {
    tag : int
    cell : LocalCell
}

[export]
def target_forward_field(var h : CellHolder; var cells : array<LocalCell>; k : int64) : int64 {
    local_value(h.cell) = k
    local_value(h.cell) += 2l
    local_value(cells[1]) = local_value(h.cell) + 1l
    return local_value(h.cell) + local_value(cells[1])
}

[export]
def target_forward_module(var c : ForwardCell; k : int64) : int64 {
    cell_value(c) = k
    cell_value(c) += 2l
    return cell_value(c)
}

[export]
def target_forward_plain_module(var c : ForwardCell; k : int64) : int64 {
    plain_cell_value(c) = k
    return plain_cell_value(c)
}

[export]
def target_forward_asserted(var c : LocalCell; k : int64) : int64 {
    asserted_value(c) = k
    return asserted_value(c)
}

[export]
def target_forward_counted(var c : LocalCell; k : int64) : int64 {
    counted_value(c) = k
    return counted_value(c)
}

[export]
def target_forward_declined(var c : LocalCell; var n : int&) : int64 {
    picked_value(c, bump_counter(n)) = 9l
    return c.value
}

[test(description = "a function whose body only forwards a parameter splices as an expression with a reference result: in its own module on its own, with a field or an element as its argument, and from another module when it is [inline]; without [inline] a call from another module stays a call, and so does a site where another argument needs a local")]
def test_forwarding_body_splices(t : T?) {
    ast_gc_guard() {
        t |> run("a reference result grafts in the same module") @(t : T?) {
            let b = body_of(t, "target_forward_local")
            t |> success(!has(b, "local_value("), "calls are gone: {b}")
            var c : LocalCell
            t |> equal(target_forward_local(c, 5l), 7l)
            t |> equal(c.value, 7l)
        }
        t |> run("an argument that is a field or an element substitutes") @(t : T?) {
            let b = body_of(t, "target_forward_field")
            t |> success(!has(b, "local_value("), "calls are gone: {b}")
            var h : CellHolder
            var cells : array<LocalCell>
            cells |> resize(3)
            t |> equal(target_forward_field(h, cells, 5l), 15l)
            t |> equal(h.cell.value, 7l)
            t |> equal(cells[1].value, 8l)
        }
        t |> run("an [inline] callee of another module grafts") @(t : T?) {
            let b = body_of(t, "target_forward_module")
            t |> success(!has(b, "cell_value("), "calls are gone: {b}")
            var c : ForwardCell
            t |> equal(target_forward_module(c, 5l), 7l)
            t |> equal(c.value, 7l)
        }
        t |> run("a callee of another module without [inline] stays a call") @(t : T?) {
            let b = body_of(t, "target_forward_plain_module")
            t |> success(has(b, "plain_cell_value("), "the calls stay: {b}")
            var c : ForwardCell
            t |> equal(target_forward_plain_module(c, 5l), 5l)
        }
        t |> run("a static_assert that held ahead of the return is passed") @(t : T?) {
            let b = body_of(t, "target_forward_asserted")
            t |> success(!has(b, "asserted_value("), "calls are gone: {b}")
            var c : LocalCell
            t |> equal(target_forward_asserted(c, 5l), 5l)
        }
        t |> run("a body a pass put a generated statement in stays a call") @(t : T?) {
            let b = body_of(t, "target_forward_counted")
            t |> success(has(b, "counted_value("), "the calls stay: {b}")
            var c : LocalCell
            let before = generated_hits()
            t |> equal(target_forward_counted(c, 5l), 5l)
            t |> equal(generated_hits() - before, 2, "the generated statement ran at each call")
        }
        t |> run("an argument that binds a local keeps the call") @(t : T?) {
            let b = body_of(t, "target_forward_declined")
            t |> success(has(b, "picked_value("), "the call stays: {b}")
            var c : LocalCell
            var n = 0
            t |> equal(target_forward_declined(c, n), 9l)
            t |> equal(n, 1)
        }
    }
}

def private block_literal_sites_source(sites : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\ndef heavy(n : int; blk : block<(v : int) : int>) : int \{\n")
        w |> write("    var buf : int[200]\n    buf[n % 200] = n\n")
        w |> write("    return invoke(blk, buf[0])\n\}\n")
        w |> write("[export]\ndef main \{\n    var s = 0\n")
        for (i in range(sites)) {
            w |> write("    s += heavy({i}) $(v) => v + {i}\n")
        }
        w |> write("    print(\"\{s\}\\n\")\n\}\n")
    }
}

[test(description = "24 block-literal call sites in one caller splice in as many inline rounds as four: no per-round frame budget holds them back")]
def test_block_literal_sites_inline_in_one_round(t : T?) {
    t |> equal(optimizer_log_lines(t, "block_sites_4", block_literal_sites_source(4), "INLINE: "),
        optimizer_log_lines(t, "block_sites_24", block_literal_sites_source(24), "INLINE: "))
}

[test(description = "24 inlined calls of a callee with an 800-byte local leave the caller's frame as big as 4 do: the stack allocator gives each splice the slots of the one before")]
def test_spliced_locals_share_the_frame(t : T?) {
    t |> equal(compiled_frame_of(t, "frame_4", block_literal_sites_source(4), "main"),
        compiled_frame_of(t, "frame_24", block_literal_sites_source(24), "main"))
}

def private scoped_calls_source(calls : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\nvar g_seed = 3\ndef plain(n : int) : int \{\n")
        w |> write("    var buf : int[100]\n    buf[n % 100] = n\n    return buf[0] + 1\n\}\n")
        w |> write("[export]\ndef main \{\n    var s = 0\n    let k = g_seed\n")
        for (i in range(calls)) {
            w |> write("    s += plain(k + {i})\n")
        }
        w |> write("    print(\"\{s\}\\n\")\n\}\n")
    }
}

[test(description = "24 calls of a callee with a 400-byte local splice into one caller with as few declines as 4: no per-round frame budget holds them back")]
def test_scoped_splices_do_not_count_against_the_frame(t : T?) {
    t |> equal(optimizer_log_lines(t, "scoped_4", scoped_calls_source(4), "AUTO-INLINE DECLINED"),
        optimizer_log_lines(t, "scoped_24", scoped_calls_source(24), "AUTO-INLINE DECLINED"))
}

def private guarded_callee_source(guards : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\n")
        w |> write("def private guarded(src : int[1]; blk : block<(v : int) : int>) : int \{\n")
        for (i in range(guards)) {
            w |> write("    if (src[0] == {i}) \{\n        return -{i}\n    \}\n")
        }
        w |> write("    return invoke(blk, src[0])\n\}\n")
        w |> write("def target(src : int[1]) : int => src |> guarded() $(v) => v * 3\n")
        w |> write("[export]\ndef main \{\n    var src : int[1]\n    src[0] = 100\n")
        w |> write("    print(\"\{target(src)\}\\n\")\n\}\n")
    }
}

[test(description = "a block-literal call into a callee with 12 guard returns inlines in as many rounds as one with 2: the nested ternary around the call lowers in one step")]
def test_nested_ternary_lowers_in_one_round(t : T?) {
    t |> equal(optimizer_log_lines(t, "guarded_2", guarded_callee_source(2), "INLINE: "),
        optimizer_log_lines(t, "guarded_12", guarded_callee_source(12), "INLINE: "))
}

def private big_block_callee_source(stmts : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\nvar g = 0\n")
        w |> write("def big(n : int; blk : block<(v : int) : int>) : int \{\n")
        for (i in range(stmts)) {
            w |> write("    g += n * {i + 1}\n")
        }
        w |> write("    return invoke(blk, g)\n\}\n")
        w |> write("[export]\ndef main \{\n    let s = big(3) $(v) => v + 1\n")
        w |> write("    print(\"\{s\}\\n\")\n\}\n")
    }
}

[test(description = "a block-literal call site splices a small callee, and leaves a callee far over the auto-inline budget a call")]
def test_block_literal_callee_size_cap(t : T?) {
    let small = compiled_body_of(t, "big_block_4", big_block_callee_source(4), "main")
    t |> success(!has(small, "big("), "small callee splices: {small}")
    let large = compiled_body_of(t, "big_block_400", big_block_callee_source(400), "main")
    t |> success(has(large, "big("), "large callee stays a call: {large}")
}

def private repeated_invoke_source(invokes, stmts : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\nvar g = 0\ndef many(blk : block<(v : int) : void>) \{\n")
        for (i in range(invokes)) {
            w |> write("    invoke(blk, {i})\n")
        }
        w |> write("\}\n[export]\ndef main \{\n    many() $(v) \{\n")
        for (_i in range(stmts)) {
            w |> write("        g += v * 7777\n")
        }
        w |> write("    \}\n    print(\"\{g\}\\n\")\n\}\n")
    }
}

[test(description = "a block literal invoked from several sites splices into each of them while the copies stay small, and stays a block once they would not")]
def test_repeated_invoke_size_cap(t : T?) {
    let small = compiled_body_of(t, "repeated_small", repeated_invoke_source(3, 2), "main")
    t |> equal(length(split(small, "g += ")) - 1, 6,
        "3 invokes of a 2-statement block splice: {small}")
    let large = compiled_body_of(t, "repeated_large", repeated_invoke_source(20, 40), "main")
    t |> success(length(split(large, "g += ")) - 1 <= 40,
        "20 invokes of a 40-statement block do not: {large}")
}

def private call_chain_source(depth : int) : string {
    return build_string() $(w) {
        w |> write("options gen2\ndef f0(x : int) : int \{\n    return x + 1\n\}\n")
        for (i in range(1, depth)) {
            w |> write("def f{i}(x : int) : int \{\n    return f{i - 1}(x) + {i * 7}\n\}\n")
        }
        w |> write("[export]\ndef main \{\n    print(\"\{f{depth - 1}(3)\}\\n\")\n\}\n")
    }
}

[test(description = "a chain of 60 small functions, each calling the one before, splices only while the callee is still inside the auto-inline budget: the last body does not carry the whole chain")]
def test_call_chain_splice_stops_at_the_budget(t : T?) {
    let body = compiled_body_of(t, "call_chain_60", call_chain_source(60), "f59")
    let adds = length(split(body, " + ")) - 1
    t |> success(adds < 40, "{adds} additions spliced into f59: {body}")
}

def private collecting_source() : string {
    return build_string() $(w) {
        w |> write("options gen2\nstruct Named \{\n    name : string\n\}\n")
        w |> write("[never_inline]\ndef named(n : int) => Named(name = \"named \{n\}\")\n")
        w |> write("def operator +(a, b : Named) : int => length(a.name) + length(b.name)\n")
        w |> write("def twice(a, _b : string) : int => length(a) + length(a)\n")
        w |> write("[never_inline]\ndef sweep \{\n    unsafe(heap_collect(true, false))\n\}\n")
        w |> write("[never_inline]\ndef late_name(n : int) : string \{\n    sweep()\n")
        w |> write("    return \"name \{n\}\"\n\}\n")
        w |> write("[export]\ndef by_call(n : int) : int \{\n")
        w |> write("    return twice(\"day \{n\}\", late_name(n))\n\}\n")
        w |> write("[export]\ndef by_invoke(n : int) : int \{\n    let namer = @@late_name\n")
        w |> write("    sweep()\n    return twice(\"day \{n\}\", invoke(namer, n))\n\}\n")
        w |> write("[export]\ndef by_operator(n : int) : int \{\n    sweep()\n")
        w |> write("    return named(n) + named(n + 1)\n\}\n")
    }
}

[test(description = "in a function that can collect the heap a call splices when one of its own arguments can collect, through a call or an invoke: the arguments before it need a local the collector sees; an operator whose operands cannot collect stays a call")]
def test_argument_that_collects(t : T?) {
    let by_call = compiled_body_of(t, "collecting", collecting_source(), "by_call")
    t |> success(!has(by_call, "twice("), "an argument calls a collecting function: {by_call}")
    let by_invoke = compiled_body_of(t, "collecting", collecting_source(), "by_invoke")
    t |> success(!has(by_invoke, "twice("), "an argument is an invoke: {by_invoke}")
    let by_operator = compiled_body_of(t, "collecting", collecting_source(), "by_operator")
    t |> success(has(by_operator, "+ named("), "no operand collects: {by_operator}")
}

def private while_scope_source() : string {
    return build_string() $(w) {
        w |> write("options gen2\nstruct Box \{\n    v : int\n\}\n")
        w |> write("def finalize(var b : Box) \{\n    b.v = 0\n\}\n")
        w |> write("[inline]\ndef has_more(var n : int&) : bool \{\n")
        w |> write("    if (n <= 0) \{\n        return false\n    \}\n")
        w |> write("    n--\n    return true\n\}\n")
        w |> write("[never_inline]\ndef drain(n : int) : int \{\n")
        w |> write("    var left = n\n    var total = 0\n")
        w |> write("    while (has_more(left)) \{\n")
        w |> write("        if (left == 100) \{\n            continue\n        \}\n")
        w |> write("        var inscope seen = Box(v = left)\n")
        w |> write("        total += seen.v\n    \}\n    return total\n\}\n")
        w |> write("var g = 3\n[export]\ndef main \{\n    print(\"\{drain(g)\}\\n\")\n\}\n")
    }
}

def private indent_of(body, marker : string) : int {
    for (ln in split(body, "\n")) {
        if (find(ln, marker) >= 0) {
            return length(ln) - length(strip_left(ln))
        }
    }
    return -1
}

[test(description = "a while condition that splices breaks before the old body's scope: that scope's finally does not run on the break")]
def test_while_condition_splice_keeps_body_scope(t : T?) {
    let body = compiled_body_of(t, "while_scope", while_scope_source(), "drain")
    let head = indent_of(body, "while ( true )")
    let scope = indent_of(body, "\} finally \{")
    t |> success(head >= 0 && scope > head, "the finally sits inside the loop body: {body}")
}

struct RaiseNode {
    x : int
}

[never_inline]
def always_five(_a : int) : int => 5

[inline]
def second_of(_a, b : int) : int => b

[inline]
def pick_if(a : int; use : bool) : int => use ? a : 0

[inline]
def early_out(a : int; stop : bool) : int {
    if (stop) {
        return 0
    }
    return a
}

[inline]
def sum_or_stop(items : array<int>; stop : bool) : int {
    if (stop) {
        return 0
    }
    var total = 0
    for (item in items) {
        total += item
    }
    return total
}

[inline]
def sum_if(items : array<int>; use : bool) : int {
    var total = 0
    if (use) {
        for (item in items) {
            total += item
        }
    }
    return total
}

def panics(blk : block<() : void>) : bool => !empty(panic_text(blk))

[test(description = "an out-of-range index or a null dereference still panics when its value is unused in the argument of a constant function, and an index does in an argument the inlined callee ignores or reads on one path, in a literal whose loop the callee skips, and in the source of an empty loop")]
def test_unused_value_still_panics(t : T?) {
    let cells <- [1, 2, 3]
    var i = 10
    let node : RaiseNode?
    var got = 0
    t |> success(panics() $ { got = always_five(cells[i]); }, "index, constant callee")
    t |> success(is_aot_function(@@always_five) || panics() $ { got = always_five(node.x); },
        "null, constant callee")
    t |> success(panics() $ { got = second_of(cells[i], 1); }, "ignored argument")
    t |> success(panics() $ { got = pick_if(cells[i], false); }, "argument read in one arm")
    t |> success(panics() $ { got = early_out(cells[i], true); }, "argument read after a return")
    t |> success(panics() $ { got = sum_or_stop([cells[i], 5], true); },
        "literal looped after a return")
    t |> success(panics() $ { got = sum_if([cells[i], 5], false); }, "literal looped in one arm")
    t |> success(panics() $ {
        for (_ in range(cells[i])) {
            pass
        }
    }, "source of an empty loop")
    i = 1
    t |> success(!panics() $ {
        got = second_of(cells[i], 1) + pick_if(cells[i], true)
        got += sum_or_stop([cells[i], 5], false)
    }, "in range")
    t |> equal(got, 10)
}

var g_stamps = 0

[never_inline]
def next_stamp() : int {
    g_stamps ++
    return g_stamps
}

struct StampedCell {
    id : int = next_stamp()
    x : int
}

struct RatioCell {
    ratio : int = 10 / g_stamps
    x : int
}

struct ListHolder {
    items : array<int>
}

variant ListOrCount {
    items : array<int>
    count : int
}

[never_inline]
def list_size(holder : ListHolder) : int => length(holder.items)

[never_inline]
def named_size(pair : tuple<items : array<int>; n : int>) : int => length(pair.items)

[never_inline]
def holds_list(either : ListOrCount) : bool => either is items

[never_inline]
def ratio_x(cell : RatioCell) : int => cell.x

[test(description = "an unused literal, and an unused call that takes one, still empties the array an element moves out of a variable and still runs the field initializers, with their effects and panics")]
def test_unused_literal_keeps_its_effects(t : T?) {
    var alone <- [1, 2, 3]
    let _holder <- ListHolder(items <- alone)
    t |> equal(length(alone), 0, "literal alone")
    var in_struct <- [1, 2, 3]
    let _size = list_size(ListHolder(items <- in_struct))
    t |> equal(length(in_struct), 0, "struct")
    var in_tuple <- [1, 2, 3]
    let _named = named_size((items <- in_tuple, n = 1))
    t |> equal(length(in_tuple), 0, "tuple")
    var in_variant <- [1, 2, 3]
    let _held = holds_list(ListOrCount(items <- in_variant))
    t |> equal(length(in_variant), 0, "variant")
    g_stamps = 0
    let _stamped = StampedCell(x = 1)
    t |> equal(g_stamps, 1, "field initializer")
    g_stamps = 0
    t |> success(panics() $ { let _x = ratio_x(RatioCell(x = 1)); }, "field initializer panics")
}
