//! a typed tuple element of a comprehension whose member is a tuple
//! where the type names a number is reported, not lowered
options gen2
expect 30256:1, 30915:1

typedef Pair = tuple<int; int>

[export]
def main {
    let pairs <- [for (x in range(1)); Pair((x, x), 1)]
    print("{pairs}\n")
}
