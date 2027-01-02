options gen2
options no_unused_function_arguments = false
require UnitTest
require dastest/testing_boost public
require daslib/constant_expression
require _cmres_block_common
require _constant_expression_first
require _constant_expression_second
require _invoke_cmres_global_helper
require _string_clone_init_helper

struct Foo {
    a : int
    b : array<int>
}

struct Bar {
    z : array<Foo>
}

[sideeffects]
def test_clone_complex(t : T?) {
    var x, y : array<Bar>
    resize(x, 2)
    for (xx in x) {
        resize(xx.z, 4)
        for (xxx in xx.z) {
            xxx.a = 5
            resize(xxx.b, 3)
            for (ii in range(3)) {
                xxx.b[ii] = ii
            }
        }
    }
    y := x
    for (xx in x) {
        for (xxx in xx.z) {
            xxx.a = 6
            for (ii in range(3)) {
                xxx.b[ii] = ii + 1
            }
        }
    }
    for (yy in y) {
        for (yyy in yy.z) {
            t |> equal(yyy.a, 5)
            for (ii in range(3)) {
                t |> equal(yyy.b[ii], ii)
            }
        }
    }
}

[sideeffects]
def test_clone_struct(t : T?) {
    var x, y : Foo
    x.a = 5
    resize(x.b, 3)
    for (ii in range(3)) {
        x.b[ii] = ii
    }
    y := x
    x.a = 6
    for (ii in range(3)) {
        x.b[ii] = ii + 1
    }
    t |> equal(y.a, 5)
    for (ii in range(3)) {
        t |> equal(y.b[ii], ii)
    }
}

[sideeffects]
def test_clone_array(t : T?) {
    var x, y : array<int>
    resize(x, 3)
    for (ii in range(3)) {
        x[ii] = ii
    }
    y := x
    for (ii in range(3)) {
        x[ii] = ii + 1
    }
    for (ii in range(3)) {
        t |> equal(y[ii], ii)
    }
}

[sideeffects]
def test_clone_table(t : T?) {
    var x <- {for (ii in range(3)); ii => string(ii)}
    var y : table<int; string>
    y := x
    for (ii in range(3)) {
        x |> insert(ii, string(ii + 1))
    }
    t |> equal(length(y), 3)
    for (ii in range(3)) {
        t |> equal(y |> get_value(ii), string(ii))
    }
}

// custom clone overloads on a struct: regression for synthesized
// tuple/variant clone constness propagation. The outer `:= ` on the
// tuple must propagate the RHS constness to each field, so the user's
// const-flavor clone fires for `let` (const) tuples and the non-const
// flavor fires for `var` (non-const) tuples.
struct CFoo {
    a : int
    b : array<int>
    via : int   // 1 = const path, 2 = non-const path
}

def clone(var res : CFoo; var src : CFoo ==const) {
    res.a = src.a
    res.b := src.b
    res.via = 2
}

def clone(var res : CFoo; src : CFoo) {
    res.a = src.a
    res.b := src.b
    res.via = 1
}

[sideeffects]
def test_clone_tuple_constness_dispatch(t : T?) {
    let tup1 = (10, CFoo(a = 1))
    var tup2 = (20, CFoo(a = 2))
    let c1 := tup1
    let c2 := tup2
    t |> equal(c1._0, 10)
    t |> equal(c1._1.a, 1)
    t |> equal(c1._1.via, 1)
    t |> equal(c2._0, 20)
    t |> equal(c2._1.a, 2)
    t |> equal(c2._1.via, 2)
}

variant VFoo {
    a : array<string>
    b : float
}

typedef TBar = tuple<a : array<string>; b : float>

struct SHolder {
    f : CFoo
}

def make_vfoo(arr : array<string>) : VFoo => VFoo(a := arr)

def make_tbar(arr : array<string>) : TBar => TBar(a := arr, b = 1.5)

def make_generic(proto : auto(TT); arr : array<string>) : TT -const => <- TT(a := arr, b = 2.5)

def take_named(a : array<string>) : int => length(a)

[sideeffects]
def test_clone_init_field(t : T?) {
    var arr <- ["x", "y"]
    let vf <- make_vfoo(arr)
    t |> equal(length(arr), 2)
    t |> success(vf is a)
    t |> equal(length(vf as a), 2)
    arr[0] = "z"
    t |> equal((vf as a)[0], "x")
    let vb <- VFoo(b := 1)
    t |> equal(vb as b, 1.0)
    let ev <- variant type<VFoo>(a := arr)
    t |> equal(length(arr), 2)
    t |> equal((ev as a)[0], "z")
    let tb <- make_tbar(arr)
    t |> equal(length(arr), 2)
    t |> equal(length(tb.a), 2)
    t |> equal(tb.b, 1.5)
    arr[1] = "w"
    t |> equal(tb.a[1], "y")
    let proto : TBar
    let tg <- make_generic(proto, arr)
    t |> equal(length(arr), 2)
    t |> equal(tg.a[1], "w")
    t |> equal(tg.b, 2.5)
    let td : TBar[2] <- fixed_array(TBar(a := arr, b = 3.0), TBar(a := arr, b = 4.0))
    t |> equal(length(arr), 2)
    t |> equal(td[1].a[0], "z")
    t |> equal(td[1].b, 4.0)
    t |> equal(take_named(a := arr), 2)
    t |> equal(length(arr), 2)
    let src = CFoo(a = 7)
    let sh <- SHolder(f := src)
    t |> equal(sh.f.a, 7)
    t |> equal(sh.f.via, 1)
    var vsrc = CFoo(a = 8)
    let sh2 <- SHolder(f := vsrc)
    t |> equal(sh2.f.a, 8)
    t |> equal(sh2.f.via, 2)
}

[test(description = "clone (:=) deep-copies arrays, tables, structs and nested containers, picks a user clone by the source's constness, and clone-initializes variant, tuple and struct fields")]
def test_clone(t : T?) {
    test_clone_array(t)
    test_clone_table(t)
    test_clone_struct(t)
    test_clone_complex(t)
    test_clone_tuple_constness_dispatch(t)
    test_clone_init_field(t)
}

