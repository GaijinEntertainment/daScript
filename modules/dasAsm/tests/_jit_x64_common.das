options gen2
options indenting = 4

module _jit_x64_common

require jit
require dastest/testing_boost
require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost
require strings
require _vector_values public

var g_seven = 7

//! the suite's own functions are the native code of another JIT: a
//! call a test makes reaches that JIT's code, not the code the test
//! installed
def other_jit_host() : bool => jit_enabled() && jit_driver() != "just_in_time_x64_asm"

//! compiles the named functions of the test's module into one blob
//! and installs them; `vecmath_scalar` says the runtime they are for
//! is built on vecmath's scalar backend
def jit_these(t : T?; names : array<string>; vec3_ldu : bool = false; align : int = 0;
              vecmath_scalar : bool = DAS_VECMATH_SCALAR) : NativeCode {
    var prog = JitProgram(vec3_ldu = vec3_ldu, vecmath_scalar = vecmath_scalar)
    //! a test that compares the sizes of two compilations asks for no
    //! padding, which would hide a difference of a few bytes
    if (align != 0) {
        prog.align = align
    }
    jit_globals(prog, this_context())
    jit_into(t, prog, names)
    return jit_install(prog, this_context())
}

//! the named functions of the test's module compiled into one program
//! built for `features`, each expected to compile, and not installed.
//! With `dump` the program keeps the names of what it calls; with
//! `debug` it is built as under the debugger; `win64` picks the
//! calling convention, `vecmath_fma` whether the runtime it is for
//! fuses
def compiled(t : T?; names : array<string>; features : CpuFeatures = host_features();
             dump : bool = false; debug : bool = false;
             win64 : bool = host_is_win64();
             vecmath_fma : bool = math_is_fused()) : JitProgram {
    var prog = JitProgram(dump = dump, features = features, debug_frames = debug, win64 = win64,
                          vecmath_fma = vecmath_fma)
    jit_globals(prog, this_context())
    jit_into(t, prog, names)
    return <- prog
}

//! checks that every function the tests of this file run compiles
//! for Windows too, built for `features`: a float has four registers
//! of the pool there, and a handler that holds five fails its
//! function. The functions are the exported ones that are no test
def compiles_for_windows(t : T?; features : CpuFeatures) {
    var names : array<string>
    this_module() |> for_each_function("") $(fun) {
        if (fun.flags.exports && !starts_with(string(fun.name), "test_")) {
            names |> push(string(fun.name))
        }
    }
    t |> success(length(names) >= 20, "the file has {length(names)} functions to compile")
    let prog <- compiled(t, names, features, false, false, true)
    t |> success(!empty(prog.a.code), "the code is laid down")
}

//! compiles the named functions as `jit_these` does, for a set of
//! CPU features of the test's choosing
def jit_these_for(t : T?; names : array<string>; features : CpuFeatures) : NativeCode {
    var prog <- compiled(t, names, features)
    return jit_install(prog, this_context())
}

//! how many places `match` answers at in the code `name` compiles to
//! when it is built for `features`, with `debug` as under the
//! debugger; a place has two bytes before it and one after. The code
//! is System V's on every host, so a count is one number: Windows
//! leaves a float four registers, and a variable past them is memory
def places_in(t : T?; name : string; features : CpuFeatures; debug : bool;
              match : block<(code : array<uint8>; at : int) : bool>) : int {
    var prog <- compiled(t, [name], features, false, debug, false)
    var places = 0
    for (at in range(2, length(prog.a.code) - 1)) {
        places += invoke(match, prog.a.code, at) ? 1 : 0
    }
    return places
}

//! how many instructions `opcode` with the bits `rex_has` in their
//! rex byte go from a register of `from` to one of `to`
def private register_pairs(t : T?; name : string; opcode : uint8; rex_has : uint;
                           from, to : array<int>) : int {
    return places_in(t, name, host_features(), false) $(code : array<uint8>; at : int) {
        let rex = uint(code[at - 1])
        let modrm = uint(code[at + 1])
        return false if (code[at] != opcode || modrm < 0xc0u
                         || (rex & (0xf0u | rex_has)) != rex_has)
        let source = int(((rex & 4u) << 1u) | ((modrm >> 3u) & 7u))
        let target = int(((rex & 1u) << 3u) | (modrm & 7u))
        return from |> has_value(source) && to |> has_value(target)
    }
}

//! how many moves of 32 or 64 bits from a register of `from` into one
//! of `to` the code `name` compiles to holds; a register is its
//! number, r8 is 8
def moves_between(t : T?; name : string; from, to : array<int>) : int =>
    register_pairs(t, name, 0x89u8, 0x40u, from, to)

//! how many adds of one 64-bit register of `from` to one of `to` the
//! code `name` compiles to holds
def adds_between(t : T?; name : string; from, to : array<int>) : int =>
    register_pairs(t, name, 0x01u8, 0x48u, from, to)

//! true when the byte at `at` of `code` follows a VEX prefix of map
//! 0F whose last byte - the first source, the vector length and the
//! legacy prefix - has `tail` in its bits `low7`: c5 and that byte,
//! or c4, a byte of map 0F and that byte with W clear
def vex_map0f_at(code : array<uint8>; at : int; low7, tail : uint) : bool {
    let last = uint(code[at - 1])
    let short_vex = code[at - 2] == 0xc5u8 && (last & low7) == tail
    let long_vex = (at >= 3 && code[at - 3] == 0xc4u8 && (uint(code[at - 2]) & 0x1fu) == 1u
        && (last & (low7 | 0x80u)) == tail)
    return short_vex || long_vex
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

//! the parameters of the native entry of the function `name` when
//! the code is built for `features` and System V, or with `win64`
//! for Windows, and through `shape` what they come to
def native_of_function(name : string; features : CpuFeatures;
                       var shape : NativeShape&; win64 : bool = false) : array<NativeParam> {
    var prog = JitProgram(features = features)
    prog.win64 = win64
    var params : array<NativeParam>
    this_module() |> for_each_function(name) $(fun) {
        shape = lay_native(prog, fun, params)
    }
    return <- params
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
//! builtin left a call of the runtime is an address the code loads.
//! The plan knew which builtins are calls: nothing is planned twice
def jit_in_place(t : T?; names : array<string>; builtins : array<string>;
                 features : CpuFeatures = host_features()) : NativeCode {
    var prog <- compiled(t, names, features, true)
    let called <- called_by(prog)
    for (name in builtins) {
        t |> success(!key_exists(called, name), "{name} is a call of the runtime")
    }
    t |> equal(prog.replanned, 0, "every function was planned once")
    return jit_install(prog, this_context())
}

//! true where code built for `features` can fuse if the runtime does
def fuses_like_runtime(features : CpuFeatures) : bool => features.fma || !math_is_fused()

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
