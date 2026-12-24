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
require strings
require _agent_store

//! the row of the tune-cut client's function `name` a compile under
//! the JIT driver `driver` stamps, empty when it stamps none
def private stamped_row(t : T?; driver : string; name : string = "cut_add") : string {
    var row = ""
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.jit_enabled = true
            cop.jit_driver := driver
            let client = "{get_this_module_dir()}/_tune_cut_client.das"
            compile_file(client, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                return if (!ok)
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

//! what the tune-cut client prints when the dasAsm JIT compiles and
//! runs it, with `manifest` as its `DAS_TUNE_MANIFEST` when one is
//! named: the words of its `CUT` line
def private client_says(t : T?; manifest : string) : array<string> {
    let exe <- get_command_line_arguments()
    let asm = "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
    let client = "{get_this_module_dir()}/_tune_cut_client.das"
    var env : array<string>
    if (!empty(manifest)) {
        env |> push("DAS_TUNE_MANIFEST={manifest}")
    }
    var output = ""
    let rc = run_and_capture([exe[0], "-no-module-cache", "-jit", "-jit-no-cache", "-jit-driver",
                              asm, client], "", env, output, 300.0)
    t |> equal(rc, 0, output)
    var said = ""
    for (ln in split(output, "\n")) {
        if (ln |> starts_with("CUT ")) {
            said = strip(ln)
        }
    }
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
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            cop.jit_enabled = true
            cop.jit_dll_mode = false
            cop.jit_driver := "{get_das_root()}/modules/dasAsm/asm/just_in_time_x64_asm.das"
            let client = "{get_this_module_dir()}/_agent_client.das"
            compile_file(client, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                return if (!ok)
                simulate(program) $(simulated; _context; errors) {
                    t |> success(simulated, "{errors}")
                }
            }
        }
    }
    t |> equal(store_state(), 2103, "the client's two calls reach the store's own arrays")
}
