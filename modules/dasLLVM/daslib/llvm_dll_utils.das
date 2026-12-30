options gen2
module llvm_dll_utils shared private

require jit

require daslib/rtti
require daslib/strings_boost
require daslib/match
require daslib/ast
require daslib/templates_boost

// Wrapped name for dll.
struct public DllName {
    name : string

    def DllName(s : string) {
        name = s |> replace_multiple([(text = "@", replacement = "`At`"), (text = "=", replacement = "`Eq`"), (text = "<", replacement = "`Lt`"), (text = ">", replacement = "`Gt`"), (text = ",", replacement = "`C`")])
    }

    def const impl() => "{name} implementation"

    def const publ() => "{name}"

    def const glob() => "{name} glob"

    def const id() => "{name} hash"
}

let public JIT_FN_TABLE = "das_jit_fn_table"

// We need unique ids for dll names. Visitor generates this ids.
class UidGen : AstVisitor {
    uid : uint64
    id_map : table<void?, uint64>?
    @do_not_delete thisFunc : Function?

    def private add(ptr : void?) {
        *id_map |> insert(ptr, uid)
        uid++
    }

    def override canVisitWithAliasSubexpression(_expr : ExprAssume?) : bool => false

    [unused_argument(expr)] def override preVisitFunction(expr : FunctionPtr) {
        uid = 0 |> uint64()
    }

    def override preVisitExprAddr(expr : ExprAddr?) {
        add(expr)
    }

    def override preVisitExprNew(expr : ExprNew?) {
        add(expr)
        add(expr.typeexpr)
    }

    def override preVisitExprAscend(expr : ExprAscend?) {
        add(expr)
        add(expr.subexpr._type)
    }

    def override preVisitExprDelete(expr : ExprDelete?) {
        add(expr)
        add(expr.subexpr._type.firstType)
    }

    def override preVisitExprClone(expr : ExprClone?) {
        add(expr.left._type)
    }

    def override preVisitExprAt(expr : ExprAt?) {
        if (expr.subexpr._type.isHandle) {
            add(expr.subexpr._type)
        }
    }

    def override preVisitExprForSource(var expr : ExprFor?, var source : ExpressionPtr, last : bool) {
        if (source._type.isHandle) {
            add(source._type)
        }
    }

    def override preVisitExprTypeInfo(expr : ExprTypeInfo?) {
        add(expr)
    }

    def override preVisitExprBlock(expr : ExprBlock?) {
        add(expr)
    }

    def override preVisitExprMakeStruct(expr : ExprMakeStruct?) {
        add(expr)
    }

    def override preVisitExprCall(expr : ExprCall?) {
        add(expr)
    }

    def override preVisitExprOp2(var expr : ExprOp2?) {
        add(expr)
    }

    def override preVisitExprOp1(var expr : ExprOp1?) {
        add(expr)
    }

    def override preVisitExprStringBuilder(expr : ExprStringBuilder?) {
        add(expr)
    }

    def override preVisitExprMakeBlock(expr : ExprMakeBlock?) {
        add(expr)
    }

}

class public UidNodes {
    id_map : table<void?, uint64>
    namesp : string
    @do_not_delete thisFunc : Function?
    hints_only : bool   //! get_base and get_dll_fn_name_ptr return the raw hint alone - the cache key's view, which assigns no ids
    //! set for a second walk of one initializer, so that
    //! walk's blocks get names of their own
    block_name_salt : string
    block_light : table<Function?>
    strict_math : bool  //! the code being named is of a module with `options strict_math`

    def UidNodes(prog : Program?; var tab : table<void?, uint64>) {
        namesp = prog.thisNamespace |> string()
        id_map <- tab
    }

    def const get_namesp_prefix() => namesp

