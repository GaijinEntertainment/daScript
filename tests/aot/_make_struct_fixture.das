options gen2

struct Point {
    x : int
    y : int
}

[export]
def main() {
    let p = Point(x = 1, y = 2)
    print("{p.x + p.y}\n")
}
