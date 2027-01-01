options gen2
require dastest/testing_boost public
require _assign_operator_late
require _assign_operator_mod
require _assign_operator_scalars
require daslib/static_let

typedef distinct SoundHandle = uint

def operator =(var dst : SoundHandle&; src : int) {
    dst !== SoundHandle(uint(src))
}

def operator =(var dst : uint&; src : SoundHandle) {
    dst !== *src
}

def operator !=(h : SoundHandle; z : int) : bool => *h != uint(z)

struct Sfx {
    hit : uint
    current : SoundHandle = 5
}

var g_handle : SoundHandle = 7

struct Counted {
    value : int
    copies : int
}

def operator =(var dst : Counted&; src : Counted) {
    dst !== src
    dst.copies++
}

def operator :=(var dst : Counted&; src : Counted) {
    dst !:= src
    dst.copies += 100
}

struct Box {
    items : array<int>
    moves : int
}

def operator <-(var dst : Box&; var src : array<int>) {
    dst.items <- src
    dst.moves++
}

class Holder {
    h : uint
    def operator =(src : int) {
        h = uint(src) * 2u
    }
}

[test(description = "a user operator = on a distinct type serves initialization of locals, globals and struct fields as well as assignment, with the distinct type on either side")]
def test_distinct_assign_operator(t : T?) {
    t |> run("init at every site goes through operator =") @(t : T?) {
        let local : SoundHandle = 3
        t |> equal(*local, 3u)
        t |> equal(*g_handle, 7u)
        let sfx = Sfx()
        t |> equal(*sfx.current, 5u)
        let made = Sfx(hit = 1u, current = 9)
        t |> equal(*made.current, 9u)
    }
    t |> run("assignment and comparison") @(t : T?) {
        var current : SoundHandle = 3
        t |> success(current != 0)
        current = 0
        t |> success(!(current != 0))
        t |> equal(*current, 0u)
    }
    t |> run("either side may be the distinct type") @(t : T?) {
        var sfx = Sfx()
        sfx.hit = SoundHandle(11u)
        t |> equal(sfx.hit, 11u)
        let raw : uint = SoundHandle(12u)
        t |> equal(raw, 12u)
    }
}

[test(description = "a same-type operator = or := replaces the builtin copy and clone at assignment and at init, while the raw !== and !:= forms stay the builtin ones")]
def test_same_type_overload_and_raw_forms(t : T?) {
    t |> run("an overload on the exact type wins over the builtin copy") @(t : T?) {
        var src : Counted
        src.value = 1
        var dst : Counted
        dst = src
        t |> equal(dst.value, 1)
        t |> equal(dst.copies, 1)
        let init : Counted = src
        t |> equal(init.copies, 1)
    }
    t |> run("init from a make-struct temporary runs the operator as well") @(t : T?) {
        let made = Counted(value = 4, copies = 0)
        t |> equal(made.copies, 1)
    }
    t |> run("the raw copy is the builtin copy") @(t : T?) {
        var src : Counted
        src.value = 2
        var dst : Counted
        dst !== src // nolint:STYLE011 the raw copy has no declaration form; the statement is the subject
        t |> equal(dst.value, 2)
        t |> equal(dst.copies, 0)
    }
    t |> run("clone overload and its raw form") @(t : T?) {
        var src : Counted
        src.value = 3
        var viaOp : Counted
        viaOp := src
        t |> equal(viaOp.copies, 100)
        var raw : Counted
        raw !:= src // nolint:STYLE011 the raw clone has no declaration form; the statement is the subject
        t |> equal(raw.copies, 0)
    }
}

[test(description = "<- dispatches to a user operator <- at init and at assignment, while the raw !<- is the builtin move")]
def test_move_operator(t : T?) {
    t |> run("<- dispatches to operator <-, at init and at assignment") @(t : T?) {
        var first <- [1, 2, 3]
        var box : Box <- first
        t |> equal(length(box.items), 3)
        t |> equal(box.moves, 1)
        t |> equal(length(first), 0)
        var second <- [4]
        box <- second
        t |> equal(length(box.items), 1)
        t |> equal(box.moves, 2)
    }
    t |> run("the raw move is the builtin move") @(t : T?) {
        var a, b : Box
        b.moves = 5
        a !<- b // nolint:PERF030 a is fresh; the raw move has no declaration form to fold into
        t |> equal(a.moves, 5)
        t |> equal(b.moves, 0)
    }
}

struct Wrap {
    v : int
}

def operator =(var dst : Wrap&; src : auto(TT)) {
    dst.v = int(src) * 10
}

struct Sink {
    got : int
}

def operator =(var dst : Sink&; var src : array<int>) {
    dst.got = length(src)
    src |> push(0)
}

[test(description = "a generic operator = and one taking a var source serve initialization exactly as they serve assignment")]
def test_init_reaches_generic_and_mutable_source_overloads(t : T?) {
    t |> run("a generic operator = serves init the way it serves assignment") @(t : T?) {
        var w : Wrap = 3.5f
        t |> equal(w.v, 30)
        w = 4
        t |> equal(w.v, 40)
        let made = WrapBox(w = 2.5f)
        t |> equal(made.w.v, 20)
    }
    t |> run("an operator = taking var src sees the mutable source at init") @(t : T?) {
        var arr <- [1, 2]
        var s : Sink = arr
        t |> equal(s.got, 2)
        t |> equal(length(arr), 3)
        s = arr
        t |> equal(s.got, 3)
        t |> equal(length(arr), 4)
    }
}

[inline]
def pass_through(src : Counted) : Counted => src

def with_finally(src : Counted) : int {
    let held : Counted = src
    var total = 0
    {
        total += held.copies
    } finally {
        total += held.copies * 10
    }
    return total
}

[test(description = "the copies the compiler makes for an inlined return and for a let relocated into finally do not run the user operator = a second time")]
def test_compiler_made_copies_stay_builtin(t : T?) {
    t |> run("an inlined return store does not run the operator a second time") @(t : T?) {
        var src : Counted
        src.value = 8
        let got : Counted = pass_through(src)
        t |> equal(got.value, 8)
        t |> equal(got.copies, 1)
    }
    t |> run("a let relocated for finally still runs the operator once") @(t : T?) {
        var src : Counted
        src.value = 9
        t |> equal(with_finally(src), 11)
    }
}

