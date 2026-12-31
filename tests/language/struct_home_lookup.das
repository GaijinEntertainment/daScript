options gen2

require dastest/testing_boost public
require _struct_home_outer
require _struct_home_root

struct GrandChild : Child {
    more : int
}

def finalize(var self : GrandChild) {
    delete super.self
}

var g_walker := make_mixed().walker
let g_strider := make_mixed().strider

[test(description = "delete and := call a struct's own finalize and clone, private ones too, and delete through a pointer calls the finalize, when its module is not required here")]
def test_struct_of_an_unrequired_module(t : T?) {
    t |> run("delete a member, an array, a table and a fixed array of it") @(t : T?) {
        var box <- make_handles()
        delete box.one
        delete box.many
        delete box.by_key
        delete box.pair
        let log <- take_finalize_log()
        t |> equal(log, ["handle 1", "handle 2", "handle 3", "handle 4", "handle 5"])
    }
    t |> run("clone it") @(t : T?) {
        var box <- make_handles()
        var one := box.one
        var many := box.many
        t |> equal(one.id, 101)
        t |> equal(many[0].id, 102)
        delete one
        delete many
        let log <- take_finalize_log()
        t |> equal(log, ["handle 101", "handle 102"])
        delete box
        let rest <- take_finalize_log()
        t |> equal(length(rest), 5)
    }
    t |> run("private functions of its module") @(t : T?) {
        var box <- make_sealed()
        var one := box.one
        t |> equal(one.id, 101)
        delete one
        delete box.one
        let log <- take_finalize_log()
        t |> equal(log, ["sealed 101", "sealed 1"])
    }
    t |> run("a pointer to it") @(t : T?) {
        var box <- make_pointer()
        unsafe {
            delete box.one
        }
        let log <- take_finalize_log()
        t |> equal(log, ["handle 1"])
    }
}

[test(description = "delete of a struct derived from one of an unrequired module finalizes its own fields and calls the ancestor's finalize, with and without delete super.self")]
def test_finalize_of_an_unrequired_ancestor(t : T?) {
    var child <- make_child()
    delete child
    let of_child <- take_finalize_log()
    t |> equal(of_child, ["handle 2", "base 1"])
    var grand : GrandChild
    grand.id = 3
    grand.own.id = 4
    delete grand
    let of_grand <- take_finalize_log()
    t |> equal(of_grand, ["handle 4", "base 3"])
}

[test(description = "= and <- of a struct from a module this one does not require call the private operators that module has for it")]
def test_assign_operators_of_an_unrequired_module(t : T?) {
    let from = make_stamp(1)
    var into = make_stamp(2)
    into.one = from.one
    t |> equal(into.one.id, from.one.id + 100)
    let parcel <- make_parcel()
    let before = parcel.one.id
    var target : ParcelBox
    target.one <- parcel.one
    t |> equal(target.one.id, before + 100)
}

[test(description = "= and <- of a derived struct call the private operators that the unrequired module of its ancestor has, and keep the field the struct adds")]
def test_assign_operators_of_an_unrequired_ancestor(t : T?) {
    let stamp = make_long_stamp()
    var stamp_copy = make_long_stamp()
    stamp_copy.extra = 0
    let before = stamp.id
    stamp_copy = stamp
    t |> equal(stamp_copy.id, before + 100)
    t |> equal(stamp_copy.extra, 2)
    var parcel <- make_long_parcel()
    var target <- make_long_parcel()
    target.extra = 0
    let parcel_before = parcel.id
    target <- parcel
    t |> equal(target.id, parcel_before + 100)
    t |> equal(target.extra, 2)
    let stamp_init = stamp
    t |> equal(stamp_init.id, before + 100)
    t |> equal(stamp_init.extra, 2)
    let parcel_init <- target
    t |> equal(parcel_init.id, parcel_before + 200)
    t |> equal(parcel_init.extra, 2)
}

[test(description = "a let is initialized with := from a derived struct through the clone of its ancestor when the ancestor has an iterator")]
def test_clone_of_a_derived_struct_with_an_iterator(t : T?) {
    let walker <- make_long_walker()
    let walker_copy := walker
    t |> equal(walker_copy.id, walker.id + 100)
    t |> equal(walker_copy.extra, 2)
}

[test(description = "the finalize of the nearest ancestor runs when only a farther ancestor's is in sight here")]
def test_nearest_ancestor_wins(t : T?) {
    var tail = make_tail()
    delete tail
    let log <- take_finalize_log()
    t |> equal(log, ["middle 1"])
}

