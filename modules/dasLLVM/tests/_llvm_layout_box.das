//! a module whose structure holds, by value, a structure another
//! module declares: its own source never changes in the test
options gen2

module _llvm_layout_box public

require _llvm_layout_struct

struct Box {
    shape : Shape
    tag : int
}