    def private get_base(ptr : void?; hint : string) {
        return DllName(name = hint) if (hints_only)
        if (!(id_map |> key_exists(ptr))) {
            let who = thisFunc != null ? "{describe(thisFunc.at)}: {thisFunc.name}" : "a global initializer"
            panic("LLVM: {who} is outside the JIT function set - it fell back to the interpreter, " +
                "so its `{hint}` has no id and cannot be emitted")
        }
        let id = unsafe(id_map[ptr])
        // nolint:STYLE014 — the sentinel contract below is load-bearing
        // Nodes inside global-variable initializers have no Function context (thisFunc == null):
        // the exe path codegens them as a synthetic init_globals fn. Both the define pass
        // (generate_globals_initialization_fn) and the store pass (collect_external_functions)
        // reach them with thisFunc == null, so a leading-backtick sentinel (never a mangled
        // name) keeps the addr-global name in agreement. get_mangled_name(null) would otherwise
        // throw ("expecting function"), which the macro adapter reports as error[31206].
        var fnPart = "`globals"
        if (thisFunc != null) {
            fnPart = get_mangled_name(thisFunc)
        }
        return DllName("{get_namesp_prefix()}`{fnPart}_{id}_{hint}")
    }

    def get_addr(expr : ExprAddr?) : DllName => get_base(expr, "addr_{get_mangled_name(expr.func)}")

    def get_new(expr : TypeDeclPtr) : DllName =>
        get_base(expr, "new`handle`{get_mangled_name(expr)}")

    def get_ascend_new(expr : ExprAscend?) =>
        get_base(expr, "ascend_new`handle`{get_mangled_name(expr.subexpr._type)}")

    def get_delete_type(t : TypeDeclPtr) : DllName =>
        get_base(t, "delete`handle`{get_mangled_name(t)}")

    def get_clone_type(t : TypeDeclPtr) : DllName =>
        get_base(t, "clone`handle`{get_mangled_name(t)}")

    def get_each_type(t : TypeDeclPtr) : DllName => get_base(t, "each`handle`{get_mangled_name(t)}")

    def get_at_type(t : TypeDeclPtr; ixT : TypeDeclPtr) : DllName =>
        get_base(t, "at`handle`{get_mangled_name(t)}`{get_mangled_name(ixT)}")

    def get_tinfo(expr : ExprTypeInfo?) => get_base(expr, "tinfo_{expr.typeexpr.get_mnh}")

    def get_ctor(expr : ExprMakeStruct?) => get_base(expr, "ctor_{get_mangled_name(expr.constructor)}")

    def get_call(expr : ExprCallFunc?) : DllName =>
        get_base(expr, "call_{get_mangled_name(expr.func)}")

    def public get_block_name(blk : ExprBlock?) : DllName =>
        get_base(blk, "block_{block_name_salt}{get_mangled_name(blk)}")

    def reset(var func : Function?) {
        thisFunc = func
        strict_math = func != null && func._module.moduleFlags.strictMath
    }

    def const calls_strict_body(fn : Function?) : bool {
        //! the code being named calls the builtin `fn` at its strict
        //! body
        return (strict_math && fn.flags.builtIn
            && get_strict_builtin_function_address(fn) != null)
    }

    def const builtin_address(fn : Function?) : void? {
        //! the C address a call of the builtin `fn` goes to from the
        //! code being named
        return get_strict_builtin_function_address(fn) if (calls_strict_body(fn))
        return get_builtin_function_address(fn)
    }

    def const builtin_link_name(fn : Function?) : string {
        //! the symbol of `builtin_address`, empty when the bind knows
        //! none
        return get_strict_builtin_function_link_name(fn) if (calls_strict_body(fn))
        return get_builtin_function_link_name(fn)
    }

    def const get_dll_fn_name_ptr(fn : Function?) : DllName {
        let strict = calls_strict_body(fn) ? "`strict" : ""
        return DllName(name = "{fn |> get_mangled_name()}{strict}") if (hints_only)
        return DllName("{get_namesp_prefix()}`{fn |> get_mangled_name()}{strict}")
    }

    def const get_dll_fn_name(fn : FunctionPtr) : DllName =>
        DllName("{get_namesp_prefix()}`{fn |> get_mangled_name()}")

}

