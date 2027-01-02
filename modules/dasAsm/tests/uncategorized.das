options gen2
options indenting = 4

require dastest/testing_boost public
require asm/asm_x64
require daslib/tune
require daslib/cpu_class
require daslib/ast_boost
require daslib/module_path
require daslib/fio
require daslib/strings_boost
require daslib/strings_convert
require strings
require _agent_store

//! compiles the program `client` of this folder, for the JIT driver
//! `driver` with `jit` - an empty one names none - and hands it to
//! `body` when it compiles
def private with_client(t : T?; client : string; jit : bool; driver : string;
                        body : block<(program : smart_ptr<Program>) : void>) {
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.jit_enabled = jit
            cop.jit_dll_mode = false
            cop.jit_driver := driver
            let path = "{get_this_module_dir()}/{client}"
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                if (ok) {
                    invoke(body, program)
                }
            }
        }
    }
}

//! the row of the tune-cut client's function `name` a compile under
//! the JIT driver `driver` stamps, empty when it stamps none
def private stamped_row(t : T?; driver : string; name : string = "cut_add") : string {
    var row = ""
    with_client(t, "_tune_cut_client.das", true, driver) $(program) {
        program |> get_ptr() |> for_each_module() $(mod) {
            mod |> for_each_function(name) $(fn) {
                for (ann in fn.annotations) {
                    continue if (ann.annotation.name != "llvm_code")
                    for (arg in ann.arguments) {
                        if (arg.name == "tune_suffix") {
                            row = string(arg.sValue)
                        }
                    }
                }
            }
        }
    }
    return row
}

[test(description = "a compile under the dasAsm JIT stamps a src= family's row - the row the box takes with no driver named, or where that one needs more than AVX2 the next row of the fallback chain - and leaves a gen= family, which a compile with no driver named stamps, on its reference body", timeout = 1200)]
def test_tune_stamps_under_the_cut(t : T?) {
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    let own = stamped_row(t, "")
    let cut = stamped_row(t, asm)
    t |> success(!empty(own), "with no driver named the function is stamped")
    t |> equal(cut, own == "k512" ? "k2" : own, "the box's row is {own}")
    t |> success(!empty(stamped_row(t, "", "cut_gen")),
                 "with no driver named a gen= row is stamped")
    t |> equal(stamped_row(t, asm, "cut_gen"), "", "under dasAsm a gen= family is not stamped")
}

//! the lines starting with `mark` that the program `client` of this
//! folder prints, interpreted or compiled by the dasAsm JIT
def private client_lines(t : T?; client, mark : string; jit : bool;
                         env : array<string>) : array<string> {
    let exe <- get_command_line_arguments()
    var args <- [exe[0], "-no-module-cache"]
    if (jit) {
        args |> push_from(["-jit", "-jit-no-cache", "-jit-driver",
                           "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"])
    }
    args |> push("{get_this_module_dir()}/{client}")
    var output = ""
    let rc = run_and_capture(args, "", env, output, 300.0)
    t |> equal(rc, 0, output)
    return <- [for (ln in split(output, "\n")); strip(ln); where ln |> starts_with(mark)]
}

//! what the tune-cut client prints when the dasAsm JIT compiles and
//! runs it, with `manifest` as its `DAS_TUNE_MANIFEST` when one is
//! named: the words of its `CUT` line
def private client_says(t : T?; manifest : string) : array<string> {
    var env : array<string>
    if (!empty(manifest)) {
        env |> push("DAS_TUNE_MANIFEST={manifest}")
    }
    let lines <- client_lines(t, "_tune_cut_client.das", "CUT ", true, env)
    let said = empty(lines) ? "" : back(lines)
    var words <- split(said, " ")
    t |> equal(length(words), 7, "the client said {said}")
    return <- words
}

[test(description = "a program the dasAsm JIT compiled names its target by the box cut to the features that JIT encodes: tune_native_target answers those features and a class that asks for no more, and the program prints the answer of the row it was stamped with and of a gen= family's reference body; with a manifest named, where no tune policy and no status init run, the target is cut the same way, and tune_process_target asked by the running program answers the same target", timeout = 1200)]
def test_tune_native_target_under_the_cut(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    let row = stamped_row(t, asm)
    let cut = "{uint(tune_native_target().features & ASM_JIT_FEATURES)}"
    for (manifest in ["", "{get_this_module_dir()}/_no_such_manifest.json"]) {
        var inscope words <- client_says(t, manifest)
        continue if (length(words) != 7)
        if (empty(manifest)) {
            t |> equal(words[1], "{3 + (row == "k2" ? 2 : 0)}", "the answer of the row {row}")
            t |> equal(words[4], "3", "the gen= family answers with its reference body")
        }
        t |> equal(words[2], cut, "the features of the box that this JIT encodes")
        let klass = cpu_class_of(words[3])
        t |> success(klass != CpuClass.none, "the class {words[3]} is a class")
        t |> equal(uint(jit_cpu_class_row(klass).features & ~ASM_JIT_FEATURES), 0u,
                   "the class {words[3]} asks for nothing this JIT has no encoding for")
        t |> equal("{words[5]} {words[6]}", "{words[2]} {words[3]}",
                   "the process target asked at run time is cut as the box's is")
    }
}

