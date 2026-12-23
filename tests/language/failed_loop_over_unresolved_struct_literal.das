//! a loop over an array literal of a structure whose field never
//! resolves does not compile
options gen2
expect 30320, 30826, 30838

struct Unresolved {
    d : typedecl(missing)
}

def bad_loop() {
    for (x in [Unresolved(), Unresolved()]) {
        let y = 1
    }
}
