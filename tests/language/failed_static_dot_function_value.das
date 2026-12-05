//! a static method named through its class with a dot and not
//! called does not compile: it is not a value
options gen2
expect 30902

class StaticOnly {
    def static make() : int => 1
}

[export]
def main() {
    let maker = StaticOnly.make
    print("{maker}\n")
}
