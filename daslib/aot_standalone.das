options gen2

module aot_standalone private
require daslib/fio
require daslib/rtti
require strings
require math

require daslib/match
require daslib/strings_boost
require daslib/ast_boost
require daslib/templates_boost
require daslib/functional
require daslib/cmp

require daslib/aot_constants
require daslib/aot_cpp
require daslib/c_api_header

options strict_smart_pointers = false


def writeStandaloneContextMethods(var prog : ProgramPtr; var logs : StringBuilderWriter; prefix : string; declare_only : bool; cfg : StandaloneContextCfg) {
    let fnn = collectProgramUsedFunctions(prog, false, false);

    var coll = new BlockVariableCollector();

    for (fn in fnn) {
        if (!fn.flags.exports || fn._module != prog.getThisModule) continue;
        if (declare_only) {
            write(logs, "    ");
        }
        write(logs, "auto {prefix}{c_ident(standalone_function_name(fn))} ( ");
        var inscope vars : array<string>
        vars |> reserve(length(fn.arguments))
        for (variable in fn.arguments) {
            let type_str = describeArgumentCppType(variable._type, cfg.cross_platform)
            vars.push("{type_str} {variable._type.isRefType ? "& " : ""}{coll.getVarName(variable)}")
        }
        let vars_str = join(vars, ", ");
        write(logs, "{vars_str}{!fn.arguments.empty() ? " " : ""}) -> ")
        describeLocalCppType(unsafe(addr(logs)), fn.result, cfg.cross_platform, CpptSubstitureRef.no, CpptSkipConst.yes);
        if (declare_only) {
            write(logs, ";\n");
        } else {
            let args_str = (fn.arguments |> each()
                                        |> map(@(v : VariablePtr) { return coll.getVarName(v); })
                                        |> join(", "))
            let maybe_comma = !empty(args_str) ? ", " : "";
            let aot_name = aotFuncName(prog, fn)
            write(logs, " \{\n    return {aot_name}(this{maybe_comma}{args_str});\n\}\n\n");
        }
    }
}

def collectInitFunctionAotNames(program : ProgramPtr; var context : Context) : array<string> {
    //! In the simulated context's run order (late init last).
    var initMnhOrder : array<uint64>
    context |> for_each_init_function($(mnh : uint64) {
        initMnhOrder |> push(mnh)
    });
    var initMnhSet : table<uint64>
    for (mnh in initMnhOrder) {
        initMnhSet |> insert(mnh)
    }
    var mnhToAotName : table<uint64; string>
    program.get_ptr() |> for_each_module_no_order($(pm) {
        pm |> for_each_module_function($(pfun) {
            if (function_index(program, pfun) < 0 || !is_used(program, pfun) || !(initMnhSet |> key_exists(pfun.getMangledNameHash))) {
                return
            }
            if (pfun.flags.noAot) {
                macro_error(program, pfun.at, "standalone AOT cannot run [init] function: {pfun.name} is [no_aot]")
            } else {
                mnhToAotName[pfun.getMangledNameHash] = aotFuncName(program, pfun)
            }
        });
    });
    var initNames : array<string>
    for (mnh in initMnhOrder) {
        let name = mnhToAotName?[mnh] ?? ""
        if (!empty(name)) {
            initNames |> push(name)
        } elif (!program.flags.failToCompile) {
            macro_error(program, LineInfo(), "standalone AOT cannot run [init] function: mangled name hash {mnh} is not in the emitted program")
        }
    }
    return <- initNames
}

//! The globals the context carries, in the order the constructor initializes them; a used global
//! without an index is the compiler's error, collected like every other emit error.
def private usedGlobals(var program : ProgramPtr) : array<Variable?> {
    var globals : array<Variable?>
    if (program.totalVariables > 0) {
        program.get_ptr() |> for_each_module_no_order($(pm) {
            pm |> for_each_global($(pvar) {
                if (!is_used(program, pvar)) return
                if (variable_index(program, pvar) < 0) {
                    macro_error(program, pvar.at, "standalone AOT: global {pvar.name} is used but was never allocated an index")
                    return
                }
                globals.push(pvar);
            });
        });
    }
    return <- globals
}

//! `options gc`: the program collects its own heaps.
def private standaloneCollects(program : ProgramPtr) : bool =>
    program._options |> find_arg("gc") ?as tBool ?? false

//! [finalize] functions run from this list, plain then late, each
//! in index order; the nano context has no shutdown script, so a
//! program without finalizers names neither field
def private writeShutdownFunctions(usedFunctions : array<Function?>;
                                   var tw : StringBuilderWriter) {
    var ids <- [for (i, fn in count(), usedFunctions); i;
        where fn.flags.shutdown && !fn.moreFlags.lateShutdown]
    ids |> push_from([for (i, fn in count(), usedFunctions); i;
        where fn.flags.shutdown && fn.moreFlags.lateShutdown])
    return if (empty(ids))
    let n = length(ids)
    let list = join([for (i in ids); "{i}"], ", ")
    write(tw, "    static const int __shutdown_functions[] = \{{list}\};\n")
    write(tw, "    context.totalShutdownFunctions = {n};\n")
    write(tw, "    context.shutdownFunctions = (SimFunction **) "
        + "context.code->allocate(uint32_t({n} * sizeof(SimFunction *)));\n")
    write(tw, "    for ( int i=0; i!={n}; ++i ) "
        + "context.shutdownFunctions[i] = &context.functions[__shutdown_functions[i]];\n")
}

def private persistentHeap(program : ProgramPtr) : bool =>
    program._options |> find_arg("persistent_heap") ?as tBool ?? program.policies.persistent_heap

//! only a persistent heap can be collected, and its collect walks
//! the globals that can hold heap data
def private keepGlobalRtti(program : ProgramPtr; pvar : Variable?; fullRtti : bool) : bool =>
    fullRtti || (persistentHeap(program) && pvar._type.gcFlags != 0)

