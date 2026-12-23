//! a method can't assume the name self, also when the expression
//! reads fields through it
options gen2
expect 30700

class Counter {
    a : int
    def bad_assume() {
        assume self = a + a
        return a
    }
}
