options gen2
options indenting = 4
options strict_smart_pointers = true

module class_boost shared private

//! Class method macro.
//!
//! Provides ``[class_method]`` and ``[explicit_const_class_method]`` annotations
//! that transform static functions into class methods by automatically injecting
//! a ``self`` argument and wrapping the body in ``with (self)``.

require daslib/ast_boost

require daslib/templates_boost

[function_macro(name="class_method")]
class ClassMethodMacro : AstFunctionAnnotation {
    //! Turns a static method into a class method by adding a ``self`` argument
    //! of the class type as the first argument, and wrapping the function body
    //! in ``with (self) { ... }``. Applied via ``[class_method]`` annotation.
    explicitConstClassMethod : bool = false
    def override apply(var func : FunctionPtr; var group : ModuleGroup; var args : AnnotationArgumentList; var errors : das_string) : bool {
        if (func.classParent == null) {
            errors := "class_method can be applied only to class methods"
            return false
        }
        if (!func.moreFlags.isStaticClassMethod) {
            errors := "class_method can be applied only to static class methods"
            return false
        }
        var tt = new TypeDecl(at = func.at, baseType = Type.tStructure, structType = func.classParent)
        if (explicitConstClassMethod) {
            tt.flags.explicitConst = true
        }
        if (func.moreFlags.isConstClassMethod) {
            tt.flags.constant = true
        }
        var vv <- qmacro_variable("self", type<$t(tt)>)
        emplace(func.arguments, vv, 0)
        func.body = qmacro_block() {
            with (self) {
                $e(func.body)
            }
        }
        return true
    }
    def override isAppliedToGeneric : bool => true
}

[function_macro(name="explicit_const_class_method")]
class ExplicitClassMethodMacro : ClassMethodMacro {
    //! Same as ``[class_method]`` but marks the ``self`` parameter with ``explicitConst``,
    //! allowing overloading of const and non-const class methods.
    override explicitConstClassMethod : bool = true
}

//! the function a class field's initializer takes the address of,
//! or null when the field holds no method
def private method_of_init(init : ExpressionPtr) : Function? {
    return null if (init == null)
    return (init as ExprAddr).func if (init is ExprAddr)
    return method_of_init((init as ExprCast).subexpr) if (init is ExprCast)
    return method_of_init((init as ExprRef2Value).subexpr) if (init is ExprRef2Value)
    return null
}

def public for_each_own_method(var cls : Structure?; blk : block<(var method : Function?) : void>) {
    //! Calls ``blk`` with every method whose address a field of the
    //! class holds and that the class itself declares. Static and
    //! inherited methods are left out.
    for (fld in cls.fields) {
        var method = method_of_init(fld.init)
        if (method != null && method.classParent == cls) {
            invoke(blk, method)
        }
    }
}

def public type_names_class(t : TypeDeclPtr; cls : Structure?) : bool {
    //! True when the type is the class or holds it anywhere inside.
    return false if (t == null)
    return true if (t.structType == cls || type_names_class(t.firstType, cls)
        || type_names_class(t.secondType, cls))
    for (argT in t.argTypes) {
        return true if (type_names_class(argT, cls))
    }
    return false
}

def public function_names_class(fn : FunctionPtr; cls : Structure?) : bool {
    //! True when the function's result or one of its arguments
    //! names the class.
    return true if (type_names_class(fn.result, cls))
    for (arg in fn.arguments) {
        return true if (type_names_class(arg._type, cls))
    }
    return false
}

def public retire_class(var cls : Structure?) {
    //! Turns a class, its own methods, its constructors and its
    //! finalizers into templates, which every later compile pass
    //! skips. Static methods stay. For a class only a macro read.
    cls.flags.isTemplate = true
    for_each_own_method(cls) $(var method) {
        method.moreFlags.isTemplate = true
    }
    for_each_function(cls._module, string(cls.name)) $(ctor) {
        if (type_names_class(ctor.result, cls)) {
            ctor.moreFlags.isTemplate = true
        }
    }
    for_each_function(cls._module, "finalize") $(fin) {
        if (function_names_class(fin, cls)) {
            fin.moreFlags.isTemplate = true
        }
    }
}
