//! := of a struct does not copy a const field byte for byte when the
//! field holds string data under multiple_contexts, or when its type
//! has a user operator =
options gen2
options multiple_contexts
expect 30915:3

struct WithString {
    s : string
    p : int?
}

struct ConstWithString {
    inner : WithString const
}

struct WithAssign {
    p : int?
}

def operator =(var a : WithAssign&; b : WithAssign const&) {
    a.p = null
}

struct ConstWithAssign {
    inner : WithAssign const
    items : array<int>
}

struct WithLateAssign {
    p : int?
}

def operator =(var a : WithLateAssign&; b : typedecl(g_late) const &) {
    a.p = null
}

struct ConstWithLateAssign {
    inner : WithLateAssign const
    items : array<int>
}

def clone_them() {
    var a = ConstWithString(inner = WithString(s = "shared text"))
    var b : ConstWithString
    b := a      // 30915: the string of the const field cannot be shared
    var c : ConstWithAssign
    var d : ConstWithAssign
    d := c      // 30915: the raw copy would skip the operator =
    var e : ConstWithLateAssign
    var f : ConstWithLateAssign
    f := e      // 30915: the operator = resolves after this clone
}

var g_late = make_late()

def make_late() {
    return WithLateAssign()
}
