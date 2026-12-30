options gen2
options no_global_variables = false
options indenting = 4

module jit_x64_externs shared public

//! What each address the native code reads stands for

require daslib/ast
require daslib/rtti
require jit

//! the kinds of address a slot of the data area holds
enum ExternKind {
    none        //! no address: a record of the data area that is not a slot
    runtime     //! a helper of the runtime, by name
    builtin     //! a builtin function: its module, name and mangled name
    handled     //! a handled type's helper: the operation, the type, an index type
    table_op    //! a table's find, fetch or erase, by key type
    function_record //! a function's record in the context, by mangled name hash
    late        //! a late extern's slot, null until its first call fills it
    process     //! an address of this process only: never saved
}

//! what a table's runtime call is asked to do with a key
enum TableCall {
    fetch   //! the slot of the key, made when the table does not hold it
    find    //! the slot of the key, or -1
    erase   //! drop the key; the answer is whether it was there
}

struct ExternId {
    kind : ExternKind
    name : string
    module_name : string
    type_name : string
    mangled_name : string
    strict : bool   //! a builtin's body for `options strict_math`
    table_call : TableCall
    arg : int
    mnh : uint64
}

def private runtime_helpers() : table<string; void?> {
    return <- {
        "jit_ad_by_sid" => get_jit_ad_by_sid(),
        "jit_alloc_heap" => get_jit_alloc_heap(),
        "jit_alloc_persistent" => get_jit_alloc_persistent(),
        "jit_array_lock" => get_jit_array_lock(),
        "jit_array_resize" => get_jit_array_resize(),
        "jit_array_unlock" => get_jit_array_unlock(),
        "jit_bind_late_extern" => get_jit_bind_late_extern(),
        "jit_call_or_fastcall" => get_jit_call_or_fastcall(),
        "jit_call_or_fastcall_at" => get_jit_call_or_fastcall_at(),
        "jit_call_wide" => get_jit_call_wide(),
        "jit_call_wide_at" => get_jit_call_wide_at(),
        "jit_call_with_cmres" => get_jit_call_with_cmres(),
        "jit_call_with_cmres_at" => get_jit_call_with_cmres_at(),
        "jit_debug" => get_jit_debug(),
        "jit_exception" => get_jit_exception(),
        "jit_float_to_half" => get_jit_float_to_half(),
        "jit_free_heap" => get_jit_free_heap(),
        "jit_free_persistent" => get_jit_free_persistent(),
        "jit_free_simnode_interop" => get_jit_free_simnode_interop(),
        "jit_half_op" => get_jit_half_op(),
        "jit_half_to_float" => get_jit_half_to_float(),
        "jit_invoke_block" => get_jit_invoke_block(),
        "jit_invoke_block_at" => get_jit_invoke_block_at(),
        "jit_invoke_block_with_cmres" => get_jit_invoke_block_with_cmres(),
        "jit_iterator_close" => get_jit_iterator_close(),
        "jit_iterator_first" => get_jit_iterator_first(),
        "jit_iterator_next" => get_jit_iterator_next(),
        "jit_keep_alive" => get_jit_keep_alive(),
        "jit_make_block" => get_jit_make_block(),
        "jit_simnode_interop" => get_jit_simnode_interop(),
        "jit_single_step" => get_jit_single_step(),
        "jit_str_cat" => get_jit_str_cat(),
        "jit_str_cmp" => get_jit_str_cmp(),
        "jit_string_builder" => get_jit_string_builder(),
        "jit_string_builder_temp" => get_jit_string_builder_temp(),
        "jit_try_recover" => get_jit_try_recover()
    }
}

//! filled on the first ask: an initializer would run in every context
//! the module is in
var private g_runtime_helpers : table<string; void?>

def runtime_extern(name : string) : ExternId => ExternId(kind = ExternKind.runtime, name = name)

