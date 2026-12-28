options gen2
options rtti

require daslib/ast
require daslib/rtti
require daslib/ast_boost
require dastest/testing_boost public
require strings
require daslib/strings_boost
require _optimized_body_helper

def private has(s, sub : string) : bool => find(s, sub) >= 0

class private CalledFunctions : AstVisitor {
    names : table<string>
    def override preVisitExprCall(var expr : ExprCall?) : void {
        names |> insert("{expr.func.name}")
    }
    def override preVisitExprOp2(var expr : ExprOp2?) : void {
        names |> insert("{expr.func.name}")
    }
}

//! what the program `source` calls, operators included, in the places
//! `walk` visits; `library` is its module `lib`
def private calls_in(t : T?; source, library : string; policy : FloatMode;
                     walk : block<(mod : Module?; var adapter : VisitorAdapter?) : void>
                     ) : table<string> {
    var visitor = new CalledFunctions()
    with_compiled(t, "options gen2\nrequire math\n{source}", {"lib" => "options gen2\n{library}"},
                  policy) $(program, _log) {
        make_visitor(*visitor) $(adapter) {
            invoke(walk, get_this_module(program), adapter)
        }
    }
    var names <- visitor.names
    unsafe {
        delete visitor
    }
    return <- names
}

//! what the functions with `fn` in their name call
def private called_functions(t : T?; source, library, fn : string;
                             policy : FloatMode = FloatMode.unspecified) : table<string> {
    return <- calls_in(t, source, library, policy) $(mod, adapter) {
        for_each_function(mod, "") $(func) {
            if (has("{func.name}", fn)) {
                visit(func, adapter)
            }
        }
    }
}

def private called_by_globals(t : T?; source : string) : table<string> {
    return <- calls_in(t, source, "module lib\n", FloatMode.unspecified) $(mod, adapter) {
        for_each_global(mod) $(value) {
            visit(value.init, adapter)
        }
    }
}

let private MATH_CALLS = ("[export]\n" +
    "def target(x : float; v : float4; m : float4x4; d : double) : float " +
    "=> sin(x) + rcp_est(x) + atan_est(x) + sqrt(x) + (m * v).x + float(pow(d, d))\n")

[test(description = "in a strict_math module a call of math goes to the strict twin, an operator of matrices too, an estimate goes to the exact function, and a function without a twin stays; without the option nothing changes")]
def test_strict_calls_twins(t : T?) {
    let strict <- called_functions(t, "options strict_math\n{MATH_CALLS}", "module lib\n", "target")
    for (name in ["__strict_sin", "rcp", "__strict_atan", "sqrt", "__strict_*", "__strict_pow"]) {
        t |> success(key_exists(strict, name), "strict code calls {name}: {strict}")
    }
    let plain <- called_functions(t, MATH_CALLS, "module lib\n", "target")
    for (name in ["sin", "rcp_est", "atan_est", "sqrt", "*", "pow"]) {
        t |> success(key_exists(plain, name), "plain code calls {name}: {plain}")
    }
    let policy <- called_functions(t, "options fast_math\n{MATH_CALLS}", "module lib\n", "target",
        FloatMode.strict)
    t |> success(key_exists(policy, "__strict_sin"), "the policy beats fast_math: {policy}")
}

