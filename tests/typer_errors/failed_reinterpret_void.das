//! reinterpret of a void expression does not compile: a call that
//! returns nothing has no bits to read, whatever its body is
options gen2
expect 30133:4

var g_calls = 0

[never_inline]
def one_extern_call() : void {
    print("hello")
}

[never_inline]
def one_assignment() : void {
    g_calls = 1
}

[never_inline]
def one_return() : void {
    return
}

[export]
def main() {
    let a = unsafe(reinterpret<int>(one_extern_call()))
    let b = unsafe(reinterpret<double>(one_assignment()))
    let c = unsafe(reinterpret<void?>(one_return()))
    let d = unsafe(reinterpret<int>(print("hello")))
    print("{a} {b} {c} {d}")
}
