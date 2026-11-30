// lint-skip-file: one macro name registered twice, by design
options gen2

module _dup_typeinfo

require daslib/ast_boost

class DupTypeInfo : AstTypeInfoMacro {
    def override getAstChange(expr : ExprTypeInfo?; var errors : das_string) : ExpressionPtr {
        return <- default<ExpressionPtr>
    }
    def override getAstType(var lib : ModuleLibrary; expr : ExprTypeInfo?;
                            var errors : das_string) : TypeDeclPtr {
        return <- default<TypeDeclPtr>
    }
}

[_macro]
def private setup() {
    if (is_compiling_macros_in_module("_dup_typeinfo")) {
        add_new_typeinfo_macro("dup", new DupTypeInfo())
        add_new_typeinfo_macro("dup", new DupTypeInfo())
    }
}
