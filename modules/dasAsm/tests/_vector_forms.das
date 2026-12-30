options gen2
options indenting = 4

module _vector_forms

require dastest/testing_boost
require daslib/ast_boost
require daslib/module_path
require daslib/rtti
require daslib/strings_boost
require math
require strings

//! the forms of the language that work on vectors, one function each,
//! as the text of a program: what a test compiles to check every one
//! of them, those a later change adds too

struct VectorForm {
    name : string           //! as a failure names it: `vint8(int4, int4)`
    builtin : string        //! the function or the operator, empty for a swizzle
    args : array<string>    //! the types of its arguments
    body : string           //! the expression, over a0, a1 and so on
    //! a swizzle whose lanes come from more than one 16 bytes of its
    //! source
    scattered : bool
}

//! a scalar type by a value of it, which is how `lane_value` takes a
//! type
let private SCALARS <- {
    "bool" => "false",
    "float" => "0.0",
    "double" => "0.0lf",
    "float16" => "float16(0.0)",
    "int8" => "int8(0)",
    "uint8" => "0u8",
    "int16" => "int16(0)",
    "uint16" => "uint16(0)",
    "int" => "0",
    "uint" => "0u",
    "int64" => "0l",
    "uint64" => "0ul"
}

//! the scalar type of a lane by the name of the vector type without
//! its count of lanes
let private VECTORS <- {
    "float" => "float", "vfloat" => "float", "half" => "float16",
    "byte" => "int8", "ubyte" => "uint8", "short" => "int16", "ushort" => "uint16",
    "int" => "int", "vint" => "int", "uint" => "uint", "vuint" => "uint"
}

//! the name of a vector type without its count of lanes, empty for
//! any other type
def private vector_name(t : string) : string {
    let name = rtrim(t, "0123456789")
    let counted = !key_exists(SCALARS, t) && length(name) < length(t)
    return counted && key_exists(VECTORS, name) ? name : ""
}

def private is_vector(t : string) : bool => !empty(vector_name(t))

def private is_plain(t : string) : bool => is_vector(t) || key_exists(SCALARS, t)

def private type_name(t : TypeDeclPtr) : string => replace(describe(t), " const", "")

//! a call of every builtin of `$` and `math` whose arguments and
//! result are numbers and vectors, every shift of a vector and the
//! negation of every one
def builtin_forms() : array<VectorForm> {
    var forms : array<VectorForm>
    program_for_each_registered_module() $(mod) {
        return if (mod.name != "$" && mod.name != "math")
        mod |> for_each_function("") $(fun) {
            var args : array<string>
            for (arg in fun.arguments) {
                let b = arg._type.baseType
                continue if (b == Type.fakeContext || b == Type.fakeLineInfo)
                args |> push(type_name(arg._type))
            }
            return if (empty(args) || length(args) > 16 || !is_plain(type_name(fun.result)))
            for (arg in args) {
                return if (!is_plain(arg))
            }
            let name = string(fun.name)
            if (is_alpha(first_character(name))) {
                let list = join([for (i in range(length(args))); "a{i}"], ", ")
                forms |> emplace(VectorForm(name = "{name}({join(args, ", ")})",
                                            builtin = name, args := args,
                                            body = "{name}({list})"))
            } elif ((name == "<<" || name == ">>") && is_vector(args[0])) {
                forms |> emplace(VectorForm(name = "{args[0]} {name} {args[1]}",
                                            builtin = name, args := args,
                                            body = "a0 {name} a1"))
            } elif (name == "-" && length(args) == 1 && is_vector(args[0])) {
                forms |> emplace(VectorForm(name = "-{args[0]}", builtin = name,
                                            args := args, body = "-a0"))
            }
        }
    }
    return <- forms
}

//! true for a constructor of a vector, one with `_sat` in its name
//! included
def is_constructor(form : VectorForm) : bool => is_vector(replace(form.builtin, "_sat", ""))

def is_shift(form : VectorForm) : bool => form.builtin == "<<" || form.builtin == ">>"

