//! an [inline] call in an arm of a ternary, && or || does not compile
//! when its body would run before a value to its left; neither does
//! one after an array that ?? picks through a global
options gen2
expect 30100:5

var g_total = 1

[inline]
def advance(var pos : int&) : int {
    pos += 10
    return pos
}

var g_list : array<int>?

def no_items() : array<int> {
    var none : array<int>
    return <- none
}

def size_and(items : array<int>; n : int) : int => length(items) + n

[export]
def main(more : bool) {
    var a = 1
    print("{a + (more ? advance(a) : 0)}\n")
    print("{(a > 5) == (more && advance(a) > 1)}\n")
    print("{(a > 5) == (more || advance(a) > 1)}\n")
    print("{g_total + (more ? advance(a) : 0)}\n")
    print("{size_and(g_list ?? no_items(), advance(a))}\n")
}
