//! fills the stack below the caller with ones, so a test sees a slot
//! the code left unset
options gen2
module _stack_fill_helper public

def private write_ones(var cells : int[256]) {
    for (cell in cells) {
        cell = -1
    }
}

//! called through a variable, so no back end can drop the writes
var private g_write_ones = @@write_ones

[never_inline]
def public fill_stack_with_ones() : int {
    var cells : int[256]
    invoke(g_write_ones, cells)
    return cells[100]
}
