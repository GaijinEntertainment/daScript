//! a call macro that emits `[x]` over a named non-copyable argument
//! does not move it out, whether or not the emission is marked
//! generated
options gen2
expect 30908:2

require _literal_wrap_macro

[export]
def main {
    var a <- [1, 2]
    var b <- [3]
    let plain <- wrap_literal(a)
    let forced <- wrap_literal_generated(b)
    print("{length(plain)} {length(forced)}\n")
}
