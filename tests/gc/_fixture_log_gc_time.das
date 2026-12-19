options gen2
options no_aot
options gc
options persistent_heap
options log_gc_time = true

var g_keep : array<int>

[export]
def main() {
    g_keep |> resize(1000)
    unsafe(heap_collect(true, false))
}
