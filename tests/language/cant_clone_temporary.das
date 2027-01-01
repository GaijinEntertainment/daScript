//! := of a temporary value picks its operator as a call picks a
//! function: one that takes only a regular value does not take it,
//! whole or as a part, whatever the type holds
options gen2
expect 30341:13, 30915:1

struct Regular {
    text : string
}

def operator :=(var dst : Regular&; src : Regular) {
    dst.text := src.text
}

struct Numbers {
    id : int
}

def operator :=(var dst : Numbers&; src : Numbers) {
    dst.id = src.id
}

struct NumbersLeaf : Numbers {
    more : int
}

struct KeepsText {
    text : string
}

def operator :=(var dst : KeepsText&; src : KeepsText | #) {
    dst.text = src.text                 // 30915
}

struct ReadOnly {
    id : int
}

def operator :=(var dst : ReadOnly&; src : ReadOnly ==const) {
    dst.id = src.id
}

struct EitherNumber {
    id : int
}

def operator :=(var dst : EitherNumber&; src : EitherNumber | int) {
    dst.id = 1
}

struct Drained {
    id : int
}

def operator :=(var dst : Drained&; var src : Drained#) {
    dst.id = src.id
    src.id = 0
}

struct WithField {
    list : array<int>
    part : Regular
}

struct WithNumbers {
    list : array<int>
    part : Numbers
}

def whole_values(text : Regular#; numbers : Numbers#; leaf : NumbersLeaf#;
                 read_only : ReadOnly#; either : EitherNumber#; drained : Drained#) {
    var text_copy : Regular
    text_copy := text                   // 30341
    var numbers_copy : Numbers
    numbers_copy := numbers             // 30341
    var leaf_copy : NumbersLeaf
    leaf_copy := leaf                   // 30341
    var read_only_copy : ReadOnly
    read_only_copy := read_only         // 30341
    let made := numbers                 // 30341
    var either_copy : EitherNumber
    either_copy := either               // 30341
    print("{text_copy.text} {numbers_copy.id} {leaf_copy.more}\n")
    var drained_copy : Drained
    drained_copy := drained             // 30341
    print("{read_only_copy.id} {made.id} {either_copy.id} {drained_copy.id}\n")
}

def parts(field : WithField#; numbers : WithNumbers#; list : array<Regular>#;
          fixed : Regular[2]#; by_id : table<int; Regular>#;
          pair : tuple<int; Regular>#) {
    var field_copy : WithField
    field_copy := field                 // 30341
    var numbers_copy : WithNumbers
    numbers_copy := numbers             // 30341
    var list_copy : array<Regular>
    list_copy := list                   // 30341
    var fixed_copy : Regular[2]
    fixed_copy := fixed                 // 30341
    var by_id_copy : table<int; Regular>
    by_id_copy := by_id                 // 30341
    var pair_copy : tuple<int; Regular>
    pair_copy := pair                   // 30341
    print("{field_copy.part.text} {numbers_copy.part.id} {length(list_copy)}\n")
    print("{fixed_copy[0].text} {length(by_id_copy)} {pair_copy._0}\n")
}

def keeps_a_pointer(from : KeepsText#) {
    var copy : KeepsText
    copy := from
    print("{copy.text}\n")
}

[export]
def main {
    return
}
