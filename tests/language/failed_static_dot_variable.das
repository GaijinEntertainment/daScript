//! a class name with a dot does not reach a static variable:
//! the backtick name and type<Class> do
options gen2
expect 30928

class StaticOnly {
    static count : int = 3
}

[export]
def main() {
    print("{StaticOnly.count}\n")
}
