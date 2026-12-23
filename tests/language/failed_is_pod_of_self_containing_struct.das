//! a structure that contains itself does not compile, also when
//! typeinfo asks whether it is pod
options gen2
expect 30149, 31105

struct Loop {
    a : Loop
}

enum Pod {
    q = typeinfo is_pod(type<Loop>)
}