//! A `VarInfo` per global, made before the helper dumps its tables so every type they name is in
//! the dump: the collector walks each global through its info, the way the interpreter's
//! simulate step wires it.
def private makeGlobalVarInfos(program : ProgramPtr; var helper : AotDebugInfoHelper?;
                               globals : array<Variable?>; fullRtti : bool
                               ) : array<tuple<index : int; info : VarInfo?>> =>
    <- [for (pvar in globals);
        (index = variable_index(program, pvar),
         info = helper.helper |> make_variable_debug_info(pvar));
        where keepGlobalRtti(program, pvar, fullRtti)]

def private writeGlobalVarInfos(var helper : AotDebugInfoHelper?; infos : array<tuple<index : int; info : VarInfo?>>; var tw : StringBuilderWriter) {
    for (entry in infos) {
        let suffix = "_gvar_{entry.index}"
        helper->registerHandledAnnotation(unsafe(addr(tw)), entry.info)
        helper->writeDim(unsafe(addr(tw)), entry.info, suffix)
        helper->writeArgTypes(unsafe(addr(tw)), entry.info, suffix)
        helper->writeArgNames(unsafe(addr(tw)), entry.info, suffix)
        write(tw, "VarInfo __gvar_info_{entry.index} = \{ {helper->describeCppVarFuncInfo(entry.info.name, entry.info, suffix)} \};\n")
    }
}

//! the sealed lookup, written as the constant arrays the generated constructor adopts: a NameLookup::StaticTable
//! named `<prefix>_table` and the four arrays it points at
def private writeLookupTables(var tw : StringBuilderWriter; prefix : string; lookup : NameLookup?) {
    write(tw, "    static const NameLookup::Entry {prefix}_entries[] = \{\n")
    for (i in urange(name_lookup_mnh_slots(lookup))) {
        write(tw, "        \{0x{name_lookup_entry_mnh(lookup, i):x}ull, {name_lookup_entry_value(lookup, i):d}u, {name_lookup_entry_index(lookup, i):d}u, {name_lookup_entry_next(lookup, i)}, 0\},\n")
    }
    write(tw, "    \};\n")
    write(tw, "    static const NameLookup::NameSlot {prefix}_names[] = \{\n")
    for (i in urange(name_lookup_name_slots(lookup))) {
        write(tw, "        \{0x{name_lookup_name_hash(lookup, i):x}ull, {name_lookup_name_head(lookup, i)}, 0\},\n")
    }
    write(tw, "    \};\n")
    write(tw, "    static const uint32_t {prefix}_mnh_disp[] = \{")
    for (i in urange(name_lookup_mnh_buckets(lookup))) {
        write(tw, " {name_lookup_mnh_disp(lookup, i):d}u,")
    }
    write(tw, " \};\n")
    write(tw, "    static const uint32_t {prefix}_name_disp[] = \{")
    for (i in urange(name_lookup_name_buckets(lookup))) {
        write(tw, " {name_lookup_name_disp(lookup, i):d}u,")
    }
    write(tw, " \};\n")
    write(tw, "    static const NameLookup::StaticTable {prefix}_table = \{ {name_lookup_mnh_buckets(lookup):d}u, {name_lookup_mnh_slots(lookup):d}u, {name_lookup_name_buckets(lookup):d}u, {name_lookup_name_slots(lookup):d}u, {name_lookup_count(lookup):d}u, 0u, {prefix}_mnh_disp, {prefix}_name_disp, {prefix}_entries, {prefix}_names \};\n")
}

//! the standalone context's function lookup: its table is dense, one slot per emitted function in emission
//! order, so the index is the position in `usedFunctions`, never the compiler's function index
def private writeFunctionLookup(var tw : StringBuilderWriter; usedFunctions : array<Function?>) {
    var lookup = unsafe(name_lookup_create())
    var index = 0u
    for (pfun in usedFunctions) {
        name_lookup_insert(lookup, pfun.getMangledNameHash, string(pfun.name), index, index)
        index++
    }
    name_lookup_seal(lookup)
    writeLookupTables(tw, "fn_lookup", lookup)
    unsafe(name_lookup_destroy(lookup))
}

//! the standalone context's global lookup: the value is the offset InitGlobalVariable assigns at construction -
//! the 16-byte-rounded running size of the shared or the plain globals, in declaration order - and the
//! generated constructor verifies every global against it, so the two computations cannot drift apart silently
def private writeVariableLookup(program : ProgramPtr; var tw : StringBuilderWriter; globals : array<Variable?>) {
    var lookup = unsafe(name_lookup_create())
    var globalsSize = 0u
    var sharedSize = 0u
    for (pvar in globals) {
        let size = (uint(pvar._type.sizeOf) + 15u) & ~15u
        let offset = pvar.flags.global_shared ? sharedSize : globalsSize
        if (pvar.flags.global_shared) {
            sharedSize += size
        } else {
            globalsSize += size
        }
        name_lookup_insert(lookup, hash(pvar |> get_mangled_name()), string(pvar.name), uint(variable_index(program, pvar)), offset)
    }
    name_lookup_seal(lookup)
    writeLookupTables(tw, "var_lookup", lookup)
    unsafe(name_lookup_destroy(lookup))
}