[export]
def test_if_compiles(var a : dasvector`TestObjectFoo; b : TestObjectFoo#) {
    push_clone(a, b)
}

struct CloneTempFoo {
    a : int = 10
    s : string = "bar"
}

def test_clone_temp_c() : CloneTempFoo const# {
    unsafe {
        return struct<CloneTempFoo#>(uninitialized a = 4)
    }
}

[test(description = "a const temporary struct returned by value clones into a local with its field values")]
def test_clone_temp(t : T?) {
    t |> run("clone temporary struct") @(t : T?) {
        let foo = test_clone_temp_c()
        let cop := foo
        t |> equal(foo.a, 4)
        t |> equal(cop.a, 4)
    }
}

let {
    g_ctm_a <- [1, 2, 3]
    g_ctm_b := g_ctm_a
}

struct Finding {
    index : int
    text : string
}

struct NamedFinding : Finding {
    name : string
}

struct FindingTree {
    name : string
    children : array<FindingTree>
}

variant FindingOrText {
    finding : Finding
    text : string
}

struct Report {
    first : Finding
    rows : array<Finding>
    pair : tuple<int; string>
    nested : tuple<Finding; array<tuple<int; string>>>
    derived : NamedFinding
    tree : FindingTree
    choice : FindingOrText
    choices : array<FindingOrText>
    fixed : Finding[2]
    words : string[2]
    by_name : table<string; Finding>
    by_index : table<int; string>
    names : table<string>
}

def copied_string(t : T?; what : string; copy, source : string implicit) {
    t |> success(!same_string_storage(copy, source), "{what} is a copy")
    t |> success(copy == source && !empty(copy), "{what} has the text of its source")
}

def text_of(n : int) => "text {n}"

def make_finding(n : int) => Finding(index = n, text = text_of(n))

def make_report() : Report {
    var report = Report(
        first = make_finding(1),
        rows <- [make_finding(2), make_finding(3)],
        pair = (4, text_of(4)))
    report.nested._0 = make_finding(5)
    report.nested._1 <- [(6, text_of(6))]
    report.derived = NamedFinding(text = text_of(7), name = text_of(8))
    report.tree.name = text_of(9)
    report.tree.children <- [FindingTree(name = text_of(10))]
    report.choice = FindingOrText(finding = make_finding(11))
    report.choices <- [FindingOrText(text = text_of(12))]
    report.fixed[1] = make_finding(13)
    report.words[1] = text_of(14)
    report.by_name |> insert(text_of(15), make_finding(16))
    report.by_index |> insert(17, text_of(17))
    report.names |> insert(text_of(18))
    return <- report
}

[test(description = "a clone of a temporary struct, tuple, variant, array or table copies every string in it, table keys included, and a clone of a plain struct keeps the pointers")]
def test_clone_temp_copies_strings(t : T?) {
    var source <- make_report()
    invoke($(from : Report#) {
        var copy : Report
        copy := from
        t |> copied_string("a struct field", copy.first.text, from.first.text)
        t |> copied_string("an array element", copy.rows[1].text, from.rows[1].text)
        t |> copied_string("a tuple element", copy.pair._1, from.pair._1)
        t |> copied_string("a struct in a tuple", copy.nested._0.text, from.nested._0.text)
        t |> copied_string("a tuple in an array", copy.nested._1[0]._1, from.nested._1[0]._1)
        t |> copied_string("an inherited field", copy.derived.text, from.derived.text)
        t |> copied_string("a field a struct adds", copy.derived.name, from.derived.name)
        t |> copied_string("a recursive struct", copy.tree.children[0].name,
            from.tree.children[0].name)
        unsafe {
            t |> copied_string("a struct in a variant", copy.choice.finding.text,
                from.choice.finding.text)
            t |> copied_string("a string in a variant", copy.choices[0].text, from.choices[0].text)
        }
        t |> copied_string("a fixed array of structs", copy.fixed[1].text, from.fixed[1].text)
        t |> copied_string("a fixed array of strings", copy.words[1], from.words[1])
        for (key, value, from_key, from_value in keys(copy.by_name), values(copy.by_name),
                keys(from.by_name), values(from.by_name)) {
            t |> copied_string("a table key", key, from_key)
            t |> copied_string("a table value", value.text, from_value.text)
        }
        for (value, from_value in values(copy.by_index), values(from.by_index)) {
            t |> copied_string("a string in a table", value, from_value)
        }
        for (key, from_key in keys(copy.names), keys(from.names)) {
            t |> copied_string("a key of a table without values", key, from_key)
        }
        var called : Finding
        clone(called, from.first)
        t |> copied_string("an explicit clone", called.text, from.first.text)
        let made := from.first
        t |> copied_string("a variable made with :=", made.text, from.first.text)
    }, unsafe(reinterpret<Report#>(source)))
    invoke($(var from : table<string; Finding>#) {
        var copy : table<string; Finding>
        copy := from
        for (key, value, from_key, from_value in keys(copy), values(copy),
                keys(from), values(from)) {
            t |> copied_string("a table key of a writable source", key, from_key)
            t |> copied_string("a table value of a writable source", value.text, from_value.text)
        }
    }, unsafe(reinterpret<table<string; Finding>#>(source.by_name)))
    let plain := source.first
    t |> success(same_string_storage(plain.text, source.first.text), "a plain := keeps the pointer")
    let names := source.names
    for (key, from_key in keys(names), keys(source.names)) {
        t |> success(same_string_storage(key, from_key),
            "a plain := keeps the pointer of a table key")
    }
}

struct Marked {
    text : string
}

def operator :=(var into : Marked&; from : Marked) {
    into.text = "regular {from.text}"
}

def operator :=(var into : Marked&; from : Marked#) {
    into.text = "temporary {from.text}"
}

struct MarkedLeaf : Marked {
    name : string
}

struct LeafWithRegularOperator : Marked {
    name : string
}

def operator :=(var into : LeafWithRegularOperator&; from : LeafWithRegularOperator) {
    into.text = "leaf {from.text}"
    into.name = from.name
}

struct TakesAnything {
    text : string
}

def operator :=(var into : TakesAnything&; from : auto(TT)) {
    into.text := from.text
}

struct TakesBoth {
    text : string
}

def operator :=(var into : TakesBoth&; from : TakesBoth | #) {
    into.text := from.text
}

struct MarkedParts {
    one : Marked
    rows : array<Marked>
    grid : array<Marked[2]>
    cells : Marked[2][2]
    pair : tuple<int; Marked>
    by_name : table<string; Marked>
    leaf : MarkedLeaf
    own_leaf : LeafWithRegularOperator
    anything : TakesAnything
    both : TakesBoth
    name : string
}

typedef distinct Title = string

struct Titled {
    title : Title
    pair : tuple<Title; int>
    all : array<Title>
    by_index : table<int; Title>
    by_title : table<Title; Title>
    names : table<Title>
}

[test(description = "a clone of a temporary distinct string copies the string, alone, as a part of a struct, tuple, array or table, and as a table key")]
def test_clone_temp_copies_distinct_strings(t : T?) {
    var source = Titled(title = Title(text_of(1)), pair = (Title(text_of(2)), 2))
    source.all |> push(Title(text_of(3)))
    source.by_index |> insert(4, Title(text_of(4)))
    source.by_title |> insert(Title(text_of(5)), Title(text_of(6)))
    source.names |> insert(Title(text_of(7)))
    invoke($(from : Titled#) {
        var copy : Titled
        copy := from
        t |> copied_string("a struct field", *copy.title, *from.title)
        t |> copied_string("a tuple element", *copy.pair._0, *from.pair._0)
        t |> copied_string("an array element", *copy.all[0], *from.all[0])
        for (value, from_value in values(copy.by_index), values(from.by_index)) {
            t |> copied_string("a table value", *value, *from_value)
        }
        for (key, value, from_key, from_value in keys(copy.by_title), values(copy.by_title),
                keys(from.by_title), values(from.by_title)) {
            t |> copied_string("a table key", *key, *from_key)
            t |> copied_string("the value of a distinct key", *value, *from_value)
        }
        for (key, from_key in keys(copy.names), keys(from.names)) {
            t |> copied_string("a key of a table without values", *key, *from_key)
        }
        let alone := from.title
        t |> copied_string("a value on its own", *alone, *from.title)
        let text = text_of(8)
        let returned := unsafe(reinterpret<Title#>(Title(text)))
        t |> copied_string("a value with no variable behind it", *returned, text)
    }, unsafe(reinterpret<Titled#>(source)))
}

def make_marked_parts() : MarkedParts {
    var parts : MarkedParts
    parts.one.text = "a"
    parts.rows |> resize(1)
    parts.rows[0].text = "b"
    parts.grid |> resize(1)
    parts.grid[0][1].text = "c"
    parts.cells[1][1].text = "d"
    parts.pair._1.text = "e"
    parts.by_name[text_of(20)].text = "f"
    parts.leaf.text = "g"
    parts.leaf.name = text_of(21)
    parts.own_leaf.text = "h"
    parts.own_leaf.name = text_of(22)
    parts.anything.text = text_of(23)
    parts.both.text = text_of(24)
    parts.name = text_of(25)
    return <- parts
}

[test(description = "a part of a cloned value goes through the := that overload resolution picks for it: the one that takes a temporary value in a clone of a temporary, the regular one otherwise")]
def test_clone_picks_the_operator_of_a_part(t : T?) {
    var source <- make_marked_parts()
    var regular : MarkedParts
    regular := source
    t |> equal(regular.one.text, "regular a", "a field of a regular value")
    t |> equal(regular.rows[0].text, "regular b", "an array element of a regular value")
    t |> equal(regular.own_leaf.text, "leaf h", "a derived struct of a regular value")
    invoke($(from : MarkedParts#) {
        var copy : MarkedParts
        copy := from
        t |> equal(copy.one.text, "temporary a", "a field")
        t |> equal(copy.rows[0].text, "temporary b", "an array element")
        t |> equal(copy.grid[0][1].text, "temporary c", "a fixed array in an array")
        t |> equal(copy.cells[1][1].text, "temporary d", "a fixed array")
        t |> equal(copy.pair._1.text, "temporary e", "a tuple element")
        for (value in values(copy.by_name)) {
            t |> equal(value.text, "temporary f", "a table value")
        }
        t |> equal(copy.leaf.text, "temporary g", "the operator of an ancestor")
        t |> equal(copy.own_leaf.text, "temporary h", "the ancestor's, which takes a temporary")
        t |> copied_string("a field added to such a part", copy.leaf.name, from.leaf.name)
        t |> copied_string("a field of a part whose own operator takes no temporary",
            copy.own_leaf.name, from.own_leaf.name)
        t |> copied_string("a part whose operator takes auto", copy.anything.text,
            from.anything.text)
        t |> copied_string("a part whose operator takes both", copy.both.text, from.both.text)
        t |> copied_string("a string beside them", copy.name, from.name)
        for (key, from_key in keys(copy.by_name), keys(from.by_name)) {
            t |> copied_string("the key of such a part", key, from_key)
        }
        var one : Marked
        one := from.one
        t |> equal(one.text, "temporary a", "a clone of the part itself")
    }, unsafe(reinterpret<MarkedParts#>(source)))
}

[test(description = "a clone of a temporary table keeps its keys of a distinct type, whose own operator := takes no temporary")]
def test_clone_of_a_temporary_table_keeps_distinct_keys(t : T?) {
    var tickets <- { Ticket(1) }
    var captions <- { Caption("two") => 2 }
    invoke($(from : table<Ticket>#; named : table<Caption; int>#) {
        var copy : table<Ticket>
        copy := from
        t |> success(copy |> key_exists(Ticket(1)))
        var named_copy : table<Caption; int>
        named_copy := named
        t |> success(named_copy |> key_exists(Caption("two")))
    }, unsafe(reinterpret<table<Ticket>#>(tickets)),
        unsafe(reinterpret<table<Caption; int>#>(captions)))
}

typedef distinct Handle = int?

[test(description = "a clone of a temporary table keeps its pointer keys, a distinct pointer included")]
def test_clone_of_a_temporary_table_keeps_pointer_keys(t : T?) {
    var number = 5
    unsafe {
        var pointer = addr(number)
        var handle = Handle(pointer)
        let by_pointer <- clone_to_move(reinterpret<table<int?; int>#>({ pointer => 3 }))
        t |> equal(by_pointer?[pointer] ?? 0, 3)
        let by_handle <- clone_to_move(reinterpret<table<Handle; int>#>({ handle => 4 }))
        t |> equal(by_handle?[handle] ?? 0, 4)
        let pointers <- clone_to_move(reinterpret<table<int?>#>({ pointer }))
        t |> success(pointers |> key_exists(pointer))
        let handles <- clone_to_move(reinterpret<table<Handle>#>({ handle }))
        t |> success(handles |> key_exists(handle))
    }
}

struct Cell {
    text : string
}

def operator :=(var into : Cell&; _from : Cell | #) {
    into.text = "cell"
}

def operator :=(var into : array<Cell>&; from : array<Cell> | #) {
    into |> resize(length(from))
    into[0].text = "array"
}

def operator :=(var into : Cell[2]&; _from : Cell[2] | #) {
    into[0].text = "fixed array"
}

def operator :=(var into : table<int; Cell>&; _from : table<int; Cell> | #) {
    into |> insert(7, Cell(text = "table"))
}

def operator :=(var into : tuple<int; Cell>&; from : tuple<int; Cell> | #) {
    into._0 = from._0 + 1
    into._1.text = "tuple"
}

struct CellContainers {
    row : array<Cell>
    pair : Cell[2]
    grid : array<Cell[2]>
    rows : array<array<Cell>>
    by_id : table<int; Cell>
    numbered : tuple<int; Cell>
    name : string
}

[test(description = "in a clone of a temporary, a := of a whole array, fixed array, table or tuple wins over the := of its elements")]
def test_clone_temp_through_the_operator_of_a_container(t : T?) {
    var source : CellContainers
    source.row |> resize(1)
    source.grid |> resize(1)
    source.rows |> resize(1)
    source.rows[0] |> resize(1)
    source.by_id |> insert(1, Cell(text = "one"))
    source.name = text_of(40)
    invoke($(from : CellContainers#) {
        var copy : CellContainers
        copy := from
        t |> equal(copy.row[0].text, "array")
        t |> equal(copy.pair[0].text, "fixed array")
        t |> equal(copy.grid[0][0].text, "fixed array")
        t |> equal(copy.rows[0][0].text, "array")
        for (key, value in keys(copy.by_id), values(copy.by_id)) {
            t |> equal(key, 7)
            t |> equal(value.text, "table")
        }
        t |> equal(copy.numbered._0, 1)
        t |> equal(copy.numbered._1.text, "tuple")
        t |> copied_string("a string beside them", copy.name, from.name)
    }, unsafe(reinterpret<CellContainers#>(source)))
}

struct CountedRoot {
    count : int
}

struct CountedLeaf : CountedRoot {
    extra : int
}

def operator :=(var into : CountedRoot&; from : CountedRoot | #) {
    into.count = from.count + 50
}

def operator :=(var into : CountedLeaf&; from : CountedLeaf) {
    into.count = from.count + 60
}

def raw_clone(var into : CountedLeaf&; from : CountedLeaf#) {
    into !:= from
}

[test(description = "a raw !:= of a temporary struct copies it, whatever operator := the struct or its ancestor has")]
def test_raw_clone_of_a_temporary(t : T?) {
    let source = CountedLeaf(count = 1, extra = 2)
    var copy : CountedLeaf
    raw_clone(copy, unsafe(reinterpret<CountedLeaf#>(source)))
    t |> equal(copy.count, 1)
    t |> equal(copy.extra, 2)
}

[test(description = "clone-initializing an array from another, global or local, copies every element and leaves the source intact")]
def test_clone_to_move(t : T?) {
    t |> run("global clone-assign arrays") @(t : T?) {
        t |> equal(length(g_ctm_a), 3)
        t |> equal(length(g_ctm_b), 3)
        for (x, y in g_ctm_a, g_ctm_b) {
            t |> equal(x, y)
        }
    }
    t |> run("local clone-assign arrays") @(t : T?) {
        let a <- [1, 2, 3]
        let b := a
        t |> equal(length(a), 3)
        t |> equal(length(b), 3)
        for (x, y in a, b) {
            t |> equal(x, y)
        }
    }
}

struct BlockCounts {
    before : int
    count : int
    after : int
}

[never_inline]
def copied_block_result() : BlockCounts {
    var result = BlockCounts(before = 11, count = 3, after = 17)
    for (_ in range(4)) {
        let reply = call_with_result($(value) {
            result.count += value
        })
        result.after += reply.code
    }
    return result
}

struct BlockValues {
    values : array<int>
}

[never_inline]
def moved_block_result() : BlockValues {
    var result : BlockValues
    call_with_result($(value) {
        result.values |> push(value)
    })
    return <- result
}

[never_inline]
def read_captured_result(var observed : int&) : BlockCounts {
    let result = BlockCounts(before = 11, count = 3, after = 17)
    call_with_result($(_value) {
        call_with_result($(_nested) {
            observed = result.before + result.count + result.after
        })
    })
    return result
}

[test(description = "a returned local that a block captures and writes keeps every write the block made when it is copied out")]
def test_copied_local_captured_in_block(t : T?) {
    let result = copied_block_result()
    t |> equal(result.before, 11)
    t |> equal(result.count, 31)
    t |> equal(result.after, 93)
}

[test(description = "a returned local that a block captures and pushes into keeps the pushed element when it is moved out")]
def test_moved_local_captured_in_block(t : T?) {
    let result <- moved_block_result()
    t |> equal(length(result.values), 1)
    if (length(result.values) == 1) {
        t |> equal(result.values[0], 7)
    }
}

[test(description = "a nested block reading the local that is later returned sees its real field values, not the return slot")]
def test_return_local_read_by_nested_block(t : T?) {
    var observed = 0
    let result = read_captured_result(observed)
    t |> equal(observed, 31)
    t |> equal(result.before, 11)
    t |> equal(result.count, 3)
    t |> equal(result.after, 17)
}

// a local aliasing the return CMRES (`var r` + `return <- r`), read
// as a call argument inside a HEAP-mode array literal:
// SimNode_MakeArrayHeap repoints abiCMRES at the heap block while it
// builds the elements, so without the VarCMRes fence those reads land
// in the zeroed heap buffer
struct Rec {
    s : uint64
    bind : uint
    items : array<int>
}

struct MiniRes {
    set0 : uint64
    set1 : uint64
}

def private mk(h : uint64; b : uint) : Rec {
    var w = Rec(s = h, bind = b)
    w.items |> push(int(b))
    return <- w
}

def private consume(r : MiniRes) : uint64 {
    // any gen2 [..] literal lowers to to_array_move(make-array) and is
    // heap-mode whatever its length
    var writes <- [
        mk(r.set0, 0u), mk(r.set0, 1u), mk(r.set0, 2u), mk(r.set0, 3u), mk(r.set0, 4u),
        mk(r.set0, 5u), mk(r.set0, 6u), mk(r.set0, 7u), mk(r.set0, 8u),
        mk(r.set1, 9u), mk(r.set1, 10u), mk(r.set1, 11u), mk(r.set1, 12u), mk(r.set1, 13u),
        mk(r.set1, 14u), mk(r.set1, 15u), mk(r.set1, 16u), mk(r.set1, 17u), mk(r.set1, 18u)]
    var sum = 0ul
    for (w in writes) {
        sum += w.s
    }
    return sum
}

def build_direct : MiniRes {
    var r = MiniRes(set0 = 0x1111ul, set1 = 0x2222ul)
    var writes <- [
        mk(r.set0, 0u), mk(r.set0, 1u), mk(r.set0, 2u), mk(r.set0, 3u), mk(r.set0, 4u),
        mk(r.set0, 5u), mk(r.set0, 6u), mk(r.set0, 7u), mk(r.set0, 8u),
        mk(r.set1, 9u), mk(r.set1, 10u), mk(r.set1, 11u), mk(r.set1, 12u), mk(r.set1, 13u),
        mk(r.set1, 14u), mk(r.set1, 15u), mk(r.set1, 16u), mk(r.set1, 17u), mk(r.set1, 18u)]
    var sum = 0ul
    for (w in writes) {
        sum += w.s
    }
    r.set0 = sum        // 9*0x1111 + 10*0x2222 = 0x9999 + 0x15554 = 0x1EEED
    return <- r
}

def build_via_callee : MiniRes {
    // the literal arrives via a by-ref callee - the shape auto-inline
    // splices into the CMRES-elided local
    var r = MiniRes(set0 = 0x1111ul, set1 = 0x2222ul)
    r.set0 = consume(r)
    return <- r
}

[test(description = "a heap-mode array literal built next to a CMRES-elided return local reads that local's fields, not the zeroed heap buffer")]
def test_cmres_heap_literal_direct(t : T?) {
    let r <- build_direct()
    t |> equal(r.set0, 0x1EEEDul)
    t |> equal(r.set1, 0x2222ul)
}

[test(description = "a heap-mode array literal in a by-ref callee of a CMRES-elided return local reads the local's fields correctly")]
def test_cmres_heap_literal_via_callee(t : T?) {
    let r <- build_via_callee()
    t |> equal(r.set0, 0x1EEEDul)
    t |> equal(r.set1, 0x2222ul)
}

// a local returned by `return a` shares the return CMRES only when
// every return returns it: any other return builds into the same slot
// and could read `a` while overwriting it
struct Pair {
    p : int
    q : int
}

[never_inline]
def swapped(x : Pair) : Pair => Pair(p = x.q, q = x.p)

[never_inline]
def make_local_reads(c : bool) : Pair {
    let a = Pair(p = 5, q = 7)
    if (c) return Pair(p = a.q, q = a.p)
    return a
}

[never_inline]
def call_reads(c : bool) : Pair {
    let a = Pair(p = 5, q = 7)
    if (c) return swapped(a)
    return a
}

[never_inline]
def partial_make_local_reads(c : bool) : Pair {
    let a = Pair(p = 5, q = 7)
    if (c) return Pair(p = a.p)
    return a
}

[never_inline]
def reference_reads(c : bool) : Pair {
    var a = Pair(p = 5, q = 7)
    let b & = unsafe(a)
    if (c) return Pair(p = b.q, q = b.p)
    return a
}

[never_inline]
def pointer_reads(c : bool) : Pair {
    var a = Pair(p = 5, q = 7)
    let pa = unsafe(addr(a))
    if (c) return Pair(p = pa.q, q = pa.p)
    return a
}

[never_inline]
def block_reads(c : bool) : Pair {
    let a = Pair(p = 5, q = 7)
    let get_q = $ { return a.q }
    let get_p = $ { return a.p }
    if (c) return Pair(p = invoke(get_q), q = invoke(get_p))
    return a
}

var private g_rra_pair : Pair? = null

[never_inline]
def swapped_global() : Pair => Pair(p = g_rra_pair.q, q = g_rra_pair.p)

[never_inline]
def global_pointer_reads(c : bool) : Pair {
    var a = Pair(p = 5, q = 7)
    g_rra_pair = unsafe(addr(a))
    if (c) return swapped_global()
    return a
}

class Holder {
    def pick(c : bool) : Pair {
        let a = Pair(p = 5, q = 7)
        if (c) return Pair(p = a.q, q = a.p)
        return a
    }
}

[test(description = "a struct literal returned on one path that reads the local returned on the other gets the local's original fields")]
def test_make_local_return_reads_alias(t : T?) {
    let r = make_local_reads(true)
    t |> equal(r.p, 7)
    t |> equal(r.q, 5)
    let s = make_local_reads(false)
    t |> equal(s.p, 5)
    t |> equal(s.q, 7)
}

[test(description = "a call result returned on one path that reads the local returned on the other gets the local's original fields")]
def test_call_return_reads_alias(t : T?) {
    let r = call_reads(true)
    t |> equal(r.p, 7)
    t |> equal(r.q, 5)
}

[test(description = "a partial struct literal returned beside a returned local zero-fills the fields it omits")]
def test_partial_make_local_return_reads_alias(t : T?) {
    let r = partial_make_local_reads(true)
    t |> equal(r.p, 5)
    t |> equal(r.q, 0)
}

[test(description = "a class method's other return path reads its returned local's original fields")]
def test_method_return_reads_alias(t : T?) {
    var h = new Holder()
    let r = h->pick(true)
    t |> equal(r.p, 7)
    t |> equal(r.q, 5)
    unsafe {
        delete h
    }
}

[test(description = "the other return path reads the returned local's original fields through a reference, a pointer, a block and a global pointer")]
def test_indirect_return_reads_alias(t : T?) {
    let r = reference_reads(true)
    t |> equal(r.p, 7)
    t |> equal(r.q, 5)
    let s = pointer_reads(true)
    t |> equal(s.p, 7)
    t |> equal(s.q, 5)
    let u = block_reads(true)
    t |> equal(u.p, 7)
    t |> equal(u.q, 5)
    let g = global_pointer_reads(true)
    t |> equal(g.p, 7)
    t |> equal(g.q, 5)
}

struct CmrFoo {
    bar : int
}

def cmr_newFoo() : CmrFoo {
    var tf : CmrFoo
    tf.bar = 1
    return tf
}

def cmr_newFooB(b : block<CmrFoo>) : CmrFoo => invoke(b)

def cmr_addBar(a, b : CmrFoo) : int => a.bar + b.bar

def cmr_makeSequence(var base : auto(numT) -&; max : numT) : array<numT> {
    var a : array<numT>
    resize(a, int(max) + 1 - int(base))
    for (tf in a) {
        tf = base++
    }
    return <- a
}

def cmr_joinSequences(l : array<auto(numT)>; r : array<numT>) : array<numT> {
    var a : array<numT>
    push_from(a, l, r)
    return <- a
}

def cmr_makeSequenceB(b : block<array<auto>>) : auto => <- invoke(b)

[test(description = "a struct returns by copy and an array by move, from functions and from blocks, as call arguments")]
def test_copy_and_move_on_return(t : T?) {
    t |> run("copy on return") @(t : T?) {
        let val = cmr_addBar(cmr_newFoo(), cmr_newFoo())
        t |> equal(val, 2)
        let val2 = cmr_addBar(
            cmr_newFooB() ${ var tf : CmrFoo; tf.bar = 1; return tf; },
            cmr_newFooB() ${ var tf : CmrFoo; tf.bar = 1; return tf; }
        )
        t |> equal(val2, 2)
    }
    t |> run("move on return") @(t : T?) {
        let z <- cmr_joinSequences(cmr_makeSequence(0, 4), cmr_makeSequence(5, 9))
        t |> equal(length(z), 10)
        for (i in range(9)) {
            t |> equal(z[i], i)
        }
    }
    t |> run("move on return in block") @(t : T?) {
        let z <- cmr_joinSequences(
            cmr_makeSequenceB() ${ return <- cmr_makeSequence(0, 4); },
            cmr_makeSequenceB() ${ return <- cmr_makeSequence(5, 9); }
        )
        t |> equal(length(z), 10)
        for (i in range(9)) {
            t |> equal(z[i], i)
        }
    }
}

struct MorPipeline {
    a : int
}

def operator delete(var p : MorPipeline) {
    assert(p.a == 2)
    p.a = 0
}

def mor_create_pipelines() : array<MorPipeline?> =>
    <- [new MorPipeline(a = 1), new MorPipeline(a = 2)]

def mor_fooBar() : MorPipeline? {
    var pipelines <- mor_create_pipelines()
    return <- pipelines[0]
} finally {
    unsafe {
        delete pipelines
    }
}

[test(description = "an element moved out of an array in the return survives the finally block that deletes the array")]
def test_move_on_return(t : T?) {
    t |> run("move on return with finally delete") @(t : T?) {
        var x = mor_fooBar()
        t |> equal(x.a, 1)
    }
}

var g_rr_t = 2

[unsafe_operation]
def rr_ret_ref() : auto& {
    var qq : auto& = g_rr_t
    unsafe {
        return qq
    }
}

[unsafe_operation]
def rr_ret_safe_ref(var a : auto&) : auto& {
    unsafe {
        return a
    }
}

def rr_add2(bl : block<int&>) {
    invoke(bl) += 2
}

[test(description = "a function or block returning a reference hands back the referenced variable itself, so writes through the result reach it")]
def test_return_reference(t : T?) {
    t |> run("return global ref") @(t : T?) {
        g_rr_t = 2
        unsafe {
            var x = rr_ret_ref()
            let xx : int& = rr_ret_safe_ref(x)
            t |> equal(xx, 2)
        }
    }
    t |> run("assign via returned ref") @(t : T?) {
        g_rr_t = 2
        unsafe {
            let x = rr_ret_ref()
            let z : int& = rr_ret_ref()
            t |> equal(x, 2)
            t |> equal(z, 2)
            rr_ret_ref() = 3
            t |> equal(x, 2)
            t |> equal(z, 3)
        }
    }
    t |> run("block returning ref") @(t : T?) {
        g_rr_t = 2
        unsafe {
            var x = rr_ret_ref()
            var xx : int& = rr_ret_safe_ref(x)
            xx = 4
            t |> equal(x, 4)
            rr_add2() $() : auto& {
                unsafe {
                    return x
                }
            }
            t |> equal(x, 6)
        }
    }
}

var g_hits = 0

def bump() {
    g_hits++
}

def bump_by(n : int) {
    g_hits += n
}

def call_void(a : block<(x : int) : void>) {
    a(3)
}

def ret_void_explicit(n : int) : void {
    return bump_by(n)
}

def ret_void_auto(n : int) {
    return bump_by(n)
}

def ret_void_early(n : int) {
    if (n > 0) {
        return bump_by(n)
    }
    bump_by(-1)
}

def ret_void_pipe(n : int) {
    return n |> bump_by()
}

def ret_void_fn_arrow(n : int) => bump_by(n)

def forward_void(blk : block<() : void>) {
    return blk()
}

def forward_generic(blk) => blk()

def mixed_result(n : int) : int {
    call_void() $(x) => bump_by(x)
    return g_hits + n
}

// until [constant_expression] folds the argument in, the raw instance
// is an empty void function
[generic, constant_expression(name), unused_argument(name)]
def get_by_name(name : string) {
    static_if (!typeinfo is_argument(name)) {
        static_if (name == "one") {
            return 1
        } static_elif (name == "two") {
            return 2
        }
    }
}

def pick_by_name(sel : int) {
    if (sel == 1) {
        return get_by_name("one")
    }
    return get_by_name("two")
}

def ping(n : int) : void {
    if (n <= 0) {
        return
    }
    g_hits++
    return pong(n - 1)
}

def pong(n : int) : void {
    if (n <= 0) {
        return
    }
    g_hits++
    return ping(n - 1)
}

[test(description = "return of a void call runs the call and returns, in blocks, lambdas, local functions, explicit, auto, early-out, piped and arrow-bodied functions")]
def test_return_void_expression(t : T?) {
    t |> run("block arrow with void body") @(t : T?) {
        g_hits = 0
        call_void() $(x) => bump_by(x)
        t |> equal(g_hits, 3)
    }

    t |> run("block arrow with explicit void result") @(t : T?) {
        g_hits = 0
        call_void() $(x : int) : void => bump_by(x)
        t |> equal(g_hits, 3)
    }

    t |> run("lambda arrow with void body") @(t : T?) {
        g_hits = 0
        let f = @(x : int) => bump_by(x)
        invoke(f, 5)
        t |> equal(g_hits, 5)
    }

    t |> run("local function arrow with void body") @(t : T?) {
        g_hits = 0
        let f = @@(x : int) => bump_by(x)
        invoke(f, 7)
        t |> equal(g_hits, 7)
    }

    t |> run("explicit return of a void call") @(t : T?) {
        g_hits = 0
        ret_void_explicit(11)
        t |> equal(g_hits, 11)
    }

    t |> run("auto result forced to void") @(t : T?) {
        g_hits = 0
        ret_void_auto(13)
        t |> equal(g_hits, 13)
        let fp : function<(n : int) : void> = @@ret_void_auto
        g_hits = 0
        invoke(fp, 2)
        t |> equal(g_hits, 2)
    }

    t |> run("early-out return of a void call") @(t : T?) {
        g_hits = 0
        ret_void_early(17)
        t |> equal(g_hits, 17)
        g_hits = 0
        ret_void_early(0)
        t |> equal(g_hits, -1)
    }

    t |> run("pipe into void call in return position") @(t : T?) {
        g_hits = 0
        ret_void_pipe(19)
        t |> equal(g_hits, 19)
    }

    t |> run("named function arrow body with void call") @(t : T?) {
        g_hits = 0
        ret_void_fn_arrow(23)
        t |> equal(g_hits, 23)
    }
}

[test(description = "a void block result forwards through return, a transiently void generic call does not poison an auto result, and mutually recursive void functions forward through return")]
def test_return_void_forwarding(t : T?) {
    t |> run("forwarding a void block result") @(t : T?) {
        g_hits = 0
        forward_void() $ => bump()
        t |> equal(g_hits, 1)
    }

    t |> run("generic forwarding of a void block") @(t : T?) {
        g_hits = 0
        forward_generic() $ => bump()
        t |> equal(g_hits, 1)
    }

    t |> run("void block inside a non-void function") @(t : T?) {
        g_hits = 0
        t |> equal(mixed_result(10), 13)
    }

    t |> run("transiently-void generic call does not poison a bare-auto result") @(t : T?) {
        t |> equal(pick_by_name(1), 1)
        t |> equal(pick_by_name(2), 2)
    }

    t |> run("mutually recursive void functions forward through return") @(t : T?) {
        g_hits = 0
        ping(5)
        t |> equal(g_hits, 5)
    }
}

struct InscopeFoo {
    a : int
}

[sideeffects]
def inscope_buggy(skip : bool) {
    var a = new InscopeFoo
    if (skip) {
        return
    }
    var b = new InscopeFoo
} finally {
    unsafe {
        delete a
        delete b
    }
}

[test(description = "an early return before a later local is declared still runs the finally block that deletes both locals, without touching the undeclared one")]
def test_inscope_return(t : T?) {
    t |> run("inscope return with finally delete") @(t : T?) {
        inscope_buggy(true)
        t |> success(true)
    }
}

struct IcFoo {
    a, b : int
}

def func : IcFoo => IcFoo(a = 1, b = 2)

def funcC : IcFoo const => IcFoo(a = 1, b = 2)

def funcA(t : int) : IcFoo => IcFoo(a = t, b = t + 1)

def funcAC(t : int) : IcFoo const => IcFoo(a = t, b = t + 1)

[hybrid]
def hfunc : IcFoo => IcFoo(a = 1, b = 2)

[hybrid]
def hfuncC : IcFoo const => IcFoo(a = 1, b = 2)

[hybrid]
def hfuncA(t : int) : IcFoo => IcFoo(a = t, b = t + 1)

[hybrid]
def hfuncAC(t : int) : IcFoo const => IcFoo(a = t, b = t + 1)

def check(t : T?; f : IcFoo) {
    t |> equal(f.a, 1)
    t |> equal(f.b, 2)
}

def checkInvoke(t : T?; obj) {
    check(t, invoke(obj))
}

def checkInvoke(t : T?; arg; obj) {
    check(t, invoke(obj, arg))
}

[test(description = "a struct returned by value arrives intact from direct and hybrid calls and from invoked function pointers, blocks and lambdas, const or not")]
def test_invoke_cmres(t : T?) {
    t |> run("direct function calls") @(t : T?) {
        check(t, func())
        check(t, funcA(1))
        check(t, funcC())
        check(t, funcAC(1))
    }
    t |> run("hybrid function calls") @(t : T?) {
        check(t, hfunc())
        check(t, hfuncA(1))
        check(t, hfuncC())
        check(t, hfuncAC(1))
    }
    t |> run("invoke function pointers") @(t : T?) {
        checkInvoke(t, @@func)
        checkInvoke(t, 1, @@funcA)
        checkInvoke(t, @@funcC)
        checkInvoke(t, 1, @@funcAC)
    }
    t |> run("invoke blocks") @(t : T?) {
        checkInvoke(t) $() : IcFoo {
            return IcFoo(a = 1, b = 2)
        }
        checkInvoke(t) $() : IcFoo const {
            return IcFoo(a = 1, b = 2)
        }
        checkInvoke(t, 1) $(tt : int) : IcFoo {
            return IcFoo(a = tt, b = tt + 1)
        }
        checkInvoke(t, 1) $(tt : int) : IcFoo const {
            return IcFoo(a = tt, b = tt + 1)
        }
    }
    t |> run("invoke lambdas") @(t : T?) {
        checkInvoke(t) <| @() : IcFoo {
            return IcFoo(a = 1, b = 2)
        }
        checkInvoke(t) <| @() : IcFoo const {
            return IcFoo(a = 1, b = 2)
        }
        checkInvoke(t, 1) <| @(tt : int) : IcFoo {
            return IcFoo(a = tt, b = tt + 1)
        }
        checkInvoke(t, 1) <| @(tt : int) : IcFoo const {
            return IcFoo(a = tt, b = tt + 1)
        }
    }
}

def swapped_pair() : tuple<int; int> => (g_pair._1, g_pair._0)

[test(description = "an invoked function writing its tuple result into another module's global reads that global's old value first")]
def test_invoke_cmres_into_global_read_by_later_module(t : T?) {
    g_pair = (1, 2)
    set_pair(@@swapped_pair)
    t |> equal(g_pair._0, 2)
    t |> equal(g_pair._1, 1)
}

// the write a recursive self-call makes through a `var T&` argument
// is recorded by the access analysis, so a later read of that local
// is not const-folded back to its initializer
def rec_cond(n : int; var out : bool&) : bool {
    if (n <= 1) { out = true; return true }
    var inner = false
    let unused = rec_cond(n - 1, inner)
    if (inner) { return true } // nolint:STYLE017 - the condition read is under test
    return false
}

def rec_ret(n : int; var out : bool&) : bool {
    if (n <= 1) { out = true; return true }
    var inner = false
    let unused = rec_ret(n - 1, inner)
    return inner
}

def rec_int(n : int; var acc : int&) : int {
    if (n <= 0) { acc = 100; return 100 }
    var inner = 0
    let unused = rec_int(n - 1, inner)
    if (inner == 100) { return inner }
    return -1
}

// mutual recursion through a cycle: both the back edge and the
// forward edge record the write
def mr_a(n : int; var out : bool&) : bool {
    if (n <= 1) { out = true; return true }
    var inner = false
    let unused = mr_b(n - 1, inner)
    return inner
}
def mr_b(n : int; var out : bool&) : bool {
    if (n <= 1) { out = true; return true }
    var inner = false
    let unused = mr_a(n - 1, inner)
    return inner
}

def leaf(x : int; var out : bool&) : bool { out = x > 0; return out }
def caller(x : int) : bool {
    var inner = false
    let unused = leaf(x, inner)
    if (inner) { return true } // nolint:STYLE017 - mirrors rec_cond's condition-read shape
    return false
}

[test(description = "a write a recursive or mutually recursive call makes through a var reference argument is seen by the caller's later read, in a condition, a return and arithmetic")]
def test_recursive_ref_out_param(t : T?) {
    t |> run("direct recursion, condition read") @(t : T?) {
        var b = false
        t |> success(rec_cond(2, b), "recursive write read in a condition")
    }
    t |> run("direct recursion, return read") @(t : T?) {
        var b = false
        t |> success(rec_ret(2, b), "recursive write read as a return value")
    }
    t |> run("direct recursion, int condition read") @(t : T?) {
        var a = 0
        t |> equal(rec_int(1, a), 100)
    }
    t |> run("mutual recursion") @(t : T?) {
        var b1 = false
        var b2 = false
        t |> success(mr_a(2, b1), "mutual recursion a->b")
        t |> success(mr_b(2, b2), "mutual recursion b->a")
    }
    t |> run("non-recursive control") @(t : T?) {
        t |> success(caller(5), "non-recursive write read in a condition")
    }
}

struct ArgSpin {
    x : int
    y : int
}

struct ArgBox {
    a : int
    b : int
}

[never_inline, sideeffects]
def arg_spin(x : int) : ArgSpin => ArgSpin(x = x, y = x)

[never_inline, sideeffects]
def arg_box(v : int) : ArgBox => ArgBox(a = v, b = v)

[never_inline, sideeffects]
def arg_cells(v : int) : int[4] => fixed_array(v, v, v, v)

[never_inline]
def spin_and_box(spin : ArgSpin; box : ArgBox) : int => spin.x * 100 + box.a

[never_inline]
def spin_and_cells(spin : ArgSpin; cells : int[4]) : int => spin.x * 100 + cells[0]

[never_inline]
def same_spin(spin : ArgSpin) : ArgSpin const& {
    unsafe {
        return spin
    }
}

[never_inline]
def same_cells(cells : int[4]) : int[4] const& {
    unsafe {
        return cells
    }
}

[never_inline]
def same_any(var a : auto(TT)&) : TT& {
    unsafe {
        return a
    }
}

[never_inline]
def operator ~(spin : ArgSpin) : ArgSpin const& {
    unsafe {
        return spin
    }
}

[never_inline]
def operator <<(spin : ArgSpin; box : ArgBox) : ArgSpin const& {
    unsafe {
        return box.a > 0 ? spin : g_arg_spin
    }
}

let g_arg_spin = ArgSpin(x = 9, y = 9)

[test(description = "an argument passed with <-, plain or named, keeps its value while the next argument, a struct literal, an array literal or a call, is built")]
def test_moved_argument_beside_a_temporary(t : T?) {
    t |> run("a struct literal next") @(t : T?) {
        t |> equal(spin_and_box(<- arg_spin(3), ArgBox(a = 7, b = 7)), 307)
        t |> equal(spin_and_box([spin <- arg_spin(3), box = ArgBox(a = 7, b = 7)]), 307)
    }
    t |> run("an array literal next") @(t : T?) {
        t |> equal(spin_and_cells(<- arg_spin(3), fixed_array(7, 7, 7, 7)), 307)
        t |> equal(spin_and_cells([spin <- arg_spin(3), cells = fixed_array(7, 7, 7, 7)]), 307)
    }
    t |> run("a call next") @(t : T?) {
        t |> equal(spin_and_box(<- arg_spin(3), arg_box(7)), 307)
        t |> equal(spin_and_box([spin <- arg_spin(3), box = arg_box(7)]), 307)
    }
    t |> run("both arguments moved") @(t : T?) {
        t |> equal(spin_and_box(<- arg_spin(3), <- arg_box(7)), 307)
        t |> equal(spin_and_box([spin <- arg_spin(3), box <- arg_box(7)]), 307)
    }
}

[test(description = "a value made in place and handed back by reference, from a function, a generic, an operator or an invoke, keeps its value while the next argument, a later local or a loop body builds its own")]
def test_temporary_returned_by_reference(t : T?) {
    t |> run("a function") @(t : T?) {
        t |> equal(spin_and_box(same_spin(arg_spin(3)), ArgBox(a = 7, b = 7)), 307)
        t |> equal(spin_and_box(same_spin(same_spin(arg_spin(3))), arg_box(7)), 307)
    }
    t |> run("a generic") @(t : T?) {
        t |> equal(spin_and_box(same_any(arg_spin(3)), arg_box(7)), 307)
    }
    t |> run("a unary operator") @(t : T?) {
        t |> equal(spin_and_box(~arg_spin(3), arg_box(7)), 307)
    }
    t |> run("a binary operator") @(t : T?) {
        t |> equal(spin_and_box(arg_spin(3) << arg_box(1), arg_box(7)), 307)
    }
    t |> run("an invoke of a function") @(t : T?) {
        let same = @@same_spin
        t |> equal(spin_and_box(invoke(same, arg_spin(3)), arg_box(7)), 307)
    }
    t |> run("an invoke of a block") @(t : T?) {
        let same = $(spin : ArgSpin) : ArgSpin const& {
            unsafe {
                return spin
            }
        }
        t |> equal(spin_and_box(invoke(same, arg_spin(3)), arg_box(7)), 307)
    }
    t |> run("a later local") @(t : T?) {
        unsafe {
            let spin & = same_spin(arg_spin(3))
            let box = arg_box(7)
            t |> equal(spin_and_box(spin, box), 307)
        }
    }
    t |> run("a loop body") @(t : T?) {
        var sum = 0
        for (cell in same_cells(arg_cells(3))) {
            let box = arg_box(7)
            sum += cell * 100 + box.a
        }
        t |> equal(sum, 1228)
    }
}

struct TwoArrays {
    xs : array<int>
    ys : array<int>
}

struct CloneCounted {
    n : int
}

def clone(var dst : CloneCounted; src : CloneCounted) {
    dst.n = src.n + 100
}

[test(description = "an array, fixed array, tuple or table literal element written with <- moves the named value in and leaves it empty")]
def test_literal_element_explicit_move(t : T?) {
    t |> run("array literal of fields") @(t : T?) {
        var s = TwoArrays(xs <- cmr_makeSequence(0, 1), ys <- cmr_makeSequence(0, 2))
        var total = 0
        for (a in [ <- s.xs, <- s.ys]) {
            total += length(a)
        }
        t |> equal(total, 5)
        t |> equal(length(s.xs), 0)
        t |> equal(length(s.ys), 0)
    }
    t |> run("fixed array literal") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        let lit <- fixed_array(<- a)
        t |> equal(length(lit[0]), 2)
        t |> equal(length(a), 0)
    }
    t |> run("tuple literal") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        let tup <- (<- a, 1)
        t |> equal(length(tup._0), 2)
        t |> equal(length(a), 0)
    }
    t |> run("named tuple literal") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        let tup <- (xs <- a, n = 1)
        t |> equal(length(tup.xs), 2)
        t |> equal(length(a), 0)
    }
    t |> run("named tuple literal of a destructured variable") @(t : T?) {
        var (ints, count) <- (cmr_makeSequence(0, 1), 1)
        let tup <- (xs <- ints, n = count)
        t |> equal(length(tup.xs), 2)
        t |> equal(length(ints), 0)
    }
    t |> run("table literal value") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        var tab <- { 1 => <- a }
        t |> equal(length(unsafe(tab[1])), 2)
        t |> equal(length(a), 0)
    }
}

[test(description = "a comprehension element written with <- moves each source element into the result, in the array and table forms")]
def test_comprehension_element_explicit_move(t : T?) {
    t |> run("array comprehension") @(t : T?) {
        var src <- [cmr_makeSequence(0, 0), cmr_makeSequence(0, 1)]
        let dst <- [for (x in src); <- x]
        t |> equal(length(dst[1]), 2)
        t |> equal(length(src[1]), 0)
    }
    t |> run("set comprehension") @(t : T?) {
        var src <- ["one", "two"]
        let names <- {for (name in src); <- name}
        t |> equal(length(names), 2)
        t |> success(key_exists(names, "two"))
    }
    t |> run("table comprehension") @(t : T?) {
        var src <- [cmr_makeSequence(0, 0), cmr_makeSequence(0, 1)]
        var dst <- { for (i in range(2)); i => <- src[i] }
        t |> equal(length(unsafe(dst[1])), 2)
        t |> equal(length(src[1]), 0)
    }
}

[test(description = "a literal or comprehension element that is a temporary needs no <-, and a named tuple field written with := clones its source")]
def test_literal_element_temporary_and_clone(t : T?) {
    t |> run("call results and nested literals") @(t : T?) {
        let lit <- [cmr_makeSequence(0, 0), [1, 2]]
        t |> equal(length(lit[1]), 2)
        let tup <- (cmr_makeSequence(0, 2), 1)
        t |> equal(length(tup._0), 3)
        var tab <- { 1 => cmr_makeSequence(0, 3) }
        t |> equal(length(unsafe(tab[1])), 4)
        let comp <- [for (i in range(2)); cmr_makeSequence(0, i - 1)]
        t |> equal(length(comp[1]), 1)
        let either <- [for (i in range(2)); i == 0 ? cmr_makeSequence(0, 4) : [1, 2]]
        t |> equal(length(either[0]), 5)
        t |> equal(length(either[1]), 2)
    }
    t |> run("clone_to_move keeps the source") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        let lit <- [clone_to_move(a)]
        t |> equal(length(lit[0]), 2)
        t |> equal(length(a), 2)
    }
    t |> run("named tuple clone runs a copyable type's own clone") @(t : T?) {
        let src = CloneCounted(n = 1)
        let tup <- (c := src, k = 1)
        t |> equal(tup.c.n, 101)
        let plain <- (c = src, k = 1)
        t |> equal(plain.c.n, 1)
    }
    t |> run("named tuple clone of a destructured variable") @(t : T?) {
        var (ints, count) <- (cmr_makeSequence(0, 1), 1)
        let tup <- (xs := ints, n = count)
        t |> equal(length(tup.xs), 2)
        t |> equal(length(ints), 2)
    }
    t |> run("named tuple clone") @(t : T?) {
        var a <- cmr_makeSequence(0, 1)
        let tup <- (xs := a, n = 1)
        t |> equal(length(tup.xs), 2)
        t |> equal(length(a), 2)
    }
}

struct CopyablePair {
    name : string
    n : int
}

struct PairHolder {
    pair : CopyablePair
}

var g_moved_pair : CopyablePair

[never_inline]
def return_moved_local() : CopyablePair {
    var res = CopyablePair(name = "local", n = 3)
    return <- res
}

[never_inline]
def length_of_kept_argument(text : string) => length(text)

[never_inline]
def count_of_kept_argument(pair : CopyablePair) => pair.n

[test(description = "a copyable value written with <- in an array, fixed array, tuple, named tuple or table literal is left empty")]
def test_literal_element_move_of_copyable(t : T?) {
    t |> run("array literal") @(t : T?) {
        var name = "one"
        var n = 7
        var pair = CopyablePair(name = "p", n = 2)
        var ptr = new CopyablePair(name = "q", n = 3)
        let names <- [ <- name]
        let ints <- [ <- n]
        let pairs <- [ <- pair]
        let ptrs <- [ <- ptr]
        t |> equal(names[0], "one")
        t |> equal(name, "")
        t |> equal(ints[0], 7)
        t |> equal(n, 0)
        t |> equal(pairs[0].name, "p")
        t |> equal(pair.name, "")
        t |> equal(pair.n, 0)
        t |> equal(ptrs[0].n, 3)
        t |> success(ptr == null)
    }
    t |> run("array literal of a field and an element") @(t : T?) {
        var holder = PairHolder(pair = CopyablePair(name = "h", n = 4))
        var src <- ["a", "b"]
        let pairs <- [ <- holder.pair]
        let picked <- [ <- src[1]]
        t |> equal(pairs[0].n, 4)
        t |> equal(holder.pair.n, 0)
        t |> equal(picked[0], "b")
        t |> equal(src[1], "")
        t |> equal(src[0], "a")
    }
    t |> run("fixed array literal") @(t : T?) {
        var name = "one"
        let lit = fixed_array(<- name, "two")
        t |> equal(lit[0], "one")
        t |> equal(name, "")
    }
    t |> run("tuple literal") @(t : T?) {
        var name = "one"
        var n = 7
        let tup = (<- name, <- n)
        t |> equal(tup._0, "one")
        t |> equal(tup._1, 7)
        t |> equal(name, "")
        t |> equal(n, 0)
    }
    t |> run("named tuple literal") @(t : T?) {
        var name = "one"
        var pair = CopyablePair(name = "p", n = 2)
        let tup = (text <- name, pair <- pair, k = 1)
        t |> equal(tup.text, "one")
        t |> equal(tup.pair.n, 2)
        t |> equal(name, "")
        t |> equal(pair.n, 0)
    }
    t |> run("table literal value") @(t : T?) {
        var name = "one"
        let tab <- { 1 => <- name }
        t |> equal(tab?[1] ?? "", "one")
        t |> equal(name, "")
    }
}

[test(description = "under <- a temporary element arrives intact, the chosen arm of a ? : is left empty, and a call argument is left to the callee")]
def test_literal_element_move_special_sources(t : T?) {
    t |> run("temporary element under <-") @(t : T?) {
        let pairs <- [ <- return_moved_local()]
        let tup = (<- return_moved_local(), 1)
        t |> equal(pairs[0].n, 3)
        t |> equal(tup._0.name, "local")
    }
    t |> run("either arm of a ? : under <-") @(t : T?) {
        var first = "one"
        var second = "two"
        let picked <- [ <- (first == "one" ? first : second)]
        t |> equal(picked[0], "one")
        t |> equal(first, "")
        t |> equal(second, "two")
    }
    t |> run("call argument under <- is left to the callee") @(t : T?) {
        var name = "one"
        var pair = CopyablePair(name = "p", n = 2)
        t |> equal(length_of_kept_argument(<- name), 3)
        t |> equal(count_of_kept_argument(<- pair), 2)
        t |> equal(name, "one")
        t |> equal(pair.n, 2)
    }
}

[test(description = "a comprehension element written with <- leaves each copyable source element empty, in the array, tuple-element and table forms")]
def test_comprehension_element_move_of_copyable(t : T?) {
    t |> run("array comprehension") @(t : T?) {
        var src <- ["one", "two"]
        let dst <- [for (x in src); <- x]
        t |> equal(dst[1], "two")
        t |> equal(src[0], "")
        t |> equal(src[1], "")
    }
    t |> run("tuple element of a comprehension") @(t : T?) {
        var src <- ["one", "two"]
        let dst <- [for (x in src); (<- x, 1)]
        t |> equal(dst[1]._0, "two")
        t |> equal(src[1], "")
    }
    t |> run("table comprehension") @(t : T?) {
        var src <- ["one", "two"]
        let dst <- { for (i in range(2)); i => <- src[i] }
        t |> equal(dst?[1] ?? "", "two")
        t |> equal(src[1], "")
    }
}

[never_inline]
def return_moved_argument(var src : CopyablePair&) : CopyablePair => <- src

def return_moved_argument_inlined(var src : CopyablePair&) : CopyablePair => <- src

[never_inline]
def return_moved_global() => <- g_moved_pair

[never_inline]
def return_moved_field(var holder : PairHolder&) => <- holder.pair

[never_inline]
def return_moved_element(var pairs : array<CopyablePair>) => <- pairs[1]

[never_inline]
def return_moved_string(var text : string&) : string => <- text

[never_inline]
def return_moved_either(var a, b : CopyablePair&; pick : bool) : CopyablePair => <- (pick ? a : b)

[never_inline]
def return_moved_loop_element(var pairs : array<CopyablePair>) : CopyablePair {
    for (pair in pairs) {
        return <- pair
    }
    return CopyablePair()
}

[never_inline]
def return_moved_pointer_field(var holder : PairHolder?) : CopyablePair {
    var own = holder
    return <- own.pair
}

[never_inline]
def return_copied_argument(var src : CopyablePair&) : CopyablePair => src

[test(description = "return <- of a copyable argument, global, field, element, loop variable or ? : arm leaves it empty, from a call and an inlined call, and a plain return keeps its source")]
def test_return_move_of_copyable(t : T?) {
    t |> run("reference argument") @(t : T?) {
        var src = CopyablePair(name = "a", n = 1)
        let got = return_moved_argument(src)
        t |> equal(got.name, "a")
        t |> equal(got.n, 1)
        t |> equal(src.name, "")
        t |> equal(src.n, 0)
    }
    t |> run("reference argument of an inlined call") @(t : T?) {
        var src = CopyablePair(name = "a", n = 1)
        let got = return_moved_argument_inlined(src)
        t |> equal(got.n, 1)
        t |> equal(src.n, 0)
    }
    t |> run("global") @(t : T?) {
        g_moved_pair = CopyablePair(name = "g", n = 7)
        let got = return_moved_global()
        t |> equal(got.n, 7)
        t |> equal(g_moved_pair.n, 0)
        t |> equal(g_moved_pair.name, "")
    }
    t |> run("field and element") @(t : T?) {
        var holder = PairHolder(pair = CopyablePair(name = "h", n = 4))
        var pairs <- [CopyablePair(name = "x", n = 5), CopyablePair(name = "y", n = 6)]
        let field = return_moved_field(holder)
        let element = return_moved_element(pairs)
        t |> equal(field.n, 4)
        t |> equal(holder.pair.n, 0)
        t |> equal(element.n, 6)
        t |> equal(pairs[1].n, 0)
        t |> equal(pairs[0].n, 5)
    }
    t |> run("either arm of a ? :") @(t : T?) {
        var first = CopyablePair(name = "f", n = 1)
        var second = CopyablePair(name = "s", n = 2)
        let got = return_moved_either(first, second, false)
        t |> equal(got.n, 2)
        t |> equal(second.n, 0)
        t |> equal(first.n, 1)
    }
    t |> run("loop variable and a field read through a local pointer") @(t : T?) {
        var pairs <- [CopyablePair(name = "x", n = 5), CopyablePair(name = "y", n = 6)]
        var holder = new PairHolder(pair = CopyablePair(name = "h", n = 4))
        let element = return_moved_loop_element(pairs)
        let field = return_moved_pointer_field(holder)
        t |> equal(element.n, 5)
        t |> equal(pairs[0].n, 0)
        t |> equal(pairs[1].n, 6)
        t |> equal(field.n, 4)
        t |> equal(holder.pair.n, 0)
    }
    t |> run("return with no <- keeps its source") @(t : T?) {
        var src = CopyablePair(name = "a", n = 1)
        let got = return_copied_argument(src)
        t |> equal(got.n, 1)
        t |> equal(src.n, 1)
    }
    t |> run("string") @(t : T?) {
        var text = "one"
        let got = return_moved_string(text)
        t |> equal(got, "one")
        t |> equal(text, "")
    }
}

[test(description = "a block return <- leaves a copyable local of the enclosing function or a pointer empty, and the block's own local and a function's own local arrive intact")]
def test_block_return_move_of_copyable(t : T?) {
    t |> run("block") @(t : T?) {
        var src = CopyablePair(name = "b", n = 8)
        var text = "one"
        let got = invoke($() : CopyablePair { return <- src })
        let got_text = invoke($() : string { return <- text })
        t |> equal(got.n, 8)
        t |> equal(src.n, 0)
        t |> equal(got_text, "one")
        t |> equal(text, "")
    }
    t |> run("block returning a pointer and its own local") @(t : T?) {
        var ptr = new CopyablePair(name = "p", n = 9)
        let got_ptr = invoke($() : CopyablePair? { return <- ptr })
        let got_own = invoke($() : CopyablePair {
            var own = CopyablePair(name = "own", n = 10)
            return <- own
        })
        t |> equal(got_ptr.n, 9)
        t |> success(ptr == null)
        t |> equal(got_own.name, "own")
        t |> equal(got_own.n, 10)
    }
    t |> run("local") @(t : T?) {
        let got = return_moved_local()
        t |> equal(got.name, "local")
        t |> equal(got.n, 3)
    }
}

[never_inline]
def length_of_taken_string(var text : string&) : int {
    var taken <- text
    taken = "{taken}!"
    return length(taken)
}

[never_inline]
def value_of_taken_int(var n : int&) : int {
    let taken <- n
    return taken
}

[test(description = "a variable initialized with <- from a copyable value leaves the source empty, whether the variable is var or let")]
def test_variable_init_move_of_copyable(t : T?) {
    var text = "one"
    var n = 7
    t |> equal(length_of_taken_string(text), 4)
    t |> equal(text, "")
    t |> equal(value_of_taken_int(n), 7)
    t |> equal(n, 0)
    var local_text = "two"
    var pair = CopyablePair(name = "p", n = 2)
    let taken_text <- local_text
    let taken_pair <- pair
    t |> equal(taken_text, "two")
    t |> equal(local_text, "")
    t |> equal(taken_pair.n, 2)
    t |> equal(pair.n, 0)
}

def iterate_named_elements(var src : array<array<int>>) : tuple<type_name : string; total : int> {
    var total = 0
    unsafe {
        var it <- [iterator for(y in src); y]
        for (x in it) {
            total += length(x)
        }
        return (type_name = typeinfo typename(it), total = total)
    }
}

def iterate_temporary_elements() : tuple<type_name : string; total : int> {
    var total = 0
    var it <- [iterator for(i in range(3)); cmr_makeSequence(0, i - 1)]
    let type_name = typeinfo typename(it)
    for (x in it) {
        total += length(x)
    }
    return (type_name, total)
}

[test(description = "an iterator comprehension over a named non-copyable element yields references to every element, and over a temporary yields the values by move")]
def test_iterator_comprehension_element(t : T?) {
    t |> run("named element") @(t : T?) {
        var src <- [cmr_makeSequence(0, 0), cmr_makeSequence(0, 1)]
        let res = iterate_named_elements(src)
        t |> equal(res.type_name, "iterator<array<int>&>")
        t |> equal(res.total, 3)
    }
    t |> run("temporary element") @(t : T?) {
        let res = iterate_temporary_elements()
        t |> equal(res.type_name, "iterator<array<int>>")
        t |> equal(res.total, 3)
    }
}

struct LoopRow {
    id : int
    name : string
}

def loop_rows() : iterator<LoopRow> {
    return <- generator<LoopRow> {
        for (i in range(3)) {
            yield LoopRow(id = i + 1, name = "row {i + 1}")
        }
        return false
    }
}

[never_inline]
def first_loop_row(var src : iterator<LoopRow>) : LoopRow {
    for (it in src) {
        return it
    }
    panic("empty")
}

[never_inline]
def loop_row_with_id(var src : iterator<LoopRow>; id : int) : LoopRow {
    for (it in src) {
        if (it.id == id) {
            return it
        }
    }
    panic("not found")
}

[test(description = "returning the struct loop variable of an iterator from inside the loop returns the element, on the first and on a later iteration")]
def test_return_loop_variable(t : T?) {
    let first = first_loop_row(loop_rows())
    t |> equal(first.id, 1)
    t |> equal(first.name, "row 1")
    let third = loop_row_with_id(loop_rows(), 3)
    t |> equal(third.id, 3)
    t |> equal(third.name, "row 3")
}

[test(description = "constant_expression functions with one name in two modules keep their own bodies when called with the same constant")]
def test_constant_expression_same_name(t : T?) {
    let x = 3
    t |> equal(_constant_expression_first::scale(2, x), 6 + FIRST_OFFSET)
    t |> equal(_constant_expression_second::scale(2, x), 6 + SECOND_OFFSET)
}

[test(description = "a constant_expression function calls a private function of its own module")]
def test_constant_expression_private_helper(t : T?) {
    let x = 3
    t |> equal(scale_by_helper(2, x), 6 + FIRST_OFFSET)
}

typedef distinct Ticket = int
typedef distinct Caption = string

enum Stage {
    first
    second
}

def operator :=(var into : Ticket&; from : Ticket) {
    into = Ticket(*from + 10)
}

def operator :=(var into : Caption&; _from : Caption) {
    into = Caption("by operator")
}

def operator :=(var into : Stage&; _from : Stage) {
    into = Stage.second
}

typedef distinct Coin = int

variant Money {
    coin : Coin
    none : int
}

def take_coin(number : int; coin : Coin) : int => number + *coin

[test(description = "an operator := that writes its source reaches the variable given to a tuple field, a variant field and a named argument, also when the source type of the operator is an alias declared below it")]
def test_clone_of_a_field_writes_its_source(t : T?) {
    var one, two, three = Coin(5)
    let pair = (number = 1, coin := one)
    t |> equal(*pair.coin, 5)
    t |> equal(*one, 0, "a tuple field")
    let money = Money(coin := two)
    t |> equal(*(money as coin), 5)
    t |> equal(*two, 0, "a variant field")
    t |> equal(take_coin([number = 10, coin := three]), 15)
    t |> equal(*three, 0, "a named argument")
}

def operator :=(var into : Coin&; var from : WrittenCoin& ==const) {
    into = from
    from = Coin(0)
}

typedef WrittenCoin = Coin

var g_ticket := Ticket(1)

enum Seat {
    empty
    booked
    taken
}

def operator :=(var into : Seat&; var _from : Seat&) {
    into = Seat.booked
    _from = Seat.taken
}

var g_seat = Seat.empty
var g_booked := g_seat

typedef distinct Voucher = string
typedef distinct Stamp = int

def operator :=(var into : Voucher&; var _from : Voucher&#) {
    *into = "cloned"
    *_from = "spent"
}

def operator :=(var into : Stamp&; var _from : Stamp&#) {
    *into = 10
    *_from = 0
}

def spend_voucher(var voucher : Voucher&#) : string {
    let taken := voucher
    return clone_string(*taken)
}

def spend_stamp(var stamp : Stamp&#) : int {
    let taken := stamp
    return *taken
}

[test(description = "an initialization with := runs the user's operator of a distinct type and of an enumeration, as an assignment does, and an operator that writes its source reaches the variable it is given")]
def test_clone_init_runs_the_operator_of_a_simple_type(t : T?) {
    let ticket = Ticket(2)
    let cloned := ticket
    let typed : Ticket := ticket
    t |> equal(*cloned, 12, "let")
    t |> equal(*typed, 12, "a declared type")
    t |> equal(*g_ticket, 11, "a global")
    t |> equal(g_booked, Seat.booked, "a global cloned from a global")
    t |> equal(g_seat, Seat.taken, "the global the operator has written")
    let title := Caption("source")
    t |> equal(*title, "by operator", "a distinct string")
    let stage := Stage.first
    t |> equal(stage, Stage.second, "an enumeration")
    var coin = Coin(5)
    let taken := coin
    t |> equal(*taken, 5, "the operator that writes its source")
    t |> equal(*coin, 0, "the source it has written")
    var voucher = Voucher("fresh")
    var stamp = Stamp(5)
    unsafe {
        t |> equal(spend_voucher(reinterpret<Voucher&#>(voucher)), "cloned", "a temporary string")
        t |> equal(spend_stamp(reinterpret<Stamp&#>(stamp)), 10, "a temporary number")
    }
    t |> equal(*voucher, "spent", "the temporary string it has written")
    t |> equal(*stamp, 0, "the temporary number it has written")
}

[test(description = "a clone of a table, temporary or not, keeps its string keys, also in a module with its own operators := and = for a string")]
def test_clone_of_a_table_keeps_string_keys(t : T?) {
    t |> equal(clone_text("source"), "by operator")
    t |> equal(copy_text("source"), "by assignment")
    let by_name <- { "one" => 1, "two" => 2 }
    let names <- { "three", "four" }
    let copy <- clone_string_keys(by_name, names)
    t |> equal(length(copy.by_name), 2)
    t |> success(copy.by_name |> key_exists("one"))
    t |> equal(length(copy.names), 2)
    t |> success(copy.names |> key_exists("three"))
    unsafe {
        let brief <- clone_string_keys(reinterpret<table<string; int>#>(by_name),
            reinterpret<table<string>#>(names))
        t |> equal(length(brief.by_name), 2, "a temporary table")
        t |> success(brief.by_name |> key_exists("one"), "a temporary table")
        t |> equal(length(brief.names), 2, "a temporary table without values")
        t |> success(brief.names |> key_exists("three"), "a temporary table without values")
    }
}

struct Shared {
    text : string
}

def operator :=(var into : Shared&; _from : Shared ==const) {
    into.text = "constant"
}

def operator :=(var into : Shared&; var _from : Shared ==const) {
    into.text = "writable"
}

def operator :=(var into : Shared&; _from : Shared# ==const) {
    into.text = "constant temporary"
}

def operator :=(var into : Shared&; var _from : Shared# ==const) {
    into.text = "writable temporary"
}

struct SharedParts {
    one : Shared
    list : array<Shared>
    pair : tuple<array<int>; Shared>
}

def clone_shared(from : SharedParts) {
    var copy : SharedParts
    copy := from
    return <- copy
}

def clone_writable_shared(var from : SharedParts) {
    var copy : SharedParts
    copy := from
    return <- copy
}

def check_shared(t : T?; copy : SharedParts; expected : string) {
    t |> equal(copy.one.text, expected, "a field")
    t |> equal(copy.list[0].text, expected, "an array element")
    t |> equal(copy.pair._1.text, expected, "a tuple element")
}

[test(description = "the := of a part of a struct is picked by the constness of the struct it is cloned from")]
def test_clone_of_a_struct_keeps_the_constness_of_its_source(t : T?) {
    var source : SharedParts
    source.list |> resize(1)
    t |> check_shared(clone_shared(source), "constant")
    t |> check_shared(clone_writable_shared(source), "writable")
}

[test(description = "the := of a part of a temporary struct is picked by the constness of that struct, among the operators that take a temporary")]
def test_clone_of_a_temporary_struct_keeps_the_constness_of_its_source(t : T?) {
    var source : SharedParts
    source.list |> resize(1)
    invoke($(from : SharedParts#) {
        var copy : SharedParts
        copy := from
        t |> check_shared(copy, "constant temporary")
    }, unsafe(reinterpret<SharedParts#>(source)))
    invoke($(var from : SharedParts#) {
        var copy : SharedParts
        copy := from
        t |> check_shared(copy, "writable temporary")
    }, unsafe(reinterpret<SharedParts#>(source)))
}

struct Brief {
    text : string
    numbers : array<int>
}

def operator :=(var into : Brief&; _from : Brief#) {
    into.text = "temporary"
}

struct BriefOrWritable {
    text : string
    numbers : array<int>
}

def operator :=(var into : BriefOrWritable&; var _from : BriefOrWritable ==const) {
    into.text = "writable"
}

def operator :=(var into : BriefOrWritable&; _from : BriefOrWritable#) {
    into.text = "temporary"
}

struct BriefParts {
    only : Brief
    either : BriefOrWritable
    list : array<BriefOrWritable>
    pair : tuple<array<int>; Brief>
}

[test(description = "a part of a temporary struct goes to the := that takes only a temporary, where a regular value is cloned too and where a constant regular one has no operator")]
def test_clone_of_a_temporary_needs_no_regular_clone(t : T?) {
    var source : BriefParts
    source.list |> resize(1)
    source.only.text = "source"
    var regular : Brief
    regular := source.only
    t |> equal(regular.text, "source", "a regular value")
    invoke($(from : BriefParts#) {
        var copy : BriefParts
        copy := from
        t |> equal(copy.only.text, "temporary", "a field")
        t |> equal(copy.either.text, "temporary", "a field with a second operator")
        t |> equal(copy.list[0].text, "temporary", "an array element")
        t |> equal(copy.pair._1.text, "temporary", "a tuple element")
        var one : Brief
        one := from.only
        t |> equal(one.text, "temporary", "the field itself")
    }, unsafe(reinterpret<BriefParts#>(source)))
}

struct Labeled {
    text : string
    numbers : array<int>
}

def operator :=(var into : Labeled&; _from : Labeled ==const) {
    into.text = "constant"
}

def operator :=(var into : Labeled&; var _from : Labeled ==const) {
    into.text = "writable"
}

[test(description = "the := of an element of a fixed array is picked by the constness of the array")]
def test_clone_of_a_fixed_array_keeps_the_constness_of_its_source(t : T?) {
    var source, copy : Labeled[2]
    copy := source
    t |> equal(copy[1].text, "writable")
    let constant <- source
    copy := constant
    t |> equal(copy[1].text, "constant")
}

struct OnlyTemporary {
    text : string
}

def operator :=(var into : OnlyTemporary&; _from : auto(TT)#) {
    into.text = "by operator"
}

struct OnlyTemporaryList {
    text : string
    numbers : array<int>
}

def operator :=(var into : OnlyTemporaryList&; _from : auto(TT)#) {
    into.text = "by operator"
}

struct WithOnlyTemporary {
    one : OnlyTemporary
    list : OnlyTemporaryList
    numbers : array<int>
}

def takes_a_temporary(_from : auto(TT)#) : bool => true

def passes_implicit(from : OnlyTemporary implicit) : bool => takes_a_temporary(from)

let g_borrowed : auto# = "global"

[test(description = "a local or a global variable declared auto# takes a regular value")]
def test_auto_temporary_variable_takes_a_regular_value(t : T?) {
    let source = OnlyTemporary(text = "source")
    let borrowed : auto# = source
    let borrowed_text : auto(TT)# = source.text
    t |> equal(borrowed.text, "source")
    t |> equal(borrowed_text, "source")
    t |> equal(g_borrowed, "global")
}

[test(description = "a generic operator := whose source is auto(TT)# clones a part of a temporary struct and leaves a regular one to the built-in clone, and a generic that takes auto(TT)# takes an int variable")]
def test_clone_through_a_generic_that_takes_only_a_temporary(t : T?) {
    var source : WithOnlyTemporary
    source.one.text = "source"
    source.list.text = "source"
    var regular : WithOnlyTemporary
    regular := source
    t |> equal(regular.one.text, "source")
    t |> equal(regular.list.text, "source", "a part that can't be copied")
    invoke($(from : WithOnlyTemporary#) {
        var copy : WithOnlyTemporary
        copy := from
        t |> equal(copy.one.text, "by operator")
        t |> equal(copy.list.text, "by operator", "a part that can't be copied")
        t |> success(takes_a_temporary(from.one))
    }, unsafe(reinterpret<WithOnlyTemporary#>(source)))
    var number = 1
    number++
    t |> success(takes_a_temporary(number), "an int variable")
    t |> success(passes_implicit(source.one), "an implicit value")
}
