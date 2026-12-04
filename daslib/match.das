options gen2
options indenting = 4
options strict_smart_pointers = true
options stack = 65536
options no_global_variables = false

module match shared private

//! Pattern matching macro for daslang.
//!
//! Provides ``match`` and ``static_match`` macros
//! that decompose values by structure, variant, tuple, array, or constant comparison.
//! Each arm is ``pattern => body``: a bare name binds, ``_`` matches anything, ``&&`` adds a guard,
//! ``|`` separates alternatives, ``&`` requires both patterns, and ``match (a, b)`` matches several
//! values at once.
//! In value position ``match`` is an expression. Unreachable arms and a match over a finite type
//! (enum, bool, variant, struct pointer) that misses a value are compile errors.
//! Also provides ``match_type`` and ``match_expr``.
//! The ``if (pattern)`` arm form with ``$v(name)`` capture still compiles.
//! Structures annotated with ``[match_as_is]`` or ``[match_copy]`` enable custom matching.

require daslib/ast_boost
require daslib/templates_boost
require daslib/macro_boost
require daslib/strings_boost
require daslib/option
require daslib/result
require daslib/match_solver

/*
options debugger
require daslib/debug
*/

let LOG_MATCH = false

struct MatchError {
    //! Stores a single pattern-matching compilation error with its source location.
    msg : string                        //! error message text
    @do_not_delete at : LineInfo const? //! source location of the error
}

struct MatchTo {
    //! Accumulates the result of pattern analysis for one match arm.
    conditions   : array<Expression?>             //! boolean conditions that must all be true for the arm to match
    declarations : table<string; Expression?>        //! captured variables (name → access expression)
    prefix       : array<Expression?>             //! prefix statements (e.g. temporaries for match_copy)
    errors       : array<MatchError>                //! errors encountered during pattern analysis
    //! true if a hard error occurred (unresolved types etc.)
    hard         : bool
    bind_names   : bool                             //! a `=>` arm, where a bare `x` in the pattern binds; an `if (pattern)` arm binds only `$v(x)`
    by_ref       : table<string>                    //! bound names the body reads through the access itself, not a `let` copy: pointers and types that can't be copied
    forced       : table<uint64; int>               //! alternation node -> the one side to match (an arm split per alternative)
    @do_not_delete split : ExprOp2?                 //! alternation whose sides bind the same names at different places
}

struct MatchFailure {
    //! Why one arm's pattern does not match.
    //! Errors to report; empty when the pattern does not fit the type.
    errors : array<MatchError>
    //! True if a hard error occurred (unresolved types etc.).
    hard : bool
}

[macro_function, unused_argument(msg)]
def log_m(msg : string) {
    static_if (LOG_MATCH) {
        to_log(LOG_INFO, msg)
    }
}

[macro_function]
def match_error(var errors : array<MatchError>; msg : string; at : LineInfo) {
    errors |> push(MatchError(msg = msg, at = unsafe(addr(at))))
}

let private MATCH_BIND_SUFFIX = "`match`bind"

[macro_function]
def bound_name(name : string) : string =>
    name |> ends_with(MATCH_BIND_SUFFIX) ? slice(name, 0, length(name) - length(MATCH_BIND_SUFFIX)) : name

[macro_function]
def describe_pattern(pat : Expression?) : string => replace(describe(pat), MATCH_BIND_SUFFIX, "")

enum MatchType {
    //! Type of pattern match clause.
    none
    as_is
    copy
}

[macro_function]
def is_string_like(typ : TypeDeclPtr) : bool {
    if (typ == null) return false
    if (typ.baseType == Type.tString) return true
    return typ.baseType == Type.tHandle && typ.annotation != null && typ.annotation.name == "das_string"
}

[macro_function]
def get_match_type(typ : TypeDeclPtr) {
    if (!typ.isStructure || typ.structType == null) return MatchType.none
    for (ann in typ.structType.annotations) {
        if (ann.annotation.name == "match_as_is") {
            return MatchType.as_is
        } elif (ann.annotation.name == "match_copy") return MatchType.copy
    }
    return MatchType.none
}

[macro_function]
def match_custom(mt : MatchType; wths : Expression?; makeType : TypeDeclPtr; access : Expression?; var to : MatchTo) : bool {
    //! A ``[match_as_is]`` or ``[match_copy]`` structure matched against a value of another type.
    log_m("\tmatch_custom {mt} {describe(makeType)} {describe(access)}")
    if (mt == MatchType.as_is) {
        let name = string(makeType.isHandle ? makeType.annotation.name : makeType.structType.name)
        return match_any(makeType, wths, variant_access(access, name, wths.at, to), to)
    }
    let tempName = make_unique_private_name("__`match`copy", wths.at)
    let prefixType = clone_type(makeType)
    var prefix = qmacro_expr() {
        let $i(tempName) : $t(prefixType)
    }
    prefix |> force_at(wths.at)
    to.prefix |> emplace <| prefix
    let access_new = qmacro($i(tempName))
    access_new |> force_at(wths.at)
    var cond_nz = qmacro(match_copy($i(tempName), $e(access))); cond_nz |> force_at(wths.at)
    to.conditions |> emplace(cond_nz)
    return match_any(makeType, wths, access_new, to)
}

[macro_function]
def private is_arrow_arm(e : Expression?) : bool =>
    e is ExprMakeTuple && length((e as ExprMakeTuple).values) == 2

[macro_function]
def private is_call_to(wth : Expression?; name, mod : string) {
    //! A call to ``mod::name`` - spelled plain, module-qualified, or as
    //! the generic instance infer made of it.
    if (!(wth is ExprCall)) return false
    let ecall = wth as ExprCall
    if (ecall.name == name || ecall.name == "{mod}::{name}") return true
    var res = false
    peek(ecall.name) $(call_name) {
        res = call_name |> starts_with("__::{mod}`{name}")
    }
    return res
}

def public match_peel_r2v(var e : Expression?) : Expression? {
    //! Strip post-typer ``ExprRef2Value`` wrappers. The ``match`` macro emits this around the source side of AST class patterns so a clean pattern (``ExprField(...)``) matches a typer-wrapped source, mirroring ``qmatch``'s transparency rule. ``$v`` captures of Expression-typed values go through it too, so they bind the peeled node.
    while (e != null && e is ExprRef2Value) {
        e = (e as ExprRef2Value).subexpr
    }
    return e
}

def public match_peel_r2v(e : Expression const?) : Expression const? {
    //! Pointee-const flavor — same peel, preserves the caller's const view.
    var c : Expression const? = e
    while (c != null && c is ExprRef2Value) {
        c = (c as ExprRef2Value).subexpr
    }
    return c
}

[macro_function]
def private is_wildcard(e : Expression const?) : bool {
    let x = match_peel_r2v(e)
    return x is ExprVar && (x as ExprVar).name == "_"
}

[macro_function]
def private is_expression_ptr(typ : TypeDeclPtr) : bool => typ != null && typ.isPointer && typ.firstType != null && isExpression(typ.firstType)

[macro_function]
def private compatible(what, typ : TypeDeclPtr) : bool {
    //! The value type and a constant's or expression's type compare with ``==``: the same type, or both string-like.
    return is_same_type(what, typ, RefMatters.no, ConstMatters.no, TemporaryMatters.no) || (is_string_like(what) && is_string_like(typ))
}

[macro_function]
def private require_non_null(e : Expression?; at : LineInfo; var to : MatchTo) : void {
    var cond = qmacro($e(e) != null)
    cond |> force_at(at)
    to.conditions |> emplace(cond)
}

[macro_function]
def private variant_access(access : Expression?; name : string; at : LineInfo; var to : MatchTo) : Expression? {
    //! Requires ``access`` to hold alternative ``name`` and returns the access to it.
    var cond = new ExprIsVariant(at = at, value = clone_expression(access), name := name)
    cond |> force_at(at)
    to.conditions |> emplace(cond)
    return new ExprAsVariant(at = at, value = clone_expression(access), name := name)
}

[macro_function]
def private rest_index(values; kind : string; at : LineInfo; var to : MatchTo) : int {
    //! Where ``...`` sits in a tuple or array pattern: ``INT_MAX`` without one, -1 (an error) for a second one.
    var index = INT_MAX
    for (v, i in values, count()) {
        continue if (!is_rest(v))
        if (index != INT_MAX) {
            to.errors |> match_error("... can only apper once per {kind} match", at)
            return -1
        }
        index = i
    }
    return index
}

