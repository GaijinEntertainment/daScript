//! a call of a class method marked [unsafe_operation], of an
//! override of it, and a read of either as a value do not compile
//! outside an unsafe block; an override cannot add the mark to a
//! method whose base has none, an abstract one included
expect 31013:11, 30100:2

options gen2

class Gate {
    [unsafe_operation]
    def open(var x : int&) {
        x = 1
    }
    def open_from_method(var x : int&) {
        open(x)
    }
    def open_by_value(var x : int&) {
        invoke(self.open, self, x)
    }
    [unsafe_operation]
    def scaled(x : int; scale : int = 2) : int => x * scale
    [unsafe_operation]
    def sealed lock(var x : int &) {
        x = 2
    }
}

class Quiet : Gate {
    def override open(var x : int&) {
        x = 3
    }
}

class Leaf : Quiet {
    def override open(var x : int&) {
        super.open(x)
        Quiet`open(self, x)
    }
}

class Plain {
    def go(var x : int&) {
        x = 4
    }
}

class Loud : Plain {
    [unsafe_operation]
    def override go(var x : int&) {
        x = 5
    }
}

class Shape {
    def abstract area() : int
}

class LoudShape : Shape {
    [unsafe_operation]
    def override area() : int => 6
}

[export]
def main {
    var a = 5
    var gate = new Gate()
    gate->open(a)
    gate->open_from_method(a)
    gate->lock(a)
    var quiet = new Quiet()
    quiet->open(a)
    var base : Gate? = quiet
    base->open(a)
    let open_value = quiet.open
    invoke(open_value, *quiet, a)
    let safe_value = quiet?.open
    let scaled = gate->scaled([x = 3])
    var loud = new Loud()
    var leaf = new Leaf()
    var shape = new LoudShape()
    print("{a} {loud != null} {leaf != null} {shape != null} {safe_value != null} {scaled}\n")
}