[test(description = "a function that invoke_in_context runs in the context of another program reads and writes the globals of that context, which lie at other offsets there")]
def test_globals_of_another_program(t : T?) {
    start_store()
    store_second(5)
    t |> equal(store_state(), 100)
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    with_client(t, "_agent_client.das", true, asm) $(program) {
        simulate(program) $(simulated; _context; errors) {
            t |> success(simulated, "{errors}")
        }
    }
    t |> equal(store_state(), 2103, "the client's two calls reach the store's own arrays")
}

//! counts, in the visited function, the pointers the loop walk made,
//! the steps it computes in front of a loop, and the elements still
//! reached by an index from another pointer
class private WalkerCount : AstVisitor {
    count : int
    steps : int
    indexed : int
    def override preVisitExprLetVariable(expr : ExprLet?; arg : VariablePtr;
                                         lastArg : bool) : void {
        let name = string(arg.name)
        if (name |> starts_with("`walk`")) {
            let is_step = name |> ends_with("`step")
            count += is_step ? 0 : 1
            steps += is_step ? 1 : 0
        }
    }
    def override preVisitExprAt(expr : ExprAt?) : void {
        let walks = (expr.subexpr is ExprVar
            && string((expr.subexpr as ExprVar).name) |> starts_with("`walk`"))
        indexed += walks ? 0 : 1
    }
}

//! how many pointers walk in each function of the loop-walk client
def private walker_counts(t : T?; jit : bool; driver : string) : table<string; int> {
    var res : table<string; int>
    with_client(t, "_loop_walk_client.das", jit, driver) $(program) {
        program |> program_for_each_module() $(m) {
            return if (m != get_this_module(program) && m.name != "_loop_walk_module")
            m |> for_each_function("") $(fn) {
                var counter = new WalkerCount()
                make_visitor(*counter) $(adapter) {
                    visit(fn, adapter)
                }
                res |> insert(string(fn.name), counter.count)
                res |> insert("steps of {fn.name}", counter.steps)
                res |> insert("indexed in {fn.name}", counter.indexed)
                unsafe {
                    delete counter
                }
            }
        }
    }
    return <- res
}

[test(description = "a file with `options _optimize_loops` gets, when the dasAsm JIT is the driver and not with no driver named or no JIT, as many walking pointers in each function as the shape allows - one for every pointer indexed in an innermost loop by a step the loop leaves alone, constant or variable, one for indices a constant apart, none for an index that is not linear, is unsigned, has a step or an offset that moves in the loop, in its source or in a block it calls, has a product of more than eight variables, or is read only under a condition, and none in a loop that skips a pass - a module it requires that does not set the option gets none, and the program answers what the interpreter answers", timeout = 1200)]
def test_loop_walk(t : T?) {
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    var checked = 0
    let walked_by_name <- walker_counts(t, true, asm)
    for (name, count in keys(walked_by_name), values(walked_by_name)) {
        let at = rfind(name, "_")
        let want = at < 0 ? -1 : (try_to_int(slice(name, at + 1)) ?? -1)
        continue if (want < 0 || find(name, " ") >= 0)
        t |> equal(count, want, "the pointers that walk in {name}")
        checked ++
    }
    t |> equal(checked, 85, "every shape of the client was compiled")
    let steps = walked_by_name?["steps of struct_fields_1"] ?? -1
    t |> equal(steps, 0, "a constant step is added as it is")
    t |> equal(walked_by_name?["steps of variable_step_1"] ?? -1, 1, "another one is computed once")
    let left = walked_by_name?["indexed in condition_joins_1"] ?? -1
    t |> equal(left, 0, "an access under a condition joins the pointer that walks")
    for (jit in [false, true]) {
        var inscope plain_by_name <- walker_counts(t, jit, "")
        t |> success(!empty(plain_by_name), "the client compiles")
        let how = jit ? "no driver named" : "no JIT"
        for (name, count in keys(plain_by_name), values(plain_by_name)) {
            continue if (find(name, " ") >= 0)
            t |> equal(count, 0, "no pointer walks in {name} with {how}")
        }
    }
    return if (!host_is_x64())
    let none : array<string>
    let plain <- client_lines(t, "_loop_walk_client.das", "WALK ", false, none)
    let walked <- client_lines(t, "_loop_walk_client.das", "WALK ", true, none)
    t |> equal(length(plain), checked, "the client printed a line a shape")
    t |> equal(length(plain), length(walked))
    for (a, b in plain, walked) {
        t |> equal(b, a)
    }
}

