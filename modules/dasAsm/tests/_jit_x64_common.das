options gen2
options indenting = 4

module _jit_x64_common

require dastest/testing_boost
require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost
require strings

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

//! the names of what the code of `prog`, compiled with `dump`, calls
//! at a C address. A builtin is kept there with its module,
//! `math::abs`, and is named here without it
def called_by(prog : JitProgram) : table<string> {
    var called : table<string>
    for (name in values(prog.externs)) {
        let at = find(name, "::")
        called |> insert(at >= 0 ? slice(name, at + 2) : name)
    }
    return <- called
}

//! compiles and installs the named functions as `jit_these` does, and
//! checks that the code calls none of `builtins` at its C address: a
//! builtin left a call of the runtime is an address the code loads
def jit_in_place(t : T?; names : array<string>; builtins : array<string>;
                 vecmath_sse : int = 0) : NativeCode {
    var prog = JitProgram(dump = true)
    if (vecmath_sse != 0) {
        prog.vecmath_sse = vecmath_sse
    }
    jit_globals(prog, this_context())
    jit_into(t, prog, names)
    let called <- called_by(prog)
    for (name in builtins) {
        t |> success(!key_exists(called, name), "{name} is a call of the runtime")
    }
    return jit_install(prog, this_context())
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

//! floats every math test walks: zeros of both signs, ties, values
//! out of the range of int, the extremes, an infinity and a NaN
def math_floats() : array<float> {
    return <- [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 2.5, -2.5, 0.49999997, 1.75, -3.25, 1e-20, 3e9,
               -3e9, 16777217.0, 1e30, 3.4e38, unsafe(reinterpret<float>(0x7f800000)),
               unsafe(reinterpret<float>(0xff800000)), unsafe(reinterpret<float>(0x7fc00000)),
               unsafe(reinterpret<float>(1))]
}

def math_doubles() : array<double> {
    return <- [0.0lf, -0.0lf, 1.0lf, -1.0lf, 0.5lf, -0.5lf, 2.5lf, -2.5lf, 0.49999999999999994lf,
               -7.75lf, 4503599627370495.5lf, 1e300lf, 3e9lf,
               unsafe(reinterpret<double>(0x7ff0000000000000ul)),
               unsafe(reinterpret<double>(0x7ff8000000000000ul))]
}

def math_ints() : array<int> =>
    <- [0, 1, -1, 7, -9, 127, -128, 300, -40000, 0x7fffffff, int(0x80000000)]
