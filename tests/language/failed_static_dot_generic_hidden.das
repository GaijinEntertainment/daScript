//! a generic static method of another class of the same name does
//! not answer a call through a class name: the call is an error
options gen2
expect 30341

require _static_member_helper
require _static_member_other

class TwinGeneric {
    def static pick(v : array<auto>) : int => 1
}

[export]
def main() {
    print("{pick_through(type<_static_member_other::TwinGeneric>)}\n")
}
