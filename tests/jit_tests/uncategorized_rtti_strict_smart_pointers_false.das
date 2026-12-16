options gen2
options strict_smart_pointers = false
options rtti

require dastest/testing_boost
require daslib/rtti
require daslib/ast
require daslib/ast_boost

def take_it(t : auto(TT)) {
    let tt = typeinfo typename(type<TT>)
    feint("name is {tt}\n")
}

def test_typeinfo {
    take_it(type<int>)
    take_it(type<int?>)
    take_it(type<array<int>>)
}

class Foo {
    a : int
}

def public class_info_stub(cl) : StructInfo const? {
    // this is a copy of rtti::class_info
    static_if (typeinfo is_pointer(cl)) {
        if (cl == null) {
            return null
        }
        static_if (typeinfo is_class(*cl)) {
            unsafe {
                return reinterpret<StructInfo const?>((reinterpret<TypeInfo const?>((*cl).__rtti)).structType)
            }
        } else {
            concept_assert(false, "not a pointer to a class")
            return null
        }
    } static_elif (typeinfo is_class(cl)) {
        unsafe {
            return reinterpret<StructInfo const?>((reinterpret<TypeInfo const?>(cl.__rtti)).structType)
        }
    } static_elif (typeinfo is_lambda(cl)) {
        unsafe {
            var l = addr<int8 ??>(cl)
            if (l == null) {
                return null
            }
            var pti = reinterpret<TypeInfo const ??>(l[0] - 16)
            return (*pti).structType
        }
    } else {
        concept_assert(false, "this type does not have class info. its not a class or a lambda with options rtti")
        return null
    }
}


def test_rtti : StructInfo const? {
    var f = new Foo()
    return class_info_stub(f)
}

[sideeffects]
def test_ast_typedecl => <- typeinfo ast_typedecl(type<int const>)

[sideeffects]
def test_quote => quote(a + 1)

[test(description = "typeinfo reports the expected type names, no-JIT flags and ast_typedecl descriptions, and quote hands out its expression")]
def test_type_info(t : T?) {
    t |> run("typeinfo") @(t : T?) {
        test_typeinfo()
        t |> success(!jit_enabled() || is_jit_function(@@ < (a : int) : void > take_it))
        t |> success(!jit_enabled() || is_jit_function(@@ < (a : int?) : void > take_it))
        t |> success(!jit_enabled() || is_jit_function(@@ < (a : array<int>) : void > take_it))
        t |> success(!jit_enabled() || is_jit_function(@@test_typeinfo))
    }
    t |> run("typeinfo nojits") @(t : T?) {
        t |> success(!jit_enabled() || is_jit_function(@@test_rtti))
        feint("rtti = {test_rtti()}\n")
    }
    t |> run("typeinfo ast_typedecl") @(t : T?) {
        ast_gc_guard() {
            t |> success(!jit_enabled() || is_jit_function(@@test_ast_typedecl))
            var ccc <- test_ast_typedecl()
            t |> equal(ccc.baseType, Type.tInt)
            t |> equal(ccc.flags.constant, true)
            t |> equal("int const", ccc |> describe)
        }
    }
    t |> run("quote") @(t : T?) {
        ast_gc_guard() {
            t |> success(!jit_enabled() || is_jit_function(@@test_quote))
            for (_ in range(2)) {
                var expr = test_quote()
                t |> success(expr is ExprOp2, "quote hands out the + node")
                let op2 = expr as ExprOp2
                t |> success(op2.left is ExprVar, "left side is the variable")
                t |> success(op2.right is ExprConstInt, "right side is the constant")
                t |> equal((op2.right as ExprConstInt).value, 1)
            }
        }
    }
}
