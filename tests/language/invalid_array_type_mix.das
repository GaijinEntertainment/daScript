//! an array of references, of void or of a type of size 0 does not
//! compile, fixed or not, and neither does a tuple with an element of
//! size 0 or void
options gen2
expect 30108:2, 30112:6, 30255, 30260:5

struct NoFields {}

tuple NoElements {}

struct HoldsFixed {
    nothing : NoFields[3]
}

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
    let f : tuple<int; NoFields>
    debug(f)
    let g = (1, NoFields())
    debug(g)
    let h = fixed_array(NoFields(), NoFields())
    debug(h)
    let i : tuple<int; void>
    debug(i)
    let j : array<NoElements>
    debug(j)
    let k : NoElements[3]
    debug(k)
    let l : tuple<int; NoElements>
    debug(l)
}

