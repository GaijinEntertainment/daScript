//! a tuple whose elements bind one generic alias to two types does
//! not match
options gen2
expect 30341

def same_pair(x : tuple<auto(TT); TT>) {
    return x
}

def bad_pair(a : tuple<int; string>) {
    return same_pair(a)
}
