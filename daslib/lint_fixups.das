options gen2
options indenting = 4

module lint_fixups shared private

//! What the lint passes share: the source text of a node or a range,
//! the ``--fix`` edits with the checks a rewrite must pass, and the
//! tests of an expression's shape.

require daslib/ast_boost
require daslib/strings_boost
require daslib/cmp
require daslib/lint_config

//! The message a funnel reports: ``text``, plus a ``--fix`` hint when
//! ``fix`` holds an edit.
def public lint_fix_message(text : string; fix : LintFix) : string =>
    fix.line > 0 ? "{text} (fixable: run lint with --fix)" : text

//! A fix replacing the source range ``at`` with ``replacement``.
def public lint_fix(at : LineInfo; replacement : string) : LintFix =>
    LintFix(line = int(at.line), column = int(at.column), last_line = int(at.last_line),
            last_column = int(at.last_column), replacement = replacement)

//! The source range from the start of ``first`` to the end of
//! ``last``.
def public lint_range(first, last : LineInfo) : LineInfo {
    var at = first
    at.last_line = last.last_line
    at.last_column = last.last_column
    return at
}

//! The source text the range ``at`` covers, line breaks included.
def public lint_span_text(at : LineInfo) : string {
    return build_string() $(var w) {
        for (ln in range(int(at.line), int(at.last_line) + 1)) {
            let line = lint_source_line(at, ln)
            let from = ln == int(at.line) ? int(at.column) : 0
            let to = ln == int(at.last_line) ? int(at.last_column) : length(line)
            w |> write(slice(line, from, to))
            if (ln != int(at.last_line)) {
                w |> write("\n")
            }
        }
    }
}

//! The source text of ``e``; "" for a generated node.
def public lint_expr_text(e : Expression?) : string =>
    e == null || e.genFlags.generated ? "" : lint_span_text(e.at)

//! Whether ``text`` spells a comment opener; a literal spelling one
//! counts too, which only costs a fix.
def public lint_has_comment(text : string) : bool => find(text, "//") >= 0 || find(text, "/*") >= 0

//! Whether the parentheses in ``text`` pair up, literals aside.
//! The span of ``(x |> f()) |> g()`` starts inside the parenthesis.
def private lint_is_balanced(text : string) : bool {
    var depth = 0
    var quoted = false
    peek_data(text) $(d) {
        let n = length(d)
        var i = 0
        while (i < n && depth >= 0) {
            let ch = int(d[i])
            if (quoted && ch == '\\') {
                i ++
            } elif (ch == '"') {
                quoted = !quoted
            } elif (!quoted && ch == '\'') {
                i += i + 1 < n && int(d[i + 1]) == '\\' ? 3 : 2
            } elif (!quoted && ch == '(') {
                depth ++
            } elif (!quoted && ch == ')') {
                depth --
            }
            i ++
        }
    }
    return depth == 0
}

//! A fix replacing the whole source of ``e`` with ``replacement``;
//! none for a generated node, an empty replacement, or a span holding
//! a comment or half of a parenthesis.
def public lint_replace_fix(e : Expression?; replacement : string) : LintFix {
    let text = lint_expr_text(e)
    if (empty(text) || empty(replacement)
        || lint_has_comment(text) || !lint_is_balanced(text)) return LintFix()
    return lint_fix(e.at, replacement)
}

//! A fix replacing the source range ``at``; none for an empty
//! replacement or a range holding a comment.
def public lint_span_fix(at : LineInfo; replacement : string) : LintFix {
    if (empty(replacement) || lint_has_comment(lint_span_text(at))) return LintFix()
    return lint_fix(at, replacement)
}

//! A fix replacing ``e`` with the call ``name(args)``; none when an
//! argument has no source.
def public lint_call_fix(e : Expression?; name : string; args : array<string>) : LintFix =>
    has_value(args, "") ? LintFix() : lint_replace_fix(e, "{name}({join(args, ", ")})")

//! Whether a fix may rewrite ``e`` in ``fn``: user source, and -
//! unless the rewrite holds for every instantiation - outside
//! generic instances.
def public lint_fix_site_ok(e : Expression?; fn : Function?; generic_safe : bool) : bool =>
    e != null && !e.genFlags.generated && (fn == null || generic_safe || fn.fromGeneric == null)

