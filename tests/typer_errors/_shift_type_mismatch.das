options gen2

expect 30406:8

[export]
def test(var u : uint; var b : uint8; f : float; n : int) {
    print("{u << n}\n")
    print("{u >>> n}\n")
    print("{u + n}\n")
    u <<= n
    print("{b << n}\n")
    print("{f >> n}\n")
    print("{b >>> f}\n")
    b <<= n
}
