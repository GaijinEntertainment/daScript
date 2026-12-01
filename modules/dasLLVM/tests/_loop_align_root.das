options gen2

[never_inline, hint(noinline)]
def table_sum(bytes : array<uint8>; lookup : array<int>) : int {
    var total = 0
    for [align = 64] (byte in bytes) {
        total += lookup[int(byte)]
    }
    return total
}

[export]
def main {
    let bytes <- [for (i in range(64)); uint8(i & 3)]
    let lookup <- [1, 2, 3, 4]
    print("SUM {table_sum(bytes, lookup)}\n")
}
