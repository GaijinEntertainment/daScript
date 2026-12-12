options gen2

require daslib/ast

//! a program with no `options rtti` that asks for the AST of a type
//! at run time: the interpreter refuses it when it builds the body
def is_int() : bool {
    var info = typeinfo ast_typedecl(type<int>)
    return info.baseType == Type.tInt
}

[export]
def main() {
    print("is_int={is_int()}\n")
}
