options gen2

module _aot_so_mod

// #3212 fixture: Outer is declared BEFORE Inner and holds Inner by value.
struct public Outer {
    inner : Inner
    tag   : int
}

struct public Inner {
    x : int
    y : int
}

struct public DeclaredFirst {
    rows : DeclaredAfterRow[2]
    pair : tuple<int; DeclaredAfterPart>
    choice : DeclaredChoice
}

variant public DeclaredChoice {
    one : DeclaredAfterChoice
    number : int
}

struct public DeclaredAfterRow {
    id : int
}

struct public DeclaredAfterPart {
    id : int
}

struct public DeclaredAfterChoice {
    id : int
}

struct template FieldOnlyTemplate {
    x : KT
}

struct public FieldOnlyStruct {
    id : int
}

struct public FieldOnlyDimElement {
    id : int
}

struct public FieldOnlyTupleElement {
    id : int
}

enum public FieldOnlyColor {
    red
    green
}

enum public FieldOnlyDimColor {
    red
    green
}

enum public FieldOnlyTupleColor {
    red
    green
}