//! true for the negation of a vector but one of half floats: of a
//! half NaN the interpreter's, made through a float, is another NaN
def negates_numbers(form : VectorForm) : bool =>
    form.builtin == "-" && !starts_with(form.args[0], "half")

//! the vector types the arguments of `forms` have, each once
def private vector_types(forms : array<VectorForm>) : array<string> {
    var seen : table<string>
    for (form in forms) {
        for (arg in form.args) {
            if (is_vector(arg)) {
                seen |> insert(arg)
            }
        }
    }
    var types <- [for (t in keys(seen)); t]
    sort(types)
    return <- types
}

//! the picks of lanes a vector of `lanes` lanes is tested with
def private picks_of(lanes : int) : array<string> {
    return <- ["yx"] if (lanes == 2)
    return <- ["yx", "zyx"] if (lanes == 3)
    var picks <- ["wzyx", "xxxx", "yxwz"]
    if (lanes == 8 || lanes == 16) {
        picks |> push_from(["s0077", "s7", "s76543210"])
    }
    if (lanes == 16) {
        picks |> push_from(["sba98", "s8f8f", "sfedcba9876543210"])
    }
    return <- picks
}

//! the lane a letter of a swizzle names: x y z w, or a digit up to f
def private lane_named(letter : int) : int {
    return letter - '0' if (is_number(letter))
    return letter == 'w' ? 3 : letter >= 'x' ? letter - 'x' : letter - 'a' + 10
}

//! true when the lanes the pick `pick` names are not all in one 16
//! bytes of a vector of type `t`
def private is_scattered(t, pick : string) : bool {
    let lane = VECTORS?[vector_name(t)] ?? ""
    let bytes = ends_with(lane, "int8") ? 1 : ends_with(lane, "16") ? 2 : 4
    var first = 16
    var last = 0
    for (letter in trim_prefix(pick, "s")) {
        let part = lane_named(letter) * bytes / 16
        first = min(first, part)
        last = max(last, part)
    }
    return first != last
}

//! a few swizzles of every vector type the arguments of `forms` have:
//! lanes in another order, one lane over and over, one alone, and
//! lanes of the upper half
def swizzle_forms(forms : array<VectorForm>) : array<VectorForm> {
    var res : array<VectorForm>
    let types <- vector_types(forms)
    res |> reserve(9 * length(types))
    for (t in types) {
        for (pick in picks_of(to_int(slice(t, length(vector_name(t)))))) {
            res |> emplace(VectorForm(name = "{t}.{pick}", args <- [t], body = "a0.{pick}",
                                      scattered = is_scattered(t, pick)))
        }
    }
    return <- res
}

//! argument `at` of type `t`, of the values of the variable `seed`;
//! with `small` a scalar is one that every integer lane holds
def private value_text(t : string; at : int; small : bool) : string {
    let maker = small ? "small_value" : "lane_value"
    return "{maker}(seed, {3 * at}, {SCALARS?[t] ?? ""})" if (!is_vector(t))
    let lane = SCALARS?[VECTORS?[vector_name(t)] ?? ""] ?? ""
    return "vector_value(seed, {5 * at}, {t}(), {lane})"
}

//! true for a constructor of integer lanes out of float or double
//! scalars: of a number the lane does not hold, the interpreter's
//! answer is the C++ compiler's choice
def private cuts_scalars(form : VectorForm) : bool {
    return false if (!is_constructor(form) || (form.args[0] != "float" && form.args[0] != "double"))
    let lane = VECTORS?[vector_name(replace(form.builtin, "_sat", ""))] ?? ""
    return !starts_with(lane, "float")
}

