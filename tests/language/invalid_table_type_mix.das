//! a table with a reference key, a non-hashable key or a value of
//! size 0, and a void local variable, do not compile
options gen2
expect 30107, 30202, 30248, 30254:2

struct NoFields {}

def test {
    let a : table<int&; string>        // can't have table key ref
    debug(a)
    let b : table<array<int>; string>  // key has to be basic hashable type
    debug(b)
    let c : void                       // 30108: local variable can't be void
    debug(c)
    let d : table<int; NoFields>
    debug(d)
}

