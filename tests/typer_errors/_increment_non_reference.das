//! A postfix ++ on a call result must not compile, and the error
//! names the operator as written.
options gen2

expect 30905

var g_base = 3

def three() : int {
    return g_base
}

[export]
def main {
    let v = three()++
    print("{v}\n")
}
