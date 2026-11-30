//! a tuple literal element that names a non-copyable variable does
//! not move it out without <-, in a plain tuple or a table literal
//! value
options gen2
expect 30949:2

[export]
def main {
    var a <- [1, 2]
    var b <- [3]
    var tup <- (a, 1)
    var tab <- { 1 => b }
    print("{length(tup._0)} {length(tab)}\n")
}