def public create_uid_nodes(prog : Program?; funcs : array<FunctionPtr>; gen_exe : bool = false) {
    var res = new table<void?, uint64>()
    var uids = new UidGen(id_map = res)
    make_visitor(*uids) $(adapter) {
        for (fun in funcs) {
            visit(fun, adapter)
        }
        // nolint:STYLE014 — the exact-mirror requirement below is load-bearing
        // Exe codegens global-var initializers as a synthetic init_globals fn, so a UID-bearing
        // node in a global init (e.g. an @@fn -> ExprAddr, common for kernel dispatch globals in
        // builtin modules) needs an id too, or get_base panics. JIT skips this: the interpreter
        // runs global inits, never codegen. This must mirror generate_globals_initialization_fn's
        // enumeration EXACTLY — every module including builtin ones (do NOT skip builtIn the way
        // collect_external_functions does; those globals are still init-codegenned in the exe).
        if (gen_exe) {
            prog |> for_each_module() $(m) {
                m |> for_each_global() $(var glob) {
                    if (glob.init != null && is_used(prog, glob)) {
                        visit_expression(glob.init, adapter)
                    }
                }
            }
        }
    }
    unsafe {
        delete uids
    }
    return new UidNodes(prog, *res)
}


//! `wrapper` is null for a function the DLL holds only inlined
struct JitFnEntry {
    key : uint64
    hash : uint64
    wrapper : void?
}

// All dll operations pass through this class
class public DLLHandle {
    handle : void?
    created_fileinfos : table<FileInfo?; FileInfo?>
    fn_entries : table<uint64; JitFnEntry?>

    def DLLHandle(handle_ : void?) {
        handle = handle_
        let first = handle != null ? handle |> get_function_address(JIT_FN_TABLE) : null
        var e = unsafe(reinterpret<JitFnEntry?>(first))
        while (e != null && e.key != 0ul) {
            fn_entries[e.key] = e
            e = unsafe(e + 1)
        }
    }

    def reset() {
        if (handle != null) {
            handle |> close_dynamic_library()
            handle = null
        }
        fn_entries |> clear()
    }

    def private find_fn(fn : DllName) : JitFnEntry? {
        assert(handle != null, "dynamic_lib_handle is null")
        return fn_entries?[hash(fn.publ())] ?? null
    }

    def get_function_address(fn : DllName) : void? {
        let e = find_fn(fn)
        return e != null ? e.wrapper : null
    }

    def get_function_impl(fn : DllName) {
        assert(handle != null, "dynamic_lib_handle is null")
        return handle |> get_function_address(fn.impl());
    }

    def get_function_hash(fn : DllName) : uint64? {
        var e = find_fn(fn)
        return e != null ? unsafe(addr(e.hash)) : null
    }

    def set_glob_address(fn : DllName, ptr : void?) {
        assert(handle != null, "dynamic_lib_handle is null")
        var fn_addr = unsafe(reinterpret<void ??>(handle |> get_function_address(fn.glob())))
        // assert(fn_addr != null)
        if (fn_addr == null) return false
        *fn_addr = ptr;
        return true
    }


    def create_fileinfo(fi : FileInfo?) {
        if (!created_fileinfos |> key_exists(fi)) {
            let fi_ptr = unsafe(reinterpret<void?>(fi))
            let sym = handle |> get_function_address("fileinfo_at_{fi_ptr}")
            let sym_name = handle |> get_function_address("fileinfo_at_{fi_ptr}_name")
            let name = unsafe(reinterpret<string>(sym_name))

            var src_fi = unsafe(reinterpret<FileInfo?>(sym))
            recreate_fileinfo_name(src_fi, name)
            return src_fi
        } else {
            return unsafe(created_fileinfos[fi])
        }
    }

}

enum public JitArtifact {
    object
    jit_dll
    exe
    shared_lib
    static_lib
}


//! an exe is written to `path` as given; others append their suffix
def public artifact_path(path : string; kind : JitArtifact) : string {
    let plat = get_platform_name()
    return match (kind) {
        JitArtifact.exe => path
        JitArtifact.object => "{path}.o"
        JitArtifact.jit_dll => "{path}.dll"
        JitArtifact.static_lib => plat == "windows" ? "{path}.lib" : "{path}.a"
        JitArtifact.shared_lib => (plat == "windows" ? "{path}.dll"
            : (plat == "darwin" ? "{path}.dylib" : "{path}.so"))
    }
}


def public get_dll_by_path(path : string) : DLLHandle? =>
    new DLLHandle(load_dynamic_library(artifact_path(path, JitArtifact.jit_dll)))
