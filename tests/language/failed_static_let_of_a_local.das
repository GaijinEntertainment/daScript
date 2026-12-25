//! a static_let initialized with a local of the function
//! does not compile
options gen2
expect 30838

require daslib/static_let

[export]
def main() {
    let n = 1
    static_let() {
        var q = n
    }
    print("{q}\n")
}
