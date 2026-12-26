// Cross-module callees with unsafe bodies for
// optimization_inline.das: a compiled module loses its `unsafe { }`
// wrappers to foldUnsafe, so splicing these bodies exercises the
// inliner's generated re-authorization wrapper. `_`-prefix keeps
// dastest from running it.
options gen2

module _inline_unsafe_helper public

require daslib/fio

var auto_inline_visibility_value = 42
var private auto_inline_visibility_private_value = 43

def sum_via_ptr(src : array<int>; blk : block<(v : int) : int>) : int {
    // multi-statement block-form unsafe body
    var total = 0
    unsafe { // nolint:STYLE025 tests scope restoration
        var p = addr(total)
        for (v in src) {
            *p += invoke(blk, v)
        }
    }
    return total
}

def first_via_ptr(src : array<int>; blk : block<(v : int) : int>) : int {
    // the invoke inside the unsafe region devirtualizes on a later round:
    // its arg temp (deref/addr) must anchor INSIDE the spliced wrapper
    // block
    var r : int
    unsafe { // nolint:STYLE025 tests scope restoration
        r = invoke(blk, *addr(src[0]))
    }
    return r
}

def expr_unsafe_sum(src : array<int>; blk : block<(v : int) : int>) : int {
    // expression-form unsafe only: alwaysSafe is sticky on the cloned
    // nodes; the splice drops the user-said bit so the caller module's
    // unsafe accounting stays unchanged
    var total = 0
    for (v in src) {
        total += invoke(blk, unsafe(reinterpret<int>(uint(v))))
    }
    return total
}

[unsafe_deref]
def deref_first(src : array<int>; blk : block<(v : int) : int>) : int {
    var r : int
    unsafe { // nolint:STYLE025 block-form rejection control
        r = invoke(blk, *addr(src[0]))
    }
    return r
}

[inline]
def scaled_bits(x : int; k : int) : int {
    // [inline] MUST callee with a block-form unsafe body: spliced
    // wrapper-less, this re-errored `cast requires unsafe` at the call
    // site before the generated wrapper
    var r : int
    unsafe { // nolint:STYLE025 tests scope restoration
        r = int(reinterpret<uint>(x)) * k
    }
    return r
}

[inline]
def steps_of(v : int) : int {
    // the loop needs statements at the call site, so a call under a
    // condition is moved out of it first and spliced at the next visit
    var total = v
    for (i in range(3)) {
        total += i * v
    }
    return total
}

[never_inline]
def auto_inline_visibility_root() : string {
    var error : string
    let root = temp_directory(error)
    if (!empty(error)) {
        panic("cannot query temporary directory: {error}")
    }
    return root
}
