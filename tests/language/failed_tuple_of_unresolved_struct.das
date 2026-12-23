//! a tuple field of a structure whose own fields never resolve does
//! not compile
options gen2
expect 30320:2, 30826:2, 30838:2

struct Unresolved {
    a : typedecl(b)
    b : typedecl(a)
}

struct Holder {
    pair = (Unresolved(), Unresolved())
}
