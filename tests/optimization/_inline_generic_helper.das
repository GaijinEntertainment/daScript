options gen2

module _inline_generic_helper public

require _inline_scope_helper

[never_inline]
def private tiny_scale_helper(x : int) : int => x + 3

def small_boost(x : int) : int => x + 1

def public gscale(a : auto(TT); k : TT) : TT =>
    tiny_scale_helper(small_boost(a)) * k

def private gstep(a : auto(TT)) : TT => a + TT(2)

def public gbiased_steps(a : auto(TT)) : TT {
    var total = TT(0)
    for (i in range(2)) {
        total += _::biased_step(a) + TT(i)
    }
    return total
}

def public gscale_steps(a : auto(TT); k : TT) : TT {
    var res = k
    for (i in range(int(k))) {
        res += gstep(a) * TT(i)
    }
    return res
}

def with_auto_inline_visibility_mid(blk : block<(root : string) : void>) {
    with_auto_inline_visibility_root() $(root) {
        invoke(blk, root)
    }
}

def with_auto_inline_visibility_value_mid(
                                          blk : block<(value : int) : void>
                                          ) {
    with_auto_inline_visibility_value() $(value) {
        invoke(blk, value)
    }
}

def with_auto_inline_visibility_private_mid(
                                            blk : block<(value : int) : void>
                                            ) {
    with_auto_inline_visibility_private() $(value) {
        invoke(blk, value)
    }
}

def public gloop_sum(a : auto(TT)) : TT {
    var s = a
    for (i in range(4)) {
        s += TT(i)
    }
    return s
}

var private g_factor = 1

def private gone_step(a : auto(TT)) : TT => a + TT(2)

def private gone_with_its_caller(a : auto(TT)) : TT => a * TT(4)

def private gone_outer(a : auto(TT)) : TT => gone_with_its_caller(a) * TT(g_factor)

def public all_gone_steps(v : int) : int => gone_step(v) * 3 + gone_outer(v)

[never_inline]
def private gone_with_a_gone_body(a : auto(TT)) : TT => a * TT(5) * TT(g_factor)

def private gone_chain(a : auto(TT); on : bool) : TT => on ? gone_with_a_gone_body(a) : a

def public all_gone_chain(v : int) : int => gone_chain(v, false)

[export]
def private kept_by_export(a : auto(TT)) : TT => a + TT(g_factor)

def public all_exported_steps(v : int) : int => kept_by_export(v)

[never_inline]
def private kept_by_plain_field(a : auto(TT)) : TT => a * TT(9) * TT(g_factor)

[no_default_initializer]
struct PlainInstanceKeeper {
    value : int = kept_by_plain_field(5)
}

[never_inline]
def private kept_by_field(a : auto(TT)) : TT => a * TT(6) * TT(g_factor)

struct InstanceKeeper {
    value : int = kept_by_field(5)
}

[never_inline]
def public kept_by_default(a : auto(TT)) : TT => a * TT(7) * TT(g_factor)

def public with_kept_default(a : int = kept_by_default(4)) : int => a

[never_inline]
def private kept_by_kept_caller(a : auto(TT)) : TT => a * TT(8) * TT(g_factor)

[never_inline]
def private kept_by_address(a : auto(TT)) : TT => kept_by_kept_caller(a) + TT(1)

def public address_of_kept() : function<(a : int) : int> => @@ < (a : int) : int > kept_by_address

def public bump_factor(by : int) {
    g_factor += by
}
