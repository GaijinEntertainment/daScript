options gen2
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_math

[test(description = "`reserve_resize` leaves length equal to capacity exactly, for int and int64 sizes, including a 70M-byte array past max_unreserved_size without a panic")]
def test_reserve_resize(t : T?) {
    t |> run("exact capacity, both widths, any element type") @(t : T?) {
        var f : array<float>
        f |> reserve_resize(1000)
        t |> equal(length(f), 1000)
        t |> equal(capacity(f), 1000)
        var b : array<uint8>
        b |> reserve_resize(70000000l)   // past max_unreserved_size: reserved, so no panic
        t |> equal(long_length(b), 70000000l)
        t |> equal(long_capacity(b), 70000000l)
    }
}

[test(description = "`grow_resize` keeps capacity on shrink, at least doubles it on grow, survives a 70M-byte size without a panic, and zeroes the re-added tail when regrowing within capacity")]
def test_grow_resize(t : T?) {
    t |> run("geometric growth, reused across shrink and grow") @(t : T?) {
        var a : array<int>
        a |> grow_resize(100)
        let cap0 = capacity(a)
        t |> equal(length(a), 100)
        t |> success(cap0 >= 100)
        a |> grow_resize(10)             // shrink: capacity is kept, no realloc
        t |> equal(length(a), 10)
        t |> equal(capacity(a), cap0)
        a |> grow_resize(cap0 + 1)       // grow: at least doubles
        t |> success(capacity(a) >= cap0 * 2)
        var big : array<uint8>
        big |> grow_resize(70000000l)    // past max_unreserved_size: reserved, so no panic
        t |> equal(long_length(big), 70000000l)
    }
    t |> run("the re-added tail reads zero, not stale") @(t : T?) {
        var a : array<int64>
        a |> grow_resize(100l)
        for (i in range64(100l)) {
            a[i] = i + 1l
        }
        a |> grow_resize(10l)          // shrink within capacity
        let cap0 = long_capacity(a)
        a |> grow_resize(100l)         // regrow: the re-added tail must read zero
        t |> equal(long_capacity(a), cap0)
        t |> equal(a[9], 10l, "kept elements survive")
        t |> equal(a[10], 0l, "re-added tail is zeroed")
        t |> equal(a[99], 0l, "re-added tail is zeroed to the end")
    }
}

[test(description = "`ensure_length` never shrinks, keeps existing elements across a grow, zeroes the grown tail, and reaches 70M bytes without a panic")]
def test_ensure_length(t : T?) {
    t |> run("grow-only: never shrinks, the grown tail zeroed") @(t : T?) {
        var a : array<int>
        a |> ensure_length(100l)
        t |> equal(length(a), 100)
        a[99] = 7
        a |> ensure_length(10l)          // smaller need: untouched
        t |> equal(length(a), 100)
        t |> equal(a[99], 7)
        a |> ensure_length(200l)
        t |> equal(length(a), 200)
        t |> equal(a[99], 7, "kept elements survive")
        t |> equal(a[150], 0, "grown tail is zeroed")
        var big : array<uint8>
        big |> ensure_length(70000000l)  // past max_unreserved_size: reserved, so no panic
        t |> equal(long_length(big), 70000000l)
    }
}

[test(description = "`overwrite_resize` shrinks length while keeping capacity, grows back inside that capacity with no new reserve, and an 80 MB grow reserves exactly the needed capacity without a panic")]
def test_overwrite_resize(t : T?) {
    t |> run("grow-only no-init scratch") @(t : T?) {
        var s : array<float>
        overwrite_resize(s, 1000l)
        t |> equal(long_length(s), 1000l)
        let cap0 = long_capacity(s)
        overwrite_resize(s, 10l)           // need below length: shrink, capacity kept
        t |> equal(long_length(s), 10l)
        t |> equal(long_capacity(s), cap0)
        overwrite_resize(s, 500l)          // a grow inside the capacity: the buffer kept, nothing reserved
        t |> equal(long_length(s), 500l)
        t |> equal(long_capacity(s), cap0)
        overwrite_resize(s, 20000000l)     // 80 MB grow: exact reserve inside, no panic
        t |> equal(long_length(s), 20000000l)
        t |> equal(long_capacity(s), 20000000l)
    }
}
