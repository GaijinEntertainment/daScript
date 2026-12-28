//! A `continue` of a loop with a `yield` may skip a reference too.
options gen2
expect 30956

var g_source = 5

def example(skipped : int) {
    return <- generator<int>() <| $() {
        for (i in range(3)) {
            {
                if (i == skipped) continue
                var source & = unsafe(g_source)
                source ++
            } finally {
                source += 10
            }
            yield i
        }
        return false
    }
}

[export]
def main() {
    for (_i in example(1)) {
        pass
    }
}
