options gen2
options intern_strings
options force_inscope_pod
options indenting = 4
options very_safe_context = false
options stack = 65536

module jit_x64_link shared private

require asm/asm_x64
require asm/jit_x64
require asm/jit_x64_blob
require asm/jit_x64_walk
require asm/jit_x64_hints
require daslib/ast_boost
require daslib/clargs
require daslib/rtti
require strings

//! the hook of the x86-64 JIT: when a program is simulated with JIT
//! on, every function it uses is offered to the compiler, and the
//! ones that compile run native code. A function that does not
//! compile stays with the interpreter, and native code that calls it
//! goes through the interpreter for that call
[simulate_macro(name = "jit_x64")]
class JitX64 : AstSimulateMacro {
    //! runs before the bodies are simulated: a function that gets
    //! native code here is never simulated
    def override simulateFunctions(prog : Program?; var ctx : Context?) : bool =>
        jit_wanted(prog) && !links_aot(prog) && jit_program(prog, *ctx, true)

    //! compiles the macro context of this module, whose macro is made
    //! after its bodies, so the step above never sees it, and the
    //! functions of a program that linked to AOT code and have none
    def override simulate(prog : Program?; var ctx : Context?) : bool {
        let own = is_compiling_macros_in_module("jit_x64_link")
        let loaded_from_blob = is_jit_function(@@jit_program)
        return true if (!jit_wanted(prog) || (own ? loaded_from_blob : !links_aot(prog)))
        jit_program(prog, *ctx, false)
        return true
    }
}

//! true when the program stays interpreted: a heap collection walks
//! the frames of the functions that can reach it, and a native frame
//! is not one it can walk. A function that can reach a collection and
//! holds something the collector must see leaves the whole program to
//! the interpreter
def private walked_by_collector(var candidates : array<Function?>) : bool {
    var reasons = 0
    var first = ""
    for (fun in candidates) {
        let why = collect_carrier_violation(fun)
        continue if (empty(why))
        if (reasons == 0) {
            first = "function '{fun.name}' can reach heap_collect, and {why}"
        }
        reasons ++
    }
    return false if (reasons == 0)
    let others = reasons > 1 ? ", and {reasons - 1} more like it" : ""
    to_log(LOG_WARNING, "jit_x64: the program stays interpreted: {first}{others}; mark such a " +
        "function [no_jit] or [unsafe_heap_collect]\n")
    return true
}

def private foreign_globals(prog : Program?) : table<uint64> {
    var queue : array<Function?>
    prog |> for_each_module() $(mod) {
        mod |> for_each_function("") $(fun) {
            if (fun.moreFlags.pinvoke && !fun.flags.builtIn && is_used(prog, fun)) {
                queue |> push(fun)
            }
        }
    }
    var seen, res : table<uint64>
    while (!empty(queue)) {
        var fun = back(queue)
        queue |> pop()
        continue if (seen |> key_exists(intptr(fun)))
        seen |> insert(intptr(fun))
        get_use_global_variables(fun) $(_) {
            res |> insert(intptr(fun))
        }
        get_use_functions(fun) $(callee) {
            if (!callee.flags.builtIn) {
                queue |> push(callee)
            }
        }
    }
    return <- res
}

//! the whole number the command line gave, `from_cli`, or when it
//! gave none the one the program's option `name` holds; 0 for neither
def private asked(prog : Program?; from_cli : int; name : string) : int =>
    from_cli > 0 ? from_cli : ((prog._options |> find_arg(name)) ?as tInt ?? 0)

//! writes the blob and its map beside the source, and the map to the
//! perf map
def private dump_program(jit : JitProgram; code : NativeCode; source, dir : string) {
    let map <- jit_map(jit, code, source)
    let prefix = dump_prefix(map.source, dir)
    if (write_dump(map, jit.a.code, prefix)) {
        to_log(LOG_WARNING, "jit_x64: dumped {prefix}.bin and .map\n")
    } else {
        to_log(LOG_ERROR, "jit_x64: could not write {prefix}.bin and .map\n")
    }
    append_perf_map(map)
}

def private save_program(var jit : JitProgram; code : NativeCode; prog : Program?) {
    return if (code.size == 0 || jit.holds_process_address || jit.debug_frames)
    let key = blob_key(prog)
    return if (key == 0ul)
    var blob <- blob_of(jit, code, key)
    if (!save_blob(blob)) {
        to_log(LOG_WARNING, "jit_x64: could not save the native code of the context\n")
    }
}