[test(description = "a lambda, its finalizer, a generator and an @@ function of a strict generic are strict in a plain caller's module, and an [inline] function of a plain module calls the twin once it stands in a strict caller")]
def test_strict_reaches_generated_functions(t : T?) {
    let library = ("options strict_math\nmodule lib public\nrequire math\n" +
        "def sine_of(x : auto(TT)) => @(y : TT) : TT => sin(x + y)\n" +
        "var public g_last = 0.0\n" +
        "def closing(x : auto(TT)) => @() \{\n    pass\n\} finally \{\n    g_last = cos(x)\n\}\n" +
        "def local_wave(x : auto(TT)) => @@(y : TT) : TT => tan(y)\n" +
        "def sines(x : auto(TT)) \{\n    return <- generator<TT>() <| $() \{\n" +
        "        yield sin(x)\n        return false\n    \}\n\}\n")
    let head = "require lib\n[export]\ndef target(x : float) : float"
    let in_lambda <- called_functions(t, "{head} => invoke(sine_of(x), x)\n", library, "lambda")
    t |> success(key_exists(in_lambda, "__strict_sin"), "the lambda is strict: {in_lambda}")
    let in_finalizer <- called_functions(t,
        ("{head} \{\n    var f <- closing(x)\n" +
            "    unsafe \{\n        delete f\n    \}\n    return g_last\n\}\n"),
        library, "finalizer")
    t |> success(key_exists(in_finalizer, "__strict_cos"),
        "its finalizer is strict: {in_finalizer}")
    let in_local <- called_functions(t, "{head} => invoke(local_wave(x), x)\n", library, "function")
    t |> success(key_exists(in_local, "__strict_tan"), "the @@ function is strict: {in_local}")
    let user = ("{head} \{\n    for (y in sines(x)) \{\n" +
        "        return y\n    \}\n    return 0.0\n\}\n")
    let in_generator <- called_functions(t, user, library, "lambda")
    t |> success(key_exists(in_generator, "__strict_sin"),
        "the generator is strict: {in_generator}")
    let helper = ("module lib public\nrequire math\n" +
        "[inline]\ndef wave(x : float) : float => sin(x) + 1.0\n")
    let caller = "require lib\n[export]\ndef target(x : float) : float => wave(x)\n"
    let spliced <- called_functions(t, "options strict_math\n{caller}", helper, "target")
    t |> success(key_exists(spliced, "__strict_sin"), "the spliced body is strict: {spliced}")
    t |> success(!key_exists(spliced, "wave"), "the helper is spliced: {spliced}")
    let plain <- called_functions(t, caller, helper, "target")
    t |> success(key_exists(plain, "sin"), "a plain caller keeps sin: {plain}")
}

[test(description = "a default argument of a strict_math library calls the twin in a plain caller, and so does the object of a with in strict code")]
def test_strict_twin_by_its_full_name(t : T?) {
    let library = ("options strict_math\nmodule lib public\nrequire math\nvar public g_x = 1.0\n" +
        "[never_inline]\ndef shifted(x : float; y : float = sin(g_x)) : float => x + y\n")
    let user = "require lib\n[export]\ndef target(x : float) : float => shifted(x)\n"
    let by_default <- called_functions(t, user, library, "target")
    t |> success(key_exists(by_default, "__strict_sin"), "a strict default: {by_default}")
    let picked = ("options strict_math\nstruct Cell \{\n    v : float\n\}\nvar cells : Cell[4]\n" +
        "[export]\ndef target(x : float) : float \{\n    with (cells[int(sin(x))]) \{\n" +
        "        return v\n    \}\n\}\n")
    let in_with <- called_functions(t, picked, "module lib\n", "target")
    t |> success(key_exists(in_with, "__strict_sin"), "the object of a with: {in_with}")
}

[test(description = "the initializer of a global calls the twin and keeps x+0.0 in a strict_math module, and does neither in a fast_math one")]
def test_strict_global_initializers(t : T?) {
    let source = ("var g_x = 1.0\nvar g_sine = sin(g_x)\nvar g_sum = g_x + 0.0\n" +
        "[export]\ndef target() : float => g_sine + g_sum\n")
    let strict <- called_by_globals(t, "options strict_math\n{source}")
    t |> success(key_exists(strict, "__strict_sin") && key_exists(strict, "+"), "strict: {strict}")
    let fast <- called_by_globals(t, "options fast_math\n{source}")
    t |> success(key_exists(fast, "sin") && !key_exists(fast, "+"), "fast: {fast}")
}

