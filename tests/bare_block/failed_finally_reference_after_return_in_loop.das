//! A `break` in a loop does not hide the `return` that follows it.
options gen2
expect 30956

var g_source = 5

def example(flags : int) {
    for (i in range(10)) {
        if (i == flags) break
        if (i == 3) return
    }
    var source & = g_source
    source ++
} finally {
    source += 10
}

[export]
def main() {
    example(1)
}
