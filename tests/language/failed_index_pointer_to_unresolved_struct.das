//! indexing a pointer to a structure whose field never resolves does
//! not compile
options gen2
expect 30320, 30826, 30838

struct Unresolved {
    d : typedecl(missing)
}

def bad_index(var a : Unresolved?) {
    unsafe {
        return a[1]
    }
}
