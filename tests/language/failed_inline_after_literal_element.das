//! an [inline] call after a literal element does not compile when it
//! writes what the element copied, or reads what the element moved
options gen2
expect 30100:2

struct Cell {
    x : int
    y : int
}

[inline]
def advance(var cell : Cell) : int {
    cell.x += 10
    return cell.x
}

[inline]
def count(items : array<int>) : int {
    let total = length(items)
    return total
}

[export]
def main() {
    var cell = Cell(x = 1)
    let pair = (cell, advance(cell))
    print("{pair._0.x} {pair._1}\n")
    var items <- [1, 2]
    let kept <- (items <- items, size = count(items))
    print("{length(kept.items)} {kept.size}\n")
}
