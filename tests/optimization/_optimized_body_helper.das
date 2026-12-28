options gen2

module _optimized_body_helper public

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require daslib/templates_boost
require dastest/testing_boost
require strings
require daslib/strings_boost

var private g_generated_hits = 0

def public generated_hits() : int => g_generated_hits

def public count_generated_hit() {
    g_generated_hits ++
}

[function_macro(name = "counted")]
class CountedMacro : AstFunctionAnnotation {
    //! puts a generated statement ahead of the body, as coverage does
    def override apply(var func : FunctionPtr; var group : ModuleGroup;
                       args : AnnotationArgumentList; var errors : das_string) : bool {
        var blk = func.body as ExprBlock
        var prev : array<ExpressionPtr>
        for (ex in blk.list) {
            prev |> emplace(ex)
        }
        blk.list |> clear()
        var hit <- qmacro(_::count_generated_hit())
        hit.genFlags.generated = true
        blk.list |> emplace_new <| hit
        for (el in prev) {
            blk.list |> emplace <| el
        }
        return true
    }
}

def public body_of(t : T?; nm : string) : string {
    //! the optimized body of the compiling module's function `nm` as describe() prints it, without the
    //! statements the coverage lane injects - their arguments collide with the substrings tests assert
    var body = ""
    compiling_module() |> for_each_function("{nm}") $(func) {
        if (empty(body)) {
            body = "{describe(func.body)}"
        }
    }
    t |> success(!empty(body), "target function {nm} found")
    let clean <- [for (ln in split(body, "\n")); ln; where find(ln, "coverage(") < 0]
    return join(clean, "\n")
}

def public body_of_module(t : T?; mod, nm : string) : string {
    //! the optimized body of function `nm` of required module `mod`
    var body = ""
    find_module(this_program(), mod) |> for_each_function(nm) $(func) {
        if (empty(body)) {
            body = "{describe(func.body)}"
        }
    }
    t |> success(!empty(body), "function {nm} of module {mod} found")
    return body
}

def public instance_body_of(t : T?; nm : string) : string {
    //! the body of the generic instance whose name holds `nm`
    var body = ""
    compiling_module() |> for_each_function("") $(func) {
        if (empty(body) && find("{func.name}", nm) >= 0) {
            body = "{describe(func.body)}"
        }
    }
    t |> success(!empty(body), "instance not found")
    let clean <- [for (ln in split(body, "\n")); ln; where find(ln, "coverage(") < 0]
    return join(clean, "\n")
}

def public count_named(mod : Module?; nm : string) : int {
    //! how many functions of `mod` have `nm` in their name
    var count = 0
    mod |> for_each_function("") $(func) {
        if (find("{func.name}", nm) >= 0) {
            count ++
        }
    }
    return count
}

def public count_in_module(mod, nm : string) : int =>
    count_named(find_module(this_program(), mod), nm)

def public compiled_frame_of(t : T?; name, src, fn : string) : int {
    var frame = -1
    using() $(var cop : CodeOfPolicies) {
        compile(name, src, cop) $(ok; program; issues) {
            t |> success(ok, "{name} compiles: {issues}")
            for_each_function(get_this_module(program), fn) $(func) {
                frame = int(func.totalStackSize)
            }
        }
    }
    t |> success(frame >= 0, "function {fn} of {name} found")
    return frame
}

def public optimizer_log_lines(t : T?; name, src, prefix : string) : int {
    var count = 0
    using() $(var cop : CodeOfPolicies) {
        cop.log_optimization = true
        compile(name, src, cop) $(ok; _program; issues) {
            t |> success(ok, "{name} compiles: {issues}")
            for (ln in split(string(issues), "\n")) {
                if (starts_with(ln, prefix)) {
                    count ++
                }
            }
        }
    }
    return count
}

def public with_compiled(t : T?; source : string; libraries : table<string; string>;
                         policy : FloatMode;
                         blk : block<(program : ProgramPtr; optimizer_log : string) : void>) {
    //! compiles `source` over `libraries`, sources by module name, under
    //! the policy `strict_math`, `fast_math` or neither
    var inscope access <- make_file_access("")
    for (name, text in keys(libraries), values(libraries)) {
        set_file_source(access, "{name}.das", text)
    }
    set_file_source(access, "compiled_main.das", source)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.strict_math = policy == FloatMode.strict
            cop.fast_math = policy == FloatMode.fast
            cop.log_optimization = true
            let root = "compiled_main.das"
            compile_file(root, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "the program compiles: {issues}")
                if (ok) {
                    invoke(blk, program, string(issues))
                }
            }
        }
    }
}

def public compiled_body_of(t : T?; name, src, fn : string) : string {
    var body = ""
    using() $(var cop : CodeOfPolicies) {
        compile(name, src, cop) $(ok; program; issues) {
            t |> success(ok, "{name} compiles: {issues}")
            for_each_function(get_this_module(program), fn) $(func) {
                if (empty(body)) {
                    body = "{describe(func.body)}"
                }
            }
        }
    }
    t |> success(!empty(body), "function {fn} of {name} found")
    return body
}

struct public ForwardCell {
    tag : int
    value : int64
}

[inline]
def public cell_value(var c : ForwardCell) : int64& {
    //! forwards its parameter; spliced into the module requiring it
    unsafe {
        return *addr<int64?>(c.value)
    }
}

def public plain_cell_value(var c : ForwardCell) : int64& {
    //! no [inline]: a call from another module stays a call
    unsafe {
        return *addr<int64?>(c.value)
    }
}
