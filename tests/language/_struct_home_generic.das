options gen2
options no_coverage
module _struct_home_generic shared public

def public clone(var dst : auto(TT)&; src : TT) {
    static_if (typeinfo has_field<foreign>(dst)) {
        dst.foreign = 1
    }
}

struct public Marked {
    id : int
    foreign : int
}