def writeStandaloneCtor(cfg : StandaloneContextCfg; initFunctions : string; var tw : StringBuilderWriter, program : ProgramPtr; lookupVariableTable : array<Variable?>; var context : Context) {   // nolint:STYLE038 - flat emitter - one write per ctor section

    let min_init_stack = 16384
    let stack_arg = program._options |> find_arg("stack")
    let requested_stack = stack_arg ?as tInt ?? int(program.policies.stack)
    let stack_base = requested_stack > 0 && stack_arg is tInt ? requested_stack : max(requested_stack, min_init_stack)
    let stack_size = stack_base + int(program.globalInitStackSize)
    let usedFunctions <- collectProgramUsedFunctions(program, true, false)
    let usedFunctionCount = length(usedFunctions)
    let fullRtti = need_rtti(get_ptr(program))
    write(tw, "{cfg.class_name}::{cfg.class_name}() : Context({stack_size}/*stack*/) \{\n");
    write(tw, "    auto & context = *this;\n");
    write(tw, "    CodeOfPolicies policies;");
    write(tw, "    policies.debugger = {program.policies.debugger} /*policies.debugger*/;\n");
    write(tw, "    policies.persistent_heap = {persistentHeap(program)};\n");
    let heap_hint = uint(program._options |> find_arg("heap_size_hint") ?as tInt ?? int(program.policies.heap_size_hint))
    let string_heap_hint = uint(program._options |> find_arg("string_heap_size_hint") ?as tInt ?? int(program.policies.string_heap_size_hint))
    write(tw, "    policies.heap_size_hint = {heap_hint:d};\n");
    write(tw, "    policies.string_heap_size_hint = {string_heap_hint:d};\n");
    write(tw, "    policies.track_allocations = {program._options |> find_arg("track_allocations") ?as tBool ?? program.policies.track_allocations};\n");
    write(tw, "    context.setup({program.totalVariables}/*totalVariables*/, {program.globalStringHeapSize:d} /*globalStringHeapSize*/, policies, \{\});\n");
    // the nano context has no collector flag
    if (standaloneCollects(program)) {
        write(tw, "    context.gcEnabled = true;\n");
    }

    write(tw, "     // start totalVariables\n");
    if (!empty(lookupVariableTable)) {
        write(tw, "    struct GlobalRow \{ int idx; const char * name; const char * mangledName; ")
        write(tw, "uint32_t typeSize; bool shared; VarInfo * debugInfo; \};\n")
        write(tw, "    static const GlobalRow usedGlobals[] = \{\n")
        for (pvar in lookupVariableTable) {
            let vindex = variable_index(program, pvar)
            let info = keepGlobalRtti(program, pvar, fullRtti) ? "&__gvar_info_{vindex}" : "nullptr"
            let mangled = pvar |> get_mangled_name()
            write(tw, "        \{{vindex}, \"{pvar.name}\", \"{mangled}\", {pvar._type.sizeOf}, ")
            write(tw, "{pvar.flags.global_shared}, {info}\},\n")
        }
        write(tw, "    \};\n")
        write(tw, "    for (const auto & row : usedGlobals) \{\n")
        write(tw, "        InitGlobalVar(context, &context.globalVariables[row.idx], ")
        write(tw, "GlobalVarInfo(row.name, row.mangledName, row.typeSize, row.shared));\n")
        write(tw, "        if (row.debugInfo) ")
        write(tw, "context.globalVariables[row.idx].debugInfo = row.debugInfo;\n")
        write(tw, "    \}\n")
    }
    write(tw, "     // end totalVariables\n\n");
    write(tw, "    context.allocateGlobalsAndShared();\n");
    write(tw, "    if ( context.globals ) memset(context.globals, 0, context.getGlobalSize());\n");
    write(tw, "    context.totalVariables = {program.totalVariables}/*totalVariables*/;\n");
    write(tw, "    context.functions = (SimFunction *) context.code->allocate( {usedFunctionCount}/*totalFunctions*/*sizeof(SimFunction) );\n");
    write(tw, "    context.totalFunctions = {usedFunctionCount}/*totalFunctions*/;\n");
    write(tw, "    bool anyPInvoke = false;\n");

    write(tw, "    if ( anyPInvoke || {program.policies.threadlock_context || program.policies.debugger}");
    write(tw, "/*(policies.threadlock_context || policies.debugger)*/ ) \{\n");
    write(tw, "        context.contextMutex = new recursive_mutex;\n");
    write(tw, "    }\n");
    writeFunctionLookup(tw, usedFunctions)
    write(tw, "    context.functionLookup = make_shared<NameLookup>();\n");
    write(tw, "    context.functionLookup->adopt(fn_lookup_table);\n");

    if (!empty(initFunctions)) {
        write(tw, "     // start totalFunctions\n");
        write(tw, "    struct FunctionRow \{ int idx; const char * name; ")
        write(tw, "const char * mangledName; ")
        write(tw, "uint64_t mnh; uint64_t aotHash; uint32_t stackSize; ")
        write(tw, "bool unsafeOperation, fastCall, builtin, promoted, res_ref, pinvoke, wide; ")
        write(tw, "FuncInfo * debugInfo; \};\n")
        write(tw, "    static const FunctionRow usedFunctions[] = \{\n");
        write(tw, "{initFunctions}");
        write(tw, "    \};\n");
        write(tw, "    // end totalFunctions\n");
        write(tw, "    vector<pair<uint64_t, SimFunction*>> id_to_funcs;\n");
        write(tw, "    id_to_funcs.reserve({usedFunctionCount});\n");
        write(tw, "    for (const auto & row : usedFunctions) \{\n");
        write(tw, "        const int index = row.idx;\n");
        write(tw, "        FunctionInfo func_info(row.name, row.mangledName, row.mnh, ")
        write(tw, "row.aotHash, row.stackSize, row.unsafeOperation, row.fastCall, ")
        write(tw, "row.builtin, row.promoted, row.res_ref, row.pinvoke, row.wide);\n")
        write(tw, "        InitAotFunction(context, &context.functions[index], func_info);\n");
        write(tw, "        context.functions[index].debugInfo = row.debugInfo;\n");
        write(tw, "        DAS_VERIFYF(context.functionLookup->valueByMnh(func_info.mnh)==uint32_t(index), \"standalone function '%s' sits at index %d, its emitted lookup says %u\", func_info.name.c_str(), int(index), context.functionLookup->valueByMnh(func_info.mnh));\n");
        write(tw, "        id_to_funcs.emplace_back(func_info.aotHash, &context.functions[index]);\n");
        write(tw, "        anyPInvoke |= func_info.pinvoke;\n");
        write(tw, "    \}\n");
        writeShutdownFunctions(usedFunctions, tw)
    }

    writeVariableLookup(program, tw, lookupVariableTable)
    write(tw, "    context.variableLookup = make_shared<NameLookup>();\n");
    write(tw, "    context.variableLookup->adopt(var_lookup_table);\n");
    write(tw, "    for ( int i=0, is=context.totalVariables; i!=is; ++i ) \{\n");
    write(tw, "        auto & gvar = context.globalVariables[i];\n");
    write(tw, "        DAS_VERIFYF(context.variableLookup->valueByMnh(gvar.mangledNameHash)==gvar.offset, \"standalone global '%s' sits at offset %u, its emitted lookup says %u\", gvar.name, gvar.offset, context.variableLookup->valueByMnh(gvar.mangledNameHash));\n");
    write(tw, "    \}\n");
    write(tw, "    context.tabAdLookup = make_shared<das_hash_map<uint64_t,uint64_t>>();\n");
    program.get_ptr() |> for_each_module_no_order($(pm) {
        pm |> for_each_annotation_ordered($(k; v) {
            write(tw, "    (*context.tabAdLookup)[{k:#x}] = {v};\n");
        });
    });

    if (!empty(initFunctions)) {
        write(tw, "    FillFunction(context, getGlobalAotLibrary(), id_to_funcs);\n");
    }
    write(tw, "    __init_script(&context, true);\n");
    for (initFn in collectInitFunctionAotNames(program, context)) {
        write(tw, "    {initFn}(&context);\n");
    }
    write(tw, "\}\n");
}