//! one function a form, `f_0` and on, that returns it of its
//! parameters. With `answers`, one more a form, `h_0` and on, that
//! folds the form made by a call of the first and the form made in
//! place, of the values of a seed; and the function `answers`, which
//! writes what each comes to
def forms_program(forms : array<VectorForm>; answers : bool) : string {
    return build_string() $(var w) {
        w |> write("options gen2\noptions no_aot\noptions disable_auto_inline = true\n")
        w |> write(answers ? "require math\nrequire _vector_values\n" : "require math\n")
        for (form, i in forms, count()) {
            let params = join([for (t, k in form.args, count()); "a{k} : {t}"], "; ")
            let start = "[export, never_inline, sideeffects]\ndef"
            w |> write("{start} f_{i}({params}) => {form.body}\n")
            continue if (!answers)
            let given = join([for (k in range(length(form.args))); "a{k}"], ", ")
            w |> write("{start} h_{i}(seed : int) : uint64 \{\n")
            let small = cuts_scalars(form)
            for (t, k in form.args, count()) {
                w |> write("    let a{k} = {value_text(t, k, small)}\n")
            }
            w |> write("    let r = f_{i}({given})\n    let m = {form.body}\n")
            w |> write("    return fold(fold(14695981039346656037ul, r), m)\n\}\n")
        }
        if (answers) {
            w |> write("[export]\ndef answers(seed : int; var out : uint64?) \{\n    unsafe \{\n")
            for (i in range(length(forms))) {
                w |> write("        out[{i}] = h_{i}(seed)\n")
            }
            w |> write("    \}\n\}\n")
        }
    }
}

//! the squares of `v` and of `q` add to another float in every order
//! but strict math's, and a fused runtime rounds the sine of -4 and
//! the cosine of 3.77 another way
def strict_math_program() : string {
    let start = "[export, never_inline, sideeffects]\ndef"
    return build_string() $(var w) {
        w |> write("options gen2\noptions no_aot\noptions strict_math\n")
        w |> write("options disable_auto_inline = true\nrequire math\n")
        w |> write("{start} s_dot(a, b : float3) => dot(a, b)\n")
        w |> write("{start} s_fast(a : float3) => fast_normalize(a)\n")
        w |> write("{start} s_norm3(a : float3) => normalize(a)\n")
        w |> write("{start} s_norm4(a : float4) => normalize(a)\n")
        w |> write("{start} s_hadd(a : float4) => hadd(a)\n")
        w |> write("{start} s_reflect(a, b : float3) => reflect(a, b)\n")
        w |> write("{start} s_inv_length_sq(a : float3) => inv_length_sq(a)\n")
        w |> write("{start} s_rsqrt_est(a : float4) => rsqrt_est(a)\n")
        w |> write("{start} s_sincos(x : float) : float2 \{\n")
        w |> write("    var s, c : float\n    sincos(x, s, c)\n    return float2(s, c)\n\}\n")
        w |> write("[export]\ndef rows(var out : float4?) \{\n")
        w |> write("    let v = float3(5167.0, 7178.0, -4013.0)\n")
        w |> write("    let q = float4(6778.0, 5661.0, 286.0, -2237.0)\n")
        w |> write("    unsafe \{\n")
        w |> write("        out[0] = float4(s_dot(v, v), s_hadd(q * q), 0.0, 0.0)\n")
        w |> write("        out[1] = float4(s_fast(v), 0.0)\n")
        w |> write("        out[2] = float4(s_norm3(v), 0.0)\n")
        w |> write("        out[3] = s_norm4(q)\n")
        w |> write("        out[4] = float4(s_reflect(v, v), s_inv_length_sq(v))\n")
        w |> write("        out[5] = float4(s_sincos(-4.0), s_sincos(3.77))\n")
        w |> write("        out[6] = s_rsqrt_est(q * q)\n")
        w |> write("    \}\n\}\n")
    }
}

//! compiles the text `source` as a program of this folder and hands
//! it to `body`
def with_program(t : T?; source : string; body : block<(program : smart_ptr<Program>) : void>) {
    let path = "{get_this_module_dir()}/_vector_forms_text.das"
    var inscope access <- make_file_access("")
    set_file_source(access, path, source)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.keep_symbol_tables = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "the program of the forms compiles: {issues}")
                if (ok) {
                    invoke(body, program)
                }
            }
        }
    }
}

//! the function `name` of the program itself
def function_named(program : smart_ptr<Program>; name : string) : Function? {
    var found : Function?
    program.getThisModule |> for_each_function(name) $(fun) {
        found = fun
    }
    return found
}
