//! LINT037 reports a read of a program option no script can set.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
// LINT037: find_arg on a program's `_options` with a name that is
// neither a compiler option, nor one a module registered, nor a `_`
// local option. The compiler rejects `options <name>` for it, so the
// read compiles and silently keeps its default.

expect 50503:3

require daslib/lint
require daslib/ast_boost
require daslib/validate_code   // registers the `shader_like` module option

struct Settings {
    @safe_when_uninitialized _options : AnnotationArgumentList
}

// bad: a misspelled compiler option
def bad_misspelled(prog : ProgramPtr) : bool =>
    prog._options |> find_arg("no_aott") ?as tBool ?? false

// bad: a local option without its underscore
def bad_no_underscore(prog : ProgramPtr) : int =>
    prog._options |> find_arg("my_tool_level") ?as tInt ?? 0

// bad: the same read off a call's result
def bad_compiling_program() : bool =>
    compiling_program()._options |> find_arg("fastmath") ?as tBool ?? false

// good: a compiler option, and one that is a CodeOfPolicies field
def good_compiler(prog : ProgramPtr) : bool {
    let no_aot = prog._options |> find_arg("no_aot") ?as tBool ?? false
    return no_aot || (prog._options |> find_arg("fast_math") ?as tBool ?? false)
}

// good: a local option, and an option a required module registered
def good_local_or_registered(prog : ProgramPtr) : bool {
    let on = prog._options |> find_arg("_my_tool_on") ?as tBool ?? false
    return on || (prog._options |> find_arg("shader_like") ?as tBool ?? false)
}

// good: annotation arguments, and another type's `_options`
def good_other_list(args : AnnotationArgumentList; s : Settings) : bool {
    let a = args |> find_arg("no_aott") ?as tBool ?? false
    return a || (s._options |> find_arg("no_aott") ?as tBool ?? false)
}

// good: a name the reader computes is not judged
def good_computed(prog : ProgramPtr; name : string) : bool =>
    prog._options |> find_arg(name) ?as tBool ?? false

// good: the function opts out
[no_lint]
def good_no_lint(prog : ProgramPtr) : bool =>
    prog._options |> find_arg("no_aott") ?as tBool ?? false

// good: an instance of a generic is not judged
def generic_read(prog : ProgramPtr; def_value) =>
    prog._options |> find_arg("no_aott") ?as tBool ?? def_value

def good_generic(prog : ProgramPtr) : bool => generic_read(prog, false)
