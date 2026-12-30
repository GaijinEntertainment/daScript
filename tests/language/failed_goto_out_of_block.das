//! a goto from inside a block literal to a label outside it does not
//! compile, nor does one in a generator to a label that is not there
//! or by a value that is not an int
options gen2
expect 30819:3, 30194

[export]
def main {
    invoke($() {
        goto label 50
    })
    label 50:
    pass
}

def goto_missing_labels() {
    return <- generator<int> {
        yield 1
        goto label 0
        yield 2
        goto label 1
        return false
    }
}

def goto_by_a_uint(target : uint) {
    return <- generator<int> capture(= target) {
        yield 1
        goto target
        label 5:
        yield 2
        return false
    }
}
