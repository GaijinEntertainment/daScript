//! a class name two visible modules declare does not compile
//! before a dot: it names neither class
options gen2
expect 30808, 30838

require _finalize_collision_helper

class Doppel {
    def static make() : int => 2
}

[export]
def main() {
    print("{Doppel.make()}\n")
}
