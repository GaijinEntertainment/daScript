options gen2
options indenting = 4
options strict_smart_pointers

module apply shared private

//! Compile-time field reflection for structs, tuples, and variants.
//!
//! ``apply`` runs a block once for each field of the value. It binds
//! the field name (a compile-time constant) and the field value, and
//! for a struct also the field annotations: as run-time RTTI values,
//! or as constant marks that ``static_if`` folds on.
//! A block with no ``return`` is pasted into the caller once per
//! field, with no helper function and no per-field invoke, so a hot
//! field walk (serialization, UI binding, reflection) pays no
//! dispatch. The value is evaluated once, and ``field`` is a
//! reference to the field.
//! A block that uses ``return`` to skip a field is invoked once per
//! field, and the ``return`` ends that field.
//! ``apply_imm`` is a struct-only sibling that always pastes its
//! block, so its block may not use ``return``. There ``field`` is
//! the expression ``value.field`` itself, with no local: each read
//! of ``field`` evaluates the value again.
//! ``apply_inline`` always pastes as well, and there a ``return``
//! leaves the caller.

require daslib/ast
require daslib/ast_boost
require daslib/templates_boost
require daslib/macro_boost
require math

// Split a field count into argument-count-limited subranges — a struct/tuple/variant with more fields
// than DAS_MAX_FUNCTION_ARGUMENTS gets several generated helpers, one per subrange (invoke fallback only).
[macro_function]
def for_each_subrange(total : int; blk : block<(r : range) : void>) {
    let MAX_FIELD_BLOCKS_PER_HELPER = DAS_MAX_FUNCTION_ARGUMENTS - 2
    var i = 0
    while (i < total) {
        let fromI = i
        let toI = min(i + MAX_FIELD_BLOCKS_PER_HELPER, total)
        blk |> invoke(range(fromI, toI))
        i = toI
    }
}

[macro_function]
def private field_rtti_annotations(fld : FieldDeclaration) : ExpressionPtr {
    var rttiAnnValues : array<tuple<name : string; data : RttiValue>>
    rttiAnnValues |> reserve(length(fld.annotation))
    for (ann in fld.annotation) {
        var value : tuple<name : string; data : RttiValue>
        value.name = string(ann.name)
        if (ann.basicType == Type.tString) {
            value.data = RttiValue(tString = string(ann.sValue))
        } elif (ann.basicType == Type.tInt) {
            value.data = RttiValue(tInt = ann.iValue)
        } elif (ann.basicType == Type.tInt64) {
            value.data = RttiValue(tInt64 = ann.lValue)
        } elif (ann.basicType == Type.tUInt64) {
            value.data = RttiValue(tUInt64 = ann.ulValue)
        } elif (ann.basicType == Type.tFloat) {
            value.data = RttiValue(tFloat = ann.fValue)
        } elif (ann.basicType == Type.tBool) {
            value.data = RttiValue(tBool = ann.bValue)
        }
        rttiAnnValues |> emplace(value)
    }
    return qmacro($v(rttiAnnValues))
}

struct private ApplyShape {
    //! Where the block's arguments sit after ``name``: one field
    //! reference per applied value, then the optional run-time
    //! annotation bag, then the constant marks.
    ok : bool
    macroName : string
    valueCount : int
    hasAnnotationList : bool
    firstMark : int
}

[macro_function]
def private mark_zero(bt : Type) : RttiValue {
    return RttiValue(tBool = false) if (bt == Type.tBool)
    return RttiValue(tString = "") if (bt == Type.tString)
    return RttiValue(tInt = 0) if (bt == Type.tInt)
    return RttiValue(tFloat = 0.0) if (bt == Type.tFloat)
    return RttiValue(tInt64 = 0l) if (bt == Type.tInt64)
    return RttiValue(tUInt64 = 0ul) if (bt == Type.tUInt64)
    return RttiValue_nothing()
}

[macro_function]
def private is_untyped(t : TypeDeclPtr) : bool => t == null || t.baseType == Type.autoinfer

[macro_function]
def private is_annotation_list(t : TypeDeclPtr) : bool {
    return true if (is_untyped(t))
    return false if (t.baseType != Type.tArray || t.firstType == null)
    assume row = t.firstType
    return false if (row.baseType != Type.tTuple || length(row.argTypes) != 2
        || length(row.argNames) != 2)
    return (row.argNames[0] == "name" && row.argTypes[0].baseType == Type.tString
        && row.argNames[1] == "data" && row.argTypes[1].alias == "RttiValue")
}

