options gen2
options indenting = 4

module container_memory shared public

//! A Linux container's memory as its cgroup (v2) reads it: the limit,
//! page cache counted, and the kernel's counters of that limit. A box
//! with no such files reads no limit and no counter.

require daslib/fio
require strings
require math
require daslib/strings_boost
require daslib/strings_convert
require disk_room

let CGROUP_MEMORY_MAX = "/sys/fs/cgroup/memory.max"
let CGROUP_MEMORY_EVENTS = "/sys/fs/cgroup/memory.events"
let MIN_MEMORY_GB = 60   //! the least limit a run starts under: a fleet pod's class

//! the limit's counters, off `memory.events`
struct MemoryEvents {
    hits : int64    //! the times the processes reached the limit (`max`)
    kills : int64   //! the processes the kernel killed there (`oom_kill`)
}

//! the limit in bytes a `memory.max` text names; -1 for none
def memory_limit_of(text : string) : int64 => max(try_to_int64(strip(text)) ?? -1l, -1l)

//! the counters a `memory.events` text carries, a `name count` pair a
//! line; a counter it does not name reads 0
def memory_events_of(text : string) : MemoryEvents {
    var ev : MemoryEvents
    for (line in split(text, "\n")) {
        var inscope parts <- split(strip(line), " ")
        continue if (length(parts) != 2)
        let n = max(try_to_int64(parts[1]) ?? 0l, 0l)
        if (parts[0] == "max") {
            ev.hits = n
        } elif (parts[0] == "oom_kill") {
            ev.kills = n
        }
    }
    return ev
}

//! the limit the `memory.max` file at `path` names; -1 where absent
def memory_limit_at(path : string) : int64 => fexist(path) ? memory_limit_of(fread(path)) : -1l

//! the `memory.events` counters of the file at `path`; 0s if absent
def memory_events_at(path : string) : MemoryEvents {
    return MemoryEvents() if (!fexist(path))
    return memory_events_of(fread(path))
}

//! this process's container memory limit in bytes; -1 under no limit
def container_memory_limit() : int64 => memory_limit_at(CGROUP_MEMORY_MAX)

//! this process's container counters, zeros where none are read
def container_memory_events() : MemoryEvents => memory_events_at(CGROUP_MEMORY_EVENTS)

//! Why a run starts no child under a limit of `limit` bytes (-1: none
//! read) and a floor of `min_gb` GB; "" where it may - no limit, the
//! floor off (0), a limit at the floor or over.
def memory_floor_why(limit : int64; min_gb : int) : string {
    return "" if (limit < 0l || min_gb <= 0 || limit >= int64(min_gb) * 1000000000l)
    return ("the container's memory limit is {gb_text(limit)} GB (cgroup memory.max), "
        + "under the {min_gb} GB a run is known to fit - the children thrash against a short "
        + "limit and the kernel kills them; make the pod again with more memory, or pass "
        + "--min-memory-gb N to run at this size")
}

//! What the counters say of the step `what`, `before` it and `after`:
//! no line where neither moved, the hits where the limit was reached,
//! `kill` where the kernel killed a process - the step's result void.
def memory_step_line(what : string; limit : int64;
                     before, after : MemoryEvents) : tuple<kill : bool; text : string> {
    let hits = after.hits - before.hits
    let kills = after.kills - before.kills
    let gb = gb_text(limit)
    if (kills > 0l) {
        return (kill = true, text = ("the kernel killed {kills} process(es) at the container's "
            + "memory limit ({gb} GB, cgroup memory.events oom_kill) during {what}, the limit "
            + "hit {hits} time(s) - the pod is short of memory for this run"))
    }
    return (kill = false, text = "") if (hits <= 0l)
    return (kill = false, text = ("MEMORY {what}: the container's limit ({gb} GB) was hit "
        + "{hits} time(s) during it - a step slow here is slow against the limit\n"))
}
