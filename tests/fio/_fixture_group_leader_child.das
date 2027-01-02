options gen2
options no_aot

require daslib/clargs
require daslib/fio

// Starts its arguments through spawn_process, so the grandchild
// leads a process group of its own, then waits until the parent
// kills it (the elapsed-time check is only a deadlock guard).
[export]
def main() : int {
    let args <- get_cli_arguments()
    if (empty(args)) return 2
    let noenv : array<string>
    var grandchild = unsafe(spawn_process(args, "", noenv))
    let started = ref_time_ticks()
    while (get_time_usec(started) < 300000000) {
        sleep(10u)
    }
    unsafe(close_process(grandchild))
    return 0
}
