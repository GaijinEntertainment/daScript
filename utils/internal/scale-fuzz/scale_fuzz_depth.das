options gen2
options indenting = 4

module scale_fuzz_depth private

require daslib/ast
require daslib/ast_boost
require strings

typedef SlotBlock = block<(var slot : ExpressionPtr&) : void>

def private leaf(e : ExpressionPtr) : bool {
    return (e is ExprVar || e is ExprAddr || e is ExprFakeContext || e is ExprFakeLineInfo
        || e is ExprTypeInfo || starts_with(e.__rtti, "ExprConst"))
}

def private unary_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprRef2Value) {
        invoke(blk, (e as ExprRef2Value).subexpr)
    } elif (e is ExprRef2Ptr) {
        invoke(blk, (e as ExprRef2Ptr).subexpr)
    } elif (e is ExprPtr2Ref) {
        invoke(blk, (e as ExprPtr2Ref).subexpr)
    } elif (e is ExprOp1) {
        invoke(blk, (e as ExprOp1).subexpr)
    } elif (e is ExprCast) {
        invoke(blk, (e as ExprCast).subexpr)
    } elif (e is ExprAscend) {
        invoke(blk, (e as ExprAscend).subexpr)
    } elif (e is ExprSwizzle) {
        invoke(blk, (e as ExprSwizzle).value)
    } else {
        return false
    }
    return true
}

def private field_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprField) {
        invoke(blk, (e as ExprField).value)
    } elif (e is ExprSafeField) {
        invoke(blk, (e as ExprSafeField).value)
    } elif (e is ExprIsVariant) {
        invoke(blk, (e as ExprIsVariant).value)
    } elif (e is ExprAsVariant) {
        invoke(blk, (e as ExprAsVariant).value)
    } elif (e is ExprSafeAsVariant) {
        invoke(blk, (e as ExprSafeAsVariant).value)
    } elif (e is ExprAt) {
        invoke(blk, (e as ExprAt).subexpr)
        invoke(blk, (e as ExprAt).index)
    } elif (e is ExprSafeAt) {
        invoke(blk, (e as ExprSafeAt).subexpr)
        invoke(blk, (e as ExprSafeAt).index)
    } elif (e is ExprNullCoalescing) {
        invoke(blk, (e as ExprNullCoalescing).subexpr)
        invoke(blk, (e as ExprNullCoalescing).defaultValue)
    } else {
        return false
    }
    return true
}

def private operator_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprOp2) {
        invoke(blk, (e as ExprOp2).left)
        invoke(blk, (e as ExprOp2).right)
    } elif (e is ExprOp3) {
        invoke(blk, (e as ExprOp3).subexpr)
        invoke(blk, (e as ExprOp3).left)
        invoke(blk, (e as ExprOp3).right)
    } elif (e is ExprIfThenElse) {
        invoke(blk, (e as ExprIfThenElse).cond)
        invoke(blk, (e as ExprIfThenElse).if_true)
        invoke(blk, (e as ExprIfThenElse).if_false)
    } else {
        return false
    }
    return true
}

def private args_slots(var args : dasvector`ptr`Expression; blk : SlotBlock) {
    for (a in args) {
        invoke(blk, a)
    }
}

def private call_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprCall) {
        args_slots((e as ExprCall).arguments, blk)
    } elif (e is ExprInvoke) {
        args_slots((e as ExprInvoke).arguments, blk)
    } elif (e is ExprNew) {
        args_slots((e as ExprNew).arguments, blk)
    } elif (e is ExprFind) {
        args_slots((e as ExprFind).arguments, blk)
    } elif (e is ExprKeyExists) {
        args_slots((e as ExprKeyExists).arguments, blk)
    } elif (e is ExprErase) {
        args_slots((e as ExprErase).arguments, blk)
    } elif (e is ExprSetInsert) {
        args_slots((e as ExprSetInsert).arguments, blk)
    } elif (e is ExprStringBuilder) {
        args_slots((e as ExprStringBuilder).elements, blk)
    } else {
        return false
    }
    return true
}

def private make_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprMakeArray) {
        args_slots((e as ExprMakeArray).values, blk)
    } elif (e is ExprMakeTuple) {
        args_slots((e as ExprMakeTuple).values, blk)
    } elif (e is ExprMakeStruct) {
        for (s in (e as ExprMakeStruct).structs) {
            for (fd in *s) {
                invoke(blk, fd.value)
            }
        }
    } elif (e is ExprMakeVariant) {
        for (fd in (e as ExprMakeVariant).variants) {
            invoke(blk, fd.value)
        }
    } else {
        return false
    }
    return true
}

def private value_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    return (unary_slots(e, blk) || field_slots(e, blk) || operator_slots(e, blk)
        || call_slots(e, blk) || make_slots(e, blk))
}

def private assign_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprCopy) {
        invoke(blk, (e as ExprCopy).left)
        invoke(blk, (e as ExprCopy).right)
    } elif (e is ExprMove) {
        invoke(blk, (e as ExprMove).left)
        invoke(blk, (e as ExprMove).right)
    } elif (e is ExprClone) {
        invoke(blk, (e as ExprClone).left)
        invoke(blk, (e as ExprClone).right)
    } elif (e is ExprLet) {
        for (v in (e as ExprLet).variables) {
            invoke(blk, v.init)
        }
    } else {
        return false
    }
    return true
}

