//! STYLE033 names concat in a program that does not load daslib/linq
//! too; the finding says to require it.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them

expect 31209:1

require daslib/style_lint

def bad_fresh_concat(a, b : array<int>) : array<int> {
    var joined : array<int>
    joined |> push_from(a)
    joined |> push_from(b)
    return <- joined
}
