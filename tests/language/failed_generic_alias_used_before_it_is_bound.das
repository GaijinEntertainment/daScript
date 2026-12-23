//! a generic alias read before the auto that binds it still has to
//! match that type
options gen2
expect 30341:3

def same_pair(x : tuple<TT; auto(TT)>) => 1

def same_arguments(x : TT; y : auto(TT)) => 2

def same_elements(x : array<TT>; y : auto(TT)) => 3

def mismatches() {
    same_pair((1, "one"))
    same_arguments(1, "one")
    same_elements([1], "one")
}