def private compile_program(var jit : JitProgram; prog : Program?; var ctx : Context;
                            before_bodies : bool) : bool {
    let started = ref_time_ticks()
    let everything = prog.policies.jit_jit_all_functions
    let cli <- jit_x64_cli_options()
    jit.dump = ((cli |> is_ok() && (cli |> unwrap).dump)
        || ((prog._options |> find_arg("_jit_dump")) ?as tBool ?? false))
    let align = asked(prog, cli |> is_ok() ? (cli |> unwrap).align : 0, "_jit_align")
    if (is_alignment(align)) {
        jit.align = align
    }
    let function_align = asked(prog, cli |> is_ok() ? (cli |> unwrap).function_align : 0,
                               "_jit_function_align")
    if (is_alignment(function_align)) {
        jit.function_align = function_align
    }
    jit.program = unsafe(reinterpret<Program?>(prog))
    jit.debug_frames = prog.getDebugger || prog.getProfiler
    jit.fast_cap = uint((prog._options |> find_arg("max_fast_call_depth")) ?as tInt
        ?? int(prog.policies.max_fast_call_depth))
    jit.framed_cap = uint((prog._options |> find_arg("max_framed_call_depth")) ?as tInt
        ?? int(prog.policies.max_framed_call_depth))
    jit.stack_size = uint((prog._options |> find_arg("jit_max_stack_size")) ?as tInt
        ?? int(prog.policies.jit_max_stack_size))
    jit_globals(jit, ctx)
    var compiled = 0
    var inscope kept : array<string>
    var source = ""
    prog |> for_each_module() $(mod) {
        if (mod.name == prog.thisModuleName) {
            source = string(mod.fileName)
        }
        mod |> for_each_function("") $(fun) {
            return if (fun.flags.builtIn || !is_used(prog, fun) || fun.moreFlags.requestNoJit
                       || !(everything || fun.moreFlags.requestJit) || fun.moreFlags.macroFunction
                || fun.moreFlags.pinvoke)
            let known = get_function_by_mangled_name_hash(hash(get_mangled_name(fun)), ctx)
            return if (unsafe(reinterpret<void?>(known)) == null || is_aot_function(known))
            jit.candidates |> push(fun)
        }
    }
    return false if (walked_by_collector(jit.candidates))
    var inscope foreign <- foreign_globals(prog)
    for (fun in jit.candidates) {
        if (foreign |> key_exists(intptr(fun))) {
            kept |> push("{fun.name}: it uses a global and another program can enter it")
            continue
        }
        let why = jit_function(jit, fun)
        if (empty(why)) {
            compiled ++
            to_log(LOG_DEBUG, "jit_x64: native {fun.name}\n")
        } else {
            if (why |> starts_with("the emitter panicked")
                || why |> starts_with("internal error")) {
                to_log(LOG_ERROR, "jit_x64: {fun.name}: {why}\n")
            }
            kept |> push("{fun.name}: {why}")
        }
    }
    let emitted = get_time_usec(started)
    let code = jit_install(jit, ctx)
    save_program(jit, code, prog)
    if (jit.dump && code.size != 0) {
        dump_program(jit, code, source, string(prog.policies.jit_output_path))
    }
    let who = is_compiling_macros() ? "macro module {compiling_module().name}: " : ""
    let when = before_bodies ? "before bodies, " : ""
    to_log(LOG_INFO, "jit_x64: {who}{when}{compiled} functions native, {
        length(kept)} interpreted, {code.code_size} bytes of code, {
        data_bytes(code)} bytes of data, emit {emitted} usec, plan {jit.plan_usec} usec, {
        jit.replanned} planned twice, install {get_time_usec(started) - emitted} usec\n")
    for (line in kept) {
        to_log(LOG_INFO, "jit_x64: interpreted {line}\n")
    }
    return compiled != 0
}

//! true when it installed native code
[arch(at = "../ARCHITECTURE.md#compile-heap")]
def private jit_program(prog : Program?; var ctx : Context; before_bodies : bool) : bool {
    var jit = JitProgram()
    let native = compile_program(jit, prog, ctx, before_bodies)
    unsafe {
        delete jit
    }
    return native
}
