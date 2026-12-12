options gen2

require dastest/testing_boost public
require daslib/ast

//! a fixture for uncategorized.das: passes only when its compile ran
//! under the JIT driver _fixture_jit_driver_twin

[test]
def test_compiled_under_the_twin_driver(t : T?) {
    t |> equal(jit_driver(), "_fixture_jit_driver_twin", "the driver of this compile")
}
