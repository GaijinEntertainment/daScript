//! an uninitialized global of a structure whose field is a typedecl
//! of a later global is unsafe once that field resolves (31014)
options gen2
options no_unsafe_uninitialized_structures
expect 31014

struct LateData {
    x : int = 42
}

struct LateHolder {
    @safe_when_uninitialized item : typedecl(late_data)
}

var late_data = LateData()
var g : LateHolder

[export]
def main {
    print("{g.item.x}\n")
}
