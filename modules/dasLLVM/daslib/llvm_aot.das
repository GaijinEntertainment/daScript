options gen2
options relaxed_pointer_const   // fixed_array<LLVMTypeRef> with const PrimitiveTypes fields needs it

module llvm_aot shared private

require llvm/daslib/llvm_boost
require llvm/daslib/llvm_jit
require llvm/daslib/llvm_jit_common
require llvm/daslib/llvm_exe
require llvm/daslib/llvm_dll_utils
require llvm/daslib/ir_dsl
require daslib/ast_boost
require daslib/rtti
require daslib/safe_addr
require strings
require daslib/fio

//! LLVM-AOT registration pass. After the JIT visitor has generated + optimized the module (as for a
//! normal exe), this adds the offline-AOT-object registration layer so a statically-linked .o binds
//! through Program::linkCppAot: a self-registering das_aot_register ctor plus the builtin/Func-value
//! glob re-resolution ctor (built by llvm_exe's extern resolver). All the AOT-object-only "register
//! it into the host" logic lives here; run_jit calls build_llvm_aot_ctors once, in emit_aot_object mode.

typedef AotCtorDtor = tuple<LLVMOpaqueValue?, LLVMOpaqueValue?>

def private embed_module_record(ctor_builder : LLVMOpaqueBuilder?; types : PrimitiveTypes?;
                                file_name, record_stream : string) : bool {
    var found = false
    module_cache_record(record_stream, file_name) $(data) {
        found = true
        let size = uint64(long_length(data))
        let record_type = LLVMArrayType2(types.t_int8, size)
        var record = LLVMAddGlobal(g_mod, record_type, "das_aot_module_record")
        let bytes = unsafe(reinterpret<string>(addr(data[0])))
        LLVMSetInitializer(record, LLVMConstStringInContext2(g_ctx, bytes, size, 1))
        LLVMSetGlobalConstant(record, 1)
        LLVMSetLinkage(record, LLVMLinkage.LLVMPrivateLinkage)
        LLVMSetAlignment(record, 1u)
        let regType = LLVMFunctionType(types.t_void,
            fixed_array<LLVMTypeRef>(types.LLVMVoidPtrType(), types.LLVMVoidPtrType(),
                                     types.t_int64))
        let regFn = declare_extern_fn("das_aot_register_module_record", regType)
        ir_at(ctor_builder, null, null) {
            call(regFn, [text(file_name), ir(record), ir(types.ConstI64(size))])
        }
    }
    return found
}

def private emitter_inputs : table<string> {
    var inputs : table<string>
    var after = false
    for (arg in get_command_line_arguments()) {
        if (arg == "--") {
            after = true
        } elif (after && arg |> ends_with(".das")) {
            inputs |> insert(get_full_file_name(arg))
        }
    }
    return <- inputs
}

def private emit_module_record_registration(ctor_builder : LLVMOpaqueBuilder?;
                                            types : PrimitiveTypes?;
                                            prog : Program?; record_stream : string) {
    let self = prog.getThisModule
    let file_name = get_full_file_name(string(self.fileName))
    if (!embed_module_record(ctor_builder, types, file_name, record_stream)) {
        let missing = "no module-cache record for '{file_name}' in '{record_stream}'"
        to_log(LOG_WARNING, "llvm aot: {missing}; the object carries none\n")
        return
    }
    let inputs <- emitter_inputs()
    var seen : table<Module?>
    var work : array<Module?>
    module_for_each_dependency(self) $(dep, _publ) {
        work |> push(dep)
    }
    while (!empty(work)) {
        var m = work |> back()
        work |> pop()
        if (m == null || m == self || seen |> key_exists(m)) continue
        seen |> insert(m)
        let dep_file = string(m.fileName)
        if (empty(dep_file)) continue
        let dep_full = get_full_file_name(dep_file)
        if (!inputs |> key_exists(dep_full)) {
            embed_module_record(ctor_builder, types, dep_full, record_stream)
        }
        module_for_each_dependency(m) $(dep, _publ) {
            work |> push(dep)
        }
    }
}

