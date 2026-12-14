//! vload reads raw memory, so a call outside unsafe does not compile.
options gen2
expect 31013

[export]
def main() {
    var x = 5
    let p = unsafe(addr(x))
    let v = vload(p, type<int>)
    print("{v}\n")
}