[macro_function]
def match_struct(what : TypeDeclPtr; wths : ExprMakeStruct?; access : Expression?; var to : MatchTo) {
    //! ``Point(x = 1, y = py)``: each named field matches its pattern; through a pointer, ``!= null`` first. An AST node pattern ``ExprCall(name = n)`` also tests the node class.
    if (wths.makeType.isHandle && isExpression(wths.makeType) && is_expression_ptr(what)) {
        let subject = (wths.makeType.annotation.name != "ExprRef2Value" ? qmacro(match_peel_r2v($e(access))) : clone_expression(access))
        subject |> force_at(wths.at)
        require_non_null(subject, wths.at, to)
        return match_custom(MatchType.as_is, wths, wths.makeType, subject, to)
    }
    if (what.baseType == Type.tPointer && what.firstType != null && (what.firstType.isStructure || what.firstType.isHandle)) {
        require_non_null(access, wths.at, to)
        let access_nz = qmacro(*($e(access)))
        access_nz |> force_at(wths.at)
        return match_struct(what.firstType, wths, access_nz, to)
    }
    if (!(what.isStructure || what.isHandle)) {
        to.errors |> match_error("{describe(what)} does not match [[ ... ]]", wths.at)
        return false
    }
    if (wths.makeType != null && !wths.makeType.isAuto && !is_same_type(what, wths.makeType, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
        let mtype = wths.makeType.isStructure ? get_match_type(wths.makeType) : MatchType.none
        return match_custom(mtype, wths, wths.makeType, access, to) if (mtype != MatchType.none)
        to.errors |> match_error("{describe(what)} type does not match [[{describe(wths.makeType)} ... ]] structure", wths.at)
        return false
    }
    let wthsLength = length(wths.structs)
    return true if (wthsLength == 0)
    if (wthsLength != 1) {
        to.errors |> match_error("{describe(what)} number of elements does not match " +
            "[[{describe(wths.makeType)}[{wthsLength}] ... ]]", wths.at)
        return false
    }
    var inscope fields : table<string>
    for (mf in *wths.structs[0]) {
        let mfname = string(mf.name)
        if (fields |> key_exists(mfname)) {
            to.errors |> match_error("duplicate field {mf.name}", mf.at)
            return false
        }
        fields |> insert(mfname)
    }
    for (mf in *wths.structs[0]) {
        let new_access = qmacro($e(access).$f(mf.name))
        new_access |> force_at(wths.at)
        let ftype = get_field_type(what, string(mf.name), what.flags.constant)
        if (ftype == null) {
            to.errors |> match_error("field {mf.name} not found", mf.at)
            return false
        }
        log_m("\t[[structure {mf.name}]] match passed\n")
        if (!match_any(ftype, mf.value, new_access, to)) return false
    }
    return true
}

[macro_function]
def match_tuple(what : TypeDeclPtr; wths : ExprMakeTuple?; access : Expression?; var to : MatchTo) {
    //! ``(1, b, ...)``: tuple elements by position; ``...`` stands for the elements it skips.
    if (what.baseType != Type.tTuple) {
        to.errors |> match_error("{describe(what)} does not match [[ ... ]] tuple", wths.at)
        return false
    }
    if (wths.makeType != null && !wths.makeType.isAuto && !is_same_type(what, wths.makeType, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
        to.errors |> match_error("{describe(what)} type does not match [[{describe(wths.makeType)} ... ]] tuple", wths.at)
        return false
    }
    let tagIndex = rest_index(wths.values, "tuple", wths.at, to)
    return false if (tagIndex < 0)
    let wthsLength = length(wths.values)
    let whatDim = length(what.argTypes)
    if (tagIndex == INT_MAX) {
        if (whatDim != wthsLength) {
            to.errors |> match_error("{describe(what)} number of elements does not match " +
                "[[{describe(wths.makeType)} ... ]] tuple", wths.at)
            return false
        }
    } else {
        if (whatDim < wthsLength - 1) {
            to.errors |> match_error("{describe(what)} needs at least {wthsLength-1} tuple elements to match", wths.at)
            return false
        }
    }
    log_m("\tuple match passed\n")
    for (i in range(wthsLength)) {
        if (i == tagIndex) continue
        let ei = i <= tagIndex ? i : whatDim - (wthsLength - i)
        {
            let new_access = qmacro($e(access).$f("_{ei}")); new_access |> force_at(wths.at)
            if (!match_any(what.argTypes[ei], wths.values[i], new_access, to)) return false
        }
    }
    return true
}

[macro_function]
def match_array(what : TypeDeclPtr; wths : ExprMakeArray?; dynamic : bool; access : Expression?; var to : MatchTo) {
    //! ``[1, x, ...]``: array elements by index; a dynamic array also tests its length (a lower bound, with ``...``).
    let isFA = what.baseType == Type.tFixedArray
    var recT : TypeDeclPtr
    let tagIndex = rest_index(wths.values, "array", wths.at, to)
    return false if (tagIndex < 0)
    let wthsLength = length(wths.values)
    if (isFA) {
        if (dynamic) {
            to.errors |> match_error("{describe(what)} is not a dynamic array", wths.at)
            return false
        }
        let whatDim = what.fixedDim
        if (tagIndex == INT_MAX) {
            if (whatDim != wthsLength) {
                to.errors |> match_error("{describe(what)} number of elements does not match " +
                    "[[{describe(wths.makeType)}[{wthsLength}] ... ]] array", wths.at)
                return false
            }
        } else {
            if (whatDim < wthsLength - 1) {
                to.errors |> match_error("{describe(what)} needs at least {wthsLength-1} array elements to match", wths.at)
                return false
            }
        }
        recT = clone_type(what.firstType)
        if (!wths.makeType.isAuto && !is_same_type(recT, wths.makeType, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
            to.errors |> match_error("{describe(what)} type does not match [[{describe(wths.recordType)}[{wthsLength}] ... ]] array", wths.at)
            return false
        }
    } elif (!what.isGoodArrayType) {
        to.errors |> match_error("{describe(what)} is not an array", wths.at)
        return false
    } else {
        if (!dynamic) {
            to.errors |> match_error("{describe(what)} is not a static array", wths.at)
            return false
        }
        recT = clone_type(what.firstType)
        var lenCond = (tagIndex != INT_MAX ?
            qmacro(length($e(access)) >= $v(wthsLength - 1)) :
            qmacro(length($e(access)) == $v(wthsLength)))
        lenCond |> force_at(wths.at)
        lenCond.genFlags.generated = true
        to.conditions |> emplace(lenCond)
    }
    log_m("\tarray match passed\n")
    for (i in range(wthsLength)) {
        if (i != tagIndex) {
            let ei = i <= tagIndex ? i : wthsLength - i
            let new_access = i < tagIndex ? qmacro($e(access)[$v(ei)]) : qmacro($e(access)[length($e(access)) - $v(ei)])
            new_access |> force_at(wths.at)
            if (!match_any(recT, wths.values[i], new_access, to)) return false
        }
    }
    return true
}

[macro_function]
def match_variant(what : TypeDeclPtr; wths : ExprMakeVariant?; access : Expression?; var to : MatchTo) {
    //! ``IntOrStr(i = n)``: the variant holds ``i``, and ``n`` matches its value.
    if (what.baseType != Type.tVariant) {
        to.errors |> match_error("{describe(what)} does not match [[ ... ]] variant", wths.at)
        return false
    }
    if (wths.makeType == null || !(wths.makeType.baseType == Type.autoinfer || wths.makeType.baseType == Type.tVariant)) {
        to.errors |> match_error("variant type has not been resolved", wths.at)
        return false
    }
    if (!wths.makeType.isAuto && !is_same_type(what, wths.makeType, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
        to.errors |> match_error("{describe(what)} type does not match [[{describe(wths.makeType)} ... ]] variant", wths.at)
        return false
    }
    let wthsLength = length(wths.variants)
    if (wthsLength != 1) {
        to.errors |> match_error("{describe(what)} number of variant elements does not match " +
            "[[{describe(wths.makeType)}[{wthsLength}] ... ]]", wths.at)
        return false
    }
    assume mf = wths.variants[0]
    let ftype = get_field_type(what, string(mf.name), what.flags.constant)
    if (ftype == null) {
        to.errors |> match_error("variant {mf.name} not found", mf.at)
        return false
    }
    log_m("\t[[variant {mf.name}]] match passed\n")
    if (mf.value == null) {
        var cond = new ExprIsVariant(at = wths.at, value = clone_expression(access),
            name := string(mf.name))
        cond |> force_at(wths.at)
        to.conditions |> emplace(cond)
        return true
    }
    return match_any(ftype, mf.value, variant_access(access, string(mf.name), wths.at, to), to)
}

[macro_function]
def private calls_variant_case(what : TypeDeclPtr; wth : Expression?) : bool {
    //! A call named after a case of the variant ``what``, with any
    //! number of arguments.
    if (what == null || !what.isVariant || !(wth is ExprCall)) return false
    return get_field_type(what, variant_call_name(wth as ExprCall), false) != null
}

[macro_function]
def match_as_variant(what : TypeDeclPtr; wth : Expression?; access : Expression?;
                     var to : MatchTo) {
    //! ``n as i`` or ``i(n)``: the variant holds ``i``, and ``n``
    //! matches its value. ``nada()``: the variant holds ``nada``.
    let as_form = wth is ExprAsVariant
    let name = as_form ? string((wth as ExprAsVariant).name) : variant_call_name(wth as ExprCall)
    if (!as_form && !is_variant_call(what, wth)) {
        let text = (is_bare_variant_case(what, name)
            ? "`{name}` has no value; write `{name}()`"
            : "`{name}` has a value; write `{name}(x)` or `{name}(_)`")
        to.errors |> match_error(text, wth.at)
        return false
    }
    var value : Expression?
    if (as_form) {
        value = (wth as ExprAsVariant).value
    } elif (length((wth as ExprCall).arguments) == 1) {
        value = (wth as ExprCall).arguments[0]
    }
    if (what.baseType != Type.tVariant) {
        to.errors |> match_error("{describe(what)} is not a variant", wth.at)
        return false
    }
    let ftype = get_field_type(what, name, what.flags.constant)
    if (ftype == null) {
        to.errors |> match_error("variant {name} not found", wth.at)
        return false
    }
    log_m("\tas {name} match passed\n")
    var part = variant_access(access, name, wth.at, to)
    return value == null || match_any(ftype, value, part, to)
}

[macro_function]
def match_type(what : TypeDeclPtr; wthmt : ExprCall?; access : Expression?; var to : MatchTo) {
    //! ``match_type(type<int>, n)``: the value's type is ``int`` - decided at compile time, for ``static_match`` in generic code - and ``n`` matches the value.
    if (length(wthmt.arguments) != 2) {
        to.errors |> match_error("match_type expects 2 arguments", wthmt.at)
        return false
    }
    assume value = wthmt.arguments[1]
    assume mtype = wthmt.arguments[0]._type
    if (mtype == null) {
        to.errors |> match_error("unresolved type", wthmt.arguments[0].at)
        to.hard = true
        return false
    }
    if (is_same_type(what, mtype, RefMatters.no, ConstMatters.no, TemporaryMatters.no)) {
        log_m("\tmatch_type {describe(what)} passed\n")
        return match_any(what, value, access, to)
    } else {
        let mt = get_match_type(mtype)
        return match_custom(mt, wthmt, mtype, access, to) if (mt != MatchType.none)
        to.errors |> match_error("mismatching type {describe(what)} vs {describe(mtype)}", mtype.at)
        return false
    }
}

[macro_function]
def match_expr(what : TypeDeclPtr; wthmt : ExprCall?; access : Expression?; var to : MatchTo) {
    //! ``match_expr(limit + 1)``: the value equals the expression; names bound earlier in the pattern can appear in it.
    if (length(wthmt.arguments) != 1) {
        to.errors |> match_error("match_expr expects 1 argument", wthmt.at)
        return false
    }
    assume value = wthmt.arguments[0]
    if (value._type != null && !compatible(what, value._type)) {
        to.errors |> match_error("mismatching expression type {describe(what)} vs {describe(value._type)}", value.at)
        return false
    }
    var expr = clone_expression(value)
    expr = apply_template(expr) $(rules) {
        bind_match_rules(rules, to, access)
    }
    var cond = qmacro($e(access) == $e(expr))
    cond |> force_at(value.at)
    to.conditions |> emplace(cond)
    return true
}

def private bind_match_rules(var rules : Template; var to : MatchTo; access : Expression?) {
    for (dv, dn in keys(to.declarations), values(to.declarations)) {
        rules |> replaceVariable(dv) <| clone_expression(dn)
    }
    rules |> replaceVarTag("_") <| clone_expression(access) if (access != null)
}

[macro_function]
def private add_guard(guard : Expression?; var to : MatchTo; access : Expression?) : bool {
    var g = clone_expression(guard)
    g = apply_template(g) $(rules) {
        bind_match_rules(rules, to, access)
    }
    to.conditions |> emplace(g)
    return true
}

[macro_function]
def match_guards(what : TypeDeclPtr; wth : ExprOp2?; access : Expression?; var to : MatchTo) : bool {
    //! ``pattern && guard``: the pattern matches, then ``guard`` holds - the names the pattern binds read in it.
    return match_any(what, wth.left, access, to) && add_guard(wth.right, to, access)
}

[macro_function]
def private same_names(a, b : table<string; Expression?>; wth : ExprOp2?; var to : MatchTo) : bool {
    //! Every name ``a`` binds, ``b`` binds too.
    for (k in keys(a)) {
        continue if (key_exists(b, k))
        to.errors |> match_error("the sides of {to.bind_names ? "|" : string(wth.op)} must bind the same names; `{bound_name(k)}` is bound on one side only", wth.at)
        return false
    }
    return true
}

[macro_function]
def match_alternatives(var wth : ExprOp2?; var to : MatchTo; matcher : block<(side : Expression?; var sideTo : MatchTo) : bool>) {
    //! ``p1 | p2 | p3``: matches when any side does; every side binds the same names. ``matcher`` matches one side.
    var sides <- op_sides(wth, string(wth.op))
    let key = intptr(wth)
    let chosen = to.forced?[key] ?? -1
    return invoke(matcher, sides[chosen], to) if (chosen >= 0)
    var firstDecl : table<string; Expression?>
    var conds : array<Expression?>
    var split = false
    for (side, si in sides, count()) {
        var sideTo : MatchTo
        sideTo.bind_names = to.bind_names
        sideTo.declarations := to.declarations
        sideTo.forced := to.forced
        if (!invoke(matcher, side, sideTo)) {
            to.errors |> push_from(sideTo.errors)
            to.hard ||= sideTo.hard
            to.split = sideTo.split
            return false
        }
        for (k in keys(to.declarations)) {
            sideTo.declarations |> erase(k)
        }
        for (k in keys(sideTo.by_ref)) {
            to.by_ref |> insert(k)
        }
        to.prefix |> push_from(sideTo.prefix)
        if (si == 0) {
            firstDecl := sideTo.declarations
        } elif (!same_names(firstDecl, sideTo.declarations, wth, to) || !same_names(sideTo.declarations, firstDecl, wth, to)) {
            return false
        } else {
            for (k, v in keys(sideTo.declarations), values(sideTo.declarations)) {
                split ||= describe(v) != describe(unsafe(firstDecl[k]))
            }
        }
        conds |> push(join_conditions(sideTo.conditions, side.at))
    }
    if (split && to.bind_names) {
        to.split = wth
        return false
    }
    if (split) {
        to.errors |> match_error("mismatching variable declarations in {wth.op}", wth.at)
        return false
    }
    for (k, v in keys(firstDecl), values(firstDecl)) {
        to.declarations[k] = v
    }
    to.conditions |> push(join_conditions(conds, wth.at, "||"))
    log_m("\tmatch alternatives passed\n")
    return true
}

[macro_function]
def match_multi(types : array<TypeDeclPtr>; accesses : array<Expression?>; wth : Expression?; var to : MatchTo) : bool {
    //! ``match (a, b) { (1, _) => ... }``: one arm against several values - element i of the arm's tuple matches value i. A single value takes the pattern as written.
    return true if (is_wildcard(wth))
    let nwhat = length(types)
    return match_any(types[0], wth, accesses[0], to) if (nwhat == 1)
    var op2 = wth is ExprOp2 ? wth as ExprOp2 : null
    if (op2 != null && op2.op == "&&") return match_multi(types, accesses, op2.left, to) && add_guard(op2.right, to, null)
    if (op2 != null && op2.op == "||") {
        return match_alternatives(op2, to) $(side : Expression?; var sideTo : MatchTo) {
            return match_multi(types, accesses, side, sideTo)
        }
    }
    if (!(wth is ExprMakeTuple) || length((wth as ExprMakeTuple).values) != nwhat) {
        to.errors |> match_error("match on {nwhat} values expects a {nwhat}-element pattern `(p1, ..., p{nwhat})`", wth.at)
        return false
    }
    let mkt = wth as ExprMakeTuple
    for (i in range(nwhat)) {
        return false if (!match_any(types[i], mkt.values[i], accesses[i], to))
    }
    return true
}

[macro_function]
def match_bind(what : TypeDeclPtr; name : ExprVar?; access : Expression?; var to : MatchTo;
               node_class : string = "") {
    //! ``name`` in a ``=>`` arm, ``$v(name)`` in an ``if (pattern)`` arm:
    //! binds ``name`` to the matched part. A non-empty ``node_class``
    //! binds the AST node already narrowed to that class.
    let tname = string(name.name)
    if (to.declarations |> key_exists(tname)) {
        to.errors |> match_error("duplicate variable {bound_name(tname)}", name.at)
        return false
    }
    var cap = clone_expression(access)
    if (is_expression_ptr(what)) {
        cap = qmacro(match_peel_r2v($e(cap)))
    }
    if (!empty(node_class)) {
        cap = new ExprAsVariant(at = name.at, value = cap, name := node_class)
    }
    cap |> force_at(name.at)
    unsafe(to.declarations[tname]) = cap
    to.by_ref |> insert(tname) if (what == null || !what.canCopy || what.isPointer)
    log_m("\tadd variable {tname} as {describe(access)}\n")
    return true
}

def private node_class(what : TypeDeclPtr; pat : Expression?) : string {
    //! The AST class an ``ExprX(...)`` pattern tests on an Expression
    //! pointer; empty for any other pattern.
    return "" if (!is_expression_ptr(what) || !(pat is ExprMakeStruct))
    let mt = (pat as ExprMakeStruct).makeType
    return mt != null && mt.isHandle && isExpression(mt) ? string(mt.annotation.name) : ""
}

[macro_function]
def match_tag(what : TypeDeclPtr; wth : Expression?; access : Expression?; var to : MatchTo) {
    //! ``$v(name)``: the binding of an ``if (pattern)`` arm.
    let tag = wth as ExprTag
    if (tag.name != "v") {
        to.errors |> match_error("unsupported match tag ${tag.name}", tag.at)
        return false
    }
    if (!(tag.subexpr is ExprVar)) {
        to.errors |> match_error("invalid $v syntax", tag.at)
        return false
    }
    return match_bind(what, tag.subexpr as ExprVar, access, to)
}

[macro_function]
def table_entries(var call : ExprCall?) : array<Expression?> {
    //! The entries of a table literal: an array of them, or the single one the parser leaves bare.
    var entries : array<Expression?>
    return <- entries if (length(call.arguments) != 1)
    var arg = match_peel_r2v(call.arguments[0])
    if (arg is ExprMakeArray) {
        entries <- [for (v in (arg as ExprMakeArray).values); v]
    } else {
        entries |> push(arg)
    }
    return <- entries
}

[macro_function]
def match_table(what : TypeDeclPtr; var wth : ExprCall?; access : Expression?; var to : MatchTo) {
    //! ``({ k => pattern, ... })`` matches a table that has every key, each value matching its pattern; other keys are allowed. A set literal ``({ k, ... })`` checks the keys only.
    if (what.baseType != Type.tTable || what.firstType == null) {
        to.errors |> match_error("a table pattern does not match `{describe(what)}`", wth.at)
        return false
    }
    var entries <- table_entries(wth)
    to.conditions |> reserve(length(to.conditions) + length(entries))
    for (kv in entries) {
        let pair = is_arrow_arm(kv)
        var key = pair ? (kv as ExprMakeTuple).values[0] : kv
        if (key._type == null) {
            to.errors |> match_error("table pattern key `{describe_pattern(key)}` must be a constant or a value in scope", key.at)
            return false
        }
        var has_key = qmacro(key_exists($e(access), $e(key)))
        has_key |> force_at(key.at)
        to.conditions |> emplace(has_key)
        continue if (!pair)
        let value = (kv as ExprMakeTuple).values[1]
        if (what.secondType == null || what.secondType.baseType == Type.tVoid) {
            to.errors |> match_error("`{describe(what)}` is a set; its pattern lists keys only", value.at)
            return false
        }
        var slot = new ExprSafeAt(at = key.at, subexpr = clone_expression(access), index = clone_expression(key))
        slot.genFlags.alwaysSafe = true
        return false if (!match_any(what.secondType, value, new ExprPtr2Ref(at = key.at, subexpr = slot), to))
    }
    return true
}

[macro_function]
def range_element_type(typ : TypeDeclPtr) : Type {
    return (typ.baseType == Type.tRange ? Type.tInt : typ.baseType == Type.tURange ? Type.tUInt
        : typ.baseType == Type.tRange64 ? Type.tInt64 : typ.baseType == Type.tURange64 ? Type.tUInt64 : Type.none)
}

[macro_function]
def match_range(what : TypeDeclPtr; wth : Expression?; access : Expression?) : Result<Expression?; string> {
    //! ``(lo..hi)`` matches ``lo <= value && value < hi`` - half-open, like a ``for`` range: the condition, or why the range does not apply.
    if (wth._type == null) {
        return err("range pattern `{describe_pattern(wth)}` failed to compile; its bounds must be constants or variables in scope", type<Expression?>)
    }
    let elem = range_element_type(wth._type)
    if (what.baseType != elem || what.isPointer) {
        return err("range pattern `{describe_pattern(wth)}` matches {das_to_string(elem)} values, not `{describe(what)}`", type<Expression?>)
    }
    let rng = unsafe(reinterpret<Expression?>(wth))
    var cond = (is_range_call(wth)
        ? qmacro($e(access) >= $e((wth as ExprCall).arguments[0]) && $e(access) < $e((wth as ExprCall).arguments[1]))
        : qmacro($e(access) >= $e(rng).x && $e(access) < $e(rng).y))
    cond |> force_at(wth.at)
    return move_ok(cond, type<string>)
}

[macro_function]
def private add_condition(var r : Result<Expression?; string>; wth : Expression?; var to : MatchTo) : bool {
    //! A leaf pattern's condition joins the arm; its error is reported instead - a hard one when the pattern itself did not compile.
    if (is_err(r)) {
        to.errors |> match_error(unwrap_err(r), wth.at)
        to.hard ||= wth._type == null
        return false
    }
    to.conditions |> push(move_unwrap(r))
    return true
}

[macro_function]
def match_const(what : TypeDeclPtr; wth : Expression?; access : Expression?; var to : MatchTo) {
    //! ``42``, ``"text"``, ``true``: the value equals the constant.
    if (wth._type == null) {
        to.errors |> match_error("unresolved constant type", wth.at)
        return false
    }
    if (!(wth is ExprConstPtr && what.isPointer) && !compatible(what, wth._type)) {
        to.errors |> match_error("condition type mismatch {describe(what)} vs {describe(wth._type)}", wth.at)
        return false
    }
    log_m("\tadd condition {describe(access)} == {describe(wth)}\n")
    let ee = unsafe(reinterpret<Expression?>(wth))
    var cond = (wth is ExprConstBool && what.baseType == Type.tBool
        ? ((wth as ExprConstBool).value ? qmacro($e(access)) : qmacro(!$e(access)))
        : qmacro($e(access) == $e(ee)))
    cond |> force_at(wth.at)
    to.conditions |> emplace(cond)
    return true
}

[macro_function]
class private PlaceholderFinder : AstVisitor {
    found : bool
    def override preVisitExprVar(expr : ExprVar?) : void {
        found ||= expr.name == "_"
    }
}

[macro_function]
def private mentions_placeholder(e : Expression?) : bool {
    //! The expression reads ``_`` somewhere inside it.
    var finder = new PlaceholderFinder()
    make_visitor(*finder) $(adapter) {
        visit(e, adapter)
    }
    let found = finder.found
    unsafe {
        delete finder
    }
    return found
}

[macro_function]
def private is_probed_view(var pat : Expression?) : bool {
    //! A view ``(f(_) => pattern)`` after ``add_probes`` added its probe.
    var p = match_peel_r2v(pat)
    return false if (!(p is ExprMakeTuple) || length((p as ExprMakeTuple).values) != 3)
    return match_peel_r2v((p as ExprMakeTuple).values[2]).genFlags.generated
}

[macro_function]
def private is_pattern_call(head : Expression?) : bool {
    //! A pattern spelled as a call, like the first element of
    //! ``(({ "k" => _ }), 1)``, ``([_, 2], 1)``
    //! or ``(match_type(type<int>, _), 1)``: a tuple element, not a view.
    return (is_call_to(head, "match_expr", "match") || is_call_to(head, "match_type", "match")
        || is_call_to(head, "to_table_move", "builtin")
        || is_call_to(head, "to_array_move", "builtin"))
}

[macro_function]
def private is_view(var pat : Expression?) : bool {
    //! ``(f(_) => pattern)``: a pair whose first element is a call, an
    //! index or a field read that reads ``_``. After ``add_probes`` the
    //! view has its probe as a third element.
    var p = match_peel_r2v(pat)
    return false if (p == null || !(is_arrow_arm(p) || is_probed_view(p)))
    let head = match_peel_r2v((p as ExprMakeTuple).values[0])
    let reads = (head is ExprCall || head is ExprAt || head is ExprSafeAt
        || head is ExprField || head is ExprSafeField)
    return reads && !is_pattern_call(head) && mentions_placeholder(head)
}

def public match_strip_prefix(s, prefix : string) : Option<string> {
    //! ``s`` without ``prefix``; ``none`` when ``s`` does not start
    //! with it.
    return starts_with(s, prefix) ? some(slice(s, length(prefix))) : none(type<string>)
}

def public match_strip_suffix(s, suffix : string) : Option<string> {
    //! ``s`` without ``suffix``; ``none`` when ``s`` does not end
    //! with it.
    let n = length(s) - length(suffix)
    return n >= 0 && ends_with(s, suffix) ? some(slice(s, 0, n)) : none(type<string>)
}

[macro_function]
def private is_string_pattern(pat : Expression?) : bool {
    //! ``"pre" + rest`` or ``rest + "suf"``.
    return false if (!(pat is ExprOp2) || (pat as ExprOp2).op != "+")
    let op2 = pat as ExprOp2
    return (match_peel_r2v(op2.left) is ExprConstString
            || match_peel_r2v(op2.right) is ExprConstString)
}

[macro_function]
def private string_view(op2 : ExprOp2?) : Expression? {
    //! ``x + "suf"`` is ``(match_strip_suffix(_, "suf") => some(x))``
    //! and ``"pre" + x`` is the view with ``match_strip_prefix``.
    let suffix = match_peel_r2v(op2.right) is ExprConstString
    var head = (suffix
        ? qmacro(match_strip_suffix(_, $e(clone_expression(op2.right))))
        : qmacro(match_strip_prefix(_, $e(clone_expression(op2.left)))))
    head.at = op2.at
    var rest = new ExprCall(at = op2.at, name := "some")
    rest.arguments |> emplace_new <| clone_expression(suffix ? op2.left : op2.right)
    var view = new ExprMakeTuple(at = op2.at)
    view.values |> emplace(head)
    view.values |> emplace(rest)
    return view
}

[macro_function]
class private ProbeAttacher {
    //! Before type inference, gives every view of an arm a probe: its
    //! call with ``_`` replaced by the path to the value it reads.
    //! A string pattern ``"pre" + rest`` becomes its view first.
    def attach(var pat : Expression?&; path : Expression?) : void {
        return if (pat == null)
        pat = is_string_pattern(pat) ? string_view(pat as ExprOp2) : pat
        if (is_view(pat)) {
            view(pat as ExprMakeTuple, path)
        } elif (pat is ExprOp2) {
            var op2 = pat as ExprOp2
            attach(op2.left, path)
            attach(op2.right, path) if (op2.op == "|" || op2.op == "||" || op2.op == "&")
        } elif (pat is ExprMakeStruct) {
            fields(pat as ExprMakeStruct, path)
        } else {
            parts(pat, path)
        }
    }
    def view(var view : ExprMakeTuple?; path : Expression?) : void {
        if (length(view.values) == 2) {
            var probe = clone_expression(view.values[0])
            probe = apply_template(probe) $(rules) {
                rules |> replaceVariable("_") <| clone_expression(path)
            }
            probe.genFlags.generated = true
            view.values |> emplace(probe)
        }
        attach(view.values[1], view.values[2])
    }
    def fields(var mks : ExprMakeStruct?; path : Expression?) : void {
        let is_struct = names_structure(mks.makeType)
        for (st in mks.structs) {
            for (mf in *st) {
                let name = string(mf.name)
                attach(mf.value, is_struct ? field_of(path, name) : alternative_of(path, name))
            }
        }
    }
    def parts(var pat : Expression?; path : Expression?) : void {
        if (pat is ExprMakeVariant) {
            for (mf in (pat as ExprMakeVariant).variants) {
                attach(mf.value, alternative_of(path, string(mf.name)))
            }
        } elif (pat is ExprAsVariant) {
            var asv = pat as ExprAsVariant
            attach(asv.value, alternative_of(path, string(asv.name)))
        } elif (pat is ExprCall && length((pat as ExprCall).arguments) == 1) {
            var call = pat as ExprCall
            attach(call.arguments[0], alternative_of(path, string(call.name)))
        } elif (pat is ExprMakeTuple) {
            for (v, i in (pat as ExprMakeTuple).values, count()) {
                break if (is_rest(v))
                attach(v, field_of(path, "_{i}"))
            }
        }
    }
    def field_of(path : Expression?; name : string) : Expression? => new ExprField(
        at = path.at, value = clone_expression(path), name := name)
    def alternative_of(path : Expression?; name : string) : Expression? => new ExprAsVariant(
        at = path.at, value = clone_expression(path), name := name)
    def names_structure(t : TypeDeclPtr) : bool {
        //! Before type inference ``Point(x = 1)`` and ``IntOrStr(s = "a")``
        //! are the same node. True when ``t`` names a structure of the
        //! program, false for a variant.
        return false if (t == null)
        return true if (t.baseType == Type.tStructure)
        return false if (t.baseType != Type.alias)
        return compiling_program() |> find_unique_structure(string(t.alias)) != null
    }
}

[macro_function]
def add_probes(var pattern : Expression?&; expr : ExprCallMacro?) : void {
    //! Adds probes to the views of one arm. With one matched value,
    //! ``_`` is that value; with ``match (a, b)``, it is the value of
    //! the view's column.
    var attacher = new ProbeAttacher()
    let nsubjects = length(expr.arguments) - 1
    if (nsubjects == 1) {
        attacher->attach(pattern, expr.arguments[0])
    } elif (pattern is ExprMakeTuple && length((pattern as ExprMakeTuple).values) == nsubjects) {
        for (v, i in (pattern as ExprMakeTuple).values, count()) {
            attacher->attach(v, expr.arguments[i])
        }
    }
}

[macro_function]
def match_view(what : TypeDeclPtr; var wth : ExprMakeTuple?; access : Expression?;
               var to : MatchTo) {
    //! ``(f(_) => pattern)`` matches ``pattern`` against ``f(value)``;
    //! the call runs each time an arm tests the view.
    let head = wth.values[0]
    let view = describe_pattern(head)
    if (length(wth.values) < 3) {
        to.errors |> match_error("`{view}` can't be a view here; bind it and use a guard", head.at)
        to.hard = true
        return false
    }
    let rtype = wth.values[2]._type
    if (rtype == null) {
        to.errors |> match_error("`{view}` does not compile for `{describe(what)}`", head.at)
        to.hard = true
        return false
    }
    var compute = clone_expression(head)
    compute = apply_template(compute) $(rules) {
        rules |> replaceVariable("_") <| clone_expression(access)
    }
    return match_any(rtype, wth.values[1], compute, to)
}

def private bound_name_of(pat : Expression?) : ExprVar? {
    //! The name a bare-name pattern binds; null for any other pattern and
    //! for ``_``.
    let bare = match_peel_r2v(pat)
    return (bare is ExprVar) && (bare as ExprVar).name != "_" ? bare as ExprVar : null
}

[macro_function]
def match_both(what : TypeDeclPtr; both : ExprOp2?; access : Expression?; var to : MatchTo) : bool {
    //! ``p1 & p2``: both match. A name beside an AST class pattern binds
    //! the node at that class.
    let left_class = node_class(what, both.left)
    let right_class = node_class(what, both.right)
    let left_name = bound_name_of(both.left)
    let right_name = bound_name_of(both.right)
    if (!empty(left_class) && right_name != null) {
        return (match_any(what, both.left, access, to)
            && match_bind(what, right_name, access, to, left_class))
    } elif (!empty(right_class) && left_name != null) {
        return (match_any(what, both.right, access, to)
            && match_bind(what, left_name, access, to, right_class))
    }
    return match_any(what, both.left, access, to) && match_any(what, both.right, access, to)
}

[macro_function]
def match_any(what : TypeDeclPtr; wth : Expression?; access : Expression?; var to : MatchTo) {   // nolint:STYLE037 - exact-type `is` ladder over TypeDecl shapes
    //! Matches one pattern against ``access`` of type ``what``: hands the pattern to the match_* for its shape, which adds the runtime tests to ``to.conditions`` and the bound names to ``to.declarations``.
    if (LOG_MATCH) {
        log_m("match {describe(what)} {debug_expression(wth)}:\n")
    }
    if (to.bind_names) {
        let bare = match_peel_r2v(wth)
        if ((bare is ExprVar) && (bare as ExprVar).name != "_") return match_bind(what, bare as ExprVar, access, to)
    }
    if (wth is ExprTag) {
        return match_tag(what, wth, access, to)
    } elif (is_wildcard(wth)) {
        log_m("\tmatch anything via _n\n")
        return true
    } elif (wth is ExprMakeStruct) {
        return match_struct(what, wth as ExprMakeStruct, access, to)
    } elif (to.bind_names && wth is ExprMakeTuple && is_view(wth as ExprMakeTuple)) {
        return match_view(what, wth as ExprMakeTuple, access, to)
    } elif (wth is ExprMakeTuple) {
        return match_tuple(what, wth as ExprMakeTuple, access, to)
    } elif (wth is ExprMakeArray) {
        let mka = wth as ExprMakeArray
        if (length(mka.values) == 1 && (mka.values[0] is ExprMakeTuple)) {
            return match_tuple(what, (mka.values[0] as ExprMakeTuple), access, to)
        } else {
            return match_array(what, wth as ExprMakeArray, false, access, to)
        }
    } elif (wth is ExprMakeVariant) {
        return match_variant(what, wth as ExprMakeVariant, access, to)
    } elif (wth is ExprAsVariant || calls_variant_case(what, wth)) {
        return match_as_variant(what, wth, access, to)
    } elif (is_call_to(wth, "match_type", "match")) {
        return match_type(what, wth as ExprCall, access, to)
    } elif (is_call_to(wth, "match_expr", "match")) {
        return match_expr(what, wth as ExprCall, access, to)
    } elif (is_call_to(wth, "to_table_move", "builtin")) {
        return match_table(what, wth as ExprCall, access, to)
    } elif (is_call_to(wth, "to_array_move", "builtin")) {
        let cll = wth as ExprCall
        if (length(cll.arguments) != 1) {
            to.errors |> match_error("to_array_move expects 1 argument", cll.at)
            return false
        }
        if (cll.arguments[0] is ExprMakeArray) {
            return match_array(what, cll.arguments[0] as ExprMakeArray, true, access, to)
        } else {
            to.errors |> match_error("to_array_move expects array", cll.at)
            return false
        }
    } elif ((wth is ExprOp2) && (wth as ExprOp2).op == "&&") {
        return match_guards(what, wth as ExprOp2, access, to)
    } elif ((wth is ExprOp2) && (wth as ExprOp2).op == "||") {
        return match_alternatives(wth as ExprOp2, to) $(side : Expression?; var sideTo : MatchTo) {
            return match_any(what, side, access, sideTo)
        }
    } elif (is_range_const(wth) || is_range_call(wth)) {
        return add_condition(match_range(what, wth, access), wth, to)
    } elif (wth.__rtti |> starts_with("ExprConst")) {
        return match_const(what, wth, access, to)
    } elif (to.bind_names && (wth is ExprOp2) && (wth as ExprOp2).op == "&") {
        return match_both(what, wth as ExprOp2, access, to)
    } elif (to.bind_names) {
        to.errors |> match_error("`{describe_pattern(wth)}` is not a pattern; compare against a computed value with `match_expr({describe_pattern(wth)})`", wth.at)
        return false
    } elif (wth._type != null && compatible(what, wth._type)) {
        log_m("\tadd condition {describe(access)} == {describe(wth)}\n")
        let ee = unsafe(reinterpret<Expression?>(copy_to_local(wth)))
        var cond = qmacro($e(access) == $e(ee))
        cond |> force_at(wth.at)
        to.conditions |> emplace(cond)
        return true
    } else {
        to.errors |> match_error("unsupported match syntax {wth.__rtti} in {describe(wth)}", wth.at)
        to.hard = true
        return false
    }
}

[macro_function]
def join_conditions(var conditions : array<Expression?>; at : LineInfo; joiner : string = "&&") : Expression? {
    let clen = length(conditions)
    if (clen == 0) return new ExprConstBool(value = true, at = at)
    var tail = conditions |> back()
    conditions |> pop()
    while (!empty(conditions)) {
        {
            var last = conditions |> back()
            conditions |> pop()
            var new_tail = new ExprOp2(at = last.at, op := joiner, left = last, right = tail)
            tail = new_tail
        }
    }
    return tail
}

[macro_function]
def private bound_let(name : string; value : Expression?) : Expression? {
    //! A name a ``=>`` arm binds, at the start of the arm: a read-only copy of the matched part.
    var decl = qmacro_expr() {
        let $i(name) = $e(value)
    }
    decl |> force_at(value.at)
    (decl as ExprLet).variables[0].at = value.at
    return decl
}

[macro_function]
def arm_body(arm : Expression?; as_value : bool; binds : array<Expression?>) : ExprBlock? {
    //! The arm's body as a fresh block, after the ``let`` of every name the arm binds.
    var nblk = new ExprBlock(at = arm.at)
    for (b in binds) {
        nblk.list |> emplace_new <| clone_expression(b)
    }
    var body = arm is ExprIfThenElse ? (arm as ExprIfThenElse).if_true : (arm as ExprMakeTuple).values[1]
    if (as_value && !(body is ExprMakeBlock)) {
        nblk.list |> emplace_new <| new ExprReturn(at = arm.at, subexpr = clone_expression(body))
        return nblk
    }
    body = body is ExprMakeBlock ? (body as ExprMakeBlock)._block : body
    if (!(body is ExprBlock)) {
        nblk.list |> emplace_new <| clone_expression(body)
        return nblk
    }
    let src = body as ExprBlock
    for (l in src.list) {
        nblk.list |> emplace_new <| clone_expression(l)
    }
    for (l in src.finalList) {
        nblk.finalList |> push(clone_expression(l))
    }
    return nblk
}

[macro_function]
def private is_bare_case_pattern(call : ExprCall?; arg : Expression?) : bool {
    //! ``Tags(nada)``: the call names a variant typedef and the argument
    //! is one of its cases without a value, so the name is the case,
    //! not a binding.
    return false if (length(call.arguments) != 1 || !(arg is ExprVar))
    let vt = compiling_program() |> find_unique_typedef(string(call.name))
    return false if (vt == null || vt.baseType != Type.tVariant)
    return is_bare_variant_case(vt, string((arg as ExprVar).name))
}

[macro_function]
def prepare_call_pattern(var call : ExprCall?; bind_bare : bool) : array<string> {
    //! A table pattern binds in its values, never its keys; ``match_expr`` and range bounds bind nothing.
    var names : array<string>
    if (is_call_to(call, "to_table_move", "builtin")) {
        for (kv in table_entries(call)) {
            names |> push_from(prepare_pattern((kv as ExprMakeTuple).values[1], bind_bare)) if (is_arrow_arm(kv))
        }
    } elif (!is_call_to(call, "match_expr", "match") && !is_range_call(call)) {
        for (a in call.arguments) {
            names |> push_from(prepare_pattern(a, bind_bare)) if (!is_bare_case_pattern(call, a))
        }
    }
    return <- names
}

[macro_function]
def prepare_variant_patterns(var mkv : ExprMakeVariant?; bind_bare : bool) : array<string> {
    //! A case with no value carries no sub-pattern to bind.
    var names : array<string>
    for (mf in mkv.variants) {
        names |> push_from(prepare_pattern(mf.value, bind_bare)) if (mf.value != null)
    }
    return <- names
}

[macro_function]
def prepare_sub_patterns(var pat : Expression?; bind_bare : bool) : array<string> {
    var names : array<string>
    if (bind_bare && is_view(pat)) {
        names <- prepare_pattern((pat as ExprMakeTuple).values[1], bind_bare)
    } elif (pat is ExprMakeTuple) {
        for (v in (pat as ExprMakeTuple).values) {
            names |> push_from(prepare_pattern(v, bind_bare))
        }
    } elif (pat is ExprMakeArray) {
        for (v in (pat as ExprMakeArray).values) {
            names |> push_from(prepare_pattern(v, bind_bare))
        }
    } elif (pat is ExprMakeStruct) {
        for (st in (pat as ExprMakeStruct).structs) {
            for (mf in *st) {
                names |> push_from(prepare_pattern(mf.value, bind_bare))
            }
        }
    } elif (pat is ExprMakeVariant) {
        names <- prepare_variant_patterns(pat as ExprMakeVariant, bind_bare)
    } elif (pat is ExprAsVariant) {
        names <- prepare_pattern((pat as ExprAsVariant).value, bind_bare)
    } elif (pat is ExprCall) {
        names <- prepare_call_pattern(pat as ExprCall, bind_bare)
    }
    return <- names
}

[macro_function]
def prepare_pattern(var pat : Expression?; bind_bare : bool) : array<string> {
    //! Before infer: rewrites pattern-level ``|`` into ``||`` (infer would const-fold ``1 | 2`` into ``3``); the names the pattern binds.
    var names : array<string>
    if (pat is ExprOp2) {
        var op2 = pat as ExprOp2
        if (op2.op == "|") {
            op2.op := "||"
        }
        names <- prepare_pattern(op2.left, bind_bare)
        names |> push_from(prepare_pattern(op2.right, bind_bare)) if (op2.op == "||" || (bind_bare && op2.op == "&"))
    } elif (pat is ExprVar) {
        let vname = string((pat as ExprVar).name)
        names |> push(vname) if (bind_bare && vname != "_")
    } elif (pat is ExprTag) {
        let tag = pat as ExprTag
        names |> push(string((tag.subexpr as ExprVar).name)) if (tag.name == "v" && tag.subexpr is ExprVar)
    } else {
        names <- prepare_sub_patterns(pat, bind_bare)
    }
    return <- names
}

class private MatchBindRenamer : AstVisitor {
    names : table<string>
    @do_not_delete adapter : VisitorAdapter?
    def hidden(var name : das_string) : void {
        let n = string(name)
        if (key_exists(names, n)) {
            name := n + MATCH_BIND_SUFFIX
        }
    }
    def override visitExprVar(var expr : ExprVar?) : Expression? {
        hidden(expr.name)
        return expr
    }
    def override visitExprAddr(var expr : ExprAddr?) : Expression? {
        hidden(expr.target)
        return expr
    }
    def override visitExprLet(var expr : ExprLet?) : Expression? {
        for (v in expr.variables) {
            hidden(v.name)
        }
        return expr
    }
    def override visitExprTag(var expr : ExprTag?) : Expression? {
        if (expr.subexpr != null && expr.subexpr is ExprVar) {
            hidden((expr.subexpr as ExprVar).name)
        }
        return expr
    }
    def override preVisitExprCallMacro(var expr : ExprCallMacro?) : void {
        //! Reification macros (``qmacro`` and friends) keep their arguments away from visitors; their ``$v(name)`` tags still read the bound name.
        for (a in expr.arguments) {
            visit(a, adapter)
        }
    }
}

[macro_function]
class private MatchShadowFinder : AstVisitor {
    //! Finds a declaration inside an arm - ``let``, a ``for`` iterator, a block or lambda argument - that reuses a name its pattern binds.
    names : table<string>
    found : bool
    def override visitExprLet(var expr : ExprLet?) : Expression? {
        for (v in expr.variables) {
            found ||= key_exists(names, string(v.name))
        }
        return expr
    }
    def override visitExprFor(var expr : ExprFor?) : Expression? {
        for (it in expr.iterators) {
            found ||= key_exists(names, string(it))
        }
        return expr
    }
    def override preVisitExprBlockArgument(blk : ExprBlock?; arg : VariablePtr; lastArg : bool) : void {
        found ||= key_exists(names, string(arg.name))
    }
}

[macro_function]
def hide_bound_names(arm : Expression?; var pattern : Expression?; bind_bare : bool) : void {
    //! Before infer: gives every name the arm binds a private spelling across the whole arm - qmacro tags included - so infer can not resolve (and const-fold) it as an outer variable of the same name. An arm that declares one of those names again keeps its spelling, so infer reports the shadowing as it does outside a match.
    let names <- prepare_pattern(pattern, bind_bare)
    var finder = new MatchShadowFinder()
    for (n in names) {
        finder.names |> insert(n) if (!ends_with(n, MATCH_BIND_SUFFIX))
    }
    if (!empty(finder.names)) {
        make_visitor(*finder) $(adapter) {
            visit(arm, adapter)
        }
    }
    let shadowed = finder.found
    var renamer = new MatchBindRenamer(names <- finder.names)
    unsafe {
        delete finder
    }
    if (!shadowed && !empty(renamer.names)) {
        make_visitor(*renamer) $(adapter) {
            renamer.adapter = adapter
            visit(arm, adapter)
            renamer.adapter = null
        }
    }
    unsafe {
        delete renamer
    }
}

struct private MatchSite {
    is_statement : bool
    returned : bool
    let_type : TypeDeclPtr
}

var private match_sites : table<uint64; MatchSite>
var private match_site_count = 0ul

[macro_function]
def private site_block(var call : ExprCallMacro?) : ExprBlock? {
    //! The arms block of a ``match`` / ``static_match`` call; its ``annotationData`` carries the call's site id.
    return null if ((call.name != "match" && call.name != "static_match") || empty(call.arguments))
    var last = call.arguments[length(call.arguments) - 1]
    return null if (!(last is ExprMakeBlock) || !((last as ExprMakeBlock)._block is ExprBlock))
    return (last as ExprMakeBlock)._block as ExprBlock
}

class private MatchSiteFinder : AstVisitor {
    //! Records where every ``match`` call of a function sits, in one walk: a block statement, a function-level ``return``, or a ``let`` with a declared type.
    block_depth : int
    statements : table<uint64>
    returns : table<uint64>
    let_types : table<uint64; TypeDeclPtr>
    def override preVisitExprBlockExpression(blk : ExprBlock?; expr : ExpressionPtr) : void {
        statements |> insert(intptr(expr))
    }
    def override preVisitExprMakeBlock(expr : ExprMakeBlock?) : void {
        block_depth ++
    }
    def override visitExprMakeBlock(var expr : ExprMakeBlock?) : Expression? {
        block_depth --
        return expr
    }
    def override preVisitExprReturn(expr : ExprReturn?) : void {
        returns |> insert(intptr(expr.subexpr)) if (block_depth == 0 && expr.subexpr != null)
    }
    def override preVisitExprLet(expr : ExprLet?) : void {
        for (v in expr.variables) {
            if (v.init != null && v._type != null && !v._type.isAuto) {
                let_types[intptr(v.init)] = clone_type(v._type)
            }
        }
    }
    def override preVisitExprCallMacro(var expr : ExprCallMacro?) : void {
        var blk = site_block(expr)
        return if (blk == null)
        if (blk.annotationData == 0ul) {
            match_site_count ++
            blk.annotationData = match_site_count
        }
        let key = intptr(expr)
        match_sites[blk.annotationData] = MatchSite(is_statement = key_exists(statements, key), returned = key_exists(returns, key), let_type = let_types?[key] ?? default<TypeDeclPtr>)
    }
}

struct private MatchParent {
    is_statement : bool
    value_type : TypeDeclPtr
}

[macro_function]
def match_parent(var expr : ExprCallMacro?) : MatchParent {
    //! Where the ``match`` call sits; ``value_type`` is ``auto`` unless the value's type is declared. One walk of the function records every match in it, so a function with many matches is walked once; the entry is dropped once read.
    var res = MatchParent(value_type = new TypeDecl(baseType = Type.autoinfer, at = expr.at))
    let blk = site_block(expr)
    return res if (expr.inFunction == null || blk == null)
    if (!key_exists(match_sites, blk.annotationData)) {
        var finder = new MatchSiteFinder()
        make_visitor(*finder) $(adapter) {
            visit(expr.inFunction, adapter)
        }
        unsafe {
            delete finder
        }
    }
    let id = blk.annotationData
    return res if (!key_exists(match_sites, id))
    var site <- match_sites |> get_value(id)
    match_sites |> erase(id)
    res.is_statement = site.is_statement
    let fn_result = expr.inFunction.result
    var declared = site.returned && fn_result != null && !fn_result.isAuto ? clone_type(fn_result) : site.let_type
    if (declared != null) {
        res.value_type = declared
        res.value_type.flags.constant = false
        res.value_type.flags.ref = false
    }
    return <- res
}

[macro_function]
def private bind_subject(var what : Expression?; idx : int) : Expression? {
    //! The ``let`` that evaluates the scrutinee once: a reference to an lvalue, otherwise the value copied or moved.
    let tname = make_unique_private_name("__`match`subject`{idx}", what.at)
    let lvalue = what._type.flags.ref || match_peel_r2v(what) is ExprVar
    var decl : Expression?
    if (lvalue && what._type.flags.constant) {
        decl = qmacro_expr() {
            let $i(tname) & = unsafe($e(what))
        }
    } elif (lvalue) {
        decl = qmacro_expr() {
            var $i(tname) & = unsafe($e(what))
        }
    } elif (what._type.canCopy) {
        decl = qmacro_expr() {
            let $i(tname) = $e(what)
        }
    } else {
        decl = qmacro_expr() {
            let $i(tname) <- $e(what)
        }
    }
    decl |> force_at(what.at)
    var init = (decl as ExprLet).variables[0].init
    init.genFlags.alwaysSafe = true
    init.genFlags.userSaidItsSafe = true
    return decl
}

[macro_function]
def private let_access(decl : Expression?) : Expression? {
    //! Reads the variable a ``let`` declares.
    var access = qmacro($i((decl as ExprLet).variables[0].name))
    access |> force_at(decl.at)
    return access
}

[macro_function]
def private drop_last_condition(var chain : Expression?) : Expression? {
    //! An exhaustive chain's last test is redundant: coverage proved every value reaches some arm, so the last arm becomes the final ``else`` and every path returns. That arm is guarded only when its guard completes complementary comparisons over its pattern (``guards_complete`` in the solver) - the one guard coverage counts as total.
    var node = chain as ExprIfThenElse
    return node.if_true if (node.if_false == null)
    while ((node.if_false as ExprIfThenElse).if_false != null) {
        node = node.if_false as ExprIfThenElse
    }
    node.if_false = (node.if_false as ExprIfThenElse).if_true
    return chain
}

[macro_function]
def private match_arm(var types : array<TypeDeclPtr>; var accesses : array<Expression?>;
                      pattern : Expression?; bind_names : bool) {
    //! Matches one arm's pattern: one result per side of an alternation whose sides bind the same names at different places, in order - or why it does not match.
    var results : array<MatchTo>
    var stack : array<table<uint64; int>>
    stack |> emplace(default<table<uint64; int>>)
    while (!empty(stack)) {
        var inscope forced <- stack |> back()
        stack |> pop()
        var to : MatchTo
        to.bind_names = bind_names
        to.forced := forced
        if (match_multi(types, accesses, pattern, to)) {
            results |> emplace(to)
        } elif (to.split != null) {
            let nsides = length(op_sides(to.split, string(to.split.op)))
            stack |> reserve(length(stack) + nsides)
            for (i in range(nsides)) {
                var inscope choice := forced
                choice[intptr(to.split)] = nsides - 1 - i
                stack |> emplace(choice)
            }
        } else {
            return <- move_err(MatchFailure(errors <- to.errors, hard = to.hard),
                               type<array<MatchTo>>)
        }
    }
    return <- move_ok(results, type<MatchFailure>)
}

[macro_function]
def private report_match_failure(prog : ProgramPtr; failure : MatchFailure; pattern : Expression?;
                                 typ : TypeDeclPtr) : void {
    for (e in failure.errors) {
        macro_error(prog, *e.at, e.msg)
    }
    if (empty(failure.errors)) {
        macro_error(prog, pattern.at, "pattern `{describe_pattern(pattern)}` does not match `{describe(typ)}`")
    }
}

[call_macro(name="match")]
class MatchMacro : AstCallMacro {
    //! Implements `match` macro.
    report_match_errors = true
    def override canVisitArgument(expr : ExprCallMacro?; argIndex : int) : bool =>
        !is_reporting_compilation_errors()
    def override canFoldReturnResult(expr : ExprCallMacro?) : bool => false
    def override preVisit(prog : ProgramPtr; mod : Module?; expr : ExprCallMacro?) : void {
        return if (length(expr.arguments) < 2)
        assume blk = expr.arguments[length(expr.arguments) - 1]
        return if (!(blk is ExprMakeBlock))
        var eblk = ((blk as ExprMakeBlock)._block as ExprBlock)
        for (ee in eblk.list) {
            if (ee is ExprIfThenElse) {
                (ee as ExprIfThenElse).if_flags.doNotFold = true
                hide_bound_names(ee, (ee as ExprIfThenElse).cond, false)
            } elif (is_arrow_arm(ee)) {
                add_probes((ee as ExprMakeTuple).values[0], expr)
                hide_bound_names(ee, (ee as ExprMakeTuple).values[0], true)
            }
        }
    }
    def add_arm_branch(var arm : Expression?; var to : MatchTo; as_value : bool; access : Expression?; var iff : Expression?) : Expression? {
        //! The if-chain with one matched arm (or one alternative of a split arm) in front of it; an unconditional first arm is the whole chain.
        let binds <- [for (dv, dn in keys(to.declarations), values(to.declarations)); bound_let(dv, dn); where to.bind_names && !key_exists(to.by_ref, dv)]
        var nblk = arm_body(arm, as_value, binds)
        apply_template(nblk) $(rules) {
            for (dv, dn in keys(to.declarations), values(to.declarations)) {
                rules |> replaceVariable(dv) <| clone_expression(dn) if (!to.bind_names || key_exists(to.by_ref, dv))
            }
            rules |> replaceVarTag("_") <| clone_expression(access)
        }
        return nblk if (iff == null && empty(to.conditions))
        var new_iff = new ExprIfThenElse(at = arm.at, cond = join_conditions(to.conditions, arm.at))
        new_iff.if_true = nblk
        new_iff.if_false = iff
        return new_iff
    }
    def report_coverage(prog : ProgramPtr; expr : ExprCallMacro?; eblk : ExprBlock?; var types : array<TypeDeclPtr>; var arm_patterns : array<Expression?>;
                        as_value, catch_all : bool) : Option<bool> {
        //! Reports unreachable arms (not for ``static_match``) and values
        //! an exhaustive match misses; none when it reported any, else
        //! whether the arms cover every value.
        var solved <- match_coverage(types, arm_patterns)
        if (solved is err) {
            let arm = (solved as err).arm
            let built = "the match coverage translation built guard fact of arm {arm}"
            macro_error(prog, expr.at, "internal error: {built} that the solver can not decide")
            return none(type<bool>)
        }
        var cov <- solved as ok
        if (report_match_errors) {
            for (ai in cov.unreachable) {
                macro_error(prog, eblk.list[ai].at, "unreachable arm: the arms before it already match everything it matches")
            }
            for (da in cov.dead_alternatives) {
                macro_error(prog, eblk.list[da.arm].at, "unreachable alternative `{da.what}`: an earlier arm already matches it")
            }
            return none(type<bool>) if (!all_reachable(cov))
        }
        if (!catch_all && !is_exhaustive(cov)
                && (as_value || (report_match_errors && cov.all_finite))) {
            let guard_note = (cov.has_guards
                ? " (a guarded arm covers nothing, unless arms with the same pattern guard by comparing the same two int, enum, string or bool values and cover every outcome)"
                : "")
            let fix = "add arms for them, or `_ => ...`{guard_note}"
            macro_error(prog, expr.at, (cov.missing is unnamed
                ? "match is not exhaustive: values no arm names are not matched; add a `_ => ...` arm{guard_note}"
                : "match is not exhaustive: no arm matches {(cov.missing as named).text}; {fix}"))
            return none(type<bool>)
        }
        return some(is_exhaustive(cov))
    }
    def assemble(var prefix : array<Expression?>; var iff : Expression?; as_value : bool; var parent : MatchParent; at : LineInfo) : Expression? {
        //! The match's code: the prefix, then the if-chain of the arms - inside an invoke when the match is a value.
        prefix |> emplace(iff)
        return qmacro($b(prefix)) if (!as_value)
        var res = qmacro(invoke($() : $t(parent.value_type) {
            $b(prefix)
        }))
        res |> force_at(at)
        return res
    }
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : Expression? {   // nolint:STYLE037 - exact-type `is` ladder over pattern node classes
        let nargs = length(expr.arguments)
        macro_verify(nargs >= 2, prog, expr.at, "expecting match (what) <| block")
        for (i in range(nargs - 1)) {
            assume what = expr.arguments[i]
            macro_verify(what._type != null && !what._type.isAutoOrAlias, prog, what.at, "match argument {what.describe()} failed to compile")
        }
        assume what = expr.arguments[0]
        assume blk = expr.arguments[nargs - 1]
        macro_verify(blk._type.isGoodBlockType, prog, expr.at, "match `block` argument did not resolve")
        macro_verify(blk is ExprMakeBlock, prog, expr.at, "match `block` argument must be immediate block declaration")
        var eblk = ((blk as ExprMakeBlock)._block as ExprBlock)
        macro_verify(empty(eblk.finalList), prog, expr.at, "match `block` argument can't have finally section")
        var arrows = 0
        for (ee in eblk.list) {
            if (ee is ExprIfThenElse) {
                let eite = ee as ExprIfThenElse
                macro_verify(eite.if_false == null, prog, expr.at, "match to `if` can't have `else` section")
            } elif (is_arrow_arm(ee)) {
                arrows ++
            } else {
                macro_error(prog, ee.at, "match `block` argument can only contain `pattern => body` arms, not {ee.__rtti}; an assignment body binds looser than `=>`, write `pattern => $ \{ a = b \}`")
                return null
            }
        }
        macro_verify(arrows == 0 || arrows == length(eblk.list), prog, expr.at, "match can't mix `if (pattern)` and `pattern => body` arms")
        macro_verify(nargs == 2 || arrows > 0, prog, expr.at, "match on several values needs `pattern => body` arms")
        var parent <- match_parent(expr)
        let as_value = arrows > 0 && !parent.is_statement
        var catch_all = false
        var iff : Expression?
        let eli = length(eblk.list)
        var any_errors = false
        var prefix : array<Expression?>
        var types <- [for (i in range(nargs - 1)); expr.arguments[i]._type]
        prefix |> push_from([for (i in range(nargs - 1)); bind_subject(expr.arguments[i], i)])
        var accesses <- [for (decl in prefix); let_access(decl)]
        let access = accesses[0]
        var arm_patterns : array<Expression?>
        arm_patterns |> resize(eli)
        for (ei in range(eli)) {
            {
                let arm_index = eli - ei - 1
                var arm = eblk.list[arm_index]
                var pattern = arrows > 0 ? (arm as ExprMakeTuple).values[0] : (arm as ExprIfThenElse).cond
                var arm_match <- match_arm(types, accesses, pattern, arrows > 0)
                if (is_ok(arm_match)) {
                    var results <- move_unwrap(arm_match)
                    arm_patterns[arm_index] = pattern
                    for (ri in range(length(results))) {
                        var to <- results[length(results) - 1 - ri]
                        catch_all ||= iff == null && empty(to.conditions)
                        prefix |> push_from(to.prefix)
                        iff = add_arm_branch(arm, to, as_value, access, iff)
                    }
                    continue
                }
                let failure <- move_unwrap_err(arm_match)
                if (report_match_errors || failure.hard) {
                    any_errors = true
                    report_match_failure(prog, failure, pattern, what._type)
                    break
                }
            }
        }
        return null if (any_errors)
        var exhaustive = false
        if (arrows > 0) {
            let covered = report_coverage(prog, expr, eblk, types, arm_patterns, as_value,
                catch_all)
            return null if (is_none(covered))
            exhaustive = unwrap(covered)
        }
        iff = exhaustive && !catch_all ? drop_last_condition(iff) : iff
        return assemble(prefix, iff, as_value, parent, expr.at)
    }
}

[call_macro(name="static_match")]
class StaticMatchMacro : MatchMacro {
    //! Implements `static_match` macro.
    override report_match_errors = false
}

[structure_macro(name="match_as_is")]
class MatchAsIs : AstStructureAnnotation {
    //! Implements `match_as_is` annotation.
    //! This annotation is used to mark that structure can be matched with different type via is and as machinery.
}

[structure_macro(name="match_copy")]
class MatchCopy : AstStructureAnnotation {
    //! Implements `match_copy` annotation.
    //! This annotation is used to mark that structure can be matched with different type via match_copy machinery.
}

def public match_type(anytype, anything) : void {
    //! Match by type. Inside a ``match`` arm, ``match_type(expr, Type)`` checks whether the
    //! matched value has the given type and decomposes ``expr`` against it.
    pass
}

def public match_expr(anything) : void {
    //! Match by expression equality. Inside a ``match`` arm, ``match_expr(expr)`` generates
    //! a condition ``value == expr``. Names bound earlier in the pattern are substituted before comparison.
    pass
}

[_macro]
def private setup {
    if (is_compiling_macros_in_module("match")) {
        compiling_module() |> add_keyword("match", false)
        compiling_module() |> add_keyword("static_match", false)
        compiling_module() |> add_keyword("match_type", true)
    }
}

[macro_function]
def private is_binder(p : Expression?) : bool =>
    p is ExprVar || (p is ExprTag && (p as ExprTag).name == "v")

[macro_function]
def private shape_part(var cell : Expression?) : Expression? {
    //! The destructuring side of a cell: ``n & Point(...)`` is
    //! ``Point(...)``; a binder or ``_`` is null (matches anything).
    var p = match_peel_r2v(cell)
    return null if (p == null || is_binder(p))
    if (p is ExprOp2 && (p as ExprOp2).op == "&") {
        var op2 = p as ExprOp2
        return shape_part(op2.right) if (is_binder(match_peel_r2v(op2.left)))
        return shape_part(op2.left) if (is_binder(match_peel_r2v(op2.right)))
    }
    return p
}

let private MATCH_NON_NULL = "non-null"

struct private PatternRow {
    arm : int
    @do_not_delete cells : array<Expression?>
}

[macro_function]
def private constant_key(p : Expression?) : string {
    if (p is ExprConstEnumeration) {
        let ce = p as ExprConstEnumeration
        return "{ce.enumType.name}.{ce.value}"
    }
    return p.__rtti |> starts_with("ExprConst") && !is_range_const(p) ? describe(p) : ""
}

[macro_function]
def private int_value(var e : Expression?) : Option<int64> {
    let p = match_peel_r2v(e)
    return some(int64((p as ExprConstInt).value)) if (p is ExprConstInt)
    return some(int64((p as ExprConstUInt).value)) if (p is ExprConstUInt)
    return some((p as ExprConstInt64).value) if (p is ExprConstInt64)
    return none(type<int64>)
}

[macro_function]
def private constant_span(var e : Expression?) : Option<range64> {
    //! The half-open span of integers a constant range - or a single
    //! integer constant - matches.
    var p = match_peel_r2v(e)
    if (p is ExprConstRange) {
        let r = (p as ExprConstRange).value
        return some(interval(int64(r.x), int64(r.y)))
    } elif (p is ExprConstURange) {
        let r = (p as ExprConstURange).value
        return some(interval(int64(r.x), int64(r.y)))
    } elif (p is ExprConstRange64) {
        return some((p as ExprConstRange64).value)
    } elif (is_range_call(p)) {
        let lo = int_value((p as ExprCall).arguments[0])
        let hi = int_value((p as ExprCall).arguments[1])
        return (is_some(lo) && is_some(hi)
            ? some(interval(unwrap(lo), unwrap(hi)))
            : none(type<range64>))
    }
    let v = int_value(p)
    return is_some(v) ? some(interval(unwrap(v), unwrap(v) + 1l)) : none(type<range64>)
}

[macro_function]
def private variant_name(typ : TypeDeclPtr) : string =>
    empty(typ.alias) ? "variant" : string(typ.alias)

[macro_function]
def private variant_key(typ : TypeDeclPtr; alt : string) : string {
    //! The key spells the arm as a pattern: a case with no value is its
    //! bare name.
    let bare = is_bare_variant_case(typ, alt)
    return bare ? "{variant_name(typ)}({alt})" : "{variant_name(typ)}({alt} = _)"
}

[macro_function]
def private is_struct_of(typ : TypeDeclPtr; p : Expression?) : bool {
    //! ``p`` is a one-element struct pattern of exactly ``typ``.
    return false if (typ == null || !typ.isStructure || !(p is ExprMakeStruct))
    let ms = p as ExprMakeStruct
    return (length(ms.structs) == 1 && ms.makeType != null && ms.makeType.isStructure
        && is_same_type(typ, ms.makeType, RefMatters.no, ConstMatters.no, TemporaryMatters.no))
}

[macro_function]
def private is_irrefutable(typ : TypeDeclPtr; var pat : Expression?) : bool {
    //! Irrefutable: the pattern can not fail on any value of ``typ`` (on
    //! a pointer, any non-null one) - ``x``, ``_``, ``(a, _)``,
    //! ``Point(x = a, y = _)``. Such an arm covers its whole column.
    var p = match_peel_r2v(pat)
    return true if (is_binder(p))
    if (p is ExprOp2 && (p as ExprOp2).op == "&") {
        var op2 = p as ExprOp2
        return is_irrefutable(typ, op2.left) && is_irrefutable(typ, op2.right)
    }
    if (p is ExprMakeTuple) {
        for (v in (p as ExprMakeTuple).values) {
            return false if (!is_rest(v) && !is_irrefutable(null, v))
        }
        return true
    }
    return false if (typ == null || !is_struct_of(typ.isPointer ? typ.firstType : typ, p))
    for (mf in *(p as ExprMakeStruct).structs[0]) {
        return false if (!is_irrefutable(null, mf.value))
    }
    return true
}

[macro_function]
def private classify_cell(typ : TypeDeclPtr; var pat : Expression?) : SolverCell {
    //! What one pattern covers of one column: everything, named values,
    //! or values the analysis can't name.
    var p = match_peel_r2v(pat)
    return <- SolverCell(any = true) if (is_binder(p))
    if (p is ExprOp2) {
        var op2 = p as ExprOp2
        if (op2.op == "||") {
            var l <- classify_cell(typ, op2.left)
            var r <- classify_cell(typ, op2.right)
            l.any ||= r.any
            l.opaque ||= r.opaque
            l.keys |> push_from(r.keys)
            l.spans |> push_from(r.spans)
            return <- l
        }
        return <- SolverCell(all_of <- [classify_cell(typ, op2.left),
                                        classify_cell(typ, op2.right)]) if (op2.op == "&")
        return <- SolverCell(opaque = true)
    }
    let span = constant_span(p)
    return <- SolverCell(spans <- [unwrap(span)]) if (is_some(span))
    let key = constant_key(p)
    return <- SolverCell(keys <- [key]) if (!empty(key))
    if (typ != null && typ.isVariant && p is ExprMakeVariant
            && length((p as ExprMakeVariant).variants) == 1) {
        assume alt = (p as ExprMakeVariant).variants[0]
        let irrefutable = alt.value == null || is_irrefutable(null, alt.value)
        return <- SolverCell(keys <- [variant_key(typ, string(alt.name))]) if (irrefutable)
    }
    if (typ != null && typ.isVariant && p is ExprAsVariant
            && is_irrefutable(null, (p as ExprAsVariant).value)) {
        return <- SolverCell(keys <- [variant_key(typ, string((p as ExprAsVariant).name))])
    }
    if (is_variant_call(typ, p) && (length((p as ExprCall).arguments) == 0
            || is_irrefutable(null, (p as ExprCall).arguments[0]))) {
        return <- SolverCell(keys <- [variant_key(typ, variant_call_name(p as ExprCall))])
    }
    return <- SolverCell(opaque = true) if (!is_irrefutable(typ, p))
    return <- SolverCell(keys <- [MATCH_NON_NULL]) if (typ != null && typ.isPointer)
    return <- SolverCell(any = true)
}

[macro_function]
def private finite_domain(typ : TypeDeclPtr; name : string) : SolverColumn {
    //! The column of a value of ``typ``: an enum, bool, variant or struct
    //! pointer has a finite domain.
    if (typ != null && typ.isEnum && typ.enumType != null) {
        return <- SolverColumn(name = name,
            domain <- some([for (e in typ.enumType.list); "{typ.enumType.name}.{e.name}"]))
    } elif (typ != null && typ.baseType == Type.tBool) {
        return <- SolverColumn(name = name, domain <- some(["true", "false"]))
    } elif (typ != null && typ.isVariant) {
        return <- SolverColumn(name = name,
            domain <- some([for (n in typ.argNames); variant_key(typ, string(n))]))
    } elif (typ != null && typ.isPointer && typ.firstType != null && typ.firstType.isStructure) {
        return <- SolverColumn(name = name, domain <- some(["null", MATCH_NON_NULL]))
    }
    return <- SolverColumn(name = name)
}

[macro_function]
def private pattern_part(var pat : Expression?) : Expression? {
    //! The pattern of an arm without its top-level ``&&`` guard.
    var p = match_peel_r2v(pat)
    while (p is ExprOp2 && (p as ExprOp2).op == "&&") {
        p = match_peel_r2v((p as ExprOp2).left)
    }
    return p
}

[macro_function]
def private is_guarded(var pat : Expression?) : bool {
    let p = match_peel_r2v(pat)
    return p is ExprOp2 && (p as ExprOp2).op == "&&"
}

[macro_function]
def private alternatives_of(var cell : Expression?) : array<Expression?> {
    //! A cell's top-level ``|`` alternatives, each without a binding
    //! ``n &``; null for one that matches anything.
    return <- [for (a in op_sides(shape_part(cell), "||")); shape_part(a)]
}

[macro_function]
def private column_parts(var typ : TypeDeclPtr) : array<tuple<name : string; typ : TypeDeclPtr>> {
    //! The parts a tuple or struct column splits into; none for any other
    //! type.
    var parts : array<tuple<name : string; typ : TypeDeclPtr>>
    if (typ != null && typ.baseType == Type.tTuple) {
        parts <- [for (t, i in typ.argTypes, count()); (name = "_{i}", typ = t)]
    } elif (typ != null && typ.isStructure && !typ.isPointer && typ.structType != null) {
        parts <- [for (f in typ.structType.fields); (name = string(f.name), typ = f._type)]
    }
    return <- parts
}

[macro_function]
def private splits(typ : TypeDeclPtr; alt : Expression?) : bool {
    //! The cell spells the whole value part by part: a struct pattern of
    //! exactly the column type, or a full tuple.
    return true if (alt == null || is_struct_of(typ, alt))
    return false if (!(alt is ExprMakeTuple) || typ.baseType != Type.tTuple
        || length((alt as ExprMakeTuple).values) != length(typ.argTypes))
    return !has_value([for (v in (alt as ExprMakeTuple).values); is_rest(v)], true)
}

[macro_function]
def private part_of(var alt : Expression?; idx : int; name : string) : Expression? {
    return null if (alt == null)
    return (alt as ExprMakeTuple).values[idx] if (alt is ExprMakeTuple)
    for (mf in *(alt as ExprMakeStruct).structs[0]) {
        return mf.value if (mf.name == name)
    }
    return null
}

[macro_function]
def private split_column(var types : array<TypeDeclPtr>; var labels : array<string>;
                         var rows : array<PatternRow>; c : int) : bool {
    //! Splits column ``c`` into its parts when every arm spells it part
    //! by part; an alternative becomes one row each.
    var parts <- column_parts(types[c])
    return false if (empty(parts))
    var alts <- [for (r in rows); alternatives_of(r.cells[c])]
    for (ra in alts) {
        return false if (has_value([for (a in ra); splits(types[c], a)], false))
    }
    var split : array<PatternRow>
    split |> reserve(length(rows))
    for (r, ra in rows, alts) {
        for (a in ra) {
            var nr <- PatternRow(arm = r.arm, cells := r.cells)
            nr.cells |> erase(c)
            nr.cells |> reserve(length(nr.cells) + length(parts))
            for (p, i in parts, count()) {
                nr.cells |> push(part_of(a, i, p.name), c + i)
            }
            split |> emplace(nr)
        }
    }
    delete rows
    rows <- split
    let parent = labels[c]
    types |> erase(c)
    labels |> erase(c)
    for (p, i in parts, count()) {
        types |> push(p.typ, c + i)
        labels |> push(empty(parent) ? p.name : "{parent}.{p.name}", c + i)
    }
    return true
}

[macro_function]
def private pattern_rows(var types : array<TypeDeclPtr>;
                         var patterns : array<Expression?>) : array<PatternRow> {
    //! One row of cells per arm, per top-level alternative of a
    //! several-value match; a dropped arm has none.
    var rows : array<PatternRow>
    rows |> reserve(length(patterns))
    for (pat, ai in patterns, count()) {
        continue if (pat == null)
        var part = pattern_part(pat)
        var alts <- length(types) > 1 ? alternatives_of(part) : [part]
        for (a in alts) {
            var r <- PatternRow(arm = ai)
            if (length(types) > 1 && a != null && a is ExprMakeTuple
                    && length((a as ExprMakeTuple).values) == length(types)) {
                r.cells <- [for (v in (a as ExprMakeTuple).values); v]
            } else {
                r.cells <- [for (_t in types); a]
            }
            rows |> emplace(r)
        }
    }
    return <- rows
}

[macro_function]
def private is_ordered_type(typ : TypeDeclPtr) : bool {
    //! Comparisons over these types are total: exactly one of ``<``,
    //! ``==``, ``>`` holds. Floats are not (NaN).
    return typ != null && (typ.isEnum || typ.isInteger || typ.baseType == Type.tString)
}

[macro_function]
def private operand_type(var e : Expression?;
                         var names : table<string; TypeDeclPtr>) : TypeDeclPtr {
    //! The type of a guard operand: a name the pattern binds at a column,
    //! or an already typed variable or constant.
    var x = match_peel_r2v(e)
    return null if (x == null || !(x is ExprVar || x.__rtti |> starts_with("ExprConst")))
    if (x is ExprVar) {
        let n = string((x as ExprVar).name)
        return names[n] if (names |> key_exists(n))
    }
    return x._type
}

def private value_number(var values : table<string; int>; text : string) : int {
    //! The solver's number for an operand: the same spelling is the same
    //! value in every arm.
    values |> insert(text, length(values)) if (!key_exists(values, text))
    return values?[text] ?? -1
}

[macro_function]
def private plain_guard_fact(var g : Expression?; var names : table<string; TypeDeclPtr>;
                             var values : table<string; int>) : Option<SolverFact> {
    //! A comparison of two ordered operands, or one bool operand, as a
    //! solver fact; none when it is anything else.
    if (g is ExprOp2) {
        var op2 = g as ExprOp2
        let ops <- { "<" => SolverCompare.less, "<=" => SolverCompare.less_equal,
            "==" => SolverCompare.equal, "!=" => SolverCompare.not_equal,
            ">=" => SolverCompare.greater_equal, ">" => SolverCompare.greater }
        if (key_exists(ops, string(op2.op)) && is_ordered_type(operand_type(op2.left, names))
                && is_ordered_type(operand_type(op2.right, names))) {
            let left = SolverTerm(value = value_number(values, describe(match_peel_r2v(op2.left))))
            let right = SolverTerm(
                value = value_number(values, describe(match_peel_r2v(op2.right))))
            return <- some(SolverFact(node = SolverFactNode(compare = (
                op = ops?[string(op2.op)] ?? SolverCompare.equal, left = left, right = right))))
        }
    }
    let gt = operand_type(g, names)
    if (gt != null && gt.baseType == Type.tBool) {
        let truth = SolverTerm(value = value_number(values, describe(g)))
        return <- some(SolverFact(node = SolverFactNode(truth = truth)))
    }
    return <- none(type<SolverFact>)
}

[macro_function]
def private guard_fact(var guard : Expression?; var names : table<string; TypeDeclPtr>;
                       var values : table<string; int>) : Option<SolverFact> {
    //! A single comparison or bool test, possibly under ``!``, as a
    //! solver fact.
    var g = match_peel_r2v(guard)
    let negated = g is ExprOp1 && (g as ExprOp1).op == "!"
    var fact <- plain_guard_fact(negated ? match_peel_r2v((g as ExprOp1).subexpr) : g,
                                 names, values)
    return <- fact if (!negated || fact is none)
    var inner <- fact as some
    return <- some(SolverFact(node <- SolverFactNode(none_of <- [ <- inner])))
}

[macro_function]
def private arm_guard(var pat : Expression?; var types : array<TypeDeclPtr>;
                      var values : table<string; int>) : SolverGuard {
    //! The solver's guard for one arm: none, a fact for a single
    //! comparison or bool test, else opaque.
    return <- SolverGuard(unguarded) if (pat == null || !is_guarded(pat))
    var p = match_peel_r2v(pat)
    return <- SolverGuard(opaque) if (is_guarded((p as ExprOp2).left))
    var names <- bound_column_types(types, pattern_part(p))
    var found <- guard_fact((p as ExprOp2).right, names, values)
    return <- SolverGuard(opaque) if (found is none)
    return <- SolverGuard(fact <- found as some)
}

[macro_function]
def private bound_column_types(var columns : array<TypeDeclPtr>;
                               var pat : Expression?) : table<string; TypeDeclPtr> {
    //! Names the pattern binds directly at a column, with that column's
    //! type; a single tuple column binds per element.
    var names : table<string; TypeDeclPtr>
    var p = match_peel_r2v(pat)
    if (length(columns) == 1 && p is ExprVar) {
        names[string((p as ExprVar).name)] = columns[0]
    }
    let per_element = length(columns) == 1 && columns[0].baseType == Type.tTuple
    var cols <- per_element ? [for (t in columns[0].argTypes); t] : [for (t in columns); t]
    return <- names if (!(p is ExprMakeTuple)
        || length((p as ExprMakeTuple).values) != length(cols))
    var vars <- [for (v in (p as ExprMakeTuple).values); match_peel_r2v(v)]
    return <- {for (v, col in vars, cols); string((v as ExprVar).name) => col; where v is ExprVar}
}

[macro_function]
def private is_rest(p : Expression const?) : bool {
    let x = match_peel_r2v(p)
    return x is ExprTag && (x as ExprTag).name == "..."
}

[macro_function]
def private op_sides(var e : Expression?; op : string) : array<Expression?> {
    //! The operands of a chain of one binary operator, left to right.
    return <- [e] if (e == null || !(e is ExprOp2) || (e as ExprOp2).op != op)
    var sides <- op_sides((e as ExprOp2).left, op)
    sides |> push_from(op_sides((e as ExprOp2).right, op))
    return <- sides
}

[macro_function]
def private is_range_call(pat : Expression?) : bool => (pat is ExprCall
    && (pat as ExprCall).name == "interval" && length((pat as ExprCall).arguments) == 2)

[macro_function]
def private variant_call_name(call : ExprCall?) : string {
    //! The name ``i(n)`` was written with - a call that resolved
    //! to a function (``some`` from ``daslib/option``) is mangled.
    return string(call.name) if (call.func == null)
    return string(call.func.fromGeneric != null ? call.func.fromGeneric.name : call.func.name)
}

[macro_function]
def private is_variant_call(typ : TypeDeclPtr; pat : Expression?) : bool {
    //! ``i(n)`` against a variant with an alternative ``i``, even with
    //! a function ``i`` in scope; ``nada()`` for an alternative without
    //! a value.
    if (typ == null || !typ.isVariant || !(pat is ExprCall)) return false
    let call = pat as ExprCall
    let name = variant_call_name(call)
    let nargs = length(call.arguments)
    return (nargs <= 1 && get_field_type(typ, name, false) != null
            && (nargs == 0) == is_bare_variant_case(typ, name))
}

[macro_function]
def private is_range_const(pat : Expression?) : bool => (pat is ExprConstRange
    || pat is ExprConstURange || pat is ExprConstRange64 || pat is ExprConstURange64)

[macro_function]
def private match_coverage(var types : array<TypeDeclPtr>;
                           var patterns : array<Expression?>
                           ) : Result<SolverCoverage; SolverUnsupported> {
    //! ``solve_coverage`` over match patterns: one column per value
    //! (struct and tuple columns split into their parts), one arm per
    //! pattern in source order, null for an arm that was dropped.
    var parts := types
    var labels <- [for (_t in types); ""]
    var rows <- pattern_rows(types, patterns)
    var c = 0
    while (c < length(parts)) {
        c += split_column(parts, labels, rows, c) ? 0 : 1
    }
    let columns <- [for (t, l in parts, labels); finite_domain(t, l)]
    var arms : array<SolverArm>
    arms |> reserve(length(patterns))
    var inscope values : table<string; int>
    var inscope arm_rows : array<array<int>>
    arm_rows |> resize(length(patterns))
    for (r, ri in rows, count()) {
        arm_rows[r.arm] |> push(ri)
    }
    for (pat, ai in patterns, count()) {
        var cells <- [for (ri in arm_rows[ai]);
            [for (cell, ci in rows[ri].cells, count());
                cell == null ? SolverCell(any = true) : classify_cell(parts[ci], cell)]]
        var guard <- arm_guard(pat, types, values)
        arms |> emplace(SolverArm(rows <- cells, guard <- guard))
    }
    return <- solve_coverage(columns, arms)
}