struct WrapBox {
    w : Wrap
}

struct Tracked {
    value : int
    log : int
}

def operator :=(var dst : Tracked&; src : Tracked) {
    dst !:= src
    dst.log += 100
}

def operator <-(var dst : Tracked&; var src : Tracked) {
    dst !<- src
    dst.log++
}

struct Node {
    v : int
}

struct Owner {
    p : Node?
}

def operator <-(var dst : Owner&; var src : Node?&) {
    dst.p = src
    src = null
}

struct Pt {
    a : int
    b : int
}

def operator <-(var dst : Sink&; src : Pt) {
    dst.got = src.a + src.b
}

def count_in_generator(src : Counted) : int {
    var total = -1
    for (n in generator<int> {
        var c : Counted = src
        yield c.copies
        return false
    }) {
        total = n
    }
    return total
}

def return_in_loop(src : Counted) : Counted {
    for (_i in range(2)) {
        {
            return src
        } finally {
            g_finally_hits++
        }
    }
    return src
}

var g_finally_hits = 0

[test(description = "a clone init runs only operator :=, and generator locals, ternaries with an inlined arm, returns in a loop with finally and lambda captures run the user operator = at most once")]
def test_every_copy_the_compiler_makes_is_builtin(t : T?) {
    t |> run("a clone init runs operator := and not operator <- after it") @(t : T?) {
        var src : Tracked
        src.value = 5
        let viaOp : Tracked := src
        t |> equal(viaOp.log, 100)
        var glob : Tracked
        glob := src
        t |> equal(glob.log, 100)
    }
    t |> run("a generator local with a written type runs the operator once") @(t : T?) {
        var src : Counted
        src.value = 6
        t |> equal(count_in_generator(src), 1)
    }
    t |> run("a ternary with an inlined arm runs the operator once") @(t : T?) {
        var src : Counted
        src.value = 7
        let other = Counted()
        let pick = src.value > 3
        let got : Counted = pick ? pass_through(src) : other
        t |> equal(got.value, 7)
        t |> equal(got.copies, 1)
    }
    t |> run("a return inside a loop with finally stays a builtin copy") @(t : T?) {
        var src : Counted
        src.value = 8
        let got : Counted = return_in_loop(src)
        t |> equal(got.value, 8)
        t |> equal(got.copies, 1)
        t |> equal(g_finally_hits, 1)
    }
    t |> run("a lambda capture is a builtin copy") @(t : T?) {
        var src : Counted
        src.value = 9
        let peek = @() : int {
            return src.copies
        }
        t |> equal(invoke(peek), 0)
    }
}

[test(description = "a user operator <- taking the source by reference empties a pointer source at init as at assignment, and one taking a const source serves init")]
def test_init_reaches_the_source_by_reference(t : T?) {
    t |> run("a pointer source moved at init is emptied like at assignment") @(t : T?) {
        var first = new Node(v = 1)
        var owner : Owner <- first
        t |> success(first == null)
        t |> equal(owner.p.v, 1)
        unsafe {
            delete owner.p
        }
        var second = new Node(v = 2)
        owner <- second
        t |> success(second == null)
        t |> equal(owner.p.v, 2)
        unsafe {
            delete owner.p
        }
    }
    t |> run("an operator <- taking a const source serves init") @(t : T?) {
        let pt = Pt(a = 1, b = 2)
        let s : Sink <- pt
        t |> equal(s.got, 3)
    }
}

[test(description = "the raw !:= reaches the builtin generic clone of an array and the raw !<- accepts a table literal")]
def test_raw_forms_keep_builtin_clones(t : T?) {
    t |> run("a raw clone still reaches the builtin generic clone of an array") @(t : T?) {
        var src <- [1, 2, 3]
        var dst : array<int>
        dst !:= src
        t |> equal(length(dst), 3)
        t |> equal(length(src), 3)
    }
    t |> run("a raw move takes a table literal on the right") @(t : T?) {
        var tab : table<int; int>
        tab !<- { 1 => 2 } // nolint:PERF030,STYLE011 the raw move has no declaration form; the statement is the subject
        t |> equal(length(tab), 1)
    }
}

def operator <-(var dst : Box&; var src : Box) {
    dst !<- src // nolint:PERF030 the raw move IS this operator's primitive; the test's targets hold no container contents
    dst.moves += 10
}

[inline]
def pick(src : Counted; other : Counted; first : bool) : Counted {
    if (first) {
        return src
    }
    return other
}

def with_finally_early_out(src : Counted; bail : bool) : int {
    var total = 0
    let held : Counted = src
    {
        if (bail) {
            return -1
        }
        total += held.copies
    } finally {
        total += held.copies * 10
    }
    return total
}

[test(description = "the raw move skips a same-type operator <- the plain move takes, inlined two-return results, finally lets after an early out and yielded values run operator = at most once, and an operator from another module serves init and assignment")]
def test_more_compiler_made_copies(t : T?) {
    t |> run("the raw move skips a same-type operator <- that the plain move takes") @(t : T?) {
        var a, b : Box
        b.moves = 5
        a !<- b // nolint:PERF030 a is fresh; the raw move has no declaration form to fold into
        t |> equal(a.moves, 5)
        var c : Box
        c.moves = 6
        a <- c
        t |> equal(a.moves, 16)
    }
    t |> run("an inlined function with two returns stores its result raw") @(t : T?) {
        var src : Counted
        src.value = 10
        let other = Counted()
        let got : Counted = pick(src, other, true)
        t |> equal(got.value, 10)
        t |> equal(got.copies, 1)
    }
    t |> run("a let used in a finally after an early out still runs the operator once") @(t : T?) {
        var src : Counted
        src.value = 11
        t |> equal(with_finally_early_out(src, false), 11)
        t |> equal(with_finally_early_out(src, true), -1)
    }
    t |> run("a yielded value is a builtin copy") @(t : T?) {
        var src : Counted
        src.value = 12
        var seen = -1
        for (c in generator<Counted> {
            yield src
            return false
        }) {
            seen = c.copies
        }
        t |> equal(seen, 0)
    }
    t |> run("an operator declared in another module serves init and assignment here") @(t : T?) {
        var rm : Remote = 2
        t |> equal(rm.r, 6)
        rm = 3
        t |> equal(rm.r, 9)
    }
}