def writeStandaloneContext(var program : ProgramPtr, initFunctions : string, var source : StringBuilderWriter; cfg : StandaloneContextCfg; globals : array<Variable?>; var context : Context) {
    writeStandaloneContextMethods(program, source, "{cfg.class_name}::", false, cfg);
    writeStandaloneCtor(cfg, initFunctions, source, program, globals, context);
}

class StandaloneContextGen : CppAot {
    //! AOT visitor specialized for standalone context code generation.

    def StandaloneContextGen(var program_ : ProgramPtr; var ss_ : StringBuilderWriter?, var coll : BlockVariableCollector?, cp : bool; foreign : array<Function?>) {
        ss <- ss_;
        collector <- coll;
        program := program_;
        cross_platform = cp;
        emittedForeignHashes <- {for (fn in foreign); fn.getMangledNameHash}
        prologue = program._options |> find_arg("aot_prologue") ?as tBool ?? false;
        solidContext = program.policies.solid_context || (program._options |> find_arg("solid_context") ?as tBool ?? false);
        fixedGlobalOffsets = solidContext;
        helper.cross_platform = cp;
        helper.emit_defaults = explicit_rtti(program_.get_ptr())
        brackets = new_bracket_levels()
        make_visitor(*brackets) $(brackets_adapter) {
            visit(program_, brackets_adapter)
            for (fn in foreign) {
                visit(fn, brackets_adapter)
            }
        }
    }

    used_functions : table<string>;
    emittedForeignHashes : table<uint64>;
    sharding : bool                 //! bodies leave the main unit, one piece per function
    pieceKind : string = "protos"   //! the writer holds `protos`, `main`, or `fn:<module>`
    pieces : array<tuple<kind : string; text : string>>

    def flushPiece(next : string) {
        let text = ss |> string_builder_str()
        ss |> string_builder_clear()
        if (!empty(text)) {
            pieces |> push((kind = pieceKind, text = text))
        }
        pieceKind = next
    }

    def override preVisitFunction(fn : FunctionPtr) {
        if (sharding) {
            flushPiece("fn:{fn._module.name}")
        }
        CppAot`preVisitFunction(self, fn)
    }

    def override emitsForeignBody(func : Function?) : bool =>
        emittedForeignHashes |> key_exists(func.getMangledNameHash)

    def override preVisitGlobalLet(prog : ProgramPtr) {
        CppAot`preVisitGlobalLet(self, prog);
        var globals : array<Variable?>;
        prog.get_ptr() |> for_each_module($(pm) {
            pm |> for_each_global($(pvar) {
                if (variable_index(prog, pvar) < 0 || !is_used(prog, pvar)
                        || pvar._module == prog.getThisModule) return ;
                globals.push(pvar);
            });
        });
        for (variable in globals) {
            preVisitGlobalLetVariable(variable, false);
            if (variable.init != null) {
                preVisitGlobalLetVariableInit(variable, variable.init);
                visit_expression(variable.init, adapter);
            }
            let varn <- visitGlobalLetVariable(variable, false);
        }
    }

    def override preVisitProgramBody(var prog : ProgramPtr, that : Module?) {
        declarations = ss |> string_builder_str();
        ss |> string_builder_clear();
        write(*ss, "\n");
        // every used function of every module, declared once (a shared generic instance has one name)
        let fnn = collectProgramUsedFunctions(prog, true, false);
        var inline_fns : array<string>
        inline_fns |> reserve(length(fnn))
        for (pfun in fnn) {
            let name = aotFuncName(prog, pfun)
            if (used_functions |> key_exists(name)) continue
            inline_fns.push(describeCppFunc(prog, pfun, collector, cross_platform, true,
                                            inlineFunctions));
            used_functions.insert(name);
        }
        let sep = ";\n";
        let maybe_sem = inline_fns |> empty() ? "" : sep;
        write(*ss, "{inline_fns |> join(sep)}{maybe_sem}\n")
        if (sharding) {
            flushPiece("main")
        }
    }
    tw : StringBuilderWriter ?
};


def writeModuleDeclarations(var source : StringBuilderWriter; registrations : array<StandaloneModuleEntry>) {
    if (empty(registrations)) return
    write(source, "#include \"daScript/simulate/standalone_modules.h\"\n");
    for (entry in registrations) {
        write(source, "DECLARE_MODULE({entry.mod.cppClassName});\n");
    }
}

def writeModuleRegistration(var source : StringBuilderWriter; registrations : array<StandaloneModuleEntry>) {
    //! This TU's linked C++ modules join the process-wide list before main; the first context's
    //! `StandaloneModuleScope` base (standalone_modules.h) registers the union once, and the last
    //! context's destruction shuts down, so several contexts in one binary share one lifetime.
    if (empty(registrations)) return
    write(source, "static const StandaloneModule das_standalone_modules[] = \{\n");
    for (entry in registrations) {
        write(source, "    \{ \"{entry.mod.name}\", &::register_{entry.mod.cppClassName}, {entry.rank} \},\n");
    }
    write(source, "\};\n");
    write(source, "static const bool das_standalone_modules_added = standaloneAddModules(das_standalone_modules, {length(registrations)});\n\n");
}

