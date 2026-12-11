options gen2
// an AOT body recurses natively, and nothing stops it
options no_aot
module _jit_stack_limit_recursers shared

//! the deepest level a recurser entered
var g_deepest = 0
//! what `by_address` calls
var g_by_address : function<(n : int) : int>

[sideeffects]
def by_name(n : int) : int {
    var total = n
    g_deepest = n
    total += by_name(n + 1)
    return total
}

[sideeffects]
def by_address(n : int) : int {
    var total = n
    g_deepest = n
    total += invoke(g_by_address, n + 1)
    return total
}

class Walker {
    def walk(n : int) : int {
        g_deepest = n
        return walk(n + 1) + 1
    }
}

[sideeffects]
def by_method() : int {
    var walker = new Walker()
    return walker->walk(0)
}

[sideeffects]
def by_lambda(n : int) : int {
    g_deepest = n
    let again <- @(m : int) : int {
        return by_lambda(m + 1)
    }
    return invoke(again, n) + 1
}

//! an interpreted function between two native ones
[sideeffects, no_jit]
def interpreted_hop(n : int) : int {
    var total = n
    total += through_a_hop(n + 1)
    return total
}

[sideeffects]
def through_a_hop(n : int) : int {
    var total = n
    g_deepest = n
    total += interpreted_hop(n + 1)
    return total
}

//! how deep the endless recursion gets when it is entered `levels`
//! interpreted calls down and recovered there
[sideeffects, no_jit]
def depth_from_inside(levels : int) : int {
    return depth_from_inside(levels - 1) if (levels > 0)
    var total = 0
    try {
        total = by_name(0)
    } recover {
        total = g_deepest
    }
    return total
}

//! a recursion that ends: the sum of 0..n
[sideeffects]
def sum_to(n : int) : int {
    var total = n
    if (n > 0) {
        total += sum_to(n - 1)
    }
    return total
}
