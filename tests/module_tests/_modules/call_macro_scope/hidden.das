options gen2

module hidden

require daslib/apply

struct HiddenPair {
    first : int
    second : int
}

def public hidden_field_sum() : int {
    var sum = 0
    let pair = HiddenPair(first = 1, second = 2)
    apply(pair) $(name, field) {
        if (!empty(name)) {
            sum += field
        }
    }
    return sum
}