def private hint_bodies_by_name(t : T?; jit : bool; driver : string) : table<string; string> {
    var res : table<string; string>
    with_client(t, "_llvm_hints_client.das", jit, driver) $(program) {
        get_this_module(program) |> for_each_function("") $(fn) {
            res |> insert(string(fn.name), describe(fn.body))
        }
    }
    return <- res
}

def private loop_hints(t : T?; client, name, driver : string) : string {
    var hints : array<string>
    with_client(t, client, true, driver) $(program) {
        get_this_module(program) |> for_each_function(name) $(fn) {
            for (e in (fn.body as ExprBlock).list) {
                continue if (!(e is ExprFor))
                for (a in (e as ExprFor).annotations) {
                    hints |> push(string(a.name))
                }
            }
        }
    }
    return join(hints, " ")
}

[test(description = "when the dasAsm JIT is the driver a call of a function with hint(alwaysinline) is spliced and a loop with [unroll_full] is unrolled, a call of one whose hint is false or that is [never_inline] a loop with no hint and a loop of a function that carries [sideeffects] stay, the last with the one hint its author wrote, a file that turns loop_unroll_full off keeps its loop, with no driver named or no JIT all of them stay, and the program prints what the interpreter prints", timeout = 1200)]
def test_llvm_hints(t : T?) {
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    for (jit, driver in [true, true, false], [asm, "", asm]) {
        var inscope bodies <- hint_bodies_by_name(t, jit, driver)
        let hints_apply = jit && !empty(driver)
        let setup = "jit {jit}, driver '{driver}'"
        let still_called = find(bodies?["target_hinted"] ?? "", "hinted_sum(") >= 0
        t |> equal(still_called, !hints_apply, "hint(alwaysinline), {setup}")
        let still_loops = find(bodies?["target_unroll_full"] ?? "", "for ") >= 0
        t |> equal(still_loops, !hints_apply, "[unroll_full], {setup}")
        t |> success(find(bodies?["target_plain"] ?? "", "plain_sum(") >= 0, "hint off, {setup}")
        let kept = bodies?["target_kept"] ?? ""
        t |> success(find(kept, "kept_sum(") >= 0, "[never_inline], {setup}")
        t |> success(find(bodies?["target_no_unroll"] ?? "", "for ") >= 0, "no hint, {setup}")
        t |> success(find(bodies?["target_annotated"] ?? "", "for ") >= 0, "[sideeffects], {setup}")
    }
    let hints = loop_hints(t, "_llvm_hints_client.das", "target_annotated", asm)
    t |> equal(hints, "unroll_full", "the loop that stays has its author's hint and no other")
    let own_choice = loop_hints(t, "_llvm_hints_off_client.das", "target_own_choice", asm)
    t |> equal(own_choice, "unroll_full", "a file that turns loop_unroll_full off keeps its loop")
    return if (!host_is_x64())
    let none : array<string>
    let plain <- client_lines(t, "_llvm_hints_client.das", "HINT ", false, none)
    let native <- client_lines(t, "_llvm_hints_client.das", "HINT ", true, none)
    t |> equal(length(plain), 2, "the client printed its two lines")
    t |> equal(join(native, "|"), join(plain, "|"))
}

[test(description = "a process whose DAS_JIT_BASELINE names the x86-avx2 class, which names AVX2, FMA and F16C and no AVX, is built for AVX too: host_features answers the features of the class that the dasAsm JIT encodes, and AVX")]
def test_named_class_is_built_with_avx(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let lines <- client_lines(t, "_host_features_client.das", "FEATURES ", false,
                              ["DAS_JIT_BASELINE=x86-avx2", "DAS_JIT_X64_FORCE_FEATURES="])
    let class_set = jit_cpu_class_row(CpuClass.x86_avx2).features & ASM_JIT_FEATURES
    t |> equal(empty(lines) ? "" : back(lines), "FEATURES {uint(class_set | CpuFeatures.avx)}",
               "the features of the class and AVX")
}