[test(description = "the instance of a strict_math library's generic keeps x+0.0 in a plain and in a fast_math caller's module, and under the policy fast_math x*0.0 folds in a module without an option")]
def test_each_function_folds_by_its_own_mode(t : T?) {
    let library = ("options strict_math\nmodule lib public\n" +
        "[never_inline]\ndef kept(x : auto(TT)) : TT => (x + TT(0.0)) * TT(3.0)\n")
    let caller = "require lib\n[export]\ndef target(x : float) : float => kept(x)\n"
    for (head in ["", "options fast_math\n"]) {
        var inscope instance <- called_functions(t, "{head}{caller}", library, "kept")
        t |> success(key_exists(instance, "+"), "a caller with '{head}': {instance}")
    }
    let product = "[export]\ndef target(x : float) : float => x * 0.0\n"
    for (policy in [FloatMode.unspecified, FloatMode.fast]) {
        var inscope names <- called_functions(t, product, "module lib\n", "target", policy)
        t |> equal(key_exists(names, "*"), policy == FloatMode.unspecified, "{policy}: {names}")
    }
}

[test(description = "a shared module that another compile left in the process is strict in a program under the policy strict_math and stays without a mode in the programs before and after it")]
def test_strict_policy_compiles_its_own_shared_modules(t : T?) {
    let library = ("options gen2\nmodule strict_policy_shared shared public\n" +
        "[export]\ndef same(x : float) : float => x\n")
    let source = ("options gen2\nrequire strict_policy_shared\n" +
        "[export]\ndef target(x : float) : float => same(x)\n")
    for (policy in [FloatMode.unspecified, FloatMode.strict, FloatMode.unspecified]) {
        var seen = 0
        with_compiled(t, source, {"strict_policy_shared" => library}, policy) $(program, _log) {
            for_each_function(find_module(program, "strict_policy_shared"), "same") $(func) {
                seen++
                t |> equal(get_float_mode(func), policy)
            }
        }
        t |> equal(seen, 1, "the module has its function under {policy}")
    }
}

[test(description = "the optimizer's log says why an [inline] call across float modes stays a call: it names the callee and the option of its module")]
def test_declined_splice_names_the_option(t : T?) {
    let caller = ("options gen2\nrequire lib\n" +
        "[export]\ndef target(x : float) : float => tripled(x)\n")
    for (option in ["strict_math", "fast_math"]) {
        let library = ("options gen2\noptions {option}\nmodule lib public\n" +
            "[inline]\ndef tripled(x : float) : float => x * 3.0 + 1.0\n")
        with_compiled(t, caller, {"lib" => library}, FloatMode.unspecified) $(_program, log) {
            t |> success(has(log, "declined tripled - it is compiled with options {option} "), log)
        }
    }
}

[test(description = "a strict_math module keeps f*0, f-f, a division by a constant, a negated compare, x+0.0 and a chain of constants as written, the same functions fold in a fast_math module, and i+0 of an int folds in both")]
def test_strict_keeps_float_operations(t : T?) {
    let source = build_string() $(w) {
        w |> write("def mul_zero(f : float) : float => f * 0.0\n")
        w |> write("def sub_self(f : float) : float => f - f\n")
        w |> write("def quotient(f : float) : float => f / 4.0\n")
        w |> write("def flip(f : float) : bool => !(f < 4.0)\n")
        w |> write("def add_zero(f : float) : float => f + 0.0\n")
        w |> write("def chain(f : float) : float => (f + 1.0) + 2.0\n")
        w |> write("def add_int_zero(i : int) : int => i + 0\n")
    }
    let exported = replace(source, "def ", "[export]\ndef ")
    for (head in ["options strict_math\n", "options fast_math\n"]) {
        let strict = head |> starts_with("options strict")
        for (fn, kept in ["mul_zero", "sub_self", "quotient", "flip", "add_zero", "chain"],
                ["*", "-", "/", "!", "+", "2f"]) {
            let b = compiled_body_of(t, "folds", "options gen2\n{head}{exported}", fn)
            t |> equal(has(b, kept), strict, "{fn} under {head}: {b}")
        }
        let whole = compiled_body_of(t, "folds", "options gen2\n{head}{exported}", "add_int_zero")
        t |> success(!has(whole, "+"), "i+0 of an int folds under {head}: {whole}")
    }
}

