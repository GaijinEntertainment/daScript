//! A `defer` cannot use a reference that a `return` may skip.
options gen2
expect 30956

require daslib/defer

var g_source = 5

def skipped(early : bool) {
    if (early) return
    var source & = unsafe(g_source)
    defer() {
        source ++
    }
}

[export]
def main() {
    skipped(false)
}
