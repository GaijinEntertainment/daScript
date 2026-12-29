options gen2
module _macro_scope_generic shared public

require _macro_scope_home

def scope_of_as(value) : int => value as macro_scope

def scope_of_loop(value) : int {
    var turns = value - value
    for (_macro_scope in range64(0l, 0l)) {
        turns ++
    }
    return turns
}
