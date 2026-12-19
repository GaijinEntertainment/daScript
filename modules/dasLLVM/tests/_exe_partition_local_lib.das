options gen2

module _exe_partition_local_lib public

// The library of the split exe's partition-local tests: one
// always-inline helper for each way a function is reached. Only this
// module's own calls reach `lib_inner`, so it is the one function
// local to its partition.

[hint(alwaysinline)]
def lib_inner(x : int) : int => x * 3 + 1

def lib_outer(x : int) : int => lib_inner(x) + lib_inner(x + 1)

[hint(alwaysinline)]
def lib_called(x : int) : int => x * 5 + 2

[hint(alwaysinline)]
def lib_addressed(x : int) : int => x * 7 + 3

def lib_by_pointer(x : int) : int {
    let f = @@lib_addressed
    return invoke(f, x)
}

[hint(alwaysinline)]
def lib_in_global(x : int) : int => x * 11 + 4

//! a variable argument, so the call is not folded at compile time
var private LIB_BASE = 4
var LIB_SEED = lib_in_global(LIB_BASE)

[export, hint(alwaysinline)]
def lib_exported(x : int) : int => x * 13 + 5

var LIB_STARTED = 0

[init, hint(alwaysinline)]
def lib_start {
    LIB_STARTED += 6
}