struct Wide {
    tag : int
}

def operator =(var dst : Wide&; src : auto(TT)) {
    dst.tag = 1
}

def operator =(var dst : Wide&; src : array<auto(TT)>) {
    dst.tag = 2 + length(src)
}

struct Keyed {
    value : int = 0
    copies : int = 0
}

struct KeyedHolder {
    @safe_when_uninitialized k : Keyed
}

def operator =(var dst : Keyed&; src : Keyed) {
    dst !== src
    dst.copies++
}

[test(description = "init picks among two generic operator = overloads by specialization as assignment does, and init from a table read of a type with field defaults runs the operator once")]
def test_init_resolution_matches_assignment(t : T?) {
    t |> run("two generic overloads resolve by specialization at init as at assignment") @(t : T?) {
        let arr <- [1, 2, 3]
        var w : Wide = arr
        t |> equal(w.tag, 5)
        w = 4
        t |> equal(w.tag, 1)
        let w2 : Wide = 7
        t |> equal(w2.tag, 1)
    }
    t |> run("an init from a table read of a type with field defaults still runs the operator") @(t : T?) {
        var tab : table<int; Keyed>
        tab[1].value = 9
        let got : Keyed = tab[1]
        t |> equal(got.value, 9)
        t |> equal(got.copies, 1)
        var again = Keyed()
        again = tab[1]
        t |> equal(again.copies, 1)
        let held = KeyedHolder(k = tab[1])
        t |> equal(held.k.value, 9)
        t |> equal(held.k.copies, 1)
    }
}

[test(description = "an operator = declared inside a class takes self as the destination of a dereferenced assignment")]
def test_class_operator(t : T?) {
    t |> run("an operator = declared in a class takes self as the destination") @(t : T?) {
        var holder = new Holder()
        *holder = 21
        t |> equal(holder.h, 42u)
        unsafe {
            delete holder
        }
    }
}

struct LateCopied {
    v : int
}

struct LateMoved {
    v : int
}

struct LateCloned {
    v : int
}

struct LateClonedPart {
    part : LateCloned
}

struct LateDeleted {
    v : int
}

var g_late_finalize_count = 0

[test(description = "a =, <-, := or delete ahead of a user operator whose signature names a later typedef waits for that operator, and does not take the built-in copy, move, clone or finalizer, and neither does a clone of a struct or an array that holds the type")]
def test_assignment_ahead_of_unresolved_signature(t : T?) {
    var copy_to, copy_from : LateCopied
    copy_from.v = 4
    copy_to = copy_from
    t |> equal(copy_to.v, 104)
    var move_to, move_from : LateMoved
    move_from.v = 6
    move_to <- move_from
    t |> equal(move_to.v, 106)
    var clone_to, clone_from : LateCloned
    clone_from.v = 5
    clone_to := clone_from
    t |> equal(clone_to.v, 105)
    var part_to : LateClonedPart
    let part_from = LateClonedPart(part = clone_from)
    part_to := part_from
    t |> equal(part_to.part.v, 105)
    var list_to : array<LateCloned>
    let list_from = [clone_from]
    list_to := list_from
    t |> equal(list_to[0].v, 105)
    var deleted : LateDeleted
    delete deleted
    t |> equal(g_late_finalize_count, 1)
}

[test(description = "a local initialized ahead of a user operator = whose signature names a later typedef runs that operator when nothing else in the module needs a second inference pass")]
def test_init_ahead_of_unresolved_signature(t : T?) {
    t |> equal(late_local(Late(id = 1)), 101)
}

def operator =(var a : LateCopiedValue&; b : LateCopiedValue) {
    a.v = b.v + 100
}

def operator <-(var a : LateMovedValue&; b : LateMovedValue&) {
    a.v = b.v + 100
}

def clone(var a : LateClonedValue; b : LateClonedValue) {
    a.v = b.v + 100
}

def finalize(var _a : LateDeletedValue) {
    g_late_finalize_count ++
}

typedef LateCopiedValue = LateCopied

typedef LateMovedValue = LateMoved

typedef LateClonedValue = LateCloned

typedef LateDeletedValue = LateDeleted

var g_step_assignments = 0

struct StepValue {
    value : int
}

def operator =(var dst : StepValue&; src : int) {
    g_step_assignments ++
    dst.value = src * 10 + g_step_assignments
}

struct WithStepValue {
    hit : uint
    current : StepValue = 5
}

[test(description = "a struct literal names a field that goes through an operator = with a side effect: the field's default is assigned first, then the value the literal names")]
def test_assign_operator_with_an_effect_in_a_struct_literal(t : T?) {
    g_step_assignments = 0
    let made = WithStepValue(hit = 1u, current = 9)
    t |> equal(made.hit, 1u)
    t |> equal(made.current.value, 92)
    t |> equal(g_step_assignments, 2)
}

def private values_without_assigns(t : T?; var source : iterator<int>) : array<int> {
    var values <- [for (x in source); x]
    t |> equal(g_scalar_assigns, 0, "calls of the operator")
    g_scalar_assigns = 0
    return <- values
}

[test(description = "capturing an int in a lambda or a generator does not run an operator = for int that the module declares")]
def test_scalar_capture_skips_the_assign_operator(t : T?) {
    g_scalar_assigns = 0
    t |> equal([7], values_without_assigns(t, generator_with_a_capture(7)))
    let peek <- lambda_with_a_capture(7)
    t |> equal(invoke(peek), 7)
    t |> equal(g_scalar_assigns, 0, "calls of the operator")
}

[test(description = "the locals the compiler makes for a generator's loops and gotos and for the delete of a class do not run an operator = for int or bool that the module declares")]
def test_compiler_made_locals_skip_the_assign_operator(t : T?) {
    g_scalar_assigns = 0
    t |> equal([0, 1, 2, 10], values_without_assigns(t, generator_with_loops()))
    t |> equal([0, 1, 4], values_without_assigns(t, generator_with_a_goto_out_of_loops()))
    t |> equal([1, 2], values_without_assigns(t, generator_with_a_label()))
    t |> equal([1, 2, 3], values_without_assigns(t, generator_with_a_computed_goto(77)))
    make_and_delete_a_class()
    t |> equal(g_scalar_assigns, 0, "calls of the operator")
}

