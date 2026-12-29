options gen2

require dastest/testing_boost public
require _json_generic_helper

[test(description = "a generic uses the variant macros its own module requires when the caller does not require them", standalone = "a require of json_boost beside it would hide the bug")]
def test_variant_macro_of_the_generic_module(t : T?) {
    t |> equal(number_or(7, "5"), 5)
    t |> equal(number_or(7, "null"), 7)
}
