options gen2
options indenting = 4

module _jit_x64_common

require dastest/testing_boost
require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost

//! compiles the named functions of the test's module into one blob
//! and installs them
def jit_these(t : T?; names : array<string>; vec3_ldu : bool = false; align : int = 0;
              vecmath_sse : int = 0) : NativeCode {
    var prog = JitProgram()
    prog.vec3_ldu = vec3_ldu
    if (vecmath_sse != 0) {
        prog.vecmath_sse = vecmath_sse
    }
    //! a test that compares the sizes of two compilations asks for no
    //! padding, which would hide a difference of a few bytes
    if (align != 0) {
        prog.align = align
    }
    jit_globals(prog, this_context())
    jit_into(t, prog, names)
    return jit_install(prog, this_context())
}

//! compiles the named functions of the test's module into `prog`;
//! each is expected to compile
def jit_into(t : T?; var prog : JitProgram; names) {
    for (name in names) {
        this_module() |> for_each_function(name) $(fun) {
            t |> equal(jit_function(prog, fun), "", name)
        }
    }
}