struct Root {
    id : int
}

def operator =(var dst : Root&; src : Root) {
    dst.id = src.id + 100
}

def operator :=(var dst : Root&; src : Root) {
    dst.id = src.id + 200
}

def operator <-(var dst : Root&; var src : Root&) {
    dst.id = src.id + 300
    src.id = -1
}

def operator :=(var dst : Root&; src : int) {
    dst.id = src
}

struct Middle : Root {
    name : string
    counted : Counted
}

struct Leaf : Middle {
    extra : int
}

struct Listed : Middle {
    items : array<int>
}

struct HoldsListed {
    held : Listed
}

[test(description = "between two values of a derived struct with no operator of its own, =, := and <- run the operator of an ancestor for its fields and then copy, clone or move the fields of every level below it")]
def test_ancestor_operator_keeps_derived_fields(t : T?) {
    t |> run("=") @(t : T?) {
        var from : Leaf  // nolint:STYLE013 - an initializer runs the operator
        from.id = 1
        from.name = "leaf"
        from.extra = 7
        var to : Leaf
        to = from
        t |> equal(to.id, 101)
        t |> equal(to.name, "leaf")
        t |> equal(to.extra, 7)
        t |> equal(to.counted.copies, 0, "a field is copied as in a built-in copy")
        let made = from
        t |> equal(made.id, 101)
        t |> equal(made.extra, 7)
        let literal = Leaf(id = 1, name = "literal", extra = 8)
        t |> equal(literal.id, 101)
        t |> equal(literal.name, "literal")
        t |> equal(literal.extra, 8)
    }
    t |> run(":=") @(t : T?) {
        var from : Listed  // nolint:STYLE013 - an initializer runs the operator
        from.id = 1
        from.name = "listed"
        from.items |> push(5)
        var to : Listed
        to := from
        from.items[0] = 6
        t |> equal(to.id, 201)
        t |> equal(to.name, "listed")
        t |> equal(to.items, [5])
        t |> equal(to.counted.copies, 100, "a field is cloned by its own operator")
        let made := to
        t |> equal(made.id, 401)
        t |> equal(made.items, [5])
        var many : array<Listed>
        many |> push_clone(to)
        let copies := many
        t |> equal(copies[0].id, 601)
        t |> equal(copies[0].items, [5])
        var holder : HoldsListed
        holder.held.name = "held"
        let held := holder
        t |> equal(held.held.id, 200)
        t |> equal(held.held.name, "held")
    }
    t |> run("<-") @(t : T?) {
        var from : Listed  // nolint:STYLE013 - an initializer runs the operator
        from.id = 1
        from.name = "listed"
        from.items |> push(5)
        var to : Listed
        to <- from
        t |> equal(to.id, 301)
        t |> equal(to.name, "listed")
        t |> equal(to.items, [5])
        t |> equal(from.id, -1)
        t |> equal(length(from.items), 0)
        let made <- to
        t |> equal(made.id, 601)
        t |> equal(made.items, [5])
    }
}

[test(description = "a clone of an ancestor's value or of an int into a derived struct runs the ancestor's operator := and leaves the added fields alone, and between two derived structs every field that both have is cloned")]
def test_ancestor_operator_between_levels(t : T?) {
    var root : Root
    root.id = 1
    var leaf : Leaf  // nolint:STYLE013 - an initializer runs the operator
    leaf.name = "kept"
    leaf.extra = 7
    leaf := root
    t |> equal(leaf.id, 201)
    t |> equal(leaf.name, "kept")
    leaf := 5
    t |> equal(leaf.id, 5)
    t |> equal(leaf.name, "kept")
    var middle : Middle
    middle.name = "middle"
    leaf := middle
    t |> equal(leaf.id, 200)
    t |> equal(leaf.name, "middle")
    t |> equal(leaf.extra, 7)
    leaf.name = "leaf"
    middle := leaf
    t |> equal(middle.id, 400)
    t |> equal(middle.name, "leaf")
    var listed : Listed
    listed.items |> push(5)
    listed := leaf
    t |> equal(listed.id, 400)
    t |> equal(listed.name, "leaf", "siblings share the fields of Middle")
    t |> equal(listed.items, [5])
}

struct FixedTag : Root {
    size : int const = 2
    origin : int? const
    counted : Counted const
}

[test(description = "=, := and <- of a derived struct through the operator of its ancestor write its constant fields too, and := clones each with the operator of its type")]
def test_ancestor_operator_writes_constant_fields(t : T?) {
    var number = 7
    var from = FixedTag(size = 9, origin = unsafe(addr(number)))
    from.id = 1
    var to = FixedTag(id = 0)
    to = from
    t |> equal(to.id, 101)
    t |> equal(to.size, 9)
    t |> equal(to.counted.copies, from.counted.copies)
    var cloned = FixedTag(id = 0)
    cloned := from
    t |> equal(cloned.id, 201)
    t |> equal(cloned.size, 9)
    t |> equal(*cloned.origin, 7)
    t |> equal(cloned.counted.copies, from.counted.copies + 100)
    var moved = FixedTag(id = 0)
    moved <- from
    t |> equal(moved.id, 301)
    t |> equal(moved.size, 9)
}

struct OwnPlain : Root {
    name : string
}

def operator :=(var dst : OwnPlain&; src : OwnPlain) {
    cast<Root>(dst) := src
    dst.id = -dst.id
    dst.name = "own"
}

struct OwnPlainLeaf : OwnPlain {
    extra : int
}

struct OwnGeneric : Root {
    name : string
}

def operator :=(var dst : OwnGeneric&; src : auto) {
    dst.id = -src.id
    dst.name = "generic"
}