// The das_aot_register ctor: each emitted function self-registers at
// load; a declined one registers its reason, so the link names it
// instead of calling the artifact stale.
def private emit_aot_register_ctor_dtor(types : PrimitiveTypes?; funcs : array<FunctionPtr>;
                                        declined : array<tuple<FunctionPtr; string>>;
                                        uids : UidNodes?; prog : Program?;
                                        glob_ctor : LLVMOpaqueValue?;
                                        record_stream : string) : AotCtorDtor {
    let regType = LLVMFunctionType(types.t_void,
        fixed_array<LLVMTypeRef>(types.t_int64, types.LLVMVoidPtrType()))
    var regFn = declare_extern_fn("das_aot_register", regType)  // linker binds it to daScript core
    var byNameFn : LLVMOpaqueValue?
    if (!empty(record_stream)) {
        byNameFn = declare_extern_fn("das_aot_register_by_name", regType)
    }
    var astConstantsFn : LLVMOpaqueValue?
    let functionType = LLVMFunctionType(types.t_void, null, 0u, 0)
    // Private: each object defines it, so public linkage would clash when many link together.
    let reg_ctor = LLVMAddFunctionWithType(g_mod, "das_aot_register_constructor", functionType)
    let reg_dtor = LLVMAddFunctionWithType(g_mod, "das_aot_register_destructor", functionType)
    set_private_linkage(reg_ctor)
    set_private_linkage(reg_dtor)
    var ctor_builder = LLVMCreateBuilderInContext(g_ctx)
    var dtor_builder = LLVMCreateBuilderInContext(g_ctx)
    LLVMPositionBuilderAtEnd(ctor_builder, LLVMAppendBasicBlockInContext(g_ctx, reg_ctor, "entry"))
    LLVMPositionBuilderAtEnd(dtor_builder, LLVMAppendBasicBlockInContext(g_ctx, reg_dtor, "entry"))
    for (fun in funcs) {
        var publ = LLVMGetNamedFunction(g_mod, uids->get_dll_fn_name(fun).publ())
        if (publ == null) {
            continue
        }
        let aot_hash = get_function_aot_hash(prog, fun)
        var publ_ptr = LLVMBuildPointerCast(ctor_builder, publ, types.LLVMVoidPtrType(), "")
        var reg_args = array<LLVMValueRef>(types.ConstI64(aot_hash), publ_ptr)
        LLVMBuildCall2(ctor_builder, regType, regFn, reg_args, "")
        if (byNameFn != null) {
            let by_name_key = types.ConstI64(hash(get_mangled_name(fun)))
            var by_name_args = array<LLVMValueRef>(by_name_key, publ_ptr)
            LLVMBuildCall2(ctor_builder, regType, byNameFn, by_name_args, "")
        }
        if (function_has_ast_constants(fun)) {
            if (astConstantsFn == null) {
                astConstantsFn = declare_extern_fn("das_aot_register_ast_constants", regType)
            }
            let constants_key = types.ConstI64(hash(get_mangled_name(fun)))
            var ast_constants_args = array<LLVMValueRef>(constants_key, publ_ptr)
            LLVMBuildCall2(ctor_builder, regType, astConstantsFn, ast_constants_args, "")
        }
    }
    if (!empty(declined)) {
        var declined_reg_fn = declare_extern_fn("das_aot_register_declined", regType)
        for (d in declined) {
            let reason = get_string_constant_ptr(ctor_builder, d._1)
            var reason_ptr = LLVMBuildPointerCast(ctor_builder, reason, types.LLVMVoidPtrType(), "")
            let aot_hash = get_function_aot_hash(prog, d._0)
            var declined_args = array<LLVMValueRef>(types.ConstI64(aot_hash), reason_ptr)
            LLVMBuildCall2(ctor_builder, regType, declined_reg_fn, declined_args, "")
        }
    }
    if (!empty(record_stream)) {
        emit_module_record_registration(ctor_builder, types, prog, record_stream)
    }
    // Record the glob re-resolution callback; the runtime runs it lazily at the first AotLibrary drain (not static-init).
    if (glob_ctor != null) {
        let giType = LLVMFunctionType(types.t_void, fixed_array<LLVMTypeRef>(types.LLVMVoidPtrType()))
        var giFn = declare_extern_fn("das_aot_register_globinit", giType)
        var gi_ptr = LLVMBuildPointerCast(ctor_builder, glob_ctor, types.LLVMVoidPtrType(), "")
        var gi_args = array<LLVMValueRef>(gi_ptr)
        LLVMBuildCall2(ctor_builder, giType, giFn, gi_args, "")
    }
    LLVMBuildRetVoid(ctor_builder)
    LLVMBuildRetVoid(dtor_builder)
    LLVMDisposeBuilder(ctor_builder)
    LLVMDisposeBuilder(dtor_builder)
    return (reg_ctor, reg_dtor)
}