//! One fix spanning several edits to the file of ``at``, for a
//! rewrite touching separate places. None when ``edits`` is empty,
//! holds an edit without a span, or two edits overlap.
def public lint_merge_fixes(at : LineInfo; edits : array<LintFix>) : LintFix {
    if (empty(edits)) return LintFix()
    if (length(edits) == 1) return edits[0]
    var sorted := edits
    sort(sorted) <| cmp_by(_.line, _.column)
    for (k in range(length(sorted))) {
        return LintFix() if (sorted[k].line <= 0)
        if (k > 0) {
            let p = sorted[k - 1]
            let q = sorted[k]
            return LintFix() if (q.line < p.last_line
                                 || (q.line == p.last_line && q.column < p.last_column))
        }
    }
    let replacement = build_string() $(var w) {
        for (k in range(length(sorted))) {
            if (k > 0) {
                var gap = at
                gap.line = uint(sorted[k - 1].last_line)
                gap.column = uint(sorted[k - 1].last_column)
                gap.last_line = uint(sorted[k].line)
                gap.last_column = uint(sorted[k].column)
                w |> write(lint_span_text(gap))
            }
            w |> write(sorted[k].replacement)
        }
    }
    let last = sorted |> back()
    return LintFix(line = sorted[0].line, column = sorted[0].column, last_line = last.last_line,
                   last_column = last.last_column, replacement = replacement)
}

//! Whether ``e`` is one operand without parentheses - a name, a
//! constant, field, index, string builder, or ``name(args)`` call,
//! whose range is its enclosure, so nothing attaches outside it.
def public lint_is_operand(e : Expression?) : bool {
    if (e is ExprCall) {
        let enc = (e as ExprCall).atEnclosure
        return (enc.line == e.at.line && enc.column == e.at.column
                && enc.last_line == e.at.last_line && enc.last_column == e.at.last_column)
    }
    return (e is ExprVar || is_expr_const(e) || e is ExprField || e is ExprSafeField
        || e is ExprSwizzle || e is ExprAt || e is ExprSafeAt || e is ExprStringBuilder)
}

//! The source text of ``e`` as the operand of a tighter-binding
//! operator - parenthesized unless ``lint_is_operand``.
def public lint_operand_text(e : Expression?) : string {
    let text = lint_expr_text(e)
    return empty(text) || lint_is_operand(e) ? text : "({text})"
}

//! The width of the leading whitespace of ``line``.
def public lint_indent_of(line : string) : int => length(line) - length(strip_left(line))

//! Whether ``e`` alone fills its source lines - a single line under
//! ``one_line``.
def public lint_fills_lines(e : Expression?; one_line : bool) : bool {
    if (empty(lint_expr_text(e)) || (one_line && e.at.line != e.at.last_line)) return false
    let head = slice(lint_source_line(e.at, int(e.at.line)), 0, int(e.at.column))
    let tail = slice(lint_source_line(e.at, int(e.at.last_line)), int(e.at.last_column))
    return empty(strip(head)) && empty(strip(tail))
}

//! The edit replacing ``token`` at column ``col`` of line ``ln``;
//! none unless the source spells ``token`` there.
def public lint_token_fix(at : LineInfo; ln, col : int; token, replacement : string) : LintFix {
    if (col < 0
        || slice(lint_source_line(at, ln), col, col + length(token)) != token) return LintFix()
    return LintFix(line = ln, column = col, last_line = ln, last_column = col + length(token),
                   replacement = replacement)
}

class private LintNameVisitor : AstVisitor {
    counts : table<string; int>
    def bump(name : string) : void {
        counts[name] = (counts?[name] ?? 0) + 1
    }
    def override preVisitExprVar(expr : ExprVar?) : void {
        bump(string(expr.name))
    }
    def override preVisitExprCall(expr : ExprCall?) : void {
        bump(string(expr.name))
    }
    def override preVisitExprLetVariable(expr : ExprLet?; arg : VariablePtr;
                                         lastArg : bool) : void {
        bump(string(arg.name))
    }
    def override preVisitExprForVariable(expr : ExprFor?; svar : VariablePtr; last : bool) : void {
        bump(string(svar.name))
    }
    def override preVisitExprBlockArgument(blk : ExprBlock?; arg : VariablePtr;
                                           lastArg : bool) : void {
        bump(string(arg.name))
    }
}

//! How often each name is read or declared under ``e`` - variable
//! reads, calls, locals, loop and block variables.
def public lint_name_counts(var e : Expression?) : table<string; int> {
    var astVisitor = new LintNameVisitor()
    if (e != null) {
        make_visitor(*astVisitor) $(adapter) {
            visit(e, adapter)
        }
    }
    var counts <- astVisitor.counts
    unsafe {
        delete astVisitor
    }
    return <- counts
}

//! Every name ``fn`` declares or reads - arguments, the fields of its
//! class, and every name ``lint_name_counts`` finds in its body.
def public lint_function_names(var fn : Function?) : table<string> {
    var names : table<string>
    for (arg in fn.arguments) {
        names |> insert(string(arg.name))
    }
    if (fn.classParent != null) {
        for (fld in fn.classParent.fields) {
            names |> insert(string(fld.name))
        }
    }
    for (name in keys(lint_name_counts(fn.body))) {
        names |> insert(name)
    }
    return <- names
}