[test(description = "a derived struct's own operator := wins over the one of its ancestor, a generic one that names the struct included, reaches the ancestor's with a cast, and serves as the nearest one for the structs below it")]
def test_own_operator_wins_over_the_ancestor(t : T?) {
    var plain : OwnPlain
    plain.id = 3
    let plain_clone := plain
    t |> equal(plain_clone.id, -203)
    t |> equal(plain_clone.name, "own")
    var leaf : OwnPlainLeaf  // nolint:STYLE013 - an initializer runs the operator
    leaf.id = 3
    leaf.extra = 7
    let leaf_clone := leaf
    t |> equal(leaf_clone.id, -203)
    t |> equal(leaf_clone.name, "own")
    t |> equal(leaf_clone.extra, 7)
    var generic : OwnGeneric
    generic.id = 3
    let generic_clone := generic
    t |> equal(generic_clone.id, -3)
    t |> equal(generic_clone.name, "generic")
}

class Shape {
    id : int
    def kind : string => "shape"
}

def operator :=(var dst : Shape&; src : Shape) {
    dst.id = src.id + 200
}

class Crate : Shape {
    private title : string
    size : int const = 2
    def override kind : string => "crate {title} {size}"
    def lid : string => "crate lid"
    def set_title(value : string) {
        title = value
    }
}

class OpenCrate : Crate {
    def override lid : string => "none"
}

[test(description = "a clone of a derived class through the operator of its ancestor copies private and constant fields too, and leaves the methods of the destination alone")]
def test_ancestor_operator_keeps_class_methods(t : T?) {
    var open = new OpenCrate(id = 1, size = 9)
    open->set_title("open")
    var from : Crate? = open
    var to = new Crate()
    *to := *from
    t |> equal(to.id, 201)
    t |> equal(to->kind(), "crate open 9")
    t |> equal(to->lid(), "crate lid")
    unsafe {
        delete open
        delete to
    }
}

struct Steps {
    count : int
    each_step : iterator<int>
}

def operator :=(var dst : Steps&; src : Steps) {
    dst.count = src.count + 1
}

struct Walk : Root {
    steps : Steps
}

struct Tick {
    count : int
}

def operator :=(var dst : Tick&; src : Tick) {
    dst.count = src.count + 1
}

def operator :=(var dst : Tick&; var src : Tick& ==const) {
    dst.count = src.count + 10
    src.count = 0
}

struct Ticking : Root {
    tick : Tick const
}

struct Graded {
    id : int
}

[unsafe_operation]
def operator :=(var dst : Graded&; src : auto) {
    dst.id = 1
}

def operator :=(var dst : Graded&; src : Graded | int) {
    dst.id = 2
}

struct Grading : Root {
    grade : Graded
}

[test(description = "a clone through the operator of an ancestor clones an added field by the operator := of its type, for a type with no built-in clone too, passes a constant field as a constant source, and needs unsafe only when the most specialized generic does")]
def test_ancestor_operator_clones_fields_by_their_operators(t : T?) {
    var walk : Walk
    walk.steps.count = 5
    var walk_copy : Walk
    walk_copy := walk
    t |> equal(walk_copy.id, 200)
    t |> equal(walk_copy.steps.count, 6)
    var ticking = Ticking(tick = Tick(count = 5))
    var ticking_copy : Ticking
    ticking_copy := ticking
    t |> equal(ticking_copy.tick.count, 6)
    t |> equal(ticking.tick.count, 5)
    var grading : Grading
    grading.id = 5
    var grading_copy : Grading
    grading_copy := grading
    t |> equal(grading_copy.id, 205)
    t |> equal(grading_copy.grade.id, 2)
}

[test(description = "a derived struct is cloned through the operator of its ancestor both in the module that declares it and in this one")]
def test_ancestor_operator_used_in_two_modules(t : T?) {
    let leaf = RemoteLeaf(id = 1, name = "leaf")
    let made := leaf
    t |> equal(made.id, 201)
    t |> equal(made.name, "leaf")
    t |> equal(id_of_clone(leaf), 201)
}

struct UnsafeRoot {
    id : int
}

[unsafe_operation]
def operator =(var dst : UnsafeRoot&; src : UnsafeRoot) {
    dst.id = src.id + 1
}

struct UnsafeLeaf : UnsafeRoot {
    name : string
}

struct OpenRoot {
    id : int
}

def operator :=(var dst : OpenRoot&; src : OpenRoot | #) {
    dst.id = src.id + 200
}

struct OpenLeaf : OpenRoot {
    name : string
}

struct OwnTemporary : OpenRoot {
    name : string
}

def operator :=(var dst : OwnTemporary&#; src : OwnTemporary) {
    dst.id = src.id + 7
}

def clone_into_temporary(var target : OwnTemporary&#; source : OwnTemporary) {
    target := source
}

def clone_of_temporary(source : OpenLeaf#) : OpenLeaf {
    var made : OpenLeaf
    made := source
    return made
}

struct UnsafeHandle {
    id : int
}

[unsafe_operation]
def operator :=(var dst : UnsafeHandle&; src : UnsafeHandle) {
    dst.id = src.id + 1
}

struct LongUnsafeHandle : UnsafeHandle {
    tail : int
}

def add_id(base : int; handle : UnsafeHandle) : int => base + handle.id

[test(description = "a := initialization runs an unsafe operator := inside unsafe for a local, a derived struct, a tuple field and a named argument, and an unsafe operator = for a copyable struct with no operator := of its own")]
def test_unsafe_operator_at_a_clone_initialization(t : T?) {
    let from = UnsafeHandle(id = 1)
    let long = LongUnsafeHandle(id = 1, tail = 5)
    let root : UnsafeRoot
    unsafe {
        let local := from
        t |> equal(local.id, 2)
        let derived := long
        t |> equal(derived.id, 2)
        t |> equal(derived.tail, 5)
        let pair = (number = 1, handle := from)
        t |> equal(pair.handle.id, 2)
        t |> equal(add_id([base = 10, handle := from]), 12)
        let through_copy := root
        t |> equal(through_copy.id, 1)
    }
}

struct UnsafeSlot {
    id : int
}

[unsafe_operation]
def operator =(var dst : UnsafeSlot&; src : UnsafeSlot) {
    dst.id = src.id + 1
}

struct NamedHandle {
    id : int
    name : string
}

[unsafe_operation]
def operator :=(var dst : NamedHandle&; src : NamedHandle | #) {
    dst.id = src.id + 1
    dst.name := src.name
}

