//! A `finally` cannot use a block that a `break` may skip.
options gen2
expect 30956

var g_source = 5

def skipped() {
    for (i in range(3)) {
        if (i == 1) break
        let bump = $ {
            g_source ++
        }
        invoke(bump)
    } finally {
        invoke(bump)
    }
}

[export]
def main() {
    skipped()
}
