options gen2
options no_coverage
module _struct_home_outer shared public

require _struct_home_inner
require _struct_home_root
require _struct_home_generic

struct public HandleBox {
    one : Handle
    many : array<Handle>
    by_key : table<int; Handle>
    pair : Handle[2]
}

struct public SealedBox {
    one : Sealed
}

struct public PointerBox {
    one : Handle?
}

struct public Child : Base {
    own : Handle
}

struct public Tail : Middle {
    last : int
}

struct public LongPinned : Pinned {
    extra : int
}

struct public LongHandle : Handle {
    extra : int
}

def public finalize(var self : Shared) {
    g_finalize_log |> push("outer {self.id}")
}

def public clone(var dst : Shared; src : Shared) {
    dst.id = src.id + 200
}

struct public MixedBox {
    tagged : Tagged
    defaulted : Defaulted
    plain : Plain
    long_tagged : LongTagged
    long_sealed : LongSealed
    walker : Walker
    strider : Strider
    pinned : Pinned?
    long_pinned : LongPinned?
    seen_twice : Shared
    hub_leaf : HubLeaf
}

struct public MarkedBox {
    one : Marked
}

struct public Hidden {
    id : int
}

def private finalize(var self : Hidden) {
    g_finalize_log |> push("hidden {self.id}")
}

struct public StampBox {
    one : Stamp
}

struct public ParcelBox {
    one : Parcel
}

struct public LongStamp : Stamp {
    extra : int
}

struct public LongParcel : Parcel {
    extra : int
}

struct public LongWalker : Walker {
    extra : int
}

def public make_handles() : HandleBox {
    var box : HandleBox
    box.one.id = 1
    box.many |> emplace(Handle(id = 2))
    box.by_key |> emplace(7, Handle(id = 3))
    box.pair[0].id = 4
    box.pair[1].id = 5
    return <- box
}

def public make_sealed() : SealedBox => <- SealedBox(one = Sealed(id = 1))

def public make_pointer() : PointerBox => <- PointerBox(one = new Handle(id = 1))

def public make_child() : Child => <- Child(id = 1, own = Handle(id = 2))

def public make_stamp(id : int) : StampBox {
    var box : StampBox
    box.one.id = id
    return box
}

def public make_parcel() : ParcelBox => <- ParcelBox(one = Parcel(id = 1))

def public make_long_stamp() : LongStamp => LongStamp(id = 1, extra = 2)

def public make_long_parcel() : LongParcel => <- LongParcel(id = 1, extra = 2)

def public make_long_walker() : LongWalker => <- LongWalker(id = 1, extra = 2)

def public make_tail() : Tail => Tail(id = 1)

def public make_long_handle() : LongHandle => <- LongHandle(id = 1, extra = 2)

def public make_marked() : MarkedBox => MarkedBox(one = Marked(id = 1))

def public sweep_log() : array<string> {
    sweep()
    return <- take_finalize_log()
}

def public make_mixed() : MixedBox {
    var box : MixedBox
    box.tagged.id = 1
    box.defaulted.id = 1
    box.plain.id = 1
    box.long_tagged.id = 1
    box.long_tagged.extra = 2
    box.long_sealed.id = 1
    box.long_sealed.extra = 2
    box.walker.id = 1
    box.strider.id = 1
    box.pinned = new Pinned(id = 1)
    box.long_pinned = new LongPinned(id = 2)
    box.seen_twice.id = 1
    box.hub_leaf.id = 1
    return <- box
}
