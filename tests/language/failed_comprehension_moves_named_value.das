//! a comprehension element that names a non-copyable value does
//! not move it out without <-
options gen2
expect 30139

[export]
def main {
    var src <- [[1], [2, 3]]
    var dst <- [for (x in src); x]
    print("{length(dst)}\n")
}
