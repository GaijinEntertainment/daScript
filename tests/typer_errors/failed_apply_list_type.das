//! apply rejects an extra block argument typed as something close
//! to the annotation list: a pointer to a row, an array of int, a
//! row of three, a row with an int name, a row with int data, a
//! row with no field names, a row with the two names swapped.
options gen2
expect 50503:7

require daslib/apply
require daslib/rtti

struct Pair {
    @size = 2 a : int
    b : int
}

def pointer_to_row(p : Pair) {
    apply(p) $(name, field; list : tuple<name : string; data : RttiValue>?) {
        print("{name}\n")
    }
}

def array_of_int(p : Pair) {
    apply(p) $(name, field; list : array<int>) {
        print("{name}\n")
    }
}

def row_of_three(p : Pair) {
    apply(p) $(name, field; list : array<tuple<name : string; data : RttiValue; extra : int>>) {
        print("{name}\n")
    }
}

def int_name(p : Pair) {
    apply(p) $(name, field; list : array<tuple<name : int; data : RttiValue>>) {
        print("{name}\n")
    }
}

def int_data(p : Pair) {
    apply(p) $(name, field; list : array<tuple<name : string; data : int>>) {
        print("{name}\n")
    }
}

def no_names(p : Pair) {
    apply(p) $(name, field; list : array<tuple<string; RttiValue>>) {
        print("{name}\n")
    }
}

def swapped_names(p : Pair) {
    apply(p) $(name, field; list : array<tuple<data : string; name : RttiValue>>) {
        print("{name}\n")
    }
}

[export]
def main {
    let p = Pair(a = 1, b = 2)
    pointer_to_row(p)
    array_of_int(p)
    row_of_three(p)
    int_name(p)
    int_data(p)
    no_names(p)
    swapped_names(p)
}
