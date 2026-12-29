options gen2

require dastest/testing_boost public
require _macro_scope_generic
require _macro_scope_caller

[test(description = "a macro of the module that defines a generic wins over one of the caller that takes the same expression, with the generic's module required first", standalone = "the order of the requires is what it checks")]
def test_macro_scope_of_a_generic(t : T?) {
    t |> equal(scope_of_as(0), 1)
    t |> equal(scope_of_loop(0), 1)
    t |> equal(0 as macro_scope, 2)
    var turns = 0
    for (_macro_scope in range64(0l, 0l)) {
        turns ++
    }
    t |> equal(turns, 2)
}
