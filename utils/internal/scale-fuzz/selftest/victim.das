options gen2

struct Point {
    x : int
    y : int
}

var g_total = 0

def twice(x) => x * 2

def f(c : int) : int {
    var s = 0
    let a = c + 1
    let b = a * 2
    if (b > 3) {
        s += b
    }
    for (i in range(3)) {
        s += i + a
    }
    let l <- @(x : int) : int { return x + a; }
    s += invoke(l, b)
    s += twice(a)
    let p = Point(x = s, y = a)
    g_total += p.x + p.y
    return s
}

[export]
def main() {
    print("{f(7)}\n")
}
