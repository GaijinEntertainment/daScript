//! =, <- and := of a derived struct through an operator of its
//! ancestor do not compile when a field that the struct adds can't be
//! copied, moved or cloned, or when the operator or the field needs
//! unsafe
options gen2
options strict_smart_pointers
require UnitTest
expect 30913:1, 30914:1, 30915:2, 30941:1, 30950:5, 31005:1, 31013:6, 31029:1

struct Slot {
    v : int
}

[unsafe_operation]
def operator =(var dst : Slot&; src : Slot) {
    dst.v = src.v + 1
}

struct NamedSlot : Slot {
    name : string
}

def unsafe_operators {
    var named : NamedSlot
    named = NamedSlot(name = "a")       // 31013
    let copy = named                    // 31013
    print("{copy.name}\n")
}

struct Root {
    id : int
}

def operator =(var dst : Root&; src : Root) {
    dst.id = src.id
}

def operator <-(var dst : Root&; src : Root) {
    dst.id = src.id
}

def operator :=(var dst : Root&; src : Root) {
    dst.id = src.id
}

struct Listed : Root {
    items : array<int>
}

struct Pointing : Root {
    to : int?
}

struct Walking : Root {
    walk : iterator<int>
}

struct Guarded {
    id : int
}

[unsafe_operation]
def operator :=(var dst : Guarded&; src : Guarded) {
    dst.id = src.id
}

struct HoldsGuarded : Root {
    guarded : Guarded
}

struct GuardedLeaf : Guarded {
    name : string
}

struct HoldsGuardedLeaf : Root {
    guarded : GuardedLeaf
}

var g_listed = Listed()                 // 30950

struct ListedByDefault {
    listed : Listed = Listed()          // 30950
}

struct ListedField {
    listed : Listed
}

class Part {
    id : int
}

struct Holding : Root {
    @safe_when_uninitialized part : Part
}

struct Drained {
    to : int?
}

def operator :=(var dst : Drained&; var src : Drained& ==const) {
    dst.to = src.to
    src.to = null
}

struct HoldsDrained : Root {
    drained : Drained const
}

def clone_that_writes_a_constant_field(var into : HoldsDrained&; var from : HoldsDrained&) {
    into := from                        // 30913
}

struct Smart : Root {
    @safe_when_uninitialized held : smart_ptr<TestObjectSmart>
}

def smart_pointer_field(var smart : Smart&; var other : Smart&) {
    smart <- other                      // 31029
}

def fields_that_cant_be_assigned(var holding : Holding&; other : Holding&) {
    var listed : Listed
    listed = Listed()                   // 30950
    let made = Listed()                 // 30950
    print("{made.id}\n")
    let pointing : Pointing
    var to : Pointing
    to = pointing                       // 30915
    to <- pointing                      // 30941
    var walking : Walking
    var walked : Walking
    walked := walking                   // 30914
    holding = other                     // 31005
    var guarding : HoldsGuarded
    var guarded : HoldsGuarded
    guarded := guarding                 // 31013
    var guarding_leaf : HoldsGuardedLeaf
    var guarded_leaf : HoldsGuardedLeaf
    guarded_leaf := guarding_leaf       // 31013
    let by_default = ListedByDefault()
    let by_field = ListedField(listed = Listed())   // 30950
    print("{g_listed.id} {by_default.listed.id} {by_field.listed.id}\n")
}

struct Ranked {
    id : int
}

def operator :=(var dst : Ranked&; src : auto) {
    dst.id = 1
}

[unsafe_operation]
def operator :=(var dst : Ranked&; src : Ranked | int) {
    dst.id = 2
}

struct RankedLeaf : Ranked {
    extra : int
}

struct HoldsRanked : Root {
    ranked : Ranked
}

def the_more_specialized_generic_is_unsafe(var into : RankedLeaf&; from : RankedLeaf;
                                           var holder : HoldsRanked&; held : HoldsRanked) {
    into := from                        // 31013
    holder := held                      // 31013
}

struct Source {
    id : int
}

def operator =(var dst : Source&; src : Source#) {
    dst.id = src.id
}

struct Labeled : Source {
    text : string
}

def temporary_source(source : Labeled#) {
    var labeled : Labeled
    labeled = source                    // 30915
    print("{labeled.id}\n")
}

[export]
def main {
    unsafe_operators()
}
