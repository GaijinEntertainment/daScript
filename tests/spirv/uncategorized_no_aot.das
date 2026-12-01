options gen2
options no_aot     // invokes the compiler at runtime (compile_file) — not AOT-linkable

require dastest/testing_boost public
require daslib/ast
require daslib/ast_boost
require daslib/strings_boost
require spirv/spirv_grammar
require spirv/spirv_dis
require strings

// Lint compiles with folding off, so a const global keeps the initializer as written. The emitter
// still needs its value -- for a constant `let` it lowers to an OpConstant, and for a named layout
// index it decorates with. Both must ask the compiler what such an expression is worth instead of
// taking only the shapes that are already constant, or every shader-bearing module is unlintable.
def fixture_path() : string => "{get_das_root()}/tests/spirv/_lint_fold_fixture.das"

def shader_words(program : ProgramPtr; name : string) : array<uint> {
    var words : array<uint>
    let gv = find_variable(get_this_module(program), name)
    let unpack = gv != null ? gv.init ?as ExprCall : null
    if (unpack != null && length(unpack.arguments) == 2) {
        let count = (unpack.arguments[1] ?as ExprConstInt)?.value ?? 0
        let blob = unpack.arguments[0] ?as ExprConstString
        if (blob != null && length(blob.value) == count * 4) {
            var bytes <- to_bytes(blob.value)
            words |> resize(count)
            if (count > 0) {
                unsafe {
                    memcpy(addr(words[0]), addr(bytes[0]), count * 4)
                }
            }
            delete bytes
        }
    }
    return <- words
}

[test(description = "A shader module compiles to SPIR-V when constant folding is off, as under the lint policies.")]
def test_shader_compiles_with_folding_off(t : T?) {
    t |> run("a shader module compiles under the lint policies") <| @(t : T?) {
        var inscope access <- make_file_access("")
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                cop.export_all = true
                cop.lint_check = true
                cop.no_optimizations = true
                cop.no_infer_time_folding = true
                compile_file(fixture_path(), access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                    t |> success(ok, "the fixture did not compile: {issues}")
                    t |> success(program != null, "no program")
                    if (!ok || program == null) return
                    // pin the folded VALUES, not just compiles-clean: a get_const_expr answering
                    // the wrong number would still compile.
                    var words <- shader_words(program, "fold_spv")
                    t |> success(length(words) > 5, "fold_spv has no instructions past the 5-word header")
                    t |> success(op_has_operand_pair(words, SpvOp.ExecutionMode, uint(SpvExecutionMode.LocalSize), 48u),
                        "LocalSize x is not 48 (FOLD_LOCAL = 3 * 16)")
                    t |> success(op_has_operand_pair(words, SpvOp.Decorate, uint(SpvDecoration.Binding), 7u),
                        "Binding is not 7 (FOLD_SLOT = 3 + 4)")
                    t |> success(op_has_operand_pair(words, SpvOp.Decorate, uint(SpvDecoration.DescriptorSet), 1u),
                        "DescriptorSet is not 1 (FOLD_SET = 3 - 2)")
                    t |> success(op_has_operand_at(words, SpvOp.Constant, 2, 6u),
                        "no OpConstant 6 (FOLD_ALIAS = FOLD_SCALE = 2u * 3u)")
                    delete words
                }
            }
        }
    }
}

//! what a compile of `path` made of its classes, functions and
//! globals, a line each: `template` or `live <name>` (a class:
//! `class <name>`), `filled` or `empty <name>` for a global
def private compiled_names(path : string) : string {
    var text = "\n"
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.export_all = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                if (!ok || program == null) {
                    text = "compile failed: {issues}"
                    return
                }
                for_each_structure(get_this_module(program)) $(var st) {
                    let kind = st.flags.isTemplate ? "template" : "live"
                    text = "{text}{kind} class {st.name}\n"
                }
                for_each_function(get_this_module(program), "") $(var fn) {
                    let kind = fn.moreFlags.isTemplate ? "template" : "live"
                    text = "{text}{kind} {fn.name}\n"
                }
                for_each_global(get_this_module(program)) $(var glob) {
                    let kind = glob.init != null ? "filled" : "empty"
                    text = "{text}{kind} {glob.name}\n"
                }
            }
        }
    }
    return text
}

[test(description = "A kernel class and its same-module base are templates after emission, with their methods and constructors, a class with two kernels retires after both shaders exist, and a static method, a same-named function and a base a compiled class shares stay; a module that says the keep option keeps its classes; a module that uses a retired class does not compile.", timeout = 1200)]
def test_kernel_class_retirement(t : T?) {
    let dir = "{get_das_root()}/tests/spirv"
    t |> run("a class retires with its base once its shader exists") <| @(t : T?) {
        let names = compiled_names("{dir}/_kernel_class_retire_fixture.das")
        for (name in fixed_array("class RetKern", "class RetBase", "RetKern`kern",
                                 "RetBase`gain", "RetKern", "RetBase")) {
            t |> success(find(names, "\ntemplate {name}\n") >= 0, "{name} is a template: {names}")
        }
        t |> success(find(names, "\nlive RetKern`twice\n") >= 0,
            "a static method stays compiled: {names}")
        t |> success(find(names, "\nlive RetKern\n") >= 0,
            "a function named as the class that does not return it stays: {names}")
    }
    t |> run("a class with two kernels retires after both shaders exist") <| @(t : T?) {
        let names = compiled_names("{dir}/_kernel_class_retire_fixture.das")
        for (name in fixed_array("template class RetTwo", "template RetTwo`first",
                                 "template RetTwo`second", "filled ret2_first_spv",
                                 "filled RetTwo`second`spirv")) {
            t |> success(find(names, "\n{name}\n") >= 0, "{name}: {names}")
        }
    }
    t |> run("a shell class between two kernel classes retires with them") <| @(t : T?) {
        let names = compiled_names("{dir}/_kernel_class_retire_fixture.das")
        for (name in fixed_array("class RetOwner", "class RetShell", "class RetMid",
                                 "class RetLeaf", "RetShell`shift")) {
            t |> success(find(names, "\ntemplate {name}\n") >= 0, "{name} is a template: {names}")
        }
        var stamped = 0
        var live = 0
        for (line in split(names, "\n")) {
            if (find(line, "owner_gain`") >= 0) {
                stamped++
                live += starts_with(line, "template ") ? 0 : 1
            }
        }
        t |> success(stamped > 0 && live == 0,
            "a generic instance that names a retired ancestor is a template: {names}")
    }
    t |> run("a base a compiled class also derives from stays") <| @(t : T?) {
        let names = compiled_names("{dir}/_kernel_class_retire_fixture.das")
        for (name in fixed_array("template class RetSharedKern", "live class RetShared",
                                 "live RetShared`bias", "live class RetSharedCpu")) {
            t |> success(find(names, "\n{name}\n") >= 0, "{name}: {names}")
        }
    }
    t |> run("options _keep_kernel_classes keeps a module's own classes") <| @(t : T?) {
        let kept = compiled_names("{dir}/_kernel_class_keep_fixture.das")
        for (name in fixed_array("live class KeptKern", "live KeptKern`kern", "live KeptKern")) {
            t |> success(find(kept, "\n{name}\n") >= 0, "{name}: {kept}")
        }
    }
    t |> run("a module compile that uses a retired class is refused") <| @(t : T?) {
        let used = compiled_names("{dir}/_fail_closed/_fc_kernel_class_used.das")
        t |> success(find(used, "uses template function FcUsedKern") >= 0,
            "the module compile reports the use: {used}")
    }
}
