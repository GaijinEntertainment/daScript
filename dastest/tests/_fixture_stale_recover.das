options gen2
options gc
options persistent_heap

require dastest/testing_boost public
require strings

[test]
def uncaught_panic_after_a_recovered_one(t : T?) {
    let n = length(get_command_line_arguments())
    var recovered = false
    try {
        panic("recovered panic {n}")
    } recover {
        recovered = true
    }
    t |> success(recovered)
    unsafe(heap_collect(true, true))
    panic("uncaught panic after the recovered one")
}
