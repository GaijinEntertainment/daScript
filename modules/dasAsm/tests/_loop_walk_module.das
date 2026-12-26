options gen2
options indenting = 4
options disable_auto_inline = true

module _loop_walk_module shared public

// A module that does not set `_optimize_loops`: the option of the
// program that requires it does not reach its loops

[sideeffects, unsafe_deref]
def without_the_option_0(p : int const?; n : int64) : int {
    var acc = 0
    for (i in range64(n)) {
        acc = acc * 3 + unsafe(p[i])
    }
    return acc
}