def writeRegistration(var source : StringBuilderWriter;
                      initFunctions : string;
                      var program : ProgramPtr;
                      cfg : StandaloneContextCfg;
                      registrations : array<StandaloneModuleEntry>;
                      globals : array<Variable?>;
                      var context : Context) {
    write(source, "using namespace {program.thisNamespace};\n");
    write(source, "namespace {cfg.context_name} \{\n");
    dumpRegisterAot(unsafe(addr(source)), program, context, true, cfg.cross_platform, false);
    writeModuleRegistration(source, registrations);
    writeStandaloneContext(program, initFunctions, source, cfg, globals, context);
    write(source, "\} // namespace {cfg.context_name}\n");
}

def GetFunctionInfo(program : ProgramPtr; pfun : Function?; index : int; info : string) {
    return build_string() $(tw) {
        let args = ["\"{pfun.name}\"",
                    "\"{pfun |> get_mangled_name()}\"",
                    "0x{pfun.getMangledNameHash:x}",
                    "0x{get_function_aot_hash(program, pfun):x}",
                    "{pfun.totalStackSize:d}",
                    "{pfun.flags.unsafeOperation}",
                    "{pfun.flags.fastCall}",
                    "{pfun._module.moduleFlags.builtIn}",
                    "{pfun._module.moduleFlags.promoted}",
                    "{pfun.result.isRefType && !pfun.result.flags.ref}",
                    "{pfun.moreFlags.pinvoke}",
                    "{pfun.hasWideSignature}"]
        write(tw, "        \{{index}, {args|>join(", ")}, {info}\},\n");
    }
}

def addFunctionInfo(program : ProgramPtr; fnn : array<Function?>;
                    var helper : AotDebugInfoHelper?; fullRtti : bool) {
    var lookupFunctionTable : array<tuple<Function?, FuncInfo?>>
    lookupFunctionTable |> reserve(length(fnn))
    for (pfun in fnn) {
        let info = fullRtti ? helper.helper |> make_function_debug_info(pfun) : null
        lookupFunctionTable.push((pfun, info));
    }

    //! the table is dense: a slot per function the context still reaches, in emission order,
    //! so a standalone context carries no row for what the interpreter would have removed
    return build_string() $(tw) {
        var index = 0
        for ((fun_info, info) in lookupFunctionTable) {
            let info_ref = info != null ? "&{funcInfoName(info)}" : "nullptr"
            write(tw, GetFunctionInfo(program, fun_info, index, info_ref));
            index++
        }
    }
}


//! the main unit keeps the emitter's order minus the bodies; a shard
//! shares the RTTI externs, its own copy of the call type-info
//! arrays, the AOT prefixes and the prototypes
def private shardSplit(var gen : StandaloneContextGen?) : tuple<main : string; common : string> {
    let rtti = gen.helper->str()
    let cut = find(rtti, "\n\n")
    let externs = cut >= 0 ? slice(rtti, 0, cut + 1) : ""
    let prefixes = join(gen.aot_prefixes, "")
    let protos = build_string() $(w) {
        for (p in gen.pieces) {
            write(w, p.text) if (p.kind == "protos")
        }
    }
    let main = build_string() $(w) {
        write(w, "\n{rtti}{join(gen.type_info, "\n")}\n{prefixes}{protos}")
        for (p in gen.pieces) {
            write(w, p.text) if (p.kind == "main")
        }
    }
    let common = build_string() $(w) {
        write(w, externs)
        for (t in gen.type_info) {
            write(w, "static {t}\n")
        }
        write(w, "{prefixes}{protos}")
    }
    return (main = main, common = common)
}

//! the body pieces in `shards` files of even size: a module's pieces
//! stay together unless the module alone outweighs a file, then its
//! runs pack largest first onto the lightest file
def private shardBodies(pieces : array<tuple<kind : string; text : string>>;
                        shards : int) : array<string> {
    var groupOf : table<string; int>
    var groups : array<array<int>>
    var total = 0l
    for (p, i in pieces, count()) {
        continue if (!(p.kind |> starts_with("fn:")))
        total += long_length(p.text)
        var gi = groupOf?[p.kind] ?? -1
        if (gi < 0) {
            gi = length(groups)
            groupOf |> insert(p.kind, gi)
            groups |> resize(gi + 1)
        }
        groups[gi] |> push(i)
    }
    let target = total / int64(shards) + 1l
    var items : array<array<int>>
    var sizes : array<int64>
    for (g in groups) {
        var inscope run : array<int>
        run |> reserve(length(g))
        var runSize = 0l
        for (i in g) {
            let s = long_length(pieces[i].text)
            if (runSize > 0l && runSize + s > target) {
                items |> emplace(run)
                sizes |> push(runSize)
                run |> reserve(length(g))
                runSize = 0l
            }
            run |> push(i)
            runSize += s
        }
        if (runSize > 0l) {
            items |> emplace(run)
            sizes |> push(runSize)
        }
    }
    var order <- [for (i in range(length(items))); i]
    sort(order) <| cmp_by(-sizes[_])
    var bins : array<array<int>>
    bins |> resize(shards)
    var loads : array<int64>
    loads |> resize(shards)
    for (it in order) {
        var best = 0
        for (b in range(shards)) {
            if (loads[b] < loads[best]) {
                best = b
            }
        }
        bins[best] |> push_from(items[it])
        loads[best] += sizes[it]
    }
    return <- [for (bin in bins); build_string() $(w) {
        var inscope sorted := bin
        sort(sorted)
        for (i in sorted) {
            write(w, pieces[i].text)
        }
    }]
}

