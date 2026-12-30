options gen2
options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false
options strict_smart_pointers = false
options relaxed_pointer_const
options stack = 4_194_304
options no_global_variables = false

module llvm_jit_plan shared private

//! The half of the JIT driver a cache hit needs, with no emitter
//! behind it: the option resolution, the candidate set, the DLL key,
//! the DLL probe and the install phase. `llvm_jit_link` runs a hit
//! from here alone and calls the emitter (`llvm_jit_run`) for a miss;
//! the emitter builds on the same plan and the same install. The
//! one use of the LLVM bindings here is the three host queries the
//! key folds: triple, CPU name, CPU features.

require llvm/bindings/llvm_host
require llvm/daslib/llvm_dll_utils public
require daslib/jit_env
require llvm/daslib/llvm_jit_sweep
require daslib/cpu_class
require daslib/jit_cli
require daslib/ast_boost
require daslib/strings_boost
require daslib/fio
require daslib/option
require daslib/result
require jit

// Bump this constant whenever LLVM codegen / linking logic changes in
// a way that invalidates cached DLLs (e.g. edits to llvm_jit.das,
// llvm_jit_link.das, llvm_jit_common.das, runtime helper ABI, default
// target triple). Cache filenames fold this in, so a bump makes every
// previously written DLL miss the cache on the next run and get GC'd.
let public LLVM_JIT_CODEGEN_VERSION : uint64 = 0x124ul

let public JIT_FNV_PRIME : uint64 = 1099511628211ul

var public g_jit_fast_math = false

//! the wrapper of a JIT function nothing outside JIT code needs
enum public JitWrappers {
    automatic   //!< a panic wrapper, unless interpreted code uses the function
    panic       //!< a wrapper that fails naming the function
    wrapper     //!< the real wrapper the interpreter calls
}

var public g_jit_wrappers = JitWrappers.automatic

//! the plan's functions that get a panic wrapper, by `intptr(fun)`
var public g_panic_wrapped : table<uint64; bool>

//! the functions `settle_partition_local` picked, by `intptr(fun)`
var public g_partition_local : table<uint64>

