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
