options gen2

[never_inline, hint(noinline)]
def odd_sum(bytes : array<uint8>; lookup : array<int>) : int {
    var total = 0
    for [align = 48] (byte in bytes) {
        total += lookup[int(byte)]
    }
    return total
}

[never_inline, hint(noinline)]
def zero_sum(bytes : array<uint8>; lookup : array<int>) : int {
    var total = 0
    for [align = 0] (byte in bytes) {
        total += lookup[int(byte)]
    }
    return total
}

[never_inline, hint(noinline)]
def wide_sum(bytes : array<uint8>; lookup : array<int>) : int {
    var total = 0
    for [align = 8192] (byte in bytes) {
        total += lookup[int(byte)]
    }
    return total
}

[export]
def main {
    let bytes <- [for (i in range(64)); uint8(i & 3)]
    let lookup <- [1, 2, 3, 4]
    print("SUM {odd_sum(bytes, lookup)} {zero_sum(bytes, lookup)} {wide_sum(bytes, lookup)}\n")
}
