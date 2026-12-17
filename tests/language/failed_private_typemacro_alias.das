//! a private typedef of a type macro (Option<int>) is not reachable
//! from another module
options gen2
expect 30807

require _with_module_helper

[export]
def main {
    let v = SecretOption(some = 1)
    print("{v}\n")
}
