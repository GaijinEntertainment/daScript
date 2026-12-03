options gen2
options indenting = 4

module container_memory shared public

//! A Linux container's memory as its cgroup (v2) reads it: the limit its processes may hold together, page cache counted,
//! and the kernel's counters of that limit - how often it was hit and how many processes were killed at it. A box with no
//! such files (Windows, macOS, a host outside a container) reads no limit and no counter.

require daslib/fio
require strings
require math
require daslib/strings_boost

let CGROUP_MEMORY_MAX = "/sys/fs/cgroup/memory.max"
let CGROUP_MEMORY_EVENTS = "/sys/fs/cgroup/memory.events"

//! the limit's counters: `hits` the times the processes reached it (`max`), `kills` the processes the kernel killed there (`oom_kill`)
struct MemoryEvents {
    hits : int64
    kills : int64
}

//! `text` as a count where it is decimal digits alone, else -1
def private count_of(text : string) : int64 {
    return -1l if (empty(text))
    var n = 0l
    for (c in text) {
        return -1l if (c < '0' || c > '9')
        n = n * 10l + int64(c - '0')
    }
    return n
}

//! `bytes` in GB (10^9 bytes), one decimal
def private memory_gb(bytes : int64) : string => fmt(":.1f", double(bytes) / 1000000000.0lf)

//! the memory limit in bytes `text` names (a cgroup's `memory.max`): -1 where it names none - `max`, nothing, or no number
def memory_limit_of(text : string) : int64 => count_of(strip(text))

//! the counters `text` carries (a cgroup's `memory.events`, a `name count` pair a line); a counter it does not name reads 0
def memory_events_of(text : string) : MemoryEvents {
    var ev : MemoryEvents
    for (line in split(text, "\n")) {
        var inscope parts <- split(strip(line), " ")
        continue if (length(parts) != 2)
        let n = max(count_of(parts[1]), 0l)
        if (parts[0] == "max") {
            ev.hits = n
        } elif (parts[0] == "oom_kill") {
            ev.kills = n
        }
    }
    return ev
}

//! this process's container memory limit in bytes, -1 outside a container or under no limit
def container_memory_limit() : int64 => fexist(CGROUP_MEMORY_MAX) ? memory_limit_of(fread(CGROUP_MEMORY_MAX)) : -1l

//! this process's container counters, zeros where none are read
def container_memory_events() : MemoryEvents => fexist(CGROUP_MEMORY_EVENTS) ? memory_events_of(fread(CGROUP_MEMORY_EVENTS)) : MemoryEvents()

//! why a run starts no child in a container whose memory limit is `limit` bytes (-1: none read) under a floor of `min_gb`
//! GB: "" where it may - no limit, the floor off (0), or a limit at the floor or over. `min-memory-gb` names the flag a caller's
//! own floor rides
def memory_floor_why(limit : int64; min_gb : int) : string {
    return "" if (limit < 0l || min_gb <= 0 || limit >= int64(min_gb) * 1000000000l)
    return ("the container's memory limit is {memory_gb(limit)} GB (cgroup memory.max), under the {min_gb} GB a run is known to fit"
        + " - the children thrash against a short limit and the kernel kills them; make the pod again with more memory, or pass"
        + " --min-memory-gb N to run at this size")
}

//! what the limit's counters say of the step `what`, `before` it and `after`, in a container limited to `limit` bytes: no
//! line where neither moved; the hits where the processes reached the limit; `kill` where the kernel killed one there -
//! the step's result is then the limit's, not its own. Non-private: test_run_suites.das pins each
def memory_step_line(what : string; limit : int64; before, after : MemoryEvents) : tuple<kill : bool; text : string> {
    let hits = after.hits - before.hits
    let kills = after.kills - before.kills
    if (kills > 0l) {
        return (kill = true,
            text = "the kernel killed {kills} process(es) at the container's memory limit ({memory_gb(limit)} GB, cgroup memory.events oom_kill) during {what}, the limit hit {hits} time(s) - the pod is short of memory for this run")
    }
    return (kill = false, text = "") if (hits <= 0l)
    return (kill = false,
        text = "MEMORY {what}: the container's limit ({memory_gb(limit)} GB) was hit {hits} time(s) during it - a step slow here is slow against the limit\n")
}
