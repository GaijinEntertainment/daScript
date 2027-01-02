options gen2
options persistent_heap
options force_escape_free = true

require dastest/testing_boost public

struct Node {
    x : int
    y : int
}

[test(description = "a fresh local typed as a pointer to a const struct is freed at scope exit as a mutable one is")]
def test_escape_free_const_pointee(t : T?) {
    let before = heap_bytes_allocated()
    var acc = 0
    for (i in range(100)) {
        var p : Node const? = new Node(x = i, y = i) // nolint:LINT003 - a let is not freed
        acc += p.x + p.y
    }
    t |> equal(acc, (100 - 1) * 100)
    t |> equal(heap_bytes_allocated(), before)
}