[macro_function]
def private is_mark_type(t : TypeDeclPtr) : bool
    => t != null && !(mark_zero(t.baseType) is nothing)

[macro_function]
def private mark_of(arg : VariablePtr) : tuple<isHasQuery : bool; annotationName : string> {
    let has = find_arg(arg.annotation, "has")
    return (isHasQuery = true, annotationName = has as tString) if (has is tString)
    return (isHasQuery = !(has is nothing), annotationName = string(arg.name))
}

[macro_function]
def private apply_shape(prog : ProgramPtr; expr : ExprCallMacro?; isStruct : bool;
                        macroName : string) : ApplyShape {
    var shape = ApplyShape(valueCount = length(expr.arguments) - 1, macroName = macroName)
    let blk = expr.arguments[shape.valueCount]
    if (!(blk is ExprMakeBlock) || !((blk as ExprMakeBlock)._block is ExprBlock)) {
        macro_error(prog, expr.at, "{macroName}: expecting make block, i.e. $(..)")
        return shape
    }
    let eb = (blk as ExprMakeBlock)._block as ExprBlock
    let nargs = length(eb.arguments)
    shape.firstMark = 1 + shape.valueCount
    if (nargs < shape.firstMark) {
        macro_error(prog, expr.at, "{macroName}: expecting a block with a name and one field "
            + "argument per value, i.e. $(name, field)")
        return shape
    }
    if (nargs > shape.firstMark && is_annotation_list(eb.arguments[shape.firstMark]._type)) {
        shape.hasAnnotationList = true
        shape.firstMark++
    }
    if (nargs > 1 + shape.valueCount && !isStruct) {
        let extra = eb.arguments[1 + shape.valueCount]
        macro_error(prog, extra.at, "{macroName}: the block argument {extra.name} reads field "
            + "annotations, and only a struct has them")
        return shape
    }
    for (i in range(shape.firstMark, nargs)) {
        assume arg = eb.arguments[i]
        if (!is_mark_type(arg._type)) {
            macro_error(prog, arg.at, "{macroName}: the mark {arg.name} must be a bool, string, "
                + "int, int64, uint64 or float, not {describe(arg._type)}")
            return shape
        }
        if (mark_of(arg).isHasQuery && arg._type.baseType != Type.tBool) {
            macro_error(prog, arg.at, "{macroName}: @has {arg.name} says whether the field has "
                + "the annotation, so it must be a bool")
            return shape
        }
    }
    shape.ok = true
    return shape
}

[macro_function]
def private mark_expr(v : RttiValue; at : LineInfo) : ExpressionPtr {
    return new ExprConstBool(at = at, value = v as tBool) if (v is tBool)
    return new ExprConstString(at = at, value := v as tString) if (v is tString)
    return new ExprConstInt(at = at, value = v as tInt) if (v is tInt)
    return new ExprConstFloat(at = at, value = v as tFloat) if (v is tFloat)
    return new ExprConstInt64(at = at, value = v as tInt64) if (v is tInt64)
    return new ExprConstUInt64(at = at, value = v as tUInt64)
}

[macro_function]
def private mark_const(prog : ProgramPtr; macroName : string; fld : FieldDeclaration;
                       arg : VariablePtr) : ExpressionPtr {
    let mark = mark_of(arg)
    let found = find_arg(fld.annotation, mark.annotationName)
    return new ExprConstBool(at = arg.at, value = !(found is nothing)) if (mark.isHasQuery)
    let zero = mark_zero(arg._type.baseType)
    let readsSameType = variant_index(found) == variant_index(zero)
    return mark_expr(found, arg.at) if (readsSameType)
    let isBare = found is tBool && (found as tBool)
    if (!(found is nothing) && !isBare) {
        macro_sticky_error(prog, arg.at, "{macroName}: the block reads the annotation "
            + "@{mark.annotationName} of the field {fld.name} as {describe(arg._type)}, "
            + "and the field gives it another type")
    }
    return mark_expr(zero, arg.at)
}

