//! an initialization through an [unsafe_operation] operator = or :=
//! outside unsafe does not compile, the same as an assignment does,
//! nor does a clone or a container function that runs such an
//! operator for a part
options gen2
expect 31013:44

require daslib/static_let

struct Slot {
    v : int
}

[unsafe_operation]
def operator =(var dst : Slot&; src : Slot) {
    dst.v = src.v + 1
}

struct Slots {
    v : int
    items : array<int>
}

[unsafe_operation]
def operator =(var dst : Slots&; src : Slots) {
    dst.v = src.v + 1
}

struct Handle {
    id : int
}

[unsafe_operation]
def operator :=(var dst : Handle&; src : Handle) {
    dst.id = src.id + 1
}

struct LongHandle : Handle {
    tail : int
}

variant Either {
    handle : Handle
    number : int
}

var g_handle = Handle(id = 1)
var g_cloned := g_handle

def take_handle(count : int; handle : Handle) : int => count + handle.id

def initialized_by_clone(from : Handle; long : LongHandle; slot : Slot) {
    let local := from
    let derived := long
    let through_copy := slot
    let pair = (number = 1, handle := from)
    let either = Either(handle := from)
    let taken = take_handle([count = 1, handle := from])
    print("{local} {derived} {through_copy} {pair} {either} {taken}\n")
}

def initialized_once() : int {
    static_let() {
        var kept := Handle(id = 1)
    }
    return kept.id
}

struct Vaulted {
    id : int
}

[unsafe_operation]
def clone(from : Vaulted) : Vaulted => Vaulted(id = from.id)

def copies_vaulted(x : auto(TT)) : int {
    let made = clone(x)
    return made.id
}

def calls_a_plain_function_named_clone(vaulted : Vaulted) {
    unsafe {
        print("{copies_vaulted(vaulted)}\n")
    }
}

struct PlainRoot {
    id : int
}

[unsafe_operation]
def operator :=(var dst : PlainRoot&; src : PlainRoot#) {
    dst.id = src.id + 1
}

struct PlainLeaf : PlainRoot {
    name : string
}

def initialized_from_a_temporary(from : PlainLeaf#) {
    let inherited := from
    print("{inherited.id}\n")
}

struct Named {
    id : int
    name : string
}

[unsafe_operation]
def operator :=(var dst : Named&; src : Named | #) {
    dst.id = src.id + 1
}

struct NamedParts {
    one : Named
    list : array<Named>
}

struct ClonedRoot {
    id : int
}

def operator :=(var dst : ClonedRoot&; src : ClonedRoot | #) {
    dst.id = src.id
}

struct ClonedLeaf : ClonedRoot {
    list : array<Named>
}

struct TakesAny {
    id : int
}

[unsafe_operation]
def operator :=(var dst : TakesAny&; src : auto(TT)) {
    dst.id = src.id + 1
}

def cloned_through_a_generic(from : TakesAny) {
    let made := from
    print("{made.id}\n")
}

def cloned_by_a_builtin_function(from : Named; list : array<Named>; pair : NamedParts[2]) {
    let one <- clone_to_move(from)
    let made <- clone(list)
    let parts <- to_array(pair)
    print("{one.id} {length(made)} {length(parts)}\n")
}

def cloned_in_a_generic(x : auto(TT)) : int {
    let made := x
    return made.id
}

def cloned_in_a_nested_generic(x : auto(TT)) : int {
    return cloned_in_a_generic(x)
}

def cloned_by_a_generic_function(from : Named) {
    print("{cloned_in_a_generic(from)}\n")
    print("{cloned_in_a_nested_generic(from)}\n")
}

def initialized_with_an_unsafe_added_field(leaf : ClonedLeaf; brief : ClonedLeaf#) {
    let made := leaf
    var copy : ClonedLeaf
    copy := brief
    print("{length(made.list)} {length(copy.list)}\n")
}

