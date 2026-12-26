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
