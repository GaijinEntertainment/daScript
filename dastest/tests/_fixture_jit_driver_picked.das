options gen2

require dastest/testing_boost public
require daslib/ast

//! a fixture for uncategorized.das: passes only when its compile ran
//! under some JIT driver

[test]
def test_compiled_under_a_driver(t : T?) {
    t |> success(!empty(jit_driver()), "a driver compiles this program")
}
