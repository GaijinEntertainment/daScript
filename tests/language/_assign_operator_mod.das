options gen2

module _assign_operator_mod shared public

struct public Remote {
    r : int
}

def public operator =(var dst : Remote&; src : int) {
    dst.r = src * 3
}

struct public RemoteRoot {
    id : int
}

def public operator :=(var dst : RemoteRoot&; src : RemoteRoot) {
    dst.id = src.id + 200
}

struct public RemoteLeaf : RemoteRoot {
    name : string
}

def public id_of_clone(source : RemoteLeaf) : int {
    let made := source
    return made.id
}
