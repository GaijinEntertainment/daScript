//! the program whose JIT-compiled code reads the description of a
//! structure that holds another module's structure by value
options gen2

require daslib/rtti
require _llvm_layout_box

def box_size() : int {
    let info = unsafe(addr(typeinfo rtti_typeinfo(type<Box>)))
    return int(info.size)
}

[export]
def main() {
    print("BOX {box_size()}\n")
}