def genStandaloneSrc(var program : ProgramPtr;
                     var source : StringBuilderWriter; cfg : StandaloneContextCfg;
                     var coll : BlockVariableCollector?; globals : array<Variable?>) {
    var initFunctions : string;
    var type_defs = "";
    var undefined_macros : array<string>
    var shard_shared = ""
    var shard_bodies : array<string>
    let ctx_generated = build_string() $(tw) {
        type_defs = build_string() $(tmp_writer) {
            var cpp_aot = new CppAot(program := program, collector = coll, ss = unsafe(addr(tmp_writer)), cross_platform = cfg.cross_platform);
            make_visitor(*cpp_aot) $(aot_adapter) {
                cpp_aot.adapter := aot_adapter
                dumpDependencies(program, cpp_aot, true);
            }
            undefined_macros |> push_from(cpp_aot.undefined_macros)
            unsafe {
                delete cpp_aot
            }
        }
        build_string() $(tmp_writer) {
            var foreign <- foreignUsedFunctions(program, false)
            var gen = new StandaloneContextGen(program, unsafe(addr(tmp_writer)), coll, cfg.cross_platform, foreign);
            gen.sharding = cfg.shards > 0
            gen.inlineFunctions = !gen.sharding
            make_visitor(*gen) $(adapter) {
                gen.adapter := adapter
                program |> visit_module(adapter, program.getThisModule, true);
                // a generic instance several modules instantiated is one C++ function: emit the first copy only
                var emitted : table<string>
                for (pfun in collectProgramUsedFunctions(program, false, false)) {
                    emitted |> insert(aotFuncName(program, pfun))
                }
                for (fn in foreign) {
                    let name = aotFuncName(program, fn)
                    if (emitted |> key_exists(name)) continue
                    emitted |> insert(name)
                    visit(fn, adapter)
                }
            }

            let used = collectProgramUsedFunctions(program, true, false)
            let fullRtti = need_rtti(get_ptr(program))
            initFunctions = addFunctionInfo(program, used, gen.helper, fullRtti);
            let globalInfos <- makeGlobalVarInfos(program, gen.helper, globals, fullRtti)
            type_defs += gen.declarations;
            gen.declarations = "";
            if (gen.sharding) {
                gen->flushPiece("main")
                let split = shardSplit(gen)
                write(tw, split.main)
                shard_shared = split.common
                shard_bodies |> push_from(shardBodies(gen.pieces, cfg.shards))
            } else {
                write(tw, gen.str());
            }
            writeGlobalVarInfos(gen.helper, globalInfos, tw)
            unsafe {
                delete gen.collector
                delete_bracket_levels(gen.brackets)
                delete gen
            }
        }
    }
    write(source, "namespace {program.thisNamespace} \{\n");
    write(source, "{ctx_generated}");
    write(source, "\} // namespace {program.thisNamespace}\n");
    return <- (init_functions = initFunctions, type_defs = type_defs,
        undefined_macros <- undefined_macros,
        shard_shared = shard_shared, shard_bodies <- shard_bodies)
}

def private moduleIsNoAot(var pmod : Module?) : bool {
    var marked = 0
    var plain = 0
    pmod |> for_each_module_function() $(other) {
        if (other.flags.builtIn) {
            return
        }
        if (other.flags.noAot) {
            marked++
        } else {
            plain++
        }
    }
    return marked > 0 && plain == 0
}

def private whyNoAot(var pfun : Function?) : string {
    if ((pfun |> find_annotation("no_aot")) != null) {
        return "it is annotated [no_aot]"
    }
    if (moduleIsNoAot(pfun._module)) {
        return "module {pfun._module.name} is marked no-AOT as a whole, which a module-level `options no_aot` does"
    }
    return "the compiler marked it no-AOT - it uses a construct the C++ emitter declines"
}

def private declaredNoAot(program : ProgramPtr) : string {
    var why = ""
    program.get_ptr() |> for_each_module_no_order($(var pm) {
        pm |> for_each_module_function() $(var pfun) {
            if (!pfun.flags.noAot || !is_used(program, pfun)) {
                return
            }
            if ((pfun |> find_annotation("no_aot")) == null && moduleIsNoAot(pm)) {
                why = "it reaches {pm.name}, a module marked no-AOT as a whole"
            }
        }
    });
    return why
}

def private writeStandaloneSkipStub(program : ProgramPtr; cfg : StandaloneContextCfg; why : string) : bool {
    let cur_mod = program.getThisModule.name.empty() ? cfg.file_stem : string(program.getThisModule.name)
    to_log(LOG_WARNING, "standalone AOT skips {cur_mod}.das: {why}\n")
    var ok = true
    for (ext in ["h", "cpp"]) {
        fopen("{cfg.cpp_output_dir}/{cfg.file_stem}.das.{ext}", "wb") $(fw) {
            ok &&= fw != null
            fwrite(fw, "// {cur_mod}.das has no standalone form: {why}\n") if (fw != null)
        }
    }
    return ok
}

def private checkAllUsedFunctionsCanAot(program : ProgramPtr) {
    program.get_ptr() |> for_each_module_no_order($(pm) {
        pm |> for_each_module_function($(pfun) {
            if (function_index(program, pfun) < 0 || !is_used(program, pfun) || pfun.flags.builtIn) {
                return
            }
            if (pfun.flags.noAot) {
                macro_error(program, pfun.at, "standalone AOT cannot emit function {pfun.name}: {whyNoAot(pfun)}, " +
                    "and a standalone context is C++ with no interpreted bodies to fall back to")
            }
        });
    });
}

def private prepareProgramForEmission(var program : ProgramPtr) : BlockVariableCollector? {
    var noAotMarker = new NoAotMarker();
    var unmarked <- foreignUsedFunctions(program, true)
    make_visitor(*noAotMarker) $(adapter_no_aot) {
        visit(program, adapter_no_aot)
        for (fn in unmarked) {
            visit(fn, adapter_no_aot)
        }
    }
    report_unproven_collect_carriers(program, true)
    checkAllUsedFunctionsCanAot(program)
    var foreign <- foreignUsedFunctions(program, false)

    unsafe {
        delete noAotMarker
    }

    var coll = new BlockVariableCollector();
    make_visitor(*coll) $(adapter_coll) {
        visit(program, adapter_coll)
        for (fn in foreign) {
            visit(fn, adapter_coll)
        }
        // foreign globals initialize in __init_script too: their temporaries collect under the null key
        let thisModule = program.getThisModule
        program.get_ptr() |> for_each_module_no_order($(pm) {
            if (pm == thisModule) return
            pm |> for_each_global($(pvar) {
                if (variable_index(program, pvar) < 0 || !is_used(program, pvar) || pvar.init == null) return
                visit_expression(pvar.init, adapter_coll)
            })
        })
    }
    return coll
}

