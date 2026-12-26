options gen2
options never_inline

module _never_inline_module public

// fixture for `options never_inline` (optimization_inline.das):
// nothing defined here may be spliced

[inline]
def nvm_add(a, b : int) : int => a + b

def nvm_chain(x : int) : int =>
    nvm_add(x, 1) + 1  // internal MustCall site: the skipped pass leaves it a call

[try_inline]
def in_never_inline_module(a : int) : int => a + 1

def nvm_apply(x : int; blk : block<(v : int) : int>) : int => invoke(blk, x)

def public nvm_gen(a : auto(TT)) : TT => _::nvm_step(a)

def public nvm_guarded(a : auto(TT); blk : block<(v : TT) : TT>) : TT {
    if (a < 0) {
        return -a
    }
    return invoke(blk, a)
}
