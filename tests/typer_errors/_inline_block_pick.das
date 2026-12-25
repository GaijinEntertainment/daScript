expect 30100

options gen2

[inline]
def apply_twice(blk : block<(v : int) : int>) : int => invoke(blk, 1) + invoke(blk, 2)

def pick(first : bool; a, b : block<(v : int) : int>) : int =>
    apply_twice(first ? a : b)

[export]
def main {
    print("{pick(true, $(v : int) => v + 10, $(v : int) => v + 100)}\n")
}
