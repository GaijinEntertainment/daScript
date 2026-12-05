options gen2

module _sort_macro_module public

require daslib/cmp

[_macro]
def private registers_a_macro {
    pass
}

def public sort_in_macro_module(var a : array<int>) {
    sort(a) <| cmp_by(-_)
}