[test(description = "a module with both options strict_math and fast_math does not compile and says so")]
def test_strict_and_fast_exclude_each_other(t : T?) {
    let source = ("options gen2\noptions strict_math\noptions fast_math\n" +
        "[export]\ndef main() \{ pass; \}\n")
    let refusal = "options strict_math and options fast_math exclude each other"
    compile("both", source, CodeOfPolicies()) $(ok; _program; issues) {
        t |> success(!ok, "it compiles")
        t |> success(has("{issues}", refusal), "the error: {issues}")
    }
}

[test(description = "get_float_mode answers the mode of the module a function was written in, for its lambdas too, and strict for every function under the policy")]
def test_float_mode_of_a_function(t : T?) {
    let source = "[export]\ndef named() : lambda<() : int> => @() => 1\n"
    for (head, mode in ["", "options strict_math\n", "options fast_math\n"],
            [FloatMode.unspecified, FloatMode.strict, FloatMode.fast]) {
        for (policy in [false, true]) {
            using() $(var cop : CodeOfPolicies) {
                cop.strict_math = policy
                compile("modes", "options gen2\n{head}{source}", cop) $(ok; program; issues) {
                    t |> success(ok, "compiles: {issues}")
                    var seen = 0
                    for_each_function(get_this_module(program), "") $(func) {
                        seen++
                        t |> equal(get_float_mode(func), policy ? FloatMode.strict : mode,
                            "{func.name} under '{head}', policy {policy}")
                    }
                    t |> success(seen >= 2, "the lambda is a function of its own")
                }
            }
        }
    }
}

[test(description = "a method of a strict_math library's struct template is strict in the plain module that makes the structure, the lambda of a fast_math library's generic is fast there, and a generic of a library without the option is strict in a strict module")]
def test_float_mode_of_an_instance(t : T?) {
    let box = ("options strict_math\nmodule lib public\nrequire math\n" +
        "require daslib/typemacro_boost public\n" +
        "[template_structure(TT)]\nstruct template TBox \{\n" +
        "    v : TT\n    def const wave() => sin(v)\n\}\n")
    let user = ("require lib\ntypedef Box = $TBox<float>\n" +
        "[export]\ndef target(x : float) : float \{\n" +
        "    let b = Box(v = x)\n    return b.wave()\n\}\n")
    let in_method <- called_functions(t, user, box, "wave")
    t |> success(key_exists(in_method, "__strict_sin"), "the method is strict: {in_method}")
    let scaled = ("options gen2\noptions fast_math\nmodule lib public\n" +
        "def scaled(x : auto(TT)) => @(y : TT) : TT => x * y\n")
    let scaled_user = ("options gen2\nrequire lib\n" +
        "[export]\ndef target(x : float) : float => invoke(scaled(x), x)\n")
    var lambdas = 0
    with_compiled(t, scaled_user, {"lib" => scaled}, FloatMode.unspecified) $(program, _log) {
        for_each_function(get_this_module(program), "") $(func) {
            if (has("{func.name}", "lambda")) {
                lambdas++
                t |> equal(get_float_mode(func), FloatMode.fast, "{func.name}")
            }
        }
    }
    t |> success(lambdas > 0, "the lambda is a function of its own")
    let library = ("module lib public\nrequire math\n" +
        "[never_inline]\ndef wave(x : auto(TT)) : TT => sin(x) * TT(3.0)\n")
    let caller = ("require lib\n" +
        "[export]\ndef target(x : float) : float => wave(x)\n")
    let strict <- called_functions(t, "options strict_math\n{caller}", library, "wave")
    t |> success(key_exists(strict, "__strict_sin"), "the instance is strict: {strict}")
    let plain <- called_functions(t, caller, library, "wave")
    t |> success(key_exists(plain, "sin"), "a plain module's instance is not: {plain}")
}

[test(description = "get_float_mode of no function is unspecified")]
def test_float_mode_of_no_function(t : T?) {
    t |> equal(get_float_mode(null), FloatMode.unspecified)
}
