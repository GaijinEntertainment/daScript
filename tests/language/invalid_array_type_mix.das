//! an array of references, of void or of a type of size 0 does not
//! compile
options gen2
expect 30108:2, 30112:3

struct NoFields {}

def test {
    let a : array<int&> // can't have array of ref
    debug(a)
    let b : array<void> // can't have void array
    debug(b)
    let c : array<NoFields>
    debug(c)
    let d : array<NoFields[3]>
    debug(d)
    let e : array<tuple<NoFields; NoFields>>
    debug(e)
}

