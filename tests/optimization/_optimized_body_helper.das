options gen2

module _optimized_body_helper public

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost
require strings
require daslib/strings_boost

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
