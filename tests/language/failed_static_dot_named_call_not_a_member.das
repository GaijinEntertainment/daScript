//! a named-argument call through a class name does not compile
//! when the class has no static method of that name
options gen2
expect 30808

class StaticOnly {
    def static make(size : int = 1) : int => size
}

[export]
def main() {
    print("{StaticOnly.build([size = 2])}\n")
}