[macro_function]
def private mark_assume(prog : ProgramPtr; macroName : string; fld : FieldDeclaration;
                        arg : VariablePtr; at : LineInfo) : ExpressionPtr
    => new ExprAssume(at = at, alias := arg.name,
        subexpr <- mark_const(prog, macroName, fld, arg))

[macro_function]
def private mark_assumes(prog : ProgramPtr; fld : FieldDeclaration; blk : ExpressionPtr;
                         shape : ApplyShape) : array<ExpressionPtr> {
    let eb = (blk as ExprMakeBlock)._block as ExprBlock
    return <- [for (i in range(shape.firstMark, length(eb.arguments)));
        mark_assume(prog, shape.macroName, fld, eb.arguments[i], blk.at)]
}

[macro_function, arch(at="ARCHITECTURE_APPLY.md#apply")]
def private bound_let(name : string; var init : ExpressionPtr; valueType : TypeDeclPtr;
                      isRef : bool; isConst : bool; at : LineInfo) : ExpressionPtr {
    var vtype = clone_type(valueType)
    vtype.flags.ref = isRef
    if (isConst) {
        vtype.flags.constant = true
    }
    if (isRef) {
        init.genFlags.alwaysSafe = true
    }
    var vlet = new ExprLet(at = at, atInit = at)
    vlet.genFlags.alwaysSafe = true
    vlet.variables |> emplace_new() <| new Variable(at = at,
        name := name,
        _type <- vtype,
        init <- init,
        flags = VariableFlags.can_shadow | VariableFlags.generated | VariableFlags.capture_as_ref)
    return vlet
}

[macro_function]
def private field_let(name : string; var access : ExpressionPtr; fieldType : TypeDeclPtr;
                      isConst : bool; at : LineInfo) : ExpressionPtr
    => bound_let(name, access, fieldType, true, isConst, at)

struct private FieldBind {
    name : string
    fieldType : TypeDeclPtr
    access : ExpressionPtr
    isConst : bool
    otherAccess : ExpressionPtr
    otherIsConst : bool
    annExpr : ExpressionPtr
    bagIndex : int
    @do_not_delete marks : array<ExpressionPtr>
    keepReturn : bool
}

[macro_function, arch(at="ARCHITECTURE_APPLY.md#apply")]
def private inline_apply_field(var bind : FieldBind; blk : ExpressionPtr) : ExpressionPtr {
    var res = clone_expression(blk)
    var imb = res as ExprMakeBlock
    var rblk = imb._block as ExprBlock
    var prelude : array<ExpressionPtr>
    prelude |> push(field_let(string(rblk.arguments[1].name), bind.access, bind.fieldType,
        bind.isConst, blk.at))
    if (bind.otherAccess != null) {
        prelude |> push(field_let(string(rblk.arguments[2].name), bind.otherAccess,
            bind.fieldType, bind.otherIsConst, blk.at))
    }
    prelude |> push(new ExprAssume(at = blk.at, alias := rblk.arguments[0].name,
        subexpr <- new ExprConstString(at = blk.at, value := bind.name)))
    if (bind.annExpr != null) {
        assume bag = rblk.arguments[bind.bagIndex]
        prelude |> push(new ExprAssume(at = blk.at, alias := bag.name, subexpr <- bind.annExpr))
    }
    prelude |> push_from(bind.marks)
    for (p, i in prelude, count()) {
        rblk.list |> emplace(p, i)
    }
    while (!empty(rblk.arguments)) {
        rblk.arguments |> erase(0)
    }
    if (bind.keepReturn) {
        rblk.blockFlags.isClosure = false
        rblk.genFlags.generated = true
    }
    return imb._block
}

