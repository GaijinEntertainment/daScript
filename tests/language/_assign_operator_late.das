options gen2
options no_coverage
// a module of its own: anything else that needs a second pass of
// inference would hide an initializer that does not ask for one
module _assign_operator_late shared public

struct public Late {
    id : int
}

def public late_local(from : Late) : int {
    let into : Late = from
    return into.id
}

def operator =(var dst : LateName; src : LateName) {
    dst.id = src.id + 100
}

typedef LateName = Late
