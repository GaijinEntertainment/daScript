options gen2

module _assign_operator_scalars public

var g_scalar_assigns : int

def private operator =(var dst : int&; src : int) {
    g_scalar_assigns ++
    dst !== src + 1
}

def generator_with_a_capture(value : int) : iterator<int> {
    return <- generator<int> capture(= value) {
        yield value
        return false
    }
}

def lambda_with_a_capture(value : int) : lambda<() : int> {
    return <- @capture(= value)() : int {
        return value
    }
}

def private operator =(var dst : bool&; src : bool) {
    g_scalar_assigns ++
    dst !== !src
}

def generator_with_loops() : iterator<int> {
    return <- generator<int> {
        for (i in range(3)) {
            yield i
        }
        while (true) {
            yield 10
            break
        }
        return false
    }
}

def generator_with_a_goto_out_of_loops() : iterator<int> {
    return <- generator<int> {
        for (i in range(3)) {
            for (j in range(3)) {
                yield i * 10 + j
                if (j == 1) {
                    goto label 50
                }
            }
        }
        yield 99
        label 50:
        yield 4
        return false
    }
}

class DeletedClass {
    first : int
    second : int64
}

def make_and_delete_a_class() {
    var made = new DeletedClass()
    unsafe {
        delete made
    }
}

def generator_with_a_label() : iterator<int> {
    return <- generator<int> {
        yield 1
        label 77:
        yield 2
        return false
    }
}

def generator_with_a_computed_goto(target : int) : iterator<int> {
    return <- generator<int> capture(= target) {
        yield 1
        goto target
        label 77:
        yield 2
        label 78:
        yield 3
        return false
    }
}
