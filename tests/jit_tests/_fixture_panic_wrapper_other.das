options gen2
options no_aot

module _fixture_panic_wrapper_other public

//! the other module of the panic wrapper fixture: `far_target` is
//! taken by `@@` from outside its own module

[hint(noinline)]
def far_target(n : int) : int => n + 100