//! Whether argument ``k`` of ``call`` is not written in the source:
//! hidden, or a default the compiler filled in, which carries a range
//! that starts outside the call's own text.
def public lint_unwritten_arg(call : ExprCall?; k : int) : bool {
    let arg = call.arguments[k]
    if (arg.genFlags.generated) return true
    if (call.func == null || k >= length(call.func.arguments)
        || call.func.arguments[k].init == null) return false
    let at = call.at
    return (arg.at.fileInfo != at.fileInfo || arg.at.line < at.line || arg.at.line > at.last_line
            || (arg.at.line == at.line && arg.at.column <= at.column))
}

def public lint_visible_modules(prog : ProgramPtr) : table<string> {
    //! The names of the modules the module of ``prog`` sees - itself, a
    //! require, or a public re-export of one.
    var names : table<string>
    let from = prog.getThisModule
    if (from == null) return <- names
    program_for_each_module(prog) $(m) {
        if (is_visible_directly(from, m)) {
            names |> insert(string(m.name))
        }
    }
    return <- names
}

//! The literal that spells the int ``value``, written ``digits`` in
//! the source, in the type the cast ``cast_name`` names; empty when
//! that type has no literal suffix or cannot hold the value exactly.
def public lint_int_literal_as(cast_name : string; value : int64; digits : string) : string {
    let FLOAT_EXACT = 16777216l
    let float_exact = value >= -FLOAT_EXACT && value <= FLOAT_EXACT
    if (cast_name == "float") return float_exact ? "{digits}.0" : ""
    if (cast_name == "double") return "{digits}.0lf"
    if (cast_name == "int64") return "{digits}l"
    if (value < 0l) return ""
    if (cast_name == "uint") return "{digits}u"
    if (cast_name == "uint64") return "{digits}ul"
    if (cast_name == "uint8") return value <= 255l ? "{digits}u8" : ""
    return ""
}

def public lint_has_annotation(annotations; name : string) : bool {
    //! true when the annotation list of a variable, a field or an
    //! argument carries `name`
    for (a in annotations) {
        return true if (a.name == name)
    }
    return false
}

//! The name of the generic ``fn`` is an instance of, when module
//! ``module_name`` owns that generic; "" otherwise.
def public lint_generic_name(fn : Function const?; module_name : string) : string {
    let root = root_generic(fn)
    let owned = root != null && root._module != null && root._module.name == module_name
    return owned ? string(root.name) : ""
}

//! ``e0`` under the value adapters the typer wraps a chain link in
//! on a pointer auto-dereference: ``ExprRef2Value``, ``ExprPtr2Ref``.
def public peel_chain_adapter(e0 : Expression const?) : Expression const? {
    var e : Expression const? = e0
    while (e != null) {
        if (e is ExprRef2Value) {
            e = (e as ExprRef2Value).subexpr
        } elif (e is ExprPtr2Ref) {
            e = (e as ExprPtr2Ref).subexpr
        } else {
            break
        }
    }
    return e
}

//! Whether two chains of fields and indexes over one variable name
//! the same storage; an index is a variable or a constant.
def public chain_equal(a0 : Expression const?; b0 : Expression const?) : bool {
    let a = peel_chain_adapter(a0)
    let b = peel_chain_adapter(b0)
    if (a == null || b == null) return false
    if (a is ExprVar) {
        return false if (!(b is ExprVar))
        return (a as ExprVar).variable == (b as ExprVar).variable
    }
    if (a is ExprField) {
        return false if (!(b is ExprField))
        let af = a as ExprField
        let bf = b as ExprField
        return af.name == bf.name && chain_equal(af.value, bf.value)
    }
    if (a is ExprAt) {
        return false if (!(b is ExprAt))
        let aa = a as ExprAt
        let ba = b as ExprAt
        return chain_index_equal(aa.index, ba.index) && chain_equal(aa.subexpr, ba.subexpr)
    }
    return false
}

def private chain_index_equal(a0 : Expression const?; b0 : Expression const?) : bool {
    let a = peel_chain_adapter(a0)
    let b = peel_chain_adapter(b0)
    if (a == null || b == null) return false
    if (a is ExprVar && b is ExprVar) {
        return (a as ExprVar).variable == (b as ExprVar).variable
    }
    if (a is ExprConstInt && b is ExprConstInt) {
        return (a as ExprConstInt).value == (b as ExprConstInt).value
    }
    if (a is ExprConstUInt && b is ExprConstUInt) {
        return (a as ExprConstUInt).value == (b as ExprConstUInt).value
    }
    if (a is ExprConstInt64 && b is ExprConstInt64) {
        return (a as ExprConstInt64).value == (b as ExprConstInt64).value
    }
    if (a is ExprConstUInt64 && b is ExprConstUInt64) {
        return (a as ExprConstUInt64).value == (b as ExprConstUInt64).value
    }
    if (a is ExprConstString && b is ExprConstString) {
        return (a as ExprConstString).value == (b as ExprConstString).value
    }
    return false
}
