options gen2
options no_coverage

module _own_operators public

var g_own_operator_calls : int

def count_own_call(result : bool) : bool {
    g_own_operator_calls ++
    return result
}

def private operator !(_a : bool) : bool => count_own_call(true)

def private operator &&(_a : bool; var _b : bool&) : bool => count_own_call(false)

def private operator &&=(var a : bool&; _b : bool) {
    a !== count_own_call(false)
}

def private operator ==(var _a : int&; _b : int) : bool => count_own_call(true)

def private operator !=(var _a : int&; _b : int) : bool => count_own_call(false)

def private operator <(var _a : int&; _b : int) : bool => count_own_call(false)

def private operator +(var _a : int&; b : int) : int {
    g_own_operator_calls ++
    return b
}

struct OwnPointed {
    id : int
}

def private operator !=(var _a : OwnPointed?&; _b : void?) : bool => count_own_call(false)

def delete_a_pointer() : bool {
    var made = new OwnPointed(id = 1)
    unsafe {
        delete made
    }
    return made == null
}

variant OwnVariant {
    items : array<int>
    number : int
}

def clone_a_variant() : int {
    var from, to : OwnVariant
    unsafe {
        from.items <- [1, 2]
    }
    to := from
    return length(to as items)
}

struct OwnCloned {
    id : int
}

def operator :=(var dst : OwnCloned&; src : OwnCloned) {
    dst.id = src.id + 100
}

def clone_fixed_arrays() : int2 {
    var from = fixed_array(OwnCloned(id = 1), OwnCloned(id = 2))
    let from_constant = fixed_array(OwnCloned(id = 3), OwnCloned(id = 4))
    var to, to_second : OwnCloned[2]
    to := from
    to_second := from_constant
    return int2(to[1].id, to_second[1].id)
}

def loops_among_own_operators() : iterator<int> {
    return <- generator<int> {
        let items = [10, 20]
        for (i in range(3)) {
            yield i
        }
        for (item in items) {
            for (j in range(2)) {
                yield item + j
            }
        }
        var more = true
        while (more) {
            yield 30
            more = false
        }
        if (more) {
            yield 40
        } else {
            yield 50
        }
        return false
    }
}

def goto_out_of_a_loop_among_own_operators(leave : bool) : iterator<int> {
    return <- generator<int> capture(= leave) {
        for (i in range(2)) {
            yield i
            if (leave) {
                goto label 70
            }
        }
        yield 10
        label 70:
        yield 20
        return false
    }
}

def computed_goto_among_own_operators(target : int) : iterator<int> {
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
