options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The CUDA home's host-to-device link, read the way the streamed prefill uses it: page-locked host memory onto a device
// buffer on the copy stream. One copy of --mb megabytes whole; the same bytes as pieces of --piece-kb kilobytes (an
// expert's planes); the whole copy from memory locked without the device mapping; and the cut's question - a
// device-to-host copy of --down-mb megabytes queued on the device stream while the whole copy is in flight on the copy
// stream: its wall beside the same copy alone says whether the two share one copy engine.
//
//   bin/daslang -jit modules/dasLLAMA/harness/cuda_copy_probe.das -- [--mb 600] [--piece-kb 2200] [--down-mb 46] [--reps 5]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require daslib/clargs
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "The whole copy, megabytes"
    mb : int = 600
    @clarg_doc = "A piece of the split copy, kilobytes"
    piece_kb : int = 2200
    @clarg_doc = "The device-to-host copy queued beside the whole copy, megabytes"
    down_mb : int = 46
    @clarg_doc = "Repeats, the best kept"
    reps : int = 5
    @clarg_doc = "Print this help"
    help : bool
}

//! the best wall of `reps` runs of `body`, in milliseconds
def private best_ms(reps : int; body : block<() : void>) : double {
    var best = 1.0e30lf
    for (_r in range(reps)) {
        let t0 = ref_time_ticks()
        invoke(body)
        best = min(best, double(get_time_usec(t0)) / 1000.0lf)
    }
    return best
}

def private say(what : string; bytes : int64; ms : double) {
    print("{what}: {fmt(":.2f", ms)} ms = {fmt(":.2f", double(bytes) / 1.0e9lf / (ms / 1000.0lf))} GB/s\n")
}

[export]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_copy_probe")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    let bytes = int64(a.mb) * 1000000l
    let piece = int64(a.piece_kb) * 1000l
    let down = int64(a.down_mb) * 1000000l
    let mapped = cuda_mem_alloc_host_mapped(uint64(bytes))
    var plain : void?
    let plain_ok = cuMemHostAlloc(plain, uint64(bytes), 0u) == 0
    let host_down = cuda_mem_alloc_host_mapped(uint64(down))
    let dev = cuda_mem_alloc(uint64(bytes))
    let dev_down = cuda_mem_alloc(uint64(down))
    if (mapped.host == null || host_down.host == null || dev == 0ul || dev_down == 0ul) {
        print("the probe's buffers did not allocate: {cuda_last_error()}\n")
        return 1
    }
    if (a.mb > 2000) {
        print("--mb is held to 2000: the fill takes a 32-bit count\n")
        return 2
    }
    unsafe {
        memset8(mapped.host, 1u8, a.mb * 1000000)
        if (plain_ok) {
            memset8(plain, 1u8, a.mb * 1000000)
        }
    }
    var cs = g_cud.copy.stream
    var ds = g_cud.stream
    cuda_memset_d8(dev_down, 0u8, uint64(down), ds)
    cuda_stream_synchronize(ds)
    let whole = best_ms(a.reps) {
        cuda_memcpy_htod(dev, mapped.host, uint64(bytes), cs)
        cuda_stream_synchronize(cs)
    }
    say("host to device, {a.mb} MB whole, locked + device-mapped memory", bytes, whole)
    let pieces = best_ms(a.reps) {
        var at = 0l
        while (at < bytes) {
            let n = min(piece, bytes - at)
            unsafe {
                cuda_memcpy_htod(dev + uint64(at), reinterpret<void?>(reinterpret<uint8?>(mapped.host) + at), uint64(n), cs)
            }
            at += n
        }
        cuda_stream_synchronize(cs)
    }
    say("host to device, {a.mb} MB in {a.piece_kb} KB pieces", bytes, pieces)
    if (plain_ok) {
        let pl = best_ms(a.reps) {
            cuda_memcpy_htod(dev, plain, uint64(bytes), cs)
            cuda_stream_synchronize(cs)
        }
        say("host to device, {a.mb} MB whole, locked memory with no device mapping", bytes, pl)
    }
    let down_alone = best_ms(a.reps) {
        cuda_memcpy_dtoh(host_down.host, dev_down, uint64(down), ds)
        cuda_stream_synchronize(ds)
    }
    say("device to host, {a.down_mb} MB alone", down, down_alone)
    let down_beside = best_ms(a.reps) {
        cuda_memcpy_htod(dev, mapped.host, uint64(bytes), cs)
        cuda_memcpy_dtoh(host_down.host, dev_down, uint64(down), ds)
        cuda_stream_synchronize(ds)
    }
    print("device to host, {a.down_mb} MB queued behind the {a.mb} MB copy on the other stream: {fmt(":.2f", down_beside)} ms (alone {fmt(":.2f", down_alone)}, the whole copy {fmt(":.2f", whole)})\n")
    cuda_stream_synchronize(cs)
    let down_pieces = best_ms(a.reps) {
        var at = 0l
        while (at < bytes) {
            let n = min(piece, bytes - at)
            unsafe {
                cuda_memcpy_htod(dev + uint64(at), reinterpret<void?>(reinterpret<uint8?>(mapped.host) + at), uint64(n), cs)
            }
            at += n
        }
        cuda_memcpy_dtoh(host_down.host, dev_down, uint64(down), ds)
        cuda_stream_synchronize(ds)
        cuda_stream_synchronize(cs)
    }
    cuda_stream_synchronize(cs)
    var down_only = 1.0e30lf
    for (_r in range(a.reps)) {
        var at = 0l
        while (at < bytes) {
            let n = min(piece, bytes - at)
            unsafe {
                cuda_memcpy_htod(dev + uint64(at), reinterpret<void?>(reinterpret<uint8?>(mapped.host) + at), uint64(n), cs)
            }
            at += n
        }
        let t0 = ref_time_ticks()
        cuda_memcpy_dtoh(host_down.host, dev_down, uint64(down), ds)
        cuda_stream_synchronize(ds)
        down_only = min(down_only, double(get_time_usec(t0)) / 1000.0lf)
        cuda_stream_synchronize(cs)
    }
    print("device to host, {a.down_mb} MB queued behind the same copy in {a.piece_kb} KB pieces: {fmt(":.2f", down_only)} ms to land (both done in {fmt(":.2f", down_pieces)} ms)\n")
    let small = 64000l
    var small_only = 1.0e30lf
    for (_r in range(a.reps)) {
        cuda_memcpy_htod(dev, mapped.host, uint64(bytes), cs)
        let t0 = ref_time_ticks()
        cuda_memcpy_htod(dev_down, host_down.host, uint64(small), ds)
        cuda_stream_synchronize(ds)
        small_only = min(small_only, double(get_time_usec(t0)) / 1000.0lf)
        cuda_stream_synchronize(cs)
    }
    print("host to device, 64 KB on the device stream behind the {a.mb} MB copy: {fmt(":.2f", small_only)} ms to land\n")
    cuda_mem_free(dev)
    cuda_mem_free(dev_down)
    cuda_mem_free_host(mapped.host)
    cuda_mem_free_host(host_down.host)
    if (plain_ok) {
        cuMemFreeHost(plain)
    }
    return 0
}
