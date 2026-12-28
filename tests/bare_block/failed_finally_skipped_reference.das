//! A `finally` cannot use a reference that a `return` may skip.
options gen2
expect 30956

var g_source = 5

def skipped(early : bool) {
    if (early) return
    var source & = g_source
    source ++
} finally {
    source += 10
}

[export]
def main() {
    skipped(false)
}
