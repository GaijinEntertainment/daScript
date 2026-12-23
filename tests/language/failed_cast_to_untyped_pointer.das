//! a structure pointer can't be cast to the type of null
options gen2
expect 30132, 30133

struct Foo {
    a : int
}

def bad_cast() {
    return cast<typedecl(null)>(new Foo())
}