def cloned_with_an_unsafe_part(list : array<Named>; from : NamedParts; brief : NamedParts#;
                               leaf : ClonedLeaf) {
    let made := list
    var copy : array<Named>
    copy := list
    copy |> push_clone(from.one)
    var parts : NamedParts
    parts := from
    parts := brief
    var leaf_copy : ClonedLeaf
    leaf_copy := leaf
    print("{length(made)} {length(copy)} {length(parts.list)} {length(leaf_copy.list)}\n")
}

struct Queue {
    id : int
    items : array<int>
}

[unsafe_operation]
def operator <-(var dst : Queue&; var src : Queue&) {
    dst.id = src.id + 1
    src.id = 0
}

struct NamedLeaf : Named {
    tail : int
}

def moved(var from : Queue&; by_id : table<int; Named>; leaves : array<NamedLeaf>) {
    let made <- from
    var into : Queue
    into <- from
    var queues : table<int; Queue>
    queues |> emplace(1, into)
    swap(from, into)
    var names : table<int; Named>
    names := by_id
    var copy : array<NamedLeaf>
    copy := leaves
    var slots : array<Slot>
    slots |> push(Slot(v = 1))
    print("{made.id} {length(queues)} {length(names)} {length(copy)} {length(slots)}\n")
}

struct Late {
    id : int
}

struct LateCopy {
    id : int
}

def initialized_before_the_operator_resolves(from : Late; copied : LateCopy) {
    let late := from
    let late_copy := copied
    print("{late.id} {late_copy.id}\n")
}

// the source type of both operators resolves some passes after the
// function above is inferred
[unsafe_operation]
def operator :=(var dst : Late&; src : typedecl(settled0(type<Late>))) {
    dst.id = src.id + 1
}

[unsafe_operation]
def operator =(var dst : LateCopy&; src : typedecl(settled0(type<LateCopy>))) {
    dst.id = src.id + 1
}

def settled0(t : auto(TT)) => settled1(t)
def settled1(t : auto(TT)) => settled2(t)
def settled2(t : auto(TT)) => settled3(t)
def settled3(t : auto(TT)) => settled4(t)
def settled4(t : auto(TT)) => settled5(t)
def settled5(t : auto(TT)) => settled6(t)
def settled6(t : auto(TT)) => settled7(t)
def settled7(t : auto(TT)) => settled8(t)
def settled8(t : auto(TT)) => settled9(t)
def settled9(t : auto(TT)) => settled10(t)
def settled10(t : auto(TT)) => settled11(t)
def settled11(t : auto(TT)) => settled12(t)
def settled12(t : auto(TT)) => default<TT>

struct SlotRoot {
    slot : Slot
}

def operator =(var dst : SlotRoot&; src : auto(TT)) {
    dst.slot = src.slot
}

def operator <-(var dst : SlotRoot&; var src : auto(TT)) {
    dst.slot = src.slot
}

struct SlotLeaf : SlotRoot {
    tail : int
}

def assigned_through_the_generic_of_an_ancestor(var into, from : SlotLeaf) {
    into = from
    into <- from
}

def sum_of_slots(x : auto(TT)) : int {
    var slots : array<Slot>
    slots |> push(Slot(v = x))
    return slots[0].v
}

var g_sum = sum_of_slots(1)

def sum_through_one_more(x : auto(TT)) : int => sum_through_two_more(x)
def sum_through_two_more(x : auto(TT)) : int => sum_of_slots(x)

var g_sum_of_calls : int = sum_through_one_more(1)

typedef distinct Key = int

[unsafe_operation]
def operator :=(var dst : Key&; src : Key) {
    dst = src
}

var g_key := Key(1)

def initialized_simple_type(key : Key; fixed : NamedParts[2]) {
    let made := key
    var copy : NamedParts[2]
    copy := fixed
    print("{*made} {copy[0].one.id}\n")
}

struct HandleHolder {
    handle : Handle
}

def cloned_with_copyable_parts(from : HandleHolder; list : array<Handle>) {
    let holder := from
    let handles := list
    print("{holder.handle.id} {length(handles)}\n")
}

[export]
def main {
    var other : Slot
    other.v = 6
    let s : Slot = other
    print("{s.v}\n")
    let cannot_copy = Slots(v = 6)
    print("{cannot_copy.v}\n")
}
