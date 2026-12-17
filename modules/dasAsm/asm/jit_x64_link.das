options gen2
options indenting = 4

module jit_x64_link shared private

require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost
require daslib/clargs
require daslib/rtti
require strings

//! the hook of the x86-64 JIT: when a program is simulated with JIT
//! on, every function it uses is offered to the compiler, and the
//! ones that compile run native code. A function that does not
//! compile stays with the interpreter, and native code that calls it
//! goes through the interpreter for that call
[CommandLineArgs]
struct JitX64CliOptions {
    @clarg_name = "jit-dump"
    @clarg_doc = "x64 JIT: write each program's native code and a map of it under .cache/daslang/jit_x64 (utils/jit_list.das lists them), and name the code for perf"
    dump : bool

    @clarg_name = "jit-align"
    @clarg_doc = "x64 JIT: start the head of every loop and every label a goto jumps to at a multiple of this many bytes, a power of two; 1 leaves them where they fall"
    align : int = -1

    @clarg_name = "jit-function-align"
    @clarg_doc = "x64 JIT: start every function at a multiple of this many bytes, a power of two; 1 leaves it right after the one before"
    function_align : int = -1
}

[_macro, macro_function]
def private init_jit_x64_options() {
    if (is_compiling_macros_in_module("jit_x64_link")) {
        this_module() |> add_module_option("jit_dump", Type.tBool)
        this_module() |> add_module_option("jit_align", Type.tInt)
        this_module() |> add_module_option("jit_function_align", Type.tInt)
    }
}

//! true when the macro context being made is one the policies ask
//! for: this module's own under `jit_self`, any other under
//! `jit_macro_modules`
def private wants_macro_context(prog : Program?) : bool {
    let own = is_compiling_macros_in_module("jit_x64_link")
    return own ? prog.policies.jit_self : prog.policies.jit_macro_modules
}

//! the module of the LLVM JIT's driver
let private LLVM_DRIVER = "just_in_time"

//! true when the simulate under way is one the JIT compiles. A
//! program the LLVM JIT drives is that JIT's, even when it requires
//! this module too: its keys are hashes an owned context does not
//! have
def private jit_wanted(prog : Program?) : bool {
    return false if (is_in_completion() || is_folding()
                     || !prog.policies.jit_enabled
                     || get_jit_driver(compiling_program()) == LLVM_DRIVER)
    if (!host_is_x64()) {
        if (host_is_x64_abi()) {
            to_log(LOG_WARNING, "jit_x64: the program stays interpreted: the CPU has no SSE4.2, " +
                "and the code this JIT writes needs the x86-64-v2 level\n")
        }
        return false
    }
    return !is_compiling_macros() || wants_macro_context(prog)
}

[simulate_macro(name = "jit_x64")]
class JitX64 : AstSimulateMacro {
    //! runs before the bodies are simulated: a function that gets
    //! native code here is never simulated
    def override simulateFunctions(prog : Program?; var ctx : Context?) : bool =>
        jit_wanted(prog) && jit_program(prog, *ctx, true)

    //! compiles the macro context of this module and no other: its
    //! macro is made after its bodies, so the step above never sees
    //! it
    def override simulate(prog : Program?; var ctx : Context?) : bool {
        let own = is_compiling_macros_in_module("jit_x64_link")
        return true if (!own || !jit_wanted(prog))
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

//! the whole number the command line gave, `from_cli`, or when it
//! gave none the one the program's option `name` holds; 0 for neither
def private asked(prog : Program?; from_cli : int; name : string) : int =>
    from_cli > 0 ? from_cli : ((prog._options |> find_arg(name)) ?as tInt ?? 0)

//! true when it installed native code
def private jit_program(prog : Program?; var ctx : Context; before_bodies : bool) : bool {
    let started = ref_time_ticks()
    let everything = prog.policies.jit_jit_all_functions
    var jit = JitProgram()
    let cli <- parse_args(type<JitX64CliOptions>, get_program_args())
    jit.dump = ((cli |> is_ok() && (cli |> unwrap).dump)
        || ((prog._options |> find_arg("jit_dump")) ?as tBool ?? false))
    let align = asked(prog, cli |> is_ok() ? (cli |> unwrap).align : 0, "jit_align")
    if (is_alignment(align)) {
        jit.align = align
    }
    let function_align = asked(prog, cli |> is_ok() ? (cli |> unwrap).function_align : 0,
                               "jit_function_align")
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
    var kept : array<string>
    var candidates, wanted : array<Function?>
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
            return if (unsafe(reinterpret<void?>(known)) == null)
            wanted |> push(fun)
            candidates |> push(fun)
        }
    }
    return false if (walked_by_collector(wanted))
    for (fun in candidates) {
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
    if (jit.dump && code.size != 0) {
        let map <- jit_map(jit, code, source)
        let prefix = dump_prefix(map.source)
        if (write_dump(map, jit.a.code, prefix)) {
            to_log(LOG_WARNING, "jit_x64: dumped {prefix}.bin and .map\n")
        } else {
            to_log(LOG_ERROR, "jit_x64: could not write {prefix}.bin and .map\n")
        }
        append_perf_map(map)
    }
    let who = is_compiling_macros() ? "macro module {compiling_module().name}: " : ""
    let when = before_bodies ? "before bodies, " : ""
    to_log(LOG_INFO, "jit_x64: {who}{when}{compiled} functions native, " +
        "{length(kept)} interpreted, {code.size} bytes, emit {emitted} usec, " +
        "plan {jit.plan_usec} usec, {jit.replanned} planned twice, " +
        "install {get_time_usec(started) - emitted} usec\n")
    for (line in kept) {
        to_log(LOG_INFO, "jit_x64: interpreted {line}\n")
    }
    return compiled != 0
}
