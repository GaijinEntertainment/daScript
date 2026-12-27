options gen2
options no_global_heap
expect 30930:2

//! a pointer to a struct with no fields is a pointer to this option:
//! only force_inscope_pod reads it as a plain value
struct Handle {}

struct Holder {
    handle : Handle?
}

var g_handle : Handle?
var g_holder : Holder
var g_plain : int

[export]
def main() {
    g_plain ++
    g_handle = null
    g_holder.handle = null
}
