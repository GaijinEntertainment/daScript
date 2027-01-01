//! := picks its operator by the constness of the source, as a call
//! does: one that writes its source does not take a constant value,
//! and one for ==const does not take a writable one
options gen2
expect 30341:7

struct Written {
    id : int
    text : string
}

def operator :=(var dst : Written&; var src : Written) {
    dst.id = src.id
    dst.text = src.text
    src.id = 0
}

struct Constant {
    id : int
}

def operator :=(var dst : Constant&; src : Constant ==const) {
    dst.id = src.id
}

struct WithWritten {
    list : array<int>
    part : Written
}

struct WithConstant {
    list : array<int>
    part : Constant
}

def whole_values(written : Written; var constant : Constant) {
    var written_copy : Written
    written_copy := written             // 30341
    var constant_copy : Constant
    constant_copy := constant           // 30341
    let made := written                 // 30341
    print("{written_copy.id} {constant_copy.id} {made.id}\n")
}

def parts(written : WithWritten; var constant : WithConstant; list : array<Written>;
          by_id : table<int; Written>) {
    var written_copy : WithWritten
    written_copy := written             // 30341
    var constant_copy : WithConstant
    constant_copy := constant           // 30341
    var list_copy : array<Written>
    list_copy := list                   // 30341
    var by_id_copy : table<int; Written>
    by_id_copy := by_id                 // 30341
    print("{written_copy.part.id} {constant_copy.part.id} {length(list_copy)}\n")
    print("{length(by_id_copy)}\n")
}

[export]
def main {
    return
}
