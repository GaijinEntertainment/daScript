//! a module the program whose native code is saved requires: an edit
//! of it must compile the program again
options gen2

module _fixture_jit_asm_blob_dep shared public

def step(x : int) : int => x + 1
