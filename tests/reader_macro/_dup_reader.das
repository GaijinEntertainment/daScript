// lint-skip-file: one macro name registered twice, by design
options gen2

module _dup_reader

require daslib/ast_boost

class DupReader : AstReaderMacro {
    def override accept(prog : ProgramPtr; mod : Module?; var expr : ExprReader?; ch : int;
                        info : LineInfo) : bool {
        return false
    }
    def override visit(prog : ProgramPtr; mod : Module?; expr : ExprReader?) : ExpressionPtr {
        return <- default<ExpressionPtr>
    }
}

[_macro]
def private setup() {
    if (is_compiling_macros_in_module("_dup_reader")) {
        add_new_reader_macro("dup", new DupReader())
        add_new_reader_macro("dup", new DupReader())
    }
}
