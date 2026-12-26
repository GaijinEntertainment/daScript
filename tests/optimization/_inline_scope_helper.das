// Cross-module callees whose bodies use THIS module's private
// symbols. The splice gate used to refuse them ("body uses private
// symbol"); they now splice under a generated `with (module
// _inline_scope_helper)` wrapper (optimization_inline). secret_bias
// is a `var` so the private reference survives constant folding.
// `_`-prefix keeps dastest from running this file.
options gen2

module _inline_scope_helper public

require _inline_unsafe_helper

var private secret_bias = 7

[never_inline]
def private hidden_boost(x : int) : int => x + secret_bias

// same name as the caller's global: the mirror-rule collision probe.
// private, so the CALLER's unqualified g_shared stays unambiguous;
// inside the generated scope wrapper the body's read resolves here
// regardless (the enclosing module is not visible there)
var private g_shared = 100

[inline]
def scoped_add(a, b : int) : int => hidden_boost(a) + hidden_boost(b)

[inline]
def picked_steps(a : auto(TT); on : bool) : TT => (on ? steps_of(a) : 0) + secret_bias

[inline]
def picked_steps_of_int(a : int; on : bool) : int => (on ? steps_of(a) : 0) + secret_bias

[try_inline]
def try_biased_total(n : int) : int {
    var total = secret_bias
    for (i in range(n)) {
        total += i * i
    }
    return total
}

struct TryPoint {
    at : float3
}

variant TryShape {
    at : float3
    size : float
}

[try_inline]
def try_point_field(p : TryPoint const&) : float3 => p.at + float3(float(secret_bias))

[try_inline]
def try_point_element(ps : array<float3>) : float3 => ps[0] + float3(float(secret_bias))

[try_inline]
def try_point_variant(s : TryShape const&) : float3 => s as at + float3(float(secret_bias))

[try_inline]
def try_point_swizzle(p : float4 const&) : float3 => p.xyz + float3(float(secret_bias))

[never_inline]
def biased_value(a : int) : int => a + secret_bias

[try_inline]
def try_dispatched(a : int) : int => _::biased_value(a) + 1

struct ScopedCell {
    v : int
}

def scoped_adapt(a : auto(TT)) : int {
    let cell = new ScopedCell(v = 1)
    return cell.v + _::adapt_value(a)
}

var g_scoped_base = 1000

[inline]
def scoped_over_base(v : int) : int => v + g_scoped_base

[never_inline]
def same_named(v : int) : int => v * 100

[inline]
def scoped_same_named(v : int) : int => same_named(v)

[inline]
def scoped_pick(v : int) : int {
    // multi-return shape rides the same wrapped splice (flag tier + scope
    // wrap compose)
    if (v > 0) {
        return hidden_boost(v)
    }
    return -hidden_boost(-v)
}

[inline]
def scoped_echo(a : int) : int {
    // reads the substituted argument AND this module's g_shared: the arg
    // binds a temp outside the wrap, so a caller global passed as `a`
    // keeps the caller's value even though this module has a same-named
    // global
    return hidden_boost(a * 1000 + g_shared) - secret_bias
}

def scoped_filter_sum(src : array<int>; blk : block<(v : int) : bool>) : int {
    // auto tier (block-literal argument at the call site), private use in
    // the body
    var total = 0
    for (v in src) {
        if (invoke(blk, v)) {
            total += hidden_boost(v)
        }
    }
    return total
}

def with_auto_inline_visibility_root(blk : block<(root : string) : void>) {
    let root = auto_inline_visibility_root()
    invoke(blk, root)
}

def with_auto_inline_visibility_value(blk : block<(value : int) : void>) {
    invoke(blk, auto_inline_visibility_value)
}

def with_auto_inline_visibility_private(blk : block<(value : int) : void>) {
    with (module _inline_unsafe_helper) {
        invoke(blk, auto_inline_visibility_private_value)
    }
}

[inline]
def must_inline_visibility_root() : string => auto_inline_visibility_root()
