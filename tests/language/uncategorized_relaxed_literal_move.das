options gen2
options relaxed_literal_move = true
require dastest/testing_boost public

struct RelaxedPair {
    xs : array<int>
    ys : array<int>
}

[test(description = "under relaxed_literal_move a literal or comprehension element moves a named value with no <- and leaves it empty, and a named tuple := still clones")]
def test_relaxed_literal_move(t : T?) {
    t |> run("array literal of fields") @(t : T?) {
        var s : RelaxedPair
        s.xs |> push(1)
        s.ys |> push(2)
        var total = 0
        for (a in [s.xs, s.ys]) {
            total += length(a)
        }
        t |> equal(total, 2)
        t |> equal(length(s.xs), 0)
        t |> equal(length(s.ys), 0)
    }
    t |> run("tuple and table literal") @(t : T?) {
        var a <- [1, 2]
        var b <- [3]
        let tup <- (a, 1)
        let tab <- { 1 => b }
        t |> equal(length(tup._0), 2)
        t |> equal(length(tab), 1)
        t |> equal(length(a), 0)
        t |> equal(length(b), 0)
    }
    t |> run("named tuple := clones and <- moves a copyable value") @(t : T?) {
        var a <- [1, 2]
        var name = "one"
        let tup <- (xs := a, text <- name)
        t |> equal(length(tup.xs), 2)
        t |> equal(length(a), 2)
        t |> equal(tup.text, "one")
        t |> equal(name, "")
    }
    t |> run("comprehension element") @(t : T?) {
        var src <- [[1], [2, 3]]
        let dst <- [for (x in src); x]
        t |> equal(length(dst[1]), 2)
        t |> equal(length(src[1]), 0)
    }
}
