//! a call through a class name whose arguments match no static
//! method of that name does not compile, and names the method
options gen2
expect 30341

class StaticOnly {
    def static make(size : int) : int => size
}

[export]
def main() {
    print("{StaticOnly.make("big")}\n")
}
