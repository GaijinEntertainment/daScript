//! a method that takes self is not called through the class
//! name: there is no object to call it on
options gen2
expect 30188

class StaticOnly {
    def method() : int => 1
}

[export]
def main() {
    print("{StaticOnly.method()}\n")
}
