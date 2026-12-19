options gen2

require _exe_partition_local_lib
require daslib/strings_boost

// The split exe's partition-local fixture: each line answers through
// one way of reaching an always-inline function of the library.

[export]
def main {
    let n = length("one two".split(" "))
    print("OUTER {lib_outer(n)}\n")
    print("CALLED {lib_called(n)}\n")
    print("POINTER {lib_by_pointer(n)}\n")
    print("GLOBAL {LIB_SEED}\n")
    print("NAME {invoke("lib_exported", n)}\n")
    print("STARTED {LIB_STARTED}\n")
}