struct HandleParts {
    one : NamedHandle
    pair : NamedHandle[2]
    list : array<NamedHandle>
    by_id : table<int; NamedHandle>
    name : string
}

struct NamedHandleLeaf : NamedHandle {
    tail : string
}

struct HandleRoot {
    id : int
}

def operator :=(var dst : HandleRoot&; src : HandleRoot | #) {
    dst.id = src.id + 10
}

struct HandleLeaf : HandleRoot {
    list : array<NamedHandle>
}

[test(description = "inside unsafe, a clone runs the unsafe operator := of an array element, a table value, a field of a temporary struct, a field that a derived struct adds and an ancestor of the element, and push_clone, push and clone_to_move run the operator of their value")]
def test_unsafe_operator_of_a_part(t : T?) {
    var from : HandleParts
    from.one.id = 1
    from.pair[1].id = 2
    from.list |> push(NamedHandle(id = 3))
    from.by_id |> insert(1, NamedHandle(id = 4))
    var leaf : HandleLeaf
    leaf.id = 5
    leaf.list |> push(NamedHandle(id = 6))
    unsafe {
        var list : array<NamedHandle>
        list := from.list
        t |> equal(list[0].id, 4)
        list |> push_clone(from.one)
        t |> equal(list[1].id, 2)
        let made := from.list
        t |> equal(made[0].id, 4)
        let made_by_call <- clone_to_move(from.list)
        t |> equal(made_by_call[0].id, 4)
        var parts : HandleParts
        parts := reinterpret<HandleParts#>(from)
        t |> equal(parts.one.id, 2)
        t |> equal(parts.pair[1].id, 3)
        t |> equal(parts.list[0].id, 4)
        for (value in values(parts.by_id)) {
            t |> equal(value.id, 5)
        }
        var leaf_copy : HandleLeaf
        leaf_copy := leaf
        t |> equal(leaf_copy.id, 15)
        t |> equal(leaf_copy.list[0].id, 7)
        var leaves : array<NamedHandleLeaf>
        leaves |> push_clone(NamedHandleLeaf(id = 7, tail = "end"))
        var leaves_copy : array<NamedHandleLeaf>
        leaves_copy := leaves
        t |> equal(leaves_copy[0].id, 9)
        t |> equal(leaves_copy[0].tail, "end")
        var slots : array<UnsafeSlot>
        slots |> push(UnsafeSlot(id = 1))
        t |> equal(slots[0].id, 2)
    }
}

def id_of_a_clone(x : auto(TT)) : int {
    let made := x
    return made.id
}

def id_through_another_generic(x : auto(TT)) : int => id_of_a_clone(x)

def id_of_a_clone_in_its_own_unsafe(x : auto(TT)) : int {
    unsafe {
        let made := x
        return made.id
    }
}

struct UnsafeQueue {
    id : int
    items : array<int>
}

[unsafe_operation]
def operator :=(var dst : UnsafeQueue&; src : UnsafeQueue) {
    dst.id = src.id + 1
}

let g_handle_source = UnsafeHandle(id = 1)
let g_queue_source = UnsafeQueue(id = 1)
var g_handle_copy = unsafe(clone(g_handle_source))
var g_queue_copy <- unsafe(clone(g_queue_source))

def id_kept_by_static_let() : int {
    static_let() {
        var kept = unsafe(clone(g_handle_source))
    }
    return kept.id
}

[test(description = "a global and a static_let variable are cloned through an unsafe operator := with unsafe(clone(x)), by copy and by move")]
def test_unsafe_clone_of_a_global(t : T?) {
    t |> equal(g_handle_copy.id, 2)
    t |> equal(g_queue_copy.id, 2, "a type that can't be copied")
    t |> equal(id_kept_by_static_let(), 2)
}

[test(description = "unsafe around the call is enough when a generic function, swap or a comprehension runs the unsafe operator, and a generic function with an unsafe block of its own needs none")]
def test_unsafe_operator_in_a_generic(t : T?) {
    let from = NamedHandle(id = 1)
    t |> equal(unsafe(id_of_a_clone(from)), 2)
    t |> equal(unsafe(id_through_another_generic(from)), 2)
    t |> equal(id_of_a_clone_in_its_own_unsafe(from), 2)
    var left, right : UnsafeSlot
    left.id = 10
    right.id = 20
    unsafe(swap(left, right))
    t |> equal(left.id, 21)
    t |> equal(right.id, 12)
    var slots : array<UnsafeSlot>
    slots |> resize(1)
    let picked <- unsafe([for (slot in slots); slot])
    t |> equal(picked[0].id, 1)
    let by_id <- unsafe({for (slot in slots); 5 => slot})
    t |> success(key_exists(by_id, 5))
}

struct TiedSlot {
    id : int
}

[unsafe_operation]
def operator =(var dst : TiedSlot&; src : TiedSlot) {
    dst.id = src.id + 1
}

[unsafe_operation]
def operator =(var dst : TiedSlot&; src : TiedSlot implicit) {
    dst.id = src.id + 2
}

[test(description = "two unsafe operators = that fit equally well select none, so a := initialization copies and needs no unsafe, as an assignment does")]
def test_tied_operators_at_a_clone_initialization(t : T?) {
    var from : TiedSlot
    from.id = 5
    let made := from
    t |> equal(made.id, 5)
    var assigned : TiedSlot
    assigned := from  // nolint:STYLE011 - the assignment is under test
    t |> equal(assigned.id, 5)
}

