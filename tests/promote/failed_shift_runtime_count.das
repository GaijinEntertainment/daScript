//! A shift or a rotate by a runtime count of the other signedness is
//! refused (30406): the constant on the left keeps its type, and a
//! runtime count does not promote.
options gen2

expect 30406:6

let ONE = 1

[export]
def test(n : int; nu : uint) {
    print("{1u << n}\n")
    print("{1u >> n}\n")
    print("{1u <<< n}\n")
    print("{1u >>> n}\n")
    print("{1 << nu}\n")
    print("{ONE << nu}\n")
}
