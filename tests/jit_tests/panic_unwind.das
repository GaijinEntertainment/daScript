options gen2

require dastest/testing_boost public

def deep_panic(n : int) : int {
    if (n == 0) {
        panic("deep")
    }
    return deep_panic(n - 1) + 1
}

def out_of_bounds() : int {
    var a : array<int>
    a |> push(1)
    return a[5]
}

def recover_deep() : int {
    var res = 0
    try {
        res = deep_panic(8)
    } recover {
        res = -1
    }
    return res
}

def recover_runtime_panic() : int {
    var res = 0
    try {
        res = out_of_bounds()
    } recover {
        res = -1
    }
    return res
}

def recover_rethrow() : int {
    var res = 0
    try {
        try {
            panic("inner")
        } recover {
            res = 1
            panic("again")
        }
    } recover {
        res++
    }
    return res
}

[test(description = "a panic in deep jitted recursion reaches recover")]
def test_panic_deep_recursion(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@deep_panic))
    t |> equal(recover_deep(), -1)
}

[test(description = "a runtime helper's panic crosses jitted frames into recover")]
def test_panic_runtime_helper(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@out_of_bounds))
    t |> equal(recover_runtime_panic(), -1)
}

[test(description = "a panic from inside recover reaches the outer recover")]
def test_panic_from_recover(t : T?) {
    t |> success(!jit_enabled() || is_jit_function(@@recover_rethrow))
    t |> equal(recover_rethrow(), 2)
}
