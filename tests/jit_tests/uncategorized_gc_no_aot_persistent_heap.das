options gen2
options gc
options persistent_heap
options no_aot

require dastest/testing_boost public

[never_inline]
def private collect_inside_try() : bool {
    var collected = true
    try {
        unsafe(heap_collect(true))
    } recover {
        collected = false
    }
    return collected
}

[no_jit, never_inline]
def private keep_local_across_collect() : int {
    let kept <- [for (i in range(100)); i]
    if (!collect_inside_try()) {
        return -1
    }
    let fresh <- [for (_ in range(100)); 777]
    return kept[50] + fresh[0] * 1000
}

[test(description = "a collection inside a compiled try block keeps the live array of its interpreted caller"), no_jit]
def test_collect_through_compiled_block(t : T?) {
    t |> equal(keep_local_across_collect(), 777050)
}