def private flow_slots(var e : ExpressionPtr; blk : SlotBlock) : bool {
    if (e is ExprBlock) {
        args_slots((e as ExprBlock).list, blk)
        args_slots((e as ExprBlock).finalList, blk)
    } elif (e is ExprWhile) {
        invoke(blk, (e as ExprWhile).cond)
        invoke(blk, (e as ExprWhile).body)
    } elif (e is ExprFor) {
        args_slots((e as ExprFor).sources, blk)
        invoke(blk, (e as ExprFor).body)
    } elif (e is ExprWith) {
        invoke(blk, (e as ExprWith)._with)
        invoke(blk, (e as ExprWith).body)
    } elif (e is ExprTryCatch) {
        invoke(blk, (e as ExprTryCatch).try_block)
        invoke(blk, (e as ExprTryCatch).catch_block)
    } else {
        return false
    }
    return true
}

def private statement_slots(var e : ExpressionPtr; blk : SlotBlock) {
    if (assign_slots(e, blk) || flow_slots(e, blk)) {
        return
    } elif (e is ExprUnsafe) {
        invoke(blk, (e as ExprUnsafe).body)
    } elif (e is ExprReturn) {
        invoke(blk, (e as ExprReturn).subexpr)
    } elif (e is ExprMakeBlock) {
        invoke(blk, (e as ExprMakeBlock)._block)
    } elif (e is ExprAssert) {
        args_slots((e as ExprAssert).arguments, blk)
    }
}

def private with_slots(var e : ExpressionPtr; blk : SlotBlock) {
    if (!value_slots(e, blk)) {
        statement_slots(e, blk)
    }
}

def private kids(var e : ExpressionPtr) : array<ExpressionPtr> {
    var res : array<ExpressionPtr>
    with_slots(e) $(var slot) {
        res |> push(slot)
    }
    return <- res
}

def private set_kid(var e : ExpressionPtr; index : int; var value : ExpressionPtr) {
    var i = 0
    with_slots(e) $(var slot) {
        if (i == index) {
            slot = value
        }
        i++
    }
}

def private plain_type(t : TypeDeclPtr) : bool => t != null && !t.isVoid && !t.isAuto && !t.isAlias

def private value_tree(var e : ExpressionPtr) : bool {
    return true if (e == null || leaf(e))
    var ks : array<ExpressionPtr>
    let known = value_slots(e) $(var slot) {
        ks |> push(slot)
    }
    return false if (!known)
    for (k in ks) {
        return false if (!value_tree(k))
    }
    return true
}

def private callee(var e : ExpressionPtr) : FunctionPtr {
    return (e as ExprCall).func if (e is ExprCall)
    return (e as ExprOp1).func if (e is ExprOp1)
    return (e as ExprOp2).func if (e is ExprOp2)
    return (e as ExprOp3).func if (e is ExprOp3)
    return null
}

def private slot_takes_value(var parent : ExpressionPtr; index : int) : bool {
    let fn = callee(parent)
    return (fn != null && index < length(fn.arguments) && fn.arguments[index]._type != null
        && !fn.arguments[index]._type.isRef && !fn.arguments[index]._type.isRefType)
}

def private fits_hole(root, hole : ExpressionPtr; by_value : bool) : bool {
    return (plain_type(hole._type) && (root._type.isRef || !hole._type.isRef || by_value)
        && is_same_type(root._type, hole._type, false, false, true, false))
}

def private find_hole(var root : ExpressionPtr; var path : array<int>) : bool {
    var queue : array<tuple<e : ExpressionPtr; path : array<int>>>
    queue |> emplace((e = root, path = array<int>()))
    var head = 0
    while (head < length(queue)) {
        var e = queue[head].e
        let parent = head
        head++
        for (k, i in kids(e), count()) {
            continue if (k == null)
            var kp := queue[parent].path
            kp |> push(i)
            if (fits_hole(root, k, slot_takes_value(e, i))) {
                path := kp
                return true
            }
            queue |> emplace((e = k, path <- kp))
        }
    }
    return false
}

def private candidate(var e : ExpressionPtr) : bool =>
    !leaf(e) && e.at.column < 1000u && plain_type(e._type) && value_tree(e)

def private replace_at(var node : ExpressionPtr; path : array<int>; depth : int;
                       var value : ExpressionPtr) : ExpressionPtr {
    return value if (depth == length(path))
    var ks <- kids(node)
    set_kid(node, path[depth], replace_at(ks[path[depth]], path, depth + 1, value))
    return node
}

def private nest(var e : ExpressionPtr; copies : int; var grown : int&) : ExpressionPtr {
    return e if (e == null)
    var path : array<int>
    var orig : ExpressionPtr
    if (candidate(e) && find_hole(e, path)) {
        orig = clone_expression(e)
    }
    var ks <- kids(e)
    for (k, i in ks, count()) {
        if (k != null) {
            set_kid(e, i, nest(k, copies, grown))
        }
    }
    return e if (orig == null)
    var res = e
    for (_k in range(copies)) {
        res = replace_at(clone_expression(orig), path, 0, res)
    }
    grown++
    return res
}

def public nest_expressions(var func : FunctionPtr; copies : int) : int {
    return 0 if (func.flags.init || func.flags.shutdown)
    var grown = 0
    func.body = nest(func.body, copies, grown)
    if (grown > 0) {
        func.not_inferred()
    }
    return grown
}
