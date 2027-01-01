options gen2
options rtti

require dastest/testing_boost public
require daslib/ast

def private overloads_may_raise(t : T?; module_name, name : string; expected : int;
                                writers_only : bool = false) {
    var overloads = 0
    for_each_function(find_module(module_name), name) $(fn) {
        if (!writers_only || fn.arguments[0]._type.isHandle) {
            overloads++
            t |> success(fn.sideEffectFlags.mayRaise, "{get_mangled_name(fn)} can throw")
        }
    }
    t |> equal(overloads, expected)
}

[test(description = "the six format overloads that take a writer and the resize of a string are marked as able to raise")]
def test_format_writers_and_resize_may_raise(t : T?) {
    t |> overloads_may_raise("strings", "format", 6, true)
    t |> overloads_may_raise("strings", "resize", 1)
}

[test(description = "the ten fmt overloads that return a string and the ten that take a writer are marked as able to raise")]
def test_fmt_may_raise(t : T?) {
    t |> overloads_may_raise("$", "fmt", 10)
    t |> overloads_may_raise("strings", "fmt", 10)
}
