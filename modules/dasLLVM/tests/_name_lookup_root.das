options gen2
require debugapi

var g_counter = 7

struct LookupRow {
    offset : int = -7
    enabled : bool = true
}

[export]
def foo(x : int) : int => x + 1

[export]
def foo(x : float) : float => x * 2.0

[export, sideeffects]
def bump : int {
    g_counter++
    return g_counter
}

[export]
def main {
    var inscope rows : array<LookupRow>
    verify(sscan_json("[\{\},\{\"enabled\":false\}]", rows))
    print("ROWS {rows[0].offset} {rows[0].enabled} {rows[1].offset} {rows[1].enabled}\n")
    // An explicit zero must survive without RTTI defaults.
    rows[1].offset = 0
    var inscope loaded : array<LookupRow>
    verify(sscan_json(sprint_json(rows, JsonPrintFlags.omit_defaults), loaded))
    verify(loaded[1].offset == 0 && !loaded[1].enabled)
    print("HAS_FOO {has_function(this_context(), "foo")}\n")
    print("HAS_BUMP {has_function(this_context(), "bump")}\n")
    print("HAS_NOPE {has_function(this_context(), "nope")}\n")
    print("BUMP {invoke("bump")}\n")
    unsafe {
        let slot = get_context_global_variable(addr(this_context()), "g_counter")
        let counter = reinterpret<int?>(slot)
        print("G_COUNTER {counter != null ? *counter : -1}\n")
        let missing = get_context_global_variable(addr(this_context()), "nope")
        print("G_NOPE {missing == null}\n")
    }
}
