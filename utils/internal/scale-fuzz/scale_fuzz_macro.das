options gen2
options indenting = 4

module scale_fuzz_macro private

require daslib/ast
require daslib/ast_boost
require daslib/fio
require strings
require daslib/strings_boost
require scale_fuzz_decls
require scale_fuzz_depth

var private g_scaled : table<string; bool>

class private BlockCollector : AstVisitor {
    blocks : array<ExprBlock?>
    loop_bodies : table<ExprBlock?>
    def override preVisitExprWhile(var expr : ExprWhile?) : void {
        if (expr.body is ExprBlock) {
            loop_bodies |> insert(expr.body as ExprBlock)
        }
    }
    def override preVisitExprBlock(var blk : ExprBlock?) : void {
        blocks |> push(blk) if (!key_exists(loop_bodies, blk))
    }
}

def private name_parts(name : string) : array<string> {
    if (find(name, "`") < 0) {
        return <- [name]
    }
    return <- [for (p in split(name, "`")); p; where p != "_"]
}

class private LaneRenamer : AstVisitor {
    names : table<string; string>
    suffix : string
    shift : int
    shadowed : table<string; int>
    def renamed(name : string) : string {
        if (shadowed |> get_value(name) > 0) {
            return ""
        }
        return names |> get_value(name)
    }
    def override preVisitExprBlockArgument(blk : ExprBlock?; arg : VariablePtr;
                                           lastArg : bool) : void {
        let name = string(arg.name)
        if (names |> key_exists(name)) {
            shadowed[name]++
        }
    }
    def override visitExprBlock(var blk : ExprBlock?) : ExpressionPtr {
        for (arg in blk.arguments) {
            let name = string(arg.name)
            if (shadowed |> key_exists(name)) {
                shadowed[name]--
            }
        }
        return <- blk
    }
    def override preVisitExpression(var expr : ExpressionPtr) : void {
        expr.at.column += uint(shift)
        expr.at.last_column += uint(shift)
    }
    def override preVisitExprLet(var expr : ExprLet?) : void {
        for (v in expr.variables) {
            for (part in name_parts(string(v.name))) {
                if (!(names |> key_exists(part))) {
                    names[part] = "{part}{suffix}"
                }
            }
            var inscope parts <- [for (p in split(string(v.name), "`"));
                empty(renamed(p)) ? p : renamed(p)]
            let full = join(parts, "`")
            if (full != v.name) {
                names[string(v.name)] = full
            }
            v.name := full
            v.at.column += uint(shift)
            v.at.last_column += uint(shift)
        }
    }
    def rename_captures(var entries : dasvector`CaptureEntry) : void {
        for (entry in entries) {
            let to = renamed(string(entry.name))
            if (!empty(to)) {
                entry.name := to
            }
        }
    }
    def override preVisitExprMakeBlock(var expr : ExprMakeBlock?) : void {
        rename_captures(expr._capture)
    }
    def override preVisitExprMakeGenerator(var expr : ExprMakeGenerator?) : void {
        rename_captures(expr._capture)
    }
    def override visitExprVar(var expr : ExprVar?) : ExpressionPtr {
        let to = renamed(string(expr.name))
        if (!empty(to)) {
            expr.name := to
            expr.variable = null
        }
        return <- expr
    }
}

def private copyable(var stmt : ExpressionPtr; in_inline : bool) : bool {
    return (!(stmt is ExprReturn || stmt is ExprBreak || stmt is ExprContinue
        || stmt is ExprLabel || stmt is ExprGoto || stmt is ExprAssume)
        && !has_uncopyable(stmt, in_inline))
}

def private scale_block(var blk : ExprBlock?; copies : int; in_inline : bool) : int {
    var lanes : array<table<string; string>>
    lanes |> resize(copies)
    var res : array<ExpressionPtr>
    res |> reserve(length(blk.list) * (copies + 1))
    var added = 0
    for (stmt in blk.list) {
        if (stmt != null && stmt is ExprLet) {
            let elet = stmt as ExprLet
            for (k in range(copies)) {
                for (v in elet.variables) {
                    for (part in name_parts(string(v.name))) {
                        lanes[k][part] = "{part}_scale{k + 1}"
                    }
                }
            }
        }
        if (stmt != null && copyable(stmt, in_inline)) {
            for (k in range(copies)) {
                var c <- clone_expression(stmt)
                var renamer = new LaneRenamer(suffix = "_scale{k + 1}", shift = (k + 1) * 1000)
                for (from, to in keys(lanes[k]), values(lanes[k])) {
                    renamer.names[from] = to
                }
                make_visitor(*renamer) $(adapter) {
                    c = visit(c, adapter)
                }
                unsafe {
                    delete renamer
                }
                res |> emplace(c)
                added++
            }
        }
        res |> emplace(stmt)
    }
    blk.list |> clear()
    for (e in res) {
        blk.list |> emplace(e)
    }
    return added
}

def private is_ctor_or_finalizer(func : FunctionPtr) : bool {
    let parts <- split(string(func.name), "`")
    return length(parts) == 2 && (parts[0] == parts[1] || parts[1] == "finalize")
}

def private in_lines(func : FunctionPtr; lines : string) : bool {
    return true if (empty(lines))
    let parts <- split(lines, "-")
    let line = int(func.at.line)
    return length(parts) == 2 && line >= to_int(parts[0]) && line <= to_int(parts[1])
}

def private scale_function(var func : FunctionPtr; copies : int; only, lines : string) : int {
    if (func.body == null || func.flags.builtIn || (!empty(only) && func.name != only)
            || !in_lines(func, lines) || is_ctor_or_finalizer(func) || !user_shaped(func)) {
        return 0
    }
    var collector = new BlockCollector()
    make_visitor(*collector) $(adapter) {
        visit(func, adapter)
    }
    var added = 0
    for (blk in collector.blocks) {
        added += scale_block(blk, copies, func.moreFlags.mustInline)
    }
    unsafe {
        delete collector
    }
    if (added > 0) {
        func.not_inferred()
    }
    return added
}

def private dump_scaled(func : FunctionPtr; n : int) {
    if (n > 0 && !empty(get_env_variable("DAS_SCALE_FUZZ_DUMP"))) {
        to_log(LOG_WARNING, "SCALE-FUZZ scaled {func.name}:\n{describe(func)}\n")
    }
}

def private wants(kinds, kind : string) : bool {
    return kind == "stmts" if (empty(kinds))
    return kinds == "all" || has_value(split(kinds, ","), kind)
}

def private grow_in(var func : FunctionPtr; copies : int; only, lines : string) : int {
    if (func.body == null || func.flags.builtIn || (!empty(only) && func.name != only)
            || !in_lines(func, lines) || !user_shaped(func)) {
        return 0
    }
    return grow_expressions(func, copies)
}

def private nest_in(var func : FunctionPtr; copies : int; only, lines : string) : int {
    if (func.body == null || func.flags.builtIn || (!empty(only) && func.name != only)
            || !in_lines(func, lines) || !user_shaped(func)) {
        return 0
    }
    return nest_expressions(func, copies)
}

def private is_target(mod : Module?) : bool {
    let file = get_env_variable("DAS_SCALE_FUZZ_FILE")
    if (empty(file)) {
        return empty(mod.name)
    }
    let fname = string(mod.fileName)
    return !empty(fname) && (ends_with(fname, file) || ends_with(file, fname))
}

[dirty_infer_macro]
class ScaleFuzzMacro : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        if (mod == null || mod.moduleFlags.builtIn) {
            return false
        }
        let factor = to_int(get_env_variable("DAS_SCALE_FUZZ"))
        if (factor <= 1 || !is_target(mod)) {
            return false
        }
        let key = "{mod.name}@{mod.fileName}"
        if (g_scaled |> key_exists(key)) {
            return false
        }
        g_scaled[key] = true
        let only = get_env_variable("DAS_SCALE_FUZZ_FUNC")
        let lines = get_env_variable("DAS_SCALE_FUZZ_LINES")
        let kinds = get_env_variable("DAS_SCALE_FUZZ_KINDS")
        let copies = factor - 1
        var target = compiling_module()
        var added = 0
        let n_chain_structures = wants(kinds, "chain") ? chain_structures(target, copies) : 0
        let n_chain_functions = wants(kinds, "chain") ? chain_functions(target, copies) : 0
        let n_copy_functions = wants(kinds, "funcs") ? copy_functions(target, copies) : 0
        let n_copy_structures = wants(kinds, "structs") ? copy_structures(target, copies) : 0
        let n_copy_globals = wants(kinds, "globals") ? copy_globals(target, copies) : 0
        let n_copy_fields = wants(kinds, "fields") ? copy_fields(target, copies) : 0
        let decls = (copy_functions = n_copy_functions, copy_structures = n_copy_structures,
            copy_globals = n_copy_globals, copy_fields = n_copy_fields,
            chain_structures = n_chain_structures, chain_functions = n_chain_functions)
        added += (decls.copy_functions + decls.copy_structures + decls.copy_globals
            + decls.copy_fields + decls.chain_structures + decls.chain_functions)
        var funcs = 0
        let stmts = wants(kinds, "stmts")
        let exprs = wants(kinds, "exprs")
        let depth = wants(kinds, "depth")
        for_each_function(mod, "") $(var func) {
            return if (func.fromGeneric != null && func.fromGeneric._module != mod
                || is_copy(string(func.name)))
            let scaled = stmts ? scale_function(func, copies, only, lines) : 0
            let nested = depth ? nest_in(func, copies, only, lines) : 0
            let n = scaled + nested + (exprs ? grow_in(func, copies, only, lines) : 0)
            dump_scaled(func, n)
            if (n > 0) {
                funcs++
                added += n
            }
        }
        for_each_generic(mod) $(var func) {
            return if (is_copy(string(func.name)))
            let scaled = stmts ? scale_function(func, copies, only, lines) : 0
            let nested = depth ? nest_in(func, copies, only, lines) : 0
            let n = scaled + nested + (exprs ? grow_in(func, copies, only, lines) : 0)
            dump_scaled(func, n)
            if (n > 0) {
                funcs++
                added += n
            }
        }
        let kinds_copied = build_string() $(var w) {
            w |> write("{decls.copy_functions} functions, {decls.copy_structures} structures, ")
            w |> write("{decls.copy_globals} globals, {decls.copy_fields} fields, ")
            w |> write("{decls.chain_structures} chained structures, ")
            w |> write("{decls.chain_functions} chained functions")
        }
        let grown = "{funcs} function(s) grown"
        let head = "SCALE-FUZZ: x{factor} {mod.fileName}: {added} copies"
        to_log(LOG_INFO, "{head} ({kinds_copied}), {grown}\n")
        return added > 0
    }
}
