options gen2
options rtti

require dastest/testing_boost public
require daslib/ast
require strings

[test(description = "the six format overloads that take a writer and the resize of a string are marked as able to raise")]
def test_format_writers_and_resize_may_raise(t : T?) {
    var writers = 0
    for_each_function(find_module("strings"), "format") $(fn) {
        if (fn.arguments[0]._type.isHandle) {
            writers++
            let value_type = describe(fn.arguments[2]._type)
            t |> success(fn.sideEffectFlags.mayRaise, "a format writer of {value_type} can throw")
        }
    }
    t |> equal(writers, 6)
    var resizes = 0
    for_each_function(find_module("strings"), "resize") $(fn) {
        resizes++
        t |> success(fn.sideEffectFlags.mayRaise, "resize of a string refuses a negative length")
    }
    t |> equal(resizes, 1)
}
