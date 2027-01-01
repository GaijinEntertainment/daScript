options gen2

module _flat_other_module shared public

//! A second module for test_flatten_differential.das: its global has
//! the name of a local in the function that inlines the call.

var public flat_api_level = 40

def public add_flat_api_level(x : int) : int => x + flat_api_level