def private writeCApiBodies(var writer : StringBuilderWriter; var exports : array<CExport>; names : CNames; cfg : StandaloneContextCfg) {
    let ns = "das::{cfg.context_name}"
    let api = "{names.prefix |> to_upper()}_API"
    write(writer, "\n// C API - the entry points a C host links\n")
    write(writer, "extern \"C\" \{\n")
    write(writer, "{api} {names.prefix}_ctx * {names.prefix}_create(void) \{\n")
    write(writer, "    return ({names.prefix}_ctx *) new {ns}::{cfg.class_name}();\n\}\n")
    write(writer, "{api} void {names.prefix}_destroy({names.prefix}_ctx * ctx) \{\n")
    write(writer, "    delete ({ns}::{cfg.class_name} *) ctx;\n\}\n")
    write(writer, "{api} const char * {names.prefix}_last_error({names.prefix}_ctx * ctx) \{\n")
    write(writer, "    return ctx ? (({ns}::{cfg.class_name} *) ctx)->getException() : nullptr;\n\}\n")
    write(writer, "{api} void {names.prefix}_shutdown_runtime(void) \{\n\}\n")
    for (e in exports) {
        var fn = e.fn
        write(writer, "{c_declaration(e, names)} \{\n")
        var inscope args : array<string>
        args |> reserve(length(e.params) + 1)
        for (p, variable in e.params, fn.arguments) {
            let cpp = describeCppType(variable._type, DescribeConfig(skip_ref = true, cross_platform = cfg.cross_platform))
            if (p.by_pointer) {
                args |> push("*({cpp} *) {p.name}")
            } elif (variable._type.isString) {
                args |> push("(char *) {p.name}")
            } elif (variable._type.enumType != null || variable._type.isPointer) {
                args |> push("({cpp}) {p.name}")
            } else {
                args |> push(p.name)
            }
        }
        let arg_list = args |> join(", ")
        let method = c_ident(standalone_function_name(fn))
        let call = "(({ns}::{cfg.class_name} *) ctx)->{method}({arg_list})"
        if (e.result.via_out) {
            let cpp_res = describeCppType(fn.result, DescribeConfig(skip_ref = true, cross_platform = cfg.cross_platform))
            write(writer, "    *({cpp_res} *) out = {call};\n")
        } elif (fn.result.isVoid) {
            write(writer, "    {call};\n")
        } elif (fn.result.enumType != null || fn.result.isPointer) {
            write(writer, "    return ({e.result.c_type}) {call};\n")
        } else {
            write(writer, "    return {call};\n")
        }
        write(writer, "\}\n")
    }
    write(writer, "\} // extern \"C\"\n")
}


def private writeDasBindings(var exports : array<CExport>; names : CNames;
                             cfg : StandaloneContextCfg; cur_mod : string) : bool {
    if (cfg.das_bindings_path |> empty()) {
        return true
    }
    let lib = cfg.das_bindings_library
    let b = DasBindings(library = lib)
    let by = "daslang utils/aot/main.das -- -ctx {cur_mod}.das {cfg.cpp_output_dir}"
    return emit_das_bindings(exports, names, b, by, cfg.das_bindings_path)
}

//! a macro restore is left out: the bodies after the copy
//! still use those names
def private left_out_of_inlined_copy(line : string; source_includes : table<string>) : bool =>
    (line == "#pragma once" || (line |> starts_with("#pragma pop_macro("))
        || ((line |> starts_with("#include")) && (source_includes |> key_exists(line))))

def private inlined_header(header, already : string) : string {
    var seen : table<string>
    for (line in already |> split("\n")) {
        if (line |> starts_with("#include")) {
            seen |> insert(line)
        }
    }
    return build_string() $(w) {
        for (line in header |> split("\n")) {
            continue if (left_out_of_inlined_copy(line, seen))
            write(w, "{line}\n")
        }
    }
}


def private writeStandaloneSource(mod_name, cur_mod : string; modules : array<string>;
                                  registrations : array<StandaloneModuleEntry>;
                                  header_content, bodies : string) : string {
    return build_string() $(source) {
        if (!empty(mod_name)) {
            write(source, "// Module {mod_name}\n")
        }
        write(source, "#include \"daScript/simulate/standalone_ctx_utils.h\"\n")
        write(source, "{join(modules, "")}")
        writeModuleDeclarations(source, registrations)
        write(source, "\n// {cur_mod}.das.h, inlined - the host compiles its own copy of this text\n")
        write(source, inlined_header(header_content, join(modules, "")))
        write(source, "\n")
        write(source, AOT_HEADERS)
        write(source, bodies)
        write(source, AOT_FOOTER)
    }
}


