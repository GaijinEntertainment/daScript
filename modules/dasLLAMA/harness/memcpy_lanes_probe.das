options gen2
options stack = 524288
options persistent_heap = true
options _dasllama_internal = true

// memcpy on the engine's dispatch lanes, the way a token step's host-served experts read their planes: one fork of the job
// queue over two work items a lane, each a memcpy of its share of --total bytes off a source walked through a pool past any
// cache. Three arms a size: forks back to back onto a destination walked the same way; back to back onto a small destination
// that stays in cache (the read side alone); and the second arm PACED - the caller spins --gap-us between forks, as a token
// step leaves the workers idle between its forks. An empty fork gives the dispatch's own cost, and one lane the kernel's.
//
//   bin/daslang -jit modules/dasLLAMA/harness/memcpy_lanes_probe.das -- [--threads 16] [--affinity 2] [--gap-us 250]

require dasllama/dasllama_math
require dasllama/dasllama_math_default
require dasllama/dasllama_par
require daslib/jobque_boost
require daslib/clargs
require math

let POOL_BLOCK_BYTES = 1l << 30l
let SRC_BLOCKS = 4
let REPS = 3
let HOT_SLOT = 1l << 20l    //! a lane's own destination in the in-cache arms: a work item's share fits it

[CommandLineArgs]
struct Args {
    @clarg_doc = "Dispatch lanes, the caller among them"
    threads : int = 16
    @clarg_doc = "Worker CPU affinity as the server's flag: 0 off, 1 hint, 2 hard mask"
    affinity : int = 2
    @clarg_doc = "The caller's spin between two paced forks, microseconds"
    gap_us : int = 250
    @clarg_doc = "Print this help"
    help : bool
}

var g_src : array<array<uint8>>
var g_dst : array<uint8>
var g_hot : array<uint8>

//! the average microseconds of a fork that copies `total` bytes as `items` work items over `lanes` lanes, `forks` of them, the
//! best of REPS; `total` 0 is the empty fork, `cold_dst` walks the destination through its block, `gap_us` paces the forks
def private fork_us(lanes, items : int; total : int64; cold_dst : bool; gap_us, forks : int) : double {
    let chunk = total / int64(items) / 64l * 64l
    let span = max(chunk * int64(items), 4096l)
    let steps = max((POOL_BLOCK_BYTES - span) / span, 1l)
    var best = 1.0e30lf
    for (_rep in range(REPS)) {
        var sum = 0l
        for (f in range(forks)) {
            if (gap_us > 0) {
                let g0 = ref_time_ticks()
                while (get_time_usec(g0) < gap_us) {
                    pass
                }
            }
            let off = (int64(f / SRC_BLOCKS) % steps) * span
            unsafe {
                let sp = addr(g_src[f % SRC_BLOCKS][0]) + off
                var dp = cold_dst ? addr(g_dst[0]) + (int64(f) % steps) * span : addr(g_hot[0])
                let t0 = ref_time_ticks()
                maybe_parallel_for_indexed(0, items, lanes) $(slot, jb, je) {
                    unsafe {
                        for (w in range(jb, je)) {
                            if (chunk > 0l) {
                                memcpy(reinterpret<void?>(dp + (cold_dst ? int64(w) * chunk : int64(slot) * HOT_SLOT)), reinterpret<void?>(sp + int64(w) * chunk), chunk)
                            }
                        }
                    }
                }
                sum += get_time_nsec(t0)
            }
        }
        best = min(best, double(sum) / 1000.0lf / double(forks))
    }
    return best
}

def private row(what : string; total : int64; us : double) {
    if (total == 0l) {
        print("  {what}: {us:.1f} us a fork\n")
        return
    }
    print("  {what}: {us:.1f} us a fork = {double(total) / us / 1000.0lf:.1f} GB/s\n")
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
        print_help(get_command_info(type<Args>), "memcpy_lanes_probe")
        return 0
    }
    set_dispatch_worker_limit_(a.threads)
    set_jobque_threads_cap(max(1, a.threads - 1))
    set_jobque_affinity(a.affinity)
    set_dispatch_gpu_served(true)
    with_dasllama_jobque_() {
        let lanes = get_dispatch_lanes()
        print("memcpy_lanes_probe: {lanes} lanes (workers + caller), affinity {a.affinity}, paced forks {a.gap_us} us apart\n")
        g_src |> resize(SRC_BLOCKS)
        for (b in g_src) {
            b |> reserve(POOL_BLOCK_BYTES)
            b |> resize(POOL_BLOCK_BYTES)
        }
        g_dst |> reserve(POOL_BLOCK_BYTES)
        g_dst |> resize(POOL_BLOCK_BYTES)
        g_hot |> reserve(get_dispatch_slot_bound() * int(HOT_SLOT))
        g_hot |> resize(get_dispatch_slot_bound() * int(HOT_SLOT))
        unsafe {
            for (b in range(SRC_BLOCKS + 1)) {   // every page touched, the pool's bytes not all zero
                var p = b < SRC_BLOCKS ? addr(g_src[b][0]) : addr(g_dst[0])
                maybe_parallel_for_indexed(0, 64, lanes) $(_slot, jb, je) {
                    unsafe {
                        for (w in range(jb, je)) {
                            memset8(reinterpret<void?>(p + int64(w) * (POOL_BLOCK_BYTES / 64l)), uint8(w + 1), int(POOL_BLOCK_BYTES / 64l))
                        }
                    }
                }
            }
        }
        let items = 2 * lanes
        row("an empty fork of {items} items, back to back", 0l, fork_us(lanes, items, 0l, false, 0, 4000))
        row("an empty fork of {items} items, paced", 0l, fork_us(lanes, items, 0l, false, a.gap_us, 2000))
        for (mb10 in fixed_array(21, 69, 210, 2560)) {
            let total = int64(mb10) * 100000l
            let forks = clamp(int(8000000000l / total), 24, 3000)
            print("{double(mb10) / 10.0lf:.1f} MB a fork ({forks} forks, the best of {REPS} passes):\n")
            row("{lanes} lanes, back to back, the destination walked", total, fork_us(lanes, items, total, true, 0, forks))
            if (total / int64(items) <= HOT_SLOT) {
                row("{lanes} lanes, back to back, the destination in cache", total, fork_us(lanes, items, total, false, 0, forks))
                row("{lanes} lanes, paced, the destination in cache", total, fork_us(lanes, items, total, false, a.gap_us, min(forks, 1500)))
                row("1 lane, back to back, the destination in cache", total, fork_us(1, items, total, false, 0, min(forks, 500)))
            }
        }
    }
    return 0
}