[test(description = "an ancestor's unsafe operator = runs for a derived struct inside unsafe, an ancestor's operator := that takes a temporary value runs for a temporary value of the derived struct, and the struct's own one for a temporary destination wins")]
def test_ancestor_operator_in_unsafe_and_from_a_temporary(t : T?) {
    let from : UnsafeLeaf
    unsafe {
        var to : UnsafeLeaf
        to = from
        t |> equal(to.id, 1)
        let made = from
        t |> equal(made.id, 1)
    }
    let open = OpenLeaf(id = 1, name = "open")
    let cloned = clone_of_temporary(unsafe(reinterpret<OpenLeaf#>(open)))
    t |> equal(cloned.id, 201)
    t |> equal(cloned.name, "open")
    let own = OwnTemporary(id = 1)
    var target : OwnTemporary
    clone_into_temporary(unsafe(reinterpret<OwnTemporary&#>(target)), own)
    t |> equal(target.id, 8, "the struct's own operator for a temporary destination")
}

struct Score {
    points : int
}

def operator :=(var dst : Score&; src : Score | #) {
    dst.points += src.points + 100
}

typedef distinct ScoreId = int

def operator :=(var dst : ScoreId&; src : ScoreId) {
    dst !:= ScoreId(*src + 100)
}

struct Scored {
    score : Score
}

struct ScoredWithId {
    scored : Scored
    id : ScoreId
}

struct BonusScore : Score {
    bonus : int
}

struct WithBonus {
    bonus : BonusScore
}

struct ScoreLink {
    score : Score
    next : ScoreLink?
}

typedef ScoreOr = variant<words : int4; score : Score; scored : Scored>

[test(description = "a clone of a copyable struct, tuple, variant or fixed array runs the operator := of a part, however deep, one of an ancestor of the part and one of a distinct type included")]
def test_clone_runs_the_operators_of_copyable_parts(t : T?) {
    let score = Score(points = 1)
    let from = ScoredWithId(scored = Scored(score = score), id = ScoreId(1))
    var twice : ScoredWithId
    twice := from
    t |> equal(twice.scored.score.points, 101, "a field of a field")
    t |> equal(*twice.id, 101, "a field of a distinct type")
    let bonus := WithBonus(bonus = BonusScore(points = 1, bonus = 7))
    t |> equal(bonus.bonus.points, 101, "the operator of the part's ancestor")
    t |> equal(bonus.bonus.bonus, 7, "the field the part adds")
    var link = ScoreLink(score = score)
    let linked := link
    t |> equal(linked.score.points, 101, "a struct with a pointer to itself")
    let pair := (score, 5)
    t |> equal(pair._0.points, 101, "a tuple")
    t |> equal(pair._1, 5)
    var grid : Score[2][2]
    grid[1][1] = score
    let grid_copy := grid
    t |> equal(grid_copy[1][1].points, 101, "a fixed array of fixed arrays")
    let either := ScoreOr(scored = Scored(score = score))
    t |> equal((either as scored).score.points, 101, "a variant")
}

[test(description = "a clone of an array or a table, push_clone, insert_clone, a field initializer and a capture by clone run the operator := of the parts of copyable plain elements, and the clone of an array of the elements too")]
def test_containers_clone_copyable_elements_by_their_operators(t : T?) {
    let from = Scored(score = Score(points = 1))
    let scores := [from.score]
    t |> equal(scores[0].points, 101, "an array of the type")
    let pair = fixed_array(from.score, from.score)
    let pair_copy := pair
    t |> equal(pair_copy[1].points, 101, "a constant fixed array")
    let list := [from]
    t |> equal(list[0].score.points, 101, "an array of structs that hold it")
    var rows : array<Scored[2]>
    rows |> resize(1)
    rows[0][1] = from
    let rows_copy := rows
    t |> equal(rows_copy[0][1].score.points, 101, "an array of fixed arrays")
    var by_id := { 1 => from }
    t |> equal(unsafe(by_id[1]).score.points, 101, "a table")
    by_id |> insert_clone(2, from)
    t |> equal(unsafe(by_id[2]).score.points, 101, "insert_clone")
    var pushed : array<Scored>
    pushed |> push_clone(from)
    t |> equal(pushed[0].score.points, 101, "push_clone")
    let made = ScoredWithId(scored := from)
    t |> equal(made.scored.score.points, 101, "a field initializer")
    var captured <- @capture(:= from)() : int {
        return from.score.points
    }
    t |> equal(invoke(captured), 101, "a capture by clone")
    unsafe {
        delete captured
    }
}

def points_of_temporaries(scored : Scored#;
                          list : array<Score>#) : tuple<field : int; element : int> {
    let scored_copy := scored
    let list_copy := list
    return (field = scored_copy.score.points, element = list_copy[0].points)
}

[test(description = "a clone of a temporary copyable struct and of a temporary array of plain structs runs an operator := that takes a temporary value")]
def test_clone_of_temporary_copyable_parts(t : T?) {
    let scored = Scored(score = Score(points = 1))
    let list = [scored.score]
    let points = points_of_temporaries(unsafe(reinterpret<Scored#>(scored)),
                                       unsafe(reinterpret<array<Score>#>(list)))
    t |> equal(points.field, 101)
    t |> equal(points.element, 101)
}

[test(description = "a clone that changes the alternative of a variant gives the operator := of the new one a zeroed destination, not the bytes of the old one")]
def test_variant_clone_zeroes_the_new_alternative(t : T?) {
    var to = ScoreOr(words = int4(9))
    to := ScoreOr(score = Score(points = 1))
    t |> equal((to as score).points, 101)
}

struct Ranked {
    score : Score
    rank : int
}

def operator :=(var dst : Ranked&; src : Ranked) {
    dst !:= src
    dst.rank = 7
}

[test(description = "the raw !:= runs the operators := of the parts when the type has none of its own, and inside the type's own operator it copies a copyable value whole; = runs no operator :=")]
def test_raw_clone_and_operators_of_parts(t : T?) {
    let scored = Scored(score = Score(points = 1))
    var raw : Scored
    raw !:= scored
    t |> equal(raw.score.points, 101)
    let ranked := Ranked(score = scored.score)
    t |> equal(ranked.score.points, 1)
    t |> equal(ranked.rank, 7)
    let copied = scored
    t |> equal(copied.score.points, 1)
}

struct ScoreTree {
    score : Score
    kids : array<ScoreTree>
}

struct NoOperator {
    id : int
    kids : array<NoOperator>
}

[test(description = "typeinfo has_user_clone is true when := of the type runs an operator := of the program, for the type, a part, an element or a table value, and false for a pointer to one and a key")]
def test_has_user_clone(t : T?) {
    t |> success(typeinfo has_user_clone(type<Score>))
    t |> success(typeinfo has_user_clone(type<Score const>))
    t |> success(typeinfo has_user_clone(type<Score#>))
    t |> success(typeinfo has_user_clone(type<Scored#>))
    t |> success(typeinfo has_user_clone(type<BonusScore>))
    t |> success(typeinfo has_user_clone(type<ScoredWithId>))
    t |> success(typeinfo has_user_clone(type<tuple<int; Score>>))
    t |> success(typeinfo has_user_clone(type<ScoreOr>))
    t |> success(typeinfo has_user_clone(type<Scored[2]>))
    t |> success(typeinfo has_user_clone(type<array<Scored>>))
    t |> success(typeinfo has_user_clone(type<table<int; Scored>>))
    t |> success(typeinfo has_user_clone(type<ScoreTree>))
    t |> success(!typeinfo has_user_clone(type<NoOperator>))
    t |> success(!typeinfo has_user_clone(type<Score?>))
    t |> success(!typeinfo has_user_clone(type<table<ScoreId; int>>))
    t |> success(!typeinfo has_user_clone(type<int>))
}

struct LateScored {
    score = late_score(1)
}

def clone_late_scored(var dst : LateScored; src : LateScored) {
    dst := src
}

struct LateOperator {
    points : int
}

def late_operator_is_found() : bool => typeinfo has_user_clone(type<LateOperator>)

def operator :=(var dst : LateOperator&; src : LateOperatorSource) {
    dst.points = src.points + 100
}

typedef LateOperatorSource = LateOperator

[test(description = "a clone waits for the type a field takes from a function declared below it, and runs the operator := of that type")]
def test_clone_waits_for_the_type_of_a_field(t : T?) {
    let from = LateScored()
    var to = default<LateScored>
    to := from
    t |> equal(to.score.points, 102, "the 1 of the default value and the 101 the operator adds")
    clone_late_scored(to, from)
    t |> equal(to.score.points, 203, "a function that reads the field type before it is known")
    t |> success(typeinfo has_user_clone(type<LateScored>))
    t |> success(late_operator_is_found(),
                 "asked above an operator that names a type declared below it")
}

def late_score(points : int) : auto => later_score(points)

def later_score(points : int) : auto => Score(points = points)

struct FromTemporary {
    points : int
}

def operator :=(var dst : FromTemporary&#; src : FromTemporary#) {
    dst.points = src.points + 100
}

struct HoldsTemporary {
    part : FromTemporary#
}

struct TakesTemporary {
    points : int
}

def operator :=(var dst : TakesTemporary&; src : TakesTemporary#) {
    dst.points = src.points + 100
}

struct HoldsTaker {
    part : TakesTemporary
}

def points_of_clone(from : HoldsTaker) : int {
    let to := from
    return to.part.points
}

def points_of_clone(from : HoldsTaker#) : int {
    var to : HoldsTaker
    to := from
    return to.part.points
}

[test(description = "an operator := of a part that takes only temporary values runs in a clone of a temporary struct and not in a clone of a regular one")]
def test_operator_of_a_part_that_takes_only_temporary_values(t : T?) {
    let from = HoldsTaker(part = TakesTemporary(points = 1))
    t |> equal(points_of_clone(from), 1)
    t |> equal(points_of_clone(unsafe(reinterpret<HoldsTaker#>(from))), 101)
}

[test(description = "a field of a temporary type in a regular struct is cloned by an operator := that takes only temporary values, and a regular field of the same type is copied")]
def test_clone_of_a_field_of_a_temporary_type(t : T?) {
    var from, to : HoldsTemporary
    from.part.points = 1
    to := from
    t |> equal(to.part.points, 101)
    t |> success(typeinfo has_user_clone(type<HoldsTemporary>))
    let plain := (FromTemporary(points = 1), 5)
    t |> equal(plain._0.points, 1)
}

struct HoldsPlain {
    part : FromTemporary
}

struct TwoWay {
    points : int
}

def operator :=(var dst : TwoWay&; src : TwoWay) {
    dst.points = src.points + 10
}

def operator :=(var dst : TwoWay&#; src : TwoWay#) {
    dst.points = src.points + 100
}

struct HoldsTwoWay {
    part : TwoWay
}

struct TwoWayThenTemporary {
    regular : HoldsTwoWay
    temporary : HoldsTwoWay#
}

struct TakerThenTemporary {
    regular : HoldsTaker
    temporary : HoldsTaker#
}

struct TemporaryThenTaker {
    temporary : HoldsTaker#
    regular : HoldsTaker
}

struct PlainThenTemporary {
    regular : HoldsPlain
    temporary : HoldsPlain#
}

struct TemporaryThenPlain {
    temporary : HoldsPlain#
    regular : HoldsPlain
}

def points_of_both_fields(var from, to : auto) : int {
    from.regular.part.points = 1
    from.temporary.part.points = 1
    to := from
    return to.regular.part.points * 1000 + to.temporary.part.points
}

[test(description = "a part of a field of a temporary struct type is a temporary target: an operator := for a regular target leaves it to the copy, one for a temporary target runs, a type with both runs each in its field, and the order of the fields changes nothing")]
def test_clone_of_a_part_of_a_temporary_field(t : T?) {
    var takerFirst, takerFirstTo : TakerThenTemporary
    t |> equal(points_of_both_fields(takerFirst, takerFirstTo), 1001)
    var takerLast, takerLastTo : TemporaryThenTaker
    t |> equal(points_of_both_fields(takerLast, takerLastTo), 1001)
    t |> success(!typeinfo has_user_clone(type<TakerThenTemporary>))
    t |> success(!typeinfo has_user_clone(type<TemporaryThenTaker>))
    var plainFirst, plainFirstTo : PlainThenTemporary
    t |> equal(points_of_both_fields(plainFirst, plainFirstTo), 1101)
    var plainLast, plainLastTo : TemporaryThenPlain
    t |> equal(points_of_both_fields(plainLast, plainLastTo), 1101)
    t |> success(typeinfo has_user_clone(type<PlainThenTemporary>))
    t |> success(typeinfo has_user_clone(type<TemporaryThenPlain>))
    var twoWay, twoWayTo : TwoWayThenTemporary
    t |> equal(points_of_both_fields(twoWay, twoWayTo), 11101)
}
