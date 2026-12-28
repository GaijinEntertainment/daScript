//! a `break` and a `continue` outside a loop do not compile
options gen2
expect 30128:1, 30140:1

def stray_break() {
    break
}

def stray_continue() {
    continue
}

[export]
def main() {
    stray_break()
    stray_continue()
}
