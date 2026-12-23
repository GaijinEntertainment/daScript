//! a default argument whose generator calls the method it belongs to
//! does not compile
options gen2
expect 30161:1, 31100:1

class Source {
    def static numbers(source = generator<int>() <| $() { Source`numbers(); }) : array<int> {
        return <- [1]
    }
}

def count_numbers : int {
    return length(Source`numbers())
}