def builtin_extern(func : Function const?; strict : bool = false) : ExternId {
    //! with `strict`, names the strict body where `func` has one
    var fn = unsafe(reinterpret<Function?>(func))
    let has_strict_body = strict && get_strict_builtin_function_address(fn) != null
    return ExternId(kind = ExternKind.builtin, name = string(func.name),
                    module_name = string(func._module.name),
                    mangled_name = get_mangled_name(fn), strict = has_strict_body)
}

//! `op` is new, at, each, clone or delete; `index_type` the base type
//! of an `at`'s index
def handled_extern(op : string; annotation : Annotation const?; index_type : int = 0) : ExternId =>
    ExternId(kind = ExternKind.handled, name = op, module_name = string(annotation._module.name),
             type_name = string(annotation.name), arg = index_type)

def table_extern(call : TableCall; key_type : int) : ExternId =>
    ExternId(kind = ExternKind.table_op, table_call = call, arg = key_type)

def function_extern(mnh : uint64) : ExternId =>
    ExternId(kind = ExternKind.function_record, mnh = mnh)

def late_extern(func : Function const?) : ExternId =>
    ExternId(kind = ExternKind.late, name = string(func.name))

//! null when nothing in this process answers `id`; a function record
//! needs `ctx`
[arch(at = "../ARCHITECTURE.md#extern-identity")]
def extern_address(var ctx : Context?; id : ExternId) : void? {
    if (id.kind == ExternKind.runtime) {
        if (empty(g_runtime_helpers)) {
            delete g_runtime_helpers
            g_runtime_helpers <- runtime_helpers()
        }
        return g_runtime_helpers?[id.name] ?? null
    } elif (id.kind == ExternKind.builtin) {
        let mod = get_module(id.module_name)
        return null if (mod == null)
        var found : void?
        mod |> for_each_function(id.name) $(fn) {
            if (found == null && get_mangled_name(fn) == id.mangled_name) {
                found = (id.strict ? get_strict_builtin_function_address(fn)
                    : get_builtin_function_address(fn))
            }
        }
        return found
    } elif (id.kind == ExternKind.handled) {
        let mod = get_module(id.module_name)
        return null if (mod == null)
        let ann = module_find_type_annotation(mod, id.type_name)
        return null if (ann == null)
        return handled_helper(id.name, ann, id.arg)
    } elif (id.kind == ExternKind.table_op) {
        return get_jit_table_find(id.arg) if (id.table_call == TableCall.find)
        return get_jit_table_at(id.arg) if (id.table_call == TableCall.fetch)
        return get_jit_table_erase(id.arg)
    } elif (id.kind == ExternKind.process) {
        return unsafe(reinterpret<void?>(id.mnh))
    } elif (id.kind == ExternKind.function_record) {
        return null if (ctx == null)
        return unsafe(reinterpret<void?>(get_function_by_mangled_name_hash(id.mnh, *ctx)))
    }
    return null
}

def private handled_helper(op : string; ann : TypeAnnotation const?; index_type : int) : void? {
    let a = unsafe(reinterpret<TypeAnnotation?>(ann))
    return get_jit_new(a) if (op == "new")
    return get_jit_at(a, index_type) if (op == "at")
    return get_jit_each(a) if (op == "each")
    return get_jit_clone(a) if (op == "clone")
    return op == "delete" ? get_jit_delete(a) : null
}

def extern_name(id : ExternId) : string {
    return id.name if (id.kind == ExternKind.runtime || id.kind == ExternKind.late)
    return "{id.module_name}::{id.name}" if (id.kind == ExternKind.builtin)
    return "{id.name} of {id.module_name}::{id.type_name}" if (id.kind == ExternKind.handled)
    return "jit_table_{id.table_call}" if (id.kind == ExternKind.table_op)
    return "function 0x{id.mnh:x}" if (id.kind == ExternKind.function_record)
    return "address 0x{id.mnh:x}" if (id.kind == ExternKind.process)
    return "unknown"
}
