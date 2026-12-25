//! a pointer to a derived struct passed where the function can store
//! a base does not compile outside unsafe
options gen2
expect 31013

struct Base {
    x : int
}

struct Derived : Base {
    y : int[16]
}

def reset(var p : Base?&) {
    p = new Base(x = 3)
}

[export]
def main() {
    var d = new Derived()
    reset(d)
}
