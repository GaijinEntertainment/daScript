expect 30100

options gen2

[inline]
def length_plus_first(a : array<int>) : int {
    return length(a) + (length(a) > 0 ? a[0] : 0)
}

[export]
def main {
    var rows : table<string; array<int>>
    rows["x"] <- [10, 20, 30]
    print("{length_plus_first(rows?["x"] ?? default<array<int>>)} {length(rows["x"])}\n")
}