// Build a load ctor that re-resolves this AOT object's builtin-accessor globals to the HOST's real
// helpers (offline objects leave them null+internal since codegen-process addresses are meaningless
// there) and points ExprAddr globals at their publ symbols. No module/function registration.
def public emit_aot_object_globinit(target : JitTarget; ctx : LLVMContextRef;
                                    mod : LLVMOpaqueModule?;
                                    var types : PrimitiveTypes?; var funcs : array<FunctionPtr>;
                                    var uids : UidNodes?; prog : Program?) : LLVMOpaqueValue? {
    // void das_aot_object_globinit_constructor(Context* ctx): ctx is used to
    // resolve Func-value globs to the host's SimFunction* (das_aot_get_func_by_mnh).
    let fnType = LLVMFunctionType(types.t_void, fixed_array<LLVMTypeRef>(types.LLVMVoidPtrType()))
    let ctor = LLVMAddFunctionWithType(g_mod, "das_aot_object_globinit_constructor", fnType)
    LLVMSetLinkage(ctor, LLVMLinkage.LLVMPrivateLinkage)
    var b = LLVMCreateBuilderInContext(ctx)
    LLVMPositionBuilderAtEnd(b, LLVMAppendBasicBlockInContext(ctx, ctor, "entry"))
    // Aliases the caller's uids; do NOT delete it (deletion cascades into that shared uid, which the
    // caller still uses). It's a gc_node, reclaimed by the surrounding ast_gc_guard / process teardown.
    var extern_resolver = new CollectExternVisitor(null, ctx, b, mod, types, uids, false,
                                                   LlvmJitMode.LLVM_AOT, target)
    extern_resolver.prog = prog     // the selection a constructor is checked against is the program's
    extern_resolver.aot_ctx_arg = LLVMGetParam(ctor, 0u)
    make_visitor(*extern_resolver) $(adapter_resolve) {
        ast_gc_guard() {
            for (fn in funcs) {
                visit(fn, adapter_resolve)
            }
        }
    }
    LLVMBuildRetVoid(b)
    LLVMDisposeBuilder(b)
    return ctor
}


//! Build both offline-AOT-object ctors (the extern-resolver globinit + the das_aot_register ctor) and
//! return the (ctor, dtor) pair to append to llvm.global_ctors/dtors. Called by run_jit in emit_aot_object mode.
def public build_llvm_aot_ctors(target : JitTarget; ctx : LLVMContextRef; mod : LLVMOpaqueModule?;
                                var types : PrimitiveTypes?; var funcs : array<FunctionPtr>;
                                declined : array<tuple<FunctionPtr; string>>;
                                var uids : UidNodes?; prog : Program?;
                                record_stream : string = "") : AotCtorDtor {
    let glob_ctor = emit_aot_object_globinit(target, ctx, mod, types, funcs, uids, prog)
    return emit_aot_register_ctor_dtor(types, funcs, declined, uids, prog, glob_ctor, record_stream)
}

//! jam links an AOT object in only through the aot_<obj>_pull symbol its pull list names.
def public emit_aot_pull_anchor(mod : LLVMOpaqueModule?; var types : PrimitiveTypes?; obj_name : string) {
    var anchor = LLVMAddGlobal(mod, types.t_int64, "aot_{obj_name}_pull")
    LLVMSetInitializer(anchor, LLVMConstInt(types.t_int64, 0ul, 0))
}

//! Moves every llvm.global_ctors entry into .init_array, the section lld and mold run (legacy .ctors they do not).
def public move_global_ctors_to_init_array(mod : LLVMOpaqueModule?; var types : PrimitiveTypes?; obj_name : string) {
    var ctors = LLVMGetNamedGlobal(mod, "llvm.global_ctors")
    if (ctors == null) return
    var list = LLVMGetInitializer(ctors)
    for (i in range(LLVMGetNumOperands(list))) {
        var entry = LLVMAddGlobal(mod, types.LLVMVoidPtrType(), "das_aot_init_{obj_name}_{i}")
        LLVMSetInitializer(entry, LLVMGetOperand(LLVMGetOperand(list, uint(i)), 1u))
        LLVMSetSection(entry, ".init_array")
    }
    LLVMDeleteGlobal(ctors)
}

//! Names the DllName.glob() address globals nothing fills at load, for the caller to panic on.
def public collect_unresolved_address_globals(mod : LLVMOpaqueModule?) : array<string> {
    var bad : array<string>
    var glob = LLVMGetFirstGlobal(mod)
    while (glob != null) {
        let init = LLVMGetInitializer(glob)
        if (init != null && LLVMIsNull(init) != 0) {
            var name_len = 0ul
            let name = LLVMGetValueName2(glob, safe_addr(name_len))
            if (name |> ends_with(" glob")) {
                var loaded = false
                var escaped = false
                var use = LLVMGetFirstUse(glob)
                while (use != null) {
                    let user = LLVMGetUser(use)
                    if (LLVMIsALoadInst(user) != null) {
                        loaded = true
                    } else {
                        escaped = true   // stored into, or the address itself is passed on
                    }
                    use = LLVMGetNextUse(use)
                }
                if (loaded && !escaped) {
                    bad |> push(clone_string(name))
                }
            }
        }
        glob = LLVMGetNextGlobal(glob)
    }
    return <- bad
}
