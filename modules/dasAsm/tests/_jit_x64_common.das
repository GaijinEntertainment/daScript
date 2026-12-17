options gen2
options indenting = 4

module _jit_x64_common

require dastest/testing_boost
require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost

var g_seven = 7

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

//! `h` with the bytes of `v` folded in, FNV-1a
def fold(h : uint64; v : auto(VT)) : uint64 {
    var c = v
    var res = h
    unsafe {
        let p = addr<uint8?>(c)
        for (i in range(typeinfo sizeof(c))) {
            res = (res ^ uint64(p[i])) * 1099511628211ul
        }
    }
    return res
}

//! the bytes of `v` from a seed; every third run of four bytes is the
//! same for every seed, so two patterns have equal lanes too
def private pattern(var v : auto(VT)&; seed : int) {
    unsafe {
        var p = addr<uint8?>(v)
        for (i in range(typeinfo sizeof(v))) {
            let s = (i / 4) % 3 == 0 ? 1 : seed
            p[i] = uint8(((i * 37 + s * 101) * (s + 3) + (i >> 2)) & 255)
        }
    }
}

def patterned(v : auto(VT); seed : int) : VT {
    var res = v
    pattern(res, seed)
    return res
}

