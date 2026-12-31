options gen2
options no_coverage
module _struct_home_generic shared public

require _struct_home_root

def public clone(var dst : auto(TT)&; src : TT) {
    static_if (typeinfo has_field<foreign>(dst)) {
        dst.foreign = 1
    }
}

struct public Marked {
    id : int
    foreign : int
}

struct Swept {
    id : int
}

struct SweptOther {
    id : int
}

struct SweptLeaf : Swept {
    extra : int
}

class SweptRoot {
    id : int
    def finalize {
        g_finalize_log |> push("root {id}")
    }
}

class SweptClass : SweptRoot {
    extra : int
}

def private finalize(var self : Swept | SweptOther) {
    g_finalize_log |> push("named {self.id}")
}

def private finalize(var self : auto) {
    g_finalize_log |> push("any")
}

def public sweep() {
    var one = Swept(id = 1)
    delete one
    var leaf = SweptLeaf(id = 2)
    delete leaf
    var pair = (1, Swept(id = 3))
    delete pair
    var top : SweptRoot? = new SweptClass(id = 4)
    unsafe {
        delete top
    }
}