[macro_function]
def generateApplyVisitStruct(stype : TypeDeclPtr; frange : range; fnname : string; at : LineInfo;
                             var names : array<string>; hasAnnotationList : bool) {
    assert(stype.baseType == Type.tStructure)
    let nfields = frange.y - frange.x
    var selfT = clone_type(stype)
    selfT.flags |= TypeDeclFlags.isExplicit | TypeDeclFlags.explicitConst
    var blkList : array<ExpressionPtr>
    var func_args : array<VariablePtr>
    names |> reserve(nfields)
    blkList |> reserve(nfields)
    for (fldi in frange) {
        {
            let fld & = unsafe(stype.structType.fields[fldi])
            names |> push(string(fld.name))
            if (hasAnnotationList) {
                var annExpr = field_rtti_annotations(fld)
                blkList |> push(qmacro(invoke($i("__arg_{fld.name}"), _`_self.$f(fld.name), $e(annExpr))))
            } else {
                blkList |> push(qmacro(invoke($i("__arg_{fld.name}"), _`_self.$f(fld.name))))
            }
            var argT = new TypeDecl(baseType = Type.tBlock, at = at)
            var fldT = clone_type(fld._type)
            if (stype.flags.constant) {
                fldT.flags.constant = true
            }
            if (!fldT.isRefType) {
                fldT.flags.ref = true
            }
            emplace(argT.argTypes, fldT)
            if (hasAnnotationList) {
                argT.argTypes |> emplace_new <| qmacro_type(type<array<tuple<name : string; data : RttiValue>>>)
            }
            argT.firstType = new TypeDecl(baseType = Type.tVoid, at = at)
            argT.flags = TypeDeclFlags.constant
            func_args |> emplace_new <| new Variable(name := "__arg_{fld.name}", _type <- argT)
        }
    }
    var fn = qmacro_function(fnname) $ [unused_argument(_`_self)] (_`_self : $t(selfT); $a(func_args)) {
        $b(blkList)
    }
    fn.flags.privateFunction = true
    compiling_module() |> add_function(fn)
}

[macro_function]
def generateApplyVisitStruct(stype : TypeDeclPtr; fnname : string; at : LineInfo;
                             hasAnnotationList : bool) : array<string> {
    var names : array<string>
    for_each_subrange(length(stype.structType.fields)) $(frange) {
        generateApplyVisitStruct(stype, frange, "{fnname}`{frange.x}`{frange.y}", at, names,
            hasAnnotationList)
    }
    return <- names
}

[macro_function]
def generateApplyVisitTuple(stype : TypeDeclPtr; frange : range; fnname : string; at : LineInfo; var names : array<string>) {
    assert(stype.baseType == Type.tTuple)
    let nfields = frange.y - frange.x
    var selfT = clone_type(stype)
    selfT.flags |= TypeDeclFlags.isExplicit | TypeDeclFlags.explicitConst
    var blkList : array<ExpressionPtr>
    var func_args : array<VariablePtr>
    names |> reserve(nfields)
    blkList |> reserve(nfields)
    for (fldi in frange) {
        {
            assume flda = stype.argTypes[fldi]
            if (flda.baseType == Type.tVoid) {
                names |> push("")
                continue
            }
            let fldname = length(stype.argNames) == length(stype.argTypes) ? string(stype.argNames[fldi]) : "_{fldi}"
            names |> push(fldname)
            blkList |> push(qmacro(invoke($i("__arg_{fldname}"), _`_self.$f(fldname))))
            var argT = new TypeDecl(baseType = Type.tBlock, at = at)
            var fldT = clone_type(flda)
            if (stype.flags.constant) {
                fldT.flags.constant = true
            }
            if (!fldT.isRefType) {
                fldT.flags.ref = true
            }
            emplace(argT.argTypes, fldT)
            argT.firstType = new TypeDecl(baseType = Type.tVoid, at = at)
            argT.flags = TypeDeclFlags.constant
            func_args |> emplace_new <| new Variable(name := "__arg_{fldname}", _type <- argT)
        }
    }
    var fn = qmacro_function(fnname) $ [unused_argument(_`_self)] (_`_self : $t(selfT); $a(func_args)) {
        $b(blkList)
    }
    fn.flags.privateFunction = true
    compiling_module() |> add_function(fn)
}

[macro_function]
def generateApplyVisitTuple(stype : TypeDeclPtr; fnname : string; at : LineInfo) : array<string> {
    var names : array<string>
    for_each_subrange(length(stype.argTypes)) $(frange) {
        generateApplyVisitTuple(stype, frange, "{fnname}`{frange.x}`{frange.y}", at, names)
    }
    return <- names
}

[macro_function]
def generateApplyVisitVariant(stype : TypeDeclPtr; frange : range; fnname : string; at : LineInfo; var names : array<string>) {
    assert(stype.baseType == Type.tVariant)
    let nfields = frange.y - frange.x
    var selfT = clone_type(stype)
    selfT.flags |= TypeDeclFlags.isExplicit | TypeDeclFlags.explicitConst
    var blkList : array<ExpressionPtr>
    var func_args : array<VariablePtr>
    names |> reserve(nfields)
    blkList |> reserve(nfields)
    for (fldi in frange) {
        {
            assume flda = stype.argTypes[fldi]
            if (flda.baseType == Type.tVoid) {
                names |> push("")
                continue
            }
            let fldname = length(stype.argNames) == length(stype.argTypes) ? string(stype.argNames[fldi]) : "_{fldi}"
            names |> push(fldname)
            var vexpr = qmacro_block() {
                if (variant_index(_`_self) == $v(fldi)) {
                    invoke($i("__arg_{fldname}"), _`_self as $f(fldname))
                    return
                }
            }
            blkList |> emplace(vexpr)
            var argT = new TypeDecl(baseType = Type.tBlock, at = at)
            var fldT = clone_type(flda)
            if (stype.flags.constant) {
                fldT.flags.constant = true
            }
            if (!fldT.isRefType) {
                fldT.flags.ref = true
            }
            emplace(argT.argTypes, fldT)
            argT.firstType = new TypeDecl(baseType = Type.tVoid, at = at)
            argT.flags = TypeDeclFlags.constant
            func_args |> emplace_new <| new Variable(name := "__arg_{fldname}", _type <- argT)
        }
    }
    var fn = qmacro_function(fnname) $ [unused_argument(_`_self)] (_`_self : $t(selfT); $a(func_args)) {
        $b(blkList)
    }
    fn.flags.privateFunction = true
    compiling_module() |> add_function(fn)
}

[macro_function]
def generateApplyVisitVariant(stype : TypeDeclPtr; fnname : string; at : LineInfo) : array<string> {
    var names : array<string>
    for_each_subrange(length(stype.argTypes)) $(frange) {
        generateApplyVisitVariant(stype, frange, "{fnname}`{frange.x}`{frange.y}", at, names)
    }
    return <- names
}

[macro_function]
def clone_block_with_name(name : string; blk : ExpressionPtr; var marks : array<ExpressionPtr>) {
    macro_verify(blk is ExprMakeBlock, this_program(), blk.at, "expecting make block, i.e. $(..)")
    var res = clone_expression(blk)
    var imb = res as ExprMakeBlock
    var rblk = imb._block as ExprBlock
    macro_verify(rblk != null, this_program(), blk.at, "expecting block")
    var eassume = new ExprAssume(at = blk.at,
        alias := rblk.arguments[0].name,
        subexpr <- new ExprConstString(at = blk.at, value := name)
    )
    rblk.arguments |> erase(0)
    for (m in marks) {
        rblk.arguments |> erase(length(rblk.arguments) - 1)
        rblk.list |> emplace(m, 0)
    }
    rblk.list |> emplace(eassume, 0)
    return <- res
}

[macro]
class FindEscapingReturn : AstVisitor {
    found : bool
    def override preVisitExprReturn(expr : ExprReturn?) : void {
        found = true
    }
    def override canVisitMakeBlockBody(expr : ExprMakeBlock?) : bool => false
}

[macro_function]
def private apply_block_inline_safe(blk : ExpressionPtr) : bool {
    if (!(blk is ExprMakeBlock)) {
        return true
    }
    var astVisitor = new FindEscapingReturn()
    make_visitor(*astVisitor) $(adapter) {
        visit((blk as ExprMakeBlock)._block, adapter)
    }
    let escaping = astVisitor.found
    unsafe {
        delete astVisitor
    }
    return !escaping
}

[arch(at="ARCHITECTURE_APPLY.md#apply")]
def private is_block_argument(expr : ExprCallMacro?; argIndex : int) : bool =>
    argIndex == length(expr.arguments) - 1

[call_macro(name = "apply")]
class ApplyMacro : AstCallMacro {
    //!@nolint
    //! Visits every field of a struct, tuple, or variant with a
    //! per-field block. The block is ``$(name, field)`` — ``name`` is
    //! the field-name string (a compile-time constant, so
    //! ``static_if (name == "...")`` folds) and ``field`` is a
    //! reference to the field value (read or mutate; writes propagate
    //! to the source). A struct may add an ``annotations`` param
    //! after the field arguments, with no type or with the type
    //! ``array<tuple<name:string; data:RttiValue>>``: that list per
    //! field. A block that skips a field with ``return`` takes it
    //! with no type. A variant runs only its active arm, and a case
    //! declared without a value runs nothing.
    //!
    //! For a struct, a typed argument after these is a mark: it is
    //! bound to the field annotation of its name as a constant, so
    //! ``static_if`` folds on it - ``$(name, field; always : bool;
    //! blk : string)``. The type is ``bool``, ``string``, ``int``,
    //! ``int64``, ``uint64`` or ``float``. A field without the
    //! annotation gives the type default, and so does a bare
    //! annotation read as a value; any other type mismatch is a
    //! compile error. ``@has = "rows" numbered : bool`` says whether
    //! the field has the annotation ``rows``, bare or valued; a bare
    //! ``@has`` takes the argument's own name.
    //!
    //! ``apply(value, other, block)`` walks two values of one struct
    //! type, and the block is ``$(name, field, otherField)``. Its
    //! block may not use ``return``.
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr =>
        apply_visit(prog, expr, false)

    def override canVisitArgument(expr : ExprCallMacro?; argIndex : int) : bool =>
        !is_block_argument(expr, argIndex)
}

[call_macro(name = "apply_inline")]
class ApplyInlineMacro : AstCallMacro {
    //!@nolint
    //! ``apply`` with the block always pasted in place, once per
    //! field: ``return``, ``break`` and ``continue`` in it belong to
    //! the code around the call, so ``return`` leaves the function.
    //! In ``apply`` a ``return`` only ends the block for one field.
    //! The block arguments, the marks and the two-value form are
    //! those of ``apply``.
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr =>
        apply_visit(prog, expr, true)

    def override canVisitArgument(expr : ExprCallMacro?; argIndex : int) : bool =>
        !is_block_argument(expr, argIndex)
}

[macro_function]
def private apply_visit(prog : ProgramPtr; var expr : ExprCallMacro?;
                        keepReturn : bool) : ExpressionPtr {
    let macroName = keepReturn ? "apply_inline" : "apply"
    macro_verify(length(expr.arguments) == 2 || length(expr.arguments) == 3, prog, expr.at,
        "expecting {macroName}(value, block) or {macroName}(value, other, block)")
    if (expr.arguments[0]._type == null) {
        return null
    }
    var argT = clone_type(expr.arguments[0]._type)
    macro_verify(argT.baseType == Type.tStructure || argT.baseType == Type.tTuple || argT.baseType == Type.tVariant,
        prog, expr.at, "can only {macroName} to {describe(expr.arguments[0]._type)}")
    let shape = apply_shape(prog, expr, argT.baseType == Type.tStructure, macroName)
    return null if (!shape.ok)
    let blk = expr.arguments[shape.valueCount]
    if (shape.valueCount == 2) {
        let otherT = expr.arguments[1]._type
        return null if (otherT == null)
        macro_verify(argT.baseType == Type.tStructure && otherT.baseType == Type.tStructure
            && otherT.structType == argT.structType, prog, expr.at,
            "{macroName} over two values needs two values of one struct type, "
            + "not {describe(argT)} and {describe(otherT)}")
        macro_verify(keepReturn || apply_block_inline_safe(blk), prog, expr.at,
            "apply over two values can't use 'return' to skip a field")
    }
    if (keepReturn || apply_block_inline_safe(blk)) {
        return inline_apply(prog, expr, argT, shape, keepReturn)
    } else {
        return invoke_apply(prog, expr, argT, shape)
    }
}

[macro_function]
def private returns_reference(expr : ExpressionPtr) : bool {
    return false if (!(expr is ExprCall))
    let fn = (expr as ExprCall).func
    return fn != null && fn.result.flags.ref
}

[macro_function, arch(at="ARCHITECTURE_APPLY.md#apply")]
def private value_let(var arg : ExpressionPtr; name : string; at : LineInfo) : ExpressionPtr {
    var peeled = peel_ref2value(arg)
    let isRef = peeled != null && (peeled is ExprVar || peeled is ExprField
        || peeled is ExprSafeField || peeled is ExprAt || peeled is ExprSafeAt
        || peeled is ExprSwizzle || peeled is ExprPtr2Ref || returns_reference(peeled))
    return bound_let(name, clone_expression(peeled), arg._type, isRef, false, at)
}

[macro_function]
def private inline_apply(prog : ProgramPtr; var expr : ExprCallMacro?; argT : TypeDeclPtr;
                         shape : ApplyShape; keepReturn : bool) : ExpressionPtr {
    let selfIsConst = argT.flags.constant
    let selfName = "__apply_self`{expr.at.line}`{expr.at.column}"
    let otherName = "__apply_other`{expr.at.line}`{expr.at.column}"
    let blk = expr.arguments[shape.valueCount]
    var outer = new ExprBlock(at = expr.at)
    var selfLet = value_let(expr.arguments[0], selfName, expr.at)
    outer.list |> emplace(selfLet)
    if (shape.valueCount == 2) {
        var otherLet = value_let(expr.arguments[1], otherName, expr.at)
        outer.list |> emplace(otherLet)
    }
    if (argT.baseType == Type.tStructure) {
        let st = expr.arguments[0]._type.structType
        for (fld in st.fields) {
            let fname = string(fld.name)
            var bind = FieldBind(name = fname, fieldType = clone_type(fld._type),
                access = qmacro($i(selfName).$f(fname)),
                isConst = selfIsConst || fld._type.flags.constant, keepReturn = keepReturn)
            if (shape.valueCount == 2) {
                bind.otherAccess = qmacro($i(otherName).$f(fname))
                bind.otherIsConst = (expr.arguments[1]._type.flags.constant
                    || fld._type.flags.constant)
            }
            if (shape.hasAnnotationList) {
                bind.annExpr = field_rtti_annotations(fld)
                bind.bagIndex = shape.firstMark - 1
            }
            bind.marks <- mark_assumes(prog, fld, blk, shape)
            var scope = inline_apply_field(bind, blk)
            outer.list |> emplace(scope)
        }
    } elif (argT.baseType == Type.tTuple) {
        let tt = expr.arguments[0]._type
        for (fldi in range(length(tt.argTypes))) {
            let fname = length(tt.argNames) == length(tt.argTypes) ? string(tt.argNames[fldi]) : "_{fldi}"
            var bind = FieldBind(name = fname, fieldType = clone_type(tt.argTypes[fldi]),
                access = qmacro($i(selfName).$f(fname)),
                isConst = selfIsConst || tt.argTypes[fldi].flags.constant, keepReturn = keepReturn)
            var scope = inline_apply_field(bind, blk)
            outer.list |> emplace(scope)
        }
    } else {
        let vt = expr.arguments[0]._type
        let nfields = length(vt.argTypes)
        var chain : ExpressionPtr
        for (ri in range(nfields)) {
            let fldi = nfields - 1 - ri
            continue if (vt.argTypes[fldi].baseType == Type.tVoid)
            let fname = length(vt.argNames) == length(vt.argTypes) ? string(vt.argNames[fldi]) : "_{fldi}"
            var bind = FieldBind(name = fname, fieldType = clone_type(vt.argTypes[fldi]),
                access = qmacro($i(selfName) as $f(fname)),
                isConst = selfIsConst || vt.argTypes[fldi].flags.constant, keepReturn = keepReturn)
            var armScope = inline_apply_field(bind, blk)
            var cond = qmacro(variant_index($i(selfName)) == $v(fldi))
            chain = new ExprIfThenElse(at = expr.at, cond <- cond, if_true <- armScope, if_false <- chain)
        }
        if (chain != null) {
            outer.list |> emplace(chain)
        }
    }
    return outer
}

[macro_function]
def private invoke_apply(prog : ProgramPtr; var expr : ExprCallMacro?; argT : TypeDeclPtr;
                         shape : ApplyShape) : ExpressionPtr {
    var callName : string
    var nfields : int
    var names : array<string>
    if (argT.baseType == Type.tStructure) {
        callName = "apply`struct`{argT.structType.name}`{expr.at.line}`{expr.at.column}"
        nfields = argT.structType.fields |> length
        names <- generateApplyVisitStruct(  // nolint:PERF030 - fresh target, one of three fills
            expr.arguments[0]._type, callName, expr.at, shape.hasAnnotationList)
    } elif (argT.baseType == Type.tTuple) {
        callName = "apply`tuple`{expr.arguments[0]._type.get_mnh}`{expr.at.line}`{expr.at.column}"
        nfields = length(argT.argTypes)
        names <- generateApplyVisitTuple(  // nolint:PERF030 - fresh target, one of three fills
            expr.arguments[0]._type, callName, expr.at)
    } else {
        callName = "apply`variant`{expr.arguments[0]._type.get_mnh}`{expr.at.line}`{expr.at.column}"
        nfields = length(argT.argTypes)
        names <- generateApplyVisitVariant(  // nolint:PERF030 - fresh target, one of three fills
            expr.arguments[0]._type, callName, expr.at)
    }
    var calls : array<ExpressionPtr>
    for_each_subrange(nfields) $(frange) {
        var call = new ExprCall(name := "_::{callName}`{frange.x}`{frange.y}", at = expr.at)
        emplace_new(call.arguments, clone_expression(expr.arguments[0]))
        for (idx in frange) {
            continue if (empty(names[idx]))
            var marks <- (argT.baseType == Type.tStructure
                ? mark_assumes(prog, argT.structType.fields[idx], expr.arguments[1], shape)
                : array<ExpressionPtr>())
            emplace_new(call.arguments, clone_block_with_name(names[idx], expr.arguments[1], marks))
        }
        calls |> emplace(call)
    }
    if (length(calls) == 1) {
        return <- calls[0]
    }
    var callblock = new ExprBlock(at = expr.at)
    unsafe {
        callblock.list := calls
    }
    return <- callblock
}

[macro_function]
def private inline_apply_imm_field(fldname : string; var fieldAccess : ExpressionPtr;
                                   var annExpr : ExpressionPtr; var marks : array<ExpressionPtr>;
                                   blk : ExpressionPtr) : ExpressionPtr {
    var res = clone_expression(blk)
    var imb = res as ExprMakeBlock
    var rblk = imb._block as ExprBlock
    for (m in marks) {
        rblk.list |> emplace(m, 0)
    }
    if (annExpr != null) {
        var aAnn = new ExprAssume(at = blk.at, alias := rblk.arguments[2].name, subexpr <- annExpr)
        rblk.list |> emplace(aAnn, 0)
    }
    var aField = new ExprAssume(at = blk.at, alias := rblk.arguments[1].name, subexpr <- fieldAccess)
    rblk.list |> emplace(aField, 0)
    var aName = new ExprAssume(at = blk.at, alias := rblk.arguments[0].name,
        subexpr <- new ExprConstString(at = blk.at, value := fldname))
    rblk.list |> emplace(aName, 0)
    while (!empty(rblk.arguments)) {
        rblk.arguments |> erase(0)
    }
    return imb._block
}

[call_macro(name = "apply_imm")]
class ApplyImmMacro : AstCallMacro {
    //! Struct-only sibling of ``apply`` that always pastes its block,
    //! with ``field`` as the expression ``value.field``. Each read of
    //! ``field`` evaluates the value, and a lambda that reads it copies.
    def override canVisitArgument(expr : ExprCallMacro?; argIndex : int) : bool =>
        !is_block_argument(expr, argIndex)

    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        macro_verify(expr.arguments |> length == 2, prog, expr.at, "expecting apply_imm(value, block)")
        if (expr.arguments[0]._type == null) {
            return null
        }
        let argT = clone_type(expr.arguments[0]._type)
        macro_verify(argT.baseType == Type.tStructure, prog, expr.at, "apply_imm supports struct only")
        macro_verify(expr.arguments[1] is ExprMakeBlock, prog, expr.at, "expecting make block, i.e. $(..)")
        macro_verify(apply_block_inline_safe(expr.arguments[1]), prog, expr.at,
            "apply_imm can't inline a block that uses 'return' to skip a field — use apply instead")
        let shape = apply_shape(prog, expr, true, "apply_imm")
        return null if (!shape.ok)
        let st = expr.arguments[0]._type.structType
        var scopes : array<ExpressionPtr>
        scopes |> reserve(length(st.fields))
        for (fld in st.fields) {
            let fname = string(fld.name)
            var fieldAccess = qmacro($e(expr.arguments[0]).$f(fname))
            var annExpr : ExpressionPtr
            if (shape.hasAnnotationList) {
                annExpr = field_rtti_annotations(fld)
            }
            var marks <- mark_assumes(prog, fld, expr.arguments[1], shape)
            scopes |> push(inline_apply_imm_field(fname, fieldAccess, annExpr, marks,
                expr.arguments[1]))
        }
        var outer = new ExprBlock(at = expr.at)
        unsafe {
            outer.list := scopes
        }
        return outer
    }
}
