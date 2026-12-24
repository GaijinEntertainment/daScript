options gen2

module _inline_generic_helper public

require _inline_scope_helper

// fixture for the cross-origin generic-instance fence (optimization_auto_inline_functions):
// a generic defined HERE and instantiated from the test module produces an instance whose
// fromGeneric->module differs from the compiling module. heuristic sites inside such an
// instance must stay calls: a splice re-infers the WHOLE instance under the instantiating
// module's visibility, where the private tiny_scale_helper does not resolve - so without
// the fence, splicing small_boost below breaks compilation of the test module outright
// (the sqlite_boost _sql_create_table_sql failure, in miniature)

[never_inline]
def private tiny_scale_helper(x : int) : int => x + 3

def small_boost(x : int) : int => x + 1

def public gscale(a : auto(TT); k : TT) : TT =>
    tiny_scale_helper(small_boost(a)) * k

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

[unsafe_deref, hint(unsafe_range_check)]
def public pair_read_elsewhere(p : int const?; i : int) : int => unsafe(p[i]) * 13

[unsafe_deref]
def gpair_step(p : auto(TT) const?; x : TT) : TT => *p + x

[unsafe_deref]
def public gpair_scale(p : auto(TT) const?; k : TT) : TT =>
    tiny_scale_helper(gpair_step(p, TT(1))) * k

def public gloop_sum(a : auto(TT)) : TT {
    var s = a
    for (i in range(4)) {
        s += TT(i)
    }
    return s
}
