//! a finally section can't hold a jump that leaves it,
//! in a loop that yields as in a plain one
options gen2
expect 30127:8

def plain_break() {
    for (i in range(3)) {
        feint("{i}")
    } finally {
        break
    }
}

def plain_goto() {
    for (i in range(3)) {
        feint("{i}")
    } finally {
        goto label 1
    }
    label 1:
    feint("end")
}

def for_break() {
    return <- generator<int> {
        for (i in range(3)) {
            yield i
        } finally {
            break
        }
        return false
    }
}

def for_goto() {
    return <- generator<int> {
        for (i in range(3)) {
            yield i
        } finally {
            goto label 77
        }
        label 77:
        return false
    }
}

def for_return() {
    return <- generator<int> {
        for (i in range(3)) {
            yield i
        } finally {
            return false
        }
        return false
    }
}

def while_continue() {
    return <- generator<int> {
        while (true) {
            yield 1
        } finally {
            continue
        }
        return false
    }
}

def while_goto() {
    return <- generator<int> {
        while (true) {
            yield 1
        } finally {
            goto label 77
        }
        label 77:
        return false
    }
}

def for_computed_goto(target : int) {
    return <- generator<int> capture(= target) {
        for (i in range(3)) {
            yield i
        } finally {
            goto target
        }
        label 77:
        return false
    }
}

[export]
def main() {
    plain_break()
    plain_goto()
}
