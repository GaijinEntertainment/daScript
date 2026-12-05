//! a call through a class name does not compile when the class
//! has no static method of that name
options gen2
expect 30808

class StaticOnly {
    def static make() : int => 1
}

[export]
def main() {
    print("{StaticOnly.build()}\n")
}
