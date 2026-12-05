//! a name two visible modules declare as a global is not taken for
//! the class of that name: the ambiguous variable stays an error
options gen2
expect 30808, 30615

require _static_member_helper

var AmbiguousDot = 2

class AmbiguousDot {
    def static make() : int => 3
}

[export]
def main() {
    print("{AmbiguousDot.make()}\n")
}
