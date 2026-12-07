options gen2

require UnitTest
require dastest/testing_boost public

//! Each bound function takes or returns a class that passes in other
//! registers than its jit-side wrapper on some target (the shapes
//! are in modules/dasUnitTest/unitTest.h). The inputs are mutable
//! globals: the bound functions have no side effects, so a call with
//! constant arguments is folded at compile time and never reaches
//! the jit code.

var g_five = 5
var g_five_f = 5.0
var g_one = 1.0

[jit]
def ctor_id_round_trip(v : int) : int => abi_value(abi_ctor_id(v))

[jit]
def copy_id_round_trip(v : int) : int => abi_value(abi_copy_id(v))

[jit]
def tiny_round_trip(v : float) : int => abi_value(abi_tiny(float3(v, 0.0, 0.0)))

[jit]
def tiny_f_round_trip(v : float) : int => abi_value(abi_tiny_f(float3(v, 0.0, 0.0)))

[jit]
def make_float4(k : float) : float4 => abi_float4(k)

[jit]
def sum_float4(a : float4) : float => abi_float4_sum(a)

[jit]
def make_quat(k : float) : float4 => abi_quat(k)

[jit]
def sum_quat(q : float4) : float => abi_quat_sum(q)

[test(description = "a scalar alias of a class with a user constructor crosses a bound function under JIT")]
def test_scalar_alias_of_a_class_with_a_constructor(t : T?) {
    t |> equal(ctor_id_round_trip(g_five), 5)
    t |> success(!jit_enabled() || is_jit_function(@@ctor_id_round_trip))
}

[test(description = "a scalar alias of a class that is not trivially copyable crosses a bound function under JIT")]
def test_scalar_alias_of_a_class_that_is_not_trivially_copyable(t : T?) {
    t |> equal(copy_id_round_trip(g_five), 5)
    t |> success(!jit_enabled() || is_jit_function(@@copy_id_round_trip))
}

[test(description = "a result wrapper derived from a C aggregate returns the value under JIT")]
def test_derived_result_wrapper(t : T?) {
    t |> equal(tiny_round_trip(g_five_f), 5)
    t |> success(!jit_enabled() || is_jit_function(@@tiny_round_trip))
}

[test(description = "a result wrapper of another class than a C aggregate returns the value under JIT")]
def test_foreign_result_wrapper(t : T?) {
    t |> equal(tiny_f_round_trip(g_five_f), 5)
    t |> success(!jit_enabled() || is_jit_function(@@tiny_f_round_trip))
}

[test(description = "a vector alias of four floats crosses a bound function under JIT")]
def test_vector_alias_of_four_floats(t : T?) {
    t |> equal(make_float4(g_one), float4(1.0, 2.0, 3.0, 4.0))
    t |> equal(sum_float4(float4(g_one, 2.0, 3.0, 4.0)), 30.0)
    t |> success(!jit_enabled() || is_jit_function(@@make_float4))
    t |> success(!jit_enabled() || is_jit_function(@@sum_float4))
}

[test(description = "a vector alias of one vec4f field crosses a bound function under JIT")]
def test_vector_alias_of_one_vector_field(t : T?) {
    t |> equal(make_quat(g_one), float4(1.0, 2.0, 3.0, 4.0))
    t |> equal(sum_quat(float4(g_one, 2.0, 3.0, 4.0)), 30.0)
    t |> success(!jit_enabled() || is_jit_function(@@make_quat))
    t |> success(!jit_enabled() || is_jit_function(@@sum_quat))
}