def public runStandaloneVisitor(var program : ProgramPtr, modules : array<string>; registrations : array<StandaloneModuleEntry>; var pctx : smart_ptr<Context>; cfg : StandaloneContextCfg) : bool {
    //! Runs the standalone AOT visitor on the program to generate C++ source and header files.
    //! `registrations` are the C++ modules the generated constructor registers, in order.
    //! Returns false (writing nothing) when emission collected errors.
    assume context = *pctx;

    let no_aot = declaredNoAot(program)
    if (!no_aot.empty()) {
        return writeStandaloneSkipStub(program, cfg, no_aot)
    }

    var coll = prepareProgramForEmission(program)
    let globals <- usedGlobals(program)

    let mod = program.getThisModule;
    let mod_name = mod.moduleFlags.promoted ? "" : string(mod.name);
    set_aot_main_module_name(cfg.context_name)
    let names = CNames(prefix = c_ident_part(cfg.file_stem), this_module = program.getThisModule)
    var selected <- collect_c_exports(program.get_ptr(), names, true)
    for (r in selected.errors) {
        to_log(LOG_ERROR, "{r.message}\n")
    }
    var type_defs = ""
    var undefined_macros : array<string>
    var shard_shared = ""
    var shard_bodies : array<string>
    let bodies = build_string() $(source) {
        write(source, "namespace das \{\n");
            var gen <- genStandaloneSrc(program, source, cfg, coll, globals);
            type_defs = gen.type_defs
            undefined_macros |> push_from(gen.undefined_macros)
            shard_shared = gen.shard_shared
            shard_bodies |> push_from(gen.shard_bodies)
            writeRegistration(source, gen.init_functions, program, cfg, registrations, globals, context);
        writeCApiBodies(source, selected.exports, names, cfg);
        write(source, "\} // namespace das\n");
    }
    let cur_mod = mod.name.empty() ? cfg.file_stem : string(mod.name);
    let cpp_includes = build_string() $(inc) {
        if (!empty(mod_name)) {
            write(inc, "// Module {mod_name}\n")
        }
        write(inc, "{AOT_INCLUDES}")
        write(inc, "{join(modules, "")}")
        if (!empty(registrations)) {
            write(inc, "#include \"daScript/simulate/standalone_modules.h\"\n")
        }
    }
    let class_decl = build_string() $(decl) {
        writeStandaloneContextMethods(program, decl, "", true, cfg)
    }
    let cpp_api = CppApi(class_name = cfg.class_name, namespace_name = cfg.context_name,
        includes = cpp_includes, type_defs = type_defs,
        undefined_macros <- undefined_macros, class_decl = class_decl,
        registers_modules = cfg.registers_modules)
    let header_content = build_standalone_header(selected.exports, names, cpp_api,
        "daslang utils/aot/main.das -- -ctx {cur_mod}.das {cfg.cpp_output_dir}",
        "compile the generated .cpp and link it with the daslang runtime")
    let source_content = writeStandaloneSource(mod_name, cur_mod, modules, registrations, header_content, bodies)
    set_aot_main_module_name("")

    if (log_aot_emit_errors(program) || !(selected.errors |> empty())
            || !writeDasBindings(selected.exports, names, cfg, cur_mod)) {
        return false
    }

    let outputFile = "{cfg.cpp_output_dir}/{cfg.file_stem}.das";
    writeOutputFile("{outputFile}.h", header_content)
    writeOutputFile("{outputFile}.cpp", source_content)
    let ns = "{program.thisNamespace}"
    writeShardSources(outputFile, ns, shard_shared, shard_bodies) $(body) {
        return writeStandaloneSource(mod_name, cur_mod, modules, registrations, header_content,
                                     body)
    }
    return true
}

//! `<outputFile>.<k>.cpp` for each shard: the source prelude around
//! the shared declarations and the shard's bodies, inside the
//! program's namespace
def private writeShardSources(outputFile, ns, shared_decls : string; shard_bodies : array<string>;
                              prelude : block<(body : string) : string>) {
    for (body, k in shard_bodies, count()) {
        let wrapped = ("namespace das \{\nnamespace {ns} \{\n{shared_decls}{body}"
            + "\} // namespace {ns}\n\} // namespace das\n")
        let content = invoke(prelude, wrapped)
        writeOutputFile("{outputFile}.{k}.cpp", content)
    }
}

def private writeOutputFile(path, content : string) {
    fopen(path, "wb") $(fw) {
        if (fw != null) {
            fwrite(fw, content)
        } else {
            print("Couldn't create output file {path}")
        }
    }
}

[export]
def public standalone_aot(input : string; output_dir : string; cross_platform : bool, paranoid_validation : bool; cop : CodeOfPolicies) {
    //! Compiles a daslang file and generates standalone AOT C++ code in the given output directory.
    return standalone_aot(input, output_dir, cross_platform, paranoid_validation, cop) $(var _program : ProgramPtr) {}
}

[export]
def public standalone_aot(input, output_dir, bindings_path, bindings_library : string;
                          cross_platform : bool, paranoid_validation : bool; cop : CodeOfPolicies;
                          shards : int = 0) {
    //! `shards` > 0 writes the function bodies to that many more files
    return standalone_aot(input, output_dir, bindings_path, bindings_library,
                          cross_platform, paranoid_validation, cop,
                          shards) $(var _program : ProgramPtr) {}
}

[export, unused_argument(paranoid_validation)]
def public standalone_aot(input : string; output_dir : string; cross_platform : bool, paranoid_validation : bool; cop : CodeOfPolicies; before_emit : block<(var program : ProgramPtr) : void>) =>
    standalone_aot(input, output_dir, "", "", cross_platform, paranoid_validation, cop, 0,
                   before_emit)


[export, unused_argument(paranoid_validation)]
def public standalone_aot(input, output_dir, bindings_path, bindings_library : string;
                          cross_platform : bool, paranoid_validation : bool; cop : CodeOfPolicies;
                          shards : int; before_emit : block<(var program : ProgramPtr) : void>) {
    //! Compiles a daslang file and generates standalone AOT C++ code in the given output directory.
    //! `before_emit` receives the compiled program, so a driver can read annotations
    //! without compiling the program a second time.
    let file_name = input |> split_by_chars("/\\") |> back()
    let ctx_stem = (file_name |> split("."))[0]
    var cfg = StandaloneContextCfg(context_name = cpp_context_ident(ctx_stem),
                                   file_stem = ctx_stem,
                                   class_name = "Standalone",
                                   cpp_output_dir = output_dir,
                                   cross_platform = cross_platform,
                                   das_bindings_path = bindings_path,
                                   das_bindings_library = bindings_library,
                                   shards = shards)
    var ok = false
    using() $(var mg : ModuleGroup) {
        var inscope access <- make_file_access("")
        compile_and_simulate(input, access, unsafe(addr(mg)), cop) $(var program : ProgramPtr; var pctx : smart_ptr<Context>) {
            let (modules_str, noAotModule) = getRequiredModulesFor(program, true)
            if (program._options |> find_arg("no_aot") ?as tBool ?? false) {
                panic("Standalone context called on non aot module {input}")
            } elif (noAotModule) {
                panic("Standalone context called on non aot module {input}")
            } else {
                before_emit |> invoke(program)
                let registrations <- standaloneModuleRegistration(program)
                cfg.registers_modules = !empty(registrations)
                ok = runStandaloneVisitor(program, modules_str, registrations, pctx, cfg)
            }
        }
    }
    return ok
}