//! the state a mode takes when no flag names one
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public jit_mode_wrappers(aot, standalone : bool) : JitWrappers {
    if (aot) return JitWrappers.wrapper
    return standalone ? JitWrappers.panic : JitWrappers.automatic
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public jit_wrappers_of(flag_value : string; mode_choice : JitWrappers;
                           announce : bool) : JitWrappers {
    var named = mode_choice
    if (flag_value == "wrapper") {
        named = JitWrappers.wrapper
    } elif (flag_value == "panic") {
        named = JitWrappers.panic
    } elif (flag_value == "auto") {
        named = JitWrappers.automatic
    } elif (announce && !empty(flag_value)) {
        to_log(LOG_ERROR, "LLVM JIT: --jit-wrappers takes wrapper, panic or auto, "
            + "not '{flag_value}' - ignored\n")
    }
    if (announce && named != mode_choice) {
        to_log(LOG_WARNING,
            "LLVM JIT: --jit-wrappers={flag_value} replaces this mode's wrapper state\n")
    }
    return named
}

//! bit 9 of the function flags is `addr`, a keyword no field spells
let private FUNCTION_FLAG_ADDR = 1u << 9u

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public is_struct_initializer(fun : FunctionPtr) : bool =>
    (empty(fun.arguments) && fun.result != null
    && fun.result.baseType == Type.tStructure && fun.result.structType != null
    && fun.name == fun.result.structType.name)

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public has_outside_mark(fun : FunctionPtr) : bool {
    return (is_struct_initializer(fun) || fun.flags.exports || fun.flags.init || fun.flags.shutdown
        || fun.flags.macroInit || (uint(fun.flags) & FUNCTION_FLAG_ADDR) != 0u
        || fun.flags._lambda || fun.flags._generator || fun.moreFlags.addressTaken
        || fun.moreFlags.pinvoke || fun.moreFlags.macroFunction
        || fun.moreFlags.lateInit || fun.moreFlags.lateShutdown)
}

//! the functions a body or a global's initializer takes by `@@`:
//! the compiler's own address flags stop at the module's edge
class private AddressedScan : AstVisitor {
    addressed : table<uint64; bool>
    def override preVisitExprAddr(expr : ExprAddr?) : void {
        if (expr.func != null) {
            addressed |> insert(intptr(expr.func), true)
        }
    }
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers"),
 arch(at = "../ARCHITECTURE_JIT_ENTRY.md#partition-local")]
def private for_each_function_used_by_globals(prog : Program?;
                                              blk : block<(callee : FunctionPtr) : void>) {
    prog |> for_each_module() $(mod) {
        mod |> for_each_global() $(pvar) {
            get_use_functions(pvar) $(callee) {
                invoke(blk, callee)
            }
        }
    }
}

//! also empties `g_partition_local`, which is picked from this set
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public settle_panic_wrappers(prog : Program?; selected : array<FunctionPtr>) {
    g_panic_wrapped |> clear()
    g_partition_local |> clear()
    return if (g_jit_wrappers == JitWrappers.wrapper)
    var scan = new AddressedScan()
    make_visitor(*scan) $(adapter) {
        for (fun in selected) {
            visit(fun, adapter)
        }
        prog |> for_each_module() $(mod) {
            mod |> for_each_global() $(var pvar) {
                if (pvar.init != null) {
                    visit(pvar.init, adapter)
                }
            }
        }
    }
    var reached <- scan.addressed
    unsafe {
        delete scan
    }
    if (g_jit_wrappers == JitWrappers.automatic) {
        let taken <- {for (fun in selected); intptr(fun) => true}
        prog |> for_each_module() $(mod) {
            mod |> for_each_function("") $(fun) {
                return if (taken |> key_exists(intptr(fun)))
                get_use_functions(fun) $(callee) {
                    reached |> insert(intptr(callee), true)
                }
            }
        }
        for_each_function_used_by_globals(prog) $(callee) {
            reached |> insert(intptr(callee), true)
        }
    }
    for (fun in selected) {
        if (!has_outside_mark(fun) && !(reached |> key_exists(intptr(fun)))) {
            g_panic_wrapped |> insert(intptr(fun), true)
        }
    }
}

//! call after `settle_panic_wrappers`, whose set it reads
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#partition-local")]
def public settle_partition_local(prog : Program?; selected : array<FunctionPtr>; split : bool) {
    for (fun in selected) {
        if (g_panic_wrapped |> key_exists(intptr(fun))
                && has_hint_flag(fun.annotations, "alwaysinline")) {
            g_partition_local |> insert(intptr(fun))
        }
    }
    return if (empty(g_partition_local))
    if (split) {
        for (caller in selected) {
            get_use_functions(caller) $(callee) {
                if (callee._module != caller._module) {
                    g_partition_local |> erase(intptr(callee))
                }
            }
        }
    }
    for_each_function_used_by_globals(prog) $(callee) {
        g_partition_local |> erase(intptr(callee))
    }
}

//! the host's DAS_FAST_INTEGER_MOD, the jit module's constant
let public JIT_HOST_FAST_INTEGER_MOD : bool = DAS_FAST_INTEGER_MOD

//! `options strict_aliasing` (on by default): every load and
//! store carries a TBAA tag of its type; `[hint(strict_aliasing)]`
//! opts a function in regardless, `[hint(no_strict_aliasing)]` out
var public g_jit_strict_aliasing = true

var public g_jit_max_fast_call_depth = 0u
var public g_jit_max_stack_size = 0u
var public g_jit_keep_alive = false

let public JIT_STRICT_ALIASING_ATTR = "das-strict-aliasing"
let public JIT_NO_STRICT_ALIASING_ATTR = "das-no-strict-aliasing"

//! a pointer to `void` or a byte: a view no class tags
def private has_untyped_pointee(t : TypeDeclPtr) : bool {
    let pointee = t.firstType
    let pt = pointee == null ? Type.tVoid : pointee.baseType
    return pt == Type.tVoid || pt == Type.tInt8 || pt == Type.tUInt8
}

//! a reinterpret that makes a typed view of memory: a pointer to
//! anything but `void` or a byte, or a reference of another type (a
//! `void?` or byte view is read through untagged accesses)
def public is_punning_reinterpret(to_type, from_type : TypeDeclPtr) : bool {
    if (to_type.isPointer) {
        if (has_untyped_pointee(to_type)) return false
        if (from_type.isPointer && has_untyped_pointee(from_type)) return true
    }
    if (is_same_type(to_type, from_type, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
        return false
    }
    if (to_type.isPointer) {
        return from_type.isPointer || from_type.isRef || from_type.isInteger
    }
    return to_type.isRef && from_type.isRef
}

//! a value of type `t` can carry a view of memory: a pointer or
//! reference itself, or one anywhere inside an aggregate; a lambda,
//! function or iterator value may hold any pointer in its captures
def private carries_view(t : TypeDeclPtr; depth : int = 0) : bool {
    if (t == null) return false
    if (t.isPointer || t.isRef || depth > 8) return true
    let bt = t.baseType
    let holds_captures = (bt == Type.tLambda || bt == Type.tFunction
        || bt == Type.tIterator || bt == Type.tBlock)
    if (holds_captures) return true
    if (bt == Type.tArray) return carries_view(t.firstType, depth + 1)
    if (bt == Type.tTable) {
        return carries_view(t.firstType, depth + 1) || carries_view(t.secondType, depth + 1)
    }
    if (bt == Type.tTuple || bt == Type.tVariant) {
        for (at in t.argTypes) {
            if (carries_view(at, depth + 1)) return true
        }
        return false
    }
    if (bt == Type.tStructure && t.structType != null) {
        for (fld in t.structType.fields) {
            if (carries_view(fld._type, depth + 1)) return true
        }
    }
    return false
}

def private yields_view(t : TypeDeclPtr) : bool => carries_view(t)

//! a function an `invoke` can reach - a lambda, or one some body
//! takes by `@@` - with a parameter that can carry a view (a lambda's
//! first parameter is its capture)
def private callback_target(fn : FunctionPtr; addressed : bool) : bool {
    if (!(fn.flags._lambda || addressed)) return false
    for (arg, i in fn.arguments, count()) {
        if ((i > 0 || !fn.flags._lambda) && carries_view(arg._type)) return true
    }
    return false
}

//! a parameter the callee can write a view back through: a writable
//! reference or aggregate holding one, or a pointer to such a slot
def private writable_view_slot(t : TypeDeclPtr) : bool {
    if (t.isConst) return false
    if (t.isPointer && !t.isRef) return t.firstType != null && carries_view(t.firstType)
    return carries_view(t)
}

//! a source file's identity, for the global and lambda indexes
def private file_of(at : LineInfo) : uint64 => unsafe(reinterpret<uint64>(at.fileInfo))

//! a global's identity for the view-flow analysis
def private global_key(v : Variable?) : uint64 =>
    hash("{v.name}@{file_of(v.at)}:{v.at.line}:{v.at.column}")

def private is_das_callee(func : Function?) : bool => func != null && !func.flags.builtIn

//! one body as the typed model reads it: does it view memory under
//! another type (a punning reinterpret, an `invoke` yielding a
//! pointer or reference), and which das functions hand it a view
class private StrictAliasingScan : AstVisitor {
    punning : bool = false
    invokes_view : bool = false    //! hands a view to a function value
    view_sources : table<uint64>   //! das callees that hand this body a view
    view_sinks : table<uint64>     //! das callees this body hands a view to
    view_globals : table<uint64>   //! view-carrying globals this body touches
    addressed : table<uint64>      //! das functions any body takes by `@@`
    def override preVisitExprAddr(expr : ExprAddr?) : void {
        if (expr.func != null) {
            addressed |> insert(hash(get_mangled_name(expr.func)))
        }
    }
    def override preVisitExprCast(expr : ExprCast?) : void {
        if (expr.castFlags.reinterpretCast) {
            punning ||= is_punning_reinterpret(expr._type, expr.subexpr._type)
        }
    }
    def override preVisitExprInvoke(expr : ExprInvoke?) : void {
        punning ||= yields_view(expr._type)
        for (arg, i in expr.arguments, count()) {
            invokes_view ||= i > 0 && yields_view(arg._type)
        }
    }
    def record_result_view(func : Function?) {
        if (yields_view(func.result)) {
            view_sources |> insert(hash(get_mangled_name(func)))
        }
    }
    def record_argument_view(func : Function?; arg : ExpressionPtr; index : int) {
        if (!yields_view(arg._type)) return
        let key = hash(get_mangled_name(func))
        view_sinks |> insert(key)
        if (index < length(func.arguments) && writable_view_slot(func.arguments[index]._type)) {
            view_sources |> insert(key)
        }
    }
    def record_call(expr : ExprCallFunc?) {
        return if (!is_das_callee(expr.func))
        record_result_view(expr.func)
        for (arg, i in expr.arguments, count()) {
            record_argument_view(expr.func, arg, i)
        }
    }
    def override preVisitExprCall(expr : ExprCall?) : void {
        record_call(expr)
    }
    def override preVisitExprNew(expr : ExprNew?) : void {
        record_call(expr)
    }
    def override preVisitExprOp1(expr : ExprOp1?) : void {
        return if (!is_das_callee(expr.func))
        record_result_view(expr.func)
        record_argument_view(expr.func, expr.subexpr, 0)
    }
    def override preVisitExprOp2(expr : ExprOp2?) : void {
        return if (!is_das_callee(expr.func))
        record_result_view(expr.func)
        record_argument_view(expr.func, expr.left, 0)
        record_argument_view(expr.func, expr.right, 1)
    }
}


//! the lambdas each function's body encloses, by key: a lambda sits
//! in every function whose body span in its file holds its `at`
typedef LambdaSets = table<uint64; array<uint64>>

def private enclosed_lambdas(funcs : array<FunctionPtr>; fnkeys : array<uint64>) : LambdaSets {
    var by_file : table<uint64; array<int>>
    for (fn, i in funcs, range(length(funcs))) {
        if (fn.body != null) {
            by_file[file_of(fn.body.at)] |> push(i)
        }
    }
    var result : table<uint64; array<uint64>>
    for (lam, lkey in funcs, fnkeys) {
        if (!lam.flags._lambda) continue
        let file = file_of(lam.at)
        if (!(by_file |> key_exists(file))) continue
        for (i in by_file[file]) {
            let span = funcs[i].body.at
            if (lam.at.line >= span.line && lam.at.line <= span.last_line) {
                result[fnkeys[i]] |> push(lkey)
            }
        }
    }
    return <- result
}

//! the mangled-name hashes of the jit set's functions the typed model
//! leaves untagged; `compute_strict_aliasing_exclusions` fills it
var public g_strict_aliasing_excluded : table<uint64>

def private strict_aliasing_opted_in(fn : FunctionPtr) : bool =>
    has_hint_flag(fn.annotations, "strict_aliasing")

//! a function the fixpoint may still exclude: not opted in by hint,
//! not excluded yet
def private taintable(key : uint64; opted_in : table<uint64>) : bool =>
    !(opted_in |> key_exists(key)) && !(g_strict_aliasing_excluded |> key_exists(key))

//! where a view can flow, per function key
struct private ViewFlow {
    scanned, opted_in : table<uint64>
    sources : LambdaSets    //! das callees handing the function a view
    sinks : LambdaSets      //! das callees it hands a view to
    globals : LambdaSets    //! view-carrying globals it touches
    global_users : LambdaSets
    lambdas : LambdaSets    //! the lambdas its body encloses
    invokers : table<uint64>        //! functions handing a view to a function value
    callback_targets : array<uint64>
}

//! why the fixpoint untagged a function, for the log
struct private ExclusionCount {
    punning, hinted, sources, sinks, lambdas, globals, callbacks : int
}

//! excludes every function in `targets`; the number newly excluded
def private taint(targets : array<uint64>; flow : ViewFlow) : int {
    var n = 0
    for (t in targets) {
        if ((flow.scanned |> key_exists(t)) && taintable(t, flow.opted_in)) {
            g_strict_aliasing_excluded |> insert(t)
            n++
        }
    }
    return n
}

//! a source the function takes a view from is excluded or unscanned
def private takes_punned_view(key : uint64; var flow : ViewFlow) : bool {
    for (c in flow.sources[key]) {
        if (!(flow.scanned |> key_exists(c)) || (g_strict_aliasing_excluded |> key_exists(c))) {
            return true
        }
    }
    return false
}

//! one body's share of the flow record, and whether it is punning
//! on its own
def private scan_body(fn : FunctionPtr; key : uint64; var scan : StrictAliasingScan;
                      adapter : VisitorAdapter?; var flow : ViewFlow) : bool {
    scan.punning = false
    scan.invokes_view = false
    scan.view_sources |> clear()
    scan.view_sinks |> clear()
    scan.view_globals |> clear()
    if (fn.body != null) {
        visit(fn.body, adapter)
    }
    fn |> get_use_global_variables() $(v) {
        if (carries_view(v._type)) {
            scan.view_globals |> insert(global_key(v))
        }
    }
    flow.sources[key] <- [for (c in keys(scan.view_sources)); c]
    flow.sinks[key] <- [for (c in keys(scan.view_sinks)); c]
    flow.globals[key] <- [for (g in keys(scan.view_globals)); g]
    for (g in keys(scan.view_globals)) {
        flow.global_users[g] |> push(key)
    }
    if (scan.invokes_view) {
        flow.invokers |> insert(key)
    }
    return scan.punning
}

def public settle_block_leaks(prog : Program?;
                              calls : array<tuple<caller : Function?; callee : Function?>>;
                              var leaks : table<Function?>) {
    var changed = true
    while (changed) {
        changed = false
        for (c in calls) {
            if (!(leaks |> key_exists(c.caller))
                    && (!is_jit_selected(prog, c.callee) || leaks |> key_exists(c.callee))) {
                leaks |> insert(c.caller)
                changed = true
            }
        }
    }
}

//! the typed model's verdicts for this compile, before either cache
//! key folds them; nothing to compute with the option off
def private settle_strict_aliasing(candidates : array<FunctionPtr>) {
    if (g_jit_strict_aliasing) {
        compute_strict_aliasing_exclusions(candidates)
    } else {
        g_strict_aliasing_excluded |> clear()
    }
}

//! the functions left untagged, over the whole jit set: a punning
//! body or an opt-out hint; a taker of a view from an excluded or
//! unscanned function; a callee, lambda, global or callback it feeds
def public compute_strict_aliasing_exclusions(funcs : array<FunctionPtr>) {
    let t0 = ref_time_ticks()
    g_strict_aliasing_excluded |> clear()
    var flow : ViewFlow
    var count : ExclusionCount
    let fnkeys <- [for (fn in funcs); hash(get_mangled_name(fn))]
    flow.lambdas <- enclosed_lambdas(funcs, fnkeys)
    var scan = new StrictAliasingScan()
    make_visitor(*scan) $(adapter) {
        for (fn, key in funcs, fnkeys) {
            flow.scanned |> insert(key)
            let opted_in = strict_aliasing_opted_in(fn)
            if (opted_in) {
                flow.opted_in |> insert(key)
            }
            let punning = scan_body(fn, key, *scan, adapter, flow)
            let hinted = has_hint_flag(fn.annotations, "no_strict_aliasing")
            if ((punning || hinted) && !opted_in) {
                g_strict_aliasing_excluded |> insert(key)
                if (punning) { count.punning++ } else { count.hinted++ }
            }
        }
    }
    for (fn, key in funcs, fnkeys) {
        if (callback_target(fn, scan.addressed |> key_exists(key))) {
            flow.callback_targets |> push(key)
        }
    }
    unsafe { delete scan }
    let t_scan = get_time_usec(t0)
    var tainted_globals : table<uint64>
    var callbacks_tainted = false
    var changed = true
    while (changed) {
        changed = false
        for (key in fnkeys) {
            if (g_strict_aliasing_excluded |> key_exists(key)) {
                let via_sinks = taint(flow.sinks[key], flow)
                var via_lambdas = 0
                if (flow.lambdas |> key_exists(key)) {
                    via_lambdas = taint(flow.lambdas[key], flow)
                }
                var via_globals = 0
                for (g in flow.globals[key]) {
                    if (tainted_globals |> key_exists(g)) continue
                    tainted_globals |> insert(g)
                    via_globals += taint(flow.global_users[g], flow)
                }
                var via_callbacks = 0
                if (!callbacks_tainted && (flow.invokers |> key_exists(key))) {
                    callbacks_tainted = true
                    via_callbacks = taint(flow.callback_targets, flow)
                }
                count.sinks += via_sinks
                count.lambdas += via_lambdas
                count.globals += via_globals
                count.callbacks += via_callbacks
                changed ||= (via_sinks + via_lambdas + via_globals + via_callbacks) > 0
            } elif (!(flow.opted_in |> key_exists(key)) && takes_punned_view(key, flow)) {
                g_strict_aliasing_excluded |> insert(key)
                count.sources++
                changed = true
            }
        }
    }
    let t_total = get_time_usec(t0)
    let untagged = length(g_strict_aliasing_excluded)
    to_log(LOG_INFO, "LLVM JIT: strict aliasing - {untagged} of {length(funcs)} functions untagged"
        + " (punning {count.punning}, hinted {count.hinted}, from sources {count.sources},"
        + " via calls {count.sinks}, via lambdas {count.lambdas}, via globals {count.globals}"
        + " through {length(tainted_globals)} globals, via callbacks {count.callbacks})"
        + " in {float(t_total) / 1000000.} sec"
        + " (scan {float(t_scan) / 1000000.})\n")
}

let public JIT_NEVER_FAST_MATH_ATTR = "das-never-fast-math"

def public is_never_fast_math(annotations : AnnotationList) : bool {
    for (ann in annotations) {
        if (ann.annotation.name == "never_fast_math") {
            return true
        }
    }
    return false
}

def public keeps_float_bits(fun : Function?) : bool =>
    fun._module.moduleFlags.strictMath || is_never_fast_math(fun.annotations)

//! `--jit-sanitize` / `options _jit_sanitize`, resolved: `address`
//! runs LLVM's asan pass over the emitted IR, `undefined` its bounds
//! check, which reports through the host's ubsan runtime
struct public JitSanitize {
    address : bool
    undefined : bool
}

let public JIT_UBSAN_RUNTIME_SYMBOL = "__ubsan_handle_local_out_of_bounds_abort"

//! whether this process carries `symbol` - a sanitizer runtime linked into the host exports its entry points
def public host_has_symbol(symbol : string) : bool {
    LLVMLoadLibraryPermanently("")
    return LLVMSearchForAddressOfSymbol(symbol) != null
}

//! the host runs the asan runtime: its context stack and array buffers are poisoned past what the C++ runtime handed out
let public JIT_HOST_ASAN = host_has_symbol("__asan_init")

let public LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS_DEFAULT = false   // NOTE - this should be true, to match interpreter and AOT behavior
var public LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS = LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS_DEFAULT

// We use global variable to store pointer to jit table methods.
def public FN_JIT_TABLE_AT(t : Type) => "`jit`table_at`{t}`"

def public FN_JIT_TABLE_ERASE(t : Type) => "`jit`table_erase`{t}`"

def public FN_JIT_TABLE_FIND(t : Type) => "`jit`table_find`{t}`"

// String-key at that takes a precomputed hash (string-only, no per-type matrix; the grow fallback
// for the inline large-string at). String find is fully inline — no C++ helper.
def public FN_JIT_STRING_TABLE_AT_WITH_HASH() => "`jit`string_table_at_with_hash`"

def public FN_JIT_STRING_TABLE_AT_AFTER_PACKED_MISS() => "`jit`string_table_at_after_packed_miss`"

def public jit_sec(us : int) : double => double(us) / 1000000.0lf

// nolint:STYLE014
// Loop tune hints (vectorize / vectorize_width / unroll / unroll_count / interleave_count)
// live on ExprFor / ExprWhile annotations and reach ONLY the JIT — attach_loop_metadata
// turns them into LLVM !llvm.loop metadata. They never enter the interpreter SimNode tree
// that get_function_aot_hash walks, so the semantic hash is blind to them: a re-tuned
// kernel ([tuned] restamping a different perm from a changed box_profile.json) has an
// IDENTICAL aot hash and would silently reuse a stale DLL. Fold them into the JIT-only
// cache key here, alongside LLVM_JIT_CODEGEN_VERSION / g_jit_fast_math.
// Fold the ONE value field the arg's type says is live. bValue/iValue/fValue share a C++
// union — reading a non-live member is UB (a bool load of vectorize_width=8 aborts ubsan
// and lets clang -O2 miscompile: chunk workers died with SIGSEGV on linux Release CI).
// Type coverage stays total: any basicType re-keys the DLL via its own live field.
def public fold_annotation_args(args : AnnotationArgumentList; seed : uint64) : uint64 {
    var h = seed
    for (a in args) {
        h = (h ^ hash(a.name)) * JIT_FNV_PRIME
        h = (h ^ uint64(int(a.basicType))) * JIT_FNV_PRIME
        if (a.basicType == Type.tBool) {
            h = (h ^ (a.bValue ? 1ul : 0ul)) * JIT_FNV_PRIME
        } elif (a.basicType == Type.tInt) {
            h = (h ^ uint64(a.iValue)) * JIT_FNV_PRIME
        } elif (a.basicType == Type.tFloat) {
            h = (h ^ hash(a.fValue)) * JIT_FNV_PRIME
        } elif (a.basicType == Type.tString) {
            h = (h ^ hash(a.sValue)) * JIT_FNV_PRIME
        }
    }
    return h
}

class private LoopHintHashVisitor : AstVisitor {
    h : uint64
    def fold_loop(args : AnnotationArgumentList) : void {
        h = (h ^ hash("loop")) * JIT_FNV_PRIME
        h = fold_annotation_args(args, h)
    }
    def override preVisitExprFor(expr : ExprFor?) : void {
        fold_loop(expr.annotations)
    }
    def override preVisitExprWhile(expr : ExprWhile?) : void {
        fold_loop(expr.annotations)
    }
}

// Complete under jit_all_functions (the default): every used function is a top-level entry
// in `funcs`, so folding each function's own body covers the whole compiled program.
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_loop_hints(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var vis = new LoopHintHashVisitor()
    vis.h = seed
    make_visitor(*vis) $(adapter) {
        for (fn in funcs) {
            visit(fn.body, adapter)
        }
    }
    let r = vis.h
    unsafe { delete vis }
    return r
}

// [llvm_code] annotation args are generator params: they change emitted IR without touching the
// reference body, so the aot hash is blind — fold them like loop hints. A generator CODE change is
// invisible too: bump LLVM_JIT_CODEGEN_VERSION when a generator's emission changes for fixed args.
def public fold_llvm_code_hints(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var h = seed
    for (fn in funcs) {
        for (ann in fn.annotations) {
            if (ann.annotation.name == "llvm_code") {
                h = (h ^ hash("llvm_code")) * JIT_FNV_PRIME
                h = fold_annotation_args(ann.arguments, h)
            }
        }
    }
    return h
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_function_hints(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var h = seed
    for (fn in funcs) {
        for (ann in fn.annotations) {
            if (ann.annotation.name == "hint") {
                h = (h ^ hash(get_mangled_name(fn))) * JIT_FNV_PRIME
                h = (h ^ hash("hint")) * JIT_FNV_PRIME
                h = fold_annotation_args(ann.arguments, h)
            } elif (ann.annotation.name == "never_fast_math") {
                h = (h ^ hash(get_mangled_name(fn))) * JIT_FNV_PRIME
                h = (h ^ hash("never_fast_math")) * JIT_FNV_PRIME
            }
        }
    }
    return h
}

// True when the program jits an [llvm_code] kernel: host IR (AVX2) a
// generic x86-64 exe can't legalize, so its -exe targets this box.
// Scanned BEFORE the JitTarget the decline predicates consult exists.
def private has_generated_kernel(prog : Program?; jit_all_functions : bool) : bool {
    var found = false
    prog |> for_each_module() $(mod) {
        mod |> for_each_function("") $(fun) {
            if (is_used(prog, fun) && (jit_all_functions || fun.moreFlags.requestJit) && !fun.moreFlags.requestNoJit) {
                for (ann in fun.annotations) {
                    if (ann.annotation.name == "llvm_code") {
                        found = true
                    }
                }
            }
        }
    }
    return found
}

//! one handled type's size, or one of its fields' offsets, as a term of `handled_layout_hash`; a type's term passes "" for the field
def public handled_layout_term(mod, typ, field : string; value : uint64) : uint64 {
    var h = (hash(mod) ^ hash(typ)) * JIT_FNV_PRIME
    h = (h ^ hash(field)) * JIT_FNV_PRIME
    return (h ^ value) * JIT_FNV_PRIME
}

[arch(at = "../ARCHITECTURE_CODEGEN_IDENTITY.md#handled-layouts-key")]
def public handled_layout_hash(prog : Program?) : uint64 {
    var acc = 0ul
    prog |> for_each_module() $(m) {
        let mod = string(m.name)
        module_for_each_annotation(m) $(value) {
            return if (!value.isTypeAnnotation)
            let typ = string(value.name)
            acc += handled_layout_term(mod, typ, "", uint64(get_handled_type_size(unsafe(reinterpret<TypeAnnotation?>(value)))))
            return if (!value.isBasicStructureAnnotation)
            for_each_field(*unsafe(reinterpret<BasicStructureAnnotation?>(value))) $(name, _cppName, _xtype, offset) {
                acc += handled_layout_term(mod, typ, name, uint64(offset))
            }
        }
    }
    return acc
}

def public jit_program_salt(prog : Program?; opt_level : int; size_level : int;
                            emit_prologue : bool; debug_info : bool; target_triple : string;
                            baseline : CpuClass; split : bool; use_host_cpu : bool;
                            sanitize : JitSanitize;
                            code_form : JitCodeForm = JitCodeForm.dll) : uint64 =>
    jit_env_salt(opt_level, size_level, emit_prologue, debug_info, target_triple, baseline, split,
        use_host_cpu, sanitize, handled_layout_hash(prog), code_form, explicit_rtti(prog))

[arch(at = "../ARCHITECTURE_CODEGEN_IDENTITY.md#split-obj-cache-exe")]
enum public JitCodeForm {
    dll
    exe
    static_exe
}

def private fold_code_form(h : uint64; code_form : JitCodeForm) : uint64 {
    return h if (code_form == JitCodeForm.dll)
    return (h ^ hash("code_form {code_form}")) * JIT_FNV_PRIME
}

def private fold_host_cpu(seed : uint64; use_host_cpu : bool) : uint64 {
    // Host code can use features outside the CpuFeatures set.
    return seed if (!use_host_cpu)
    let cpu = LLVMGetHostCPUName()
    let features = LLVMGetHostCPUFeatures()
    let h = (seed ^ hash(cpu)) * JIT_FNV_PRIME
    let result = (h ^ hash(features)) * JIT_FNV_PRIME
    LLVMDisposeMessage(cpu)
    LLVMDisposeMessage(features)
    return result
}

def private fold_run_limits(salt : uint64) : uint64 {
    var h = salt
    if (g_jit_max_fast_call_depth != 0u) {
        h = (h ^ uint64(g_jit_max_fast_call_depth)) * JIT_FNV_PRIME
        h = (h ^ uint64(CONTEXT_OFFSET_OF_FAST_CALL_DEPTH)) * JIT_FNV_PRIME
    }
    if (g_jit_max_stack_size != 0u) {
        h = (h ^ uint64(g_jit_max_stack_size)) * JIT_FNV_PRIME
        h = (h ^ uint64(CONTEXT_OFFSET_OF_JIT_STACK_FLOOR)) * JIT_FNV_PRIME
    }
    if (g_jit_keep_alive) {
        h = (h ^ uint64(KEEP_ALIVE_ROUNDS)) * JIT_FNV_PRIME
        h = (h ^ uint64(CONTEXT_OFFSET_OF_KEEP_ALIVE)) * JIT_FNV_PRIME
    }
    return h
}

// The environment/config salt shared by the whole-DLL key AND the per-partition obj cache key.
// ONE helper on purpose: a salt component folded into the DLL key but not the partition key
// would let a config change reuse stale cached partition objects.
def public jit_env_salt(opt_level : int; size_level : int; emit_prologue : bool; debug_info : bool;
                        target_triple : string; baseline : CpuClass; split : bool;
                        use_host_cpu : bool; sanitize : JitSanitize;
                        layouts : uint64; code_form : JitCodeForm = JitCodeForm.dll;
                        rtti_defaults : bool = false) : uint64 {
    var h = LLVM_JIT_CODEGEN_VERSION
    // host/binary identity: object format follows the triple (COFF vs ELF on one checkout), and the emitting binary bakes its Context offsets into every global access - neither is in any AST hash
    if (empty(target_triple)) {
        let host_triple = LLVMGetDefaultTargetTriple()
        h = (h ^ hash(host_triple)) * JIT_FNV_PRIME
        LLVMDisposeMessage(host_triple)
    }
    h = (h ^ uint64(CONTEXT_OFFSET_OF_GLOBALS)) * JIT_FNV_PRIME
    h = (h ^ uint64(CONTEXT_OFFSET_OF_SHARED)) * JIT_FNV_PRIME
    h = (h ^ uint64(CONTEXT_OFFSET_OF_STOP_FLAGS)) * JIT_FNV_PRIME
    h = (h ^ uint64(CONTEXT_OFFSET_OF_EVAL_TOP)) * JIT_FNV_PRIME
    h = (h ^ uint64(CONTEXT_OFFSET_OF_TEMP_STRING_WANTED)) * JIT_FNV_PRIME
    h = (h ^ uint64(SIMFUNCTION_OFFSET_OF_JIT_FUNCTION)) * JIT_FNV_PRIME
    h = (h ^ uint64(ARRAY_MAGIC)) * JIT_FNV_PRIME
    h = (h ^ uint64(ARRAY_LOCK_EXEMPT_FLAGS)) * JIT_FNV_PRIME
    h = (h ^ uint64(ast_serializer_version())) * JIT_FNV_PRIME
    h = (h ^ layouts) * JIT_FNV_PRIME
    h = (h ^ (rtti_defaults ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = fold_host_cpu(h, use_host_cpu)
    // DAS_JIT_PROBE_LTO artifacts (bitcode + lld-LTO link) must never serve a normal run
    if (g_env_jit.jit_probe_lto) {
        h = (h ^ hash("lto_probe")) * JIT_FNV_PRIME
    }
    // options _jit_vec3_ldu selects the vector-load emission shape
    h = (h ^ (LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = (h ^ uint64(opt_level)) * JIT_FNV_PRIME
    h = (h ^ uint64(size_level)) * JIT_FNV_PRIME
    h = (h ^ (emit_prologue ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = (h ^ (debug_info ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = (h ^ (g_jit_fast_math ? 1ul : 0ul)) * JIT_FNV_PRIME   // fast-math changes codegen → distinct cache
    h = (h ^ (JIT_HOST_FAST_INTEGER_MOD ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = (h ^ uint64(DAS_VECMATH_SSE)) * JIT_FNV_PRIME
    h = (h ^ (math_is_fused() ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = (h ^ (g_jit_strict_aliasing ? 1ul : 0ul)) * JIT_FNV_PRIME
    h = fold_run_limits(h)
    h = (h ^ uint64(int(g_jit_wrappers))) * JIT_FNV_PRIME
    h = (h ^ ((sanitize.address ? 1ul : 0ul) | (sanitize.undefined ? 2ul : 0ul) | (JIT_HOST_ASAN ? 4ul : 0ul))) * JIT_FNV_PRIME
    // split-built and monolith DLLs differ in inlining — never share a cache entry (bool only: partition count is data-driven)
    h = (h ^ (split ? 1ul : 0ul)) * JIT_FNV_PRIME
    // EH vs longjmp hosts emit different unwind tables — must not share
    // a cache entry (panic would crash)
    h = (h ^ (das_is_exceptions_enabled() ? 1ul : 0ul)) * JIT_FNV_PRIME
    // the box's cpuid set keys emission: a feature-gated artifact must
    // not cache-hit a box without it
    h = (h ^ uint64(uint(cpu_features_native()))) * JIT_FNV_PRIME
    // the force envs (DAS_JIT_X64/ARM64_FORCE_FEATURES): a forced
    // artifact must not cache-hit a normal run
    let forced = "{g_env_jit.jit_x64_force_features};{g_env_jit.jit_arm64_force_features}"
    if (forced != ";") {
        h = (h ^ hash(forced)) * JIT_FNV_PRIME
    }
    // a baseline class (DAS_JIT_BASELINE) picks the machine, the gates and the tune ladder - its artifact never serves a host run
    if (!cpu_class_generic(baseline)) {
        h = (h ^ hash(cpu_class_name(baseline))) * JIT_FNV_PRIME
    }
    h = fold_code_form(h, code_form)
    // Cross-compile artifacts key on their triple — a --jit-target DLL must not cache-hit a host run (foreign-arch dlopen)
    if (!empty(target_triple)) {
        h = (h ^ hash(target_triple)) * JIT_FNV_PRIME
    }
    return h
}

[arch(at = "../ARCHITECTURE_CODEGEN_IDENTITY.md#sources-key")]
def public jit_dll_basename(prog : Program?; funcs : array<FunctionPtr>; sources_key : uint64;
                            opt_level : int; size_level : int;
                            emit_prologue : bool; debug_info : bool; target_triple : string;
                            baseline : CpuClass; split : bool;
                            use_host_cpu : bool; sanitize : JitSanitize) : string {
    var h = LLVM_JIT_CODEGEN_VERSION
    for (fn in funcs) {
        h = (h ^ get_function_aot_hash(prog, fn)) * JIT_FNV_PRIME
    }
    h = fold_jit_only_inputs(prog, funcs, h)
    h = (h ^ sources_key) * JIT_FNV_PRIME
    h = (h ^ jit_program_salt(prog, opt_level, size_level, emit_prologue, debug_info, target_triple,
        baseline, split, use_host_cpu, sanitize)) * JIT_FNV_PRIME
    return "{h}"
}

def public jit_gc_stale_dlls(subdir : string; keep_basename : string; keep_names : table<string>; mine : table<string>) {
    // keep mask: the current DLL-hash prefix (dll/lib/exp/pdb/rsp + monolith .o) OR an exact keep_names entry (split obj cache's live partition objects - named by partition key, not dll hash)
    let keep_prefix = jit_key_prefix(keep_basename)
    dir(subdir) $(fname) {
        if (fname == "." || fname == ".." || jit_key_keeps(fname, keep_prefix, keep_names)
            || !(mine |> key_exists(fname))) return
        let full_path = "{subdir}/{fname}"
        var err : string
        let ok = remove(full_path, err)
        if (ok && empty(err)) {
            to_log(LOG_INFO, "LLVM JIT: GC stale artifact {full_path}\n")
        } else {
            to_log(LOG_WARNING, "LLVM JIT: failed to GC stale artifact {full_path}: {err}\n")
        }
    }
}

struct public JitState {
    dll : void?
    ee : void?
    ctx : void?
}

// always-on summary (a silent multi-second jit is indistinguishable from a hang) + the
// log_compile_time per-phase breakdown; both artifact paths report through here
def public jit_log_report(funcs : array<FunctionPtr>; recompiled : bool; opt_level : int; tier_known : bool;
                          split : bool; split_parts : int; debug_info : bool; log_time : bool; totalTime : int64;
                          t_hash, t_init, t_declare, t_probe, t_irgen, t_opt, t_emit, t_install, t_finalize : int) {
    var tuneStamped = 0
    for (fn in funcs) {
        for (ann in fn.annotations) {
            if (ann.annotation.name == "llvm_code" && find_arg(ann.arguments, "tune_suffix") is tString) {
                tuneStamped++
                break
            }
        }
    }
    let tuneTail = tuneStamped > 0 ? " incl {tuneStamped} tune-stamped" : ""
    let tierTail = tier_known ? ", O{opt_level}" : ""
    // always announce split - a split-built DLL's profile is not comparable to a monolith build
    let splitTail = !split ? "" : (split_parts > 0 ? ", split {split_parts} modules" : ", split")
    let debugTail = debug_info ? ", --jit-debug" : ""
    let totalDt = double(get_time_usec(totalTime)) / 1000000.0lf
    to_log(LOG_INFO, "LLVM JIT: {length(funcs)} functions{tuneTail} in {totalDt} sec ({recompiled ? "codegen" : "cache"}{tierTail}{splitTail}{debugTail})\n")
    if (log_time) {
        to_log(LOG_INFO, "LLVM JIT time: hash {jit_sec(t_hash)} init {jit_sec(t_init)} declare {jit_sec(t_declare)} probe {jit_sec(t_probe)} irgen {jit_sec(t_irgen)} optimize {jit_sec(t_opt)} emit+link {jit_sec(t_emit)} install {jit_sec(t_install)} finalize {jit_sec(t_finalize)}\n")
    }
}

def public handle_each_is_jitable(src : ExpressionPtr) : bool {
    assume srcT = src._type
    if (srcT == null || !srcT.isHandle || srcT.annotation == null) {
        return false
    }
    return get_jit_each(srcT.annotation) != null
}

//! The jit passes a handled index in its own C ABI, so the index has to be a primitive the
//! emitter can put in a register. Anything else (a typed id, a struct key) gets no address and
//! keeps the interpreter, whatever the annotation offers. Returns -1 when not passable.
def public jit_index_base_type(ixT : TypeDeclPtr) : int {
    if (ixT == null || ixT.isRef) {
        return -1
    }
    let bt = ixT.baseType
    if (bt == Type.tInt || bt == Type.tUInt || bt == Type.tInt64 || bt == Type.tUInt64 ||
        bt == Type.tInt8 || bt == Type.tUInt8 || bt == Type.tInt16 || bt == Type.tUInt16 ||
        bt == Type.tFloat || bt == Type.tString) {
        return int(bt)
    }
    return -1
}

def public handle_at_is_jitable(expr : ExprAt?) : bool {
    assume subExprT = expr.subexpr._type
    if (!subExprT.isHandle || subExprT.annotation == null) {
        return false
    }
    let ibt = jit_index_base_type(expr.index._type)
    if (ibt < 0) {
        return false
    }
    return get_jit_at(subExprT.annotation, ibt) != null
}

def public has_known_length(t : TypeDeclPtr) : bool =>
    t.isRange || t.baseType == Type.tFixedArray || t.isGoodArrayType

def public loop_source_is_jitable(src : ExpressionPtr) : bool {
    assume srcT = src._type
    if (srcT == null) {
        return false
    }
    return (has_known_length(srcT) || srcT.isIterator || srcT.isString
        || handle_each_is_jitable(src))
}

//! the interpreter's address of `func` in `ctx`; null when the context holds no such function
def public interpreter_function_addr(var ctx : Context?; func : Function?) : void? {
    let MNH = hash(get_mangled_name(func))
    let MNH_ADDR = get_function_address(MNH, *ctx)
    return MNH_ADDR == 0ul ? null : unsafe(reinterpret<void?>(MNH_ADDR))
}

def public get_dll_missing(prog : Program?; fns : array<FunctionPtr>; disabled : array<FunctionPtr>;
                           var dll : DLLHandle?; var uids : UidNodes?) {
    verify(!(is_in_completion() || is_compiling_macros() || is_folding()))

    var missing = array<Function?>()
    missing |> reserve(length(fns))
    var disabled_exists = array<Function?>()
    if (dll.handle == null) {
        for (fn in fns) {
            missing |> push(unsafe(reinterpret<Function?>(fn)))
        }
    } else {
        for (fn in fns) {
            let dll_name = uids.get_dll_fn_name(fn)
            let written_hash = dll.get_function_hash(dll_name)
            if (written_hash == null || get_function_aot_hash(prog, fn) != *written_hash) {
                missing |> push(unsafe(reinterpret<Function?>(fn)))
            }
        }
        for (fn in disabled) {
            let dll_name = uids.get_dll_fn_name(fn)
            let written_hash = dll.get_function_hash(dll_name)
            if (written_hash != null) {
                disabled_exists |> push(unsafe(reinterpret<Function?>(fn)))
            }
        }
    }
    return <- (<- missing, <- disabled_exists)
}

//! the candidate set against a DLL: a candidate the DLL holds under its own hash is bound; one
//! the DLL lacks was dropped by the emitter's content gate and stays interpreted; a candidate
//! held under another hash, or a `[no_jit]` function the DLL holds, is a miss
def public probe_dll(prog : Program?; var candidates : array<FunctionPtr>;
                     disabled : array<FunctionPtr>; var dll : DLLHandle?; var uids : UidNodes?) {
    verify(!(is_in_completion() || is_compiling_macros() || is_folding()))
    var bound : array<FunctionPtr>
    var mismatched = 0
    if (dll.handle != null) {
        for (fn in candidates) {
            let written_hash = dll.get_function_hash(uids.get_dll_fn_name(fn))
            if (written_hash == null) {
                continue
            }
            if (get_function_aot_hash(prog, fn) != *written_hash) {
                mismatched++
            } else {
                bound |> push(fn)
            }
        }
        for (fn in disabled) {
            if (dll.get_function_hash(uids.get_dll_fn_name(fn)) != null) {
                mismatched++
            }
        }
    } else {
        mismatched = length(candidates)
    }
    return <- (bound <- bound, mismatched = mismatched)
}

//! the program's jit selection becomes `selected` and nothing else - the emitter and the extern
//! resolver read it to tell a call into the DLL from a call through a slot
def public mark_jit_selection(prog : Program?; var selected : array<FunctionPtr>) {
    clear_jit_selection(prog)
    for (fn in selected) {
        set_jit_selected(prog, fn, true)
    }
}

//! Fills the DLL's extern slots for the functions it holds - interop addresses of the builtins
//! called, interpreter addresses of the callees the DLL lacks, the handled-type and table helpers.
//! A slot the DLL lacks was lowered inline and is skipped; one nothing can fill lands in `errors`.
let public FN_JIT_AST_CONSTANT      = "das_ast_constant"

def public ast_constant_address() : void? {
    var address : void?
    get_module("ast_core") |> for_each_function("ast_constant") $(fn) {
        address = get_builtin_function_address(fn)
    }
    return address
}

class public DllExternResolver : AstVisitor {
    @do_not_delete prog : Program?
    @do_not_delete dll : DLLHandle?
    @do_not_delete jit_context : Context?
    @do_not_delete thisFunc : Function?
    @do_not_delete thisBlock : array<ExprBlock?>
    @do_not_delete uid : UidNodes?
    errors : array<string>
    fold_only : bool   //! the cache key's walk: fold every slot name a load could bind, compute no address, fill nothing
    slot_name_fold : uint64

    def override canVisitWithAliasSubexpression(expr : ExprAssume?) : bool => false

    def override preVisitFunction(var fun : FunctionPtr) : void {
        uid.reset(fun)
        thisFunc = fun
    }

    def override visitFunction(fun : FunctionPtr) : FunctionPtr {
        thisFunc = null
        uid.reset(null)
        return fun
    }

    def DllExternResolver(_prog : Program?; var _dll : DLLHandle?; ctx : Context?; uids : UidNodes?) {
        prog = _prog
        dll = _dll
        jit_context = ctx
        uid = uids
    }

    def private fail(msg : string) {
        errors |> push(msg)
    }

    //! true on the cache key's walk, which takes the slot's name and stops before any address is computed
    def private folded(name : DllName) : bool {
        if (fold_only) {
            slot_name_fold = (slot_name_fold ^ hash(name.name)) * JIT_FNV_PRIME
        }
        return fold_only
    }

    //! `what` names the slot only on failure - the message is a `describe` the success path never pays for
    def private set_slot(name : DllName; ptr : void?; what : block<() : string>) {
        if (dll.set_glob_address(name, ptr) && ptr == null) {
            fail("missing {invoke(what)}")
        }
    }

    def make_call(expr : ExprCallFunc?) {
        if (expr.func == null) return
        let slot = uid.get_dll_fn_name_ptr(expr.func)
        return if (folded(slot))
        if (expr.func.flags.builtIn) {
            let FUNC_PTR = uid.builtin_address(expr.func)
            if (dll.set_glob_address(slot, FUNC_PTR) && FUNC_PTR == null
                    && !is_dasbind_extern(expr.func)) {
                fail("missing interop function pointer for {expr.func._module.name}::{expr.func.name} // {get_mangled_name(expr.func)} at {describe(expr.at)}")
            }
        } elif (!is_jit_selected(prog, expr.func)) {
            set_slot(slot, interpreter_function_addr(jit_context, expr.func)) {
                return "function pointer for {expr.func.name} at {describe(expr.at)}"
            }
        }
    }

    def override preVisitExprNew(expr : ExprNew?) {
        if (expr.typeexpr.isHandle) {
            let slot = uid.get_new(expr.typeexpr)
            if (!folded(slot)) {
                set_slot(slot, get_jit_new(expr.typeexpr.annotation)) {
                    return "new`handle function pointer for {describe(expr.typeexpr)}"
                }
            }
            if (expr.initializer) {
                //! the type's constructor runs over the object new made
                make_call(expr)
            }
        } elif (expr.typeexpr.baseType == Type.tFixedArray) {
            // the handle gate lives on the chain element (the head is tFixedArray);
            // borrow-walk — this pass runs outside ast_gc_guard, clones would leak
            var elemT = expr.typeexpr
            while (elemT.baseType == Type.tFixedArray && elemT.firstType != null) {
                elemT = elemT.firstType
            }
            if (elemT.baseType == Type.tHandle) {
                let slot = uid.get_new(expr.typeexpr)
                return if (folded(slot))
                set_slot(slot, get_jit_new(elemT.annotation)) {
                    return "new`handle function pointer for {describe(expr.typeexpr)}"
                }
            } elif (expr.initializer) {
                make_call(expr)
            }
        } elif (expr.initializer) {
            make_call(expr)
        }
    }

    def override preVisitExprCall(expr : ExprCall?) {
        make_call(expr)
    }

    def override preVisitExprOp2(var expr : ExprOp2?) {
        if (expr.func != null) {
            make_call(expr)
        }
    }

    def override preVisitExprOp1(var expr : ExprOp1?) {
        if (expr.func != null) {
            make_call(expr)
        }
    }

    def override preVisitExprDelete(var expr : ExprDelete?) {
        assume subT = expr.subexpr._type
        if (subT.isPointer && subT.firstType.isHandle) {
            assume firstT = subT.firstType
            let slot = uid.get_delete_type(firstT)
            return if (folded(slot))
            set_slot(slot, get_jit_delete(firstT.annotation)) {
                return "delete`handle function pointer for {describe(firstT)}"
            }
        }
    }

    def override preVisitExprClone(expr : ExprClone?) : void {
        assume leftT = expr.left._type
        if (leftT.isHandle) {
            let slot = uid.get_clone_type(leftT)
            return if (folded(slot))
            set_slot(slot, get_jit_clone(leftT.annotation)) {
                return "clone`handle function pointer for {describe(leftT)}"
            }
        }
    }

    def override preVisitExprAddr(expr : ExprAddr?) {
        let slot = uid.get_addr(expr)
        return if (folded(slot))
        set_slot(slot, interpreter_function_addr(jit_context, expr.func)) {
            return "function pointer for {expr.func.name}"
        }
    }

    def override preVisitExprMakeStructIndex(expr : ExprMakeStruct?; index : int; last : bool) : void {
        return if (expr.constructor == null)
        let slot = uid.get_ctor(expr)
        return if (folded(slot) || is_jit_selected(prog, expr.constructor))
        set_slot(slot, interpreter_function_addr(jit_context, expr.constructor)) {
            return "function pointer for {expr.constructor.name}"
        }
    }

    def override preVisitExprAscend(expr : ExprAscend?) : void {
        if (expr.subexpr._type.isHandle) {
            assume firstT = expr.subexpr._type
            let slot = uid.get_ascend_new(expr)
            return if (folded(slot))
            set_slot(slot, get_jit_new(firstT.annotation)) {
                return "new`handle function pointer for {describe(firstT)}"
            }
        }
    }

    def bind_ast_constant() {
        let slot = DllName(FN_JIT_AST_CONSTANT)
        return if (folded(slot))
        set_slot(slot, ast_constant_address()) {
            return "ast_constant function pointer"
        }
    }

    def override preVisitExprQuote(expr : ExprQuote?) : void {
        bind_ast_constant()
    }

    def override preVisitExprTypeInfo(expr : ExprTypeInfo?) : void {
        if (expr.trait == "ast_typedecl") {
            bind_ast_constant()
        }
    }

    def override preVisitExprMakeBlock(expr : ExprMakeBlock?) : void {
        thisBlock |> push <| unsafe(reinterpret<ExprBlock?>(expr._block))
    }

    def override visitExprMakeBlock(expr : ExprMakeBlock?) : ExpressionPtr {
        thisBlock |> pop()
        return expr
    }

    // Pre-bind the JIT table-fn globals for the standalone-exe / cache-reload path. String
    // keys route through the precomputed-hash helpers (see build_table_find/at), so bind
    // those globals instead of the per-type ones.
    def bind_jit_table_find_glob(t : Type) {
        // String find is fully inline (no glob). Non-string binds the per-type C++ find glob — still
        // used by non-workhorse keys (vectors / structs) that route through build_table_find_call.
        if (t != Type.tString) {
            let slot = DllName(FN_JIT_TABLE_FIND(t))
            return if (folded(slot))
            dll.set_glob_address(slot, get_jit_table_find(unsafe(reinterpret<int>(t))))
        }
    }
    def bind_jit_table_at_glob(t : Type) {
        if (t == Type.tString) {
            let with_hash = DllName(FN_JIT_STRING_TABLE_AT_WITH_HASH())
            let after_miss = DllName(FN_JIT_STRING_TABLE_AT_AFTER_PACKED_MISS())
            if (folded(with_hash)) {
                folded(after_miss)
                return
            }
            dll.set_glob_address(with_hash, get_jit_string_table_at_with_hash())
            dll.set_glob_address(after_miss, get_jit_string_table_at_after_packed_miss())
        } else {
            // Non-string keys are open-addressed: the inline probe handles find/at hits and routes a
            // miss to the regular C++ at (FN_JIT_TABLE_AT) — no packed after-miss helper needed.
            let slot = DllName(FN_JIT_TABLE_AT(t))
            return if (folded(slot))
            dll.set_glob_address(slot, get_jit_table_at(unsafe(reinterpret<int>(t))))
        }
    }

    def override preVisitExprAt(expr : ExprAt?) {
        assume subExprT = expr.subexpr._type
        if (subExprT.isGoodTableType) {
            bind_jit_table_at_glob(table_key_storage_base_type(subExprT.firstType))
        } elif (handle_at_is_jitable(expr)) {
            assume ixT = expr.index._type
            let slot = uid.get_at_type(subExprT, ixT)
            return if (folded(slot))
            dll.set_glob_address(slot, get_jit_at(subExprT.annotation, jit_index_base_type(ixT)))
        }
    }

    def override preVisitExprForSource(var expr : ExprFor?, var source : ExpressionPtr, last : bool) : void {
        if (handle_each_is_jitable(source)) {
            let slot = uid.get_each_type(source._type)
            return if (folded(slot))
            dll.set_glob_address(slot, get_jit_each(source._type.annotation))
        }
    }

    def override preVisitExprSetInsert(expr : ExprSetInsert?) {
        bind_jit_table_at_glob(table_key_storage_base_type(expr.arguments[0]._type.firstType))
    }

    def override preVisitExprKeyExists(expr : ExprKeyExists?) {
        bind_jit_table_find_glob(table_key_storage_base_type(expr.arguments[0]._type.firstType))
    }

    def override preVisitExprFind(expr : ExprFind?) {
        bind_jit_table_find_glob(table_key_storage_base_type(expr.arguments[0]._type.firstType))
    }

    def override preVisitExprSafeAt(expr : ExprSafeAt?) {
        assume subExprT = expr.subexpr._type
        if (subExprT.isGoodTableType || (subExprT.isPointer && subExprT.firstType.isGoodTableType)) {
            var etype = subExprT.isPointer ? subExprT.firstType : subExprT
            bind_jit_table_find_glob(table_key_storage_base_type(etype.firstType))
        }
    }

    def override preVisitExprErase(expr : ExprErase?) {
        let t = table_key_storage_base_type(expr.arguments[0]._type.firstType)
        let slot = DllName(FN_JIT_TABLE_ERASE(t))
        return if (folded(slot))
        dll.set_glob_address(slot, get_jit_table_erase(unsafe(reinterpret<int>(t))))
    }
}

//! the name of every extern slot a load of `funcs` could bind, folded into `seed`
[arch(at = "../ARCHITECTURE_CODEGEN_IDENTITY.md#extern-slot-names-key")]
def public fold_extern_slot_names(prog : Program?; funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var no_ids : table<void?, uint64>
    var uids = new UidNodes(prog, no_ids)
    uids.hints_only = true
    var resolver = new DllExternResolver(prog, null, null, uids)
    resolver.fold_only = true
    resolver.slot_name_fold = seed
    make_visitor(*resolver) $(adapter) {
        for (fn in funcs) {
            visit(fn, adapter)
        }
    }
    let res = resolver.slot_name_fold
    unsafe {
        delete resolver
        delete uids
    }
    return res
}

//! every backend-only input of `funcs` no AOT hash sees, folded into `seed` - the ONE fold both the DLL key and each split partition's key take
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_jit_only_inputs(prog : Program?; funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var h = fold_function_names(funcs, seed)
    h = fold_loop_hints(funcs, h)
    h = fold_llvm_code_hints(funcs, h)
    h = fold_function_hints(funcs, h)
    h = fold_strict_aliasing_exclusions(funcs, h)
    h = fold_panic_wrappers(funcs, h)
    h = fold_partition_local(funcs, h)
    h = fold_solid_globals(funcs, h)
    return fold_extern_slot_names(prog, funcs, h)
}

//! each function's mangled name, the name the DLL holds it under
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_function_names(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var h = seed
    for (fn in funcs) {
        h = (h ^ hash(get_mangled_name(fn))) * JIT_FNV_PRIME
    }
    return h
}

class private SolidGlobalHashVisitor : AstVisitor {
    h : uint64
    def override preVisitExprVar(expr : ExprVar?) : void {
        // a name with no variable is in code that is never emitted
        return if (expr.variable == null || expr.varFlags._block || expr.varFlags.local
            || expr.varFlags.argument || !expr.variable._module.moduleFlags.isSolidContext)
        h = (h ^ hash(get_mangled_name(expr.variable))) * JIT_FNV_PRIME
        h = (h ^ uint64(expr.variable.stackTop)) * JIT_FNV_PRIME
    }
}

//! the place of each solid-context global a body uses, after its
//! name: another module's globals move it and change no AOT hash
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_solid_globals(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    var vis = new SolidGlobalHashVisitor()
    vis.h = seed
    make_visitor(*vis) $(adapter) {
        for (fn in funcs) {
            visit(fn.body, adapter)
        }
    }
    let r = vis.h
    unsafe { delete vis }
    return r
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def private fold_marked(funcs : array<FunctionPtr>; seed : uint64; mark : string;
                        is_marked : block<(fn : FunctionPtr) : bool>) : uint64 {
    var h = seed
    for (fn in funcs) {
        if (invoke(is_marked, fn)) {
            h = (h ^ hash(get_mangled_name(fn))) * JIT_FNV_PRIME
            h = (h ^ hash(mark)) * JIT_FNV_PRIME
        }
    }
    return h
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds"),
 arch(at = "../ARCHITECTURE_JIT_ENTRY.md#panic-wrappers")]
def public fold_panic_wrappers(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    return fold_marked(funcs, seed, "panic_wrapper") $(fn) {
        return g_panic_wrapped |> key_exists(intptr(fn))
    }
}

[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def private fold_partition_local(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    return fold_marked(funcs, seed, "partition_local") $(fn) {
        return g_partition_local |> key_exists(intptr(fn))
    }
}

//! the typed model's verdicts, each after the name of the function
//! it untags: a verdict can change through another partition's body
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#hint-folds")]
def public fold_strict_aliasing_exclusions(funcs : array<FunctionPtr>; seed : uint64) : uint64 {
    return fold_marked(funcs, seed, "no_strict_aliasing") $(fn) {
        return g_strict_aliasing_excluded |> key_exists(hash(get_mangled_name(fn)))
    }
}

//! fills the DLL's extern slots for `funcs`; the errors, empty on success
def public resolve_dll_externs(prog : Program?; var dll : DLLHandle?; var ctx : Context?; var uids : UidNodes?; funcs : array<FunctionPtr>) : array<string> {
    var resolver = new DllExternResolver(prog, dll, ctx, uids)
    make_visitor(*resolver) $(adapter) {
        for (fn in funcs) {
            visit(fn, adapter)
        }
    }
    var errors <- resolver.errors
    unsafe {
        delete resolver
    }
    return <- errors
}

//! points every function's sim node at its code in the DLL
[arch(at = "../ARCHITECTURE_JIT_ENTRY.md#partition-local")]
def public install_dll_functions(var dll : DLLHandle?; var ctx : Context?; var uids : UidNodes?; funcs : array<FunctionPtr>) {
    for (fun in funcs) {
        let simfun = get_function_by_mangled_name_hash(hash(get_mangled_name(fun)), *ctx)
        var gen = dll.get_function_address(uids.get_dll_fn_name(fun))
        if (gen != null) {
            gen |> unsafe(instrument_jit(simfun, fun.at, *ctx))
        } else {
            unsafe(remove_jit(simfun))
        }
    }
}

//! Everything `run_jit` decides before it touches LLVM: the resolved options, the candidate set
//! (every used function the policy selects, `[no_jit]` aside) and the content-addressed DLL name.
//! Its inputs are the program and the command line, so the link module and the emitter compute the same plan.
struct public JitPlan {
    aot_host : bool
    jit_all_functions : bool
    debug_info : bool
    dump_ir : bool
    dump_ir_path : string
    //! an optimization-remark flag is set, so codegen runs past every
    //! cache
    remarks : bool
    gen_exe : bool
    gen_lib : bool
    lib_static : bool
    refusal : string   //! why this run must not start codegen; empty when it may
    lib_export_marked : bool
    lib_bindings : string
    exe_main : string
    compile_only : bool
    emit_aot_object : bool
    use_dll : bool
    in_memory : bool    //! the run ends on the in-memory engine
    split_requested : bool
    split_modules : int
    jit_split : bool
    obj_cache : bool
    program_cache_dir : string
    jit_lto : bool
    opt_level : int
    size_level : int
    emit_prologue : bool
    exe_strict : bool
    config_out_path : string
    output_path : string
    path_to_shared_lib : string
    path_to_linker : string
    target_triple : string
    gen_wasm : bool
    runtime_lib_override : string
    emit_object : bool
    wasm_threads : bool
    check_abi : bool
    linker_string : string
    register_all_modules : bool
    baseline : CpuClass
    exe_host_cpu : bool
    use_host_cpu : bool
    log_jit_time : bool
    sanitize : JitSanitize
    dll_hash_basename : string
    candidates : array<FunctionPtr>
    disabled : array<FunctionPtr>
}

def public report_collect_errors(var plan : JitPlan) : bool {
    //! Logs every function the JIT would compile that reaches a heap collection without proof; true when the program must not be jitted.
    if (plan.gen_exe || plan.gen_lib) return false
    var proven : array<FunctionPtr>
    var failed = false
    for (fun in plan.candidates) {
        let why = collect_carrier_violation(fun)
        if (empty(why)) {
            proven |> push(fun)
        } else {
            let level = plan.emit_aot_object ? LOG_WARNING : LOG_ERROR
            let what = "function '{fun.name}' can reach heap_collect, and {why}"
            let hint = "mark it [no_jit] to keep it interpreted"
            to_log(level, "LLVM JIT: {describe(fun.at)}: {what}; {hint}\n")
            failed = !plan.emit_aot_object
        }
    }
    plan.candidates <- proven
    return failed
}

def private jit_selects(fun : FunctionPtr; rqj : bool; aot_host : bool; jit_all : bool; var ctx : Context?) : bool {
    if (rqj) return true
    if (!aot_host) return jit_all
    return !is_aot_function(get_function_by_mangled_name_hash(hash(get_mangled_name(fun)), *ctx))
}

//! a clang driver that reads the bundled LLVM's bitcode: `c++` on a
//! GNU box drives no LTO, and an older clang reads none of it
def private lto_driver() : string {
    var major, minor, patch : uint
    LLVMGetVersion(unsafe(addr(major)), unsafe(addr(minor)), unsafe(addr(patch)))
    let versioned = "clang++-{int(major)}"
    if (executable_on_path(versioned)) return versioned
    if (!executable_on_path("clang++")) return ""
    var text = ""
    unsafe(popen("clang++ --version 2>&1") $(f) {
        if (f != null) {
            text = fread(f)
        }
    })
    let at = find(text, "clang version ")
    if (at < 0 || find(text, "Apple") >= 0) return ""
    let rest = slice(text, at + length("clang version "))
    let dot = find(rest, ".")
    return to_int(dot < 0 ? rest : slice(rest, 0, dot)) >= int(major) ? "clang++" : ""
}

//! what keeps a split exe's objects out of the cache, "" for
//! nothing
[arch(at = "../ARCHITECTURE_CODEGEN_IDENTITY.md#split-obj-cache-exe")]
def private exe_cache_blocker(prog : Program?) : string {
    return "-jit-no-cache" if (!prog.policies.jit_dll_mode)
    return "DAS_TUNE_MODE=fat" if (g_env_tune.tune_mode == "fat")
    return program_sources_key(prog) == 0ul ? "no sources key" : ""
}

[arch(at="../ARCHITECTURE_EXE.md#split-exe-lto")]
def private resolve_split_options(var plan : JitPlan; cli_opts : JitCliOptions; prog : Program?; announce : bool) {
    let split_option = prog._options |> find_arg("_jit_split_modules")
    plan.split_requested = (cli_opts.split_modules |> is_some()) || !(split_option is nothing)
    plan.split_modules = cli_opts.split_modules |> unwrap_or(split_option ?as tInt ?? -1)
    //! a host-target exe splits for its LTO link, or when its build
    //! command asks; the slots' comdats are the host's object format
    let exe_host = plan.gen_exe && !plan.gen_lib && !plan.gen_wasm && empty(plan.target_triple)
    var lto_wanted = exe_host && (cli_opts.lto |> unwrap_or(false))
    if (lto_wanted && empty(plan.path_to_linker) && get_platform_name() != "windows") {
        plan.path_to_linker = lto_driver()
        if (empty(plan.path_to_linker)) {
            lto_wanted = false
            if (announce) {
                let why = "no clang++ that reads this LLVM's bitcode on PATH"
                to_log(LOG_INFO, "LLVM JIT: {why} - the exe links without LTO\n")
            }
        }
    }
    let exe_split = exe_host && ((cli_opts.split_modules |> is_some()) || lto_wanted)
    plan.jit_split = plan.split_modules != 0 && (plan.use_dll || exe_split)
    if (announce && (cli_opts.split_modules |> is_some()) && plan.split_modules != 0 && !plan.jit_split) {
        to_log(LOG_WARNING, "LLVM JIT: --jit-split-modules applies to the JIT DLL path and to a host-target -exe only - ignored for this artifact mode\n")
    }
    plan.jit_lto = lto_wanted && plan.jit_split
    // a pinned DLL has no cache folder, an LTO link takes bitcode
    let obj_cache_default = (prog._options |> find_arg("_jit_obj_cache")) ?as tBool ?? true
    let obj_cache_asked = (cli_opts.obj_cache |> unwrap_or(obj_cache_default ? 1 : 0)) != 0
    let pinned_path = !(string(prog.policies.jit_output_path) |> empty())
    let cacheable = plan.jit_split && !plan.jit_lto
    let exe_blocker = cacheable && plan.gen_exe ? exe_cache_blocker(prog) : ""
    let cache_allowed = plan.gen_exe ? empty(exe_blocker) : !pinned_path
    plan.obj_cache = (cacheable && cache_allowed && obj_cache_asked
        && !plan.dump_ir && !plan.remarks)
    if (announce && !empty(exe_blocker)) {
        to_log(LOG_INFO, "LLVM JIT: {exe_blocker} - " +
            "this split exe takes no object from the cache\n")
    }
    if (announce && (cli_opts.obj_cache |> is_some()) && !cacheable) {
        to_log(LOG_WARNING, "LLVM JIT: --jit-obj-cache applies under --jit-split-modules " +
            "without --jit-lto only - ignored for this run\n")
    }
}

//! an exe or a library links the runtime libraries, which a sanitizer host built under its sanitizer and which call its
//! runtime, beside the instrumentation the run asked for; the sanitizer runtimes are the compiler's own, so the link runs
//! through clang++ unless a linker is named. A static library is archived, not linked, and its host links the runtimes
def private link_with_sanitizers(var plan : JitPlan; host_ubsan : bool) {
    let archived = plan.gen_lib && plan.lib_static
    return if (!plan.gen_exe || archived || plan.gen_wasm || !empty(plan.target_triple)
        || get_platform_name() == "windows")
    let wanted = fixed_array(plan.sanitize.address || JIT_HOST_ASAN, plan.sanitize.undefined || host_ubsan, host_has_symbol("__tsan_init"))
    let names <- [for (name, on in fixed_array("address", "undefined", "thread"), wanted); name; where on]
    return if (empty(names))
    plan.linker_string = "-fsanitize={join(names, ",")} {plan.linker_string}"
    if (empty(plan.path_to_linker)) {
        plan.path_to_linker = "clang++"
    }
}

def private resolve_sanitize_option(var plan : JitPlan; cli_opts : JitCliOptions; prog : Program?; announce : bool) {
    assume san = plan.sanitize
    let host_ubsan = host_has_symbol(JIT_UBSAN_RUNTIME_SYMBOL)
    let requested = cli_opts.sanitize |> unwrap_or(
        (prog._options |> find_arg("_jit_sanitize")) ?as tString ?? "")
    //! a sanitizer host instruments its jitted code with its own sanitizer, unless the run names a list - `none` names nothing
    let by_default = empty(requested)
    //! the in-memory engine resolves a static constructor by symbol, and asan's module constructor is internal
    san.address = by_default && JIT_HOST_ASAN && !plan.in_memory
    san.undefined = by_default && host_ubsan
    for (name in split(requested, ",")) {
        if (name == "address") {
            san.address = true
        } elif (name == "undefined") {
            san.undefined = true
        } elif (!empty(name) && name != "none") {
            panic("LLVM JIT: --jit-sanitize={name} names no sanitizer - address, undefined or none")
        }
    }
    if (san.address && plan.in_memory) {
        panic("LLVM JIT: --jit-sanitize=address runs on the JIT DLL path only - the in-memory engine (-jit-no-cache, a static daslang) cannot run asan's module constructor")
    }
    //! the artifact loads into this process and calls its sanitizer runtime
    let loads_here = !plan.gen_exe && !plan.compile_only
    if (loads_here && ((san.address && !JIT_HOST_ASAN) || (san.undefined && !host_ubsan))) {
        panic("LLVM JIT: --jit-sanitize={requested} needs the sanitizer runtime in this process - build daslang with -DDAS_USE_SANITIZER, or pass --jit-compile-only")
    }
    if (announce && (san.address || san.undefined)) {
        let names = san.address && san.undefined ? "address,undefined" : (san.address ? "address" : "undefined")
        to_log(LOG_INFO, "LLVM JIT: --jit-sanitize={names}{by_default ? " (the host's sanitizer; --jit-sanitize=none turns it off)" : ""}\n")
    }
    link_with_sanitizers(plan, host_ubsan)
}

//! --jit-static: an archive under -lib, the runtime linked into a
//! host-target -exe; Windows refuses the exe form before codegen
def private resolve_static_option(var plan : JitPlan; cli_opts : JitCliOptions; announce : bool) {
    let requested = cli_opts.lib_static |> unwrap_or(false)
    if (!plan.gen_exe) {
        if (announce && requested) {
            to_log(LOG_WARNING, "LLVM JIT: --jit-static applies to -lib and -exe only - ignored\n")
        }
        return
    }
    if (!plan.gen_lib && (plan.gen_wasm || !empty(plan.target_triple))) {
        if (announce && requested) {
            to_log(LOG_WARNING, "LLVM JIT: --jit-static applies to a host-target -exe - ignored\n")
        }
        return
    }
    plan.lib_static = requested
    if (requested && !plan.gen_lib && get_platform_name() == "windows") {
        plan.refusal = "--jit-static on -exe is not supported on Windows"
    }
}

//! a cross-target library is 64-bit only - the host bakes 8-byte
//! pointer layouts into the object - and has no shared library for
//! dasbind
def private resolve_cross_lib_options(var plan : JitPlan; announce : bool) {
    return if (!plan.gen_lib || empty(plan.target_triple))
    let triple = plan.target_triple
    let wide = (triple |> starts_with("wasm64") || triple |> starts_with("aarch64")
        || triple |> starts_with("arm64") || triple |> starts_with("x86_64"))
    if (!wide) {
        plan.refusal = ("a cross-target library is 64-bit only (wasm64, aarch64, x86_64) - " +
            "the 64-bit host bakes 8-byte pointer layouts that a 32-bit runtime reads as 4")
    }
    if (plan.lib_static) {
        if (announce) {
            to_log(LOG_WARNING, "LLVM JIT: a cross-target library is always one object - " +
                "--jit-static ignored\n")
        }
        plan.lib_static = false
    }
    if (!empty(plan.lib_bindings)) {
        if (announce) {
            to_log(LOG_WARNING, "LLVM JIT: --jit-lib-bindings names a shared library for dasbind " +
                "to load - a cross-target library has none, ignored\n")
        }
        plan.lib_bindings = ""
    }
}

//! true when simulate bound a C++ AOT body to a function `prog` uses
def private links_aot(prog : Program?; var ctx : Context?) : bool {
    var linked = false
    prog |> for_each_module() $(mod) {
        mod |> for_each_function("") $(fun) {
            if (!linked && is_used(prog, fun)) {
                let mnh = hash(get_mangled_name(fun))
                linked = is_aot_function(get_function_by_mangled_name_hash(mnh, *ctx))
            }
        }
    }
    return linked
}

def private resolve_keep_alive(prog : Program?; announce : bool) {
    g_jit_keep_alive = prog.policies.keep_alive
    if (announce && g_jit_keep_alive) {
        to_log(LOG_INFO, ("LLVM JIT: keep_alive - native code calls the host's hook once in " +
            "{KEEP_ALIVE_ROUNDS} rounds\n"))
    }
}

//! the plan for `prog`; `announce` prints the one-time lines (the baseline class, the exe host
//! CPU) - the first computation in a run passes true, a recomputation false
def public make_jit_plan(prog : Program?; var ctx : Context?; announce : bool) : JitPlan =>
    <- make_jit_plan(prog, ctx, announce, jit_cli_options_or_default())

def public make_jit_plan(prog : Program?; var ctx : Context?; announce : bool; cli_opts : JitCliOptions) : JitPlan {   // nolint:STYLE038 - one flat resolution of every emission input; a split would hide which inputs key the cache
    var plan = JitPlan(aot_host = prog.policies.jit_enabled && links_aot(prog, ctx),
        jit_all_functions = prog.policies.jit_jit_all_functions,
        debug_info = cli_opts.debug_info |> unwrap_or(prog.policies.jit_debug_info),
        dump_ir = cli_opts.dump_ir |> is_some,
        dump_ir_path = cli_opts.dump_ir |> unwrap_or(""),
        remarks = ((cli_opts.remarks |> is_some) || (cli_opts.remarks_missed |> is_some)
            || (cli_opts.remarks_analysis |> is_some)))
    if (announce && prog.policies.jit_dll_mode && !das_is_dll_build()) {
        // a legitimate configuration (static daslang), but the cost is worth naming: no DLL
        // cache exists, so every -jit run pays full in-memory codegen
        to_log(LOG_WARNING, "LLVM JIT: dll mode requested but this daslang build is static - no DLL cache, " +
            "every run pays full in-memory codegen\n")
    }
    plan.gen_lib = cli_opts.lib |> unwrap_or(
        (prog._options |> find_arg("_jit_lib")) ?as tBool ?? false)
    plan.gen_exe = prog.policies.jit_exe_mode || plan.gen_lib
    plan.lib_bindings = cli_opts.lib_bindings |> unwrap_or("")
    plan.lib_export_marked = cli_opts.lib_export_marked |> unwrap_or(
        (prog._options |> find_arg("_jit_lib_export_marked")) ?as tBool ?? false)
    if (announce && !plan.gen_lib) {
        if (cli_opts.lib_bindings |> is_some()) {
            to_log(LOG_WARNING, "LLVM JIT: --jit-lib-bindings applies to -lib only - ignored for this run\n")
        }
    }
    plan.exe_main = "main"
    // --jit-compile-only: build + verify + optimize (+dump), write/load/install nothing —
    // the program runs interpreted. Also bypasses the DLL cache probe, so the
    // generators always run (this is the cross-emission smoke rail).
    plan.compile_only = jit_compile_only(cli_opts, prog)
    // Offline AOT: emit the whole used function set to a .o for static linking, with a
    // load ctor registering them into the AOT library. Mutually exclusive with dll
    // mode (no in-memory engine work, no instrument).
    plan.emit_aot_object = prog.policies.jit_emit_object
    plan.config_out_path = string(prog.policies.jit_output_path)
    plan.use_dll = prog.policies.jit_dll_mode && das_is_dll_build() && !plan.gen_exe && !plan.compile_only && !plan.emit_aot_object
    let content_keyed = plan.use_dll && empty(plan.config_out_path)
    let sources_key = content_keyed ? program_sources_key(prog) : 0ul
    if (content_keyed && sources_key == 0ul) {
        plan.use_dll = false
        if (announce) {
            to_log(LOG_WARNING, "LLVM JIT: {prog.getThisModule.fileName} has no sources key - " +
                "no DLL cache, this run pays full in-memory codegen\n")
        }
    }
    plan.in_memory = !(plan.use_dll || plan.gen_exe || plan.compile_only || plan.emit_aot_object)
    plan.opt_level = cli_opts.opt_level |> unwrap_or(prog.policies.jit_opt_level)
    plan.size_level = cli_opts.size_level |> unwrap_or(prog.policies.jit_size_level)
    if (announce && plan.size_level != 0) {
        to_log(LOG_INFO, "LLVM JIT: --jit-size-level={plan.size_level} runs the O2 passes for "
            + "size, --jit-opt-level={plan.opt_level} does not choose them\n")
    }
    // This policy must be set before compilation so stack-frame sizes include the prologue.
    plan.emit_prologue = prog.policies.emit_prologue
    // strict: a standalone exe with a no_jit function fails the build
    // (collect_standalone_functions)
    plan.exe_strict = true
    plan.program_cache_dir = ".cache/daslang/{prog.thisNamespace}"
    plan.output_path = (plan.config_out_path |> empty()
        ? plan.program_cache_dir : plan.config_out_path)
    plan.path_to_shared_lib = string(prog.policies.jit_path_to_shared_lib)
    // CLI --jit-path-to-linker wins over the script-level policy.
    plan.path_to_linker = cli_opts.path_to_linker |> unwrap_or(string(prog.policies.jit_path_to_linker))
    let opt_target = (prog._options |> find_arg("_jit_target")) ?as tString ?? ""
    plan.target_triple = cli_opts.target |> unwrap_or(opt_target)
    // the compile-time target folds (get_target_triple, get_target_architecture_name) read the
    // command line, never this option: a script-level triple the command line does not carry
    // would emit for one target with every tier gate folded for the host
    if (!empty(plan.target_triple) && get_target_triple() != plan.target_triple) {
        panic("LLVM JIT: the target triple `{plan.target_triple}` is not on the command line - "
            + "pass --jit-target={plan.target_triple} after the `--` separator (the compile-time "
            + "target folds read argv, so `options _jit_target` alone folds the host's tiers "
            + "into a cross artifact)")
    }
    plan.gen_wasm = plan.gen_exe && (plan.target_triple |> starts_with("wasm"))
    if (plan.gen_exe && !plan.gen_lib && !plan.gen_wasm) {
        if (empty(plan.config_out_path)) {
            plan.output_path = default_exe_path(string(prog.getThisModule.fileName))
        }
        if (stat(plan.output_path).is_dir) {
            plan.refusal = "the exe path {plan.output_path} is a directory - pass -output <file>"
        }
    }
    // Optional CLI override for the wasm runtime archive location. Falls
    // back to `options _jit_runtime_lib = "..."` then write_wasm's
    // find_runtime_lib() auto-locate under web/output/lib/.
    plan.runtime_lib_override = cli_opts.runtime_lib |> unwrap_or(
        (prog._options |> find_arg("_jit_runtime_lib")) ?as tString ?? "")
    // --jit-emit-object: emit the wasm object and skip the emcc link (the caller
    // links it, e.g. daspkg release wasm). Sidesteps the link entirely, including
    // the Windows popen-quoting failure path in link_wasm.
    plan.emit_object = cli_opts.emit_object |> unwrap_or(false)
    // --jit-threads: emit a -pthread-compatible wasm object (+atomics,+bulk-memory).
    plan.wasm_threads = cli_opts.threads |> unwrap_or(false)
    // --jit-check-abi: emit the handled-type host-vs-target layout check (a stderr warning on
    // drift) into initialize_modules().
    plan.check_abi = cli_opts.check_abi |> unwrap_or(false)
    // Extra args appended verbatim to the host linker cmd. CLI > script option.
    plan.linker_string = cli_opts.linker_string |> unwrap_or(
        (prog._options |> find_arg("_jit_linker_string")) ?as tString ?? "")
    plan.register_all_modules = cli_opts.register_all_modules |> unwrap_or(false)
    resolve_split_options(plan, cli_opts, prog, announce)

    // Set global options
    let vec3_ldu = prog._options |> find_arg("_jit_vec3_ldu")
    LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS = (vec3_ldu ?as tBool
        ?? LLVM_JIT_ALLOW_UNALIGNED_VECTOR_READ_OUT_OF_BOUNDS_DEFAULT)
    // `options fast_math` (or policies.fast_math) is the one knob; `_jit_fast_math` kept as a legacy alias
    // a runtime built -ffast-math already relaxes the interpreter's own ops, so the JIT inherits
    // that unless the program says otherwise; `options fast_math` still wins either way
    g_jit_fast_math = (prog._options |> find_arg("fast_math") ?as tBool ?? (prog.policies.fast_math || HOST_FAST_MATH)) || (prog._options |> find_arg("_jit_fast_math") ?as tBool ?? false)
    g_jit_strict_aliasing = prog._options |> find_arg("strict_aliasing") ?as tBool ?? true
    let policy_cap = int(prog.policies.max_fast_call_depth)
    let option_cap = prog._options |> find_arg("max_fast_call_depth") ?as tInt ?? policy_cap
    g_jit_max_fast_call_depth = uint(option_cap)
    g_jit_max_stack_size = uint(prog._options |> find_arg("jit_max_stack_size") ?as tInt
        ?? int(prog.policies.jit_max_stack_size))
    resolve_keep_alive(prog, announce)
    g_jit_wrappers = jit_wrappers_of(cli_opts.wrappers |> unwrap_or(""),
        jit_mode_wrappers(plan.emit_aot_object || plan.aot_host, plan.gen_exe), announce)
    resolve_static_option(plan, cli_opts, announce)
    resolve_cross_lib_options(plan, announce)
    resolve_sanitize_option(plan, cli_opts, prog, announce)

    // nolint:STYLE014
    // Standalone exes target a GENERIC CPU (write_exe use_host_cpu=false default), so
    // host cpuid features must not leak into their emission (host_features=false) —
    // EXCEPT a native exe carrying [llvm_code] kernels: a local-use artifact by
    // definition, it targets the current box in BOTH the flags and the machine (the ONE
    // truth, decided here — flags and machine must never diverge: host-F16C flags on a
    // generic machine lower fp16 through libcalls msvcrt never links, and generic flags
    // on a host machine decline every generated kernel to its reference body).
    // A baseline class (DAS_JIT_BASELINE) replaces the box on every rail - exe, DLL and AOT object
    // alike: the machine, the gates and the tune ladder all read the class, so the artifact runs
    // on every box of that class. It never crosses architectures; that is --jit-target's job.
    let baselineName = jit_baseline_class(cli_opts, g_env_jit.jit_baseline)
    plan.baseline = cpu_class_of(baselineName)
    if (!empty(baselineName)) {
        let berr = jit_baseline_error(baselineName,
            cpu_arch_of(empty(plan.target_triple) ? get_architecture_name() : plan.target_triple))
        if (!empty(berr)) {
            panic("LLVM JIT: {berr}")
        }
        if (announce) {
            let row = jit_cpu_class_row(plan.baseline)
            to_log(LOG_INFO, ("LLVM JIT: DAS_JIT_BASELINE={baselineName} - targeting the " +
                "{baselineName} class (cpu {row.cpu}, " +
                "features {cpu_features_text(row.features, ";")}) " +
                "instead of this box\n"))
        }
    }
    plan.exe_host_cpu = (plan.gen_exe && empty(plan.target_triple) &&
        plan.baseline == CpuClass.none && has_generated_kernel(prog, plan.jit_all_functions))
    if (announce && plan.exe_host_cpu) {
        to_log(LOG_INFO, "LLVM EXE: targeting the current box (CPU + features) - the build carries [llvm_code] kernels\n")
    }
    // AOT objects target the host CPU: the .o is statically linked into a binary that runs on this
    // box (same contract as the JIT), so bake host features — this force-appends +dotprod on aarch64,
    // without which the dasLLAMA Q8 SDOT kernels have no instruction to select and codegen aborts.
    plan.use_host_cpu = (plan.baseline == CpuClass.none &&
        (plan.emit_aot_object ? true : (!plan.gen_exe || plan.exe_host_cpu)))
    plan.log_jit_time = prog._options |> find_arg("log_compile_time") ?as tBool ?? prog.policies.log_compile_time

    let this_module = prog.getThisModule
    prog |> for_each_module() $(mod) {
        mod |> for_each_function("") $(fun) {
            let own = fun._module == this_module
            let in_object = !fun.flags.noAot && (!prog.policies.aot_macros || own)
            if (is_used(prog, fun) && (!plan.emit_aot_object || in_object)
                    && get_function_by_mangled_name_hash(hash(get_mangled_name(fun)), *ctx) != null
                    && jit_selects(fun, fun.moreFlags.requestJit, plan.aot_host, plan.jit_all_functions, ctx)) {
                if (!fun.moreFlags.requestNoJit) {
                    plan.candidates |> emplace(fun)
                } else {
                    plan.disabled |> emplace(fun)
                }
            }
        }
    }
    settle_strict_aliasing(plan.candidates)
    settle_panic_wrappers(prog, plan.candidates)
    settle_partition_local(prog, plan.candidates, plan.jit_split)
    // Content-address the DLL: distinct (AST + codegen version + opt flags) → distinct files, same
    // inputs → same filename → cache hit. Only in dll-mode with the default output path; a pinned
    // jit_output_path or an exe keeps the user's path.
    if (sources_key != 0ul) {
        plan.dll_hash_basename = jit_dll_basename(prog, plan.candidates, sources_key,
            plan.opt_level, plan.size_level, plan.emit_prologue, plan.debug_info,
            plan.target_triple, plan.baseline, plan.jit_split, plan.use_host_cpu, plan.sanitize)
        plan.output_path = "{plan.program_cache_dir}/{plan.dll_hash_basename}"
    }
    return <- plan
}
