//! a module with a structure and no function: an edit of the
//! structure must compile the program that reads its description
//! again
options gen2

module _llvm_layout_struct public

struct Shape {
    a : int
    b : float
}
