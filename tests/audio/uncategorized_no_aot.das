options gen2
options no_aot     // runs the AOT emitter in-process; an AOT build tests nothing

require daslib/aot_cpp
require daslib/ast
require strings
require dastest/testing_boost public

[test(description = "A program struct named like a bound enumeration's C++ name gets the _S prefix in AOT C++", timeout = 1200)]
def test_bound_enum_name_is_prefixed(t : T?) {
    var cpp = ""
    using() $(var cop : CodeOfPolicies) {
        cpp = aot("{get_das_root()}/tests/audio/_bound_enum_name_fixture.das", false, false, cop)
    }
    t |> success(!empty(cpp), "emitter produced output")
    t |> success(find(cpp, "struct _SConvReverbQualityEnum") >= 0, "the struct is prefixed")
}