[test(description = "a clone of an unrequired module that takes any source runs, one that module only requires does not, and an ancestor's runs for the parent part of a derived struct")]
def test_clone_of_the_struct_module_only(t : T?) {
    let box <- make_mixed()
    let tagged := box.tagged
    t |> equal(tagged.id, 101)
    let plain := box.plain
    t |> equal(plain.id, 1)
    t |> equal(plain.foreign, 0)
    let marked = make_marked()
    let copied := marked.one
    t |> equal(copied.foreign, 1)
    let hub_leaf := box.hub_leaf
    t |> equal(hub_leaf.id, 101, "the generic of the ancestor is in sight here")
    let long_tagged := box.long_tagged
    t |> equal(long_tagged.id, 101)
    t |> equal(long_tagged.extra, 2)
    var long_sealed := box.long_sealed
    t |> equal(long_sealed.id, 101)
    t |> equal(long_sealed.extra, 2)
    delete long_sealed
    let of_sealed <- take_finalize_log()
    t |> equal(of_sealed, ["sealed 101"])
    let long_handle <- make_long_handle()
    var raw_box <- make_mixed()
    raw_box.long_tagged !:= box.long_tagged
    t |> equal(raw_box.long_tagged.id, 1, "a raw clone runs no operator of the ancestor")
    var copy := long_handle
    t |> equal(copy.id, 101)
    t |> equal(copy.extra, 2)
    delete copy
    let log <- take_finalize_log()
    t |> equal(log, ["handle 101"])
}

[test(description = "a finalize of an unrequired module that needs a default argument is left alone, and a private one of a required module runs")]
def test_which_finalize_is_taken(t : T?) {
    var box <- make_mixed()
    delete box.defaulted
    let none <- take_finalize_log()
    t |> equal(length(none), 0)
    var hidden = Hidden(id = 1)
    delete hidden
    let log <- take_finalize_log()
    t |> equal(log, ["hidden 1"])
}

[test(description = "the clone of an unrequired module copies a struct that has an iterator")]
def test_clone_of_a_struct_with_an_iterator(t : T?) {
    let box <- make_mixed()
    var walker := box.walker
    walker.id ++
    t |> equal(walker.id, 102)
}

[test(description = "delete calls the generic finalize of an unrequired module, a private one, and one that takes any type runs for a derived struct and a tuple, but not for a class nor ahead of one that names the struct")]
def test_generic_finalize(t : T?) {
    var box <- make_mixed()
    delete box.walker
    delete box.strider
    let of_steps <- take_finalize_log()
    t |> equal(of_steps, ["steps 1", "steps 1"])
    delete box.hub_leaf
    let of_leaf <- take_finalize_log()
    t |> equal(of_leaf, ["hub leaf 1"], "the generic of the ancestor is in sight here")
    let swept <- sweep_log()
    t |> equal(swept, ["named 1", "any", "any", "root 4"])
}

[test(description = "a let, and a var or let whose struct has a generic clone, are initialized with := from a struct that has an iterator, locals and globals")]
def test_clone_into_a_let_and_by_a_generic(t : T?) {
    let box <- make_mixed()
    var strider := box.strider
    strider.id ++
    t |> equal(strider.id, 102)
    let fixed_walker := box.walker
    t |> equal(fixed_walker.id, 101)
    let fixed_strider := box.strider
    t |> equal(fixed_strider.id, 101)
    t |> equal(g_walker.id, 101)
    t |> equal(g_strider.id, 101)
}

[test(description = "a finalize of an unrequired module that takes the pointer itself runs alone on delete of the pointer, and of a pointer to a derived struct")]
def test_finalize_of_a_pointer(t : T?) {
    var box <- make_mixed()
    let kept = box.pinned
    delete box.pinned
    t |> success(box.pinned == null)
    t |> equal(kept.id, 1)
    unsafe { // nolint:STYLE024 - LongPinned?& to Pinned?& needs it
        delete box.long_pinned
    }
    t |> success(box.long_pinned == null)
    let log <- take_finalize_log()
    t |> equal(log, ["pinned 1", "pinned 2"])
}

[test(description = "the finalize and clone a required module has for a struct win over those of the struct's own module")]
def test_visible_functions_come_first(t : T?) {
    var box <- make_mixed()
    let copy := box.seen_twice
    t |> equal(copy.id, 201)
    delete box.seen_twice
    let log <- take_finalize_log()
    t |> equal(log, ["outer 1"])
}
